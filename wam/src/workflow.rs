//! What the commands do, on top of [`Manager`]: install what `wam.toml` declares, move it forward, list it, check it.
//!
//! `wam.toml` says what is wanted; `wam.lock` says what was verified and installed. `install` makes the folder match the
//! lock (or, for something not yet installed, the file) and never moves a locked version; `up` is what moves it.

use std::path::Path;

use crate::config::{Settings, Spec};
use crate::github::{Github, PackageId};
use crate::manager::{Manager, ManagerError, Updated};
use crate::state::{Installed, State};

#[derive(Debug, PartialEq, Eq)]
pub enum InstallOutcome {
    Installed {
        version: String,
        folders: Vec<String>,
    },
    /// Verified again and already there.
    Unchanged { version: String },
}

#[derive(Debug, PartialEq, Eq)]
pub enum UpOutcome {
    Pinned {
        version: String,
    },
    UpToDate {
        version: String,
    },
    Updated {
        from: String,
        to: String,
        folders: Vec<String>,
    },
}

impl<G: Github> Manager<'_, G> {
    /// Installs every package `wam.toml` declares (or only `only`, when given): the version it pins, or for `latest` the
    /// version the lock holds (the newest verified one when nothing is locked yet). A locked version is verified again
    /// every time: if its release no longer verifies, or the same version is now published with another archive, nothing
    /// is installed.
    pub fn install_declared(
        &self,
        settings: &Settings,
        state: &mut State,
        only: &[PackageId],
    ) -> Vec<(String, Result<InstallOutcome, ManagerError>)> {
        let mut results = Vec::new();
        for (name, spec) in &settings.addons {
            if !only.is_empty() && !only.iter().any(|p| &p.key() == name) {
                continue;
            }
            let outcome = PackageId::parse(name)
                .map_err(ManagerError::from)
                .and_then(|package| {
                    let locked = state.get(name).cloned();
                    let wanted = spec
                        .version()
                        .map(str::to_string)
                        .or_else(|| locked.as_ref().map(|l| l.version.clone()));
                    let resolved =
                        self.resolve(&package, wanted.as_deref(), locked.as_ref(), true)?;
                    if let Some(locked) = &locked {
                        let present = locked
                            .folders
                            .iter()
                            .all(|f| self.addons_dir.join(f).is_dir());
                        if locked.version == resolved.release.version && present {
                            return Ok(InstallOutcome::Unchanged {
                                version: locked.version.clone(),
                            });
                        }
                    }
                    let folders = self.install_resolved(&resolved, state)?;
                    Ok(InstallOutcome::Installed {
                        version: resolved.release.version,
                        folders,
                    })
                });
            results.push((name.clone(), outcome));
        }
        results
    }

    /// Moves `latest` packages (declared, or installed some other way) to their newest verified release. A pinned one stays.
    pub fn upgrade(
        &self,
        settings: &Settings,
        state: &mut State,
        only: &[PackageId],
    ) -> Vec<(String, Result<UpOutcome, ManagerError>)> {
        let mut names: Vec<String> = settings.addons.keys().cloned().collect();
        names.extend(state.repos().map(|(name, _)| name.to_string()));
        names.sort();
        names.dedup();
        let mut results = Vec::new();
        for name in names {
            if !only.is_empty() && !only.iter().any(|p| p.key() == name) {
                continue;
            }
            let outcome = PackageId::parse(&name)
                .map_err(ManagerError::from)
                .and_then(|package| {
                    if let Some(Spec::Version(version)) = settings.addons.get(&name) {
                        return Ok(UpOutcome::Pinned {
                            version: version.clone(),
                        });
                    }
                    if state.get(&name).is_none() {
                        // declared and never installed: that is `install`'s job, but nothing stops `up` doing it
                        let resolved = self.resolve(&package, None, None, true)?;
                        let folders = self.install_resolved(&resolved, state)?;
                        return Ok(UpOutcome::Updated {
                            from: "not installed".into(),
                            to: resolved.release.version,
                            folders,
                        });
                    }
                    Ok(match self.update(&package, state)? {
                        Updated::UpToDate { version } => UpOutcome::UpToDate { version },
                        Updated::Updated { from, to, folders } => {
                            UpOutcome::Updated { from, to, folders }
                        }
                    })
                });
            results.push((name, outcome));
        }
        results
    }
}

