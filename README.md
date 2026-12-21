# skills-installer

One installer for repositories of Agent Skills. It symlinks or copies each
`<skill>/SKILL.md` directory into the discovery paths of the coding agents on
the machine, and never touches content it did not install.

Status: in development. The interface below is not stable yet.

## Use from a skills repository

Add this repository as a submodule and describe your repo in `installer.conf`
at its root:

```
id=my-skills
skills_root=skills
default_mode=symlink
profiles=scripts/profiles.tsv
```

Then call `install.sh` from a small wrapper, or directly:

```bash
tools/installer/install.sh --agents opencode,claude-code --global
tools/installer/install.sh --uninstall
```

Run `install.sh` with an unknown option to see the accepted ones; the header
of the script documents every option and configuration key.

## License

Apache-2.0.
