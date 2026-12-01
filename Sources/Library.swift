import Foundation

/// The bash helper library sourced before every workspace script.
/// Rewritten on each app launch to ~/Library/Application Support/AeroDeck/lib.sh.
/// Written for macOS's stock bash 3.2.
enum Library {
    static func install() {
        try? FileManager.default.createDirectory(at: Env.supportDir, withIntermediateDirectories: true)
        try? source.write(to: Env.libURL, atomically: true, encoding: .utf8)
        try? Herdr.attachScript.write(to: Herdr.attachURL, atomically: true, encoding: .utf8)
    }

    static let source = #"""
    #!/usr/bin/env bash
    # AeroDeck helper library. Regenerated on every app launch - don't edit.
    AD_GHOSTTY_BUNDLE="com.mitchellh.ghostty"
    AD_OBSIDIAN_BUNDLE="md.obsidian"

    aero() { "${AERODECK_AEROSPACE:-aerospace}" "$@"; }
    ad_log() { printf '[aerodeck] %s\n' "$*"; }

    # Switch AeroSpace to the workspace (no-op if already there, so
    # auto-back-and-forth doesn't bounce you away).
    ad_focus() {
      local ws="${1:-$AERODECK_WORKSPACE}"
      [ -z "$ws" ] && return 0
      if [ "$(aero list-workspaces --focused 2>/dev/null)" != "$ws" ]; then
        aero workspace "$ws"
      fi
    }

