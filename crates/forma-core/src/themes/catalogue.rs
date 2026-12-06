//! The catalogue: a JSON index of the add-ons (themes among them) Forma can install and update
//! from its menu, each naming a release zip and its SHA-256. Fetching and reading it is here, and
//! the unpacking and swapping in that [`crate::addons`] installs with: a bad package never
//! replaces a working one.

use std::io::Read;
use std::path::Path;
use std::time::Duration;

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use super::satisfies;
use crate::API_VERSION;
use crate::error::{Error, Result};
use crate::net::{Cache, Fetched, Http, fetch};

/// Where Forma looks for add-ons unless the setting [`CATALOGUE_URL_SETTING`] says otherwise.
pub const DEFAULT_CATALOGUE_URL: &str =
    "https://raw.githubusercontent.com/RAMRaiders/forma-themes/main/catalogue.json";

/// Forma's setting for another catalogue (an `https://` URL), e.g. one's own for testing.
pub const CATALOGUE_URL_SETTING: &str = "themes.catalogueUrl";

/// How long a fetched catalogue is used before asking again.
const MAX_AGE: Duration = Duration::from_secs(6 * 3600);

/// The largest package Forma downloads.
pub(crate) const MAX_PACKAGE: u64 = 128 * 1024 * 1024;

/// Unpacked, a package may not grow past this (a zip bomb stops here).
const MAX_UNPACKED: u64 = 512 * 1024 * 1024;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CatalogueTheme {
    pub id: String,
    pub name: String,
    pub version: String,
    #[serde(default)]
    pub author: Option<String>,
    #[serde(default)]
    pub description: Option<String>,
    /// For an add-on, what it is (as in its `addon.json`; by what it provides when left out).
    #[serde(default)]
    pub category: Option<crate::addons::Category>,
    /// Caret range of the Forma API the add-on's script needs, as in its `addon.json`. A theme
    /// has none.
    #[serde(default)]
    pub sdk: String,
    /// For a theme add-on, the theme contract it was made for.
    #[serde(default)]
    pub contract: Option<u32>,
    #[serde(default)]
    pub permissions: Vec<String>,
    /// `https://` pictures of it.
    #[serde(default)]
    pub previews: Vec<String>,
    /// The package: an `https://` zip holding the add-on.
    pub download: String,
    /// The package's SHA-256, in hex.
    pub sha256: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Catalogue {
    /// Forma add-ons (see `docs/addons.md`), themes for the Godot UI among them: the same
    /// fields, `sdk` being the Forma API range in the add-on's `addon.json` (a theme's
    /// `contract` instead), and `permissions` its own.
    pub addons: Vec<CatalogueTheme>,
    /// Entries left out, and why: a catalogue with one broken entry still lists the rest.
    pub skipped: Vec<String>,
}

impl Catalogue {
    pub fn find_addon(&self, id: &str) -> Option<&CatalogueTheme> {
        self.addons.iter().find(|t| t.id == id)
    }
}

impl CatalogueTheme {
    /// This Forma can run it: its API satisfies what the add-on needs; a theme's contract is the
    /// one this Forma draws with.
    pub fn runs_here(&self) -> bool {
        match self.contract {
            Some(contract) => contract == super::CONTRACT,
            None => satisfies(&self.sdk, API_VERSION),
        }
    }

    /// What an add-on entry is: its `category`, a theme when it names a contract, else a tool
    /// until it is installed and says.
    pub fn addon_category(&self) -> crate::addons::Category {
        use crate::addons::Category;
        self.category.unwrap_or(if self.contract.is_some() {
            Category::Theme
        } else {
            Category::Tool
        })
    }
}

#[derive(Deserialize)]
struct Raw {
    #[serde(default)]
    addons: Vec<serde_json::Value>,
}

/// Reads a catalogue. Entries that are not well formed (an id that is not kebab-case, a
/// download that is not `https://`, a hash that is not SHA-256) are skipped with the reason.
pub fn parse(body: &[u8]) -> std::result::Result<Catalogue, String> {
    let raw: Raw = serde_json::from_slice(body).map_err(|e| e.to_string())?;
    let mut out = Catalogue::default();
    out.addons = entries(raw.addons, &mut out.skipped);
    Ok(out)
}

fn entries(values: Vec<serde_json::Value>, skipped: &mut Vec<String>) -> Vec<CatalogueTheme> {
    let mut out: Vec<CatalogueTheme> = Vec::new();
    for value in values {
        let label = format!(
            "add-on {}",
            value
                .get("id")
                .and_then(|v| v.as_str())
                .unwrap_or("(no id)")
        );
        let entry = match serde_json::from_value::<CatalogueTheme>(value) {
            Ok(entry) => entry,
            Err(e) => {
                skipped.push(format!("{label}: {e}"));
                continue;
            }
        };
        match check_entry(&entry) {
            Err(why) => skipped.push(format!("{label}: {why}")),
            Ok(()) if out.iter().any(|t| t.id == entry.id) => {
                skipped.push(format!("{label}: listed twice"));
            }
            Ok(()) => out.push(entry),
        }
    }
    out
}

pub(crate) fn check_entry(e: &CatalogueTheme) -> std::result::Result<(), String> {
    check_fields(&e.id, &e.download, &e.sha256, &e.previews)
}

fn check_fields(
    id: &str,
    download: &str,
    sha256: &str,
    previews: &[String],
) -> std::result::Result<(), String> {
    if !super::kebab(id) {
        return Err("the id must be kebab-case".into());
    }
    if !download.starts_with("https://") {
        return Err("the download must be an https:// URL".into());
    }
    if sha256.len() != 64 || !sha256.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err("sha256 must be 64 hex digits".into());
    }
    if let Some(p) = previews.iter().find(|p| !p.starts_with("https://")) {
        return Err(format!("preview `{p}` is not an https:// URL"));
    }
    Ok(())
}

