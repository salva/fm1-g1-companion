//! H1 144e131: base/device/storage.c (A/B), app/app.c (ring) and core/h1.c.
use anyhow::{ensure, Context, Result};
use crc32fast::hash;
use serde_json::{json, Value};

pub const SIZE: usize = 1 << 20;
const PAGE: usize = 256;
const SLOT: usize = 5 * 4096;
const SONG_SIZE: usize = 2352;

// H1 part_ok: 16 banks of nine codes; only LAVA has a ninth algorithm.
fn valid_part(part: u8) -> bool {
    (1..=144).contains(&part) && (part % 9 != 0 || part == 90)
}

pub(crate) fn instrument(part: u8) -> Option<String> {
    const NAMES: [&str; 16] = [
        "COZY", "ORBIT", "KOI", "HAUNT", "TIDE", "PIP", "BONK", "URCHIN", "TWANG", "LAVA", "KNOT",
        "INK", "BARD", "TURBO", "TILT", "PLUNK",
    ];
    if !valid_part(part) {
        return None;
    }
    let index = part - 1;
    let name = NAMES[usize::from(index / 9)];
    Some(format!("{name} {}", index % 9 + 1))
}

fn u16_at(b: &[u8], i: usize) -> u16 {
    u16::from_le_bytes(b[i..i + 2].try_into().unwrap())
}
fn u32_at(b: &[u8], i: usize) -> u32 {
    u32::from_le_bytes(b[i..i + 4].try_into().unwrap())
}

#[derive(Clone, Copy)]
struct Record<'a> {
    offset: usize,
    sequence: u32,
    data: &'a [u8],
}

fn state_at(b: &[u8], offset: usize) -> Option<Record<'_>> {
    let h = &b[offset..offset + 4096];
    if &h[..4] != b"X0X0" || u16_at(h, 4) != 0 || hash(&h[..28]) != u32_at(h, 28) {
        return None;
    }
    let data = h[PAGE..].get(..u32_at(h, 12) as usize)?;
    (hash(data) == u32_at(h, 16)).then_some(Record {
        offset,
        sequence: u32_at(h, 8),
        data,
    })
}

fn newer(candidate: Record, old: Option<Record>) -> bool {
    old.is_none_or(|r| candidate.sequence.wrapping_sub(r.sequence) as i32 > 0)
}

pub struct Inventory<'a> {
    state: Option<Record<'a>>,
    latest: Option<Record<'a>>,
    valid: Vec<Record<'a>>,
    issues: Vec<Value>,
    states: Vec<Value>,
}

impl<'a> Inventory<'a> {
    pub fn scan(b: &'a [u8]) -> Result<Self> {
        ensure!(b.len() == SIZE, "Se esperaba una flash FM-1 de 1 MiB");
        let mut states = Vec::new();
        let mut state: Option<Record> = None;
        for offset in [0xfc000, 0xfd000] {
            if let Some(r) = state_at(b, offset) {
                if state.is_none_or(|s| r.sequence > s.sequence) {
                    state = Some(r);
                }
                states.push(json!({"offset":offset,"secuencia":r.sequence,"formato":if r.data.starts_with(b"H1H1"){r.data.get(4)}else{None}}));
            } else {
                states.push(json!({"offset":offset,"estado":if b[offset..offset+4096].iter().all(|&v|v==255){"vacío"}else{"inválido"}}));
            }
        }
        let mut valid = Vec::new();
        let mut issues = Vec::new();
        let mut latest: Option<Record> = None;
        for base in (0xc8000..0xdc000).step_by(SLOT) {
            // H1 selects a winner per slot before comparing the four winners.
            let mut winner = None;
            let mut offset = base;
            while offset < base + SLOT {
                let h = &b[offset..base + SLOT];
                if &h[..4] != b"H1LR" && &h[..4] != b"H1LX" {
                    if h.iter().any(|&v| v != 255) {
                        issues.push(json!({"offset":offset,"estado":if h[..4]==[255;4]{"incompleto"}else{"desconocido"}}));
                    }
                    break;
                }
                let n = u32_at(h, 8) as usize;
                let Some(data) = h[PAGE..].get(..n) else {
                    issues.push(json!({"offset":offset,"estado":"longitud inválida"}));
                    break;
                };
                let sequence = u32_at(h, 4);
                if &h[..4] == b"H1LX" || n < 12 || hash(data) != u32_at(h, 12) {
                    issues.push(json!({"offset":offset,"estado":if &h[..4]==b"H1LX"{"abandonado"}else{"dañado"}}));
                } else {
                    let r = Record {
                        offset,
                        sequence,
                        data,
                    };
                    valid.push(r);
                    if newer(r, winner) {
                        winner = Some(r);
                    }
                }
                offset += PAGE + n.next_multiple_of(PAGE);
            }
            if let Some(r) = winner.filter(|&r| newer(r, latest)) {
                latest = Some(r);
            }
        }
        Ok(Self {
            state,
            latest,
            valid,
            issues,
            states,
        })
    }

