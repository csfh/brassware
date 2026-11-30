//! GitHub's REST API over HTTPS: the real implementation of [`Github`].
//!
//! Only api.github.com is ever contacted, and the token (GITHUB_TOKEN or GH_TOKEN, needed for a private repository) is
//! sent only there: `reqwest` drops it on the redirect of a zipball to codeload.github.com.

use std::io::Read;
use std::time::Duration;

use reqwest::blocking::{Client, Response};
use reqwest::header::{ACCEPT, AUTHORIZATION, USER_AGENT};
use serde::Deserialize;

use crate::github::{Github, GithubError, RepoName};

const API: &str = "https://api.github.com";
const MAX_ZIP_BYTES: u64 = 256 * 1024 * 1024;

pub struct HttpGithub {
    client: Client,
    token: Option<String>,
    /// api.github.com; tests point it at a server on this machine.
    base: String,
}

impl HttpGithub {
    pub fn new(token: Option<String>) -> Result<Self, GithubError> {
        Self::with_base(token, API)
    }

    /// For tests: the same client, talking to `base` instead of GitHub.
    pub fn for_test(base: &str, token: Option<String>) -> Result<Self, GithubError> {
        Self::with_base(token, base.trim_end_matches('/'))
    }

    fn with_base(token: Option<String>, base: &str) -> Result<Self, GithubError> {
        // TLS with `ring` rather than reqwest's default provider, which needs cmake and a C toolchain on every target;
        // `ring` builds everywhere wam does. Already installed (a second client in one process) is fine.
        let _ = rustls::crypto::ring::default_provider().install_default();
        let client = Client::builder()
            .connect_timeout(Duration::from_secs(20))
            .timeout(Duration::from_secs(300))
            .build()
            .map_err(|e| GithubError::Network {
                what: "the HTTP client".into(),
                reason: e.to_string(),
            })?;
        Ok(HttpGithub {
            client,
            token,
            base: base.to_string(),
        })
    }

    pub fn token_from_environment() -> Option<String> {
        ["GITHUB_TOKEN", "GH_TOKEN"]
            .iter()
            .filter_map(|name| std::env::var(name).ok())
            .find(|t| !t.trim().is_empty())
    }

    fn get(&self, what: &str, url: &str, accept: &str) -> Result<Response, GithubError> {
        let mut request = self
            .client
            .get(url)
            .header(USER_AGENT, concat!("wam/", env!("CARGO_PKG_VERSION")))
            .header(ACCEPT, accept)
            .header("X-GitHub-Api-Version", "2022-11-28");
        if let Some(token) = &self.token {
            request = request.header(AUTHORIZATION, format!("Bearer {token}"));
        }
        let response = request.send().map_err(|e| GithubError::Network {
            what: what.to_string(),
            reason: e.to_string(),
        })?;
        let status = response.status();
        if status.is_success() {
            return Ok(response);
        }
        let hint = match status.as_u16() {
            401 => ": the token was not accepted".to_string(),
            403 | 429 => ": a rate limit, or no access (a token in GITHUB_TOKEN raises the limit)"
                .to_string(),
            404 if self.token.is_none() => {
                ": not found, or private (for a private repository put a token in GITHUB_TOKEN)"
                    .to_string()
            }
            404 => ": not found, or the token cannot see it".to_string(),
            _ => String::new(),
        };
        Err(GithubError::Status {
            what: what.to_string(),
            status: status.as_u16(),
            hint,
        })
    }

    fn json(&self, what: &str, url: &str) -> Result<String, GithubError> {
        self.get(what, url, "application/vnd.github+json")?
            .text()
            .map_err(|e| GithubError::Network {
                what: what.to_string(),
                reason: e.to_string(),
            })
    }
}

/// A file attached to a GitHub Release.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Asset {
    pub id: u64,
    pub name: String,
    pub size: u64,
}

#[derive(Deserialize)]
struct ReleaseJson {
    assets: Vec<AssetJson>,
}

#[derive(Deserialize)]
struct AssetJson {
    id: u64,
    name: String,
    size: u64,
    state: Option<String>,
}

