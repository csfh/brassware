//! secwrap.toml: the format, and the chain that must hold before anything in it is believed.

#[macro_use]
mod common;

use wam::release::{ReleaseError, ReleaseFile, sha256_matches, verify_release};
use wam::verify::{TrustedKeys, VerifyError};

const NOW: i64 = 1_795_000_000; // late 2026: after the fixtures were made, long after 2020

fn alice() -> TrustedKeys {
    TrustedKeys::parse(&[fixture!("alice.pub.asc")]).unwrap()
}

fn good() -> (&'static str, &'static str) {
    (
        fixture!("secwrap-0.2.0.toml"),
        fixture!("secwrap-0.2.0.toml.asc"),
    )
}

fn verify(toml: &str, asc: &str) -> Result<wam::release::VerifiedRelease, ReleaseError> {
    verify_release(
        toml.as_bytes(),
        asc,
        &alice(),
        "csfh/brassware",
        "toaster",
        NOW,
    )
}

#[test]
fn a_release_file_is_read_with_all_its_fields() {
    let release = ReleaseFile::parse(good().0.as_bytes()).unwrap();
    assert_eq!(release.format, 1);
    assert_eq!(release.publisher, "example.test");
    assert_eq!(
        (release.repo.as_str(), release.name.as_str()),
        ("csfh/brassware", "toaster")
    );
    assert_eq!(release.version, "0.2.0");
    assert_eq!(
        release.archive.path,
        "downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip"
    );
    assert_eq!(release.archive.sha256.len(), 64);
}

#[test]
fn the_publisher_can_be_read_before_anything_is_verified() {
    assert_eq!(
        wam::release::peek_publisher(good().0.as_bytes()).unwrap(),
        "example.test"
    );
    assert!(wam::release::peek_publisher(b"not toml at all [").is_err());
}

fn with(replace: &str, by: &str) -> String {
    let text = good().0.replace(replace, by);
    assert_ne!(text, good().0, "the test must change something: {replace}");
    text
}

#[test]
fn a_file_that_is_not_exactly_the_format_is_refused() {
    let unknown = format!("{}surprise = 1\n", good().0);
    assert!(
        matches!(
            ReleaseFile::parse(unknown.as_bytes()),
            Err(ReleaseError::Malformed(_))
        ),
        "an unknown field"
    );
    let nested = format!("{}extra = 1\n", good().0);
    assert!(
        matches!(
            ReleaseFile::parse(nested.as_bytes()),
            Err(ReleaseError::Malformed(_))
        ),
        "an unknown archive field"
    );
    let missing = good().0.replace("name = \"toaster\"\n", "");
    assert!(
        matches!(
            ReleaseFile::parse(missing.as_bytes()),
            Err(ReleaseError::Malformed(_))
        ),
        "a missing field"
    );
    assert!(
        matches!(
            ReleaseFile::parse(&[0xff, 0xfe]),
            Err(ReleaseError::Malformed(_))
        ),
        "not text"
    );
    assert_eq!(
        ReleaseFile::parse(with("format = 1", "format = 2").as_bytes()),
        Err(ReleaseError::UnsupportedFormat(2))
    );
}

#[test]
fn field_values_that_could_do_harm_are_refused() {
    let bad_version = |v: &str| {
        ReleaseFile::parse(with("version = \"0.2.0\"", &format!("version = \"{v}\"")).as_bytes())
    };
    for v in ["v0.2.0", "0.2", "latest", "", "0.2.0 "] {
        assert!(
            matches!(bad_version(v), Err(ReleaseError::BadVersion(_))),
            "{v:?}"
        );
    }
    let hash = good()
        .0
        .lines()
        .find(|l| l.starts_with("sha256"))
        .unwrap()
        .to_string();
    for h in [
        "sha256 = \"abc\"",
        "sha256 = \"zz0fa34fc7966c2d557db70efda087737fda2fe5b80fff66040a5b612daf33dc\"",
    ] {
        let r = ReleaseFile::parse(good().0.replace(&hash, h).as_bytes());
        assert!(matches!(r, Err(ReleaseError::BadHash(_))), "{h}");
    }
    let path_line = "path = \"downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip\"";
    for path in [
        "",
        "/abs/x.zip",
        "a//b.zip",
        "a/./b.zip",
        "a/../b.zip",
        "../x.zip",
        "a/b/",
        "a/b.exe",
        "a/b.zip.exe",
        "a/.zip",
        "a/b%2e.zip",
        "a\\b.zip",
        "a/b c.zip",
        "a@evil.test/b.zip",
        "a/b?x=1.zip",
        "a/b#x.zip",
        "a:80/b.zip",
        "https://evil.test/x.zip",
        "//evil.test/x.zip",
        ".hidden/x.zip",
        "-x/y.zip",
    ] {
        let r = ReleaseFile::parse(with(path_line, &format!("path = \"{path}\"")).as_bytes());
        assert!(
            matches!(r, Err(ReleaseError::BadArchivePath(_))),
            "{path:?}: {r:?}"
        );
    }
    // every part is fine, the whole is too long
    let too_long = format!("{}x.zip", "a/".repeat(200));
    assert!(matches!(
        ReleaseFile::parse(with(path_line, &format!("path = \"{too_long}\"")).as_bytes()),
        Err(ReleaseError::BadArchivePath(_))
    ));
    for path in [
        "x.zip",
        "downloads/addons/toaster/0.2.0/toaster-0.2.0.zip",
        "a/b-c_d.e/F-1.0.zip",
    ] {
        let r = ReleaseFile::parse(with(path_line, &format!("path = \"{path}\"")).as_bytes());
        assert!(r.is_ok(), "{path:?}: {r:?}");
    }
    // the old fields are gone: a file that still names a Release is not a release file of this wam
    for old in ["tag = \"toaster-v0.2.0\"", "file = \"Toaster-0.2.0.zip\""] {
        let r = ReleaseFile::parse(with(path_line, &format!("{path_line}\n{old}")).as_bytes());
        assert!(matches!(r, Err(ReleaseError::Malformed(_))), "{old}: {r:?}");
    }
    let text = with(
        "version = \"0.2.0\"\n",
        "version = \"0.2.0\"\nexpires = \"tomorrow\"\n",
    );
    assert!(matches!(
        ReleaseFile::parse(text.as_bytes()),
        Err(ReleaseError::BadExpires(_))
    ));
}

