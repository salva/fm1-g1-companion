//! Private, filesystem-backed take archive. The catalog is a projection, never
//! the authority. All writers serialize on the root directory (Linux).
use anyhow::{ensure, Context, Result};
use clap::{Args, Subcommand};
use g1_core::{archive::Image, project::RenderInput};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeSet,
    fs::{self, File},
    io::{Read, Write},
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};
use tempfile::{tempdir_in, NamedTempFile};

#[derive(Args)]
pub struct Source {
    source: PathBuf,
}

#[derive(Subcommand)]
pub enum Action {
    /// Validar y previsualizar sin incorporar.
    Preview {
        #[command(flatten)]
        input: Source,
    },
    /// Registrar una ocasión independiente, incluso con imagen repetida.
    Take {
        root: PathBuf,
        collection: String,
        #[command(flatten)]
        input: Source,
        #[arg(long)]
        expected: Option<String>,
        #[arg(long)]
        request: Option<String>,
        /// Archivo de cancelación antes del compromiso por rename.
        #[arg(long)]
        cancel: Option<PathBuf>,
    },
    /// Reconstruir y verificar desde originales y registros.
    Catalog {
        root: PathBuf,
    },
    Check {
        root: PathBuf,
        id: String,
    },
    /// Copiar el paquete privado de esta ocasión y comprobarlo en destino.
    Copy {
        root: PathBuf,
        id: String,
        output: PathBuf,
    },
    /// Incorporar ZIP G1 por ruta y huella, sin borrarlos.
    Migrate {
        root: PathBuf,
        #[arg(long)]
        confirm_move: bool,
    },
    /// Editar referencias sin alterar la toma.
    Label {
        root: PathBuf,
        id: String,
        #[arg(long)]
        name: Option<String>,
        #[arg(long)]
        add: Option<String>,
        #[arg(long)]
        remove: Option<String>,
        #[arg(long)]
        version: u64,
    },
    /// Restaurar un paquete ausente sólo por su huella exacta.
    Locate {
        root: PathBuf,
        id: String,
        source: PathBuf,
    },
    /// Cotejar imágenes reabiertas, independientemente de sus contenedores.
    Compare {
        a: PathBuf,
        b: PathBuf,
        #[arg(long)]
        second: Option<PathBuf>,
    },
}

fn digest(data: &[u8]) -> String {
    format!("{:x}", Sha256::digest(data))
}

fn now() -> Result<u64> {
    Ok(SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs())
}

fn read(path: &Path) -> Result<Vec<u8>> {
    let limit = 16 * 1024 * 1024;
    ensure!(path.symlink_metadata()?.is_file(), "No es archivo regular");
    let mut data = Vec::new();
    File::open(path)?.take(limit + 1).read_to_end(&mut data)?;
    ensure!(data.len() as u64 <= limit, "Archivo demasiado grande");
    Ok(data)
}

fn dir(path: &Path) -> Result<()> {
    if !path.try_exists()? {
        let mut builder = fs::DirBuilder::new();
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            builder.mode(0o700);
        }
        builder.create(path)?;
        File::open(path.parent().unwrap())?.sync_all()?;
    }
    ensure!(path.symlink_metadata()?.is_dir(), "Directorio no válido");
    Ok(())
}

fn write(path: &Path, bytes: &[u8], replace: bool) -> Result<()> {
    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    let mut f = NamedTempFile::new_in(parent)?;
    f.write_all(bytes)?;
    f.as_file().sync_all()?;
    if replace {
        f.persist(path)?;
    } else {
        f.persist_noclobber(path)?;
    }
    File::open(parent)?.sync_all()?;
    ensure!(read(path)? == bytes, "Falló la relectura");
    Ok(())
}

fn collection(s: &str) -> Result<()> {
    ensure!(
        !s.is_empty()
            && s.chars()
                .all(|c| c.is_alphanumeric() || matches!(c, '-' | '_')),
        "Colección: usa letras, números, guion o guion bajo"
    );
    Ok(())
}

fn valid_id(id: &str) -> bool {
    id.len() == 64 && id.bytes().all(|b| b.is_ascii_hexdigit())
}

fn lock(root: &Path, writable: bool) -> Result<File> {
    let f = File::open(root).context("Biblioteca ausente: localiza o cambia la raíz")?;
    ensure!(f.metadata()?.is_dir(), "Elige un directorio");
    if writable {
        f.lock()?;
        dir(&root.join(".fm1"))?;
        for sub in ["takes", "reservations", "objects"] {
            dir(&root.join(".fm1").join(sub))?;
        }
    } else {
        f.lock_shared()?;
    }
    Ok(f)
}

