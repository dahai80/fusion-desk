use std::io::Write;
use std::path::Path;

use anyhow::{Context, Result, ensure};
use argon2::{Argon2, PasswordHash, PasswordHasher, PasswordVerifier, password_hash::SaltString};
use rand::Rng;
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;
use tempfile::NamedTempFile;
use toml_edit::{DocumentMut, value};

// Keep the existing bootstrap format readable. Every password set in the
// console is stored as a salted PHC string, never as another plaintext value.
#[derive(Clone, PartialEq)]
pub(crate) enum Credential {
    Bootstrap([u8; 32]),
    Hash(String),
}

impl Credential {
    pub(crate) fn from_config(password: &str, hash: Option<&str>) -> Self {
        match hash {
            Some(hash) => Self::Hash(hash.to_owned()),
            None => Self::Bootstrap(Sha256::digest(password).into()),
        }
    }

    pub(crate) fn verify(&self, password: &str) -> bool {
        if password.is_empty() {
            return false;
        }
        match self {
            Self::Bootstrap(expected) => bool::from(expected.ct_eq(&Sha256::digest(password))),
            Self::Hash(encoded) => PasswordHash::new(encoded).is_ok_and(|hash| {
                Argon2::default()
                    .verify_password(password.as_bytes(), &hash)
                    .is_ok()
            }),
        }
    }

    pub(crate) fn hash(password: &str) -> Result<String> {
        let mut salt = [0; 16];
        rand::rng().fill_bytes(&mut salt);
        let salt =
            SaltString::encode_b64(&salt).map_err(|_| anyhow::anyhow!("salt encoding failed"))?;
        Argon2::default()
            .hash_password(password.as_bytes(), &salt)
            .map(|h| h.to_string())
            .map_err(|_| anyhow::anyhow!("password hashing failed"))
    }

    pub(crate) fn replace(&self, path: &Path, username: Option<&str>, hash: &str) -> Result<()> {
        let raw = std::fs::read_to_string(path)?;
        let mut doc = raw
            .parse::<DocumentMut>()
            .map_err(|_| anyhow::anyhow!("invalid config"))?;
        let config = crate::config::Config::from_str(&raw)?;
        let current = Self::from_config(&config.password, config.password_hash.as_deref());
        ensure!(
            self == &current && username == config.username.as_deref(),
            "credentials changed on disk"
        );
        doc.remove("password");
        doc["password_hash"] = value(hash);
        let mut temp = NamedTempFile::new_in(path.parent().context("missing config directory")?)?;
        temp.write_all(doc.to_string().as_bytes())?;
        temp.as_file().sync_all()?;
        ensure!(
            std::fs::read_to_string(path)? == raw,
            "config changed during update"
        );
        temp.persist(path)?;
        Ok(())
    }
}

pub(crate) fn valid_hash(encoded: &str) -> bool {
    PasswordHash::new(encoded).is_ok_and(|hash| {
        hash.algorithm.as_str() == "argon2id"
            && hash.salt.is_some()
            && hash.hash.is_some()
            && argon2::Params::try_from(&hash).is_ok()
    })
}
