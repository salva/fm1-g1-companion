use crc32fast::hash;
use g1_core::{
    archive::Image,
    flash::{Song, SIZE},
    music,
};
use midly::{MidiMessage, Smf, TrackEventKind};
use serde_json::{json, Value};
use std::{fs, io::Read, process::Command};

fn fixture() -> Vec<u8> {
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
    let mut work = b"G1W1".to_vec();
    work.extend(3344u32.to_le_bytes());
    work.extend((body.len() as u32).to_le_bytes());
    work.extend(b"H1H1\x09");
    work.resize(12 + 3344, 0);
    work[24] = 120;
    work.extend(body);
    work
}

// Synthetic GFP1: one physical sector, compressed chunks and two independent
// roots. Project 32 plays faster, so a fallback to work is observable.
fn image(work: &[u8]) -> Image {
    use sha2::{Digest, Sha256};
    let mut bytes = vec![255; SIZE];
    bytes[..512].fill(42);
    let mut pages = bytes[0xa3000..0xa3f00].chunks_exact_mut(256);
    let mut publish = |mut page: [u8; 256]| {
        page[20..24].fill(0);
        let mut crc = crc32fast::Hasher::new_with_initial(0x31504647);
        crc.update(&page);
        page[20..24].copy_from_slice(&crc.finalize().to_le_bytes());
        pages.next().unwrap().copy_from_slice(&page);
    };
    let mut header = [255; 256];
    header[..8].copy_from_slice(b"G1FSGFP1");
    header[8..16].copy_from_slice(&1u64.to_le_bytes());
    header[16..20].fill(0);
    header[24..28].copy_from_slice(&0xa3u32.to_le_bytes());
    publish(header);
    let mut id = 1u64;
    let mut record = |kind: u8, key: u16, len: usize| {
        let mut page = [255; 256];
        page[..4].copy_from_slice(b"G1PG");
        page[4] = kind;
        page[5] = 1;
        page[6..8].copy_from_slice(&(len as u16).to_le_bytes());
        id += 1;
        page[8..16].copy_from_slice(&id.to_le_bytes());
        page[16..18].fill(0);
        page[18..20].copy_from_slice(&key.to_le_bytes());
        page
    };
    let mut project = work.to_vec();
    project[24] = 150;
    for (key, data) in [(0, work), (32, project.as_slice())] {
        let mut descriptors = Vec::new();
        for chunk in data.chunks(1640) {
            let mut coded = Vec::new();
            let mut rest = chunk;
            while let Some(&v) = rest.first() {
                let n = rest.iter().take(128).take_while(|&&b| b == v).count();
                coded.extend([0x80 | (n - 1) as u8, v]);
                rest = &rest[n..];
            }
            assert!(coded.len() <= 232);
            let mut page = record(1, 65535, coded.len());
            page[24..24 + coded.len()].copy_from_slice(&coded);
            descriptors.extend_from_slice(&page[8..16]);
            descriptors.extend((chunk.len() as u16).to_le_bytes());
            descriptors.push(1);
            publish(page);
        }
        let mut root = record(2, key, 64 + descriptors.len());
        root[24..28].copy_from_slice(&(data.len() as u32).to_le_bytes());
        root[28..32].copy_from_slice(&hash(data).to_le_bytes());
        root[32] = (descriptors.len() / 11) as u8;
        root[88..88 + descriptors.len()].copy_from_slice(&descriptors);
        publish(root);
    }
    Image {
        manifest: json!({"schema":1,"source":"G1 USB-MIDI","model":"FM-1","firmware":"G1",
            "identity":"FM-1_471000200","version":"0.2.0","flash_read":true,
        "map":2,"protocol":1,"page_size":256,"session":5,"size":SIZE,
        "crc32":hash(&bytes),"sha256":format!("{:x}",Sha256::digest(&bytes))}),
        bytes,
        checked: true,
    }
}

fn backup(root: &std::path::Path) {
    image(&fixture())
        .import(&mut fs::File::create_new(root.join("a.zip")).unwrap())
        .unwrap();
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
fn standalone_project_replays_original_and_applies_layer_changes() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let run = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_g1-core"))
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
    backup(root);
    ok(&["project", "a.zip", "track.json"]);
    ok(&["export", "a.zip", "before.wav"]);
    ok(&["export", "a.zip", "before.mid"]);
    fs::remove_file(root.join("a.zip")).unwrap();
    let read = |path: &str| fs::read(root.join(path)).unwrap();
    let original = read("track.json");
    let mut doc: Value = serde_json::from_slice(&original).unwrap();
    assert_eq!(doc["music"]["arrangement"]["parts"], json!([[1], [2]]));
    assert_eq!(doc["music"]["events"][2]["note"], 67);
    assert_eq!(doc["g1"]["profile"], "G1W1");
    assert_eq!(doc["g1"]["state"].as_array().unwrap().len(), 3344);
    assert_eq!(doc["g1"]["record"].as_array().unwrap().len(), 2396);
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
    use g1_core::project::{convert, RenderInput};
    let mut b = fixture();
    let base = 12 + 3344;
    let sg = base + 44;
    b[sg + 4] = 1; // STEP in H1SG, LOOP in H1State
    b[sg + 12] = 61;
    b[sg + 524] = 90;
    b[sg + 1548] = 1;
    b[sg + 2060] = 90;
    b[sg + 2076] = 66;
    b[sg + 2092] = 9;
    let image = image(&b);
    let mut doc = convert(&image).unwrap();
    assert_eq!(doc["music"]["layers"][0]["instrument"], "LAVA 9");
    assert_eq!(doc["music"]["layers"][1]["instrument"], "URCHIN 3");
    assert!(doc["music"]["layers"][2]["instrument"].is_null());
    assert_eq!(doc["music"]["steps"][0]["note"], 60);
    assert_eq!(doc["music"]["mode"], "step");
    let input = RenderInput::build(&doc).unwrap();
    assert_eq!(music::midi(&input.song().unwrap(), true).unwrap().1, 1);
    doc["g1"]["record"] = json!([72, 49, 76, 80, 2]);
    assert!(RenderInput::build(&doc).is_err());
}

