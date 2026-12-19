use crate::{
    flash::{Inventory, Song, SIZE},
    music,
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

/// Offline only: the candidate cannot be sent or published by this API.
pub fn simulate(current: &Image, backup: &Image) -> Result<Value> {
    for image in [current, backup] {
        let m = &image.manifest;
        ensure!(
            image.checked
                && image.bytes.len() == SIZE
                && m["sha256"] == digest(&image.bytes)
                && m["source"] == "G1 USB-MIDI"
                && m["model"] == "FM-1"
                && m["firmware"] == "G1"
                && m["base"] == "H1@144e131"
                && m["map"] == 1
                && m["protocol"] == 1
                && m["version"] == "0.1.0"
                && m["identity"].as_str().is_some_and(|s| !s.is_empty()),
            "Se requieren dos capturas verificadas G1 0.1.0 del mapa 1"
        );
    }
    ensure!(
        current.manifest["identity"] == backup.manifest["identity"],
        "Identidades de dispositivo distintas"
    );
    let before = Song::parse(&current.bytes)?;
    let mut candidate = current.bytes.clone();
    let mut sectors = Vec::new();
    let mut total = 0;
    for (i, (dest, src)) in candidate
        .chunks_exact_mut(4096)
        .zip(backup.bytes.chunks_exact(4096))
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
    ensure!(candidate == backup.bytes, "Resultado simulado incoherente");
    Ok(
        json!({"simulacion":true,"escritura":false,"actual":current.manifest["sha256"],
        "resultado":digest(&candidate),"sectores":sectors,"bytes_distintos":total,
        "antes":before.musical_info(),"despues":after.musical_info()}),
    )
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
