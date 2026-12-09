import CryptoKit
import Foundation
import SQLite3

private let sqlCopy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
private func fingerprint(_ data: Data) -> String {
  SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}
private func digest(_ path: String) throws -> String {
  try fingerprint(Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe))
}
private func matchesFileTarget(_ path: String, _ expected: String) -> Bool {
  guard let target = realpath(path, nil) else { return false }
  defer { free(target) }
  let actual = String(cString: target)
  if actual == expected { return true }
  // Darwin realpath restores on-disk casing even for a mixed-case Capture reference.
  guard actual.caseInsensitiveCompare(expected) == .orderedSame else { return false }
  let volume = try? URL(fileURLWithPath: actual).resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
  return volume?.volumeSupportsCaseSensitiveNames == false
}

final class Index {
  private static let schematicField = 0
  private static let qualifiedPinField = -1
  private var db: OpaquePointer?
  let model: Schematic
  let cached: Bool
  let spatial: [PageSpatialIndex]
  let tree: PageTree
  let boardReferences: [String]
  private let placementsByReference: [String: [Target]]
  private(set) var endpoints: [Int: [Target]] = [:]

  private init(_ db: OpaquePointer, _ model: Schematic, cached: Bool) {
    self.db = db
    self.model = model
    self.cached = cached
    spatial = model.pages.map(PageSpatialIndex.init)
    tree = PageTree(model.pages)
    var placements: [String: [Target]] = [:]
    for (p, page) in model.pages.enumerated() where page.layers != nil {
      for (i, item) in page.items.enumerated() where item.kind == "footprint" {
        if let ref = item.ref { placements[ref, default: []].append(Target(page: p, item: i)) }
      }
    }
    placementsByReference = placements
    boardReferences = placements.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    for (p, page) in model.pages.enumerated() {
      for (i, it) in page.items.enumerated() where it.kind == "pin" {
        if let net = it.net { endpoints[net, default: []].append(Target(page: p, item: i)) }
      }
    }
  }
  deinit { sqlite3_close(db) }