/// One line of `wam ls`: what is declared and what is installed, either of which may be missing.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Row {
    pub repo: String,
    pub declared: Option<Spec>,
    pub installed: Option<Installed>,
}

pub fn listing(settings: &Settings, state: &State) -> Vec<Row> {
    let mut names: Vec<String> = settings.addons.keys().cloned().collect();
    names.extend(state.repos().map(|(name, _)| name.to_string()));
    names.sort();
    names.dedup();
    names
        .into_iter()
        .map(|repo| Row {
            declared: settings.addons.get(&repo).cloned(),
            installed: state.get(&repo).cloned(),
            repo,
        })
        .collect()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    Ok,
    Warn,
    Fail,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Check {
    pub name: &'static str,
    pub status: Status,
    pub detail: String,
}

fn check(name: &'static str, status: Status, detail: impl Into<String>) -> Check {
    Check {
        name,
        status,
        detail: detail.into(),
    }
}

/// `wam doctor`: what is wrong, from what is known without asking GitHub. `addons_dir`: where it is, or why not.
pub fn doctor(
    addons_dir: &Result<(&Path, String), String>,
    token_set: bool,
    settings: &Settings,
    state: &State,
) -> Vec<Check> {
    let mut checks = Vec::new();
    // who is trusted: the publishers pinned in wam.toml, and the ones installed packages came from
    let mut publishers: Vec<String> = settings.publishers.keys().cloned().collect();
    publishers.extend(
        state
            .repos()
            .map(|(_, installed)| installed.publisher.clone()),
    );
    publishers.sort();
    publishers.dedup();
    if publishers.is_empty() {
        checks.push(check(
            "publishers",
            Status::Ok,
            "none yet: wam asks you the first time it meets one",
        ));
    } else {
        for domain in &publishers {
            match settings.publishers.get(domain) {
                Some(fingerprint) => checks.push(check(
                    "publisher",
                    Status::Ok,
                    format!("{domain} (key {fingerprint})"),
                )),
                None => checks.push(check(
                    "publisher",
                    Status::Warn,
                    format!(
                        "{domain} has installed packages but no pin in wam.toml; `wam publisher trust {domain}` pins it"
                    ),
                )),
            }
        }
    }
    checks.push(if token_set {
        check(
            "GitHub token",
            Status::Ok,
            "set (GITHUB_TOKEN / GH_TOKEN): private repositories can be read",
        )
    } else {
        check(
            "GitHub token",
            Status::Warn,
            "not set: public repositories only, and a lower rate limit",
        )
    });
    let dir = match addons_dir {
        Ok((dir, how)) => {
            checks.push(check(
                "AddOns folder",
                Status::Ok,
                format!("{} ({how})", dir.display()),
            ));
            Some(*dir)
        }
        Err(why) => {
            checks.push(check("AddOns folder", Status::Fail, why.clone()));
            None
        }
    };
    for name in settings.addons.keys() {
        if PackageId::parse(name).is_err() {
            checks.push(check(
                "wam.toml",
                Status::Fail,
                format!("{name} is not an owner/repo or owner/repo:name"),
            ));
        }
    }
    for (repo, installed) in state.repos() {
        let Some(dir) = dir else { break };
        for folder in &installed.folders {
            if !dir.join(folder).is_dir() {
                checks.push(check(
                    "installed",
                    Status::Warn,
                    format!("{repo}: {folder} is missing; `wam install {repo}` puts it back"),
                ));
            }
        }
    }
    for name in settings.addons.keys() {
        if state.get(name).is_none() {
            checks.push(check(
                "installed",
                Status::Warn,
                format!("{name} is in wam.toml but not installed; run `wam install`"),
            ));
        }
    }
    if let Some(dir) = dir {
        let leftovers = std::fs::read_dir(dir)
            .map(|entries| {
                entries
                    .filter_map(Result::ok)
                    .filter(|e| e.file_name().to_string_lossy().starts_with(".wam-staging-"))
                    .count()
            })
            .unwrap_or(0);
        if leftovers > 0 {
            checks.push(check("leftovers", Status::Warn, format!("{leftovers} unfinished install folder(s) (.wam-staging-*) in the AddOns folder; safe to delete")));
        }
    }
    checks
}
