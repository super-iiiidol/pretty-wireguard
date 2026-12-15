import SwiftUI

struct Draft {
  var original: String? = nil
  var name = ""
  var text =
    "[Interface]\nPrivateKey = \nAddress = \n\n[Peer]\nPublicKey = \nEndpoint = \nAllowedIPs = \n"
}

struct Panel: View {
  @ObservedObject var m: Model
  @State private var choosing = false
  @State private var inspecting = false
  @State private var hover: String?
  @State private var draft: Draft?
  @State private var unmasked = false
  @Environment(\.accessibilityReduceMotion) private var still
  @Environment(\.accessibilityReduceTransparency) private var solid
  private var tint: Color {
    switch m.phase {
    case .idle: return .accentColor
    case .online: return .green
    case .failed: return .red
    default: return .orange
    }
  }
  private var action: String {
    m.active != nil ? "断开" : m.selected.isEmpty ? "添加配置" : "连接 " + m.selected
  }
  var body: some View {
    VStack(spacing: 0) {
      if draft != nil {
        editor
      } else {
        home
      }
    }.buttonStyle(.plain).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 16)
      .frame(width: 348).fixedSize(horizontal: false, vertical: true)
      .background(alignment: .topLeading) {
        if !solid {
          RadialGradient(
            colors: [tint.opacity(0.115), .clear], center: UnitPoint(x: 0.19, y: 0.46),
            startRadius: 8, endRadius: 147
          )
          .frame(height: 200).allowsHitTesting(false)
        }
      }
      .onChange(of: draft != nil) { m.objectWillChange.send() }
      .onReceive(NotificationCenter.default.publisher(for: NSPopover.didCloseNotification)) { _ in
        unmasked = false
      }
  }
  private var home: some View {
    VStack(spacing: 0) {
      header
      hero.padding(.vertical, 18)
      if !m.message.isEmpty {
        Text(m.message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(
          .bottom, 10)
      }
      if let old = m.restore {
        Button("重新连接 " + old) { m.change(old) }.foregroundStyle(.blue).disabled(m.busy).padding(
          .bottom, 10)
      }
      HStack(spacing: 0) {
        traffic("下载", "arrow.down", \.rx, .blue)
        Divider().frame(height: m.total == nil ? 18 : 34)
        traffic("上传", "arrow.up", \.tx, .teal)
      }.padding(.vertical, 12)
        .background(.thinMaterial, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.055)) }
        .help(m.report.peers?["interface"] != nil ? "系统网卡统计" : "WireGuard 流量")
      profiles.padding(.top, 16)
      Divider().padding(.vertical, 12)
      HStack(spacing: 16) {
        Button("日志", systemImage: "list.bullet.rectangle") { m.open("日志") }
        Spacer()
        Button("退出", systemImage: "rectangle.portrait.and.arrow.right") { NSApp.terminate(nil) }
          .disabled(m.busy)
      }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 4)
    }
  }
  private var header: some View {
    HStack {
      Button {
        choosing.toggle()
      } label: {
        HStack(spacing: 7) {
          m.menuIcon.preview.font(.system(size: 15, weight: .semibold))
          Text("WireGuard").font(.system(size: 14, weight: .semibold))
          Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(
            .secondary)
        }.frame(height: 28).contentShape(Rectangle())
      }.help("选择菜单栏图标").accessibilityLabel("选择菜单栏图标")
        .popover(isPresented: $choosing, arrowEdge: .bottom) {
          IconGrid(m: m).padding(16).frame(width: 284)
        }
      Spacer()
      Button {
        m.open("设置")
      } label: {
        Image(systemName: "gearshape").font(.system(size: 15, weight: .medium)).frame(
          width: 30, height: 30
        ).contentShape(Circle())
      }.help("设置").accessibilityLabel("设置")
    }.padding(.leading, 4)
  }
  private var hero: some View {
    HStack(spacing: 17) {
      Button {
        if m.active == nil && m.selected.isEmpty {
          m.picker()
        } else {
          m.change(m.active == nil ? m.selected : nil)
        }
      } label: {
        ZStack {
          if m.busy {
            ProgressView().controlSize(.small)
          } else {
            Image(systemName: "power").font(.system(size: 30, weight: .medium, design: .rounded))
              .foregroundStyle(tint)
          }
        }.frame(width: 66, height: 66).contentShape(Circle()).powerGlass(tint)
      }.disabled(m.busy).help(action).accessibilityLabel(action)
        .background { Circle().stroke(tint.opacity(0.24), lineWidth: 1).padding(-5) }
        .animation(still ? nil : .easeInOut(duration: 0.2), value: m.phase)
      VStack(alignment: .leading, spacing: 6) {
        Text(m.phase == .limited ? "隧道已建立" : m.phase.rawValue).font(
          .system(size: 21, weight: .semibold, design: .rounded))
        HStack(spacing: 6) {
          if let t = m.report.tunnel {
            Text(t.name).lineLimit(1)
            Text("·")
            Text(t.start, style: .timer).monospacedDigit().fixedSize()
          } else {
            Text(m.selected.isEmpty ? "添加配置以开始" : m.selected)
          }
        }.foregroundStyle(.secondary).font(.system(size: 13, weight: .medium))
        if m.phase == .limited { Text("握手未知").foregroundStyle(.secondary).font(.caption) }
      }
      Spacer(minLength: 0)
      if m.report.tunnel != nil {
        Button {
          inspecting.toggle()
        } label: {
          Image(systemName: "info.circle").font(.system(size: 16)).foregroundStyle(.secondary)
            .frame(width: 28, height: 30).contentShape(Rectangle())
        }
        .accessibilityLabel("连接详情").help("连接详情")
        .popover(isPresented: $inspecting, arrowEdge: .bottom) { details }
      }
    }.padding(.leading, 10).frame(maxWidth: .infinity, minHeight: 78)
  }
  private var details: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("连接详情").font(.headline)
      if let t = m.report.tunnel {
        LabeledContent("网络接口", value: t.device)
        LabeledContent("内网地址", value: m.report.ip.isEmpty ? "未知" : m.report.ip)
        LabeledContent("最近握手") {
          if let h = m.report.handshake, h > 0 {
            Text(Date(timeIntervalSince1970: Double(h)), style: .relative)
          } else {
            Text(m.report.handshake == nil ? "未知" : "等待握手")
          }
        }
        LabeledContent(
          "流量来源",
          value: m.total == nil ? "未知" : m.report.peers?["interface"] != nil ? "系统网卡" : "WireGuard")
        if !m.report.details.isEmpty {
          Divider()
          Text("服务器与路由").font(.subheadline.bold())
          ViewThatFits(in: .vertical) {
            Text(m.report.details).fixedSize(horizontal: false, vertical: true)
            ScrollView { Text(m.report.details) }
          }.frame(maxHeight: 160)
        }
      }
    }.textSelection(.enabled).padding(16).frame(width: 296).fixedSize(
      horizontal: false, vertical: true)
  }
  private var profiles: some View {
    VStack(spacing: 6) {
      HStack(spacing: 2) {
        Text("VPN 配置").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        Spacer()
        Menu {
          Button("导入 .conf…", systemImage: "square.and.arrow.down") { m.picker() }
          Button("新建配置", systemImage: "plus") { start(Draft()) }
        } label: {
          Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).frame(
            width: 26, height: 26
          ).contentShape(Circle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 26)
          .help("导入或新建配置").accessibilityLabel("导入或新建配置").disabled(m.busy)
      }.padding(.leading, 4)
      if m.names.isEmpty {
        Button("导入 .conf 文件", systemImage: "square.and.arrow.down") { m.picker() }
          .foregroundStyle(.tint).frame(maxWidth: .infinity).frame(height: 38).disabled(m.busy)
      } else {
        ScrollView {
          VStack(spacing: 2) {
            ForEach(m.names, id: \.self) { n in
              let active = m.active == n
              let external = m.report.external.contains(n)
              let selected = n == m.selected
              HStack(spacing: 6) {
                Button {
                  m.change(active ? nil : n)
                } label: {
                  HStack(spacing: 10) {
                    Image(systemName: active ? m.icon : selected ? "circle.inset.filled" : "circle")
                      .font(.system(size: 15)).foregroundStyle(
                        active ? tint : selected ? Color.accentColor : Color.secondary)
                    Text(n).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(external ? "外部隧道" : active ? "断开" : m.active == nil ? "连接" : "切换")
                      .font(.callout).foregroundStyle(.secondary).fixedSize()
                  }.padding(.leading, 12).frame(height: 40).contentShape(Rectangle())
                }.disabled(m.busy || external)
                Menu {
                  Button("查看与编辑", systemImage: "pencil") { edit(n) }
                  Button("导出…", systemImage: "square.and.arrow.up") { m.export(n) }
                  Button("在 Finder 中显示", systemImage: "folder") { m.reveal(n) }
                  Divider()
                  Button("删除…", systemImage: "trash", role: .destructive) { m.delete(n) }
                    .disabled(active || external)
                } label: {
                  Image(systemName: "ellipsis.circle").font(.system(size: 14))
                    .foregroundStyle(.secondary).frame(width: 22, height: 26)
                    .contentShape(Rectangle())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22)
                  .padding(.trailing, 8).accessibilityLabel("管理 \(n)").help("管理 \(n)")
                  .disabled(m.busy)
              }
              .background(
                hover == n
                  ? Color.primary.opacity(0.09)
                  : active || selected ? Color.primary.opacity(0.05) : .clear,
                in: .rect(cornerRadius: 12)
              )
              .onHover { inside in
                if inside { hover = n } else if hover == n { hover = nil }
              }
            }
          }
        }.scrollBounceBehavior(.basedOnSize).frame(height: CGFloat(min(5, m.names.count) * 42 - 2))
      }
    }
  }
  private var editor: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 4) {
        Button {
          close()
        } label: {
          Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).frame(
            width: 26, height: 26
          ).contentShape(Rectangle())
        }.help("返回配置列表").accessibilityLabel("返回配置列表")
        Text(draft?.original == nil ? "新建配置" : "编辑配置").font(
          .system(size: 14, weight: .semibold)
        ).lineLimit(1)
        Spacer(minLength: 0)
      }.padding(.leading, 2)
      TextField("配置名称（不含 .conf）", text: field(\.name)).textFieldStyle(.roundedBorder)
        .font(.system(size: 13)).autocorrectionDisabled().accessibilityLabel("配置名称")
      Toggle("显示密钥并编辑", isOn: $unmasked).font(.callout).foregroundStyle(.secondary)
      Group {
        if unmasked {
          TextEditor(text: field(\.text)).font(.system(.body, design: .monospaced))
            .autocorrectionDisabled().accessibilityLabel("配置内容")
        } else {
          ScrollView {
            Text((try? Config(draft?.text ?? "").masked) ?? "开启「显示密钥并编辑」后可修改配置。")
              .font(.system(.body, design: .monospaced))
              .frame(maxWidth: .infinity, alignment: .leading)
              .textSelection(.enabled)
          }.accessibilityLabel("配置内容（已遮蔽密钥）")
        }
      }.padding(8).frame(height: 200, alignment: .topLeading)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.08)) }
      HStack(spacing: 8) {
        Text("保存时规范格式并移除注释").font(.caption).foregroundStyle(.secondary)
        Spacer(minLength: 4)
        Button("取消") { close() }.buttonStyle(.bordered)
        Button("保存") { save() }.buttonStyle(.borderedProminent).disabled(m.busy)
          .keyboardShortcut(.defaultAction)
      }
    }
  }
  private func field(_ key: WritableKeyPath<Draft, String>) -> Binding<String> {
    Binding(
      get: { draft?[keyPath: key] ?? "" },
      set: { value in draft?[keyPath: key] = value }
    )
  }
  private func start(_ d: Draft) {
    unmasked = false
    draft = d
  }
  private func close() {
    unmasked = false
    draft = nil
  }
  private func edit(_ n: String) {
    do {
      start(Draft(original: n, name: n, text: try m.files.read(n).text))
    } catch { m.error(error) }
  }
  private func save() {
    guard let d = draft else { return }
    do {
      if try m.save(Config(d.text), name: d.name, original: d.original) { close() }
    } catch { m.error(error) }
  }
  private func traffic(
    _ title: String, _ symbol: String, _ key: KeyPath<Counts, Double>, _ color: Color
  ) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 4) {
        Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
        Text(title)
        Spacer(minLength: 2)
        Text(
          m.total.map { Counts.format($0[keyPath: key]) } ?? Counts.format(0)
        ).monospacedDigit().lineLimit(1).foregroundStyle(.primary)
      }.font(m.total == nil ? .callout : .caption).foregroundStyle(.secondary)
      if m.total != nil {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
          let parts = Counts.format(m.rate[keyPath: key]).split(separator: " ")
          Text(parts[0]).font(.system(size: 20, weight: .semibold, design: .rounded))
            .monospacedDigit()
          Text(String(parts[1]) + "/s").font(.caption).foregroundStyle(.secondary)
        }.lineLimit(1).minimumScaleFactor(0.76)
        Canvas { ctx, size in
          let values = m.history.map { $0[keyPath: key] }
          guard values.count >= 2 else { return }
          let peak = max(1, values.max() ?? 0)
          var p = Path()
          for (i, v) in values.enumerated() {
            let pt = CGPoint(
              x: size.width * Double(i) / Double(values.count - 1),
              y: 1 + (size.height - 2) * (1 - v / peak))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
          }
          ctx.stroke(
            p, with: .color(color),
            style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
          p.addLine(to: CGPoint(x: size.width, y: size.height))
          p.addLine(to: CGPoint(x: 0, y: size.height))
          p.closeSubpath()
          ctx.fill(
            p,
            with: .linearGradient(
              Gradient(colors: [color.opacity(0.22), .clear]), startPoint: .zero,
              endPoint: CGPoint(x: 0, y: size.height)))
        }.frame(height: 16)
      }
    }.padding(.horizontal, 15).frame(maxWidth: .infinity, alignment: .leading)
  }
}

extension View {
  @ViewBuilder fileprivate func powerGlass(_ tint: Color) -> some View {
    if #available(macOS 26, *) {
      glassEffect(.regular.tint(tint.opacity(0.09)).interactive(), in: Circle())
    } else {
      background(.regularMaterial, in: Circle()).overlay(Circle().stroke(tint.opacity(0.32)))
    }
  }
}
