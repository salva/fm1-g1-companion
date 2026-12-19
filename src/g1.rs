//! G1 v1 USB-MIDI client. One request in flight; no flash write operations.
use crate::{archive::Image, flash::SIZE};
use anyhow::{anyhow, bail, ensure, Context, Result};
use midir::{Ignore, MidiInput, MidiInputConnection, MidiOutput, MidiOutputConnection};
use serde_json::{json, Value};
use std::{
    sync::mpsc::{sync_channel, Receiver},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

const QUERY: &[u8] = &[240, 0, 50, 69, 0, 0, 0, 64, 127, 247];
const FULL: &[u8] = &[240, 0, 50, 69, 8, 0, 0, 64, 0, 126, 1, 247];
const PAGE: usize = 256;

// Standard FM-1 identity uses a 7-bit bitstream, unlike H1's high-bit masks.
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
    text.starts_with("FM-1_").then(|| text.to_owned())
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

pub struct Device {
    _input: MidiInputConnection<()>,
    output: MidiOutputConnection,
    rx: Receiver<Vec<u8>>,
    token: u32,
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
        let mut input = MidiInput::new("Companion in")?;
        input.ignore(Ignore::None);
        let output = MidiOutput::new("Companion out")?;
        let names: Vec<_> = input
            .ports()
            .into_iter()
            .filter_map(|p| input.port_name(&p).ok().map(|name| (name, p)))
            .filter(|(name, _)| name.to_lowercase().contains(&port.to_lowercase()))
            .collect();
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

    fn command(&mut self, op: u8, index: usize) -> Result<Vec<u8>> {
        let req = request(op, self.token, index);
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

    pub fn info(&mut self) -> Result<Value> {
        let short = self
            .ask(QUERY, identity)?
            .context("Sin respuesta de identificación FM-1")?;
        let id = self
            .ask(FULL, identity)?
            .filter(|s| s.starts_with(&short))
            .unwrap_or(short);
        let code = &id[5..];
        let mut name = "Desconocido";
        let mut version = None;
        if code.starts_with("481") || code.starts_with("471") {
            name = if code.starts_with("481") { "H1" } else { "G1" };
            if code.len() == 9 && code.bytes().all(|v| v.is_ascii_digit()) {
                version = Some(format!(
                    "{}.{}.{}",
                    code[3..5].parse::<u8>()?,
                    code[5..7].parse::<u8>()?,
                    code[7..].parse::<u8>()?
                ));
            }
        }
        let mut info = json!({"model":"FM-1","firmware":name,"version":version,"identity":id,"flash_read":false});
        if name == "G1" {
            let details = String::from_utf8(self.command(b'I', 0)?)?;
            let fields: Vec<_> = details.split_whitespace().collect();
            ensure!(
                fields.len() == 8 && fields[0] == "G1",
                "Identidad G1 incorrecta"
            );
            if let Some(v) = version {
                ensure!(v == fields[1], "Versiones de firmware incoherentes");
            }
            info["version"] = json!(fields[1]);
            info["base"] = json!(fields[2]);
            info["protocol"] = json!(fields[3].parse::<u32>()?);
            info["size"] = json!(fields[4].parse::<u32>()?);
            info["page_size"] = json!(fields[5].parse::<u32>()?);
            info["map"] = json!(fields[6].parse::<u32>()?);
            info["flash_read"] = json!(fields[7] == "READ");
        }
        Ok(info)
    }

    pub fn dump(
        &mut self,
        mut info: Value,
        progress: impl Fn(usize) -> Result<()>,
    ) -> Result<Image> {
        ensure!(
            info["flash_read"] == true
                && info["protocol"] == 1
                && info["size"] == SIZE
                && info["page_size"] == PAGE,
            "El dispositivo no ofrece lectura de flash G1 v1"
        );
        let result = (|| {
            progress(0)?;
            ensure!(
                self.command(b'B', 0)?.is_empty(),
                "Inicio de sesión incorrecto"
            );
            let mut bytes = Vec::with_capacity(SIZE);
            for i in 0..SIZE / PAGE {
                let data = self.command(b'R', i)?;
                ensure!(data.len() == PAGE, "Tamaño incorrecto en página {i}");
                bytes.extend(data);
                progress(bytes.len())?;
            }
            let end = self.command(b'E', 0)?;
            let crc = crc32fast::hash(&bytes);
            ensure!(
                end.len() == 8
                    && end[..4] == (SIZE as u32).to_le_bytes()
                    && end[4..] == crc.to_le_bytes(),
                "Longitud o CRC final incorrecto"
            );
            info["crc32"] = json!(crc);
            info["saved_unix"] = json!(SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs());
            info["session"] = json!(self.token);
            Ok(Image::from_g1(bytes, info))
        })();
        if result.is_err() {
            let _ = self.output.send(&request(b'A', self.token, 0));
        }
        result
    }
}
