#!/bin/zsh
set -eu
cd "${0:a:h}"
mkdir -p build
swiftc -module-cache-path build/cache WGBar/{Core,Files,Service,Bridge}.swift Tests/main.swift -o build/tests
build/tests
swiftc -module-cache-path build/cache WGBar/{Core,Bridge}.swift Tests/IPC/main.swift -o build/ipc
codesign --force --sign - --options runtime build/ipc
build/ipc
