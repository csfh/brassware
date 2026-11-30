//! `wam.toml`: what you want installed, and where the game's AddOns folder is. Plus where wam keeps its files.
//!
//! ```toml
//! addons_dir = "/path/to/_forever_/Interface/AddOns"   # optional: found automatically when there is one install
//!
//! [addons]
//! "csfh/brassware:toaster" = "latest"   # the newest verified release (wam up moves it forward)
//! "someone/else" = "1.2.0"        # pinned to that version
//!
//! [publishers]                    # written when you approve a publisher; fill one in to pin it out of band
//! "brassware.csfh.dev" = "83120AC689D4B8408E1FD9CD10B192B51F0201B8"
//! ```
//!
//! The file is yours to edit: wam changes it with `toml_edit`, so comments and layout survive. `wam.lock`, beside it, is
//! what wam installed (see `state`).

use std::collections::BTreeMap;
use std::ffi::OsString;
use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use toml_edit::{DocumentMut, Item, Table, value};

/// What a declared addon asks for.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Spec {
    Latest,
    /// A version (x.y.z), as it is written in the release.
    Version(String),
}

impl Spec {
    pub fn parse(text: &str) -> Self {
        match text.trim() {
            "" | "latest" => Spec::Latest,
            version => Spec::Version(version.to_string()),
        }
    }

    pub fn version(&self) -> Option<&str> {
        match self {
            Spec::Latest => None,
            Spec::Version(version) => Some(version),
        }
    }
}

impl fmt::Display for Spec {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Spec::Latest => f.write_str("latest"),
            Spec::Version(version) => f.write_str(version),
        }
    }
}

#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Settings {
    pub addons_dir: Option<PathBuf>,
    /// `owner/repo:name` (lower case) -> what it asks for.
    pub addons: BTreeMap<String, Spec>,
    /// Publisher domain (lower case) -> the fingerprint of the key the user trusts for it.
    pub publishers: BTreeMap<String, String>,
}

#[derive(Debug, thiserror::Error)]
pub enum ConfigError {
    #[error("could not read or write {0}: {1}")]
    Io(PathBuf, io::Error),
    #[error("{0} is not valid: {1}")]
    Damaged(PathBuf, String),
    #[error(
        "no AddOns folder found: pass --addons-dir PATH, or run `wam config set addons_dir PATH` once"
    )]
    NoAddonsDir,
    #[error("more than one Forever install found, so wam will not choose for you:\n{}\nrun `wam config set addons_dir PATH` with one of them", list(.0))]
    Ambiguous(Vec<PathBuf>),
    #[error("{0} is not a folder")]
    NotAFolder(PathBuf),
    #[error("cannot tell where your home folder is: HOME (or APPDATA on Windows) is not set")]
    NoHome,
    #[error("{0} is not a setting wam has (addons_dir)")]
    UnknownKey(String),
}

fn list(paths: &[PathBuf]) -> String {
    paths
        .iter()
        .map(|p| format!("  {}", p.display()))
        .collect::<Vec<_>>()
        .join("\n")
}

/// Where wam's files live: `$XDG_CONFIG_HOME/wam` (else `~/.config/wam`) on Linux and macOS (as mise does), `%APPDATA%\wam`
/// on Windows. `var` reads an environment variable.
pub fn config_dir_with(
    windows: bool,
    var: &dyn Fn(&str) -> Option<OsString>,
) -> Result<PathBuf, ConfigError> {
    let set = |name: &str| var(name).filter(|v| !v.is_empty()).map(PathBuf::from);
    let base = if windows {
        set("APPDATA").or_else(|| set("USERPROFILE").map(|p| p.join("AppData").join("Roaming")))
    } else {
        set("XDG_CONFIG_HOME").or_else(|| set("HOME").map(|p| p.join(".config")))
    };
    Ok(base.ok_or(ConfigError::NoHome)?.join("wam"))
}

pub fn config_dir() -> Result<PathBuf, ConfigError> {
    config_dir_with(cfg!(windows), &|name| std::env::var_os(name))
}

pub struct ConfigFile {
    pub path: PathBuf,
}

impl ConfigFile {
    pub fn in_dir(dir: &Path) -> Self {
        ConfigFile {
            path: dir.join("wam.toml"),
        }
    }

    fn read_document(&self) -> Result<DocumentMut, ConfigError> {
        match fs::read_to_string(&self.path) {
            Ok(text) => text.parse().map_err(|e: toml_edit::TomlError| {
                ConfigError::Damaged(self.path.clone(), e.to_string())
            }),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(DocumentMut::new()),
            Err(e) => Err(ConfigError::Io(self.path.clone(), e)),
        }
    }

