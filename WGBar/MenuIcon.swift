import SwiftUI

enum MenuIcon: String, CaseIterable, Identifiable {
  case shield = "shield"
  case lock = "lock"
  case key = "key"
  case secure = "lock.shield"
  case fingerprint = "touchid"
  case world = "globe"
  case network = "network"
  case wifi = "wifi"
  case antenna = "antenna.radiowaves.left.and.right"
  case link = "link"
  case tunnel = "arrow.left.arrow.right"
  case bolt = "bolt.fill"
  case power = "power"
  case speed = "speedometer"
  case wave = "waveform"
  case paper = "paperplane"
  case planet = "globe.asia.australia.fill"
  case orbit = "circle.hexagongrid.fill"
  case compass = "location.north.fill"
  case terminal = "terminal"
  var id: String { rawValue }
  var title: String {
    switch self {
    case .shield: "盾牌"
    case .lock: "挂锁"
    case .key: "钥匙"
    case .secure: "安全盾"
    case .fingerprint: "指纹"
    case .world: "经纬线"
    case .network: "网络"
    case .wifi: "无线网络"
    case .antenna: "天线"
    case .link: "链接"
    case .tunnel: "双向传输"
    case .bolt: "闪电"
    case .power: "电源"
    case .speed: "仪表盘"
    case .wave: "波形"
    case .paper: "纸飞机"
    case .planet: "地球"
    case .orbit: "蜂巢"
    case .compass: "指北针"
    case .terminal: "终端"
    }
  }
  // Draw the radio mark at its final point size so the arcs have even optical spacing.
  private static func radio(_ ink: NSColor) {
    ink.setFill()
    ink.setStroke()
    NSBezierPath(ovalIn: NSRect(x: 8, y: 7, width: 4, height: 4)).fill()
    for radius in [5.0, 8.5] {
      for angle in [0.0, 180.0] {
        let p = NSBezierPath()
        p.lineWidth = 1.65
        p.lineCapStyle = .round
        p.appendArc(
          withCenter: NSPoint(x: 10, y: 9), radius: radius, startAngle: angle - 47,
          endAngle: angle + 47)
        p.stroke()
      }
    }
  }
  func image(for phase: Phase, color: NSColor) -> NSImage? {
    guard
      let symbol = NSImage(systemSymbolName: rawValue, accessibilityDescription: title)?
        .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
    else { return nil }
    let idle = phase == .idle
    let result = NSImage(size: NSSize(width: idle ? 20 : 28, height: 18), flipped: false) { _ in
      let ink: NSColor = idle ? .black : .labelColor
      if self == .antenna {
        Self.radio(ink)
      } else {
        let scale = min(19 / symbol.size.width, 17 / symbol.size.height)
        let w = symbol.size.width * scale
        let h = symbol.size.height * scale
        let rect = NSRect(x: 10 - w / 2, y: 9 - h / 2, width: w, height: h)
        symbol.withSymbolConfiguration(.init(paletteColors: [ink]))?.draw(in: rect)
      }
      if !idle {
        let r = NSRect(x: 21, y: 6, width: 6, height: 6)
        color.setFill()
        color.setStroke()
        switch phase {
        case .online: NSBezierPath(ovalIn: r).fill()
        case .failed:
          NSBezierPath(
            roundedRect: NSRect(x: 22.8, y: 8, width: 2.4, height: 6), xRadius: 1.2, yRadius: 1.2
          ).fill()
          NSBezierPath(ovalIn: NSRect(x: 22.8, y: 4, width: 2.4, height: 2.4)).fill()
        default:
          let ring = NSBezierPath(ovalIn: r.insetBy(dx: 0.7, dy: 0.7))
          ring.lineWidth = 1.6
          ring.stroke()
        }
      }
      return true
    }
    result.isTemplate = idle
    result.accessibilityDescription = title + " · " + phase.rawValue
    return result
  }
  @ViewBuilder var preview: some View {
    if self == .antenna, let image = image(for: .idle, color: .labelColor) {
      Image(nsImage: image)
    } else {
      Image(systemName: rawValue)
    }
  }
}
struct IconGrid: View {
  @ObservedObject var m: Model
  @State private var hovered: MenuIcon?
  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Text("菜单栏图标").font(.headline)
        Spacer()
        Text((hovered ?? m.menuIcon).title).foregroundStyle(.secondary)
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6)
      {
        ForEach(MenuIcon.allCases) { icon in
          let selected = icon == m.menuIcon
          Button {
            m.menuIcon = icon
          } label: {
            icon.preview.font(.system(size: 18, weight: .medium))
              .foregroundStyle(selected ? Color.accentColor : Color.primary)
              .frame(maxWidth: .infinity).frame(height: 37)
              .background(
                selected
                  ? Color.accentColor.opacity(0.15)
                  : hovered == icon ? Color.primary.opacity(0.08) : Color.clear,
                in: .rect(cornerRadius: 10)
              )
              .overlay {
                if selected {
                  RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
              }
              .contentShape(Rectangle())
          }.buttonStyle(.plain).help(icon.title).accessibilityLabel(icon.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .onHover { inside in
              if inside { hovered = icon } else if hovered == icon { hovered = nil }
            }
        }
      }
    }
  }
}
