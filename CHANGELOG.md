# Changelog

## [Unreleased]

- `install.ps1`: hashing a tree on a UNC path (a WSL share, a network drive)
  failed with a `Substring` error, so taking over a marker-based copy from
  such a repository aborted.

## [1.0.0] - 2026-12-21

- `install.sh` and `install.ps1`: one ownership contract based on a manifest
  kept next to the installed skills; `install`, `uninstall`, `doctor`,
  `--force`, `--dry-run`, profiles with data-driven modifiers.
- Migration from the marker-based agent-workshop installer and from the
  hash-manifest codecraft-skills installer.
