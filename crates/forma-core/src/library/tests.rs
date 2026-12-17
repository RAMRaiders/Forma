use std::path::Path;

use super::*;
use crate::test_support::{fixture_copy, fixture_paths};

fn refreshed() -> (Library, RefreshReport) {
    let mut lib = Library::open_in_memory().unwrap();
    let report = lib.refresh(&fixture_paths()).unwrap();
    (lib, report)
}

fn by_name<'a>(games: &'a [Game], name: &str) -> &'a Game {
    games
        .iter()
        .find(|g| g.name == name)
        .unwrap_or_else(|| panic!("no game named {name}"))
}

#[test]
fn indexes_the_fixture_library() {
    let (lib, report) = refreshed();
    assert_eq!(report.systems, 5);
    assert_eq!(report.games, 10);
    assert_eq!(report.added, 10);
    assert_eq!(report.gamelists_imported, 3);

    let systems: Vec<String> = lib.systems().unwrap().into_iter().map(|s| s.name).collect();
    assert_eq!(systems, ["nes", "snes", "megadrive", "psx", "homebrew"]);
}

#[test]
fn reports_what_it_skipped() {
    let (_, report) = refreshed();
    let messages: Vec<&str> = report.warnings.iter().map(|w| w.message.as_str()).collect();
    assert!(
        messages.iter().any(|m| m.contains("no <path>")),
        "{messages:?}"
    );
    assert!(
        messages.iter().any(|m| m.contains("not on disk")),
        "{messages:?}"
    );
    assert!(
        messages
            .iter()
            .any(|m| m.contains("entries before it were kept")),
        "{messages:?}"
    );
}

#[test]
fn applies_gamelist_metadata_and_media() {
    let (lib, _) = refreshed();
    let nes = lib.games("nes").unwrap();
    let mario = by_name(&nes, "Super Mario Bros.");
    assert_eq!(mario.release_date.as_deref(), Some("1985-09-13"));
    assert_eq!(mario.players.as_deref(), Some("1-2"));
    assert!(mario.favorite);
    assert_eq!(mario.play_count, 12);
    assert_eq!(mario.ra_game_id, Some(1446));
    assert!(mario.media["image"].ends_with("images/Super Mario Bros. (World)-image.png"));
    assert!(mario.media.contains_key("video"));
}

#[test]
fn media_file_is_the_games_own_row() {
    let (lib, _) = refreshed();
    let mario = by_name(&lib.games("nes").unwrap(), "Super Mario Bros.").clone();
    for (kind, path) in &mario.media {
        assert_eq!(lib.media_file(mario.id, kind).unwrap().as_ref(), Some(path));
    }
    assert_eq!(lib.media_file(mario.id, "nonsense").unwrap(), None);
    assert_eq!(lib.media_file(i64::MAX, "image").unwrap(), None);
}

#[test]
fn a_game_without_metadata_is_named_after_its_file() {
    let (lib, _) = refreshed();
    let nes = lib.games("nes").unwrap();
    by_name(&nes, "Homebrew Demo");
    // Truncated snes gamelist: Chrono Trigger's entry was cut, so it falls back to the file name.
    by_name(&lib.games("snes").unwrap(), "Chrono Trigger (USA)");
    // No gamelist at all.
    assert_eq!(lib.games("megadrive").unwrap().len(), 2);
}

#[test]
fn hidden_games_are_not_listed() {
    let (lib, _) = refreshed();
    let nes = lib.games("nes").unwrap();
    assert!(nes.iter().all(|g| g.name != "Tom & Jerry"));
    assert_eq!(lib.systems().unwrap()[0].game_count, 3);
}

#[test]
fn system_counts_come_from_the_index_alone() {
    let (lib, _) = refreshed();
    let sql = lib
        .conn
        .prepare_cached(SYSTEMS_SQL)
        .unwrap()
        .expanded_sql()
        .unwrap();
    let plan: Vec<String> = lib
        .conn
        .prepare(&format!("EXPLAIN QUERY PLAN {sql}"))
        .unwrap()
        .query_map([], |r| r.get(3))
        .unwrap()
        .collect::<rusqlite::Result<_>>()
        .unwrap();
    assert!(
        plan.iter()
            .any(|p| p.contains("COVERING INDEX game_visible")),
        "{plan:?}"
    );
}

#[test]
fn search_matches_prefixes_and_ignores_accents() {
    let (lib, _) = refreshed();
    let names = |q: &str| -> Vec<String> {
        lib.search(q, 10)
            .unwrap()
            .into_iter()
            .map(|g| g.name)
            .collect()
    };
    assert_eq!(names("super mar"), ["Super Mario Bros."]);
    assert_eq!(names("cafe"), ["Super Mario Bros."]); // description says "Café"
    assert_eq!(names("square"), ["Final Fantasy VII"]); // developer
    assert!(names("  ").is_empty());
    assert!(names("\"unbalanced").is_empty());
}

#[test]
fn a_second_refresh_skips_unchanged_gamelists() {
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&fixture_paths()).unwrap();
    let report = lib.refresh(&fixture_paths()).unwrap();
    assert_eq!(report.added, 0);
    assert_eq!(report.gamelists_imported, 0);
    assert_eq!(report.gamelists_unchanged, 3);
}

#[test]
fn the_users_favourite_survives_a_gamelist_reimport() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    let mario = by_name(&lib.games("nes").unwrap(), "Super Mario Bros.").id;

    lib.set_favorite(mario, false).unwrap();
    assert!(!lib.game(mario).unwrap().unwrap().favorite);

    // A scraper rewrites the gamelist, still saying favorite=true.
    let gamelist = paths.roms().join("nes/gamelist.xml");
    let xml = std::fs::read_to_string(&gamelist).unwrap();
    std::fs::write(
        &gamelist,
        xml.replace("Super Mario Bros.</name>", "SMB</name>"),
    )
    .unwrap();
    let report = lib.refresh(&paths).unwrap();
    assert!(report.gamelists_imported >= 1);

    let game = lib.game(mario).unwrap().unwrap();
    assert_eq!(game.name, "SMB", "the new gamelist was imported");
    assert!(!game.favorite, "but the user's choice still wins");
}

