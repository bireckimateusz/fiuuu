use std::fs::{File, OpenOptions};
use std::io::{Seek, SeekFrom};
use std::path::Path;

use crate::error::{local, FiuuuError, Result};

/// Opens a file to send and returns its size.
pub fn open_source(path: &str) -> Result<(File, u64)> {
    let file = File::open(path).map_err(local)?;
    let metadata = file.metadata().map_err(local)?;
    if !metadata.is_file() {
        return Err(FiuuuError::LocalFile { detail: "not a file".into() });
    }
    Ok((file, metadata.len()))
}

pub fn seek(file: &mut File, offset: u64) -> Result<()> {
    file.seek(SeekFrom::Start(offset)).map(|_| ()).map_err(local)
}

/// Opens a file to receive into, positioned after the `keep` bytes already there.
pub fn open_destination(path: &str, keep: u64) -> Result<File> {
    if Path::new(path).symlink_metadata().is_ok_and(|metadata| !metadata.is_file()) {
        return Err(FiuuuError::LocalFile { detail: "not a file".into() });
    }
    let mut file = OpenOptions::new().write(true).create(true).truncate(false).open(path).map_err(local)?;
    file.set_len(keep).map_err(local)?;
    seek(&mut file, keep)?;
    Ok(file)
}

pub fn size(path: &str) -> u64 {
    std::fs::metadata(path).map(|metadata| metadata.len()).unwrap_or(0)
}
