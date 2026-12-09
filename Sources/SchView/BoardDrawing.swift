import AppKit

enum BoardObject: String, CaseIterable {
  case fill, track, graphic, pad, via, outline, footprint, legend

  init?(item: DrawingItem) {
    self.init(rawValue: item.kind == "symbolGraphic" ? "footprint" : item.kind)
  }

  var title: String {
    switch self {
    case .fill: return L10n.text("Copper contours")
    case .track: return L10n.text("Tracks")
    case .graphic: return L10n.text("Graphics")
    case .pad: return L10n.text("Pads")
    case .via: return L10n.text("Vias")
    case .outline: return L10n.text("Board outline")
    case .footprint: return L10n.text("Component symbols")
    case .legend: return L10n.text("Silkscreen and labels")
    }
  }
}

struct BoardVisibility: Equatable {
  let layers: Set<Int>
  let components, objects: Set<String>

  func shows(layer: Int, ref: String?, object: String) -> Bool {
    if layers.contains(layer) || objects.contains(object) { return false }
    if let ref, components.contains(ref) { return false }
    return true
  }
}

final class BoardDrawing {
  static let background = NSColor(srgbRed: 0.065, green: 0.09, blue: 0.105, alpha: 1)
  private static let font = NSFont.systemFont(ofSize: 16, weight: .medium)

  static func color(_ layer: Int) -> NSColor {
    switch layer {
    case 0x600: return .systemRed
    case 0x10000: return .systemOrange
    case 0x9f7, 0xdfb: return .white
    case 0x9f6, 0xdfa: return .systemTeal
    default:
      return NSColor(
        calibratedHue: CGFloat((layer * 47) % 360) / 360,
        saturation: 0.48, brightness: 0.85, alpha: 1)
    }
  }

  private static func textGeometry(_ item: DrawingItem) -> (CGAffineTransform, CGRect) {
    let origin = item.points.first ?? .zero
    let size = ((item.text ?? "") as NSString).size(withAttributes: [.font: font])
    let factor = max(1, item.height ?? 1) / max(1, size.height)
    let transform = CGAffineTransform(translationX: origin.x, y: origin.y)
      .rotated(by: (item.angle ?? 0) * .pi / 180)
      .scaledBy(x: item.mirrored == true ? -factor : factor, y: factor)
    let x = item.align == "center" ? -size.width / 2 : (item.align == "right" ? -size.width : 0)
    return (transform, CGRect(x: x, y: -size.height, width: size.width, height: size.height))
  }
  static func textBounds(_ item: DrawingItem) -> CGRect {
    let (transform, rect) = textGeometry(item)
    return rect.applying(transform)
  }

  private final class Legend {
    let transform: CGAffineTransform
    let origin: CGPoint
    let text: NSString
    let height: CGFloat

    init(_ item: DrawingItem, transform: CGAffineTransform, origin: CGPoint) {
      self.transform = transform
      self.origin = origin
      text = (item.text ?? "") as NSString
      height = item.height ?? 0
    }
  }

  private enum Stroke {
    case segment([CGPoint])
    case path(CGPath)
  }

  private enum Fill {
    case ellipse(CGRect)
    case path(CGPath)
  }

  private enum Shape {
    case stroke(Stroke, CGFloat)
    case fill(Fill, hole: CGRect?)
    case legend(Legend)
  }

  private struct Entry {
    let index, layer, ink: Int
    let object: BoardObject
    let bounds: CGRect
    let shape: Shape
  }

  private struct Style: Hashable {
    let layer: Int
    let alpha: CGFloat

    init(layer: Int, kind: BoardObject, item: DrawingItem) {
      self.layer = layer
      if kind == .legend {
        alpha = 1
      } else if item.filled == true {
        alpha = kind == .fill ? 0.4 : 0.9
      } else {
        alpha = item.kind == "footprint" ? 0.65 : 1
      }
    }

    func resolve() -> (color: CGColor, text: NSColor) {
      let base = BoardDrawing.color(layer)
      let color = alpha == 1 ? base : base.withAlphaComponent(alpha)
      return (color.cgColor, color)
    }
  }

  private let page: Sheet
  private let entries: [Entry]
  private let styles: [Style]
  private var lastVisibility: BoardVisibility?
  private var visibleEntries = DrawingRegions<Int>()

