import Foundation

/// Herdr terminals in AeroDeck's windows. Closing such a window ends its pane unless an
/// agent runs there; before AeroDeck closes many at once it asks for them to be kept.
enum Herdr {
    static var attachURL: URL { Env.supportDir.appendingPathComponent("herdr-attach.sh") }
    static var keepURL: URL { Env.supportDir.appendingPathComponent("herdr-keep") }

    /// Windows closing within the next 20 seconds (plus `extra`) leave their panes running.
    static func keepPanes(extra: TimeInterval = 0) {
        FileManager.default.createFile(atPath: keepURL.path, contents: Data())
        try? FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(extra)], ofItemAtPath: keepURL.path)
    }

    /// Runs inside the terminal window: herdr-attach.sh <terminal-id> [machine ssh-target]
    static let attachScript = #"""
    #!/bin/bash
    # AeroDeck: one herdr terminal in one window. Regenerated on every app launch.
    export PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.cargo/bin"
    mode=attach
    if [ "$1" = reap ]; then mode=reap; shift; fi
    tid="$1" machine="${2:-}" target="${3:-}"
    herdr=(herdr)
    [ -n "$machine" ] && herdr+=(--machine "$machine")

    if [ "$mode" = reap ]; then   # the window was closed
      sleep 1
      keep="$(dirname "$0")/herdr-keep"
      [ -f "$keep" ] && [ "$(stat -f %m "$keep")" -gt "$(($(date +%s) - 20))" ] && exit 0
      # Anything unclear (herdr unreachable, an agent, the last pane) keeps the pane.
      pane="$("${herdr[@]}" pane list 2>/dev/null | jq -r --arg t "$tid" '
        .result.panes as $all | $all[] | select(.terminal_id == $t and .agent == null)
        | .workspace_id as $w | select([$all[] | select(.workspace_id == $w)] | length > 1)
        | .pane_id')"
      [ -n "$pane" ] && "${herdr[@]}" pane close "$pane" >/dev/null 2>&1
      exit 0
    fi

    # HUP means the window is closing. A dropped connection or detach doesn't send it.
    trap 'nohup /bin/bash "$0" reap "$tid" "$machine" "$target" >/dev/null 2>&1 & exit 0' HUP
    if [ -n "$target" ]; then
      ssh -t "$target" "exec \$SHELL -lic 'herdr terminal attach $tid'"
    else
      herdr terminal attach "$tid"
    fi
    trap - HUP
    exec "${SHELL:-/bin/zsh}" -l
    """#
}