    /// A missing file is empty settings; a file that does not parse is an error and is left as it is.
    pub fn load(&self) -> Result<Settings, ConfigError> {
        let doc = self.read_document()?;
        let bad = |what: &str| ConfigError::Damaged(self.path.clone(), what.to_string());
        let addons_dir = match doc.get("addons_dir") {
            None => None,
            Some(item) => Some(PathBuf::from(
                item.as_str()
                    .ok_or_else(|| bad("addons_dir must be text"))?,
            )),
        };
        let mut addons = BTreeMap::new();
        if let Some(item) = doc.get("addons") {
            let table = item
                .as_table_like()
                .ok_or_else(|| bad("[addons] must be a table"))?;
            for (repo, spec) in table.iter() {
                let spec = spec
                    .as_str()
                    .ok_or_else(|| bad(&format!("{repo} must be \"latest\" or a version")))?;
                addons.insert(repo.to_ascii_lowercase(), Spec::parse(spec));
            }
        }
        let mut publishers = BTreeMap::new();
        if let Some(item) = doc.get("publishers") {
            let table = item
                .as_table_like()
                .ok_or_else(|| bad("[publishers] must be a table"))?;
            for (domain, fingerprint) in table.iter() {
                let fingerprint = fingerprint
                    .as_str()
                    .ok_or_else(|| bad(&format!("{domain} must be a key fingerprint")))?;
                publishers.insert(
                    domain.to_ascii_lowercase(),
                    fingerprint.to_ascii_uppercase(),
                );
            }
        }
        Ok(Settings {
            addons_dir,
            addons,
            publishers,
        })
    }

    /// Edits the file in place, keeping its comments, and writes it beside itself then renames it over.
    fn edit(&self, change: impl FnOnce(&mut DocumentMut)) -> Result<(), ConfigError> {
        let mut doc = self.read_document()?;
        change(&mut doc);
        let io_error = |e| ConfigError::Io(self.path.clone(), e);
        if let Some(parent) = self.path.parent() {
            fs::create_dir_all(parent).map_err(io_error)?;
        }
        let staging = self.path.with_extension("toml.new");
        fs::write(&staging, doc.to_string()).map_err(io_error)?;
        fs::rename(&staging, &self.path).map_err(io_error)
    }

    pub fn set_addon(&self, repo: &str, spec: &Spec) -> Result<(), ConfigError> {
        let repo = repo.to_ascii_lowercase();
        let text = spec.to_string();
        self.edit(|doc| {
            if !doc.get("addons").is_some_and(Item::is_table_like) {
                doc["addons"] = Item::Table(Table::new());
            }
            doc["addons"][&repo] = value(text);
        })
    }

    pub fn remove_addon(&self, repo: &str) -> Result<(), ConfigError> {
        let repo = repo.to_ascii_lowercase();
        self.edit(|doc| {
            if let Some(table) = doc.get_mut("addons").and_then(Item::as_table_like_mut) {
                table.remove(&repo);
            }
        })
    }

    /// Records the key a publisher is trusted with (what the user approved, or pinned by hand).
    pub fn set_publisher(&self, domain: &str, fingerprint: &str) -> Result<(), ConfigError> {
        let domain = domain.to_ascii_lowercase();
        let fingerprint = fingerprint.to_ascii_uppercase();
        self.edit(|doc| {
            if !doc.get("publishers").is_some_and(Item::is_table_like) {
                doc["publishers"] = Item::Table(Table::new());
            }
            doc["publishers"][&domain] = value(fingerprint);
        })
    }

    pub fn remove_publisher(&self, domain: &str) -> Result<(), ConfigError> {
        let domain = domain.to_ascii_lowercase();
        self.edit(|doc| {
            if let Some(table) = doc.get_mut("publishers").and_then(Item::as_table_like_mut) {
                table.remove(&domain);
            }
        })
    }

    pub fn set_addons_dir(&self, dir: &Path) -> Result<(), ConfigError> {
        let text = dir.to_string_lossy().into_owned();
        self.edit(|doc| doc["addons_dir"] = value(text))
    }
}

/// How the AddOns folder was found.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Source {
    Flag,
    Environment,
    Settings,
    Detected,
}

impl fmt::Display for Source {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Source::Flag => "--addons-dir",
            Source::Environment => "WAM_ADDONS_DIR",
            Source::Settings => "wam.toml",
            Source::Detected => "detected",
        })
    }
}

/// The AddOns folder to use: `--addons-dir`, then `WAM_ADDONS_DIR`, then `wam.toml`, then the one Forever install that
/// was found. Several found is an error (wam does not choose between your installs); an explicit choice must exist.
pub fn resolve_addons_dir(
    flag: Option<&Path>,
    environment: Option<PathBuf>,
    settings: &Settings,
    detected: impl FnOnce() -> Vec<PathBuf>,
) -> Result<(PathBuf, Source), ConfigError> {
    let explicit = flag
        .map(|p| (p.to_path_buf(), Source::Flag))
        .or_else(|| environment.map(|p| (p, Source::Environment)))
        .or_else(|| settings.addons_dir.clone().map(|p| (p, Source::Settings)));
    if let Some((dir, source)) = explicit {
        return if dir.is_dir() {
            Ok((dir, source))
        } else {
            Err(ConfigError::NotAFolder(dir))
        };
    }
    let mut found = detected();
    match found.len() {
        0 => Err(ConfigError::NoAddonsDir),
        1 => Ok((found.remove(0), Source::Detected)),
        _ => Err(ConfigError::Ambiguous(found)),
    }
}
