//! The real fetches from a publisher (their key, their archives), against servers on this machine. No credential may
//! reach a publisher, nothing is followed anywhere, and the answer is small enough to hold.

#[macro_use]
mod common;

use common::{Server, ok, serve};
use wam::api::HttpPublisher;
use wam::publisher::{PublisherArchives, PublisherError, PublisherKeys, archive_url};

fn keys_at(server: &Server) -> HttpPublisher {
    HttpPublisher::for_test(&server.base).unwrap()
}

#[test]
fn the_key_is_fetched_from_the_well_known_path_with_no_credentials() {
    let server = serve(ok(b"-----BEGIN PGP PUBLIC KEY BLOCK-----"));
    let text = keys_at(&server).key("example.test").unwrap();
    assert_eq!(text, "-----BEGIN PGP PUBLIC KEY BLOCK-----");
    let seen = server.requests.lock().unwrap();
    assert_eq!(seen.len(), 1);
    let request = seen[0].to_ascii_lowercase();
    assert!(
        request.starts_with("get /.well-known/secwrap/key.asc "),
        "{request}"
    );
    for credential in ["authorization", "cookie", "proxy-authorization", "x-github"] {
        assert!(
            !request.contains(credential),
            "a {credential} header reached the publisher: {request}"
        );
    }
    assert!(request.contains("user-agent: wam/"), "{request}");
}

#[test]
fn a_redirect_is_an_error_and_is_not_followed() {
    let elsewhere = serve(ok(b"the key"));
    let redirecting = serve(
        format!("HTTP/1.1 302 Found\r\nLocation: {}/.well-known/secwrap/key.asc\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", elsewhere.base)
            .into_bytes(),
    );
    let error = keys_at(&redirecting).key("example.test").unwrap_err();
    assert!(
        matches!(&error, PublisherError::Fetch { reason, .. } if reason.contains("redirect")),
        "{error:?}"
    );
    assert!(
        elsewhere.requests.lock().unwrap().is_empty(),
        "the redirect target was contacted"
    );
}

#[test]
fn an_error_status_is_an_error() {
    let server =
        serve(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_vec());
    let error = keys_at(&server).key("example.test").unwrap_err();
    assert!(
        matches!(&error, PublisherError::Fetch { reason, .. } if reason.contains("404")),
        "{error:?}"
    );
}

#[test]
fn a_key_file_larger_than_64_kb_is_refused_however_it_is_announced() {
    let big = vec![b'a'; 70 * 1024];
    let announced = serve(ok(&big));
    assert!(
        keys_at(&announced).key("example.test").is_err(),
        "with a Content-Length"
    );
    let mut unannounced = b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n".to_vec();
    unannounced.extend_from_slice(&big);
    let silent = serve(unannounced);
    assert!(
        keys_at(&silent).key("example.test").is_err(),
        "with no Content-Length"
    );
}

#[test]
fn a_key_file_that_is_not_text_is_refused() {
    let server = serve(ok(&[0xff, 0xfe, 0x00, 0x80]));
    assert!(keys_at(&server).key("example.test").is_err());
}

// --- archives: https://<publisher>/<path> -----------------------------------------------------------------------------------

#[test]
fn the_archive_address_is_the_publishers_site_and_the_signed_path() {
    assert_eq!(
        archive_url(
            "brassware.csfh.dev",
            "downloads/addons/toaster/0.4.0/toaster-0.4.0.zip"
        ),
        "https://brassware.csfh.dev/downloads/addons/toaster/0.4.0/toaster-0.4.0.zip"
    );
}

