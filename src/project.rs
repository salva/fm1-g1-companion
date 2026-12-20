//! Portable musical document. Only the H1 adapter needs the original blobs.
use crate::{
    archive::Image,
    flash::{instrument, Song},
};
use anyhow::{ensure, Context, Result};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{fs::File, io::Read, path::Path};

const FORMAT: &str = "fm1-companion/song/1";
pub(crate) const LIMIT: usize = 4 * 1024 * 1024;

// Call only after build: it compares the entire music tree with H1's
// reconstruction and validates the profile, byte arrays and component hash.
pub(crate) fn shareable(doc: &Value) -> bool {
    fn fields(v: &Value, names: &[&str]) -> bool {
        v.as_object()
            .is_some_and(|o| o.keys().all(|k| names.contains(&k.as_str())))
    }
    if !fields(doc, &["format", "music", "source", "h1"])
        || !fields(&doc["h1"], &["profile", "state", "record", "sha256"])
    {
        return false;
    }
    let Some(source) = doc.get("source") else {
        return true;
    };
    let state = &source["state"];
    let record = &source["record"];
    let sequence = |v: &Value| {
        v["secuencia"]
            .as_u64()
            .is_some_and(|n| n <= u32::MAX as u64)
    };
    fields(source, &["sha256", "state", "record"])
        && source["sha256"]
            .as_str()
            .is_some_and(|s| s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit()))
        && fields(state, &["offset", "secuencia", "version"])
        && state["version"] == 9
        && matches!(state["offset"].as_u64(), Some(0xfc000 | 0xfd000))
        && sequence(state)
        && fields(record, &["offset", "secuencia"])
        && record["offset"]
            .as_u64()
            .is_some_and(|n| (0xc8000..0xdc000).contains(&n) && n % 256 == 0)
        && sequence(record)
}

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
        "bars":1u16<<s[5],"step_grid":s[8],"steps":steps,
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

pub struct SequenceEdit {
    pub step_mode: Option<bool>,
    pub tempo: Option<u8>,
    pub swing: Option<u8>,
    pub bars: Option<u8>,
    pub grid: Option<u8>,
}

pub struct StepEdit {
    pub step: u8,
    pub slot: u8,
    pub note: Option<u8>,
    pub velocity: u8,
    pub layer: u8,
}

/// One batch creates one new revision. Layer and arrangement indices are
/// one-based, as on the panel. Keep protocol details out of the desktop UI.
#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
pub enum Change {
    Note {
        layer: u8,
        event: Option<usize>,
        tick: u16,
        duration: u16,
        note: u8,
        velocity: u8,
    },
    DeleteNote {
        layer: u8,
        event: usize,
    },
    Mix {
        layer: u8,
        volume: Option<u8>,
        mute: Option<bool>,
        solo: Option<bool>,
        knobs: Option<[u8; 4]>,
        adsr: Option<[u8; 4]>,
        lfo: Option<[u8; 4]>,
        part: Option<u8>,
    },
    Effects {
        fx: [u8; 4],
    },
    Song {
        enabled: bool,
    },
    Toggle {
        section: u8,
        layer: u8,
    },
    Duplicate {
        section: u8,
    },
    Remove {
        section: u8,
    },
    Move {
        section: u8,
        to: u8,
    },
}

fn layer_index(m: &Value, layer: u8) -> Result<usize> {
    array(&m["layers"])?
        .iter()
        .position(|t| t["id"] == layer)
        .context("Capa inexistente")
}

fn section_index(section: u8, n: usize) -> Result<usize> {
    ensure!(
        section > 0 && usize::from(section) <= n,
        "Parte SONG inexistente"
    );
    Ok(usize::from(section - 1))
}

fn flags(list: &Value) -> Result<u16> {
    let mut mask = 0;
    for v in array(list)? {
        let id = byte(v, 16)?;
        ensure!(id != 0, "Identificador de capa inválido");
        mask |= 1 << (id - 1);
    }
    Ok(mask)
}

fn ids(mask: u16) -> Value {
    json!((1..=16)
        .filter(|i| mask & (1 << (i - 1)) != 0)
        .collect::<Vec<_>>())
}

fn controls(dest: &mut [u8], values: &Value, limits: [u8; 4]) -> Result<()> {
    let values = array(values)?;
    ensure!(values.len() == 4, "Se requieren cuatro controles");
    for ((d, v), limit) in dest.iter_mut().zip(values).zip(limits) {
        *d = byte(v, limit)?;
    }
    Ok(())
}

