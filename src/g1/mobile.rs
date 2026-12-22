//! Private pull bridge. Only the protocol worker can produce a transmission.
use super::*;
use std::{
    fs::File,
    path::Path,
    sync::{mpsc, Mutex},
};

struct Link {
    token: u32,
    tx: mpsc::SyncSender<Value>,
    rx: mpsc::Receiver<Vec<u8>>,
    bytes: usize,
    cancelled: bool,
}

impl Protocol for Link {
    fn token(&self) -> u32 {
        self.token
    }

    fn ask<T>(&mut self, frame: &[u8], decode: impl Fn(&[u8]) -> Option<T>) -> Result<Option<T>> {
        let abort = frame.get(5) == Some(&b'A');
        let deadline = Instant::now() + Duration::from_secs(1);
        let mut send = frame;
        loop {
            ensure!(!self.cancelled || abort, "Lectura cancelada");
            let Some(left) = deadline.checked_duration_since(Instant::now()) else {
                return Ok(None);
            };
            self.tx.send(json!({
                "tx":send,"abort":request(b'A',self.token,0),
                "bytes":self.bytes,"ms":left.as_millis().clamp(1,1000)
            }))?;
            // Never queue a retry behind an unconsumed request.
            let reply = self.rx.recv_timeout(Duration::from_secs(3))?;
            match reply.as_slice() {
                [1] => {
                    self.cancelled = true;
                    bail!("Lectura cancelada")
                }
                [2] => bail!("Conexión perdida. Vuelve a elegir el par."),
                [] => return Ok(None),
                _ if Instant::now() > deadline => return Ok(None),
                _ => {
                    if let Some(value) = decode(&reply) {
                        return Ok(Some(value));
                    }
                }
            }
            send = &[];
        }
    }
}

fn save(root: &Path, image: &Image) -> Result<Value> {
    // Hidden staging directory on the same filesystem; no visible partial.
    let prefix = format!(".g1-{}-", std::process::id());
    let staging = tempfile::Builder::new().prefix(&prefix).tempdir_in(root)?;
    let zip = staging.path().join("captura.zip");
    image.import(
        &mut File::options()
            .create_new(true)
            .read(true)
            .write(true)
            .open(&zip)?,
    )?;
    let check = Image::open(&zip)?;
    ensure!(
        check.checked && check.manifest == image.manifest && check.bytes == image.bytes,
        "ZIP incorrecto"
    );
    let name = format!(
        "take-{}-{}",
        SystemTime::now().duration_since(UNIX_EPOCH)?.as_millis(),
        staging
            .path()
            .file_name()
            .unwrap()
            .to_string_lossy()
            .trim_start_matches(&prefix)
    );
    let dest = root.join(&name);
    ensure!(!dest.try_exists()?, "Toma existente");
    std::fs::rename(staging.path(), dest)?;
    let _ = File::open(root).and_then(|d| d.sync_all());
    Ok(json!({"take":name,"sha256":check.manifest["sha256"]}))
}

impl Link {
    fn run(&mut self, root: &str) -> Result<Value> {
        let info = self.info()?;
        if root.is_empty() {
            return Ok(json!({"info":info}));
        }
        let image = read_session(
            self.token,
            info,
            |_| Ok(()),
            |op, index| {
                if op == b'A' {
                    let a = request(op, self.token, 0);
                    ensure!(
                        matches!(self.ask(&a, |f| response(&a, f)), Ok(Some((0 | 2, _)))),
                        "Sin confirmación de liberación. Espera la caducidad."
                    );
                    self.tx.send(json!({"released":true}))?;
                    return Ok(vec![]);
                }
                let data = self.command(op, index)?;
                if op == b'R' && data.len() == PAGE {
                    self.bytes += PAGE
                }
                Ok(data)
            },
        )?;
        self.tx.send(json!({"publishing":true,"released":true}))?;
        save(Path::new(root), &image)
            .map_err(|_| anyhow!("No se pudo verificar el ZIP. Comprueba el espacio libre."))
    }
}

struct Job {
    id: u32,
    events: mpsc::Receiver<Value>,
    replies: mpsc::SyncSender<Vec<u8>>,
    waiting: bool,
}
static JOB: Mutex<Option<Job>> = Mutex::new(None);