#[test]
fn write_back_is_off_until_turned_on_then_reaches_the_gamelist() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    let gamelist = paths.roms().join("nes/gamelist.xml");
    let before = std::fs::read_to_string(&gamelist).unwrap();
    let mario = by_name(&lib.games("nes").unwrap(), "Super Mario Bros.").id;

    lib.set_favorite(mario, false).unwrap();
    assert!(!lib.write_back_to_gamelist(&paths, mario).unwrap());
    assert_eq!(std::fs::read_to_string(&gamelist).unwrap(), before);

    lib.set_setting(GAMELIST_WRITE_BACK_SETTING, Some("true"))
        .unwrap();
    lib.record_play(mario, SystemTime::UNIX_EPOCH, Duration::from_secs(60))
        .unwrap();
    assert!(lib.write_back_to_gamelist(&paths, mario).unwrap());
    let after = std::fs::read_to_string(&gamelist).unwrap();
    assert!(!after.contains("<favorite>"), "{after}");
    assert!(after.contains("<playcount>13</playcount>"));
    assert!(after.contains("<lastplayed>19700101T000000</lastplayed>"));
    assert!(after.contains("<someFutureTag>kept, not understood</someFutureTag>"));

    // The watcher's re-import reads back what was written; nothing is written again.
    lib.refresh(&paths).unwrap();
    let game = lib.game(mario).unwrap().unwrap();
    assert!(!game.favorite);
    assert_eq!(game.play_count, 13);
    assert!(!lib.write_back_to_gamelist(&paths, mario).unwrap());
}

#[test]
fn a_missing_file_keeps_its_row_and_comes_back_with_its_data() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    let zelda = by_name(&lib.games("nes").unwrap(), "The Legend of Zelda").id;
    lib.set_favorite(zelda, true).unwrap();

    let rom = paths.roms().join("nes/The Legend of Zelda (USA).nes");
    std::fs::rename(&rom, rom.with_extension("bak")).unwrap();
    let report = lib.refresh(&paths).unwrap();
    assert_eq!(report.missing, 1);
    assert!(lib.games("nes").unwrap().iter().all(|g| g.id != zelda));

    std::fs::rename(rom.with_extension("bak"), &rom).unwrap();
    lib.refresh(&paths).unwrap();
    let back = lib.game(zelda).unwrap().unwrap();
    assert!(back.favorite);
}

#[test]
fn a_game_moved_to_another_folder_keeps_its_row_and_data() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    let zelda = by_name(&lib.games("nes").unwrap(), "The Legend of Zelda").id;
    lib.set_favorite(zelda, true).unwrap();

    let nes = paths.roms().join("nes");
    std::fs::create_dir(nes.join("sub")).unwrap();
    let file = "The Legend of Zelda (USA).nes";
    std::fs::rename(nes.join(file), nes.join("sub").join(file)).unwrap();
    let report = lib.refresh(&paths).unwrap();
    assert_eq!((report.moved, report.added, report.missing), (1, 0, 0));
    let moved = lib.game(zelda).unwrap().unwrap();
    assert_eq!(moved.path, format!("sub/{file}"));
    assert!(moved.favorite);
    // The gamelist still describes it by its old path.
    assert_eq!(moved.name, "The Legend of Zelda");

    // And back to the root.
    std::fs::rename(nes.join("sub").join(file), nes.join(file)).unwrap();
    let report = lib.refresh(&paths).unwrap();
    assert_eq!((report.moved, report.added), (1, 0));
    assert_eq!(lib.game(zelda).unwrap().unwrap().path, file);
}

#[test]
fn two_copies_of_a_gone_game_are_both_new() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    let nes = paths.roms().join("nes");
    let file = "The Legend of Zelda (USA).nes";
    for dir in ["a", "b"] {
        std::fs::create_dir(nes.join(dir)).unwrap();
        std::fs::copy(nes.join(file), nes.join(dir).join(file)).unwrap();
    }
    std::fs::remove_file(nes.join(file)).unwrap();
    let report = lib.refresh(&paths).unwrap();
    assert_eq!((report.moved, report.added, report.missing), (0, 2, 1));
}

#[test]
fn a_new_rom_picks_up_an_existing_gamelist_entry() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    // The gamelist already lists "Deleted Game (USA).nes"; now the file appears.
    std::fs::write(paths.roms().join("nes/Deleted Game (USA).nes"), b"").unwrap();
    lib.refresh(&paths).unwrap();
    by_name(&lib.games("nes").unwrap(), "Listed but not on disk");
}

#[test]
fn a_removed_system_takes_its_games_with_it() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    std::fs::remove_file(paths.systems_overlay_dir().join("es_systems_custom.cfg")).unwrap();
    lib.refresh(&paths).unwrap();
    assert!(lib.systems().unwrap().iter().all(|s| s.name != "homebrew"));
    assert!(lib.games("homebrew").unwrap().is_empty());
}

#[test]
fn reopens_a_database_on_disk_and_refuses_a_newer_schema() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("nested/library.db");
    {
        let mut lib = Library::open(&path).unwrap();
        lib.refresh(&fixture_paths()).unwrap();
    }
    let lib = Library::open(&path).unwrap();
    assert_eq!(lib.games("nes").unwrap().len(), 3);
    drop(lib);

    let conn = Connection::open(&path).unwrap();
    conn.pragma_update(None, "user_version", 99).unwrap();
    drop(conn);
    assert!(matches!(Library::open(&path), Err(Error::Parse { .. })));
}

