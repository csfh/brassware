//! The `wam` command line, in the style of mise: short verbs, a declarative `wam.toml`, a `wam.lock`, `--json` for lists.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

use clap::{Parser, Subcommand};
use serde_json::json;
use wam::api::{HttpGithub, HttpPublisher};
use wam::config::{self, ConfigFile, Settings, Spec};
use wam::detect::{self, Places};
use wam::github::PackageId;
use wam::manager::{Manager, Sources};
use wam::publisher::{
    Approver, PublisherError, PublisherKeys, Question, establish, validate_domain,
};
use wam::release::{ReleaseFile, peek_publisher, sha256_matches, verify_release};
use wam::signer::{Gpg, GpgBinary, HostedKey, Release, check_hosted_key, sign};
use wam::state::State;
use wam::verify::TrustedKeys;
use wam::workflow::{self, InstallOutcome, Status, UpOutcome};

#[derive(Parser)]
#[command(
    name = "wam",
    version,
    about = "WoW addon manager: installs only what a publisher you trust has signed"
)]
struct Cli {
    /// The game's Interface/AddOns folder (else $WAM_ADDONS_DIR, wam.toml, or the Forever install wam finds)
    #[arg(long, global = true, value_name = "PATH")]
    addons_dir: Option<PathBuf>,
    /// Machine-readable output, for the commands that list things
    #[arg(long, global = true)]
    json: bool,
    /// Trust a publisher's key without being asked: DOMAIN=FINGERPRINT (for runs with nobody to ask)
    #[arg(long, global = true, value_name = "DOMAIN=FINGERPRINT")]
    trust_publisher: Vec<String>,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Install a package's newest verified release (owner/repo:name, or owner/repo:name@version) and add it to wam.toml
    Use { target: String },
    /// Install what wam.toml declares (or just the repositories named), verifying each release
    #[command(visible_alias = "i")]
    Install { repos: Vec<String> },
    /// List what is declared in wam.toml and what is installed
    #[command(visible_alias = "list")]
    Ls,
    /// Show which installed packages have a newer verified release
    Outdated,
    /// Move installed packages to their newest verified release (pinned ones stay)
    #[command(visible_alias = "upgrade")]
    Up { repos: Vec<String> },
    /// Remove a package: the folders wam installed from it, and its line in wam.toml
    #[command(visible_aliases = ["remove", "uninstall"])]
    Rm { repo: String },
    /// Print the folders a package installed
    Where { repo: String },
    /// Check a release (its publisher's signature and bound fields) without installing anything
    Verify { target: String },
    /// List the Forever installs wam can find on this machine
    Detect,
    /// Check wam's setup: publishers, token, AddOns folder, what is installed
    Doctor,
    /// Publish: make a secwrap.toml for an archive and sign it, export your public key, check a release
    Release {
        #[command(subcommand)]
        action: ReleaseAction,
    },
    /// The publishers you trust: list them, trust one (or a changed key), forget one
    Publisher {
        #[command(subcommand)]
        action: PublisherAction,
    },
    /// Show or change wam's settings
    Config {
        #[command(subcommand)]
        action: Option<ConfigAction>,
    },
}

