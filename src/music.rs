use crate::flash::Song;
use anyhow::{ensure, Result};
use midly::{Format, Header, MetaMessage, MidiMessage, Smf, Timing, TrackEvent, TrackEventKind};
use std::{
    collections::{BTreeMap, BTreeSet},
    io::{Seek, Write},
    sync::atomic::{AtomicBool, Ordering},
};

pub const ENGINE: &str = env!("H1_REV");

/// Encode the legacy loop capture using the exact H1 H/D/E layout.
pub fn sysex(song: &Song) -> Vec<u8> {
    let mut raw = Vec::new();
    let mut frame = |kind: u8, prefix: &[u8], payload: &[u8]| {
        raw.extend_from_slice(b"\xf0\x7dh1");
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
    ensure!(
        song.song()[4] == 0,
        "STEP activo: el render actual requiere modo LOOP"
    );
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
    // The pinned C engine has global state, including tails and gain.
    static USED: AtomicBool = AtomicBool::new(false);
    ensure!(
        !USED.swap(true, Ordering::SeqCst),
        "El motor H1 requiere un proceso nuevo por canción"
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
    ensure!(status == 0, "H1 rechazó el estado o la canción");
    let mut pcm = [0i32; 512];
    let mut frame = 0u64;
    for pos in (0..frames).step_by(256) {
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

/// One pass with all layers for the raw loop, or one traversal of SONG.
pub fn midi(song: &Song, arranged: bool) -> Result<(Vec<u8>, usize)> {
    ensure!(
        !arranged || song.song()[4] == 0,
        "STEP activo: MIDI de LOOP no representa la canción"
    );
    let masks = if arranged {
        song.masks()
    } else {
        vec![u16::MAX]
    };
    let ticks = u32::from(song.ticks());
    let mut smf = Smf::new(Header::new(Format::Parallel, Timing::Metrical(96.into())));
    let (num, den) = song.meter();
    smf.tracks.push(vec![
        meta(
            0,
            MetaMessage::Tempo((60_000_000 / u32::from(song.bpm())).into()),
        ),
        meta(0, MetaMessage::TimeSignature(num, den.ilog2() as u8, 24, 8)),
        meta(ticks * masks.len() as u32, MetaMessage::EndOfTrack),
    ]);
    let mut groups = BTreeMap::<i16, Vec<&[u8]>>::new();
    for e in song.events() {
        let key = if e[5] == 0 {
            -(e[4] as i16)
        } else {
            i16::from(e[5])
        };
        groups.entry(key).or_default().push(e);
    }
    let names: Vec<_> = groups
        .keys()
        .map(|&layer| {
            if layer > 0 {
                format!("Capa {layer}")
            } else {
                format!("H1 parte {}", -layer)
            }
        })
        .collect();
    let mut notes = 0;
    for (i, (layer, mut events)) in groups.into_iter().enumerate() {
        events.sort_by_key(|e| u16::from_le_bytes([e[0], e[1]]));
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
            let base = pass as u32 * ticks;
            let mut held = BTreeSet::new();
            let mut send = |at: u32, message: MidiMessage| {
                track.push(TrackEvent {
                    delta: (at - last).into(),
                    kind: TrackEventKind::Midi { channel, message },
                });
                last = at;
            };
            for e in &events {
                let at = base + u32::from(u16::from_le_bytes([e[0], e[1]]));
                let key = e[2].into();
                if held.remove(&key) {
                    send(at, MidiMessage::NoteOff { key, vel: 0.into() });
                }
                if e[3] & 1 != 0 {
                    let vel = if e[6] == 0 { 127 } else { e[6] };
                    send(
                        at,
                        MidiMessage::NoteOn {
                            key,
                            vel: vel.into(),
                        },
                    );
                    held.insert(key);
                    notes += 1;
                }
            }
            for key in held {
                send(base + ticks, MidiMessage::NoteOff { key, vel: 0.into() });
            }
        }
        track.push(meta(0, MetaMessage::EndOfTrack));
        smf.tracks.push(track);
    }
    let mut data = vec![];
    smf.write_std(&mut data)?;
    Ok((data, notes))
}
