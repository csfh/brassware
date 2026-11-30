//! The binary itself, with its settings in a scratch home. Nothing here reaches the network.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};

use tempfile::tempdir;

fn wam(home: &Path, args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_wam"))
        .args(args)
        .env("HOME", home)
        .env("USERPROFILE", home)
        .env("XDG_CONFIG_HOME", home.join("config"))
        .env("APPDATA", home.join("config"))
        .env_remove("WAM_ADDONS_DIR")
        .env_remove("WINEPREFIX")
        .env_remove("GITHUB_TOKEN")
        .env_remove("GH_TOKEN")
        .output()
        .unwrap()
}

fn text(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).into_owned()
}

/// A Forever client under `home`, laid out like a Battle.net prefix. Returns its AddOns folder.
fn forever(home: &Path, prefix: &str) -> PathBuf {
    let client = home.join(format!(
        "Games/{prefix}/drive_c/Program Files (x86)/World of Warcraft/_forever_"
    ));
    fs::create_dir_all(client.join("Interface/AddOns")).unwrap();
    fs::write(client.join("Wow.exe"), "").unwrap();
    client.join("Interface/AddOns").canonicalize().unwrap()
}

#[test]
fn detect_lists_forever_installs_as_text_and_as_json() {
    let home = tempdir().unwrap();
    let addons = forever(home.path(), "battlenet");
    let out = wam(home.path(), &["detect"]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(text(&out.stdout).trim(), addons.display().to_string());
    let json = wam(home.path(), &["detect", "--json"]);
    let parsed: serde_json::Value = serde_json::from_str(&text(&json.stdout)).unwrap();
    assert_eq!(parsed, serde_json::json!([addons.display().to_string()]));
}

#[test]
fn detect_with_nothing_found_says_so_and_fails() {
    let home = tempdir().unwrap();
    let out = wam(home.path(), &["detect"]);
    assert!(!out.status.success());
    assert!(
        text(&out.stderr).contains("no Forever install found"),
        "{}",
        text(&out.stderr)
    );
}

#[test]
fn config_shows_the_detected_folder_and_where_it_came_from() {
    let home = tempdir().unwrap();
    let addons = forever(home.path(), "battlenet");
    let out = wam(home.path(), &["config"]);
    let shown = text(&out.stdout);
    assert!(
        shown.contains(&format!("addons_dir: {} (detected)", addons.display())),
        "{shown}"
    );
}

#[test]
fn two_installs_are_not_chosen_between_until_one_is_set() {
    let home = tempdir().unwrap();
    forever(home.path(), "one");
    let second = forever(home.path(), "two");
    let out = wam(home.path(), &["where", "csfh/brassware"]);
    assert!(
        text(&out.stderr).contains("more than one Forever install"),
        "{}",
        text(&out.stderr)
    );
    let set = wam(
        home.path(),
        &["config", "set", "addons_dir", second.to_str().unwrap()],
    );
    assert!(set.status.success(), "{}", text(&set.stderr));
    assert_eq!(
        text(&wam(home.path(), &["config", "get", "addons_dir"]).stdout).trim(),
        second.display().to_string()
    );
    let out = wam(home.path(), &["config"]);
    assert!(
        text(&out.stdout).contains("(wam.toml)"),
        "{}",
        text(&out.stdout)
    );
}

#[test]
fn config_set_refuses_a_folder_that_is_not_there_and_a_setting_wam_does_not_have() {
    let home = tempdir().unwrap();
    let missing = home.path().join("nope");
    assert!(
        !wam(
            home.path(),
            &["config", "set", "addons_dir", missing.to_str().unwrap()]
        )
        .status
        .success()
    );
    let unknown = wam(home.path(), &["config", "set", "colour", "red"]);
    assert!(!unknown.status.success());
    assert!(
        text(&unknown.stderr).contains("not a setting"),
        "{}",
        text(&unknown.stderr)
    );
}

#[test]
fn install_with_nothing_declared_says_how_to_declare_something() {
    let home = tempdir().unwrap();
    forever(home.path(), "battlenet");
    let out = wam(home.path(), &["install"]);
    assert!(!out.status.success());
    assert!(
        text(&out.stderr).contains("nothing is declared in wam.toml"),
        "{}",
        text(&out.stderr)
    );
}

#[test]
fn a_bad_repository_name_is_refused_before_anything_else_happens() {
    let home = tempdir().unwrap();
    let addons = forever(home.path(), "battlenet");
    for bad in [
        "not-a-repo",
        "../x/y",
        "a/b/c",
        "a/b@",
        "a/b:",
        "a/b:../x",
        "a/b:x/y",
        "a/b:x y",
        "a/b:x:y",
    ] {
        let out = wam(home.path(), &["use", bad]);
        assert!(!out.status.success(), "{bad}");
        assert_eq!(fs::read_dir(&addons).unwrap().count(), 0);
        assert!(
            !home.path().join("config/wam/wam.toml").exists(),
            "{bad}: nothing is written to wam.toml"
        );
    }
}

#[test]
fn ls_of_nothing_is_empty_and_rm_of_nothing_is_an_error() {
    let home = tempdir().unwrap();
    forever(home.path(), "battlenet");
    assert!(text(&wam(home.path(), &["ls"]).stdout).is_empty());
    assert!(
        text(&wam(home.path(), &["list"]).stdout).is_empty(),
        "list is an alias of ls"
    );
    let json = wam(home.path(), &["ls", "--json"]);
    assert_eq!(text(&json.stdout).trim(), "[]");
    let out = wam(home.path(), &["rm", "csfh/brassware"]);
    assert!(!out.status.success());
    assert!(
        text(&out.stderr).contains("neither installed nor in wam.toml"),
        "{}",
        text(&out.stderr)
    );
}

#[test]
fn rm_drops_the_line_from_wam_toml_of_something_declared_but_never_installed() {
    let home = tempdir().unwrap();
    forever(home.path(), "battlenet");
    let dir = home.path().join("config/wam");
    fs::create_dir_all(&dir).unwrap();
    fs::write(
        dir.join("wam.toml"),
        "# mine\n[addons]\n\"csfh/brassware\" = \"latest\"\n",
    )
    .unwrap();
    let out = wam(home.path(), &["uninstall", "csfh/brassware"]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let after = fs::read_to_string(dir.join("wam.toml")).unwrap();
    assert!(
        after.contains("# mine") && !after.contains("csfh/brassware"),
        "{after}"
    );
}

#[test]
fn doctor_reports_and_fails_only_for_a_real_problem() {
    let home = tempdir().unwrap();
    let out = wam(home.path(), &["doctor"]);
    assert!(!out.status.success(), "no AddOns folder is a problem");
    assert!(
        text(&out.stdout).contains("FAIL  AddOns folder"),
        "{}",
        text(&out.stdout)
    );
    forever(home.path(), "battlenet");
    let good = wam(home.path(), &["doctor", "--json"]);
    assert!(good.status.success(), "{}", text(&good.stderr));
    let checks: serde_json::Value = serde_json::from_str(&text(&good.stdout)).unwrap();
    assert!(
        checks
            .as_array()
            .unwrap()
            .iter()
            .any(|c| c["check"] == "AddOns folder" && c["status"] == "ok")
    );
}

#[test]
fn a_trust_publisher_flag_that_is_not_domain_equals_fingerprint_is_refused_before_anything_is_fetched()
 {
    let home = tempdir().unwrap();
    forever(home.path(), "battlenet");
    for bad in ["nonsense", "=ABC", "example.test=", "example.test"] {
        let out = wam(home.path(), &["use", "a/b:c", "--trust-publisher", bad]);
        assert!(!out.status.success(), "{bad}");
        assert!(
            text(&out.stderr).contains("expected DOMAIN=FINGERPRINT"),
            "{bad}: {}",
            text(&out.stderr)
        );
    }
    assert!(!home.path().join("config/wam/wam.toml").exists());
}

#[test]
fn doctor_says_no_publisher_is_trusted_until_one_is() {
    let home = tempdir().unwrap();
    forever(home.path(), "battlenet");
    let out = wam(home.path(), &["doctor"]);
    assert!(
        text(&out.stdout).contains("asks you the first time"),
        "{}",
        text(&out.stdout)
    );
    let dir = home.path().join("config/wam");
    fs::create_dir_all(&dir).unwrap();
    fs::write(
        dir.join("wam.toml"),
        "[publishers]\n\"example.test\" = \"83120AC689D4B8408E1FD9CD10B192B51F0201B8\"\n",
    )
    .unwrap();
    let out = wam(home.path(), &["doctor"]);
    assert!(
        text(&out.stdout).contains("example.test (key 83120AC689D4B8408E1FD9CD10B192B51F0201B8)"),
        "{}",
        text(&out.stdout)
    );
}

// ---- publishing and publishers ---------------------------------------------------------------------------------

#[cfg(unix)]
mod publishing {
    use super::*;
    use std::process::Stdio;

    const ARCHIVE: &str = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/tests/fixtures/Toaster-0.2.0.zip"
    );
    const OTHER_ARCHIVE: &str = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/tests/fixtures/Toaster-0.1.0.zip"
    );

    /// A throwaway GNUPGHOME (a short path: the agent's socket cannot have a long one) holding one key.
    struct Gpg {
        dir: tempfile::TempDir,
        fingerprint: String,
    }

    impl Gpg {
        fn new() -> Option<Gpg> {
            Command::new("gpg")
                .arg("--version")
                .stdout(Stdio::null())
                .status()
                .ok()?;
            let dir = tempfile::Builder::new()
                .prefix("g")
                .tempdir_in("/tmp")
                .ok()?;
            std::fs::set_permissions(
                dir.path(),
                std::os::unix::fs::PermissionsExt::from_mode(0o700),
            )
            .ok()?;
            let run = |args: &[&str]| {
                let out = Command::new("gpg")
                    .env("GNUPGHOME", dir.path())
                    .args(args)
                    .stderr(Stdio::null())
                    .output()
                    .unwrap();
                assert!(out.status.success(), "gpg {args:?}");
                String::from_utf8_lossy(&out.stdout).into_owned()
            };
            run(&[
                "--batch",
                "--pinentry-mode",
                "loopback",
                "--passphrase",
                "",
                "--quick-gen-key",
                "pub <pub@example.invalid>",
                "ed25519",
                "sign,cert",
                "never",
            ]);
            let listing = run(&["--with-colons", "--list-keys"]);
            let fingerprint = listing
                .lines()
                .find(|l| l.starts_with("fpr"))
                .unwrap()
                .split(':')
                .nth(9)
                .unwrap()
                .to_string();
            Some(Gpg { dir, fingerprint })
        }
    }

    impl Drop for Gpg {
        fn drop(&mut self) {
            let _ = Command::new("gpgconf")
                .env("GNUPGHOME", self.dir.path())
                .args(["--kill", "gpg-agent"])
                .status();
        }
    }

    fn wam_with(gpg: &Gpg, home: &Path, args: &[&str]) -> Output {
        Command::new(env!("CARGO_BIN_EXE_wam"))
            .args(args)
            .env("GNUPGHOME", gpg.dir.path())
            .env("HOME", home)
            .env("XDG_CONFIG_HOME", home.join("config"))
            .env("APPDATA", home.join("config"))
            .output()
            .unwrap()
    }

    fn sign_args<'a>(fp: &'a str, out: &'a str) -> Vec<&'a str> {
        vec![
            "release",
            "sign",
            ARCHIVE,
            "--repo",
            "csfh/brassware",
            "--name",
            "toaster",
            "--version",
            "0.2.0",
            "--publisher",
            "example.test",
            "--path",
            "downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip",
            "--key",
            fp,
            "--out",
            out,
            "--skip-hosted-check",
        ]
    }

    #[test]
    fn a_release_is_signed_and_then_checked_by_the_installers_rules() {
        let Some(gpg) = Gpg::new() else {
            return eprintln!("skipped: gpg is not installed");
        };
        let home = tempdir().unwrap();
        let out = home.path().join("out");
        let args = sign_args(&gpg.fingerprint, out.to_str().unwrap());
        let signed = wam_with(&gpg, home.path(), &args);
        assert!(signed.status.success(), "{}", text(&signed.stderr));
        assert!(
            text(&signed.stdout).contains(&gpg.fingerprint),
            "{}",
            text(&signed.stdout)
        );
        assert!(
            text(&signed.stdout)
                .contains("https://example.test/downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip")
                && !text(&signed.stdout).contains("GitHub Release"),
            "the next step says where the archive goes: {}",
            text(&signed.stdout)
        );
        let toml = fs::read_to_string(out.join("secwrap.toml")).unwrap();
        assert!(
            toml.contains("version = \"0.2.0\"")
                && toml.contains("path = \"downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip\""),
            "{toml}"
        );
        assert!(
            fs::read_to_string(out.join("secwrap.toml.asc"))
                .unwrap()
                .starts_with("-----BEGIN PGP SIGNATURE-----")
        );

        let exported = wam_with(
            &gpg,
            home.path(),
            &["release", "export-key", "--key", &gpg.fingerprint],
        );
        assert!(exported.status.success(), "{}", text(&exported.stderr));
        assert!(text(&exported.stdout).starts_with("-----BEGIN PGP PUBLIC KEY BLOCK-----"));
        let key_file = home.path().join("key.asc");
        fs::write(&key_file, &exported.stdout).unwrap();

        let verify = |archive: &str| {
            wam_with(
                &gpg,
                home.path(),
                &[
                    "release",
                    "verify",
                    out.join("secwrap.toml").to_str().unwrap(),
                    "--key-file",
                    key_file.to_str().unwrap(),
                    "--archive",
                    archive,
                ],
            )
        };
        let good = verify(ARCHIVE);
        assert!(good.status.success(), "{}", text(&good.stderr));
        assert!(
            text(&good.stdout).contains("matches the signed SHA-256"),
            "{}",
            text(&good.stdout)
        );
        let wrong_archive = verify(OTHER_ARCHIVE);
        assert!(!wrong_archive.status.success());
        assert!(
            text(&wrong_archive.stderr).contains("not the archive that was signed for"),
            "{}",
            text(&wrong_archive.stderr)
        );

        let mut changed = fs::read(out.join("secwrap.toml")).unwrap();
        changed[5] ^= 1;
        fs::write(out.join("secwrap.toml"), changed).unwrap();
        let tampered = verify(ARCHIVE);
        assert!(!tampered.status.success());
        assert!(
            text(&tampered.stderr).contains("signature does not match"),
            "{}",
            text(&tampered.stderr)
        );
    }

    #[test]
    fn a_release_an_installer_would_refuse_is_not_written() {
        let Some(gpg) = Gpg::new() else {
            return eprintln!("skipped: gpg is not installed");
        };
        let home = tempdir().unwrap();
        for (flag, value) in [
            ("--version", "v1"),
            ("--publisher", "localhost"),
            ("--name", "Toaster"),
            ("--repo", "csfh"),
        ] {
            let out = home.path().join("out");
            let mut args = sign_args(&gpg.fingerprint, out.to_str().unwrap());
            let at = args.iter().position(|a| *a == flag).unwrap();
            args[at + 1] = value;
            let result = wam_with(&gpg, home.path(), &args);
            assert!(!result.status.success(), "{flag} {value}");
            assert!(
                !out.join("secwrap.toml").exists(),
                "{flag} {value}: nothing is written"
            );
        }
    }

    #[test]
    fn signing_with_a_key_gpg_does_not_have_fails_and_writes_nothing() {
        let Some(gpg) = Gpg::new() else {
            return eprintln!("skipped: gpg is not installed");
        };
        let home = tempdir().unwrap();
        let out = home.path().join("out");
        let args = sign_args(
            "ABABABABABABABABABABABABABABABABABABABAB",
            out.to_str().unwrap(),
        );
        let result = wam_with(&gpg, home.path(), &args);
        assert!(!result.status.success());
        assert!(!out.join("secwrap.toml").exists());
    }
}

