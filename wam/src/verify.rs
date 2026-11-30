//! Whether a detached OpenPGP signature over some bytes is valid under a key wam has decided to trust (a publisher's, see
//! `publisher`). What the bytes mean is for the caller, and only after this has passed.
//!
//! The policy, beyond the signature itself (the `pgp` crate checks that and nothing else):
//!
//! * the signer is a trusted key's primary key, or a subkey of it that is bound to it and marked for signing;
//! * neither the key nor the subkey is revoked (any revocation counts: the date of a revocation is not trusted);
//! * the signature was made inside the key's validity: not before it was created, not after it expired.
//!
//! The result names the *primary* key's fingerprint, so a subkey rotation does not change who the signer is.

use pgp::composed::{Deserializable, DetachedSignature, SignedPublicKey};
use pgp::packet::{Signature, SignatureType};
use pgp::types::KeyDetails;

#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub enum VerifyError {
    #[error("there is no signature")]
    Unsigned,
    #[error("the signature could not be read")]
    MalformedSignature,
    #[error("it is signed by a key that is not the publisher's")]
    UnknownSigner,
    #[error(
        "the signature does not match (the file was changed after signing, or the signature is not valid)"
    )]
    BadSignature,
    #[error("the signing key is revoked")]
    Revoked,
    #[error(
        "the signing key is not marked for signing, or its binding to the main key does not check out"
    )]
    NotASigningKey,
    #[error(
        "it was signed outside the signing key's validity (before the key existed, or after it expired)"
    )]
    OutsideValidity,
    #[error("the key could not be used: {0}")]
    BadTrustedKey(String),
    #[error("no trusted keys: nothing can be verified")]
    NoTrustedKeys,
}

/// A signature that passed: whose it is (the trusted key's primary-key fingerprint, upper-case hex) and when it says it
/// was made (seconds since the epoch).
#[derive(Debug, PartialEq, Eq)]
pub struct Signed {
    pub signer: String,
    pub signed_at: u32,
}

pub struct TrustedKeys {
    keys: Vec<SignedPublicKey>,
}

/// Whether a signature made at `signed_at` falls inside a key made at `created` that lives `expires_after` seconds
/// (None: forever).
pub fn within_validity(created: u32, expires_after: Option<u32>, signed_at: u32) -> bool {
    if signed_at < created {
        return false;
    }
    match expires_after {
        Some(lifetime) => u64::from(signed_at) < u64::from(created) + u64::from(lifetime),
        None => true,
    }
}

fn hex(fingerprint: &impl std::fmt::UpperHex) -> String {
    format!("{fingerprint:X}")
}

/// The lifetime the newest of these self-signatures gives the key (the game of OpenPGP: the latest one wins).
/// A lifetime of 0 means no expiry.
fn lifetime<'a>(signatures: impl Iterator<Item = &'a Signature>) -> Option<u32> {
    let newest = signatures
        .filter_map(|s| s.created().map(|at| (at.as_secs(), s)))
        .max_by_key(|(at, _)| *at)?
        .1;
    newest
        .key_expiration_time()
        .map(|d| d.as_secs())
        .filter(|secs| *secs > 0)
}

impl TrustedKeys {
    /// Armoured public keys. An empty list is an error, never a policy of trusting nothing quietly.
    pub fn parse(armored: &[&str]) -> Result<Self, VerifyError> {
        if armored.is_empty() {
            return Err(VerifyError::NoTrustedKeys);
        }
        let mut keys = Vec::new();
        for text in armored {
            let (key, _) = SignedPublicKey::from_string(text)
                .map_err(|e| VerifyError::BadTrustedKey(e.to_string()))?;
            key.verify_bindings()
                .map_err(|e| VerifyError::BadTrustedKey(e.to_string()))?;
            keys.push(key);
        }
        Ok(TrustedKeys { keys })
    }

    /// A key file that must hold exactly one key (a publisher's): not none, not two, not text around it. The one key is
    /// then the only thing a pin can mean.
    pub fn parse_single(armored: &str) -> Result<Self, VerifyError> {
        const BEGIN: &str = "-----BEGIN PGP PUBLIC KEY BLOCK-----";
        let blocks = armored.matches(BEGIN).count();
        let (keys, _) = SignedPublicKey::from_string_many(armored)
            .map_err(|e| VerifyError::BadTrustedKey(e.to_string()))?;
        let count = keys.filter(Result::is_ok).count();
        if blocks != 1 || count != 1 {
            return Err(VerifyError::BadTrustedKey(format!(
                "the file holds {blocks} key block(s) and {count} key(s); exactly one is expected"
            )));
        }
        Self::parse(&[armored])
    }

