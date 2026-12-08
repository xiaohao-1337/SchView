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

enum BoardDrawing {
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
    let origin = item.vertices.first ?? .zero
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

  struct Entry {
    let index: Int
    let bounds: CGRect
    let path: CGPath?
  }

  static func prepare(_ page: Sheet) -> [Entry] {
    var groups = [BoardObject: [Entry]]()
    for (i, item) in page.items.enumerated() {
      guard let kind = BoardObject(item: item), let first = item.vertices.first else { continue }
      let path = CGMutablePath()
      var bounds = item.bounds
      switch kind {
      case .legend: bounds = textBounds(item)
      case .footprint where item.kind == "footprint": path.addRect(bounds)
      case .via: path.addEllipse(in: bounds)
      default:
        path.move(to: first)
        for point in item.vertices.dropFirst() { path.addLine(to: point) }
        if item.filled == true { path.closeSubpath() }
      }
      let pad = (item.strokeWidth ?? 0) / 2
      groups[kind, default: []].append(
        Entry(
          index: i, bounds: bounds.insetBy(dx: -pad, dy: -pad),
          path: kind == .legend ? nil : path))
    }
    return BoardObject.allCases.flatMap { groups[$0] ?? [] }
  }

  @MainActor static func draw(
    _ entries: [Entry], page: Sheet, workspace: Workspace,
    in ctx: CGContext, scale: CGFloat
  ) {
    let viewport = ctx.boundingBoxOfClipPath.insetBy(dx: -3 / scale, dy: -3 / scale)
    for entry in entries where entry.bounds.intersects(viewport) {
      let item = page.items[entry.index]
      guard workspace.boardItemVisible(item), let layer = item.layer else { continue }
      let ink = color(layer)
      if let path = entry.path {
        ctx.addPath(path)
        if item.filled == true {
          ctx.setFillColor(ink.withAlphaComponent(item.kind == "fill" ? 0.4 : 0.9).cgColor)
          ctx.fillPath()
          if let hole = item.hole, hole > 0 {
            let box = entry.bounds
            ctx.setFillColor(background.cgColor)
            ctx.fillEllipse(
              in: CGRect(x: box.midX - hole / 2, y: box.midY - hole / 2, width: hole, height: hole))
          }
        } else {
          ctx.setStrokeColor(
            (item.kind == "footprint" ? ink.withAlphaComponent(0.65) : ink).cgColor)
          ctx.setLineWidth(max(0.8 / scale, item.strokeWidth ?? 0))
          ctx.strokePath()
        }
      } else if (item.height ?? 0) * scale >= 3 || entry.index == workspace.view.selected {
        let (transform, rect) = textGeometry(item)
        ctx.saveGState()
        ctx.concatenate(transform)
        ((item.text ?? "") as NSString).draw(
          at: rect.origin, withAttributes: [.font: font, .foregroundColor: ink])
        ctx.restoreGState()
      }
    }
    if let item = workspace.selection, workspace.boardItemVisible(item) {
      let box = item.kind == "legend" ? textBounds(item) : item.bounds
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
