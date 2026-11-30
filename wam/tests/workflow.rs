//! install, up, ls and doctor, against the stub GitHub serving genuinely signed releases.

#[macro_use]
mod common;

use std::collections::BTreeMap;
use std::fs;

use common::*;
use wam::config::{Settings, Spec};
use wam::github::PackageId;
use wam::manager::ManagerError;
use wam::state::State;
use wam::workflow::{InstallOutcome, Status, UpOutcome, doctor, listing};

fn declared(specs: &[(&str, Spec)]) -> Settings {
    Settings {
        addons: specs
            .iter()
            .map(|(n, s)| (n.to_string(), s.clone()))
            .collect::<BTreeMap<_, _>>(),
        ..Settings::default()
    }
}

const KEY: &str = "csfh/brassware:toaster";

#[test]
fn install_puts_a_latest_package_at_the_newest_verified_release_and_locks_it() {
    let env = Env::standard();
    let mut state = State::default();
    let results =
        env.manager()
            .install_declared(&declared(&[(KEY, Spec::Latest)]), &mut state, &[]);
    assert_eq!(results.len(), 1);
    assert_eq!(
        results[0].1,
        Ok(InstallOutcome::Installed {
            version: "0.2.0".into(),
            folders: vec!["Toaster".into()]
        })
    );
    assert_eq!(state.get(KEY).unwrap().version, "0.2.0");
    assert!(env.dir.path().join("Toaster/Core.lua").exists());
}

#[test]
fn install_again_verifies_but_downloads_nothing_and_a_missing_folder_is_put_back() {
    let env = Env::standard();
    let mut state = State::default();
    let settings = declared(&[(KEY, Spec::Latest)]);
    env.manager().install_declared(&settings, &mut state, &[]);
    let again = env.manager().install_declared(&settings, &mut state, &[]);
    assert_eq!(
        again[0].1,
        Ok(InstallOutcome::Unchanged {
            version: "0.2.0".into()
        })
    );
    assert_eq!(
        env.github.assets_asked_for.borrow().len(),
        1,
        "nothing is downloaded the second time"
    );
    assert!(
        env.github.files_asked_for.borrow().len() >= 4,
        "but the release is verified again"
    );
    fs::remove_dir_all(env.dir.path().join("Toaster")).unwrap();
    let healed = env.manager().install_declared(&settings, &mut state, &[]);
    assert_eq!(
        healed[0].1,
        Ok(InstallOutcome::Installed {
            version: "0.2.0".into(),
            folders: vec!["Toaster".into()]
        })
    );
    assert!(env.dir.path().join("Toaster/Core.lua").exists());
}

#[test]
fn install_keeps_a_locked_latest_at_its_version_and_up_is_what_moves_it() {
    let env = Env::standard();
    let mut state = State::default();
    let settings = declared(&[(KEY, Spec::Latest)]);
    env.manager()
        .add(&toaster(), Some("0.1.0"), &mut state)
        .unwrap();
    let stays = env.manager().install_declared(&settings, &mut state, &[]);
    assert_eq!(
        stays[0].1,
        Ok(InstallOutcome::Unchanged {
            version: "0.1.0".into()
        })
    );
    let moved = env.manager().upgrade(&settings, &mut state, &[]);
    assert_eq!(
        moved[0].1,
        Ok(UpOutcome::Updated {
            from: "0.1.0".into(),
            to: "0.2.0".into(),
            folders: vec!["Toaster".into()]
        })
    );
    assert_eq!(state.get(KEY).unwrap().version, "0.2.0");
}

#[test]
fn a_pinned_package_is_installed_at_its_version_and_up_leaves_it() {
    let env = Env::standard();
    let mut state = State::default();
    let settings = declared(&[(KEY, Spec::Version("0.1.0".into()))]);
    let installed = env.manager().install_declared(&settings, &mut state, &[]);
    assert_eq!(
        installed[0].1,
        Ok(InstallOutcome::Installed {
            version: "0.1.0".into(),
            folders: vec!["Toaster".into()]
        })
    );
    let up = env.manager().upgrade(&settings, &mut state, &[]);
    assert_eq!(
        up[0].1,
        Ok(UpOutcome::Pinned {
            version: "0.1.0".into()
        })
    );
    assert_eq!(state.get(KEY).unwrap().version, "0.1.0");
}

#[test]
fn editing_the_pin_in_wam_toml_moves_the_install_to_that_version() {
    let env = Env::standard();
    let mut state = State::default();
    env.manager().install_declared(
        &declared(&[(KEY, Spec::Version("0.1.0".into()))]),
        &mut state,
        &[],
    );
    let moved = env.manager().install_declared(
        &declared(&[(KEY, Spec::Version("0.2.0".into()))]),
        &mut state,
        &[],
    );
    assert_eq!(
        moved[0].1,
        Ok(InstallOutcome::Installed {
            version: "0.2.0".into(),
            folders: vec!["Toaster".into()]
        })
    );
}

#[test]
fn a_locked_version_that_is_now_published_with_another_archive_is_refused() {
    let env = Env::standard();
    let mut state = State::default();
    state.record(KEY, locked("0.2.0", &"00".repeat(32)));
    let results =
        env.manager()
            .install_declared(&declared(&[(KEY, Spec::Latest)]), &mut state, &[]);
    assert!(
        matches!(
            results[0].1,
            Err(ManagerError::SameVersionDifferentArchive { .. })
        ),
        "{:?}",
        results[0].1
    );
    assert!(env.github.assets_asked_for.borrow().is_empty());
}