#[derive(Subcommand)]
enum ReleaseAction {
    /// Write secwrap.toml and secwrap.toml.asc for an archive, signing with your gpg key
    Sign {
        /// The release archive (a zip); its file name is the name of the Release asset
        archive: PathBuf,
        /// The GitHub repository, owner/repo
        #[arg(long)]
        repo: String,
        /// The package name (the folder of the repository it lives in)
        #[arg(long)]
        name: String,
        #[arg(long)]
        version: String,
        /// The domain that serves your public key at /.well-known/secwrap/key.asc
        #[arg(long)]
        publisher: String,
        /// Your gpg key (fingerprint)
        #[arg(long)]
        key: String,
        /// Where the archive will be on your site: https://PUBLISHER/PATH, e.g. downloads/addons/toaster/0.4.0/toaster-0.4.0.zip
        #[arg(long)]
        path: String,
        /// When this release stops counting (RFC 3339), optional
        #[arg(long)]
        expires: Option<String>,
        /// Where to write the two files
        #[arg(long, default_value = ".")]
        out: PathBuf,
        /// Do not look at the key the publisher domain serves
        #[arg(long)]
        skip_hosted_check: bool,
    },
    /// Check that a version may be released after the last one: the same package, and strictly later
    Next {
        /// The secwrap.toml of the release before this one
        previous: PathBuf,
        /// The GitHub repository, owner/repo
        #[arg(long)]
        repo: String,
        /// The package name
        #[arg(long)]
        name: String,
        /// The version about to be released
        #[arg(long)]
        version: String,
    },
    /// Print your public key, to host at https://<publisher>/.well-known/secwrap/key.asc
    ExportKey {
        #[arg(long)]
        key: String,
    },
    /// Check a secwrap.toml and its .asc (and an archive), as an installer would
    Verify {
        release_toml: PathBuf,
        /// Also check that this archive is the one that was signed for
        #[arg(long)]
        archive: Option<PathBuf>,
        /// The publisher's public key file (otherwise it is fetched from the publisher's domain)
        #[arg(long)]
        key_file: Option<PathBuf>,
    },
}

#[derive(Subcommand)]
enum PublisherAction {
    /// List the publishers pinned in wam.toml and the ones installed packages came from
    Ls,
    /// Fetch a publisher's key and trust it (also how a changed key is accepted, after you have checked it)
    Trust { domain: String },
    /// Stop trusting a publisher (packages already installed stay)
    Forget { domain: String },
}

#[derive(Subcommand)]
enum ConfigAction {
    /// Show the settings and where they come from (the default)
    Ls,
    /// Print one setting (addons_dir)
    Get { key: String },
    /// Change one setting: `wam config set addons_dir PATH`
    Set { key: String, value: String },
    /// Print the path of wam.toml
    Path,
}

type Failure = Box<dyn std::error::Error>;

struct Context {
    file: ConfigFile,
    lock: PathBuf,
    settings: Settings,
    flag: Option<PathBuf>,
}

impl Context {
    fn load(flag: Option<PathBuf>) -> Result<Self, Failure> {
        let dir = config::config_dir()?;
        let file = ConfigFile::in_dir(&dir);
        let settings = file.load()?;
        Ok(Context {
            file,
            lock: dir.join("wam.lock"),
            settings,
            flag,
        })
    }

    fn addons_dir(&self) -> Result<(PathBuf, config::Source), config::ConfigError> {
        let environment = std::env::var_os("WAM_ADDONS_DIR")
            .filter(|v| !v.is_empty())
            .map(PathBuf::from);
        config::resolve_addons_dir(self.flag.as_deref(), environment, &self.settings, || {
            detect::forever_installs(&Places::from_environment())
        })
    }

    fn state(&self) -> Result<State, Failure> {
        Ok(State::load(&self.lock)?)
    }
}

/// `owner/repo:name` or `owner/repo:name@version`.
fn split_target(target: &str) -> Result<(PackageId, Option<String>), Failure> {
    let (package, version) = match target.rsplit_once('@') {
        Some((package, version)) if !version.is_empty() => (package, Some(version.to_string())),
        Some(_) => return Err(format!("{target}: nothing after the @").into()),
        None => (target, None),
    };
    Ok((PackageId::parse(package)?, version))
}

fn packages(names: &[String]) -> Result<Vec<PackageId>, Failure> {
    names
        .iter()
        .map(|n| PackageId::parse(n).map_err(Into::into))
        .collect()
}

/// `--trust-publisher DOMAIN=FINGERPRINT`, as a map.
fn trust_flags(flags: &[String]) -> Result<BTreeMap<String, String>, Failure> {
    flags
        .iter()
        .map(|flag| match flag.split_once('=') {
            Some((domain, fingerprint)) if !domain.is_empty() && !fingerprint.is_empty() => Ok((
                domain.to_ascii_lowercase(),
                fingerprint.replace(' ', "").to_ascii_uppercase(),
            )),
            _ => Err(format!("--trust-publisher {flag}: expected DOMAIN=FINGERPRINT").into()),
        })
        .collect()
}

