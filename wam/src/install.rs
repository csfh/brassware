//! Reading a release zip and putting its addons into the AddOns folder.
//!
//! An addon is a folder `X` holding `X.toc` (or a flavoured `X_Mainline.toc`, `X-Classic.toc`...). The outermost such
//! folder is the addon: a library with its own toc inside it is part of it. An archive with a toc at its very top installs
//! as a folder named after that toc. Everything else in the archive (docs, tools, tests) stays out.
//!
//! Safety, all checked before a single file is written:
//!  * a path with `..`, an absolute path, a backslash or an odd folder name refuses the whole release;
//!  * so does a link: a symlink in an addon folder would reach outside it;
//!  * a size and file-count ceiling, since the zip's own sizes are checked as it is read, not trusted;
//!  * a folder that exists and is not recorded as this package's is never touched.
//!
//! The install is staged in a dot-folder inside the AddOns folder (the same filesystem, so a rename is atomic per
//! folder) and swapped in; if a swap fails the folders already swapped are put back.

use std::collections::BTreeSet;
use std::fs;
use std::io::{self, Cursor, Read};
use std::path::{Path, PathBuf};

use zip::ZipArchive;

use crate::state::{Installed, State};

const MAX_UNPACKED_BYTES: u64 = 256 * 1024 * 1024;
const MAX_FILES: usize = 50_000;

#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub enum InstallError {
    #[error("the release has no addon in it (no folder holding a .toc file of its own name)")]
    NoAddons,
    #[error("the release has a path that is not safe to unpack: {0}")]
    UnsafePath(String),
    #[error("the release has a link, which wam does not install: {0}")]
    Link(String),
    #[error("the release is larger than wam will unpack")]
    TooLarge,
    #[error(
        "{folder} is already in the AddOns folder and is not wam's: move it away or remove it first"
    )]
    NotWams { folder: String },
    #[error("{0} is not installed by wam")]
    NotInstalled(String),
    #[error("the release could not be read as a zip: {0}")]
    Zip(String),
    #[error("could not write to the AddOns folder: {0}")]
    Io(String),
}

impl From<io::Error> for InstallError {
    fn from(error: io::Error) -> Self {
        InstallError::Io(error.to_string())
    }
}

impl From<zip::result::ZipError> for InstallError {
    fn from(error: zip::result::ZipError) -> Self {
        InstallError::Zip(error.to_string())
    }
}

/// What was verified about the release being installed, kept in the state.
pub struct ReleaseInfo {
    pub version: String,
    pub sha256: String,
    pub publisher: String,
    pub signer: String,
    pub signed_at: u32,
}

/// A file of the release: where it goes, relative to the release's top folder.
struct Entry {
    index: usize,
    parts: Vec<String>,
}

struct Addon {
    name: String,
    /// The release path of the addon's folder (empty: the release's root).
    root: Vec<String>,
}

/// An addon folder name wam will create or remove. Names come from the release and from the state file, so both are
/// held to this.
fn is_folder_name(name: &str) -> bool {
    !name.is_empty()
        && !name.starts_with('.')
        && name.len() <= 64
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '.' | ' '))
}

fn read_entries(archive: &mut ZipArchive<Cursor<&[u8]>>) -> Result<Vec<Entry>, InstallError> {
    if archive.len() > MAX_FILES {
        return Err(InstallError::TooLarge);
    }
    let mut entries = Vec::new();
    let mut unpacked = 0u64;
    for index in 0..archive.len() {
        let file = archive.by_index(index)?;
        let name = file.name()?.to_string();
        if file.is_symlink() {
            return Err(InstallError::Link(name));
        }
        if name.contains('\\') || name.starts_with('/') || name.contains('\0') {
            return Err(InstallError::UnsafePath(name));
        }
        let mut parts: Vec<String> = Vec::new();
        for part in name.split('/').filter(|p| !p.is_empty()) {
            if part == ".." || part == "." {
                return Err(InstallError::UnsafePath(name));
            }
            parts.push(part.to_string());
        }
        unpacked += file.size();
        if unpacked > MAX_UNPACKED_BYTES {
            return Err(InstallError::TooLarge);
        }
        if file.is_dir() || parts.is_empty() {
            continue;
        }
        entries.push(Entry { index, parts });
    }
    Ok(entries)
}

