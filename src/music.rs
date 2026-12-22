use crate::flash::Song;
use anyhow::{ensure, Result};
use midly::{Format, Header, MetaMessage, MidiMessage, Smf, Timing, TrackEvent, TrackEventKind};
use std::{
    collections::{BTreeMap, BTreeSet},
    io::{Seek, Write},
    sync::atomic::{AtomicBool, Ordering},
};

pub const ENGINE: &str = env!("G1_REV");

/// Match the G1 loop export frames in app/comms.h (distinct from snapshot SysEx).
pub fn sysex(song: &Song) -> Vec<u8> {
    let mut raw = Vec::new();
    let mut frame = |kind: u8, prefix: &[u8], payload: &[u8]| {
        raw.extend_from_slice(&[0xf0, 0x7d, 0x68, 0x31]);
        raw.push(kind);
        raw.extend_from_slice(prefix);
        for bytes in payload.chunks(7) {
            let high = bytes
                .iter()
                .enumerate()
                .fold(0, |bits, (i, x)| bits | ((x >> 7) << i));
            raw.push(high);
            raw.extend(bytes.iter().map(|x| x & 127));
        }
        raw.push(0xf7);
    };
    let data = song.loop_data();
    let mut header = vec![
        1,
        song.bpm(),
        song.song()[6],
        song.song()[5],
        song.state()[13],
        16,
    ];
    for field in [0, 14, 15] {
        header.extend(song.layers().map(|l| l[field]));
    }
    header.extend_from_slice(&(data.len() as u32).to_le_bytes());
    frame(b'H', &[], &header);
    for (i, chunk) in data.chunks(196).enumerate() {
        frame(b'D', &[(i & 127) as u8, (i >> 7) as u8], chunk);
    }
    frame(b'E', &[], &crc32fast::hash(data).to_le_bytes());
    raw
}

unsafe extern "C" {
    fn companion_start(state: *const u8, ns: u32, song: *const u8, n: u32) -> i32;
    fn companion_render(pcm: *mut i32, n: u32, frame_ms: u32);
}

pub fn wav(song: &Song, output: impl Write + Seek) -> Result<()> {
    wav_until(song, output, || false)
}

pub fn wav_until(
    song: &Song,
    output: impl Write + Seek,
    cancelled: impl Fn() -> bool,
) -> Result<()> {
    let frames = song.frames();
    ensure!(
        frames * 6 + 128 < u32::MAX as u64,
        "La canción supera el límite de WAV"
    );
    let spec = hound::WavSpec {
        channels: 2,
        sample_rate: 44100,
        bits_per_sample: 24,
        sample_format: hound::SampleFormat::Int,
    };
    let mut writer = hound::WavWriter::new(output, spec)?;
    // The G1 engine has global state, including tails and gain.
    static USED: AtomicBool = AtomicBool::new(false);
    ensure!(
        !USED.swap(true, Ordering::SeqCst),
        "El motor G1 requiere un proceso nuevo por canción"
    );
    // SAFETY: Song validated both lengths; buffers live through the synchronous load.
    let status = unsafe {
        companion_start(
            song.state().as_ptr(),
            song.state().len() as u32,
            song.combined().as_ptr(),
            song.combined().len() as u32,
        )
    };
    ensure!(status == 0, "G1 rechazó el estado o la canción");
    let mut pcm = [0i32; 512];
    let mut frame = 0u64;
    for pos in (0..frames).step_by(256) {
        ensure!(!cancelled(), "Exportación cancelada");
        let n = (frames - pos).min(256);
        let ms = if (pos + n) * 60 >= 44100 * (frame + 1) {
            frame += 1;
            (frame * 1000 / 60) as u32
        } else {
            0
        };
        // SAFETY: at most 256 stereo frames, no concurrent engine access.
        unsafe { companion_render(pcm.as_mut_ptr(), n as u32, ms) };
        for &sample in &pcm[..2 * n as usize] {
            writer.write_sample(sample)?;
        }
    }
    writer.finalize()?;
    Ok(())
}

