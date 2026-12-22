use g1_core::abi::*;
use std::{ptr::null_mut, thread, time::Duration};

fn terminal(id: i64) -> i32 {
    for _ in 0..5000 {
        match fm1_v1_poll(id) {
            0 | 3 => thread::sleep(Duration::from_millis(1)),
            state => return state,
        }
    }
    panic!("worker timeout");
}

#[test]
fn exclusive_cancel_error_and_stale_handle() {
    assert_eq!(fm1_abi_version(), 1);
    assert_eq!(unsafe { fm1_v1_open(std::ptr::null(), 3) }, -1);
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("música.json");
    std::fs::write(&path, "{").unwrap();
    let bytes = path.to_str().unwrap().as_bytes();
    let start = || unsafe { fm1_v1_open(bytes.as_ptr(), bytes.len()) };
    let first = start();
    assert!(first > 0);
    assert_eq!(start(), -2);
    assert!(matches!(fm1_v1_cancel(first), 2 | 3));
    assert_eq!(terminal(first), 2);
    assert_eq!(unsafe { fm1_v1_read(first, 1, null_mut(), 0) }, -2);
    assert_eq!(fm1_v1_close(first), 0);
    let next = start();
    assert!(next > first);
    assert_eq!(fm1_v1_cancel(first), -3);
    assert_eq!(fm1_v1_close(first), -3);
    assert_eq!(terminal(next), -4);
    assert_eq!(fm1_v1_cancel(next), -4);
    assert_eq!(fm1_v1_close(next), 0);
    assert_eq!(fm1_v1_close(start()), 0);
    let raw = dir.path().join("flash.bin");
    std::fs::write(&raw, vec![255; g1_core::flash::SIZE]).unwrap();
    let name = raw.to_str().unwrap().as_bytes();
    let job = unsafe { fm1_v1_open(name.as_ptr(), name.len()) };
    assert_eq!(terminal(job), -4);
    assert_eq!(fm1_v1_close(job), 0);
}
