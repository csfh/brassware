//! The policy: which release of a package may be installed, and the install itself.
//!
//! A release is a signed `secwrap.toml` (and its `.asc`) in the repository. For a package it is installed only when, in
//! this order: the publisher it names is the one the package already has (a package never changes publisher on its own);
//! that publisher's key is trusted (pinned in wam.toml, or approved by the user now); the signature over the exact bytes
//! verifies; the signed text is for the repository and package asked for and has not expired; its version is not older
//! than what is installed, and the same version never comes with a different archive; the archive downloaded from the
//! repository's Release assets hashes to the signed SHA-256; and the archive unpacks safely. Nothing is unpacked or
//! written before the hash has matched, and what the user asked for is never installed in some lesser way.
//!
//! `secwrap.toml` and its `.asc` are read from one commit (the newest that changed `secwrap.toml`, or the one an older
//! pinned version is found in by walking the file's history), so the two cannot come from different states of the
//! repository. They are committed together.

use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap};
use std::path::Path;

use semver::Version;

use crate::github::{Github, GithubError, PackageId};
use crate::install::{self, InstallError, ReleaseInfo};
use crate::publisher::{Approver, PublisherArchives, PublisherError, PublisherKeys, establish};
use crate::release::{
    ReleaseError, ReleaseFile, peek_publisher, sha256_hex, sha256_matches, verify_release,
};
use crate::state::{Installed, State};
use crate::verify::VerifyError;

/// How many commits of a package's secwrap.toml are looked at when an older version is asked for.
const HISTORY_LIMIT: usize = 30;

#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub enum ManagerError {
    #[error(transparent)]
    Github(#[from] GithubError),
    #[error(transparent)]
    Install(#[from] InstallError),
    #[error(transparent)]
    Publisher(#[from] PublisherError),
    #[error("{package}: {reason}")]
    Release {
        package: String,
        reason: ReleaseError,
    },
    #[error("{0} has no secwrap.toml")]
    NoRelease(String),
    #[error(
        "{package} has no verified release {version} among the last {HISTORY_LIMIT} changes of its secwrap.toml"
    )]
    VersionNotFound { package: String, version: String },
    #[error("{0:?} is not a version (x.y.z)")]
    BadVersion(String),
    #[error(
        "{package}: the newest release is {found}, older than the {installed} installed; wam does not go back on its own (`wam use {package}@{found}` does)"
    )]
    Downgrade {
        package: String,
        installed: String,
        found: String,
    },
    #[error(
        "{package} {version} is installed with another archive than the one it is now published with: refusing (the same version must be the same bytes)"
    )]
    SameVersionDifferentArchive { package: String, version: String },
    #[error(
        "{package} was installed from the publisher {locked}, and its secwrap.toml now names {found}: refusing. If the publisher really changed, `wam rm {package}` and install it again"
    )]
    PublisherChanged {
        package: String,
        locked: String,
        found: String,
    },
    #[error(
        "the archive of {package} does not match the SHA-256 it was signed with (signed {expected}, downloaded {found}): nothing was installed"
    )]
    ArchiveMismatch {
        package: String,
        expected: String,
        found: String,
    },
    #[error("{0} is not installed by wam")]
    NotInstalled(String),
}

/// A release that passed every check but the archive.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Resolved {
    pub package: PackageId,
    pub release: ReleaseFile,
    pub signer: String,
    pub signed_at: u32,
    pub publisher: String,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Updated {
    UpToDate {
        version: String,
    },
    Updated {
        from: String,
        to: String,
        folders: Vec<String>,
    },
}

/// Fetches each publisher's key once per run: looking through several releases, or several packages from one
/// publisher, must not mean several requests to their server. A key that could not be fetched is not remembered.
struct KeyCache<'a> {
    source: &'a dyn PublisherKeys,
    fetched: RefCell<HashMap<String, String>>,
}

impl PublisherKeys for KeyCache<'_> {
    fn key(&self, domain: &str) -> Result<String, PublisherError> {
        if let Some(text) = self.fetched.borrow().get(domain) {
            return Ok(text.clone());
        }
        let text = self.source.key(domain)?;
        self.fetched
            .borrow_mut()
            .insert(domain.to_string(), text.clone());
        Ok(text)
    }
}

pub struct Manager<'a, G: Github> {
    pub github: &'a G,
    publishers: KeyCache<'a>,
    archives: &'a dyn PublisherArchives,
    pub approver: &'a dyn Approver,
    pub addons_dir: &'a Path,
    /// Publisher domain -> fingerprint, from wam.toml.
    pub pins: &'a BTreeMap<String, String>,
    /// Publisher domain -> fingerprint given on the command line (`--trust-publisher`).
    pub trust_flags: &'a BTreeMap<String, String>,
    /// Seconds since the epoch, for `expires`.
    pub now: i64,
    approved_this_run: RefCell<BTreeMap<String, String>>,
}

