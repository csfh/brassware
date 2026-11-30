use std::collections::BTreeMap;
use std::ffi::OsString;
use std::fs;
use std::path::{Path, PathBuf};

use tempfile::tempdir;
use wam::config::{
    ConfigError, ConfigFile, Settings, Source, Spec, config_dir_with, resolve_addons_dir,
};

#[test]
fn a_spec_is_latest_or_a_tag() {
    assert_eq!(Spec::parse("latest"), Spec::Latest);
    assert_eq!(Spec::parse(" "), Spec::Latest);
    assert_eq!(Spec::parse("1.2.0"), Spec::Version("1.2.0".into()));
    assert_eq!(Spec::Version("v1".into()).to_string(), "v1");
    assert_eq!(Spec::Latest.to_string(), "latest");
}

#[test]
fn a_missing_file_is_empty_settings_and_a_broken_one_is_an_error_left_alone() {
    let dir = tempdir().unwrap();
    let file = ConfigFile::in_dir(dir.path());
    assert_eq!(file.load().unwrap(), Settings::default());
    fs::write(&file.path, "addons = [oops").unwrap();
    assert!(matches!(file.load(), Err(ConfigError::Damaged(..))));
    assert_eq!(fs::read_to_string(&file.path).unwrap(), "addons = [oops");
    assert!(matches!(
        file.set_addon("a/b", &Spec::Latest),
        Err(ConfigError::Damaged(..))
    ));
    assert_eq!(
        fs::read_to_string(&file.path).unwrap(),
        "addons = [oops",
        "an edit does not overwrite a file it cannot read"
    );
}

#[test]
fn addons_are_read_with_their_names_lowercased() {
    let dir = tempdir().unwrap();
    let file = ConfigFile::in_dir(dir.path());
    fs::write(
        &file.path,
        "addons_dir = \"/x\"\n[addons]\n\"CSFH/Brassware\" = \"latest\"\n\"a/b\" = \"v2\"\n",
    )
    .unwrap();
    let settings = file.load().unwrap();
    assert_eq!(settings.addons_dir, Some(PathBuf::from("/x")));
    let expected: BTreeMap<String, Spec> = [
        ("csfh/brassware".to_string(), Spec::Latest),
        ("a/b".to_string(), Spec::Version("v2".into())),
    ]
    .into();
    assert_eq!(settings.addons, expected);
}

#[test]
fn editing_the_file_keeps_its_comments_and_everything_else() {
    let dir = tempdir().unwrap();
    let file = ConfigFile::in_dir(dir.path());
    fs::write(&file.path, "# my addons\naddons_dir = \"/x\" # the game\n\n[addons]\n# the set\n\"csfh/brassware\" = \"latest\"\n").unwrap();
    file.set_addon("Someone/Else", &Spec::Version("1.0".into()))
        .unwrap();
    file.set_addons_dir(Path::new("/y")).unwrap();
    let text = fs::read_to_string(&file.path).unwrap();
    assert!(text.contains("# my addons"), "{text}");
    assert!(text.contains("# the set"), "{text}");
    assert!(text.contains("\"csfh/brassware\" = \"latest\""), "{text}");
    let settings = file.load().unwrap();
    assert_eq!(settings.addons_dir, Some(PathBuf::from("/y")));
    assert_eq!(
        settings.addons.get("someone/else"),
        Some(&Spec::Version("1.0".into()))
    );
    file.remove_addon("someone/else").unwrap();
    let after = file.load().unwrap();
    assert!(
        !after.addons.contains_key("someone/else") && after.addons.contains_key("csfh/brassware")
    );
    assert!(
        fs::read_to_string(&file.path)
            .unwrap()
            .contains("# the set")
    );
}

#[test]
fn a_file_that_does_not_exist_is_created_by_the_first_edit() {
    let dir = tempdir().unwrap();
    let file = ConfigFile::in_dir(&dir.path().join("nested/wam"));
    file.set_addon("csfh/brassware", &Spec::Latest).unwrap();
    assert_eq!(
        file.load().unwrap().addons.get("csfh/brassware"),
        Some(&Spec::Latest)
    );
}

#[test]
fn the_addons_folder_comes_from_the_flag_then_the_environment_then_wam_toml_then_detection() {
    let flag = tempdir().unwrap();
    let env = tempdir().unwrap();
    let saved = tempdir().unwrap();
    let found = tempdir().unwrap();
    let settings = Settings {
        addons_dir: Some(saved.path().to_path_buf()),
        ..Settings::default()
    };
    let detected = || vec![found.path().to_path_buf()];
    let pick = |f: Option<&Path>, e: Option<PathBuf>, s: &Settings| {
        resolve_addons_dir(f, e, s, detected).unwrap()
    };
    assert_eq!(
        pick(Some(flag.path()), Some(env.path().to_path_buf()), &settings),
        (flag.path().to_path_buf(), Source::Flag)
    );
    assert_eq!(
        pick(None, Some(env.path().to_path_buf()), &settings),
        (env.path().to_path_buf(), Source::Environment)
    );
    assert_eq!(
        pick(None, None, &settings),
        (saved.path().to_path_buf(), Source::Settings)
    );
    assert_eq!(
        pick(None, None, &Settings::default()),
        (found.path().to_path_buf(), Source::Detected)
    );
}

