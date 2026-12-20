//! Offline mobile ABI. See include/fm1.h and docs/ABI.md.
use crate::{
    archive::Image,
    music,
    project::{self, Change, RenderInput, SequenceEdit, StepEdit},
};
use anyhow::{ensure, Context};
use serde::Deserialize;
use serde_json::{json, Value};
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
const EDIT: i32 = -9;
const DONE: i32 = 1;
const CANCELLED: i32 = 2;
const CANCELLING: i32 = 3;
#[derive(Debug)]
struct Failure(i32, Vec<u8>);
impl From<i32> for Failure {
    fn from(code: i32) -> Self {
        Self(code, vec![])
    }
}
type Output = Result<[Vec<u8>; 3], Failure>;
struct Job {
    id: i64,
    worker: Option<JoinHandle<Output>>,
    result: Option<Output>,
}
static JOB: Mutex<Option<Job>> = Mutex::new(None);
static NEXT: AtomicI64 = AtomicI64::new(1);
// Only reset after joining the previous worker, under JOB.
static STOP: AtomicBool = AtomicBool::new(false);

fn checkpoint() -> Result<(), Failure> {
    if STOP.load(Ordering::Acquire) {
        Err(CANCELLED.into())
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
        _ => return Err(INPUT.into()),
    };
    prepare(doc, origin)
}

#[derive(Deserialize)]
#[serde(rename_all = "lowercase")]
enum Mode {
    Step,
    Loop,
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "lowercase", deny_unknown_fields)]
enum Action {
    Revise {
        changes: Vec<Change>,
    },
    Sequence {
        bpm: Option<u8>,
        swing: Option<u8>,
        mode: Option<Mode>,
        bars: Option<u8>,
        grid: Option<u8>,
    },
    Step {
        step: u8,
        slot: u8,
        layer: u8,
        note: Option<u8>,
        velocity: u8,
        clear: bool,
    },
    Transpose {
        layer: u8,
        semitones: i16,
    },
}

impl Action {
    fn apply(self, doc: Value) -> anyhow::Result<Value> {
        match self {
            Self::Revise { changes } => RenderInput::revise_doc(doc, changes),
            Self::Sequence {
                bpm,
                swing,
                mode,
                bars,
                grid,
            } => {
                ensure!(
                    mode.is_some() || [bpm, swing, bars, grid].iter().any(Option::is_some),
                    "Indica al menos un ajuste del secuenciador"
                );
                ensure!(
                    bpm.is_none_or(|b| (40..=240).contains(&b)),
                    "Tempo: 40–240 BPM"
                );
                ensure!(swing.is_none_or(|s| s <= 100), "Swing: 0–100");
                RenderInput::sequence_doc(
                    doc,
                    SequenceEdit {
                        step_mode: mode.map(|m| matches!(m, Mode::Step)),
                        tempo: bpm,
                        swing,
                        bars,
                        grid,
                    },
                )
            }
            Self::Step {
                step,
                slot,
                layer,
                note,
                velocity,
                clear,
            } => {
                let note = if clear {
                    None
                } else {
                    Some(note.context("Falta la nota STEP")?)
                };
                RenderInput::step_doc(
                    doc,
                    StepEdit {
                        step,
                        slot,
                        layer: if clear { 0 } else { layer },
                        note,
                        velocity,
                    },
                )
            }
            Self::Transpose { layer, semitones } => {
                ensure!(semitones != 0, "Indica una transposición distinta de cero");
                RenderInput::edit_doc(doc, layer, semitones, None)
            }
        }
    }
}

fn apply(project: Vec<u8>, action: Vec<u8>) -> Output {
    checkpoint()?;
    let doc = serde_json::from_slice(&project).map_err(|_| INPUT)?;
    // Keep diagnostics from untrusted input separate from musical edit errors.
    RenderInput::build(&doc).map_err(|_| PROJECT)?;
    let action: Action = serde_json::from_slice(&action).map_err(|_| {
        Failure(
            EDIT,
            "Cambio inválido: comprueba los campos y sus rangos."
                .as_bytes()
                .to_vec(),
        )
    })?;
    checkpoint()?;
    let edited = action
        .apply(doc)
        .map_err(|e| Failure(EDIT, e.to_string().into_bytes()))?;
    prepare(edited, "project")
}

fn prepare(doc: Value, origin: &str) -> Output {
    checkpoint()?;
    let render = RenderInput::build(&doc).map_err(|_| PROJECT)?;
    let song = render.song().map_err(|_| PROJECT)?;
    checkpoint()?;
    let encoded = music::delivery(&song)
        .and_then(|report| music::midi(&song, true).map(|(bytes, _)| (report, bytes)));
    finish(doc, origin, render, encoded.ok())
}