#[test]
fn one_package_failing_does_not_stop_the_others() {
    let env = Env::standard();
    let mut state = State::default();
    let settings = declared(&[("a/b:c:d", Spec::Latest), (KEY, Spec::Latest)]);
    let results = env.manager().install_declared(&settings, &mut state, &[]);
    assert_eq!(results.len(), 2);
    assert!(results.iter().any(|(n, r)| n == "a/b:c:d" && r.is_err()));
    assert!(results.iter().any(|(n, r)| n == KEY && r.is_ok()));
}

#[test]
fn naming_packages_installs_only_those() {
    let env = Env::standard();
    let mut state = State::default();
    let settings = declared(&[(KEY, Spec::Latest), ("other/thing:x", Spec::Latest)]);
    let results = env
        .manager()
        .install_declared(&settings, &mut state, &[toaster()]);
    assert_eq!(results.len(), 1);
    assert_eq!(results[0].0, KEY);
}

#[test]
fn up_also_moves_what_is_installed_but_not_declared_and_installs_what_is_declared_but_not_installed()
 {
    let env = Env::standard();
    let mut state = State::default();
    env.manager()
        .add(&toaster(), Some("0.1.0"), &mut state)
        .unwrap();
    let moved = env.manager().upgrade(&Settings::default(), &mut state, &[]);
    assert!(
        matches!(moved[0].1, Ok(UpOutcome::Updated { .. })),
        "{:?}",
        moved[0].1
    );

    let fresh = Env::standard();
    let mut fresh_state = State::default();
    let installed =
        fresh
            .manager()
            .upgrade(&declared(&[(KEY, Spec::Latest)]), &mut fresh_state, &[]);
    assert!(
        matches!(&installed[0].1, Ok(UpOutcome::Updated { from, .. }) if from == "not installed")
    );
}

#[test]
fn ls_shows_what_is_declared_and_what_is_installed_either_of_which_may_be_missing() {
    let env = Env::standard();
    let mut state = State::default();
    env.manager()
        .add(&toaster(), Some("0.1.0"), &mut state)
        .unwrap();
    let rows = listing(&declared(&[("other/thing:x", Spec::Latest)]), &state);
    assert_eq!(rows.len(), 2);
    let installed_only = rows.iter().find(|r| r.repo == KEY).unwrap();
    assert!(installed_only.declared.is_none() && installed_only.installed.is_some());
    let declared_only = rows.iter().find(|r| r.repo == "other/thing:x").unwrap();
    assert!(declared_only.declared.is_some() && declared_only.installed.is_none());
}

#[test]
fn doctor_reports_what_is_wrong_and_stays_quiet_about_what_is_fine() {
    let dir = tempfile::tempdir().unwrap();
    let mut state = State::default();
    state.record(KEY, locked("0.1.0", "c"));
    let mut settings = declared(&[
        (KEY, Spec::Latest),
        ("other/thing:x", Spec::Latest),
        ("not a repo", Spec::Latest),
    ]);
    fs::create_dir(dir.path().join(".wam-staging-1")).unwrap();
    let ok_dir = Ok((dir.path(), "detected".to_string()));
    let checks = doctor(&ok_dir, false, &settings, &state);
    let find = |name: &str, needle: &str| {
        checks
            .iter()
            .any(|c| c.name == name && c.detail.contains(needle))
    };
    assert!(
        checks
            .iter()
            .any(|c| c.name == "GitHub token" && c.status == Status::Warn)
    );
    assert!(find("installed", "Toaster is missing"));
    assert!(find(
        "installed",
        "other/thing:x is in wam.toml but not installed"
    ));
    assert!(find("wam.toml", "not a repo is not an owner/repo"));
    assert!(find("leftovers", "1 unfinished"));
    assert!(
        find(
            "publisher",
            "example.test has installed packages but no pin"
        ),
        "a publisher whose packages are installed but whose key is not pinned is worth a warning"
    );
    assert!(
        checks
            .iter()
            .filter(|c| c.status == Status::Fail)
            .all(|c| c.name == "wam.toml")
    );

    settings
        .publishers
        .insert("example.test".into(), alice_fp());
    let pinned = doctor(&ok_dir, true, &settings, &state);
    assert!(pinned.iter().any(|c| c.name == "publisher"
        && c.status == Status::Ok
        && c.detail.contains(&alice_fp())));
    assert!(
        pinned
            .iter()
            .any(|c| c.name == "GitHub token" && c.status == Status::Ok)
    );

    let none = doctor(&ok_dir, true, &Settings::default(), &State::default());
    assert!(
        none.iter()
            .any(|c| c.name == "publishers" && c.detail.contains("asks you the first time"))
    );
    let no_dir: Result<(&std::path::Path, String), String> = Err("no AddOns folder found".into());
    let failing = doctor(&no_dir, true, &Settings::default(), &State::default());
    assert!(
        failing
            .iter()
            .any(|c| c.name == "AddOns folder" && c.status == Status::Fail)
    );
}

#[test]
fn a_package_id_names_its_release_files() {
    let id = PackageId::parse(KEY).unwrap();
    assert_eq!(id.release_path(), "toaster/secwrap.toml");
}
