//! G1 v1 USB-MIDI client. One request in flight; no flash write operations.
use crate::{archive::Image, flash::SIZE};
use anyhow::{anyhow, bail, ensure, Context, Result};
#[cfg(feature = "midir")]
use midir::{Ignore, MidiInput, MidiInputConnection, MidiOutput, MidiOutputConnection};
use serde_json::{json, Value};
#[cfg(feature = "midir")]
use std::sync::mpsc::{sync_channel, Receiver};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
mod mobile;

const QUERY: &[u8] = &[240, 0, 50, 69, 0, 0, 0, 64, 127, 247];
const FULL: &[u8] = &[240, 0, 50, 69, 8, 0, 0, 64, 0, 126, 1, 247];
const PAGE: usize = 256;

// Standard FM-1 identity uses a 7-bit bitstream.
fn identity(frame: &[u8]) -> Option<String> {
    if frame.len() != 41 || frame[0] != 240 || frame[40] != 247 {
        return None;
    }
    let (mut acc, mut bits) = (0u16, 0);
    let mut raw = Vec::new();
    for &v in &frame[1..40] {
        if v >= 128 {
            return None;
        }
        acc |= u16::from(v) << bits;
        bits += 7;
        if bits >= 8 {
            raw.push(acc as u8);
            bits -= 8;
            acc >>= 8;
        }
    }
    if !raw.starts_with(&[0, 89, 17, 27, 0, 0])
        || raw[6..].iter().copied().fold(0u8, u8::wrapping_add) != 255
    {
        return None;
    }
    let text = std::str::from_utf8(raw[6..30].split(|&b| b == 0).next()?).ok()?;
    Some(text.to_owned())
}

fn g1_version(id: &str) -> Result<Option<String>> {
    let suffix = id.strip_prefix("FM-1_471").context("Se requiere FM-1 G1")?;
    if suffix.is_empty() {
        return Ok(None);
    }
    ensure!(
        suffix.len() == 6 && suffix.bytes().all(|v| v.is_ascii_digit()),
        "Identidad G1 incorrecta"
    );
    Ok(Some(format!(
        "{}.{}.{}",
        suffix[..2].parse::<u8>()?,
        suffix[2..4].parse::<u8>()?,
        suffix[4..].parse::<u8>()?
    )))
}

/// Check both the live handshake and any saved capture intent before reading.
pub fn validate_info(info: &Value) -> Result<()> {
    let version = g1_version(info["identity"].as_str().context("Falta identidad G1")?)?;
    ensure!(
        info["model"] == "FM-1"
            && info["firmware"] == "G1"
            && info["version"].as_str().is_some_and(|v| !v.is_empty())
            && version.is_none_or(|v| info["version"] == v)
            && info["flash_read"] == true
            && info["protocol"] == 1
            && matches!(info["map"].as_u64(), Some(2..=4))
            && info["size"] == SIZE
            && info["page_size"] == PAGE,
        "Se requiere FM-1 G1 con lectura de flash, protocolo 1 y mapa 2, 3 o 4"
    );
    Ok(())
}

fn digits<const N: usize>(v: u32) -> [u8; N] {
    std::array::from_fn(|i| ((v >> (7 * i)) & 127) as u8)
}

fn request(op: u8, token: u32, index: usize) -> Vec<u8> {
    let mut frame = vec![240, 125, b'g', b'1', 1, op];
    frame.extend(digits::<4>(token));
    frame.extend(digits::<2>(index as u32));
    frame.extend(digits::<5>(crc32fast::hash(&frame[1..])));
    frame.push(247);
    frame
}

fn response(req: &[u8], f: &[u8]) -> Option<(u8, Vec<u8>)> {
    if !(19..=312).contains(&f.len())
        || f[..5] != req[..5]
        || f[5] != req[5].to_ascii_lowercase()
        || f[6..12] != req[6..12]
        || f.last() != Some(&247)
        || f[1..f.len() - 1].iter().any(|&v| v > 127)
    {
        return None;
    }
    let end = f.len() - 6;
    let mut data = Vec::new();
    for chunk in f[13..end].chunks(8) {
        let (&hi, low) = chunk.split_first()?;
        if low.is_empty() || hi >> low.len() != 0 {
            return None;
        }
        for (i, &v) in low.iter().enumerate() {
            data.push(v | (((hi >> i) & 1) << 7));
        }
    }
    let mut crc = crc32fast::Hasher::new();
    crc.update(&f[1..13]);
    crc.update(&data);
    (digits::<5>(crc.finalize()) == f[end..end + 5]).then_some((f[12], data))
}

