//! Validate and audition one standalone project with the Companion engine.
use anyhow::{ensure, Result};
use g1_core::{flash::Song, music};
use std::{env, fs, io::BufWriter};

fn main() -> Result<()> {
    let path = env::args_os().nth(1).expect("project.g1");
    let bytes = fs::read(&path)?;
    let song = Song::parse(&bytes)?;
    let (midi, notes) = music::midi(&song, true)?;
    ensure!(notes > 0);
    let path = std::path::Path::new(&path);
    fs::write(path.with_extension("mid"), midi)?;
    music::wav(
        &song,
        BufWriter::new(fs::File::create(path.with_extension("wav"))?),
    )
}
