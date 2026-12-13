import CryptoKit
import Foundation
import SQLite3

private let sqlCopy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
private func fingerprint(_ data: Data) -> String {
  SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}
private func digest(_ path: String) throws -> String {
  var info = stat()
  guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
    throw SchError(L10n.text("%@ is not a regular file.", path))
  }
  return try fingerprint(Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe))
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
    for (p, page) in model.pages.enumerated() {
      if page.layers != nil {
        for (i, item) in page.items.enumerated() where item.kind == "footprint" {
          if let ref = item.ref { placements[ref, default: []].append(Target(page: p, item: i)) }
        }
      } else {
        for (i, item) in page.items.enumerated() where item.kind == "pin" {
          if let net = item.net { endpoints[net, default: []].append(Target(page: p, item: i)) }
        }
      }
    }
    placementsByReference = placements
    boardReferences = placements.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }
  deinit { sqlite3_close(db) }

  var sourcesMatch: Bool { Self.sourcesMatch(model) }

  private static func sourcesMatch(_ model: Schematic) -> Bool {
    (model.fileTargets ?? [:]).allSatisfy { !Task.isCancelled && matchesFileTarget($0.key, $0.value) }
      && model.files.allSatisfy { !Task.isCancelled && (try? digest($0.key)) == $0.value }
  }

  static func load(
    _ file: URL, root: URL? = nil, cacheAt: URL? = nil, reader: DesignReader = DesignReader()
  ) throws -> Index {
    try Task.checkCancellation()
    let fm = FileManager.default
    let path = file.resolvingSymlinksInPath().standardizedFileURL.path
    let dir = try cacheAt ?? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil,
                                    create: true).appendingPathComponent("SchView")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    var cacheFile: URL?
    guard let bin = DesignReader.executable else {
      throw SchError(L10n.text("The reader exited unexpectedly."))
    }
    if root == nil {
      let key = fingerprint(Data(["index-8", try digest(bin.path), path, ""].joined(separator: "\u{0}").utf8))
      let target = dir.appendingPathComponent(key + ".sqlite")
      if let hit = readCached(target, source: path) { return hit }
      cacheFile = target
    }

    try Task.checkCancellation()
    let generation = UUID().uuidString
    let temp = dir.appendingPathComponent(generation + ".sqlite")
    defer { try? fm.removeItem(at: temp) }
    var db = try createDatabase(at: cacheFile == nil ? ":memory:" : temp.path)
    let model: Schematic
    do {
      var row: OpaquePointer?
      defer { sqlite3_finalize(row) }
      if cacheFile != nil {
        let schema = """
          CREATE TABLE generation(id TEXT NOT NULL);
          INSERT INTO generation VALUES ('\(generation)');
          CREATE TABLE model(data BLOB NOT NULL)
          """
        try check(sqlite3_exec(db, schema, nil, nil, nil))
        try check(sqlite3_prepare_v2(db, "INSERT INTO model VALUES (?)", -1, &row, nil))
      }
      model = try reader.read(path, using: bin, root: root, logDirectory: dir) { chunk in
        guard let row else { return }
        try chunk.withUnsafeBytes { bytes in
          defer { sqlite3_clear_bindings(row) }
          try check(sqlite3_bind_blob64(row, 1, bytes.baseAddress, UInt64(bytes.count), nil))
          try check(sqlite3_step(row), SQLITE_DONE)
          try check(sqlite3_reset(row))
        }
      }
    } catch {
      sqlite3_close(db)
      throw error
    }
    // Never publish a partial model or leave its searches tied to a removed file.
    if cacheFile != nil, model.pages.contains(where: { $0.width == 0 }) {
      sqlite3_close(db)
      cacheFile = nil
      db = try createDatabase(at: ":memory:")
    }
    let index = Index(db, model, cached: false)
    try index.build()
    guard let target = cacheFile else { return index }
    try Task.checkCancellation()
    try check(sqlite3_close(db))
    index.db = nil
    guard rename(temp.path, target.path) == 0 else {
      throw SchError(L10n.text("Unable to save the SQLite cache."))
    }
    guard let published = readCached(target, source: path, reusing: (index, generation)) else {
      throw SchError(L10n.text("Unable to open the new index."))
    }
    return published
  }
  private static func createDatabase(at path: String) throws -> OpaquePointer {
    var handle: OpaquePointer?
    guard sqlite3_open(path, &handle) == SQLITE_OK, let db = handle,
      sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK else {
      sqlite3_close(handle)
      throw SchError(L10n.text("Unable to create the SQLite index."))
    }
    return db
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
  private static func readCached(
    _ file: URL, source: String, reusing build: (index: Index, generation: String)? = nil
  ) -> Index? {
    guard let handle = openReadOnly(file) else { return nil }
    // Another opener may have published its own database between rename and open.
    if let build {
      var stamp: OpaquePointer?
      defer { sqlite3_finalize(stamp) }
      if sqlite3_prepare_v2(handle, "SELECT id FROM generation", -1, &stamp, nil) == SQLITE_OK,
        sqlite3_step(stamp) == SQLITE_ROW, let id = sqlite3_column_text(stamp, 0),
        String(cString: id) == build.generation {
        build.index.db = handle
        return build.index
      }
    }
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    func next() throws -> Data? {
      let status = sqlite3_step(stmt)
      if status == SQLITE_DONE { return nil }
      guard status == SQLITE_ROW, let blob = sqlite3_column_blob(stmt, 0) else { throw ModelStream.invalid }
      return Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: blob),
                  count: Int(sqlite3_column_bytes(stmt, 0)), deallocator: .none)
    }
    guard sqlite3_exec(handle, "SELECT term,p,i,field FROM terms LIMIT 0", nil, nil, nil) == SQLITE_OK,
      sqlite3_prepare_v2(handle, "SELECT data FROM model ORDER BY rowid", -1, &stmt, nil) == SQLITE_OK,
      let model = try? ModelStream.decode(next: next), !model.pages.isEmpty,
      model.files[source] != nil || model.files.keys.contains(where: { matchesFileTarget(source, $0) }),
      model.pages.allSatisfy({ $0.width > 0 && $0.height > 0 }),
      sourcesMatch(model)
    else {
      sqlite3_close_v2(handle)
      return nil
    }
    return Index(handle, model, cached: build == nil)
  }
  private static func check(_ rc: Int32, _ wanted: Int32 = SQLITE_OK) throws {
    if rc != wanted { throw SchError(L10n.text("Index operation failed (SQLite %@).", String(rc))) }
  }
  private func exec(_ sql: String) throws { try Self.check(sqlite3_exec(db, sql, nil, nil, nil)) }
  private func build() throws {
    try Task.checkCancellation()
    try exec("CREATE TABLE terms(term TEXT NOT NULL, p INTEGER NOT NULL, i INTEGER NOT NULL, field INTEGER NOT NULL)")
    var row: OpaquePointer?
    defer { sqlite3_finalize(row) }
    try Self.check(sqlite3_prepare_v2(db, "INSERT INTO terms VALUES(?,?,?,?)", -1, &row, nil))
    for (p, page) in model.pages.enumerated() {
      let silk = Set((page.layers ?? []).filter(\.isSilkscreen).map(\.id))
      var wires = Set<Int>()
      let aliases = page.layers == nil
        ? Set(page.items.lazy.filter { $0.kind == "alias" }.compactMap(\.net)) : []
      for (i, it) in page.items.enumerated() {
        if i.isMultiple(of: 512) { try Task.checkCancellation() }
        func insert(_ value: String?, field: Int) throws {
          guard let term = value?.lowercased(), !term.isEmpty else { return }
          sqlite3_reset(row)
          try Self.check(sqlite3_bind_text(row, 1, term, -1, sqlCopy))
          try Self.check(sqlite3_bind_int64(row, 2, Int64(p)))
          try Self.check(sqlite3_bind_int64(row, 3, Int64(i)))
          try Self.check(sqlite3_bind_int(row, 4, Int32(field)))
          try Self.check(sqlite3_step(row), SQLITE_DONE)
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
          if let ref = it.ref, let number = it.number { try insert(ref + "." + number, field: Self.qualifiedPinField) }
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
    guard !q.isEmpty, !q.utf8.contains(0) else { return [] }
    var results: [Target] = []
    var fields = [Self.schematicField]
    if model.pages.first?.layers != nil {
      if boardTypes.contains(.reference) {
        var exact: [Target] = []
        for ref in boardReferences {
          let name = ref.lowercased()
          if name == q {
            exact.append(contentsOf: placementsByReference[ref] ?? [])
          } else if exact.isEmpty && name.hasPrefix(q) {
            results.append(contentsOf: placementsByReference[ref] ?? [])
          }
        }
        if !exact.isEmpty { results = exact }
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
    guard sqlite3_bind_text(stmt, 1, q, -1, sqlCopy) == SQLITE_OK else { return results }
    let referenceHits = Set(results)
    while sqlite3_step(stmt) == SQLITE_ROW {
      guard sqlite3_column_type(stmt, 0) == SQLITE_INTEGER,
        sqlite3_column_type(stmt, 1) == SQLITE_INTEGER else { continue }
      let target = Target(page: Int(sqlite3_column_int64(stmt, 0)), item: Int(sqlite3_column_int64(stmt, 1)))
      guard model.pages.indices.contains(target.page),
        model.pages[target.page].items.indices.contains(target.item) else { continue }
      if !referenceHits.contains(target) { results.append(target) }
    }
    return results
  }
}
