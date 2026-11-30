//! The policy end to end: a stub GitHub serving genuinely signed secwrap.toml files and archives, a fake publisher
//! serving the key, a fake person answering the question.

#[macro_use]
mod common;

use common::*;
use std::fs;
use wam::github::{GithubError, PackageId};
use wam::manager::{ManagerError, Updated};
use wam::publisher::PublisherError;
use wam::release::ReleaseError;
use wam::state::State;
use wam::verify::VerifyError;

fn nothing_happened(env: &Env) {
    assert!(
        env.archives.asked.borrow().is_empty(),
        "no archive was downloaded"
    );
    assert_eq!(
        env.installed_folders(),
        0,
        "nothing was written to the AddOns folder"
    );
}

#[test]
fn the_newest_release_is_installed_and_everything_about_it_is_recorded() {
    let env = Env::standard();
    let mut state = State::default();
    let (resolved, folders) = env.manager().add(&toaster(), None, &mut state).unwrap();
    assert_eq!(resolved.release.version, "0.2.0");
    assert_eq!(folders, vec!["Toaster"]);
    assert_eq!(
        fs::read_to_string(env.dir.path().join("Toaster/Core.lua")).unwrap(),
        "-- toaster 0.2.0\n"
    );
    let lock = state.get("csfh/brassware:toaster").unwrap();
    assert_eq!(lock.version, "0.2.0");
    assert_eq!(
        lock.sha256,
        wam::release::sha256_hex(fixture_bytes!("Toaster-0.2.0.zip"))
    );
    assert_eq!(
        (lock.publisher.as_str(), lock.signer.as_str()),
        ("example.test", alice_fp().as_str())
    );
    assert_eq!(
        *env.archives.asked.borrow(),
        vec![(
            "example.test".to_string(),
            "downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip".to_string()
        )],
        "the archive comes from the publisher's own site, at the path that was signed"
    );
}

#[test]
fn release_toml_and_its_signature_are_read_from_the_same_commit() {
    let env = Env::standard();
    env.manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap();
    let asked = env.github.files_asked_for.borrow();
    assert_eq!(
        *asked,
        vec![
            ("toaster/secwrap.toml".to_string(), Some("c2".to_string())),
            (
                "toaster/secwrap.toml.asc".to_string(),
                Some("c2".to_string())
            ),
        ],
        "both files at the newest commit that changed secwrap.toml, never at a moving branch"
    );
}

#[test]
fn an_unknown_publisher_is_asked_about_once_and_remembered_for_the_run() {
    let env = Env::standard();
    let manager = env.manager();
    let mut state = State::default();
    manager.add(&toaster(), None, &mut state).unwrap();
    manager.update(&toaster(), &mut state).unwrap();
    assert_eq!(env.user.questions.borrow().len(), 1);
    assert_eq!(env.user.questions.borrow()[0].publisher, "example.test");
    assert_eq!(
        manager.newly_trusted().get("example.test"),
        Some(&alice_fp())
    );
}

#[test]
fn a_pinned_publisher_is_not_asked_about_and_is_not_written_down_again() {
    let mut env = Env::standard();
    env.pins.insert("example.test".into(), alice_fp());
    env.user = FakeUser::absent();
    let manager = env.manager();
    manager
        .add(&toaster(), None, &mut State::default())
        .unwrap();
    assert!(env.user.questions.borrow().is_empty());
    assert!(manager.newly_trusted().is_empty());
}

#[test]
fn declining_the_publisher_installs_nothing() {
    let mut env = Env::standard();
    env.user = FakeUser::saying(false);
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert_eq!(
        error,
        ManagerError::Publisher(PublisherError::Declined("example.test".into()))
    );
    nothing_happened(&env);
}

#[test]
fn a_publisher_whose_key_changed_from_the_pin_is_refused_without_a_question() {
    let mut env = Env::standard();
    env.pins.insert("example.test".into(), fingerprint("bob"));
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(
            error,
            ManagerError::Publisher(PublisherError::Changed { .. })
        ),
        "{error:?}"
    );
    assert!(env.user.questions.borrow().is_empty());
    nothing_happened(&env);
}

#[test]
fn a_release_toml_edited_after_signing_is_refused_before_anything_is_downloaded() {
    let tampered = fixture!("secwrap-0.2.0.toml").replace("0.2.0", "9.9.9");
    let github = toaster_repository().file("toaster/secwrap.toml", Some("c2"), tampered.as_bytes());
    let env = Env::with(github);
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(
            &error,
            ManagerError::Release {
                reason: ReleaseError::Signature(VerifyError::BadSignature),
                ..
            }
        ),
        "{error:?}"
    );
    nothing_happened(&env);
}

