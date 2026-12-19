use crc32fast::hash;
use fm1_h1::{
    archive::Image,
    flash::{Inventory, Song, SIZE},
    music,
};
use midly::{MidiMessage, Smf, TrackEventKind};
use serde_json::{json, Value};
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
fn delivery_counts_masked_attacks_and_exact_pcm_frames() {
    let bytes = fixture();
    let song = Song::parse(&bytes).unwrap();
    let report = music::delivery(&song).unwrap();
    assert_eq!(report["midi"]["attacks"], 2);
    assert_eq!(report["midi"]["tracks"], 2);
    assert_eq!(report["midi"]["rounded_events"], 0);
    assert_eq!(
        report["midi_bytes"],
        music::midi(&song, true).unwrap().0.len()
    );
    assert_eq!(report["pcm_bytes"], 44100 * 6);
}

#[test]
fn simulation_checks_protected_boundaries_and_result_without_writes() {
    use fm1_h1::archive::simulate;
    use sha2::{Digest, Sha256};
    let image = |bytes: Vec<u8>| Image {
        manifest: json!({"sha256":format!("{:x}",Sha256::digest(&bytes)),
        "source":"G1 USB-MIDI","model":"FM-1","firmware":"G1","version":"0.1.0","identity":"test",
        "map":1,"protocol":1,"base":"H1@144e131"}),
        bytes,
        checked: true,
    };
    let current = image(fixture());
    let mut data = fixture();
    state(&mut data, 0xfd000, 43, 142);
    for i in [0xdbfff, 0xde000, 0xdffff] {
        data[i] ^= 1;
    }
    let backup = image(data);
    let report = simulate(&current, &backup).unwrap();
    assert_eq!(report["sectores"].as_array().unwrap().len(), 4);
    assert_eq!(report["antes"]["bpm"], 120);
    assert_eq!(report["despues"]["bpm"], 142);
    assert_eq!(current.bytes, fixture());
    for i in [0xc7fff, 0xdc000, 0xddfff, 0xe0000, 0xfbfff, 0xfe000] {
        let mut data = backup.bytes.clone();
        data[i] ^= 1;
        assert!(simulate(&current, &image(data)).is_err());
    }
    let mut other = image(fixture());
    other.manifest["identity"] = json!("other");
    assert!(simulate(&current, &other).is_err());
}

#[test]
fn standalone_project_replays_original_and_applies_layer_changes() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let run = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_fm1-h1"))
            .args(args)
            .current_dir(root)
            .output()
            .unwrap()
    };
    let ok = |args: &[&str]| {
        let output = run(args);
        assert!(
            output.status.success(),
            "{args:?}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
    };
    let mut b = fixture();
    // Outside application data: must not end up in the project.
    b[..512].fill(42);
    fs::write(root.join("a.bin"), &b).unwrap();
    ok(&["project", "a.bin", "track.json"]);
    ok(&["export", "a.bin", "before.wav"]);
    ok(&["export", "a.bin", "before.mid"]);
    fs::remove_file(root.join("a.bin")).unwrap();
    let read = |path: &str| fs::read(root.join(path)).unwrap();
    let original = read("track.json");
    let mut doc: Value = serde_json::from_slice(&original).unwrap();
    assert_eq!(doc["music"]["arrangement"]["parts"], json!([[1], [2]]));
    assert_eq!(doc["music"]["events"][2]["note"], 67);
    assert_eq!(doc["h1"]["state"].as_array().unwrap().len(), 3344);
    assert_eq!(doc["h1"]["record"].as_array().unwrap().len(), 2396);
    assert!(!String::from_utf8_lossy(&original).contains(&"42,".repeat(128)));
    ok(&["export", "track.json", "copy.wav"]);
    ok(&["export", "track.json", "copy.mid"]);
    assert_eq!(read("before.mid"), read("copy.mid"));
    assert!(read("before.wav") == read("copy.wav"));
    ok(&[
        "edit",
        "track.json",
        "new.json",
        "--layer",
        "1",
        "--transpose",
        "-2",
        "--knob",
        "2",
        "--value",
        "63",
    ]);
    ok(&["export", "new.json", "new.mid"]);
    ok(&["export", "new.json", "new.wav"]);
    let bytes = read("new.mid");
    let smf = Smf::parse(&bytes).unwrap();
    let notes = smf
        .tracks
        .iter()
        .flatten()
        .filter_map(|ev| match ev.kind {
            TrackEventKind::Midi {
                message: MidiMessage::NoteOn { key, .. } | MidiMessage::NoteOff { key, .. },
                ..
            } => Some(key.as_int()),
            _ => None,
        })
        .collect::<Vec<_>>();
    assert_eq!(notes, [58, 58, 67, 67]);
    assert!(read("before.wav") != read("new.wav"));
    assert!(original == read("track.json"));
    assert!(!run(&[
        "edit",
        "track.json",
        "fail.json",
        "--layer",
        "2",
        "--transpose",
        "100"
    ])
    .status
    .success());
    assert!(!root.join("fail.json").exists());
    doc["music"]["events"][0]["tick"] = json!(12);
    fs::write(
        root.join("incompatible.json"),
        serde_json::to_vec(&doc).unwrap(),
    )
    .unwrap();
    assert!(!run(&["export", "incompatible.json", "bad.mid"])
        .status
        .success());
    assert!(!root.join("bad.mid").exists());
}