    /// The first user id of the first key (what a prompt shows next to the fingerprint), if it has a readable one.
    pub fn user_id(&self) -> Option<String> {
        let user = self.keys.first()?.details.users.first()?;
        Some(String::from_utf8_lossy(user.id.id()).into_owned())
    }

    pub fn fingerprints(&self) -> Vec<String> {
        self.keys
            .iter()
            .map(|key| hex(&key.primary_key.fingerprint()))
            .collect()
    }

    /// A detached armoured `signature` over exactly `payload`, by a trusted key (or a signing subkey of one), under the
    /// policy in the module comment. Says nothing about what the payload means: that is for the caller, and only after
    /// this has passed.
    pub fn verify_detached(&self, payload: &[u8], signature: &str) -> Result<Signed, VerifyError> {
        if signature.trim().is_empty() {
            return Err(VerifyError::Unsigned);
        }
        let (detached, _) = DetachedSignature::from_string(signature)
            .map_err(|_| VerifyError::MalformedSignature)?;
        let signed_at = detached
            .signature
            .created()
            .ok_or(VerifyError::MalformedSignature)?
            .as_secs();

        let mut named_a_key = false;
        for key in &self.keys {
            let primary_name = key.primary_key.fingerprint();
            if detached.verify(&key.primary_key, payload).is_ok() {
                self.check_primary(key, signed_at)?;
                return Ok(Signed {
                    signer: hex(&primary_name),
                    signed_at,
                });
            }
            named_a_key |= names(&detached.signature, &key.primary_key);
            for subkey in &key.public_subkeys {
                if detached.verify(&subkey.key, payload).is_ok() {
                    self.check_primary(key, signed_at)?;
                    check_subkey(key, subkey, signed_at)?;
                    return Ok(Signed {
                        signer: hex(&primary_name),
                        signed_at,
                    });
                }
                named_a_key |= names(&detached.signature, &subkey.key);
            }
        }
        // a key we trust is the one the signature names, but the bytes do not match: the payload was altered
        Err(if named_a_key {
            VerifyError::BadSignature
        } else {
            VerifyError::UnknownSigner
        })
    }

    fn check_primary(&self, key: &SignedPublicKey, signed_at: u32) -> Result<(), VerifyError> {
        if !key.details.revocation_signatures.is_empty() {
            return Err(VerifyError::Revoked);
        }
        let own: Vec<&Signature> = key
            .details
            .users
            .iter()
            .flat_map(|u| u.signatures.iter())
            .chain(key.details.direct_signatures.iter())
            .collect();
        if !within_validity(
            key.primary_key.created_at().as_secs(),
            lifetime(own.iter().copied()),
            signed_at,
        ) {
            return Err(VerifyError::OutsideValidity);
        }
        Ok(())
    }
}

fn names(signature: &Signature, key: &impl KeyDetails) -> bool {
    signature
        .issuer_fingerprint()
        .iter()
        .any(|f| **f == key.fingerprint())
        || signature
            .issuer_key_id()
            .iter()
            .any(|id| **id == key.legacy_key_id())
}

fn check_subkey(
    key: &SignedPublicKey,
    subkey: &pgp::composed::SignedPublicSubKey,
    signed_at: u32,
) -> Result<(), VerifyError> {
    if subkey
        .signatures
        .iter()
        .any(|s| s.typ() == Some(SignatureType::SubkeyRevocation))
    {
        return Err(VerifyError::Revoked);
    }
    subkey
        .verify_bindings(&key.primary_key)
        .map_err(|_| VerifyError::NotASigningKey)?;
    let bindings = || {
        subkey
            .signatures
            .iter()
            .filter(|s| s.typ() == Some(SignatureType::SubkeyBinding))
    };
    if !bindings().any(|s| s.key_flags().sign()) {
        return Err(VerifyError::NotASigningKey);
    }
    if !within_validity(
        subkey.key.created_at().as_secs(),
        lifetime(bindings()),
        signed_at,
    ) {
        return Err(VerifyError::OutsideValidity);
    }
    Ok(())
}