#[test]
fn versions_are_compared_as_versions_and_not_as_text() {
    let ten = ReleaseFile::parse(with("0.2.0\"\n", "0.10.0\"\n").as_bytes()).unwrap();
    let nine = ReleaseFile::parse(with("0.2.0\"\n", "0.9.0\"\n").as_bytes()).unwrap();
    assert!(ten.semver() > nine.semver());
    assert!("0.10.0" < "0.9.0", "as text it would sort the other way");
}

#[test]
fn a_genuinely_signed_release_passes_and_names_its_signer() {
    let verified = verify(good().0, good().1).unwrap();
    assert_eq!(verified.release.version, "0.2.0");
    let alice_fp = common::fingerprint("alice");
    assert_eq!(verified.signer, alice_fp);
    assert!(verified.signed_at > 1_700_000_000);
}

#[test]
fn the_repository_name_is_not_case_sensitive_but_must_match() {
    let ok = verify_release(
        good().0.as_bytes(),
        good().1,
        &alice(),
        "CSFH/Brassware",
        "toaster",
        NOW,
    );
    assert!(ok.is_ok());
    let other = verify_release(
        good().0.as_bytes(),
        good().1,
        &alice(),
        "csfh/other",
        "toaster",
        NOW,
    );
    assert_eq!(
        other.unwrap_err(),
        ReleaseError::WrongRepo {
            expected: "csfh/other".into(),
            found: "csfh/brassware".into()
        }
    );
}

#[test]
fn a_genuine_release_of_another_package_or_repository_is_refused() {
    // your own signed file for halo, offered as toaster; or for another repository
    let wrong_name = verify(
        fixture!("secwrap-wrong-name.toml"),
        fixture!("secwrap-wrong-name.toml.asc"),
    );
    assert_eq!(
        wrong_name.unwrap_err(),
        ReleaseError::WrongName {
            expected: "toaster".into(),
            found: "halo".into()
        }
    );
    let wrong_repo = verify(
        fixture!("secwrap-wrong-repo.toml"),
        fixture!("secwrap-wrong-repo.toml.asc"),
    );
    assert!(matches!(
        wrong_repo.unwrap_err(),
        ReleaseError::WrongRepo { .. }
    ));
}

#[test]
fn an_expired_release_is_refused_and_the_same_file_is_fine_before_it_expires() {
    let (toml, asc) = (
        fixture!("secwrap-expired.toml"),
        fixture!("secwrap-expired.toml.asc"),
    );
    assert_eq!(verify(toml, asc).unwrap_err(), ReleaseError::Expired);
    let before = verify_release(
        toml.as_bytes(),
        asc,
        &alice(),
        "csfh/brassware",
        "toaster",
        1_500_000_000,
    );
    assert!(before.is_ok(), "{before:?}");
}

#[test]
fn signed_files_that_are_not_the_format_are_still_refused() {
    let unknown = verify(
        fixture!("secwrap-unknown-field.toml"),
        fixture!("secwrap-unknown-field.toml.asc"),
    );
    assert!(matches!(unknown.unwrap_err(), ReleaseError::Malformed(_)));
    let newer = verify(
        fixture!("secwrap-format2.toml"),
        fixture!("secwrap-format2.toml.asc"),
    );
    assert_eq!(newer.unwrap_err(), ReleaseError::UnsupportedFormat(2));
}

