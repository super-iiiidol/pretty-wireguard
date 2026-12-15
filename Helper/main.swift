import CryptoKit
import Darwin
import Foundation

// The launch daemon has no generic command or file interface.
final class Server: NSObject, NSXPCListenerDelegate, WGBarControl {
  let uid: uid_t
  let queue = DispatchQueue(label: "WGBar.serial")
  init(uid: uid_t) { self.uid = uid }
  func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
    guard c.effectiveUserIdentifier == uid else { return false }
    c.exportedInterface = NSXPCInterface(with: WGBarControl.self)
    c.exportedObject = self
    c.resume()
    return true
  }
  func perform(
    _ action: String, name: String, configuration: String, reply: @escaping (String) -> Void
  ) {
    queue.async {
      do { reply(try self.execute(action, name, configuration)) } catch { reply("failed") }
    }
  }
  func execute(_ action: String, _ name: String, _ raw: String) throws -> String {
    if action == "ping" { return "ready" }
    try Config.name(name)
    if action == "stats" {
      guard let t = Tunnel.find(name, owned: true) else { return "absent" }
      var fields = [String: String]()
      for field in ["transfer", "latest-handshakes", "endpoints", "allowed-ips"] {
        let text = try run("/usr/bin/timeout", ["2", bin + "wg", "show", t.device, field])
        fields[field] = text.split(separator: "\n").map { t.device + "\t" + $0 }.joined(
          separator: "\n")
      }
      guard Tunnel.find(name, owned: true) == t else { return "absent" }
      fields["identity"] = t.id
      return String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
    }
    guard action == "up" || (action == "down" && raw.isEmpty) else { return "denied" }
    let cfg = action == "up" ? try Config(raw) : nil
    let token = UUID()
    let file = "wgbar-\(token.uuidString).conf"
    if let cfg { try Files(folder: Bridge.base + "/work").write(cfg, file: file) }
    defer { if cfg != nil { unlink(Bridge.base + "/work/" + file) } }
    let digest = Bridge.hash(Data(SHA256.hash(data: Data((cfg?.text ?? "").utf8))))
    let command = try Service.script(name: name, token: token, digest: digest, up: cfg != nil)
    return try run("/bin/sh", ["-c", command])
  }
}
if CommandLine.arguments.contains("--check") {
  let server = Server(uid: getuid())
  guard (try? server.execute("ping", "", "")) == "ready",
    (try? server.execute("shell", "test", "")) == "denied",
    (try? server.execute("up", "../bad", "")) == nil,
    (try? server.execute("up", "test", "[Interface]\nPostUp = false")) == nil
  else { exit(1) }
  let script = try Service.script(
    name: "test", token: UUID(), digest: String(repeating: "0", count: 64), up: true)
  guard !script.contains("/opt/homebrew"), !script.contains("/private/tmp/"),
    script.contains("tools=" + Bridge.base + "/")
  else { exit(2) }
  _ = try run("/bin/sh", ["-n"], input: script)
  print("PASS restricted protocol, isolated paths and parser")
  exit(0)
}
guard getuid() == 0, ownerUID > 0 else { exit(1) }
let server = Server(uid: ownerUID)
let listener = NSXPCListener(machServiceName: Bridge.label)
listener.setConnectionCodeSigningRequirement(try Bridge.requirement(ownerHash))
listener.delegate = server
listener.resume()
dispatchMain()