/// Asks on the terminal, SSH style. With nobody to ask (no terminal) it refuses, and says how to answer in advance.
struct TerminalApprover;

impl Approver for TerminalApprover {
    fn approve(&self, q: &Question) -> Result<bool, PublisherError> {
        use std::io::{BufRead, IsTerminal, Write};
        if !std::io::stdin().is_terminal() {
            return Err(PublisherError::NotInteractive(q.publisher.clone()));
        }
        let grouped: Vec<String> = q
            .fingerprint
            .as_bytes()
            .chunks(4)
            .map(|c| String::from_utf8_lossy(c).into_owned())
            .collect();
        let user = q
            .user_id
            .as_ref()
            .map_or(String::new(), |id| format!(" ({id})"));
        if q.package.is_empty() {
            eprintln!(
                "\n{} serves a signing key{user} with the fingerprint\n\n    {}\n",
                q.publisher,
                grouped.join(" ")
            );
        } else {
            eprintln!(
                "\n{} (from {}) is published by {}.\nThat publisher's key{user} has the fingerprint\n\n    {}\n",
                q.package,
                q.repo,
                q.publisher,
                grouped.join(" ")
            );
        }
        eprint!("Trust {} to sign releases? [y/N] ", q.publisher);
        let _ = std::io::stderr().flush();
        let mut answer = String::new();
        std::io::stdin()
            .lock()
            .read_line(&mut answer)
            .map_err(|_| PublisherError::NotInteractive(q.publisher.clone()))?;
        Ok(matches!(
            answer.trim().to_ascii_lowercase().as_str(),
            "y" | "yes"
        ))
    }
}

fn now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

fn print_json(value: serde_json::Value) {
    println!(
        "{}",
        serde_json::to_string_pretty(&value).expect("json prints")
    );
}

/// What a command needs to talk to the world: GitHub, publishers, the person at the terminal.
struct World {
    github: HttpGithub,
    publishers: HttpPublisher,
    approver: TerminalApprover,
    flags: BTreeMap<String, String>,
}

impl World {
    fn new(flags: &[String]) -> Result<Self, Failure> {
        Ok(World {
            github: HttpGithub::new(HttpGithub::token_from_environment())?,
            publishers: HttpPublisher::new()?,
            approver: TerminalApprover,
            flags: trust_flags(flags)?,
        })
    }

    fn manager<'a>(
        &'a self,
        addons_dir: &'a Path,
        context: &'a Context,
    ) -> Manager<'a, HttpGithub> {
        Manager::new(
            Sources {
                github: &self.github,
                keys: &self.publishers,
                archives: &self.publishers,
            },
            &self.approver,
            addons_dir,
            &context.settings.publishers,
            &self.flags,
            now(),
        )
    }
}

/// Writes down the publishers the user trusted during this run (so they are not asked again).
fn remember_publishers(
    context: &Context,
    manager: &Manager<'_, HttpGithub>,
) -> Result<(), Failure> {
    for (domain, fingerprint) in manager.newly_trusted() {
        context.file.set_publisher(&domain, &fingerprint)?;
        eprintln!("wam: trusting {domain} (key {fingerprint}); recorded in wam.toml");
    }
    Ok(())
}