fn step(id: u32, data: &[u8]) -> Result<Value> {
    let mut slot = JOB.lock().map_err(|_| anyhow!("G1"))?;
    if id == 0 {
        ensure!(slot.is_none(), "Ocupado");
        let root = std::str::from_utf8(data)?.to_owned();
        static NEXT: std::sync::OnceLock<std::sync::atomic::AtomicU32> = std::sync::OnceLock::new();
        let seed = SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos() as u32;
        let token = NEXT
            .get_or_init(|| std::sync::atomic::AtomicU32::new(seed))
            .fetch_add(1, std::sync::atomic::Ordering::Relaxed)
            % 0x0fff_ffff
            + 1;
        let (tx, events) = mpsc::sync_channel(1);
        let (replies, rx) = mpsc::sync_channel(1);
        std::thread::Builder::new().spawn(move || {
            let mut link = Link {
                token,
                tx,
                rx,
                bytes: 0,
                cancelled: false,
            };
            let terminal = link
                .run(&root)
                .unwrap_or_else(|e| json!({"error":format!("{e:#}")}));
            let _ = link.tx.send(terminal);
        })?;
        *slot = Some(Job {
            id: token,
            events,
            replies,
            waiting: false,
        });
        return Ok(json!({"id":token}));
    }
    let job = slot
        .as_mut()
        .filter(|j| j.id == id)
        .context("Sesión incorrecta")?;
    if data == [3] {
        *slot = None;
        return Ok(json!({}));
    }
    if job.waiting {
        ensure!(data.len() <= 320, "Trama larga");
        job.replies.try_send(data.to_vec())?;
        job.waiting = false;
    }
    match job.events.recv_timeout(Duration::from_millis(1)) {
        Ok(event) => {
            job.waiting = event.get("tx").is_some();
            Ok(event)
        }
        Err(mpsc::RecvTimeoutError::Timeout) => Ok(json!({})),
        Err(e) => Err(e.into()),
    }
}

