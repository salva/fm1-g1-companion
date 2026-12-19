use anyhow::{bail, ensure, Context, Result};
use clap::{Parser, Subcommand};
use fm1_h1::{
    archive::{extract, Image},
    flash::Song,
    music,
};
use std::{
    fs::{self, File},
    io::BufWriter,
    path::{Path, PathBuf},
};
use tempfile::NamedTempFile;

#[derive(Parser)]
#[command(about = "FM-1 Companion · G1 USB-MIDI y copias de flash H1", version)]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    #[cfg(feature = "midir")]
    /// Consultar el firmware instalado, versión y capacidades.
    Info {
        #[arg(long, default_value = "FM-1")]
        port: String,
    },
    #[cfg(feature = "midir")]
    /// Descargar la flash de G1 por USB-MIDI sin modificarla.
    Dump {
        #[arg(long, default_value = "FM-1")]
        port: String,
        output: PathBuf,
    },
    /// Conservar la imagen y su manifiesto en un ZIP privado.
    Import { source: PathBuf, output: PathBuf },
    /// Validar una imagen usando el JSON de M-Flasher o el manifiesto.
    Verify { source: PathBuf },
    /// Consultar el estado y las partes de la canción vigente.
    Inspect { source: PathBuf },
    /// Generar un ZIP con registros originales, metadatos, MIDI y WAV.
    Extract { source: PathBuf, output: PathBuf },
    /// Exportar una vuelta del arreglo a .mid o .wav (motor H1).
    Export { source: PathBuf, output: PathBuf },
    /// Escuchar la canción con el motor H1 y aplay (Linux).
    Play { source: PathBuf },
    /// Mostrar la licencia del motor H1 y los créditos de las muestras.
    Credits,
}

fn publish(path: &Path, write: impl FnOnce(&mut File) -> Result<()>) -> Result<()> {
    ensure!(!path.try_exists()?, "Ya existe {}", path.display());
    let dir = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    fs::create_dir_all(dir)?;
    let mut temp = NamedTempFile::new_in(dir)?;
    write(temp.as_file_mut())?;
    temp.as_file().sync_all()?;
    temp.persist_noclobber(path)
        .context("No se pudo publicar el resultado")?;
    #[cfg(unix)]
    File::open(dir)?.sync_all()?;
    println!("Guardado: {}", path.display());
    Ok(())
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    let source = match &cli.command {
        #[cfg(feature = "midir")]
        Command::Info { port } | Command::Dump { port, .. } => {
            let mut device = fm1_h1::g1::Device::open(port)?;
            let info = device.info()?;
            println!("{}", serde_json::to_string_pretty(&info)?);
            if let Command::Dump { output, .. } = &cli.command {
                ensure!(
                    output.extension().is_some_and(|e| e == "zip"),
                    "Destino esperado: .zip"
                );
                publish(output, |file| {
                    let image = device.dump(info, |n| {
                        if n % 131072 == 0 {
                            eprintln!("{} KiB / 1024 KiB", n / 1024);
                        }
                    })?;
                    image.import(file)
                })?;
            }
            return Ok(());
        }
        Command::Credits => {
            println!(
                "H1 {}\n{}\n{}",
                music::ENGINE,
                include_str!("../repos/h1/LICENSE"),
                include_str!("../repos/h1/docs/SAMPLES.md")
            );
            return Ok(());
        }
        Command::Import { source, .. }
        | Command::Verify { source }
        | Command::Inspect { source }
        | Command::Extract { source, .. }
        | Command::Export { source, .. }
        | Command::Play { source } => source,
    };
    let image = Image::open(source)?;
    if image.manifest["source_sha256_matched"] != true && image.manifest["source"] != "G1 USB-MIDI"
    {
        eprintln!("Sin SHA-256 de origen: la integridad previa a la importación es desconocida.");
    }
    match cli.command {
        Command::Import { output, .. } => {
            ensure!(
                output.extension().is_some_and(|e| e == "zip"),
                "Destino esperado: .zip"
            );
            publish(&output, |file| image.import(file))?;
        }
        Command::Credits => unreachable!(),
        #[cfg(feature = "midir")]
        Command::Info { .. } | Command::Dump { .. } => unreachable!(),
        Command::Verify { .. } => {
            ensure!(
                image.checked,
                "Falta una suma de referencia. Usa import para conservar la imagen"
            );
            println!("{}", serde_json::to_string_pretty(&image.manifest)?);
        }
        Command::Inspect { .. } => println!(
            "{}",
            serde_json::to_string_pretty(&Song::parse(&image.bytes)?.describe())?
        ),
        Command::Play { .. } => {
            let mut wav = NamedTempFile::new()?;
            music::wav(
                &Song::parse(&image.bytes)?,
                BufWriter::new(wav.as_file_mut()),
            )?;
            let status = std::process::Command::new("aplay")
                .arg(wav.path())
                .status()
                .context("Se requiere aplay de alsa-utils")?;
            ensure!(status.success(), "No se pudo reproducir el WAV");
        }
        Command::Extract { output, .. } => {
            ensure!(
                output.extension().is_some_and(|e| e == "zip"),
                "Destino esperado: .zip"
            );
            publish(&output, |file| {
                let info = extract(&image, file)?;
                println!(
                    "{} notas MIDI, {} s de audio H1",
                    info["notas_midi"], info["audio"]["segundos"]
                );
                Ok(())
            })?;
        }
        Command::Export { output, .. } => {
            let song = Song::parse(&image.bytes)?;
            publish(&output, |file| {
                match output.extension().and_then(|e| e.to_str()) {
                    Some("wav") => music::wav(&song, BufWriter::new(file)),
                    Some("mid") => {
                        use std::io::Write;
                        file.write_all(&music::midi(&song, true)?.0)?;
                        Ok(())
                    }
                    _ => bail!("Destino esperado: .mid o .wav"),
                }
            })?;
        }
    }
    Ok(())
}
