//! Detached signatures over bytes, against the fixtures made by tests/fixtures/make.sh (real gpg, throwaway keys).

#[macro_use]
mod common;

use wam::verify::{TrustedKeys, VerifyError, within_validity};

fn trusting(keys: &[&str]) -> TrustedKeys {
    TrustedKeys::parse(keys).expect("the fixture keys parse")
}

#[test]
fn a_file_signed_by_the_primary_key_verifies() {
    let keys = trusting(&[fixture!("alice.pub.asc")]);
    let signed = keys
        .verify_detached(fixture_bytes!("alice.payload"), fixture!("alice.sig"))
        .unwrap();
    assert_eq!(signed.signer, common::fingerprint("alice"));
    assert!(signed.signed_at > 1_700_000_000);
}

#[test]
fn a_file_signed_by_a_signing_subkey_names_the_primary_key_as_the_signer() {
    let keys = trusting(&[fixture!("bob.pub.asc")]);
    let signed = keys
        .verify_detached(fixture_bytes!("bob.payload"), fixture!("bob.sig"))
        .unwrap();
    assert_eq!(signed.signer, common::fingerprint("bob"));
}

#[test]
fn any_of_several_trusted_keys_will_do() {
    let keys = trusting(&[fixture!("alice.pub.asc"), fixture!("bob.pub.asc")]);
    let bob = keys
        .verify_detached(fixture_bytes!("bob.payload"), fixture!("bob.sig"))
        .unwrap();
    let alice = keys
        .verify_detached(fixture_bytes!("alice.payload"), fixture!("alice.sig"))
        .unwrap();
    assert_eq!(
        (bob.signer, alice.signer),
        (common::fingerprint("bob"), common::fingerprint("alice"))
    );
}

#[test]
fn a_file_signed_by_a_key_that_is_not_trusted_is_refused() {
    let keys = trusting(&[fixture!("alice.pub.asc")]);
    let error = keys
        .verify_detached(fixture_bytes!("mallory.payload"), fixture!("mallory.sig"))
        .unwrap_err();
    assert_eq!(error, VerifyError::UnknownSigner);
}

#[test]
fn a_file_changed_after_signing_is_refused_by_even_one_byte() {
    let keys = trusting(&[fixture!("alice.pub.asc")]);
    let mut changed = fixture_bytes!("alice.payload").to_vec();
    changed[0] ^= 1;
    assert_eq!(
        keys.verify_detached(&changed, fixture!("alice.sig"))
            .unwrap_err(),
        VerifyError::BadSignature
    );
    let mut longer = fixture_bytes!("alice.payload").to_vec();
    longer.push(b'\n');
    assert_eq!(
        keys.verify_detached(&longer, fixture!("alice.sig"))
            .unwrap_err(),
        VerifyError::BadSignature
    );
}

#[test]
fn a_signature_made_for_another_file_is_refused() {
    let keys = trusting(&[fixture!("alice.pub.asc")]);
    let error = keys
        .verify_detached(fixture_bytes!("secwrap-0.2.0.toml"), fixture!("alice.sig"))
        .unwrap_err();
    assert_eq!(error, VerifyError::BadSignature);
}

#[test]
fn no_signature_means_no_trust() {
    let keys = trusting(&[fixture!("alice.pub.asc")]);
    assert_eq!(
        keys.verify_detached(fixture_bytes!("alice.payload"), "")
            .unwrap_err(),
        VerifyError::Unsigned
    );
    assert_eq!(
        keys.verify_detached(fixture_bytes!("alice.payload"), "  \n")
            .unwrap_err(),
        VerifyError::Unsigned
    );
}

#[test]
fn a_signature_that_is_not_a_signature_is_refused() {
    let keys = trusting(&[fixture!("alice.pub.asc")]);
    let error = keys
        .verify_detached(fixture_bytes!("alice.payload"), "this is not armour")
        .unwrap_err();
    assert_eq!(error, VerifyError::MalformedSignature);
}

#[test]
fn a_revoked_key_is_refused_even_for_a_good_signature() {
    let keys = trusting(&[fixture!("alice-revoked.pub.asc")]);
    let error = keys
        .verify_detached(fixture_bytes!("alice.payload"), fixture!("alice.sig"))
        .unwrap_err();
    assert_eq!(error, VerifyError::Revoked);
}

#[test]
fn no_trusted_key_at_all_is_an_error_and_never_a_pass() {
    assert_eq!(
        TrustedKeys::parse(&[]).err(),
        Some(VerifyError::NoTrustedKeys)
    );
    assert!(TrustedKeys::parse(&["not a key"]).is_err());
}

#[test]
fn a_file_signed_before_the_key_existed_is_refused() {
    let keys = trusting(&[fixture!("carol.pub.asc")]);
    let error = keys
        .verify_detached(fixture_bytes!("carol.payload"), fixture!("carol.sig"))
        .unwrap_err();
    assert_eq!(error, VerifyError::OutsideValidity);
}

#[test]
fn a_file_signed_after_the_key_expired_is_refused() {
    let keys = trusting(&[fixture!("dave.pub.asc")]);
    let error = keys
        .verify_detached(fixture_bytes!("dave.payload"), fixture!("dave.sig"))
        .unwrap_err();
    assert_eq!(error, VerifyError::OutsideValidity);
}

#[test]
fn a_file_signed_with_a_subkey_after_the_subkey_expired_is_refused() {
    let keys = trusting(&[fixture!("erin.pub.asc")]);
    let error = keys
        .verify_detached(fixture_bytes!("erin.payload"), fixture!("erin.sig"))
        .unwrap_err();
    assert_eq!(error, VerifyError::OutsideValidity);
}

#[test]
fn a_signature_counts_only_while_the_key_is_valid() {
    assert!(
        within_validity(100, None, 100),
        "the moment the key was made"
    );
    assert!(
        within_validity(100, None, 5_000_000),
        "a key that never expires"
    );
    assert!(within_validity(100, Some(50), 149), "just before the end");
    assert!(!within_validity(100, Some(50), 150), "at the end");
    assert!(
        !within_validity(100, Some(50), 99),
        "before the key existed"
    );
}
