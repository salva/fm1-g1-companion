//! Private mobile bridge. Inspect the flash, without requiring a playable song.
use crate::archive::Image;
use serde_json::{json, Value};
use std::{path::Path, slice, str};

fn inspect(path: &Path) -> Value {
    if !path
        .metadata()
        .is_ok_and(|m| m.is_file() && m.len() <= 4 << 20)
    {
        return json!({"error":"Archivo ausente o mayor de 4 MiB"});
    }
    match Image::open(path) {
        Ok(image) => {
            let m = &image.manifest;
            json!({
                "sha256": m["sha256"],
                "size": image.bytes.len(),
                "checked": image.checked,
                "model": m["model"].as_str().filter(|s| s.len() <= 64),
                "source": m["source"].as_str().filter(|s| s.len() <= 64),
                "map": m["map"],
                "firmware": m["firmware"],
            })
        }
        Err(e) => {
            // Don't return paths or arbitrary strings from the provider.
            let reason = e.to_string();
            let message = if reason.starts_with("Usa una copia G1")
                || reason.starts_with("Se requiere")
                || reason.starts_with("CRC32 o SHA-256")
            {
                &reason
            } else {
                "Imagen o manifiesto ilegible o dañado"
            };
            json!({"error":message})
        }
    }
}

/// Return JSON byte count, or -1 on bridge failure.
///
/// # Safety
/// `path` and `out` must be disjoint, valid for `len` readable and `capacity`
/// writable bytes respectively for the duration of this call.
#[no_mangle]
pub unsafe extern "C" fn fm1_catalog_inspect(
    path: *const u8,
    len: usize,
    out: *mut u8,
    capacity: usize,
) -> i32 {
    if path.is_null() || out.is_null() || !(1..=4096).contains(&len) {
        return -1;
    }
    std::panic::catch_unwind(|| {
        let Ok(name) = str::from_utf8(unsafe { slice::from_raw_parts(path, len) }) else {
            return -1;
        };
        let report = inspect(Path::new(name)).to_string();
        if report.len() > capacity {
            return -1;
        }
        unsafe { out.copy_from_nonoverlapping(report.as_ptr(), report.len()) };
        report.len() as i32
    })
    .unwrap_or(-1)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs::{self, File};

    #[test]
    fn only_verified_g1_zip_even_without_song() {
        use sha2::{Digest, Sha256};
        let dir = tempfile::tempdir().unwrap();
        let bin = dir.path().join("blank.bin");
        let zip = dir.path().join("backup.zip");
        let bytes = vec![255; crate::flash::SIZE];
        fs::write(&bin, &bytes).unwrap();
        assert!(inspect(&bin)["error"].is_string());
        let manifest = json!({"schema":1,"source":"G1 USB-MIDI","model":"FM-1","firmware":"G1",
            "identity":"FM-1_471","version":"0.2.0","base":"H1@144e131","flash_read":true,
            "map":2,"protocol":1,"page_size":256,"session":5,"size":bytes.len(),
            "crc32":crc32fast::hash(&bytes),"sha256":format!("{:x}",Sha256::digest(&bytes))});
        Image {
            bytes,
            manifest: manifest.clone(),
            checked: true,
        }
        .import(
            &mut File::options()
                .create_new(true)
                .read(true)
                .write(true)
                .open(&zip)
                .unwrap(),
        )
        .unwrap();
        let backup = inspect(&zip);
        assert_eq!(backup["checked"], true);
        assert_eq!(backup["sha256"], manifest["sha256"]);
        fs::write(&zip, b"broken").unwrap();
        assert!(inspect(&zip)["error"].is_string());
    }
}
