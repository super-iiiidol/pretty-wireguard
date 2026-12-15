import ServiceManagement
import SwiftUI
import UserNotifications

struct Manager: View {
  @ObservedObject var m: Model
  @State private var edit: Draft?
  @State private var target = false
  var body: some View {
    VStack {
      HStack {
        Button("导入…", systemImage: "square.and.arrow.down") { m.picker() }
        Button("新增", systemImage: "plus") { edit = Draft() }
        Spacer()
        Button("刷新", systemImage: "arrow.clockwise") { m.refresh() }
      }
      List(m.names, id: \.self) { n in
        HStack {
          Image(systemName: m.active == n ? "checkmark.shield.fill" : "shield")
          Text(n).fontWeight(.medium)
          if m.active == n || m.report.external.contains(n) {
            Text("使用中").foregroundStyle(.secondary)
          }
          Spacer()
          Button("查看与编辑") {
            do { edit = Draft(original: n, name: n, text: try m.files.read(n).text) } catch {
              m.error(error)
            }
          }
          Button("导出…") {
            let p = NSSavePanel()
            p.nameFieldStringValue = n + ".conf"
            p.message = "导出文件包含完整私钥，请妥善保管。"
            if p.runModal() == .OK, let url = p.url {
              do {
                let f = Files(folder: url.deletingLastPathComponent().path)
                let file = url.lastPathComponent
                guard !(try f.exists(file)) else { throw Problem("请导出到新文件，避免覆盖现有配置") }
                try f.write(m.files.read(n), file: file)
              } catch { m.error(error) }
            }
          }
          Button("删除", systemImage: "trash", role: .destructive) {
            if m.ask("永久删除 \(n).conf？", "删除") {
              do {
                try m.guarded(n)
                try m.files.remove(n)
                m.reload()
              } catch { m.error(error) }
            }
          }.labelStyle(.iconOnly).disabled(m.active == n || m.report.external.contains(n))
        }.padding(.vertical, 5)
      }.overlay {
        if m.names.isEmpty {
          ContentUnavailableView(
            "拖入 .conf 文件", systemImage: "square.and.arrow.down",
            description: Text("导入会保留原文件，拒绝含脚本的配置。"))
        }
      }
      Text(m.folder).foregroundStyle(.secondary).textSelection(.enabled)
    }.padding().frame(minWidth: 570, minHeight: 350).disabled(m.busy)
      .dropDestination(for: URL.self) { urls, _ in
        guard !m.busy else { return false }
        urls.forEach(m.importFile)
        return true
      } isTargeted: {
        target = $0
      }
      .overlay { if target { RoundedRectangle(cornerRadius: 12).stroke(.blue, lineWidth: 2) } }
      .sheet(item: $edit) { draft in Editor(m: m, draft: draft) }
      .onAppear { m.reload() }
  }
}
struct Draft: Identifiable {
  let id = UUID()
  var original: String? = nil, name = "",
    text =
      "[Interface]\nPrivateKey = \nAddress = \n\n[Peer]\nPublicKey = \nEndpoint = \nAllowedIPs = \n"
}
struct Editor: View {
  @ObservedObject var m: Model
  @State var draft: Draft
  @State var visible = false
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      TextField("配置名称（不含 .conf）", text: $draft.name)
      Toggle("显示密钥并编辑配置", isOn: $visible)
      Group {
        if visible {
          TextEditor(text: $draft.text).autocorrectionDisabled()
        } else {
          ScrollView {
            Text((try? Config(draft.text).masked) ?? "开启上方选项以编辑配置").frame(
              maxWidth: .infinity, alignment: .leading
            ).textSelection(.enabled)
          }
        }
      }.font(.system(.body, design: .monospaced)).padding(8).background(
        .background, in: RoundedRectangle(cornerRadius: 8))
      HStack {
        Text("保存时会规范格式并移除注释。").foregroundStyle(.secondary)
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("保存") {
          do {
            try m.save(Config(draft.text), name: draft.name, original: draft.original)
            dismiss()
          } catch { m.error(error) }
        }.keyboardShortcut(.defaultAction).disabled(m.busy)
      }
    }.padding(20).frame(width: 570, height: 460)
  }
}