    fn describe_record(&self, r: Record) -> Value {
        let current = self.latest.is_some_and(|s| s.offset == r.offset);
        let mut info = json!({"id":format!("{:05x}",r.offset),"offset":r.offset,"secuencia":r.sequence,
        "vigente":current,"bytes":r.data.len(),"crc32":hash(r.data),"completa":false});
        match components(r.data) {
            Ok(split) => {
                info["eventos"] = json!((split - 12) / 8);
                info["ticks"] = json!(u16_at(r.data, 8));
                info["modo"] = json!(if r.data[split + 4] == 0 {
                    "LOOP"
                } else {
                    "STEP"
                });
                info["partes_song"] = json!(r.data[split + 2317]);
                if current {
                    match self.song() {
                        Ok(song) => {
                            info["completa"] = json!(true);
                            info["estado"] = song.describe()["estado"].clone();
                        }
                        Err(e) => info["limitacion"] = json!(e.to_string()),
                    }
                } else {
                    info["limitacion"] = json!(
                        "Sin estado A/B contemporáneo confirmado: tempo y sonido desconocidos"
                    );
                }
            }
            Err(e) => info["limitacion"] = json!(e.to_string()),
        }
        info
    }

    pub fn describe(&self) -> Value {
        json!({"perfil":"H1@144e131","estados":self.states,"estado_elegido":self.state.map(|s|s.offset),
        "registros":self.valid.iter().map(|&r|self.describe_record(r)).collect::<Vec<_>>(),
        "incidencias":self.issues})
    }

    pub(crate) fn select(&self, id: &str) -> Result<(Value, &'a [u8], Option<usize>)> {
        let r = if id == "actual" {
            self.latest
        } else {
            self.valid
                .iter()
                .copied()
                .find(|r| format!("{:05x}", r.offset) == id)
        }
        .context("Registro no encontrado o no íntegro; consulta songs list")?;
        Ok((self.describe_record(r), r.data, components(r.data).ok()))
    }

    fn song(&self) -> Result<Song<'a>> {
        let state = self.state.context("No hay estado A/B de H1 válido")?;
        let record = self
            .latest
            .context("No hay un registro H1LR válido en la flash")?;
        Song::validated(state, record)
    }
}

pub struct Song<'a> {
    state: Record<'a>,
    record: Record<'a>,
    split: usize,
    // Playback view only. Keep the saved layer slots and settings intact.
    loaded_parts: [u8; 16],
}

// H1 song_tidy -> eng_loop_load -> layers_tidy. LOOP matches by part,
// including releases, and may restore a missing layer from its first event.
// STEP keeps a layer by slot ID alone, even outside the current pattern.
fn loaded_parts(events: &[u8], sg: &[u8]) -> [u8; 16] {
    let mut parts = [0; 16];
    let mut used = [false; 16];
    for (i, layer) in sg[2060..2316].chunks_exact(16).enumerate() {
        if valid_part(layer[0]) {
            parts[i] = layer[0];
        }
    }
    for e in events.chunks_exact(8) {
        if e[5] != 0 && valid_part(e[4]) {
            let i = usize::from(e[5] - 1);
            if parts[i] == 0 {
                parts[i] = e[4];
            }
            used[i] |= parts[i] == e[4];
        }
    }
    for j in 0..512 {
        let id = sg[1548 + j];
        if sg[12 + j] != 0 && id != 0 {
            used[usize::from(id - 1)] = true;
        }
    }
    for (part, keep) in parts.iter_mut().zip(used) {
        if !keep {
            *part = 0;
        }
    }
    parts
}

