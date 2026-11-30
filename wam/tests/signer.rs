//! The publisher's side: secwrap.toml is rendered the way installers read it, signed through gpg, and checked before it
//! is kept.

#[macro_use]
mod common;

use common::*;
use wam::signer::{Gpg, GpgBinary, HostedKey, Release, SignError, check_hosted_key, render, sign};

fn toaster_release<'a>() -> Release<'a> {
    Release {
        archive: fixture_bytes!("Toaster-0.2.0.zip"),
        archive_path: "downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip",
        repo: "csfh/brassware",
        name: "toaster",
        version: "0.2.0",
        publisher: "example.test",
        expires: None,
    }
}

/// A gpg that answers with fixed text: here, alice's genuine signature over exactly the secwrap.toml that render makes.
struct FakeGpg {
    signature: Result<String, SignError>,
    key: Result<String, SignError>,
}

impl FakeGpg {
    fn alice() -> Self {
        FakeGpg {
            signature: Ok(fixture!("secwrap-0.2.0.toml.asc").into()),
            key: Ok(fixture!("alice.pub.asc").into()),
        }
    }
}

impl Gpg for FakeGpg {
    fn sign_detached(&self, _: &[u8], _: &str) -> Result<String, SignError> {
        self.signature.clone()
    }
    fn export_public(&self, _: &str) -> Result<String, SignError> {
        self.key.clone()
    }
}

#[test]
fn the_text_is_exactly_what_the_fixtures_have() {
    assert_eq!(
        render(&toaster_release()).unwrap(),
        fixture!("secwrap-0.2.0.toml")
    );
}

#[test]
fn the_archive_path_is_signed_as_given_and_an_expiry_can_be_added() {
    let text = render(&Release {
        archive_path: "files/toaster.zip",
        expires: Some("2027-06-01T00:00:00Z"),
        ..toaster_release()
    })
    .unwrap();
    assert!(
        text.contains("path = \"files/toaster.zip\"")
            && text.contains("expires = \"2027-06-01T00:00:00Z\""),
        "{text}"
    );
    let plain = render(&toaster_release()).unwrap();
    assert!(
        !plain.contains("tag =") && !plain.contains("file ="),
        "the format has no Release fields: {plain}"
    );
}

#[test]
fn a_release_an_installer_would_refuse_is_not_made() {
    let bad: Vec<(&str, Release)> = vec![
        (
            "version",
            Release {
                version: "v0.2",
                ..toaster_release()
            },
        ),
        (
            "name",
            Release {
                name: "Toaster",
                ..toaster_release()
            },
        ),
        (
            "repo",
            Release {
                repo: "csfh",
                ..toaster_release()
            },
        ),
        (
            "publisher",
            Release {
                publisher: "localhost",
                ..toaster_release()
            },
        ),
        (
            "publisher",
            Release {
                publisher: "10.0.0.1",
                ..toaster_release()
            },
        ),
        (
            "path",
            Release {
                archive_path: "../x.zip",
                ..toaster_release()
            },
        ),
        (
            "path",
            Release {
                archive_path: "x.tar.gz",
                ..toaster_release()
            },
        ),
        (
            "path",
            Release {
                archive_path: "https://evil.test/x.zip",
                ..toaster_release()
            },
        ),
        (
            "expires",
            Release {
                expires: Some("soon"),
                ..toaster_release()
            },
        ),
    ];
    for (what, release) in bad {
        assert!(
            matches!(render(&release), Err(SignError::Invalid(_))),
            "{what}"
        );
    }
}

#[test]
fn a_signed_release_is_checked_against_the_key_gpg_exports_before_it_is_kept() {
    let signed = sign(&toaster_release(), &FakeGpg::alice(), "ignored", NOW).unwrap();
    assert_eq!(signed.fingerprint, alice_fp());
    assert_eq!(signed.release_toml, fixture!("secwrap-0.2.0.toml"));
    assert_eq!(signed.signature, fixture!("secwrap-0.2.0.toml.asc"));
}

#[test]
fn a_signature_made_with_another_key_than_the_one_named_is_not_kept() {
    let gpg = FakeGpg {
        key: Ok(fixture!("bob.pub.asc").into()),
        ..FakeGpg::alice()
    };
    let error = sign(&toaster_release(), &gpg, "bob", NOW).unwrap_err();
    assert!(
        matches!(&error, SignError::SelfCheck(why) if why.contains("not the publisher's")),
        "{error:?}"
    );
}

