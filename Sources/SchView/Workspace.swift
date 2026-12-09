import SwiftUI
import UniformTypeIdentifiers

@MainActor final class CanvasViewport: ObservableObject {
  @Published fileprivate(set) var value = Viewport()
}

@MainActor final class Workspace: ObservableObject {
  @Published private(set) var index: Index?
  let viewport = CanvasViewport()
  var view: Viewport {
    get { viewport.value }
    set {
      let old = viewport.value
      guard newValue != old else { return }
      if old.page != newValue.page || old.selected != newValue.selected { objectWillChange.send() }
      viewport.value = newValue
    }
  }
  @Published var query = "" { didSet { refreshSearch() } }
  @Published var boardSearchTypes: Set<BoardSearchType> = [.reference] { didSet { refreshSearch() } }
  @Published var results: [Target] = []
  @Published var candidates: [Int] = []
  @Published var preview: Int?
  @Published var activeNet: Int?
  @Published var busy = false
  @Published var diagnostics = false
  @Published var collapsed = Set<String>()
  @Published var layerBrowser = BoardLayerBrowser()
  private var layersBeforeShowAll: Set<Int>?
  @Published var hiddenLayers = Set<Int>() {
    didSet { if !hiddenLayers.isEmpty { layersBeforeShowAll = nil } }
  }
  @Published var hiddenComponents = Set<String>()
  @Published var hiddenObjects = Set<String>()
  @Published var error: String?
  @Published var source: URL?
  private(set) var sourceRoot: URL?
  @Published private(set) var showsWelcome = true
  @Published private(set) var backStack: [Viewport] = []
  @Published private(set) var forwardStack: [Viewport] = []
  private var taskID = UUID()
  private let cacheDirectory: URL?
  private let preferences: UserDefaults
  init(cacheDirectory: URL? = nil, preferences: UserDefaults = .standard) {
    self.cacheDirectory = cacheDirectory
    self.preferences = preferences
  }
  private func refreshSearch() {
    results = index?.search(query, boardTypes: boardSearchTypes) ?? []
  }
  var canCloseFile: Bool { index != nil || busy }
  var page: Sheet? {
    guard let pages = index?.model.pages, pages.indices.contains(view.page) else { return nil }
    return pages[view.page]
  }
  var isBoard: Bool { page?.layers != nil }
  var selection: DrawingItem? {
    guard let items = page?.items, let i = view.selected, items.indices.contains(i) else {
      return nil
    }
    return items[i]
  }
  var allWarnings: [String] {
    index?.model.pages.flatMap { p in p.warnings.map { p.breadcrumb + " · " + $0.localized() } }
      ?? []
  }

  func openPanel() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = ["dsn", "schdoc", "prjpcb", "brd"].compactMap {
      UTType(filenameExtension: $0)
    }
    panel.message = L10n.text(
      "Select a schematic, an Altium project, or an Allegro board (.brd).")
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
    if let layers = page?.layers {
      let favorites = preferences.array(forKey: favoritesKey(for: source)) as? [Int]
      layerBrowser = BoardLayerBrowser(layers, savedFavorites: favorites)
      hiddenLayers = Set(layers.filter { $0.initiallyHidden == true }.map(\.id))
    }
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
    layerBrowser = BoardLayerBrowser()
    layersBeforeShowAll = nil
    hiddenLayers = []
    hiddenObjects = []
    hiddenComponents = []
    query = ""
    boardSearchTypes = [.reference]
    activeNet = nil
    candidates = []
    preview = nil
    backStack = []
    forwardStack = []
  }
  private func favoritesKey(for source: URL) -> String {
    "PCB.FavoriteLayers." + source.standardizedFileURL.resolvingSymlinksInPath().path
  }
  func toggleFavoriteLayer(_ id: Int) {
    guard let source else { return }
    if !layerBrowser.favorites.insert(id).inserted { layerBrowser.favorites.remove(id) }
    preferences.set(layerBrowser.favorites.sorted(), forKey: favoritesKey(for: source))
  }
  func isolateFavoriteLayers() {
    guard let layers = page?.layers, !layerBrowser.favorites.isEmpty else { return }
    layersBeforeShowAll = nil
    hiddenLayers = Set(layers.map(\.id)).subtracting(layerBrowser.favorites)
  }
  var allLayersButtonTitle: String {
    if layersBeforeShowAll != nil { return L10n.text("Restore selection") }
    return L10n.text(hiddenLayers.isEmpty ? "Hide all layers" : "Show All")
  }
  func toggleAllLayers() {
    guard let layers = page?.layers else { return }
    if let saved = layersBeforeShowAll {
      hiddenLayers = saved
    } else if hiddenLayers.isEmpty {
      hiddenLayers = Set(layers.map(\.id))
    } else {
      layersBeforeShowAll = hiddenLayers
      hiddenLayers = []
    }
  }
  func fit() {
    guard let p = page else { return }
    view = Viewport(page: view.page, selected: view.selected,
                    center: CGPoint(x: p.width / 2, y: p.height / 2), zoom: 1)
  }
  private func navigate(to destination: Viewport) {
    if view != destination {
      if backStack.last != view { backStack.append(view) }
      forwardStack = []
      view = destination
    }
    if !candidates.isEmpty { candidates = [] }
    if preview != nil { preview = nil }
  }
  func showPage(_ id: Int) {
    guard view.page != id, let pages = index?.model.pages, pages.indices.contains(id) else { return }
    let p = pages[id]
    navigate(to: Viewport(page: id, center: CGPoint(x: p.width / 2, y: p.height / 2)))
  }
  func jump(_ target: Target) {
    guard let pages = index?.model.pages, pages.indices.contains(target.page) else { return }
    let p = pages[target.page]
    guard p.items.indices.contains(target.item) else { return }
    let obj = p.items[target.item]
    let box = obj.kind == "legend" ? BoardDrawing.textBounds(obj) : obj.bounds
    let center: CGPoint
    if obj.kind == "pin", !obj.isHidden, let hot = obj.points.first {
      center = hot
    } else {
      center = CGPoint(x: box.midX, y: box.midY)
    }
    let size = max(box.width / max(1, p.width), box.height / max(1, p.height))
    let board = p.layers != nil
    let zoom = min(board ? 12 : 6, max(1.4, (board ? 0.24 : 0.5) / max(0.001, size)))
    navigate(to: Viewport(page: target.page, selected: target.item, center: center, zoom: zoom))
    revealBoardItem(obj)
    if let n = activeNet, obj.net != n { activeNet = nil }
  }
  func boardItemVisible(_ item: DrawingItem) -> Bool {
    guard let layer = item.layer else { return false }
    return boardVisibility.shows(layer: layer, ref: item.ref, object: BoardObject(item: item)?.rawValue ?? item.kind)
  }
  var boardVisibility: BoardVisibility {
    BoardVisibility(layers: hiddenLayers, components: hiddenComponents, objects: hiddenObjects)
  }
  private func revealBoardItem(_ item: DrawingItem) {
    guard let layer = item.layer else { return }
    if let ref = item.ref { hiddenComponents.remove(ref) }
    hiddenLayers.remove(layer)
    hiddenObjects.remove(BoardObject(item: item)?.rawValue ?? item.kind)
  }
  func choose(_ i: Int) {
    guard let items = page?.items, items.indices.contains(i) else { return }
    if selection?.net != items[i].net { activeNet = nil }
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
    if let selection { revealBoardItem(selection) }
    preview = nil
    candidates = []
    if selection?.net != activeNet { activeNet = nil }
  }
}