fn apply_arrangement(s: &mut [u8], arr: &Value) -> Result<()> {
    let parts = array(&arr["parts"])?;
    let active = arr["enabled"].as_bool().context("Estado SONG inválido")?;
    ensure!(
        parts.len() <= 16 && (!active || !parts.is_empty()),
        "SONG requiere de 1 a 16 partes cuando está activo"
    );
    s[2316] = u8::from(active);
    s[2317] = parts.len() as u8;
    s[2318..2320].copy_from_slice(&flags(&arr["known_layers"])?.to_le_bytes());
    for (out, part) in s[2320..].chunks_exact_mut(2).zip(parts) {
        out.copy_from_slice(&flags(part)?.to_le_bytes());
    }
    Ok(())
}

// Keep untouched slots byte-identical (including H1's zero velocity
// sentinel). Only slots removed from the document are cleared.
fn apply_steps(s: &mut [u8], steps: &[Value]) -> Result<()> {
    let mut used = [false; 512];
    for event in steps {
        let i = usize::from(byte(&event["step"], 63)?) * 8 + usize::from(byte(&event["slot"], 7)?);
        ensure!(!used[i], "Posición STEP duplicada");
        used[i] = true;
        let velocity = byte(&event["velocity"], 127)?;
        ensure!(velocity > 0, "Velocidad STEP entre 1 y 127");
        s[12 + i] = byte(&event["note"], 127)? + 1;
        s[524 + i] = byte(&event["part"], 144)?;
        if s[1036 + i] != 0 || velocity != 127 {
            s[1036 + i] = velocity;
        }
        s[1548 + i] = byte(&event["layer"], 16)?;
    }
    for (i, present) in used.into_iter().enumerate() {
        if !present && s[12 + i] != 0 {
            for base in [12, 524, 1036, 1548] {
                s[base + i] = 0;
            }
        }
    }
    Ok(())
}

fn byte(v: &Value, max: u8) -> Result<u8> {
    let n = v.as_u64().context("Se esperaba un entero sin signo")?;
    ensure!(n <= max as u64, "Valor fuera de rango: {n} > {max}");
    Ok(n as u8)
}

fn array(v: &Value) -> Result<&Vec<Value>> {
    v.as_array().context("Se esperaba una lista en el proyecto")
}

// H1 stores independent attacks and releases, not note IDs. Overlapping
// attacks of the same key have no unique pairing; leave the cluster intact.
fn loop_notes(events: &[Value]) -> Vec<Value> {
    use std::collections::BTreeMap;
    let mut keys = BTreeMap::new();
    for (i, e) in events.iter().enumerate() {
        let key = (e["layer"].as_u64(), e["part"].as_u64(), e["note"].as_u64());
        keys.entry(key).or_insert_with(Vec::new).push(i);
    }
    let mut notes = Vec::new();
    for indices in keys.values_mut() {
        indices.sort_by_key(|&i| events[i]["tick"].as_u64());
        let mut depth = 0;
        let mut ambiguous = false;
        for (k, &i) in indices.iter().enumerate() {
            let e = &events[i];
            if e["on"] == true {
                depth += 1;
                let next = indices.get(k + 1).copied();
                ambiguous |= depth > 1 || next.is_none_or(|j| events[j]["on"] == true);
                let start = e["tick"].as_u64().unwrap();
                let end = next.map(|j| events[j]["tick"].as_u64().unwrap());
                let release = next
                    .filter(|_| !ambiguous && end.unwrap() > start)
                    .map(|j| j + 1);
                notes.push(json!({"event":i+1,"release":release,"layer":e["layer"],"note":e["note"],
                    "tick":start,"duration":end.map(|t|t.saturating_sub(start)),"velocity":e["velocity"]}));
            } else if depth > 0 {
                depth -= 1;
                if depth == 0 {
                    ambiguous = false;
                }
            }
        }
    }
    notes.sort_by_key(|n| n["event"].as_u64());
    notes
}

