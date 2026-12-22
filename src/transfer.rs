//! Linux capture journal. The directory inode (never replaced) is the
//! lease; state.json is replaced on every durable transition.
use anyhow::{ensure, Context, Result};
use g1_core::{
    archive::Image,
    g1::{validate_info, Device},
    project::{self, RenderInput},
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File},
    io::{self, Read, Write},
    os::unix::fs::{DirBuilderExt, MetadataExt},
    path::{Path, PathBuf},
    sync::atomic::{AtomicBool, Ordering},
};
use tempfile::{Builder, NamedTempFile};

#[derive(clap::Args)]
pub struct Options {
    /// Persistir la intención sin abrir MIDI; pasar el JSON de info.
    #[arg(long, conflicts_with = "job")]
    prepare: Option<String>,
    /// Consumir la intención una sola vez; emitir eventos JSONL v1.
    #[arg(long)]
    job: Option<String>,
}

#[derive(Clone, Serialize, Deserialize, PartialEq)]
struct Inputs {
    port: String,
    zip: PathBuf,
    project: Option<PathBuf>,
}

#[derive(Serialize, Deserialize)]
struct Evidence {
    temp: PathBuf,
    dev: u64,
    ino: u64,
    created: Option<std::time::SystemTime>,
    expected: Option<String>,
    published: bool,
    durable: bool,
    confirmed: Option<String>,
}

#[derive(Serialize, Deserialize)]
struct Intent {
    v: u8,
    job: String,
    owner: u32,
    inputs: Inputs,
    identity: Option<Value>,
    stage: String,
    zip: Option<Evidence>,
    project: Option<Evidence>,
}

struct Job {
    dir: PathBuf,
    lease: File,
    state: Intent,
}

fn root() -> Result<PathBuf> {
    let path = PathBuf::from(std::env::var_os("HOME").context("Falta HOME")?)
        .join(".local/share/fm1-companion/transfers-v1");
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&path)?;
    let meta = path.symlink_metadata()?;
    ensure!(
        meta.is_dir() && meta.mode() & 0o077 == 0,
        "Se necesita una carpeta privada para las capturas"
    );
    Ok(path)
}

fn digest(path: &Path) -> Result<String> {
    let mut sha = Sha256::new();
    io::copy(&mut File::open(path)?, &mut sha)?;
    Ok(format!("{:x}", sha.finalize()))
}

fn validate(path: &Path, project: bool) -> Result<()> {
    if project {
        RenderInput::open(path)?.editor_info()?;
    } else {
        let image = Image::open(path)?;
        ensure!(
            image.checked && image.manifest["source"] == "G1 USB-MIDI",
            "Copia G1 sin verificar"
        );
    }
    Ok(())
}

impl Evidence {
    fn same_file(&self, path: &Path) -> bool {
        path.symlink_metadata()
            .is_ok_and(|m| m.is_file() && m.dev() == self.dev && m.ino() == self.ino)
    }

    fn matches(&self, path: &Path) -> bool {
        self.same_file(path) && self.expected.is_some() && digest(path).ok() == self.expected
    }
}

fn reconcile(path: &Path, evidence: Option<&Evidence>, project: bool) -> Value {
    let status = if let Some(e) = evidence {
        if !e.published
            && e.temp != path
            && e.temp.parent() == path.parent()
            && e.temp
                .file_name()
                .is_some_and(|s| s.as_encoded_bytes().starts_with(b".fm1-"))
            && (e.matches(&e.temp)
                || (e.expected.is_none()
                    && e.created.is_some()
                    && e.same_file(&e.temp)
                    && e.temp.symlink_metadata().and_then(|m| m.created()).ok() == e.created))
        {
            let _ = fs::remove_file(&e.temp);
        }
        if !path.try_exists().unwrap_or(true) {
            "missing"
        } else if !e.matches(path)
            || !e.published
            || (e.confirmed.is_some() && e.confirmed != e.expected)
        {
            "uncertain"
        } else if !e.durable || validate(path, project).is_err() {
            "pending"
        } else {
            "verified"
        }
    } else if path.try_exists().unwrap_or(true) {
        "uncertain"
    } else {
        "missing"
    };
    json!({"path":path,"status":status})
}