#[test]
fn a_library_from_before_the_new_tags_reads_its_gamelists_again_once() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("library.db");
    {
        let mut lib = Library::open(&path).unwrap();
        let report = lib.refresh(&fixture_paths()).unwrap();
        assert_eq!(report.gamelists_imported, 3);
    }
    // As a database from before the last four migrations was left (they add a column and
    // tables, so those are taken away too, as they were).
    let conn = Connection::open(&path).unwrap();
    conn.execute_batch(
        "ALTER TABLE game DROP COLUMN kid_game; ALTER TABLE game DROP COLUMN age_rating; DROP TABLE game_dump; DROP TABLE game_disc;
         DROP TABLE ra_progress; DROP TABLE launchbox_match; DROP TABLE user_field; DROP TABLE user_setting; DROP TABLE user;",
    )
    .unwrap();
    conn.pragma_update(None, "user_version", 8).unwrap();
    drop(conn);

    let mut lib = Library::open(&path).unwrap();
    let report = lib.refresh(&fixture_paths()).unwrap();
    assert_eq!(report.gamelists_imported, 3, "read again after the upgrade");
    let report = lib.refresh(&fixture_paths()).unwrap();
    assert_eq!(report.gamelists_unchanged, 3, "and only once");
}

#[test]
fn helpers() {
    assert_eq!(players_max("1-2"), Some(2));
    assert_eq!(players_max("2+"), Some(2));
    assert_eq!(players_max("one"), None);
    assert_eq!(default_name("sub/Game (USA).nes"), "Game (USA)");
    assert_eq!(default_name(&Path::new("x").to_string_lossy()), "x");
}

#[test]
fn search_follows_renames_new_games_and_deletions() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    let hits = |lib: &Library, q: &str| lib.search(q, 10).unwrap().len();

    // Renamed by a scraper: the old name stops matching, the new one starts.
    let gamelist = paths.roms().join("nes/gamelist.xml");
    let xml = std::fs::read_to_string(&gamelist).unwrap();
    std::fs::write(
        &gamelist,
        xml.replace("The Legend of Zelda</name>", "Hyrule Saga</name>"),
    )
    .unwrap();
    lib.refresh(&paths).unwrap();
    assert_eq!(hits(&lib, "zelda"), 0);
    assert_eq!(hits(&lib, "hyrule saga"), 1);

    // A new file is searchable straight away, under its file name.
    std::fs::write(paths.roms().join("megadrive/Ecco the Dolphin.md"), b"").unwrap();
    lib.refresh(&paths).unwrap();
    assert_eq!(hits(&lib, "ecco"), 1);

    // A removed system's games leave the index, so a reused rowid cannot match them.
    std::fs::remove_file(paths.systems_overlay_dir().join("es_systems_custom.cfg")).unwrap();
    lib.refresh(&paths).unwrap();
    assert_eq!(hits(&lib, "alter ego"), 0);
    let raw: i64 = lib
        .conn
        .query_row(
            "SELECT COUNT(*) FROM game_fts WHERE game_fts MATCH 'alter'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(raw, 0);
}

#[test]
fn a_favourite_change_does_not_touch_the_search_index() {
    let (mut lib, _) = refreshed();
    let mario = lib.search("mario", 1).unwrap()[0].id;
    lib.set_favorite(mario, false).unwrap();
    assert_eq!(lib.search("mario", 10).unwrap().len(), 1);
}

#[test]
fn reports_which_systems_changed() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    let first = lib.refresh(&paths).unwrap();
    assert_eq!(first.changed_systems.len(), 5);

    assert!(lib.refresh(&paths).unwrap().changed_systems.is_empty());

    let rom = paths.roms().join("megadrive/Streets of Rage 2 (USA).md");
    std::fs::remove_file(&rom).unwrap();
    assert_eq!(lib.refresh(&paths).unwrap().changed_systems, ["megadrive"]);
    // Still missing: not a new change.
    assert!(lib.refresh(&paths).unwrap().changed_systems.is_empty());
    std::fs::write(&rom, b"").unwrap();
    assert_eq!(lib.refresh(&paths).unwrap().changed_systems, ["megadrive"]);
}

#[test]
fn a_gamelist_written_is_no_change_of_files() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    assert_eq!(lib.refresh(&paths).unwrap().files_changed.len(), 5);

    // A scraper at work: the gamelist rewritten, the files as they were.
    let gamelist = paths.roms().join("nes/gamelist.xml");
    let text = std::fs::read_to_string(&gamelist).unwrap();
    std::fs::write(
        &gamelist,
        text.replace("<name>The Legend of Zelda</name>", "<name>Zelda</name>"),
    )
    .unwrap();
    let report = lib.refresh(&paths).unwrap();
    assert_eq!(report.changed_systems, ["nes"]);
    assert!(report.files_changed.is_empty());
    assert!(
        lib.search("zelda", 5)
            .unwrap()
            .iter()
            .any(|g| g.name == "Zelda")
    );

    // Written again with nothing new in it: nothing to show again.
    let text = std::fs::read_to_string(&gamelist).unwrap();
    std::fs::write(
        &gamelist,
        text.replace("</gameList>", "<!-- again --></gameList>"),
    )
    .unwrap();
    assert!(lib.refresh(&paths).unwrap().changed_systems.is_empty());

    // A file rewritten in place (a copy over it, still growing) is.
    let rom = paths.roms().join("megadrive/Streets of Rage 2 (USA).md");
    std::fs::write(&rom, b"a longer file than before").unwrap();
    assert_eq!(lib.refresh(&paths).unwrap().files_changed, ["megadrive"]);
    assert!(lib.refresh(&paths).unwrap().files_changed.is_empty());
}

#[test]
fn refresh_systems_scans_only_the_named_ones() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    std::fs::write(paths.roms().join("nes/New.nes"), b"").unwrap();
    std::fs::write(paths.roms().join("megadrive/New.md"), b"").unwrap();

    let report = lib
        .refresh_systems(&paths, &["megadrive".to_owned()])
        .unwrap();
    assert_eq!(report.systems, 1);
    assert_eq!(report.changed_systems, ["megadrive"]);
    assert_eq!(lib.games("nes").unwrap().len(), 3, "nes was not scanned");
    assert_eq!(lib.games("megadrive").unwrap().len(), 3);
}