fn edit_loop(
    m: &mut Value,
    layer: u8,
    event: Option<usize>,
    replacement: Option<(u16, u16, u8, u8)>,
) -> Result<()> {
    ensure!(
        m["mode"] == "loop" && m["layers_enabled"] == true,
        "Se necesita LOOP con capas activas"
    );
    let part = m["layers"][layer_index(m, layer)?]["part"].clone();
    let ticks = m["loop_ticks"].as_u64().unwrap();
    let events = m["events"].as_array_mut().context("Faltan eventos")?;
    if let Some(id) = event {
        let notes = loop_notes(events);
        let n = notes
            .iter()
            .find(|n| n["event"] == id && n["layer"] == layer)
            .context("Ataque LOOP inexistente en la capa")?;
        let off = n["release"]
            .as_u64()
            .context("Nota solapada o sin liberación inequívoca")? as usize;
        if let Some((tick, duration, note, velocity)) = replacement {
            if n["tick"] == tick && n["duration"] == duration && n["note"] == note {
                ensure!((1..=127).contains(&velocity), "Velocidad fuera de rango");
                events[id - 1]["velocity"] = json!(velocity);
                return Ok(());
            }
        }
        events.remove(off.max(id) - 1);
        events.remove(off.min(id) - 1);
    }
    events.sort_by_key(|e| e["tick"].as_u64());
    if let Some((tick, duration, note, velocity)) = replacement {
        let end = u64::from(tick) + u64::from(duration);
        ensure!(
            duration > 0 && end < ticks && note <= 127 && (1..=127).contains(&velocity),
            "Nota, velocidad o duración fuera del bucle"
        );
        ensure!(events.len() <= 2046, "Máximo 2048 eventos LOOP");
        let mut depth = 0;
        for e in events
            .iter()
            .filter(|e| e["layer"] == layer && e["note"] == note)
        {
            let at = e["tick"].as_u64().unwrap();
            if at >= end {
                break;
            }
            ensure!(at <= u64::from(tick), "Se solapan notas de la misma altura");
            if e["on"] == true {
                depth += 1;
            } else if depth > 0 {
                depth -= 1;
            }
        }
        ensure!(depth == 0, "Se solapan notas de la misma altura");
        // Release before a simultaneous retrigger. Keep other ties stable.
        let on = events.partition_point(|e| e["tick"].as_u64().unwrap() <= u64::from(tick));
        events.insert(on,json!({"tick":tick,"note":note,"on":true,"layer":layer,"part":part,"velocity":velocity}));
        let off = events.partition_point(|e| e["tick"].as_u64().unwrap() < end);
        events.insert(
            off,
            json!({"tick":end,"note":note,"on":false,"layer":layer,"part":part,"velocity":0}),
        );
    }
    Ok(())
}

fn resize_loop(record: &mut Vec<u8>, split: usize, events: &[Value]) -> Result<usize> {
    ensure!(events.len() <= 2048, "Máximo 2048 eventos LOOP");
    let old = &record[12..split];
    if old.len() == 8 * events.len()
        && old
            .chunks_exact(8)
            .zip(events)
            .all(|(e, v)| v["tick"] == word(e) && v["layer"] == e[5] && v["on"] == (e[3] & 1 != 0))
    {
        return Ok(split);
    }
    ensure!(
        old.chunks_exact(8).all(|e| e[3] <= 1 && e[7] == 0),
        "LOOP con marcas reservadas: no se puede reordenar"
    );
    let mut data = Vec::with_capacity(events.len() * 8);
    let mut previous = 0;
    for v in events {
        let tick = u16::try_from(v["tick"].as_u64().context("Tick LOOP inválido")?)?;
        ensure!(tick >= previous, "Los eventos LOOP deben estar ordenados");
        previous = tick;
        data.extend_from_slice(&tick.to_le_bytes());
        data.extend([
            0,
            u8::from(v["on"] == true),
            byte(&v["part"], 144)?,
            byte(&v["layer"], 16)?,
            0,
            0,
        ]);
    }
    record[6..8].copy_from_slice(&(events.len() as u16).to_le_bytes());
    record.splice(12..split, data);
    Ok(12 + 8 * events.len())
}

impl RenderInput {
    pub fn revise(path: &Path, changes: Vec<Change>) -> Result<Value> {
        Self::revise_doc(Self::read(path)?, changes)
    }

