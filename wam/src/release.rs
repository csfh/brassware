//! `secwrap.toml`: a package's version and the SHA-256 of its release archive, signed by its publisher.
//!
//! ```toml
//! format    = 1
//! publisher = "brassware.csfh.dev"   # whose key signed this; the key is served at /.well-known/secwrap/key.asc
//! repo      = "csfh/brassware"       # bound: a release is refused for any other repository...
//! name      = "toaster"              # ...or any other package
//! version   = "0.2.0"                # semver
//! expires   = "2027-06-01T00:00:00Z" # optional, RFC 3339 in quotes
//!
//! [archive]
//! path   = "downloads/addons/toaster/0.2.0/toaster-0.2.0.zip"  # a zip on the publisher's site: https://<publisher>/<path>
//! sha256 = "..."
//! ```
//!
//! The file is read strictly: a field wam does not know could change what the file means, so it is an error until the
//! format number is raised. The chain in [`verify_release`] is: the signature first (over the exact bytes), and only
//! then the text, whose `repo` and `name` must be the ones asked for. The one field read earlier is `publisher`
//! ([`peek_publisher`]), and only to decide where to fetch the key that the signature is then checked against.

use semver::Version;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use time::OffsetDateTime;
use time::format_description::well_known::Rfc3339;

use crate::verify::{TrustedKeys, VerifyError};

pub const FORMAT: u32 = 1;

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ReleaseFile {
    pub format: u32,
    pub publisher: String,
    pub repo: String,
    pub name: String,
    pub version: String,
    pub expires: Option<String>,
    pub archive: Archive,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Archive {
    /// Where the archive is on the publisher's own site: `https://<publisher>/<path>`. A path, not a URL, so that what is
    /// signed cannot name another host.
    pub path: String,
    pub sha256: String,
}

#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub enum ReleaseError {
    #[error("secwrap.toml is not valid: {0}")]
    Malformed(String),
    #[error("secwrap.toml has format {0}, which this wam does not know")]
    UnsupportedFormat(u32),
    #[error("{0:?} is not a version (x.y.z)")]
    BadVersion(String),
    #[error("{0:?} is not a SHA-256 (64 hexadecimal digits)")]
    BadHash(String),
    #[error(
        "{0:?} is not an archive path (folders and a file name of letters, digits, . _ - , the file ending in .zip: \
         no .. or empty parts, no / at either end, no % : @ ? # or \\)"
    )]
    BadArchivePath(String),
    #[error("{0:?} is not a package name (lower-case letters, digits, _ -)")]
    BadName(String),
    #[error("{0:?} is not a time (RFC 3339, in quotes)")]
    BadExpires(String),
    #[error("this release is for {found}, not {expected}")]
    WrongRepo { expected: String, found: String },
    #[error("this release is for the package {found}, not {expected}")]
    WrongName { expected: String, found: String },
    #[error("this release has expired")]
    Expired,
    #[error("the previous release is for {found}, not {expected}")]
    PreviousIsAnother { expected: String, found: String },
    #[error(
        "{name} {version} is already released (the previous secwrap.toml says so): bump the version"
    )]
    AlreadyReleased { name: String, version: String },
    #[error("{name} {version} is older than the released {previous}: wam never goes back")]
    OlderThanReleased {
        name: String,
        version: String,
        previous: String,
    },
    #[error(transparent)]
    Signature(#[from] VerifyError),
}

#[derive(Deserialize)]
struct Header {
    format: u32,
}

/// A package name: what `name` may be here, and what a package may be called when it is asked for.
pub fn is_name(text: &str) -> bool {
    !text.is_empty()
        && text.len() <= 64
        && text
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'_' | b'-'))
}

