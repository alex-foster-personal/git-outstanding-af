# Notes for coding agents

- `git-outstanding-af`: arguments, config, ssh, output. `scan.sh`: all the git questions. `tests/run-tests.sh`: the tests.
- `scan.sh` is sent over ssh on its own, so it must not source other files or read stdin.
- bash 3.2: no associative arrays or `mapfile`, and do not expand an empty array under `set -u`. No GNU-only `sed`, `sort` or `readlink` options.
- Never write to a scanned repository. Call git through `_git`, which passes `--no-optional-locks`.
- A check that fails must produce an `ERROR` row. It must never look like a clean result.
- Test with `bash tests/run-tests.sh` (on macOS also `/bin/bash tests/run-tests.sh`) and `shellcheck`.
- Test data is made up: `example.com`, `Example Person`.
