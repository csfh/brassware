//! Finding the Forever client's AddOns folder without being told.
//!
//! The client lives in a `_forever_` folder inside the World of Warcraft folder that Battle.net installs. On Linux that is
//! inside a Wine prefix (a folder with a `drive_c`), wherever Battle.net, Lutris, Bottles or CrossOver put it; on Windows
//! it is under Program Files; on macOS under Applications. A candidate counts only if the client is there (`Wow.exe`, or
//! an `.app` bundle on macOS) and `_forever_/Interface/AddOns` exists, so an empty or half-removed install is not offered.
//! Only reads: nothing is created, and other flavours (`_retail_`, `_classic_`) are not looked at.
//!
//! Checked on Linux, against a Battle.net Wine prefix. The Windows and macOS locations are where Battle.net installs by
//! default; the macOS client's own layout (the `.app` marker) is a guess nobody has confirmed.

use std::fs;
use std::path::{Path, PathBuf};

/// Where to look. [`Places::from_environment`] fills it in for the machine wam runs on; tests fill it in by hand.
#[derive(Default)]
pub struct Places {
    pub home: PathBuf,
    /// `$WINEPREFIX`, when set.
    pub wine_prefix: Option<PathBuf>,
    /// Windows: the Program Files folders. A World of Warcraft folder is looked for directly inside each.
    pub program_files: Vec<PathBuf>,
    /// macOS: the Applications folders.
    pub applications: Vec<PathBuf>,
}

impl Places {
    pub fn from_environment() -> Self {
        let var = |name: &str| {
            std::env::var_os(name)
                .filter(|v| !v.is_empty())
                .map(PathBuf::from)
        };
        let home = var("HOME")
            .or_else(|| var("USERPROFILE"))
            .unwrap_or_default();
        let mut places = Places {
            home: home.clone(),
            wine_prefix: var("WINEPREFIX"),
            ..Places::default()
        };
        if cfg!(windows) {
            places.program_files = ["ProgramFiles(x86)", "ProgramFiles"]
                .iter()
                .filter_map(|name| var(name))
                .collect();
        }
        if cfg!(target_os = "macos") {
            places.applications = vec![PathBuf::from("/Applications"), home.join("Applications")];
        }
        places
    }
}

/// Folders under a home directory that hold Wine prefixes, or folders of them.
const PREFIX_PARENTS: &[&str] = &[
    "Games",
    "Games/Heroic/Prefixes",
    ".local/share/lutris",
    ".local/share/bottles/bottles",
    ".local/share/wineprefixes",
    "Library/Application Support/CrossOver/Bottles",
    ".local/share/Steam/steamapps/compatdata",
];

/// Where World of Warcraft sits inside `drive_c`.
const WOW_IN_DRIVE_C: &[&str] = &[
    "Program Files (x86)/World of Warcraft",
    "Program Files/World of Warcraft",
    "Games/World of Warcraft",
    "World of Warcraft",
];

fn is_prefix(dir: &Path) -> bool {
    dir.join("drive_c").is_dir()
}

/// Wine prefixes under `parent`: the folder itself, its children, and their children (Heroic keeps its prefixes two
/// levels down; Steam's compatdata keeps them in `pfx`).
fn prefixes_under(parent: &Path, depth: usize, found: &mut Vec<PathBuf>) {
    if is_prefix(parent) {
        found.push(parent.to_path_buf());
        return;
    }
    let pfx = parent.join("pfx");
    if is_prefix(&pfx) {
        found.push(pfx);
        return;
    }
    if depth == 0 {
        return;
    }
    let Ok(entries) = fs::read_dir(parent) else {
        return;
    };
    let mut children: Vec<PathBuf> = entries
        .filter_map(Result::ok)
        .map(|e| e.path())
        .filter(|p| p.is_dir())
        .collect();
    children.sort();
    for child in children {
        prefixes_under(&child, depth - 1, found);
    }
}

/// The client itself is there: `Wow.exe` (Windows, and Wine), or an application bundle (macOS).
fn has_client(client: &Path) -> bool {
    if client.join("Wow.exe").is_file() {
        return true;
    }
    let Ok(entries) = fs::read_dir(client) else {
        return false;
    };
    entries
        .filter_map(Result::ok)
        .any(|e| e.path().is_dir() && e.path().extension().is_some_and(|x| x == "app"))
}

/// The AddOns folder of a Forever client inside this World of Warcraft folder, if it is a working one.
pub fn forever_addons_in(wow_folder: &Path) -> Option<PathBuf> {
    let client = wow_folder.join("_forever_");
    let addons = client.join("Interface").join("AddOns");
    (addons.is_dir() && has_client(&client)).then_some(addons)
}

/// Every Forever AddOns folder found, each once, in a stable order.
pub fn forever_installs(places: &Places) -> Vec<PathBuf> {
    let mut prefixes: Vec<PathBuf> = Vec::new();
    if let Some(prefix) = &places.wine_prefix {
        prefixes_under(prefix, 0, &mut prefixes);
    }
    prefixes_under(&places.home.join(".wine"), 0, &mut prefixes);
    for parent in PREFIX_PARENTS {
        prefixes_under(&places.home.join(parent), 3, &mut prefixes);
    }

    let mut folders: Vec<PathBuf> = prefixes
        .iter()
        .flat_map(|p| {
            WOW_IN_DRIVE_C
                .iter()
                .map(move |rel| p.join("drive_c").join(rel))
        })
        .collect();
    folders.extend(
        places
            .program_files
            .iter()
            .map(|p| p.join("World of Warcraft")),
    );
    folders.extend(
        places
            .applications
            .iter()
            .map(|p| p.join("World of Warcraft")),
    );

    let mut found: Vec<PathBuf> = Vec::new();
    for folder in folders {
        let Some(addons) = forever_addons_in(&folder) else {
            continue;
        };
        // the same install reached by two routes (a symlinked prefix) is one install
        let real = addons.canonicalize().unwrap_or(addons);
        if !found.contains(&real) {
            found.push(real);
        }
    }
    found.sort();
    found
}
