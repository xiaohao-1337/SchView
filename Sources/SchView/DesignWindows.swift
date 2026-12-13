import SwiftUI
import UniformTypeIdentifiers

@MainActor final class DesignWindows: NSObject, ObservableObject {
  private struct DocumentWindow {
    let window: NSWindow
    let work: Workspace
    let present: (UUID) -> Void
  }
  private var documents: [ObjectIdentifier: DocumentWindow] = [:]
  private var pending: [(URL, URL?)] = []
  private var opening: [UUID: (file: URL, root: URL?)] = [:]

  func attach(_ window: NSWindow, id: UUID, work: Workspace, present: @escaping (UUID) -> Void) {
    let key = ObjectIdentifier(window)
    guard documents[key] == nil else { return }
    let request = opening.removeValue(forKey: id)
    // Finder may create additional untitled scenes when it delivers several URLs at launch.
    if request == nil && work.showsWelcome && !work.canCloseFile && !documents.isEmpty {
      window.close()
      return
    }
    documents[key] = DocumentWindow(window: window, work: work, present: present)
    NotificationCenter.default.addObserver(self, selector: #selector(windowClosed(_:)),
                                           name: NSWindow.willCloseNotification, object: window)
    if let request {
      work.open(request.file, root: request.root)
    }
    let requests = pending
    pending.removeAll()
    for (file, root) in requests { open(file, root: root) }
  }

  @objc private func windowClosed(_ notification: Notification) {
    guard let window = notification.object as? NSWindow else { return }
    NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
    documents.removeValue(forKey: ObjectIdentifier(window))?.work.closeFile()
  }

  func open(_ url: URL, root: URL? = nil, from origin: Workspace? = nil) {
    let file = url.standardizedFileURL.resolvingSymlinksInPath()
    guard let presenter = documents.values.first(where: { $0.work === origin }) ?? documents.values.first else {
      pending.append((file, root))
      return
    }
    if let doc = documents.values.first(where: { $0.work.requestedFile == file }) {
      if !doc.work.busy { doc.work.open(file, root: root ?? doc.work.sourceRoot, keepIfCurrent: true) }
      doc.window.makeKeyAndOrderFront(nil)
    } else if let empty = !presenter.work.canCloseFile ? presenter : documents.values.first(where: { !$0.work.canCloseFile }) {
      empty.work.open(file, root: root)
      empty.window.makeKeyAndOrderFront(nil)
    } else if !opening.values.contains(where: { $0.file == file }) {
      let id = UUID()
      opening[id] = (file, root)
      presenter.present(id)
    }
  }

  func openPanel(from origin: Workspace?) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = ["dsn", "schdoc", "prjpcb", "brd"].compactMap {
      UTType(filenameExtension: $0)
    }
    panel.allowsMultipleSelection = true
    panel.message = L10n.text("Select a schematic, an Altium project, or an Allegro board (.brd).")
    if panel.runModal() == .OK {
      for url in panel.urls { open(url, from: origin) }
    }
  }

  func sample(from origin: Workspace?) {
    if let url = Bundle.main.resourceURL?.appendingPathComponent("ClayR6/CLAYR6.DSN") {
      open(url, from: origin)
    }
  }

  var reopenArguments: [String] {
    documents.values.flatMap { doc -> [String] in
      let work = doc.work
      guard let file = work.source else { return [] }
      return ["--reopen-schematic", file.path] + (work.sourceRoot.map { ["--reopen-root", $0.path] } ?? [])
    }
  }

  func reopen(arguments: [String]) {
    var args = arguments[...]
    while let option = args.popFirst() {
      guard option == "--reopen-schematic", let path = args.popFirst() else { continue }
      var root: URL?
      if args.first == "--reopen-root" {
        args = args.dropFirst()
        root = args.popFirst().map { URL(fileURLWithPath: $0) }
      }
      open(URL(fileURLWithPath: path), root: root)
    }
  }
}
