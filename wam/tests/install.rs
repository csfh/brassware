//! Installing a release zip into an AddOns folder, against zips built in memory.

use std::fs;
use std::io::{Cursor, Write};

use tempfile::tempdir;
use wam::install::{InstallError, ReleaseInfo, discover, install, remove};
use wam::state::State;

/// A release zip: the files at its top level, as given.
fn zipball(files: &[(&str, &str)]) -> Vec<u8> {
    let mut writer = zip::ZipWriter::new(Cursor::new(Vec::new()));
    let options = zip::write::SimpleFileOptions::default();
    for (path, content) in files {
        writer.start_file(*path, options).unwrap();
        writer.write_all(content.as_bytes()).unwrap();
    }
    writer.finish().unwrap().into_inner()
}

fn release(version: &str) -> ReleaseInfo {
    ReleaseInfo {
        version: version.into(),
        sha256: "00".repeat(32),
        publisher: "example.test".into(),
        signer: "SIGNER".into(),
        signed_at: 1,
    }
}

fn names(mut list: Vec<String>) -> Vec<String> {
    list.sort();
    list
}

const MONOREPO: &[(&str, &str)] = &[
    ("README.md", "readme"),
    ("almanac/tools/test.lua", "test"),
    ("almanac/Almanac/Almanac.toc", "## Title: Almanac"),
    ("almanac/Almanac/Core.lua", "core"),
    (
        "almanac/Almanac/Libs/LibThing/LibThing.toc",
        "## Title: a bundled library",
    ),
    ("almanac/Almanac/Libs/LibThing/LibThing.lua", "lib"),
    ("toaster/Toaster/Toaster.toc", "## Title: Toaster"),
    ("toaster/Toaster/Toast.lua", "toast"),
    ("toaster/Toaster/Media/Toaster.tga", "tga"),
];

#[test]
fn every_folder_with_its_own_toc_is_an_addon_and_nothing_else() {
    let found = discover(&zipball(MONOREPO)).unwrap();
    assert_eq!(names(found), vec!["Almanac", "Toaster"]);
}

#[test]
fn a_flavoured_toc_makes_an_addon_too() {
    let found = discover(&zipball(&[
        ("Thing/Thing_Mainline.toc", "x"),
        ("Thing/a.lua", "x"),
    ]))
    .unwrap();
    assert_eq!(found, vec!["Thing"]);
}

#[test]
fn a_repository_that_is_one_addon_takes_its_name_from_its_toc() {
    let found = discover(&zipball(&[
        ("Solo.toc", "x"),
        ("Solo_Classic.toc", "x"),
        ("Core.lua", "x"),
    ]))
    .unwrap();
    assert_eq!(found, vec!["Solo"]);
}

#[test]
fn a_release_with_no_addon_is_an_error() {
    assert_eq!(
        discover(&zipball(&[("README.md", "x")])).unwrap_err(),
        InstallError::NoAddons
    );
}

#[test]
fn installing_puts_each_addon_in_its_folder_and_records_them() {
    let dir = tempdir().unwrap();
    let mut state = State::default();
    let folders = install(
        &zipball(MONOREPO),
        dir.path(),
        "csfh/brassware",
        release("v1"),
        &mut state,
    )
    .unwrap();
    assert_eq!(names(folders), vec!["Almanac", "Toaster"]);
    assert_eq!(
        fs::read_to_string(dir.path().join("Almanac/Core.lua")).unwrap(),
        "core"
    );
    assert_eq!(
        fs::read_to_string(dir.path().join("Almanac/Libs/LibThing/LibThing.lua")).unwrap(),
        "lib"
    );
    assert_eq!(
        fs::read_to_string(dir.path().join("Toaster/Media/Toaster.tga")).unwrap(),
        "tga"
    );
    assert!(!dir.path().join("README.md").exists());
    assert!(!dir.path().join("tools").exists());
    let installed = state.get("csfh/brassware").unwrap();
    assert_eq!(
        (installed.version.as_str(), installed.publisher.as_str()),
        ("v1", "example.test")
    );
    assert_eq!(state.owner_of("Almanac"), Some("csfh/brassware"));
    let leftovers: Vec<_> = fs::read_dir(dir.path())
        .unwrap()
        .map(|e| e.unwrap().file_name())
        .collect();
    assert_eq!(
        leftovers.len(),
        2,
        "no staging folder is left behind: {leftovers:?}"
    );
}