/// The toc's own name without `.toc`, when it belongs to a folder called `folder`.
fn toc_stem(file_name: &str) -> Option<&str> {
    file_name.strip_suffix(".toc")
}

fn belongs_to(stem: &str, folder: &str) -> bool {
    stem == folder
        || stem
            .strip_prefix(folder)
            .is_some_and(|rest| rest.starts_with('_') || rest.starts_with('-'))
}

fn find_addons(entries: &[Entry]) -> Result<Vec<Addon>, InstallError> {
    // a toc in the release's root: the repository is one addon, named after the shortest toc name
    let root_stem = entries
        .iter()
        .filter(|e| e.parts.len() == 1)
        .filter_map(|e| toc_stem(&e.parts[0]))
        .min_by_key(|stem| stem.len());
    if let Some(stem) = root_stem {
        if !is_folder_name(stem) {
            return Err(InstallError::UnsafePath(stem.to_string()));
        }
        return Ok(vec![Addon {
            name: stem.to_string(),
            root: Vec::new(),
        }]);
    }

    let mut roots: Vec<Vec<String>> = Vec::new();
    for entry in entries {
        let Some((file_name, folder_path)) = entry.parts.split_last() else {
            continue;
        };
        let (Some(stem), Some(folder)) = (toc_stem(file_name), folder_path.last()) else {
            continue;
        };
        if belongs_to(stem, folder) && !roots.contains(&folder_path.to_vec()) {
            roots.push(folder_path.to_vec());
        }
    }
    // the outermost wins: a toc inside an addon's folder is a bundled library, part of it
    let all = roots.clone();
    roots.retain(|root| {
        !all.iter()
            .any(|other| other.len() < root.len() && root.starts_with(other))
    });
    let mut addons = Vec::new();
    for root in roots {
        let name = root.last().expect("a folder holds the toc").clone();
        if !is_folder_name(&name) {
            return Err(InstallError::UnsafePath(name));
        }
        addons.push(Addon { name, root });
    }
    addons.sort_by(|a, b| a.name.cmp(&b.name));
    if addons.is_empty() {
        return Err(InstallError::NoAddons);
    }
    Ok(addons)
}

fn open(zip: &[u8]) -> Result<ZipArchive<Cursor<&[u8]>>, InstallError> {
    Ok(ZipArchive::new(Cursor::new(zip))?)
}

/// The addon folders a release holds, sorted.
pub fn discover(zip: &[u8]) -> Result<Vec<String>, InstallError> {
    let mut archive = open(zip)?;
    let entries = read_entries(&mut archive)?;
    Ok(find_addons(&entries)?.into_iter().map(|a| a.name).collect())
}

fn extract(
    archive: &mut ZipArchive<Cursor<&[u8]>>,
    entries: &[Entry],
    addon: &Addon,
    into: &Path,
) -> Result<(), InstallError> {
    let mut remaining = MAX_UNPACKED_BYTES;
    for entry in entries.iter().filter(|e| e.parts.starts_with(&addon.root)) {
        let target: PathBuf = entry.parts[addon.root.len()..]
            .iter()
            .fold(into.join(&addon.name), |p, part| p.join(part));
        if let Some(parent) = target.parent() {
            fs::create_dir_all(parent)?;
        }
        let file = archive.by_index(entry.index)?;
        // read at most what is left of the ceiling: a zip can claim a small size and unpack to a large one
        let mut limited = file.take(remaining + 1);
        let mut out = fs::File::create(&target)?;
        let written = io::copy(&mut limited, &mut out)?;
        if written > remaining {
            return Err(InstallError::TooLarge);
        }
        remaining -= written;
    }
    Ok(())
}