/// Where a manager reads from: GitHub (a package's signed file and its history), and the publisher's own site (their key,
/// their archives). Kept apart so that no GitHub credential can ever reach a publisher.
pub struct Sources<'a, G: Github> {
    pub github: &'a G,
    pub keys: &'a dyn PublisherKeys,
    pub archives: &'a dyn PublisherArchives,
}

impl<'a, G: Github> Manager<'a, G> {
    pub fn new(
        sources: Sources<'a, G>,
        approver: &'a dyn Approver,
        addons_dir: &'a Path,
        pins: &'a BTreeMap<String, String>,
        trust_flags: &'a BTreeMap<String, String>,
        now: i64,
    ) -> Self {
        Manager {
            github: sources.github,
            publishers: KeyCache {
                source: sources.keys,
                fetched: RefCell::new(HashMap::new()),
            },
            archives: sources.archives,
            approver,
            addons_dir,
            pins,
            trust_flags,
            now,
            approved_this_run: RefCell::new(BTreeMap::new()),
        }
    }

    /// Publishers trusted for the first time during this run: the caller records them in wam.toml.
    pub fn newly_trusted(&self) -> BTreeMap<String, String> {
        self.approved_this_run.borrow().clone()
    }

    fn pin_for(&self, domain: &str) -> Option<String> {
        self.pins
            .get(domain)
            .cloned()
            .or_else(|| self.approved_this_run.borrow().get(domain).cloned())
    }

    /// `secwrap.toml` and its signature, both from the commit `sha`.
    fn files_at(&self, package: &PackageId, sha: &str) -> Result<(Vec<u8>, String), ManagerError> {
        let toml = self
            .github
            .file(&package.repo, &package.release_path(), Some(sha))?;
        let asc = self
            .github
            .file(&package.repo, &package.signature_path(), Some(sha))?;
        let asc = String::from_utf8(asc).map_err(|_| ManagerError::Release {
            package: package.key(),
            reason: ReleaseError::Signature(VerifyError::MalformedSignature),
        })?;
        Ok((toml, asc))
    }

    /// The whole chain up to (not including) the archive, for one secwrap.toml.
    fn verify_candidate(
        &self,
        package: &PackageId,
        toml: &[u8],
        asc: &str,
        locked: Option<&Installed>,
    ) -> Result<Resolved, ManagerError> {
        let release_error = |reason| ManagerError::Release {
            package: package.key(),
            reason,
        };
        let publisher = peek_publisher(toml)
            .map_err(release_error)?
            .to_ascii_lowercase();
        if let Some(locked) = locked.filter(|l| l.publisher != publisher) {
            return Err(ManagerError::PublisherChanged {
                package: package.key(),
                locked: locked.publisher.clone(),
                found: publisher,
            });
        }
        let established = establish(
            &publisher,
            &package.repo.to_string(),
            &package.name,
            &self.publishers,
            self.pin_for(&publisher).as_deref(),
            self.trust_flags.get(&publisher).map(String::as_str),
            self.approver,
        )?;
        if established.newly_trusted {
            self.approved_this_run
                .borrow_mut()
                .insert(publisher.clone(), established.fingerprint.clone());
        }
        let verified = verify_release(
            toml,
            asc,
            &established.keys,
            &package.repo.key(),
            &package.name,
            self.now,
        )
        .map_err(release_error)?;
        Ok(Resolved {
            package: package.clone(),
            release: verified.release,
            signer: verified.signer,
            signed_at: verified.signed_at,
            publisher,
        })
    }

    /// What installing `resolved` would do to what is installed. `allow_older`: an explicit request for a version may go
    /// back; an update never does. The same version with another archive is refused either way.
    fn check_against_lock(
        &self,
        resolved: &Resolved,
        locked: Option<&Installed>,
        allow_older: bool,
    ) -> Result<(), ManagerError> {
        let Some(locked) = locked else { return Ok(()) };
        let Ok(installed) = Version::parse(&locked.version) else {
            return Ok(());
        };
        let found = resolved.release.semver();
        if found < installed && !allow_older {
            return Err(ManagerError::Downgrade {
                package: resolved.package.key(),
                installed: locked.version.clone(),
                found: found.to_string(),
            });
        }
        let same_archive = resolved
            .release
            .archive
            .sha256
            .eq_ignore_ascii_case(&locked.sha256);
        if found == installed && !same_archive {
            return Err(ManagerError::SameVersionDifferentArchive {
                package: resolved.package.key(),
                version: locked.version.clone(),
            });
        }
        Ok(())
    }

