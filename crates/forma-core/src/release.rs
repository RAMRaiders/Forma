//! What a ROM's file name tells of it: the kind of release and its version (No-Intro's
//! `(Beta 2)`, `(Proto)`, `(Unl)`, `(Rev 1)`, `(v1.1)`; GoodTools' `[h]`, `[p]`, `[T+Eng]`), its
//! regions (`(USA, Europe)`, `(U)`) and languages (`(En,Fr,De)`).

/// No-Intro's region words as the gamelist's region codes.
const REGIONS: &[(&str, &str)] = &[
    ("world", "wor"),
    ("usa", "us"),
    ("europe", "eu"),
    ("japan", "jp"),
    ("uk", "uk"),
    ("united kingdom", "uk"),
    ("france", "fr"),
    ("germany", "de"),
    ("spain", "es"),
    ("italy", "it"),
    ("netherlands", "nl"),
    ("sweden", "se"),
    ("brazil", "br"),
    ("korea", "kr"),
    ("australia", "au"),
    ("china", "cn"),
    ("russia", "ru"),
    ("portugal", "pt"),
    ("canada", "ca"),
    ("taiwan", "tw"),
    ("asia", "asi"),
    ("finland", "fi"),
    ("denmark", "dk"),
    ("norway", "no"),
    ("poland", "pl"),
    ("greece", "gr"),
    ("new zealand", "nz"),
];

/// GoodTools' one-letter regions (`(U)`, `(JU)`, `(UE)`) as the gamelist's codes.
const GOOD_TOOLS_REGIONS: &[(char, &str)] = &[
    ('W', "wor"),
    ('U', "us"),
    ('E', "eu"),
    ('J', "jp"),
    ('K', "kr"),
    ('F', "fr"),
    ('G', "de"),
    ('S', "es"),
    ('I', "it"),
    ('B', "br"),
    ('A', "au"),
    ('C', "cn"),
];

/// Language codes a file name may list, `(En,Fr,De)`.
const LANGUAGES: &[&str] = &[
    "en", "fr", "de", "es", "it", "ja", "pt", "nl", "sv", "ru", "ko", "zh", "pl", "da", "fi", "no",
    "cs", "hu", "el", "tr", "ar", "he", "ca",
];

/// The kinds a tag names, by its first word, lower case.
const KINDS: &[(&str, &str)] = &[
    ("alpha", "Alpha"),
    ("beta", "Beta"),
    ("proto", "Prototype"),
    ("prototype", "Prototype"),
    ("demo", "Demo"),
    ("tech demo", "Demo"),
    ("trial", "Demo"),
    ("preview", "Demo"),
    ("kiosk", "Demo"),
    ("sample", "Sample"),
    ("promo", "Promo"),
    ("debug", "Debug"),
    ("unl", "Unlicensed"),
    ("unlicensed", "Unlicensed"),
    ("pirate", "Pirate"),
    ("hack", "Hack"),
    ("homebrew", "Homebrew"),
    ("pd", "Homebrew"),
    ("aftermarket", "Aftermarket"),
];

/// A ROM's release, from its file name: its kinds (`Beta`, `Unlicensed`), none for a release as
/// sold; its version (`Rev 1`, `v1.1`), if tagged; its regions (`us,eu`) and languages
/// (`en,fr`), as a gamelist writes them, if tagged.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Release {
    pub kinds: Vec<String>,
    pub version: Option<String>,
    pub regions: Option<String>,
    pub languages: Option<String>,
}