#[test]
fn a_release_toml_signed_by_somebody_else_is_refused() {
    let env = Env::standard();
    let mut env = env;
    env.publishers = FakePublishers::serving("example.test", fixture!("mallory.pub.asc"));
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(
            &error,
            ManagerError::Release {
                reason: ReleaseError::Signature(VerifyError::UnknownSigner),
                ..
            }
        ),
        "{error:?}"
    );
    nothing_happened(&env);
}

#[test]
fn a_missing_signature_is_refused() {
    let github = toaster_repository().file("toaster/secwrap.toml.asc", Some("c2"), b"");
    let env = Env::with(github);
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(
            &error,
            ManagerError::Release {
                reason: ReleaseError::Signature(VerifyError::Unsigned),
                ..
            }
        ),
        "{error:?}"
    );
    nothing_happened(&env);
}

#[test]
fn an_archive_swapped_on_the_site_is_refused_and_nothing_is_unpacked() {
    let mut env = Env::standard();
    env.archives = env.archives.with(
        "example.test",
        "downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip",
        fixture_bytes!("Toaster-0.1.0.zip"),
    );
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(error, ManagerError::ArchiveMismatch { .. }),
        "{error:?}"
    );
    assert_eq!(
        env.installed_folders(),
        0,
        "the hash is checked before anything is unpacked"
    );
}

#[test]
fn a_genuine_release_for_another_package_is_refused() {
    // the publisher's own signed file for toaster, put where halo's would be
    let github = toaster_repository()
        .history("halo/secwrap.toml", &["h1"])
        .file(
            "halo/secwrap.toml",
            Some("h1"),
            fixture_bytes!("secwrap-0.2.0.toml"),
        )
        .file(
            "halo/secwrap.toml.asc",
            Some("h1"),
            fixture_bytes!("secwrap-0.2.0.toml.asc"),
        );
    let env = Env::with(github);
    let halo = PackageId::parse("csfh/brassware:halo").unwrap();
    let error = env
        .manager()
        .add(&halo, None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(
            &error,
            ManagerError::Release {
                reason: ReleaseError::WrongName { .. },
                ..
            }
        ),
        "{error:?}"
    );
    nothing_happened(&env);
}

#[test]
fn a_genuine_release_offered_for_another_repository_is_refused() {
    let github = toaster_repository()
        .history("toaster/secwrap.toml", &["x1"])
        .file(
            "toaster/secwrap.toml",
            Some("x1"),
            fixture_bytes!("secwrap-0.2.0.toml"),
        )
        .file(
            "toaster/secwrap.toml.asc",
            Some("x1"),
            fixture_bytes!("secwrap-0.2.0.toml.asc"),
        );
    let env = Env::with(github);
    let elsewhere = PackageId::parse("evil/fork:toaster").unwrap();
    let error = env
        .manager()
        .add(&elsewhere, None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(
            &error,
            ManagerError::Release {
                reason: ReleaseError::WrongRepo { .. },
                ..
            }
        ),
        "{error:?}"
    );
    nothing_happened(&env);
}

#[test]
fn an_expired_release_is_refused() {
    let github = toaster_repository()
        .file(
            "toaster/secwrap.toml",
            Some("c2"),
            fixture_bytes!("secwrap-expired.toml"),
        )
        .file(
            "toaster/secwrap.toml.asc",
            Some("c2"),
            fixture_bytes!("secwrap-expired.toml.asc"),
        );
    let env = Env::with(github);
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(
            &error,
            ManagerError::Release {
                reason: ReleaseError::Expired,
                ..
            }
        ),
        "{error:?}"
    );
    nothing_happened(&env);
}

#[test]
fn a_package_with_no_release_toml_has_no_release() {
    let env = Env::with(FakeGithub::default());
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert_eq!(
        error,
        ManagerError::NoRelease("csfh/brassware:toaster".into())
    );
}

#[test]
fn an_older_version_is_found_by_walking_the_history_of_release_toml() {
    let env = Env::standard();
    let mut state = State::default();
    let (resolved, _) = env
        .manager()
        .add(&toaster(), Some("0.1.0"), &mut state)
        .unwrap();
    assert_eq!(resolved.release.version, "0.1.0");
    assert_eq!(
        fs::read_to_string(env.dir.path().join("Toaster/Core.lua")).unwrap(),
        "-- toaster 0.1.0\n"
    );
    assert_eq!(env.archives.asked.borrow().len(), 1);
}

