//! Portable musical document. Only the H1 adapter needs the original blobs.
use crate::{
    archive::Image,
    flash::{instrument, Song},
};
use anyhow::{ensure, Context, Result};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{fs::File, io::Read, path::Path};

const FORMAT: &str = "fm1-companion/song/1";
const LIMIT: u64 = 4 * 1024 * 1024;

fn word(b: &[u8]) -> u16 {
    u16::from_le_bytes([b[0], b[1]])
}

fn musical(song: &Song) -> Value {
    let s = song.song();
    let state = song.state();
    let (num, den) = song.meter();
    let events = song
        .events()
        .map(|e| {
            json!({
                "tick":word(e),"note":e[2],"on":e[3]&1!=0,"part":e[4],"layer":e[5],
                "velocity":if e[6]==0 && e[3]&1!=0 {127}else{e[6]}
            })
        })
        .collect::<Vec<_>>();
    let layers=song.layers().enumerate().filter(|(_,l)|l[0]!=0).map(|(i,l)|json!({
        "id":i+1,"part":l[0],"instrument":instrument(l[0]),"knobs":&l[2..6],
        "adsr":&l[6..10],"lfo":&l[10..14],"attenuation":l[14],"mute":l[15]&1!=0,"solo":l[15]&2!=0
    })).collect::<Vec<_>>();
    let steps = (0..512)
        .filter(|&i| s[12 + i] != 0)
        .map(|i| {
            json!({
                "step":i/8,"slot":i%8,"note":s[12+i]-1,"part":s[524+i],
                "velocity":if s[1036+i]==0{127}else{s[1036+i]},"layer":s[1548+i]
            })
        })
        .collect::<Vec<_>>();
    let instruments = state[24..408]
        .chunks_exact(24)
        .enumerate()
        .map(|(i, p)| {
            json!({
                "index":i,"algorithm":p[4],"adsr":&p[5..9],"lfo":&p[9..13],
                "fx":&p[13..17],"arp":&p[17..21],"attenuation":p[21]
            })
        })
        .collect::<Vec<_>>();
    let layer_ids = |mask: u16| {
        (0..16)
            .filter(|i| mask & (1 << i) != 0)
            .map(|i| i + 1)
            .collect::<Vec<_>>()
    };
    let parts = s[2320..]
        .chunks_exact(2)
        .take(s[2317] as usize)
        .map(|p| layer_ids(word(p)))
        .collect::<Vec<_>>();
    json!({
        "ppq":96,"tempo":song.bpm(),"meter":[num,den],"swing":state[13],"tune":state[14],
        "mode":if s[4]==0{"loop"}else{"step"},"loop_ticks":song.ticks(),"events":events,
        "layers_enabled":s[10]!=0,"layers":layers,"instruments":instruments,
        "step_grid":s[8],"steps":steps,
        "arrangement":{"enabled":s[2316]!=0,"known_layers":layer_ids(word(&s[2318..])),"parts":parts}
    })
}

fn checksum(state: &[u8], record: &[u8]) -> String {
    format!(
        "{:x}",
        Sha256::new()
            .chain_update(state)
            .chain_update(record)
            .finalize()
    )
}

pub fn convert(image: &Image) -> Result<Value> {
    if image.manifest["source"] == "G1 USB-MIDI" {
        ensure!(
            image.manifest["map"] == 1 && image.manifest["base"] == "H1@144e131",
            "Perfil G1 no compatible; se conserva la imagen"
        );
    }
    let song = Song::parse(&image.bytes)?;
    let info = song.describe();
    Ok(json!({
        "format":FORMAT,"music":musical(&song),
        "source":{"sha256":image.manifest["sha256"],"state":info["estado"],"record":info["registro"]},
        "h1":{"profile":"H1@144e131","state":song.state(),"record":song.combined(),
              "sha256":checksum(song.state(),song.combined())}
    }))
}

/// Isolated input for one render. No flash headers, offsets or write plan.
pub struct RenderInput {
    state: Vec<u8>,
    record: Vec<u8>,
}

fn byte(v: &Value, max: u8) -> Result<u8> {
    let n = v.as_u64().context("Se esperaba un entero sin signo")?;
    ensure!(n <= max as u64, "Valor fuera de rango: {n} > {max}");
    Ok(n as u8)
}

