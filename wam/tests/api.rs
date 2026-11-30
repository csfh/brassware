//! The shapes GitHub answers with, as wam reads them (no network).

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