#[test]
fn a_version_that_was_never_released_is_not_found_and_a_malformed_one_is_refused() {
    let env = Env::standard();
    let error = env
        .manager()
        .add(&toaster(), Some("9.9.9"), &mut State::default())
        .unwrap_err();
    assert_eq!(
        error,
        ManagerError::VersionNotFound {
            package: "csfh/brassware:toaster".into(),
            version: "9.9.9".into()
        }
    );
    for bad in ["v0.1.0", "0.1", "latest", ""] {
        let r = env
            .manager()
            .add(&toaster(), Some(bad), &mut State::default());
        assert!(matches!(r, Err(ManagerError::BadVersion(_))), "{bad:?}");
    }
    nothing_happened(&env);
}

#[test]
fn an_old_release_that_does_not_verify_is_skipped_when_looking_for_a_pinned_version_but_never_returned()
 {
    // the newest commit's secwrap.toml is broken, the pinned 0.1.0 behind it is fine
    let github = toaster_repository().file("toaster/secwrap.toml", Some("c2"), b"garbage");
    let env = Env::with(github);
    let (resolved, _) = env
        .manager()
        .add(&toaster(), Some("0.1.0"), &mut State::default())
        .unwrap();
    assert_eq!(resolved.release.version, "0.1.0");
    // while "latest" is exactly the newest and does not fall back to an older one
    let env = Env::with(toaster_repository().file("toaster/secwrap.toml", Some("c2"), b"garbage"));
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert!(matches!(error, ManagerError::Release { .. }), "{error:?}");
}

#[test]
fn update_installs_a_newer_release_and_leaves_an_up_to_date_one_alone() {
    let env = Env::standard();
    let manager = env.manager();
    let mut state = State::default();
    manager.add(&toaster(), Some("0.1.0"), &mut state).unwrap();
    let outcome = manager.update(&toaster(), &mut state).unwrap();
    assert_eq!(
        outcome,
        Updated::Updated {
            from: "0.1.0".into(),
            to: "0.2.0".into(),
            folders: vec!["Toaster".into()]
        }
    );
    let again = manager.update(&toaster(), &mut state).unwrap();
    assert_eq!(
        again,
        Updated::UpToDate {
            version: "0.2.0".into()
        }
    );
    assert_eq!(
        env.archives.asked.borrow().len(),
        2,
        "an up-to-date update downloads nothing"
    );
}

#[test]
fn update_never_goes_back_to_an_older_release() {
    let env = Env::standard();
    let mut state = State::default();
    state.record("csfh/brassware:toaster", locked("0.3.0", &"ab".repeat(32)));
    let error = env.manager().update(&toaster(), &mut state).unwrap_err();
    assert_eq!(
        error,
        ManagerError::Downgrade {
            package: "csfh/brassware:toaster".into(),
            installed: "0.3.0".into(),
            found: "0.2.0".into()
        }
    );
    assert!(env.archives.asked.borrow().is_empty());
    assert_eq!(
        state.get("csfh/brassware:toaster").unwrap().version,
        "0.3.0"
    );
    // but asking for it by version is a decision of the user's
    let (resolved, _) = env
        .manager()
        .add(&toaster(), Some("0.1.0"), &mut state)
        .unwrap();
    assert_eq!(resolved.release.version, "0.1.0");
}

#[test]
fn the_same_version_published_with_another_archive_is_refused() {
    let env = Env::standard();
    let mut state = State::default();
    state.record("csfh/brassware:toaster", locked("0.2.0", &"00".repeat(32)));
    let error = env.manager().update(&toaster(), &mut state).unwrap_err();
    assert_eq!(
        error,
        ManagerError::SameVersionDifferentArchive {
            package: "csfh/brassware:toaster".into(),
            version: "0.2.0".into()
        }
    );
    let explicit = env
        .manager()
        .add(&toaster(), Some("0.2.0"), &mut state)
        .unwrap_err();
    assert!(
        matches!(explicit, ManagerError::SameVersionDifferentArchive { .. }),
        "an explicit request does not allow it either"
    );
    assert!(env.archives.asked.borrow().is_empty());
}

#[test]
fn a_package_never_changes_publisher_on_its_own_and_is_not_asked_about_it() {
    let env = Env::standard();
    let mut state = State::default();
    let mut elsewhere = locked("0.1.0", &"00".repeat(32));
    elsewhere.publisher = "other.example".into();
    state.record("csfh/brassware:toaster", elsewhere);
    let error = env.manager().update(&toaster(), &mut state).unwrap_err();
    assert_eq!(
        error,
        ManagerError::PublisherChanged {
            package: "csfh/brassware:toaster".into(),
            locked: "other.example".into(),
            found: "example.test".into()
        }
    );
    assert!(
        env.user.questions.borrow().is_empty(),
        "a repository write must not be one y/N away from a new publisher"
    );
    assert!(
        env.publishers.asked.borrow().is_empty(),
        "the new publisher's key was not even fetched"
    );
    assert!(env.archives.asked.borrow().is_empty());
}

