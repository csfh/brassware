//! The publisher's side: making a secwrap.toml for an archive and signing it with the publisher's key.
//!
//! The private key never leaves gpg: wam hands gpg the bytes to sign and reads the armoured signature back. Before it
//! reports success the result is checked the way an installer would check it, against the public key gpg exports for the
//! key that was named (so a signature made with some other key, or a mangled one, is caught here and not by every user).
//! A publisher whose hosted key file does not match is warned: a release signed with a key that is not the one at
//! `https://<publisher>/.well-known/secwrap/key.asc` fails for every installer.

use std::io::Write;
use std::path::PathBuf;
use std::process::{Command, Stdio};

use crate::publisher::{PublisherError, PublisherKeys, validate_domain};
use crate::release::{ReleaseError, ReleaseFile, sha256_hex, verify_release};
use crate::verify::TrustedKeys;

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum SignError {
    #[error("{0}")]
    Invalid(String),
    #[error("gpg: {0}")]
    Gpg(String),
    #[error(
        "what gpg produced does not pass the check an installer would make, so nothing was kept: {0}"
    )]
    SelfCheck(String),
}

/// Everything secwrap.toml says. The archive's own bytes give the hash; its file name is the Release asset's name.
pub struct Release<'a> {
    pub archive: &'a [u8],
    pub archive_file: &'a str,
    pub repo: &'a str,
    pub name: &'a str,
    pub version: &'a str,
    pub publisher: &'a str,
    /// The GitHub Release holding the archive; `<name>-v<version>` when not given.
    pub tag: Option<&'a str>,
    /// RFC 3339.
    pub expires: Option<&'a str>,
}

/// The text of secwrap.toml, checked by the same strict reader an installer uses.
pub fn render(release: &Release) -> Result<String, SignError> {
    let publisher =
        validate_domain(release.publisher).map_err(|e| SignError::Invalid(e.to_string()))?;
    let tag = release
        .tag
        .map(str::to_string)
        .unwrap_or_else(|| format!("{}-v{}", release.name, release.version));
    let mut text = format!(
        "format = 1\npublisher = \"{publisher}\"\nrepo = \"{}\"\nname = \"{}\"\nversion = \"{}\"\n",
        release.repo, release.name, release.version
    );
    if let Some(expires) = release.expires {
        text.push_str(&format!("expires = \"{expires}\"\n"));
    }
    text.push_str(&format!(
        "\n[archive]\ntag = \"{tag}\"\nfile = \"{}\"\nsha256 = \"{}\"\n",
        release.archive_file,
        sha256_hex(release.archive)
    ));
    ReleaseFile::parse(text.as_bytes()).map_err(|e| SignError::Invalid(e.to_string()))?;
    Ok(text)
}

/// What the publisher's gpg does.
pub trait Gpg {
    /// An armoured detached signature over `data` by `key`.
    fn sign_detached(&self, data: &[u8], key: &str) -> Result<String, SignError>;
    /// The armoured public key (minimal export).
    fn export_public(&self, key: &str) -> Result<String, SignError>;
}

/// The `gpg` program. `home` points it at another GNUPGHOME (tests); `program` at another binary.
pub struct GpgBinary {
    pub program: String,
    pub home: Option<PathBuf>,
}

impl Default for GpgBinary {
    fn default() -> Self {
        GpgBinary {
            program: "gpg".into(),
            home: None,
        }
    }
}

impl GpgBinary {
    fn run(&self, args: &[&str], input: Option<&[u8]>) -> Result<Vec<u8>, SignError> {
        let mut command = Command::new(&self.program);
        command.args(args).stdin(if input.is_some() {
            Stdio::piped()
        } else {
            Stdio::null()
        });
        command.stdout(Stdio::piped()).stderr(Stdio::inherit());
        if let Some(home) = &self.home {
            command.env("GNUPGHOME", home);
        }
        let mut child = command
            .spawn()
            .map_err(|e| SignError::Gpg(format!("could not run {}: {e}", self.program)))?;
        if let (Some(data), Some(mut stdin)) = (input, child.stdin.take()) {
            stdin
                .write_all(data)
                .map_err(|e| SignError::Gpg(e.to_string()))?;
        }
        let output = child
            .wait_with_output()
            .map_err(|e| SignError::Gpg(e.to_string()))?;
        if !output.status.success() {
            return Err(SignError::Gpg(format!(
                "{} failed ({})",
                self.program, output.status
            )));
        }
        Ok(output.stdout)
    }
}

impl Gpg for GpgBinary {
    fn sign_detached(&self, data: &[u8], key: &str) -> Result<String, SignError> {
        let out = self.run(
            &[
                "--armor",
                "--detach-sign",
                "--local-user",
                key,
                "--output",
                "-",
            ],
            Some(data),
        )?;
        String::from_utf8(out).map_err(|_| SignError::Gpg("the signature is not text".into()))
    }

    fn export_public(&self, key: &str) -> Result<String, SignError> {
        let out = self.run(
            &[
                "--armor",
                "--export-options",
                "export-minimal",
                "--export",
                key,
            ],
            None,
        )?;
        String::from_utf8(out).map_err(|_| SignError::Gpg("the key is not text".into()))
    }
}

/// A secwrap.toml and its signature, both checked.
#[derive(Debug, PartialEq, Eq)]
pub struct Signed {
    pub release_toml: String,
    pub signature: String,
    /// The key that signed, as the installer will see it.
    pub fingerprint: String,
}

/// Renders the release, has gpg sign it with `key`, and verifies the result against the key gpg exports for `key`.
pub fn sign(release: &Release, gpg: &dyn Gpg, key: &str, now: i64) -> Result<Signed, SignError> {
    let release_toml = render(release)?;
    let signature = gpg.sign_detached(release_toml.as_bytes(), key)?;
    let exported = gpg.export_public(key)?;
    let self_check = |e: &dyn std::fmt::Display| SignError::SelfCheck(e.to_string());
    let keys = TrustedKeys::parse_single(&exported).map_err(|e| self_check(&e))?;
    let repo = release.repo;
    verify_release(
        release_toml.as_bytes(),
        &signature,
        &keys,
        repo,
        release.name,
        now,
    )
    .map_err(|e: ReleaseError| self_check(&e))?;
    let fingerprint = keys.fingerprints().remove(0);
    Ok(Signed {
        release_toml,
        signature,
        fingerprint,
    })
}

#[derive(Debug, PartialEq, Eq)]
pub enum HostedKey {
    /// The publisher serves the key that signed.
    Matches,
    Differs {
        hosted: String,
    },
    /// Could not be checked (offline, or not hosted yet).
    Unreachable(String),
}

/// Whether the key at the publisher's domain is the one that signed.
pub fn check_hosted_key(
    publishers: &dyn PublisherKeys,
    domain: &str,
    signer_fingerprint: &str,
) -> HostedKey {
    let domain = match validate_domain(domain) {
        Ok(domain) => domain,
        Err(e) => return HostedKey::Unreachable(e.to_string()),
    };
    match publishers.key(&domain) {
        Err(PublisherError::Fetch { reason, .. }) => HostedKey::Unreachable(reason),
        Err(other) => HostedKey::Unreachable(other.to_string()),
        Ok(text) => match TrustedKeys::parse_single(&text) {
            Err(e) => HostedKey::Unreachable(format!("the hosted key file is not usable: {e}")),
            Ok(keys) => {
                let hosted = keys.fingerprints().remove(0);
                if hosted.eq_ignore_ascii_case(signer_fingerprint) {
                    HostedKey::Matches
                } else {
                    HostedKey::Differs { hosted }
                }
            }
        },
    }
}