impl Job {
    fn prepare(root: &Path, inputs: Inputs, identity: Option<Value>) -> Result<Self> {
        if let Some(info) = &identity {
            validate_info(info)?;
        }
        let dir = Builder::new()
            .prefix("job-")
            .rand_bytes(24)
            .tempdir_in(root)?
            .keep();
        let lease = File::open(&dir)?;
        lease.try_lock()?;
        let job = dir.file_name().unwrap().to_string_lossy().into_owned();
        let state = Intent {
            v: 1,
            job,
            owner: std::process::id(),
            inputs,
            identity,
            stage: "prepared".into(),
            zip: None,
            project: None,
        };
        let task = Self { dir, lease, state };
        task.save()?;
        File::open(root)?.sync_all()?;
        Ok(task)
    }

    fn acquire(root: &Path, id: &str) -> Result<Option<Self>> {
        ensure!(
            id.strip_prefix("job-")
                .is_some_and(|s| s.len() == 24 && s.bytes().all(|b| b.is_ascii_alphanumeric())),
            "ID de captura incorrecto"
        );
        let dir = root.join(id);
        ensure!(
            dir.symlink_metadata()?.is_dir(),
            "Directorio de captura incorrecto"
        );
        let lease = File::open(&dir)?;
        match lease.try_lock() {
            Ok(()) => (),
            Err(fs::TryLockError::WouldBlock) => return Ok(None),
            Err(e) => return Err(e.into()),
        }
        let state: Intent =
            serde_json::from_reader(File::open(dir.join("state.json"))?.take(65536))?;
        ensure!(state.v == 1 && state.job == id, "Intención incompatible");
        Ok(Some(Self { dir, lease, state }))
    }

    fn save(&self) -> Result<()> {
        let mut f = NamedTempFile::new_in(&self.dir)?;
        serde_json::to_writer(&mut f, &self.state)?;
        f.as_file().sync_all()?;
        f.persist(self.dir.join("state.json"))?;
        self.lease.sync_all()?;
        Ok(())
    }

    fn stage(&mut self, stage: &str) -> Result<()> {
        self.state.stage = stage.into();
        self.save()
    }

    fn claim(&mut self, inputs: &Inputs) -> Result<()> {
        ensure!(
            self.state.stage == "prepared" && self.state.inputs == *inputs,
            "Intención caducada o entrada distinta"
        );
        self.state.owner = std::process::id();
        self.stage("reserving")
    }

    fn recover(&mut self) -> Result<Value> {
        if self.state.stage == "prepared" {
            self.stage("invalidated")?;
        }
        let s = &self.state;
        Ok(json!({"v":1,"job":s.job,"stage":s.stage,
            "zip": reconcile(&s.inputs.zip,s.zip.as_ref(),false),
            "project": s.inputs.project.as_ref().map(|p| reconcile(p,s.project.as_ref(),true))}))
    }

    fn evidence(&mut self, project: bool) -> &mut Option<Evidence> {
        if project {
            &mut self.state.project
        } else {
            &mut self.state.zip
        }
    }

    fn publish(
        &mut self,
        project: bool,
        write: impl FnOnce(&mut File) -> Result<()>,
        events: &mut Events,
    ) -> Result<()> {
        let (path, suffix, checking, role) = if project {
            (
                self.state.inputs.project.clone().unwrap(),
                ".json",
                "checkingProject",
                "project",
            )
        } else {
            (self.state.inputs.zip.clone(), ".zip", "checking", "zip")
        };
        let dir = path.parent().context("Falta carpeta de destino")?;
        let mut temp = Builder::new()
            .prefix(".fm1-")
            .suffix(suffix)
            .tempfile_in(dir)?;
        let meta = temp.as_file().metadata()?;
        *self.evidence(project) = Some(Evidence {
            temp: temp.path().into(),
            dev: meta.dev(),
            ino: meta.ino(),
            created: meta.created().ok(),
            expected: None,
            published: false,
            durable: false,
            confirmed: None,
        });
        self.save()?;
        write(temp.as_file_mut())?;
        temp.as_file().sync_all()?;
        validate(temp.path(), project)?;
        let expected = digest(temp.path())?;
        self.evidence(project).as_mut().unwrap().expected = Some(expected.clone());
        self.save()?;
        temp.persist_noclobber(&path)
            .context("No se pudo publicar sin sobrescribir")?;
        self.evidence(project).as_mut().unwrap().published = true;
        self.save()?;
        File::open(dir)?.sync_all()?;
        self.evidence(project).as_mut().unwrap().durable = true;
        self.stage(checking)?;
        events.stage(checking);
        validate(&path, project)?;
        let e = self.evidence(project).as_mut().unwrap();
        ensure!(e.matches(&path), "El destino cambió durante la publicación");
        e.confirmed = Some(expected.clone());
        self.save()?;
        events.emit("artifact", json!({"role":role,"sha256":expected}));
        if !events.typed {
            println!("Guardado y verificado: {}", path.display());
        }
        Ok(())
    }
}