#[derive(Deserialize)]
struct CommitJson {
    sha: String,
}

/// `releases/tags/{tag}`: the assets that are fully uploaded.
pub fn parse_release_assets(json: &str) -> Result<Vec<Asset>, GithubError> {
    let release: ReleaseJson =
        serde_json::from_str(json).map_err(|e| unexpected("a release", e))?;
    Ok(release
        .assets
        .into_iter()
        .filter(|a| a.state.as_deref().is_none_or(|s| s == "uploaded"))
        .map(|a| Asset {
            id: a.id,
            name: a.name,
            size: a.size,
        })
        .collect())
}

/// `commits?path=...`: commit ids, newest first.
pub fn parse_commit_shas(json: &str) -> Result<Vec<String>, GithubError> {
    let commits: Vec<CommitJson> =
        serde_json::from_str(json).map_err(|e| unexpected("the commit list", e))?;
    Ok(commits.into_iter().map(|c| c.sha).collect())
}

fn unexpected(what: &str, error: impl ToString) -> GithubError {
    GithubError::Unexpected {
        what: what.to_string(),
        reason: error.to_string(),
    }
}

const MAX_FILE_BYTES: u64 = 512 * 1024;

fn is_repo_path(path: &str) -> bool {
    !path.is_empty()
        && path.len() <= 200
        && path.split('/').all(|part| {
            !part.is_empty()
                && part != "."
                && part != ".."
                && part
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
        })
}

fn is_object_id(text: &str) -> bool {
    matches!(text.len(), 40 | 64) && text.bytes().all(|b| b.is_ascii_hexdigit())
}