fn drop_import(paths: &crate::paths::Paths, name: &str, body: &str) {
    std::fs::create_dir_all(paths.import_dir()).unwrap();
    std::fs::write(paths.import_dir().join(name), body).unwrap();
}

const HEADER: &str = r#"{"format":"romdex-import","formatVersion":1,"source":"test"}"#;

#[test]
fn imports_metadata_hashes_and_ra_ids_and_reports_what_it_skipped() {
    let (_dir, paths) = fixture_copy();
    let sample = std::fs::read_to_string(
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/import/retroworker.jsonl"),
    )
    .unwrap();
    drop_import(&paths, "retroworker.jsonl", &sample);
    let mut lib = Library::open_in_memory().unwrap();
    let report = lib.refresh(&paths).unwrap();
    assert_eq!((report.imports_applied, report.import_records), (1, 3));

    let sonic = by_name(&lib.games("megadrive").unwrap(), "Sonic the Hedgehog").clone();
    assert_eq!(
        sonic.genre.as_deref(),
        Some("Platform"),
        "a system with no gamelist"
    );
    assert_eq!(sonic.ra_game_id, Some(1));
    let zelda = by_name(&lib.games("nes").unwrap(), "The Legend of Zelda").clone();
    assert_eq!(zelda.ra_game_id, Some(1447));
    assert_eq!(
        zelda.rating,
        Some(0.85),
        "fields the import does not set keep the gamelist's"
    );
    assert!(zelda.media["marquee"].ends_with("nes/images/zelda-marquee.png"));

    let messages: Vec<&str> = report.warnings.iter().map(|w| w.message.as_str()).collect();
    assert!(
        messages
            .iter()
            .any(|m| m.contains("not in the library yet")),
        "{messages:?}"
    );
    assert!(
        messages.iter().any(|m| m.starts_with("line 4:")),
        "{messages:?}"
    );

    let again = lib.refresh(&paths).unwrap();
    assert_eq!(again.imports_applied, 0, "unchanged files are not re-read");
}

#[test]
fn an_import_outranks_the_gamelist_and_the_user_outranks_both() {
    let (_dir, paths) = fixture_copy();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    let mario = by_name(&lib.games("nes").unwrap(), "Super Mario Bros.").id;
    lib.set_favorite(mario, false).unwrap();

    drop_import(
        &paths,
        "a.jsonl",
        &format!(
            "{HEADER}\n{}",
            r#"{"system":"nes","path":"./Super Mario Bros. (World).nes","metadata":{"name":"SMB (imported)","genre":"Action","ageRating":"ESRB:E"}}"#
        ),
    );
    let report = lib.refresh(&paths).unwrap();
    assert_eq!(report.changed_systems, ["nes"]);
    let game = lib.game(mario).unwrap().unwrap();
    assert_eq!(game.name, "SMB (imported)");
    assert_eq!(game.genre.as_deref(), Some("Action"));
    assert_eq!(
        game.developer.as_deref(),
        Some("Nintendo"),
        "gamelist shows through"
    );
    assert_eq!(game.region.as_deref(), Some("wor"));
    assert_eq!(game.lang.as_deref(), Some("en"));
    assert_eq!(game.age_rating.as_deref(), Some("ESRB:E"));
    assert!(
        !game.favorite,
        "the user's choice still wins over the gamelist's favorite"
    );

    // A later file wins where two set the same field.
    drop_import(
        &paths,
        "b.jsonl",
        &format!(
            "{HEADER}\n{}",
            r#"{"system":"nes","path":"Super Mario Bros. (World).nes","metadata":{"genre":"Platform"}}"#
        ),
    );
    lib.refresh(&paths).unwrap();
    let game = lib.game(mario).unwrap().unwrap();
    assert_eq!(
        (game.name.as_str(), game.genre.as_deref()),
        ("SMB (imported)", Some("Platform"))
    );

    // Remove the files: the gamelist's values are back.
    std::fs::remove_file(paths.import_dir().join("a.jsonl")).unwrap();
    std::fs::remove_file(paths.import_dir().join("b.jsonl")).unwrap();
    lib.refresh(&paths).unwrap();
    let game = lib.game(mario).unwrap().unwrap();
    assert_eq!(
        (game.name.as_str(), game.genre.as_deref()),
        ("Super Mario Bros.", Some("Platform"))
    );
    assert_eq!(
        lib.search("imported", 5).unwrap().len(),
        0,
        "the search index followed"
    );
}

#[test]
fn a_record_waits_for_its_file_to_appear() {
    let (_dir, paths) = fixture_copy();
    drop_import(
        &paths,
        "a.jsonl",
        &format!(
            "{HEADER}\n{}",
            r#"{"system":"nes","path":"Later (USA).nes","metadata":{"name":"Arrived Later"}}"#
        ),
    );
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    std::fs::write(paths.roms().join("nes/Later (USA).nes"), b"").unwrap();
    let report = lib.refresh(&paths).unwrap();
    assert_eq!(report.import_records, 1);
    by_name(&lib.games("nes").unwrap(), "Arrived Later");
}

fn summary(name: &str, fullname: &str, maker: Option<&str>, year: Option<i64>) -> SystemSummary {
    SystemSummary {
        name: name.into(),
        fullname: fullname.into(),
        manufacturer: maker.map(Into::into),
        release_year: year,
        hardware: None,
        game_count: 1,
        theme: name.into(),
    }
}

fn ordered(order: SystemsOrder) -> Vec<String> {
    let mut systems = vec![
        summary("snes", "Super Nintendo", Some("Nintendo"), Some(1990)),
        summary("megadrive", "Mega Drive", Some("Sega"), Some(1988)),
        summary("nes", "nes", Some("Nintendo"), Some(1983)),
        summary("homebrew", "Homebrew", None, None),
        summary("gamegear", "Game Gear", Some("Sega"), Some(1990)),
    ];
    sort_systems(&mut systems, order);
    systems.into_iter().map(|s| s.name).collect()
}