struct Preferences: View {
  @ObservedObject var m: Model
  @AppStorage("auto") var auto = false
  @AppStorage("disconnect") var disconnect = false
  @AppStorage("dock") var dock = false
  @AppStorage("speed") var speed = false
  @AppStorage("notify") var notify = false
  @AppStorage("interval") var interval = 15
  @State var login = SMAppService.mainApp.status == .enabled
  @State var info = ""
  var body: some View {
    Form {
      HelperSettings(m: m)
      Section { IconGrid(m: m) }
      Section("启动与退出") {
        Toggle(
          "登录后启动",
          isOn: Binding(
            get: { login },
            set: { v in
              do {
                if v {
                  try SMAppService.mainApp.register()
                } else {
                  try SMAppService.mainApp.unregister()
                }
                login = SMAppService.mainApp.status == .enabled
                if v && !login { SMAppService.openSystemSettingsLoginItems() }
              } catch { m.error(Problem("登记失败，请检查系统设置中的登录项和应用签名")) }
            }))
        Toggle("启动时连接上次配置", isOn: $auto)
        Text("受限助手就绪时，启动连接无需再次授权。").font(.caption).foregroundStyle(.secondary)
        Toggle("退出时断开 VPN", isOn: $disconnect)
      }
      Section("显示与监控") {
        Toggle("显示 Dock 图标", isOn: $dock).onChange(of: dock) {
          NSApp.setActivationPolicy(dock ? .regular : .accessory)
        }
        Toggle("菜单栏显示实时网速", isOn: $speed).onChange(of: speed) { m.objectWillChange.send() }
        Toggle("系统通知", isOn: $notify).onChange(of: notify) {
          if notify {
            Task {
              notify =
                (try? await UNUserNotificationCenter.current().requestAuthorization(options: [
                  .alert
                ])) ?? false
            }
          }
        }
        Stepper("收起后每 \(interval) 秒刷新", value: $interval, in: 5...120, step: 5).onChange(
          of: interval
        ) { m.schedule() }
      }
      Section("配置目录") {
        Text(m.folder).textSelection(.enabled)
        HStack {
          Button("选择目录…") {
            let p = NSOpenPanel()
            p.canChooseDirectories = true
            p.canChooseFiles = false
            if p.runModal() == .OK, let path = p.url?.path {
              do {
                _ = try Files(folder: path).names()
                m.folder = path
                m.reload()
              } catch { m.error(error) }
            }
          }
          Button("恢复默认") {
            m.folder = standardFolder
            m.reload()
          }
        }.disabled(m.busy || m.active != nil)
      }
      Section("关于 WGBar 1.0") {
        Button("检测 WireGuard 环境") {
          Task {
            info = await Task.detached {
              do { return try Service.environment() } catch { return error.localizedDescription }
            }.value
          }
        }
        if !info.isEmpty { Text(info).font(.caption).textSelection(.enabled) }
      }
    }.formStyle(.grouped).frame(width: 460, height: 610)
  }
}
struct LogView: View {
  @ObservedObject var m: Model
  var body: some View {
    VStack {
      ScrollView {
        Text(m.logs.joined(separator: "\n")).font(.system(.body, design: .monospaced))
          .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
      }
      HStack {
        Text("仅保留本次运行最近 400 条记录").foregroundStyle(.secondary)
        Spacer()
        Button("复制") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(m.logs.joined(separator: "\n"), forType: .string)
        }
        Button("清空") { m.logs = [] }
      }
    }.padding().frame(minWidth: 500, minHeight: 310)
  }
}

struct HelperSettings: View {
  @ObservedObject var m: Model
  @State private var installed = Bridge.installed
  @State private var status = "正在检查"
  @State private var running = false
  @State private var requested = false
  var body: some View {
    Section("管理员授权") {
      VStack(alignment: .leading, spacing: 8) {
        Label(status, systemImage: "lock.shield")
        Text("安装时需管理员授权。助手只接受本用户绑定版本的 WGBar，日常连接、断开和读取握手无需重复输入密码。更新应用后可能需要重新绑定。").foregroundStyle(
          .secondary
        ).font(.caption).fixedSize(horizontal: false, vertical: true)
        HStack {
          Button(installed ? "更新并重新绑定" : "安装受限助手…") { manage(false) }
          if installed {
            Button("卸载…") { manage(true) }
            Button("检查") { check() }
          }
        }.disabled(running || m.busy || m.active != nil)
        if m.active != nil { Text("请先断开隧道再管理助手。").font(.caption) }
      }
    }.onAppear {
      if !requested && CommandLine.arguments.contains("--setup-helper") && !Bridge.bound
        && Tunnel.current() == nil
      {
        requested = true
        manage(false)
      } else {
        check()
      }
    }
  }
  func check() {
    installed = Bridge.installed
    guard installed else {
      status = "逐次授权"
      return
    }
    guard Bridge.bound else {
      status = "版本未绑定 · 逐次授权"
      return
    }
    Task {
      let ok = await Task.detached { (try? Bridge.request("ping")) == "ready" }.value
      status = ok ? "助手已就绪 · 免重复授权" : "助手不可用，请检查后台项目或重新绑定"
    }
  }
  func manage(_ remove: Bool) {
    guard !remove || m.ask("卸载系统助手并恢复逐次授权？", "卸载") else { return }
    running = true
    m.busy = true
    status = "等待系统授权…"
    Task {
      do { try await Task.detached { try Installation.prepare(remove: remove) }.value } catch {
        m.error((error as? Problem) ?? Problem("助手管理失败"))
      }
      running = false
      m.busy = false
      check()
      m.refresh()
    }
  }
}