#[test]
fn detection_is_only_used_when_there_is_exactly_one_install() {
    let a = tempdir().unwrap();
    let b = tempdir().unwrap();
    let none = resolve_addons_dir(None, None, &Settings::default(), Vec::new);
    assert!(matches!(none, Err(ConfigError::NoAddonsDir)));
    let two = resolve_addons_dir(None, None, &Settings::default(), || {
        vec![a.path().into(), b.path().into()]
    });
    let Err(ConfigError::Ambiguous(list)) = two else {
        panic!("two installs must not be chosen between")
    };
    assert_eq!(list.len(), 2);
}

#[test]
fn a_folder_that_was_asked_for_must_exist_and_is_never_replaced_by_detection() {
    let found = tempdir().unwrap();
    let missing = found.path().join("nope");
    let result = resolve_addons_dir(Some(&missing), None, &Settings::default(), || {
        vec![found.path().into()]
    });
    assert!(matches!(result, Err(ConfigError::NotAFolder(_))));
    let saved_but_gone = Settings {
        addons_dir: Some(missing),
        ..Settings::default()
    };
    let result = resolve_addons_dir(None, None, &saved_but_gone, || vec![found.path().into()]);
    assert!(
        matches!(result, Err(ConfigError::NotAFolder(_))),
        "a saved folder that vanished is reported, not silently replaced"
    );
}

#[test]
fn wams_folder_follows_each_platforms_convention() {
    let env = |pairs: &'static [(&str, &str)]| {
        move |name: &str| {
            pairs
                .iter()
                .find(|(k, _)| *k == name)
                .map(|(_, v)| OsString::from(*v))
        }
    };
    let linux = config_dir_with(false, &env(&[("HOME", "/home/me")])).unwrap();
    assert_eq!(linux, PathBuf::from("/home/me/.config/wam"));
    let xdg = config_dir_with(
        false,
        &env(&[("HOME", "/home/me"), ("XDG_CONFIG_HOME", "/cfg")]),
    )
    .unwrap();
    assert_eq!(xdg, PathBuf::from("/cfg/wam"));
    let windows =
        config_dir_with(true, &env(&[("APPDATA", r"C:\Users\me\AppData\Roaming")])).unwrap();
    assert_eq!(
        windows,
        PathBuf::from(r"C:\Users\me\AppData\Roaming").join("wam")
    );
    let fallback = config_dir_with(true, &env(&[("USERPROFILE", r"C:\Users\me")])).unwrap();
    assert_eq!(
        fallback,
        PathBuf::from(r"C:\Users\me")
            .join("AppData")
            .join("Roaming")
            .join("wam")
    );
    assert!(matches!(
        config_dir_with(false, &env(&[])),
        Err(ConfigError::NoHome)
    ));
}

#[test]
fn publishers_are_read_with_their_domains_lowercased_and_fingerprints_upper_cased() {
    let dir = tempdir().unwrap();
    let file = ConfigFile::in_dir(dir.path());
    fs::write(
        &file.path,
        "[publishers]\n\"Brassware.CSFH.dev\" = \"83120ac689d4b8408e1fd9cd10b192b51f0201b8\"\n",
    )
    .unwrap();
    let settings = file.load().unwrap();
    assert_eq!(
        settings
            .publishers
            .get("brassware.csfh.dev")
            .map(String::as_str),
        Some("83120AC689D4B8408E1FD9CD10B192B51F0201B8")
    );
}

#[test]
fn approving_a_publisher_writes_it_without_touching_anything_else() {
    let dir = tempdir().unwrap();
    let file = ConfigFile::in_dir(dir.path());
    fs::write(
        &file.path,
        "# mine\n[addons]\n# the set\n\"csfh/brassware:toaster\" = \"latest\"\n",
    )
    .unwrap();
    file.set_publisher("Example.Test", "abcd1234").unwrap();
    let text = fs::read_to_string(&file.path).unwrap();
    assert!(
        text.contains("# mine")
            && text.contains("# the set")
            && text.contains("\"csfh/brassware:toaster\" = \"latest\""),
        "{text}"
    );
    let settings = file.load().unwrap();
    assert_eq!(
        settings.publishers.get("example.test").map(String::as_str),
        Some("ABCD1234")
    );
    assert!(settings.addons.contains_key("csfh/brassware:toaster"));
    file.remove_publisher("example.test").unwrap();
    assert!(file.load().unwrap().publishers.is_empty());
    assert!(
        fs::read_to_string(&file.path)
            .unwrap()
            .contains("# the set")
    );
}

#[test]
fn a_publishers_table_that_is_not_text_pairs_is_an_error() {
    let dir = tempdir().unwrap();
    let file = ConfigFile::in_dir(dir.path());
    fs::write(&file.path, "[publishers]\n\"example.test\" = 5\n").unwrap();
    assert!(matches!(file.load(), Err(ConfigError::Damaged(..))));
    fs::write(&file.path, "publishers = \"x\"\n").unwrap();
    assert!(matches!(file.load(), Err(ConfigError::Damaged(..))));
}
