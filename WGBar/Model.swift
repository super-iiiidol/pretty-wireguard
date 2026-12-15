import SwiftUI
import UserNotifications

@MainActor
final class Model: ObservableObject {
  @Published var menuIcon =
    MenuIcon(rawValue: UserDefaults.standard.string(forKey: "menuIcon") ?? "") ?? .shield
  {
    didSet { UserDefaults.standard.set(menuIcon.rawValue, forKey: "menuIcon") }
  }
  @Published var names = [String]()
  @Published var selected = UserDefaults.standard.string(forKey: "selected") ?? "" {
    didSet { UserDefaults.standard.set(selected, forKey: "selected") }
  }
  @Published var report = Report()
  @Published var phase = Phase.idle { didSet { if oldValue != phase { log(phase.rawValue) } } }
  @Published var message = ""
  @Published var logs = [String]()
  @Published var rate = Counts()
  @Published var history = [Counts]()
  @Published var busy = false
  @Published var restore: String?
  @Published var folder = UserDefaults.standard.string(forKey: "folder") ?? standardFolder {
    didSet { UserDefaults.standard.set(folder, forKey: "folder") }
  }
  var files: Files { Files(folder: folder) }
  var expanded = false, refreshing = false
  var configuredDetails = ""
  var generation = 0, meter = Meter()
  var tick: Timer?
  var open: (String) -> Void = { _ in }
  var pin: (Bool) -> Void = { _ in }
  var active: String? { report.tunnel?.name }
  var total: Counts? { report.peers?.values.reduce(Counts(), +) }
  var color: NSColor {
    switch phase {
    case .online: return .systemGreen
    case .idle: return .systemGray
    case .failed: return .systemRed
    default: return .systemYellow
    }
  }
  var icon: String {
    switch phase {
    case .online: return "checkmark.shield.fill"
    case .idle: return "shield"
    case .failed: return "exclamationmark.shield.fill"
    default: return "clock.fill"
    }
  }
  func log(_ s: String) {
    logs.append(Date.now.formatted(date: .omitted, time: .standard) + "  " + s)
    if logs.count > 400 { logs.removeFirst() }
  }
  func notify(_ s: String) {
    guard UserDefaults.standard.bool(forKey: "notify") else { return }
    let c = UNMutableNotificationContent()
    c.title = "PrettyWG"
    c.body = s
    UNUserNotificationCenter.current().add(
      .init(identifier: UUID().uuidString, content: c, trigger: nil))
  }
  func ask(_ s: String, _ action: String) -> Bool {
    modal {
      NSApp.activate(ignoringOtherApps: true)
      let a = NSAlert()
      a.messageText = s
      a.addButton(withTitle: action)
      a.addButton(withTitle: "取消")
      return a.runModal() == .alertFirstButtonReturn
    }
  }
  func error(_ e: Error) {
    modal {
      let a = NSAlert()
      a.messageText = (e as? Problem)?.message ?? "文件操作失败，请检查权限和路径"
      log(a.messageText)
      NSApp.activate(ignoringOtherApps: true)
      a.runModal()
    }
  }
  // 系统面板与弹窗出现时固定下拉面板，避免 transient 弹窗先被关闭。
  private func modal<T>(_ body: () -> T) -> T {
    pin(true)
    defer { pin(false) }
    return body()
  }
  func reload() {
    do {
      names = try files.names()
      if !names.contains(selected) { selected = names.first ?? "" }
    } catch {
      names = []
      message = "无法读取配置目录，请检查设置"
    }
  }
  func schedule() {
    tick?.invalidate()
    let interval = expanded ? 2 : max(5, UserDefaults.standard.integer(forKey: "interval"))
    tick = Timer.scheduledTimer(withTimeInterval: Double(interval), repeats: true) {
      [weak self] _ in Task { @MainActor in self?.refresh() }
    }
    refresh()
  }
  func refresh() {
    guard !busy, !refreshing else { return }
    refreshing = true
    reload()
    let version = generation
    let list = names
    Task {
      let r = await Task.detached { Report.get(list) }.value
      refreshing = false
      if generation == version { apply(r) }
    }
  }
  func apply(_ r: Report) {
    let changed = report.tunnel != r.tunnel
    if changed {
      if r.tunnel == nil && !busy && report.tunnel != nil { log("当前隧道已消失") }
      meter = Meter()
      history = []
      rate = Counts()
      message = ""
    }
    report = r
    if changed { configuredDetails = "" }
    if changed, let n = r.tunnel?.name, let config = try? Files.load(folder + "/" + n + ".conf") {
      let lines = config.text.components(separatedBy: "\n").filter {
        $0.hasPrefix("Endpoint = ") || $0.hasPrefix("AllowedIPs = ")
      }
      if !lines.isEmpty { configuredDetails = "配置值 · " + lines.joined(separator: "\n") }
    }
    if r.details.isEmpty { report.details = configuredDetails }
    if let peers = r.peers {
      rate = meter.sample(peers, at: ProcessInfo.processInfo.systemUptime)
      history = Array((history + [rate]).suffix(30))
    } else {
      rate = Counts()
      meter = Meter()
    }
    if phase != .failed || changed { phase = Phase.detect(active != nil, r.handshake) }
  }
  func guarded(_ n: String) throws {
    try Config.name(n)
    guard !busy, Tunnel.current()?.name.lowercased() != n.lowercased(),
      Tunnel.find(n, owned: false) == nil
    else { throw Problem("配置使用中，请先断开") }
  }
  @discardableResult
  func save(_ config: Config, name: String, original: String? = nil) throws -> Bool {
    try guarded(name)
    if let original { try guarded(original) }
    let file = name + ".conf"
    let exists = try files.exists(file)
    if let original, original != name, original.lowercased() == name.lowercased() {
      throw Problem("请使用不同名称")
    }
    if exists && !ask("覆盖 \(file)？", "覆盖") { return false }
    try guarded(name)
    try files.write(config, file: file, replace: exists)
    if let original, original != name {
      try guarded(original)
      try files.remove(original)
    }
    selected = name
    reload()
    return true
  }
  func importFile(_ url: URL) {
    modal {
      do {
        guard url.isFileURL, url.pathExtension == "conf" else { throw Problem("请选择 .conf 文件") }
        var name = url.deletingPathExtension().lastPathComponent
        if (try? Config.name(name)) == nil {
          let a = NSAlert()
          a.messageText = "请输入隧道名称"
          a.informativeText = "原文件名不符合要求。请使用最多 15 位英文字母、数字或下划线。"
          let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
          a.accessoryView = field
          a.addButton(withTitle: "导入")
          a.addButton(withTitle: "取消")
          guard a.runModal() == .alertFirstButtonReturn else { return }
          name = field.stringValue
          try Config.name(name)
        }
        let dest = folder + "/" + name + ".conf"
        if let a = try? FileManager.default.attributesOfItem(atPath: url.path),
          let b = try? FileManager.default.attributesOfItem(atPath: dest),
          a[.systemFileNumber] as? NSNumber == b[.systemFileNumber] as? NSNumber
        {
          throw Problem("原文件已在配置目录内")
        }
        try save(Files.load(url.path), name: name)
      } catch { self.error(error) }
    }
  }
  func picker() {
    modal {
      let p = NSOpenPanel()
      p.allowsMultipleSelection = true
      p.canChooseDirectories = false
      if p.runModal() == .OK { p.urls.forEach(importFile) }
    }
  }
  func export(_ n: String) {
    modal {
      let p = NSSavePanel()
      p.nameFieldStringValue = n + ".conf"
      p.message = "导出文件包含完整私钥，请妥善保管。"
      guard p.runModal() == .OK, let url = p.url else { return }
      do {
        let f = Files(folder: url.deletingLastPathComponent().path)
        let file = url.lastPathComponent
        guard !(try f.exists(file)) else { throw Problem("请导出到新文件，避免覆盖现有配置") }
        try f.write(files.read(n), file: file)
      } catch { self.error(error) }
    }
  }
  func delete(_ n: String) {
    guard ask("永久删除 \(n).conf？", "删除") else { return }
    do {
      try guarded(n)
      try files.remove(n)
      reload()
    } catch { self.error(error) }
  }
  func reveal(_ n: String) {
    NSWorkspace.shared.activateFileViewerSelecting([
      URL(fileURLWithPath: folder + "/" + n + ".conf")
    ])
  }
  func change(_ next: String?, quit: Bool = false) {
    guard !busy else { return }
    if let next, Tunnel.find(next, owned: false) != nil {
      message = "同名接口已存在，请检查外部隧道"
      return
    }
    let old = report.tunnel
    let files = files
    let list = names
    guard next != nil || old != nil else { return }
    busy = true
    generation += 1
    message = ""
    restore = nil
    phase = old == nil ? .up : .down
    Task {
      do {
        let config = try next.map { try files.read($0) }
        if let old {
          try await Task.detached {
            guard Tunnel.current() == old else { throw Problem("隧道已经变化，请刷新后重试") }
            try Service.authorize(old.name, config: nil)
          }.value
          if next != nil { try await Task.sleep(for: .seconds(2)) }
        }
        if let next, let config {
          phase = .up
          selected = next
          try await Task.detached { try Service.authorize(next, config: config) }.value
        }
        let result = await Task.detached { Report.get(list) }.value
        apply(result)
        guard active == next else { throw Problem("操作后无法确认接口状态，请检查系统权限") }
        notify(phase.rawValue)
        busy = false
        if quit { NSApp.terminate(nil) }
      } catch {
        let r = await Task.detached { Report.get(list) }.value
        apply(r)
        message = (error as? Problem)?.message ?? "操作失败，请检查工具和文件权限"
        log(message)
        notify(message)
        if active == nil && next != nil {
          phase = .failed
          restore = old?.name
        }
        busy = false
      }
    }
  }
  func shouldQuit() -> Bool {
    if busy { return false }
    guard active != nil else { return true }
    if !UserDefaults.standard.bool(forKey: "disconnect") {
      let a = NSAlert()
      a.messageText = "退出后保持 VPN 连接？"
      for s in ["保持连接", "断开并退出", "取消"] { a.addButton(withTitle: s) }
      switch a.runModal() {
      case .alertFirstButtonReturn: return true
      case .alertSecondButtonReturn: break
      default: return false
      }
    }
    change(nil, quit: true)
    return false
  }
}
