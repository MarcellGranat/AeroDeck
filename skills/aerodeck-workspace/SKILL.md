---
name: aerodeck-workspace
description: Create or edit an AeroDeck workspace (AeroSpace launcher script) for the current project or an Obsidian vault. Use when the user asks to "make a workspace", "add this to AeroDeck", or set up a project/vault to open with one shortcut.
---

# AeroDeck workspaces

AeroDeck is the user's macOS app that launches **workspaces**: bash scripts in
`~/.config/aerodeck/workspaces/*.sh`. Launching one picks an AeroSpace
workspace, then runs the script. AeroDeck watches the folder, so a new file
shows up in the app immediately. No restart needed.

## Default behaviour (use unless the user asks otherwise)

| Folder | Generated workspace |
|---|---|
| Project | Claude Code in the folder |
| Obsidian vault (contains `.obsidian/`, or the user says it is a vault) | Open the vault in Obsidian |

**Projects kept on another Mac** (opt-in): if the user mentions one, or
`AERODECK_STUDIO_SSH` is set, pass `--ssh <alias>` and `--studio <name>`. The
workspace then runs Claude Code in the folder when launched on that Mac (its name
contains `<name>`), and elsewhere SSHes into it (vaults open in Obsidian).

## Quick path

Run `scripts/new-workspace.sh`, found next to this SKILL.md, from the folder the user is working in:

```bash
<this skill's folder>/scripts/new-workspace.sh   # current dir, auto-detects vault vs project
```

It prints the path of the file it wrote. Useful flags:

| Flag | Meaning | Default |
|---|---|---|
| `--name "FX model"` | Name shown in AeroDeck | folder name |
| `--dir PATH` | Project/vault folder (can be a Studio-only path like `~/projects/x`) | `$PWD` |
| `--type project\|obsidian` | Force the type | auto (`.obsidian/` present → obsidian) |
| `--vault NAME` | Obsidian vault name, if it differs from the folder name | folder name |
| `--workspace SLOT` | AeroSpace workspace: empty = first empty one, `1` = always 1, `2,3,4` = first empty of those | empty |
| `--hotkey ctrl+opt+f` | Global shortcut (`ctrl/opt/shift/cmd` + key) | none |
| `--claude-args "--continue"` | Extra args for `claude` | none |
| `--existing ask\|close\|move\|leave` | What to do with windows already on the target workspace | `ask` |
| `--ssh HOST` / `--studio NAME` | SSH alias / machine name of the other Mac | none / `studio` |
| `--print` | Print the script instead of writing it | |
| `--force` | Overwrite an existing workspace with the same name | |

Don't ask the user about flags they didn't mention. Use the defaults, create the
workspace, then tell them its name, file path, and which AeroSpace workspace it
uses. Only ask when the folder is ambiguous (e.g. you're not inside a project
and they didn't name one).

## Adding more to a workspace

After generating, append lines to the script body when the user asks for more
(extra apps, a dev server…). Helpers available in every script:

```bash
ad_claude [dir] [claude args]       # Ghostty running Claude Code
ad_ghostty [dir] [command]          # new Ghostty window (command keeps shell open after)
ad_ssh <host> <remote dir> [cmd]    # Ghostty SSH'd into host, cd'd to dir
ad_obsidian <vault> [note]          # open an Obsidian vault here
ad_herdr <name> [machine]           # a window per terminal of a herdr workspace
ad_open <app> [open args]           # NEW window of an app (name or bundle id): ad_open Safari
ad_link <url>                       # deep link, brings the app's window here: ad_link claude://claude.ai/new
ad_safari [url]                     # new Safari tab in the Safari window on this workspace (new window if none)
ad_url <url>                        # open a URL on this workspace (Safari → ad_safari)
ad_is_host <name>                   # true if this Mac is <name> (hostname or computer name)
ad_layout tiles|accordion           # aerospace layout
aero <args>                         # any aerospace command
ad_log "message"                    # shows in AeroDeck's Output panel
```

Variables: `$AERODECK_NAME`, `$AERODECK_WORKSPACE` (resolved slot), `$AERODECK_DIR`
(expanded `dir`), `$AERODECK_FILE`.

Example: an extra dev server in a project with the other-Mac setup:

```bash
if ad_is_host "$STUDIO"; then
  ad_ghostty "$AERODECK_DIR" "npm run dev"
else
  ad_ssh "$STUDIO_SSH" "$REMOTE_DIR" "npm run dev"
fi
```

## File format (for manual edits)

```bash
#!/usr/bin/env bash
# aerodeck:name = FX model
# aerodeck:workspace = 2,3,4
# aerodeck:dir = ~/projects/fx-model
# aerodeck:hotkey = ctrl+opt+f
# aerodeck:ghostty = false          # true = also open a plain Ghostty window on launch
# aerodeck:vault = Thesis           # Obsidian vault: new Obsidian windows there show it
# aerodeck:obsidian = false         # true = open the vault on launch (then no ad_obsidian line for it)
# aerodeck:herdr = thesis           # herdr workspace: a window per terminal on launch, no sidebar
# aerodeck:herdr_machine = m1       # saved herdr machine it lives on (omit = this Mac)
# aerodeck:icon = chart.bar         # any SF Symbol name
# aerodeck:existing = ask           # ask | close | move | leave
# aerodeck:move_to = 9              # only for existing = move; empty = first empty
# aerodeck:template = true          # reusable: can be open several times (default: only once)

<script body>
```

Keep the header lines exactly in this `# aerodeck:key = value` form at the top;
everything after the first non-header line is the body. Scripts run with
`/bin/bash` (3.2). Avoid bash 4+ features.

## Checks

- `bash -n <file>` after editing.
- Workspace names must be unique: the generator refuses to overwrite without `--force`.
- Don't edit `~/Library/Application Support/AeroDeck/lib.sh`. AeroDeck regenerates it on launch.
