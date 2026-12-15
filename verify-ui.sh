#!/bin/zsh
set -eu
cd "${0:a:h}"
app=${1:-build/Derived/Build/Products/Release/PrettyWG.app}
codesign --verify --strict "$app"
/usr/bin/timeout 15 "$app/Contents/MacOS/PrettyWG" --verify-ui