fn run_release(action: ReleaseAction) -> Result<(), Failure> {
    match action {
        ReleaseAction::Sign {
            archive,
            repo,
            name,
            version,
            publisher,
            key,
            path,
            expires,
            out,
            skip_hosted_check,
        } => {
            let bytes =
                std::fs::read(&archive).map_err(|e| format!("{}: {e}", archive.display()))?;
            let release = Release {
                archive: &bytes,
                archive_path: &path,
                repo: &repo,
                name: &name,
                version: &version,
                publisher: &publisher,
                expires: expires.as_deref(),
            };
            let signed = sign(&release, &GpgBinary::default(), &key, now())?;
            std::fs::create_dir_all(&out)?;
            std::fs::write(out.join("secwrap.toml"), &signed.release_toml)?;
            std::fs::write(out.join("secwrap.toml.asc"), &signed.signature)?;
            println!(
                "wrote {} and {} (signed by {})",
                out.join("secwrap.toml").display(),
                out.join("secwrap.toml.asc").display(),
                signed.fingerprint
            );
            if !skip_hosted_check {
                match HttpPublisher::new()
                    .map(|keys| check_hosted_key(&keys, &publisher, &signed.fingerprint))
                {
                    Ok(HostedKey::Matches) => {
                        println!("{publisher} serves this key: installers will find it")
                    }
                    Ok(HostedKey::Differs { hosted }) => eprintln!(
                        "WARNING: {publisher} serves a different key ({hosted}); installers will refuse this release until the key file there is {} (wam release export-key)",
                        signed.fingerprint
                    ),
                    Ok(HostedKey::Unreachable(why)) => eprintln!(
                        "note: could not check the key at {publisher} ({why}); host `wam release export-key --key {}` at https://{publisher}{}",
                        signed.fingerprint,
                        wam::publisher::KEY_PATH
                    ),
                    Err(error) => eprintln!("note: could not check the hosted key: {error}"),
                }
            }
            println!(
                "next: publish {} at https://{publisher}/{path} (deploy your site), then commit secwrap.toml and secwrap.toml.asc together as {}",
                archive.display(),
                if release.name.is_empty() {
                    "secwrap.toml"
                } else {
                    "<name>/secwrap.toml and <name>/secwrap.toml.asc"
                }
            );
            Ok(())
        }
        ReleaseAction::Next {
            previous,
            repo,
            name,
            version,
        } => {
            let bytes =
                std::fs::read(&previous).map_err(|e| format!("{}: {e}", previous.display()))?;
            let released =
                ReleaseFile::parse(&bytes).map_err(|e| format!("{}: {e}", previous.display()))?;
            released.allows_next(&repo, &name, &version)?;
            println!("{name} {version} follows the released {}", released.version);
            Ok(())
        }
        ReleaseAction::ExportKey { key } => {
            let text = GpgBinary::default().export_public(&key)?;
            TrustedKeys::parse_single(&text)
                .map_err(|e| format!("that key cannot be published: {e}"))?;
            print!("{text}");
            eprintln!(
                "host this at https://<your publisher domain>{}",
                wam::publisher::KEY_PATH
            );
            Ok(())
        }
        ReleaseAction::Verify {
            release_toml,
            archive,
            key_file,
        } => {
            let bytes = std::fs::read(&release_toml)
                .map_err(|e| format!("{}: {e}", release_toml.display()))?;
            let signature_path = format!("{}.asc", release_toml.display());
            let signature = std::fs::read_to_string(&signature_path)
                .map_err(|e| format!("{signature_path}: {e}"))?;
            let key_text = match key_file {
                Some(path) => std::fs::read_to_string(&path)
                    .map_err(|e| format!("{}: {e}", path.display()))?,
                None => {
                    let domain = validate_domain(&peek_publisher(&bytes)?)?;
                    HttpPublisher::new()?.key(&domain)?
                }
            };
            let keys = TrustedKeys::parse_single(&key_text)?;
            // the signature first; only a file that passes is read for what it says
            keys.verify_detached(&bytes, &signature)?;
            let parsed = ReleaseFile::parse(&bytes)?;
            let verified =
                verify_release(&bytes, &signature, &keys, &parsed.repo, &parsed.name, now())?;
            println!(
                "secwrap.toml: {} {} for {} is signed by {} (publisher {})",
                verified.release.name,
                verified.release.version,
                verified.release.repo,
                verified.signer,
                verified.release.publisher
            );
            if let Some(path) = archive {
                let archive_bytes =
                    std::fs::read(&path).map_err(|e| format!("{}: {e}", path.display()))?;
                if !sha256_matches(&archive_bytes, &verified.release.archive.sha256) {
                    return Err(format!(
                        "{} is not the archive that was signed for",
                        path.display()
                    )
                    .into());
                }
                println!("archive: {} matches the signed SHA-256", path.display());
            }
            Ok(())
        }
    }
}

