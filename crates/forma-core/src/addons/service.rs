//! The add-ons as a service, shared by both of Forma's UIs: the ones installed, by category,
//! turning them on and off, their settings, installing them from the catalogue or a link,
//! removing them, and calling a script's pages, actions and stations. The scripts run through
//! the scraper's [`Scraping`], which holds how they reach the network and the system.

use std::collections::HashSet;
use std::ops::Deref;
use std::sync::atomic::Ordering;

use serde::Serialize;

use super::{Addon, Category, DISABLED_SETTING, MenuDecl, permission_descriptions};
use crate::error::{Error, Result};
use crate::library::Library;
use crate::net::Http;
use crate::paths::Paths;
use crate::scraper::service::{CredentialInfo, Scraping};
use crate::scraper::{CREDENTIALS_SETTING, Credentials, load_credentials};
use crate::themes::catalogue::{Catalogue, CatalogueTheme};
use crate::themes::newer;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AddonInfo {
    pub id: String,
    pub name: String,
    pub version: Option<String>,
    pub author: Option<String>,
    pub description: Option<String>,
    /// What it is; `None` for one whose `addon.json` cannot be read.
    pub category: Option<Category>,
    pub provides: Vec<String>,
    pub permissions: Vec<String>,
    pub permission_descriptions: Vec<String>,
    /// The sites it may reach.
    pub hosts: Vec<String>,
    pub enabled: bool,
    /// Why it cannot run, if it cannot.
    pub problem: Option<String>,
    /// Its id among the scraper's sources, for a scraper add-on.
    pub scraper_source: Option<String>,
    /// What the user enters for it; secret values are never sent back.
    pub settings: Vec<CredentialInfo>,
    /// Its tile in Forma's menu, for a `menu` add-on.
    pub menu: Option<MenuDecl>,
    /// It has a system part (scripts run with full rights).
    pub system: bool,
    /// Installed from Forma's own catalogue: a system part may run.
    pub verified: bool,
    /// A newer version in the catalogue this Forma can run.
    pub update: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CatalogueAddon {
    pub id: String,
    pub name: String,
    pub version: String,
    pub author: Option<String>,
    pub description: Option<String>,
    pub category: Category,
    pub previews: Vec<String>,
    pub permissions: Vec<String>,
    pub permission_descriptions: Vec<String>,
    /// The version installed, if it is.
    pub installed: Option<String>,
    pub update: bool,
    pub runs_here: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AddonCatalogue {
    pub addons: Vec<CatalogueAddon>,
}

/// The key an add-on's settings are kept under, with the scraper's credentials: the same as
/// its scraper source id, so a scraper add-on's settings are its account.
pub fn settings_key(id: &str) -> String {
    format!("addon:{id}")
}

/// What the user entered for an add-on.
pub fn settings_of(library: &Library, id: &str) -> Credentials {
    let stored = library.setting(CREDENTIALS_SETTING).ok().flatten();
    load_credentials(stored.as_deref())
        .remove(&settings_key(id))
        .unwrap_or_default()
}

/// The ids of the add-ons turned off.
pub fn disabled(library: &Library) -> Result<HashSet<String>> {
    Ok(super::disabled(
        library.setting(DISABLED_SETTING)?.as_deref(),
    ))
}

fn describe(
    a: &Addon,
    off: &HashSet<String>,
    newest: Option<&CatalogueTheme>,
    entered: &Credentials,
) -> AddonInfo {
    let m = a.manifest.as_ref();
    let version = m.map(|m| m.version.clone());
    AddonInfo {
        id: a.id.clone(),
        name: m.map_or_else(|| a.id.clone(), |m| m.name.clone()),
        author: m.and_then(|m| m.author.clone()),
        description: m.and_then(|m| m.description.clone()),
        category: a.category(),
        provides: m.map(|m| m.provides.clone()).unwrap_or_default(),
        permissions: m.map(|m| m.permissions.clone()).unwrap_or_default(),
        permission_descriptions: m.map(permission_descriptions).unwrap_or_default(),
        hosts: m.map(|m| m.hosts.clone()).unwrap_or_default(),
        enabled: !off.contains(&a.id),
        problem: a.problem.clone(),
        scraper_source: m
            .filter(|m| a.usable() && m.provides("scraper"))
            .map(|m| settings_key(&m.id)),
        settings: m
            .map(|m| {
                m.settings
                    .iter()
                    .map(|d| {
                        let value = entered.get(&d.key).filter(|v| !v.trim().is_empty());
                        CredentialInfo {
                            key: d.key.clone(),
                            label: d.label.clone(),
                            secret: d.secret,
                            required: d.required,
                            set: value.is_some(),
                            value: value.filter(|_| !d.secret).cloned(),
                        }
                    })
                    .collect()
            })
            .unwrap_or_default(),
        menu: m
            .filter(|m| m.provides("menu"))
            .and_then(|m| m.menu.clone()),
        system: m.is_some_and(|m| m.system.is_some()),
        verified: a.verified,
        update: newest
            .filter(|c| c.runs_here())
            .filter(|c| version.as_deref().is_none_or(|v| newer(&c.version, v)))
            .map(|c| c.version.clone()),
        version,
    }
}

/// Every add-on installed, by id; `catalogue` (the one fetched last, if any) marks updates.
pub fn list(
    paths: &Paths,
    library: &Library,
    catalogue: Option<&Catalogue>,
) -> Result<Vec<AddonInfo>> {
    let off = disabled(library)?;
    Ok(super::discover(paths)
        .iter()
        .map(|a| {
            describe(
                a,
                &off,
                catalogue.and_then(|c| c.find_addon(&a.id)),
                &settings_of(library, &a.id),
            )
        })
        .collect())
}

fn installed(paths: &Paths, id: &str) -> Result<Addon> {
    super::discover(paths)
        .into_iter()
        .find(|a| a.id == id)
        .ok_or_else(|| Error::NotFound(format!("no add-on `{id}`")))
}

/// Turns an add-on on or off.
pub fn set_enabled(
    scraping: &Scraping,
    paths: &Paths,
    library: &mut Library,
    id: &str,
    enabled: bool,
) -> Result<()> {
    installed(paths, id)?;
    let mut off: Vec<String> = disabled(library)?.into_iter().filter(|d| d != id).collect();
    if !enabled {
        off.push(id.to_owned());
    }
    off.sort();
    let text = serde_json::to_string(&off).map_err(|e| Error::Invalid(e.to_string()))?;
    library.set_setting(DISABLED_SETTING, Some(&text))?;
    scraping.addons_changed();
    Ok(())
}

/// Sets (or, with no value, clears) one of an add-on's settings.
pub fn set_setting(
    scraping: &Scraping,
    paths: &Paths,
    library: &mut Library,
    id: &str,
    key: &str,
    value: Option<&str>,
) -> Result<()> {
    let addon = installed(paths, id)?;
    if !addon
        .manifest
        .as_ref()
        .is_some_and(|m| m.settings.iter().any(|s| s.key == key))
    {
        return Err(Error::Invalid(format!("{id} has no setting `{key}`")));
    }
    let mut all = load_credentials(library.setting(CREDENTIALS_SETTING)?.as_deref());
    let mine = all.entry(settings_key(id)).or_default();
    match value.map(str::trim).filter(|v| !v.is_empty()) {
        Some(v) => {
            mine.insert(key.to_owned(), v.to_owned());
        }
        None => {
            mine.remove(key);
        }
    }
    all.retain(|_, c| !c.is_empty());
    let text = serde_json::to_string(&all).map_err(|e| Error::Invalid(e.to_string()))?;
    library.set_setting(CREDENTIALS_SETTING, Some(&text))?;
    // Stations may depend on a setting (an account, a country).
    scraping.music_stale.store(true, Ordering::SeqCst);
    Ok(())
}

/// Deletes an installed add-on (its system part's remove script first).
pub fn remove(scraping: &Scraping, paths: &Paths, id: &str) -> Result<()> {
    super::remove(scraping.shell(), paths, id)?;
    scraping.addons_changed();
    Ok(())
}

/// The catalogue's add-ons, with what is installed.
pub fn catalogue(catalogue: &Catalogue, paths: &Paths) -> AddonCatalogue {
    let installed = super::discover(paths);
    let addons = catalogue
        .addons
        .iter()
        .map(|c| {
            let mine = installed
                .iter()
                .find(|a| a.id == c.id)
                .and_then(|a| a.manifest.as_ref())
                .map(|m| m.version.clone());
            let runs_here = c.runs_here();
            CatalogueAddon {
                id: c.id.clone(),
                name: c.name.clone(),
                version: c.version.clone(),
                author: c.author.clone(),
                description: c.description.clone(),
                category: c.addon_category(),
                previews: c.previews.clone(),
                permission_descriptions: c
                    .permissions
                    .iter()
                    .map(|p| {
                        super::PERMISSIONS
                            .iter()
                            .find(|(k, _)| k == p)
                            .map_or_else(|| p.clone(), |(_, d)| (*d).to_owned())
                    })
                    .collect(),
                permissions: c.permissions.clone(),
                update: runs_here && mine.as_deref().is_some_and(|v| newer(&c.version, v)),
                installed: mine,
                runs_here,
            }
        })
        .collect();
    AddonCatalogue { addons }
}

/// Installs or updates the catalogue's add-on `id`. `official`: the catalogue is Forma's own.
pub fn install(
    scraping: &Scraping,
    http: &dyn Http,
    paths: &Paths,
    library: &Library,
    catalogue: &Catalogue,
    id: &str,
    official: bool,
) -> Result<AddonInfo> {
    let entry = catalogue
        .find_addon(id)
        .ok_or_else(|| Error::NotFound(format!("no add-on `{id}` in the catalogue")))?;
    let addon = super::install(http, scraping.shell(), paths, entry, official)?;
    scraping.addons_changed();
    Ok(describe(
        &addon,
        &disabled(library)?,
        None,
        &settings_of(library, id),
    ))
}

/// Installs the add-on package at an `https://` link, checked by no one.
pub fn install_from_link(
    scraping: &Scraping,
    http: &dyn Http,
    paths: &Paths,
    library: &Library,
    url: &str,
) -> Result<AddonInfo> {
    let addon = super::install_from_link(http, scraping.shell(), paths, url)?;
    scraping.addons_changed();
    Ok(describe(
        &addon,
        &disabled(library)?,
        None,
        &settings_of(library, &addon.id),
    ))
}

/// An installed add-on with a script, turned on and able to run, ready to call, and what the
/// user entered for it. The library is held only to read those.
fn running<L: Deref<Target = Library>>(
    scraping: &Scraping,
    paths: &Paths,
    library: impl Fn() -> Result<L>,
    id: &str,
) -> Result<(super::runtime::Script, Credentials)> {
    let addon = installed(paths, id)?;
    let (off, settings) = {
        let library = library()?;
        (disabled(&library)?, settings_of(&library, id))
    };
    if off.contains(id) {
        return Err(Error::Invalid(format!("{id} is turned off")));
    }
    let script = scraping.script(&addon).ok_or_else(|| {
        Error::Invalid(
            addon
                .problem
                .clone()
                .unwrap_or_else(|| format!("{id} cannot run")),
        )
    })?;
    Ok((script, settings))
}

/// One of a `menu` add-on's pages: `page({ path })` → `{ title?, rows }`, drawn by Forma.
/// `library` gives the library for a moment (the script runs without it).
pub fn page<L: Deref<Target = Library>>(
    scraping: &Scraping,
    paths: &Paths,
    library: impl Fn() -> Result<L>,
    id: &str,
    path: &[String],
) -> Result<serde_json::Value> {
    let (script, settings) = running(scraping, paths, library, id)?;
    let page = script
        .call(&settings, "page", &serde_json::json!({ "path": path }))
        .map_err(|e| Error::Invalid(format!("{id}: {e}")))?;
    Ok(clean_page(&page))
}

/// What a row of a page asked for: `action(id, input)` → `{ notify?, open?, back? }`.
pub fn action<L: Deref<Target = Library>>(
    scraping: &Scraping,
    paths: &Paths,
    library: impl Fn() -> Result<L>,
    id: &str,
    action: &str,
    input: serde_json::Value,
) -> Result<serde_json::Value> {
    let (script, settings) = running(scraping, paths, library, id)?;
    let out = script
        .call(
            &settings,
            "action",
            &serde_json::json!({ "action": action, "input": input }),
        )
        .map_err(|e| Error::Invalid(format!("{id}: {e}")))?;
    // A change it made (a station added) shows in Music.
    scraping.music_stale.store(true, Ordering::SeqCst);
    let text = |k: &str| {
        out[k]
            .as_str()
            .map(|s| s.chars().take(300).collect::<String>())
    };
    Ok(serde_json::json!({
        "notify": text("notify"),
        "open": strings(&out["open"]),
        "back": out["back"].as_bool().unwrap_or(false),
    }))
}

fn strings(v: &serde_json::Value) -> Option<Vec<String>> {
    v.as_array().map(|a| {
        a.iter()
            .filter_map(|s| s.as_str().map(str::to_owned))
            .collect()
    })
}

/// A page as the UI draws it: only the fields it knows, as text, 200 rows at most.
fn clean_page(page: &serde_json::Value) -> serde_json::Value {
    let text = |v: &serde_json::Value| v.as_str().map(|s| s.chars().take(300).collect::<String>());
    let rows: Vec<serde_json::Value> = page["rows"]
        .as_array()
        .map(Vec::as_slice)
        .unwrap_or_default()
        .iter()
        .filter_map(|r| {
            let label = text(&r["label"])?;
            Some(serde_json::json!({
                "label": label,
                "detail": text(&r["detail"]),
                "heading": text(&r["heading"]),
                "action": text(&r["action"]),
                "adjust": text(&r["adjust"]),
                "open": strings(&r["open"]),
                "ask": r["ask"].is_object().then(|| serde_json::json!({
                    "title": text(&r["ask"]["title"]).unwrap_or_else(|| label.clone()),
                    "secret": r["ask"]["secret"].as_bool().unwrap_or(false),
                    "value": text(&r["ask"]["value"]),
                })),
                "alt": r["alt"].is_object().then(|| serde_json::json!({
                    "label": text(&r["alt"]["label"]).unwrap_or_default(),
                    "action": text(&r["alt"]["action"]).unwrap_or_default(),
                })),
            }))
        })
        .take(200)
        .collect();
    serde_json::json!({ "title": text(&page["title"]), "rows": rows })
}

/// The music add-ons' stations, when they may have changed since last asked (`None` when not).
/// An add-on that fails is left out, said in the log; the others still give theirs.
pub fn stations<L: Deref<Target = Library>>(
    scraping: &Scraping,
    paths: &Paths,
    library: impl Fn() -> Result<L>,
) -> Option<Vec<(String, crate::music::Radio)>> {
    if !scraping.music_stale.swap(false, Ordering::SeqCst) {
        return None;
    }
    let off = library().and_then(|l| disabled(&l)).unwrap_or_default();
    let mut radios = Vec::new();
    for addon in super::discover(paths) {
        let music = addon.manifest.as_ref().is_some_and(|m| m.provides("music"));
        if !music || off.contains(&addon.id) {
            continue;
        }
        let Some(script) = scraping.script(&addon) else {
            continue;
        };
        let settings = library()
            .map(|l| settings_of(&l, &addon.id))
            .unwrap_or_default();
        match super::runtime::stations(&script, &settings) {
            Ok(found) => radios.extend(found.into_iter().map(|r| (addon.id.clone(), r))),
            Err(e) => eprintln!("[add-on {}] stations: {e}", addon.id),
        }
    }
    Some(radios)
}
