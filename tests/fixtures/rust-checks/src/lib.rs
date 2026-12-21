//! A crate every check of `rust-checks` passes on, with failures that are
//! planted on request: `--features planted` gives clippy something to warn
//! about, and `RUST_CHECKS_PLANTED` set in the environment fails a unit test
//! and a doc test. The passing self-test turns `planted` on with
//! `all-features`, which clippy does not take, so the doc and nextest checks
//! show they built it: the function in the docs, its test in nextest's JUnit
//! report.

/// Adds one.
///
/// ```
/// assert_eq!(kryptic_actions_fixture_rust_checks::add_one(1), 2);
/// assert!(
///     std::env::var_os("RUST_CHECKS_PLANTED").is_none(),
///     "the planted doc test failure"
/// );
/// ```
pub fn add_one(x: u32) -> u32 {
    x + 1
}

/// Returns one, with a `return` clippy calls needless.
#[cfg(feature = "planted")]
pub fn planted() -> u32 {
    return 1;
}

#[cfg(test)]
mod tests {
    #[test]
    fn adds_one() {
        assert_eq!(super::add_one(1), 2);
    }

    // Runs only with the feature, which the passing self-test turns on with
    // `all-features` and finds in nextest's JUnit report.
    #[cfg(feature = "planted")]
    #[test]
    fn planted_feature() {
        assert_eq!(super::planted(), 1);
    }

    #[test]
    fn nothing_planted() {
        assert!(
            std::env::var_os("RUST_CHECKS_PLANTED").is_none(),
            "the planted unit test failure"
        );
    }
}
