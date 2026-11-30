//! Publisher domains, pins, and the decision to trust a key.

#[macro_use]
mod common;

use common::{FakePublishers, FakeUser};
use wam::publisher::{PinDecision, PublisherError, check_pin, establish, validate_domain};
use wam::verify::TrustedKeys;

#[test]
fn a_public_dns_name_is_a_publisher_domain_and_is_lowercased() {
    for good in [
        "brassware.csfh.dev",
        "Example.TEST",
        "a-b.c.d.example",
        "xn--bcher-kva.example",
        "x.io",
    ] {
        assert_eq!(
            validate_domain(good).unwrap(),
            good.to_ascii_lowercase(),
            "{good}"
        );
    }
}

#[test]
fn anything_that_is_not_a_plain_public_name_is_refused_before_it_is_ever_fetched() {
    let long_label = format!("{}.example.com", "a".repeat(64));
    let too_long = format!("{}.com", ["abcdefghij"; 26].join("."));
    let bad = [
        "",
        " ",
        "localhost",
        "example",
        "1.2.3.4",
        "10.0.0.1",
        "[::1]",
        "::1",
        "a.b:8080",
        "a.b/x",
        "a.b?x=1",
        "a.b#c",
        "user@a.b",
        "a b.c",
        "a_b.c",
        "-a.b",
        "a-.b",
        ".a.b",
        "a..b",
        "a.b.",
        "foo.local",
        "printer.internal",
        "x.localhost",
        "nas.lan",
        "host.home",
        "a.b\n",
        "ex%2eample.com",
        "b\u{fc}cher.de",
        "http://a.b",
        "a.b ",
        &long_label,
        &too_long,
    ];
    for b in bad {
        assert!(
            matches!(validate_domain(b), Err(PublisherError::BadDomain(_))),
            "{b:?} should be refused"
        );
    }
}

#[test]
fn a_pin_is_trusted_when_equal_in_any_case_and_a_difference_is_a_change() {
    assert_eq!(check_pin(Some("abc123"), "ABC123"), PinDecision::Trusted);
    assert_eq!(check_pin(None, "ABC123"), PinDecision::NeedsApproval);
    assert_eq!(
        check_pin(Some("abc123"), "def456"),
        PinDecision::Changed {
            pinned: "ABC123".into(),
            found: "DEF456".into()
        }
    );
}

const DOMAIN: &str = "example.test";

fn alice_fp() -> String {
    common::fingerprint("alice")
}

fn establish_with(
    publishers: &FakePublishers,
    pinned: Option<&str>,
    flag: Option<&str>,
    user: &FakeUser,
) -> Result<wam::publisher::Established, PublisherError> {
    establish(
        DOMAIN,
        "csfh/brassware",
        "toaster",
        publishers,
        pinned,
        flag,
        user,
    )
}

#[test]
fn an_unpinned_publisher_is_asked_about_with_everything_needed_to_decide() {
    let publishers = FakePublishers::serving(DOMAIN, fixture!("alice.pub.asc"));
    let user = FakeUser::saying(true);
    let established = establish_with(&publishers, None, None, &user).unwrap();
    assert!(established.newly_trusted);
    assert_eq!(established.fingerprint, alice_fp());
    let asked = user.questions.borrow();
    assert_eq!(asked.len(), 1);
    assert_eq!(asked[0].publisher, DOMAIN);
    assert_eq!(asked[0].fingerprint, alice_fp());
    assert_eq!(
        (asked[0].repo.as_str(), asked[0].package.as_str()),
        ("csfh/brassware", "toaster")
    );
    assert!(
        asked[0]
            .user_id
            .as_deref()
            .is_some_and(|id| id.contains("alice")),
        "{:?}",
        asked[0].user_id
    );
}

#[test]
fn declining_trusts_nothing() {
    let publishers = FakePublishers::serving(DOMAIN, fixture!("alice.pub.asc"));
    let error = establish_with(&publishers, None, None, &FakeUser::saying(false))
        .err()
        .unwrap();
    assert_eq!(error, PublisherError::Declined(DOMAIN.into()));
}

