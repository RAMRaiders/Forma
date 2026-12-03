//! Forma add-ons (`forma.addons` in the SDK): the ones installed, turning them on and off,
//! removing them, and installing or updating them from the catalogue (its `addons` list). The
//! service is `forma_core::addons::service`, shared with the Godot UI; this is the app's glue.
//! A scraper add-on's settings are its credentials in the scraper.

use forma_core::addons::service::{self, AddonCatalogue, AddonInfo};
use forma_core::net::Fetched;
use forma_core::themes::catalogue::{self, DEFAULT_CATALOGUE_URL};
use tauri::{AppHandle, Runtime};

use crate::api::ApiResult;
use crate::catalogue::{cached, catalogue_url};
use crate::commands::off_thread;
use crate::permissions;
use crate::shell::Caller;
use crate::state::AppState;

fn list(state: &AppState) -> ApiResult<Vec<AddonInfo>> {
    let catalogue = cached(state);
    Ok(service::list(
        &state.paths,
        &state.library(),
        catalogue.as_ref(),
    )?)
}

#[tauri::command]
pub async fn addons_list<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
) -> ApiResult<Vec<AddonInfo>> {
    off_thread(app, move |state| {
        caller.require(state, permissions::ADDONS_MANAGE)?;
        list(state)
    })
    .await
}

#[tauri::command]
pub async fn addons_set_enabled<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: String,
    enabled: bool,
) -> ApiResult<Vec<AddonInfo>> {
    off_thread(app, move |state| {
        caller.require(state, permissions::ADDONS_MANAGE)?;
        service::set_enabled(
            &state.scraper,
            &state.paths,
            &mut state.library(),
            &id,
            enabled,
        )?;
        list(state)
    })
    .await
}

#[tauri::command]
pub async fn addons_remove<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: String,
) -> ApiResult<()> {
    off_thread(app, move |state| {
        caller.require(state, permissions::ADDONS_MANAGE)?;
        Ok(service::remove(&state.scraper, &state.paths, &id)?)
    })
    .await
}

/// The catalogue's add-ons, with what is installed: fetched at most every few hours.
#[tauri::command]
pub async fn addons_catalogue<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
) -> ApiResult<Fetched<AddonCatalogue>> {
    off_thread(app, move |state| {
        caller.require(state, permissions::ADDONS_MANAGE)?;
        let fetched =
            catalogue::fetch_catalogue(&*state.http, &state.http_cache(), &catalogue_url(state))?;
        Ok(Fetched {
            data: service::catalogue(&fetched.data, &state.paths),
            stale: fetched.stale,
            fetched_at: fetched.fetched_at,
        })
    })
    .await
}

/// Installs or updates an add-on from the catalogue. Resolves once it is in place.
#[tauri::command]
pub async fn addons_install<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: String,
) -> ApiResult<AddonInfo> {
    off_thread(app, move |state| {
        caller.require(state, permissions::ADDONS_MANAGE)?;
        let url = catalogue_url(state);
        let fetched = catalogue::fetch_catalogue(&*state.http, &state.http_cache(), &url)?;
        Ok(service::install(
            &state.scraper,
            &*state.http,
            &state.paths,
            &state.library(),
            &fetched.data,
            &id,
            url == DEFAULT_CATALOGUE_URL,
        )?)
    })
    .await
}

/// Sets (or, with no value, clears) one of an add-on's settings.
#[tauri::command]
pub async fn addons_set_setting<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: String,
    key: String,
    value: Option<String>,
) -> ApiResult<Vec<AddonInfo>> {
    off_thread(app, move |state| {
        caller.require(state, permissions::ADDONS_MANAGE)?;
        service::set_setting(
            &state.scraper,
            &state.paths,
            &mut state.library(),
            &id,
            &key,
            value.as_deref(),
        )?;
        list(state)
    })
    .await
}

/// One of a `menu` add-on's pages: `page({ path })` → `{ title?, rows }`, drawn by Forma.
#[tauri::command]
pub async fn addons_page<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: String,
    path: Vec<String>,
) -> ApiResult<serde_json::Value> {
    off_thread(app, move |state| {
        caller.require(state, permissions::ADDONS_MANAGE)?;
        Ok(service::page(
            &state.scraper,
            &state.paths,
            || Ok(state.library()),
            &id,
            &path,
        )?)
    })
    .await
}

/// What a row of a page asked for: `action(id, input)` → `{ notify?, open?, back? }`.
#[tauri::command]
pub async fn addons_action<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: String,
    action: String,
    input: Option<serde_json::Value>,
) -> ApiResult<serde_json::Value> {
    off_thread(app, move |state| {
        caller.require(state, permissions::ADDONS_MANAGE)?;
        Ok(service::action(
            &state.scraper,
            &state.paths,
            || Ok(state.library()),
            &id,
            &action,
            input.unwrap_or(serde_json::Value::Null),
        )?)
    })
    .await
}

/// Fetches the music add-ons' stations again, if they changed, into the music library.
pub fn refresh_radios(state: &AppState) {
    if let Some(radios) = service::stations(&state.scraper, &state.paths, || Ok(state.library())) {
        state.music.library().set_addon_radios(radios);
    }
}
