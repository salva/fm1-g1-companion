//! H1 144e131: base/device/storage.c (A/B), app/app.c (ring) and core/h1.c.
use anyhow::{ensure, Context, Result};
use crc32fast::hash;
use serde_json::{json, Value};

pub const SIZE: usize = 1 << 20;
const PAGE: usize = 256;
const SLOT: usize = 5 * 4096;
const SONG_SIZE: usize = 2352;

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

fn latest_loop(b: &[u8]) -> Option<Record<'_>> {
    let mut latest: Option<Record> = None;
    for base in (0xc8000..0xdc000).step_by(SLOT) {
        let mut offset = base;
        while offset < base + SLOT {
            let h = &b[offset..base + SLOT];
            if &h[..4] != b"H1LR" && &h[..4] != b"H1LX" {
                break;
            }
            let n = u32_at(h, 8) as usize;
            let Some(data) = h[PAGE..].get(..n) else {
                break;
            };
            let sequence = u32_at(h, 4);
            // Sequence wraps at 32 bits. H1LX only reserves space.
            if &h[..4] == b"H1LR"
                && n >= 12
                && hash(data) == u32_at(h, 12)
                && latest.is_none_or(|old| sequence.wrapping_sub(old.sequence) as i32 > 0)
            {
                latest = Some(Record {
                    offset,
                    sequence,
                    data,
                });
            }
            offset += PAGE + n.next_multiple_of(PAGE);
        }
    }
    latest
}

pub struct Song<'a> {
    state: Record<'a>,
    record: Record<'a>,
    split: usize,
}

impl<'a> Song<'a> {
    pub fn parse(b: &'a [u8]) -> Result<Self> {
        ensure!(b.len() == SIZE, "Se esperaba una flash FM-1 de 1 MiB");
        // A wins ties. A valid but unsupported winner must not be silently replaced.
        let state = [0xfd000, 0xfc000]
            .into_iter()
            .filter_map(|p| state_at(b, p))
            .max_by_key(|r| r.sequence)
            .context("No hay estado A/B de H1 válido")?;
        ensure!(
            state.data.len() == 3344 && state.data.starts_with(b"H1H1\x09"),
            "Estado no compatible: se requiere H1 v9"
        );
        ensure!((40..=240).contains(&state.data[12]), "Tempo fuera de rango");
        let record = latest_loop(b).context("No hay un registro H1LR válido en la flash")?;
        let d = record.data;
        ensure!(d.starts_with(b"H1LP\x02"), "Versión H1LP no compatible");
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
        let s = Self {
            state,
            record,
            split,
        };
        let sg = s.song();
        let parts = &sg[SONG_SIZE - 36..];
        ensure!(
            parts[0] <= 1 && parts[1] <= 16 && (parts[0] == 0 || parts[1] > 0),
            "Arreglo SONG incorrecto"
        );
        ensure!(
            sg[4] <= 1 && sg[6] < 5 && sg[10] <= 1,
            "Ajustes de secuenciador no válidos"
        );
        for e in s.events() {
            ensure!(
                u16_at(e, 0) < s.ticks() && e[2] < 128 && e[5] <= 16 && e[6] < 128,
                "Evento H1LP fuera de rango"
            );
        }
        Ok(s)
    }

    pub fn state(&self) -> &[u8] {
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
    pub fn frames(&self) -> u64 {
        (44100 * 60 * u64::from(self.ticks()) * self.masks().len() as u64)
            .div_ceil(96 * u64::from(self.bpm()))
    }

    // Same precedence as lay_hush_set(): disabled layers, solo, SONG, mute.
    pub fn masks(&self) -> Vec<u16> {
        let p = &self.song()[2316..];
        let mut solo = 0u16;
        let mut muted = 0u16;
        for (i, l) in self.layers().enumerate().filter(|(_, l)| l[0] != 0) {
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

    pub fn describe(&self) -> Value {
        let (num, den) = self.meter();
        let layers = self
            .masks()
            .iter()
            .map(|mask| {
                self.layers()
                    .enumerate()
                    .filter_map(|(i, l)| (l[0] != 0 && mask & (1 << i) != 0).then_some(i + 1))
                    .collect::<Vec<_>>()
            })
            .collect::<Vec<_>>();
        json!({
            "estado":{"offset":self.state.offset,"secuencia":self.state.sequence,"version":9},
            "registro":{"offset":self.record.offset,"secuencia":self.record.sequence},
            "bpm":self.bpm(),"compas":format!("{num}/{den}"),"ticks_bucle":self.ticks(),
            "notas_bucle":self.events().filter(|e|e[3]&1!=0).count(),
            "notas_STEP":self.song()[12..524].iter().filter(|&&v|v!=0).count(),
            "capas":self.layers().enumerate().filter(|(_,l)|l[0]>0).map(|(i,l)|json!({
                "capa":i+1,"parte":l[0],"notas":self.events().filter(|e|e[5] as usize==i+1 && e[3]&1!=0).count()
            })).collect::<Vec<_>>(),
            "modo":if self.song()[4]==0 {"LOOP"} else {"STEP"},
            "SONG":{"activo":self.song()[2316]==1,"capas_por_parte":layers},
        })
    }
}
