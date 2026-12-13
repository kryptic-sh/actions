// A warning on purpose: `CARGO_BUILD_WARNINGS=deny` must turn it into an error.
pub fn unused_variable() {
    let unused = 1;
}
