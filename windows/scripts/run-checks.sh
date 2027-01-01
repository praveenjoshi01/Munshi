#!/bin/bash
# Runs the black-box checks of the Mac repository (praveenjoshi01/Munshi) that are not about macOS
# against the Windows command line: scripts/run-checks.sh <path of the Mac repository>. They use Unix process tools, so run this on Linux, macOS or WSL after
# `npm run build`. The frozen checks themselves are not changed.
set -uo pipefail
mac=$(cd "${1:?Usage: scripts/run-checks.sh <path of the Mac repository>}" && pwd) || exit 1
export mac
cd "$(dirname "$0")/.."
workspace=$(mktemp -d)
trap 'rm -rf "$workspace"' EXIT

# The layout the checks expect, around the built command line.
contents="$workspace/build/Munshi.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/app/out" "$contents/Resources/engine"
cp -r out/main "$contents/Resources/app/out/main"
ln -s "$PWD/node_modules" "$contents/Resources/app/node_modules"
cp -r "$mac/core" "$mac/Resources" "$workspace/"
printf '#!/bin/sh\nexec node "$(dirname "$0")/../Resources/app/out/main/cli.js" "$@"\n' > "$contents/MacOS/Munshi"
printf '#!/bin/sh\nexit 1\n' > "$contents/Resources/engine/llama-server"
chmod +x "$contents/MacOS/Munshi" "$contents/Resources/engine/llama-server"

run() {
    if reason=$(python3 -B "$mac/checks/$1" "$workspace" 2>&1); then echo "pass  $1"
    else echo "FAIL  $1: $(tail -1 <<< "$reason")"; return 1; fi
}
export -f run
export workspace
(cd "$mac/checks" && ls | grep -E '^(06|07|08|09|10|11|12|13|14|15|16|17|18)-.*\.py$') |
    xargs -P 4 -I{} bash -c 'run {}'
