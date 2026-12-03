//! Themes for Forma's Godot UI (#341): one Godot pack each (`.pck`, or a `.zip` pack), installed
//! as `<id>.pck` / `<id>.zip` in `<forma>/themes`. The pack holds `res://themes/<id>/theme.json`
//! and the theme's files; the Godot UI mounts it, never over Forma's own files. They come from
//! the catalogue's `godot` list (checked against its SHA-256) or, after a warning, from any
//! `https://` link.

use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use super::catalogue::{MAX_PACKAGE, hex};
use crate::error::{Error, Result};
use crate::net::Http;
use crate::paths::Paths;

/// The theme contract (FormaTheme in the Godot UI) this Forma draws with. A theme names the one
/// it was made for; a change that breaks themes raises it.
pub const CONTRACT: u32 = 1;

/// A Godot theme in the catalogue's `godot` list.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GodotTheme {
    pub id: String,
    pub name: String,
    pub version: String,
    #[serde(default)]
    pub author: Option<String>,
    #[serde(default)]
    pub description: Option<String>,
    /// `https://` pictures of the theme.
    #[serde(default)]
    pub previews: Vec<String>,
    /// The pack: an `https://` `.pck` or `.zip` exported by Godot.
    pub download: String,
    /// The pack's SHA-256, in hex.
    pub sha256: String,
    /// The theme contract it was made for ([`CONTRACT`]).
    pub contract: u32,
}

impl GodotTheme {
    pub fn runs_here(&self) -> bool {
        self.contract == CONTRACT
    }
}

/// Where the packs are installed.
pub fn dir(paths: &Paths) -> PathBuf {
    paths.forma_dir().join("themes")
}

/// Downloads `entry`'s pack, checks it against the catalogue and installs it, replacing an
/// installed copy. Returns the file.
pub fn install(http: &dyn Http, paths: &Paths, entry: &GodotTheme) -> Result<PathBuf> {
    if !entry.runs_here() {
        return Err(Error::Invalid(format!(
            "{} {} is made for theme contract {}; this Forma draws with {CONTRACT}",
            entry.name, entry.version, entry.contract
        )));
    }
    let pack = download(http, &entry.download, &entry.name)?;
    let hash = hex(&Sha256::digest(&pack));
    if !hash.eq_ignore_ascii_case(&entry.sha256) {
        return Err(Error::Invalid(format!(
            "the download of {} does not match the catalogue (sha256 {hash}); not installed",
            entry.name
        )));
    }
    put(paths, &entry.id, &pack)
}

/// Installs the pack at an `https://` link, not checked by anyone: its id is the link's file
/// name (`…/neon-city.pck` is `neon-city`). Returns the id and the file.
pub fn install_from_link(http: &dyn Http, paths: &Paths, url: &str) -> Result<(String, PathBuf)> {
    if !url.starts_with("https://") {
        return Err(Error::Invalid("the link must start with https://".into()));
    }
    let file = url
        .split(['?', '#'])
        .next()
        .and_then(|u| u.rsplit('/').next())
        .unwrap_or_default();
    let id = Path::new(file)
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or_default()
        .to_owned();
    if !kebab(&id) {
        return Err(Error::Invalid(format!(
            "`{file}` is not a theme's file name: it should be its id, like neon-city.pck"
        )));
    }
    let pack = download(http, url, &id)?;
    let file = put(paths, &id, &pack)?;
    Ok((id, file))
}

pub(crate) fn kebab(id: &str) -> bool {
    !id.is_empty()
        && id.split('-').all(|p| {
            !p.is_empty()
                && p.chars()
                    .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit())
        })
}

fn download(http: &dyn Http, url: &str, name: &str) -> Result<Vec<u8>> {
    http.download(url, MAX_PACKAGE)
        .map_err(|e| Error::Network(format!("could not download {name}: {}", e.message)))
}

