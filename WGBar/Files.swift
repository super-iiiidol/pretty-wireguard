import Darwin
import Foundation

let standardFolder = "/opt/homebrew/etc/wireguard"
struct Files {
  let folder: String
  func directory() throws -> Int32 {
    guard folder.hasPrefix("/"), !folder.utf8.contains(0) else { throw Problem("配置目录无效") }
    let fd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
    guard fd >= 0 else { throw Problem("无法打开配置目录，请检查权限并避开符号链接") }
    return fd
  }
  func names() throws -> [String] {
    let fd = try directory()
    defer { close(fd) }
    return try FileManager.default.contentsOfDirectory(atPath: folder).compactMap {
      guard $0.hasSuffix(".conf") else { return nil }
      let name = String($0.dropLast(5))
      return (try? Config.name(name)) == nil ? nil : name
    }.sorted()
  }
  func read(_ n: String) throws -> Config {
    try Config.name(n)
    return try Self.load(folder + "/" + n + ".conf", secure: true)
  }
  static func load(_ path: String, secure: Bool = false) throws -> Config {
    let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW_ANY)
    guard fd >= 0 else { throw Problem("配置不存在、权限不足或路径含符号链接") }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1, st.st_size <= 65536
    else { throw Problem("仅支持不超过 64 KB 的独立常规文件") }
    if secure && st.st_mode & 0o777 != 0o600 && fchmod(fd, 0o600) != 0 {
      throw Problem("无法设置配置权限为 600")
    }
    guard let data = try handle.read(upToCount: 65537),
      let raw = String(data: data, encoding: .utf8)
    else { throw Problem("需要 UTF-8 配置") }
    return try Config(raw)
  }
  func exists(_ file: String) throws -> Bool {
    let fd = try directory()
    defer { close(fd) }
    var st = stat()
    if fstatat(fd, file, &st, AT_SYMLINK_NOFOLLOW) == 0 {
      guard st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1 else { throw Problem("目标不是独立常规文件") }
      return true
    }
    guard errno == ENOENT else { throw Problem("无法检查目标文件") }
    return false
  }
  func write(_ config: Config, file: String, replace: Bool = false) throws {
    guard !file.contains("/"), file.hasSuffix(".conf"), !file.utf8.contains(0) else {
      throw Problem("文件名无效")
    }
    let fd = try directory()
    defer { close(fd) }
    let temp = "." + UUID().uuidString
    let out = openat(fd, temp, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
    guard out >= 0 else { throw Problem("目录不可写") }
    defer {
      close(out)
      unlinkat(fd, temp, 0)
    }
    let h = FileHandle(fileDescriptor: out, closeOnDealloc: false)
    try h.write(contentsOf: Data(config.text.utf8))
    try h.synchronize()
    guard renameatx_np(fd, temp, fd, file, replace ? 0 : UInt32(RENAME_EXCL)) == 0 else {
      throw Problem("写入失败，请检查重名和权限")
    }
  }
  func remove(_ n: String) throws {
    try Config.name(n)
    let fd = try directory()
    defer { close(fd) }
    guard unlinkat(fd, n + ".conf", 0) == 0 else { throw Problem("删除失败，请检查权限") }
  }
}
