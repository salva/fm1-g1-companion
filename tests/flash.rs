use crc32fast::hash;
use fm1_h1::{
    archive::Image,
    flash::{Song, SIZE},
    music,
};
use midly::{MidiMessage, Smf, TrackEventKind};
use std::{fs, io::Read, process::Command};

fn state(b: &mut [u8], offset: usize, seq: u32, tempo: u8) {
    let h = &mut b[offset..offset + 4096];
    h.fill(0);
    h[..4].copy_from_slice(b"X0X0");
    h[8..12].copy_from_slice(&seq.to_le_bytes());
    h[12..16].copy_from_slice(&3344u32.to_le_bytes());
    h[256..261].copy_from_slice(b"H1H1\x09");
    h[256 + 12] = tempo;
    let crc = hash(&h[256..256 + 3344]);
    h[16..20].copy_from_slice(&crc.to_le_bytes());
    let header = hash(&h[..28]);
    h[28..32].copy_from_slice(&header.to_le_bytes());
}

fn record(b: &mut [u8], offset: usize, seq: u32) {
    // Two notes on two layers; SONG plays one layer in each pass.
    let mut body = b"H1LP\x02\0\x04\0\x60\0\0\0".to_vec();
    for (layer, note) in [(1, 60), (2, 67)] {
        body.extend([
            0, 0, note, 1, 1, layer, 99, 0, 48, 0, note, 0, 1, layer, 0, 0,
        ]);
    }
    let mut sg = [0u8; 2352];
    sg[..4].copy_from_slice(b"H1SG");
    sg[10] = 1;
    sg[2060] = 1;
    sg[2076] = 1;
    sg[2316..2324].copy_from_slice(&[1, 2, 3, 0, 1, 0, 2, 0]);
    body.extend(sg);
    let h = &mut b[offset..];
    h[..4].copy_from_slice(b"H1LR");
    h[4..8].copy_from_slice(&seq.to_le_bytes());
    h[8..12].copy_from_slice(&(body.len() as u32).to_le_bytes());
    h[12..16].copy_from_slice(&hash(&body).to_le_bytes());
    h[256..256 + body.len()].copy_from_slice(&body);
}

fn fixture() -> Vec<u8> {
    let mut b = vec![0xff; SIZE];
    state(&mut b, 0xfc000, 42, 120);
    state(&mut b, 0xfd000, 41, 90);
    record(&mut b, 0xc8000, 1);
    b
}

#[test]
fn corrupt_newest_state_and_wrapping_ring() {
    let mut b = fixture();
    b[0xfc110] ^= 1;
    record(&mut b, 0xc8000, u32::MAX);
    record(&mut b, 0xcd000, 0);
    record(&mut b, 0xd2000, 1);
    b[0xd2100] ^= 1;
    let s = Song::parse(&b).unwrap();
    assert_eq!(s.bpm(), 90);
    assert_eq!(s.describe()["registro"]["secuencia"], 0);
    b[0xcd000..0xcd004].copy_from_slice(b"H1LX");
    assert_eq!(
        Song::parse(&b).unwrap().describe()["registro"]["secuencia"],
        u32::MAX
    );
    b[0xc8008..0xc800c].fill(0xff);
    assert!(Song::parse(&b).is_err());
}

#[test]
fn song_midi_preserves_timing_velocity_and_layer_selection() {
    let b = fixture();
    let s = Song::parse(&b).unwrap();
    let (data, count) = music::midi(&s, true).unwrap();
    assert_eq!(count, 2);
    let smf = Smf::parse(&data).unwrap();
    let mut notes = Vec::new();
    for track in smf.tracks {
        let mut tick = 0;
        for event in track {
            tick += event.delta.as_int();
            if let TrackEventKind::Midi {
                message: MidiMessage::NoteOn { key, vel },
                ..
            } = event.kind
            {
                notes.push((tick, key.as_int(), vel.as_int()));
            }
        }
    }
    assert_eq!(notes, [(0, 60, 99), (96, 67, 99)]);
}

#[test]
fn import_extract_and_verify_without_device() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let run = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_fm1-h1"))
            .args(args)
            .current_dir(root)
            .output()
            .unwrap()
    };
    let b = fixture();
    fs::write(root.join("a.bin"), &b).unwrap();
    assert!(!run(&["verify", "a.bin"]).status.success());
    assert!(run(&["import", "a.bin", "image.zip"]).status.success());
    assert!(run(&["verify", "image.zip"]).status.success());
    assert_eq!(Image::open(&root.join("image.zip")).unwrap().bytes, b);
    let result = run(&["extract", "image.zip", "song.zip"]);
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    let mut z = zip::ZipArchive::new(fs::File::open(root.join("song.zip")).unwrap()).unwrap();
    let mut wav = vec![];
    z.by_name("cancion.wav")
        .unwrap()
        .read_to_end(&mut wav)
        .unwrap();
    let mut audio = hound::WavReader::new(&wav[..]).unwrap();
    assert_eq!(audio.duration(), 44100);
    assert!(audio.samples::<i32>().any(|s| s.unwrap() != 0));
    assert!(!run(&["import", "a.bin", "image.zip"]).status.success());
    assert_eq!(Image::open(&root.join("image.zip")).unwrap().bytes, b);
    fs::write(root.join("a.json"), r#"{"model":"FM-1","sha256":"wrong"}"#).unwrap();
    assert!(!run(&["extract", "a.bin", "bad.zip"]).status.success());
    assert!(!root.join("bad.zip").exists());
}
