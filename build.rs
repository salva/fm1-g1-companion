use std::{env, fs, path::PathBuf, process::Command};

fn main() {
    println!("cargo:rerun-if-env-changed=G1_SOURCE");
    let source = PathBuf::from(env::var_os("G1_SOURCE").unwrap_or_else(|| "../g1".into()));
    println!(
        "cargo:rustc-env=G1_ROOT={}",
        source.canonicalize().expect("G1_SOURCE").display()
    );
    let core = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("g1-core");
    for input in [
        "core",
        "tools/samples/stage_xq.py",
        "assets/xq/mixed.json",
        "assets/xq/mixed.adpcm",
    ] {
        println!("cargo:rerun-if-changed={}", source.join(input).display());
    }
    println!("cargo:rerun-if-changed=native/stage.py");
    println!("cargo:rerun-if-changed=native/render.c");
    let staged = Command::new("python3")
        .args(["-B", "native/stage.py"])
        .arg(&source)
        .arg(&core)
        .output()
        .expect("Se necesita Python 3 para preparar G1 XQ");
    assert!(
        staged.status.success(),
        "No se pudo preparar G1 XQ desde {} (G1_SOURCE):\n{}",
        source.display(),
        String::from_utf8_lossy(&staged.stderr)
    );
    let revision = String::from_utf8(staged.stdout).unwrap();
    println!("cargo:rustc-env=G1_REV=G1-XQ-{}", revision.trim());
    let mut files: Vec<_> = fs::read_dir(&core)
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "c"))
        .collect();
    files.sort();
    let mut build = cc::Build::new();
    build
        .include(&core)
        .files(files)
        .std("c99")
        .opt_level(2)
        .flag_if_supported("-Wno-unused-but-set-variable")
        .flag_if_supported("-fno-fast-math")
        .flag_if_supported("-ffp-contract=off");
    build.file("native/render.c").compile("g1_engine");
}
