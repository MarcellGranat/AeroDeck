<p align="center">
  <img src="Resources/AppIcon.iconset/icon_256x256.png" width="128" alt="AeroDeck icon">
</p>

<h1 align="center">AeroDeck</h1>

<p align="center">
  Open a whole project setup with one shortcut.<br>
  A small native macOS app for <a href="https://github.com/nikitabobko/AeroSpace">AeroSpace</a>.
</p>

## What it does

Each **workspace** is a short bash script: the terminals, Claude Code sessions, Obsidian
vaults and apps that belong together. Launch it and AeroDeck picks an AeroSpace workspace,
switches there and opens everything.

- **Launcher** from anywhere (`⌃⌥Space`): open, jump to or close any workspace.
- **Fixed and template workspaces:** one instance of a project, or as many as you like.
- **Existing windows:** asks what to do with windows already on the target workspace.
- **Closes gaps** (optional): when a numbered workspace empties, later ones move down.
- **Focus outline** (optional): a colored border around the focused window; set color and
  width in **Settings → General**. No extra permission needed.
- **Plain files:** edit in the app or in any editor, and keep them in your dotfiles.
- **Agent skill:** let your coding agent create workspaces for you.

Website source: [`docs/`](docs/index.html).

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/MarcellGranat/AeroDeck/main/install.sh | bash
```

This downloads the source, builds it on your Mac, copies AeroDeck to `/Applications` and
launches it. Run it again to update.

You need:

- macOS 13 or newer
- Xcode or the Command Line Tools (`xcode-select --install`)
- [AeroSpace](https://github.com/nikitabobko/AeroSpace)
- [Ghostty](https://ghostty.org) for the terminal helpers and window titles ([limitations](#window-titles-in-the-launcher)); Obsidian and Claude Code only if your scripts use them

### After installing

1. Add this to `~/.aerospace.toml` so AeroSpace doesn't tile AeroDeck's own windows, then run
   `aerospace reload-config`:

   ```toml
   [[on-window-detected]]
   if.app-id = 'dev.aerodeck.AeroDeck'
   run = 'layout floating'
   ```
2. Allow Accessibility in **Settings → Integrations → Permissions**.
3. Optional: install the agent skill in **Settings → Integrations → Agent skill**.

### From a clone

```bash
./build.sh              # build/AeroDeck.app
./build.sh --install    # also copy to /Applications and launch
```

### Uninstall

Quit AeroDeck and delete `/Applications/AeroDeck.app`. Your workspaces stay in
`~/.config/aerodeck/`; helper files are in `~/Library/Application Support/AeroDeck/`.

## Agent skill

[`skills/aerodeck-workspace`](skills/aerodeck-workspace/SKILL.md) ships inside the app.
Install it from Settings for Claude Code (`~/.claude/skills`) or for Codex and other agents
(`~/.agents/skills`), then ask your agent to "add this project to AeroDeck".

## Using it

| | |
|---|---|
| `⌃⌥Space` (anywhere) | Launcher, starting on the current workspace: `↩` open (see below), `⌥↩` reopen in place, `⌘↩`/`⌘S`/`⌘O` new Ghostty/Safari/Obsidian window there, `⌘E` edit |
| `⌃⌥↩` / `⌃⌥B` / `⌃⌥O` (anywhere) | New Ghostty / Safari / Obsidian window on the focused AeroSpace workspace |
| Per-workspace shortcut | Launch that workspace from anywhere |
| `⌃⌥W` (anywhere) | Close windows: pick windows on the focused workspace (Tab = all workspaces); `↩` close, `⌘↩` quit their apps |
| Launcher `⌘W` / `⌥⌘W` | Close workspace: same picker, all its windows preselected |
| `⌘R` / `⌘T` / `⌘N` | Launch / Ghostty / new workspace (main window) |

All shortcuts can be changed in Settings. Turn off **Settings → General → Show in Dock** to keep AeroDeck in the menu bar only. Settings (appearance, Dock/menu bar, shortcuts, paths) are
saved in UserDefaults; workspaces are files in `~/.config/aerodeck/workspaces/`
(changeable, and live-reloaded when you edit them in another editor).

## Fixed workspaces and templates

Each workspace is **Fixed** (default) or **Template**, set with *Type* in the editor
(`# aerodeck:template = true`).

- **Fixed:** open only once. `↩` goes to it; `⌥↩` (or Launch) closes the windows on its
  AeroSpace workspace and reopens it there, without asking.
- **Template:** every `↩` or shortcut opens another one. The launcher lists a row that opens a
  new one and a row for each open instance (`↩` goes there, `⌥↩` reopens that one).

Open rows have an `✕` button that does the same as `⌘W`.

The launcher lists what is open first, in AeroSpace workspace order, then the fixed
workspaces that are closed, and the templates waiting to be opened last. While you
search, the closest name or workspace match comes first.

## Archiving

Archive a workspace with the box button in the editor, or by right-clicking it in the sidebar
(`# aerodeck:archived = true`). It disappears from the launcher, even while it is open, and moves
to **Archived** in the sidebar. Its shortcut and menu bar entry keep working.

## Window titles in the launcher

An open row shows the title of the Ghostty window on its AeroSpace workspace, and typing part
of that title finds it. Every open row is tagged **Open**. An open copy of a template is named after that title
(without a title it keeps the workspace name); the row that opens a new one is tagged **Template**. With herdr this tells you which herdr workspace
each copy is showing.

**Limitations**

- Titles are read from **Ghostty only**. With another terminal the rows work as usual, just
  without a title.
- AeroDeck doesn't ask herdr or any other program: it shows whatever the window is called. A
  fixed `title` in your Ghostty config, or a program that sets no title, leaves nothing useful.
