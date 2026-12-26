# The generated `brew-tap` formula tests a binary it may not install

2026-12-23

`render_generated` (`brew-tap/lib.sh`) writes
`shell_output("#{bin}/<name> --version")`, and `brew-tap/build.sh` does not
require `<name>` among `binaries`. For a package whose binaries are named
otherwise, the push succeeds and `brew test` fails. Found by reading the code,
not reproduced. It lands before slice 7 of the
[refactor plan](../plan/refactor.md).
