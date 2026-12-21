#!/usr/bin/env bash
# skills-installer: idempotent per-agent installer for a repository of Agent Skills.
# Symlink or copy skills into agent discovery paths.
# Usage: install.sh [install|uninstall|doctor] [--repo DIR] [--project|--global] [--copy|--symlink]
#                   [--agents a[,b]] [--skills s[,t]|all | --profile P] [--force] [--dry-run]
# install is the default action; --uninstall is accepted as an alias of uninstall.
# Exit codes: 0 ok; 1 usage error or doctor found problems; 2 an unmanaged target was refused
# (nothing changed) or a locally modified copy was skipped (rerun with --force).
# The consumer repository is the nearest parent holding installer.conf (or --repo DIR). Keys:
#   id=<name>            marker and message name (required)
#   skills_root=<dir>    directory holding <skill>/SKILL.md, relative to the repo (default: skills)
#   default_mode=symlink|copy   (default: symlink)
#   legacy_manifest_dir=<dir under HOME>   optional: manifests of an older installer, as
#                        "<skill> TAB <path>/SKILL.md TAB <sha256>" lines in *.manifest.tsv files
#   opencode_global_dir=<dir under HOME>   optional: global OpenCode destination
#                        (default: .config/opencode/skills; .agents/skills is also searched by OpenCode)
#   profiles=<file>      optional profile table: level|platform|modifier <TAB> name <TAB> skills
# Profile: [<modifier>+]<level>[+<platform>], e.g. daily+linux.
# Agents: opencode, claude-code (alias: claude), codex, pi, cursor, aider. Omit --agents to auto-detect.
# Ownership: a target is ours when it is a symlink to this repo's <skills_root>/<name> (or a dangling
# link ending in /<name>, left by a moved clone), or a copy recorded in the manifest kept next to it.
# A copy whose content no longer matches its recorded hash is "drifted": kept unless --force.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT=""
ALL_AGENTS="opencode claude-code codex pi cursor aider"
SCOPE=global MODE="" ACTION=install FORCE=0 DRY=0 AGENTS="" SKILLS=all PROFILE="" SKILLS_SET=0
need(){ if [ $# -lt 2 ] || [ -z "$2" ]; then echo "option $1 needs a value" >&2; exit 1; fi; }
while [ $# -gt 0 ]; do case "$1" in
  --project) SCOPE=project;; --global) SCOPE=global;;
  --copy) MODE=copy;; --symlink) MODE=symlink;; --force) FORCE=1;; --dry-run) DRY=1;;
  --uninstall|uninstall) ACTION=uninstall;; install) ACTION=install;; doctor) ACTION=doctor;;
  --repo) need "$@"; ROOT=$(cd "$2" 2>/dev/null && pwd) || { echo "no such directory: $2" >&2; exit 1; }; shift;;
  --agents) need "$@"; AGENTS=${2//,/ }; shift;;
  --skills) need "$@"; SKILLS=${2//,/ }; SKILLS_SET=1; shift;;
  --profile) need "$@"; PROFILE=$2; shift;;
  -h|--help|help) sed -n '2,/^set -eu$/p' "$0" | sed -e '/^set -eu$/d' -e 's/^# \{0,1\}//'; exit 0;;
  *) echo "unknown option: $1 (try --help)" >&2; exit 1;; esac; shift; done
if [ -z "$ROOT" ]; then
  d=$HERE
  while [ "$d" != / ] && [ ! -f "$d/installer.conf" ]; do d=$(dirname "$d"); done
  ROOT=$d
fi
CONF="$ROOT/installer.conf"
if [ ! -f "$CONF" ]; then echo "installer.conf not found above $HERE; pass --repo DIR" >&2; exit 1; fi
conf(){ awk -F= -v k="$1" '$1==k {sub(/^[^=]*=/,""); print; exit}' "$CONF"; }
ID=$(conf id); SKILLS_ROOT=$(conf skills_root); PROFILES=$(conf profiles); DEFAULT_MODE=$(conf default_mode)
LEGACY_DIR=$(conf legacy_manifest_dir); OPENCODE_GLOBAL=$(conf opencode_global_dir)
if [ -z "$ID" ]; then echo "installer.conf: id is required" >&2; exit 1; fi
SRC=$(cd "$ROOT/${SKILLS_ROOT:-skills}" 2>/dev/null && pwd) || { echo "installer.conf: skills_root not found: ${SKILLS_ROOT:-skills}" >&2; exit 1; }
if [ -z "$MODE" ]; then MODE=${DEFAULT_MODE:-symlink}; fi
case $MODE in symlink|copy) ;; *) echo "installer.conf: default_mode must be symlink or copy" >&2; exit 1;; esac
A=""
for a in $AGENTS; do
  if [ "$a" = claude ]; then a=claude-code; fi
  case $a in opencode|claude-code|codex|pi|cursor|aider) A="$A $a";; *) echo "unknown agent: $a (valid: ${ALL_AGENTS// /, })" >&2; exit 1;; esac