    pub(crate) fn revise_doc(mut doc: Value, changes: Vec<Change>) -> Result<Value> {
        ensure!(
            (1..=256).contains(&changes.len()),
            "Se necesitan entre 1 y 256 cambios"
        );
        let input = Self::build(&doc)?;
        let current = usize::from(input.state[5]);
        let m = &mut doc["music"];
        for change in changes {
            match change {
                Change::Note {
                    layer,
                    event,
                    tick,
                    duration,
                    note,
                    velocity,
                } => edit_loop(m, layer, event, Some((tick, duration, note, velocity)))?,
                Change::DeleteNote { layer, event } => edit_loop(m, layer, Some(event), None)?,
                Change::Mix {
                    layer,
                    volume,
                    mute,
                    solo,
                    knobs,
                    adsr,
                    lfo,
                    part,
                } => {
                    ensure!(m["layers_enabled"] == true, "Las capas están desactivadas");
                    let index = layer_index(m, layer)?;
                    if let Some(part) = part {
                        let label =
                            instrument(part).context("Instrumento o algoritmo inexistente")?;
                        m["layers"][index]["part"] = json!(part);
                        m["layers"][index]["instrument"] = json!(label);
                        for key in ["events", "steps"] {
                            for e in m[key].as_array_mut().context("Faltan notas")? {
                                if e["layer"] == layer {
                                    e["part"] = json!(part);
                                }
                            }
                        }
                    }
                    let track = &mut m["layers"][index];
                    if let Some(v) = volume {
                        ensure!(v <= 100, "Volumen 0–100");
                        track["attenuation"] = json!(100 - v);
                    }
                    if let Some(v) = mute {
                        track["mute"] = json!(v);
                    }
                    if let Some(v) = solo {
                        track["solo"] = json!(v);
                    }
                    for (key, value) in [("knobs", knobs), ("adsr", adsr), ("lfo", lfo)] {
                        if let Some(v) = value {
                            track[key] = json!(v);
                        }
                    }
                }
                Change::Effects { fx } => {
                    ensure!(
                        current < 16 && current < usize::from(input.state[456]),
                        "Banco de efectos no disponible"
                    );
                    m["instruments"][current]["fx"] = json!(fx);
                }
                Change::Song { enabled } => {
                    let known = m["layers"]
                        .as_array()
                        .context("Faltan capas")?
                        .iter()
                        .map(|l| l["id"].clone())
                        .collect::<Vec<_>>();
                    let arr = &mut m["arrangement"];
                    if enabled && array(&arr["parts"])?.is_empty() {
                        arr["known_layers"] = json!(known);
                        arr["parts"] = json!([known]);
                    }
                    arr["enabled"] = json!(enabled);
                }
                Change::Toggle { section, layer } => {
                    layer_index(m, layer)?;
                    ensure!(m["layers_enabled"] == true, "Las capas están desactivadas");
                    let arr = &mut m["arrangement"];
                    let bit = 1u16 << (layer - 1);
                    let known = flags(&arr["known_layers"])?;
                    // A previously unknown layer played in every part.
                    if known & bit == 0 {
                        arr["known_layers"] = ids(known | bit);
                        for part in arr["parts"].as_array_mut().context("Faltan partes")? {
                            *part = ids(flags(part)? | bit);
                        }
                    }
                    let i = section_index(section, array(&arr["parts"])?.len())?;
                    arr["parts"][i] = ids(flags(&arr["parts"][i])? ^ bit);
                }
                Change::Duplicate { section }
                | Change::Remove { section }
                | Change::Move { section, .. } => {
                    let parts = m["arrangement"]["parts"]
                        .as_array_mut()
                        .context("Faltan partes")?;
                    let i = section_index(section, parts.len())?;
                    match change {
                        Change::Duplicate { .. } => {
                            ensure!(parts.len() < 16, "Máximo 16 partes");
                            parts.insert(i + 1, parts[i].clone());
                        }
                        Change::Move { to, .. } => {
                            let j = section_index(to, parts.len())?;
                            let part = parts.remove(i);
                            parts.insert(j, part);
                        }
                        _ => {
                            ensure!(parts.len() > 1, "No se puede eliminar la última parte");
                            parts.remove(i);
                        }
                    }
                }
            }
        }
        Self::build(&doc)?;
        Ok(doc)
    }

    pub fn editor_info(&self) -> Result<Value> {
        let song = self.song()?;
        self.editor_info_with_delivery(crate::music::delivery(&song)?)
    }

