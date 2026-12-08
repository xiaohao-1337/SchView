import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Workspace: ObservableObject {
  @Published private(set) var index: Index?
  @Published var view = Viewport()
  @Published var query = "" { didSet { results = index?.search(query) ?? [] } }
  @Published var results: [Target] = []
  @Published var candidates: [Int] = []
  @Published var preview: Int?
  @Published var activeNet: Int?
  @Published var busy = false
  @Published var diagnostics = false
  @Published var collapsed = Set<String>()
  @Published var error: String?
  @Published var source: URL?
  private(set) var sourceRoot: URL?
  @Published private(set) var showsWelcome = true
  @Published private(set) var backStack: [Viewport] = []
  @Published private(set) var forwardStack: [Viewport] = []
  private var taskID = UUID()
  private let cacheDirectory: URL?
  init(cacheDirectory: URL? = nil) { self.cacheDirectory = cacheDirectory }
  var canCloseFile: Bool { index != nil || busy }
  var page: Sheet? { index?.model.pages[view.page] }
  var selection: DrawingItem? { view.selected.flatMap { page?.items[$0] } }
  var allWarnings: [String] {
    index?.model.pages.flatMap { p in p.warnings.map { p.breadcrumb + " · " + $0.localized() } }
      ?? []
  }

  func openPanel() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = ["dsn", "schdoc", "prjpcb"].compactMap {
      UTType(filenameExtension: $0)
    }
    panel.message = L10n.text(
      "Select an OrCAD schematic (.dsn), Altium sheet (.SchDoc), or Altium project (.PrjPcb).")
    if panel.runModal() == .OK, let url = panel.url { open(url) }
  }
  func resolveDirectory() {
    guard let source else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.prompt = L10n.text("Load Subsheets")
    if panel.runModal() == .OK { open(source, root: panel.url) }
  }
  func sample() {
    if let url = Bundle.main.resourceURL?.appendingPathComponent("ClayR6/CLAYR6.DSN") { open(url) }
  }
  @discardableResult func open(_ url: URL, root: URL? = nil) -> Task<Void, Never> {
    let token = UUID()
    taskID = token
    busy = true
    error = nil
    return Task {
      guard token == taskID else { return }
      do {
        let loaded = try await Task.detached(priority: .userInitiated) { [cacheDirectory] in
          try Index.load(url, root: root, cacheAt: cacheDirectory)
        }.value
        guard token == taskID else { return }
        install(loaded, source: url, root: root)
      } catch {
        guard token == taskID else { return }
        if let known = error as? SchError {
          self.error = known.errorDescription
        } else {
          let cocoa = error as NSError
          self.error =
            cocoa.domain == NSCocoaErrorDomain
            ? cocoa.localizedDescription
            : L10n.text("Unable to open the file (error %@).", String(cocoa.code))
        }
      }
      busy = false
    }
  }
  func install(_ loaded: Index, source: URL, root: URL? = nil) {
    clearDocumentState()
    showsWelcome = false
    index = loaded
    self.source = source
    sourceRoot = root
    fit()
  }
  func closeFile() {
    taskID = UUID()
    busy = false
    showsWelcome = false
    clearDocumentState()
  }
  private func clearDocumentState() {
    index = nil
    view = Viewport()
    source = nil
    sourceRoot = nil
    error = nil
    diagnostics = false
    collapsed = []
    query = ""
    activeNet = nil
    candidates = []
    preview = nil
    backStack = []
    forwardStack = []
  }
  func fit() {
    guard let p = page else { return }
    view.center = CGPoint(x: p.width / 2, y: p.height / 2)
    view.zoom = 1
  }
  private func remember() {
    if backStack.last != view { backStack.append(view) }
    forwardStack = []
    candidates = []
    preview = nil
  }
  func showPage(_ id: Int) {
    guard view.page != id else { return }
    remember()
    view.page = id
    view.selected = nil
    fit()
  }
  func jump(_ target: Target) {
    guard let p = index?.model.pages[target.page] else { return }
    remember()
    view.page = target.page
    view.selected = target.item
    let obj = p.items[target.item]
    let box = obj.bounds
    view.center =
      obj.kind == "pin" && !obj.isHidden ? obj.vertices[0] : CGPoint(x: box.midX, y: box.midY)
    let size = max(box.width / max(1, p.width), box.height / max(1, p.height))
    view.zoom = min(6, max(1.4, 0.5 / max(0.001, size)))
    if let n = activeNet, obj.net != n { activeNet = nil }
  }
  func choose(_ i: Int) {
    if selection?.net != page?.items[i].net { activeNet = nil }
    view.selected = i
    candidates = []
    preview = nil
  }
  func clicked(_ ids: [Int]) {
    preview = nil
    candidates = []
    if ids.count == 1 {
      choose(ids[0])
    } else {
      candidates = ids
      view.selected = nil
      activeNet = nil
    }
  }
  func connections(_ member: Int? = nil) { activeNet = member ?? selection?.net }
  func back() {
    guard let previous = backStack.popLast() else { return }
    forwardStack.append(view)
    restore(previous)
  }
  func forward() {
    guard let next = forwardStack.popLast() else { return }
    backStack.append(view)
    restore(next)
  }
  private func restore(_ saved: Viewport) {
    view = saved
    preview = nil
    candidates = []
    if selection?.net != activeNet { activeNet = nil }
  }
}
