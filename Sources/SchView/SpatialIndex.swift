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

/// Bounds-based lookup shared by electrical hit testing and sheet label placement.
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
    func bin(_ n: Double) -> Int { Int(floor(n / grid)) }
    return (bin(box.minX)...bin(box.maxX), bin(box.minY)...bin(box.maxY))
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