/// Writes `pack` as `<id>.pck` or `<id>.zip` (by what it is), through a temporary file so a
/// failure leaves the installed one; the other kind of copy, if any, goes.
fn put(paths: &Paths, id: &str, pack: &[u8]) -> Result<PathBuf> {
    let extension = if pack.starts_with(b"GDPC") {
        "pck"
    } else if pack.starts_with(b"PK\x03\x04") {
        "zip"
    } else {
        return Err(Error::Invalid(format!("{id} is not a Godot pack")));
    };
    let root = dir(paths);
    std::fs::create_dir_all(&root).map_err(|e| Error::io(&root, e))?;
    let work = root.join(format!(".{id}.download"));
    std::fs::write(&work, pack).map_err(|e| Error::io(&work, e))?;
    let target = root.join(format!("{id}.{extension}"));
    std::fs::rename(&work, &target).map_err(|e| {
        let _ = std::fs::remove_file(&work);
        Error::io(&target, e)
    })?;
    let other = root.join(format!(
        "{id}.{}",
        if extension == "pck" { "zip" } else { "pck" }
    ));
    let _ = std::fs::remove_file(other);
    Ok(target)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::net::HttpError;

    struct Serve(Vec<u8>);
    impl Http for Serve {
        fn get(&self, _: &str) -> std::result::Result<Vec<u8>, HttpError> {
            Ok(self.0.clone())
        }
    }

    fn paths() -> (tempfile::TempDir, Paths) {
        let tmp = tempfile::tempdir().unwrap();
        let paths = Paths {
            userdata: tmp.path().to_path_buf(),
            systems_cfg: tmp.path().join("es_systems.cfg"),
        };
        (tmp, paths)
    }

    fn entry(pack: &[u8]) -> GodotTheme {
        GodotTheme {
            id: "neon".into(),
            name: "Neon".into(),
            version: "1.0.0".into(),
            author: None,
            description: None,
            previews: vec![],
            download: "https://example.com/neon.pck".into(),
            sha256: hex(&Sha256::digest(pack)),
            contract: CONTRACT,
        }
    }

    #[test]
    fn installs_a_checked_pack_and_replaces_the_other_kind() {
        let (_tmp, paths) = paths();
        std::fs::create_dir_all(dir(&paths)).unwrap();
        std::fs::write(dir(&paths).join("neon.zip"), b"PK\x03\x04old").unwrap();
        let pack = b"GDPC new pack".to_vec();
        let file = install(&Serve(pack.clone()), &paths, &entry(&pack)).unwrap();
        assert_eq!(file, dir(&paths).join("neon.pck"));
        assert_eq!(std::fs::read(&file).unwrap(), pack);
        assert!(!dir(&paths).join("neon.zip").exists());
        assert!(!dir(&paths).join(".neon.download").exists());
    }

    #[test]
    fn refuses_a_pack_that_does_not_match_or_another_contract() {
        let (_tmp, paths) = paths();
        let pack = b"GDPC pack".to_vec();
        let mut wrong = entry(b"GDPC something else");
        let error = install(&Serve(pack.clone()), &paths, &wrong).unwrap_err();
        assert!(error.to_string().contains("does not match"), "{error}");
        wrong = entry(&pack);
        wrong.contract = CONTRACT + 1;
        let error = install(&Serve(pack), &paths, &wrong).unwrap_err();
        assert!(error.to_string().contains("contract"), "{error}");
        assert!(!dir(&paths).join("neon.pck").exists());
    }

    #[test]
    fn installs_from_a_link_named_by_its_id() {
        let (_tmp, paths) = paths();
        let serve = Serve(b"PK\x03\x04zip pack".to_vec());
        let (id, file) =
            install_from_link(&serve, &paths, "https://example.com/t/neon-city.zip?dl=1").unwrap();
        assert_eq!(id, "neon-city");
        assert_eq!(file, dir(&paths).join("neon-city.zip"));
        for bad in [
            "http://example.com/neon.pck",
            "https://example.com/Neon City.pck",
        ] {
            assert!(install_from_link(&serve, &paths, bad).is_err(), "{bad}");
        }
        let not_a_pack = Serve(b"<html>".to_vec());
        assert!(install_from_link(&not_a_pack, &paths, "https://example.com/neon.pck").is_err());
    }
}
