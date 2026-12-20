//! Single-use Android worker. Only the private service loads the JNI adapter.
#![cfg(any(target_os = "android", test))]

use crate::{music, project::RenderInput};
use anyhow::{ensure, Result};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File},
    io::{BufWriter, Read, Seek, Write},
    path::Path,
    sync::atomic::{AtomicBool, Ordering},
};

#[cfg(target_os = "android")]
fn stage(label: &'static std::ffi::CStr) {
    #[link(name = "log")]
    unsafe extern "C" {
        fn __android_log_write(priority: i32, tag: *const i8, text: *const i8) -> i32;
    }
    unsafe {
        __android_log_write(3, c"FM1Render".as_ptr().cast(), label.as_ptr().cast());
    }
}
#[cfg(not(target_os = "android"))]
fn stage(_: &'static std::ffi::CStr) {}

static CANCEL: AtomicBool = AtomicBool::new(false);

fn cancelled() -> bool {
    CANCEL.load(Ordering::Relaxed)
}

fn verify(path: &Path, frames: u64) -> Result<[u8; 32]> {
    ensure!(path.symlink_metadata()?.is_file());
    let mut file = File::open(path)?;
    let size = file.metadata()?.len();
    let mut header = [0; 8];
    file.read_exact(&mut header)?;
    ensure!(u32::from_le_bytes(header[4..].try_into()?) as u64 + 8 == size);
    file.rewind()?;
    let reader = hound::WavReader::new(&mut file)?;
    let spec = reader.spec();
    ensure!(spec.channels == 2 && spec.sample_rate == 44100);
    ensure!(spec.bits_per_sample == 24 && spec.sample_format == hound::SampleFormat::Int);
    ensure!(reader.len() as u64 == frames * 2);
    ensure!(file.stream_position()? + frames * 6 == size);
    file.rewind()?;
    let mut hash = Sha256::new();
    let mut buf = [0; 65536];
    loop {
        ensure!(!cancelled());
        let n = file.read(&mut buf)?;
        if n == 0 {
            return Ok(hash.finalize().into());
        }
        hash.update(&buf[..n]);
    }
}

fn prepare(request: &Path) -> Result<String> {
    stage(c"Reading snapshot");
    let cache = request.parent().unwrap();
    let path = request.join("project.json");
    ensure!(path.symlink_metadata()?.is_file());
    let mut bytes = Vec::new();
    const LIMIT: u64 = 4 << 20;
    File::open(path)?.take(LIMIT + 1).read_to_end(&mut bytes)?;
    ensure!(bytes.len() as u64 <= LIMIT && !cancelled());
    stage(c"Validating project");
    let input = RenderInput::build(&serde_json::from_slice(&bytes)?)?;
    let song = input.song()?;
    let frames = song.frames();
    ensure!(frames > 0 && frames * 6 + 128 < u32::MAX as u64);

    // Bump the domain when changing output parameters or renderer semantics.
    let key = Sha256::new()
        .chain_update(b"fm1-wav-v1-master1000")
        .chain_update(music::ENGINE)
        .chain_update(std::env::consts::ARCH)
        .chain_update(bytes)
        .finalize();
    let name = format!("{key:x}.wav");
    let wav = cache.join(&name);
    let stamp = cache.join(format!("{key:x}.sha256"));
    if stamp
        .symlink_metadata()
        .is_ok_and(|m| m.is_file() && m.len() == 32)
    {
        if let (Ok(expected), Ok(actual)) = (fs::read(&stamp), verify(&wav, frames)) {
            if expected == actual {
                return Ok(name);
            }
        }
    }
    ensure!(!cancelled());
    stage(c"Rendering H1");
    let partial = request.join("audio.partial");
    let mut output = BufWriter::with_capacity(65536, File::create_new(&partial)?);
    music::wav_until(&song, &mut output, cancelled)?;
    output.flush()?;
    output.get_ref().sync_all()?;
    drop(output);
    stage(c"Verifying WAV");
    let hash = verify(&partial, frames)?;
    let pending = request.join("hash.partial");
    let mut file = File::create_new(&pending)?;
    file.write_all(&hash)?;
    file.sync_all()?;
    drop(file);
    ensure!(!cancelled());
    fs::rename(partial, wav)?;
    fs::rename(pending, stamp)?;
    File::open(cache)?.sync_all()?;
    Ok(name)
}

#[no_mangle]
pub extern "C" fn fm1_android_cancel() {
    CANCEL.store(true, Ordering::Relaxed);
}

/// # Safety
/// JNI supplies a live NUL-terminated private request directory and 69 writable bytes.
#[no_mangle]
pub unsafe extern "C" fn fm1_android_render(dir: *const std::ffi::c_char, name: *mut u8) -> i32 {
    let result = std::panic::catch_unwind(|| -> Result<()> {
        let path = unsafe { std::ffi::CStr::from_ptr(dir) }.to_str()?;
        let basename = prepare(Path::new(path))?;
        ensure!(basename.len() == 68);
        unsafe {
            name.copy_from_nonoverlapping(basename.as_ptr(), 68);
            name.add(68).write(0);
        }
        Ok(())
    });
    if matches!(result, Ok(Ok(()))) {
        0
    } else {
        -1
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wav_requires_exact_frames_format_and_hash() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("test.wav");
        let mut writer = hound::WavWriter::create(
            &path,
            hound::WavSpec {
                channels: 2,
                sample_rate: 44100,
                bits_per_sample: 24,
                sample_format: hound::SampleFormat::Int,
            },
        )?;
        writer.write_sample(123i32)?;
        writer.write_sample(-123i32)?;
        writer.finalize()?;
        let hash = verify(&path, 1)?;
        assert!(verify(&path, 2).is_err());
        let mut bytes = fs::read(&path)?;
        *bytes.last_mut().unwrap() ^= 1;
        fs::write(&path, &bytes)?;
        assert_ne!(hash, verify(&path, 1)?);
        bytes[24] ^= 1;
        fs::write(&path, &bytes)?;
        assert!(verify(&path, 1).is_err());
        bytes[24] ^= 1;
        bytes.pop();
        fs::write(&path, bytes)?;
        assert!(verify(&path, 1).is_err());
        Ok(())
    }
}