#[test]
fn project_honors_song_precedence_and_rejects_bad_native_components() {
    use fm1_h1::project::{convert, RenderInput};
    let mut b = fixture();
    let base = 0xc8100;
    let sg = base + 44;
    b[sg + 4] = 1; // STEP in H1SG, LOOP in H1State
    b[sg + 12] = 61;
    b[sg + 524] = 90;
    b[sg + 1548] = 1;
    b[sg + 2060] = 90;
    b[sg + 2076] = 66;
    b[sg + 2092] = 9;
    let crc = hash(&b[base..base + 2396]);
    b[base - 244..base - 240].copy_from_slice(&crc.to_le_bytes());
    let mut image = Image {
        bytes: b,
        manifest: json!({"source":"G1 USB-MIDI","map":2,"base":"H1@144e131"}),
        checked: true,
    };
    assert!(convert(&image).is_err());
    image.manifest["map"] = json!(1);
    let mut doc = convert(&image).unwrap();
    assert_eq!(doc["music"]["layers"][0]["instrument"], "LAVA 9");
    assert_eq!(doc["music"]["layers"][1]["instrument"], "URCHIN 3");
    assert!(doc["music"]["layers"][2]["instrument"].is_null());
    assert_eq!(doc["music"]["steps"][0]["note"], 60);
    assert_eq!(doc["music"]["mode"], "step");
    let input = RenderInput::build(&doc).unwrap();
    assert_eq!(music::midi(&input.song().unwrap(), true).unwrap().1, 1);
    doc["h1"]["record"] = json!([72, 49, 76, 80, 2]);
    assert!(RenderInput::build(&doc).is_err());
}

#[test]
fn step_chords_swing_song_and_non_destructive_mode_switch() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    fs::write(root.join("a.bin"), fixture()).unwrap();
    let run = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_fm1-h1"))
            .args(args)
            .current_dir(root)
            .output()
            .unwrap()
    };
    let ok = |args: &[&str]| {
        let output = run(args);
        assert!(
            output.status.success(),
            "{args:?}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
    };
    ok(&["project", "a.bin", "loop.json"]);
    ok(&[
        "sequence",
        "loop.json",
        "grid.json",
        "--grid",
        "8",
        "--bars",
        "1",
        "--swing",
        "50",
        "--tempo",
        "120",
    ]);
    ok(&[
        "step",
        "grid.json",
        "one.json",
        "--step",
        "1",
        "--note",
        "60",
        "--layer",
        "1",
        "--velocity",
        "73",
    ]);
    ok(&[
        "step",
        "one.json",
        "chord.json",
        "--step",
        "1",
        "--slot",
        "8",
        "--note",
        "64",
        "--layer",
        "1",
    ]);
    ok(&[
        "step",
        "chord.json",
        "two.json",
        "--step",
        "2",
        "--note",
        "70",
        "--layer",
        "2",
    ]);
    ok(&[
        "edit",
        "two.json",
        "step.json",
        "--layer",
        "2",
        "--transpose",
        "2",
    ]);
    ok(&["export", "step.json", "step.mid"]);
    ok(&["export", "step.json", "step.wav"]);
    let bytes = fs::read(root.join("step.mid")).unwrap();
    let smf = Smf::parse(&bytes).unwrap();
    assert_eq!(smf.tracks[0].last().unwrap().delta.as_int(), 768);
    let mut notes = Vec::new();
    for track in smf.tracks.iter().skip(1) {
        let mut tick = 0;
        for event in track {
            tick += event.delta.as_int();
            if let TrackEventKind::Midi { message, .. } = event.kind {
                match message {
                    MidiMessage::NoteOn { key, vel } => {
                        notes.push((tick, key.as_int(), vel.as_int()))
                    }
                    MidiMessage::NoteOff { key, .. } => notes.push((tick, key.as_int(), 0)),
                    _ => panic!("Unexpected MIDI event"),
                }
            }
        }
    }
    // At 50% swing the pair is 56.16 + 39.84 ticks; gate is 85%.
    assert_eq!(
        notes,
        [
            (0, 60, 73),
            (0, 64, 127),
            (48, 60, 0),
            (48, 64, 0),
            (440, 72, 127),
            (474, 72, 0)
        ]
    );
    let mut audio = hound::WavReader::open(root.join("step.wav")).unwrap();
    assert_eq!(audio.duration(), 44100 * 4);
    assert!(audio.samples::<i32>().any(|s| s.unwrap() != 0));
    ok(&[
        "step",
        "step.json",
        "clear.json",
        "--step",
        "1",
        "--slot",
        "8",
        "--clear",
    ]);
    ok(&["sequence", "clear.json", "back.json", "--mode", "loop"]);
    ok(&["export", "back.json", "back.mid"]);
    assert_eq!(
        fs::read(root.join("back.mid")).unwrap(),
        music::midi(&Song::parse(&fixture()).unwrap(), true)
            .unwrap()
            .0
    );
    for args in [
        vec![
            "step",
            "grid.json",
            "bad.json",
            "--step",
            "9",
            "--note",
            "1",
        ],
        vec![
            "step",
            "grid.json",
            "bad.json",
            "--step",
            "1",
            "--note",
            "128",
        ],
        vec!["sequence", "step.json", "bad.json", "--bars", "3"],
        vec!["sequence", "step.json", "bad.json", "--swing", "101"],
    ] {
        assert!(!run(&args).status.success());
    }
    assert!(!root.join("bad.json").exists());
}