done
AGENTS=${A# }
probe(){ if command -v "$1" >/dev/null 2>&1; then return 0; fi; [ -n "${2:-}" ] && [ -e "$HOME/$2" ]; }
if [ -z "$AGENTS" ]; then
  if probe opencode .config/opencode; then AGENTS=opencode; fi
  if probe claude .claude; then AGENTS="$AGENTS claude-code"; fi
  if probe codex .codex; then AGENTS="$AGENTS codex"; fi
  if probe pi .pi; then AGENTS="$AGENTS pi"; fi
  if probe cursor .cursor; then AGENTS="$AGENTS cursor"; fi
  if probe aider .aider.conf.yml; then AGENTS="$AGENTS aider"; fi
  if [ -z "$AGENTS" ]; then AGENTS="$ALL_AGENTS"; fi
fi
KNOWN=$(cd "$SRC" && for d in */; do if [ -f "${d}SKILL.md" ]; then printf '%s ' "${d%/}"; fi; done)
if [ -n "$PROFILE" ]; then
  if [ "$SKILLS_SET" = 1 ]; then echo "--profile and --skills are mutually exclusive" >&2; exit 1; fi
  if [ -z "$PROFILES" ] || [ ! -f "$ROOT/$PROFILES" ]; then echo "this repository defines no profiles" >&2; exit 1; fi
  DATA="$ROOT/$PROFILES"
  profile_row(){ awk -F'\t' -v k="$1" -v n="$2" '$1==k && $2==n {print $3; f=1} END {exit !f}' "$DATA"; }
  profile_names(){ awk -F'\t' -v k="$1" '$1==k {printf "%s ", $2}' "$DATA"; }
  LEVEL_SET="" PLATFORM_SET="" MODS="" NLEVEL=0 NPLATFORM=0
  for tok in ${PROFILE//+/ }; do
    if row=$(profile_row level "$tok"); then LEVEL_SET=$row; NLEVEL=$((NLEVEL+1))
    elif row=$(profile_row platform "$tok"); then PLATFORM_SET=$row; NPLATFORM=$((NPLATFORM+1))
    elif row=$(profile_row modifier "$tok"); then MODS="$MODS $row"
    else echo "unknown profile part: $tok (levels: $(profile_names level); platforms: $(profile_names platform); modifiers: $(profile_names modifier))" >&2; exit 1; fi
  done
  if [ "$NLEVEL" != 1 ] || [ "$NPLATFORM" -gt 1 ]; then
    echo "profile needs exactly one level and at most one platform: [<modifier>+]<level>[+<platform>]" >&2; exit 1
  fi
  SKILLS="$LEVEL_SET $PLATFORM_SET"
  # A modifier row lists edits: -name drops a skill, +name adds it, +name@platform adds it only
  # when the profile names a platform.
  for m in $MODS; do
    case $m in
      -*) S=""; for s in $SKILLS; do if [ "$s" != "${m#-}" ]; then S="$S $s"; fi; done; SKILLS=$S;;
      +*@platform) if [ "$NPLATFORM" = 1 ]; then m=${m#+}; m=${m%@platform}; case " $SKILLS " in *" $m "*) ;; *) SKILLS="$SKILLS $m";; esac; fi;;
      +*) m=${m#+}; case " $SKILLS " in *" $m "*) ;; *) SKILLS="$SKILLS $m";; esac;;
    esac
  done
fi
if [ "$SKILLS" = all ]; then SKILLS=$KNOWN
else
  for s in $SKILLS; do
    case " $KNOWN " in *" $s "*) ;; *) echo "unknown skill: $s (valid: $KNOWN)" >&2; exit 1;; esac
  done
