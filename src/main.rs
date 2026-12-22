#[cfg(all(feature = "midir", target_os = "linux"))]
mod transfer;
use anyhow::{bail, ensure, Context, Result};
use clap::{Parser, Subcommand};
use g1_core::{
    archive::{extract, recover, Image},
    flash::Song,
    music,
    project::{self, RenderInput},
};
use std::{
    fs::{self, File},
    io::BufWriter,
    path::{Path, PathBuf},
};
use tempfile::NamedTempFile;

#[derive(Parser)]
#[command(about = "G1 Companion · G1 USB-MIDI y copias GFP1", version)]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Emitir el estado inicial del motor para una migración sin proyectos G1.
    #[command(hide = true)]
    FactoryWork,
    #[cfg(feature = "midir")]
    /// Enumerar puertos MIDI con entrada y salida sin transmitir mensajes.
    Ports,
    #[cfg(feature = "midir")]
    /// Consultar el firmware instalado, versión y capacidades.
    Info {
        #[arg(long, default_value = "FM-1")]
        port: String,
        /// Reconciliar un trabajo local sin consultar MIDI.
        #[cfg(target_os = "linux")]
        #[arg(long)]
        recover: Option<String>,
        /// Requerir el nombre completo previamente enumerado.
        #[cfg(target_os = "linux")]
        #[arg(long)]
        exact: bool,
    },
    #[cfg(feature = "midir")]
    /// Descargar la flash de G1 por USB-MIDI sin modificarla.
    Dump {
        #[arg(long, default_value = "FM-1")]
        port: String,
        output: PathBuf,
        #[cfg(target_os = "linux")]
        #[command(flatten)]
        options: transfer::Options,
    },
    #[cfg(feature = "midir")]
    /// Guardar un volcado privado y convertir la canción vigente a JSON.
    Capture {
        #[arg(long, default_value = "FM-1")]
        port: String,
        backup: PathBuf,
        project: PathBuf,
        #[cfg(target_os = "linux")]
        #[command(flatten)]
        options: transfer::Options,
    },
    /// Convertir la canción vigente de una imagen en un proyecto autónomo.
    Project { source: PathBuf, output: PathBuf },
    /// Validar y guardar una copia privada de un proyecto sin sobrescribir.
    Save { source: PathBuf, output: PathBuf },
    /// Aplicar una lista JSON de cambios de mezcla y arreglo.
    Revise {
        source: PathBuf,
        output: PathBuf,
        changes: String,
    },
    /// Datos del proyecto para el editor gráfico.
    EditorInfo { source: PathBuf },
    /// Editar la capa de LOOP o STEP activa sin sobrescribir el proyecto.
    Edit {
        source: PathBuf,
        output: PathBuf,
        #[arg(long)]
        layer: u8,
        #[arg(long, allow_hyphen_values = true, default_value_t = 0)]
        transpose: i16,
        #[arg(long, requires = "value")]
        knob: Option<u8>,
        #[arg(long, requires = "knob")]
        value: Option<u8>,
    },
    /// Cambiar el secuenciador, tempo, swing o longitud del patrón STEP.
    #[command(group(clap::ArgGroup::new("changes").required(true).multiple(true).args(["mode","tempo","swing","bars","grid"])))]
    Sequence {
        source: PathBuf,
        output: PathBuf,
        #[arg(long,value_parser=["loop","step"])]
        mode: Option<String>,
        #[arg(long)]
        tempo: Option<u8>,
        #[arg(long)]
        swing: Option<u8>,
        #[arg(long)]
        bars: Option<u8>,
        /// Denominador: 8, 16 o 32.
        #[arg(long)]
        grid: Option<u8>,
    },
    /// Activar STEP y poner o borrar una nota. Pasos y posiciones desde 1.
    Step {
        source: PathBuf,
        output: PathBuf,
        #[arg(long)]
        step: u8,
        #[arg(long, default_value_t = 1)]
        slot: u8,
        #[arg(long, required_unless_present = "clear")]
        note: Option<u8>,
        #[arg(long,conflicts_with_all=["note","velocity","layer"])]
        clear: bool,
        #[arg(long, default_value_t = 127)]
        velocity: u8,
        /// Capa existente o 0 para el instrumento actual.
        #[arg(long, default_value_t = 0)]
        layer: u8,
    },
    /// Conservar la imagen y su manifiesto en un ZIP privado.
    Import { source: PathBuf, output: PathBuf },
    /// Verificar el manifiesto y la imagen de una copia ZIP G1.
    Verify { source: PathBuf },
    /// Consultar el estado y las partes de la canción vigente.
    Inspect { source: PathBuf },
    /// Consultar y extraer la canción del FM-1 sin conectar el instrumento.
    Songs {
        #[command(subcommand)]
        action: Songs,
    },
    /// Conservar versiones por colección o reconstruir el catálogo desde los ZIP.
    Library {
        #[command(subcommand)]
        action: Library,
    },
    /// Generar un ZIP con registros originales, metadatos, MIDI y WAV.
    Extract { source: PathBuf, output: PathBuf },
    /// Exportar una vuelta del arreglo a .mid o .wav (motor G1).
    Export { source: PathBuf, output: PathBuf },
    /// Escuchar la canción con el motor G1 y aplay (Linux).
    Play { source: PathBuf },
    /// Mostrar la licencia del motor G1 y los créditos de las muestras.
    Credits,
}

