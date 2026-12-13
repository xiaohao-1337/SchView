import AppKit
import CoreText

/// A sheet-space label. Measurement and drawing use the same shaped glyphs, including fallback fonts.
struct SheetLabel {
  let item: Int
  let kind: String
  let angle: CGFloat
  let fontSize: CGFloat
  private let lines: [(line: CTLine, baseline: CGPoint)]
  let sourceBounds: CGRect
  private(set) var anchor: CGPoint
  private(set) var bounds: CGRect
  fileprivate var needsHalo = false

  init?(_ drawing: DrawingItem, item: Int) {
    guard drawing.isLabel,
      let text = drawing.text, let origin = drawing.points.first, !text.isEmpty
    else { return nil }
    self.item = item
    kind = drawing.kind
    anchor = origin
    angle = -CGFloat(drawing.turns ?? 0) * .pi / 2
    fontSize = max(3, drawing.height ?? 7)
    let font = NSFont.systemFont(
      ofSize: fontSize, weight: kind == "referenceText" ? .semibold : .regular)
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
    ]
    let rows = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map {
      CTLineCreateWithAttributedString(NSAttributedString(string: String($0), attributes: attrs))
    }
    let width = rows.lazy.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
    let x = drawing.align == "center" ? -width / 2 : drawing.align == "right" ? -width : 0
    let lineHeight = ceil(font.ascender - font.descender + font.leading)
    var ink = CGRect.null
    var shaped: [(CTLine, CGPoint)] = []
    for (i, row) in rows.enumerated() {
      let y = font.descender - CGFloat(rows.count - 1 - i) * lineHeight
      shaped.append((row, CGPoint(x: x, y: y)))
      let glyphs = CTLineGetBoundsWithOptions(row, .useGlyphPathBounds)
      if !glyphs.isEmpty {
        ink = ink.union(
          CGRect(
            x: x + glyphs.minX, y: y - glyphs.maxY,
            width: glyphs.width, height: glyphs.height))
      }
    }
    guard !ink.isNull else { return nil }
    lines = shaped
    sourceBounds = ink.applying(CGAffineTransform(rotationAngle: angle))
      .offsetBy(dx: origin.x, dy: origin.y)
    bounds = sourceBounds
  }

  fileprivate mutating func move(by offset: CGPoint) {
    anchor.x += offset.x
    anchor.y += offset.y
    bounds = sourceBounds.offsetBy(dx: offset.x, dy: offset.y)
  }

  func draw(in ctx: CGContext, palette: SheetPalette, highlighting: Bool) {
    ctx.saveGState()
    defer { ctx.restoreGState() }
    ctx.translateBy(x: anchor.x, y: anchor.y)
    ctx.rotate(by: angle)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textMatrix = .identity
    if needsHalo || highlighting {
      ctx.setTextDrawingMode(.stroke)
      ctx.setLineWidth(fontSize * 0.18)
      ctx.setStrokeColor(palette.paper.cgColor)
      for (line, p) in lines {
        ctx.textPosition = CGPoint(x: p.x, y: -p.y)
        CTLineDraw(line, ctx)
      }
    }
    ctx.setTextDrawingMode(.fill)
    ctx.setFillColor((kind == "alias" ? palette.wire : palette.ink).cgColor)
    for (line, p) in lines {
      ctx.textPosition = CGPoint(x: p.x, y: -p.y)
      CTLineDraw(line, ctx)
    }
  }
}

private struct Obstacle {
  let bounds: CGRect
  let segment: (CGPoint, CGPoint)?
  let weight: CGFloat
  let electrical: Bool

  init(_ bounds: CGRect, weight: CGFloat) {
    self.bounds = bounds
    segment = nil
    self.weight = weight
    electrical = false
  }

  init(_ a: CGPoint, _ b: CGPoint, clearance: CGFloat, weight: CGFloat, electrical: Bool = false) {
    bounds = CGRect(
      x: min(a.x, b.x), y: min(a.y, b.y),
      width: abs(b.x - a.x), height: abs(b.y - a.y)
    )
    .insetBy(dx: -clearance, dy: -clearance)
    segment = (a, b)
    self.weight = weight
    self.electrical = electrical
  }

  func crossesInk(_ box: CGRect) -> Bool {
    guard electrical, let (a, b) = segment,
      max(a.x, b.x) > box.minX, min(a.x, b.x) < box.maxX,
      max(a.y, b.y) > box.minY, min(a.y, b.y) < box.maxY
    else { return false }
    let dx = b.x - a.x
    let dy = b.y - a.y
    return abs(dx * (box.midY - a.y) - dy * (box.midX - a.x))
      <= abs(dx) * box.height / 2 + abs(dy) * box.width / 2
  }

  func cost(in box: CGRect) -> CGFloat {
    let overlap = bounds.intersection(box)
    guard !overlap.isEmpty else { return 0 }
    if let (a, b) = segment {
      // For a diagonal, overlapping axis-aligned bounds alone can give a false collision.
      let dx = b.x - a.x
      let dy = b.y - a.y
      let clearance = (bounds.width - abs(dx)) / 2
      let distance = abs(dx * (box.midY - a.y) - dy * (box.midX - a.x))
      if distance > abs(dx) * (box.height / 2 + clearance) + abs(dy) * (box.width / 2 + clearance) {
        return 0
      }
    }
    return weight * (1 + overlap.width * overlap.height / max(1, box.width * box.height))
  }
}