fi
case $SCOPE in global) P=$HOME;; project) P=$PWD;; esac
base_for(){ case "$1/$SCOPE" in
  opencode/global) echo "$HOME/${OPENCODE_GLOBAL:-.config/opencode/skills}";;
  opencode/project) echo "$PWD/.opencode/skills";;
  claude-code/*) echo "$P/.claude/skills";;
  *) echo "$P/.agents/skills";;
esac; }
LEGACY_MARKER=".$ID-installed"
BASES=$(for a in $AGENTS; do base_for "$a"; done | sort -u)
if command -v sha256sum >/dev/null 2>&1; then sha(){ sha256sum; }; else sha(){ shasum -a 256; }; fi
# Digest of a directory tree: file names and contents, the legacy marker excluded.
tree_hash(){ (cd "$1" && find . -type f ! -name "$LEGACY_MARKER" | LC_ALL=C sort | while IFS= read -r f; do printf '%s\n' "$f"; sha <"$f"; done | sha | cut -d' ' -f1); }
# Manifest: one "<skill> TAB <mode> TAB <tree hash | link target>" line per installed skill,
# kept next to the skills it describes so that every scope and project has its own.
manifest(){ echo "$1/.$ID-manifest.tsv"; }
m_get(){ if [ -f "$(manifest "$1")" ]; then awk -F'\t' -v k="$2" '$1==k {print $2 "\t" $3; exit}' "$(manifest "$1")"; fi; }
m_del(){
  f=$(manifest "$1")
  if [ -f "$f" ]; then
    awk -F'\t' -v k="$2" '$1!=k' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
    if [ ! -s "$f" ]; then rm -f "$f"; fi
  fi
}
m_set(){ m_del "$1" "$2"; legacy_retire "$1/$2" "$2"; printf '%s\t%s\t%s\n' "$2" "$3" "$4" >>"$(manifest "$1")"; }
# Hash an older installer recorded for <target dir> <skill>, if any.
legacy_hash(){
  if [ -n "$LEGACY_DIR" ] && [ -d "$HOME/$LEGACY_DIR" ]; then
    cat "$HOME/$LEGACY_DIR"/*.manifest.tsv 2>/dev/null | awk -F'\t' -v k="$2" -v d="$1/SKILL.md" '$1==k && $2==d {print $3; exit}'
  fi
}
# Drop the older installer's record once the new manifest has taken the target over.
legacy_retire(){
  if [ -n "$LEGACY_DIR" ] && [ -d "$HOME/$LEGACY_DIR" ]; then
    for lf in "$HOME/$LEGACY_DIR"/*.manifest.tsv; do
      if [ -f "$lf" ]; then
        awk -F'\t' -v k="$2" -v d="$1/SKILL.md" '!($1==k && $2==d)' "$lf" >"$lf.tmp" && mv "$lf.tmp" "$lf"
        if [ ! -s "$lf" ]; then rm -f "$lf"; fi
      fi
    done
    rmdir "$HOME/$LEGACY_DIR" 2>/dev/null || true
  fi
}
has_files(){ [ -n "$(find "$1" -type f | head -n 1)" ]; }
# state <base> <skill> -> absent | ours | gone | drifted | foreign
# gone: a tracked copy with no files left; nothing of the user's is in it, so install restores it.
state(){
  t="$1/$2"; rec=$(m_get "$1" "$2")
  if [ -L "$t" ]; then
    l=$(readlink "$t")
    if [ "$l" = "$SRC/$2" ] || [ "$rec" = "symlink	$l" ]; then echo ours
    else case "$l" in */"$2") if [ -e "$t" ]; then echo foreign; else echo ours; fi;; *) echo foreign;; esac; fi
  elif [ -d "$t" ]; then
    case "$rec" in
      copy*) if ! has_files "$t"; then echo gone
             elif [ "$rec" = "copy	$(tree_hash "$t")" ]; then echo ours; else echo drifted; fi;;
      *) if [ -e "$t/$LEGACY_MARKER" ]; then
           # Copy made by an older installer: there is no recorded hash, so it is ours only if untouched.
           if [ "$(tree_hash "$t")" = "$(tree_hash "$SRC/$2")" ]; then echo ours; else echo drifted; fi
         else
           lh=$(legacy_hash "$t" "$2")
           if [ -z "$lh" ]; then echo foreign
           elif ! has_files "$t"; then echo gone
           elif [ "$lh" = "$(sha <"$t/SKILL.md" | cut -d' ' -f1)" ] && [ "$(find "$t" -type f | wc -l)" -eq 1 ]; then echo ours
           else echo drifted; fi
         fi;;
    esac
  elif [ -e "$t" ]; then echo foreign
  else echo absent; fi
}
remove_target(){ if [ -L "$1" ]; then rm -f "$1"; else rm -rf "${1:?}"; fi; }
n=0; c=0; skipped=0; bad=0
do_doctor(){
  for s in $SKILLS; do
    st=$(state "$1" "$s")
    case $st in
      ours) echo "OK       $1/$s";;
      absent|gone) echo "MISSING  $1/$s"; bad=$((bad+1));;
      drifted) echo "DRIFTED  $1/$s"; bad=$((bad+1));;
      foreign) echo "FOREIGN  $1/$s"; bad=$((bad+1));;
    esac
  done
}
do_uninstall(){
  c=$((c+1))
  for s in $SKILLS; do
    case "$(state "$1" "$s")" in
      ours|gone)
        if [ "$DRY" = 1 ]; then echo "would remove $1/$s"; else remove_target "$1/$s"; m_del "$1" "$s"; legacy_retire "$1/$s" "$s"; echo "removed $1/$s"; fi
        n=$((n+1));;
      drifted)
        echo "kept $1/$s (modified since install; still tracked: 'install --force' overwrites it)" >&2
        if [ "$DRY" != 1 ] && [ -z "$(m_get "$1" "$s")" ]; then m_set "$1" "$s" copy legacy; fi;;
      foreign) echo "kept unmanaged $1/$s" >&2;;
    esac
  done
}
preflight(){
  for s in $SKILLS; do
    if [ "$(state "$1" "$s")" = foreign ]; then
      echo "refusing to replace unmanaged $1/$s; move it aside or remove it explicitly first" >&2
      exit 2
    fi
  done
}
do_install(){
  if [ "$DRY" != 1 ]; then mkdir -p "$1"; fi
  c=$((c+1))
  for s in $SKILLS; do
    st=$(state "$1" "$s")
    if [ "$st" = drifted ] && [ "$FORCE" != 1 ]; then
      rec=$(m_get "$1" "$s")
      if [ -z "$rec" ] || [ "$rec" = "copy	legacy" ]; then
        # No hash was recorded at install time, so an edit and an outdated copy look the same.
        echo "DRIFTED  $1/$s differs from the current skill (edited, or installed from an older version); rerun with --force to replace it"
      else
        echo "DRIFTED  $1/$s was modified locally; rerun with --force to overwrite"
      fi
      if [ "$DRY" != 1 ] && [ -z "$rec" ]; then m_set "$1" "$s" copy legacy; fi
      skipped=$((skipped+1)); continue
    fi
    if [ "$DRY" = 1 ]; then echo "would install [$SCOPE/$MODE] $1/$s"; n=$((n+1)); continue; fi
    if [ "$st" != absent ]; then remove_target "$1/$s"; fi
    if [ "$MODE" = copy ]; then cp -r "$SRC/$s" "$1/$s"; m_set "$1" "$s" copy "$(tree_hash "$1/$s")"
    else ln -s "$SRC/$s" "$1/$s"; m_set "$1" "$s" symlink "$SRC/$s"; fi
    n=$((n+1)); echo "-> [$SCOPE/$MODE] $1/$s"
  done
}
# One destination per line; HOME may contain spaces, so split on newlines only.
NL='
'
run_all(){
  OLDIFS=$IFS; IFS=$NL
  for b in $BASES; do IFS=$OLDIFS; "$1" "$b"; IFS=$NL; done
  IFS=$OLDIFS
}
case $ACTION in
  doctor)
    run_all do_doctor
    if [ "$bad" -gt 0 ]; then echo "doctor: $bad problem(s)"; exit 1; fi
    echo "doctor: healthy";;
  uninstall)
    run_all do_uninstall
    echo "uninstalled $n skill(s) from $c path(s) for agents: $AGENTS";;
  install)
    run_all preflight
    run_all do_install
    echo "installed $n skill(s) into $c path(s) for agents: $AGENTS"
    if [ "$skipped" -gt 0 ]; then echo "$skipped skill(s) skipped because of local modifications" >&2; exit 2; fi;;
esac