fn finish(
    doc: Value,
    origin: &str,
    render: RenderInput,
    encoded: Option<(Value, Vec<u8>)>,
) -> Output {
    let (delivery, midi) = if let Some(result) = encoded {
        result
    } else {
        let frames = render.song().map_err(|_| PROJECT)?.frames();
        let pcm = frames * 6;
        (
            json!({"midi":null,"midi_bytes":0,"frames":frames,"pcm_bytes":pcm,
            "wav_supported":pcm + 128 < u32::MAX as u64,"engine":music::ENGINE}),
            vec![],
        )
    };
    let tracks = midi
        .get(10..12)
        .map_or(0, |b| u16::from_be_bytes([b[0], b[1]]));
    let attacks = delivery["midi"]["attacks"].as_u64().unwrap_or(0);
    let editor = render
        .editor_info_with_delivery(delivery)
        .map_err(|_| PROJECT)?;
    checkpoint()?;
    let allowed = project::shareable(&doc);
    // Avoid expanding deeply nested third-party metadata with indentation.
    let bytes = if allowed {
        serde_json::to_vec_pretty(&doc)
    } else {
        serde_json::to_vec(&doc)
    }
    .map_err(|_| EXPORT)?;
    let share = allowed
        && bytes.len() <= project::LIMIT
        && serde_json::from_slice::<Value>(&bytes).is_ok_and(|copy| copy == doc);
    let info = json!({"v":1,"origin":origin,"song":editor,"attacks":attacks,"tracks":tracks,
        "can_share_project":share});
    checkpoint()?;
    Ok([info.to_string().into_bytes(), bytes, midi])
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
        start(move || import(path))
    })
    .unwrap_or(INTERNAL as i64)
}

/// # Safety
/// Both buffers must be readable for their respective lengths during this call.
#[no_mangle]
pub unsafe extern "C" fn fm1_v1_apply(
    project: *const u8,
    len: usize,
    action: *const u8,
    action_len: usize,
) -> i64 {
    catch_unwind(|| {
        if project.is_null()
            || action.is_null()
            || !(1..=project::LIMIT).contains(&len)
            || !(1..=project::LIMIT).contains(&action_len)
        {
            return INVALID as i64;
        }
        let bytes = unsafe { std::slice::from_raw_parts(project, len) }.to_vec();
        let command = unsafe { std::slice::from_raw_parts(action, action_len) }.to_vec();
        start(move || apply(bytes, command))
    })
    .unwrap_or(INTERNAL as i64)
}

fn start(task: impl FnOnce() -> Output + Send + 'static) -> i64 {
    let mut slot = JOB.lock().unwrap();
    if slot.is_some() {
        return BUSY as i64;
    }
    STOP.store(false, Ordering::Release);
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let Ok(worker) = thread::Builder::new().name("fm1-job".into()).spawn(task) else {
        return INTERNAL as i64;
    };
    *slot = Some(Job {
        id,
        worker: Some(worker),
        result: None,
    });
    id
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
            let output = job
                .worker
                .take()
                .unwrap()
                .join()
                .unwrap_or(Err(INTERNAL.into()));
            job.result = Some(checkpoint().and(output));
        }
        match job.result.as_ref().unwrap() {
            Ok(_) => DONE,
            Err(e) => e.0,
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
        let bytes = match &job.result {
            Some(Ok(outputs)) if (1..=3).contains(&kind) => &outputs[kind as usize - 1],
            Some(Ok(_)) => return INVALID as i64,
            Some(Err(Failure(EDIT, message))) if kind == 4 => message,
            _ => return BUSY as i64,
        };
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

#[cfg(test)]
mod tests {
    use super::*;
    use crc32fast::hash;

    #[test]
    fn missing_midi_keeps_audio_and_reimportable_project() {
        let mut bytes = vec![255; crate::flash::SIZE];
        let state = &mut bytes[0xfc000..0xfd000];
        state.fill(0);
        state[..4].copy_from_slice(b"X0X0");
        state[12..16].copy_from_slice(&3344u32.to_le_bytes());
        state[256..261].copy_from_slice(b"H1H1\x09");
        state[268] = 120;
        let crc = hash(&state[256..3600]);
        state[16..20].copy_from_slice(&crc.to_le_bytes());
        let crc = hash(&state[..28]);
        state[28..32].copy_from_slice(&crc.to_le_bytes());
        let ring = &mut bytes[0xc8000..];
        ring[..4].copy_from_slice(b"H1LR");
        ring[8..12].copy_from_slice(&2364u32.to_le_bytes());
        let data = &mut ring[256..256 + 2364];
        data.fill(0);
        data[..16].copy_from_slice(b"H1LP\x02\0\0\0\x60\0\0\0H1SG");
        let crc = hash(data);
        ring[12..16].copy_from_slice(&crc.to_le_bytes());
        let doc = project::convert(&Image {
            bytes,
            checked: false,
            manifest: json!({"sha256":"0".repeat(64)}),
        })
        .unwrap();
        let input = RenderInput::build(&doc).unwrap();
        let mut expected = input.editor_info().unwrap();
        expected["delivery"]["midi"] = Value::Null;
        expected["delivery"]["midi_bytes"] = json!(0);
        let [info, project, midi] = finish(doc, "project", input, None).unwrap();
        let info: Value = serde_json::from_slice(&info).unwrap();
        assert!(midi.is_empty());
        assert_eq!(info["can_share_project"], true);
        assert_eq!(info["song"], expected);
        let reopened = RenderInput::build(&serde_json::from_slice(&project).unwrap()).unwrap();
        assert_eq!(reopened.song().unwrap().frames(), 22050);
    }
}