/// Installs every addon in the archive for `package` (its lock key), replacing what `package` installed before. Returns
/// the folders. The archive is the release's own zip: addon folders at its top level, no wrapper folder.
/// `state` is updated in memory; saving it is the caller's job.
pub fn install(
    zip: &[u8],
    addons_dir: &Path,
    package: &str,
    release: ReleaseInfo,
    state: &mut State,
) -> Result<Vec<String>, InstallError> {
    let mut archive = open(zip)?;
    let entries = read_entries(&mut archive)?;
    let addons = find_addons(&entries)?;
    if !addons_dir.is_dir() {
        return Err(InstallError::Io(format!(
            "{} is not a folder",
            addons_dir.display()
        )));
    }

    let own = package.to_ascii_lowercase();
    for addon in &addons {
        let present = fs::symlink_metadata(addons_dir.join(&addon.name)).is_ok();
        if present && state.owner_of(&addon.name) != Some(own.as_str()) {
            return Err(InstallError::NotWams {
                folder: addon.name.clone(),
            });
        }
    }

    let staging = addons_dir.join(format!(".wam-staging-{}", std::process::id()));
    let _ = fs::remove_dir_all(&staging);
    fs::create_dir_all(&staging)?;
    let result = stage_and_swap(&mut archive, &entries, &addons, addons_dir, &staging);
    let _ = fs::remove_dir_all(&staging);
    result?;

    let folders: Vec<String> = addons.iter().map(|a| a.name.clone()).collect();
    let now_installed: BTreeSet<&str> = folders.iter().map(String::as_str).collect();
    // what is recorded as wam's: the new folders, and any old one that could not be removed (still there, still wam's,
    // so that neither a later removal nor a later install mistakes it for someone else's)
    let mut owned = folders.clone();
    if let Some(previous) = state.get(package) {
        for stale in previous
            .folders
            .iter()
            .filter(|f| !now_installed.contains(f.as_str()))
        {
            if !is_folder_name(stale) {
                continue;
            }
            match fs::remove_dir_all(addons_dir.join(stale)) {
                Ok(()) => {}
                Err(e) if e.kind() == io::ErrorKind::NotFound => {}
                Err(_) => owned.push(stale.clone()),
            }
        }
    }
    state.record(
        package,
        Installed {
            version: release.version,
            sha256: release.sha256,
            publisher: release.publisher,
            signer: release.signer,
            signed_at: release.signed_at,
            folders: owned,
        },
    );
    Ok(folders)
}

fn stage_and_swap(
    archive: &mut ZipArchive<Cursor<&[u8]>>,
    entries: &[Entry],
    addons: &[Addon],
    addons_dir: &Path,
    staging: &Path,
) -> Result<(), InstallError> {
    let new_dir = staging.join("new");
    let old_dir = staging.join("old");
    fs::create_dir_all(&new_dir)?;
    fs::create_dir_all(&old_dir)?;
    for addon in addons {
        extract(archive, entries, addon, &new_dir)?;
    }

    let mut swapped: Vec<(&str, bool)> = Vec::new(); // (folder, an old one was moved aside)
    for addon in addons {
        let live = addons_dir.join(&addon.name);
        let had_old = fs::symlink_metadata(&live).is_ok();
        let step = (|| -> io::Result<()> {
            if had_old {
                fs::rename(&live, old_dir.join(&addon.name))?;
            }
            fs::rename(new_dir.join(&addon.name), &live)
        })();
        match step {
            Ok(()) => swapped.push((&addon.name, had_old)),
            Err(error) => {
                // put back what was moved aside, including this folder's own old copy
                if had_old && !live.exists() {
                    let _ = fs::rename(old_dir.join(&addon.name), &live);
                }
                for (folder, had_old) in swapped.iter().rev() {
                    let _ = fs::remove_dir_all(addons_dir.join(folder));
                    if *had_old {
                        let _ = fs::rename(old_dir.join(folder), addons_dir.join(folder));
                    }
                }
                return Err(error.into());
            }
        }
    }
    Ok(())
}

/// Removes the folders `repo` installed, and nothing else. Returns them.
pub fn remove(
    addons_dir: &Path,
    repo: &str,
    state: &mut State,
) -> Result<Vec<String>, InstallError> {
    let installed = state
        .get(repo)
        .ok_or_else(|| InstallError::NotInstalled(repo.to_string()))?
        .clone();
    for folder in &installed.folders {
        if !is_folder_name(folder) {
            return Err(InstallError::UnsafePath(folder.clone()));
        }
    }
    for folder in &installed.folders {
        match fs::remove_dir_all(addons_dir.join(folder)) {
            Ok(()) => {}
            Err(e) if e.kind() == io::ErrorKind::NotFound => {}
            Err(e) => return Err(e.into()),
        }
    }
    state.forget(repo);
    Ok(installed.folders)
}