    pub(crate) fn editor_info_with_delivery(&self, delivery: Value) -> Result<Value> {
        let song = self.song()?;
        let mut info = song.musical_info();
        info["delivery"] = delivery;
        info["step_options"] = song.step_options();
        info["music"] = musical(&song);
        info["loop_notes"] = json!(loop_notes(array(&info["music"]["events"])?));
        let current = self.state[5];
        info["fx_index"] = json!((current < 16 && current < self.state[456]).then_some(current));
        info["palette"] = json!((1..=144)
            .filter_map(|part| instrument(part).map(|name| json!({"part":part,"name":name})))
            .collect::<Vec<_>>());
        Ok(info)
    }

    pub fn song(&self) -> Result<Song<'_>> {
        Song::from_project(&self.state, &self.record)
    }

    pub fn open(path: &Path) -> Result<Self> {
        Self::build(&Self::read(path)?)
    }

    pub fn read(path: &Path) -> Result<Value> {
        let mut bytes = Vec::new();
        File::open(path)?
            .take(LIMIT as u64 + 1)
            .read_to_end(&mut bytes)?;
        ensure!(bytes.len() <= LIMIT, "Proyecto demasiado grande");
        Ok(serde_json::from_slice(&bytes)?)
    }

    pub fn edit(path: &Path, layer: u8, transpose: i16, knob: Option<(u8, u8)>) -> Result<Value> {
        Self::edit_doc(Self::read(path)?, layer, transpose, knob)
    }

    pub(crate) fn edit_doc(
        mut doc: Value,
        layer: u8,
        transpose: i16,
        knob: Option<(u8, u8)>,
    ) -> Result<Value> {
        Self::build(&doc)?;
        ensure!(
            doc["music"]["layers_enabled"] == true,
            "Se necesitan capas activas"
        );
        let notes = if doc["music"]["mode"] == "step" {
            "steps"
        } else {
            "events"
        };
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
            for event in doc["music"][notes]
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
            ensure!(found, "La capa no tiene notas en el modo elegido");
        }
        Self::build(&doc)?;
        Ok(doc)
    }

    pub fn sequence(path: &Path, change: SequenceEdit) -> Result<Value> {
        Self::sequence_doc(Self::read(path)?, change)
    }

    pub(crate) fn sequence_doc(mut doc: Value, change: SequenceEdit) -> Result<Value> {
        Self::build(&doc)?;
        let m = &mut doc["music"];
        if let Some(step) = change.step_mode {
            m["mode"] = json!(if step { "step" } else { "loop" });
        }
        if let Some(t) = change.tempo {
            m["tempo"] = json!(t);
        }
        if let Some(s) = change.swing {
            m["swing"] = json!(s);
        }
        if let Some(b) = change.bars {
            m["bars"] = json!(b);
        }
        if let Some(g) = change.grid {
            m["step_grid"] = json!([8, 16, 32]
                .iter()
                .position(|&n| n == g)
                .context("Rejilla: 8, 16 o 32")?);
        }
        Self::build(&doc)?;
        Ok(doc)
    }

    pub fn step(path: &Path, edit: StepEdit) -> Result<Value> {
        Self::step_doc(Self::read(path)?, edit)
    }

    pub(crate) fn step_doc(mut doc: Value, edit: StepEdit) -> Result<Value> {
        let input = Self::build(&doc)?;
        let song = input.song()?;
        ensure!(
            (1..=song.step_count()).contains(&usize::from(edit.step))
                && (1..=8).contains(&edit.slot),
            "Paso esperado: 1–{}; posición: 1–8",
            song.step_count()
        );
        let step = edit.step - 1;
        let slot = edit.slot - 1;
        let part = if edit.layer == 0 {
            0
        } else {
            ensure!(song.song()[10] == 1, "Capas desactivadas");
            let l = song
                .layers()
                .nth(usize::from(edit.layer - 1))
                .context("Capa fuera de rango")?;
            ensure!(instrument(l[0]).is_some(), "Capa sin instrumento válido");
            l[0]
        };
        let steps = doc["music"]["steps"]
            .as_array_mut()
            .context("Falta patrón STEP")?;
        let position = steps
            .iter()
            .position(|v| v["step"] == step && v["slot"] == slot);
        if let Some(i) = position {
            steps.remove(i);
        }
        if let Some(note) = edit.note {
            steps.push(json!({"step":step,"slot":slot,"note":note,"velocity":edit.velocity,"part":part,"layer":edit.layer}));
            steps.sort_by_key(|v| (v["step"].as_u64(), v["slot"].as_u64()));
        } else {
            ensure!(position.is_some(), "La posición ya está vacía");
        }
        doc["music"]["mode"] = json!("step");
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
        let original_split = original.loop_data().len();
        let m = &doc["music"];
        let events = array(&m["events"])?;
        let split = resize_loop(&mut input.record, original_split, events)?;
        input.state[12] = byte(&m["tempo"], 240)?;
        input.state[13] = byte(&m["swing"], 100)?;
        let sg = &mut input.record[split..];
        sg[4] = match m["mode"].as_str() {
            Some("step") => 1,
            Some("loop") => 0,
            _ => anyhow::bail!("Modo de secuenciador desconocido"),
        };
        if let Some(bars) = m.get("bars") {
            let bars = byte(bars, 128)?;
            ensure!(
                bars.is_power_of_two(),
                "Compases: 1, 2, 4, 8, 16, 32, 64 o 128"
            );
            sg[5] = bars.ilog2() as u8;
        }
        sg[8] = byte(&m["step_grid"], 2)?;
        apply_steps(sg, array(&m["steps"])?)?;
        apply_arrangement(sg, &m["arrangement"])?;
        for (i, inst) in array(&m["instruments"])?.iter().take(16).enumerate() {
            let pos = 24 + i * 24 + 13;
            if inst["fx"] == json!(&input.state[pos..pos + 4]) {
                continue;
            }
            ensure!(
                i == usize::from(input.state[5]) && i < usize::from(input.state[456]),
                "Solo se pueden editar los efectos del instrumento actual"
            );
            controls(
                &mut input.state[pos..pos + 4],
                &inst["fx"],
                [100, 7, 100, 100],
            )?;
        }
        for (e, v) in input.record[12..split].chunks_exact_mut(8).zip(events) {
            e[2] = byte(&v["note"], 127)?;
            let part = byte(&v["part"], 144)?;
            if e[4] != part {
                ensure!(
                    e[5] != 0 && instrument(part).is_some(),
                    "Cambio de instrumento no válido"
                );
                e[4] = part;
            }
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
            let part = byte(&track["part"], 144)?;
            if layer[0] != part {
                ensure!(instrument(part).is_some(), "Instrumento de capa no válido");
                layer[0] = part;
            }
            controls(&mut layer[2..6], &track["knobs"], [100; 4])?;
            controls(&mut layer[6..10], &track["adsr"], [100; 4])?;
            controls(&mut layer[10..14], &track["lfo"], [5, 100, 100, 6])?;
            layer[14] = byte(&track["attenuation"], 100)?;
            layer[15] = (layer[15] & !3)
                | u8::from(track["mute"] == true)
                | (u8::from(track["solo"] == true) << 1);
        }
        // A mismatched part loses its layer when H1 loads the event.
        let new = input.song()?;
        let initial = &h["record"];
        for i in 0..512 {
            let s = new.song();
            let id = s[1548 + i];
            if s[12 + i] == 0 || id == 0 {
                continue;
            }
            let pos = 2060 + 16 * usize::from(id - 1);
            if initial[original_split + pos] != s[pos]
                || initial[original_split + 524 + i] != s[524 + i]
                || initial[original_split + 1548 + i] != id
                || initial[original_split + 12 + i] == 0
            {
                ensure!(
                    s[pos] != 0 && s[pos] == s[524 + i],
                    "La nota STEP no pertenece a su capa"
                );
            }
        }
        for (i, e) in new.events().enumerate().filter(|(_, e)| e[5] > 0) {
            let pos = split + 2060 + 16 * usize::from(e[5] - 1);
            if split != original_split
                || initial[pos] != input.record[pos]
                || initial[12 + 8 * i + 4] != e[4]
                || initial[12 + 8 * i + 5] != e[5]
            {
                ensure!(
                    input.record[pos] == e[4],
                    "La nota LOOP no pertenece a su capa"
                );
            }
        }
        // Never silently ignore a requested edit, including unknown fields.
        let mut actual = musical(&input.song()?);
        // Early song/1 files kept the bar selector only in H1SG.
        if m.get("bars").is_none() {
            actual.as_object_mut().unwrap().remove("bars");
        }
        ensure!(
            actual == *m,
            "Edición no representable por el adaptador H1; no se ha sustituido por el original"
        );
        Ok(input)
    }
}