    /// The release asked for: the newest (`wanted` None), or the one with this version, found by walking the history of
    /// secwrap.toml. Everything in the module comment up to the archive has passed when this returns.
    pub fn resolve(
        &self,
        package: &PackageId,
        wanted: Option<&str>,
        locked: Option<&Installed>,
        allow_older: bool,
    ) -> Result<Resolved, ManagerError> {
        if let Some(version) = wanted {
            Version::parse(version).map_err(|_| ManagerError::BadVersion(version.to_string()))?;
        }
        let commits =
            self.github
                .file_history(&package.repo, &package.release_path(), HISTORY_LIMIT)?;
        if commits.is_empty() {
            return Err(ManagerError::NoRelease(package.key()));
        }
        for sha in &commits {
            let (toml, asc) = match self.files_at(package, sha) {
                Ok(files) => files,
                Err(error) if wanted.is_some() && matches!(error, ManagerError::Release { .. }) => {
                    continue;
                }
                Err(error) => return Err(error),
            };
            let resolved = self.verify_candidate(package, &toml, &asc, locked);
            match (wanted, resolved) {
                (None, resolved) => {
                    let resolved = resolved?;
                    self.check_against_lock(&resolved, locked, allow_older)?;
                    return Ok(resolved);
                }
                (Some(version), Ok(resolved)) if resolved.release.version == version => {
                    self.check_against_lock(&resolved, locked, allow_older)?;
                    return Ok(resolved);
                }
                // another version, or an old secwrap.toml that does not verify (a key since replaced, say): keep
                // looking. Only a release that passed everything is ever returned.
                (Some(_), Ok(_)) | (Some(_), Err(ManagerError::Release { .. })) => continue,
                (Some(_), Err(other)) => return Err(other),
            }
        }
        Err(ManagerError::VersionNotFound {
            package: package.key(),
            version: wanted.unwrap_or_default().to_string(),
        })
    }

    /// Downloads the archive, requires it to be the bytes that were signed for, and only then installs it.
    pub(crate) fn install_resolved(
        &self,
        resolved: &Resolved,
        state: &mut State,
    ) -> Result<Vec<String>, ManagerError> {
        let release = &resolved.release;
        // from the publisher's own site, never from GitHub, and with no credential: the path is part of what was signed
        let bytes = self
            .archives
            .archive(&resolved.publisher, &release.archive.path)?;
        if !sha256_matches(&bytes, &release.archive.sha256) {
            return Err(ManagerError::ArchiveMismatch {
                package: resolved.package.key(),
                expected: release.archive.sha256.clone(),
                found: sha256_hex(&bytes),
            });
        }
        let info = ReleaseInfo {
            version: release.version.clone(),
            sha256: release.archive.sha256.to_ascii_lowercase(),
            publisher: resolved.publisher.clone(),
            signer: resolved.signer.clone(),
            signed_at: resolved.signed_at,
        };
        Ok(install::install(
            &bytes,
            self.addons_dir,
            &resolved.package.key(),
            info,
            state,
        )?)
    }

    /// `wam use`: the release asked for (a version, or the newest), installed.
    pub fn add(
        &self,
        package: &PackageId,
        wanted: Option<&str>,
        state: &mut State,
    ) -> Result<(Resolved, Vec<String>), ManagerError> {
        let locked = state.get(&package.key()).cloned();
        let resolved = self.resolve(package, wanted, locked.as_ref(), true)?;
        let folders = self.install_resolved(&resolved, state)?;
        Ok((resolved, folders))
    }

    /// `wam up` for one package: the newest release, if it is newer than what is installed.
    pub fn update(&self, package: &PackageId, state: &mut State) -> Result<Updated, ManagerError> {
        let installed = state
            .get(&package.key())
            .ok_or_else(|| ManagerError::NotInstalled(package.key()))?
            .clone();
        let newest = self.resolve(package, None, Some(&installed), false)?;
        if newest.release.version == installed.version {
            return Ok(Updated::UpToDate {
                version: installed.version,
            });
        }
        let folders = self.install_resolved(&newest, state)?;
        Ok(Updated::Updated {
            from: installed.version,
            to: newest.release.version,
            folders,
        })
    }

    /// For each installed package: the version an update would install, if it differs.
    pub fn outdated(&self, state: &State) -> Vec<(String, Result<Option<String>, ManagerError>)> {
        state
            .repos()
            .map(|(name, installed)| {
                let answer = PackageId::parse(name)
                    .map_err(ManagerError::from)
                    .and_then(|package| self.resolve(&package, None, Some(installed), false))
                    .map(|newest| {
                        (newest.release.version != installed.version)
                            .then_some(newest.release.version)
                    });
                (name.to_string(), answer)
            })
            .collect()
    }
}
