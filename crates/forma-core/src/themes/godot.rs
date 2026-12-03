//! Themes for Forma's Godot UI (#341) are add-ons of the `theme` category (see
//! [`crate::addons`]): a Godot pack in an add-on's folder, holding `res://themes/<id>/theme.json`
//! and the theme's files; the Godot UI mounts it, never over Forma's own files. What is left
//! here is the contract they draw with, and the folder they were once installed in.

use std::path::PathBuf;

use crate::paths::Paths;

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