#[test]
fn a_folder_that_is_not_wams_is_never_overwritten() {
    let dir = tempdir().unwrap();
    fs::create_dir_all(dir.path().join("Toaster")).unwrap();
    fs::write(dir.path().join("Toaster/mine.lua"), "the player's own").unwrap();
    let mut state = State::default();
    let error = install(
        &zipball(MONOREPO),
        dir.path(),
        "csfh/brassware",
        release("v1"),
        &mut state,
    )
    .unwrap_err();
    assert_eq!(
        error,
        InstallError::NotWams {
            folder: "Toaster".into()
        }
    );
    assert_eq!(
        fs::read_to_string(dir.path().join("Toaster/mine.lua")).unwrap(),
        "the player's own"
    );
    assert!(
        !dir.path().join("Almanac").exists(),
        "nothing at all is installed when one folder is in the way"
    );
    assert!(state.get("csfh/brassware").is_none());
}

#[test]
fn a_folder_another_repository_installed_is_not_this_ones_to_replace() {
    let dir = tempdir().unwrap();
    let mut state = State::default();
    install(
        &zipball(&[("Toaster/Toaster.toc", "x")]),
        dir.path(),
        "someone/else",
        release("v1"),
        &mut state,
    )
    .unwrap();
    let error = install(
        &zipball(MONOREPO),
        dir.path(),
        "csfh/brassware",
        release("v1"),
        &mut state,
    )
    .unwrap_err();
    assert_eq!(
        error,
        InstallError::NotWams {
            folder: "Toaster".into()
        }
    );
}

#[test]
fn updating_replaces_the_files_and_drops_what_the_release_no_longer_has() {
    let dir = tempdir().unwrap();
    let mut state = State::default();
    install(
        &zipball(MONOREPO),
        dir.path(),
        "csfh/brassware",
        release("v1"),
        &mut state,
    )
    .unwrap();
    let second = [
        ("Almanac/Almanac.toc", "## Title: Almanac 2"),
        ("Almanac/Core.lua", "core 2"),
        ("Almanac/New.lua", "new"),
    ];
    let folders = install(
        &zipball(&second),
        dir.path(),
        "csfh/brassware",
        release("v2"),
        &mut state,
    )
    .unwrap();
    assert_eq!(folders, vec!["Almanac"]);
    assert_eq!(
        fs::read_to_string(dir.path().join("Almanac/Core.lua")).unwrap(),
        "core 2"
    );
    assert!(dir.path().join("Almanac/New.lua").exists());
    assert!(
        !dir.path().join("Almanac/Libs").exists(),
        "a file the release dropped is gone"
    );
    assert!(
        !dir.path().join("Toaster").exists(),
        "an addon the release dropped is removed"
    );
    assert_eq!(state.get("csfh/brassware").unwrap().version, "v2");
    assert_eq!(state.owner_of("Toaster"), None);
}

#[test]
fn removing_takes_only_what_wam_installed() {
    let dir = tempdir().unwrap();
    let mut state = State::default();
    install(
        &zipball(MONOREPO),
        dir.path(),
        "csfh/brassware",
        release("v1"),
        &mut state,
    )
    .unwrap();
    fs::create_dir_all(dir.path().join("Mine")).unwrap();
    let removed = remove(dir.path(), "csfh/brassware", &mut state).unwrap();
    assert_eq!(names(removed), vec!["Almanac", "Toaster"]);
    assert!(!dir.path().join("Almanac").exists() && !dir.path().join("Toaster").exists());
    assert!(dir.path().join("Mine").exists());
    assert!(state.get("csfh/brassware").is_none());
}

#[test]
fn a_path_that_climbs_out_of_its_folder_is_refused_and_nothing_is_written() {
    for climbing in [
        "Evil/../../escaped.lua",
        "../escaped.lua",
        "Evil/a/../../b.lua",
    ] {
        let outer = tempdir().unwrap();
        let addons = outer.path().join("AddOns");
        fs::create_dir(&addons).unwrap();
        let mut state = State::default();
        let evil = zipball(&[("Evil/Evil.toc", "x"), (climbing, "x")]);
        let error = install(&evil, &addons, "a/b", release("v1"), &mut state);
        assert!(
            matches!(error, Err(InstallError::UnsafePath(_))),
            "{climbing}: {error:?}"
        );
        assert!(!outer.path().join("escaped.lua").exists());
        assert!(!addons.join("escaped.lua").exists());
        assert_eq!(
            fs::read_dir(&addons).unwrap().count(),
            0,
            "{climbing}: nothing was installed"
        );
    }
}

