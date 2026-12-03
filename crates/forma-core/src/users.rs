//! Entering as another user (#301): what is each user's alone outside the library swapped in.
//! That is their RetroAchievements and netplay accounts in `batocera.conf`, Forma's own
//! RetroAchievements settings, and their saves folder over `saves/` ([`UserSaves`]). Both UIs
//! enter through [`switch`]; who may enter (a PIN, no game running) is theirs to check first.

use crate::batocera::{ACCOUNT_KEYS, BatoceraSettings};
use crate::error::Result;
use crate::library::Library;
use crate::net::achievements;
use crate::saves::UserSaves;

/// Forma's own settings that are each user's: their RetroAchievements account, for the
/// profile and the games' achievements Forma shows.
pub const OWN_SETTINGS: [&str; 2] = [
    achievements::USERNAME_SETTING,
    achievements::API_KEY_SETTING,
];

/// How a user's copy of an account or setting is kept among their settings.
const OWN_PREFIX: &str = "own.";

/// User `to` in, in place of `from`: `from`'s accounts kept as theirs, `to`'s put in place
/// (none for one who has not set them), `to`'s saves folder mounted, then the library entered.
/// `batocera` and `saves` are `None` off Batocera, where there is nothing of theirs to swap. If
/// the saves cannot be swapped, `from` stays in, with their own accounts.
pub fn switch(
    library: &mut Library,
    batocera: Option<&BatoceraSettings>,
    saves: Option<&UserSaves>,
    from: i64,
    to: i64,
) -> Result<()> {
    if from == to {
        return Ok(());
    }
    if let Some(batocera) = batocera {
        keep_accounts(library, batocera, from)?;
        put_accounts(library, batocera, to)?;
    }
    if let Some(saves) = saves
        && let Err(e) = saves.switch(to)
    {
        if let Some(batocera) = batocera {
            let _ = put_accounts(library, batocera, from);
        }
        return Err(e);
    }
    library.enter(to)
}

/// The accounts of the user leaving, kept as theirs.
fn keep_accounts(library: &mut Library, batocera: &BatoceraSettings, user: i64) -> Result<()> {
    for (key, value) in batocera.accounts() {
        library.set_user_setting(
            user,
            &format!("{OWN_PREFIX}{key}"),
            Some(value.as_str()).filter(|v| !v.is_empty()),
        )?;
    }
    for key in OWN_SETTINGS {
        let value = library.setting(key)?;
        library.set_user_setting(user, &format!("{OWN_PREFIX}{key}"), value.as_deref())?;
    }
    Ok(())
}

/// The accounts of the user entering, in place.
fn put_accounts(library: &mut Library, batocera: &BatoceraSettings, user: i64) -> Result<()> {
    let mut accounts = Vec::new();
    for key in ACCOUNT_KEYS {
        if let Some(value) = library.user_setting(user, &format!("{OWN_PREFIX}{key}"))? {
            accounts.push((key, value));
        }
    }
    for key in OWN_SETTINGS {
        let value = library.user_setting(user, &format!("{OWN_PREFIX}{key}"))?;
        library.set_setting(key, value.as_deref())?;
    }
    let pairs: Vec<(&str, &str)> = accounts.iter().map(|(k, v)| (*k, v.as_str())).collect();
    batocera.set_accounts(&pairs)
}