fn meta(delta: u32, msg: MetaMessage<'static>) -> TrackEvent<'static> {
    TrackEvent {
        delta: delta.into(),
        kind: TrackEventKind::Meta(msg),
    }
}

struct Event {
    time: u64,
    note: u8,
    velocity: Option<u8>,
}

fn track_id(layer: u8, part: u8) -> i16 {
    if layer == 0 {
        -i16::from(part)
    } else {
        i16::from(layer)
    }
}

fn pattern(song: &Song, arranged: bool) -> BTreeMap<i16, Vec<Event>> {
    let mut tracks = BTreeMap::<i16, Vec<Event>>::new();
    if !arranged || !song.is_step() {
        for e in song.events() {
            // A mismatched part loses its layer during eng_loop_load. Keep
            // the stored IDs for the separate, unarranged LOOP export.
            let layer = if arranged {
                song.layer_of(e[5], e[4])
            } else {
                e[5]
            };
            tracks.entry(track_id(layer, e[4])).or_default().push(Event {
                time: u64::from(u16::from_le_bytes([e[0], e[1]])) * 10000,
                note: e[2],
                velocity: (e[3] & 1 != 0).then_some(e[6]),
            });
        }
        return tracks;
    }
    let s = song.song();
    for i in 0..song.step_count() {
        let start = song.step_time(i);
        let off = start + (song.step_time(i + 1) - start) * 85 / 100;
        for j in i * 8..i * 8 + 8 {
            let Some(note) = s[12 + j].checked_sub(1) else {
                continue;
            };
            let part = s[524 + j];
            let layer = if s[10] != 0 { song.step_layer(j) } else { 0 };
            let events = tracks
                .entry(track_id(layer, if s[10] == 0 { 0 } else { part }))
                .or_default();
            events.push(Event {
                time: start,
                note,
                velocity: Some(s[1036 + j]),
            });
            events.push(Event {
                time: off,
                note,
                velocity: None,
            });
        }
    }
    tracks
}

fn midi_tick(time: u64) -> u32 {
    ((time + 5000) / 10000) as u32
}

/// One pass with all layers for the raw loop, or one traversal of SONG.
pub fn midi(song: &Song, arranged: bool) -> Result<(Vec<u8>, usize)> {
    let (data, report) = encode(song, arranged)?;
    Ok((data, report.attacks))
}

#[derive(Default, serde::Serialize)]
struct Delivery {
    tracks: usize,
    attacks: usize,
    retriggers: usize,
    rounded_events: usize,
    reused_channels: usize,
}

/// Run the actual encoder so preview and export cannot disagree on masking,
/// rounding or the channel assigned to a track.
pub fn delivery(song: &Song) -> Result<serde_json::Value> {
    let (data, report) = encode(song, true)?;
    let pcm_bytes = song.frames() * 6;
    Ok(serde_json::json!({
        "midi":report, "midi_bytes":data.len(), "pcm_bytes":pcm_bytes,
        "wav_supported":pcm_bytes + 128 < u32::MAX as u64,
        "engine":ENGINE, "frames":song.frames(),
    }))
}

fn encode(song: &Song, arranged: bool) -> Result<(Vec<u8>, Delivery)> {
    let masks = if arranged {
        song.masks()
    } else {
        vec![u16::MAX]
    };
    let ticks = if arranged {
        song.pass_time()
    } else {
        u64::from(song.ticks()) * 10000
    };
    let mut smf = Smf::new(Header::new(Format::Parallel, Timing::Metrical(96.into())));
    let (num, den) = song.meter();
    smf.tracks.push(vec![
        meta(
            0,
            MetaMessage::Tempo((60_000_000 / u32::from(song.bpm())).into()),
        ),
        meta(0, MetaMessage::TimeSignature(num, den.ilog2() as u8, 24, 8)),
        meta(
            midi_tick(ticks * masks.len() as u64),
            MetaMessage::EndOfTrack,
        ),
    ]);
    let groups = pattern(song, arranged);
    let names: Vec<_> = groups
        .keys()
        .map(|&layer| {
            if layer > 0 {
                format!("Capa {layer}")
            } else {
                format!("G1 parte {}", -layer)
            }
        })
        .collect();
    let mut report = Delivery {
        tracks: groups.len(),
        reused_channels: groups.len().saturating_sub(15),
        ..Delivery::default()
    };
    for (i, (layer, mut events)) in groups.into_iter().enumerate() {
        events.sort_by_key(|e| e.time);
        let ch = (i % 15) as u8;
        let channel = (ch + u8::from(ch >= 9)).into();
        let mut track = vec![TrackEvent {
            delta: 0.into(),
            kind: TrackEventKind::Meta(MetaMessage::TrackName(names[i].as_bytes())),
        }];
        let mut last = 0;
        for (pass, mask) in masks.iter().enumerate() {
            if layer > 0 && mask & (1 << (layer - 1)) == 0 {
                continue;
            }
            let base = pass as u64 * ticks;
            let mut held = BTreeSet::new();
            let mut send = |at: u32, message: MidiMessage| {
                track.push(TrackEvent {
                    delta: (at - last).into(),
                    kind: TrackEventKind::Midi { channel, message },
                });
                last = at;
            };
            for e in &events {
                let at = midi_tick(base + e.time);
                let key = e.note.into();
                let releasing = held.remove(&key);
                if (releasing || e.velocity.is_some()) && (base + e.time) % 10000 != 0 {
                    report.rounded_events += 1;
                }
                if releasing {
                    send(at, MidiMessage::NoteOff { key, vel: 0.into() });
                }
                if let Some(velocity) = e.velocity {
                    report.retriggers += usize::from(releasing);
                    let vel = if velocity == 0 { 127 } else { velocity };
                    send(
                        at,
                        MidiMessage::NoteOn {
                            key,
                            vel: vel.into(),
                        },
                    );
                    held.insert(key);
                    report.attacks += 1;
                }
            }
            for key in held {
                send(
                    midi_tick(base + ticks),
                    MidiMessage::NoteOff { key, vel: 0.into() },
                );
            }
        }
        track.push(meta(0, MetaMessage::EndOfTrack));
        smf.tracks.push(track);
    }
    let mut data = vec![];
    smf.write_std(&mut data)?;
    Ok((data, report))
}
