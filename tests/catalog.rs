use g1_core::flash::SIZE;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{fs, path::Path, process::Command};

fn cmd(dir: &Path, args: &[&str]) -> Command {
    let mut c = Command::new(env!("CARGO_BIN_EXE_g1-core"));
    c.current_dir(dir).arg("library").args(args);
    c
}

fn ok(dir: &Path, args: &[&str]) -> Value {
    let result = cmd(dir, args).output().unwrap();
    assert!(
        result.status.success(),
        "{args:?}: {}",
        String::from_utf8_lossy(&result.stderr)
    );
    serde_json::from_slice(&result.stdout).unwrap()
}

fn fails(dir: &Path, args: &[&str]) {
    assert!(
        !cmd(dir, args).output().unwrap().status.success(),
        "{args:?}"
    );
}

fn backup(p: &Path, name: &str, bytes: &[u8], saved: u64) {
    let image = g1_core::archive::Image {
        bytes: bytes.to_vec(),
        checked: true,
        manifest: json!({"schema":1,"model":"FM-1","source":"G1 USB-MIDI","firmware":"G1",
            "identity":"FM-1_471000200","version":"0.2.0","flash_read":true,
            "map":3,"protocol":1,"page_size":256,"session":1,"size":SIZE,"saved_unix":saved,
            "sha256":format!("{:x}",Sha256::digest(bytes)),"crc32":crc32fast::hash(bytes)}),
    };
    image
        .import(&mut fs::File::create_new(p.join(name)).unwrap())
        .unwrap();
}

#[test]
fn occasions_and_comparison_survive_rebuild_and_corruption() {
    let tmp = tempfile::tempdir().unwrap();
    let p = tmp.path();
    let bytes = vec![255; SIZE];
    let hash = format!("{:x}", Sha256::digest(&bytes));
    fs::write(p.join("a.bin"), &bytes).unwrap();
    fails(p, &["preview", "a.bin"]);
    fails(p, &["take", ".", "Uno", "a.bin"]);
    backup(p, "a.zip", &bytes, 1);
    backup(p, "b.zip", &bytes, 2);
    let a = ok(p, &["take", ".", "Uno", "a.zip"]);
    assert_eq!(a["origen"], "G1 USB-MIDI");
    assert!(a["contenido"]["no_disponible"].is_string());
    let b = ok(p, &["take", ".", "Uno", "b.zip"]);
    assert_eq!(b["captura"], 2);
    assert_ne!(a["id"], b["id"]);
    assert_eq!(b["repetida"], true);
    let left = a["archivo"].as_str().unwrap();
    let right = b["archivo"].as_str().unwrap();
    let id = a["id"].as_str().unwrap();
    ok(p, &["copy", ".", id, "second.zip"]);
    assert_eq!(
        fs::read(p.join(left)).unwrap(),
        fs::read(p.join("second.zip")).unwrap()
    );
    fails(p, &["copy", ".", id, "second.zip"]);
    assert_ne!(
        fs::read(p.join(left)).unwrap(),
        fs::read(p.join(right)).unwrap()
    );
    let mut changed = bytes;
    changed[0] = 1;
    backup(p, "third.zip", &changed, 3);
    let result = ok(p, &["compare", left, right, "--second", "third.zip"]);
    assert_eq!(result["identicas"], true);
    assert_eq!(result["segundo_soporte"], false);
    assert_eq!(ok(p, &["compare", left, "third.zip"])["bytes_distintos"], 1);
    fs::write(p.join(".fm1/index.json"), b"broken").unwrap();
    fs::rename(p.join(left), p.join("moved.zip")).unwrap();
    let rows = ok(p, &["catalog", "."]);
    assert_eq!(rows.as_array().unwrap().len(), 2);
    assert!(rows
        .as_array()
        .unwrap()
        .iter()
        .any(|r| r["error"].is_string() && r["id"] == a["id"]));
    assert!(rows
        .as_array()
        .unwrap()
        .iter()
        .any(|r| r["captura"] == b["captura"]));
    fails(p, &["locate", ".", id, right]);
    assert_eq!(ok(p, &["locate", ".", id, "moved.zip"])["id"], id);
    fs::write(p.join(right), b"broken").unwrap();
    fails(p, &["check", ".", b["id"].as_str().unwrap()]);
    assert_eq!(ok(p, &["check", ".", id])["sha256"], hash);
}

