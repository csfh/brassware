//! The real key fetch, against servers on this machine. No credential may reach a publisher, nothing is followed
//! anywhere, and the answer is small.

#[macro_use]
mod common;

use common::{Server, ok, serve};
use wam::api::HttpPublisherKeys;
use wam::publisher::{PublisherError, PublisherKeys};

fn keys_at(server: &Server) -> HttpPublisherKeys {
    HttpPublisherKeys::for_test(&server.base).unwrap()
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
