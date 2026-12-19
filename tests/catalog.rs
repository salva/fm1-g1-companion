use fm1_h1::flash::SIZE;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{fs, path::Path, process::Command};

fn cmd(dir: &Path, args: &[&str]) -> Command {
    let mut c = Command::new(env!("CARGO_BIN_EXE_fm1-h1"));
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

#[test]
fn occasions_and_comparison_survive_rebuild_and_corruption() {
    let tmp = tempfile::tempdir().unwrap();
    let p = tmp.path();
    let bytes = vec![255; SIZE];
    let hash = format!("{:x}", Sha256::digest(&bytes));
    fs::write(p.join("a.bin"), &bytes).unwrap();
    let a = ok(p, &["take", ".", "Uno", "a.bin"]);
    assert_eq!(a["origen"], "Sin referencia externa");
    assert!(a["captura"].is_null());
    fs::write(p.join("a.json"), b"{}").unwrap();
    fails(p, &["preview", "a.bin"]);
    fs::write(
        p.join("other.json"),
        json!({"model":"FM-1","sha256":hash,"saved":"2026-03-08T10:00:00Z","size":SIZE})
            .to_string(),
    )
    .unwrap();
    let b = ok(
        p,
        &["take", ".", "Uno", "a.bin", "--metadata", "other.json"],
    );
    assert_ne!(a["id"], b["id"]);
    assert_eq!(b["repetida"], true);
    assert_eq!(b["captura"], "2026-03-08T10:00:00Z");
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
    fs::write(p.join("third.bin"), changed).unwrap();
    let result = ok(p, &["compare", left, right, "--second", "third.bin"]);
    assert_eq!(result["identicas"], true);
    assert_eq!(result["segundo_soporte"], false);
    assert_eq!(ok(p, &["compare", left, "third.bin"])["bytes_distintos"], 1);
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
    fs::write(p.join("a.bin"), vec![0; SIZE]).unwrap();
    for collection in ["One", "Two"] {
        assert!(cmd(p, &["add", "lib", collection, "a.bin"])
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
    fs::write(p.join("a.bin"), vec![0; SIZE]).unwrap();
    let preview = ok(p, &["preview", "a.bin"]);
    fs::write(p.join("a.bin"), vec![1; SIZE]).unwrap();
    fails(
        p,
        &[
            "take",
            ".",
            "A",
            "a.bin",
            "--expected",
            preview["expected"].as_str().unwrap(),
        ],
    );
    fs::write(p.join("cancel"), []).unwrap();
    let args = [
        "take",
        ".",
        "A",
        "a.bin",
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
    fs::write(p.join("a.bin"), vec![1; SIZE]).unwrap();
    let args = ["take", ".", "A", "a.bin"];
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
        .arg(env!("CARGO_BIN_EXE_fm1-h1"))
        .arg("library")
        .args(args)
        .output()
        .unwrap();
    assert!(!limited.status.success());
    let rows = ok(p, &["catalog", "."]);
    assert_eq!(rows.as_array().unwrap().len(), 1);
    assert_eq!(rows[0]["id"], a["id"]);
}
