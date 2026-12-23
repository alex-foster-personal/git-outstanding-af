# Security

Please report vulnerabilities privately: open the repository's **Security** tab and choose **Report a vulnerability**. Do not open a public issue.

## What to know before running it

- It runs `git` inside every repository it finds. A repository's own `.git/config` can tell git to run commands (content filters, for example). The tool turns off `core.fsmonitor`, but that is not a sandbox. Do not search folders holding repositories you do not trust.
- For other machines it sends `scan.sh` there, using `ssh`, and runs it as you. Which hosts are trusted is up to your own settings for `ssh`.
- The config file is read as data, but a `shell` line is a command that runs on the remote machine. Only use config files you wrote or have read.
- Output contains folder paths and branch names. Check it before pasting it anywhere public.