fn array(v: &Value) -> Result<&Vec<Value>> {
    v.as_array().context("Se esperaba una lista en el proyecto")
}

impl RenderInput {
    pub fn song(&self) -> Result<Song<'_>> {
        Song::from_project(&self.state, &self.record)
    }

    pub fn open(path: &Path) -> Result<Self> {
        Self::build(&Self::read(path)?)
    }

    fn read(path: &Path) -> Result<Value> {
        let mut bytes = Vec::new();
        File::open(path)?.take(LIMIT + 1).read_to_end(&mut bytes)?;
        ensure!(bytes.len() as u64 <= LIMIT, "Proyecto demasiado grande");
        Ok(serde_json::from_slice(&bytes)?)
    }

    pub fn edit(path: &Path, layer: u8, transpose: i16, knob: Option<(u8, u8)>) -> Result<Value> {
        let mut doc = Self::read(path)?;
        Self::build(&doc)?;
        ensure!(
            doc["music"]["mode"] == "loop" && doc["music"]["layers_enabled"] == true,
            "Se necesita LOOP con capas activas"
        );
        let tracks = doc["music"]["layers"]
            .as_array_mut()
            .context("Faltan capas")?;
        let track = tracks
            .iter_mut()
            .find(|t| t["id"] == layer)
            .context("Capa inexistente")?;
        if let Some((index, value)) = knob {
            ensure!(
                (1..=4).contains(&index) && value <= 100,
                "Control 1–4, valor 0–100"
            );
            track["knobs"][usize::from(index - 1)] = json!(value);
        }
        if transpose != 0 {
            let mut found = false;
            for event in doc["music"]["events"]
                .as_array_mut()
                .context("Faltan eventos")?
            {
                if event["layer"] == layer {
                    let pitch = i32::from(byte(&event["note"], 127)?) + i32::from(transpose);
                    ensure!(
                        (0..=127).contains(&pitch),
                        "La transposición excede el rango MIDI"
                    );
                    event["note"] = json!(pitch);
                    found = true;
                }
            }
            ensure!(found, "La capa no tiene eventos LOOP");
        }
        Self::build(&doc)?;
        Ok(doc)
    }

    pub fn build(doc: &Value) -> Result<Self> {
        let h = &doc["h1"];
        ensure!(
            doc["format"] == FORMAT && h["profile"] == "H1@144e131",
            "Versión de proyecto o perfil H1 no compatible"
        );
        let mut input = Self {
            state: serde_json::from_value(h["state"].clone())?,
            record: serde_json::from_value(h["record"].clone())?,
        };
        ensure!(
            h["sha256"] == checksum(&input.state, &input.record),
            "Componentes H1 dañados"
        );
        let original = input.song()?;
        let split = original.loop_data().len();
        let m = &doc["music"];
        let events = array(&m["events"])?;
        ensure!(
            events.len() == original.events().count(),
            "No se admite cambiar la cantidad de eventos en este perfil"
        );
        input.state[12] = byte(&m["tempo"], 240)?;
        for (e, v) in input.record[12..split].chunks_exact_mut(8).zip(events) {
            e[2] = byte(&v["note"], 127)?;
            let velocity = byte(&v["velocity"], 127)?;
            // Preserve H1's zero sentinel on untouched notes.
            if !(e[6] == 0 && e[3] & 1 != 0 && velocity == 127) {
                e[6] = velocity;
            }
        }
        for track in array(&m["layers"])? {
            let id = byte(&track["id"], 16)?;
            ensure!(id > 0, "Capa inválida");
            let pos = split + 2060 + 16 * usize::from(id - 1);
            let layer = &mut input.record[pos..pos + 16];
            ensure!(layer[0] != 0, "Capa inexistente");
            let knobs = array(&track["knobs"])?;
            ensure!(knobs.len() == 4, "Se requieren cuatro controles");
            for (dst, k) in layer[2..6].iter_mut().zip(knobs) {
                *dst = byte(k, 100)?;
            }
            layer[14] = byte(&track["attenuation"], 100)?;
        }
        // Never silently ignore a requested edit, including unknown fields.
        ensure!(
            musical(&input.song()?) == *m,
            "Edición no representable por el adaptador H1; no se ha sustituido por el original"
        );
        Ok(input)
    }
}
