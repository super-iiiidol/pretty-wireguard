import CryptoKit
import Foundation
import Security

enum Installation {
  static let files = [
    "control", "bash", "wg", "wireguard-go", "wg-quick", "libhistory.8.dylib",
    "libreadline.8.dylib", "libncursesw.6.dylib", "libintl.8.dylib",
  ]
  static func prepare(remove: Bool, validateOnly: Bool = false) throws {
    guard getuid() != 0, validateOnly || Tunnel.current() == nil else {
      throw Problem("请先断开 PrettyWG 隧道再管理助手")
    }
    let directory = "/private/tmp/wgbar-install-" + UUID().uuidString
    guard mkdir(directory, 0o700) == 0 else { throw Problem("创建安装目录失败") }
    defer { try? FileManager.default.removeItem(atPath: directory) }
    let owner = try Bridge.codeHash()
    var transfers = ""
    if !remove {
      let folder = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Control")
      guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("control").path)
      else { throw Problem("此构建未打包助手，请使用 build.sh 构建的版本") }
      _ = try run("/usr/bin/codesign", ["--verify", "--strict", Bundle.main.bundlePath])
      for name in files {
        let data = try Data(contentsOf: folder.appendingPathComponent(name))
        try data.write(
          to: URL(fileURLWithPath: directory + "/" + name), options: .withoutOverwriting)
        transfers += "copy \(name) \(Bridge.hash(Data(SHA256.hash(data: data))))\n"
      }
    }
    let command = script(directory: directory, owner: owner, transfers: transfers, remove: remove)
    if validateOnly {
      _ = try run("/bin/sh", ["-n"], input: command)
      var requirement: SecRequirement?
      guard
        SecRequirementCreateWithString(try Bridge.requirement(owner) as CFString, [], &requirement)
          == errSecSuccess
      else { throw Problem("签名要求无效") }
      return
    }
    let response = try run("/usr/bin/osascript", ["-"], input: Service.appleScript(command))
    guard response == "ok" else {
      switch response {
      case "cancel": throw Problem("已取消安装授权")
      case "busy": throw Problem("助手正忙或隧道仍在使用")
      case "different": throw Problem("已有另一位用户安装的助手")
      default: throw Problem("助手管理失败，请检查系统后台项目权限和签名")
      }
    }
    if !remove {
      guard try Bridge.request("ping") == "ready" else { throw Problem("助手未通过验证") }
    }
  }
  private static func script(directory: String, owner: String, transfers: String, remove: Bool)
    -> String
  {
    let preamble = """
      set -eu
      cd /
      umask 022
      base=\(Bridge.base)
      label=\(Bridge.label)
      plist=\(Bridge.plist)
      src=\(directory)
      uid=\(getuid())
      client=\(owner)
      reg=\(registry)
      """ + "\n" + #"""
        fail(){ echo "$1"; exit 0; }
        [ ! -L "$base" ] && [ ! -L "$plist" ] || fail denied
        if [ -e "$base" ]; then
          [ "$(stat -f '%u:%Lp' "$base")" = '0:755' ] || fail denied
          [ "$(cut -d ' ' -f1 < "$base/owner")" = "$uid" ] || fail different
        elif [ -e "$plist" ]; then fail denied; fi
        mkdir -p "$reg"
        [ ! -L "$reg" ] && [ "$(stat -f '%u:%Lp' "$reg")" = '0:755' ] || fail denied
        mkdir "$reg/.busy" 2>/dev/null || fail busy
        trap 'rmdir "$reg/.busy"' EXIT
        for other in "$reg"/*; do
          [ -f "$other" ] || continue
          read -r dev ino stamp < "$other" || continue
          [ "$(stat -f '%i %m' "/private/var/run/wireguard/$dev.sock" 2>/dev/null || true)" != "$ino $stamp" ] || fail busy
        done
        stop(){
          if launchctl print "system/$label" >/dev/null 2>&1; then
            launchctl bootout "system/$label" >/dev/null
          fi
        }
        """# + "\n"
    if remove {
      return preamble + #"""
        [ -f "$base/owner" ] || fail denied
        stop
        rm -f "$plist"
        rm -rf "$base"
        echo ok
        """#
    }
    return preamble + #"""
      stage=$(mktemp -d /Library/PrivilegedHelperTools/.wgbar.XXXXXXXX)
      trap 'rmdir "$reg/.busy"; rm -rf "$stage"' EXIT
      dest="$stage/new"
      mkdir "$dest"
      mkdir -m 700 "$dest/work"
      copy(){
        [ -f "$src/$1" ] && [ ! -L "$src/$1" ] || fail denied
        /usr/bin/timeout 10 /bin/cat "$src/$1" > "$dest/$1"
        [ "$(shasum -a 256 < "$dest/$1" | cut -d ' ' -f1)" = "$2" ] || fail denied
        chmod 755 "$dest/$1"
      }
      """# + "\n" + transfers + #"""
        codesign --verify --strict "$dest/control"
        server=$(codesign -dv --verbose=4 "$dest/control" 2>&1 | sed -n 's/^CDHash=//p')
        [ "$(printf %s "$server" | wc -c)" -eq 40 ] || fail denied
        echo "$uid $client" > "$dest/owner"
        echo "$server" > "$dest/server"
        cat > "$stage/job" <<PLIST
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>Label</key><string>$label</string>
        <key>ProgramArguments</key><array><string>$base/control</string></array>
        <key>MachServices</key><dict><key>$label</key><true/></dict>
        <key>ProcessType</key><string>Background</string>
        </dict></plist>
        PLIST
        plutil -lint -s "$stage/job"
        stop
        if [ -d "$base" ]; then mv "$base" "$stage/previous"; fi
        if [ -f "$plist" ]; then mv "$plist" "$stage/job.old"; fi
        if mv "$dest" "$base" && mv "$stage/job" "$plist" && launchctl bootstrap system "$plist"; then
          echo ok
        else
          rm -rf "$base"
          rm -f "$plist"
          if [ -d "$stage/previous" ]; then mv "$stage/previous" "$base"; fi
          if [ -f "$stage/job.old" ]; then mv "$stage/job.old" "$plist"; launchctl bootstrap system "$plist"; fi
          fail denied
        fi
        """#
  }
}
