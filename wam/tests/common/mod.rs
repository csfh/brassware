//! Shared by the integration tests: macros for the signed fixtures, a stub GitHub serving them, a fake publisher and a
//! fake user, a ready-made environment, and a small recording HTTP server.
#![allow(dead_code)]

use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap};

use tempfile::TempDir;
use wam::github::{Github, GithubError, PackageId, RepoName};
use wam::manager::{Manager, Sources};
use wam::publisher::{Approver, PublisherArchives, PublisherError, PublisherKeys, Question};
use wam::state::Installed;

#[macro_export]
macro_rules! fixture_bytes {
    ($name:literal) => {
        include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/fixtures/",
            $name
        ))
    };
}

#[macro_export]
macro_rules! fixture {
    ($name:literal) => {
        include_str!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/fixtures/",
            $name
        ))
    };
}

/// The fingerprint of a fixture key, from fingerprints.txt (written by make.sh, so it follows a regeneration).
pub fn fingerprint(name: &str) -> String {
    let table = include_str!(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/tests/fixtures/fingerprints.txt"
    ));
    let line = table
        .lines()
        .find(|l| l.starts_with(&format!("{name} ")))
        .expect("a fixture key of that name");
    line.split_once(' ').unwrap().1.to_string()
}

/// A stub GitHub: files by (path, commit) and file histories. (Archives are not on GitHub: see FakeArchives.)
#[derive(Default)]
pub struct FakeGithub {
    pub files: HashMap<(String, Option<String>), Vec<u8>>,
    pub history: HashMap<String, Vec<String>>,
    pub fail_history: bool,
    pub files_asked_for: RefCell<Vec<(String, Option<String>)>>,
}

impl FakeGithub {
    pub fn file(mut self, path: &str, git_ref: Option<&str>, bytes: &[u8]) -> Self {
        self.files
            .insert((path.into(), git_ref.map(String::from)), bytes.to_vec());
        self
    }
    pub fn history(mut self, path: &str, commits: &[&str]) -> Self {
        self.history
            .insert(path.into(), commits.iter().map(|c| c.to_string()).collect());
        self
    }
}

impl Github for FakeGithub {
    fn file(
        &self,
        _: &RepoName,
        path: &str,
        git_ref: Option<&str>,
    ) -> Result<Vec<u8>, GithubError> {
        self.files_asked_for
            .borrow_mut()
            .push((path.to_string(), git_ref.map(String::from)));
        self.files
            .get(&(path.to_string(), git_ref.map(String::from)))
            .cloned()
            .ok_or(GithubError::Status {
                what: "a file".into(),
                status: 404,
                hint: String::new(),
            })
    }
    fn file_history(
        &self,
        _: &RepoName,
        path: &str,
        limit: usize,
    ) -> Result<Vec<String>, GithubError> {
        if self.fail_history {
            return Err(GithubError::Network {
                what: "a file's history".into(),
                reason: "offline".into(),
            });
        }
        Ok(self
            .history
            .get(path)
            .map(|c| c.iter().take(limit).cloned().collect())
            .unwrap_or_default())
    }
}

pub struct FakePublishers {
    pub keys: HashMap<String, String>,
    pub asked: RefCell<Vec<String>>,
}

impl FakePublishers {
    pub fn serving(domain: &str, key: &str) -> Self {
        FakePublishers {
            keys: HashMap::from([(domain.to_string(), key.to_string())]),
            asked: RefCell::new(vec![]),
        }
    }
    pub fn none() -> Self {
        FakePublishers {
            keys: HashMap::new(),
            asked: RefCell::new(vec![]),
        }
    }
}

impl PublisherKeys for FakePublishers {
    fn key(&self, domain: &str) -> Result<String, PublisherError> {
        self.asked.borrow_mut().push(domain.to_string());
        self.keys.get(domain).cloned().ok_or(PublisherError::Fetch {
            domain: domain.into(),
            reason: "HTTP 404".into(),
        })
    }
}

/// A stub publisher site's archives, by (domain, path), and what was asked for.
#[derive(Default)]
pub struct FakeArchives {
    pub files: HashMap<(String, String), Vec<u8>>,
    pub asked: RefCell<Vec<(String, String)>>,
}

impl FakeArchives {
    pub fn with(mut self, domain: &str, path: &str, bytes: &[u8]) -> Self {
        self.files
            .insert((domain.into(), path.into()), bytes.to_vec());
        self
    }
}

impl PublisherArchives for FakeArchives {
    fn archive(&self, domain: &str, path: &str) -> Result<Vec<u8>, PublisherError> {
        self.asked
            .borrow_mut()
            .push((domain.to_string(), path.to_string()));
        self.files
            .get(&(domain.to_string(), path.to_string()))
            .cloned()
            .ok_or(PublisherError::Archive {
                domain: domain.into(),
                reason: "HTTP 404".into(),
            })
    }
}

pub struct FakeUser {
    pub answer: Result<bool, ()>,
    pub questions: RefCell<Vec<Question>>,
}

