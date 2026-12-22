//! G1W1 work and project payloads (g1/app/work.h).
use anyhow::{ensure, Result};
use serde_json::{json, Value};

pub const SIZE: usize = 1 << 20;
const SONG_SIZE: usize = 2352;

// G1 part_ok: 16 banks of nine codes; only LAVA has a ninth algorithm.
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

pub struct Song<'a> {
    state: &'a [u8],
    sound_id: Option<u32>,
    record: &'a [u8],
    split: usize,
    // Playback view only. Keep the saved layer slots and settings intact.
    loaded_parts: [u8; 16],
}

// G1 song_tidy -> eng_loop_load -> layers_tidy. LOOP matches by part,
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
    pub(crate) fn from_project(
        state: &'a [u8],
        record: &'a [u8],
        sound_id: Option<u32>,
    ) -> Result<Self> {
        ensure!(
            state.len() == 3344 && state.starts_with(b"H1H1\x09"),
            "Estado G1 incompatible: se requiere H1H1 v9"
        );
        ensure!((40..=240).contains(&state[12]), "Tempo fuera de rango");
        ensure!(state[13] <= 100, "Swing fuera de rango");
        let split = components(record)?;
        Ok(Self {
            state,
            sound_id,
            record,
            split,
            loaded_parts: loaded_parts(&record[12..split], &record[split..]),
        })
    }

    /// Parse one extracted G1W1 file, not a flash image.
    pub fn parse(b: &'a [u8]) -> Result<Self> {
        ensure!(
            b.len() >= 12 && b.starts_with(b"G1W1"),
            "Cabecera G1W1 inválida"
        );
        let n = u32_at(b, 4) as usize;
        ensure!(
            matches!(n, 3344 | 3348)
                && b.len() >= 12 + n
                && b.len() - 12 - n == u32_at(b, 8) as usize,
            "Longitudes G1W1 incorrectas"
        );
        let sound_id = (n == 3348).then(|| u32_at(b, 12 + 3344));
        Self::from_project(&b[12..12 + 3344], &b[12 + n..], sound_id)
    }

    pub fn sound_id(&self) -> Option<u32> {
        self.sound_id
    }

    pub fn state(&self) -> &'a [u8] {
        self.state
    }
    pub fn combined(&self) -> &[u8] {
        self.record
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

    // Same whole-bar reduction as step_bars() in G1. Slots past the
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

    // Units of 1/10000 tick keep G1's 0.34 * swing/100 exact, even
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
        info["perfil"] = json!("G1W1");
        info["estado"] = json!({"version":9,"sound_id":self.sound_id});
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
    fn work_lengths_and_library_selection() {
        let mut work = b"G1W1".to_vec();
        work.extend(3348u32.to_le_bytes());
        work.extend((12 + SONG_SIZE as u32).to_le_bytes());
        work.extend(b"H1H1\x09");
        work.resize(12 + 3344, 0);
        work[24] = 123;
        work.extend(0x87654321u32.to_le_bytes());
        work.extend(b"H1LP\x02\0\0\0\x60\0\0\0H1SG");
        work.resize(work.len() + SONG_SIZE - 4, 0);
        let song = Song::parse(&work).unwrap();
        assert_eq!(song.sound_id(), Some(0x87654321));
        assert_eq!(song.state().len(), 3344);
        assert_eq!(Song::summary(&work)["bpm"], 123);
        work.drain(12 + 3344..12 + 3348);
        assert!(Song::parse(&work).is_err());
        work[4..8].copy_from_slice(&3344u32.to_le_bytes());
        assert_eq!(Song::parse(&work).unwrap().sound_id(), None);
        work.push(0);
        assert!(Song::parse(&work).is_err());
        assert!(Song::parse(&[0; SIZE]).is_err());
    }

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
            let song = Song::from_project(&state, record, None).unwrap();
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