#[test]
fn lists_systems_by_name_maker_or_year() {
    assert_eq!(
        ordered(SystemsOrder::Name),
        ["gamegear", "homebrew", "megadrive", "nes", "snes"]
    );
    assert_eq!(
        ordered(SystemsOrder::Maker),
        ["nes", "snes", "megadrive", "gamegear", "homebrew"]
    );
    assert_eq!(
        ordered(SystemsOrder::Year),
        ["nes", "megadrive", "gamegear", "snes", "homebrew"]
    );
}

#[test]
fn the_systems_order_is_a_setting_by_maker_then_year_unless_set() {
    let (mut lib, _) = refreshed();
    let names = |lib: &Library| -> Vec<String> {
        lib.systems_in_order()
            .unwrap()
            .into_iter()
            .map(|s| s.fullname)
            .collect()
    };
    // Unset: by maker (those without one last), each maker's oldest first.
    let keys: Vec<(bool, String, i64)> = lib
        .systems_in_order()
        .unwrap()
        .into_iter()
        .map(|s| {
            let maker = s.manufacturer.unwrap_or_default().trim().to_lowercase();
            (maker.is_empty(), maker, s.release_year.unwrap_or(i64::MAX))
        })
        .collect();
    let mut sorted = keys.clone();
    sorted.sort();
    assert_eq!(keys, sorted);
    assert_eq!(SystemsOrder::parse(Some("sideways")), SystemsOrder::Maker);

    lib.set_setting(SYSTEMS_ORDER_SETTING, Some("\"name\""))
        .unwrap();
    let by_name = names(&lib);
    let mut sorted = by_name.clone();
    sorted.sort_by_key(|n| n.to_lowercase());
    assert_eq!(by_name, sorted);

    lib.set_setting(SYSTEMS_ORDER_SETTING, Some("\"year\""))
        .unwrap();
    let years: Vec<i64> = lib
        .systems_in_order()
        .unwrap()
        .iter()
        .map(|s| s.release_year.unwrap_or(i64::MAX))
        .collect();
    assert!(years.windows(2).all(|w| w[0] <= w[1]), "{years:?}");
}

#[test]
fn random_games_keep_to_media_favourites_and_system() {
    let (lib, _) = refreshed();
    let names = |media: &[&str], favorites: bool, system: Option<&str>| -> Vec<String> {
        let mut names: Vec<String> = lib
            .random_games(media, 50, favorites, system)
            .unwrap()
            .into_iter()
            .map(|g| g.name)
            .collect();
        names.sort();
        names
    };
    let with_video = names(&["video"], false, None);
    assert!(with_video.contains(&"Super Mario Bros.".to_owned()));
    for name in &with_video {
        let game = lib.search(name, 1).unwrap().into_iter().next();
        assert!(
            game.is_none_or(|g| g.media.contains_key("video")),
            "{name} has a video"
        );
    }
    let all = names(&[], false, None);
    assert!(all.len() >= with_video.len());
    assert!(names(&[], true, None).iter().all(|n| all.contains(n)));
    assert!(names(&[], true, None).contains(&"Super Mario Bros.".to_owned()));
    assert!(names(&[], false, Some("nosuchsystem")).is_empty());
    assert_eq!(lib.random_games(&[], 1, false, None).unwrap().len(), 1);
}

#[test]
fn a_playlist_without_a_region_takes_its_discs_unless_something_else_gives_one() {
    let (_dir, paths) = fixture_copy();
    let psx = paths.roms().join("psx");
    let disc = |name: &str| std::fs::write(psx.join(name), b"").unwrap();
    disc("Alice (USA) (Disc 1).cue");
    disc("Alice (USA) (Disc 2).cue");
    std::fs::write(
        psx.join("Alice.m3u"),
        "Alice (USA) (Disc 1).cue\nAlice (USA) (Disc 2).cue\n",
    )
    .unwrap();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    let region =
        |lib: &Library, name: &str| by_name(&lib.games("psx").unwrap(), name).region.clone();
    assert_eq!(
        region(&lib, "Alice").as_deref(),
        Some("us"),
        "one, the discs agreeing"
    );
    assert_eq!(region(&lib, "Final Fantasy VII"), None, "no disc names one");

    disc("Alice (Europe) (Disc 2).cue");
    std::fs::write(
        psx.join("Alice.m3u"),
        "Alice (USA) (Disc 1).cue\nAlice (Europe) (Disc 2).cue\n",
    )
    .unwrap();
    lib.refresh(&paths).unwrap();
    assert_eq!(
        region(&lib, "Alice").as_deref(),
        Some("us,eu"),
        "each, when they differ"
    );

    let gamelist = std::fs::read_to_string(psx.join("gamelist.xml"))
        .unwrap()
        .replace(
            "</gameList>",
            "<game><path>./Alice.m3u</path><name>Alice</name><region>jp</region></game></gameList>",
        );
    std::fs::write(psx.join("gamelist.xml"), gamelist).unwrap();
    lib.refresh(&paths).unwrap();
    assert_eq!(
        region(&lib, "Alice").as_deref(),
        Some("jp"),
        "the gamelist's wins"
    );
}

