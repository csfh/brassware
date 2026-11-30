//! Finding Forever installs in scratch trees laid out the way each platform's install is.

use std::fs;
use std::path::{Path, PathBuf};

use tempfile::tempdir;
use wam::detect::{Places, forever_installs};

/// A working Forever client in `wow_folder`: its Wow.exe and an AddOns folder. Returns the AddOns folder.
fn forever_client(wow_folder: &Path) -> PathBuf {
    let client = wow_folder.join("_forever_");
    fs::create_dir_all(client.join("Interface/AddOns")).unwrap();
    fs::write(client.join("Wow.exe"), "").unwrap();
    client.join("Interface/AddOns")
}

fn places(home: &Path) -> Places {
    Places {
        home: home.to_path_buf(),
        ..Places::default()
    }
}

fn canonical(path: PathBuf) -> PathBuf {
    path.canonicalize().unwrap()
}

#[test]
fn a_battle_net_prefix_under_games_is_found() {
    // the layout of the machine this was written on
    let home = tempdir().unwrap();
    let addons = forever_client(
        &home
            .path()
            .join("Games/battlenet/drive_c/Program Files (x86)/World of Warcraft"),
    );
    assert_eq!(
        forever_installs(&places(home.path())),
        vec![canonical(addons)]
    );
}

#[test]
fn the_other_places_wine_prefixes_live_are_searched_too() {
    let home = tempdir().unwrap();
    let wine = forever_client(
        &home
            .path()
            .join(".wine/drive_c/Program Files/World of Warcraft"),
    );
    let lutris = forever_client(
        &home
            .path()
            .join(".local/share/lutris/runners/prefix/drive_c/Games/World of Warcraft"),
    );
    let heroic = forever_client(
        &home
            .path()
            .join("Games/Heroic/Prefixes/default/wow/drive_c/World of Warcraft"),
    );
    let steam = forever_client(&home.path().join(".local/share/Steam/steamapps/compatdata/1234/pfx/drive_c/Program Files (x86)/World of Warcraft"));
    let bottle =
        forever_client(&home.path().join(
            ".local/share/bottles/bottles/wow/drive_c/Program Files (x86)/World of Warcraft",
        ));
    let mut expected: Vec<PathBuf> = [wine, lutris, heroic, steam, bottle]
        .into_iter()
        .map(canonical)
        .collect();
    expected.sort();
    assert_eq!(forever_installs(&places(home.path())), expected);
}

#[test]
fn wineprefix_is_used_wherever_it_points() {
    let home = tempdir().unwrap();
    let elsewhere = tempdir().unwrap();
    let addons = forever_client(
        &elsewhere
            .path()
            .join("drive_c/Program Files (x86)/World of Warcraft"),
    );
    let found = forever_installs(&Places {
        wine_prefix: Some(elsewhere.path().to_path_buf()),
        ..places(home.path())
    });
    assert_eq!(found, vec![canonical(addons)]);
}

#[test]
fn other_flavours_and_broken_installs_are_not_offered() {
    let home = tempdir().unwrap();
    let wow = home
        .path()
        .join("Games/battlenet/drive_c/Program Files (x86)/World of Warcraft");
    fs::create_dir_all(wow.join("_retail_/Interface/AddOns")).unwrap();
    fs::write(wow.join("_retail_/Wow.exe"), "").unwrap();
    fs::create_dir_all(wow.join("_forever_/Interface/AddOns")).unwrap(); // no Wow.exe: not an install
    assert_eq!(
        forever_installs(&places(home.path())),
        Vec::<PathBuf>::new()
    );
    fs::write(wow.join("_forever_/Wow.exe"), "").unwrap();
    fs::remove_dir(wow.join("_forever_/Interface/AddOns")).unwrap(); // no AddOns folder
    assert_eq!(
        forever_installs(&places(home.path())),
        Vec::<PathBuf>::new()
    );
}

#[test]
fn several_installs_are_all_listed_in_a_stable_order() {
    let home = tempdir().unwrap();
    forever_client(
        &home
            .path()
            .join("Games/b/drive_c/Program Files (x86)/World of Warcraft"),
    );
    forever_client(
        &home
            .path()
            .join("Games/a/drive_c/Program Files (x86)/World of Warcraft"),
    );
    let found = forever_installs(&places(home.path()));
    assert_eq!(found.len(), 2);
    assert!(found[0] < found[1]);
}

#[cfg(unix)]
#[test]
fn one_install_reached_by_two_routes_is_listed_once() {
    let home = tempdir().unwrap();
    forever_client(
        &home
            .path()
            .join("Games/real/drive_c/Program Files (x86)/World of Warcraft"),
    );
    std::os::unix::fs::symlink(
        home.path().join("Games/real"),
        home.path().join("Games/alias"),
    )
    .unwrap();
    assert_eq!(forever_installs(&places(home.path())).len(), 1);
}

#[test]
fn windows_program_files_and_macos_applications_are_searched_where_given() {
    let root = tempdir().unwrap();
    let windows = forever_client(&root.path().join("Program Files (x86)/World of Warcraft"));
    let mac_wow = root.path().join("Applications/World of Warcraft");
    fs::create_dir_all(mac_wow.join("_forever_/Interface/AddOns")).unwrap();
    fs::create_dir_all(mac_wow.join("_forever_/World of Warcraft.app")).unwrap(); // a bundle, no Wow.exe
    let mac = mac_wow.join("_forever_/Interface/AddOns");
    let found = forever_installs(&Places {
        home: root.path().join("nobody"),
        program_files: vec![root.path().join("Program Files (x86)")],
        applications: vec![root.path().join("Applications")],
        ..Places::default()
    });
    let mut expected = vec![canonical(windows), canonical(mac)];
    expected.sort();
    assert_eq!(found, expected);
}

#[test]
fn a_machine_with_no_wow_has_no_installs_and_nothing_is_created() {
    let home = tempdir().unwrap();
    assert!(forever_installs(&places(home.path())).is_empty());
    assert_eq!(fs::read_dir(home.path()).unwrap().count(), 0);
}
