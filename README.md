# skills-installer

One installer for repositories of Agent Skills. It links or copies each
`<skill>/SKILL.md` directory into the discovery paths of the coding agents on
the machine, and never touches content it did not install.

- `install.sh`: bash 3.2 or newer (Linux, WSL, macOS).
- `install.ps1`: Windows PowerShell 5.1 or pwsh; copy mode only.

macOS is covered only by the bash 3.2 run of the test
suite; no macOS machine has run it.

## Use from a skills repository

Add this repository as a submodule, for example at `tools/installer`, and
describe your repository in `installer.conf` at its root:

| Key | Meaning | Default |
|---|---|---|
| `id` | Name used for the manifest and messages (required) | |
| `skills_root` | Directory holding `<skill>/SKILL.md`, relative to the repository; `.` for the root | `skills` |
| `default_mode` | `symlink` or `copy` (`install.sh` only) | `symlink` |
| `profiles` | Profile table: `level\|platform\|modifier` TAB name TAB skills | none |
| `opencode_global_dir` | Global OpenCode destination under HOME | `.config/opencode/skills` |
| `legacy_manifest_dir` | Directory under HOME with manifests of an older installer (`install.sh` only) | none |

## Commands

```bash
tools/installer/install.sh                                  # every skill, detected agents, global
tools/installer/install.sh --agents opencode,claude --skills a,b --project --copy
tools/installer/install.sh --profile daily+linux            # if the repository defines profiles
tools/installer/install.sh doctor                           # OK / MISSING / DRIFTED / FOREIGN
tools/installer/install.sh uninstall                        # removes only what it installed
```

```powershell
powershell -ExecutionPolicy Bypass -File tools\installer\install.ps1 -Agents opencode,claude -Project
```

Agents: `opencode`, `claude-code` (alias `claude`), `codex`, `pi`, `cursor`, `aider`.
Other options: `--force`, `--dry-run`, `--symlink`, `--repo DIR`.

## What it guarantees

| Target | `install` | `install --force` | `uninstall` |
|---|---|---|---|
| Absent | installs | installs | nothing |
| Ours, intact | refreshes | refreshes | removes |
| Ours, every file deleted | restores | restores | removes |
| Ours, modified by hand | reports `DRIFTED`, exit 2 | overwrites | keeps it, still tracked |
| Not ours (directory or link) | refuses, exit 2, nothing changes | same | keeps it |

Every install is recorded in `.<id>-manifest.tsv` next to the installed
skills: the mode, and a hash of the copied tree or the link target. A file
added to, removed from or edited in a copy counts as a modification.

## Limits

- A destination should be managed from one script only. `install.ps1` treats
  a symlink as not ours and refuses it, and the two scripts compute the tree
  hash differently, so a copy made by one is reported as `DRIFTED` by the
  other. Nothing is overwritten without `--force`.
- A copy made by an older marker-based installer has no recorded hash. If it
  differs from the current skill, the installer cannot tell an edit from an
  outdated copy: it reports `DRIFTED` and waits for `--force`.

## Develop

`bash scripts/ci-local.sh` runs the whole gate locally (there is no hosted CI):
the bash suite on the host shell and on bash 3.2, the PowerShell suite on pwsh
and, from WSL, on Windows PowerShell 5.1, plus ShellCheck.

## License

Apache-2.0.
