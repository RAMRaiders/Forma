//! Themes for Forma's Godot UI (#341) are add-ons of the `theme` category (see
//! [`crate::addons`]): a Godot pack in an add-on's folder, holding `res://themes/<id>/theme.json`
//! and the theme's files; the Godot UI mounts it, never over Forma's own files. Here: the
//! contract they draw with, the folder they were once installed in, the catalogue they and the
//! other add-ons come from, and how versions compare.

use std::path::PathBuf;

use crate::paths::Paths;

pub mod catalogue;

/// The theme contract (FormaTheme in the Godot UI) this Forma draws with. A theme names the one
/// it was made for; a change that breaks themes raises it.
pub const CONTRACT: u32 = 1;

/// Where theme packs were installed before themes were add-ons
/// ([`crate::addons::adopt_theme_packs`] moves them).
pub fn dir(paths: &Paths) -> PathBuf {
    paths.forma_dir().join("themes")
}

pub(crate) fn kebab(id: &str) -> bool {
    !id.is_empty()
        && id.split('-').all(|p| {
            !p.is_empty()
                && p.chars()
                    .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit())
        })
}

/// `a` is a later version than `b`: `major.minor.patch`, a prerelease (`0.3.1-dev.2`) coming
/// before its release. Anything unreadable is never newer.
pub fn newer(a: &str, b: &str) -> bool {
    fn parse(v: &str) -> Option<([u64; 3], Option<&str>)> {
        let (core, pre) = match v.trim().split_once('-') {
            Some((c, p)) => (c, Some(p)),
            None => (v.trim(), None),
        };
        let mut n = core.split('.').map(|p| p.parse::<u64>().ok());
        let out = [n.next()??, n.next()??, n.next()??];
        n.next().is_none().then_some((out, pre))
    }
    let (Some((a, a_pre)), Some((b, b_pre))) = (parse(a), parse(b)) else {
        return false;
    };
    if a != b {
        return a > b;
    }
    match (a_pre, b_pre) {
        (None, Some(_)) => true,
        (Some(x), Some(y)) => x > y,
        _ => false,
    }
}

/// Whether `version` satisfies a caret `range` (`^1`, `^1.2`, `^1.2.3`): what an add-on or a
/// catalogue entry asks of this Forma's API.
pub fn satisfies(range: &str, version: &str) -> bool {
    let parse = |s: &str| -> Option<Vec<u64>> { s.split('.').map(|p| p.parse().ok()).collect() };
    let (Some(want), Some(have)) = (
        range.trim().strip_prefix('^').and_then(parse),
        parse(version.trim()),
    ) else {
        return false;
    };
    if want.is_empty() || want.len() > 3 || have.len() != 3 {
        return false;
    }
    let at = |v: &[u64], i: usize| v.get(i).copied().unwrap_or(0);
    if at(&want, 0) != have[0] {
        return false;
    }
    (at(&want, 1), at(&want, 2)) <= (have[1], have[2])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn newer_compares_versions_with_prereleases() {
        assert!(newer("0.3.1", "0.3.0"));
        assert!(newer("0.3.1-dev", "0.3.0"));
        assert!(newer("1.0.0", "0.9.9"));
        assert!(newer("0.3.0", "0.3.0-rc.1"));
        assert!(newer("0.3.0-rc.2", "0.3.0-rc.1"));
        assert!(!newer("0.3.0", "0.3.0"));
        assert!(!newer("0.3.0-dev", "0.3.0"));
        assert!(!newer("0.2.9", "0.3.0"));
        assert!(!newer("latest", "0.3.0"));
        assert!(!newer("1.0", "0.3.0"));
    }

    #[test]
    fn satisfies_matches_the_sdk_rule() {
        assert!(satisfies("^1", "1.0.0"));
        assert!(satisfies("^1.2", "1.3.0"));
        assert!(satisfies("^1.2.3", "1.2.4"));
        assert!(!satisfies("^1.2", "1.1.9"));
        assert!(!satisfies("^2", "1.9.9"));
        assert!(!satisfies("1", "1.0.0"));
        assert!(!satisfies("^1", "1.0"));
        assert!(!satisfies("^1.2.3.4", "1.2.3"));
    }
}
