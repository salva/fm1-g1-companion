//! Read-only G1FS profile 1. Follow app/g1fs.h and the offline preflight:
//! accept torn appends and identical GC copies, never repair pending erases.
use anyhow::{bail, ensure, Context, Result};
use crc32fast::{hash, Hasher};
use std::collections::BTreeMap;

const PAYLOAD: usize = 232;
const MAX_FILE: usize = 24576;
const VOLUME: u32 = u32::from_le_bytes(*b"GFP1");
const NAME: u64 = (1 << 60) - 1;
const COMPRESSED: u64 = 1 << 60;

fn legacy(k: u32) -> u64 {
    let name = match k {
        0 => 0xd870000002d23d7,
        33 => 0x1834c7389514153,
        34 => 0x24201948f503046,
        _ => {
            let ext = match k {
                1..=32 => 7 + 54 * 64,
                35..=47 => 2 + 9 * 64,
                _ => 19 + 13 * 64,
            };
            u64::from(53 + k / 10 + 64 * (53 + k % 10)) | (ext << 48)
        }
    };
    name | if k < 48 && k != 33 { COMPRESSED } else { 0 }
}

fn entry(p: &[u8]) -> Result<u64> {
    ensure!(short(p, 16) == 0, "Ordinal de raíz inválido");
    let key = short(p, 18);
    if key < 64 {
        return Ok(legacy(key as u32));
    }
    let name = id(p, 40);
    ensure!(
        key == 65535 && name >> 62 == 0 && name & 63 != 0,
        "Nombre GFP1 inválido"
    );
    for i in [1, 2, 3, 4, 5, 6, 7, 9] {
        ensure!(
            name >> (6 * i) & 63 == 0 || name >> (6 * i - 6) & 63 != 0,
            "Relleno GFP1 inválido"
        );
    }
    Ok(name)
}

fn short(b: &[u8], at: usize) -> usize {
    u16::from_le_bytes(b[at..at + 2].try_into().unwrap()) as usize
}
fn word(b: &[u8], at: usize) -> u32 {
    u32::from_le_bytes(b[at..at + 4].try_into().unwrap())
}
fn id(b: &[u8], at: usize) -> u64 {
    u64::from_le_bytes(b[at..at + 8].try_into().unwrap())
}
fn blank(b: &[u8]) -> bool {
    b.iter().all(|&x| x == 255)
}
fn page_crc(page: &[u8]) -> u32 {
    let mut crc = Hasher::new_with_initial(VOLUME);
    crc.update(&page[..20]);
    crc.update(&[0; 4]);
    crc.update(&page[24..256]);
    crc.finalize()
}

// Firmware quarantines a single interrupted first-use header if the rest
// of the sector is erased and the programmed prefix matches exactly.
fn torn_header(sector: &[u8], physical: usize) -> bool {
    if !sector.starts_with(b"G1FS") || !blank(&sector[28..]) {
        return false;
    }
    let mut expected = [255; 256];
    expected[..8].copy_from_slice(b"G1FSGFP1");
    expected[8..16].copy_from_slice(&sector[8..16]);
    expected[16..20].fill(0);
    expected[24..28].copy_from_slice(&(physical as u32).to_le_bytes());
    let crc = page_crc(&expected);
    expected[20..24].copy_from_slice(&crc.to_le_bytes());
    let prefix = sector
        .iter()
        .zip(&expected)
        .take_while(|(a, b)| a == b)
        .count();
    blank(&sector[prefix..])
}

