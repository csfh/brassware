use wam::github::PackageId;

#[test]
fn a_monorepo_package_lives_in_its_own_folder() {
    let id = PackageId::parse("CSFH/Brassware:Toaster").unwrap();
    assert_eq!(
        (id.repo.key().as_str(), id.name.as_str()),
        ("csfh/brassware", "toaster")
    );
    assert_eq!(id.release_path(), "toaster/secwrap.toml");
    assert_eq!(id.signature_path(), "toaster/secwrap.toml.asc");
    assert_eq!(id.key(), "csfh/brassware:toaster");
    assert_eq!(id.to_string(), "csfh/brassware:toaster");
}

#[test]
fn a_repository_that_is_one_package_has_release_toml_at_its_root_and_is_named_like_the_repository()
{
    let id = PackageId::parse("someone/My-Addon").unwrap();
    assert_eq!(id.name, "my-addon");
    assert_eq!(id.release_path(), "secwrap.toml");
    assert_eq!(id.signature_path(), "secwrap.toml.asc");
    assert_eq!(id.key(), "someone/my-addon");
}

#[test]
fn a_name_that_could_change_the_path_is_refused() {
    for bad in [
        "a/b:",
        "a/b:../x",
        "a/b:x/y",
        "a/b:x y",
        "a/b:x.y",
        "a/b:x?y",
        "a/b:x#y",
        "a/b:%2e",
        "a/b:x:y",
        "a/b:..",
        ":x",
        "a:x",
        "a/b/c:x",
        "a/b:\u{fc}",
        &format!("a/b:{}", "x".repeat(65)),
    ] {
        assert!(PackageId::parse(bad).is_err(), "{bad:?} should be refused");
    }
}

#[test]
fn a_repository_whose_name_could_not_be_a_package_name_is_refused_when_it_is_the_package() {
    // secwrap.toml's `name` allows no dot, so `someone/my.addon` on its own could never verify
    assert!(PackageId::parse("someone/my.addon").is_err());
    // in a subfolder the package has its own name, and the repository may be called anything GitHub allows
    assert_eq!(
        PackageId::parse("someone/my.addon:thing").unwrap().name,
        "thing"
    );
}