#[test]
fn a_signature_that_is_not_for_this_text_is_not_kept() {
    let gpg = FakeGpg {
        signature: Ok(fixture!("alice.sig").into()),
        ..FakeGpg::alice()
    };
    let error = sign(&toaster_release(), &gpg, "alice", NOW).unwrap_err();
    assert!(matches!(error, SignError::SelfCheck(_)), "{error:?}");
    let empty = FakeGpg {
        signature: Ok(String::new()),
        ..FakeGpg::alice()
    };
    assert!(matches!(
        sign(&toaster_release(), &empty, "alice", NOW),
        Err(SignError::SelfCheck(_))
    ));
}

#[test]
fn a_gpg_failure_is_reported_as_one() {
    let gpg = FakeGpg {
        signature: Err(SignError::Gpg("no secret key".into())),
        ..FakeGpg::alice()
    };
    assert_eq!(
        sign(&toaster_release(), &gpg, "alice", NOW).unwrap_err(),
        SignError::Gpg("no secret key".into())
    );
    let missing = GpgBinary {
        program: "definitely-not-a-gpg".into(),
        home: None,
    };
    let error = missing.sign_detached(b"x", "k").unwrap_err();
    assert!(
        matches!(&error, SignError::Gpg(why) if why.contains("could not run")),
        "{error:?}"
    );
}

#[test]
fn the_hosted_key_is_compared_with_the_key_that_signed() {
    let same = FakePublishers::serving("example.test", fixture!("alice.pub.asc"));
    assert_eq!(
        check_hosted_key(&same, "example.test", &alice_fp()),
        HostedKey::Matches
    );
    assert_eq!(
        check_hosted_key(&same, "Example.Test", &alice_fp().to_lowercase()),
        HostedKey::Matches
    );
    let other = FakePublishers::serving("example.test", fixture!("bob.pub.asc"));
    assert_eq!(
        check_hosted_key(&other, "example.test", &alice_fp()),
        HostedKey::Differs {
            hosted: fingerprint("bob")
        }
    );
    let none = FakePublishers::none();
    assert!(matches!(
        check_hosted_key(&none, "example.test", &alice_fp()),
        HostedKey::Unreachable(_)
    ));
    assert!(matches!(
        check_hosted_key(&none, "localhost", &alice_fp()),
        HostedKey::Unreachable(_)
    ));
    let garbage = FakePublishers::serving("example.test", "not a key");
    assert!(matches!(
        check_hosted_key(&garbage, "example.test", &alice_fp()),
        HostedKey::Unreachable(_)
    ));
}

#[cfg(unix)]
mod with_real_gpg {
    use super::*;
    use std::path::Path;
    use std::process::{Command, Stdio};
    use wam::manager::ManagerError;
    use wam::release::ReleaseError;
    use wam::state::State;
    use wam::verify::VerifyError;

    /// A throwaway GNUPGHOME (a short path: gpg-agent's socket cannot have a long one), with the agent stopped at the end.
    struct Home(tempfile::TempDir);

    impl Home {
        fn new() -> Option<Home> {
            Command::new("gpg")
                .arg("--version")
                .stdout(Stdio::null())
                .status()
                .ok()?;
            let dir = tempfile::Builder::new()
                .prefix("g")
                .tempdir_in("/tmp")
                .ok()?;
            std::fs::set_permissions(
                dir.path(),
                std::os::unix::fs::PermissionsExt::from_mode(0o700),
            )
            .ok()?;
            Some(Home(dir))
        }
        fn gpg(&self, args: &[&str]) -> String {
            let out = Command::new("gpg")
                .env("GNUPGHOME", self.0.path())
                .args(args)
                .stderr(Stdio::null())
                .output()
                .unwrap();
            assert!(out.status.success(), "gpg {args:?}");
            String::from_utf8_lossy(&out.stdout).into_owned()
        }
        fn new_key(&self, who: &str) -> String {
            self.gpg(&[
                "--batch",
                "--pinentry-mode",
                "loopback",
                "--passphrase",
                "",
                "--quick-gen-key",
                &format!("{who} <{who}@example.invalid>"),
                "ed25519",
                "sign,cert",
                "never",
            ]);
            let listing = self.gpg(&[
                "--with-colons",
                "--list-keys",
                &format!("{who}@example.invalid"),
            ]);
            listing
                .lines()
                .find(|l| l.starts_with("fpr"))
                .unwrap()
                .split(':')
                .nth(9)
                .unwrap()
                .to_string()
        }
        fn binary(&self) -> GpgBinary {
            GpgBinary {
                program: "gpg".into(),
                home: Some(self.0.path().to_path_buf()),
            }
        }
    }

