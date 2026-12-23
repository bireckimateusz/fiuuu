use crate::error::{FiuuuError, Result};

/// A remote path must be absolute and free of characters that could end an FTP command.
pub fn check(path: &str) -> Result<()> {
    if path.starts_with('/') && !path.chars().any(|c| matches!(c, '\0' | '\r' | '\n')) {
        Ok(())
    } else {
        Err(FiuuuError::InvalidPath)
    }
}

pub fn is_safe_name(name: &str) -> bool {
    !name.is_empty()
        && name != "."
        && name != ".."
        && !name.chars().any(|c| matches!(c, '/' | '\0' | '\r' | '\n'))
}

/// Adds one file or folder name to an absolute remote folder.
#[uniffi::export]
pub fn join_remote_path(folder: &str, name: &str) -> Result<String> {
    check(folder)?;
    if !is_safe_name(name) {
        return Err(FiuuuError::InvalidPath);
    }
    Ok(format!("{}/{name}", folder.trim_end_matches('/')))
}

/// The folder that holds `path`. The root is its own parent.
#[uniffi::export]
pub fn remote_parent(path: &str) -> String {
    match path.trim_end_matches('/').rsplit_once('/') {
        Some((parent, _)) if !parent.is_empty() => parent.to_owned(),
        _ => "/".to_owned(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn joins_one_name() {
        assert_eq!(join_remote_path("/", "a b.jpg").unwrap(), "/a b.jpg");
        assert_eq!(join_remote_path("/www/", "ż.txt").unwrap(), "/www/ż.txt");
    }

    #[test]
    fn refuses_names_that_leave_the_folder_or_end_a_command() {
        for name in ["", ".", "..", "a/b", "a\r\nDELE b", "a\n", "a\0"] {
            assert_eq!(join_remote_path("/", name), Err(FiuuuError::InvalidPath), "{name:?}");
        }
        assert!(check("relative").is_err());
        assert!(check("/a\r\nDELE /b").is_err());
    }

    #[test]
    fn finds_the_parent() {
        assert_eq!(remote_parent("/a/b"), "/a");
        assert_eq!(remote_parent("/a/"), "/");
        assert_eq!(remote_parent("/"), "/");
    }
}
