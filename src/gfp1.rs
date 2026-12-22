//! Read-only G1FS profiles 1 and 2. Follow app/g1fs.h and the offline preflight:
//! accept torn appends and identical GC copies, never repair pending erases.
use anyhow::{bail, ensure, Context, Result};
use crc32fast::{hash, Hasher};
use std::collections::{BTreeMap, BTreeSet};

const PAYLOAD: usize = 232;
const MAX_FILE: usize = 24576;
const VOLUME: u32 = u32::from_le_bytes(*b"GFP1");
const GFP2: u32 = u32::from_le_bytes(*b"GFP2");
const CAT: u64 = 0xdc70001cf314043;
const MAPPED: u64 = 1 << 63;
const DIRECT: [u64; 5] = [
    0x35300000415824d, // mixed.sm
    0x353000013355484, // drums.sm
    0xc201338f514542,  // buttons.bc
    0xc2512413381494,  // transprt.bc
    0xc200064324c3d0,  // policy.bc
];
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

fn entry(p: &[u8], c4: bool) -> Result<u64> {
    ensure!(short(p, 16) == 0, "Ordinal de raíz inválido");
    let key = short(p, 18);
    if !c4 && key < 64 {
        return Ok(legacy(key as u32));
    }
    let name = id(p, 40);
    ensure!(key == 65535 && name >> 62 == 0, "Nombre GFP1 inválido");
    check_name(name)?;
    if c4 {
        if let Some(role) = (0..35).map(legacy).find(|n| n & NAME == name & NAME) {
            ensure!(name == role, "Atributos de rol GFP2 inválidos");
        }
        ensure!(
            name & NAME != CAT || (name == CAT && p[4] == 2),
            "Raíz de catálogo inválida"
        );
    }
    Ok(name)
}