enum SheetLabelLayout {
  private static func geometry(in page: Sheet, add: (Obstacle) -> Void) {
    for it in page.items where !it.isHidden {
      switch it.kind {
      case "wire", "bus", "pin", "line", "polygon":
        let pts = it.points
        let electrical = ["wire", "bus", "pin"].contains(it.kind)
        let clearance: CGFloat = it.kind == "bus" ? 1.5 : 0.9
        for (a, b) in zip(pts, pts.dropFirst()) {
          add(
            Obstacle(
              a, b, clearance: clearance, weight: electrical ? 18 : 6, electrical: electrical))
        }
        if it.kind == "polygon", let first = pts.first, let last = pts.last {
          add(Obstacle(last, first, clearance: clearance, weight: 6))
        }
      case "rect":
        let box = it.bounds
        let corners = [
          CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
          CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY),
        ]
        for i in corners.indices {
          add(Obstacle(corners[i], corners[(i + 1) % 4], clearance: 0.9, weight: 6))
        }
        if it.filled == true { add(Obstacle(box, weight: 12)) }
      case "ellipse", "bezier":
        let path = NSBezierPath()
        if it.kind == "ellipse" {
          path.appendOval(in: it.bounds)
          if it.filled == true { add(Obstacle(it.bounds, weight: 12)) }
        } else {
          let pts = it.points
          guard pts.count >= 4, (pts.count - 1) % 3 == 0 else { continue }
          path.move(to: pts[0])
          for i in stride(from: 1, to: pts.count, by: 3) {
            path.curve(to: pts[i + 2], controlPoint1: pts[i], controlPoint2: pts[i + 1])
          }
        }
        let flat = path.flattened
        var start = CGPoint.zero
        var previous = CGPoint.zero
        for i in 0..<flat.elementCount {
          var end = CGPoint.zero
          let element = flat.element(at: i, associatedPoints: &end)
          if element == .moveTo { start = end }
          if element == .closePath { end = start }
          if element != .moveTo { add(Obstacle(previous, end, clearance: 0.9, weight: 6)) }
          previous = end
        }
      case "junction":
        add(Obstacle(it.bounds.insetBy(dx: -2.3, dy: -2.3), weight: 20))
      default: break
      }
    }
  }

  static func place(_ page: Sheet) -> [SheetLabel] {
    var labels = page.items.enumerated().compactMap { SheetLabel($0.element, item: $0.offset) }
    var obstacles: [Obstacle] = []
    var grid = SpatialGrid()
    func add(_ obstacle: Obstacle) {
      grid.insert(obstacles.count, in: obstacle.bounds)
      obstacles.append(obstacle)
    }
    geometry(in: page, add: add)
    // Reserve all original labels first so a moved label cannot silently take its neighbour's place.
    let labelStart = obstacles.count
    for label in labels { add(Obstacle(label.bounds, weight: 24)) }
    let paper = CGRect(x: 0, y: 0, width: page.width, height: page.height)
    for i in labels.indices {
      let label = labels[i]
      let h = label.fontSize
      let maxX = h * (label.kind == "pinText" ? 0.55 : 1.6)
      let maxY: CGFloat
      switch label.kind {
      case "pinText": maxY = h * 0.35
      case "alias": maxY = h * 0.55
      default: maxY = h * 1.1
      }
      let reach = max(maxX, maxY) + 1
      let searchArea = label.bounds.insetBy(dx: -reach, dy: -reach)
      let local = grid.candidates(in: searchArea).filter {
        $0 != labelStart + i && obstacles[$0].bounds.intersects(searchArea)
      }
      typealias Score = (crossings: Int, cost: CGFloat)
      func score(_ box: CGRect, movement: CGFloat, limit: Score) -> Score {
        var crossings = 0
        var cost = movement
        for id in local {
          if obstacles[id].crossesInk(box) { crossings += 1 }
          cost += obstacles[id].cost(in: box)
          if (crossings, cost) >= limit { return limit }
        }
        return (crossings, cost)
      }
      var bestScore = score(label.bounds, movement: 0, limit: (.max, .infinity))
      if bestScore.cost == 0 { continue }
      var bestOffset = CGPoint.zero
      var bestOverlap = bestScore.cost
      // Work in the label's own axes so the same small offsets work for rotated pin names.
      let rotation = CGAffineTransform(rotationAngle: label.angle)
      let inside = paper.contains(label.bounds)
      let steps: [CGFloat] = [0, -0.25, 0.25, -0.6, 0.6, -1, 1]
      for x in steps {
        for y in steps where x != 0 || y != 0 {
          let delta = CGPoint(x: x * maxX, y: y * maxY).applying(rotation)
          let box = label.bounds.offsetBy(dx: delta.x, dy: delta.y)
          if inside && !paper.contains(box) { continue }
          let movement = hypot(delta.x, delta.y) / h
          if bestScore.crossings == 0 && movement >= bestScore.cost { continue }
          let candidate = score(box, movement: movement, limit: bestScore)
          if candidate < bestScore {
            bestScore = candidate
            bestOverlap = candidate.cost - movement
            bestOffset = delta
          }
        }
      }
      labels[i].move(by: bestOffset)
      labels[i].needsHalo = bestOverlap > 0
      if bestOffset != .zero {
        let id = labelStart + i
        obstacles[id] = Obstacle(labels[i].bounds, weight: 24)
        grid.insert(id, in: labels[i].bounds)
      }
    }
    return labels
  }
}