#[test]
fn mixer_remaps_parts_and_arrangement_without_losing_other_layers() {
    use fm1_h1::project::{convert, RenderInput};
    let dir = tempfile::tempdir().unwrap();
    let source = dir.path().join("song.json");
    let image = Image {
        bytes: fixture(),
        manifest: json!({}),
        checked: false,
    };
    let mut doc = convert(&image).unwrap();
    // Layer 2 did not exist when section 1 was saved. It plays everywhere
    // until the first manual toggle makes its membership explicit.
    doc["music"]["arrangement"]["known_layers"] = json!([1]);
    doc["music"]["arrangement"]["parts"] = json!([[1], []]);
    doc["music"]["steps"] =
        json!([{"step":0,"slot":0,"layer":1,"part":1,"note":60,"velocity":127}]);
    fs::write(&source, serde_json::to_vec(&doc).unwrap()).unwrap();
    let apply = |v: Value| RenderInput::revise(&source, serde_json::from_value(v).unwrap());
    let revised = apply(json!([
        {"op":"toggle","section":1,"layer":2},
        {"op":"duplicate","section":2},
        {"op":"move","section":3,"to":1},
        {"op":"mix","layer":1,"part":90,"volume":74,"adsr":[10,20,30,40],"lfo":[3,60,55,2]}
    ]))
    .unwrap();
    assert_eq!(
        revised["music"]["arrangement"]["parts"],
        json!([[2], [1], [2]])
    );
    let input = RenderInput::build(&revised).unwrap();
    let song = input.song().unwrap();
    assert_eq!(song.frames(), 66150);
    assert_eq!(song.song()[524], 90);
    assert_eq!(
        song.events().map(|e| e[4]).collect::<Vec<_>>(),
        [90, 90, 1, 1]
    );
    assert_eq!(
        song.layers().next().unwrap()[6..15],
        [10, 20, 30, 40, 3, 60, 55, 2, 26]
    );
    let solo = apply(json!([{"op":"mix","layer":2,"solo":true}])).unwrap();
    assert_eq!(
        RenderInput::build(&solo).unwrap().song().unwrap().masks(),
        [2, 2]
    );
    let muted =
        apply(json!([{"op":"song","enabled":false},{"op":"mix","layer":1,"mute":true}])).unwrap();
    assert_eq!(
        music::midi(&RenderInput::build(&muted).unwrap().song().unwrap(), true)
            .unwrap()
            .1,
        1
    );
    for bad in [
        json!({"op":"mix","layer":1,"part":9}),
        json!({"op":"mix","layer":0}),
        json!({"op":"mix","layer":1,"lfo":[6,0,0,0]}),
        json!({"op":"move","section":1,"to":3}),
    ] {
        assert!(apply(json!([bad])).is_err());
    }
    assert_eq!(RenderInput::read(&source).unwrap(), doc);
}