fn is_label(text: &str) -> bool {
    !text.is_empty()
        && text.len() <= 128
        && !text.starts_with(['-', '.'])
        && text
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

fn is_archive_file(text: &str) -> bool {
    text.strip_suffix(".zip").is_some_and(is_label)
}

/// `a/b/c.zip`: plain parts only, so that joined to `https://<publisher>/` it can only be a file on that site: nothing
/// that changes the host, the port or the query, nothing that climbs out of a folder, nothing percent-encoded.
pub fn is_archive_path(text: &str) -> bool {
    if text.is_empty() || text.len() > 256 {
        return false;
    }
    let parts: Vec<&str> = text.split('/').collect();
    let (file, folders) = parts.split_last().expect("split gives at least one part");
    is_archive_file(file) && folders.iter().all(|folder| is_label(folder))
}

fn is_sha256(text: &str) -> bool {
    text.len() == 64 && text.bytes().all(|b| b.is_ascii_hexdigit())
}

impl ReleaseFile {
    /// Reads and checks a secwrap.toml. Says nothing about whether it was signed: see [`verify_release`].
    pub fn parse(bytes: &[u8]) -> Result<Self, ReleaseError> {
        let text =
            std::str::from_utf8(bytes).map_err(|_| ReleaseError::Malformed("not text".into()))?;
        let header: Header =
            toml::from_str(text).map_err(|e| ReleaseError::Malformed(e.to_string()))?;
        if header.format != FORMAT {
            return Err(ReleaseError::UnsupportedFormat(header.format));
        }
        let release: ReleaseFile =
            toml::from_str(text).map_err(|e| ReleaseError::Malformed(e.to_string()))?;
        if !is_name(&release.name) {
            return Err(ReleaseError::BadName(release.name));
        }
        if crate::github::RepoName::parse(&release.repo).is_err() {
            return Err(ReleaseError::Malformed(format!(
                "repo {:?} is not owner/repo",
                release.repo
            )));
        }
        if Version::parse(&release.version).is_err() {
            return Err(ReleaseError::BadVersion(release.version));
        }
        if !is_sha256(&release.archive.sha256) {
            return Err(ReleaseError::BadHash(release.archive.sha256));
        }
        if !is_archive_path(&release.archive.path) {
            return Err(ReleaseError::BadArchivePath(release.archive.path));
        }
        if let Some(expires) = &release.expires {
            OffsetDateTime::parse(expires, &Rfc3339)
                .map_err(|_| ReleaseError::BadExpires(expires.clone()))?;
        }
        Ok(release)
    }

    /// The text of a secwrap.toml that says this: the one writer of the format. What it writes is read back by
    /// [`ReleaseFile::parse`], so a value the format refuses, or one that would not come back as it went in (a quote, a
    /// line break), is an error here and never reaches a signature.
    pub fn render(&self) -> Result<String, ReleaseError> {
        let mut text = format!(
            "format = {}\npublisher = \"{}\"\nrepo = \"{}\"\nname = \"{}\"\nversion = \"{}\"\n",
            self.format, self.publisher, self.repo, self.name, self.version
        );
        if let Some(expires) = &self.expires {
            text.push_str(&format!("expires = \"{expires}\"\n"));
        }
        text.push_str(&format!(
            "\n[archive]\npath = \"{}\"\nsha256 = \"{}\"\n",
            self.archive.path, self.archive.sha256
        ));
        if ReleaseFile::parse(text.as_bytes())? != *self {
            return Err(ReleaseError::Malformed(
                "a value does not survive being written (a quote or a line break in it?)".into(),
            ));
        }
        Ok(text)
    }

    /// Whether `version` of `repo`'s package `name` may be released after this one, the release before it: the same
    /// package, and strictly later (as versions: 1.2.3-rc.1 comes before 1.2.3). The publisher's side of the rule that
    /// an installer never goes back.
    pub fn allows_next(&self, repo: &str, name: &str, version: &str) -> Result<(), ReleaseError> {
        let next = Version::parse(version).map_err(|_| ReleaseError::BadVersion(version.into()))?;
        if !self.repo.eq_ignore_ascii_case(repo) || self.name != name {
            return Err(ReleaseError::PreviousIsAnother {
                expected: format!("{repo}:{name}"),
                found: format!("{}:{}", self.repo, self.name),
            });
        }
        let previous = self.semver();
        if next == previous {
            return Err(ReleaseError::AlreadyReleased {
                name: name.into(),
                version: version.into(),
            });
        }
        if next < previous {
            return Err(ReleaseError::OlderThanReleased {
                name: name.into(),
                version: version.into(),
                previous: self.version.clone(),
            });
        }
        Ok(())
    }

    /// The version, as a version: 0.10.0 is later than 0.9.0.
    pub fn semver(&self) -> Version {
        Version::parse(&self.version).expect("a parsed release file has a valid version")
    }

    /// When it stops counting (seconds since the epoch), if it says.
    pub fn expires_unix(&self) -> Option<i64> {
        let text = self.expires.as_ref()?;
        Some(
            OffsetDateTime::parse(text, &Rfc3339)
                .expect("a parsed release file has a valid time")
                .unix_timestamp(),
        )
    }

    /// That this is the release that was asked for, and is still current at `now`. Only meaningful after the signature
    /// has been checked: until then these fields are whatever anyone wrote.
    pub fn bind(&self, repo: &str, name: &str, now: i64) -> Result<(), ReleaseError> {
        if !self.repo.eq_ignore_ascii_case(repo) {
            return Err(ReleaseError::WrongRepo {
                expected: repo.to_string(),
                found: self.repo.clone(),
            });
        }
        if self.name != name {
            return Err(ReleaseError::WrongName {
                expected: name.to_string(),
                found: self.name.clone(),
            });
        }
        if self.expires_unix().is_some_and(|at| now >= at) {
            return Err(ReleaseError::Expired);
        }
        Ok(())
    }
}

/// The publisher named in a secwrap.toml that has not been verified. Strictly parsed like any other, and used only to
/// decide which key to fetch and whom to ask about.
pub fn peek_publisher(bytes: &[u8]) -> Result<String, ReleaseError> {
    Ok(ReleaseFile::parse(bytes)?.publisher)
}

/// A secwrap.toml that passed: the file, who signed it and when the signature says it was made.
#[derive(Debug, PartialEq, Eq)]
pub struct VerifiedRelease {
    pub release: ReleaseFile,
    pub signer: String,
    pub signed_at: u32,
}

/// The chain: `signature` over exactly `bytes` by a key in `keys`; then the text as the format; then `repo` and `name`
/// as asked for and not expired at `now`.
pub fn verify_release(
    bytes: &[u8],
    signature: &str,
    keys: &TrustedKeys,
    repo: &str,
    name: &str,
    now: i64,
) -> Result<VerifiedRelease, ReleaseError> {
    let signed = keys.verify_detached(bytes, signature)?;
    let release = ReleaseFile::parse(bytes)?;
    release.bind(repo, name, now)?;
    Ok(VerifiedRelease {
        release,
        signer: signed.signer,
        signed_at: signed.signed_at,
    })
}

pub fn sha256_hex(bytes: &[u8]) -> String {
    Sha256::digest(bytes)
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

/// Whether `bytes` hash to `expected` (hexadecimal, either case). An expectation that is not a SHA-256 matches nothing.
pub fn sha256_matches(bytes: &[u8], expected: &str) -> bool {
    is_sha256(expected) && sha256_hex(bytes) == expected.to_ascii_lowercase()
}