/// The release a file's name tags (`path` relative or whole; only its name is read).
pub fn of(path: &str) -> Release {
    let name = path.rsplit(['/', '\\']).next().unwrap_or(path);
    let mut release = Release::default();
    let add = |kind: &str, release: &mut Release| {
        if !release.kinds.iter().any(|k| k == kind) {
            release.kinds.push(kind.to_owned());
        }
    };
    for (open, close) in [('(', ')'), ('[', ']')] {
        let mut rest = name;
        while let Some(start) = rest.find(open) {
            let Some(len) = rest[start..].find(close) else {
                break;
            };
            let tag = &rest[start + 1..start + len];
            rest = &rest[start + len..];
            if open == '[' {
                if let Some(kind) = good_tools(tag) {
                    add(kind, &mut release);
                }
                continue;
            }
            if release.regions.is_none() {
                release.regions = regions_of(tag);
                if release.regions.is_some() {
                    continue;
                }
            }
            if release.languages.is_none() {
                release.languages = languages_of(tag);
                if release.languages.is_some() {
                    continue;
                }
            }
            for part in tag.split(',').map(str::trim) {
                if let Some(kind) = kind_of(part) {
                    add(kind, &mut release);
                } else if release.version.is_none() {
                    release.version = version_of(part);
                }
            }
        }
    }
    release
}

/// `USA, Europe` as `us,eu`; GoodTools' `JU` as `jp,us`; none where any part is not a region.
fn regions_of(tag: &str) -> Option<String> {
    let words: Vec<String> = tag.split(',').map(|w| w.trim().to_lowercase()).collect();
    let named: Option<Vec<&str>> = words
        .iter()
        .map(|w| {
            REGIONS
                .iter()
                .find(|(name, _)| name == w)
                .map(|(_, code)| *code)
        })
        .collect();
    if let Some(codes) = named {
        return Some(codes.join(","));
    }
    let letters = tag.trim();
    if letters.is_empty() || letters.len() > 3 || letters.chars().any(|c| !c.is_ascii_uppercase()) {
        return None;
    }
    let codes: Option<Vec<&str>> = letters
        .chars()
        .map(|c| {
            GOOD_TOOLS_REGIONS
                .iter()
                .find(|(l, _)| *l == c)
                .map(|(_, code)| *code)
        })
        .collect();
    codes.map(|c| c.join(","))
}

/// `En,Fr,De` as `en,fr,de`; none where any part is not a language.
fn languages_of(tag: &str) -> Option<String> {
    let codes: Vec<String> = tag.split(',').map(|w| w.trim().to_lowercase()).collect();
    let all_known = codes.iter().all(|c| LANGUAGES.contains(&c.as_str()));
    // A single `En` reads as a language; GoodTools' `(E)` is a region, read before this.
    (all_known && !codes.is_empty()).then(|| codes.join(","))
}

/// `Beta 2` as `Beta`: a known first word or two, then at most a number.
fn kind_of(part: &str) -> Option<&'static str> {
    let lower = part.to_lowercase();
    KINDS.iter().find_map(|(word, kind)| {
        let after = lower.strip_prefix(word)?;
        let numbered = after.is_empty()
            || after.starts_with(' ') && after.trim().chars().all(|c| c.is_ascii_alphanumeric());
        numbered.then_some(*kind)
    })
}

/// `Rev 1`, `Rev A`, `REV01`, `v1.1`, `V1.0a`, `PRG1` as a version; anything else, none.
fn version_of(part: &str) -> Option<String> {
    let lower = part.to_lowercase();
    if let Some(rev) = lower.strip_prefix("rev").map(str::trim)
        && !rev.is_empty()
        && rev.len() <= 3
        && rev.chars().all(|c| c.is_ascii_alphanumeric())
    {
        return Some(format!("Rev {}", rev.to_uppercase()));
    }
    if let Some(number) = lower.strip_prefix('v') {
        let mut chars = number.chars();
        if chars.next().is_some_and(|c| c.is_ascii_digit())
            && number
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || c == '.')
        {
            return Some(format!("v{number}"));
        }
    }
    if let Some(number) = lower.strip_prefix("prg")
        && !number.is_empty()
        && number.chars().all(|c| c.is_ascii_digit())
    {
        return Some(format!("PRG{number}"));
    }
    None
}

