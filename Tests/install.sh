#!/bin/sh
# Runs install.sh in a temporary home with a fake compiler and launchctl.
set -eu
cd "$(dirname "$0")/.."
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
mkdir -p "$home/bin" "$home/.config/claude-usage-bar"
printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && : > "$2"; shift; done\n' > "$home/bin/swiftc"
printf '#!/bin/sh\nexit 0\n' > "$home/bin/launchctl"
chmod +x "$home/bin/swiftc" "$home/bin/launchctl"
settings="$home/.config/claude-usage-bar/settings"

# check NAME "OLD SETTINGS" "EXPECTED SETTINGS" [install.sh options]
check() {
  name=$1; expected=$3
  printf "$2" > "$settings"
  shift 3
  HOME="$home" PATH="$home/bin:$PATH" ./install.sh "$@" </dev/null >/dev/null 2>&1 || true
  if [ "$(cat "$settings")" = "$(printf "$expected")" ]; then echo "ok   $name"; else
    echo "FAIL $name"; cat "$settings"; exit 1
  fi
}
check "installs defaults" '' 'bar = dotted\nmodel = off'
check "keeps saved choices" 'bar = line\nmodel = on\n' 'bar = line\nmodel = on'
check "keeps app list" 'apps = a.b\nbar = line\n' 'bar = line\nmodel = off\napps = a.b'
check "replaces indented choices" '  bar = line\n\tmodel\t= on\n' 'bar = blocks\nmodel = off' --bar blocks --model off
check "reads indented choices and comments" '  bar = line # thin\n\tmodel\t= on\n' 'bar = line\nmodel = on'
check "accepts yes" 'model = yes\n' 'bar = dotted\nmodel = on'
check "ignores bad saved values" 'bar = wavy\nmodel = maybe\n' 'bar = dotted\nmodel = off'
check "rejects bad options" 'bar = line\n' 'bar = line' --bar wavy