// Work on a private snapshot so a changed source cannot slip in between
// checking its hash and copying it.
struct Snapshot {
    stage: tempfile::TempDir,
    image: Option<Image>,
    original: String,
    fingerprint: String,
    extension: String,
}

impl Snapshot {
    fn new(input: &Source, parent: &Path) -> Result<Self> {
        let stage = tempdir_in(parent)?;
        let ext = input
            .source
            .extension()
            .and_then(|x| x.to_str())
            .unwrap_or("");
        ensure!(
            matches!(ext, "zip" | "json"),
            "Elige ZIP G1 o proyecto JSON"
        );
        let copy = stage.path().join(format!("original.{ext}"));
        let bytes = read(&input.source)?;
        write(&copy, &bytes, false)?;
        let original = digest(&bytes);
        let image = if ext == "json" {
            RenderInput::open(&copy)?;
            None
        } else {
            Some(Image::open(&copy)?)
        };
        let fingerprint = digest(format!("{ext}:{original}:").as_bytes());
        Ok(Self {
            stage,
            image,
            original,
            fingerprint,
            extension: ext.into(),
        })
    }

    fn hash(&self) -> String {
        self.image
            .as_ref()
            .map(|i| digest(&i.bytes))
            .unwrap_or_else(|| self.original.clone())
    }
}

#[derive(Serialize, Deserialize)]
struct Record {
    id: String,
    imported: u64,
    original: String,
    extension: String,
    package: String,
    hash: String,
    legacy: Option<PathBuf>,
}

#[derive(Serialize, Deserialize)]
struct Labels {
    name: String,
    collections: BTreeSet<String>,
    version: u64,
}

fn take_dir(root: &Path, id: &str) -> Result<PathBuf> {
    ensure!(valid_id(id), "ID no válido");
    let p = root.join(".fm1/takes").join(id);
    ensure!(p.symlink_metadata()?.is_dir(), "Falta la toma");
    Ok(p)
}

fn record(p: &Path) -> Result<Record> {
    let bytes = read(&p.join("record.json"))?;
    ensure!(
        digest(&bytes).as_bytes() == read(&p.join("record.sha256"))?,
        "Registro dañado"
    );
    let r: Record = serde_json::from_slice(&bytes)?;
    ensure!(
        p.ends_with(&r.id)
            && valid_id(&r.id)
            && valid_id(&r.hash)
            && matches!(r.extension.as_str(), "json" | "zip"),
        "Registro incompatible"
    );
    Ok(r)
}

fn package(p: &Path, r: &Record) -> PathBuf {
    p.join(if r.extension == "json" {
        "original.json"
    } else {
        "take.zip"
    })
}

fn inspect(root: &Path, id: &str) -> Result<Value> {
    let p = take_dir(root, id)?;
    let r = record(&p)?;
    let labels: Labels = serde_json::from_slice(&read(&p.join("labels.json"))?)?;
    let path = package(&p, &r);
    ensure!(
        digest(&read(&path).context("Falta el paquete; usa Localizar")?) == r.package,
        "Paquete dañado"
    );
    ensure!(
        digest(&read(&p.join(format!("original.{}", r.extension)))?) == r.original,
        "Original dañado"
    );
    let mut row = json!({"id":id,"archivo":path,"importada":r.imported,"sha256":r.hash,
        "legado":r.legacy,"nombre":labels.name,"colecciones":labels.collections,
        "version":labels.version,"tipo":r.extension,"verificada":now()?});
    if r.extension == "json" {
        let doc = RenderInput::read(&path)?;
        row["contenido"] = RenderInput::build(&doc)?.song()?.musical_info();
        if let Some(hash) = doc["source"]["sha256"].as_str().filter(|h| valid_id(h)) {
            row["fuente"] = json!(hash);
        }
        row["origen"] = json!("Proyecto");
    } else {
        let image = Image::open(&path)?;
        ensure!(
            image.checked
                && digest(&image.bytes) == r.hash
                && read(&root.join(".fm1/objects").join(&r.hash))? == image.bytes,
            "La imagen no coincide con su contenido archivado"
        );
        let m = &image.manifest;
        row["origen"] = m["source"].clone();
        row["captura"] = m["saved_unix"].clone();
        row["mapa"] = m["map"].clone();
        row["alcance"] = json!("Flash completa · 1 MiB");
        row["contenido"] = image.summary();
        row["musica"] = json!(if row["contenido"]["no_disponible"].is_null() {
            "Vigente"
        } else {
            "Indeterminada"
        });
    }
    if row["contenido"]["no_disponible"].is_null() {
        row["perfil"] = json!("G1W1");
    }
    Ok(row)
}

