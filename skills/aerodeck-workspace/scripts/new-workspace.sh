#!/usr/bin/env bash
# Create an AeroDeck workspace script.
#
#   new-workspace.sh [--name NAME] [--dir PATH] [--type project|obsidian]
#                    [--vault NAME] [--workspace SLOT] [--hotkey COMBO]
#                    [--icon SF_SYMBOL] [--existing ask|close|move|leave]
#                    [--ssh HOST] [--studio NAME] [--claude-args ARGS]
#                    [--force] [--print]
#
# Defaults: --dir = $PWD, --name = folder name, --type = obsidian if the
# folder has a .obsidian/ directory, else project; --workspace = empty
# (first empty AeroSpace workspace).
#
# Generated behaviour:
#   project   -> Claude Code in the folder
#   obsidian  -> open the vault in Obsidian
# With --ssh HOST (or AERODECK_STUDIO_SSH), for projects kept on another Mac:
#   on that Mac (name contains --studio, default "studio") -> Claude Code in the folder
#   elsewhere -> project: Ghostty SSH'd into it; obsidian: open the vault
set -euo pipefail

name="" dir="" type="" vault="" slot="" hotkey="" icon="" existing="ask"
ssh_host="${AERODECK_STUDIO_SSH:-}"
studio_name="${AERODECK_STUDIO_NAME:-studio}"
claude_args="" force=0 print=0
out_dir="${AERODECK_WORKSPACES:-$HOME/.config/aerodeck/workspaces}"

die() { echo "new-workspace: $*" >&2; exit 1; }
while [ $# -gt 0 ]; do
  case "$1" in
    --name) name="$2"; shift 2 ;;
    --dir) dir="$2"; shift 2 ;;
    --type) type="$2"; shift 2 ;;
    --vault) vault="$2"; shift 2 ;;
    --workspace) slot="$2"; shift 2 ;;
    --hotkey) hotkey="$2"; shift 2 ;;
    --icon) icon="$2"; shift 2 ;;
    --existing) existing="$2"; shift 2 ;;
    --ssh) ssh_host="$2"; shift 2 ;;
    --studio) studio_name="$2"; shift 2 ;;
    --claude-args) claude_args="$2"; shift 2 ;;
    --force) force=1; shift ;;
    --print) print=1; shift ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) die "unknown option $1" ;;
  esac
done

dir="${dir:-$PWD}"
dir="${dir/#\~/$HOME}"
# Absolute path if it exists here; otherwise keep it as given (a Studio-only path).
if [ -d "$dir" ]; then dir="$(cd "$dir" && pwd)"; fi
case "$dir" in "$HOME"|"$HOME"/*) tilde_dir='~'"${dir#"$HOME"}" ;; *) tilde_dir="$dir" ;; esac
base="$(basename "$dir")"

if [ -z "$type" ]; then
  if [ -d "$dir/.obsidian" ]; then type="obsidian"; else type="project"; fi
fi
case "$type" in project|obsidian) ;; *) die "--type must be project or obsidian" ;; esac
case "$existing" in ask|close|move|leave) ;; *) die "--existing must be ask, close, move or leave" ;; esac

name="${name:-$base}"
vault="${vault:-$base}"
if [ -z "$icon" ]; then
  if [ "$type" = obsidian ]; then icon="book"; else icon="chevron.left.forwardslash.chevron.right"; fi
fi

claude_cmd="claude${claude_args:+ $claude_args}"
q() { local s="${1//\'/\'\\\'\'}"; printf "'%s'" "$s"; }   # single-quote for bash

if [ -z "$ssh_host" ]; then
  if [ "$type" = obsidian ]; then
    body="# Obsidian vault.
ad_obsidian $(q "$vault")"
  else
    body="# Claude Code in the project folder.
ad_claude \"\$AERODECK_DIR\"${claude_args:+ $claude_args}"
  fi
elif [ "$type" = obsidian ]; then
  body=$(cat <<EOF
# Obsidian workspace "$vault".
# On the Studio: Claude Code in the vault folder. Elsewhere: open the vault.
STUDIO=$(q "$studio_name")

if ad_is_host "\$STUDIO"; then
  ad_claude "\$AERODECK_DIR"${claude_args:+ $claude_args}
else
  ad_obsidian $(q "$vault")
fi
EOF
)
else
  body=$(cat <<EOF
# Project on the Studio.
# On the Studio: Claude Code in the folder. Elsewhere: Ghostty SSH'd into the
# Studio, cd'd to the folder, running Claude Code.
STUDIO=$(q "$studio_name")        # matched against this Mac's name
STUDIO_SSH=$(q "$ssh_host")       # ssh host/alias for the Studio
REMOTE_DIR=$(q "$tilde_dir")

if ad_is_host "\$STUDIO"; then
  ad_claude "\$AERODECK_DIR"${claude_args:+ $claude_args}
else
  ad_ssh "\$STUDIO_SSH" "\$REMOTE_DIR" $(q "$claude_cmd")
fi
EOF
)
fi

vault_header=""
if [ "$type" = obsidian ]; then vault_header=$'\n'"# aerodeck:vault = $vault"; fi

content=$(cat <<EOF
#!/usr/bin/env bash
# aerodeck:name = $name
# aerodeck:workspace = $slot
# aerodeck:dir = $tilde_dir
# aerodeck:hotkey = $hotkey
# aerodeck:ghostty = false$vault_header
# aerodeck:icon = $icon
# aerodeck:existing = $existing

$body
EOF
)

if [ "$print" = 1 ]; then printf '%s\n' "$content"; exit 0; fi

slug="$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+|-+$//g')"
slug="${slug:-workspace}"
mkdir -p "$out_dir"
file="$out_dir/$slug.sh"
if [ -e "$file" ] && [ "$force" != 1 ]; then
  die "$file already exists (use --force to overwrite, or --name for a different name)"
fi
printf '%s\n' "$content" > "$file"
chmod +x "$file"
echo "$file"