/// GoodTools' marks: `[h1C]` a hack, `[p1]` a pirate, `[T+Eng]` a translation, `[b2]` a bad dump.
fn good_tools(tag: &str) -> Option<&'static str> {
    if tag.starts_with("T+") || tag.starts_with("T-") {
        return Some("Translation");
    }
    let mut chars = tag.chars();
    let first = chars.next()?;
    if !chars.all(|c| c.is_ascii_alphanumeric() || c == ' ') {
        return None;
    }
    match first {
        'h' => Some("Hack"),
        'p' => Some("Pirate"),
        'b' => Some("Bad dump"),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::{Release, of};

    fn release(kinds: &[&str], version: Option<&str>) -> Release {
        let mut release = of("");
        release.kinds = kinds.iter().map(|k| (*k).to_owned()).collect();
        release.version = version.map(str::to_owned);
        release
    }

    fn kinds_and_version(path: &str) -> Release {
        let mut release = of(path);
        release.regions = None;
        release.languages = None;
        release
    }

    #[test]
    fn regions_and_languages() {
        let smb = of("Super Mario Bros. (World).nes");
        assert_eq!(smb.regions.as_deref(), Some("wor"));
        let both = of("Sonic (USA, Europe) (En,Fr,De) (Rev 1).md");
        assert_eq!(both.regions.as_deref(), Some("us,eu"));
        assert_eq!(both.languages.as_deref(), Some("en,fr,de"));
        assert_eq!(both.version.as_deref(), Some("Rev 1"));
        assert_eq!(of("Contra (JU) [!].nes").regions.as_deref(), Some("jp,us"));
        assert_eq!(of("Contra (U) [h1].nes").regions.as_deref(), Some("us"));
        assert_eq!(of("sf2.zip"), release(&[], None));
        assert_eq!(of("Mario (Beta).nes").regions, None);
    }

    #[test]
    fn no_intro_tags() {
        assert_eq!(
            kinds_and_version("./Super Mario Bros. (World).nes"),
            release(&[], None)
        );
        assert_eq!(
            kinds_and_version("Sonic (USA) (Rev 1).md"),
            release(&[], Some("Rev 1"))
        );
        assert_eq!(
            kinds_and_version("Zelda (Japan) (Beta 2).nes"),
            release(&["Beta"], None)
        );
        assert_eq!(
            kinds_and_version("Star Fox 2 (Japan) (Proto).sfc"),
            release(&["Prototype"], None)
        );
        assert_eq!(
            kinds_and_version("Action 52 (USA) (Unl).nes"),
            release(&["Unlicensed"], None)
        );
        assert_eq!(
            kinds_and_version("roms/Game (Europe) (v1.1) (Demo) (Unl).gba"),
            release(&["Demo", "Unlicensed"], Some("v1.1"))
        );
        assert_eq!(
            kinds_and_version("Doom (USA) (Rev A).32x"),
            release(&[], Some("Rev A"))
        );
    }

    #[test]
    fn good_tools_marks() {
        assert_eq!(
            kinds_and_version("Contra (U) [h1].nes"),
            release(&["Hack"], None)
        );
        assert_eq!(
            kinds_and_version("Fire Emblem (J) [T+Eng1.0].nes"),
            release(&["Translation"], None)
        );
        assert_eq!(
            kinds_and_version("Mario (U) (PRG1) [!].nes"),
            release(&[], Some("PRG1"))
        );
        assert_eq!(
            kinds_and_version("Sonic (W) (REV01) [b1].md"),
            release(&["Bad dump"], Some("Rev 01"))
        );
    }

    #[test]
    fn words_that_only_look_like_tags_are_not() {
        assert_eq!(
            kinds_and_version("Demolition Man (USA).md"),
            release(&[], None)
        );
        assert_eq!(
            kinds_and_version("Mario (Beta Version Of Something Else).nes"),
            release(&[], None)
        );
        assert_eq!(
            kinds_and_version("Revenge (USA) (Revolution).nes"),
            release(&[], None)
        );
        assert_eq!(kinds_and_version("sf2.zip"), release(&[], None));
    }
}
