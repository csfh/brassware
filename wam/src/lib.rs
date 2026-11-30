//! wam: a WoW addon manager that installs only what your own signing key has signed.
pub mod api;
pub mod config;
pub mod detect;
pub mod github;
pub mod install;
pub mod manager;
pub mod publisher;
pub mod release;
pub mod signer;
pub mod state;
pub mod verify;
pub mod workflow;