#[cfg(feature = "midir")]
pub struct Device {
    _input: MidiInputConnection<()>,
    output: MidiOutputConnection,
    rx: Receiver<Vec<u8>>,
    token: u32,
    // Drop after both connections.
    #[cfg(target_os = "linux")]
    _lease: linux::Lease,
}

#[cfg(all(feature = "midir", target_os = "linux"))]
mod linux {
    use super::*;
    use std::{
        fs::{File, OpenOptions},
        os::unix::fs::OpenOptionsExt,
        path::Path,
    };

    // ALSA sequencer appends client:port to both midir and RtMidi names.
    // Unknown aliases must exclude even clients that resolved their pair.
    pub struct Lease {
        _pair: Option<File>,
        _backend: File,
    }

    pub fn acquire(root: &Path, name: &str) -> Result<Lease> {
        let pair = name.rsplit_once(' ').and_then(|(_, suffix)| {
            let (c, p) = suffix.split_once(':')?;
            Some((c.parse::<u8>().ok()?, p.parse::<u8>().ok()?))
        });
        let lock = |key: &str, shared: bool| -> Result<File> {
            let path = root.join(format!("fm1-alsa-v1-{key}.lock"));
            // Stable flock inodes, never unlink. Read-only suffices on Linux.
            let file = match OpenOptions::new()
                .create_new(true)
                .write(true)
                .mode(0o444)
                .open(&path)
            {
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => OpenOptions::new()
                    .read(true)
                    .custom_flags(0x20000 | 0x800)
                    .open(path)?, // O_NOFOLLOW | O_NONBLOCK
                other => other?,
            };
            ensure!(file.metadata()?.is_file(), "Reserva MIDI incorrecta");
            if shared {
                file.try_lock_shared()
            } else {
                file.try_lock()
            }
            .context("Puerto MIDI ocupado. Cierra la otra consulta o captura.")?;
            Ok(file)
        };
        let backend = lock("all", pair.is_some())?;
        let pair = pair
            .map(|(c, p)| lock(&format!("{c}-{p}"), false))
            .transpose()?;
        Ok(Lease {
            _backend: backend,
            _pair: pair,
        })
    }

    #[test]
    fn aliases_and_unknown_ports_exclude_each_other() {
        let root = tempfile::tempdir().unwrap();
        let take = |name| acquire(root.path(), name);
        let first = take("FM 014:0").unwrap();
        assert!(take("alias 14:0").is_err());
        assert!(take("other 15:0").is_ok());
        assert!(take("unknown").is_err());
        drop(first);
        let _global = take("unknown").unwrap();
        assert!(take("FM 14:0").is_err());
    }
}

#[test]
fn match_page_session_crc_and_7bit_mask() {
    let req = request(b'R', 8438017, 4095);
    assert_eq!(
        req,
        [240, 125, 103, 49, 1, 82, 1, 2, 3, 4, 127, 31, 59, 101, 61, 105, 10, 247]
    );
    let mut reply = [
        240, 125, 103, 49, 1, 114, 1, 2, 3, 4, 127, 31, 0, 6, 0, 1, 127, 81, 9, 126, 121, 8, 247,
    ];
    assert_eq!(response(&req, &reply), Some((0, vec![0, 129, 255])));
    assert!(response(&request(b'R', 8438017, 4094), &reply).is_none());
    assert!(response(&request(b'R', 8438016, 4095), &reply).is_none());
    reply[15] ^= 1;
    assert!(response(&req, &reply).is_none());
}

#[cfg(feature = "midir")]
impl Device {
    /// Enumerate paired ports without transmitting to unrelated MIDI devices.
    pub fn ports() -> Result<Vec<String>> {
        let input = MidiInput::new("Companion ports in")?;
        let output = MidiOutput::new("Companion ports out")?;
        let destinations: Vec<_> = output
            .ports()
            .iter()
            .filter_map(|p| output.port_name(p).ok())
            .collect();
        Ok(input
            .ports()
            .iter()
            .filter_map(|p| input.port_name(p).ok())
            .filter(|name| destinations.contains(name))
            .collect())
    }