struct Events {
    typed: bool,
    id: String,
    seq: u32,
}

impl Events {
    fn emit(&mut self, kind: &str, data: Value) {
        if self.typed {
            self.seq += 1;
            // EPIPE means the window disappeared. The journal and lease
            // remain authoritative; never panic while holding the device.
            let _ = writeln!(
                io::stdout().lock(),
                "{}",
                json!({"v":1,"job":self.id,"seq":self.seq,"kind":kind,"data":data})
            );
        }
    }
    fn stage(&mut self, name: &str) {
        self.emit("stage", json!({"name":name}));
    }
}

pub fn info(port: &str, recover: Option<&str>, exact: bool) -> Result<()> {
    let report = if let Some(id) = recover {
        match Job::acquire(&root()?, id)? {
            Some(mut job) => job.recover()?,
            None => json!({"v":1,"job":id,"stage":"running"}),
        }
    } else {
        (if exact {
            Device::open_exact(port)
        } else {
            Device::open(port)
        })
        .context("Comprueba los permisos MIDI y el puerto elegido")?
        .info()?
    };
    println!("{report}");
    Ok(())
}

fn destination(path: &Path, ext: &str) -> Result<PathBuf> {
    ensure!(
        path.extension().is_some_and(|e| e == ext),
        "Destino esperado: .{ext}"
    );
    Ok(std::path::absolute(path)?)
}

static CANCEL: AtomicBool = AtomicBool::new(false);

#[derive(Debug)]
struct Cancelled;

impl std::fmt::Display for Cancelled {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Lectura cancelada")
    }
}

impl std::error::Error for Cancelled {}

fn check() -> Result<()> {
    ensure!(!CANCEL.load(Ordering::Relaxed), Cancelled);
    Ok(())
}

fn execute(job: &mut Job, events: &mut Events) -> Result<()> {
    for path in std::iter::once(&job.state.inputs.zip).chain(job.state.inputs.project.iter()) {
        ensure!(!path.try_exists()?, "Destino ocupado; elige otro nombre");
        let dir = path.parent().context("Falta carpeta")?;
        fs::create_dir_all(dir)?;
        NamedTempFile::new_in(dir).context("Comprueba permisos y espacio de destino")?;
    }
    events.stage("reserving");
    let port = &job.state.inputs.port;
    let mut device = if job.state.identity.is_some() {
        Device::open_exact(port)?
    } else {
        Device::open(port)?
    };
    let info = device.info()?;
    if let Some(expected) = &job.state.identity {
        ensure!(
            expected == &info,
            "El origen cambió; vuelve a elegir el puerto"
        );
    } else {
        println!("{info}");
        job.state.identity = Some(info.clone());
    }
    job.stage("reading")?;
    events.stage("reading");
    let image = device.dump(info, |bytes| {
        check()?;
        if bytes % 32768 == 0 {
            if events.typed {
                events.emit("progress", json!({"bytes":bytes}));
            } else {
                eprintln!("{} KiB / 1024 KiB", bytes / 1024);
            }
        }
        Ok(())
    })?;
    drop(device);
    check()?;
    publish_capture(job, events, &image)
}