#[test]
fn a_playlists_discs_are_kept_in_its_order_and_follow_it() {
    let (_dir, paths) = fixture_copy();
    let psx = paths.roms().join("psx");
    for name in ["Alice (USA) (Disc 1).cue", "Alice (USA) (Disc 2).cue"] {
        std::fs::write(psx.join(name), b"").unwrap();
    }
    let playlist = psx.join("Alice.m3u");
    std::fs::write(
        &playlist,
        "Alice (USA) (Disc 2).cue\nAlice (USA) (Disc 1).cue\n",
    )
    .unwrap();
    let mut lib = Library::open_in_memory().unwrap();
    lib.refresh(&paths).unwrap();
    let discs = |lib: &Library| by_name(&lib.games("psx").unwrap(), "Alice").discs.clone();
    assert_eq!(
        discs(&lib),
        ["Alice (USA) (Disc 2).cue", "Alice (USA) (Disc 1).cue"],
        "as the playlist lists them"
    );
    assert_eq!(
        by_name(&lib.games("psx").unwrap(), "Final Fantasy VII").discs,
        [
            "Final Fantasy VII/Final Fantasy VII (Disc 1).cue",
            "Final Fantasy VII/Final Fantasy VII (Disc 2).cue"
        ],
        "relative to the system's folder, a playlist's in a folder too"
    );
    let nes = lib.games("nes").unwrap();
    assert!(
        nes.iter().all(|g| g.discs.is_empty()),
        "none for a cartridge"
    );

    std::fs::write(&playlist, "Alice (USA) (Disc 1).cue\n").unwrap();
    lib.refresh(&paths).unwrap();
    assert_eq!(discs(&lib), ["Alice (USA) (Disc 1).cue"]);
}

#[test]
fn names_shown_and_sorted_in_the_users_style_and_back_as_given() {
    let (mut lib, _) = refreshed();
    let style = |style| NameRule {
        style,
        ..NameRule::default()
    };

    lib.set_name_rule(&style(NameStyle::SubjectFirst)).unwrap();
    assert_eq!(lib.name_rule().unwrap().style, NameStyle::SubjectFirst);
    let nes = lib.games("nes").unwrap();
    let zelda = by_name(&nes, "Zelda, The Legend of");
    // What the scraper searches with, and the iconic games are known by.
    assert_eq!(zelda.given_name, "The Legend of Zelda");
    // Sorted by it: after Super Mario Bros. now, under Z.
    let order: Vec<&str> = nes.iter().map(|g| g.name.as_str()).collect();
    let at = |n: &str| order.iter().position(|o| *o == n).unwrap();
    assert!(
        at("Super Mario Bros.") < at("Zelda, The Legend of"),
        "{order:?}"
    );
    // A gamelist read again keeps it so.
    lib.refresh(&fixture_paths()).unwrap();
    by_name(&lib.games("nes").unwrap(), "Zelda, The Legend of");

    lib.set_name_rule(&style(NameStyle::ArticleLast)).unwrap();
    by_name(&lib.games("nes").unwrap(), "Legend of Zelda, The");

    lib.set_name_rule(&style(NameStyle::AsGiven)).unwrap();
    by_name(&lib.games("nes").unwrap(), "The Legend of Zelda");
}

/// The fixture's library, and its Super Mario Bros. (a favourite played 12 times, says its
/// gamelist) and Legend of Zelda.
fn with_users() -> (Library, i64, i64) {
    let (lib, _) = refreshed();
    let nes = lib.games("nes").unwrap();
    let mario = by_name(&nes, "Super Mario Bros.").id;
    let zelda = by_name(&nes, "The Legend of Zelda").id;
    (lib, mario, zelda)
}

#[test]
fn a_library_starts_with_its_admin_alone() {
    let (lib, _, _) = with_users();
    let users = lib.users().unwrap();
    assert_eq!(users.len(), 1);
    assert!(users[0].admin && !users[0].pin);
    assert_eq!(lib.current_user().unwrap().id, ADMIN);
}

#[test]
fn each_user_has_their_own_favourites_and_history() {
    let (mut lib, mario, zelda) = with_users();
    let ann = lib.add_user("Ann").unwrap();
    lib.enter(ann.id).unwrap();
    let game = lib.game(mario).unwrap().unwrap();
    assert!(!game.favorite, "the gamelist's favourite is the admin's");
    assert_eq!(game.play_count, 0);
    lib.set_favorite(zelda, true).unwrap();
    lib.record_play(zelda, SystemTime::now(), Duration::from_secs(60))
        .unwrap();
    assert!(lib.game(zelda).unwrap().unwrap().favorite);

    lib.enter(ADMIN).unwrap();
    let mine = lib.game(mario).unwrap().unwrap();
    assert!(mine.favorite);
    assert_eq!(mine.play_count, 12);
    let theirs = lib.game(zelda).unwrap().unwrap();
    assert!(!theirs.favorite, "Ann's favourite is hers");
    assert_eq!(theirs.play_count, 0);

    lib.enter(ann.id).unwrap();
    let zelda = lib.game(zelda).unwrap().unwrap();
    assert!(zelda.favorite);
    assert_eq!(zelda.play_count, 1);
    assert_eq!(zelda.game_time, 60);
}

#[test]
fn a_user_takes_games_off_their_list_and_puts_them_back() {
    let (mut lib, mario, _) = with_users();
    let ann = lib.add_user("Ann").unwrap();
    lib.enter(ann.id).unwrap();
    let before = lib.games("nes").unwrap().len();
    lib.set_listed(mario, false).unwrap();
    let nes = lib.games("nes").unwrap();
    assert_eq!(nes.len(), before - 1);
    assert!(nes.iter().all(|g| g.id != mario));
    let off: Vec<i64> = lib
        .unlisted_games("nes")
        .unwrap()
        .iter()
        .map(|g| g.id)
        .collect();
    assert_eq!(off, [mario]);

    lib.enter(ADMIN).unwrap();
    assert_eq!(lib.games("nes").unwrap().len(), before, "the pool is whole");
    assert!(lib.unlisted_games("nes").unwrap().is_empty());

    lib.enter(ann.id).unwrap();
    lib.set_listed(mario, true).unwrap();
    assert_eq!(lib.games("nes").unwrap().len(), before);
}