#[test]
fn step_chords_swing_song_and_non_destructive_mode_switch() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    backup(root);
    let run = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_g1-core"))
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
    ok(&["project", "a.zip", "loop.json"]);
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
    use g1_core::project::{convert, RenderInput};
    let dir = tempfile::tempdir().unwrap();
    let source = dir.path().join("song.json");
    let image = image(&fixture());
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
    use g1_core::project::{convert, RenderInput};
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("song.json");
    let image = image(&fixture());
    let doc = convert(&image).unwrap();
    let save = |v: &Value| fs::write(&path, serde_json::to_vec(v).unwrap()).unwrap();
    let apply = |change: Value| {
        RenderInput::revise(&path, serde_json::from_value(json!([change])).unwrap())
    };
    save(&doc);
    let added =
        apply(json!({"op":"note","layer":1,"tick":48,"duration":30,"note":60,"velocity":78}))
            .unwrap();
    assert_eq!(doc["g1"], added["g1"]);
    save(&added);
    let input = RenderInput::open(&path).unwrap();
    assert_eq!(
        input.song().unwrap().song(),
        Song::parse(&fixture()).unwrap().song()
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
    assert!(Command::new(env!("CARGO_BIN_EXE_g1-core"))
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
        music::midi(&Song::parse(&fixture()).unwrap(), true)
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
    use g1_core::project::{convert, RenderInput};
    let mut b = fixture();
    let base = 12 + 3344;
    let sg = base + 44;
    b[sg + 4] = 1;
    b[sg + 6] = 4; // 7/8
    let image = image(&b);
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
        Command::new(env!("CARGO_BIN_EXE_g1-core"))
            .args(args)
            .current_dir(root)
            .output()
            .unwrap()
    };
    backup(root);
    let b = image(&fixture()).bytes;
    let list = run(&["songs", "list", "a.zip"]);
    let songs: Value = serde_json::from_slice(&list.stdout).unwrap();
    assert_eq!(songs["proyectos"][0]["clave"], 0);
    assert_eq!(songs["proyectos"][1]["clave"], 32);
    for key in ["1", "33", "0xc8000"] {
        assert!(!run(&["songs", "extract", "a.zip", key, "bad.zip"])
            .status
            .success());
        assert!(!root.join("bad.zip").exists());
    }
    assert!(run(&["songs", "extract", "a.zip", "32", "saved.zip"])
        .status
        .success());
    let mut saved = zip::ZipArchive::new(fs::File::open(root.join("saved.zip")).unwrap()).unwrap();
    let mut recovered = vec![];
    saved
        .by_name("work.g1w1")
        .unwrap()
        .read_to_end(&mut recovered)
        .unwrap();
    assert_eq!(Song::parse(&recovered).unwrap().bpm(), 150);
    assert!(run(&["import", "a.zip", "image.zip"]).status.success());
    assert!(run(&["verify", "image.zip"]).status.success());
    assert_eq!(Image::open(&root.join("image.zip")).unwrap().bytes, b);
    let result = run(&["extract", "image.zip", "song.zip"]);
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    let mut z = zip::ZipArchive::new(fs::File::open(root.join("song.zip")).unwrap()).unwrap();
    let mut names: Vec<_> = z.file_names().collect();
    names.sort_unstable();
    assert_eq!(
        names,
        [
            "SHA256SUMS",
            "cancion.json",
            "cancion.mid",
            "cancion.wav",
            "loop.mid",
            "work.g1w1"
        ]
    );
    let mut wav = vec![];
    z.by_name("cancion.wav")
        .unwrap()
        .read_to_end(&mut wav)
        .unwrap();
    let mut audio = hound::WavReader::new(&wav[..]).unwrap();
    assert_eq!(audio.duration(), 44100);
    assert!(audio.samples::<i32>().any(|s| s.unwrap() != 0));
    assert!(!run(&["import", "a.zip", "image.zip"]).status.success());
    assert_eq!(Image::open(&root.join("image.zip")).unwrap().bytes, b);
}