- Titles are read when the launcher opens.
- `ad_ghostty`, `ad_claude` and `ad_ssh` also need Ghostty. For another terminal, use
  `ad_open <app>` in your scripts.

## Links on the current workspace

Optional. In **Settings → Integrations → Links**, make AeroDeck the default browser and pick the
app to forward links to. With Safari (the default), a link clicked in another app opens on the
focused AeroSpace workspace: a new tab in its Safari window, or a new Safari window there. Other
browsers get the link unchanged. **Stop** makes the forward app the default browser again.

## Herdr workspaces

Give a workspace a **Herdr workspace** in the editor (`# aerodeck:herdr = thesis`, plus
`# aerodeck:herdr_machine = m1` for a saved machine) and launching it opens one Ghostty window for
each of its terminals, tiled. They are attached with `herdr terminal attach`, so there is no sidebar
and nothing from other workspaces. Panes created later in herdr get a window at the next launch.
Needs `jq`.

AeroDeck's menu bar item lists the AeroSpace workspaces in use, each with the icon of the workspace
open there and the focused one outlined (in
place of its icon; turn off in **Settings → General**). Herdr-linked ones are coloured by agent
status: red blocked, yellow working, cyan done, grey idle or unknown. This Mac is checked every
4 seconds, remote machines every 30 or less often when they are slow. Don't remove AeroSpace's
own menu bar item to avoid the duplicate: AeroSpace quits when its icon is removed.

- A new terminal from AeroDeck (`⌃⌥↩`, `⌘↩` in the launcher) is a new tab in that herdr workspace.
- Closing one of these windows ends its pane. It stays if an agent runs there or it is the last pane.
- Closing the whole workspace, relaunching, quitting apps or shutting down keeps every pane. **Close
  Workspace** has an unticked box to close the herdr workspace too, agents included.

## Which AeroSpace workspace

The **Workspace** field decides where a workspace opens:

| Field | Opens on |
|---|---|
| *(empty)* | the first empty AeroSpace workspace at launch time (1–4 busy → 5) |
| `1` | always workspace 1 |
| `2,3,4` | the first of those that's empty (all busy → 2, and the “has windows” rule applies) |

## Closing gaps

Turn on **Settings → General → Close gaps between workspaces** (off by default) and when a
numbered AeroSpace workspace becomes empty, later ones move down: close everything on 2 and
the windows on 3 move to 2, those on 4 to 3. It takes a few seconds, follows you if you were on
a moved workspace, and leaves numbers that are fixed in a workspace script, or assigned to a monitor in AeroSpace's config
(`[workspace-to-monitor-force-assignment]`), alone.

## Windows already on the workspace

When a workspace launches and its AeroSpace workspace already has windows, AeroDeck asks:
**Close them**, **Move them** (to a workspace you pick, or the first empty one), or **Leave them**.
Tick “Remember” or set it per workspace (`# aerodeck:existing = ask|close|move|leave`,
`# aerodeck:move_to = 9`).

Set **Obsidian vault** in the editor (`# aerodeck:vault = Thesis`) to give a workspace its vault, and
tick **Open it on launch** (`# aerodeck:obsidian = true`) to open it with the workspace (if it is already
open elsewhere, that window stays and a second one opens). A new Obsidian
window (`⌃⌥O`, `⌘O` in the launcher, `ad_open Obsidian`) then shows that vault; without one it shows
the vault you used last, on an empty tab. It needs **Settings → General → Advanced → Command line interface** turned on in Obsidian.

`ad_open` needs Accessibility permission (Settings → Integrations → Permissions) to open new windows
in apps like ChatGPT or Claude. Ad-hoc builds change signature, so re-toggle it after rebuilding.

## Workspace script format

```bash
#!/usr/bin/env bash
# aerodeck:name = Thesis
# aerodeck:workspace = T          # or empty, or 2,3,4
# aerodeck:dir = ~/projects/thesis
# aerodeck:hotkey = ctrl+opt+t
# aerodeck:ghostty = true
# aerodeck:icon = book

ad_obsidian "Thesis"
ad_claude "$AERODECK_DIR" --continue
ad_ghostty "$AERODECK_DIR" "npm run dev"
```

Helpers (from `~/Library/Application Support/AeroDeck/lib.sh`, regenerated on launch):

- `ad_ghostty [dir] [cmd]`: new Ghostty window, moved to this workspace
- `ad_claude [dir] [args]`: Ghostty running `claude`
- `ad_obsidian <vault> [file]`: open a vault, move its window here
- `ad_herdr <name> [machine]`: a window for each terminal of a herdr workspace
- `ad_open <app> [args]`: open a **new** window of an app (name or bundle id) on this workspace
- `ad_bring <app>`: bring an app here, moving its existing windows if no new one opens
- `ad_safari [url]`: new Safari tab in the Safari window on this workspace, or a new Safari window here
- `ad_ssh <host> <dir> [cmd]`: Ghostty SSH'd into a host, in a folder
- `ad_is_host <name>`: true if this Mac's name contains name
- `ad_move_all <bundle-id>`, `ad_move_title <bundle-id> <text>`
- `ad_layout …`, `ad_focus [ws]`, `aero …`, `ad_url <url>`, `ad_log <msg>`

Variables: `$AERODECK_NAME`, `$AERODECK_WORKSPACE`, `$AERODECK_DIR`, `$AERODECK_FILE`, `$AERODECK_VAULT`.

### Note on Ghostty
New windows are created with `open -na Ghostty --args --working-directory=…`, which starts a
separate Ghostty process per window (that's the only way on macOS to set the folder and command
for a new window). AeroDeck then finds the new window by id and moves it to the target workspace.

## License

[MIT](LICENSE)