#[test]
fn an_archive_is_fetched_by_its_path_with_no_credentials_and_arrives_intact() {
    // a GitHub token in the environment must never travel to a publisher
    unsafe { std::env::set_var("GITHUB_TOKEN", "ghp_must_never_be_sent") };
    let body: Vec<u8> = (0..=255u8).cycle().take(300_000).collect();
    let server = serve(ok(&body));
    let got = keys_at(&server)
        .archive(
            "example.test",
            "downloads/addons/toaster/0.4.0/toaster-0.4.0.zip",
        )
        .unwrap();
    assert_eq!(got, body, "binary bytes, unchanged");
    let seen = server.requests.lock().unwrap();
    assert_eq!(seen.len(), 1);
    let request = seen[0].to_ascii_lowercase();
    assert!(
        request.starts_with("get /downloads/addons/toaster/0.4.0/toaster-0.4.0.zip "),
        "{request}"
    );
    for credential in [
        "authorization",
        "cookie",
        "proxy-authorization",
        "x-github",
        "ghp_",
    ] {
        assert!(
            !request.contains(credential),
            "{credential} reached the publisher: {request}"
        );
    }
    assert!(request.contains("user-agent: wam/"), "{request}");
}

#[test]
fn an_archive_redirect_is_an_error_and_is_not_followed() {
    let elsewhere = serve(ok(b"an archive somewhere else"));
    let redirecting = serve(
        format!("HTTP/1.1 301 Moved Permanently\r\nLocation: {}/x.zip\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", elsewhere.base)
            .into_bytes(),
    );
    let error = keys_at(&redirecting)
        .archive("example.test", "x.zip")
        .unwrap_err();
    assert!(
        matches!(&error, PublisherError::Archive { reason, .. } if reason.contains("redirect")),
        "{error:?}"
    );
    assert!(
        elsewhere.requests.lock().unwrap().is_empty(),
        "the redirect target was contacted"
    );
}

#[test]
fn an_archive_error_status_names_the_archive_not_a_key() {
    let server =
        serve(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_vec());
    let error = keys_at(&server)
        .archive("example.test", "x.zip")
        .unwrap_err();
    assert!(
        matches!(&error, PublisherError::Archive { domain, reason } if reason.contains("404") && domain == "example.test"),
        "{error:?}"
    );
    let text = error.to_string();
    assert!(text.contains("archive") && !text.contains("key"), "{text}");
}

#[test]
fn an_archive_larger_than_the_cap_is_refused_however_it_is_announced() {
    // for_test lowers the cap to 1 MiB; the real one is 128 MiB
    let big = vec![7u8; 2 * 1024 * 1024];
    let announced = serve(ok(&big));
    assert!(
        keys_at(&announced)
            .archive("example.test", "x.zip")
            .is_err(),
        "with a Content-Length"
    );
    let mut unannounced = b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n".to_vec();
    unannounced.extend_from_slice(&big);
    let silent = serve(unannounced);
    assert!(
        keys_at(&silent).archive("example.test", "x.zip").is_err(),
        "with no Content-Length"
    );
    let fits = serve(ok(&vec![7u8; 512 * 1024]));
    assert_eq!(
        keys_at(&fits)
            .archive("example.test", "x.zip")
            .unwrap()
            .len(),
        512 * 1024
    );
}

#[test]
fn an_archive_path_that_is_not_plain_is_refused_before_any_request() {
    let server = serve(ok(b"x"));
    for path in ["../x.zip", "/x.zip", "a?b.zip", "a@b/x.zip", "a//x.zip", ""] {
        assert!(
            keys_at(&server).archive("example.test", path).is_err(),
            "{path:?}"
        );
    }
    assert!(
        server.requests.lock().unwrap().is_empty(),
        "a request was made for a path that is not plain"
    );
}

#[test]
fn an_archive_is_never_requested_from_a_domain_that_is_not_a_plain_public_name() {
    let server = serve(ok(b"x"));
    for domain in [
        "localhost",
        "10.0.0.1",
        "[::1]",
        "example.test:8080",
        "example.test/evil",
        "user@example.test",
        "",
    ] {
        let error = keys_at(&server).archive(domain, "x.zip").unwrap_err();
        assert!(
            matches!(error, PublisherError::BadDomain(_)),
            "{domain:?}: {error:?}"
        );
    }
    assert!(
        server.requests.lock().unwrap().is_empty(),
        "a request was made for a domain that is not a plain public name"
    );
}