fn scan(root: &Path) -> Result<Vec<Value>> {
    let p = root.join(".fm1/takes");
    let mut rows = vec![];
    if p.try_exists()? {
        for e in fs::read_dir(p)? {
            let id = e?
                .file_name()
                .into_string()
                .map_err(|_| anyhow::anyhow!("ID no válido"))?;
            rows.push(
                inspect(root, &id).unwrap_or_else(|e| json!({"id":id,"error":format!("{e:#}")})),
            );
        }
    }
    rows.sort_by(|a, b| a["id"].as_str().cmp(&b["id"].as_str()));
    Ok(rows)
}

fn nonce() -> Result<String> {
    let mut buf = [0; 32];
    File::open("/dev/urandom")?.read_exact(&mut buf)?;
    Ok(digest(&buf))
}

fn reserve(root: &Path, key: &str, fingerprint: &str) -> Result<String> {
    let path = root.join(".fm1/reservations").join(digest(key.as_bytes()));
    if !path.try_exists()? {
        write(
            &path,
            &serde_json::to_vec(&json!({"id":nonce()?,"fingerprint":fingerprint}))?,
            false,
        )?;
    }
    let v: Value = serde_json::from_slice(&read(&path)?)?;
    ensure!(
        v["fingerprint"] == fingerprint,
        "La reserva corresponde a otra entrada"
    );
    let id = v["id"].as_str().context("Reserva dañada")?;
    ensure!(valid_id(id), "Reserva no válida");
    Ok(id.into())
}

fn commit(
    root: &Path,
    input: &Source,
    collection_name: &str,
    snap: Snapshot,
    id: String,
    legacy: Option<PathBuf>,
    cancel: Option<PathBuf>,
) -> Result<Value> {
    collection(collection_name)?;
    let store = root.join(".fm1");
    let dst = store.join("takes").join(&id);
    if dst.try_exists()? {
        let r = record(&dst)?;
        ensure!(
            r.original == snap.original && r.legacy == legacy,
            "Conflicto de reserva"
        );
        let mut row = inspect(root, &id)?;
        row["existente"] = json!(true);
        return Ok(row);
    }
    let hash = snap.hash();
    let p = snap.stage.path();
    let object = store.join("objects").join(&hash);
    let repeated = object.try_exists()?;
    let package = if let Some(image) = &snap.image {
        if !repeated {
            write(&object, &image.bytes, false)?;
        }
        ensure!(read(&object)? == image.bytes, "Contenido existente dañado");
        let path = p.join("take.zip");
        image.import(&mut File::create_new(&path)?)?;
        ensure!(
            Image::open(&path)?.manifest == image.manifest,
            "Manifiesto no reproducible"
        );
        digest(&read(&path)?)
    } else {
        snap.original.clone()
    };
    let labels = Labels {
        name: input
            .source
            .file_stem()
            .unwrap_or_default()
            .to_string_lossy()
            .into(),
        collections: BTreeSet::from([collection_name.to_owned()]),
        version: 0,
    };
    let r = Record {
        id: id.clone(),
        imported: now()?,
        original: snap.original,
        extension: snap.extension,
        package,
        hash,
        legacy,
    };
    let bytes = serde_json::to_vec(&r)?;
    write(&p.join("record.json"), &bytes, false)?;
    write(&p.join("record.sha256"), digest(&bytes).as_bytes(), false)?;
    write(&p.join("labels.json"), &serde_json::to_vec(&labels)?, false)?;
    if let Some(flag) = cancel {
        ensure!(!flag.try_exists()?, "Cancelada antes de publicar");
    }
    fs::rename(p, &dst)?;
    File::open(store.join("takes"))?.sync_all()?;
    let mut row = inspect(root, &id)?;
    row["repetida"] = json!(repeated);
    Ok(row)
}

fn migrate(root: &Path, confirm: bool) -> Result<Vec<Value>> {
    let path = root.join(".fm1/root.json");
    let location = root.canonicalize()?;
    if !path.try_exists()? {
        write(
            &path,
            &serde_json::to_vec(&json!({"id":nonce()?,"path":location}))?,
            false,
        )?;
    }
    let mut identity: Value = serde_json::from_slice(&read(&path)?)?;
    if identity["path"] != json!(location) {
        ensure!(confirm, "Raíz trasladada; confirma con --confirm-move");
        identity["path"] = json!(location);
        write(&path, &serde_json::to_vec(&identity)?, true)?;
    }
    let uid = identity["id"].as_str().context("Falta ID de raíz")?;
    ensure!(valid_id(uid), "ID de raíz dañado");
    let mut rows = vec![];
    for folder in fs::read_dir(root)? {
        let folder = folder?;
        if !folder.file_type()?.is_dir() || folder.file_name() == ".fm1" {
            continue;
        }
        let name = folder
            .file_name()
            .into_string()
            .map_err(|_| anyhow::anyhow!("Nombre no válido"))?;
        for entry in fs::read_dir(folder.path())? {
            let entry = entry?;
            let path = entry.path();
            if !entry.file_type()?.is_file() || !path.extension().is_some_and(|x| x == "zip") {
                continue;
            }
            let rel = path.strip_prefix(root)?.to_owned();
            let result = (|| -> Result<Value> {
                let input = Source {
                    source: path.clone(),
                };
                let snap = Snapshot::new(&input, &root.join(".fm1"))?;
                ensure!(
                    snap.image.as_ref().is_some_and(|i| i.checked)
                        && path.file_stem().and_then(|x| x.to_str()) == Some(&snap.hash()),
                    "Nombre o integridad incorrectos"
                );
                let key = serde_json::to_string(&(uid, &rel, &snap.original))?;
                let id = reserve(root, &key, &snap.fingerprint)?;
                commit(root, &input, &name, snap, id, Some(rel.clone()), None)
            })();
            rows.push(result.unwrap_or_else(|e| json!({"legado":rel,"error":format!("{e:#}")})));
        }
    }
    Ok(rows)
}

