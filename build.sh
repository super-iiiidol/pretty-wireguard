#!/bin/zsh
set -eu
cd "${0:a:h}"
xcodebuild -quiet -project WGBar.xcodeproj -scheme WGBar -destination "platform=macOS,arch=arm64" -configuration Release -derivedDataPath "$PWD/build/Derived" build
app=build/Derived/Build/Products/Release/WGBar.app
/bin/zsh Helper/package.sh "$app"
codesign --verify --strict "$app"
if [[ ${1:-} == --install ]]; then
 mkdir -p "$HOME/Applications"
 dest="$HOME/Applications/WGBar.app"
 if [[ -e "$dest" ]]; then
   echo "目标已存在，请退出 WGBar 并移走旧版本后再安装。"
   exit 1
 fi
 ditto "$app" "$dest"
 codesign --verify --strict "$dest"
 echo "$dest"
fi
