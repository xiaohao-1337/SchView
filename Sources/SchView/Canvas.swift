import AppKit
import SwiftUI

struct SheetCanvas: NSViewRepresentable {
  @ObservedObject var workspace: Workspace
  @ObservedObject private var viewport: CanvasViewport

  init(workspace: Workspace) {
    self.workspace = workspace
    viewport = workspace.viewport
  }
  func makeNSView(context: Context) -> SchematicView { SchematicView(workspace) }
  func updateNSView(_ nsView: SchematicView, context: Context) {
    nsView.refreshDisplay()
  }
}

@MainActor final class SchematicView: NSView {
  let workspace: Workspace
  private var anchor: CGPoint?, startCenter = CGPoint.zero
  private var dragged = false
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  init(_ workspace: Workspace) {
    self.workspace = workspace
    super.init(frame: .zero)
    wantsLayer = true
    layer?.masksToBounds = true
    recentSheets.countLimit = 3
    recentSheets.totalCostLimit = 16_000 // Cost is measured in source drawing items.
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
    setAccessibilityLabel(L10n.text("Schematic canvas"))
  }
  required init?(coder: NSCoder) { fatalError() }
  private let images = NSCache<NSData, NSImage>()
  private weak var layoutIndex: Index?
  private var layoutPage = -1
  private let recentSheets = NSCache<NSNumber, PreparedSheet>()
  private var preparedSheet: PreparedSheet?
  private var boardDrawing: BoardDrawing?