  init(_ page: Sheet) {
    self.page = page
    var groups = [BoardObject: [Int]]()
    for (i, item) in page.items.enumerated() {
      if let kind = BoardObject(item: item) { groups[kind, default: []].append(i) }
    }
    var entries: [Entry] = []
    entries.reserveCapacity(page.items.count)
    var styles: [Style] = []
    var slots: [Style: Int] = [:]
    for kind in BoardObject.allCases {
      for i in groups[kind] ?? [] {
        let item = page.items[i]
        guard let first = item.points.first, let layer = item.layer else { continue }
        let shape: Shape
        let bounds: CGRect
        if kind == .legend {
          let (transform, rect) = Self.textGeometry(item)
          bounds = rect.applying(transform)
          shape = .legend(Legend(item, transform: transform, origin: rect.origin))
        } else {
          bounds = item.bounds
          shape = Self.geometry(item, kind: kind, first: first, bounds: bounds)
        }
        let style = Style(layer: layer, kind: kind, item: item)
        let slot = slots[style] ?? styles.count
        if slot == styles.count {
          slots[style] = slot
          styles.append(style)
        }
        let pad = (item.strokeWidth ?? 0) / 2
        entries.append(Entry(index: i, layer: layer, ink: slot, object: kind,
                             bounds: bounds.insetBy(dx: -pad, dy: -pad), shape: shape))
      }
    }
    self.entries = entries
    self.styles = styles
  }

  private static func geometry(
    _ item: DrawingItem, kind: BoardObject, first: CGPoint, bounds: CGRect
  ) -> Shape {
    let width = item.strokeWidth ?? 0
    if item.filled != true && item.points.count == 2 && item.kind != "footprint" && kind != .via {
      return .stroke(.segment(item.points), width)
    }
    let hole = item.hole.flatMap { size -> CGRect? in
      guard size > 0 else { return nil }
      let box = bounds.insetBy(dx: -width / 2, dy: -width / 2)
      return CGRect(x: box.midX - size / 2, y: box.midY - size / 2, width: size, height: size)
    }
    if kind == .via && item.filled == true { return .fill(.ellipse(bounds), hole: hole) }

    let path = CGMutablePath()
    switch kind {
    case .footprint where item.kind == "footprint": path.addRect(bounds)
    case .via: path.addEllipse(in: bounds)
    default:
      path.move(to: first)
      for point in item.points.dropFirst() { path.addLine(to: point) }
      if item.filled == true { path.closeSubpath() }
    }
    if item.filled == true { return .fill(.path(path), hole: hole) }
    return .stroke(.path(path), width)
  }

  private func updateVisibility(_ next: BoardVisibility) {
    guard lastVisibility != next else { return }
    var regions = DrawingRegions<Int>()
    for (i, entry) in entries.enumerated() {
      if next.shows(layer: entry.layer, ref: page.items[entry.index].ref, object: entry.object.rawValue) {
        regions.append(i, in: entry.bounds)
      }
    }
    visibleEntries = regions
    lastVisibility = next
  }

  @MainActor func draw(workspace: Workspace, in ctx: CGContext, scale: CGFloat) {
    updateVisibility(workspace.boardVisibility)
    let viewport = ctx.boundingBoxOfClipPath.insetBy(dx: -3 / scale, dy: -3 / scale)
    let selected = workspace.view.selected
    let backgroundColor = Self.background.cgColor
    let inks = styles.map { $0.resolve() }
    let minimumWidth = 0.8 / scale
    visibleEntries.forEach(in: viewport) { i, _ in
      let entry = entries[i]
      let ink = inks[entry.ink]
      switch entry.shape {
      case .stroke(let outline, let width):
        ctx.setStrokeColor(ink.color)
        ctx.setLineWidth(max(minimumWidth, width))
        switch outline {
        case .segment(let points): ctx.strokeLineSegments(between: points)
        case .path(let path):
          ctx.addPath(path)
          ctx.strokePath()
        }
      case .fill(let fill, let hole):
        ctx.setFillColor(ink.color)
        switch fill {
        case .ellipse(let box): ctx.fillEllipse(in: box)
        case .path(let path):
          ctx.addPath(path)
          ctx.fillPath()
        }
        if let hole {
          ctx.setFillColor(backgroundColor)
          ctx.fillEllipse(in: hole)
        }
      case .legend(let legend):
        guard legend.height * scale >= 3 || entry.index == selected else { return }
        ctx.saveGState()
        ctx.concatenate(legend.transform)
        legend.text.draw(at: legend.origin, withAttributes: [.font: Self.font, .foregroundColor: ink.text])
        ctx.restoreGState()
      }
    }
    if let item = workspace.selection, workspace.boardItemVisible(item) {
      let box = item.kind == "legend" ? Self.textBounds(item) : item.bounds
      let ring = box.insetBy(dx: -5 / scale, dy: -5 / scale)
      ctx.setFillColor(NSColor.yellow.withAlphaComponent(0.20).cgColor)
      ctx.fill(ring)
      ctx.setStrokeColor(NSColor.black.cgColor)
      ctx.stroke(ring, width: 4 / scale)
      ctx.setStrokeColor(NSColor.yellow.cgColor)
      ctx.stroke(ring, width: 2 / scale)
    }
  }
}