// fm1pkg_make.py: the first two 32-byte JLFS entries give the compact
// application length, independent of which GFP1 sectors have been opened.
fn dynamic_first(bytes: &[u8]) -> Result<usize> {
    fn advance(x: u16) -> u16 {
        (x << 1) ^ if x & 0x8000 != 0 { 0x1021 } else { 0 }
    }
    let mut header = [0; 64];
    header.copy_from_slice(&bytes[0x4000..0x4040]);
    for (i, entry) in header.chunks_exact_mut(32).enumerate() {
        let mut key = 0x980f ^ (i as u16 * 8);
        for b in &mut *entry {
            *b ^= key as u8;
            key = advance(key);
        }
        let mut crc = 0u16;
        for &b in &entry[2..] {
            crc ^= u16::from(b) << 8;
            for _ in 0..8 {
                crc = advance(crc);
            }
        }
        ensure!(short(entry, 0) == usize::from(crc), "CRC JLFS incorrecto");
    }
    let n = word(&header, 40) as usize;
    ensure!(
        header[16..].starts_with(b"app_area_head\0")
            && header[48..].starts_with(b"app.bin\0")
            && word(&header, 36) == 0x120
            && (1..=crate::flash::SIZE).contains(&n)
            && n % 4 == 0
            && word(&header, 8) as usize == 0x120 + n + 383,
        "Cabecera JLFS no compatible con mapa 4"
    );
    let first = (0x4120 + n + 1102).div_ceil(4096);
    ensure!((0x50..=0x93).contains(&first), "Inicio GFP1 inválido");
    Ok(first)
}

fn sectors(bytes: &[u8], map: u64) -> Result<Vec<usize>> {
    let original = 0xa3..0xc8;
    Ok(match map {
        2 => original.collect(),
        // Keep logical sector numbers stable for existing reclaim records.
        3 => original
            .chain(0x97..0xa3)
            .chain(0xc8..0xe0)
            .chain(0xe5..0xfc)
            .collect(),
        4 => (dynamic_first(bytes)?..0xe0).chain(0xe5..0xff).collect(),
        _ => bail!("Mapa G1 no compatible: {map}"),
    })
}

fn unpack(mut coded: &[u8], out: &mut Vec<u8>, end: usize) -> Result<()> {
    while let Some((&tag, rest)) = coded.split_first() {
        let len = usize::from(tag & 127) + 1;
        ensure!(out.len() + len <= end, "Exceso de datos PackBits");
        if tag & 128 != 0 {
            let (&value, tail) = rest
                .split_first()
                .context("Repetición PackBits incompleta")?;
            out.resize(out.len() + len, value);
            coded = tail;
        } else {
            let (literal, tail) = rest
                .split_at_checked(len)
                .context("Literal PackBits incompleto")?;
            out.extend_from_slice(literal);
            coded = tail;
        }
    }
    ensure!(out.len() == end, "Fragmento PackBits incompleto");
    Ok(())
}

type Fragments<'a> = BTreeMap<u64, Vec<&'a [u8]>>;

fn read_file(flags: u64, root: &[u8], fragments: &Fragments) -> Result<Vec<u8>> {
    let parts = usize::from(root[32]);
    let size = word(root, 24) as usize;
    ensure!(
        parts <= 15 && short(root, 6) == 64 + 11 * parts && size <= MAX_FILE,
        "Raíz GFP1 inválida"
    );
    let mut out = Vec::with_capacity(size);
    for desc in root[88..].chunks_exact(11).take(parts) {
        let n = short(desc, 8);
        let count = usize::from(desc[10]);
        let end = out.len() + n;
        ensure!(
            (1..=1640).contains(&n) && end <= size && (1..=8).contains(&count),
            "Descriptor GFP1 inválido"
        );
        let mut pages = [None; 8];
        for &page in fragments
            .get(&id(desc, 0))
            .context("Falta un fragmento GFP1")?
        {
            let i = short(page, 16);
            ensure!(
                i < count && pages[i].is_none_or(|old| old == page),
                "Página GFP1 contradictoria"
            );
            pages[i] = Some(page);
        }
        let mut coded = Vec::with_capacity(count * PAYLOAD);
        for (i, page) in pages[..count].iter().enumerate() {
            let page = page.context("Falta una página GFP1")?;
            let len = short(page, 6);
            ensure!(
                len > 0 && (i + 1 == count || len == PAYLOAD),
                "Página GFP1 corta"
            );
            coded.extend_from_slice(&page[24..24 + len]);
        }
        if flags & COMPRESSED != 0 {
            unpack(&coded, &mut out, end)?;
        } else {
            ensure!(coded.len() == n, "Longitud GFP1 incorrecta");
            out.extend_from_slice(&coded);
        }
    }
    ensure!(
        out.len() == size && hash(&out) == word(root, 28),
        "Longitud o CRC de archivo GFP1 incorrecto"
    );
    Ok(out)
}