#[test]
fn a_pinned_publisher_is_not_asked_again() {
    let publishers = FakePublishers::serving(DOMAIN, fixture!("alice.pub.asc"));
    let user = FakeUser::saying(false);
    let established = establish_with(
        &publishers,
        Some(&alice_fp().to_ascii_lowercase()),
        None,
        &user,
    )
    .unwrap();
    assert!(!established.newly_trusted);
    assert!(user.questions.borrow().is_empty());
}

#[test]
fn a_key_that_is_not_the_pinned_one_is_refused_and_never_turned_into_a_question() {
    // the domain now serves bob's key where alice's was pinned: a takeover, or a rotation the user has not checked
    let publishers = FakePublishers::serving(DOMAIN, fixture!("bob.pub.asc"));
    let user = FakeUser::saying(true);
    let error = establish_with(&publishers, Some(&alice_fp()), None, &user)
        .err()
        .unwrap();
    assert_eq!(
        error,
        PublisherError::Changed {
            domain: DOMAIN.into(),
            pinned: alice_fp(),
            found: common::fingerprint("bob")
        }
    );
    assert!(
        user.questions.borrow().is_empty(),
        "a changed key must not be one y/N away from trusted"
    );
}

#[test]
fn a_fingerprint_given_on_the_command_line_stands_in_for_the_question_and_must_match() {
    let publishers = FakePublishers::serving(DOMAIN, fixture!("alice.pub.asc"));
    let user = FakeUser::absent();
    let ok = establish_with(&publishers, None, Some(&alice_fp()), &user).unwrap();
    assert!(ok.newly_trusted);
    let wrong = establish_with(&publishers, None, Some(&common::fingerprint("bob")), &user);
    assert!(matches!(wrong, Err(PublisherError::Changed { .. })));
    assert!(user.questions.borrow().is_empty());
}

#[test]
fn without_a_person_to_ask_an_unpinned_publisher_is_refused() {
    let publishers = FakePublishers::serving(DOMAIN, fixture!("alice.pub.asc"));
    let error = establish_with(&publishers, None, None, &FakeUser::absent())
        .err()
        .unwrap();
    assert_eq!(error, PublisherError::NotInteractive(DOMAIN.into()));
}

#[test]
fn a_bad_domain_is_refused_without_anything_being_fetched() {
    let publishers = FakePublishers::serving(DOMAIN, fixture!("alice.pub.asc"));
    for bad in ["127.0.0.1", "localhost", "a.b:8080", "intranet.local"] {
        let r = establish(
            bad,
            "csfh/brassware",
            "toaster",
            &publishers,
            None,
            None,
            &FakeUser::saying(true),
        );
        assert!(matches!(r, Err(PublisherError::BadDomain(_))), "{bad}");
    }
    assert!(publishers.asked.borrow().is_empty());
}

#[test]
fn a_key_file_that_is_not_exactly_one_key_is_refused() {
    let two = format!("{}\n{}", fixture!("alice.pub.asc"), fixture!("bob.pub.asc"));
    for (what, text) in [
        ("two keys", two.as_str()),
        ("nothing", ""),
        ("not a key", "hello"),
        ("a signature", fixture!("secwrap-0.2.0.toml.asc")),
    ] {
        let publishers = FakePublishers::serving(DOMAIN, text);
        let user = FakeUser::saying(true);
        let r = establish_with(&publishers, None, None, &user);
        assert!(
            matches!(r, Err(PublisherError::BadKey { .. })),
            "{what}: {r:?}",
            r = r.err()
        );
        assert!(
            user.questions.borrow().is_empty(),
            "{what}: no question about a key that cannot be used"
        );
    }
}

#[test]
fn a_publisher_that_cannot_be_reached_is_an_error_and_not_a_pass() {
    let publishers = FakePublishers::none();
    let r = establish_with(
        &publishers,
        Some(&alice_fp()),
        None,
        &FakeUser::saying(true),
    );
    assert!(
        matches!(r, Err(PublisherError::Fetch { .. })),
        "even a pinned publisher needs its key"
    );
}

#[test]
fn parse_single_accepts_one_key_and_names_it() {
    let keys = TrustedKeys::parse_single(fixture!("alice.pub.asc")).unwrap();
    assert_eq!(keys.fingerprints(), vec![alice_fp()]);
}
