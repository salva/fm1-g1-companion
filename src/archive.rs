use crate::{
    flash::{Inventory, Song, SIZE},
    music,
    project::RenderInput,
};
use anyhow::{bail, ensure, Context, Result};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    fs::File,
    io::{BufWriter, Read, Seek, Write},
    path::Path,
};
use zip::{write::SimpleFileOptions, ZipArchive, ZipWriter};

fn digest(data: &[u8]) -> String {
    format!("{:x}", Sha256::digest(data))
}

fn bounded(reader: impl Read, limit: usize) -> Result<Vec<u8>> {
    let mut data = Vec::new();
    reader.take(limit as u64 + 1).read_to_end(&mut data)?;
    ensure!(data.len() <= limit, "Archivo demasiado grande");
    Ok(data)
}

pub struct Image {
    pub bytes: Vec<u8>,
    pub manifest: Value,
    pub checked: bool,
}

fn verify_g1(image: &Image) -> Result<()> {
    let m = &image.manifest;
    ensure!(
        image.checked && m["source"] == "G1 USB-MIDI",
        "Se requiere una captura G1 verificada"
    );
    ensure!(image.bytes.len() == SIZE, "Tamaño de flash incorrecto");
    ensure!(
        m["sha256"] == digest(&image.bytes),
        "SHA-256 de flash incorrecto"
    );
    ensure!(
        m["map"] == 1 && m["protocol"] == 1,
        "Se requiere mapa 1 y protocolo 1"
    );
    ensure!(
        m["model"] == "FM-1"
            && m["firmware"] == "G1"
            && m["base"] == "H1@144e131"
            && m["version"] == "0.1.0"
            && m["identity"].as_str().is_some_and(|s| !s.is_empty()),
        "Se requiere FM-1 G1 0.1.0 con base H1@144e131 e identidad"
    );
    Ok(())
}

/// Offline only: the candidate cannot be sent or published by this API.
pub fn simulate(current: &Image, backup: &Image) -> Result<Value> {
    verify_g1(current)?;
    verify_g1(backup)?;
    ensure!(
        current.manifest["identity"] == backup.manifest["identity"],
        "Identidades de firmware distintas"
    );
    comparison(current, &backup.bytes)
}

fn comparison(current: &Image, target: &[u8]) -> Result<Value> {
    let before = Song::parse(&current.bytes)?;
    let mut candidate = current.bytes.clone();
    let mut sectors = Vec::new();
    let mut total = 0;
    for (i, (dest, src)) in candidate
        .chunks_exact_mut(4096)
        .zip(target.chunks_exact(4096))
        .enumerate()
    {
        if dest == src {
            continue;
        }
        let offset = i * 4096;
        let region = match offset {
            0xc8000..0xdc000 => "registro",
            0xde000..0xe0000 => "bucle_antiguo",
            0xfc000..0xfe000 => "estado",
            _ => bail!("Diferencia en sector protegido {offset:#07x}; simulación rechazada"),
        };
        let changed = dest.iter().zip(src).filter(|(a, b)| a != b).count();
        total += changed;
        sectors.push(json!({"region":region,"inicio":offset,"bytes":changed}));
        dest.copy_from_slice(src);
    }
    let after = Song::parse(&candidate)?;
    ensure!(candidate == target, "Resultado simulado incoherente");
    Ok(
        json!({"simulacion":true,"escritura":false,"actual":current.manifest["sha256"],
        "resultado":digest(&candidate),"sectores":sectors,"bytes_distintos":total,
        "antes":before.musical_info(),"despues":after.musical_info()}),
    )
}

/// UC43: only the report escapes. Never fall back to a full restore.
pub fn simulate_song(current: &Image, project: &Value) -> Result<Value> {
    song_report(current, project).map_err(|e| anyhow::anyhow!("No simulable: {e:#}"))
}

