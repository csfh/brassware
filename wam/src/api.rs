//! GitHub's REST API over HTTPS: the real implementation of [`Github`].
//!
//! Only api.github.com is ever contacted, and the token (GITHUB_TOKEN or GH_TOKEN, needed for a private repository) is
//! sent only there. GitHub holds `secwrap.toml` and the repository's history; the archives are not on GitHub but on the
//! publisher's own site, fetched by [`HttpPublisher`] with a client that has no token.

use std::io::Read;
use std::time::Duration;

use reqwest::blocking::{Client, Response};
use reqwest::header::{ACCEPT, AUTHORIZATION, USER_AGENT};
use serde::Deserialize;

use crate::github::{Github, GithubError, RepoName};

const API: &str = "https://api.github.com";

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

#[derive(Deserialize)]
struct CommitJson {
    sha: String,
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
}

/// Fetches what a publisher serves: their key file and their archives. A client of its own, never `HttpGithub`'s: the
/// domain comes from a file that is not verified yet, so no credential may ever travel to it, nothing is followed to
/// another place, and what it sends back is read only up to a cap.
pub struct HttpPublisher {
    client: Client,
    /// Tests point it at a local server; in use it is the publisher's HTTPS address.
    base: Option<String>,
    max_archive_bytes: u64,
}

const MAX_KEY_BYTES: u64 = 64 * 1024;
/// The most an archive may be. Addons are a few megabytes; this is only to stop a runaway download.
const MAX_ARCHIVE_BYTES: u64 = 128 * 1024 * 1024;
/// For tests: a cap small enough to exceed in a test.
const TEST_MAX_ARCHIVE_BYTES: u64 = 1024 * 1024;

impl HttpPublisher {
    pub fn new() -> Result<Self, crate::publisher::PublisherError> {
        Self::build(None, true, MAX_ARCHIVE_BYTES)
    }

    /// For tests: every domain is served from `base` (plain HTTP allowed), and archives may be 1 MiB at most.
    pub fn for_test(base: &str) -> Result<Self, crate::publisher::PublisherError> {
        Self::build(
            Some(base.trim_end_matches('/').to_string()),
            false,
            TEST_MAX_ARCHIVE_BYTES,
        )
    }

    fn build(
        base: Option<String>,
        https_only: bool,
        max_archive_bytes: u64,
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
        Ok(HttpPublisher {
            client,
            base,
            max_archive_bytes,
        })
    }

    /// One GET, no credentials, no redirects, at most `cap` bytes. `fail` makes the error of the caller's kind.
    fn get_capped(
        &self,
        url: &str,
        cap: u64,
        timeout: Duration,
        what: &str,
        fail: &dyn Fn(String) -> crate::publisher::PublisherError,
    ) -> Result<Vec<u8>, crate::publisher::PublisherError> {
        let response = self
            .client
            .get(url)
            .timeout(timeout)
            .header(USER_AGENT, concat!("wam/", env!("CARGO_PKG_VERSION")))
            .send()
            .map_err(|e| fail(e.to_string()))?;
        let status = response.status();
        if status.is_redirection() {
            return Err(fail(format!(
                "it redirects, and wam does not follow redirects for {what}"
            )));
        }
        if !status.is_success() {
            return Err(fail(format!("HTTP {}", status.as_u16())));
        }
        if response.content_length().is_some_and(|n| n > cap) {
            return Err(fail(format!("{what} is larger than {}", describe(cap))));
        }
        let mut bytes = Vec::new();
        response
            .take(cap + 1)
            .read_to_end(&mut bytes)
            .map_err(|e| fail(e.to_string()))?;
        if bytes.len() as u64 > cap {
            return Err(fail(format!("{what} is larger than {}", describe(cap))));
        }
        Ok(bytes)
    }
}

fn describe(bytes: u64) -> String {
    if bytes >= 1024 * 1024 {
        format!("{} MB", bytes / (1024 * 1024))
    } else {
        format!("{} KB", bytes / 1024)
    }
}

impl crate::publisher::PublisherKeys for HttpPublisher {
    fn key(&self, domain: &str) -> Result<String, crate::publisher::PublisherError> {
        use crate::publisher::{KEY_PATH, PublisherError, key_url};
        let fail = |reason: String| PublisherError::Fetch {
            domain: domain.to_string(),
            reason,
        };
        let url = match &self.base {
            Some(base) => format!("{base}{KEY_PATH}"),
            None => key_url(domain),
        };
        let bytes = self.get_capped(
            &url,
            MAX_KEY_BYTES,
            Duration::from_secs(20),
            "the key file",
            &fail,
        )?;
        String::from_utf8(bytes).map_err(|_| fail("the key file is not text".into()))
    }
}

impl crate::publisher::PublisherArchives for HttpPublisher {
    fn archive(
        &self,
        domain: &str,
        path: &str,
    ) -> Result<Vec<u8>, crate::publisher::PublisherError> {
        use crate::publisher::{PublisherError, archive_url, validate_domain};
        let fail = |reason: String| PublisherError::Archive {
            domain: domain.to_string(),
            reason,
        };
        let domain = validate_domain(domain)?;
        if !crate::release::is_archive_path(path) {
            return Err(fail(format!("{path:?} is not a plain archive path")));
        }
        let url = match &self.base {
            Some(base) => format!("{base}/{path}"),
            None => archive_url(&domain, path),
        };
        self.get_capped(
            &url,
            self.max_archive_bytes,
            Duration::from_secs(300),
            "the archive",
            &fail,
        )
    }
}
