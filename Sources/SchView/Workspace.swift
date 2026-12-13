import SwiftUI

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
  @Published private(set) var results: [Target] = []
  @Published private(set) var candidates: [Int] = []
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
  struct Location: Equatable {
    let view: Viewport
    let net: Int?
  }
  private var location: Location { Location(view: view, net: activeNet) }
  // Navigation publishes the new viewport and net. Keep the growing stacks out of @Published.
  private(set) var backStack: [Location] = []
  private(set) var forwardStack: [Location] = []
  private var loadingFile: URL?
  var requestedFile: URL? { loadingFile ?? source }
  private var loading: Task<Index, Error>?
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

  func resolveDirectory() {
    guard let source else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.prompt = L10n.text("Load Subsheets")
    if panel.runModal() == .OK { open(source, root: panel.url) }
  }
  @discardableResult func open(_ url: URL, root: URL? = nil, keepIfCurrent: Bool = false) -> Task<Void, Never> {
    let current = keepIfCurrent && source == url && sourceRoot == nil && root == nil ? index : nil
    loading?.cancel()
    loadingFile = url
    busy = true
    error = nil
    let job = Task.detached(priority: .userInitiated) { [cacheDirectory] in
      if let current, current.model.pages.allSatisfy({ $0.width > 0 }), current.sourcesMatch {
        return current
      }
      let reader = DesignReader()
      return try await withTaskCancellationHandler {
        try Index.load(url, root: root, cacheAt: cacheDirectory, reader: reader)
      } onCancel: {
        reader.cancel()
      }
    }
    loading = job
    return Task {
      let result = await withTaskCancellationHandler {
        await job.result
      } onCancel: {
        job.cancel()
      }
      guard loading == job else { return }
      defer {
        loading = nil
        loadingFile = nil
        busy = false
      }
      guard !Task.isCancelled, !job.isCancelled else { return }
      switch result {
      case .success(let loaded):
        if loaded !== index { install(loaded, source: url, root: root) }
      case .failure(let error):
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
    loading?.cancel()
    loading = nil
    loadingFile = nil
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
  private func navigate(to destination: Viewport, net: Int?) {
    if view != destination || activeNet != net {
      if backStack.last != location { backStack.append(location) }
      if !forwardStack.isEmpty { forwardStack = [] }
      view = destination
      activeNet = net
    }
    if !candidates.isEmpty { candidates = [] }
    if preview != nil { preview = nil }
  }
  func showPage(_ id: Int) {
    guard view.page != id, let pages = index?.model.pages, pages.indices.contains(id) else { return }
    let p = pages[id]
    navigate(to: Viewport(page: id, center: CGPoint(x: p.width / 2, y: p.height / 2)), net: activeNet)
  }
  @discardableResult func submitSearch() -> Bool {
    if !isBoard, let index {
      let nets = index.model.networks(named: query, among: results)
      if nets.count > 1 { return false }
      if let net = nets.first {
        let matches = results.lazy.filter { index.model.pages[$0.page].items[$0.item].net == net }
        if let target = matches.first(where: { $0.page == view.page }) ?? matches.first
          ?? index.endpoints[net]?.first {
          jump(target, tracking: net)
        } else {
          navigate(to: view, net: net)
        }
        return true
      }
    }
    if results.count == 1, let target = results.first { jump(target) }
    return false
  }
  func jump(_ target: Target, tracking net: Int? = nil) {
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
    navigate(to: Viewport(page: target.page, selected: target.item, center: center, zoom: zoom),
             net: obj.kind == "pad" ? obj.net : net ?? (obj.net == activeNet ? activeNet : nil))
    revealBoardItem(obj)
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
    if let ref = item.ref, hiddenComponents.contains(ref) { hiddenComponents.remove(ref) }
    if hiddenLayers.contains(layer) { hiddenLayers.remove(layer) }
    let kind = BoardObject(item: item)?.rawValue ?? item.kind
    if hiddenObjects.contains(kind) { hiddenObjects.remove(kind) }
  }
  func choose(_ i: Int) {
    guard let items = page?.items, items.indices.contains(i) else { return }
    if selection?.net != items[i].net { activeNet = nil }
    view.selected = i
    candidates = []
    preview = nil
  }
  func selectPad(_ id: Int?, among hits: [Int]) {
    guard let page, page.layers != nil,
      hits.allSatisfy({ page.items.indices.contains($0) && page.items[$0].kind == "pad" }),
      id.map(hits.contains) ?? hits.isEmpty else { return }
    var destination = view
    destination.selected = id
    navigate(to: destination, net: id.flatMap { page.items[$0].net })
    if hits.count > 1 { candidates = hits }
  }
  func clicked(_ ids: [Int]) {
    if isBoard {
      selectPad(ids.first, among: ids)
      return
    }
    guard let page, ids.allSatisfy(page.items.indices.contains) else { return }
    if ids.count == 1 {
      choose(ids[0])
    } else {
      preview = nil
      candidates = ids
      view.selected = nil
      activeNet = nil
    }
  }
  func connections(_ member: Int? = nil) { activeNet = member ?? selection?.net }
  func back() {
    guard let previous = backStack.popLast() else { return }
    forwardStack.append(location)
    restore(previous)
  }
  func forward() {
    guard let next = forwardStack.popLast() else { return }
    backStack.append(location)
    restore(next)
  }
  private func restore(_ saved: Location) {
    view = saved.view
    activeNet = saved.net
    if let selection { revealBoardItem(selection) }
    preview = nil
    candidates = []
  }
}