fn run_publisher(
    action: PublisherAction,
    context: &Context,
    trust: &[String],
) -> Result<(), Failure> {
    match action {
        PublisherAction::Ls => {
            let state = context.state()?;
            let mut domains: Vec<String> = context.settings.publishers.keys().cloned().collect();
            domains.extend(state.repos().map(|(_, i)| i.publisher.clone()));
            domains.sort();
            domains.dedup();
            let rows: Vec<(String, Option<String>)> = domains
                .into_iter()
                .map(|d| {
                    let pin = context.settings.publishers.get(&d).cloned();
                    (d, pin)
                })
                .collect();
            for (domain, pin) in &rows {
                println!("{domain}  {}", pin.as_deref().unwrap_or("(not pinned)"));
            }
            Ok(())
        }
        PublisherAction::Trust { domain } => {
            let domain = validate_domain(&domain)?;
            if let Some(pinned) = context.settings.publishers.get(&domain) {
                eprintln!("wam: {domain} is pinned to {pinned}; fetching the key it serves now");
            }
            let flags = trust_flags(trust)?;
            let established = establish(
                &domain,
                "",
                "",
                &HttpPublisher::new()?,
                None,
                flags.get(&domain).map(String::as_str),
                &TerminalApprover,
            )?;
            context
                .file
                .set_publisher(&domain, &established.fingerprint)?;
            println!("trusting {domain} (key {})", established.fingerprint);
            Ok(())
        }
        PublisherAction::Forget { domain } => {
            let domain = validate_domain(&domain)?;
            context.file.remove_publisher(&domain)?;
            println!("no longer trusting {domain}");
            Ok(())
        }
    }
}