  static func load(_ file: URL, root: URL? = nil, cacheAt: URL? = nil) throws -> Index {
    let fm = FileManager.default
    let bin = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent(
      "schview-reader")
    let path = file.resolvingSymlinksInPath().standardizedFileURL.path
    let dir =
      cacheAt
      ?? fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SchView")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let version = try digest(bin.path)
    let key = fingerprint(
      Data(["index-7", version, path, root?.path ?? ""].joined(separator: "\u{0}").utf8))
    let target = dir.appendingPathComponent(key + ".sqlite")
    if root == nil, let hit = readCached(target),
      (hit.model.fileTargets ?? [:]).allSatisfy({ matchesFileTarget($0.key, $0.value) }),
      hit.model.files.allSatisfy({ (try? digest($0.key)) == $0.value })
    {
      return hit
    }

    let worker = Process()
    let pipe = Pipe()
    let errors = dir.appendingPathComponent(UUID().uuidString)
    guard fm.createFile(atPath: errors.path, contents: nil) else {
      throw SchError(L10n.text("Unable to create the reader log."))
    }
    defer { try? fm.removeItem(at: errors) }
    let err = try FileHandle(forWritingTo: errors)
    defer { try? err.close() }
    worker.executableURL = bin
    worker.arguments = (root.map { ["-root", $0.path] } ?? []) + ["-json-errors", "--", path]
    worker.standardOutput = pipe
    worker.standardError = err
    try worker.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    worker.waitUntilExit()
    guard worker.terminationStatus == 0 else {
      let message = (try? Data(contentsOf: errors)).flatMap {
        try? JSONDecoder().decode(ReaderMessage.self, from: $0)
      }
      throw SchError(
        L10n.text("Unable to read %@", file.lastPathComponent) + "\n"
          + (message?.localized() ?? L10n.text("The reader exited unexpectedly.")))
    }
    guard let model = try? Schematic.decode(data) else {
      throw SchError(L10n.text("Invalid response from the schematic reader."))
    }
    guard !model.pages.isEmpty else {
      throw SchError(L10n.text("No readable schematic sheets in this project."))
    }
    let temp = dir.appendingPathComponent(UUID().uuidString + ".sqlite")
    defer { try? fm.removeItem(at: temp) }
    // A missing or relocated branch must be retried on reopen, including when the file appears later.
    let cacheable = root == nil && model.pages.allSatisfy { $0.width > 0 }
    var handle: OpaquePointer?
    guard sqlite3_open(cacheable ? temp.path : ":memory:", &handle) == SQLITE_OK, let db = handle
    else {
      sqlite3_close(handle)
      throw SchError(L10n.text("Unable to create the SQLite index."))
    }
    let index = Index(db, model, cached: false)
    try index.build(data)
    if cacheable {
      try index.check(sqlite3_close(db))
      index.db = nil
      guard rename(temp.path, target.path) == 0 else {
        throw SchError(L10n.text("Unable to save the SQLite cache."))
      }
      guard let published = readCached(target, reusing: (index, data)) else {
        throw SchError(L10n.text("Unable to open the new index."))
      }
      return published
    }
    return index
  }
  private static func openReadOnly(_ file: URL) -> OpaquePointer? {
    var db: OpaquePointer?
    let uri = file.absoluteString + "?immutable=1"
    guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
      sqlite3_close(db)
      return nil
    }
    return db
  }
  private static func readCached(_ file: URL, reusing build: (index: Index, data: Data)? = nil) -> Index? {
    guard let handle = openReadOnly(file) else { return nil }
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_prepare_v2(handle, "SELECT data FROM model", -1, &stmt, nil) == SQLITE_OK,
      sqlite3_step(stmt) == SQLITE_ROW, let blob = sqlite3_column_blob(stmt, 0)
    else {
      sqlite3_close_v2(handle)
      return nil
    }
    let count = Int(sqlite3_column_bytes(stmt, 0))
    // A concurrent opener can publish a different model between rename and open.
    if let build, build.data.count == count,
      build.data.withUnsafeBytes({ memcmp($0.baseAddress!, blob, count) == 0 })
    {
      build.index.db = handle
      return build.index
    }
    guard let model = try? Schematic.decode(Data(bytes: blob, count: count)) else {
      sqlite3_close_v2(handle)
      return nil
    }
    return Index(handle, model, cached: build == nil)
  }
  private func check(_ rc: Int32, _ wanted: Int32 = SQLITE_OK) throws {
    if rc != wanted { throw SchError(L10n.text("Index operation failed (SQLite %@).", String(rc))) }
  }
  private func exec(_ sql: String) throws { try check(sqlite3_exec(db, sql, nil, nil, nil)) }
  private func build(_ data: Data) throws {
    try exec(
      "BEGIN; CREATE TABLE model(data BLOB NOT NULL); CREATE TABLE terms(term TEXT NOT NULL, p INTEGER NOT NULL, i INTEGER NOT NULL, field INTEGER NOT NULL)"
    )
    var payload: OpaquePointer?
    defer { sqlite3_finalize(payload) }
    try check(sqlite3_prepare_v2(db, "INSERT INTO model VALUES (?)", -1, &payload, nil))
    try data.withUnsafeBytes {
      try check(sqlite3_bind_blob(payload, 1, $0.baseAddress, Int32($0.count), sqlCopy))
    }
    try check(sqlite3_step(payload), SQLITE_DONE)
    var row: OpaquePointer?
    defer { sqlite3_finalize(row) }
    try check(sqlite3_prepare_v2(db, "INSERT INTO terms VALUES(?,?,?,?)", -1, &row, nil))
    for (p, page) in model.pages.enumerated() {
      let silk = Set((page.layers ?? []).filter(\.isSilkscreen).map(\.id))
      var wires = Set<Int>()
      let aliases = Set(page.items.filter { $0.kind == "alias" }.compactMap(\.net))
      for (i, it) in page.items.enumerated() {
        func insert(_ value: String?, field: Int) throws {
          guard let term = value?.lowercased(), !term.isEmpty else { return }
          sqlite3_reset(row)
          try check(sqlite3_bind_text(row, 1, term, -1, sqlCopy))
          try check(sqlite3_bind_int64(row, 2, Int64(p)))
          try check(sqlite3_bind_int64(row, 3, Int64(i)))
          try check(sqlite3_bind_int(row, 4, Int32(field)))
          try check(sqlite3_step(row), SQLITE_DONE)
        }
        var terms: [String?]
        switch it.kind {
        case "pin":
          terms = [it.text, it.number, it.number.flatMap { num in it.ref.map { $0 + "." + num } }]
        case "part": terms = [it.ref]
        case "footprint":
          try insert(it.text, field: BoardSearchType.symbol.rawValue)
          continue
        case "legend":
          let type: BoardSearchType = it.layer.map(silk.contains) == true ? .silkscreen : .label
          try insert(it.text, field: type.rawValue)
          continue
        case "pad":
          try insert(it.number, field: BoardSearchType.pin.rawValue)
          if it.ref != nil, it.number != nil { try insert(it.title, field: Self.qualifiedPinField) }
          try insert(it.net.flatMap { model.nets[String($0)] }, field: BoardSearchType.net.rawValue)
          continue
        case "alias", "text": terms = [it.text]
        case "wire":
          guard let n = it.net, !aliases.contains(n), wires.insert(n).inserted else { continue }
          if let name = model.nets[String(n)], !name.isEmpty {
            terms = [name]
          } else {
            terms = L10n.supportedBundles.map { L10n.text("Unnamed #%@", String(n), in: $0) }
          }
        default: continue
        }
        for term in Set(terms.compactMap { $0 }) { try insert(term, field: Self.schematicField) }
      }
    }
    try exec("CREATE INDEX terms_by_field ON terms(field,term); COMMIT")
  }
  func search(_ query: String, boardTypes: Set<BoardSearchType> = [.reference]) -> [Target] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return [] }
    var results: [Target] = []
    var fields = [Self.schematicField]
    if model.pages.first?.layers != nil {
      if boardTypes.contains(.reference) {
        let refs = boardReferences.filter { $0.lowercased().hasPrefix(q) }
        let exact = refs.filter { $0.lowercased() == q }
        results = (exact.isEmpty ? refs : exact).flatMap { placementsByReference[$0] ?? [] }
      }
      fields = boardTypes.subtracting([.reference]).map(\.rawValue)
      if boardTypes.contains(.pin), q.contains(".") { fields.append(Self.qualifiedPinField) }
      guard !fields.isEmpty else { return results }
    }
    let fieldList = fields.map(String.init).joined(separator: ",")
    let sql = """
      SELECT p,i FROM terms WHERE field IN (\(fieldList)) AND instr(term,?1)>0
      AND (field<>\(Self.qualifiedPinField) OR term=?1 OR
           (instr(term,?1)=1 AND NOT EXISTS
             (SELECT 1 FROM terms WHERE field=\(Self.qualifiedPinField) AND term=?1)))
      GROUP BY p,i
      ORDER BY min(CASE WHEN term=?1 THEN 0 WHEN instr(term,?1)=1 THEN 1 ELSE 2 END), min(field),p,i
      """
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return results }
    sqlite3_bind_text(stmt, 1, q, -1, sqlCopy)
    let referenceHits = Set(results)
    while sqlite3_step(stmt) == SQLITE_ROW {
      let target = Target(page: Int(sqlite3_column_int64(stmt, 0)), item: Int(sqlite3_column_int64(stmt, 1)))
      if !referenceHits.contains(target) { results.append(target) }
    }
    return results
  }
}
