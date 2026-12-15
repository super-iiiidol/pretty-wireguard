import ServiceManagement
import SwiftUI
import UserNotifications

@main struct WGBarApp: App {
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  var body: some Scene {
    Settings { EmptyView() }.commands {
      CommandGroup(replacing: .appSettings) {
        Button("设置…") { delegate.show("设置") }.keyboardShortcut(",")
      }
    }
  }
}
@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
  let m = Model(), pop = NSPopover()
  var status: NSStatusItem!, windows = [String: NSWindow](), observer: Any?
  var pins = 0
  func applicationDidFinishLaunching(_ notification: Notification) {
    UserDefaults.standard.register(defaults: ["interval": 15])
    NSApp.setActivationPolicy(UserDefaults.standard.bool(forKey: "dock") ? .regular : .accessory)
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    status.button?.target = self
    status.button?.action = #selector(toggle)
    pop.behavior = .transient
    pop.delegate = self
    pop.contentViewController = NSHostingController(rootView: Panel(m: m))
    m.open = { [weak self] in self?.show($0) }
    m.pin = { [weak self] in self?.pin($0) }
    observer = m.objectWillChange.sink { [weak self] _ in
      DispatchQueue.main.async { self?.render() }
    }
    render()
    let last = UserDefaults.standard.string(forKey: "selected")
    m.schedule()
    if CommandLine.arguments.contains("--verify-ui") {
      Task {
        try? await Task.sleep(for: .milliseconds(600))
        guard status.isVisible, status.button?.image != nil, status.button?.window != nil else {
          exit(2)
        }
        do {
          try await Task.detached {
            try Installation.prepare(remove: false, validateOnly: true)
            try Installation.prepare(remove: true, validateOnly: true)
          }.value
          print("PASS installer preflight")
        } catch {
          print(error.localizedDescription)
          exit(7)
        }
        guard MenuIcon.allCases.count == 20 else { exit(5) }
        for icon in MenuIcon.allCases {
          for phase in [Phase.idle, .online, .waiting, .failed] {
            guard icon.image(for: phase, color: .systemGray)?.tiffRepresentation != nil else {
              print(icon.rawValue)
              exit(6)
            }
          }
        }
        print("PASS 20 menu icons × 4 states")
        status.button?.performClick(nil)
        try? await Task.sleep(for: .milliseconds(500))
        print("Status item visible. Popover", pop.isShown, pop.contentSize)
        guard pop.isShown, pop.contentSize.width >= 332, pop.contentSize.height > 220 else {
          exit(3)
        }
        for title in ["设置", "日志"] {
          show(title)
          try? await Task.sleep(for: .milliseconds(250))
          guard let w = windows[title], w.isVisible, w.frame.width >= 400 else { exit(4) }
          let area = (w.screen ?? NSScreen.main)?.visibleFrame
          guard let area,
            abs(w.frame.midX - area.midX) < 2, abs(w.frame.midY - area.midY) < 2
          else {
            print(title, w.frame)
            exit(8)
          }
          print(title, w.frame.size, "centered")
          w.close()
        }
        print("PASS UI")
        exit(0)
      }
      return
    }
    if CommandLine.arguments.contains("--setup-helper") {
      show("设置")
      return
    }
    if CommandLine.arguments.contains("--skip-auto") { return }
    if UserDefaults.standard.bool(forKey: "auto"), last == m.selected, !m.selected.isEmpty,
      Tunnel.current() == nil,
      (Bridge.bound && CommandLine.arguments.count == 1)
        || m.ask("连接上次配置 \(m.selected)？系统将请求管理员授权。", "连接")
    {
      m.change(m.selected)
    }
  }
  func render() {
    if let view = pop.contentViewController?.view {
      let size = view.fittingSize
      if size.width > 0 && size.height > 0 && size != pop.contentSize { pop.contentSize = size }
    }
    guard let b = status.button else { return }
    b.image = m.menuIcon.image(for: m.phase, color: m.color)
    b.imagePosition = .imageLeading
    b.toolTip = "PrettyWG · " + m.phase.rawValue
    b.title =
      UserDefaults.standard.bool(forKey: "speed") && m.active != nil && m.total != nil
      ? " ↓\(Counts.format(m.rate.rx)) ↑\(Counts.format(m.rate.tx))/s" : ""
  }
  @objc func toggle() {
    if pop.isShown {
      pop.performClose(nil)
    } else if let b = status.button {
      m.expanded = true
      m.schedule()
      pop.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
      pop.contentViewController?.view.window?.makeKey()
    }
  }
  func popoverDidClose(_ notification: Notification) {
    m.expanded = false
    m.schedule()
  }
  func pin(_ on: Bool) {
    pins = max(0, pins + (on ? 1 : -1))
    pop.behavior = pins > 0 ? .applicationDefined : .transient
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if !pop.isShown { toggle() }
    return true
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    m.shouldQuit() ? .terminateNow : .terminateCancel
  }
  func show(_ s: String) {
    pop.performClose(nil)
    if windows[s] == nil {
      let v = AnyView(s == "日志" ? AnyView(LogView(m: m)) : AnyView(Preferences(m: m)))
      let w = NSWindow(contentViewController: NSHostingController(rootView: v))
      w.title = s
      w.styleMask = [.titled, .closable]
      w.isReleasedWhenClosed = false
      windows[s] = w
    }
    guard let w = windows[s] else { return }
    NSApp.activate(ignoringOtherApps: true)
    w.contentViewController?.view.layoutSubtreeIfNeeded()
    let fit = w.contentViewController?.view.fittingSize ?? .zero
    if fit.width > 0, fit.height > 0 { w.setContentSize(fit) }
    if let area = (status.button?.window?.screen ?? NSScreen.main)?.visibleFrame {
      w.setFrameOrigin(
        NSPoint(x: area.midX - w.frame.width / 2, y: area.midY - w.frame.height / 2))
    } else {
      w.center()
    }
    w.makeKeyAndOrderFront(nil)
  }
}
