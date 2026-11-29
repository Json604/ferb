//! Each paired phone's row sealed (security audit 2026-11-29, A3; the owner: "AGREE TO ALL"). The phones are rows of
//! FERB's database, which any program running as the owner can write: a row added there was, before, a fully paired
//! phone. Now the daemon keeps on each row an HMAC-SHA256, under a key held in the phone link's own Keychain item
//! (which only FERB's own signed programs can read, A1), of what makes the pairing ([`ferb_store::phones::sealed_text`]),
//! and a row whose seal is missing or doesn't match is no paired phone: the phone gate and the device list the link's
//! helper takes refuse it, and the daemon journals it and tells the owner once (`security.alert`).
//!
//! The key: 32 bytes of the system's random source, made once beside the link's identity (ferbd `compose/link.rs`).
//! An item that already holds the link's identity but no row key is an install from before this change: then every row
//! is sealed once as it stands (the pairings the owner made; a row planted before the upgrade can't be told apart, and
//! is named in the owner's phone list as before). An item made anew (no identity yet) seals nothing: the link's
//! identity is new, so no phone paired before can reach this Mac anyway, and any row left is refused and told.

use ferb_store::phones::{sealed_text, Phone};

/// The bus topic of the owner's security alerts (fix 8): `{kind, ...facts}`; ferbd's consumer tells the owner on the
/// Mac and the phones (an `alert` notice).
pub const ALERT_TOPIC: &str = "security.alert";
use sha2::{Digest, Sha256};

/// The rows' key. Never printed; its bytes are zeroed when it goes.
pub struct RowKey([u8; 32]);

impl RowKey {
    pub fn new(bytes: [u8; 32]) -> RowKey {
        RowKey(bytes)
    }
}

impl Drop for RowKey {
    fn drop(&mut self) {
        // volatile writes, so the zeroing is never optimised away
        for b in self.0.iter_mut() {
            // SAFETY: `b` is a valid, aligned, exclusive reference to one byte of this key.
            unsafe { std::ptr::write_volatile(b, 0) };
        }
    }
}

impl std::fmt::Debug for RowKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("RowKey(..)")
    }
}

/// HMAC-SHA256 (RFC 2104) of `message` under the 32-byte key.
fn hmac(key: &[u8; 32], message: &[u8]) -> [u8; 32] {
    let mut inner_pad = [0x36u8; 64];
    let mut outer_pad = [0x5cu8; 64];
    for (i, k) in key.iter().enumerate() {
        inner_pad[i] ^= k;
        outer_pad[i] ^= k;
    }
    let inner = Sha256::new()
        .chain_update(inner_pad)
        .chain_update(message)
        .finalize();
    Sha256::new()
        .chain_update(outer_pad)
        .chain_update(inner)
        .finalize()
        .into()
}

/// The seal of this row as it stands.
pub fn seal_of(key: &RowKey, row: &Phone) -> String {
    use base64::Engine;
    base64::engine::general_purpose::STANDARD.encode(hmac(&key.0, sealed_text(row).as_bytes()))
}

/// Whether the row carries its own seal (compared in constant time).
pub fn holds(key: &RowKey, row: &Phone) -> bool {
    let Some(stored) = row.seal.as_deref() else {
        return false;
    };
    let want = seal_of(key, row);
    stored.len() == want.len()
        && stored
            .bytes()
            .zip(want.bytes())
            .fold(0u8, |acc, (a, b)| acc | (a ^ b))
            == 0
}

#[cfg(test)]
mod tests {
    use super::*;

    /// RFC 4231 test case 2 has a short key; this checks the construction with a 32-byte key against the same
    /// computation done by hand, and that any change of a sealed field breaks the seal.
    #[test]
    fn the_seal_covers_what_makes_the_pairing() {
        let key = RowKey::new([7; 32]);
        let mut row = Phone {
            id: 3,
            endpoint: "e1".into(),
            name: "Invented phone".into(),
            app: "FERB".into(),
            unlock_pub: Some("lock".into()),
            device_pub: Some("device".into()),
            strong_pub: None,
            paired_at: "2026-11-29T10:00:00+05:30".into(),
            last_seen: "2026-11-29T10:00:00+05:30".into(),
            warned_at: None,
            removed_at: None,
            removed_by: None,
            account_id: Some("acct".into()),
            lock_off: false,
            seal: None,
        };
        assert!(!holds(&key, &row), "no seal, no phone");
        row.seal = Some(seal_of(&key, &row));
        assert!(holds(&key, &row));
        // what grants nothing may change
        let mut renamed = row.clone();
        renamed.name = "Another name".into();
        renamed.last_seen = "2026-11-30T10:00:00+05:30".into();
        assert!(holds(&key, &renamed));
        // what makes the pairing may not
        let changes: [fn(&mut Phone); 9] = [
            |p: &mut Phone| p.endpoint = "e2".into(),
            |p: &mut Phone| p.unlock_pub = Some("other".into()),
            |p: &mut Phone| p.device_pub = None,
            |p: &mut Phone| p.strong_pub = Some("planted".into()),
            |p: &mut Phone| p.account_id = None,
            |p: &mut Phone| p.lock_off = true,
            |p: &mut Phone| p.id = 4,
            |p: &mut Phone| p.paired_at = "2026-11-01T10:00:00+05:30".into(),
            |p: &mut Phone| p.removed_at = Some("2026-11-29T11:00:00+05:30".into()),
        ];
        for change in changes {
            let mut forged = row.clone();
            change(&mut forged);
            assert!(!holds(&key, &forged), "{forged:?}");
        }
        assert!(!holds(&RowKey::new([8; 32]), &row), "another key");
    }

    #[test]
    fn hmac_matches_rfc_4231_with_a_key_padded_to_32_bytes() {
        // RFC 4231 test case 1 uses a 20-byte key of 0x0b; HMAC pads a short key with zeros to the block size, so the
        // same key zero-padded to 32 bytes gives the same tag
        let mut key = [0u8; 32];
        key[..20].copy_from_slice(&[0x0b; 20]);
        let tag = hmac(&key, b"Hi There");
        let hex: String = tag.iter().map(|b| format!("{b:02x}")).collect();
        assert_eq!(
            hex,
            "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"
        );
    }
}
