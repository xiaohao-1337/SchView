import AppKit

struct DrawingItem: Decodable {
  var image: Data?
  var kind: String
  var points: [CGPoint]
  var text: String?
  var ref: String?
  var number: String?
  var net: Int?
  var members: [Int]?
  var status: String?
  var isHidden: Bool { status == "hidden" }
  var statusDescription: String? {
    switch status {
    case "hidden": return L10n.text("Hidden")
    case "assemblyUnknown": return L10n.text("Assembly status unknown")
    case "missingBusMapping": return L10n.text("Bus member mapping unavailable")
    case "DNP": return L10n.text("Not fitted (DNP)")
    case "NC": return L10n.text("No connect (NC)")
    default: return nil
    }
  }
  var turns: Int?
  var height: Double?
  var align: String?
  var filled: Bool?
  var fillColor: Int?
  var layer: Int?
  var strokeWidth, angle, hole: Double?
  var mirrored: Bool?

  var isLabel: Bool {
    switch kind {
    case "text", "referenceText", "pinText", "alias": return true
    default: return false
    }
  }
  var bounds: CGRect {
    guard let first = points.first else { return .zero }
    var x = first.x
    var y = first.y
    var r = x
    var b = y
    for p in points.dropFirst() {
      x = min(x, p.x)
      y = min(y, p.y)
      r = max(r, p.x)
      b = max(b, p.y)
    }
    return CGRect(x: x, y: y, width: r - x, height: b - y)
  }
  var title: String {
    switch kind {
    case "pin":
      return [ref, number].compactMap { $0 }.joined(separator: ".") + (text.map { "  " + $0 } ?? "")
    case "part", "footprint": return ref ?? L10n.text("Component")
    case "pad": return [ref, number].compactMap { $0 }.joined(separator: ".")
    case "wire": return L10n.text("Wire")
    case "bus": return L10n.text("Bus")
    default: return text ?? L10n.text("Drawing object")
    }
  }
}

struct BoardLayer: Decodable, Identifiable {
  let id: Int
  let name: String
  var initiallyHidden: Bool?
  var isSilkscreen: Bool { name.uppercased().contains(" / SILKSCREEN_") }
}

enum BoardSearchType: Int, CaseIterable {
  case reference = 1, silkscreen, label, symbol, pin, net

  var title: String {
    switch self {
    case .reference: return L10n.text("Reference designators")
    case .silkscreen: return L10n.text("Silkscreen")
    case .label: return L10n.text("Other text")
    case .symbol: return L10n.text("Package symbols")
    case .pin: return L10n.text("Pins")
    case .net: return L10n.text("Nets")
    }
  }

  var placeholder: String {
    switch self {
    case .reference: return L10n.text("Reference, e.g. J4")
    case .silkscreen: return L10n.text("Silkscreen text…")
    case .label: return L10n.text("Label text…")
    case .symbol: return L10n.text("Package symbol name…")
    case .pin: return L10n.text("Pin, e.g. J4 or U2.P29")
    case .net: return L10n.text("Net name, e.g. UART")
    }
  }
}

struct Sheet: Decodable {
  var name, folder, path, source: String
  var width, height: Double
  var items: [DrawingItem]
  var warnings: [ReaderMessage]
  var layers: [BoardLayer]?
  var boardOrigin: [Double]?
  var breadcrumb: String {
    ([folder] + path.split(separator: "/").map(String.init) + [name]).joined(separator: " / ")
  }
}
struct Schematic: Decodable {
  var format, parser: String
  var pages: [Sheet]
  var nets: [String: String]
  var files: [String: String]
  var fileTargets: [String: String]?
  func netName(_ id: Int) -> String {
    if let name = nets[String(id)], !name.isEmpty { return name }
    return L10n.text("Unnamed #%@", String(id))
  }
  static func decode(_ data: Data) throws -> Self {
    let decoder = JSONDecoder()
    var keys: [String: Key] = [:]
    decoder.keyDecodingStrategy = .custom { path in
      let s = path.last!.stringValue
      if let key = keys[s] { return key }
      let key = Key(stringValue: s.prefix(1).lowercased() + s.dropFirst())!
      keys[s] = key
      return key
    }
    return try decoder.decode(Self.self, from: data)
  }
  private struct Key: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
  }
}
struct Target: Hashable, Identifiable {
  let page, item: Int
  var id: Self { self }
}
struct Viewport: Equatable {
  var page = 0
  var selected: Int?
  var center: CGPoint = .zero
  var zoom = 1.0
}
struct SchError: LocalizedError {
  var errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

/// Folder, occurrence path and page, in the order the importer visited them.
final class PageTree {
  struct Row: Identifiable {
    let id, name: String
    let depth: Int
    var page: Int?
  }
  private final class Branch {
    let row: Row
    var children: [Branch] = []
    init(_ row: Row) { self.row = row }
  }
  private let root = Branch(Row(id: "", name: "", depth: -1))
  init(_ pages: [Sheet]) {
    for (i, p) in pages.enumerated() {
      var parent = root
      let parts = [p.folder] + p.path.split(separator: "/").map(String.init)
      for (depth, part) in parts.enumerated() {
        if let found = parent.children.first(where: { $0.row.page == nil && $0.row.name == part }) {
          parent = found
        } else {
          let branch = Branch(Row(id: parent.row.id + "/" + part, name: part, depth: depth))
          parent.children.append(branch)
          parent = branch
        }
      }
      parent.children.append(
        Branch(
          Row(
            id: "page:\(i)", name: p.width == 0 ? L10n.text("%@ (missing)", p.name) : p.name,
            depth: parts.count,
            page: i)))
    }
  }
  func rows(hiding collapsed: Set<String>) -> [Row] {
    var result: [Row] = []
    func visit(_ node: Branch) {
      for child in node.children {
        result.append(child.row)
        if !collapsed.contains(child.row.id) { visit(child) }
      }
    }
    visit(root)
    return result
  }
}