#[test]
fn a_symbolic_link_in_a_release_is_refused() {
    let dir = tempdir().unwrap();
    let mut writer = zip::ZipWriter::new(Cursor::new(Vec::new()));
    writer
        .start_file("Thing/Thing.toc", zip::write::SimpleFileOptions::default())
        .unwrap();
    writer.write_all(b"x").unwrap();
    writer
        .add_symlink(
            "Thing/link",
            "/etc/passwd",
            zip::write::SimpleFileOptions::default(),
        )
        .unwrap();
    let bytes = writer.finish().unwrap().into_inner();
    let mut state = State::default();
    let error = install(&bytes, dir.path(), "a/b", release("v1"), &mut state).unwrap_err();
    assert!(matches!(error, InstallError::Link(_)), "{error:?}");
    assert!(!dir.path().join("Thing").exists());
}

#[test]
fn a_file_that_is_not_a_zip_is_an_error_not_a_crash() {
    assert!(matches!(discover(b"not a zip"), Err(InstallError::Zip(_))));
}

#[test]
fn the_state_survives_a_save_and_a_load_and_a_damaged_file_is_not_an_empty_one() {
    let dir = tempdir().unwrap();
    let path = dir.path().join("wam/installed.json");
    assert_eq!(State::load(&path).unwrap(), State::default());
    let mut state = State::default();
    install(
        &zipball(MONOREPO),
        dir.path(),
        "CSFH/brassware",
        release("v1"),
        &mut state,
    )
    .unwrap();
    state.save(&path).unwrap();
    assert_eq!(State::load(&path).unwrap(), state);
    assert!(
        state.get("csfh/BRASSWARE").is_some(),
        "repository names are not case sensitive"
    );
    fs::write(&path, "{ not json").unwrap();
    assert!(State::load(&path).is_err());
}

#[test]
fn a_tampered_state_file_cannot_make_remove_reach_outside_the_addons_folder() {
    let outer = tempdir().unwrap();
    let addons = outer.path().join("AddOns");
    fs::create_dir(&addons).unwrap();
    fs::create_dir(outer.path().join("precious")).unwrap();
    let mut state = State::default();
    state.record(
        "a/b",
        wam::state::Installed {
            version: "v1".into(),
            sha256: "00".repeat(32),
            publisher: "example.test".into(),
            signer: "s".into(),
            signed_at: 1,
            folders: vec!["../precious".into()],
        },
    );
    let error = remove(&addons, "a/b", &mut state).unwrap_err();
    assert!(matches!(error, InstallError::UnsafePath(_)), "{error:?}");
    assert!(outer.path().join("precious").exists());
}

#[test]
fn a_release_that_unpacks_far_larger_than_it_looks_is_refused() {
    // a deflated run of zeros: a few hundred kilobytes in the zip, more than the ceiling once unpacked
    let mut writer = zip::ZipWriter::new(Cursor::new(Vec::new()));
    let options = zip::write::SimpleFileOptions::default()
        .compression_method(zip::CompressionMethod::Deflated)
        .compression_level(Some(1))
        .large_file(true);
    writer.start_file("Big/Big.toc", options).unwrap();
    writer.write_all(b"x").unwrap();
    writer.start_file("Big/zeros.bin", options).unwrap();
    let chunk = vec![0u8; 1024 * 1024];
    for _ in 0..300 {
        writer.write_all(&chunk).unwrap();
    }
    let bytes = writer.finish().unwrap().into_inner();
    assert!(
        bytes.len() < 10 * 1024 * 1024,
        "the zip itself is small: {}",
        bytes.len()
    );
    let dir = tempdir().unwrap();
    let mut state = State::default();
    let error = install(&bytes, dir.path(), "a/b", release("v1"), &mut state).unwrap_err();
    assert_eq!(error, InstallError::TooLarge);
    assert_eq!(fs::read_dir(dir.path()).unwrap().count(), 0);
}

#[cfg(unix)]
#[test]
fn an_old_folder_that_cannot_be_removed_stays_recorded_as_wams() {
    use std::os::unix::fs::PermissionsExt;
    let dir = tempdir().unwrap();
    let mut state = State::default();
    install(
        &zipball(MONOREPO),
        dir.path(),
        "csfh/brassware",
        release("v1"),
        &mut state,
    )
    .unwrap();
    let stuck = dir.path().join("Toaster/Media");
    fs::set_permissions(&stuck, fs::Permissions::from_mode(0o555)).unwrap();
    let second = [("Almanac/Almanac.toc", "x")];
    let folders = install(
        &zipball(&second),
        dir.path(),
        "csfh/brassware",
        release("v2"),
        &mut state,
    )
    .unwrap();
    assert_eq!(folders, vec!["Almanac"]);
    let still_there = dir.path().join("Toaster/Media").exists();
    fs::set_permissions(&stuck, fs::Permissions::from_mode(0o755)).unwrap();
    if still_there {
        assert_eq!(
            state.owner_of("Toaster"),
            Some("csfh/brassware"),
            "an orphan must not be left without an owner"
        );
    }
}