    pub fn open(port: &str) -> Result<Self> {
        Self::connect(port, false)
    }

    pub fn open_exact(port: &str) -> Result<Self> {
        Self::connect(port, true)
    }

    fn connect(port: &str, exact: bool) -> Result<Self> {
        let mut input = MidiInput::new("Companion in")?;
        input.ignore(Ignore::None);
        let output = MidiOutput::new("Companion out")?;
        let mut names: Vec<_> = input
            .ports()
            .into_iter()
            .filter_map(|p| input.port_name(&p).ok().map(|name| (name, p)))
            .filter(|(name, _)| name.to_lowercase().contains(&port.to_lowercase()))
            .collect();
        if exact || names.iter().any(|(name, _)| name == port) {
            names.retain(|(name, _)| name == port);
        }
        ensure!(
            !port.is_empty() && names.len() == 1,
            "Se requiere un único puerto MIDI para {port:?}: {} coincidencias",
            names.len()
        );
        let (name, src) = &names[0];
        let dest: Vec<_> = output
            .ports()
            .into_iter()
            .filter(|p| output.port_name(p).ok().as_ref() == Some(name))
            .collect();
        ensure!(dest.len() == 1, "Sin salida MIDI inequívoca para {name}");
        #[cfg(target_os = "linux")]
        let lease = linux::acquire(std::path::Path::new("/tmp"), name)?;
        let (tx, rx) = sync_channel(16);
        let conn = input
            .connect(
                src,
                "G1 input",
                move |_, data, _| {
                    if data.first() == Some(&240) && data.len() <= 320 {
                        let _ = tx.try_send(data.to_vec());
                    }
                },
                (),
            )
            .map_err(|e| anyhow!("{e}"))?;
        let output = output
            .connect(&dest[0], "G1 output")
            .map_err(|e| anyhow!("{e}"))?;
        let token =
            (SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos() as u32 & 0x0fff_ffff).max(1);
        Ok(Self {
            _input: conn,
            output,
            rx,
            token,
            #[cfg(target_os = "linux")]
            _lease: lease,
        })
    }

    fn ask<T>(&mut self, frame: &[u8], decode: impl Fn(&[u8]) -> Option<T>) -> Result<Option<T>> {
        self.output.send(frame)?;
        let deadline = Instant::now() + Duration::from_millis(1000);
        while let Some(left) = deadline.checked_duration_since(Instant::now()) {
            let Ok(reply) = self.rx.recv_timeout(left) else {
                break;
            };
            if let Some(value) = decode(&reply) {
                return Ok(Some(value));
            }
        }
        Ok(None)
    }

    pub fn info(&mut self) -> Result<Value> {
        Protocol::info(self)
    }
    pub fn dump(
        &mut self,
        info: Value,
        progress: impl FnMut(usize) -> Result<()>,
    ) -> Result<Image> {
        read_session(self.token, info, progress, |op, index| {
            if op != b'A' {
                return self.command(op, index);
            }
            let abort = request(b'A', self.token, 0);
            let released = self.ask(&abort, |f| response(&abort, f));
            if !matches!(released, Ok(Some((0 | 2, _)))) {
                // G1 expires after >5000 ms without progress, even if the
                // cable disappears and the abort ACK cannot reach us.
                std::thread::sleep(Duration::from_millis(5100));
                bail!("Sin confirmación de liberación; se esperó la caducidad G1");
            }
            Ok(Vec::new())
        })
    }
}

#[cfg(feature = "midir")]
impl Protocol for Device {
    fn token(&self) -> u32 {
        self.token
    }
    fn ask<T>(&mut self, frame: &[u8], decode: impl Fn(&[u8]) -> Option<T>) -> Result<Option<T>> {
        Device::ask(self, frame, decode)
    }
}
trait Protocol {
    fn token(&self) -> u32;
    fn ask<T>(&mut self, frame: &[u8], decode: impl Fn(&[u8]) -> Option<T>) -> Result<Option<T>>;
    fn command(&mut self, op: u8, index: usize) -> Result<Vec<u8>> {
        let req = request(op, self.token(), index);
        let attempts = if op == b'E' { 1 } else { 3 };
        for _ in 0..attempts {
            if let Some((status, body)) = self.ask(&req, |f| response(&req, f))? {
                return match status {
                    0 => Ok(body),
                    1 => bail!(
                        "G1 ocupado: detén la reproducción y espera a que se guarden los cambios"
                    ),
                    2 => bail!("Sesión G1 caducada o desconocida"),
                    3 => bail!("Página u operación G1 fuera de secuencia"),
                    4 => bail!("Error de lectura de la flash en la página {index}"),
                    _ => bail!("Error G1 {status}"),
                };
            }
        }
        bail!("Sin respuesta G1 válida a {} (página {index})", op as char)
    }

