use crc32fast::hash;
use fm1_h1::{
    archive::{simulate, simulate_song, Image},
    flash::SIZE,
    project,
};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

const STATE: usize = 0xfd000;
const BASE: usize = 0xd7000;
const RECORD: usize = BASE + 11 * 256;

fn state(b: &mut [u8], at: usize, seq: u32, tempo: u8, swing: u8) {
    let h = &mut b[at..at + 4096];
    h[..32].fill(0);
    h[..4].copy_from_slice(b"X0X0");
    h[8..12].copy_from_slice(&seq.to_le_bytes());
    h[12..16].copy_from_slice(&3344u32.to_le_bytes());
    let s = &mut h[256..3600];
    s.fill(0);
    s[..5].copy_from_slice(b"H1H1\x09");
    s[12] = tempo;
    s[13] = swing;
    s[456] = 1;
    s[999] = 173; // opaque setting
    let crc = hash(s);
    h[16..20].copy_from_slice(&crc.to_le_bytes());
    let crc = hash(&h[..28]);
    h[28..32].copy_from_slice(&crc.to_le_bytes());
}

fn record(b: &mut [u8], at: usize, seq: u32, note: u8, step: bool) {
    let mut body = b"H1LP\x02\0\x02\0\x60\0\0\0".to_vec();
    body.extend([0, 0, note, 1, 1, 1, 90, 0, 48, 0, note, 0, 1, 1, 0, 0]);
    let mut sg = [0; 2352];
    sg[..4].copy_from_slice(b"H1SG");
    sg[4] = step.into();
    sg[10] = 1;
    sg[2060] = 1;
    body.extend(sg);
    let h = &mut b[at..];
    h[..4].copy_from_slice(b"H1LR");
    h[4..8].copy_from_slice(&seq.to_le_bytes());
    h[8..12].copy_from_slice(&(body.len() as u32).to_le_bytes());
    h[12..16].copy_from_slice(&hash(&body).to_le_bytes());
    h[256..256 + body.len()].copy_from_slice(&body);
}

fn fixture(note: u8, step: bool, tempo: u8, swing: u8) -> Vec<u8> {
    let mut b = vec![255; SIZE];
    b[0xdc000..0xe0000].fill(77);
    state(&mut b, 0xfc000, 30, 75, 0);
    state(&mut b, STATE, 31, tempo, swing);
    record(&mut b, BASE, u32::MAX, 45, false);
    record(&mut b, RECORD, 0, note, step);
    b
}

fn image(bytes: Vec<u8>) -> Image {
    Image {
        manifest: json!({"schema":1,"size":SIZE,"page_size":256,"session":3,
            "sha256":format!("{:x}",Sha256::digest(&bytes)),"crc32":hash(&bytes),
            "source":"G1 USB-MIDI","model":"FM-1","firmware":"G1","version":"0.1.0",
            "identity":"FM-1_471000100","map":1,"protocol":1,"base":"H1@144e131"}),
        checked: true,
        bytes,
    }
}

#[test]
fn offline_roundtrip_preserves_every_other_byte() {
    let original = image(fixture(60, false, 120, 0));
    let mut file = tempfile::NamedTempFile::with_suffix(".zip").unwrap();
    original.import(file.as_file_mut()).unwrap();
    let current = Image::open(file.path()).unwrap();
    let mut doc = project::convert(&current).unwrap();
    for r in [
        simulate(&current, &current).unwrap(),
        simulate_song(&current, &doc).unwrap(),
    ] {
        assert_eq!(r["bytes_distintos"], 0);
        assert_eq!(r["sectores"], json!([]));
    }
    doc["music"]["tempo"] = json!(135);
    doc["music"]["swing"] = json!(15);
    doc["music"]["mode"] = json!("step");
    for e in doc["music"]["events"].as_array_mut().unwrap() {
        e["note"] = json!(63);
    }
    let r = simulate_song(&current, &doc).unwrap();
    let expected = fixture(63, true, 135, 15);
    assert_eq!(r["resultado"], format!("{:x}", Sha256::digest(&expected)));
    assert_eq!(
        r["bytes_distintos"],
        expected
            .iter()
            .zip(&current.bytes)
            .filter(|(a, b)| a != b)
            .count()
    );
    assert_eq!(r["seleccion_antes"], r["seleccion_releida"]);
    assert_eq!(r["seleccion_releida"]["registro"]["offset"], RECORD);
    assert_eq!(r["seleccion_releida"]["estado"]["offset"], STATE);
    assert_eq!(r["despues"]["modo"], "STEP");
    assert_eq!(r["escritura"], false);
    assert_eq!(
        r["cambios"],
        json!({"tempo":true,"swing":true,"H1LP":true,"H1SG":true})
    );
    assert!(
        current.bytes == original.bytes
            && Image::open(file.path()).unwrap().bytes == original.bytes
    );
}

fn rejected(im: &Image, doc: &Value, reason: &str) {
    let error = simulate_song(im, doc).unwrap_err().to_string();
    assert!(
        error.starts_with("No simulable:") && error.contains(reason),
        "{error}"
    );
}

#[test]
fn no_global_fx_or_substitution_by_an_unrelated_record() {
    let current = image(fixture(60, false, 120, 0));
    let doc = project::convert(&current).unwrap();
    let mut fx = doc.clone();
    fx["music"]["instruments"][0]["fx"][0] = json!(15);
    rejected(&current, &fx, "H1H1+37");
    rejected(&image(fixture(61, false, 120, 0)), &doc, "H1LP/H1SG");
    let mut broken = doc.clone();
    broken["h1"]["state"][999] = json!(1);
    rejected(&current, &broken, "dañados");
    let mut wrong = image(current.bytes.clone());
    wrong.manifest["map"] = json!(2);
    rejected(&wrong, &doc, "mapa");
    wrong.manifest["map"] = json!(1);
    wrong.bytes[0xdc000] ^= 1;
    rejected(&wrong, &doc, "SHA-256");
}

#[test]
fn resize_requires_space_and_no_boot_cleanup() {
    let mut b = fixture(60, false, 120, 0);
    let mut doc = project::convert(&image(b.clone())).unwrap();
    let event = doc["music"]["events"][0].clone();
    doc["music"]["events"] = json!(vec![event; 2048]);
    rejected(&image(b.clone()), &doc, "no cabe");
    doc["music"]["events"] = json!([]);
    let r = simulate_song(&image(b.clone()), &doc).unwrap();
    assert_eq!(r["despues"]["notas_bucle"], 0);
    assert_eq!(r["cambios"]["H1SG"], false);
    b[0xdbfff] = 0;
    rejected(&image(b.clone()), &doc, "posteriores");
    b[0xc8000] = 0;
    rejected(&image(b), &doc, "segmentos");
}
