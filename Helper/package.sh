#!/bin/zsh
set -eu
set -o pipefail
app=$1
dst=$app/Contents/Resources/Control
mkdir -p "$dst"
swiftc -O -module-cache-path build/cache -D HELPER WGBar/{Core,Files,Service,Bridge}.swift Helper/main.swift -o "$dst/control"
codesign --force --sign - --options runtime "$dst/control"
"$dst/control" --check
for tool in bash wg wireguard-go; do
 /bin/cp -fL /opt/homebrew/bin/$tool "$dst/$tool"
done
# The persistent daemon owns the route monitor. Do not make wg-quick wait for it.
sed -E 's/^[[:space:]]*detect_launchd$/  unset LAUNCHED_BY_LAUNCHD/' /opt/homebrew/bin/wg-quick > "$dst/wg-quick"
chmod 755 "$dst/bash" "$dst/wg-quick"
for dep in /opt/homebrew/opt/{readline/lib/lib{history,readline}.8,ncurses/lib/libncursesw.6,gettext/lib/libintl.8}.dylib; do
 /bin/cp -fL "$dep" "$dst/${dep:t}"
 install_name_tool -change "$dep" "@loader_path/${dep:t}" "$dst/bash"
done
codesign --force --sign - "$dst/bash"
for f in "$dst"/{bash,wg,wireguard-go,control,*.dylib}; do
 otool -L "$f" | awk -v file="$f" 'NR==1 || (NR==2 && file~/dylib$/) {next}
 $1 !~ /^\/(usr\/lib|System\/Library)\// && $1 !~ /^@loader_path\/lib[a-z0-9.]+\.dylib$/ {print "Unexpected dependency:",$1;exit 1}'

done
"$dst/bash" --noprofile --norc "$dst/wg-quick" --help >/dev/null 2>&1
codesign --force --sign - --options runtime "$app"
