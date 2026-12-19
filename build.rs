use std::process::Command;

fn main() {
    let revision = "144e131c909aeb47dbd3bfa72fbbc2de2a3383e9";
    println!("cargo:rustc-env=H1_REV={revision}");
    println!("cargo:rerun-if-changed=repos/h1/core");
    println!("cargo:rerun-if-changed=native/render.c");
    let git = |args: &[&str]| {
        Command::new("git")
            .current_dir("repos/h1")
            .args(args)
            .output()
            .expect("Hace falta el checkout de H1 en repos/h1 (ver README.md)")
    };
    let check = git(&["diff", "--quiet", revision, "--", "core"]);
    assert!(
        check.status.success(),
        "El motor de repos/h1/core no corresponde a {revision}"
    );
    let files = git(&["ls-tree", "-r", "--name-only", revision, "core"]);
    assert!(files.status.success());
    let mut build = cc::Build::new();
    build
        .include("repos/h1/core")
        .std("c99")
        .opt_level(2)
        .flag_if_supported("-Wno-unused-but-set-variable")
        .flag_if_supported("-fno-fast-math")
        .flag_if_supported("-ffp-contract=off");
    for path in String::from_utf8(files.stdout)
        .unwrap()
        .lines()
        .filter(|s| s.ends_with(".c"))
    {
        build.file(format!("repos/h1/{path}"));
    }
    build.file("native/render.c").compile("h1");
}
