//! A crate `rust-checks` passes on with `fmt-alias: fmtv`: its imports are one
//! per line, as the alias in `.cargo/config.toml` asks of rustfmt, and plain
//! `cargo fmt` would join them, so without the alias `fmt` fails.

use std::collections::{
    BTreeMap,
    BTreeSet,
};

/// Each key's values, without repeats.
///
/// ```
/// let sets = kryptic_actions_fixture_rust_checks_vertical::group(&[(1, 2), (1, 2)]);
/// assert_eq!(sets[&1].len(), 1);
/// ```
pub fn group(pairs: &[(u32, u32)]) -> BTreeMap<u32, BTreeSet<u32>> {
    let mut sets = BTreeMap::<u32, BTreeSet<u32>>::new();
    for &(key, value) in pairs {
        sets.entry(key).or_default().insert(value);
    }
    sets
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_repeated_value_is_kept_once() {
        let sets = super::group(&[(1, 2), (1, 2), (1, 3)]);
        assert_eq!(sets[&1].len(), 2);
    }
}