pub fn run(action: Action) -> Result<()> {
    let result = match action {
        Action::Preview { input } => {
            let snap = Snapshot::new(&input, &std::env::temp_dir())?;
            json!({"expected":snap.fingerprint,"sha256":snap.hash(),"tipo":snap.extension,
                "referencia":snap.image.as_ref().map(|i| i.checked)})
        }
        Action::Take {
            root,
            collection,
            input,
            expected,
            request,
            cancel,
        } => {
            let _guard = lock(&root, true)?;
            let snap = Snapshot::new(&input, &root.join(".fm1"))?;
            ensure!(
                expected.is_none_or(|x| x == snap.fingerprint),
                "Fuente modificada; revisa de nuevo"
            );
            let id = if let Some(key) = request {
                reserve(&root, &format!("request:{key}"), &snap.fingerprint)?
            } else {
                nonce()?
            };
            commit(&root, &input, &collection, snap, id, None, cancel)?
        }
        Action::Check { root, id } => {
            let _guard = lock(&root, false)?;
            inspect(&root, &id)?
        }
        Action::Copy { root, id, output } => {
            let _guard = lock(&root, false)?;
            inspect(&root, &id)?;
            let p = take_dir(&root, &id)?;
            let r = record(&p)?;
            let bytes = read(&package(&p, &r))?;
            ensure!(digest(&bytes) == r.package, "El paquete ha cambiado");
            write(&output, &bytes, false)?;
            json!({"archivo":output,"sha256_paquete":r.package,"verificada":now()?})
        }
        Action::Catalog { root } => {
            let _guard = lock(&root, false)?;
            json!(scan(&root)?)
        }
        Action::Migrate { root, confirm_move } => {
            let _guard = lock(&root, true)?;
            json!(migrate(&root, confirm_move)?)
        }
        Action::Label {
            root,
            id,
            name,
            add,
            remove,
            version,
        } => {
            let _guard = lock(&root, true)?;
            let path = take_dir(&root, &id)?.join("labels.json");
            let mut labels: Labels = serde_json::from_slice(&read(&path)?)?;
            ensure!(
                labels.version == version,
                "Otra ventana cambió la toma; reindexa"
            );
            if let Some(s) = name {
                ensure!(!s.trim().is_empty(), "Nombre vacío");
                labels.name = s;
            }
            if let Some(s) = add {
                collection(&s)?;
                labels.collections.insert(s);
            }
            if let Some(s) = remove {
                labels.collections.remove(&s);
            }
            labels.version = version.checked_add(1).context("Versión agotada")?;
            write(&path, &serde_json::to_vec(&labels)?, true)?;
            json!(labels)
        }
        Action::Locate { root, id, source } => {
            let _guard = lock(&root, true)?;
            let p = take_dir(&root, &id)?;
            let r = record(&p)?;
            let bytes = read(&source)?;
            ensure!(
                digest(&bytes) == r.package,
                "Huella distinta; importa como otra toma"
            );
            write(&package(&p, &r), &bytes, false)?;
            inspect(&root, &id)?
        }
        Action::Compare { a, b, second } => {
            let left = Image::open(&a)?;
            let right = Image::open(&b)?;
            let diff = left
                .bytes
                .iter()
                .zip(&right.bytes)
                .filter(|(a, b)| a != b)
                .count();
            let other = second
                .map(|path| Image::open(&path).map(|i| i.bytes == left.bytes))
                .transpose()?;
            json!({"identicas":diff==0,"bytes_distintos":diff,"segundo_soporte":other,
                "a":digest(&left.bytes),"b":digest(&right.bytes)})
        }
    };
    println!("{}", serde_json::to_string(&result)?);
    Ok(())
}