#[test]
fn loop_editor_preserves_native_data_and_matches_midi_and_pcm() {
    use fm1_h1::project::{convert, RenderInput};
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("song.json");
    let image = Image {
        bytes: fixture(),
        manifest: json!({}),
        checked: false,
    };
    let doc = convert(&image).unwrap();
    let save = |v: &Value| fs::write(&path, serde_json::to_vec(v).unwrap()).unwrap();
    let apply = |change: Value| {
        RenderInput::revise(&path, serde_json::from_value(json!([change])).unwrap())
    };
    save(&doc);
    let added =
        apply(json!({"op":"note","layer":1,"tick":48,"duration":30,"note":60,"velocity":78}))
            .unwrap();
    assert_eq!(doc["h1"], added["h1"]);
    save(&added);
    let input = RenderInput::open(&path).unwrap();
    assert_eq!(
        input.song().unwrap().song(),
        Song::parse(&image.bytes).unwrap().song()
    );
    let notes = input.editor_info().unwrap()["loop_notes"].clone();
    assert_eq!(notes[2]["duration"], 30);
    assert!(
        apply(json!({"op":"note","layer":1,"tick":47,"duration":10,"note":60,"velocity":78}))
            .is_err()
    );
    let changed=apply(json!({"op":"note","layer":1,"event":notes[2]["event"],"tick":53,"duration":19,"note":65,"velocity":80})).unwrap();
    save(&changed);
    let input = RenderInput::open(&path).unwrap();
    let midi = music::midi(&input.song().unwrap(), true).unwrap().0;
    let smf = Smf::parse(&midi).unwrap();
    let mut tick = 0;
    let mut times = vec![];
    for e in &smf.tracks[1] {
        tick += e.delta.as_int();
        if let TrackEventKind::Midi { message, .. } = e.kind {
            match message {
                MidiMessage::NoteOn { key, vel } if key.as_int() == 65 => {
                    times.push((tick, vel.as_int()))
                }
                MidiMessage::NoteOff { key, .. } if key.as_int() == 65 => times.push((tick, 0)),
                _ => {}
            }
        }
    }
    assert_eq!(times, [(53, 80), (72, 0)]);
    let wav = dir.path().join("song.wav");
    assert!(Command::new(env!("CARGO_BIN_EXE_fm1-h1"))
        .arg("export")
        .arg(&path)
        .arg(&wav)
        .status()
        .unwrap()
        .success());
    assert!(hound::WavReader::open(wav)
        .unwrap()
        .samples::<i32>()
        .any(|s| s.unwrap() != 0));
    let removed = apply(json!({"op":"delete_note","layer":1,"event":notes[2]["event"]})).unwrap();
    assert_eq!(
        music::midi(&RenderInput::build(&removed).unwrap().song().unwrap(), true)
            .unwrap()
            .0,
        music::midi(&Song::parse(&image.bytes).unwrap(), true)
            .unwrap()
            .0
    );
    let mut ambiguous = added;
    ambiguous["music"]["events"][2]["tick"] = json!(49);
    let events = ambiguous["music"]["events"].as_array_mut().unwrap();
    events.sort_by_key(|e| e["tick"].as_u64());
    save(&ambiguous);
    assert!(apply(json!({"op":"delete_note","layer":1,"event":1})).is_err());
}

#[test]
fn odd_meter_step_timing_and_whole_bar_limit() {
    use fm1_h1::project::{convert, RenderInput};
    let mut b = fixture();
    let base = 0xc8100;
    let sg = base + 44;
    b[sg + 4] = 1;
    b[sg + 6] = 4; // 7/8
    let crc = hash(&b[base..base + 2396]);
    b[0xc800c..0xc8010].copy_from_slice(&crc.to_le_bytes());
    let image = Image {
        bytes: b,
        manifest: json!({}),
        checked: false,
    };
    let mut doc = convert(&image).unwrap();
    doc["music"]["swing"] = json!(100);
    let input = RenderInput::build(&doc).unwrap();
    let song = input.song().unwrap();
    assert_eq!(song.step_count(), 7);
    // Each pass has 336 + 16.32 ticks; round only the cumulative MIDI time.
    let bytes = music::midi(&song, true).unwrap().0;
    let smf = Smf::parse(&bytes).unwrap();
    assert_eq!(smf.tracks[0].last().unwrap().delta.as_int(), 705);
    doc["music"]["bars"] = json!(128);
    doc["music"]["step_grid"] = json!(2);
    let input = RenderInput::build(&doc).unwrap();
    let song = input.song().unwrap();
    assert_eq!(song.step_count(), 56); // 2 whole bars, no swing at 1/32
    let info = input.editor_info().unwrap();
    assert_eq!(info["compases_efectivos"], 2);
    assert_eq!(info["step_options"]["bars"]["1"], 28);
    assert_eq!(info["step_options"]["grid"]["8"], 56);
    assert_eq!(song.frames(), 44100 * 7);
}