fn run(cli: Cli) -> Result<(), Failure> {
    let json_output = cli.json;
    let context = Context::load(cli.addons_dir)?;
    let trust = cli.trust_publisher;

    match cli.command {
        Command::Release { action } => run_release(action),
        Command::Publisher { action } => run_publisher(action, &context, &trust),
        Command::Detect => {
            let found = detect::forever_installs(&Places::from_environment());
            if json_output {
                print_json(json!(
                    found
                        .iter()
                        .map(|p| p.display().to_string())
                        .collect::<Vec<_>>()
                ));
            } else {
                for path in &found {
                    println!("{}", path.display());
                }
            }
            if found.is_empty() {
                return Err(
                    "no Forever install found (set one with `wam config set addons_dir PATH`)"
                        .into(),
                );
            }
            Ok(())
        }
        Command::Config { action } => match action.unwrap_or(ConfigAction::Ls) {
            ConfigAction::Path => {
                println!("{}", context.file.path.display());
                Ok(())
            }
            ConfigAction::Get { key } => match key.as_str() {
                "addons_dir" => {
                    if let Some(dir) = &context.settings.addons_dir {
                        println!("{}", dir.display());
                    }
                    Ok(())
                }
                _ => Err(config::ConfigError::UnknownKey(key).into()),
            },
            ConfigAction::Set { key, value } => match key.as_str() {
                "addons_dir" => {
                    let dir = Path::new(&value)
                        .canonicalize()
                        .map_err(|e| format!("{value}: {e}"))?;
                    if !dir.is_dir() {
                        return Err(config::ConfigError::NotAFolder(dir).into());
                    }
                    context.file.set_addons_dir(&dir)?;
                    println!("addons_dir = {}", dir.display());
                    Ok(())
                }
                _ => Err(config::ConfigError::UnknownKey(key).into()),
            },
            ConfigAction::Ls => {
                println!("wam.toml: {}", context.file.path.display());
                match context.addons_dir() {
                    Ok((dir, source)) => println!("addons_dir: {} ({source})", dir.display()),
                    Err(error) => println!("addons_dir: not found ({error})"),
                }
                println!("declared: {}", context.settings.addons.len());
                println!("publishers: {}", context.settings.publishers.len());
                Ok(())
            }
        },
        Command::Doctor => {
            let dir = context.addons_dir();
            let shown = dir
                .as_ref()
                .map(|(p, s)| (p.as_path(), s.to_string()))
                .map_err(|e| e.to_string());
            let state = context.state()?;
            let checks = workflow::doctor(
                &shown,
                HttpGithub::token_from_environment().is_some(),
                &context.settings,
                &state,
            );
            if json_output {
                print_json(json!(checks
                    .iter()
                    .map(|c| json!({"check": c.name, "status": format!("{:?}", c.status).to_lowercase(), "detail": c.detail}))
                    .collect::<Vec<_>>()));
            } else {
                for c in &checks {
                    let mark = match c.status {
                        Status::Ok => "ok  ",
                        Status::Warn => "warn",
                        Status::Fail => "FAIL",
                    };
                    println!("{mark}  {}: {}", c.name, c.detail);
                }
            }
            if checks.iter().any(|c| c.status == Status::Fail) {
                Err("wam doctor found a problem".into())
            } else {
                Ok(())
            }
        }
        Command::Ls => {
            let rows = workflow::listing(&context.settings, &context.state()?);
            if json_output {
                print_json(json!(rows
                    .iter()
                    .map(|r| json!({
                        "package": r.repo,
                        "declared": r.declared.as_ref().map(ToString::to_string),
                        "version": r.installed.as_ref().map(|i| i.version.clone()),
                        "sha256": r.installed.as_ref().map(|i| i.sha256.clone()),
                        "publisher": r.installed.as_ref().map(|i| i.publisher.clone()),
                        "signer": r.installed.as_ref().map(|i| i.signer.clone()),
                        "folders": r.installed.as_ref().map(|i| i.folders.clone()).unwrap_or_default(),
                    }))
                    .collect::<Vec<_>>()));
            } else {
                for r in &rows {
                    let declared = r
                        .declared
                        .as_ref()
                        .map_or("(not in wam.toml)".to_string(), ToString::to_string);
                    match &r.installed {
                        Some(i) => println!(
                            "{}  {}  {}  [{}]  wants {declared}",
                            r.repo,
                            i.version,
                            i.publisher,
                            i.folders.join(", ")
                        ),
                        None => println!("{}  not installed  wants {declared}", r.repo),
                    }
                }
            }
            Ok(())
        }
        Command::Where { repo } => {
            let package = PackageId::parse(&repo)?;
            let (dir, _) = context.addons_dir()?;
            let state = context.state()?;
            let installed = state
                .get(&package.key())
                .ok_or_else(|| format!("{package} is not installed by wam"))?;
            let paths: Vec<String> = installed
                .folders
                .iter()
                .map(|f| dir.join(f).display().to_string())
                .collect();
            if json_output {
                print_json(json!(paths));
            } else {
                for path in &paths {
                    println!("{path}");
                }
            }
            Ok(())
        }
        Command::Rm { repo } => {
            let package = PackageId::parse(&repo)?;
            let mut state = context.state()?;
            if state.get(&package.key()).is_some() {
                let (dir, _) = context.addons_dir()?;
                let removed = wam::install::remove(&dir, &package.key(), &mut state)?;
                state.save(&context.lock)?;
                println!("removed {}", removed.join(", "));
            } else if !context.settings.addons.contains_key(&package.key()) {
                return Err(format!("{package} is neither installed nor in wam.toml").into());
            }
            context.file.remove_addon(&package.key())?;
            Ok(())
        }
        Command::Verify { target } => {
            let (package, version) = split_target(&target)?;
            let world = World::new(&trust)?;
            let manager = world.manager(Path::new("."), &context);
            let state = context.state()?;
            let locked = state.get(&package.key()).cloned();
            let resolved = manager.resolve(&package, version.as_deref(), locked.as_ref(), true);
            remember_publishers(&context, &manager)?;
            let resolved = resolved?;
            println!(
                "verified: {package} {} signed by {} for {}",
                resolved.release.version, resolved.signer, resolved.publisher
            );
            Ok(())
        }
        Command::Outdated => {
            let world = World::new(&trust)?;
            let manager = world.manager(Path::new("."), &context);
            let state = context.state()?;
            let report = manager.outdated(&state);
            remember_publishers(&context, &manager)?;
            if json_output {
                print_json(json!(
                    report
                        .iter()
                        .map(|(repo, answer)| match answer {
                            Ok(newer) => json!({"package": repo, "newer": newer}),
                            Err(error) => json!({"package": repo, "error": error.to_string()}),
                        })
                        .collect::<Vec<_>>()
                ));
            } else {
                for (repo, answer) in &report {
                    match answer {
                        Ok(Some(version)) => println!("{repo}: {version} is available"),
                        Ok(None) => println!("{repo}: up to date"),
                        Err(error) => println!("{repo}: {error}"),
                    }
                }
            }
            Ok(())
        }
        Command::Use { target } => {
            let (package, version) = split_target(&target)?;
            let (dir, _) = context.addons_dir()?;
            let world = World::new(&trust)?;
            let manager = world.manager(&dir, &context);
            let mut state = context.state()?;
            let added = manager.add(&package, version.as_deref(), &mut state);
            remember_publishers(&context, &manager)?;
            let (resolved, folders) = added?;
            state.save(&context.lock)?;
            let spec = version.map_or(Spec::Latest, Spec::Version);
            context.file.set_addon(&package.key(), &spec)?;
            println!(
                "installed {package} {} (verified, signed by {} for {}): {}",
                resolved.release.version,
                resolved.signer,
                resolved.publisher,
                folders.join(", ")
            );
            Ok(())
        }
        Command::Install { repos: names } => {
            let only = packages(&names)?;
            if context.settings.addons.is_empty() {
                return Err(
                    "nothing is declared in wam.toml: `wam use owner/repo:name` adds one".into(),
                );
            }
            let (dir, _) = context.addons_dir()?;
            let world = World::new(&trust)?;
            let manager = world.manager(&dir, &context);
            let mut state = context.state()?;
            let results = manager.install_declared(&context.settings, &mut state, &only);
            remember_publishers(&context, &manager)?;
            state.save(&context.lock)?;
            let mut failed = false;
            for (repo, outcome) in results {
                match outcome {
                    Ok(InstallOutcome::Installed { version, folders }) => {
                        println!("{repo}: installed {version} ({})", folders.join(", "))
                    }
                    Ok(InstallOutcome::Unchanged { version }) => {
                        println!("{repo}: {version} verified, already installed")
                    }
                    Err(error) => {
                        failed = true;
                        eprintln!("{repo}: {error}");
                    }
                }
            }
            if failed {
                Err("some packages were not installed".into())
            } else {
                Ok(())
            }
        }
        Command::Up { repos: names } => {
            let only = packages(&names)?;
            let (dir, _) = context.addons_dir()?;
            let world = World::new(&trust)?;
            let manager = world.manager(&dir, &context);
            let mut state = context.state()?;
            let results = manager.upgrade(&context.settings, &mut state, &only);
            remember_publishers(&context, &manager)?;
            state.save(&context.lock)?;
            let mut failed = false;
            for (repo, outcome) in results {
                match outcome {
                    Ok(UpOutcome::Pinned { version }) => {
                        println!("{repo}: pinned to {version} in wam.toml")
                    }
                    Ok(UpOutcome::UpToDate { version }) => {
                        println!("{repo}: up to date ({version})")
                    }
                    Ok(UpOutcome::Updated { from, to, folders }) => {
                        println!("{repo}: {from} -> {to} ({})", folders.join(", "))
                    }
                    Err(error) => {
                        failed = true;
                        eprintln!("{repo}: {error}");
                    }
                }
            }
            if failed {
                Err("some packages were not upgraded".into())
            } else {
                Ok(())
            }
        }
    }
}

fn main() -> ExitCode {
    match run(Cli::parse()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("wam: {error}");
            ExitCode::FAILURE
        }
    }
}
