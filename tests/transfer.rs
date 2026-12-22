#![cfg(all(feature = "midir", target_os = "linux"))]
use serde_json::Value;
use std::{
    fs,
    io::Read,
    process::{Command, Stdio},
};

#[test]
fn surviving_process_fences_recovery_and_stale_child_cannot_start() {
    let temp = tempfile::tempdir().unwrap();
    let root = temp.path();
    let cli = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_g1-core"))
            .env("HOME", root)
            .current_dir(root)
            .args(args)
            .output()
            .unwrap()
    };
    assert!(!cli(&["dump", "take.zip", "--prepare", "{}"])
        .status
        .success());
    let info = serde_json::json!({"model":"FM-1","firmware":"G1","version":"0.2.0",
        "identity":"FM-1_471000200","base":"H1@144e131","protocol":1,
        "size":1048576,"page_size":256,"map":4,"flash_read":true});
    let prepare = cli(&["dump", "take.zip", "--prepare", &info.to_string()]);
    assert!(prepare.status.success(), "{:?}", prepare);
    let intent: Value = serde_json::from_slice(&prepare.stdout).unwrap();
    let id = intent["job"].as_str().unwrap();
    let dir = root
        .join(".local/share/fm1-companion/transfers-v1")
        .join(id);
    let state = dir.join("state.json");
    let original = fs::read(&state).unwrap();
    let mut child = Command::new("python3")
        .args([
            "-c",
            r#"
import fcntl, os, sys
fd = os.open(sys.argv[1], os.O_RDONLY)
fcntl.flock(fd, fcntl.LOCK_EX)
print('!', flush=True)
sys.stdin.read()
"#,
        ])
        .arg(dir)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdout.take().unwrap().read_exact(&mut [0]).unwrap();
    let recover =
        || serde_json::from_slice::<Value>(&cli(&["info", "--recover", id]).stdout).unwrap();
    assert_eq!(recover()["stage"], "running");
    assert_eq!(fs::read(&state).unwrap(), original);
    drop(child.stdin.take());
    child.wait().unwrap();
    assert_eq!(recover()["stage"], "invalidated");
    // Occupied destination is a second pre-MIDI barrier even on regression.
    fs::write(root.join("take.zip"), b"foreign").unwrap();
    let stale = cli(&["dump", "take.zip", "--job", id]);
    assert!(!stale.status.success());
    let event: Value = serde_json::from_slice(&stale.stdout).unwrap();
    assert_eq!(event["v"], 1);
    assert_eq!(event["job"], id);
    assert_eq!(event["kind"], "error");
    assert_eq!(recover()["stage"], "invalidated");
    assert_eq!(recover()["zip"]["status"], "uncertain");
}