fn check_name(name: u64) -> Result<()> {
    ensure!(name & 63 != 0, "Nombre G1FS inválido");
    for i in [1, 2, 3, 4, 5, 6, 7, 9] {
        ensure!(
            name >> (6 * i) & 63 == 0 || name >> (6 * i - 6) & 63 != 0,
            "Relleno G1FS inválido"
        );
    }
    Ok(())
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
fn page_crc(page: &[u8], seed: u32) -> u32 {
    let mut crc = Hasher::new_with_initial(seed);
    crc.update(&page[..20]);
    crc.update(&[0; 4]);
    crc.update(&page[24..256]);
    crc.finalize()
}

// Firmware quarantines interrupted first-use headers if the rest
// of the sector is erased and the programmed prefix matches exactly.
fn torn_header(sector: &[u8], physical: usize, seed: u32) -> bool {
    if sector[0] != b'G' || !blank(&sector[28..]) {
        return false;
    }
    let mut expected = [255; 256];
    expected[..4].copy_from_slice(b"G1FS");
    expected[4..8].copy_from_slice(&seed.to_le_bytes());
    expected[8..16].copy_from_slice(&sector[8..16]);
    expected[16..20].fill(0);
    expected[24..28].copy_from_slice(&(physical as u32).to_le_bytes());
    let crc = page_crc(&expected, seed);
    expected[20..24].copy_from_slice(&crc.to_le_bytes());
    let prefix = sector
        .iter()
        .zip(&expected)
        .take_while(|(a, b)| a == b)
        .count();
    blank(&sector[prefix..])
}

fn advance(x: u16) -> u16 {
    (x << 1) ^ if x & 0x8000 != 0 { 0x1021 } else { 0 }
}

// fm1pkg_make.sfc starts a new stream every 32 bytes relative to the SDK area.
fn sdk_map(data: &mut [u8], address: usize) {
    debug_assert_eq!(address % 32, 0);
    for (i, block) in data.chunks_mut(32).enumerate() {
        let mut key = 0x980f ^ ((address - 0x4000 + i * 32) >> 2) as u16;
        for b in block {
            *b ^= key as u8;
            key = advance(key);
        }
    }
}

fn sdk_crc(data: &[u8]) -> u16 {
    let mut crc = 0u16;
    for &b in data {
        crc ^= u16::from(b) << 8;
        for _ in 0..8 {
            crc = advance(crc);
        }
    }
    crc
}

fn gfx_crc(data: &[u8]) -> u32 {
    let mut crc = Hasher::new();
    crc.update(&data[..16]);
    crc.update(&data[20..]);
    crc.finalize()
}

// Mirror fs_extent_mount: the journal floor must follow a complete mounted
// volume, not merely a plausible length or a DRW1 string inside a file.
fn check_extents(data: &[u8], c4: bool) -> Result<Vec<u64>> {
    ensure!(
        data.len() >= 20
            && data.len() % 4 == 0
            && data.starts_with(if c4 { b"G1FSGFX2" } else { b"G1FSGFX1" })
            && word(data, 12) as usize == data.len()
            && word(data, 16) == gfx_crc(data),
        "Cabecera o CRC GFX1 inválido"
    );
    let count = word(data, 8) as usize;
    ensure!(
        (1..=64).contains(&count) && count <= (data.len() - 20) / 24,
        "Directorio GFX1 inválido"
    );
    let mut at = 20 + count * 24;
    let mut names = Vec::with_capacity(count + 21);
    let reserved = if c4 { 35 } else { 64 };
    for e in data[20..at].chunks_exact(24) {
        let flags = id(e, 0);
        let name = flags & NAME;
        check_name(name)?;
        ensure!(
            flags >> 62 == 1
                && names.last().is_none_or(|&prev| name > prev & NAME)
                && (!c4 || name != CAT)
                && !(0..reserved).any(|k| legacy(k) & NAME == name),
            "Nombre GFX inválido"
        );
        names.push(if c4 { flags } else { name });
        let stored = word(e, 12) as usize;
        let size = word(e, 16) as usize;
        ensure!(
            word(e, 8) as usize == at && stored > 0 && size > 0 && stored <= data.len() - at,
            "Extensión GFX1 inválida"
        );
        let payload = &data[at..at + stored];
        let mut decoded = Vec::new();
        let logical = if flags & COMPRESSED != 0 {
            // Grow only from actual tokens, never from an untrusted logical size.
            decode(payload, &mut decoded, size, c4)?;
            &decoded[..]
        } else {
            payload
        };
        ensure!(
            logical.len() == size && hash(logical) == word(e, 20),
            "Archivo GFX1 inválido"
        );
        let end = at + stored;
        at = end.next_multiple_of(4);
        ensure!(
            data[end..at].iter().all(|&b| b == 0),
            "Relleno GFX1 inválido"
        );
    }
    let suffix = &data[at..];
    if c4 {
        ensure!(suffix.is_empty(), "Datos sobrantes GFX2");
        return Ok(names);
    }
    let used = 192 + count; // 21 names, 21 parents, 3 journal classes, file parents
    ensure!(
        suffix.len() == 4 + used.next_multiple_of(4) && suffix.starts_with(b"DRW1"),
        "Falta DRW1"
    );
    let drawers = &suffix[4..];
    for i in 0..21 {
        let name = id(drawers, i * 8);
        check_name(name)?;
        ensure!(
            name >> 48 == 0
                && !names.contains(&name)
                && drawers[168 + i] == if i < 4 { 0 } else { 4 },
            "Cajón DRW1 inválido"
        );
        names.push(name);
    }
    ensure!(
        drawers[189..used].iter().all(|n| (1..=21).contains(n))
            && drawers[used..].iter().all(|&b| b == 0),
        "Tabla DRW1 inválida"
    );
    Ok(names)
}

// The first two 32-byte JLFS entries give the compact application length,
// independent of which GFP1 sectors have been opened.
fn dynamic_first(bytes: &[u8]) -> Result<(usize, Option<Vec<u64>>)> {
    let mut header = [0; 64];
    header.copy_from_slice(bytes.get(0x4000..0x4040).context("Falta JLFS")?);
    sdk_map(&mut header, 0x4000);
    for entry in header.chunks_exact(32) {
        ensure!(
            short(entry, 0) == usize::from(sdk_crc(&entry[2..])),
            "CRC JLFS incorrecto"
        );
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
    let app_end = 0x4120 + n;
    let sdk_end = app_end + 1102;
    let mut first = sdk_end.div_ceil(4096);
    ensure!(
        first <= 0x93 && n >= 8 && sdk_end <= bytes.len(),
        "Límites SDK inválidos"
    );
    let block = (app_end - 8) & !31;
    let mut tail = bytes[block..app_end].to_vec();
    sdk_map(&mut tail, block);
    let c4 = tail.ends_with(b"G1CAT001");
    let mut mapped = None;
    ensure!(
        (c4 || tail.ends_with(b"G1KERN01")) == (first < 0x50),
        "Marcador G1K4 inválido"
    );
    if first < 0x50 {
        ensure!(
            word(&header, 4) == 0x02000120
                && header[12..16] == [0x83, 255, 0, 0]
                && header[44..48] == [0x82, 255, 0, 0],
            "Entradas JLFS G1K4 inválidas"
        );
        let start = sdk_end.next_multiple_of(32);
        let area = bytes.get(start..0x93000).context("Falta el volumen GFX1")?;
        ensure!(blank(&bytes[sdk_end..start]), "Relleno SDK no borrado");
        let mut head = area.get(..20).context("Falta cabecera GFX1")?.to_vec();
        sdk_map(&mut head, start);
        let total = word(&head, 12) as usize;
        let mut volume = area
            .get(..total)
            .context("Longitud GFX1 inválida")?
            .to_vec();
        sdk_map(&mut volume, start);
        let names = check_extents(&volume, c4)?;
        mapped = c4.then_some(names);
        first = (start + total).div_ceil(4096);
    }
    ensure!((0x50..=0x93).contains(&first), "Inicio GFP1 inválido");
    Ok((first, mapped))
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

fn decode(mut coded: &[u8], out: &mut Vec<u8>, end: usize, c4: bool) -> Result<()> {
    if !c4 {
        return unpack(coded, out, end);
    }
    // History is local to this extent or fragment, even when appending.
    let start = out.len();
    let mut flags = 0;
    while out.len() < end {
        let (&group, rest) = coded.split_first().context("Faltan indicadores LZSS")?;
        flags = group;
        coded = rest;
        for _ in 0..8 {
            if flags & 1 == 0 {
                let (&b, rest) = coded.split_first().context("Literal LZSS incompleto")?;
                out.push(b);
                coded = rest;
            } else {
                let (pair, rest) = coded.split_at_checked(2).context("Par LZSS incompleto")?;
                coded = rest;
                let token = short(pair, 0);
                let distance = (token & 4095) + 1;
                let len = (token >> 12) + 3;
                ensure!(
                    distance <= 2048 && distance <= out.len() - start && len <= end - out.len(),
                    "Referencia LZSS inválida"
                );
                for _ in 0..len {
                    out.push(out[out.len() - distance]);
                }
            }
            flags >>= 1;
            if out.len() == end {
                break;
            }
        }
    }
    ensure!(flags == 0 && coded.is_empty(), "Final LZSS inválido");
    Ok(())
}

type Fragments<'a> = BTreeMap<u64, Vec<&'a [u8]>>;

fn read_file(flags: u64, root: &[u8], fragments: &Fragments, c4: bool) -> Result<Vec<u8>> {
    let parts = usize::from(root[32]);
    let size = word(root, 24) as usize;
    ensure!(
        parts <= 15 && short(root, 6) == 64 + 11 * parts && size <= MAX_FILE,
        "Raíz GFP1 inválida"
    );
    let mut out = Vec::with_capacity(size);
    let catalogue = c4 && flags == CAT;
    ensure!(!catalogue || parts == 13, "Catálogo incompleto");
    let mut leaves = BTreeSet::new();
    for desc in root[88..].chunks_exact(11).take(parts) {
        let n = short(desc, 8);
        let count = usize::from(desc[10]);
        let end = out.len() + n;
        if catalogue {
            ensure!(
                n == 221 && count == 1 && leaves.insert(id(desc, 0)),
                "Fragmento de catálogo inválido"
            );
        }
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
            decode(&coded, &mut out, end, c4)?;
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

// Build the exact set of required references, including the absent role
// bindings. Removing each once checks both uniqueness and completeness.
fn check_catalogue(data: &[u8], mapped: &[u64], journal: &[u64]) -> Result<()> {
    ensure!(data.len() == 169 * 17, "Tamaño de catálogo inválido");
    let mut required = BTreeMap::new();
    for (i, &entry) in mapped.iter().enumerate() {
        required.insert(MAPPED | (i as u64 + 1), entry & !NAME);
    }
    ensure!(journal.contains(&legacy(0)), "Falta el trabajo GFP2");
    for entry in (0..35).map(legacy).chain(journal.iter().copied()) {
        required.insert((entry & NAME) + 1, entry & !NAME);
    }
    let mut visible = BTreeSet::new();
    for (i, row) in data.chunks_exact(17).enumerate() {
        let entry = id(row, 0);
        let mut parent = usize::from(row[8]);
        let reference = id(row, 9);
        if entry == 0 {
            ensure!(
                parent == 0 && reference == 0,
                "Fila de catálogo vacía inválida"
            );
            continue;
        }
        check_name(entry)?;
        let key = entry & NAME;
        ensure!(
            key != CAT && visible.insert(key),
            "Nombre de catálogo reservado o repetido"
        );
        if i < 41 {
            ensure!(
                entry >> 48 == 0 && reference == 0,
                "Cajón de catálogo inválido"
            );
        } else {
            ensure!(
                !DIRECT.contains(&key) || entry & COMPRESSED == 0,
                "Archivo directo comprimido"
            );
            ensure!(
                required.remove(&reference) == Some(entry & !NAME),
                "Referencia o atributos de catálogo inválidos"
            );
        }
        let mut depth = 0;
        while parent != 0 {
            depth += 1;
            ensure!(
                parent <= 41 && depth <= 41,
                "Padre inválido o ciclo en catálogo"
            );
            let at = (parent - 1) * 17;
            ensure!(id(data, at) != 0, "Cajón padre ausente");
            parent = usize::from(data[at + 8]);
        }
    }
    ensure!(required.is_empty(), "Catálogo incompleto");
    Ok(())
}

/// Return every live, verified file, including shared projects and raw settings/samples.
pub fn files(bytes: &[u8], map: u64) -> Result<BTreeMap<u32, Vec<u8>>> {
    ensure!(
        bytes.len() == crate::flash::SIZE,
        "Se esperaba una flash FM-1 de 1 MiB"
    );
    let (first, mapped) = if map == 4 {
        dynamic_first(bytes)?
    } else {
        (0, None)
    };
    let c4 = mapped.is_some();
    let seed = if c4 { GFP2 } else { VOLUME };
    let original = 0xa3..0xc8;
    let sectors: Vec<usize> = match map {
        2 => original.collect(),
        // Keep logical sector numbers stable for existing reclaim records.
        3 => original
            .chain(0x97..0xa3)
            .chain(0xc8..0xe0)
            .chain(0xe5..0xfc)
            .collect(),
        4 => (first..0xe0).chain(0xe5..0xff).collect(),
        _ => bail!("Mapa G1 no compatible: {map}"),
    };
    let mut epochs = vec![0; sectors.len()];
    let mut reclaim: Option<(usize, &[u8])> = None;
    let mut roots: BTreeMap<u64, &[u8]> = BTreeMap::new();
    let mut fragments = Fragments::new();
    let mut high = 0;
    for (s, &physical) in sectors.iter().enumerate() {
        let sector = &bytes[physical * 4096..(physical + 1) * 4096];
        // Map 3 extensions can still contain unrelated panel/radio records.
        let ours = sector.starts_with(b"G1FS") && word(sector, 4) == seed;
        if blank(sector) || (map == 3 && s >= 37 && !ours) {
            continue;
        }
        ensure!(
            blank(&sector[3840..]),
            "Página reservada GFP1 ocupada: {physical:#x}"
        );
        if !ours
            || word(sector, 24) != physical as u32
            || page_crc(sector, seed) != word(sector, 20)
        {
            ensure!(
                torn_header(sector, physical, seed),
                "Sector GFP1 inválido: {physical:#x}"
            );
            continue;
        }
        let epoch = id(sector, 8);
        epochs[s] = epoch;
        high = high.max(epoch);
        for page in sector[256..3840].chunks_exact(256) {
            if blank(page) {
                continue;
            }
            if page_crc(page, seed) != word(page, 20) {
                ensure!(
                    !c4 || page_crc(page, VOLUME) != word(page, 20),
                    "Página GFP1 en GFP2"
                );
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
                    let key = entry(page, c4)? & NAME;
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
    if let Some(entries) = &mapped {
        ensure!(roots.contains_key(&CAT), "Falta el catálogo GFP2");
        ensure!(
            entries.iter().all(|n| !roots.contains_key(&(n & NAME))),
            "Colisión GFX2/GFP2"
        );
    }
    ensure!(
        roots.len() - app_slots <= 29 + usize::from(c4),
        "Demasiados nombres GFP1"
    );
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
    let mut journal = Vec::new();
    let mut catalogue = None;
    for (key, root) in roots {
        if root[4] == 2 {
            let flags = entry(root, c4)?;
            let data = read_file(flags, root, &fragments, c4)
                .with_context(|| format!("Archivo GFP1 {key} inválido"))?;
            if c4 && key == CAT {
                catalogue = Some(data);
                continue;
            }
            journal.push(flags);
            // Only project-facing API slots are numeric. Validate even files
            // outside that API; never truncate a name to get a slot.
            if let Some(slot) = (0..64).find(|&k| legacy(k) & NAME == key) {
                live.insert(slot, data);
            }
        }
    }
    if let Some(entries) = mapped {
        check_catalogue(
            &catalogue.context("Catálogo GFP2 borrado")?,
            &entries,
            &journal,
        )?;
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
        let crc = page_crc(&data, VOLUME);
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

    fn kernel(n: usize, total: usize) -> (Vec<u8>, usize) {
        let end = 0x4120 + n;
        let start = (end + 1102).next_multiple_of(32);
        let first = (start + total).div_ceil(4096);
        let mut bytes = volume(first);
        let mut empty = record(2, 2, 33, 64);
        empty[24..33].fill(0);
        put(&mut bytes, first * 16 + 1, empty);
        let h = &mut bytes[0x4000..0x4040];
        h[4..8].copy_from_slice(&0x02000120u32.to_le_bytes());
        h[12..16].copy_from_slice(&[0x83, 255, 0, 0]);
        h[44..48].copy_from_slice(&[0x82, 255, 0, 0]);
        h[8..12].copy_from_slice(&(0x120 + n as u32 + 383).to_le_bytes());
        h[16..30].copy_from_slice(b"app_area_head\0");
        h[36..40].copy_from_slice(&0x120u32.to_le_bytes());
        h[40..44].copy_from_slice(&(n as u32).to_le_bytes());
        h[48..56].copy_from_slice(b"app.bin\0");
        for e in h.chunks_exact_mut(32) {
            let crc = sdk_crc(&e[2..]);
            e[..2].copy_from_slice(&crc.to_le_bytes());
        }
        bytes[end - 8..end].copy_from_slice(b"G1KERN01");
        sdk_map(&mut bytes[0x4000..end + 1102], 0x4000);
        let gfx = &mut bytes[start..start + total];
        gfx.fill(0);
        gfx[..8].copy_from_slice(b"G1FSGFX1");
        gfx[8] = 1;
        gfx[12..16].copy_from_slice(&(total as u32).to_le_bytes());
        gfx[20..28].copy_from_slice(&((1u64 << 62) | 22).to_le_bytes());
        gfx[28] = 44;
        let drw = total - 200;
        let size = (drw - 44) as u32;
        gfx[32..36].copy_from_slice(&size.to_le_bytes());
        gfx[36..40].copy_from_slice(&size.to_le_bytes());
        let crc = hash(&gfx[44..drw]);
        gfx[40..44].copy_from_slice(&crc.to_le_bytes());
        gfx[drw..drw + 4].copy_from_slice(b"DRW1");
        for i in 0..21 {
            gfx[drw + 4 + 8 * i] = i as u8 + 1;
        }
        gfx[drw + 176..drw + 193].fill(4);
        gfx[drw + 193..drw + 197].fill(1);
        let crc = gfx_crc(gfx);
        gfx[16..20].copy_from_slice(&crc.to_le_bytes());
        sdk_map(gfx, start);
        (bytes, start)
    }

    #[test]
    fn interrupted_sector_opens_never_hide_records() {
        let (mut bytes, _) = kernel(0x49a84, 8192);
        for n in 1..28 {
            let physical = 0x50 + n;
            let mut h = [255; 256];
            h[..8].copy_from_slice(b"G1FSGFP1");
            h[8..16].copy_from_slice(&(n as u64).to_le_bytes());
            h[16..20].fill(0);
            h[24..28].copy_from_slice(&(physical as u32).to_le_bytes());
            let crc = page_crc(&h, VOLUME);
            h[20..24].copy_from_slice(&crc.to_le_bytes());
            let off = physical * 4096;
            bytes[off..off + n].copy_from_slice(&h[..n]);
        }
        assert!(files(&bytes, 4).is_ok());
        bytes[0x51100] = 0;
        assert!(files(&bytes, 4).is_err());
    }

    #[test]
    fn kernel_relocates_at_sdk_address_and_rounds_only_after_drawers() {
        for (n, total, first) in [
            (0x49a84, 8192, 0x50),
            (0x4aa84, 8192, 0x51),
            (0x4aa88, 8196, 0x52),
            (0x4aa84, 0x44000, 0x93),
        ] {
            let (bytes, start) = kernel(n, total);
            assert_eq!(dynamic_first(&bytes).unwrap().0, first);
            assert!(files(&bytes, 4).unwrap()[&33].is_empty());
            if n == 0x4aa84 {
                // fm1pkg_make.sfc vectors; the final marker straddles two blocks.
                assert_eq!(
                    &bytes[0x4eba4 - 8..0x4eba4],
                    &[94, 34, 109, 9, 181, 161, 238, 172]
                );
                assert_eq!(start, 0x4f000);
                assert_eq!(
                    &bytes[start..start + 8],
                    &[72, 14, 56, 142, 220, 81, 87, 14]
                );
            }
        }
    }

    #[test]
    fn kernel_rejects_bad_boundaries_marker_gap_and_mapped_data() {
        for (n, total) in [(0x49a84, 4096), (0x4aa84, 0x44004), (0x4aa94, 4096)] {
            assert!(files(&kernel(n, total).0, 4).is_err());
        }
        let (mut bytes, start) = kernel(0x4aa84, 4096);
        for pos in [
            0x4eba4 - 8,
            0x4eba4 - 1,
            start - 14,
            start - 1,
            start,
            start + 16,
            start + 4095,
        ] {
            bytes[pos] ^= 1;
            assert!(files(&bytes, 4).is_err(), "{pos:#x}");
            bytes[pos] ^= 1;
        }
        bytes[start + 12..start + 16].fill(255);
        assert!(files(&bytes, 4).is_err());
    }

    #[test]
    fn kernel_rejects_resealed_bad_extents_and_drawers() {
        let (mut bytes, start) = kernel(0x4aa84, 4096);
        let drw = 4096 - 200;
        for pos in [
            8,
            12,
            27,
            28,
            32,
            36,
            40,
            44,
            drw,
            drw + 172,
            drw + 196,
            drw + 199,
        ] {
            let gfx = &mut bytes[start..start + 4096];
            sdk_map(gfx, start);
            let mask = if pos == 27 { 0x40 } else { 1 };
            gfx[pos] ^= mask;
            let crc = gfx_crc(gfx);
            gfx[16..20].copy_from_slice(&crc.to_le_bytes());
            sdk_map(gfx, start);
            assert!(files(&bytes, 4).is_err(), "{pos:#x}");
            bytes[start + pos] ^= mask;
        }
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
            bytes[s * 4096..s * 4096 + 256].copy_from_slice(&other[s * 4096..s * 4096 + 256]);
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

    #[test]
    fn c4_lzss_vectors_and_history_boundary() {
        for (coded, expected) in [
            (&b"\0\0abc"[..], &b"\0abc"[..]),
            (b"\x04ab\x01\x30", b"abababab"),
            (b"\x02x\0\xf0", &[b'x'; 19]),
        ] {
            let mut out = Vec::new();
            decode(coded, &mut out, expected.len(), true).unwrap();
            assert_eq!(out, expected);
        }
        for (coded, size) in [
            (&b"\x01\0\0"[..], 3),
            (b"\x80a", 1),
            (b"\0ab", 1),
            (b"\x02x\0", 4),
            (b"\x02x\0\xf0", 18),
        ] {
            assert!(decode(coded, &mut vec![1], size + 1, true).is_err());
        }
        let mut coded = vec![0; 256 * 9];
        coded.extend_from_slice(&[2, 1, 255, 7]); // distance 2048
        decode(&coded, &mut Vec::new(), 2052, true).unwrap();
        coded[256 * 9 + 2..].copy_from_slice(&[0, 8]);
        assert!(decode(&coded, &mut Vec::new(), 2052, true).is_err());
    }

    fn row(data: &mut [u8], index: usize, name: u64, parent: u8, reference: u64) {
        let r = &mut data[(index - 1) * 17..index * 17];
        r[..8].copy_from_slice(&name.to_le_bytes());
        r[8] = parent;
        r[9..].copy_from_slice(&reference.to_le_bytes());
    }

    fn directory() -> Vec<u8> {
        let mut data = vec![0; 13 * 221];
        row(&mut data, 1, 2, 41, 0);
        row(&mut data, 41, 3, 0, 0);
        for k in 0..35 {
            // Swap visible work and slot 1; only work has a backing file.
            let visible = if k < 2 { 1 - k } else { k };
            row(
                &mut data,
                42 + k as usize,
                legacy(visible),
                1,
                (legacy(k) & NAME) + 1,
            );
        }
        row(&mut data, 169, (5 << 60) | 4, 41, MAPPED | 1);
        data
    }

    #[test]
    fn c4_graph_requires_every_binding_and_only_live_nonroles() {
        let mapped = [(5 << 60) | 1];
        let work = [legacy(0)];
        let mut data = directory();
        check_catalogue(&data, &mapped, &work).unwrap();
        assert!(check_catalogue(&data, &mapped, &[]).is_err());
        let journal = [legacy(0), NAME];
        assert!(check_catalogue(&data, &mapped, &journal).is_err());
        row(&mut data, 120, 5, 0, NAME + 1);
        check_catalogue(&data, &mapped, &journal).unwrap();
        assert!(check_catalogue(&data, &mapped, &work).is_err());
        for (index, name, parent, reference) in [
            (41, 3, 1, 0),
            (41, 0, 0, 0),
            (41, 3, 42, 0),
            (2, 0, 1, 0),
            (2, 6, 0, 6),
            (2, 1 << 48 | 6, 0, 0),
            (43, 0, 0, 0),
            (76, 0, 0, 0),
            (75, legacy(33) | COMPRESSED, 0, legacy(33) + 1),
            (43, 6, 1, (legacy(1) & NAME) + 1),
            (119, 6, 0, 0),
            (119, 6, 0, NAME + 1),
            (120, CAT, 0, NAME + 1),
            (120, 4, 0, NAME + 1),
            (169, 0, 0, 0),
            (169, mapped[0], 0, MAPPED | 2),
            (169, mapped[0] ^ COMPRESSED, 0, MAPPED | 1),
        ] {
            let mut bad = data.clone();
            row(&mut bad, index, name, parent, reference);
            assert!(
                check_catalogue(&bad, &mapped, &journal).is_err(),
                "{index} {name:x}"
            );
        }
    }

    fn put2(bytes: &mut [u8], page: usize, mut data: [u8; 256]) {
        let crc = page_crc(&data, GFP2);
        data[20..24].copy_from_slice(&crc.to_le_bytes());
        bytes[256 * page..256 * (page + 1)].copy_from_slice(&data);
    }

    fn c4_image(data: &[u8]) -> Vec<u8> {
        let (mut bytes, start) = kernel(0x4aa84, 4096);
        let end = 0x4120 + 0x4aa84;
        for (b, (old, new)) in bytes[end - 8..end]
            .iter_mut()
            .zip(b"G1KERN01".iter().zip(b"G1CAT001"))
        {
            *b ^= old ^ new;
        }
        bytes[start..].fill(255);
        // Independent tests/c4_vectors.py GFX and sector header.
        let gfx = &mut bytes[start..start + 52];
        gfx.copy_from_slice(
            b"G1FSGFX2\x01\0\0\0\x34\0\0\0\x29\x3c\xbb\x99\
            \x01\0\0\0\0\0\0\x50\x2c\0\0\0\x05\0\0\0\x08\0\0\0\xe8\x0f\x83\x52\
            \x04ab\x01\x30\0\0\0",
        );
        sdk_map(gfx, start);
        let mut h = [255; 256];
        h[..28].copy_from_slice(b"G1FSGFP2\x01\0\0\0\0\0\0\0\0\0\0\0\x44\x52\x2d\x5f\x71\0\0\0");
        bytes[0x71000..0x71100].copy_from_slice(&h);
        h[24] = 0x72;
        put2(&mut bytes, 0x720, h);
        let mut part = record(1, 2, 65535, 5);
        part[24..29].copy_from_slice(b"\x04ab\x01\x30");
        put2(&mut bytes, 0x721, part);
        let mut work = root(3, 65535, b"abababab");
        work[40..48].copy_from_slice(&legacy(0).to_le_bytes());
        put2(&mut bytes, 0x722, work);
        let mut cat = root(17, 65535, data);
        cat[6] = 64 + 13 * 11;
        cat[32] = 13;
        cat[40..48].copy_from_slice(&CAT.to_le_bytes());
        for (i, chunk) in data.chunks_exact(221).enumerate() {
            let seq = i as u64 + 4;
            let mut leaf = record(1, seq, 65535, 221);
            leaf[24..245].copy_from_slice(chunk);
            put2(&mut bytes, 0x711 + i, leaf);
            let at = 88 + 11 * i;
            cat[at..at + 8].copy_from_slice(&seq.to_le_bytes());
            cat[at + 8..at + 11].copy_from_slice(&[221, 0, 1]);
        }
        put2(&mut bytes, 0x71e, cat);
        bytes
    }

    #[test]
    fn c4_sparse_catalogue_uses_backing_roles_and_rejects_malformed_updates() {
        let mut data = directory();
        let bytes = c4_image(&data);
        assert_eq!(
            files(&bytes, 4).unwrap(),
            BTreeMap::from([(0, b"abababab".to_vec())])
        );
        row(&mut data, 43, 0, 0, 0);
        assert!(files(&c4_image(&data), 4).is_err());
        for page in [0x710, 0x711, 0x71e, 0x721, 0x722] {
            let mut bad = bytes.clone();
            bad[page * 256 + 20] ^= 1;
            assert!(files(&bad, 4).is_err());
        }
        for (page, offset, mask) in [
            (0x71e, 47, 0x10),
            (0x71e, 28, 1),
            (0x71e, 99, 1),
            (0x722, 47, 0x20),
            (0x722, 28, 1),
            (0x721, 24, 0x80),
        ] {
            let mut bad = bytes.clone();
            let mut p: [u8; 256] = bad[page * 256..(page + 1) * 256].try_into().unwrap();
            p[offset] ^= mask;
            if page == 0x721 {
                put2(&mut bad, page, p);
            } else {
                p[8] = 18;
                put2(&mut bad, 0x723, p);
            }
            assert!(files(&bad, 4).is_err(), "{page:x} {offset}");
        }
        let mut bad = bytes.clone();
        put2(&mut bad, 0x723, record(3, 18, 1, 0));
        assert!(files(&bad, 4).is_err());
        let mut deleted = record(3, 18, 65535, 0);
        deleted[40..48].copy_from_slice(&legacy(1).to_le_bytes());
        put2(&mut bad, 0x723, deleted);
        assert!(files(&bad, 4).is_ok());
        put(&mut bad, 0x723, deleted);
        assert!(files(&bad, 4).is_err());
        for (key, valid) in [(CAT, false), (legacy(34), false), (legacy(35), true)] {
            let mut image = bytes.clone();
            let gfx = &mut image[0x4f000..0x4f034];
            sdk_map(gfx, 0x4f000);
            gfx[20..28].copy_from_slice(&((5 << 60) | (key & NAME)).to_le_bytes());
            let crc = gfx_crc(gfx);
            gfx[16..20].copy_from_slice(&crc.to_le_bytes());
            sdk_map(gfx, 0x4f000);
            assert_eq!(files(&image, 4).is_ok(), valid);
        }
        for pos in [7, 27, 40, 44, 51] {
            let mut bad = bytes.clone();
            let gfx = &mut bad[0x4f000..0x4f034];
            sdk_map(gfx, 0x4f000);
            gfx[pos] ^= 1;
            let crc = gfx_crc(gfx);
            gfx[16..20].copy_from_slice(&crc.to_le_bytes());
            sdk_map(gfx, 0x4f000);
            assert!(files(&bad, 4).is_err(), "{pos}");
        }
    }
}