#[test]
fn history_never_borrows_current_sound_or_skips_unknown_winner() {
    let mut b = fixture();
    record(&mut b, 0xc8b00, 2);
    record(&mut b, 0xcd000, 3);
    b[0xcd100] ^= 1;
    b[0xd2100] = 0;
    b[0xd7000..0xd7004].copy_from_slice(b"H1LX");
    b[0xd7008..0xd700c].fill(0);
    let inventory = Inventory::scan(&b).unwrap().describe();
    assert_eq!(inventory["registros"][0]["completa"], false);
    assert_eq!(inventory["registros"][1]["completa"], true);
    assert_eq!(inventory["incidencias"][0]["estado"], "dañado");
    assert_eq!(inventory["incidencias"][1]["estado"], "incompleto");
    assert_eq!(inventory["incidencias"][2]["estado"], "abandonado");
    let dir = tempfile::tempdir().unwrap();
    let source = dir.path().join("flash.bin");
    fs::write(&source, &b).unwrap();
    let output = dir.path().join("old.zip");
    let result = Command::new(env!("CARGO_BIN_EXE_fm1-h1"))
        .arg("songs")
        .arg("extract")
        .arg(&source)
        .arg("c8000")
        .arg(&output)
        .output()
        .unwrap();
    assert!(result.status.success());
    let mut zip = zip::ZipArchive::new(fs::File::open(output).unwrap()).unwrap();
    assert!(zip.by_name("state.h1h1").is_err());
    assert!(zip.by_name("cancion.wav").is_err());
    let mut body = Vec::new();
    zip.by_name("registro.bin")
        .unwrap()
        .read_to_end(&mut body)
        .unwrap();
    assert_eq!(body, &b[0xc8100..0xc8100 + 2396]);
    assert_eq!(fs::read(source).unwrap(), b);
    b[0xc8c04] = 42;
    let crc = hash(&b[0xc8c00..0xc8c00 + 2396]);
    b[0xc8b0c..0xc8b10].copy_from_slice(&crc.to_le_bytes());
    assert!(Song::parse(&b).is_err());
    let inventory = Inventory::scan(&b).unwrap().describe();
    assert_eq!(inventory["registros"][1]["vigente"], true);
    assert_eq!(inventory["registros"][1]["completa"], false);
}

#[test]
fn library_rebuilds_and_keeps_multiple_versions() {
    let dir = tempfile::tempdir().unwrap();
    let run = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_fm1-h1"))
            .arg("library")
            .args(args)
            .current_dir(dir.path())
            .output()
            .unwrap()
    };
    let source = dir.path().join("a.bin");
    fs::write(&source, fixture()).unwrap();
    assert!(!run(&["add", "lib", "..", "a.bin"]).status.success());
    for _ in 0..2 {
        assert!(run(&["add", "lib", "Tema", "a.bin"]).status.success());
    }
    fs::write(&source, vec![255u8; SIZE]).unwrap();
    assert!(run(&["add", "lib", "Tema", "a.bin"]).status.success());
    fs::remove_file(source).unwrap();
    let result = run(&["list", "lib"]);
    assert!(result.status.success());
    let list: Vec<serde_json::Value> = serde_json::from_slice(&result.stdout).unwrap();
    assert_eq!(list.len(), 2);
    assert_eq!(
        list.iter()
            .filter(|v| v["contenido"]["capas"][0]["instrumento"] == "COZY 1"
                && v["contenido"]["duracion_segundos"] == 1.0
                && v["contenido"].get("registros").is_none())
            .count(),
        1
    );
    fs::write(
        dir.path().join(list[0]["archivo"].as_str().unwrap()),
        b"broken",
    )
    .unwrap();
    let result = run(&["list", "lib"]);
    assert!(!result.status.success());
    let list: Vec<serde_json::Value> = serde_json::from_slice(&result.stdout).unwrap();
    assert!(list[0]["error"].is_string() && list[1]["contenido"].is_object());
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
