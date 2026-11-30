//! Publishers: who a secwrap.toml says signed it, where their key is, and whether the user trusts that key.
//!
//! A secwrap.toml names its publisher (`brassware.csfh.dev`); the publisher's key is the file
//! `https://<publisher>/.well-known/secwrap/key.asc` (one OpenPGP key). Nothing built into wam says whom to trust: the
//! first time a publisher's key is seen the user is asked, with the fingerprint in front of them, and what they approve
//! is pinned. A key that later differs from the pin is refused, never asked about again in passing.
//!
//! The domain comes from a file that has not been verified (the signature needs the key, and the key needs the domain),
//! so it is held to a plain public DNS name before anything is fetched, and the fetch (in `api`) carries no credentials.

use crate::verify::{TrustedKeys, VerifyError};

pub const KEY_PATH: &str = "/.well-known/secwrap/key.asc";

#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub enum PublisherError {
    #[error(
        "{0:?} is not a publisher domain (a plain public DNS name: no address, port, path or local name)"
    )]
    BadDomain(String),
    #[error("could not fetch the publisher key from {domain}: {reason}")]
    Fetch { domain: String, reason: String },
    #[error("could not download the archive from {domain}: {reason}")]
    Archive { domain: String, reason: String },
    #[error("the key file of {domain} is not usable: {reason}")]
    BadKey { domain: String, reason: String },
    #[error(
        "the key of {domain} is not the one you trusted: you pinned {pinned}, it now serves {found}. If the publisher \
         really changed key, check the new fingerprint with them, then `wam publisher trust {domain}`"
    )]
    Changed {
        domain: String,
        pinned: String,
        found: String,
    },
    #[error("you did not trust the publisher {0}")]
    Declined(String),
    #[error(
        "{0} is a publisher you have not trusted yet, and this is not an interactive run: pass --trust-publisher {0}=FINGERPRINT"
    )]
    NotInteractive(String),
}

/// A name that can be asked for over the public internet: lower-case letters, digits and hyphens in labels of at most
/// 63 characters, at least two labels, a final label that is not all digits (so not an IP address), and not a name that
/// only means something on a local network. Returns it in lower case.
pub fn validate_domain(text: &str) -> Result<String, PublisherError> {
    let bad = || PublisherError::BadDomain(text.to_string());
    let name = text.to_ascii_lowercase();
    if name.is_empty() || name.len() > 253 || name != name.trim() {
        return Err(bad());
    }
    let labels: Vec<&str> = name.split('.').collect();
    if labels.len() < 2 {
        return Err(bad());
    }
    for label in &labels {
        let ok = !label.is_empty()
            && label.len() <= 63
            && !label.starts_with('-')
            && !label.ends_with('-')
            && label
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-');
        if !ok {
            return Err(bad());
        }
    }
    let last = labels[labels.len() - 1];
    if last.bytes().all(|b| b.is_ascii_digit()) {
        return Err(bad());
    }
    const LOCAL: &[&str] = &[
        "localhost",
        "local",
        "internal",
        "lan",
        "home",
        "corp",
        "intranet",
        "localdomain",
    ];
    if LOCAL.contains(&last) {
        return Err(bad());
    }
    Ok(name)
}

pub fn key_url(domain: &str) -> String {
    format!("https://{domain}{KEY_PATH}")
}

/// Fetches the armored key file a publisher serves.
pub trait PublisherKeys {
    fn key(&self, domain: &str) -> Result<String, PublisherError>;
}

/// Where a package's archive is: the publisher's own site, at the path its signed secwrap.toml names.
pub fn archive_url(domain: &str, path: &str) -> String {
    format!("https://{domain}/{path}")
}

/// Downloads an archive from the publisher's own site (`https://<domain>/<path>`). What it returns is not trusted: the
/// caller checks it against the signed SHA-256 before anything is unpacked.
pub trait PublisherArchives {
    fn archive(&self, domain: &str, path: &str) -> Result<Vec<u8>, PublisherError>;
}

/// What the user is asked, with everything that helps them decide.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Question {
    pub publisher: String,
    pub fingerprint: String,
    pub user_id: Option<String>,
    pub repo: String,
    pub package: String,
}

pub trait Approver {
    fn approve(&self, question: &Question) -> Result<bool, PublisherError>;
}

#[derive(Debug, PartialEq, Eq)]
pub enum PinDecision {
    Trusted,
    NeedsApproval,
    Changed { pinned: String, found: String },
}

/// What the key a publisher serves means against what the user pinned (upper-case hex, compared without case).
pub fn check_pin(pinned: Option<&str>, found: &str) -> PinDecision {
    match pinned {
        Some(p) if p.eq_ignore_ascii_case(found) => PinDecision::Trusted,
        Some(p) => PinDecision::Changed {
            pinned: p.to_ascii_uppercase(),
            found: found.to_ascii_uppercase(),
        },
        None => PinDecision::NeedsApproval,
    }
}

/// A publisher whose key has been accepted.
pub struct Established {
    pub keys: TrustedKeys,
    pub fingerprint: String,
    /// Not pinned before this run: the caller records `fingerprint` in wam.toml.
    pub newly_trusted: bool,
}

/// Fetches the publisher's key and decides whether to trust it: a pinned fingerprint must match; an unpinned one needs
/// `trust_flag` (a fingerprint given on the command line, which must match) or the user's approval.
pub fn establish(
    domain: &str,
    repo: &str,
    package: &str,
    source: &dyn PublisherKeys,
    pinned: Option<&str>,
    trust_flag: Option<&str>,
    approver: &dyn Approver,
) -> Result<Established, PublisherError> {
    let domain = validate_domain(domain)?;
    let text = source.key(&domain)?;
    let keys =
        TrustedKeys::parse_single(&text).map_err(|e: VerifyError| PublisherError::BadKey {
            domain: domain.clone(),
            reason: e.to_string(),
        })?;
    let fingerprint = keys.fingerprints().remove(0);
    match check_pin(pinned, &fingerprint) {
        PinDecision::Trusted => Ok(Established {
            keys,
            fingerprint,
            newly_trusted: false,
        }),
        PinDecision::Changed { pinned, found } => Err(PublisherError::Changed {
            domain,
            pinned,
            found,
        }),
        PinDecision::NeedsApproval => {
            if let Some(flag) = trust_flag {
                return match check_pin(Some(flag), &fingerprint) {
                    PinDecision::Trusted => Ok(Established {
                        keys,
                        fingerprint,
                        newly_trusted: true,
                    }),
                    _ => Err(PublisherError::Changed {
                        domain,
                        pinned: flag.to_ascii_uppercase(),
                        found: fingerprint,
                    }),
                };
            }
            let question = Question {
                publisher: domain.clone(),
                fingerprint: fingerprint.clone(),
                user_id: keys.user_id(),
                repo: repo.to_string(),
                package: package.to_string(),
            };
            if approver.approve(&question)? {
                Ok(Established {
                    keys,
                    fingerprint,
                    newly_trusted: true,
                })
            } else {
                Err(PublisherError::Declined(domain))
            }
        }
    }
}
