import Foundation

/// Sheet-owned pages return to macOS when the last drawing or selection releases them.
final class DrawingBuffer<Element>: RandomAccessCollection {
  let startIndex = 0
  private(set) var endIndex = 0
  private let buffer: UnsafeMutableBufferPointer<Element>
  fileprivate var remaining: Int { buffer.count - endIndex }

  fileprivate init() {
    buffer = UnsafeMutableBufferPointer(start: nil, count: 0)
  }

  init(capacity: Int) throws {
    let stride = MemoryLayout<Element>.stride
    guard capacity > 0, capacity <= Int.max / stride,
      let raw = mmap(nil, capacity * stride, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
      raw != MAP_FAILED else { throw ModelStream.invalid }
    buffer = UnsafeMutableBufferPointer(start: raw.bindMemory(to: Element.self, capacity: capacity), count: capacity)
  }

  func appendIfSpace(_ value: Element) -> Bool {
    guard remaining > 0, let start = buffer.baseAddress else { return false }
    start.advanced(by: endIndex).initialize(to: value)
    endIndex += 1
    return true
  }

  fileprivate func append(_ batch: [Element]) throws {
    guard !batch.isEmpty, batch.count <= remaining, let start = buffer.baseAddress else {
      throw ModelStream.invalid
    }
    start.advanced(by: endIndex).initialize(from: batch, count: batch.count)
    endIndex += batch.count
  }

  deinit {
    guard let start = buffer.baseAddress else { return }
    start.deinitialize(count: endIndex)
    munmap(start, buffer.count * MemoryLayout<Element>.stride)
  }

  subscript(i: Int) -> Element {
    precondition(i >= 0 && i < endIndex)
    return buffer[i]
  }
}

typealias DrawingItems = DrawingBuffer<DrawingItem>

extension DrawingBuffer where Element == DrawingItem {
  static var empty: DrawingItems { DrawingItems() }

  convenience init(count: Int, next: () throws -> [DrawingItem]) throws {
    try self.init(capacity: count)
    var points = DrawingBuffer<CGPoint>()
    while endIndex < count {
      var batch = try next()
      for i in batch.indices { try batch[i].points.pack(into: &points) }
      try append(batch)
    }
  }
}

enum DrawingPoints: RandomAccessCollection, Decodable, ExpressibleByArrayLiteral {
  case decoded([CGPoint])
  case packed(DrawingBuffer<CGPoint>, offset: Int, count: Int)

  init(from decoder: Decoder) throws { self = .decoded(try [CGPoint](from: decoder)) }
  init(arrayLiteral points: CGPoint...) { self = .decoded(points) }

  fileprivate mutating func pack(into block: inout DrawingBuffer<CGPoint>) throws {
    guard case .decoded(let points) = self, !points.isEmpty else { return }
    // Keep each polyline contiguous, including those larger than a normal block.
    if block.remaining < points.count {
      block = try DrawingBuffer(capacity: Swift.max(8192, points.count))
    }
    self = .packed(block, offset: block.endIndex, count: points.count)
    try block.append(points)
  }

  var startIndex: Int { 0 }
  var endIndex: Int {
    switch self {
    case .decoded(let points): return points.count
    case .packed(_, _, let count): return count
    }
  }
  subscript(i: Int) -> CGPoint {
    switch self {
    case .decoded(let points): return points[i]
    case .packed(let block, let offset, let count):
      precondition(i >= 0 && i < count)
      return block[offset + i]
    }
  }
}