#[test]
fn a_child_sees_only_games_for_children() {
    let (mut lib, mario, zelda) = with_users();
    // Mario rated for everyone, Zelda for teens; another game rated by no one.
    for (game, rating) in [(mario, "ESRB:E,PEGI:3"), (zelda, "ESRB:T")] {
        lib.conn
            .execute(
                "INSERT INTO game_field (game_id, field, source, value) VALUES (?1, ?2, 3, ?3)",
                params![game, field::AGE_RATING, rating],
            )
            .unwrap();
    }
    lib.enter(ADMIN).unwrap();
    assert!(lib.game(mario).unwrap().unwrap().kid_game);
    assert!(!lib.game(zelda).unwrap().unwrap().kid_game);
    let every = lib.games("nes").unwrap().len();

    let kim = lib.add_user("Kim").unwrap();
    lib.enter(kim.id).unwrap();
    lib.set_child(kim.id, true).unwrap();
    assert!(lib.current_user().unwrap().child);
    let ids: Vec<i64> = lib.games("nes").unwrap().iter().map(|g| g.id).collect();
    assert_eq!(ids, [mario], "a game not rated is not for children either");

    lib.set_child(kim.id, false).unwrap();
    assert_eq!(lib.games("nes").unwrap().len(), every);
    assert!(lib.set_child(ADMIN, true).is_err());
}

#[test]
fn a_library_from_before_games_for_children_works_them_out_once_upgraded() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("library.db");
    let mario;
    {
        let mut lib = Library::open(&path).unwrap();
        lib.refresh(&fixture_paths()).unwrap();
        mario = by_name(&lib.games("nes").unwrap(), "Super Mario Bros.").id;
    }
    // As a library from before: its age ratings kept, no column for children.
    let conn = Connection::open(&path).unwrap();
    conn.execute_batch(
        "ALTER TABLE user DROP COLUMN child; ALTER TABLE game DROP COLUMN kid_game;",
    )
    .unwrap();
    conn.execute(
        "INSERT INTO game_field (game_id, field, source, value) VALUES (?1, ?2, 1, 'ESRB:E')",
        params![mario, field::AGE_RATING],
    )
    .unwrap();
    conn.pragma_update(None, "user_version", 15).unwrap();
    drop(conn);

    let lib = Library::open(&path).unwrap();
    assert!(lib.game(mario).unwrap().unwrap().kid_game);
}

#[test]
fn the_admins_pin_is_asked_only_once_set() {
    let (mut lib, _, _) = with_users();
    let ann = lib.add_user("Ann").unwrap();
    assert!(lib.pin_matches(ADMIN, None).unwrap());
    lib.set_pin(Some("2468")).unwrap();
    assert!(lib.current_user().unwrap().pin);
    assert!(lib.pin_matches(ADMIN, Some("2468")).unwrap());
    assert!(!lib.pin_matches(ADMIN, Some("1357")).unwrap());
    assert!(!lib.pin_matches(ADMIN, None).unwrap());
    assert!(lib.pin_matches(ann.id, None).unwrap(), "Ann has none");
    assert!(!lib.pin_matches(99, None).unwrap(), "no such user");
    assert!(lib.set_pin(Some("12")).is_err());
    assert!(lib.set_pin(Some("12ab")).is_err());
    lib.set_pin(None).unwrap();
    assert!(lib.pin_matches(ADMIN, None).unwrap());
}

#[test]
fn users_have_unique_names_and_the_admin_stays() {
    let (mut lib, _, zelda) = with_users();
    let ann = lib.add_user(" Ann ").unwrap();
    assert_eq!(ann.name, "Ann");
    assert!(lib.add_user("ann").is_err());
    assert!(lib.add_user("").is_err());
    assert!(lib.remove_user(ADMIN).is_err());

    lib.enter(ann.id).unwrap();
    lib.set_favorite(zelda, true).unwrap();
    lib.set_user_setting(ann.id, "netplay.nickname", Some("annie"))
        .unwrap();
    lib.remove_user(ann.id).unwrap();
    assert_eq!(lib.current_user().unwrap().id, ADMIN, "back to the admin");
    assert!(!lib.game(zelda).unwrap().unwrap().favorite);
    assert_eq!(lib.users().unwrap().len(), 1);
    // A new Ann starts afresh, never with the old one's id (her saves folder is by it).
    let again = lib.add_user("Ann").unwrap();
    assert_ne!(again.id, ann.id);
    lib.enter(again.id).unwrap();
    assert!(!lib.game(zelda).unwrap().unwrap().favorite);
    assert_eq!(
        lib.user_setting(again.id, "netplay.nickname").unwrap(),
        None
    );
    // Renamed, the admin too; a name taken stays refused, its case may change.
    let admin = lib.rename_user(ADMIN, " Sam ").unwrap();
    assert_eq!((admin.name.as_str(), admin.admin), ("Sam", true));
    assert!(lib.rename_user(ADMIN, &again.name).is_err());
    assert_eq!(lib.rename_user(ADMIN, "SAM").unwrap().name, "SAM");
}

#[test]
fn each_user_has_a_picture_of_forma_s_own() {
    let (mut lib, _, _) = with_users();
    let sam = lib.add_user("Sam").unwrap().id;
    assert_eq!(lib.users().unwrap()[0].avatar, None);
    lib.set_avatar(sam, "fox").unwrap();
    lib.set_avatar(ADMIN, "robot-2").unwrap();
    let users = lib.users().unwrap();
    let of = |id: i64| users.iter().find(|u| u.id == id).unwrap().avatar.clone();
    assert_eq!(of(sam).as_deref(), Some("fox"));
    assert_eq!(of(ADMIN).as_deref(), Some("robot-2"));
    // Only a name of Forma's own: no paths.
    assert!(lib.set_avatar(sam, "../etc/passwd").is_err());
    assert!(lib.set_avatar(sam, "Fox").is_err());
    assert!(lib.set_avatar(999, "fox").is_err());
    lib.set_avatar(sam, "").unwrap();
    let users = lib.users().unwrap();
    assert_eq!(users.iter().find(|u| u.id == sam).unwrap().avatar, None);
}