/// Return every live, verified file, including shared projects and raw settings/samples.
pub fn files(bytes: &[u8], map: u64) -> Result<BTreeMap<u32, Vec<u8>>> {
    ensure!(
        bytes.len() == crate::flash::SIZE,
        "Se esperaba una flash FM-1 de 1 MiB"
    );
    let sectors = sectors(bytes, map)?;
    let mut epochs = vec![0; sectors.len()];
    let mut quarantined = false;
    let mut reclaim: Option<(usize, &[u8])> = None;
    let mut roots: BTreeMap<u64, &[u8]> = BTreeMap::new();
    let mut fragments = Fragments::new();
    let mut high = 0;
    for (s, &physical) in sectors.iter().enumerate() {
        let sector = &bytes[physical * 4096..(physical + 1) * 4096];
        // Map 3 extensions can still contain unrelated panel/radio records.
        let ours = sector.starts_with(b"G1FSGFP1");
        if blank(sector) || (map == 3 && s >= 37 && !ours) {
            continue;
        }
        ensure!(
            blank(&sector[3840..]),
            "Página reservada GFP1 ocupada: {physical:#x}"
        );
        if !ours || word(sector, 24) != physical as u32 || page_crc(sector) != word(sector, 20) {
            ensure!(
                !quarantined && torn_header(sector, physical),
                "Sector GFP1 inválido: {physical:#x}"
            );
            quarantined = true;
            continue;
        }
        let epoch = id(sector, 8);
        epochs[s] = epoch;
        high = high.max(epoch);
        for page in sector[256..3840].chunks_exact(256) {
            if blank(page) || page_crc(page) != word(page, 20) {
                continue; // An interrupted append is not a publication.
            }
            let seq = id(page, 8);
            ensure!(
                page.starts_with(b"G1PG") && page[5] == 1 && seq != 0 && short(page, 6) <= PAYLOAD,
                "Página GFP1 inválida"
            );
            high = high.max(seq);
            match page[4] {
                1 => fragments.entry(seq).or_default().push(page),
                2 | 3 => {
                    let key = entry(page)? & NAME;
                    if let Some(&old) = roots.get(&key) {
                        let previous = id(old, 8);
                        ensure!(
                            seq != previous || page == old,
                            "Raíces GFP1 contradictorias"
                        );
                        if seq <= previous {
                            continue;
                        }
                    }
                    roots.insert(key, page);
                }
                4 => {
                    if reclaim.is_none_or(|(_, old)| seq > id(old, 8)) {
                        reclaim = Some((s, page));
                    }
                }
                _ => bail!("Tipo de página GFP1 desconocido"),
            }
        }
    }
    ensure!(high <= u64::MAX - 4096, "Secuencia GFP1 agotada");
    // The device reserves 35 cache positions for application identities.
    // Deleted names still occupy a position until offline compaction.
    let app_slots = (0..35)
        .filter(|&k| roots.contains_key(&(legacy(k) & NAME)))
        .count();
    ensure!(roots.len() - app_slots <= 29, "Demasiados nombres GFP1");
    if let Some((s, page)) = reclaim {
        let victim = word(page, 24) as usize;
        ensure!(
            short(page, 6) == 16
                && victim != s
                && epochs.get(victim).is_some_and(|&e| e >= id(page, 8)),
            "Recuperación GFP1 pendiente o inválida"
        );
    }
    let mut live = BTreeMap::new();
    for (key, root) in roots {
        if root[4] == 2 {
            let data = read_file(entry(root)?, root, &fragments)
                .with_context(|| format!("Archivo GFP1 {key} inválido"))?;
            // Only project-facing API slots are numeric. Validate even files
            // outside that API; never truncate a name to get a slot.
            if let Some(slot) = (0..64).find(|&k| legacy(k) & NAME == key) {
                live.insert(slot, data);
            }
        }
    }
    Ok(live)
}