#[derive(Subcommand)]
enum Songs {
    /// Enumerar el trabajo vigente y los proyectos guardados en GFP1.
    List { source: PathBuf },
    /// Extraer por clave decimal (0 = actual, 1–32 = proyectos) o «actual».
    Extract {
        source: PathBuf,
        id: String,
        output: PathBuf,
    },
}

mod catalog;

#[derive(Subcommand)]
enum Library {
    #[command(flatten)]
    Catalog(catalog::Action),
    /// Incorporar una imagen a una colección sin sobrescribir las anteriores.
    Add {
        root: PathBuf,
        collection: String,
        source: PathBuf,
    },
    /// Verificar y enumerar todas las capturas guardadas.
    List { root: PathBuf },
}

fn library(action: Library) -> Result<()> {
    match action {
        Library::Catalog(action) => return catalog::run(action),
        Library::Add {
            root,
            collection,
            source,
        } => {
            ensure!(
                !collection.is_empty()
                    && collection
                        .chars()
                        .all(|c| c.is_alphanumeric() || matches!(c, '-' | '_')),
                "Usa letras, números, guion o guion bajo para la colección"
            );
            let image = Image::open(&source)?;
            let path = root.join(collection).join(format!(
                "{}.zip",
                image.manifest["sha256"].as_str().context("Falta SHA-256")?
            ));
            if path.try_exists()? {
                let saved = Image::open(&path)?;
                ensure!(
                    saved.checked && saved.bytes == image.bytes,
                    "La entrada existente no coincide"
                );
                println!("Ya guardada: {}", path.display());
            } else {
                publish(&path, |file| image.import(file))?;
            }
        }
        Library::List { root } => {
            let mut paths = Vec::new();
            for dir in fs::read_dir(root)? {
                let dir = dir?;
                if !dir.file_type()?.is_dir() {
                    continue;
                }
                for entry in fs::read_dir(dir.path())? {
                    let entry = entry?;
                    if entry.file_type()?.is_file()
                        && entry.path().extension().is_some_and(|e| e == "zip")
                    {
                        paths.push(entry.path());
                    }
                }
            }
            paths.sort();
            let mut catalog = Vec::new();
            let mut errors = 0;
            for path in paths {
                let mut row = serde_json::json!({"archivo":path});
                match Image::open(&path) {
                    Ok(image)
                        if image.checked
                            && path.file_stem().and_then(|n| n.to_str())
                                == image.manifest["sha256"].as_str() =>
                    {
                        row["contenido"] = image.summary();
                        row["origen"] = image.manifest;
                    }
                    result => {
                        errors += 1;
                        row["error"] = serde_json::json!(result
                            .err()
                            .map(|e| e.to_string())
                            .unwrap_or_else(|| "Nombre o integridad incorrectos".into()));
                    }
                }
                catalog.push(row);
            }
            println!("{}", serde_json::to_string_pretty(&catalog)?);
            ensure!(errors == 0, "{errors} entradas de biblioteca no válidas");
        }
    }
    Ok(())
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

fn save_project(path: &Path, doc: &serde_json::Value) -> Result<()> {
    ensure!(
        path.extension().is_some_and(|e| e == "json"),
        "Destino esperado: .json"
    );
    RenderInput::build(doc)?;
    publish(path, |file| {
        serde_json::to_writer(file, doc)?;
        Ok(())
    })
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    if let Command::Revise {
        source,
        output,
        changes,
    } = cli.command
    {
        return save_project(
            &output,
            &RenderInput::revise(&source, serde_json::from_str(&changes)?)?,
        );
    }
    if let Command::EditorInfo { source } = cli.command {
        println!("{}", RenderInput::open(&source)?.editor_info()?);
        return Ok(());
    }
    if let Command::Sequence {
        source,
        output,
        mode,
        tempo,
        swing,
        bars,
        grid,
    } = cli.command
    {
        let change = project::SequenceEdit {
            step_mode: mode.map(|s| s == "step"),
            tempo,
            swing,
            bars,
            grid,
        };
        return save_project(&output, &RenderInput::sequence(&source, change)?);
    }
    if let Command::Step {
        source,
        output,
        step,
        slot,
        note,
        velocity,
        layer,
        ..
    } = cli.command
    {
        let change = project::StepEdit {
            step,
            slot,
            note,
            velocity,
            layer,
        };
        return save_project(&output, &RenderInput::step(&source, change)?);
    }
    if let Command::Edit {
        source,
        output,
        layer,
        transpose,
        knob,
        value,
    } = cli.command
    {
        ensure!(
            transpose != 0 || knob.is_some(),
            "Indica --transpose o --knob y --value"
        );
        return save_project(
            &output,
            &RenderInput::edit(&source, layer, transpose, knob.zip(value))?,
        );
    }
    if let Command::Library { action } = cli.command {
        return library(action);
    }
    let source = match &cli.command {
        Command::FactoryWork => {
            use std::io::Write;
            unsafe extern "C" {
                fn h1_init(rate: u32);
                fn h1_state(size: *mut u32) -> *const std::ffi::c_void;
                fn h1_loop(size: *mut u32) -> *const std::ffi::c_void;
                fn h1_song(size: *mut u32) -> *const std::ffi::c_void;
            }
            let mut work = b"G1W1".to_vec();
            work.resize(12, 0);
            // This process owns the engine. Copy each static blob before
            // calling the next getter, with no audio thread running.
            unsafe {
                h1_init(44100);
                type Blob = unsafe extern "C" fn(*mut u32) -> *const std::ffi::c_void;
                let mut lengths = [0u32; 2];
                for (field, get) in [(0, h1_state as Blob), (1, h1_loop), (1, h1_song)] {
                    let mut size = 0u32;
                    let ptr = get(&mut size);
                    ensure!(!ptr.is_null() && (1..=24576).contains(&size));
                    lengths[field] += size;
                    work.extend_from_slice(std::slice::from_raw_parts(
                        ptr.cast::<u8>(),
                        size as usize,
                    ));
                }
                work[4..8].copy_from_slice(&lengths[0].to_le_bytes());
                work[8..12].copy_from_slice(&lengths[1].to_le_bytes());
            }
            Song::parse(&work)?;
            std::io::stdout().write_all(&work)?;
            return Ok(());
        }
        #[cfg(feature = "midir")]
        Command::Ports => {
            println!("{}", serde_json::to_string(&g1_core::g1::Device::ports()?)?);
            return Ok(());
        }
        Command::Revise { .. }
        | Command::EditorInfo { .. }
        | Command::Library { .. }
        | Command::Edit { .. }
        | Command::Step { .. }
        | Command::Sequence { .. } => unreachable!(),
        #[cfg(all(feature = "midir", target_os = "linux"))]
        Command::Info {
            port,
            recover,
            exact,
        } => return transfer::info(port, recover.as_deref(), *exact),
        #[cfg(all(feature = "midir", target_os = "linux"))]
        Command::Dump {
            port,
            output,
            options,
        } => return transfer::run(port, output, None, options),
        #[cfg(all(feature = "midir", target_os = "linux"))]
        Command::Capture {
            port,
            backup,
            project,
            options,
        } => return transfer::run(port, backup, Some(project), options),
        #[cfg(all(feature = "midir", not(target_os = "linux")))]
        Command::Info { port } | Command::Dump { port, .. } | Command::Capture { port, .. } => {
            if let Command::Capture { project, .. } = &cli.command {
                ensure!(
                    project.extension().is_some_and(|e| e == "json") && !project.try_exists()?,
                    "Se necesita un destino .json nuevo"
                );
            }
            let mut device = g1_core::g1::Device::open(port)?;
            let info = device.info()?;
            println!("{}", serde_json::to_string_pretty(&info)?);
            if let Command::Dump { output, .. } | Command::Capture { backup: output, .. } =
                &cli.command
            {
                ensure!(
                    output.extension().is_some_and(|e| e == "zip"),
                    "Destino esperado: .zip"
                );
                use std::sync::atomic::{AtomicBool, Ordering};
                static CANCEL: AtomicBool = AtomicBool::new(false);
                ctrlc::set_handler(|| CANCEL.store(true, Ordering::Relaxed))?;
                let check = || -> Result<()> {
                    ensure!(!CANCEL.load(Ordering::Relaxed), "Descarga cancelada");
                    Ok(())
                };
                publish(output, |file| {
                    let image = device.dump(info, |n| {
                        check()?;
                        if n % 32768 == 0 {
                            eprintln!("{} KiB / 1024 KiB", n / 1024);
                        }
                        Ok(())
                    })?;
                    check()?;
                    image.import(file)?;
                    check()
                })?;
                if let Command::Capture { project, .. } = &cli.command {
                    Image::open(output)
                        .and_then(|saved| project::convert(&saved))
                        .and_then(|doc| save_project(project, &doc))
                        .context("Copia guardada, pero no se pudo publicar el proyecto")?;
                }
            }
            return Ok(());
        }
        Command::Credits => {
            println!(
                "G1 {}\n{}\n{}",
                music::ENGINE,
                include_str!(concat!(env!("G1_ROOT"), "/LICENSE")),
                include_str!(concat!(env!("G1_ROOT"), "/docs/SAMPLES.md"))
            );
            return Ok(());
        }
        Command::Songs {
            action: Songs::List { source } | Songs::Extract { source, .. },
        }
        | Command::Save { source, .. }
        | Command::Project { source, .. }
        | Command::Import { source, .. }
        | Command::Verify { source }
        | Command::Inspect { source }
        | Command::Extract { source, .. }
        | Command::Export { source, .. }
        | Command::Play { source } => source,
    };
    if let Command::Save { output, .. } = &cli.command {
        return save_project(output, &RenderInput::read(source)?);
    }
    if matches!(
        cli.command,
        Command::Inspect { .. } | Command::Play { .. } | Command::Export { .. }
    ) {
        let input;
        let work;
        let is_project = source.extension().is_some_and(|e| e == "json");
        let song = if is_project {
            input = RenderInput::open(source)?;
            input.song()?
        } else {
            work = Image::open(source)?.work()?;
            Song::parse(&work)?
        };
        return use_song(&cli.command, &song);
    }
    let image = Image::open(source)?;
    match cli.command {
        Command::FactoryWork | Command::Save { .. } => unreachable!(),
        Command::Project { output, .. } => save_project(&output, &project::convert(&image)?)?,
        Command::Songs {
            action: Songs::List { .. },
        } => {
            println!("{}", serde_json::to_string_pretty(&image.songs()?)?);
        }
        Command::Songs {
            action: Songs::Extract { id, output, .. },
        } => {
            ensure!(
                output.extension().is_some_and(|e| e == "zip"),
                "Destino esperado: .zip"
            );
            publish(&output, |file| recover(&image, &id, file).map(|_| ()))?;
        }
        Command::Import { output, .. } => {
            ensure!(
                output.extension().is_some_and(|e| e == "zip"),
                "Destino esperado: .zip"
            );
            publish(&output, |file| image.import(file))?;
        }
        Command::Revise { .. }
        | Command::EditorInfo { .. }
        | Command::Credits
        | Command::Step { .. }
        | Command::Sequence { .. }
        | Command::Library { .. }
        | Command::Edit { .. }
        | Command::Inspect { .. }
        | Command::Play { .. }
        | Command::Export { .. } => unreachable!(),
        #[cfg(feature = "midir")]
        Command::Ports | Command::Info { .. } | Command::Dump { .. } | Command::Capture { .. } => {
            unreachable!()
        }
        Command::Verify { .. } => {
            println!("{}", serde_json::to_string_pretty(&image.manifest)?);
        }
        Command::Extract { output, .. } => {
            ensure!(
                output.extension().is_some_and(|e| e == "zip"),
                "Destino esperado: .zip"
            );
            publish(&output, |file| {
                let info = extract(&image, file)?;
                println!(
                    "{} notas MIDI, {} s de audio G1",
                    info["notas_midi"], info["audio"]["segundos"]
                );
                Ok(())
            })?;
        }
    }
    Ok(())
}

fn use_song(command: &Command, song: &Song) -> Result<()> {
    match command {
        Command::Inspect { .. } => {
            println!("{}", serde_json::to_string_pretty(&song.describe())?)
        }
        Command::Play { .. } => {
            let mut wav = NamedTempFile::new()?;
            music::wav(song, BufWriter::new(wav.as_file_mut()))?;
            let status = std::process::Command::new("aplay")
                .arg(wav.path())
                .status()
                .context("Se requiere aplay de alsa-utils")?;
            ensure!(status.success(), "No se pudo reproducir el WAV");
        }
        Command::Export { output, .. } => {
            use std::sync::atomic::{AtomicBool, Ordering};
            static CANCEL: AtomicBool = AtomicBool::new(false);
            #[cfg(feature = "midir")]
            ctrlc::set_handler(|| CANCEL.store(true, Ordering::Relaxed))?;
            let cancelled = || CANCEL.load(Ordering::Relaxed);
            publish(output, |file| {
                match output.extension().and_then(|e| e.to_str()) {
                    Some("wav") => music::wav_until(song, BufWriter::new(file), cancelled)?,
                    Some("mid") => {
                        use std::io::Write;
                        file.write_all(&music::midi(song, true)?.0)?;
                    }
                    _ => bail!("Destino esperado: .mid o .wav"),
                }
                ensure!(!cancelled(), "Exportación cancelada");
                Ok(())
            })?;
        }
        _ => unreachable!(),
    }
    Ok(())
}
