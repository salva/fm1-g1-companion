//! Offline backup boundary: only verified G1 ZIPs, no restore simulations.
use g1_core::{archive::Image, flash::SIZE};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{fs, io::Write, path::Path, process::Command};
use zip::{write::SimpleFileOptions, ZipWriter};

fn backup(path: &Path, manifest: &Value, bytes: &[u8], corrupt_manifest: bool) {
    let mut zip = ZipWriter::new(fs::File::create(path).unwrap());
    let meta = serde_json::to_vec(manifest).unwrap();
    let mut sum = format!("{:x}", Sha256::digest(&meta)).into_bytes();
    if corrupt_manifest {
        sum[0] ^= 1;
    }
    for (name, data) in [
        ("flash.bin", bytes),
        ("manifest.json", &meta),
        ("manifest.sha256", &sum),
    ] {
        zip.start_file(name, SimpleFileOptions::default()).unwrap();
        zip.write_all(data).unwrap();
    }
    zip.finish().unwrap();
}

#[test]
fn verified_images_are_independent_of_the_music_decoder() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("take.zip");
    let bytes = vec![255; SIZE];
    let mut m = json!({"schema":1,"source":"G1 USB-MIDI","model":"FM-1","firmware":"G1",
            "identity":"FM-1_471000200","version":"0.2.0","flash_read":true,
        "protocol":1,"page_size":256,"session":1,"size":SIZE,"crc32":crc32fast::hash(&bytes),
        "sha256":format!("{:x}",Sha256::digest(&bytes))});
    for map in 2..=4 {
        m["map"] = json!(map);
        backup(&path, &m, &bytes, false);
        let image = Image::open(&path).unwrap();
        assert_eq!(image.manifest, m);
        assert!(image.work().is_err());
    }
    backup(&path, &m, &bytes, true);
    assert!(Image::open(&path).is_err());
    for (key, value) in [
        ("map", json!(1)),
        ("map", json!(5)),
        ("source", json!("M-Flasher")),
        ("firmware", json!("other")),
        ("identity", json!("FM-1_471000300")),
        ("flash_read", json!(false)),
        ("crc32", json!(0)),
        ("sha256", json!("wrong")),
        ("session", Value::Null),
        ("page_size", json!(512)),
        ("protocol", json!(2)),
    ] {
        let mut bad = m.clone();
        bad[key] = value;
        backup(&path, &bad, &bytes, false);
        assert!(Image::open(&path).is_err(), "{bad}");
    }
    fs::write(path.with_extension("bin"), &bytes).unwrap();
    fs::write(path.with_extension("json"), m.to_string()).unwrap();
    assert!(Image::open(&path.with_extension("bin")).is_err());
}

#[test]
fn cli_has_no_restore_simulations() {
    for command in ["simulate", "simulate-song"] {
        let result = Command::new(env!("CARGO_BIN_EXE_g1-core"))
            .args([command, "--help"])
            .output()
            .unwrap();
        assert!(!result.status.success());
    }
}
