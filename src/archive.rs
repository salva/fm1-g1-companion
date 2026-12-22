use crate::{
    flash::{Song, SIZE},
    gfp1, music,
};
use anyhow::{ensure, Context, Result};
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

impl Image {
    fn verified_map(&self) -> Result<u64> {
        let m = &self.manifest;
        crate::g1::validate_info(m)?;
        ensure!(
            self.checked && m["schema"] == 1 && m["source"] == "G1 USB-MIDI",
            "Se requiere una captura G1 USB-MIDI verificada"
        );
        ensure!(
            self.bytes.len() == SIZE && m["session"].is_u64(),
            "Tamaño o sesión G1 incorrectos"
        );
        ensure!(
            m["crc32"] == crc32fast::hash(&self.bytes) && m["sha256"] == digest(&self.bytes),
            "CRC32 o SHA-256 de flash incorrecto"
        );
        m["map"].as_u64().context("Falta el mapa G1")
    }

    pub fn work(&self) -> Result<Vec<u8>> {
        gfp1::work(&self.bytes, self.verified_map()?)
    }

    // A verified backup remains useful even when its music cannot be decoded.
    pub fn summary(&self) -> Value {
        match self.work() {
            Ok(work) => Song::summary(&work),
            Err(e) => json!({"no_disponible":format!("{e:#}")}),
        }
    }

    pub fn songs(&self) -> Result<Value> {
        let files = gfp1::files(&self.bytes, self.verified_map()?)?;
        let projects: Vec<_> = files.range(..=32).map(|(key, work)| {
            json!({"clave":key,"vigente":*key == 0,"contenido":Song::summary(work)})
        }).collect();
        Ok(json!({"flash_sha256":self.manifest["sha256"],"proyectos":projects}))
    }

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
        ensure!(
            path.extension().is_some_and(|e| e == "zip"),
            "Usa una copia G1 .zip"
        );
        let mut zip = ZipArchive::new(file)?;
        ensure!(zip.len() == 3, "Contenido de copia G1 incorrecto");
        let metadata = bounded(zip.by_name("manifest.json")?, 65536)?;
        let hash = bounded(zip.by_name("manifest.sha256")?, 64)?;
        ensure!(digest(&metadata).as_bytes() == hash, "Manifiesto dañado");
        let image = Self {
            bytes: bounded(zip.by_name("flash.bin")?, SIZE)?,
            manifest: serde_json::from_slice(&metadata).context("Manifiesto JSON incorrecto")?,
            checked: true,
        };
        image.verified_map()?;
        Ok(image)
    }

    pub fn import(&self, file: &mut File) -> Result<()> {
        self.verified_map()?;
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
    let key = if id == "actual" {
        0
    } else {
        id.parse::<u32>()
            .context("Clave de proyecto G1 incorrecta")?
    };
    ensure!(key <= 32, "Clave de proyecto fuera de 0–32");
    let work = if key == 0 {
        image.work()?
    } else {
        gfp1::files(&image.bytes, image.verified_map()?)?
            .remove(&key)
            .context("Proyecto G1 ausente")?
    };
    let song = Song::parse(&work)?;
    let (arranged, notes) = music::midi(&song, true)?;
    let (raw, _) = music::midi(&song, false)?;
    let mut info = song.describe();
    info["clave"] = json!(key);
    info["completa"] = json!(true);
    info["flash_sha256"] = image.manifest["sha256"].clone();
    info["notas_midi"] = json!(notes);
    info["midi"] =
        json!("Notas y capas sin timbres ni efectos G1. Los canales se reutilizan tras 15 pistas.");
    info["audio"] = json!({"motor":music::ENGINE,"master":1000,"segundos":song.frames() as f64/44100.0,"hz":44100,"bits":24});
    let mut zip = ZipWriter::new(file);
    let mut sums = String::new();
    let metadata = serde_json::to_vec_pretty(&info)?;
    for (name, data) in [
        ("work.g1w1", work.as_slice()),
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

pub fn extract(image: &Image, file: &mut File) -> Result<Value> {
    recover(image, "actual", file)
}