fn song_report(current: &Image, project: &Value) -> Result<Value> {
    verify_g1(current)?;
    let m = &current.manifest;
    ensure!(
        matches!(m["identity"].as_str(), Some("FM-1_471000100" | "FM-1_471")),
        "identidad de firmware incompatible con G1 0.1.0"
    );
    ensure!(
        m["schema"] == 1
            && m["size"] == SIZE
            && m["page_size"] == 256
            && m["session"].is_u64()
            && m["crc32"] == crc32fast::hash(&current.bytes),
        "metadatos o CRC de la copia previa G1 incorrectos"
    );
    let before = Song::parse(&current.bytes).context("selección inicial H1")?;
    let input = RenderInput::build(project).context("proyecto incompatible")?;
    let wanted = input.song()?;
    // Unknown/reserved bytes must come from the destination, not a donor.
    ensure!(
        project["h1"]["record"] == json!(before.combined()),
        "el H1LP/H1SG original del proyecto no coincide con el registro vigente"
    );
    for (i, (a, b)) in before.state().iter().zip(wanted.state()).enumerate() {
        ensure!(a == b || matches!(i, 12 | 13),
            "H1H1+{i}: el proyecto cambiaría un ajuste global o reservado (sólo se admiten tempo y swing)");
    }

    let selected = before.describe();
    let offset = |key: &str| -> Result<usize> {
        Ok(selected[key]["offset"]
            .as_u64()
            .context("falta ubicación H1")? as usize)
    };
    let state = offset("estado")?;
    let record = offset("registro")?;
    const SLOT: usize = 5 * 4096;
    let base = 0xc8000 + (record - 0xc8000) / SLOT * SLOT;
    let end = base + SLOT;
    // ring_start can erase other slots. Don't claim their contents survive.
    ensure!(
        current.bytes[0xc8000..base]
            .iter()
            .chain(&current.bytes[end..0xdc000])
            .all(|&b| b == 255),
        "hay otros segmentos no vacíos que el arranque H1 podría borrar"
    );
    let start = record + 256;
    let old_end = start + before.combined().len();
    let new_end = start + wanted.combined().len();
    ensure!(
        new_end <= end,
        "la revisión no cabe en el segmento H1LR vigente"
    );
    if new_end != old_end {
        ensure!(
            current.bytes[old_end..end].iter().all(|&b| b == 255),
            "redimensionar H1LR afectaría al relleno o a registros posteriores"
        );
    }

    // Replace in place: keep both winning sequences and all other records.
    let mut ram = current.bytes.clone();
    ram[start..old_end].fill(255);
    ram[start..new_end].copy_from_slice(wanted.combined());
    ram[record + 8..record + 12].copy_from_slice(&(wanted.combined().len() as u32).to_le_bytes());
    ram[record + 12..record + 16]
        .copy_from_slice(&crc32fast::hash(wanted.combined()).to_le_bytes());
    ram[state + 268..state + 270].copy_from_slice(&wanted.state()[12..14]);
    ram[state + 16..state + 20].copy_from_slice(&crc32fast::hash(wanted.state()).to_le_bytes());
    let header_crc = crc32fast::hash(&ram[state..state + 28]);
    ram[state + 28..state + 32].copy_from_slice(&header_crc.to_le_bytes());

    let after = Song::parse(&ram).context("relectura de la selección H1")?;
    let reread = after.describe();
    ensure!(
        ["estado", "registro"]
            .iter()
            .all(|&k| selected[k] == reread[k])
            && after.state() == wanted.state()
            && after.combined() == wanted.combined(),
        "la selección tras el arranque simulado no reproduce la revisión"
    );
    let mut report = comparison(current, &ram)?;
    report["alcance"] = json!("cancion");
    report["verificacion"] = json!("Selección A/B y H1LR releída en RAM; sin arranque físico");
    report["detalle_H1SG"] = json!({
        "secuenciador":before.song()[4..12]!=after.song()[4..12],
        "STEP":before.song()[12..2060]!=after.song()[12..2060],
        "capas":before.song()[2060..2316]!=after.song()[2060..2316],
        "SONG":before.song()[2316..]!=after.song()[2316..]
    });
    report["seleccion_antes"] =
        json!({"estado":selected["estado"],"registro":selected["registro"]});
    report["seleccion_releida"] = json!({"estado":reread["estado"],"registro":reread["registro"]});
    report["cambios"] = json!({
        "H1LP":before.loop_data()!=after.loop_data(), "H1SG":before.song()!=after.song(),
        "tempo":before.bpm()!=after.bpm(), "swing":before.state()[13]!=after.state()[13]
    });
    report["preservados"] = json!([
        "H1H1 salvo tempo y swing (incluidos bancos y FX globales)",
        "estado alternativo",
        "otros registros",
        "bucle antiguo",
        "calibración y zonas protegidas"
    ]);
    Ok(report)
}

