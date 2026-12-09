import Foundation

/// Candidate retrieval only. Final distance checks run in the same frame as drawing.
struct PageSpatialIndex {
  private var grid = SpatialGrid()

  init(_ page: Sheet) {
    for (i, item) in page.items.enumerated()
    where ["wire", "bus", "pin", "part"].contains(item.kind) && !item.isHidden {
      grid.insert(i, in: item.bounds)
    }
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
  private var grid = SpatialGrid()
  private var entries: [(element: Element, bounds: CGRect)] = []
  private var extent = CGRect.null

  mutating func append(_ element: Element, in bounds: CGRect) {
    grid.insert(entries.count, in: bounds)
    entries.append((element, bounds))
    extent = extent.union(bounds)
  }

  func forEach(in rect: CGRect, _ draw: (Element, CGRect) -> Void) {
    let overlap = extent.intersection(rect)
    guard !overlap.isNull else { return }
    // Scanning in paint order costs less than collecting and sorting most of the grid.
    if rect.contains(extent) {
      for entry in entries { draw(entry.element, entry.bounds) }
    } else if overlap.width >= extent.width / 2 && overlap.height >= extent.height / 2 {
      for entry in entries where entry.bounds.intersects(rect) { draw(entry.element, entry.bounds) }
    } else {
      for i in grid.candidates(in: overlap) {
        let entry = entries[i]
        if entry.bounds.intersects(rect) { draw(entry.element, entry.bounds) }
      }
    }
  }
}
