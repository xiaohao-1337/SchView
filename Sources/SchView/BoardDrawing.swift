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
        calibratedHue: CGFloat((layer % 360 * 47) % 360) / 360,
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
    case segment(CGPoint, CGPoint)
    case polyline(DrawingPoints)
    case rectangle(CGRect)
    case ellipse(CGRect)
  }

  private enum Fill {
    case ellipse(CGRect)
    case rectangle(CGRect)
    case polygon(DrawingPoints)
  }

  private enum Shape {
    case pad(CGRect, net: Int?)
    case stroke(Stroke, CGFloat)
    case fill(Fill, hole: CGRect?)
    case legend(Legend)
  }

  private struct Entry {
    let index, ink: Int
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

  private let bands = BoardBands()
  private let page: Sheet
  private var styles: [Style] = []
  private static let padHighlight = CGColor(srgbRed: 0.1, green: 1, blue: 0.9, alpha: 1)
  private var visibleHighlights: [CGRect] = []
  private var lastVisibility: BoardVisibility?
  private var visibleEntries = DrawingRegions<Entry>()
  private var localRegion = CGRect.null
  private var localNet: Int?
  private var localGeometry: [Int] = []
  private var localOverlays: [Int] = []

  init(_ page: Sheet) {
    self.page = page
  }

  private func updateVisibility(_ next: BoardVisibility) {
    guard lastVisibility != next else { return }
    localRegion = .null
    localGeometry.removeAll()
    localOverlays.removeAll()
    styles.removeAll(keepingCapacity: true)
    var groups = [BoardObject: [Int]]()
    for (i, item) in page.items.enumerated() {
      guard let layer = item.layer, let kind = BoardObject(item: item),
        next.shows(layer: layer, ref: item.ref, object: kind.rawValue) else { continue }
      groups[kind, default: []].append(i)
    }
    let count = groups.values.reduce(0) { $0 + $1.count }
    // Local pans reuse ordered candidates. Only large boards need a second spatial index.
    visibleEntries = DrawingRegions(capacity: count, indexed: count > 32_768)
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
        visibleEntries.append(Entry(index: i, ink: slot, shape: shape), in: bounds.insetBy(dx: -pad, dy: -pad))
      }
    }
    lastVisibility = next
  }

  private static func geometry(
    _ item: DrawingItem, kind: BoardObject, first: CGPoint, bounds: CGRect
  ) -> Shape {
    let width = item.strokeWidth ?? 0
    if item.filled != true && item.points.count == 2 && item.kind != "footprint" && kind != .via {
      return .stroke(.segment(first, item.points[1]), width)
    }
    let hole = item.hole.flatMap { size -> CGRect? in
      guard size > 0 else { return nil }
      let box = bounds.insetBy(dx: -width / 2, dy: -width / 2)
      return CGRect(x: box.midX - size / 2, y: box.midY - size / 2, width: size, height: size)
    }
    // The Allegro reader represents a pad by its placed bounding rectangle.
    if kind == .pad && item.filled == true { return .pad(bounds, net: item.net) }
    if kind == .via && item.filled == true { return .fill(.ellipse(bounds), hole: hole) }

    if item.kind == "footprint" {
      if item.filled == true { return .fill(.rectangle(bounds), hole: hole) }
      return .stroke(.rectangle(bounds), width)
    }
    if kind == .via { return .stroke(.ellipse(bounds), width) }
    if item.filled == true { return .fill(.polygon(item.points), hole: hole) }
    return .stroke(.polyline(item.points), width)
  }

  private func prepareLocalRegion(_ viewport: CGRect, activeNet: Int?) {
    if localNet == activeNet, localRegion.contains(viewport),
      localRegion.width <= 2 * viewport.width, localRegion.height <= 2 * viewport.height { return }
    localNet = activeNet
    localRegion = viewport.insetBy(dx: -viewport.width / 8, dy: -viewport.height / 8)
    localGeometry.removeAll(keepingCapacity: true)
    localOverlays.removeAll(keepingCapacity: true)
    // Legends follow all geometry in paint order. Highlighted pads go above legends.
    visibleEntries.forEachIndexed(in: localRegion) { i, entry, _ in
      switch entry.shape {
      case .legend: localOverlays.append(i)
      case .pad(_, let net) where activeNet != nil && net == activeNet: localOverlays.append(i)
      default: localGeometry.append(i)
      }
    }
  }

  private func denseRegion(_ viewport: CGRect, minimum: Int) -> Bool {
    guard localGeometry.count >= minimum else { return false }
    var count = 0
    for i in localGeometry where viewport.intersects(visibleEntries.bounds(at: i)) {
      count += 1
      if count == minimum { return true }
    }
    return false
  }

  private struct Painter {
    let ctx: CGContext
    let background: CGColor
    let minimumWidth: CGFloat
    var segment = [CGPoint.zero, CGPoint.zero]
    var strokeInk = -1
    var strokeWidth: CGFloat = 0

    private func addPolyline(_ points: DrawingPoints) {
      ctx.move(to: points[0])
      for i in 1..<points.count { ctx.addLine(to: points[i]) }
    }

    mutating func paint(_ entry: Entry, color: CGColor) {
      switch entry.shape {
      case .pad(let box, _):
        ctx.setFillColor(color)
        ctx.fill(box)
      case .stroke(let outline, let width):
        if strokeInk != entry.ink {
          ctx.setStrokeColor(color)
          strokeInk = entry.ink
        }
        let line = max(minimumWidth, width)
        if strokeWidth != line {
          ctx.setLineWidth(line)
          strokeWidth = line
        }
        switch outline {
        case .segment(let a, let b):
          segment[0] = a
          segment[1] = b
          ctx.strokeLineSegments(between: segment)
          return
        case .polyline(let points): addPolyline(points)
        case .rectangle(let box): ctx.addRect(box)
        case .ellipse(let box): ctx.addEllipse(in: box)
        }
        ctx.strokePath()
      case .fill(let fill, let hole):
        ctx.setFillColor(color)
        switch fill {
        case .ellipse(let box): ctx.fillEllipse(in: box)
        case .rectangle(let box): ctx.fill(box)
        case .polygon(let points):
          addPolyline(points)
          ctx.closePath()
          ctx.fillPath()
        }
        if let hole {
          ctx.setFillColor(background)
          ctx.fillEllipse(in: hole)
        }
      case .legend: break
      }
    }
  }

  @MainActor func draw(workspace: Workspace, in ctx: CGContext, scale: CGFloat, bitmapBounds: CGRect? = nil) {
    updateVisibility(workspace.boardVisibility)
    let clip = ctx.boundingBoxOfClipPath
    let viewport = clip.insetBy(dx: -3 / scale, dy: -3 / scale)
    let frame = bitmapBounds?.applying(ctx.ctm.inverted()).insetBy(dx: -3 / scale, dy: -3 / scale) ?? viewport
    let selected = workspace.view.selected
    let backgroundColor = Self.background.cgColor
    let inks = styles.map { $0.resolve() }
    let minimumWidth = 0.8 / scale
    let activeNet = workspace.activeNet
    visibleHighlights.removeAll(keepingCapacity: true)
    let local = frame.width * 2 < page.width || frame.height * 2 < page.height
    var painter = Painter(ctx: ctx, background: backgroundColor, minimumWidth: minimumWidth)
    func draw(_ entry: Entry) {
      let ink = inks[entry.ink]
      switch entry.shape {
      case .pad(let box, let net) where activeNet != nil && net == activeNet:
        visibleHighlights.append(box)
      case .legend(let legend):
        guard legend.height * scale >= 3 || entry.index == selected else { return }
        ctx.saveGState()
        ctx.concatenate(legend.transform)
        legend.text.draw(at: legend.origin, withAttributes: [.font: Self.font, .foregroundColor: ink.text])
        ctx.restoreGState()
      default:
        painter.paint(entry, color: ink.color)
      }
    }
    if local {
      prepareLocalRegion(frame, activeNet: activeNet)
      let zoom = workspace.view.zoom
      let parallel = zoom >= 4 && denseRegion(viewport, minimum: zoom >= 8 ? 256 : 1024) &&
        bands.draw(in: ctx, background: backgroundColor, wholeBitmap: bitmapBounds != nil) {
          [visibleEntries, localGeometry] band, region in
          // Bounds already include the stroke. Keep a fringe for hairlines and antialiasing.
          let fringe = minimumWidth / 2 + 1 / min(band.ctm.a, -band.ctm.d)
          let area = region.insetBy(dx: -fringe, dy: -fringe)
          var tile = Painter(ctx: band, background: backgroundColor, minimumWidth: minimumWidth)
          visibleEntries.forEach(in: area, among: localGeometry) { entry in
            tile.paint(entry, color: inks[entry.ink].color)
          }
        }
      if !parallel {
        bands.clear()
        visibleEntries.forEach(in: viewport, among: localGeometry, draw)
      }
      visibleEntries.forEach(in: viewport, among: localOverlays, draw)
    } else {
      bands.clear()
      visibleEntries.forEach(in: viewport) { entry, _ in draw(entry) }
    }
    if !visibleHighlights.isEmpty {
      ctx.setFillColor(Self.padHighlight)
      ctx.fill(visibleHighlights)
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
