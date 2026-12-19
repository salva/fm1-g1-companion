//! Offline mobile ABI. See include/fm1.h and docs/ABI.md.
use crate::{
    archive::Image,
    music,
    project::{self, RenderInput},
};
use serde_json::json;
use std::{
    panic::catch_unwind,
    path::PathBuf,
    sync::{
        atomic::{AtomicBool, AtomicI64, Ordering},
        Mutex,
    },
    thread::{self, JoinHandle},
};

const INVALID: i32 = -1;
const BUSY: i32 = -2;
const UNKNOWN: i32 = -3;
const INPUT: i32 = -4;
const PROJECT: i32 = -5;
const EXPORT: i32 = -6;
const SMALL: i32 = -7;
const INTERNAL: i32 = -8;
const DONE: i32 = 1;
const CANCELLED: i32 = 2;
const CANCELLING: i32 = 3;
type Output = Result<[Vec<u8>; 3], i32>;
struct Job {
    id: i64,
    worker: Option<JoinHandle<Output>>,
    result: Option<Output>,
}
static JOB: Mutex<Option<Job>> = Mutex::new(None);
static NEXT: AtomicI64 = AtomicI64::new(1);
// Only reset after joining the previous worker, under JOB.
static STOP: AtomicBool = AtomicBool::new(false);

fn checkpoint() -> Result<(), i32> {
    if STOP.load(Ordering::Acquire) {
        Err(CANCELLED)
    } else {
        Ok(())
    }
}

fn import(path: PathBuf) -> Output {
    checkpoint()?;
    let (doc, origin) = match path.extension().and_then(|s| s.to_str()) {
        Some("json") => (RenderInput::read(&path).map_err(|_| INPUT)?, "project"),
        Some("bin" | "zip") => {
            let image = Image::open(&path).map_err(|_| INPUT)?;
            checkpoint()?;
            (
                project::convert(&image).map_err(|_| PROJECT)?,
                if image.checked {
                    "image_checked"
                } else {
                    "image_unchecked"
                },
            )
        }
        _ => return Err(INPUT),
    };
    checkpoint()?;
    let render = RenderInput::build(&doc).map_err(|_| PROJECT)?;
    let song = render.song().map_err(|_| PROJECT)?;
    checkpoint()?;
    let (midi, attacks) = music::midi(&song, true).map_err(|_| EXPORT)?;
    let tracks = u16::from_be_bytes([midi[10], midi[11]]);
    let info =
        json!({"v":1,"origin":origin,"song":song.musical_info(),"attacks":attacks,"tracks":tracks});
    checkpoint()?;
    Ok([
        info.to_string().into_bytes(),
        serde_json::to_vec_pretty(&doc).map_err(|_| EXPORT)?,
        midi,
    ])
}

#[no_mangle]
pub extern "C" fn fm1_abi_version() -> u32 {
    1
}

/// # Safety
/// `path` must point to `len` readable bytes during this call.
#[no_mangle]
pub unsafe extern "C" fn fm1_v1_open(path: *const u8, len: usize) -> i64 {
    catch_unwind(|| {
        if path.is_null() || !(1..=4096).contains(&len) {
            return INVALID as i64;
        }
        let Ok(name) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(path, len) }) else {
            return INVALID as i64;
        };
        let path = PathBuf::from(name);
        if name.contains('\0') || !path.is_absolute() {
            return INVALID as i64;
        }
        let mut slot = JOB.lock().unwrap();
        if slot.is_some() {
            return BUSY as i64;
        }
        STOP.store(false, Ordering::Release);
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        let Ok(worker) = thread::Builder::new()
            .name("fm1-import".into())
            .spawn(move || import(path))
        else {
            return INTERNAL as i64;
        };
        *slot = Some(Job {
            id,
            worker: Some(worker),
            result: None,
        });
        id
    })
    .unwrap_or(INTERNAL as i64)
}

fn status(id: i64, cancel: bool) -> i32 {
    catch_unwind(|| {
        let mut slot = JOB.lock().unwrap();
        let Some(job) = slot.as_mut().filter(|j| j.id == id) else {
            return UNKNOWN;
        };
        if let Some(worker) = &job.worker {
            if cancel {
                STOP.store(true, Ordering::Release)
            }
            if !worker.is_finished() {
                return if checkpoint().is_err() { CANCELLING } else { 0 };
            }
            let output = job.worker.take().unwrap().join().unwrap_or(Err(INTERNAL));
            job.result = Some(checkpoint().and(output));
        }
        match job.result.as_ref().unwrap() {
            Ok(_) => DONE,
            Err(e) => *e,
        }
    })
    .unwrap_or(INTERNAL)
}

#[no_mangle]
pub extern "C" fn fm1_v1_poll(id: i64) -> i32 {
    status(id, false)
}
#[no_mangle]
pub extern "C" fn fm1_v1_cancel(id: i64) -> i32 {
    status(id, true)
}

/// # Safety
/// Non-null `out` must point to `capacity` writable bytes during this call.
#[no_mangle]
pub unsafe extern "C" fn fm1_v1_read(id: i64, kind: u32, out: *mut u8, capacity: usize) -> i64 {
    catch_unwind(|| {
        let slot = JOB.lock().unwrap();
        let Some(job) = slot.as_ref().filter(|j| j.id == id) else {
            return UNKNOWN as i64;
        };
        let Some(Ok(outputs)) = &job.result else {
            return BUSY as i64;
        };
        if !(1..=3).contains(&kind) {
            return INVALID as i64;
        }
        let bytes = &outputs[kind as usize - 1];
        if !out.is_null() {
            if capacity < bytes.len() {
                return SMALL as i64;
            }
            unsafe { std::ptr::copy_nonoverlapping(bytes.as_ptr(), out, bytes.len()) };
        } else if capacity != 0 {
            return INVALID as i64;
        }
        bytes.len() as i64
    })
    .unwrap_or(INTERNAL as i64)
}

#[no_mangle]
pub extern "C" fn fm1_v1_close(id: i64) -> i32 {
    catch_unwind(|| {
        let mut slot = JOB.lock().unwrap();
        if slot.as_ref().map(|j| j.id) != Some(id) {
            return UNKNOWN;
        }
        STOP.store(true, Ordering::Release);
        if let Some(worker) = slot.take().unwrap().worker {
            if worker.join().is_err() {
                return INTERNAL;
            }
        }
        0
    })
    .unwrap_or(INTERNAL)
}