#[test]
fn migration_resumes_reserved_id_and_requires_move_confirmation() {
    let tmp = tempfile::tempdir().unwrap();
    let p = tmp.path();
    backup(p, "a.zip", &vec![0; SIZE], 1);
    for collection in ["One", "Two"] {
        assert!(cmd(p, &["add", "lib", collection, "a.zip"])
            .output()
            .unwrap()
            .status
            .success());
    }
    let first = ok(p, &["migrate", "lib"]);
    let rows = first.as_array().unwrap();
    assert_eq!(rows.len(), 2);
    assert_ne!(rows[0]["id"], rows[1]["id"]);
    // Simulate interruption after reserving the ID but before directory publication.
    let id = rows[0]["id"].as_str().unwrap();
    fs::rename(p.join("lib/.fm1/takes").join(id), p.join("interrupted")).unwrap();
    for _ in 0..2 {
        let migrated = ok(p, &["migrate", "lib"]);
        assert!(migrated.as_array().unwrap().iter().any(|r| r["id"] == id));
        assert_eq!(ok(p, &["catalog", "lib"]).as_array().unwrap().len(), 2);
    }
    fs::rename(p.join("lib"), p.join("new")).unwrap();
    fails(p, &["migrate", "new"]);
    let confirmed = ok(p, &["migrate", "new", "--confirm-move"]);
    assert!(confirmed
        .as_array()
        .unwrap()
        .iter()
        .all(|r| r["existente"] == true));
}

#[test]
fn cancellation_stale_preview_and_concurrent_windows() {
    let tmp = tempfile::tempdir().unwrap();
    let p = tmp.path();
    backup(p, "a.zip", &vec![0; SIZE], 1);
    let preview = ok(p, &["preview", "a.zip"]);
    fs::remove_file(p.join("a.zip")).unwrap();
    backup(p, "a.zip", &vec![1; SIZE], 2);
    fails(
        p,
        &[
            "take",
            ".",
            "A",
            "a.zip",
            "--expected",
            preview["expected"].as_str().unwrap(),
        ],
    );
    fs::write(p.join("cancel"), []).unwrap();
    let args = [
        "take",
        ".",
        "A",
        "a.zip",
        "--request",
        "unique",
        "--cancel",
        "cancel",
    ];
    fails(p, &args);
    assert_eq!(ok(p, &["catalog", "."]), json!([]));
    fs::remove_file(p.join("cancel")).unwrap();
    let other = cmd(p, &args)
        .stdout(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    let a = ok(p, &args);
    let b = other.wait_with_output().unwrap();
    assert!(b.status.success());
    assert_eq!(
        a["id"],
        serde_json::from_slice::<Value>(&b.stdout).unwrap()["id"]
    );
    assert_eq!(ok(p, &["catalog", "."]).as_array().unwrap().len(), 1);
    let id = a["id"].as_str().unwrap();
    ok(
        p,
        &[
            "label",
            ".",
            id,
            "--version",
            "0",
            "--add",
            "B",
            "--name",
            "Tema",
        ],
    );
    fails(p, &["label", ".", id, "--version", "0", "--remove", "A"]);
    ok(p, &["label", ".", id, "--version", "1", "--remove", "A"]);
    let r = ok(p, &["check", ".", id]);
    assert_eq!(r["colecciones"], json!(["B"]));
    assert_eq!(r["nombre"], "Tema");
}

#[cfg(target_os = "linux")]
#[test]
fn read_only_and_write_limit_do_not_publish_incomplete_takes() {
    use std::os::unix::fs::PermissionsExt;
    let tmp = tempfile::tempdir().unwrap();
    let p = tmp.path();
    backup(p, "a.zip", &vec![1; SIZE], 1);
    let args = ["take", ".", "A", "a.zip"];
    let a = ok(p, &args);
    let store = p.join(".fm1");
    fs::set_permissions(&store, fs::Permissions::from_mode(0o500)).unwrap();
    // Root can bypass permission bits when running the suite in a container.
    if tempfile::tempdir_in(&store).is_err() {
        fails(p, &args);
        assert_eq!(ok(p, &["catalog", "."])[0]["id"], a["id"]);
    }
    fs::set_permissions(&store, fs::Permissions::from_mode(0o700)).unwrap();
    // Force a short write without filling the machine's filesystem.
    let limited = Command::new("bash")
        .current_dir(p)
        .args(["-c", "trap '' XFSZ; ulimit -f 1; exec \"$@\"", "limited"])
        .arg(env!("CARGO_BIN_EXE_g1-core"))
        .arg("library")
        .args(args)
        .output()
        .unwrap();
    assert!(!limited.status.success());
    let rows = ok(p, &["catalog", "."]);
    assert_eq!(rows.as_array().unwrap().len(), 1);
    assert_eq!(rows[0]["id"], a["id"]);
}