    # Accept an app name ("Safari", "ChatGPT") or a bundle id ("com.apple.Safari").
    ad_bundle() {
      case "$1" in
        *" "*|"") ;;
        *.*) echo "$1"; return 0 ;;
      esac
      local id
      id="$(osascript -e "id of application \"$1\"" 2>/dev/null)"
      if [ -z "$id" ]; then
        ad_log "can't find an app named \"$1\"" >&2
        return 1
      fi
      echo "$id"
    }

    # Sorted window ids belonging to a bundle id.
    ad__ids() {
      aero list-windows --all --format '%{window-id}|%{app-bundle-id}' 2>/dev/null \
        | awk -F'|' -v b="$1" '$2==b {print $1}' | sort
    }

    ad_move_window() { # <window-id> [workspace]
      local ws="${2:-$AERODECK_WORKSPACE}"
      [ -z "$ws" ] && return 0
      aero move-node-to-workspace --window-id "$1" "$ws"
    }

    # Wait for a window of <bundle> that wasn't in <before>; move it here.
    ad__adopt() {
      local bundle="$1" before="$2" timeout="${3:-10}" i=0 new
      while [ "$i" -lt $((timeout * 10)) ]; do
        new="$(comm -13 <(printf '%s\n' "$before") <(ad__ids "$bundle") | grep -v '^$' | head -n1)"
        if [ -n "$new" ]; then
          ad_move_window "$new"
          ad_focus
          aero focus --window-id "$new" 2>/dev/null
          echo "$new"
          return 0
        fi
        sleep 0.1
        i=$((i + 1))
      done
      ad_log "no new window from $bundle within ${timeout}s" >&2
      return 1
    }

    # New Ghostty window on this workspace.
    #   ad_ghostty                       -> in $AERODECK_DIR
    #   ad_ghostty ~/code/app            -> in that folder
    #   ad_ghostty ~/code/app "npm run dev"  -> runs a command, keeps the shell after
    ad_ghostty() {
      local dir="${1:-${AERODECK_DIR:-$HOME}}" cmd="${2:-}"
      dir="${dir/#\~/$HOME}"
      local sh="${SHELL:-/bin/zsh}" before
      before="$(ad__ids "$AD_GHOSTTY_BUNDLE")"
      local args=("--working-directory=$dir")
      if [ -n "$cmd" ]; then
        args+=("-e" "$sh" "-lic" "$cmd; exec $sh -l")
      fi
      open -na "${AERODECK_GHOSTTY_APP:-Ghostty}" --args "${args[@]}" || return 1
      ad__adopt "$AD_GHOSTTY_BUNDLE" "$before" 15 >/dev/null
    }

    # True if this Mac matches <name> (case-insensitive substring of
    # LocalHostName, ComputerName or hostname): ad_is_host studio
    ad_is_host() {
      local want names
      want="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
      names="$(scutil --get LocalHostName 2>/dev/null) $(scutil --get ComputerName 2>/dev/null) $(hostname -s 2>/dev/null)"
      names="$(printf '%s' "$names" | tr '[:upper:]' '[:lower:]')"
      case "$names" in *"$want"*) return 0 ;; *) return 1 ;; esac
    }

    # Ghostty window SSH'd into <host>, cd'd to <dir>, optionally running a
    # command (the remote shell stays open afterwards):
    #   ad_ssh studio ~/projects/app claude
    ad_ssh() { # <host> <remote dir> [remote command]
      local host="$1" rdir="${2:-~}" rcmd="${3:-}" remote
      rdir="${rdir/#\~/\$HOME}"          # let the remote side expand ~
      if [ -n "$rcmd" ]; then   # login shell so the remote PATH (claude, brew…) is set
        remote="cd \"$rdir\" && exec \$SHELL -lic '$rcmd; exec \$SHELL -l'"
      else
        remote="cd \"$rdir\" && exec \$SHELL -l"
      fi
      ad_ghostty "$HOME" "ssh -t $host $(printf '%q' "$remote")"
    }

    # Ghostty window running Claude Code: ad_claude [dir] [claude args...]
    ad_claude() {
      local dir="${1:-${AERODECK_DIR:-$HOME}}"
      [ $# -gt 0 ] && shift
      ad_ghostty "$dir" "claude $*"
    }

    # Sets AD_HERDR (command), AD_HERDR_MACHINE, AD_HERDR_TARGET (ssh) and
    # AD_HERDR_ID for a herdr workspace named without any "[n] " prefix.
    ad__herdr_find() { # <name> [saved machine]
      local name="$1"
      AD_HERDR_MACHINE="${2:-}" AD_HERDR_TARGET="" AD_HERDR_ID="" AD_HERDR=(herdr)
      [ -z "$name" ] && { ad_log "no herdr workspace given" >&2; return 1; }
      if [ -n "$AD_HERDR_MACHINE" ]; then
        AD_HERDR+=(--machine "$AD_HERDR_MACHINE")
        AD_HERDR_TARGET="$(herdr machine list --json 2>/dev/null \
          | jq -r --arg m "$AD_HERDR_MACHINE" 'first(.[] | select(.label == $m or .id == $m) | .target) // empty')"
        [ -z "$AD_HERDR_TARGET" ] && { ad_log "no saved herdr machine \"$AD_HERDR_MACHINE\"" >&2; return 1; }
      fi
      AD_HERDR_ID="$("${AD_HERDR[@]}" workspace list 2>/dev/null | jq -r --arg l "$name" \
        'first(.result.workspaces[] | select((.label | sub("^\\[[0-9]+\\] "; "")) == $l) | .workspace_id) // empty')"
      [ -n "$AD_HERDR_ID" ] && return 0
      ad_log "no herdr workspace \"$name\" on ${AD_HERDR_MACHINE:-this Mac} (is herdr running?)" >&2
      return 1
    }

    # Ghostty window on this workspace showing one terminal of the found herdr workspace.
    ad__herdr_window() { # <terminal-id>
      case "$1" in ""|*[!A-Za-z0-9_-]*) return 1 ;; esac   # it goes into a command line
      local before
      before="$(ad__ids "$AD_GHOSTTY_BUNDLE")"
      open -na "${AERODECK_GHOSTTY_APP:-Ghostty}" --args "--working-directory=${AERODECK_DIR:-$HOME}" \
        -e /bin/bash "$(dirname "$AERODECK_LIB")/herdr-attach.sh" "$1" "$AD_HERDR_MACHINE" "$AD_HERDR_TARGET" || return 1
      ad__adopt "$AD_GHOSTTY_BUNDLE" "$before" 15 >/dev/null
    }

    # One Ghostty window per terminal of a herdr workspace, tiled. Each is attached
    # directly: no herdr sidebar, nothing from other workspaces. Closing a window
    # ends its pane, unless an agent runs there or it is the last one.
    #   ad_herdr                      the workspace's own (# aerodeck:herdr)
    #   ad_herdr thesis [machine]     by name
    ad_herdr() { # [name] [saved machine]
      local name="${1:-${AERODECK_HERDR:-}}" machine="${2:-}" tid opened=0
      [ $# -eq 0 ] && machine="${AERODECK_HERDR_MACHINE:-}"
      ad__herdr_find "$name" "$machine" || return 1
      for tid in $("${AD_HERDR[@]}" pane list --workspace "$AD_HERDR_ID" 2>/dev/null | jq -r '.result.panes[].terminal_id'); do
        ad__herdr_window "$tid" && opened=$((opened + 1))
      done
      [ "$opened" -eq 0 ] && { ad_log "no terminals opened for herdr workspace \"$name\"" >&2; return 1; }
      ad_log "attached $opened terminal(s) of herdr workspace \"$name\""
      ad_layout tiles
    }

    # A new terminal in the workspace's herdr workspace (a new tab there), shown here.
    ad_herdr_new() {
      ad__herdr_find "${AERODECK_HERDR:-}" "${AERODECK_HERDR_MACHINE:-}" || return 1
      local tid
      tid="$("${AD_HERDR[@]}" tab create --workspace "$AD_HERDR_ID" --no-focus 2>/dev/null \
        | jq -r '.result.root_pane.terminal_id // empty')"
      [ -z "$tid" ] && { ad_log "herdr didn't create a terminal" >&2; return 1; }
      ad__herdr_window "$tid"
    }

    # End the workspace's herdr workspace, agents included.
    ad_herdr_close() {
      ad__herdr_find "${AERODECK_HERDR:-}" "${AERODECK_HERDR_MACHINE:-}" || return 1
      "${AD_HERDR[@]}" workspace close "$AD_HERDR_ID" >/dev/null && ad_log "closed herdr workspace $AERODECK_HERDR"
    }

    # Move every window of an app to this workspace.
    ad_move_all() { # <app name | bundle-id>
      local bundle id
      bundle="$(ad_bundle "$1")" || return 1
      for id in $(ad__ids "$bundle"); do ad_move_window "$id"; done
    }

    # Move windows whose title contains <text>.
    ad_move_title() { # <app name | bundle-id> <text>
      local bundle
      bundle="$(ad_bundle "$1")" || return 1
      aero list-windows --all --format '%{window-id}|%{app-bundle-id}|%{window-title}' 2>/dev/null \
        | awk -F'|' -v b="$bundle" -v t="$2" '$2==b && index($0, t) {print $1}' \
        | while read -r id; do ad_move_window "$id"; done
    }

    # Ask a running app for a NEW window without touching its existing ones.
    # Browsers via AppleScript; everything else by pressing its "New Window"
    # menu item (needs Accessibility), falling back to ⌘N.
    # True if a window of this vault is open. Titles: "<note> - <vault> - Obsidian 1.2.3".
    ad__vault_open() { # <vault> [workspace, else anywhere]
      local where=(--all)
      if [ -n "${2:-}" ]; then where=(--workspace "$2"); fi
      aero list-windows "${where[@]}" --format '%{app-bundle-id}|%{window-title}' 2>/dev/null \
        | V="$1 - Obsidian " B="$AD_OBSIDIAN_BUNDLE" awk '
            index($0, ENVIRON["B"] "|") == 1 {
              t = substr($0, length(ENVIRON["B"]) + 2)
              if (index(t, ENVIRON["V"]) == 1 || index(t, " - " ENVIRON["V"])) found = 1
            }
            END { exit !found }'
    }

    # The workspace's vault on launch: one window here. Windows of it elsewhere stay.
    ad__vault_here() {
      if [ -n "$AERODECK_WORKSPACE" ] && ad__vault_open "$AERODECK_VAULT" "$AERODECK_WORKSPACE"; then return 0; fi
      ad_open "$AD_OBSIDIAN_BUNDLE"
    }

    # Obsidian has no menu item to press (and ⌘N makes a note): ask its own CLI
    # for a window of the workspace's vault, else the active one. It opens here without switching workspace.
    ad__obsidian_window() {
      local cli out
      for cli in {"",$HOME}/Applications/Obsidian.app/Contents/MacOS/obsidian-cli; do
        [ -x "$cli" ] && break
      done
      out="$("$cli" ${AERODECK_VAULT:+"vault=$AERODECK_VAULT"} command id=workspace:new-window 2>&1)"
      case "$out" in
        *Executed:*) return 0 ;;
        *) ad_log "couldn't open an Obsidian window (turn on Settings → General → Advanced → Command line interface in Obsidian): $out" >&2
           return 1 ;;
      esac
    }

    ad__new_window() { # <bundle-id>
      case "$1" in
        "$AD_OBSIDIAN_BUNDLE") ad__obsidian_window; return ;;
        com.apple.Safari|com.apple.SafariTechnologyPreview)
          osascript -e "tell application id \"$1\" to make new document" >/dev/null 2>&1 && return 0 ;;
        com.google.Chrome|com.brave.Browser|com.microsoft.edgemac|company.thebrowser.Browser|org.chromium.Chromium|com.vivaldi.Vivaldi)
          osascript -e "tell application id \"$1\" to make new window" >/dev/null 2>&1 && return 0 ;;
      esac
      local out
      out="$(osascript - "$1" 2>&1 <<'OSA'
    on run argv
      set bid to item 1 of argv
      set names to {"New Window", "New window", "New Safari Window", "New Browser Window", "New Chat Window", "Új ablak"}
      tell application "System Events"
        set procs to (every process whose bundle identifier is bid)
        if procs is {} then return "noproc"
        set p to item 1 of procs
        repeat with mbi in (menu bar items of menu bar 1 of p)
          repeat with n in names
            try
              click menu item (n as text) of menu 1 of mbi
              return "menu"
            end try
          end repeat
        end repeat
      end tell
      tell application id bid to activate
      delay 0.4
      tell application "System Events" to keystroke "n" using command down
      return "keystroke"
    end run
    OSA
    )"
      case "$out" in
        menu|keystroke) return 0 ;;
        *assistive*|*-1719*|*-25211*|*"not allowed"*|*"-1743"*)
          ad_log "AeroDeck needs permission to open new windows: System Settings → Privacy & Security → Accessibility (and Automation) → enable AeroDeck" >&2
          return 1 ;;
        *) ad_log "couldn't open a new window for $1: $out" >&2; return 1 ;;
      esac
    }

    # Open a NEW window of an app on this workspace. Existing windows on other
    # workspaces are left alone.
    #   ad_open Safari      ad_open ChatGPT      ad_open Claude
    #   ad_open "Visual Studio Code" ~/code/app   (extra args go to `open`)
    ad_open() { # <app name | bundle-id> [extra `open` args...]
      local bundle before
      bundle="$(ad_bundle "$1")" || return 1
      shift
      if [ "$bundle" = "$AD_GHOSTTY_BUNDLE" ]; then
        if [ $# -eq 0 ] && [ -n "${AERODECK_HERDR:-}" ]; then ad_herdr_new; return; fi
        ad_ghostty "${1:-}" "${2:-}"
        return
      fi
      # The workspace's vault isn't open anywhere: open the vault itself.
      if [ "$bundle" = "$AD_OBSIDIAN_BUNDLE" ] && [ $# -eq 0 ] && [ -n "${AERODECK_VAULT:-}" ] \
        && ! ad__vault_open "$AERODECK_VAULT"; then
        ad_obsidian "$AERODECK_VAULT"
        return
      fi
      before="$(ad__ids "$bundle")"
      if [ -z "$before" ] || [ $# -gt 0 ]; then
        open -b "$bundle" "$@" || return 1        # not running / no windows / opening a file
      else
        ad__new_window "$bundle" || return 1
      fi
      ad__adopt "$bundle" "$before" "${AD_TIMEOUT:-10}" >/dev/null
    }

    # Old behaviour: bring an app here, moving its existing windows if it
    # doesn't open a new one.
    ad_bring() { # <app name | bundle-id>
      local bundle before
      bundle="$(ad_bundle "$1")" || return 1
      before="$(ad__ids "$bundle")"
      open -b "$bundle" || return 1
      AD_QUIET=1 ad__adopt "$bundle" "$before" 3 >/dev/null 2>&1 || ad_move_all "$bundle"
    }

    # App that opens a URL (claude:// → Claude, codex:// → ChatGPT, …).
    # When that is AeroDeck itself (default browser), the app it forwards to.
    ad__url_handler() {
      local id
      id="$(osascript -l JavaScript -e 'ObjC.import("AppKit"); function run(a){ var u = $.NSWorkspace.sharedWorkspace.URLForApplicationToOpenURL($.NSURL.URLWithString(a[0])); if (!u || u.isNil()) return ""; return ObjC.unwrap($.NSBundle.bundleWithURL(u).bundleIdentifier); }' "$1" 2>/dev/null)"
      if [ "$id" = "dev.aerodeck.AeroDeck" ]; then id="${AERODECK_LINK_APP:-com.apple.Safari}"; fi
      printf '%s\n' "$id"
    }

    # Open a deep link in its app and bring that app's window here.
    # Single-window apps reuse their window, so it moves to this workspace.
    #   ad_link claude://claude.ai/new        ad_link "codex://new?prompt=Hi"
    ad_link() { # <url> [app]
      local url="$1" bundle before id
      if [ -n "${2:-}" ]; then bundle="$(ad_bundle "$2")" || return 1; else bundle="$(ad__url_handler "$url")"; fi
      before="$(ad__ids "$bundle")"
      case "$url" in
        http:*|https:*) open -b "$bundle" "$url" || return 1 ;;   # not back through AeroDeck
        *) open "$url" || return 1 ;;
      esac
      [ -z "$bundle" ] && return 0
      ad__adopt "$bundle" "$before" 4 >/dev/null 2>&1 && return 0
      sleep 0.5
      id="$(aero list-windows --focused --format '%{window-id}|%{app-bundle-id}' 2>/dev/null | awk -F'|' -v b="$bundle" '$2==b {print $1}')"
      if [ -n "$id" ]; then
        ad_move_window "$id" >/dev/null 2>&1
        ad_focus
        aero focus --window-id "$id" 2>/dev/null
      else
        ad_move_all "$bundle" >/dev/null 2>&1
        ad_focus
      fi
    }

    ad_urlencode() {
      local s="$1" out="" c i
      for ((i = 0; i < ${#s}; i++)); do
        c="${s:i:1}"
        case "$c" in
          [a-zA-Z0-9.~_-]) out+="$c" ;;
          *) out+="$(printf '%%%02X' "'$c")" ;;
        esac
      done
      printf '%s' "$out"
    }

    # Open an Obsidian vault (optionally a note) on this workspace.
    ad_obsidian() { # <vault> [file]
      local vault="$1" file="${2:-}" url before
      url="obsidian://open?vault=$(ad_urlencode "$vault")"
      [ -n "$file" ] && url="$url&file=$(ad_urlencode "$file")"
      before="$(ad__ids "$AD_OBSIDIAN_BUNDLE")"
      open "$url" || return 1
      if ! ad__adopt "$AD_OBSIDIAN_BUNDLE" "$before" 6 >/dev/null; then
        sleep 0.5
        ad_move_title "$AD_OBSIDIAN_BUNDLE" "$vault"
      fi
    }

    # Safari window ids on this workspace (newest last).
    ad__ws_ids() { # <bundle-id> [workspace]
      local ws="${2:-$AERODECK_WORKSPACE}"
      if [ -z "$ws" ]; then ws="$(aero list-workspaces --focused 2>/dev/null)"; fi
      aero list-windows --workspace "$ws" --format '%{window-id}|%{app-bundle-id}' 2>/dev/null \
        | awk -F'|' -v b="$1" '$2==b {print $1}'
    }

    # New Safari tab on THIS workspace: in the Safari window already here, or a
    # new Safari window if there isn't one. Never touches windows elsewhere.
    #   ad_safari                     ad_safari https://github.com
    ad_safari() { # [url]
      local url="${1:-}" bundle="com.apple.Safari" wid props="" before
      # Percent-encode what could end the AppleScript string.
      local safe="${url//\\/%5C}"
      [ -n "$url" ] && props=" with properties {URL:\"${safe//\"/%22}\"}"
      wid="$(ad__ws_ids "$bundle" | tail -n1)"
      if [ -n "$wid" ]; then
        if osascript -e "tell application id \"$bundle\"
            set w to first window whose id is $wid
            set current tab of w to (make new tab at end of tabs of w$props)
          end tell" >/dev/null 2>&1; then
          ad_focus
          aero focus --window-id "$wid" 2>/dev/null
          return 0
        fi
        ad_log "couldn't add a tab to Safari window $wid; opening a new window" >&2
      fi
      before="$(ad__ids "$bundle")"
      if [ -z "$before" ]; then
        if [ -n "$url" ]; then open -b "$bundle" "$url"; else open -b "$bundle"; fi
      else
        osascript -e "tell application id \"$bundle\" to make new document$props" >/dev/null 2>&1 \
          || { ad_log "Safari didn't open a window (allow AeroDeck under Privacy & Security → Automation)" >&2; return 1; }
      fi
      ad__adopt "$bundle" "$before" "${AD_TIMEOUT:-10}" >/dev/null || return 2
    }

    # Open a URL on this workspace. With Safari as the default browser it uses
    # ad_safari (tab here / new window here); other browsers get `open`.
    ad_url() { # <url>
      local handler
      handler="$(ad__url_handler "$1")"
      case "$handler" in
        com.apple.Safari) ad_safari "$1" ;;
        "") open "$1" ;;
        *) open -b "$handler" "$1" ;;
      esac
    }

    ad_layout() { aero layout "$@"; }
    """#
}