fn publish_capture(job: &mut Job, events: &mut Events, image: &Image) -> Result<()> {
    job.stage("publishing")?;
    events.stage("publishing");
    job.publish(false, |f| image.import(f), events)?;
    if job.state.inputs.project.is_some() && check().is_ok() {
        job.stage("converting")?;
        events.stage("converting");
        let doc = project::convert(image)
            .context("Copia verificada. Reintenta la conversión desde el ZIP")?;
        RenderInput::build(&doc)?;
        if check().is_ok() {
            job.stage("savingProject")?;
            events.stage("savingProject");
            job.publish(true, |f| Ok(serde_json::to_writer(f, &doc)?), events)?;
        }
    }
    job.stage("done")
}

pub fn run(port: &str, zip: &Path, project: Option<&Path>, options: &Options) -> Result<()> {
    let mut events = Events {
        typed: options.job.is_some(),
        id: options.job.clone().unwrap_or_default(),
        seq: 0,
    };
    let result = (|| {
        let inputs = Inputs {
            port: port.to_owned(),
            zip: destination(zip, "zip")?,
            project: project.map(|p| destination(p, "json")).transpose()?,
        };
        let root = root()?;
        let mut job = if let Some(id) = &options.job {
            let task = Job::acquire(&root, id)?.context("Trabajo en curso")?;
            validate_info(
                task.state
                    .identity
                    .as_ref()
                    .context("Falta origen confirmado")?,
            )?;
            task
        } else {
            let identity = options
                .prepare
                .as_deref()
                .map(serde_json::from_str)
                .transpose()?;
            let task = Job::prepare(&root, inputs.clone(), identity)?;
            if options.prepare.is_some() {
                println!("{}", json!({"v":1,"job":task.state.job}));
                return Ok(());
            }
            eprintln!("Trabajo: {}", task.state.job);
            task
        };
        ctrlc::set_handler(|| CANCEL.store(true, Ordering::Relaxed))?;
        job.claim(&inputs)?;
        execute(&mut job, &mut events)
    })();
    match &result {
        Ok(()) => events.emit("done", json!({})),
        Err(e) if e.downcast_ref::<Cancelled>().is_some() => events.emit("cancelled", json!({})),
        Err(e) => {
            let (code, remedy) = match e.downcast_ref::<io::Error>().map(io::Error::kind) {
                Some(io::ErrorKind::PermissionDenied) => (
                    "permission",
                    "Comprueba los permisos de MIDI y de la carpeta.",
                ),
                Some(io::ErrorKind::StorageFull) => {
                    ("space", "Libera espacio o elige otra carpeta.")
                }
                _ => (
                    "transfer",
                    "Revisa la copia local antes de repetir la operación.",
                ),
            };
            events.emit("error", json!({"code":code,"remedy":remedy}));
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use crc32fast::hash;
    use g1_core::flash::SIZE;

    fn image() -> Image {
        // A single published GFP1 work file with a one-beat G1W1 loop.
        let mut work = vec![0; 12 + 3344 + 2364];
        work[..4].copy_from_slice(b"G1W1");
        work[4..8].copy_from_slice(&3344u32.to_le_bytes());
        work[8..12].copy_from_slice(&2364u32.to_le_bytes());
        work[12..17].copy_from_slice(b"H1H1\x09");
        work[24] = 120;
        work[3356..3372].copy_from_slice(b"H1LP\x02\0\0\0\x60\0\0\0H1SG");
        let mut bytes = vec![255; SIZE];
        let sector = &mut bytes[0xa3000..0xa4000];
        sector[..8].copy_from_slice(b"G1FSGFP1");
        sector[16..20].fill(0);
        sector[24..28].copy_from_slice(&0xa3u32.to_le_bytes());
        let mut root = [255; 256];
        root[..8].copy_from_slice(b"G1PG\x02\x01\x6c\0");
        root[16..20].fill(0);
        root[24..28].copy_from_slice(&(work.len() as u32).to_le_bytes());
        root[28..32].copy_from_slice(&hash(&work).to_le_bytes());
        root[32] = 4;
        for (i, chunk) in work.chunks(1640).enumerate() {
            let page = &mut sector[(i + 1) * 256..(i + 2) * 256];
            page[..6].copy_from_slice(b"G1PG\x01\x01");
            page[16..18].fill(0);
            let mut used = 0u16;
            let mut rest = chunk;
            while let Some(&v) = rest.first() {
                let n = rest.iter().take(128).take_while(|&&b| b == v).count();
                let pos = 24 + used as usize;
                page[pos..pos + 2].copy_from_slice(&[127 + n as u8, v]);
                used += 2;
                rest = &rest[n..];
            }
            page[6..8].copy_from_slice(&used.to_le_bytes());
            let desc = &mut root[88 + 11 * i..];
            desc[..8].copy_from_slice(&(i as u64 + 2).to_le_bytes());
            desc[8..10].copy_from_slice(&(chunk.len() as u16).to_le_bytes());
            desc[10] = 1;
        }
        sector[1280..1536].copy_from_slice(&root);
        for (i, page) in sector.chunks_exact_mut(256).take(6).enumerate() {
            page[8..16].copy_from_slice(&(i as u64 + 1).to_le_bytes());
            page[20..24].fill(0);
            let mut crc = crc32fast::Hasher::new_with_initial(0x31504647);
            crc.update(page);
            page[20..24].copy_from_slice(&crc.finalize().to_le_bytes());
        }
        let manifest = json!({"schema":1,"source":"G1 USB-MIDI","size":SIZE,
            "model":"FM-1","firmware":"G1","version":"0.2.0","identity":"FM-1_471000200",
            "map":2,"base":"H1@144e131","protocol":1,"page_size":256,"session":5,"flash_read":true,
            "crc32":hash(&bytes),"sha256":format!("{:x}", Sha256::digest(&bytes))});
        Image {
            bytes,
            manifest,
            checked: true,
        }
    }

    fn inputs(root: &Path) -> Inputs {
        Inputs {
            port: "synthetic".into(),
            zip: root.join("take.zip"),
            project: Some(root.join("take.json")),
        }
    }

    fn events() -> Events {
        Events {
            typed: false,
            id: String::new(),
            seq: 0,
        }
    }

    #[test]
    fn live_lease_and_delayed_launch() -> Result<()> {
        let root = tempfile::tempdir()?;
        let root = root.path();
        let job = Job::prepare(root, inputs(root), None)?;
        let id = job.state.job.clone();
        assert!(Job::acquire(root, &id)?.is_none());
        drop(job);
        let mut recovery = Job::acquire(root, &id)?.unwrap();
        assert_eq!(recovery.recover()?["stage"], "invalidated");
        drop(recovery);
        assert!(Job::acquire(root, &id)?
            .unwrap()
            .claim(&inputs(root))
            .is_err());
        Ok(())
    }

    #[test]
    fn native_publication_without_terminal_and_replacement() -> Result<()> {
        let root = tempfile::tempdir()?;
        let root = root.path();
        let mut job = Job::prepare(root, inputs(root), None)?;
        job.claim(&inputs(root))?;
        let id = job.state.job.clone();
        publish_capture(&mut job, &mut events(), &image())?;
        drop(job);
        let mut recovery = Job::acquire(root, &id)?.unwrap();
        let report = recovery.recover()?;
        assert_eq!(report["zip"]["status"], "verified");
        assert_eq!(report["project"]["status"], "verified");
        // Simulate missing directory sync, and a crash between rename
        // and journal commit. Bytes alone do not prove ownership.
        recovery.state.zip.as_mut().unwrap().durable = false;
        assert_eq!(recovery.recover()?["zip"]["status"], "pending");
        recovery.state.zip.as_mut().unwrap().published = false;
        assert_eq!(recovery.recover()?["zip"]["status"], "uncertain");
        let project = root.join("take.json");
        fs::copy(&project, root.join("other"))?;
        fs::rename(root.join("other"), &project)?;
        assert_eq!(recovery.recover()?["project"]["status"], "uncertain");
        assert!(project.exists());
        Ok(())
    }

    #[test]
    fn lost_race_keeps_foreign_json_and_verified_zip() -> Result<()> {
        let root = tempfile::tempdir()?;
        let root = root.path();
        let mut job = Job::prepare(root, inputs(root), None)?;
        fs::write(root.join("take.json"), "foreign")?;
        assert!(publish_capture(&mut job, &mut events(), &image()).is_err());
        let report = job.recover()?;
        assert_eq!(report["zip"]["status"], "verified");
        assert_eq!(report["project"]["status"], "uncertain");
        assert_eq!(fs::read_to_string(root.join("take.json"))?, "foreign");
        Ok(())
    }
}
