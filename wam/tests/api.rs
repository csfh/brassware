//! The shapes GitHub answers with, as wam reads them (no network).

use wam::github::GithubError;

#[test]
fn a_releases_files_are_read_and_unfinished_uploads_are_left_out() {
    let json = r#"{"tag_name":"toaster-v0.2.0","assets":[
        {"id":11,"name":"Toaster-0.2.0.zip","size":4096,"state":"uploaded","url":"u"},
        {"id":12,"name":"half.zip","size":1,"state":"starter","url":"u"},
        {"id":13,"name":"old.zip","size":7,"url":"u"}]}"#;
    let assets = wam::api::parse_release_assets(json).unwrap();
    assert_eq!(
        assets,
        vec![
            wam::api::Asset {
                id: 11,
                name: "Toaster-0.2.0.zip".into(),
                size: 4096
            },
            wam::api::Asset {
                id: 13,
                name: "old.zip".into(),
                size: 7
            },
        ]
    );
    assert!(matches!(
        wam::api::parse_release_assets("{\"message\":\"Not Found\"}"),
        Err(GithubError::Unexpected { .. })
    ));
}

#[test]
fn a_files_history_is_its_commit_ids_newest_first() {
    let json = r#"[{"sha":"aaaa","commit":{}},{"sha":"bbbb","commit":{}}]"#;
    assert_eq!(
        wam::api::parse_commit_shas(json).unwrap(),
        vec!["aaaa".to_string(), "bbbb".to_string()]
    );
    assert_eq!(
        wam::api::parse_commit_shas("[]").unwrap(),
        Vec::<String>::new()
    );
    assert!(wam::api::parse_commit_shas("nope").is_err());
}