fn components(d: &[u8]) -> Result<usize> {
    ensure!(
        d.len() >= 12 && d.starts_with(b"H1LP\x02"),
        "Versión H1LP no compatible"
    );
    let count = u16_at(d, 6) as usize;
    let split = 12 + 8 * count;
    ensure!(
        count <= 2048 && (24..=61440).contains(&u16_at(d, 8)),
        "Cabecera H1LP incorrecta"
    );
    ensure!(
        d.len() == split + SONG_SIZE && d[split..].starts_with(b"H1SG"),
        "Registro sin H1SG completo de 2352 bytes"
    );
    let sg = &d[split..];
    let parts = &sg[SONG_SIZE - 36..];
    ensure!(
        parts[0] <= 1 && parts[1] <= 16 && (parts[0] == 0 || parts[1] > 0),
        "Arreglo SONG incorrecto"
    );
    ensure!(
        sg[4] <= 1 && sg[5] <= 7 && sg[6] < 5 && sg[8] <= 2 && sg[10] <= 1,
        "Ajustes de secuenciador no válidos"
    );
    for i in 0..512 {
        ensure!(
            sg[12 + i] == 0 || (sg[12 + i] <= 128 && sg[1036 + i] <= 127 && sg[1548 + i] <= 16),
            "Nota STEP fuera de rango en el paso {}",
            i / 8 + 1
        );
    }
    for e in d[12..split].chunks_exact(8) {
        ensure!(
            u16_at(e, 0) < u16_at(d, 8) && e[2] < 128 && e[5] <= 16 && e[6] < 128,
            "Evento H1LP fuera de rango"
        );
    }
    Ok(split)
}

impl<'a> Song<'a> {
    fn validated(state: Record<'a>, record: Record<'a>) -> Result<Self> {
        ensure!(
            state.data.len() == 3344 && state.data.starts_with(b"H1H1\x09"),
            "Estado no compatible: se requiere H1 v9"
        );
        ensure!((40..=240).contains(&state.data[12]), "Tempo fuera de rango");
        ensure!(state.data[13] <= 100, "Swing fuera de rango");
        let split = components(record.data)?;
        Ok(Self {
            state,
            record,
            split,
            loaded_parts: loaded_parts(&record.data[12..split], &record.data[split..]),
        })
    }

    pub(crate) fn from_project(state: &'a [u8], record: &'a [u8]) -> Result<Self> {
        Self::validated(
            Record {
                data: state,
                offset: 0,
                sequence: 0,
            },
            Record {
                data: record,
                offset: 0,
                sequence: 0,
            },
        )
    }

    pub fn parse(b: &'a [u8]) -> Result<Self> {
        Inventory::scan(b)?.song()
    }