#[test]
fn each_user_has_their_own_settings() {
    let (mut lib, _, _) = with_users();
    let ann = lib.add_user("Ann").unwrap();
    lib.set_user_setting(ADMIN, "ra.username", Some("boss"))
        .unwrap();
    assert_eq!(lib.user_setting(ann.id, "ra.username").unwrap(), None);
    lib.set_user_setting(ann.id, "ra.username", Some("ann"))
        .unwrap();
    assert_eq!(
        lib.user_setting(ADMIN, "ra.username").unwrap().as_deref(),
        Some("boss")
    );
    lib.set_user_setting(ADMIN, "ra.username", None).unwrap();
    assert_eq!(lib.user_setting(ADMIN, "ra.username").unwrap(), None);
}

#[test]
fn only_the_admins_favourites_reach_the_gamelist() {
    let (dir, paths) = fixture_copy();
    let mut lib = Library::open(&dir.path().join("library.db")).unwrap();
    lib.refresh(&paths).unwrap();
    lib.set_setting(GAMELIST_WRITE_BACK_SETTING, Some("true"))
        .unwrap();
    let zelda = by_name(&lib.games("nes").unwrap(), "The Legend of Zelda").id;
    let ann = lib.add_user("Ann").unwrap();
    lib.enter(ann.id).unwrap();
    lib.set_favorite(zelda, true).unwrap();
    assert!(!lib.write_back_to_gamelist(&paths, zelda).unwrap());
    lib.enter(ADMIN).unwrap();
    lib.set_favorite(zelda, true).unwrap();
    assert!(lib.write_back_to_gamelist(&paths, zelda).unwrap());
}

#[test]
fn the_users_own_values_from_before_users_become_the_admins() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("library.db");
    let zelda;
    {
        let mut lib = Library::open(&path).unwrap();
        lib.refresh(&fixture_paths()).unwrap();
        zelda = by_name(&lib.games("nes").unwrap(), "The Legend of Zelda").id;
    }
    // As a library from before users kept a favourite: as the user's own field.
    let conn = Connection::open(&path).unwrap();
    conn.execute_batch("ALTER TABLE game DROP COLUMN kid_game; DROP TABLE ra_progress; DROP TABLE launchbox_match; DROP TABLE user_field; DROP TABLE user_setting; DROP TABLE user;")
        .unwrap();
    conn.execute(
        "INSERT INTO game_field (game_id, field, source, value) VALUES (?1, 'favorite', 3, '1')",
        [zelda],
    )
    .unwrap();
    conn.pragma_update(None, "user_version", 11).unwrap();
    drop(conn);

    let mut lib = Library::open(&path).unwrap();
    // Worked out again from its fields: the favourite is the admin's now.
    lib.enter(ADMIN).unwrap();
    assert!(
        lib.game(zelda).unwrap().unwrap().favorite,
        "the admin's now"
    );
    let ann = lib.add_user("Ann").unwrap();
    lib.enter(ann.id).unwrap();
    assert!(!lib.game(zelda).unwrap().unwrap().favorite);
}

#[test]
fn a_write_after_a_read_waits_for_another_connection_rather_than_failing() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("library.db");
    let mut refresh = Library::open(&file).unwrap();
    let mut menu = Library::open(&file).unwrap();
    // A refresh reads, then writes: another connection writing in between made it fail.
    let tx = refresh.conn.transaction().unwrap();
    let _: i64 = tx
        .query_row("SELECT COUNT(*) FROM setting", [], |r| r.get(0))
        .unwrap();
    let other = std::thread::spawn(move || menu.set_setting("theme", Some("cyber")));
    std::thread::sleep(std::time::Duration::from_millis(200));
    tx.execute(
        "INSERT INTO setting (key, value) VALUES ('order', 'year')",
        [],
    )
    .unwrap();
    tx.commit().unwrap();
    other.join().unwrap().unwrap();
    assert_eq!(
        refresh.setting_text("theme").unwrap().as_deref(),
        Some("cyber")
    );
}

#[test]
fn a_games_achievements_are_read_as_stored_for_the_account() {
    use crate::net::achievements::Progress;
    let (mut lib, _) = refreshed();
    let game = lib.game_files("nes").unwrap()[0].id;
    assert_eq!(lib.ra_progress("me", game).unwrap(), None, "not matched");
    lib.set_ra_game_ids(&[(game, 42)]).unwrap();
    assert_eq!(lib.ra_progress("me", game).unwrap(), None, "not asked yet");
    let progress = |earned| {
        std::collections::HashMap::from([(
            42,
            Progress {
                achievements: 9,
                earned,
            },
        )])
    };
    lib.set_ra_progress("me", &progress(2)).unwrap();
    lib.set_ra_progress("you", &progress(7)).unwrap();
    let mine = Progress {
        achievements: 9,
        earned: 2,
    };
    assert_eq!(lib.ra_progress("me", game).unwrap(), Some(mine));
    lib.set_ra_progress("me", &progress(4)).unwrap();
    assert_eq!(
        lib.ra_progress("me", game).unwrap().unwrap().earned,
        4,
        "asked again"
    );
    assert_eq!(lib.ra_progress("you", game).unwrap().unwrap().earned, 7);
}

#[test]
fn warm_reads_the_database_and_its_log() {
    let dir = tempfile::tempdir().unwrap();
    let db = dir.path().join("library.db");
    std::fs::write(&db, vec![1u8; 3 << 20]).unwrap();
    std::fs::write(dir.path().join("library.db-wal"), vec![2u8; 1000]).unwrap();
    assert_eq!(warm(&db).unwrap(), (3 << 20) + 1000);
}

#[test]
fn warm_reads_nothing_when_there_is_no_database() {
    let dir = tempfile::tempdir().unwrap();
    assert_eq!(warm(&dir.path().join("library.db")).unwrap(), 0);
}
