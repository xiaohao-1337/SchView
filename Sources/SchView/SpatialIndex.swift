import Foundation

/// Candidate retrieval only. Final distance checks run in the same frame as drawing.
struct PageSpatialIndex {
  private var grid = SpatialGrid()

  init(_ page: Sheet) {
    if page.layers != nil {
      for (i, item) in page.items.enumerated() where item.kind == "pad" {
        grid.insert(i, in: item.bounds)
      }
      return
    }
    for (i, item) in page.items.enumerated()
    where ["wire", "bus", "pin", "part"].contains(item.kind) && !item.isHidden {
      grid.insert(i, in: item.bounds)
    }
  }
  func padHits(at point: CGPoint, tolerance: CGFloat, page: Sheet, visibility: BoardVisibility) -> [Int] {
    var hits: [(index: Int, edge: CGFloat, center: CGFloat)] = []
    for i in near(point, radius: tolerance) {
      let pad = page.items[i]
      guard let layer = pad.layer, visibility.shows(layer: layer, ref: pad.ref, object: "pad") else { continue }
      let box = pad.bounds
      let dx = max(box.minX - point.x, point.x - box.maxX, 0)
      let dy = max(box.minY - point.y, point.y - box.maxY, 0)
      let edge = dx * dx + dy * dy
      if edge <= tolerance * tolerance {
        hits.append((i, edge, hypot(box.midX - point.x, box.midY - point.y)))
      }
    }
    // Prefer a direct hit over nearby pins, then the nearest center and finally paint order.
    hits.sort {
      if $0.edge != $1.edge { return $0.edge < $1.edge }
      if $0.center != $1.center { return $0.center < $1.center }
      return $0.index > $1.index
    }
    if hits.first?.edge == 0 { return hits.prefix { $0.edge == 0 }.map(\.index) }
    return hits.map(\.index)
  }

  func near(_ point: CGPoint, radius: Double) -> [Int] {
    grid.candidates(in: CGRect(origin: point, size: .zero).insetBy(dx: -radius, dy: -radius))
  }
}

/// Candidate lookup for hit testing, label placement and painting.
struct SpatialGrid {
  private struct Cell: Hashable { let x, y: Int }
  private var buckets: [Cell: [Int]] = [:]
  private var spanning: [Int] = []
  private let grid = 48.0

  mutating func insert(_ id: Int, in bounds: CGRect) {
    let (xs, ys) = cells(bounds)
    if xs.count > 128 || ys.count > 128 || xs.count * ys.count > 1024 {
      spanning.append(id)
    } else {
      for x in xs { for y in ys { buckets[Cell(x: x, y: y), default: []].append(id) } }
    }
  }
  private func cells(_ box: CGRect) -> (ClosedRange<Int>, ClosedRange<Int>) {
    func bin(_ n: Double) -> Int {
      guard n.isFinite else { return 0 }
      return Int(max(-1_000_000_000, min(1_000_000_000, floor(n / grid))))
    }
    let x0 = bin(box.minX), x1 = max(x0, bin(box.maxX))
    let y0 = bin(box.minY), y1 = max(y0, bin(box.maxY))
    return (x0...x1, y0...y1)
  }
  func candidates(in box: CGRect) -> [Int] {
    let (xs, ys) = cells(box)
    var found = Set(spanning)
    if xs.count > 128 || ys.count > 128 {
      for (key, items) in buckets where xs.contains(key.x) && ys.contains(key.y) {
        found.formUnion(items)
      }
    } else {
      for x in xs {
        for y in ys { if let items = buckets[Cell(x: x, y: y)] { found.formUnion(items) } }
      }
    }
    return found.sorted()
  }
}

/// Keeps paint order for overlapping items while skipping offscreen regions.
struct DrawingRegions<Element> {
  private var grid: SpatialGrid?
  private typealias Entry = (element: Element, bounds: CGRect)
  private var mapped: DrawingBuffer<Entry>?
  private var entries: [Entry] = []
  private var extent = CGRect.null

  init(capacity: Int = 0, indexed: Bool = true) {
    if indexed { grid = SpatialGrid() }
    if capacity >= 1024 { mapped = try? DrawingBuffer(capacity: capacity) }
    if mapped == nil { entries.reserveCapacity(capacity) }
  }

  mutating func append(_ element: Element, in bounds: CGRect) {
    grid?.insert(mapped?.count ?? entries.count, in: bounds)
    extent = extent.union(bounds)
    if isKnownUniquelyReferenced(&mapped), mapped?.appendIfSpace((element, bounds)) == true { return }
    if let mapped {
      entries = Array(mapped)
      self.mapped = nil
    }
    entries.append((element, bounds))
  }

  func bounds(at index: Int) -> CGRect {
    mapped?[index].bounds ?? entries[index].bounds
  }

  func forEach(in rect: CGRect, among indices: [Int], _ draw: (Element) -> Void) {
    if let mapped {
      for i in indices where mapped[i].bounds.intersects(rect) { draw(mapped[i].element) }
    } else {
      for i in indices where entries[i].bounds.intersects(rect) { draw(entries[i].element) }
    }
  }

  func forEach(in rect: CGRect, _ draw: (Element, CGRect) -> Void) {
    forEachIndexed(in: rect) { _, element, box in draw(element, box) }
  }

  func forEachIndexed(in rect: CGRect, _ draw: (Int, Element, CGRect) -> Void) {
    let overlap = extent.intersection(rect)
    guard !overlap.isNull else { return }
    if let mapped {
      visit(mapped, in: rect, overlap: overlap, draw)
    } else {
      visit(entries, in: rect, overlap: overlap, draw)
    }
  }

  private func visit<Rows: RandomAccessCollection>(
    _ entries: Rows, in rect: CGRect, overlap: CGRect, _ draw: (Int, Element, CGRect) -> Void
  ) where Rows.Element == Entry, Rows.Index == Int {
    // Scanning in paint order costs less than collecting and sorting most of the grid.
    if rect.contains(extent) {
      for (i, entry) in entries.enumerated() { draw(i, entry.element, entry.bounds) }
    } else if let grid, overlap.width < extent.width / 2 || overlap.height < extent.height / 2 {
      for i in grid.candidates(in: overlap) {
        let entry = entries[i]
        if entry.bounds.intersects(rect) { draw(i, entry.element, entry.bounds) }
      }
    } else {
      for (i, entry) in entries.enumerated() where entry.bounds.intersects(rect) {
        draw(i, entry.element, entry.bounds)
      }
    }
  }
}
