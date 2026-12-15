import Darwin
import Foundation

var passed = 0
func check(_ value: Bool, _ title: String) {
  guard value else {
    print("FAIL", title)
    exit(1)
  }
  passed += 1
}
func rejects(_ title: String, _ action: () throws -> Void) {
  do {
    try action()
    check(false, title)
  } catch { passed += 1 }
}
func suite() throws {
  let key = Data(repeating: 7, count: 32).base64EncodedString()
  let pub = Data(repeating: 8, count: 32).base64EncodedString()
  let base = """
    [Interface]
    PrivateKey = \(key)
    Address = 10.0.0.2/32, fd00::2/128
    DNS = 1.1.1.1
    [Peer]
    PublicKey = \(pub)
    PresharedKey = \(key)
    Endpoint = example.com:51820
    AllowedIPs = 0.0.0.0/0, ::/0
    PersistentKeepalive = 25
    [Peer]
    PublicKey = \(key)
    Endpoint = [::1]:5353
    """
  let config = try Config(base.replacingOccurrences(of: "\n", with: "\r\n"))
  check(try Config(config.text).text == config.text, "round trip")
  check(
    !config.masked.contains("PrivateKey = " + key)
      && !config.masked.contains("PresharedKey = " + key), "redaction")
  for line in [
    "pReUp = foo", "PostUp = foo", "PreDown = foo", "PostDown = foo", "SaveConfig = true",
    "MTU = $(id)", "Table = 12", "Address = 10.0.0.1/33", "Address = 1.2.3.4;echo",
    "DNS = 1.2.3.999", "PrivateKey = x", "MTU = 1500\u{0}",
  ] {
    rejects(line) {
      _ = try Config(base.replacingOccurrences(of: "[Interface]", with: "[Interface]\n" + line))
    }
  }
  for n in ["..", "x/y", "-x", "foo;id", "a\n", "0123456789012345"] {
    rejects("name") { try Config.name(n) }
  }
  check(Phase.detect(false, 1) == .idle, "no device")
  check(Phase.detect(true, 0) == .waiting, "wait")
  check(Phase.detect(true, nil) == .limited, "no privilege")
  check(Phase.detect(true, 1) == .online, "idle tunnel")
  var meter = Meter()
  check(
    meter.sample(["a": Counts(rx: 11, tx: 1), "b": Counts(rx: 5, tx: 9)], at: 10) == Counts(),
    "baseline")
  check(
    meter.sample(["a": Counts(rx: 1, tx: 9), "b": Counts(rx: 9, tx: 1)], at: 12)
      == Counts(rx: 2, tx: 4), "reset per peer")
  check(Counts.format(1024) == "1.0 KB", "format")
  let dir = "/private/tmp/" + UUID().uuidString
  let fm = FileManager.default
  try fm.createDirectory(
    atPath: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  defer { try? fm.removeItem(atPath: dir) }
  let store = Files(folder: dir)
  try store.write(config, file: "Test.conf")
  check(try store.read("Test").text == config.text, "import")
  check(
    try fm.attributesOfItem(atPath: dir + "/Test.conf")[.posixPermissions] as? Int == 0o600, "mode")
  rejects("collision") { try store.write(config, file: "Test.conf") }
  try fm.createSymbolicLink(atPath: dir + "/Link.conf", withDestinationPath: dir + "/Test.conf")
  rejects("link") { _ = try store.read("Link") }
  try store.remove("Test")
  for up in [true, false] {
    let shell = try Service.script(
      name: "Test", token: UUID(), digest: String(repeating: "a", count: 64), up: up)
    check(!shell.contains(key), "no secret in script")
    _ = try run("/bin/sh", ["-n"], input: shell)
    let source = Service.appleScript(shell)
    // Always return before the privileged call. Parse the complete AppleScript and compare its string.
    let safe = source.replacingOccurrences(
      of: "return do shell script", with: "return body\nreturn do shell script")
    guard safe.contains("return body\n") else { throw Problem("invalid test") }
    check(try run("/usr/bin/osascript", ["-"], input: safe) == shell, "AppleScript quoting")
  }
  print("PASS \(passed) checks")
}
do { try suite() } catch {
  print(error.localizedDescription)
  exit(1)
}