#[test]
fn update_of_something_wam_did_not_install_is_an_error() {
    let env = Env::standard();
    let error = env
        .manager()
        .update(&toaster(), &mut State::default())
        .unwrap_err();
    assert_eq!(
        error,
        ManagerError::NotInstalled("csfh/brassware:toaster".into())
    );
}

#[test]
fn outdated_names_the_version_an_update_would_install_and_downloads_nothing() {
    let env = Env::standard();
    let mut state = State::default();
    state.record(
        "csfh/brassware:toaster",
        locked(
            "0.1.0",
            &wam::release::sha256_hex(fixture_bytes!("Toaster-0.1.0.zip")),
        ),
    );
    let report = env.manager().outdated(&state);
    assert_eq!(report.len(), 1);
    assert_eq!(report[0].0, "csfh/brassware:toaster");
    assert_eq!(report[0].1, Ok(Some("0.2.0".to_string())));
    assert!(env.archives.asked.borrow().is_empty());
}

#[test]
fn a_failure_to_reach_github_is_reported_as_that() {
    let mut github = toaster_repository();
    github.fail_history = true;
    let env = Env::with(github);
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(error, ManagerError::Github(GithubError::Network { .. })),
        "{error:?}"
    );
}

#[test]
fn a_publisher_that_cannot_be_reached_installs_nothing_even_when_it_is_pinned() {
    let mut env = Env::standard();
    env.pins.insert("example.test".into(), alice_fp());
    env.publishers = FakePublishers::none();
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(error, ManagerError::Publisher(PublisherError::Fetch { .. })),
        "{error:?}"
    );
    nothing_happened(&env);
}

#[test]
fn a_signature_file_that_is_not_text_is_refused_for_latest_and_skipped_when_looking_for_an_older_version()
 {
    let github =
        toaster_repository().file("toaster/secwrap.toml.asc", Some("c2"), &[0xff, 0xfe, 0x80]);
    let env = Env::with(github);
    let error = env
        .manager()
        .add(&toaster(), None, &mut State::default())
        .unwrap_err();
    assert!(
        matches!(
            &error,
            ManagerError::Release {
                reason: ReleaseError::Signature(VerifyError::MalformedSignature),
                ..
            }
        ),
        "{error:?}"
    );
    nothing_happened(&env);
    let github =
        toaster_repository().file("toaster/secwrap.toml.asc", Some("c2"), &[0xff, 0xfe, 0x80]);
    let env = Env::with(github);
    let (resolved, _) = env
        .manager()
        .add(&toaster(), Some("0.1.0"), &mut State::default())
        .unwrap();
    assert_eq!(resolved.release.version, "0.1.0");
}

#[test]
fn a_publishers_key_is_fetched_once_per_run_however_many_releases_are_looked_at() {
    // finding 0.1.0 walks the history past 0.2.0, and a second package from the same publisher follows
    let github = toaster_repository()
        .history("halo/secwrap.toml", &["h1"])
        .file(
            "halo/secwrap.toml",
            Some("h1"),
            fixture_bytes!("secwrap-wrong-name.toml"),
        )
        .file(
            "halo/secwrap.toml.asc",
            Some("h1"),
            fixture_bytes!("secwrap-wrong-name.toml.asc"),
        );
    let mut env = Env::with(github);
    env.pins.insert("example.test".into(), alice_fp());
    let manager = env.manager();
    manager
        .add(&toaster(), Some("0.1.0"), &mut State::default())
        .unwrap();
    let halo = PackageId::parse("csfh/brassware:halo").unwrap();
    manager.resolve(&halo, None, None, true).unwrap();
    assert_eq!(
        env.publishers.asked.borrow().len(),
        1,
        "{:?}",
        env.publishers.asked.borrow()
    );
}

#[test]
fn a_key_that_could_not_be_fetched_is_asked_for_again_and_not_remembered_as_missing() {
    let mut env = Env::standard();
    env.pins.insert("example.test".into(), alice_fp());
    env.publishers = FakePublishers::none();
    let manager = env.manager();
    assert!(
        manager
            .add(&toaster(), None, &mut State::default())
            .is_err()
    );
    assert!(
        manager
            .add(&toaster(), None, &mut State::default())
            .is_err()
    );
    assert_eq!(env.publishers.asked.borrow().len(), 2);
}
