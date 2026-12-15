import CryptoKit
import Foundation
import Security

@objc(WGBarControl) protocol WGBarControl {
  func perform(
    _ action: String, name: String, configuration: String, reply: @escaping (String) -> Void)
}
enum Bridge {
  static let label = "local.chenyong.WGBar.control"
  static let base = "/Library/PrivilegedHelperTools/" + label
  static let plist = "/Library/LaunchDaemons/" + label + ".plist"
  static var installed: Bool { FileManager.default.fileExists(atPath: base + "/owner") }
  static func hash(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
  static func codeHash() throws -> String {
    var code: SecCode?
    var fixed: SecStaticCode?
    var info: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
      SecCodeCopyStaticCode(code, [], &fixed) == errSecSuccess, let fixed,
      SecCodeCopySigningInformation(fixed, [], &info) == errSecSuccess,
      let bytes = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data,
      bytes.count == 20
    else { throw Problem("无法确定本机签名") }
    return hash(bytes)
  }
  static func requirement(_ digest: String) throws -> String {
    guard digest.fits("[a-f0-9]{40}") else { throw Problem("签名摘要无效") }
    return "cdhash H\"\(digest)\""
  }
  #if !HELPER
    static var bound: Bool {
      guard let owner = try? String(contentsOfFile: base + "/owner", encoding: .utf8).trim,
        let cd = try? codeHash()
      else { return false }
      return owner == "\(getuid()) \(cd)"
    }
    private final class Response: @unchecked Sendable {
      let sem = DispatchSemaphore(value: 0), lock = NSLock()
      private var value: String?
      func finish(_ s: String) {
        lock.lock()
        defer { lock.unlock() }
        if value == nil {
          value = s
          sem.signal()
        }
      }
      func read() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return value
      }
    }
    static func request(_ action: String, _ name: String = "", _ config: String = "") throws
      -> String
    {
      let unavailable = Problem("助手未响应，请在设置中检查或重新安装。操作结果请以刷新后的隧道为准。")
      guard bound, let peer = try? String(contentsOfFile: base + "/server", encoding: .utf8).trim
      else { throw unavailable }
      let connection = NSXPCConnection(machServiceName: label, options: .privileged)
      connection.setCodeSigningRequirement(try requirement(peer))
      connection.remoteObjectInterface = NSXPCInterface(with: WGBarControl.self)
      let result = Response()
      connection.interruptionHandler = { result.finish("offline") }
      connection.invalidationHandler = { result.finish("offline") }
      connection.resume()
      defer { connection.invalidate() }
      guard
        let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in result.finish("offline") })
          as? WGBarControl
      else { throw unavailable }
      proxy.perform(action, name: name, configuration: config) { result.finish($0) }
      let wait = action == "ping" ? 4 : action == "stats" ? 10 : 70
      guard result.sem.wait(timeout: .now() + Double(wait)) == .success, let reply = result.read(),
        reply != "offline"
      else { throw unavailable }
      return reply
    }
  #endif
}