/// The catalogue, from the cache while it is young, else from `url`; offline, the last one
/// fetched, marked stale.
pub fn fetch_catalogue(http: &dyn Http, cache: &Cache, url: &str) -> Result<Fetched<Catalogue>> {
    if !url.starts_with("https://") {
        return Err(Error::Invalid(format!(
            "the catalogue must be an https:// URL, not `{url}`"
        )));
    }
    fetch(http, cache, &cache_key(url), url, MAX_AGE, parse)
}

/// One cache entry per catalogue URL, so changing the setting never shows the old one's add-ons.
fn cache_key(url: &str) -> String {
    format!(
        "themes-catalogue-{}",
        &hex(&Sha256::digest(url.as_bytes()))[..16]
    )
}

/// The catalogue fetched last, without going to the network: for marking updates in a list
/// that must show at once. `None` before the first fetch.
pub fn cached_catalogue(cache: &Cache, url: &str) -> Option<Catalogue> {
    // No network, and no age too old: the cached copy, whatever its age, if there is one.
    struct Offline;
    impl Http for Offline {
        fn get(&self, _: &str) -> std::result::Result<Vec<u8>, crate::net::HttpError> {
            Err(crate::net::HttpError {
                status: None,
                message: "offline".into(),
            })
        }
    }
    fetch(&Offline, cache, &cache_key(url), url, Duration::MAX, parse)
        .ok()
        .map(|f| f.data)
}

/// Extracts every file, refusing paths that leave the folder, links, and runaway sizes.
pub(crate) fn unpack(package: &[u8], into: &Path) -> std::result::Result<(), String> {
    let mut archive =
        zip::ZipArchive::new(std::io::Cursor::new(package)).map_err(|e| e.to_string())?;
    let mut total = 0u64;
    for i in 0..archive.len() {
        let mut file = archive.by_index(i).map_err(|e| e.to_string())?;
        let name = file.name().map_err(|e| e.to_string())?.into_owned();
        let Some(relative) = file.enclosed_name() else {
            return Err(format!("`{name}` points outside the package"));
        };
        if file.is_symlink() {
            return Err(format!("`{name}` is a link"));
        }
        let path = into.join(relative);
        if file.is_dir() {
            std::fs::create_dir_all(&path).map_err(|e| e.to_string())?;
            continue;
        }
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let room = MAX_UNPACKED.saturating_sub(total);
        let mut bytes = Vec::new();
        (&mut file)
            .take(room + 1)
            .read_to_end(&mut bytes)
            .map_err(|e| format!("`{name}`: {e}"))?;
        total += bytes.len() as u64;
        if total > MAX_UNPACKED {
            return Err(format!("it unpacks to more than {} MB", MAX_UNPACKED >> 20));
        }
        std::fs::write(&path, bytes).map_err(|e| e.to_string())?;
    }
    Ok(())
}