/// Extract key zero from a fully checked volume. Parse the payload with `Song::parse`.
pub fn work(bytes: &[u8], map: u64) -> Result<Vec<u8>> {
    files(bytes, map)?
        .remove(&0)
        .context("Falta el archivo de trabajo GFP1")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn put(bytes: &mut [u8], page: usize, mut data: [u8; 256]) {
        let crc = page_crc(&data);
        data[20..24].copy_from_slice(&crc.to_le_bytes());
        bytes[256 * page..256 * (page + 1)].copy_from_slice(&data);
    }

    fn record(kind: u8, seq: u64, key: u16, len: u16) -> [u8; 256] {
        let mut p = [255; 256];
        p[..4].copy_from_slice(b"G1PG");
        p[4] = kind;
        p[5] = 1;
        p[6..8].copy_from_slice(&len.to_le_bytes());
        p[8..16].copy_from_slice(&seq.to_le_bytes());
        p[16..18].fill(0);
        p[18..20].copy_from_slice(&key.to_le_bytes());
        p
    }

    fn volume(physical: usize) -> Vec<u8> {
        let mut bytes = vec![255; crate::flash::SIZE];
        let mut h = [255; 256];
        h[..8].copy_from_slice(b"G1FSGFP1");
        h[8..16].copy_from_slice(&1u64.to_le_bytes());
        h[16..20].fill(0);
        h[24..28].copy_from_slice(&(physical as u32).to_le_bytes());
        put(&mut bytes, physical * 16, h);
        bytes
    }

    fn root(seq: u64, key: u16, data: &[u8]) -> [u8; 256] {
        let mut p = record(2, seq, key, 75);
        p[24..28].copy_from_slice(&(data.len() as u32).to_le_bytes());
        p[28..32].copy_from_slice(&hash(data).to_le_bytes());
        p[32] = 1;
        p[88..96].copy_from_slice(&2u64.to_le_bytes());
        p[96..98].copy_from_slice(&(data.len() as u16).to_le_bytes());
        p[98] = 1;
        p
    }

    #[test]
    fn compact_map_uses_jlfs_floor_and_skips_loader_and_factory() {
        let mut bytes = volume(0xfe);
        // Generated with fm1pkg_make.entry/sfc for a synthetic 0x4b000-byte app.
        bytes[0x4000..0x4040].copy_from_slice(&[
            247, 75, 126, 252, 249, 179, 100, 202, 46, 208, 192, 136, 147, 254, 35, 70, 204, 42,
            229, 84, 119, 94, 28, 178, 249, 5, 158, 151, 136, 249, 44, 89, 248, 147, 94, 188, 121,
            179, 100, 200, 177, 210, 192, 136, 146, 223, 97, 194, 196, 27, 135, 225, 252, 116, 117,
            23, 240, 225, 226, 197, 139, 54, 76, 153,
        ]);
        bytes[0x4ffff] = 0;
        bytes[0xe4000] = 0;
        bytes[0xff000] = 0;
        let mut empty = record(2, 2, 33, 64);
        empty[24..33].fill(0);
        put(&mut bytes, 0xfe1, empty);
        assert!(files(&bytes, 4).unwrap()[&33].is_empty());
        bytes[0x50000..0x50004].copy_from_slice(b"G1FS");
        assert!(files(&bytes, 4).is_ok());
        bytes[0x50100] = 0;
        assert!(files(&bytes, 4).is_err());
        bytes[0x50100] = 255;
        bytes[0x4028] ^= 1;
        assert!(files(&bytes, 4).is_err());
    }

    #[test]
    fn shared_chunks_tombstones_and_torn_publications() {
        let mut bytes = volume(0xa3);
        let base = 0xa30;
        let mut data = record(1, 2, 65535, 5);
        data[24..29].copy_from_slice(&[1, 7, 8, 0x82, 9]);
        let raw = [7, 8, 9, 9, 9];
        put(&mut bytes, base + 1, data);
        put(&mut bytes, base + 2, data);
        put(&mut bytes, base + 3, root(3, 0, &raw));
        put(&mut bytes, base + 4, root(4, 1, &raw));
        assert_eq!(files(&bytes, 2).unwrap()[&1], raw);
        put(&mut bytes, base + 5, record(3, 5, 1, 0));
        put(&mut bytes, base + 6, root(6, 0, &[0; 5]));
        // A committed root with bad file CRC cannot fall back to the older one.
        assert!(files(&bytes, 2).is_err());
        bytes[(base + 6) * 256 + 20] ^= 1;
        assert_eq!(
            files(&bytes, 2).unwrap(),
            BTreeMap::from([(0, raw.to_vec())])
        );
        data[28] ^= 1;
        put(&mut bytes, base + 2, data);
        assert!(files(&bytes, 2).is_err());
    }

    #[test]
    fn map_three_extensions_raw_settings_and_reserved_pages() {
        let mut bytes = volume(0xfb);
        let mut data = record(1, 2, 65535, 3);
        data[24..27].copy_from_slice(b"raw");
        put(&mut bytes, 0xfb1, data);
        put(&mut bytes, 0xfb2, root(3, 33, b"raw"));
        put(&mut bytes, 0xfb3, root(4, 48, b"raw"));
        bytes[0x97fff] = 0; // unrelated legacy sector
        bytes[0xe0000] = 0; // loader
        assert!(files(&bytes, 2).unwrap().is_empty());
        assert!(work(&bytes, 3).is_err());
        let live = files(&bytes, 3).unwrap();
        assert_eq!(live[&33], b"raw");
        assert_eq!(live[&48], b"raw");
        bytes[0xfbfff] = 0;
        assert!(files(&bytes, 3).is_err());
        bytes[0xfbfff] = 255;
        bytes.copy_within(0xfb000..0xfc000, 0xfa000);
        assert!(files(&bytes, 3).is_err());
    }

    #[test]
    fn named_roots_mask_flags_and_override_legacy() {
        let mut bytes = volume(0xfb);
        let mut data = record(1, 2, 65535, 3);
        data[24..27].copy_from_slice(b"raw");
        put(&mut bytes, 0xfb1, data);
        put(&mut bytes, 0xfb2, root(3, 0, b"old"));
        let mut named = root(4, 65535, b"raw");
        named[40..48].copy_from_slice(&0x2d870000002d23d7u64.to_le_bytes());
        put(&mut bytes, 0xfb3, named);
        assert_eq!(work(&bytes, 3).unwrap(), b"raw");
        let mut deleted = record(3, 5, 65535, 0);
        deleted[40..48].copy_from_slice(&legacy(0).to_le_bytes());
        put(&mut bytes, 0xfb4, deleted);
        assert!(files(&bytes, 3).unwrap().is_empty());
        deleted[47] |= 0x40;
        put(&mut bytes, 0xfb4, deleted);
        assert!(files(&bytes, 3).is_err());
    }

    #[test]
    fn deleted_names_count_against_mount_capacity() {
        let mut bytes = volume(0xfb);
        for s in [0xf9, 0xfa] {
            let other = volume(s);
            bytes[s*4096..s*4096+256].copy_from_slice(&other[s*4096..s*4096+256]);
        }
        for i in 0..30 {
            let mut tomb = record(3, 10 + i as u64, 65535, 0);
            tomb[40..48].copy_from_slice(&(1 + i as u64).to_le_bytes());
            put(&mut bytes, 0xf91 + i / 14 * 16 + i % 14, tomb);
            if i == 28 {
                assert!(files(&bytes, 3).unwrap().is_empty());
            }
        }
        assert!(files(&bytes, 3).is_err());
    }

    #[test]
    fn packbits_rejects_truncation_overflow_and_underflow() {
        for coded in [&[0x82][..], &[2, 1], &[0x83, 1], &[0x81, 1]] {
            assert!(unpack(coded, &mut Vec::new(), 3).is_err());
        }
    }
}
