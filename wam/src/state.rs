//! `wam.lock`: what wam has installed (the version, the archive's SHA-256, the publisher and the key that signed it), and
//! so which folders in the AddOns directory it may replace or remove. A package's publisher is recorded here: a later
//! release that names another publisher is refused outright, not put to the user as a question.
//!
//! A folder that is not recorded here is never touched: it is the player's own, or another manager's.

use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::Path;

use serde::{Deserialize, Serialize};

/// One installed package: what was verified, and the folders it put in the AddOns directory.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Installed {
    pub version: String,
    /// The SHA-256 of the archive that was installed, as signed.
    pub sha256: String,
    pub publisher: String,
    /// The signing key's primary-key fingerprint.
    pub signer: String,
    pub signed_at: u32,
    pub folders: Vec<String>,
}

#[derive(Debug, Default, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct State {
    /// `owner/repo:name` (lower case; `owner/repo` for a repository that is one package) -> what is installed from it.
    repos: BTreeMap<String, Installed>,
}

#[derive(Debug, thiserror::Error)]
pub enum StateError {
    #[error("could not read or write wam's lock file: {0}")]
    Io(#[from] io::Error),
    #[error("wam's lock file is damaged ({0}); it was left as it is")]
    Damaged(String),
}

impl State {
    /// A missing file is an empty state; a file that is there but does not parse is an error, never an empty state
    /// (an empty state would make wam forget which folders are its own).
    pub fn load(path: &Path) -> Result<Self, StateError> {
        match fs::read_to_string(path) {
            Ok(text) => toml::from_str(&text).map_err(|e| StateError::Damaged(e.to_string())),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(State::default()),
            Err(e) => Err(e.into()),
        }
    }

    /// Written beside the file and renamed over it, so a crash leaves the old state or the new, never half of one.
    pub fn save(&self, path: &Path) -> Result<(), StateError> {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)?;
        }
        let staging = path.with_extension("lock.new");
        fs::write(
            &staging,
            toml::to_string_pretty(self).expect("state serialises"),
        )?;
        fs::rename(&staging, path)?;
        Ok(())
    }

    pub fn get(&self, repo: &str) -> Option<&Installed> {
        self.repos.get(&repo.to_ascii_lowercase())
    }

    pub fn record(&mut self, repo: &str, installed: Installed) {
        self.repos.insert(repo.to_ascii_lowercase(), installed);
    }

    pub fn forget(&mut self, repo: &str) -> Option<Installed> {
        self.repos.remove(&repo.to_ascii_lowercase())
    }

    pub fn repos(&self) -> impl Iterator<Item = (&str, &Installed)> {
        self.repos
            .iter()
            .map(|(name, installed)| (name.as_str(), installed))
    }

    /// The repository that put `folder` there, if wam did.
    pub fn owner_of(&self, folder: &str) -> Option<&str> {
        self.repos
            .iter()
            .find(|(_, installed)| installed.folders.iter().any(|f| f == folder))
            .map(|(name, _)| name.as_str())
    }
}