    impl Drop for Home {
        fn drop(&mut self) {
            let _ = Command::new("gpgconf")
                .env("GNUPGHOME", self.0.path())
                .args(["--kill", "gpg-agent"])
                .status();
        }
    }

    fn now() -> i64 {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_secs() as i64
    }

    fn skipped() {
        eprintln!("skipped: gpg is not installed");
    }

    #[test]
    fn a_release_signed_by_real_gpg_passes_the_installers_check_and_a_changed_byte_does_not() {
        let Some(home) = Home::new() else {
            return skipped();
        };
        let fp = home.new_key("pub");
        let signed = sign(&toaster_release(), &home.binary(), &fp, now()).unwrap();
        assert_eq!(signed.fingerprint, fp);
        let key =
            wam::verify::TrustedKeys::parse_single(&home.binary().export_public(&fp).unwrap())
                .unwrap();
        let mut changed = signed.release_toml.clone().into_bytes();
        changed[10] ^= 1;
        assert_eq!(
            key.verify_detached(&changed, &signed.signature)
                .unwrap_err(),
            VerifyError::BadSignature
        );
        assert!(
            key.verify_detached(signed.release_toml.as_bytes(), &signed.signature)
                .is_ok()
        );
    }

    #[test]
    fn signing_with_a_key_gpg_does_not_have_is_an_error() {
        let Some(home) = Home::new() else {
            return skipped();
        };
        let error = sign(&toaster_release(), &home.binary(), &"AB".repeat(20), now()).unwrap_err();
        assert!(matches!(error, SignError::Gpg(_)), "{error:?}");
    }

    #[test]
    fn what_the_signer_makes_is_what_the_installer_accepts_from_the_publishers_key_to_the_unpacked_folder()
     {
        let Some(home) = Home::new() else {
            return skipped();
        };
        let fp = home.new_key("pub");
        let signed = sign(&toaster_release(), &home.binary(), &fp, now()).unwrap();
        let github = toaster_repository()
            .history("toaster/secwrap.toml", &["s1"])
            .file(
                "toaster/secwrap.toml",
                Some("s1"),
                signed.release_toml.as_bytes(),
            )
            .file(
                "toaster/secwrap.toml.asc",
                Some("s1"),
                signed.signature.as_bytes(),
            );
        let mut env = Env::with(github);
        env.publishers =
            FakePublishers::serving("example.test", &home.binary().export_public(&fp).unwrap());
        env.now = now();
        let mut state = State::default();
        let (resolved, folders) = env.manager().add(&toaster(), None, &mut state).unwrap();
        assert_eq!(
            (resolved.signer.as_str(), folders),
            (fp.as_str(), vec!["Toaster".to_string()])
        );
        assert!(Path::new(&env.dir.path().join("Toaster/Core.lua")).exists());
        // and a release whose archive was rebuilt after signing is refused by the same installer
        let swapped = toaster_repository()
            .history("toaster/secwrap.toml", &["s1"])
            .file(
                "toaster/secwrap.toml",
                Some("s1"),
                signed.release_toml.as_bytes(),
            )
            .file(
                "toaster/secwrap.toml.asc",
                Some("s1"),
                signed.signature.as_bytes(),
            );
        let mut env = Env::with(swapped);
        env.archives = env.archives.with(
            "example.test",
            "downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip",
            fixture_bytes!("Toaster-0.1.0.zip"),
        );
        env.publishers =
            FakePublishers::serving("example.test", &home.binary().export_public(&fp).unwrap());
        env.now = now();
        let error = env
            .manager()
            .add(&toaster(), None, &mut State::default())
            .unwrap_err();
        assert!(
            matches!(error, ManagerError::ArchiveMismatch { .. }),
            "{error:?}"
        );
        let _ = ReleaseError::Expired;
    }
}
