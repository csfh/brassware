//! The real GitHub client against a server on this machine: the paths it asks for, the headers it sends, the limits.

#[macro_use]
mod common;

use common::{Server, ok, serve_with};
use wam::api::HttpGithub;
use wam::github::{Github, RepoName};

const SHA: &str = "0123456789abcdef0123456789abcdef01234567";

fn repo() -> RepoName {
    RepoName::parse("csfh/brassware").unwrap()
}

fn github(server: &Server, token: Option<&str>) -> HttpGithub {
    HttpGithub::for_test(&server.base, token.map(String::from)).unwrap()
}

fn seen(server: &Server) -> Vec<String> {
    server
        .requests
        .lock()
        .unwrap()
        .iter()
        .map(|r| r.to_ascii_lowercase())
        .collect()
}

#[test]
fn a_file_is_asked_for_by_path_as_raw_bytes_with_the_token() {
    let server = serve_with(|_| ok(b"format = 1\n"));
    let bytes = github(&server, Some("tok"))
        .file(&repo(), "toaster/secwrap.toml", None)
        .unwrap();
    assert_eq!(bytes, b"format = 1\n");
    let request = &seen(&server)[0];
    assert!(
        request.starts_with("get /repos/csfh/brassware/contents/toaster/secwrap.toml http/1.1"),
        "{request}"
    );
    assert!(
        request.contains("accept: application/vnd.github.raw+json"),
        "{request}"
    );
    assert!(
        request.contains("authorization: bearer tok"),
        "the token goes to GitHub: {request}"
    );
}

#[test]
fn a_file_at_a_commit_names_the_commit_in_the_query() {
    let server = serve_with(|_| ok(b"x"));
    github(&server, None)
        .file(&repo(), "secwrap.toml", Some(SHA))
        .unwrap();
    assert!(
        seen(&server)[0].starts_with(&format!(
            "get /repos/csfh/brassware/contents/secwrap.toml?ref={SHA} "
        )),
        "{:?}",
        seen(&server)
    );
    assert!(
        !seen(&server)[0].contains("authorization"),
        "no token, no header"
    );
}

#[test]
fn paths_and_refs_that_are_not_plain_are_refused_before_any_request() {
    let server = serve_with(|_| ok(b"x"));
    let gh = github(&server, None);
    for path in [
        "",
        "/etc/passwd",
        "../x",
        "a/../b",
        "a//b",
        "a/./b",
        "a b",
        "a?b=1",
        "a#b",
        "a%2fb",
        "a\\b",
    ] {
        assert!(gh.file(&repo(), path, None).is_err(), "{path:?}");
        assert!(gh.file_history(&repo(), path, 5).is_err(), "{path:?}");
    }
    for bad_ref in [
        "main",
        "v1",
        "abc",
        "../x",
        &format!("{SHA}x"),
        "0123456789abcdef0123456789abcdef0123456?",
    ] {
        assert!(
            gh.file(&repo(), "secwrap.toml", Some(bad_ref)).is_err(),
            "{bad_ref:?}"
        );
    }
    assert!(
        server.requests.lock().unwrap().is_empty(),
        "nothing was sent"
    );
}

#[test]
fn a_file_larger_than_the_cap_is_refused() {
    let server = serve_with(|_| ok(&vec![b'a'; 600 * 1024]));
    assert!(
        github(&server, None)
            .file(&repo(), "secwrap.toml", None)
            .is_err()
    );
}

#[test]
fn a_files_history_asks_for_the_path_and_the_limit() {
    let server = serve_with(|_| ok(br#"[{"sha":"aaaa"},{"sha":"bbbb"}]"#));
    let commits = github(&server, None)
        .file_history(&repo(), "toaster/secwrap.toml", 30)
        .unwrap();
    assert_eq!(commits, vec!["aaaa", "bbbb"]);
    let request = &seen(&server)[0];
    assert!(
        request.starts_with(
            "get /repos/csfh/brassware/commits?path=toaster%2fsecwrap.toml&per_page=30 "
        ),
        "{request}"
    );
}

#[test]
fn a_missing_file_reports_the_status_and_says_private_when_there_is_no_token() {
    let server = serve_with(|_| {
        b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_vec()
    });
    let without = github(&server, None)
        .file(&repo(), "secwrap.toml", None)
        .unwrap_err();
    assert!(
        without.to_string().contains("404") && without.to_string().contains("GITHUB_TOKEN"),
        "{without}"
    );
    let with = github(&server, Some("t"))
        .file(&repo(), "secwrap.toml", None)
        .unwrap_err();
    assert!(
        with.to_string().contains("404") && !with.to_string().contains("put a token"),
        "{with}"
    );
}