#[test]
fn the_signature_is_checked_before_the_text_is_believed() {
    // nonsense text with a valid signature for something else: the signature is what fails, not the parse
    let nonsense = verify("this is not toml [", good().1);
    assert_eq!(
        nonsense.unwrap_err(),
        ReleaseError::Signature(VerifyError::BadSignature)
    );
    let tampered = verify(
        &with("version = \"0.2.0\"", "version = \"9.9.9\""),
        good().1,
    );
    assert_eq!(
        tampered.unwrap_err(),
        ReleaseError::Signature(VerifyError::BadSignature)
    );
    let swapped_hash = good().0.replace(
        &good().0[good().0.find("sha256 = \"").unwrap() + 10..][..8],
        "00000000",
    );
    assert_eq!(
        verify(&swapped_hash, good().1).unwrap_err(),
        ReleaseError::Signature(VerifyError::BadSignature)
    );
}

#[test]
fn no_signature_or_the_wrong_key_means_no_release() {
    assert_eq!(
        verify(good().0, "").unwrap_err(),
        ReleaseError::Signature(VerifyError::Unsigned)
    );
    let bob = TrustedKeys::parse(&[fixture!("bob.pub.asc")]).unwrap();
    let wrong_key = verify_release(
        good().0.as_bytes(),
        good().1,
        &bob,
        "csfh/brassware",
        "toaster",
        NOW,
    );
    assert_eq!(
        wrong_key.unwrap_err(),
        ReleaseError::Signature(VerifyError::UnknownSigner)
    );
}

#[test]
fn the_archive_must_be_exactly_the_bytes_that_were_signed_for() {
    let release = ReleaseFile::parse(good().0.as_bytes()).unwrap();
    assert!(sha256_matches(
        fixture_bytes!("Toaster-0.2.0.zip"),
        &release.archive.sha256
    ));
    assert!(
        !sha256_matches(fixture_bytes!("Toaster-0.1.0.zip"), &release.archive.sha256),
        "another version's zip"
    );
    let mut tampered = fixture_bytes!("Toaster-0.2.0.zip").to_vec();
    tampered.push(0);
    assert!(
        !sha256_matches(&tampered, &release.archive.sha256),
        "one byte more"
    );
    assert!(sha256_matches(
        fixture_bytes!("Toaster-0.2.0.zip"),
        &release.archive.sha256.to_uppercase()
    ));
    assert!(
        !sha256_matches(b"", ""),
        "an empty expectation matches nothing"
    );
}

#[test]
fn what_is_written_is_what_is_read() {
    let release = ReleaseFile::parse(good().0.as_bytes()).unwrap();
    assert_eq!(
        release.render().unwrap(),
        good().0,
        "the fixture, byte for byte"
    );
    let expiring = ReleaseFile {
        expires: Some("2027-06-01T00:00:00Z".into()),
        ..release.clone()
    };
    assert_eq!(
        ReleaseFile::parse(expiring.render().unwrap().as_bytes()).unwrap(),
        expiring
    );
}

#[test]
fn a_value_the_format_refuses_or_that_would_not_come_back_is_not_written() {
    let release = ReleaseFile::parse(good().0.as_bytes()).unwrap();
    let bad_name = ReleaseFile {
        name: "My.Addon".into(),
        ..release.clone()
    };
    assert_eq!(
        bad_name.render(),
        Err(ReleaseError::BadName("My.Addon".into()))
    );
    // a quote and a line break that would add a field, or smuggle another value in
    for expires in [
        "2027-06-01T00:00:00Z\"\nsurprise = \"x",
        "\\u0032027-06-01T00:00:00Z",
    ] {
        let sneaky = ReleaseFile {
            expires: Some(expires.into()),
            ..release.clone()
        };
        assert!(sneaky.render().is_err(), "{expires:?}");
    }
    let escaped = ReleaseFile {
        publisher: "example\\u002etest".into(),
        ..release.clone()
    };
    assert!(
        matches!(escaped.render(), Err(ReleaseError::Malformed(_))),
        "an escape that reads back as another value"
    );
}

#[test]
fn the_next_release_is_the_same_package_and_strictly_later() {
    let released = ReleaseFile::parse(good().0.as_bytes()).unwrap(); // toaster 0.2.0
    let next = |version: &str| released.allows_next("csfh/brassware", "toaster", version);
    assert_eq!(next("0.2.1"), Ok(()));
    assert_eq!(next("0.10.0"), Ok(()), "as versions, not as text");
    assert_eq!(next("0.3.0-rc.1"), Ok(()));
    assert_eq!(
        released.allows_next("CSFH/Brassware", "toaster", "1.0.0"),
        Ok(())
    );
    assert!(matches!(
        next("0.2.0"),
        Err(ReleaseError::AlreadyReleased { .. })
    ));
    assert!(matches!(
        next("0.1.9"),
        Err(ReleaseError::OlderThanReleased { .. })
    ));
    assert!(
        matches!(
            next("0.2.0-rc.1"),
            Err(ReleaseError::OlderThanReleased { .. })
        ),
        "a prerelease of what is released comes before it"
    );
    assert_eq!(next("0.3"), Err(ReleaseError::BadVersion("0.3".into())));
    assert!(matches!(
        released.allows_next("csfh/brassware", "halo", "1.0.0"),
        Err(ReleaseError::PreviousIsAnother { .. })
    ));
    assert!(matches!(
        released.allows_next("other/repo", "toaster", "1.0.0"),
        Err(ReleaseError::PreviousIsAnother { .. })
    ));
}
