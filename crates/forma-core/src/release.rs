//! What kind of release a ROM is, and its version, as its file name tags them: No-Intro's
//! `(Beta 2)`, `(Proto)`, `(Unl)`, `(Rev 1)`, `(v1.1)`; GoodTools' `[h]`, `[p]`, `[T+Eng]`.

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
/// sold; its version (`Rev 1`, `v1.1`), if tagged.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Release {
    pub kinds: Vec<String>,
    pub version: Option<String>,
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
        Release {
            kinds: kinds.iter().map(|k| (*k).to_owned()).collect(),
            version: version.map(str::to_owned),
        }
    }

    #[test]
    fn no_intro_tags() {
        assert_eq!(of("./Super Mario Bros. (World).nes"), release(&[], None));
        assert_eq!(of("Sonic (USA) (Rev 1).md"), release(&[], Some("Rev 1")));
        assert_eq!(of("Zelda (Japan) (Beta 2).nes"), release(&["Beta"], None));
        assert_eq!(
            of("Star Fox 2 (Japan) (Proto).sfc"),
            release(&["Prototype"], None)
        );
        assert_eq!(
            of("Action 52 (USA) (Unl).nes"),
            release(&["Unlicensed"], None)
        );
        assert_eq!(
            of("roms/Game (Europe) (v1.1) (Demo) (Unl).gba"),
            release(&["Demo", "Unlicensed"], Some("v1.1"))
        );
        assert_eq!(of("Doom (USA) (Rev A).32x"), release(&[], Some("Rev A")));
    }

    #[test]
    fn good_tools_marks() {
        assert_eq!(of("Contra (U) [h1].nes"), release(&["Hack"], None));
        assert_eq!(
            of("Fire Emblem (J) [T+Eng1.0].nes"),
            release(&["Translation"], None)
        );
        assert_eq!(of("Mario (U) (PRG1) [!].nes"), release(&[], Some("PRG1")));
        assert_eq!(
            of("Sonic (W) (REV01) [b1].md"),
            release(&["Bad dump"], Some("Rev 01"))
        );
    }

    #[test]
    fn words_that_only_look_like_tags_are_not() {
        assert_eq!(of("Demolition Man (USA).md"), release(&[], None));
        assert_eq!(
            of("Mario (Beta Version Of Something Else).nes"),
            release(&[], None)
        );
        assert_eq!(of("Revenge (USA) (Revolution).nes"), release(&[], None));
        assert_eq!(of("sf2.zip"), release(&[], None));
    }
}