impl Image {
    #[cfg(feature = "midir")]
    pub(crate) fn from_g1(bytes: Vec<u8>, mut manifest: Value) -> Self {
        manifest["schema"] = json!(1);
        manifest["source"] = json!("G1 USB-MIDI");
        manifest["sha256"] = json!(digest(&bytes));
        Self {
            bytes,
            manifest,
            checked: true,
        }
    }

    pub fn open(path: &Path) -> Result<Self> {
        let file =
            File::open(path).with_context(|| format!("No se puede abrir {}", path.display()))?;
        let (bytes, metadata, internal) = match path.extension().and_then(|e| e.to_str()) {
            Some("bin") => {
                let sidecar = path.with_extension("json");
                let meta = if sidecar.try_exists()? {
                    Some(bounded(File::open(sidecar)?, 65536)?)
                } else {
                    None
                };
                (bounded(file, SIZE)?, meta, false)
            }
            Some("zip") => {
                let mut zip = ZipArchive::new(file)?;
                let names: Vec<_> = zip
                    .file_names()
                    .filter(|n| n.ends_with(".bin"))
                    .map(str::to_owned)
                    .collect();
                ensure!(
                    names.len() == 1,
                    "El ZIP debe contener exactamente una imagen .bin"
                );
                let name = &names[0];
                let bytes = bounded(zip.by_name(name)?, SIZE)?;
                let internal = zip
                    .file_names()
                    .any(|n| n == "manifest.json" || n == "manifest.sha256");
                let sidecar = if internal {
                    "manifest.json".to_owned()
                } else {
                    format!("{}.json", name.strip_suffix(".bin").unwrap())
                };
                let meta = if zip.file_names().any(|n| n == sidecar) {
                    Some(bounded(zip.by_name(&sidecar)?, 65536)?)
                } else {
                    None
                };
                if internal {
                    let hash = bounded(zip.by_name("manifest.sha256")?, 64)?;
                    ensure!(
                        name == "flash.bin"
                            && digest(meta.as_ref().context("Falta manifiesto")?).as_bytes()
                                == hash,
                        "Manifiesto dañado"
                    );
                }
                (bytes, meta, internal)
            }
            _ => bail!("Usa una imagen .bin o un .zip de flash"),
        };
        ensure!(
            bytes.len() == SIZE,
            "Tamaño de flash incorrecto: {} bytes",
            bytes.len()
        );
        let hash = digest(&bytes);
        let checked = metadata.is_some();
        let mut manifest = json!({"schema":1,"size":SIZE,"sha256":hash,"source":"bin","source_sha256_matched":false});
        if let Some(raw) = metadata {
            let m: Value = serde_json::from_slice(&raw).context("Metadatos JSON incorrectos")?;
            ensure!(
                m["sha256"]
                    .as_str()
                    .is_some_and(|s| s.eq_ignore_ascii_case(&hash)),
                "SHA-256 no coincide con la imagen"
            );
            if internal {
                ensure!(
                    m["schema"] == 1 && m["size"] == SIZE,
                    "Manifiesto incompatible"
                );
                if m["source"] == "G1 USB-MIDI" {
                    ensure!(
                        m["crc32"] == crc32fast::hash(&bytes)
                            && m["protocol"] == 1
                            && m["page_size"] == 256
                            && m["session"].is_u64(),
                        "CRC o sesión G1 incorrectos"
                    );
                }
                manifest = m;
            } else {
                ensure!(
                    m["model"] == "FM-1",
                    "La copia de M-Flasher no identifica un FM-1"
                );
                manifest["source"] = json!("M-Flasher");
                manifest["source_sha256_matched"] = json!(true);
                for k in ["model", "firmware", "saved"] {
                    manifest[k] = m[k].clone();
                }
            }
        }
        Ok(Self {
            bytes,
            manifest,
            checked,
        })
    }