  private struct DisplayState: Equatable {
    let view: Viewport
    let preview, net: Int?
    let visibility: BoardVisibility
  }
  private weak var lastDisplayIndex: Index?
  private var lastDisplayState: DisplayState?
  @discardableResult func refreshDisplay() -> Bool {
    let state = DisplayState(
      view: workspace.view, preview: workspace.preview, net: workspace.activeNet,
      visibility: workspace.boardVisibility)
    guard lastDisplayIndex !== workspace.index || state != lastDisplayState else { return false }
    if lastDisplayIndex !== workspace.index || lastDisplayState?.view.page != state.view.page {
      setAccessibilityLabel(L10n.text(workspace.isBoard ? "PCB canvas" : "Schematic canvas"))
    }
    lastDisplayIndex = workspace.index
    lastDisplayState = state
    needsDisplay = true
    return true
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
  var scale: CGFloat {
    scale(at: workspace.view.zoom)
  }
  private func scale(at zoom: CGFloat) -> CGFloat {
    guard let p = workspace.page else { return 1 }
    return max(
      0.001,
      min((bounds.width - 48) / max(1, p.width), (bounds.height - 48) / max(1, p.height))
        * zoom)
  }
  func screen(_ p: CGPoint) -> CGPoint {
    CGPoint(
      x: bounds.midX + (p.x - workspace.view.center.x) * scale,
      y: bounds.midY + (p.y - workspace.view.center.y) * scale)
  }
  func sheet(_ p: CGPoint) -> CGPoint {
    sheet(p, scale: scale)
  }
  private func sheet(_ p: CGPoint, scale: CGFloat) -> CGPoint {
    CGPoint(
      x: workspace.view.center.x + (p.x - bounds.midX) / scale,
      y: workspace.view.center.y + (p.y - bounds.midY) / scale)
  }
  override func draw(_ dirtyRect: NSRect) {
    let palette = SheetPalette.matching(effectiveAppearance)
    (workspace.isBoard ? BoardDrawing.background : palette.surround).setFill()
    bounds.intersection(dirtyRect).fill()
    guard let ctx = NSGraphicsContext.current?.cgContext, let page = workspace.page, page.width > 0
    else { return }
    ctx.saveGState()
    defer { ctx.restoreGState() }
    ctx.clip(to: bounds.intersection(dirtyRect))
    let origin = screen(.zero)
    let scale = self.scale
    ctx.translateBy(x: origin.x, y: origin.y)
    ctx.scaleBy(x: scale, y: scale)
    let paper = CGRect(x: 0, y: 0, width: page.width, height: page.height)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    if layoutIndex !== workspace.index || layoutPage != workspace.view.page {
      if layoutIndex !== workspace.index { recentSheets.removeAllObjects() }
      if page.layers != nil {
        preparedSheet = nil
        boardDrawing = BoardDrawing(page)
      } else {
        boardDrawing = nil
        let key = NSNumber(value: workspace.view.page)
        if let cached = recentSheets.object(forKey: key) {
          preparedSheet = cached
        } else {
          let sheet = PreparedSheet(page)
          recentSheets.setObject(sheet, forKey: key, cost: page.items.count)
          preparedSheet = sheet
        }
      }
      layoutIndex = workspace.index
      layoutPage = workspace.view.page
    }
    if let boardDrawing {
      boardDrawing.draw(workspace: workspace, in: ctx, scale: scale)
      return
    }
    guard let drawing = preparedSheet else { return }
    ctx.setFillColor(palette.paper.cgColor)
    ctx.fill(paper)
    // Include screen-space strokes, antialiasing and the sheet-space NC marks at clip edges.
    let margin = 3 + 2 / scale
    let visible = ctx.boundingBoxOfClipPath.insetBy(dx: -margin, dy: -margin)
    let width = max(0.75, 0.65 / scale)
    drawing.geometry.forEach(in: visible) { i, box in
      drawGeometry(page.items[i], bounds: box, width: width, ctx, palette)
    }
    let accent = palette.selection
    if let net = workspace.activeNet {
      drawing.geometry.forEach(in: visible) { i, _ in
        let it = page.items[i]
        if it.net == net && !it.isHidden && (it.kind == "wire" || it.kind == "pin") {
          stroke(it.points, ctx, color: accent, width: max(1.3, 2 / scale))
        }
      }
    }
    if let i = workspace.preview ?? workspace.view.selected {
      let it = page.items[i]
      let pad = 4 / scale
      ctx.setStrokeColor(accent.cgColor)
      ctx.setLineWidth(2 / scale)
      if ["wire", "bus", "pin"].contains(it.kind), !it.isHidden, let p = it.points.first {
        stroke(it.points, ctx, color: accent, width: 3 / scale)
        ctx.strokeEllipse(in: CGRect(x: p.x - pad, y: p.y - pad, width: 2 * pad, height: 2 * pad))
      } else {
        let selectedBounds = drawing.labelBounds[i] ?? it.bounds
        let box = selectedBounds.insetBy(dx: -pad, dy: -pad)
        ctx.setFillColor(accent.withAlphaComponent(0.12).cgColor)
        ctx.fill(box)
        ctx.stroke(box)
      }
    }
    let highlighting = workspace.activeNet != nil || workspace.preview != nil || workspace.view.selected != nil
    drawing.labels.forEach(in: visible) { label, _ in
      label.draw(in: ctx, palette: palette, highlighting: highlighting)
    }
  }
  private func stroke(_ points: [CGPoint], _ ctx: CGContext, color: NSColor, width: CGFloat) {
    guard let first = points.first else { return }
    ctx.beginPath()
    ctx.move(to: first)
    for p in points.dropFirst() { ctx.addLine(to: p) }
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(width)
    ctx.strokePath()
  }
  private func drawGeometry(
    _ it: DrawingItem, bounds: CGRect, width: CGFloat, _ ctx: CGContext, _ palette: SheetPalette
  ) {
    let pts = it.points
    guard let p = pts.first else { return }
    let ink = palette.ink
    ctx.setStrokeColor(ink.cgColor)
    if let bgr = it.fillColor, it.filled == true {
      ctx.setFillColor(palette.symbolFill(bgr).cgColor)
    } else {
      ctx.setFillColor(ink.cgColor)
    }
    ctx.setLineWidth(width)
    switch it.kind {
    case "image":
      if let bytes = it.image {
        let key = bytes as NSData
        let cached = images.object(forKey: key)
        if let image = cached ?? NSImage(data: bytes) {
          if cached == nil { images.setObject(image, forKey: key) }
          image.draw(
            in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
            hints: nil)
        }
      }
    case "pin":
      stroke(pts, ctx, color: ink, width: width)
      if it.status == "NC" {
        stroke(
          [CGPoint(x: p.x - 2, y: p.y - 2), CGPoint(x: p.x + 2, y: p.y + 2)], ctx, color: ink,
          width: width)
        stroke(
          [CGPoint(x: p.x - 2, y: p.y + 2), CGPoint(x: p.x + 2, y: p.y - 2)], ctx, color: ink,
          width: width)
      }
    case "rect", "ellipse":
      ctx.beginPath()
      if it.kind == "rect" { ctx.addRect(bounds) } else { ctx.addEllipse(in: bounds) }
      ctx.drawPath(using: it.filled == true ? .fillStroke : .stroke)
    case "junction":
      ctx.setFillColor(palette.wire.cgColor)
      ctx.fillEllipse(in: CGRect(x: p.x - 1.8, y: p.y - 1.8, width: 3.6, height: 3.6))
    case "wire", "bus", "line", "polygon", "bezier":
      ctx.setStrokeColor((it.kind == "wire" || it.kind == "bus" ? palette.wire : ink).cgColor)
      ctx.setLineWidth(it.kind == "bus" ? width * 2.5 : width)
      ctx.beginPath()
      ctx.move(to: p)
      if it.kind == "bezier", pts.count >= 4, (pts.count - 1) % 3 == 0 {
        for i in stride(from: 1, to: pts.count, by: 3) {
          ctx.addCurve(to: pts[i + 2], control1: pts[i], control2: pts[i + 1])
        }
      } else {
        for q in pts.dropFirst() { ctx.addLine(to: q) }
      }
      if it.kind == "polygon" { ctx.closePath() }
      ctx.drawPath(using: it.filled == true ? .fillStroke : .stroke)
    default: break
    }
  }
  private func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let x = b.x - a.x
    let y = b.y - a.y
    let t = max(0, min(1, ((p.x - a.x) * x + (p.y - a.y) * y) / max(0.00001, x * x + y * y)))
    return hypot(p.x - a.x - t * x, p.y - a.y - t * y)
  }
  func hits(at position: CGPoint) -> [Int] {
    guard let page = workspace.page else { return [] }
    let pos = sheet(position)
    let tol = 5 / scale
    var hits: [(Int, CGFloat)] = []
    var parts: [Int] = []
    for i in workspace.index?.spatial[workspace.view.page].near(pos, radius: tol) ?? [] {
      let it = page.items[i]
      switch it.kind {
      case "pin", "wire", "bus":
        guard !it.isHidden, it.points.count == 2,
          it.bounds.insetBy(dx: -tol, dy: -tol).contains(pos)
        else { continue }
        let v = it.points
        let d = distance(pos, v[0], v[1])
        if d <= tol { hits.append((i, d)) }
      case "part": if it.bounds.contains(pos) { parts.append(i) }
      default: break
      }
    }
    return hits.isEmpty ? parts : hits.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.map(\.0)
  }
  override func mouseDown(with e: NSEvent) {
    window?.makeFirstResponder(self)
    anchor = convert(e.locationInWindow, from: nil)
    startCenter = workspace.view.center
    dragged = false
  }
  override func mouseDragged(with e: NSEvent) {
    guard let a = anchor else { return }
    let p = convert(e.locationInWindow, from: nil)
    let dx = p.x - a.x
    let dy = p.y - a.y
    if hypot(dx, dy) > 2 { dragged = true }
    if dragged {
      workspace.view.center = CGPoint(x: startCenter.x - dx / scale, y: startCenter.y - dy / scale)
    }
  }
  override func mouseUp(with e: NSEvent) {
    if !dragged && !workspace.isBoard { workspace.clicked(hits(at: convert(e.locationInWindow, from: nil))) }
    anchor = nil
  }
  private func zoom(_ factor: CGFloat, at p: CGPoint) {
    var view = workspace.view
    let zoom = max(0.3, min(40, view.zoom * factor))
    guard zoom != view.zoom else { return }
    let fixed = sheet(p)
    let moved = sheet(p, scale: scale(at: zoom))
    view.zoom = zoom
    view.center.x += fixed.x - moved.x
    view.center.y += fixed.y - moved.y
    workspace.view = view
  }
  override func magnify(with e: NSEvent) {
    zoom(1 + e.magnification, at: convert(e.locationInWindow, from: nil))
  }
  override func scrollWheel(with e: NSEvent) {
    if e.hasPreciseScrollingDeltas && !e.modifierFlags.contains(.command) {
      let center = workspace.view.center
      let scale = self.scale
      workspace.view.center = CGPoint(x: center.x - e.scrollingDeltaX / scale,
                                      y: center.y - e.scrollingDeltaY / scale)
    } else {
      zoom(
        exp(max(-1, min(1, e.scrollingDeltaY * 0.075))), at: convert(e.locationInWindow, from: nil))
    }
  }
}

private final class PreparedSheet {
  private(set) var geometry = DrawingRegions<Int>()
  private(set) var labels = DrawingRegions<SheetLabel>()
  private(set) var labelBounds: [Int: CGRect] = [:]

  init(_ page: Sheet) {
    for (i, it) in page.items.enumerated()
    where !it.isLabel && it.kind != "part" && !(it.kind == "pin" && it.isHidden) {
      geometry.append(i, in: it.bounds)
    }
    for label in SheetLabelLayout.place(page) {
      labelBounds[label.item] = label.bounds
      let halo = label.fontSize * 0.09
      labels.append(label, in: label.bounds.insetBy(dx: -halo, dy: -halo))
    }
  }
}
