//! What wam needs from GitHub, as a trait so the policy above it is tested without a network.

use std::fmt;

/// `owner/repo`, held to the characters GitHub allows, so it can go into a URL as it is.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RepoName {
    pub owner: String,
    pub repo: String,
}

impl RepoName {
    pub fn parse(text: &str) -> Result<Self, GithubError> {
        let valid = |part: &str| {
            !part.is_empty()
                && part.len() <= 100
                && part != "."
                && part != ".."
                && part
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
        };
        match text.split_once('/') {
            Some((owner, repo)) if valid(owner) && valid(repo) => Ok(RepoName {
                owner: owner.to_string(),
                repo: repo.to_string(),
            }),
            _ => Err(GithubError::BadRepoName(text.to_string())),
        }
    }

    /// The key the state file uses: GitHub names are not case sensitive.
    pub fn key(&self) -> String {
        format!("{}/{}", self.owner, self.repo).to_ascii_lowercase()
    }
}

impl fmt::Display for RepoName {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}/{}", self.owner, self.repo)
    }
}

/// What a user asks for: `owner/repo:name`, or `owner/repo` for a repository that is one package named like the repository.
/// The name becomes part of a path (`<name>/secwrap.toml`), so it is held to lower-case letters, digits, `_` and `-`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PackageId {
    pub repo: RepoName,
    /// Where secwrap.toml is: `<name>/secwrap.toml` for a package in a monorepo, `secwrap.toml` at the root for one
    /// that is the whole repository.
    pub in_subfolder: bool,
    pub name: String,
}

impl PackageId {
    pub fn parse(text: &str) -> Result<Self, GithubError> {
        let bad = || GithubError::BadRepoName(text.to_string());
        let (repo_text, name) = match text.split_once(':') {
            Some((repo, name)) => (repo, Some(name.to_ascii_lowercase())),
            None => (text, None),
        };
        let repo = RepoName::parse(repo_text).map_err(|_| bad())?;
        match name {
            Some(name) => {
                let valid = !name.is_empty()
                    && name.len() <= 64
                    && name.bytes().all(|b| {
                        b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'_' | b'-')
                    });
                if !valid {
                    return Err(bad());
                }
                Ok(PackageId {
                    repo,
                    in_subfolder: true,
                    name,
                })
            }
            None => {
                let name = repo.repo.to_ascii_lowercase();
                Ok(PackageId {
                    repo,
                    in_subfolder: false,
                    name,
                })
            }
        }
    }

    pub fn release_path(&self) -> String {
        if self.in_subfolder {
            format!("{}/secwrap.toml", self.name)
        } else {
            "secwrap.toml".to_string()
        }
    }

    pub fn signature_path(&self) -> String {
        format!("{}.asc", self.release_path())
    }

    /// The key wam.toml and wam.lock use: lower case, `owner/repo:name` for a monorepo package.
    pub fn key(&self) -> String {
        if self.in_subfolder {
            format!("{}:{}", self.repo.key(), self.name)
        } else {
            self.repo.key()
        }
    }
}

impl fmt::Display for PackageId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.key())
    }
}

#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub enum GithubError {
    #[error("{0} is not a GitHub repository name (owner/repo)")]
    BadRepoName(String),
    #[error("GitHub says {status} for {what}{hint}")]
    Status {
        what: String,
        status: u16,
        hint: String,
    },
    #[error("could not reach GitHub for {what}: {reason}")]
    Network { what: String, reason: String },
    #[error("GitHub's answer for {what} was not what was expected: {reason}")]
    Unexpected { what: String, reason: String },
}

pub trait Github {
    /// The bytes of a file in the repository: at the default branch, or at the commit `git_ref` (a commit id).
    fn file(
        &self,
        repo: &RepoName,
        path: &str,
        git_ref: Option<&str>,
    ) -> Result<Vec<u8>, GithubError>;
    /// The ids of the commits that changed `path`, newest first (at most `limit`).
    fn file_history(
        &self,
        repo: &RepoName,
        path: &str,
        limit: usize,
    ) -> Result<Vec<String>, GithubError>;
    /// A file attached to the GitHub Release made for `tag`.
    fn release_asset(&self, repo: &RepoName, tag: &str, file: &str)
    -> Result<Vec<u8>, GithubError>;
}
