#!/bin/bash
# 4-server watch dashboard in one tmux window: 3 panes on top, 1 wide pane at bottom.
# Ctrl+C in any pane closes the whole session.
# Usage: watch-servers.sh        start dashboard
#        watch-servers.sh stop   stop it from another terminal

SOCK="watchsrv"
SESSION="watch"

# kubectl panes: section headers + pods + usage (no truncated watch header, -t below)
K8S_CMD='echo "PODS"; kubectl get pods; echo; echo "CPU / MEMORY"; kubectl top pods'
# landing pane: compact table so the long port list does not wrap
# LANDING_CMD='echo "CONTAINERS"; docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Status}}"; echo; echo "LISTENING PORTS"; docker ps --format "{{.Ports}}" | tr "," "\n" | sed "s/^ *//" | grep -v "^:::" | sort -u'
LANDING_CMD='docker ps'
# detailed variant (containers + load + host + ports), kept but unused; to use it, assign it to LANDING_CMD
LANDING_CMD_DETAILED=$(cat <<'EOF'
echo "CONTAINERS"
docker ps --format "table {{.ID}}\t{{.Names}}\t{{.Image}}\t{{.RunningFor}}\t{{.Status}}"
echo
echo "CONTAINER LOAD"
docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.NetIO}}\t{{.PIDs}}"
echo
echo "HOST"
echo "uptime : $(uptime | sed 's/^ *//')"
echo "memory : $(free -h | awk '/Mem:/ {print $3" used / "$2" total, "$7" available"}')"
echo "disk / : $(df -h / | awk 'NR==2 {print $3" used / "$2" total ("$5")"}')"
echo "conns  : $(ss -tn state established 2>/dev/null | tail -n +2 | wc -l) established TCP"
echo
echo "PORTS (published)"
docker ps --format "{{.Ports}}" | tr "," "\n" | sed -E "s/^ *//; /^:::/d; s/^0\.0\.0\.0://; s#->.*##" | sort -un | paste -sd" " -
EOF
)

TOP_HOSTS=(gps-server-a gps-server-b gps-server-c)
BOTTOM_HOST="gps-landing"

T="tmux -L $SOCK"

if ! command -v tmux >/dev/null 2>&1; then
  echo "❌ tmux not installed. Run: brew install tmux"
  exit 1
fi

if [ "$1" = "stop" ]; then
  $T kill-session -t $SESSION 2>/dev/null && echo "🛑 stopped" || echo "nothing running"
  exit 0
fi

$T kill-session -t $SESSION 2>/dev/null

# old version (kept for reference):
# remote() { # host, command
#   echo "ssh -t $1 'watch -n2 \"$2\"'"
# }

# host, command -> shell-safe ssh line. printf %q escapes the command for the remote
# shell, then again for the local tmux shell, so nested quotes/pipes survive.
remote() {
  local inner
  inner="watch -t -n2 $(printf '%q' "$2")"
  echo "ssh -t $1 $(printf '%q' "$inner")"
}

# top row
$T new-session -d -s $SESSION -n watch "$(remote "${TOP_HOSTS[0]}" "$K8S_CMD")"
$T split-window -h -t $SESSION "$(remote "${TOP_HOSTS[1]}" "$K8S_CMD")"
$T split-window -h -t $SESSION "$(remote "${TOP_HOSTS[2]}" "$K8S_CMD")"
$T select-layout -t $SESSION even-horizontal
# bottom full-width pane
$T split-window -v -f -t $SESSION "$(remote "$BOTTOM_HOST" "$LANDING_CMD")"

# ---------- look & feel ----------
# pane titles
$T select-pane -t $SESSION:0.0 -T "${TOP_HOSTS[0]}"
$T select-pane -t $SESSION:0.1 -T "${TOP_HOSTS[1]}"
$T select-pane -t $SESSION:0.2 -T "${TOP_HOSTS[2]}"
$T select-pane -t $SESSION:0.3 -T "$BOTTOM_HOST"

$T set-option -t $SESSION pane-border-status top
$T set-option -t $SESSION pane-border-lines heavy
$T set-option -t $SESSION pane-border-style "fg=colour238"
$T set-option -t $SESSION pane-active-border-style "fg=colour114"
$T set-option -t $SESSION pane-border-format \
  "#{?pane_active,#[fg=colour114 bold],#[fg=colour245]} ● #{pane_title} #[default]"

# status bar
$T set-option -t $SESSION status-interval 1
$T set-option -t $SESSION status-style "bg=colour235,fg=colour250"
$T set-option -t $SESSION status-left-length 40
$T set-option -t $SESSION status-left "#[bg=colour114,fg=colour235,bold]  FLEETTRACK WATCH #[default] "
$T set-option -t $SESSION window-status-format ""
$T set-option -t $SESSION window-status-current-format ""
$T set-option -t $SESSION status-right-length 80
$T set-option -t $SESSION status-right "#[fg=colour245]Ctrl+C quit  │  click pane to focus  │ #[fg=colour114,bold]%a %d %b  %H:%M:%S "

$T set-option -t $SESSION mouse on
# Ctrl+C anywhere kills the whole dashboard (only on this private socket)
$T bind-key -n C-c kill-session -t $SESSION

# NOATTACH=1 is for testing only
[ -n "$NOATTACH" ] || $T attach -t $SESSION
