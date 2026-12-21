#!/usr/bin/env bash
# skills-installer: idempotent per-agent installer for a repository of Agent Skills.
# Symlink or copy skills into agent discovery paths.
# Usage: install.sh [--repo DIR] [--project|--global] [--copy|--symlink] [--uninstall]
#                   [--agents a[,b]] [--skills s[,t]|all | --profile P]
# The consumer repository is the nearest parent holding installer.conf (or --repo DIR). Keys:
#   id=<name>            marker and message name (required)
#   skills_root=<dir>    directory holding <skill>/SKILL.md, relative to the repo (default: skills)
#   default_mode=symlink|copy   (default: symlink)
#   profiles=<file>      optional profile table: level|platform|modifier <TAB> name <TAB> skills
# Profile: [<modifier>+]<level>[+<platform>], e.g. daily+linux.
# Agents: opencode, claude-code (alias: claude), codex, pi, cursor, aider. Omit --agents to auto-detect.
# Ownership: a target is ours when it is a symlink to this repo's <skills_root>/<name> (or a dangling
# link ending in /<name>, left by a moved clone) or a directory holding the marker file. Anything
# else is refused (exit 2) before any target is touched.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT=""
ALL_AGENTS="opencode claude-code codex pi cursor aider"
SCOPE=global MODE="" ACTION=install AGENTS="" SKILLS=all PROFILE="" SKILLS_SET=0
need(){ if [ $# -lt 2 ] || [ -z "$2" ]; then echo "option $1 needs a value" >&2; exit 1; fi; }
while [ $# -gt 0 ]; do case "$1" in
  --project) SCOPE=project;; --global) SCOPE=global;;
  --copy) MODE=copy;; --symlink) MODE=symlink;; --uninstall) ACTION=uninstall;;
  --repo) need "$@"; ROOT=$(cd "$2" 2>/dev/null && pwd) || { echo "no such directory: $2" >&2; exit 1; }; shift;;
  --agents) need "$@"; AGENTS=${2//,/ }; shift;;
  --skills) need "$@"; SKILLS=${2//,/ }; SKILLS_SET=1; shift;;
  --profile) need "$@"; PROFILE=$2; shift;;
  *) echo "unknown option: $1" >&2; exit 1;; esac; shift; done
if [ -z "$ROOT" ]; then
  d=$HERE
  while [ "$d" != / ] && [ ! -f "$d/installer.conf" ]; do d=$(dirname "$d"); done
  ROOT=$d
fi
CONF="$ROOT/installer.conf"
if [ ! -f "$CONF" ]; then echo "installer.conf not found above $HERE; pass --repo DIR" >&2; exit 1; fi
conf(){ awk -F= -v k="$1" '$1==k {sub(/^[^=]*=/,""); print; exit}' "$CONF"; }
ID=$(conf id); SKILLS_ROOT=$(conf skills_root); PROFILES=$(conf profiles); DEFAULT_MODE=$(conf default_mode)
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
  opencode/global) echo "$HOME/.config/opencode/skills";;
  opencode/project) echo "$PWD/.opencode/skills";;
  claude-code/*) echo "$P/.claude/skills";;
  *) echo "$P/.agents/skills";;
esac; }
M=".$ID-installed"
BASES=$(for a in $AGENTS; do base_for "$a"; done | sort -u)
# state <path> <skill> -> absent | ours | foreign
state(){
  if [ -L "$1" ]; then
    # Ours: a link to this clone, or a dangling link left by a clone that has moved.
    case "$(readlink "$1")" in
      "$SRC/$2") echo ours;;
      */"$2") if [ -e "$1" ]; then echo foreign; else echo ours; fi;;
      *) echo foreign;;
    esac
  elif [ -d "$1" ] && [ -e "$1/$M" ]; then echo ours
  elif [ -e "$1" ]; then echo foreign
  else echo absent; fi
}
remove_ours(){ if [ -L "$1" ]; then rm -f "$1"; else rm -rf "${1:?}"; fi; }
n=0; c=0
if [ "$ACTION" = uninstall ]; then
  while IFS= read -r b; do
    c=$((c+1))
    for s in $SKILLS; do
      case "$(state "$b/$s" "$s")" in
        ours) remove_ours "$b/$s"; n=$((n+1)); echo "removed $b/$s";;
        foreign) echo "kept unmanaged $b/$s" >&2;;
      esac
    done
  done <<EOF
$BASES
EOF
  echo "uninstalled $n skill(s) from $c path(s) for agents: $AGENTS"
  exit 0
fi
while IFS= read -r b; do
  for s in $SKILLS; do
    if [ "$(state "$b/$s" "$s")" = foreign ]; then
      echo "refusing to replace unmanaged $b/$s; move it aside or remove it explicitly first" >&2
      exit 2
    fi
  done
done <<EOF
$BASES
EOF
while IFS= read -r b; do
  mkdir -p "$b"; c=$((c+1))
  for s in $SKILLS; do
    if [ "$(state "$b/$s" "$s")" = ours ]; then remove_ours "$b/$s"; fi
    if [ "$MODE" = copy ]; then cp -r "$SRC/$s" "$b/$s"; touch "$b/$s/$M"
    else ln -s "$SRC/$s" "$b/$s"; fi
    n=$((n+1)); echo "-> [$SCOPE/$MODE] $b/$s"
  done
done <<EOF
$BASES
EOF
echo "installed $n skill(s) into $c path(s) for agents: $AGENTS"