#[test]
fn publishers_are_listed_with_their_pins_and_forgotten_without_touching_the_rest() {
    let home = tempdir().unwrap();
    forever(home.path(), "battlenet");
    assert!(text(&wam(home.path(), &["publisher", "ls"]).stdout).is_empty());
    let dir = home.path().join("config/wam");
    fs::create_dir_all(&dir).unwrap();
    fs::write(
        dir.join("wam.toml"),
        "# mine\n[addons]\n\"csfh/brassware:toaster\" = \"latest\"\n\n[publishers]\n\"example.test\" = \"ABCD\"\n\"other.example\" = \"EF01\"\n",
    )
    .unwrap();
    let listed = text(&wam(home.path(), &["publisher", "ls"]).stdout);
    assert!(
        listed.contains("example.test  ABCD") && listed.contains("other.example  EF01"),
        "{listed}"
    );
    let forgotten = wam(home.path(), &["publisher", "forget", "Example.Test"]);
    assert!(forgotten.status.success(), "{}", text(&forgotten.stderr));
    let after = fs::read_to_string(dir.join("wam.toml")).unwrap();
    assert!(
        !after.contains("example.test")
            && after.contains("other.example")
            && after.contains("# mine"),
        "{after}"
    );
}

#[test]
fn a_publisher_that_is_not_a_public_name_is_refused_before_anything_is_fetched() {
    let home = tempdir().unwrap();
    for bad in ["localhost", "10.0.0.1", "a.b:8080", "x.local", "a b.c"] {
        let out = wam(home.path(), &["publisher", "trust", bad]);
        assert!(!out.status.success(), "{bad}");
        assert!(
            text(&out.stderr).contains("not a publisher domain"),
            "{bad}: {}",
            text(&out.stderr)
        );
    }
    assert!(!home.path().join("config/wam/wam.toml").exists());
}