/// Puts `new` at `target`: the old copy moves aside first and goes once the new one is in, so
/// a failure halfway leaves the old copy where it was.
pub(crate) fn swap_in(new: &Path, target: &Path) -> Result<()> {
    let old = target.with_file_name(format!(
        ".old-{}",
        target
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("addon")
    ));
    let _ = std::fs::remove_dir_all(&old);
    let had_old = match std::fs::symlink_metadata(target) {
        Ok(_) => {
            std::fs::rename(target, &old).map_err(|e| Error::io(target, e))?;
            true
        }
        Err(_) => false,
    };
    if let Err(e) = std::fs::rename(new, target) {
        if had_old {
            let _ = std::fs::rename(&old, target);
        }
        return Err(Error::io(target, e));
    }
    if had_old {
        let meta = std::fs::symlink_metadata(&old);
        let _ = if meta.is_ok_and(|m| m.file_type().is_symlink()) {
            std::fs::remove_file(&old)
        } else {
            std::fs::remove_dir_all(&old)
        };
    }
    Ok(())
}

pub(crate) fn hex(bytes: &[u8]) -> String {
    use std::fmt::Write;
    bytes.iter().fold(String::new(), |mut s, b| {
        let _ = write!(s, "{b:02x}");
        s
    })
}

#[cfg(test)]
mod tests {
    use std::io::Write;

    use super::*;
    use crate::net::HttpError;

    /// Serves one body at any URL.
    struct Serve(Vec<u8>);
    impl Http for Serve {
        fn get(&self, _: &str) -> std::result::Result<Vec<u8>, HttpError> {
            Ok(self.0.clone())
        }
    }

    fn zip(files: &[(&str, &str)]) -> Vec<u8> {
        let mut out = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
        for (name, body) in files {
            out.start_file(*name, zip::write::SimpleFileOptions::default())
                .unwrap();
            out.write_all(body.as_bytes()).unwrap();
        }
        out.finish().unwrap().into_inner()
    }

    #[test]
    fn parses_and_skips_bad_entries_with_the_reason() {
        let hash = "a".repeat(64);
        let body = format!(
            r#"{{ "themes": [ {{ "id": "old" }} ], "addons": [
                {{ "id": "neon", "name": "Neon", "version": "1.0.0", "contract": 1,
                   "download": "https://x/neon.zip", "sha256": "{hash}" }},
                {{ "id": "Bad Id", "name": "B", "version": "1", "sdk": "^1",
                   "download": "https://x/b.zip", "sha256": "{hash}" }},
                {{ "id": "plain", "name": "P", "version": "1", "sdk": "^1",
                   "download": "http://x/p.zip", "sha256": "{hash}" }},
                {{ "id": "short", "name": "S", "version": "1", "sdk": "^1",
                   "download": "https://x/s.zip", "sha256": "abc" }},
                {{ "id": "neon", "name": "Again", "version": "2", "sdk": "^1",
                   "download": "https://x/n.zip", "sha256": "{hash}" }},
                {{ "name": "no id" }}
            ] }}"#
        );
        let c = parse(body.as_bytes()).unwrap();
        assert_eq!(c.addons.len(), 1);
        assert!(c.addons[0].runs_here());
        assert_eq!(c.skipped.len(), 5, "{:?}", c.skipped);
        assert!(c.skipped[0].contains("kebab-case"));
        assert!(c.skipped[1].contains("https://"));
        assert!(c.skipped[2].contains("64 hex"));
        assert!(c.skipped[3].contains("listed twice"));
        assert!(parse(b"not json").is_err());
    }

    #[test]
    fn unpacks_only_inside_the_folder() {
        let dir = tempfile::tempdir().unwrap();
        let good = zip(&[("a/b.txt", "1")]);
        unpack(&good, &dir.path().join("good")).unwrap();
        assert!(dir.path().join("good/a/b.txt").is_file());
        let escape = zip(&[("../evil.txt", "x")]);
        let err = unpack(&escape, &dir.path().join("bad")).unwrap_err();
        assert!(err.contains("outside the package"), "{err}");
        assert!(!dir.path().join("evil.txt").exists());
        assert!(unpack(b"nope", &dir.path().join("nope")).is_err());
    }

    #[test]
    fn serves_the_last_catalogue_offline() {
        let dir = tempfile::tempdir().unwrap();
        let cache = Cache::new(dir.path().to_path_buf());
        let url = "https://example.com/catalogue.json";
        assert!(cached_catalogue(&cache, url).is_none());
        let body = format!(
            r#"{{ "addons": [ {{ "id": "neon", "name": "Neon", "version": "1.0.0", "contract": 1,
               "download": "https://x/neon.zip", "sha256": "{}" }} ] }}"#,
            "b".repeat(64)
        );
        let fetched = fetch_catalogue(&Serve(body.into_bytes()), &cache, url).unwrap();
        assert_eq!(fetched.data.addons.len(), 1);
        assert_eq!(cached_catalogue(&cache, url).unwrap().addons.len(), 1);
        assert!(fetch_catalogue(&Serve(vec![]), &cache, "http://insecure").is_err());
    }
}