    pub fn import(&self, file: &mut File) -> Result<()> {
        let mut zip = ZipWriter::new(file);
        let metadata = serde_json::to_vec_pretty(&self.manifest)?;
        entry(&mut zip, "flash.bin", &self.bytes)?;
        entry(&mut zip, "manifest.json", &metadata)?;
        entry(&mut zip, "manifest.sha256", digest(&metadata).as_bytes())?;
        let output = zip.finish()?;
        output.sync_all()?;
        output.rewind()?;
        let mut saved = ZipArchive::new(output)?;
        for (name, expected) in [
            ("flash.bin", self.bytes.as_slice()),
            ("manifest.json", metadata.as_slice()),
            ("manifest.sha256", digest(&metadata).as_bytes()),
        ] {
            ensure!(
                bounded(saved.by_name(name)?, expected.len())? == expected,
                "La relectura de {name} no coincide"
            );
        }
        Ok(())
    }
}

fn entry(zip: &mut ZipWriter<&mut File>, name: &str, data: &[u8]) -> Result<()> {
    zip.start_file(name, SimpleFileOptions::default())?;
    zip.write_all(data)?;
    Ok(())
}

pub fn recover(image: &Image, id: &str, file: &mut File) -> Result<Value> {
    let (mut info, data, split) = Inventory::scan(&image.bytes)?.select(id)?;
    if info["completa"] == true {
        return extract(image, file);
    }
    info["flash_sha256"] = image.manifest["sha256"].clone();
    info["perfil"] = json!("H1@144e131");
    let mut zip = ZipWriter::new(file);
    let mut sums = String::new();
    let meta = serde_json::to_vec_pretty(&info)?;
    let mut files = vec![("registro.bin", data), ("registro.json", meta.as_slice())];
    if let Some(at) = split {
        files.extend([("loop.h1lp", &data[..at]), ("song.h1sg", &data[at..])]);
    }
    for (name, bytes) in files {
        entry(&mut zip, name, bytes)?;
        sums.push_str(&format!("{}  {name}\n", digest(bytes)));
    }
    entry(&mut zip, "SHA256SUMS", sums.as_bytes())?;
    zip.finish()?;
    Ok(info)
}

pub fn extract(image: &Image, file: &mut File) -> Result<Value> {
    let song = Song::parse(&image.bytes)?;
    let (arranged, notes) = music::midi(&song, true)?;
    let (raw, _) = music::midi(&song, false)?;
    let mut info = song.describe();
    info["completa"] = json!(true);
    info["perfil"] = json!("H1@144e131");
    info["flash_sha256"] = image.manifest["sha256"].clone();
    info["notas_midi"] = json!(notes);
    info["loop.syx"] = json!("Reconstruido a partir del bucle y los metadatos de la flash");
    info["midi"] =
        json!("Notas y capas sin timbres ni efectos H1. Los canales se reutilizan tras 15 pistas.");
    info["audio"] = json!({"motor":music::ENGINE,"master":1000,"segundos":song.frames() as f64/44100.0,"hz":44100,"bits":24});
    let mut zip = ZipWriter::new(file);
    let mut sums = String::new();
    let metadata = serde_json::to_vec_pretty(&info)?;
    let syx = music::sysex(&song);
    for (name, data) in [
        ("state.h1h1", song.state()),
        ("loop.h1lp", song.loop_data()),
        ("song.h1sg", song.song()),
        ("loop-song.bin", song.combined()),
        ("loop.syx", &syx),
        ("loop.mid", &raw),
        ("cancion.mid", &arranged),
        ("cancion.json", &metadata),
    ] {
        entry(&mut zip, name, data)?;
        sums.push_str(&format!("{}  {name}\n", digest(data)));
    }
    // WAV needs a seekable sink for its header. Stream the finalized file into the ZIP.
    let mut wav = tempfile::tempfile()?;
    music::wav(&song, BufWriter::new(&mut wav))?;
    wav.rewind()?;
    zip.start_file("cancion.wav", SimpleFileOptions::default())?;
    let mut hasher = Sha256::new();
    let mut buf = [0; 65536];
    loop {
        let n = wav.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        zip.write_all(&buf[..n])?;
    }
    sums.push_str(&format!("{:x}  cancion.wav\n", hasher.finalize()));
    entry(&mut zip, "SHA256SUMS", sums.as_bytes())?;
    zip.finish()?;
    Ok(info)
}
