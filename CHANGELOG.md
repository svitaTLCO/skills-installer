# Changelog

## [Unreleased]

## [1.1.0] - 2026-12-21

- `install.ps1` refuses a symlinked target instead of treating it as a copy.
- A copy without a recorded hash that differs from the current skill is
  described as such, not as "modified locally".

- A tracked copy with no files left is restored by a plain `install` and
  reported as `MISSING` by `doctor`; it used to count as drifted.
- `install.sh --help`.

- `install.ps1`: hashing a tree on a UNC path (a WSL share, a network drive)
  failed with a `Substring` error, so taking over a marker-based copy from
  such a repository aborted.

## [1.0.0] - 2026-12-21

- `install.sh` and `install.ps1`: one ownership contract based on a manifest
  kept next to the installed skills; `install`, `uninstall`, `doctor`,
  `--force`, `--dry-run`, profiles with data-driven modifiers.
- Migration from the marker-based agent-workshop installer and from the
  hash-manifest codecraft-skills installer.