#[test]
fn release_next_says_whether_a_version_may_follow_the_released_one() {
    let home = tempdir().unwrap();
    let previous = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/secwrap-0.2.0.toml");
    let next_from = |previous: &Path, version: &str| {
        wam(
            home.path(),
            &[
                "release",
                "next",
                previous.to_str().unwrap(),
                "--repo",
                "csfh/brassware",
                "--name",
                "toaster",
                "--version",
                version,
            ],
        )
    };
    let next = |version: &str| next_from(&previous, version);
    let later = next("0.3.0");
    assert!(later.status.success(), "{}", text(&later.stderr));
    let same = next("0.2.0");
    assert!(!same.status.success());
    assert!(
        text(&same.stderr).contains("already released"),
        "{}",
        text(&same.stderr)
    );
    let older = next("0.2.0-rc.1");
    assert!(!older.status.success());
    assert!(
        text(&older.stderr).contains("older than the released 0.2.0"),
        "{}",
        text(&older.stderr)
    );

    // columns aligned with spaces, as SPEC.md shows them: read as the format, not matched by a pattern that expects one space
    let aligned = home.path().join("aligned.toml");
    let columns = fs::read_to_string(&previous)
        .unwrap()
        .replace("\nversion = ", "\nversion   = ")
        .replace("\nname = ", "\nname      = ");
    assert!(
        columns.contains("version   = "),
        "the fixture has the line to align"
    );
    fs::write(&aligned, columns).unwrap();
    let again = next_from(&aligned, "0.2.0");
    assert!(!again.status.success());
    assert!(
        text(&again.stderr).contains("already released"),
        "{}",
        text(&again.stderr)
    );

    // a previous file that is not the format is an error, never a check that silently passes
    let unknown = home.path().join("unknown.toml");
    fs::write(
        &unknown,
        fs::read_to_string(&previous).unwrap() + "surprise = 1\n",
    )
    .unwrap();
    let unreadable = next_from(&unknown, "9.0.0");
    assert!(!unreadable.status.success());
}