    pub fn state(&self) -> &'a [u8] {
        self.state.data
    }
    pub fn combined(&self) -> &[u8] {
        self.record.data
    }
    pub fn song(&self) -> &[u8] {
        &self.combined()[self.split..]
    }
    pub fn loop_data(&self) -> &[u8] {
        &self.combined()[..self.split]
    }
    pub fn events(&self) -> impl Iterator<Item = &[u8]> {
        self.loop_data()[12..].chunks_exact(8)
    }
    pub fn bpm(&self) -> u8 {
        self.state()[12]
    }
    pub fn ticks(&self) -> u16 {
        u16_at(self.loop_data(), 8)
    }
    pub fn meter(&self) -> (u8, u8) {
        [(4, 4), (3, 4), (5, 4), (6, 8), (7, 8)][self.song()[6] as usize]
    }
    pub fn layers(&self) -> impl Iterator<Item = &[u8]> {
        self.song()[2060..2316].chunks_exact(16)
    }

    pub(crate) fn layer_of(&self, id: u8, part: u8) -> u8 {
        if id != 0 && part != 0 && self.loaded_parts[usize::from(id - 1)] == part {
            id
        } else {
            0
        }
    }

    // step_fire resolves a missing part to live_part before checking layer_of.
    pub(crate) fn step_layer(&self, j: usize) -> u8 {
        let s = self.song();
        let mut part = s[524 + j];
        if !valid_part(part) {
            let state = self.state();
            let bank = if state[5] < 16 { state[5] } else { 0 };
            let algo = state[28 + 24 * usize::from(bank)];
            part = 1 + bank * 9;
            if bank < state[456] && algo < 9 && valid_part(part + algo) {
                part += algo;
            }
        }
        self.layer_of(s[1548 + j], part)
    }

    pub fn is_step(&self) -> bool {
        self.song()[4] == 1
    }

    // Same whole-bar reduction as step_bars() in H1. Slots past the
    // playing length stay in the document when the user shortens a pattern.
    pub fn step_count(&self) -> usize {
        self.steps_for(1usize << self.song()[5], self.grid_ticks())
    }

    fn steps_for(&self, mut bars: usize, grid_ticks: usize) -> usize {
        let (num, den) = self.meter();
        let per_bar = 384 * usize::from(num) / usize::from(den) / grid_ticks;
        while bars * per_bar > 64 {
            bars /= 2;
        }
        bars * per_bar
    }

    pub(crate) fn step_options(&self) -> Value {
        let mut options = json!({"grid":{}, "bars":{}});
        for division in [8, 16, 32] {
            options["grid"][division.to_string()] =
                json!(self.steps_for(1usize << self.song()[5], 384 / division));
        }
        for i in 0..=7 {
            let bars = 1usize << i;
            options["bars"][bars.to_string()] = json!(self.steps_for(bars, self.grid_ticks()));
        }
        options
    }

    fn grid_ticks(&self) -> usize {
        [48, 24, 12][self.song()[8] as usize]
    }

    // Units of 1/10000 tick keep H1's 0.34 * swing/100 exact, even
    // across repeated odd-length patterns (e.g. seven eighth notes).
    pub(crate) fn step_time(&self, index: usize) -> u64 {
        let swing = if self.song()[8] < 2 {
            u64::from(self.state()[13]) * 34
        } else {
            0
        };
        self.grid_ticks() as u64 * (index as u64 * 10000 + (index % 2) as u64 * swing)
    }

    pub(crate) fn pass_time(&self) -> u64 {
        if self.is_step() {
            self.step_time(self.step_count())
        } else {
            u64::from(self.ticks()) * 10000
        }
    }

    pub fn frames(&self) -> u64 {
        (44100 * 60 * self.pass_time() * self.masks().len() as u64)
            .div_ceil(10000 * 96 * u64::from(self.bpm()))
    }

    // Same precedence as lay_hush_set(): disabled layers, solo, SONG, mute.
    pub fn masks(&self) -> Vec<u16> {
        let p = &self.song()[2316..];
        let mut solo = 0u16;
        let mut muted = 0u16;
        for (i, l) in self.layers().enumerate() {
            // A slot restored from LOOP starts with fresh flags.
            if l[0] == 0 || self.loaded_parts[i] != l[0] {
                continue;
            }
            if l[15] & 2 != 0 {
                solo |= 1 << i;
            }
            if l[15] & 1 != 0 {
                muted |= 1 << i;
            }
        }
        let passes = if p[0] == 1 { p[1] as usize } else { 1 };
        (0..passes)
            .map(|i| {
                if self.song()[10] == 0 {
                    u16::MAX
                } else if solo != 0 {
                    solo
                } else if p[0] == 1 {
                    u16_at(p, 4 + i * 2) | !u16_at(p, 2)
                } else {
                    !muted
                }
            })
            .collect()
    }

    pub fn summary(bytes: &'a [u8]) -> Value {
        match Self::parse(bytes) {
            Ok(song) => song.musical_info(),
            Err(error) => json!({"no_disponible":error.to_string()}),
        }
    }

    pub fn describe(&self) -> Value {
        let mut info = self.musical_info();
        info["estado"] =
            json!({"offset":self.state.offset,"secuencia":self.state.sequence,"version":9});
        info["registro"] = json!({"offset":self.record.offset,"secuencia":self.record.sequence});
        info
    }

    pub fn musical_info(&self) -> Value {
        let (num, den) = self.meter();
        let layers = self
            .masks()
            .iter()
            .map(|mask| {
                (0..16)
                    .filter_map(|i| {
                        (self.loaded_parts[i] != 0 && mask & (1 << i) != 0).then_some(i + 1)
                    })
                    .collect::<Vec<_>>()
            })
            .collect::<Vec<_>>();
        json!({
            "bpm":self.bpm(),"compas":format!("{num}/{den}"),"ticks_bucle":self.ticks(),
            "duracion_segundos":self.frames() as f64 / 44100.0,
            "pasos_activos":self.step_count(),"ticks_por_paso":self.grid_ticks(),"swing":self.state()[13],
            "compases_efectivos": self.step_count() / (384 * usize::from(num) / usize::from(den) / self.grid_ticks()),
            "notas_bucle":self.events().filter(|e|e[3]&1!=0).count(),
            "notas_STEP":self.song()[12..12+8*self.step_count()].iter().filter(|&&v|v!=0).count(),
            "capas":self.layers().enumerate().filter(|(_,l)|l[0]>0).map(|(i,l)|json!({
                "capa":i+1,"efectiva":self.loaded_parts[i]==l[0],
                "parte":l[0],"instrumento":instrument(l[0]),"notas":if self.is_step(){
                    (0..8*self.step_count()).filter(|&j|self.song()[12+j]!=0 && self.song()[1548+j] as usize==i+1).count()
                }else{self.events().filter(|e|e[5] as usize==i+1 && e[3]&1!=0).count()}
            })).collect::<Vec<_>>(),
            "modo":if self.song()[4]==0 {"LOOP"} else {"STEP"},
            "SONG":{"activo":self.song()[2316]==1,"capas_por_parte":layers},
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::music;

    #[test]
    fn solo_depends_on_both_patterns_and_survives_in_the_document() {
        let mut state = [0; 3344];
        state[..5].copy_from_slice(b"H1H1\x09");
        state[12] = 120;
        let mut record = b"H1LP\x02\0\x02\0\x60\0\0\0".to_vec();
        record.extend([0, 0, 60, 1, 1, 1, 99, 0, 48, 0, 60, 0, 1, 1, 0, 0]);
        let split = record.len();
        let mut sg = [0; SONG_SIZE];
        sg[..4].copy_from_slice(b"H1SG");
        sg[10] = 1;
        sg[2060] = 1;
        sg[2076] = 90; // LAVA 9
        sg[2076 + 15] = 2;
        record.extend(sg);
        let check = |record: &[u8], effective: bool, attacks: usize| {
            let song = Song::from_project(&state, record).unwrap();
            let info = song.musical_info();
            assert_eq!(info["capas"][1]["efectiva"], effective);
            assert_eq!(song.layers().nth(1).unwrap()[15], 2);
            assert_eq!(music::midi(&song, true).unwrap().1, attacks);
            assert_eq!(music::midi(&song, false).unwrap().1, 1);
        };
        check(&record, false, 1);
        // An empty slot with stale metadata is ignored. Once occupied it
        // keeps the Solo even at the last hidden slot with a different part.
        record[split + 1548 + 511] = 2;
        record[split + 524 + 511] = 1;
        check(&record, false, 1);
        record[split + 12 + 511] = 64;
        check(&record, true, 0);
        record[split + 12 + 511] = 0;
        // LOOP, in contrast, drops a mismatched layer ID on load.
        record[20 + 5] = 2;
        check(&record, false, 1);
        record[20 + 4] = 90;
        check(&record, true, 0);
        record[split + 2076] = 9; // reserved, recovered from LOOP without Solo
        check(&record, false, 1);
    }
}
