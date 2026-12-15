import CryptoKit
import Darwin
import Foundation

#if HELPER
  let ownerRecord =
    (try? String(contentsOfFile: Bridge.base + "/owner", encoding: .utf8))?.split(whereSeparator: {
      $0.isWhitespace
    }) ?? []
  let ownerUID = ownerRecord.count == 2 ? UInt32(ownerRecord[0]) ?? 0 : 0
  let ownerHash = ownerRecord.count == 2 ? String(ownerRecord[1]) : ""
  let bin = Bridge.base + "/"
  let registry = "/private/var/run/wgbar-\(ownerUID)"
  let staging = Bridge.base + "/work/"
#else
  let staging = "/private/tmp/"
  let bin = "/opt/homebrew/bin/"
  let registry = "/private/var/run/wgbar-\(getuid())"
#endif
func run(_ exe: String, _ args: [String], input: String? = nil) throws -> String {
  let p = Process()
  let out = Pipe()
  let pipe = Pipe()
  p.executableURL = URL(fileURLWithPath: exe)
  p.arguments = args
  p.environment = [
    "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C",
    "HOME": NSHomeDirectory(),
  ]
  p.standardInput = input == nil ? FileHandle.nullDevice : pipe
  p.standardOutput = out
  p.standardError = FileHandle.nullDevice
  try p.run()
  if let input {
    try pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
    try pipe.fileHandleForWriting.close()
  }
  let data = out.fileHandleForReading.readDataToEndOfFile()
  p.waitUntilExit()
  guard p.terminationStatus == 0 else { throw Problem("命令执行失败或权限不足") }
  return String(decoding: data, as: UTF8.self).trim
}

