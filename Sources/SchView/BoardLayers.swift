import SwiftUI

enum BoardLayerGroup: String, CaseIterable {
  case surface = "Outer copper"
  case silkscreen = "Silkscreen"
  case outline = "Outline and multilayer"
  case inner = "Inner copper"
  case assembly = "Assembly"
  case auxiliary = "Other drawing layers"

  static func group(_ layer: BoardLayer, outerCopper: Set<Int>) -> Self {
    if layer.id >> 8 == 6 { return outerCopper.contains(layer.id) ? .surface : .inner }
    let name = layer.name.uppercased()
    if layer.id == 0x10000 || name.hasSuffix(" / OUTLINE") { return .outline }
    if layer.isSilkscreen { return .silkscreen }
    if name.contains(" / ASSEMBLY_") || name.contains(" / PLACE_BOUND_") { return .assembly }
    return .auxiliary
  }
}

struct BoardLayerBrowser {
  let groups: [BoardLayerGroup: [BoardLayer]]
  var favorites: Set<Int>
  var favoritesOnly = true
  var expanded: Set<BoardLayerGroup>

  init(_ layers: [BoardLayer] = [], savedFavorites: [Int]? = nil) {
    let copper = layers.map(\.id).filter { $0 >> 8 == 6 }
    let outer = Set([copper.min(), copper.max()].compactMap { $0 })
    let groups = Dictionary(grouping: layers) { BoardLayerGroup.group($0, outerCopper: outer) }
    self.groups = groups
    let available = Set(layers.map(\.id))
    if let savedFavorites {
      favorites = available.intersection(savedFavorites)
    } else {
      let common: [BoardLayerGroup] = [.surface, .silkscreen, .outline]
      let ids = common.flatMap { groups[$0] ?? [] }.map(\.id)
      favorites = ids.isEmpty ? available : Set(ids)
    }
    let initial = favorites
    expanded = Set(
      groups.keys.filter { group in
        groups[group]?.contains { initial.contains($0.id) } == true
      })
  }

  func listed(in group: BoardLayerGroup) -> [BoardLayer] {
    let layers = groups[group] ?? []
    return favoritesOnly ? layers.filter { favorites.contains($0.id) } : layers
  }
}

struct BoardLayerControls: View {
  @ObservedObject var work: Workspace

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        let count = work.page?.layers?.count ?? 0
        Text(L10n.text("%@ of %@ visible", String(count - work.hiddenLayers.count), String(count)))
          .font(.caption).foregroundStyle(.secondary)
        Spacer(minLength: 4)
        Button(work.allLayersButtonTitle) { work.toggleAllLayers() }.buttonStyle(.link)
      }
      Toggle(L10n.text("List favorites only"), isOn: $work.layerBrowser.favoritesOnly)
      Button(L10n.text("Show only favorites on canvas")) { work.isolateFavoriteLayers() }
        .buttonStyle(.link).disabled(work.layerBrowser.favorites.isEmpty)
      Divider()
      if work.layerBrowser.favoritesOnly && work.layerBrowser.favorites.isEmpty {
        Text(L10n.text("Turn off the favorites filter and star the layers you need."))
          .font(.caption).foregroundStyle(.secondary)
      }
      ForEach(BoardLayerGroup.allCases, id: \.self) { group in
        let layers = work.layerBrowser.listed(in: group)
        if !layers.isEmpty {
          DisclosureGroup(
            isExpanded: Binding(
              get: { work.layerBrowser.expanded.contains(group) },
              set: {
                if $0 {
                  work.layerBrowser.expanded.insert(group)
                } else {
                  work.layerBrowser.expanded.remove(group)
                }
              }
            )
          ) {
            ForEach(layers) { layer in
              layerRow(layer, in: group)
            }
          } label: {
            HStack {
              Text(L10n.text(group.rawValue)).fontWeight(.medium)
              Spacer()
              Text(String(layers.count)).monospacedDigit().foregroundStyle(.secondary)
            }
          }
        }
      }
    }.padding(10)
  }

  private func layerRow(_ layer: BoardLayer, in group: BoardLayerGroup) -> some View {
    let favorite = work.layerBrowser.favorites.contains(layer.id)
    let favoriteAction = L10n.text(
      favorite ? "Remove %@ from favorites" : "Add %@ to favorites", layer.name)
    let soloAction = L10n.text("Show only %@", layer.name)
    return HStack(spacing: 5) {
      Toggle(
        isOn: Binding(
          get: { !work.hiddenLayers.contains(layer.id) },
          set: {
            if $0 { work.hiddenLayers.remove(layer.id) } else { work.hiddenLayers.insert(layer.id) }
          }
        )
      ) {
        HStack(spacing: 4) {
          Circle().fill(Color(nsColor: BoardDrawing.color(layer.id))).frame(width: 7, height: 7)
          Text(layerName(layer, in: group)).lineLimit(2).help(layer.name)
        }
      }
      Spacer(minLength: 0)
      Button {
        work.toggleFavoriteLayer(layer.id)
      } label: {
        Image(systemName: favorite ? "star.fill" : "star")
      }
      .accessibilityLabel(favoriteAction).help(favoriteAction)
      Button {
        work.hiddenLayers = Set((work.page?.layers ?? []).map(\.id)).subtracting([layer.id])
      } label: {
        Image(systemName: "scope")
      }
      .accessibilityLabel(soloAction).help(soloAction)
    }.buttonStyle(.borderless).padding(.vertical, 3)
  }

  private func layerName(_ layer: BoardLayer, in group: BoardLayerGroup) -> String {
    let parts = layer.name.components(separatedBy: " / ")
    if group == .surface || group == .inner { return parts.last ?? layer.name }
    if group == .silkscreen, parts.count == 2 {
      let side: String
      switch parts[1] {
      case "SILKSCREEN_TOP": side = L10n.text("Top")
      case "SILKSCREEN_BOTTOM": side = L10n.text("Bottom")
      default: return layer.name
      }
      let purpose: String
      switch parts[0] {
      case "REF DES": purpose = L10n.text("Reference designators")
      case "PACKAGE GEOMETRY": purpose = L10n.text("Package geometry")
      default: purpose = parts[0]
      }
      return side + " · " + purpose
    }
    return layer.name
  }
}
