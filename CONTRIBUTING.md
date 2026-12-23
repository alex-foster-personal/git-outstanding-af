# Contributing

Issues and pull requests are welcome.

- Run `bash tests/run-tests.sh` and `shellcheck git-outstanding-af scan.sh tests/run-tests.sh` before sending a change.
- Code has to work in bash 3.2 (macOS) and with BSD as well as GNU tools.
- A change to what gets reported needs a test that builds the repository state in question.
- The tool only reads. Changes that write to a repository will not be accepted.

Contributions are accepted under the Apache-2.0 licence.