/// # Safety
/// Caller owns 8192 writable bytes; first n initialized. Returns JSON byte count.
/// id=0 starts (empty input: identify, otherwise private root UTF-8).
/// Reply: frame, timeout (empty), cancel/disconnect/close ([1]/[2]/[3]).
#[no_mangle]
pub unsafe extern "C" fn fm1_g1_step(id: u32, buf: *mut u8, n: usize) -> i32 {
    if buf.is_null() || n > 4096 {
        return -1;
    }
    std::panic::catch_unwind(|| {
        let Ok(value) = step(id, std::slice::from_raw_parts(buf, n)) else {
            return -1;
        };
        let out = value.to_string();
        if out.len() > 8192 {
            return -1;
        }
        std::ptr::copy_nonoverlapping(out.as_ptr(), buf, out.len());
        out.len() as i32
    })
    .unwrap_or(-1)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn identity_frame(id: &[u8]) -> Vec<u8> {
        let mut raw = [0u8; 34];
        raw[..6].copy_from_slice(&[0, 89, 17, 27, 0, 0]);
        raw[6..6 + id.len()].copy_from_slice(id);
        raw[33] = 255 - raw[6..].iter().copied().fold(0u8, u8::wrapping_add);
        let mut f = vec![0; 41];
        f[0] = 240;
        f[40] = 247;
        for i in 0..272 {
            f[1 + i / 7] |= ((raw[i / 8] >> (i % 8)) & 1) << (i % 7);
        }
        f
    }

    struct Probe<'a> {
        short: &'a [u8],
        full: &'a [u8],
        details: &'a [u8],
    }

    impl Protocol for Probe<'_> {
        fn token(&self) -> u32 {
            1
        }
        fn ask<T>(
            &mut self,
            frame: &[u8],
            decode: impl Fn(&[u8]) -> Option<T>,
        ) -> Result<Option<T>> {
            let response = if frame == QUERY {
                identity_frame(self.short)
            } else if frame == FULL {
                assert_eq!(self.short, b"FM-1_471");
                identity_frame(self.full)
            } else {
                assert_eq!(frame, request(b'I', self.token(), 0));
                assert!(!self.details.is_empty());
                reply(frame, self.details)
            };
            Ok(decode(&response))
        }
    }

    #[test]
    fn only_supported_g1_identities_and_read_maps() {
        let short = b"FM-1_471";
        let full = b"FM-1_471000200";
        assert!(Probe {
            short: b"FM-1_015",
            full,
            details: b""
        }
        .info()
        .is_err());
        for bad in [b"FM-1_015".as_slice(), b"FM-1_471junk", b"FM-1_47100020"] {
            assert!(Probe {
                short,
                full: bad,
                details: b""
            }
            .info()
            .is_err());
        }
        for map in 1..=5 {
            let text = format!("G1 0.2.0 opaque 1 1048576 256 {map} READ");
            let info = Probe {
                short,
                full,
                details: text.as_bytes(),
            }
            .info();
            assert_eq!(info.is_ok(), (2..=4).contains(&map));
            if let Ok(info) = info {
                assert_eq!(info["base"], "opaque");
                assert_eq!(info["map"], map);
            }
        }
        for text in [
            "G1 0.2.0 opaque 2 1048576 256 2 READ",
            "G1 0.1.0 opaque 1 1048576 256 2 READ",
            "G1 0.2.0 opaque 1 1048576 256 2 NONE",
            "OTHER 0.2.0 opaque 1 1048576 256 2 READ",
        ] {
            assert!(Probe {
                short,
                full,
                details: text.as_bytes()
            }
            .info()
            .is_err());
        }
    }

    fn reply(req: &[u8], data: &[u8]) -> Vec<u8> {
        let mut f = req[..12].to_vec();
        f[5] = f[5].to_ascii_lowercase();
        f.push(0);
        let mut crc = crc32fast::Hasher::new();
        crc.update(&f[1..]);
        crc.update(data);
        for chunk in data.chunks(7) {
            f.push(
                chunk
                    .iter()
                    .enumerate()
                    .fold(0, |mask, (i, b)| mask | ((b >> 7) << i)),
            );
            f.extend(chunk.iter().map(|b| b & 127));
        }
        f.extend(digits::<5>(crc.finalize()));
        f.push(247);
        f
    }

    #[test]
    fn mobile_pull_session_requires_verified_end_and_fresh_handle() {
        let dir = tempfile::tempdir().unwrap();
        for fault in ["cancel", "missing", "crc", "ok"] {
            let id = step(0, dir.path().to_str().unwrap().as_bytes()).unwrap()["id"]
                .as_u64()
                .unwrap() as u32;
            assert!(step(0, &[]).is_err());
            let mut rx = vec![];
            let mut pages = 0;
            let mut ends = 0;
            let mut aborts = 0;
            let mut bad_frame = true;
            let mut last = vec![];
            loop {
                let e = step(id, &rx).unwrap();
                rx.clear();
                if e["error"].is_string() || e["take"].is_string() {
                    assert_eq!(e["take"].is_string(), fault == "ok", "{e}");
                    if let Some(name) = e["take"].as_str() {
                        let img = Image::open(&dir.path().join(name).join("captura.zip")).unwrap();
                        assert_eq!(img.bytes, vec![0xab; SIZE]);
                        assert_eq!(img.manifest["sha256"], e["sha256"]);
                    } else {
                        assert_eq!(dir.path().read_dir().unwrap().count(), 0);
                    }
                    break;
                }
                if e["tx"].is_null() {
                    continue;
                }
                let tx: Vec<u8> = serde_json::from_value(e["tx"].clone()).unwrap();
                if tx == QUERY || tx == FULL {
                    rx = identity_frame(b"FM-1_471");
                    continue;
                }
                if tx.is_empty() {
                    rx = reply(&last, &[0xab; PAGE]);
                    pages += 1;
                    continue;
                }
                let op = tx[5];
                assert_eq!(tx, request(op, id, if op == b'R' { pages } else { 0 }));
                rx = match op {
                    b'I' => reply(&tx, b"G1 0.2.0 H1@144e131 1 1048576 256 2 READ"),
                    b'B' => reply(&tx, &[]),
                    b'R' if fault == "cancel" => vec![1],
                    b'R' if bad_frame => {
                        bad_frame = false;
                        last = tx;
                        let mut corrupted = reply(&last, &[0xab; PAGE]);
                        corrupted[40] ^= 1;
                        corrupted
                    }
                    b'R' => {
                        pages += 1;
                        reply(&tx, &[0xab; PAGE])
                    }
                    b'E' => {
                        ends += 1;
                        assert_eq!(pages, 4096);
                        if fault == "missing" {
                            vec![]
                        } else {
                            let mut end = (SIZE as u32).to_le_bytes().to_vec();
                            end.extend(crc32fast::hash(&vec![0xab; SIZE]).to_le_bytes());
                            if fault == "crc" {
                                end[4] ^= 1
                            }
                            reply(&tx, &end)
                        }
                    }
                    b'A' => {
                        aborts += 1;
                        reply(&tx, &[])
                    }
                    _ => panic!("unexpected opcode"),
                };
            }
            assert_eq!(ends, usize::from(fault != "cancel"));
            assert_eq!(aborts, usize::from(fault != "ok"));
            step(id, &[3]).unwrap();
            assert!(step(id, &[]).is_err());
        }
    }
}
