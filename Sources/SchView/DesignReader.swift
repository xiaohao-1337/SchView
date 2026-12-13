import Foundation

struct DesignReader: Sendable {
  static let executable = Bundle.main.executableURL?.deletingLastPathComponent()
    .appendingPathComponent("schview-reader")
  private let worker = Process()

  func cancel() {
    if worker.isRunning { worker.terminate() }
  }

  func read(
    _ path: String, using executable: URL, root: URL?, logDirectory dir: URL,
    store: (Data) throws -> Void
  ) throws -> Schematic {
    let fm = FileManager.default
    let pipe = Pipe()
    let errors = dir.appendingPathComponent(UUID().uuidString)
    guard fm.createFile(atPath: errors.path, contents: nil) else {
      throw SchError(L10n.text("Unable to create the reader log."))
    }
    defer { try? fm.removeItem(at: errors) }
    let err = try FileHandle(forWritingTo: errors)
    defer { try? err.close() }
    worker.executableURL = executable
    worker.arguments = (root.map { ["-root", $0.path] } ?? []) + ["-json-errors", "-chunks", "--", path]
    worker.standardOutput = pipe
    worker.standardError = err
    try Task.checkCancellation()
    try worker.run()
    if Task.isCancelled { cancel() }
    let result = Result { try readStream(pipe.fileHandleForReading, store: store) }
    if case .failure = result { cancel() }
    try? pipe.fileHandleForReading.close()
    worker.waitUntilExit()
    try Task.checkCancellation()
    if worker.terminationStatus != 0 {
      let message = (try? Data(contentsOf: errors)).flatMap {
        try? JSONDecoder().decode(ReaderMessage.self, from: $0)
      }
      if message == nil, case .failure(let error) = result, error is SchError { throw error }
      throw SchError(
        L10n.text("Unable to read %@", URL(fileURLWithPath: path).lastPathComponent) + "\n"
          + (message?.localized() ?? L10n.text("The reader exited unexpectedly.")))
    }
    let model = try result.get()
    guard !model.pages.isEmpty else {
      throw SchError(L10n.text("No readable schematic sheets in this project."))
    }
    return model
  }

  private func readStream(_ handle: FileHandle, store: (Data) throws -> Void) throws -> Schematic {
    let fd = dup(handle.fileDescriptor)
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    guard let input = fdopen(fd, "r") else {
      close(fd)
      throw POSIXError(.EIO)
    }
    var line: UnsafeMutablePointer<CChar>?
    var capacity = 0
    defer {
      free(line)
      fclose(input)
    }
    return try ModelStream.decode {
      let length = getline(&line, &capacity, input)
      if length < 0, feof(input) != 0 { return nil }
      guard length > 0, let line, line[length - 1] == 10 else { throw ModelStream.invalid }
      let chunk = Data(bytesNoCopy: line, count: length, deallocator: .none)
      try store(chunk)
      return chunk
    }
  }
}

enum ModelStream {
  private struct Header: Decodable {
    let model: Schematic
    let counts: [Int]
  }

  static var invalid: SchError { SchError(L10n.text("Invalid response from the schematic reader.")) }

  // Both getline and SQLite lend their buffer only until the next read.
  static func decode(next: () throws -> Data?) throws -> Schematic {
    let decoder = JSONDecoder()
    func read<T: Decodable>(_ type: T.Type) throws -> T {
      try Task.checkCancellation()
      guard let data = try next(), let value = try? decoder.decode(type, from: data) else { throw invalid }
      return value
    }

    let header = try read(Header.self)
    var model = header.model
    guard header.counts.count == model.pages.count else { throw invalid }
    for (i, count) in header.counts.enumerated() {
      if count == 0 { continue }
      model.pages[i].items = try DrawingItems(count: count) { try read([DrawingItem].self) }
    }
    guard try next() == nil else { throw invalid }
    return model
  }
}