    fn info(&mut self) -> Result<Value> {
        let short = self
            .ask(QUERY, identity)?
            .context("Sin respuesta de identificación FM-1")?;
        g1_version(&short)?;
        let id = self.ask(FULL, identity)?.unwrap_or_else(|| short.clone());
        ensure!(id.starts_with(&short), "Identidades FM-1 incoherentes");
        g1_version(&id)?;
        let details = String::from_utf8(self.command(b'I', 0)?)?;
        let fields: Vec<_> = details.split_whitespace().collect();
        ensure!(fields.len() == 8, "Respuesta G1 incorrecta");
        let info = json!({
            "model":"FM-1","firmware":fields[0],"version":fields[1],"identity":id,
            "base":fields[2],"protocol":fields[3].parse::<u32>()?,
            "size":fields[4].parse::<u32>()?,"page_size":fields[5].parse::<u32>()?,
            "map":fields[6].parse::<u32>()?,"flash_read":fields[7] == "READ"
        });
        validate_info(&info)?;
        Ok(info)
    }
}
fn read_session(
    token: u32,
    mut info: Value,
    mut progress: impl FnMut(usize) -> Result<()>,
    mut command: impl FnMut(u8, usize) -> Result<Vec<u8>>,
) -> Result<Image> {
    validate_info(&info)?;
    progress(0)?;
    let result = (|| {
        ensure!(command(b'B', 0)?.is_empty(), "Inicio de sesión incorrecto");
        let mut bytes = Vec::with_capacity(SIZE);
        for i in 0..SIZE / PAGE {
            let data = command(b'R', i)?;
            ensure!(data.len() == PAGE, "Tamaño incorrecto en página {i}");
            bytes.extend(data);
            progress(bytes.len())?;
        }
        let end = command(b'E', 0)?;
        let crc = crc32fast::hash(&bytes);
        ensure!(
            end.len() == 8
                && end[..4] == (SIZE as u32).to_le_bytes()
                && end[4..] == crc.to_le_bytes(),
            "Longitud o CRC final incorrecto"
        );
        info["crc32"] = json!(crc);
        info["saved_unix"] = json!(SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs());
        info["session"] = json!(token);
        #[cfg(feature = "midir")]
        return Ok(Image::from_g1(bytes, info));
        #[cfg(not(feature = "midir"))]
        {
            use sha2::{Digest, Sha256};
            info["schema"] = json!(1);
            info["source"] = json!("G1 USB-MIDI");
            info["sha256"] = json!(format!("{:x}", Sha256::digest(&bytes)));
            Ok(Image {
                bytes,
                manifest: info,
                checked: true,
            })
        }
    })();
    if result.is_err() {
        if let Err(e) = command(b'A', 0) {
            return result.context(e);
        }
    }
    result
}

#[test]
fn disconnect_cancel_and_lost_end_ack_never_produce_an_image() {
    for stop in ["cable", "cancel", "ack"] {
        let mut ops = Vec::new();
        let info = json!({"model":"FM-1","firmware":"G1","version":"0.2.0","identity":"FM-1_471",
            "flash_read":true,"protocol":1,"map":2,"size":SIZE,"page_size":PAGE});
        let result = read_session(
            1,
            info,
            |n| {
                ensure!(stop != "cancel" || n != PAGE, "cancel");
                Ok(())
            },
            |op, i| {
                ops.push(op);
                match op {
                    b'R' if i == 2 && stop == "cable" => bail!("disconnect"),
                    b'R' => Ok(vec![0; PAGE]),
                    b'E' => bail!("lost ACK"),
                    _ => Ok(vec![]),
                }
            },
        );
        assert!(result.is_err());
        assert_eq!(ops.last(), Some(&b'A'));
        assert_eq!(
            ops.iter().filter(|&&op| op == b'E').count(),
            usize::from(stop == "ack")
        );
    }
}
