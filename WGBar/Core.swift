import Darwin
import Foundation

struct Problem: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
extension String {
  func fits(_ pattern: String) -> Bool {
    range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
  }
  var trim: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
struct Config {
  let text: String
  var masked: String {
    text.replacingOccurrences(
      of: "(?m)^(PrivateKey|PresharedKey) = .*", with: "$1 = ••••••••", options: .regularExpression)
  }
  static func name(_ n: String) throws {
    guard n.fits("[A-Za-z0-9_][A-Za-z0-9_=+.-]{0,14}") else {
      throw Problem("名称限 1–15 位，首位用英文字母、数字或下划线，可包含 . + = -")
    }
  }
  static func ip(_ s: String) -> Int {
    var v4 = in_addr()
    var v6 = in6_addr()
    return inet_pton(AF_INET, s, &v4) == 1 ? 32 : inet_pton(AF_INET6, s, &v6) == 1 ? 128 : 0
  }
  static func host(_ s: String) -> Bool {
    s.count <= 253 && s.fits("[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?") && !s.contains("..")
  }
  init(_ raw: String) throws {
    guard raw.utf8.count <= 65536, !raw.utf8.contains(0) else { throw Problem("配置过大或含非法字符") }
    var lines = [String]()
    var seen = Set<String>()
    var peers = Set<String>()
    var peer = false
    let fields = [
      "PrivateKey", "Address", "DNS", "MTU", "Table", "ListenPort", "PublicKey", "PresharedKey",
      "Endpoint", "AllowedIPs", "PersistentKeepalive",
    ]
    for (i, line) in raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
      .enumerated()
    {
      let s = String(line.prefix { $0 != "#" }).trim
      if s.isEmpty { continue }
      let bad = Problem("配置第 \(i+1) 行格式错误或包含禁用指令（禁止脚本和 SaveConfig）")
      if s.lowercased() == "[interface]" && lines.isEmpty {
        lines.append("[Interface]")
        continue
      }
      if s.lowercased() == "[peer]" {
        guard seen.contains(peer ? "PublicKey" : "PrivateKey") else { throw bad }
        peer = true
        seen.removeAll()
        lines.append("\n[Peer]")
        continue
      }
      guard !lines.isEmpty, let cut = s.firstIndex(of: "="),
        let index = fields.firstIndex(where: {
          $0.lowercased() == String(s[..<cut]).trim.lowercased()
        }), (index >= 6) == peer
      else { throw bad }
      let k = fields[index]
      let v = String(s[s.index(after: cut)...]).trim
      guard !v.isEmpty, v.utf8.allSatisfy({ $0 >= 32 && $0 < 127 }),
        seen.insert(k).inserted || ["Address", "DNS", "AllowedIPs"].contains(k)
      else { throw bad }
      let list = v.components(separatedBy: ",").map { $0.trim }
      switch k {
      case "PrivateKey", "PresharedKey", "PublicKey":
        guard let data = Data(base64Encoded: v), data.count == 32, data.base64EncodedString() == v,
          data.contains(where: { $0 != 0 })
        else { throw bad }
        if k == "PublicKey" && !peers.insert(v).inserted { throw bad }
      case "Address", "AllowedIPs":
        for item in list {
          let p = item.components(separatedBy: "/")
          let bits = Self.ip(p[0])
          guard bits > 0,
            p.count == 1 || (p.count == 2 && p[1].fits("[0-9]{1,3}") && Int(p[1])! <= bits)
          else { throw bad }
        }
      case "DNS":
        guard list.allSatisfy({ Self.ip($0) > 0 || (Self.host($0) && !$0.fits("[0-9.]+")) }) else {
          throw Problem("第 \(i+1) 行 DNS 地址无效")
        }
      case "Endpoint":
        guard let colon = v.lastIndex(of: ":"), let port = UInt16(v[v.index(after: colon)...]),
          port > 0
        else { throw bad }
        let h = String(v[..<colon])
        guard
          Self.host(h)
            || (h.hasPrefix("[") && h.hasSuffix("]")
              && Self.ip(String(h.dropFirst().dropLast())) == 128)
        else { throw bad }
      case "Table": guard ["auto", "main", "off"].contains(v) else { throw bad }
      case "PersistentKeepalive" where v == "off": break
      default:
        guard v.fits("[0-9]{1,5}"), let n = UInt16(v), k != "MTU" || n >= 576 else { throw bad }
      }
      lines.append("\(k) = \(list.joined(separator:", "))")
    }
    guard peer, seen.contains("PublicKey") else { throw Problem("需要 Interface 私钥及至少一个带公钥的 Peer") }
    text = lines.joined(separator: "\n") + "\n"
    guard text.utf8.count <= 65536 else { throw Problem("配置超过 64 KB") }
  }
}

struct Counts: Equatable {
  var rx: Double = 0, tx: Double = 0
  static func + (l: Self, r: Self) -> Self { Self(rx: l.rx + r.rx, tx: l.tx + r.tx) }
  static func format(_ n: Double) -> String {
    var v = n
    for unit in ["B", "KB", "MB", "GB"] {
      if v < 1024 || unit == "GB" {
        return String(format: v < 10 && unit != "B" ? "%.1f %@" : "%.0f %@", v, unit)
      }
      v /= 1024
    }
    return "—"
  }
}
struct Meter {
  var previous = [String: Counts](), time: Double = 0
  mutating func sample(_ peers: [String: Counts], at t: Double) -> Counts {
    defer {
      previous = peers
      time = t
    }
    var rate = Counts()
    for (id, c) in peers {
      guard let old = previous[id], t > time else { continue }
      rate.rx += max(0, c.rx - old.rx) / (t - time)
      rate.tx += max(0, c.tx - old.tx) / (t - time)
    }
    return rate
  }
}
enum Phase: String {
  case idle = "未连接"
  case up = "连接中"
  case down = "断开中"
  case waiting = "等待握手"
  case limited = "隧道已建立 · 握手未知"
  case online = "已连接"
  case failed = "连接异常"
  static func detect(_ tunnel: Bool, _ handshake: Int?) -> Self {
    guard tunnel else { return .idle }
    guard let handshake else { return .limited }
    return handshake > 0 ? .online : .waiting
  }
}