enum Service {
  static func environment() throws -> String {
    guard FileManager.default.isExecutableFile(atPath: "/usr/bin/timeout") else {
      throw Problem("系统缺少 /usr/bin/timeout，请升级 macOS")
    }
    for item in ["wg", "wg-quick", "wireguard-go", "bash"] {
      let resolved = URL(fileURLWithPath: bin + item).resolvingSymlinksInPath().path
      let formula = item.hasPrefix("wg") ? "wireguard-tools" : item
      var metadata = stat()
      guard resolved.hasPrefix("/opt/homebrew/Cellar/" + formula + "/"),
        resolved.hasSuffix("/bin/" + item),
        lstat(resolved, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
        metadata.st_mode & 0o022 == 0, [0, getuid()].contains(metadata.st_uid),
        FileManager.default.isExecutableFile(atPath: bin + item)
      else {
        throw Problem("工具缺失或路径、权限不受信任，请检查 \(bin+item)")
      }
    }
    guard
      try run(bin + "bash", ["--noprofile", "--norc", "-c", "echo $BASH_VERSINFO"]).fits(
        "[5-9]|[1-9][0-9]+")
    else { throw Problem("请安装 Homebrew Bash 5 或更高版本") }
    return try run(bin + "wg", ["--version"]) + "\n"
      + run(bin + "wireguard-go", ["--version"]).components(separatedBy: "\n")[0]
      + "\nHomebrew Bash ≥ 5 · wg-quick 可用"
  }
  // Only validated identifiers, UUIDs, and a digest enter the authorization request.
  static func script(name: String, token: UUID, digest: String, up: Bool) throws -> String {
    try Config.name(name)
    guard digest.fits("[a-f0-9]{64}") else { throw Problem("摘要无效") }
    return """
      set -eu
      export PATH=/usr/bin:/bin:/usr/sbin:/sbin:\(bin)
      cd /
      umask 022
      reg=\(registry)
      name=\(name)
      mode=\(up ? "up":"down")
      src=\(staging)wgbar-\(token.uuidString).conf
      tools=\(bin)
      expected=\(digest)
      """ + "\n" + #"""
        fail() { echo "$1"; exit 0; }
        mkdir -p "$reg"
        [ "$(stat -f '%u:%Lp' "$reg")" = '0:755' ] && [ ! -L "$reg" ] || fail denied
        run=/private/var/run/wireguard
        mkdir -p "$run"
        [ ! -L "$run" ] && [ "$(stat -f '%u' "$run")" = 0 ] || fail denied
        case "$(stat -f '%Lp' "$run")" in 755) ;; *) fail denied;; esac
        work=$(mktemp -d /private/var/run/wgbar.XXXXXXXX)
        trap 'rm -rf "$work"' EXIT
        # Serialize actions across duplicate launches, including simultaneous up requests.
        mkdir "$reg/.busy" 2>/dev/null || fail busy
        trap 'rmdir "$reg/.busy"; rm -rf "$work"' EXIT
        file="$work/$name.conf"
        map="$run/$name.name"
        mark="$reg/$name"
        identity() {
          device=$(cat "$map") || return 1
          echo "$device" | grep -Eq '^utun[0-9]+$' || return 1
          sock="$run/$device.sock"
          [ -S "$sock" ] && [ ! -L "$sock" ] || return 1
          echo "$device $(stat -f '%i %m' "$sock")"
        }
        if [ "$mode" = up ]; then
          for other in "$reg"/*; do
            [ -f "$other" ] || continue
            read -r dev ino stamp < "$other" || continue
            [ "$(stat -f '%i %m' "$run/$dev.sock" 2>/dev/null || true)" != "$ino $stamp" ] || fail exists
          done
          [ ! -e "$map" ] && [ ! -L "$map" ] || fail exists
          [ -f "$src" ] && [ ! -L "$src" ] || fail changed
          /usr/bin/timeout 5 /bin/cp -P "$src" "$file" || fail changed
          [ -f "$file" ] && [ ! -L "$file" ] || fail changed
          chmod 600 "$file"
          [ "$(shasum -a 256 < "$file" | cut -d ' ' -f 1)" = "$expected" ] || fail changed
        else
          [ -f "$mark" ] && [ "$(identity)" = "$(cat "$mark")" ] || fail foreign
          printf '[Interface]\n' > "$file"
          chmod 600 "$file"
        fi
        result=0
        /usr/bin/timeout -f -k 8 45 "${tools}bash" --noprofile --norc "${tools}wg-quick" "$mode" "$file" </dev/null >"$work/log" 2>&1 || result=$?
        if [ "$mode" = up ] && identity > "$work/id" 2>/dev/null; then
          chmod 644 "$work/id"
          mv -f "$work/id" "$mark"
        elif [ "$mode" = down ] && [ ! -e "$map" ]; then
          rm -f "$mark"
        elif [ "$result" = 0 ]; then
          fail failed
        fi
        case "$result" in 124|137) fail timeout;; esac
        if grep -Eiq 'Error.*(DNS|networksetup)|service not known|name or service|failure in name resolution' "$work/log"; then fail dns; fi
        [ "$result" = 0 ] || fail failed
        echo ok
        """#
  }
  static func appleScript(_ shell: String) -> String {
    let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
      of: "\"", with: "\\\""
    ).replacingOccurrences(of: "\n", with: "\\n")
    return """
      try
      set body to "\(escaped)"
      return do shell script "/usr/bin/env -i HOME=/var/root PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/sh -c " & quoted form of body with administrator privileges
      on error number code
      if code is -128 then return "cancel"
      return "denied"
      end try
      """
  }
  #if !HELPER
    static func authorize(_ n: String, config: Config?) throws {
      if Bridge.bound {
        try check(Bridge.request(config == nil ? "down" : "up", n, config?.text ?? ""))
      } else {
        try interactive(n, config: config)
      }
    }
    static func interactive(_ n: String, config: Config?) throws {
      _ = try environment()
      let token = UUID()
      let file = "wgbar-\(token.uuidString).conf"
      if let config { try Files(folder: "/private/tmp").write(config, file: file) }
      defer { if config != nil { unlink("/private/tmp/" + file) } }
      let hash = SHA256.hash(data: Data((config?.text ?? "").utf8)).map {
        String(format: "%02x", $0)
      }
      .joined()
      let shell = try script(name: n, token: token, digest: hash, up: config != nil)
      let source = appleScript(shell)
      let result = try run("/usr/bin/osascript", ["-"], input: source)
      try check(result)
    }
    static func check(_ result: String) throws {
      switch result {
      case "ok": return
      case "cancel": throw Problem("已取消管理员授权")
      case "denied": throw Problem("授权失败或运行目录权限异常")
      case "busy": throw Problem("另一项授权操作尚未结束")
      case "exists": throw Problem("接口已存在或名称被占用")
      case "foreign": throw Problem("接口归属已变化，拒绝断开")
      case "changed": throw Problem("配置副本校验失败")
      case "timeout": throw Problem("操作超时，请检查当前隧道")
      case "dns": throw Problem("DNS 设置或域名解析异常，请核对网络")
      default: throw Problem("wg-quick 操作失败，请检查配置、路由和 DNS")
      }
    }
  #endif
}

struct Tunnel: Equatable {
  let name: String, device: String, id: String, start: Date
  static func find(_ n: String, owned: Bool) -> Tunnel? {
    guard (try? Config.name(n)) != nil else { return nil }
    let base = "/private/var/run/wireguard/"
    let path = owned ? registry + "/" + n : base + n + ".name"
    guard let raw = try? String(contentsOfFile: path, encoding: .utf8).trim,
      let d = raw.split(separator: " ").first.map(String.init), d.fits("utun[0-9]+"),
      if_nametoindex(d) > 0
    else { return nil }
    var sock = stat()
    var map = stat()
    guard lstat(base + d + ".sock", &sock) == 0, sock.st_mode & S_IFMT == S_IFSOCK,
      lstat(path, &map) == 0
    else { return nil }
    let stamp = sock.st_mtimespec.tv_sec
    let id = "\(d) \(sock.st_ino) \(stamp)"
    if owned {
      guard map.st_uid == 0, raw == id else { return nil }
    } else if abs(map.st_mtimespec.tv_sec - stamp) >= 2 {
      return nil
    }
    return Tunnel(name: n, device: d, id: id, start: Date(timeIntervalSince1970: Double(stamp)))
  }
  static func current() -> Tunnel? {
    for n in (try? FileManager.default.contentsOfDirectory(atPath: registry)) ?? [] {
      if let t = find(n, owned: true) { return t }
    }
    return nil
  }
}
#if !HELPER
  struct Report {
    var tunnel: Tunnel?, handshake: Int?, peers: [String: Counts]?, details = "", ip = "",
      external = [String]()
    static func get(_ names: [String]) -> Self {
      var r = Report()
      r.tunnel = Tunnel.current()
      func query(_ args: String...) -> String? {
        try? run("/usr/bin/timeout", ["3", bin + "wg", "show"] + args)
      }
      let interfaces = query("interfaces")?.split(separator: " ").map(String.init) ?? []
      r.external = names.filter { $0 != r.tunnel?.name && Tunnel.find($0, owned: false) != nil }
      guard let d = r.tunnel?.device else { return r }
      var head: UnsafeMutablePointer<ifaddrs>?
      if getifaddrs(&head) == 0, let head {
        defer { freeifaddrs(head) }
        var ips = [String]()
        for p in sequence(first: head, next: { $0.pointee.ifa_next })
        where String(cString: p.pointee.ifa_name) == d {
          guard let a = p.pointee.ifa_addr else { continue }
          if Int32(a.pointee.sa_family) == AF_LINK,
            let data = p.pointee.ifa_data?.assumingMemoryBound(to: if_data.self).pointee
          {
            r.peers = [
              "interface": Counts(rx: Double(data.ifi_ibytes), tx: Double(data.ifi_obytes))
            ]
          }
          var host = [CChar](repeating: 0, count: 1025)
          if [AF_INET, AF_INET6].contains(Int32(a.pointee.sa_family)),
            getnameinfo(a, socklen_t(a.pointee.sa_len), &host, 1025, nil, 0, NI_NUMERICHOST) == 0
          {
            ips.append(String(cString: host))
          }
        }
        r.ip = ips.joined(separator: ", ")
      }
      var stats = [String: String]()
      if Bridge.bound, let tunnel = r.tunnel, let raw = try? Bridge.request("stats", tunnel.name),
        let data = try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8)),
        data["identity"] == tunnel.id
      {
        stats = data
      }
      guard !stats.isEmpty || interfaces.contains(d) else { return r }
      func rows(_ field: String) -> [[String]] {
        (stats[field] ?? query("all", field) ?? "").split(separator: "\n").map {
          $0.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        }.filter { $0.count >= 3 && $0[0] == d }
      }
      var traffic = [String: Counts]()
      for row in rows("transfer") where row.count == 4 {
        if let rx = Double(row[2]), let tx = Double(row[3]) {
          traffic[row[1]] = Counts(rx: rx, tx: tx)
        }
      }
      if !traffic.isEmpty { r.peers = traffic }
      r.handshake = rows("latest-handshakes").compactMap { Int($0[2]) }.max()
      let allowed = rows("allowed-ips")
      r.details = rows("endpoints").map { row in
        let ips = allowed.first { $0[1] == row[1] }?.dropFirst(2).joined(separator: ", ") ?? "—"
        return "\(row[2])  ·  \(ips)"
      }.joined(separator: "\n")
      return r
    }
  }

#endif