/// A tag or file name as it appears in a URL.
fn is_url_label(text: &str) -> bool {
    !text.is_empty()
        && text.len() <= 128
        && !text.starts_with(['-', '.'])
        && text
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

fn read_capped(response: Response, what: &str, cap: u64) -> Result<Vec<u8>, GithubError> {
    let too_big = || {
        unexpected(
            what,
            format!("it is larger than wam will download ({cap} bytes)"),
        )
    };
    if response.content_length().is_some_and(|n| n > cap) {
        return Err(too_big());
    }
    let mut bytes = Vec::new();
    response
        .take(cap + 1)
        .read_to_end(&mut bytes)
        .map_err(|e| GithubError::Network {
            what: what.to_string(),
            reason: e.to_string(),
        })?;
    if bytes.len() as u64 > cap {
        return Err(too_big());
    }
    Ok(bytes)
}

impl Github for HttpGithub {
    fn file(
        &self,
        repo: &RepoName,
        path: &str,
        git_ref: Option<&str>,
    ) -> Result<Vec<u8>, GithubError> {
        if !is_repo_path(path) {
            return Err(unexpected(
                "a file",
                format!("{path:?} is not a path in a repository"),
            ));
        }
        if git_ref.is_some_and(|r| !is_object_id(r)) {
            return Err(unexpected("a file", "the ref must be a commit id"));
        }
        let base = &self.base;
        let mut url = format!("{base}/repos/{}/{}/contents/{path}", repo.owner, repo.repo);
        if let Some(commit) = git_ref {
            url.push_str(&format!("?ref={commit}"));
        }
        let response = self.get("a file", &url, "application/vnd.github.raw+json")?;
        read_capped(response, "a file", MAX_FILE_BYTES)
    }

    fn file_history(
        &self,
        repo: &RepoName,
        path: &str,
        limit: usize,
    ) -> Result<Vec<String>, GithubError> {
        if !is_repo_path(path) {
            return Err(unexpected(
                "a file's history",
                format!("{path:?} is not a path in a repository"),
            ));
        }
        let base = &self.base;
        let url = format!(
            "{base}/repos/{}/{}/commits?path={}&per_page={}",
            repo.owner,
            repo.repo,
            path.replace('/', "%2F"),
            limit.clamp(1, 100)
        );
        parse_commit_shas(&self.json("a file's history", &url)?)
    }

    fn release_asset(
        &self,
        repo: &RepoName,
        tag: &str,
        file: &str,
    ) -> Result<Vec<u8>, GithubError> {
        if !is_url_label(tag) || !is_url_label(file) {
            return Err(unexpected(
                "a release file",
                format!("{tag:?} / {file:?} are not plain names"),
            ));
        }
        let base = &self.base;
        let release_url = format!(
            "{base}/repos/{}/{}/releases/tags/{tag}",
            repo.owner, repo.repo
        );
        let assets = parse_release_assets(&self.json("a release", &release_url)?)?;
        let asset = assets.iter().find(|a| a.name == file).ok_or_else(|| {
            unexpected(
                "a release",
                format!("the release {tag} has no file named {file}"),
            )
        })?;
        if asset.size > MAX_ZIP_BYTES {
            return Err(unexpected(
                "a release file",
                "it is larger than wam will download",
            ));
        }
        let url = format!(
            "{base}/repos/{}/{}/releases/assets/{}",
            repo.owner, repo.repo, asset.id
        );
        let response = self.get("a release file", &url, "application/octet-stream")?;
        read_capped(response, "a release file", MAX_ZIP_BYTES)
    }
}

/// Fetches publishers' key files. A client of its own, never `HttpGithub`'s: the domain comes from a file that is not
/// verified yet, so no credential may ever travel to it, nothing is followed to another place, and the answer is small.
pub struct HttpPublisherKeys {
    client: Client,
    /// Tests point it at a local server; in use it is the publisher's HTTPS address.
    base: Option<String>,
}

const MAX_KEY_BYTES: u64 = 64 * 1024;

impl HttpPublisherKeys {
    pub fn new() -> Result<Self, crate::publisher::PublisherError> {
        Self::build(None, true)
    }

    /// For tests: every domain is served from `base` (plain HTTP allowed).
    pub fn for_test(base: &str) -> Result<Self, crate::publisher::PublisherError> {
        Self::build(Some(base.trim_end_matches('/').to_string()), false)
    }

    fn build(
        base: Option<String>,
        https_only: bool,
    ) -> Result<Self, crate::publisher::PublisherError> {
        let _ = rustls::crypto::ring::default_provider().install_default();
        let client = Client::builder()
            .https_only(https_only)
            .redirect(reqwest::redirect::Policy::none())
            .connect_timeout(Duration::from_secs(10))
            .timeout(Duration::from_secs(20))
            .build()
            .map_err(|e| crate::publisher::PublisherError::Fetch {
                domain: String::new(),
                reason: e.to_string(),
            })?;
        Ok(HttpPublisherKeys { client, base })
    }
}

impl crate::publisher::PublisherKeys for HttpPublisherKeys {
    fn key(&self, domain: &str) -> Result<String, crate::publisher::PublisherError> {
        use crate::publisher::{KEY_PATH, PublisherError, key_url};
        let fetch = |reason: String| PublisherError::Fetch {
            domain: domain.to_string(),
            reason,
        };
        let url = match &self.base {
            Some(base) => format!("{base}{KEY_PATH}"),
            None => key_url(domain),
        };
        let response = self
            .client
            .get(&url)
            .header(USER_AGENT, concat!("wam/", env!("CARGO_PKG_VERSION")))
            .send()
            .map_err(|e| fetch(e.to_string()))?;
        let status = response.status();
        if status.is_redirection() {
            return Err(fetch(
                "it redirects, and wam does not follow redirects for a key".into(),
            ));
        }
        if !status.is_success() {
            return Err(fetch(format!("HTTP {}", status.as_u16())));
        }
        if response.content_length().is_some_and(|n| n > MAX_KEY_BYTES) {
            return Err(fetch("the key file is larger than 64 KB".into()));
        }
        let mut bytes = Vec::new();
        response
            .take(MAX_KEY_BYTES + 1)
            .read_to_end(&mut bytes)
            .map_err(|e| fetch(e.to_string()))?;
        if bytes.len() as u64 > MAX_KEY_BYTES {
            return Err(fetch("the key file is larger than 64 KB".into()));
        }
        String::from_utf8(bytes).map_err(|_| fetch("the key file is not text".into()))
    }
}
