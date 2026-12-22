#!/bin/sh
# Builds the Claude usage bar and starts it now and at every login.
#   ./install.sh                         ask for your choices, then install or update
#   ./install.sh --bar STYLE --model on  install without questions
#   ./install.sh uninstall               remove it
# STYLE is dotted, solid, blocks, line or none. --model is on or off.
set -eu
cd "$(dirname "$0")"
label=local.claude-usage-bar
dir="$HOME/Library/Application Support/claude-usage-bar"
bin="$dir/claude-usage-bar"
plist="$HOME/Library/LaunchAgents/$label.plist"
settings="$HOME/.config/claude-usage-bar/settings"
domain="gui/$(id -u)"

if [ "${1:-}" = uninstall ]; then
  launchctl bootout "$domain/$label" 2>/dev/null || true
  rm -f "$plist" "$bin" "$settings"
  rmdir "$dir" "$(dirname "$settings")" 2>/dev/null || true
  echo "Removed."
  exit 0
fi

# step MESSAGE COMMAND... runs the command behind a spinner with the elapsed time,
# then shows whatever it printed. Without a terminal it prints only the message.
job=
log=
cleanup() {
  [ -z "$job" ] || kill "$job" 2>/dev/null || true
  [ -z "$log" ] || rm -f "$log"
}
trap cleanup EXIT
trap 'echo; exit 130' INT
trap 'exit 143' TERM
step() {
  message=$1
  shift
  log=$(mktemp)
  start=$(date +%s)
  "$@" >"$log" 2>&1 &
  job=$!
  if [ -t 1 ]; then
    while kill -0 "$job" 2>/dev/null; do
      for frame in ⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏; do
        kill -0 "$job" 2>/dev/null || break
        printf '\r\033[K%s %s %ss' "$frame" "$message" "$(($(date +%s) - start))"
        sleep 0.1
      done
    done
  else
    echo "$message"
  fi
  status=0
  wait "$job" || status=$?
  job=
  if [ -t 1 ]; then
    mark=✓
    [ "$status" -eq 0 ] || mark=✗
    printf '\r\033[K%s %s %ss\n' "$mark" "$message" "$(($(date +%s) - start))"
  fi
  cat "$log" >&2
  rm -f "$log"
  log=
  return "$status"
}

# Reads and drops lines by the same rules as Settings.swift: spaces and tabs around a name don't matter.
s='[[:space:]]*'
saved() { sed -nE "s/^$s$1$s=$s([a-z]*).*/\1/p" "$settings" 2>/dev/null | tail -1; }
bar=$(saved bar)
model=$(saved model)
case "$bar" in dotted|solid|blocks|line|none) ;; *) bar= ;; esac
case "$model" in on|yes|true) model=on ;; *) model=off ;; esac
ask=yes
while [ $# -gt 0 ]; do
  case "$1" in
    --bar) bar=${2:-} ;;
    --model) model=${2:-} ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  [ $# -ge 2 ] || { echo "$1 needs a value" >&2; exit 2; }
  ask=no
  shift 2
done
bar=${bar:-dotted}

if [ "$ask" = yes ] && [ -t 0 ]; then
  cat <<'MENU'
How should the bars look?
  1) dotted   Week ████░░░░░░░░ 32%
  2) solid    Week ████▒▒▒▒▒▒▒▒ 32%   (smooth, faint background)
  3) blocks   Week ■■■□□□□□□□ 32%
  4) line     Week ━━━━──────── 32%
  5) none     Week 32%
MENU
  while :; do
    printf 'Choose 1-5 [%s]: ' "$bar"
    read -r answer || answer=
    case "$answer" in
      '') break ;;
      1|dotted) bar=dotted; break ;;
      2|solid) bar=solid; break ;;
      3|blocks) bar=blocks; break ;;
      4|line) bar=line; break ;;
      5|none) bar=none; break ;;
    esac
  done
  while :; do
    printf 'Show the model used in the focused pane, such as "Opus 5.6"? on/off [%s]: ' "$model"
    read -r answer || answer=
    case "$answer" in
      '') break ;;
      on|y|yes) model=on; break ;;
      off|n|no) model=off; break ;;
    esac
  done
fi
case "$bar" in dotted|solid|blocks|line|none) ;; *) echo "Unknown bar style: $bar" >&2; exit 2 ;; esac
case "$model" in on|off) ;; *) echo "--model must be on or off" >&2; exit 2 ;; esac

mkdir -p "$dir" "$(dirname "$plist")" "$(dirname "$settings")"
step "Building the app (this can take a minute)..." swiftc -O -o "$bin.new" Sources/*.swift

# Keep anything else the user wrote in the file, such as apps.
{
  echo "bar = $bar"
  echo "model = $model"
  grep -vE "^$s(bar|model)$s=" "$settings" 2>/dev/null || true
} > "$settings.new"
mv "$settings.new" "$settings"

launchctl bootout "$domain/$label" 2>/dev/null || true
mv "$bin.new" "$bin"
cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$bin</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict>
</plist>
PLIST
plutil -lint "$plist" >/dev/null
# bootout finishes in the background, so the first try can be too early.
start_app() {
  for try in 1 2 3 4 5; do
    launchctl bootstrap "$domain" "$plist" 2>/dev/null && return 0
    sleep 1
  done
  echo "Could not start the login item $label"
  return 1
}
step "Starting the usage bar..." start_app
echo "Installed with bar = $bar, model = $model. Run ./install.sh again to change them."