impl FakeUser {
    pub fn saying(answer: bool) -> Self {
        FakeUser {
            answer: Ok(answer),
            questions: RefCell::new(vec![]),
        }
    }
    pub fn absent() -> Self {
        FakeUser {
            answer: Err(()),
            questions: RefCell::new(vec![]),
        }
    }
}

impl Approver for FakeUser {
    fn approve(&self, q: &Question) -> Result<bool, PublisherError> {
        self.questions.borrow_mut().push(q.clone());
        self.answer
            .map_err(|_| PublisherError::NotInteractive(q.publisher.clone()))
    }
}

pub const NOW: i64 = 1_795_000_000; // late 2026: after the fixtures were made, long after the 2020 expiry

pub fn toaster() -> PackageId {
    PackageId::parse("csfh/brassware:toaster").unwrap()
}

/// toaster 0.2.0 (commit c2) and 0.1.0 (commit c1) of csfh/brassware, genuinely signed by alice for example.test.
pub fn toaster_repository() -> FakeGithub {
    FakeGithub::default()
        .history("toaster/secwrap.toml", &["c2", "c1"])
        .file(
            "toaster/secwrap.toml",
            Some("c2"),
            fixture_bytes!("secwrap-0.2.0.toml"),
        )
        .file(
            "toaster/secwrap.toml.asc",
            Some("c2"),
            fixture_bytes!("secwrap-0.2.0.toml.asc"),
        )
        .file(
            "toaster/secwrap.toml",
            Some("c1"),
            fixture_bytes!("secwrap-0.1.0.toml"),
        )
        .file(
            "toaster/secwrap.toml.asc",
            Some("c1"),
            fixture_bytes!("secwrap-0.1.0.toml.asc"),
        )
}

/// Their archives, on the publisher's site at the paths the fixtures sign.
pub fn toaster_archives() -> FakeArchives {
    FakeArchives::default()
        .with(
            "example.test",
            "downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip",
            fixture_bytes!("Toaster-0.2.0.zip"),
        )
        .with(
            "example.test",
            "downloads/addons/toaster/0.1.0/Toaster-0.1.0.zip",
            fixture_bytes!("Toaster-0.1.0.zip"),
        )
}

/// Everything a Manager borrows, with the usual fixtures behind it.
pub struct Env {
    pub github: FakeGithub,
    pub publishers: FakePublishers,
    pub archives: FakeArchives,
    pub user: FakeUser,
    pub pins: BTreeMap<String, String>,
    pub flags: BTreeMap<String, String>,
    pub dir: TempDir,
    pub now: i64,
}

impl Env {
    pub fn standard() -> Self {
        Env::with(toaster_repository())
    }

    pub fn with(github: FakeGithub) -> Self {
        Env {
            github,
            publishers: FakePublishers::serving("example.test", fixture!("alice.pub.asc")),
            archives: toaster_archives(),
            user: FakeUser::saying(true),
            pins: BTreeMap::new(),
            flags: BTreeMap::new(),
            dir: tempfile::tempdir().unwrap(),
            now: NOW,
        }
    }

    pub fn manager(&self) -> Manager<'_, FakeGithub> {
        Manager::new(
            Sources {
                github: &self.github,
                keys: &self.publishers,
                archives: &self.archives,
            },
            &self.user,
            self.dir.path(),
            &self.pins,
            &self.flags,
            self.now,
        )
    }

    pub fn installed_folders(&self) -> usize {
        std::fs::read_dir(self.dir.path()).unwrap().count()
    }
}

pub fn alice_fp() -> String {
    fingerprint("alice")
}

/// A lock entry for toaster as if wam had installed `version` from example.test.
pub fn locked(version: &str, sha256: &str) -> Installed {
    Installed {
        version: version.into(),
        sha256: sha256.into(),
        publisher: "example.test".into(),
        signer: alice_fp(),
        signed_at: 1,
        folders: vec!["Toaster".into()],
    }
}

/// A server on this machine for the HTTP tests: answers each request with `respond(request text)`, and keeps the
/// requests it saw.
pub struct Server {
    pub base: String,
    pub requests: std::sync::Arc<std::sync::Mutex<Vec<String>>>,
}

pub fn serve_with(respond: impl Fn(&str) -> Vec<u8> + Send + 'static) -> Server {
    use std::io::{Read, Write};
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let requests = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
    let seen = requests.clone();
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let Ok(mut stream) = stream else { return };
            let mut buffer = Vec::new();
            let mut chunk = [0u8; 1024];
            while !buffer.windows(4).any(|w| w == b"\r\n\r\n") {
                match stream.read(&mut chunk) {
                    Ok(0) | Err(_) => break,
                    Ok(n) => buffer.extend_from_slice(&chunk[..n]),
                }
            }
            let request = String::from_utf8_lossy(&buffer).into_owned();
            let response = respond(&request);
            seen.lock().unwrap().push(request);
            let _ = stream.write_all(&response);
        }
    });
    Server { base, requests }
}

pub fn serve(response: Vec<u8>) -> Server {
    serve_with(move |_| response.clone())
}

pub fn ok(body: &[u8]) -> Vec<u8> {
    let mut r = format!(
        "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    )
    .into_bytes();
    r.extend_from_slice(body);
    r
}
