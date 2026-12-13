import SwiftUI

extension Notification.Name { static let focusSchSearch = Notification.Name("SchView.focusSearch") }

private struct ZoomPercentage: View {
  @ObservedObject var viewport: CanvasViewport

  var body: some View {
    Text(viewport.value.zoom.formatted(.percent.precision(.fractionLength(0))))
      .monospacedDigit().font(.caption)
  }
}

struct Workbench: View {
  @EnvironmentObject private var windows: DesignWindows
  @ObservedObject var work: Workspace
  @FocusState private var searchFocus: Bool
  @StateObject private var panels = SidebarLayout()
  private let accent = Color.accentColor
  var body: some View {
    VStack(spacing: 0) {
      if let index = work.index {
        GeometryReader { geometry in
          HStack(spacing: 0) {
            if panels.visible.contains(.project) {
              Group {
                if work.isBoard { boardLayers } else { sidebar(index) }
              }.frame(width: panels.width(.project, in: geometry.size.width)).clipped()
              divider(.project, in: geometry.size.width)
            }
            sheetArea.frame(maxWidth: .infinity, maxHeight: .infinity)
            if panels.visible.contains(.inspector) {
              divider(.inspector, in: geometry.size.width)
              Group {
                if work.isBoard { boardSearch(index) } else { inspector(index) }
              }.frame(width: panels.width(.inspector, in: geometry.size.width))
                .clipped()
                .onDisappear { work.preview = nil }
            }
          }
        }
        Divider()
        HStack(spacing: 14) {
          Label(L10n.text("Read-only"), systemImage: "lock").foregroundStyle(accent)
          if work.isBoard, let pad = work.selection, pad.kind == "pad" {
            boardPadStatus(pad, index)
          } else {
            Text(L10n.text("Format %@", index.model.format))
            if let layers = work.page?.layers {
              Text(L10n.text("Layers · %@", String(layers.count)))
            } else {
              Text(L10n.text("Sheets · %@", String(index.model.pages.count)))
            }
            Text(index.cached ? L10n.text("Index reused") : L10n.text("Index built"))
          }
          Spacer()
          let warnings = index.model.pages.reduce(0) { $0 + $1.warnings.count }
          if warnings > 0 {
            Button(L10n.text("Import warnings · %@", String(warnings))) {
              work.diagnostics = true
            }
            .buttonStyle(.link)
          }
        }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 28)
      } else if work.showsWelcome {
        VStack(alignment: .leading, spacing: 18) {
          Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
            .frame(width: 72, height: 72).accessibilityHidden(true)
          Text("SchView").font(.system(size: 46, weight: .semibold))
          Text(
            L10n.text(
              "Find schematic connections or locate markings on an Allegro PCB.")
          ).foregroundStyle(.secondary)
          HStack {
            Button(L10n.text("Open Design…")) { windows.openPanel(from: work) }.buttonStyle(
              .borderedProminent
            ).tint(accent)
            Button(L10n.text("Try the Clay R6 Sample")) { windows.sample(from: work) }
          }.controlSize(.large)
        }.padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        Color(nsColor: .windowBackgroundColor)
      }
    }
    .overlay {
      if work.busy {
        ProgressView(L10n.text("Reading design…")).padding(24).background(
          .regularMaterial, in: RoundedRectangle(cornerRadius: 12))
      }
    }
    .frame(minWidth: 900, minHeight: 540)
    .toolbar {
      ToolbarItemGroup(placement: .navigation) {
        Button {
          windows.openPanel(from: work)
        } label: {
          Label(L10n.text("Open Design"), systemImage: "folder")
        }.help(L10n.text("Open design (⌘O)"))
        Button {
          work.closeFile()
        } label: {
          Label(L10n.text("Close File"), systemImage: "xmark.circle")
        }.disabled(!work.canCloseFile).help(
          L10n.text("Close the current file and keep the window open"))
        Button {
          work.back()
        } label: {
          Label(L10n.text("Back"), systemImage: "chevron.left")
        }.disabled(work.backStack.isEmpty)
        Button {
          work.forward()
        } label: {
          Label(L10n.text("Forward"), systemImage: "chevron.right")
        }.disabled(work.forwardStack.isEmpty)
      }
      ToolbarItemGroup(placement: .primaryAction) {
        if work.index != nil {
          sidebarToggle(.project)
          sidebarToggle(.inspector)
          Button(
            panels.visible.isEmpty ? L10n.text("Restore Sidebars") : L10n.text("Drawing Only")
          ) { panels.toggleCanvasOnly() }
        }
      }
      ToolbarItem(placement: .primaryAction) { LanguageMenu() }
    }
    .onChange(of: work.index.map(ObjectIdentifier.init)) { loaded in
      panels.showBoardSearchTypes = false
      panels.showObjectFilters = false
      panels.referenceFilter = ""
      guard loaded != nil, work.isBoard || panels.visible.isEmpty else { return }
      for side in Sidebar.allCases where !panels.visible.contains(side) { panels.toggle(side) }
    }
    .onReceive(NotificationCenter.default.publisher(for: .focusSchSearch)) { event in
      guard event.object as? Workspace === work, work.index != nil else { return }
      let side: Sidebar = work.isBoard ? .inspector : .project
      if panels.visible.contains(side) {
        searchFocus = true
      } else {
        panels.toggle(side)
        DispatchQueue.main.async { searchFocus = true }
      }
    }
    .alert(
      L10n.text("Open Failed"),
      isPresented: Binding(get: { work.error != nil }, set: { if !$0 { work.error = nil } })
    ) {
      Button(L10n.text("OK")) { work.error = nil }
    } message: {
      Text(work.error ?? "")
    }
    .sheet(isPresented: $work.diagnostics) {
      VStack(alignment: .leading, spacing: 12) {
        Text(L10n.text("Import Details")).font(.title2)
        ScrollView {
          Text(work.allWarnings.joined(separator: "\n")).textSelection(.enabled).frame(
            maxWidth: .infinity, alignment: .leading)
        }
        HStack {
          if !work.isBoard {
            Button(L10n.text("Locate Subsheet Folder…")) {
              work.diagnostics = false
              work.resolveDirectory()
            }
          }
          Spacer()
          Button(L10n.text("Done")) { work.diagnostics = false }
        }
      }.padding().frame(width: 540, height: 360)
    }
  }
  private func divider(_ side: Sidebar, in width: CGFloat) -> some View {
    SidebarDivider(side: side, width: panels.width(side, in: width)) {
      panels.resize(side, to: $0, in: width)
    }
    .frame(width: SidebarLayout.dividerWidth)
  }

  private func sidebarToggle(_ side: Sidebar) -> some View {
    let title = side.toggleTitle(isVisible: panels.visible.contains(side))
    return Button {
      panels.toggle(side)
    } label: {
      Label(title, systemImage: side == .project ? "sidebar.left" : "sidebar.right")
    }.help(title)
  }

  private var sheetArea: some View {
    VStack(spacing: 0) {
      HStack {
        Image(systemName: "doc").foregroundStyle(.secondary)
        Text(work.isBoard ? (work.page?.name ?? "") : (work.page?.breadcrumb ?? "")).font(.callout).lineLimit(1)
        Spacer()
        Button {
          work.fit()
        } label: {
          Image(systemName: "arrow.up.left.and.arrow.down.right").accessibilityLabel(
            L10n.text("Fit Sheet"))
        }.help(L10n.text("Fit sheet (⌘0)"))
        Button {
          work.view.zoom = max(0.3, work.view.zoom / 1.4)
        } label: {
          Image(systemName: "minus.magnifyingglass").accessibilityLabel(L10n.text("Zoom Out"))
        }
        ZoomPercentage(viewport: work.viewport)
        Button {
          work.view.zoom = min(40, work.view.zoom * 1.4)
        } label: {
          Image(systemName: "plus.magnifyingglass").accessibilityLabel(L10n.text("Zoom In"))
        }
      }.buttonStyle(.borderless).padding(.horizontal, 12).frame(height: 40)
      Divider()
      if let page = work.page, page.width == 0 {
        VStack(spacing: 14) {
          Image(systemName: "doc.badge.ellipsis").font(.largeTitle)
          Text(L10n.text("Incomplete connection information")).font(.headline)
          Text(page.warnings.map { $0.localized() }.joined(separator: "\n")).font(.callout)
            .textSelection(.enabled)
          Button(L10n.text("Locate Subsheet Folder…")) { work.resolveDirectory() }
        }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        SheetCanvas(workspace: work).clipped()
      }
    }
  }

  private func searchField(_ placeholder: String) -> some View {
    HStack {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField(placeholder, text: $work.query).textFieldStyle(
        .plain
      ).focused($searchFocus)
        .onSubmit {
          if work.submitSearch(), !panels.visible.contains(.inspector) { panels.toggle(.inspector) }
        }
      if !work.query.isEmpty { clearSearchButton }
    }.padding(8).background(.background, in: RoundedRectangle(cornerRadius: 7)).padding(10)
  }

  private var clearSearchButton: some View {
    Button { work.query = ""; searchFocus = true } label: {
      Image(systemName: "xmark.circle.fill").accessibilityLabel(L10n.text("Clear Search"))
    }.buttonStyle(.plain)
  }

  private func boardSearchField(_ placeholder: String) -> some View {
    let label = L10n.text("Search PCB")
    let box = RoundedRectangle(cornerRadius: 6)
    let secondary = Color(nsColor: .secondaryLabelColor)
    return VStack(alignment: .leading, spacing: 5) {
      Text(label).font(.callout.weight(.semibold))
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(secondary)
          .accessibilityHidden(true).allowsHitTesting(false)
        TextField(label, text: $work.query, prompt: Text(verbatim: placeholder).foregroundColor(secondary))
          .labelsHidden().textFieldStyle(.plain).font(.body).focused($searchFocus)
          .frame(maxWidth: .infinity)
        if !work.query.isEmpty { clearSearchButton }
      }
      .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 36)
      .background {
        box.fill(Color(nsColor: .textBackgroundColor))
          .contentShape(Rectangle()).onTapGesture { searchFocus = true }
      }
      .overlay {
        box.strokeBorder(searchFocus ? accent : secondary, lineWidth: searchFocus ? 2 : 1)
          .allowsHitTesting(false)
      }
    }.padding(10)
  }

  private func visible<ID: Hashable>(_ id: ID, hidden: Binding<Set<ID>>) -> Binding<Bool> {
    Binding(
      get: { !hidden.wrappedValue.contains(id) },
      set: { show in
        if show { hidden.wrappedValue.remove(id) } else { hidden.wrappedValue.insert(id) }
      })
  }

  private var boardLayers: some View {
    VStack(alignment: .leading, spacing: 0) {
      Picker(L10n.text("PCB display"), selection: $panels.showObjectFilters) {
        Text(L10n.text("PCB Layers")).tag(false)
        Text(L10n.text("Board Objects")).tag(true)
      }.labelsHidden().pickerStyle(.segmented).padding(10)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 2) {
          if panels.showObjectFilters {
            ForEach(BoardObject.allCases, id: \.self) { kind in
              Toggle(kind.title, isOn: visible(kind.rawValue, hidden: $work.hiddenObjects))
                .padding(.horizontal, 12).padding(.vertical, 3)
            }
            Divider().padding(.top, 8)
            sectionTitle(L10n.text("Individual components"))
            TextField(L10n.text("Filter references…"), text: $panels.referenceFilter)
              .textFieldStyle(.roundedBorder).padding(.horizontal, 10)
            LazyVStack(alignment: .leading) {
              ForEach(
                (work.index?.boardReferences ?? []).filter {
                  panels.referenceFilter.isEmpty
                    || $0.localizedCaseInsensitiveContains(panels.referenceFilter)
                }, id: \.self
              ) { ref in
                Toggle(ref, isOn: visible(ref, hidden: $work.hiddenComponents))
              }
            }.padding(.horizontal, 12).padding(.vertical, 6)
          } else {
            BoardLayerControls(work: work)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.toggleStyle(.checkbox).font(.callout)
    }.background(Color(nsColor: .controlBackgroundColor))
  }

  @ViewBuilder private func boardPadStatus(_ pad: DrawingItem, _ index: Index) -> some View {
    let net = pad.net.map(index.model.netName) ?? L10n.text("No net")
    let info = L10n.text("Ref %@ · Pin %@ · Net %@", pad.ref ?? "—", pad.number ?? "—", net)
    Text(verbatim: info).font(.callout.weight(.medium)).foregroundStyle(.primary)
      .lineLimit(1).textSelection(.enabled).help(info)
    if !work.candidates.isEmpty, let page = work.page {
      let visible = work.candidates.filter { work.boardItemVisible(page.items[$0]) }
      if visible.count > 1 {
        Menu(L10n.text("Choose pad (%@)", String(visible.count))) {
          ForEach(visible, id: \.self) { i in
            let item = page.items[i]
            let layer = page.layers?.first { $0.id == item.layer }?.name
            Button([item.title, item.net.map(index.model.netName) ?? L10n.text("No net"), layer]
              .compactMap { $0 }.joined(separator: " · ")) {
              work.selectPad(i, among: visible)
            }
          }
        }.fixedSize()
      }
    }
  }

  private func boardSearch(_ index: Index) -> some View {
    let types = BoardSearchType.allCases.filter(work.boardSearchTypes.contains)
    let placeholder = types.count == 1 ? types[0].placeholder : L10n.text("Search selected objects…")
    return VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(L10n.text("Find by")).font(.callout)
        boardTypeMenu(types)
      }.padding(.horizontal, 10).padding(.top, 10)
      boardSearchField(placeholder).onSubmit {
        if work.results.count == 1, let target = work.results.first { work.jump(target) }
      }
      if types.isEmpty {
        Text(L10n.text("Select at least one object type.")).font(.callout)
          .foregroundStyle(.secondary).padding(.horizontal, 12)
      } else if !work.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        sectionTitle(L10n.text("Search Results · %@", String(work.results.count)))
        if work.results.isEmpty {
          Text(L10n.text("No matches")).foregroundStyle(.secondary).padding()
        }
        targetList(work.results, index)
      }
      Spacer(minLength: 0)
    }.background(Color(nsColor: .controlBackgroundColor))
  }

  private func boardTypeMenu(_ types: [BoardSearchType]) -> some View {
    let names = types.map(\.title).joined(separator: " + ")
    let title: String
    switch types.count {
    case 0: title = L10n.text("Choose types")
    case 1, 2: title = names
    default: title = L10n.text("%@ object types", String(types.count))
    }
    return Button {
      panels.showBoardSearchTypes.toggle()
    } label: {
      HStack {
        Text(title).lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary)
      }
    }
    .buttonStyle(.bordered)
    .accessibilityLabel(L10n.text("Find by")).accessibilityValue(types.isEmpty ? title : names)
    .popover(isPresented: $panels.showBoardSearchTypes, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(BoardSearchType.allCases, id: \.self) { type in
          Toggle(type.title, isOn: Binding(
            get: { work.boardSearchTypes.contains(type) },
            set: { selected in
              if selected { work.boardSearchTypes.insert(type) }
              else { work.boardSearchTypes.remove(type) }
            }))
        }
      }.toggleStyle(.checkbox).padding(12)
    }
  }

  func sidebar(_ index: Index) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      searchField(L10n.text("Search references, pins, nets…"))
      if work.query.isEmpty {
        sectionTitle(L10n.text("Project Sheets"))
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(index.tree.rows(hiding: work.collapsed)) { row in
              Button {
                if let id = row.page {
                  work.showPage(id)
                } else if work.collapsed.contains(row.id) {
                  work.collapsed.remove(row.id)
                } else {
                  work.collapsed.insert(row.id)
                }
              } label: {
                HStack(spacing: 6) {
                  Image(
                    systemName: row.page == nil
                      ? (work.collapsed.contains(row.id) ? "chevron.right" : "chevron.down")
                      : "doc.text"
                  )
                  .font(.caption).foregroundStyle(accent)
                  Text(row.name).font(row.page == nil ? .callout.weight(.semibold) : .callout)
                    .lineLimit(1)
                  Spacer()
                }
                .padding(.vertical, 6).padding(.leading, CGFloat(6 + min(6, row.depth) * 12))
                .background(
                  row.page == work.view.page ? accent.opacity(0.14) : .clear,
                  in: RoundedRectangle(cornerRadius: 5)
                )
                .contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
          }.padding(.horizontal, 7)
        }
      } else {
        sectionTitle(L10n.text("Search Results · %@", String(work.results.count)))
        if work.results.isEmpty {
          Text(L10n.text("No matches")).foregroundStyle(.secondary).padding()
        }
        targetList(work.results, index)
      }
      Spacer(minLength: 0)
    }.background(Color(nsColor: .controlBackgroundColor))
  }
  func sectionTitle(_ title: String) -> some View {
    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(
      .horizontal, 12
    ).padding(.vertical, 9)
  }
  func targetList(_ targets: [Target], _ index: Index) -> some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 2) {
        ForEach(targets) { t in
          let p = index.model.pages[t.page]
          let it = p.items[t.item]
          Button {
            work.jump(t)
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text(it.kind == "wire" ? it.net.map(index.model.netName) ?? it.title : it.title)
                .font(.callout.weight(.medium)).lineLimit(2)
              Text(resultDetail(it, p, index)).font(.caption).foregroundStyle(.secondary).lineLimit(4)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
              .background(
                work.view.page == t.page && work.view.selected == t.item
                  ? accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 4)
              )
              .contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
      }.padding(.horizontal, 6)
    }
  }
  private func resultDetail(_ item: DrawingItem, _ page: Sheet, _ index: Index) -> String {
    guard let layers = page.layers else { return page.breadcrumb }
    let layer = layers.first { $0.id == item.layer }
    let kind = item.kind == "legend"
      ? (layer?.isSilkscreen == true ? BoardSearchType.silkscreen.title : BoardSearchType.label.title)
      : BoardObject(item: item)?.title
    var detail = [layer?.name, kind,
                  item.kind == "footprint" ? item.text : item.net.map(index.model.netName)]
      .compactMap { $0 }.joined(separator: " · ")
    if let origin = page.boardOrigin, origin.count == 2 {
      let box = item.bounds
      let x = (origin[0] + box.midX).formatted(.number.precision(.fractionLength(1)))
      let y = (origin[1] - box.midY).formatted(.number.precision(.fractionLength(1)))
      detail += "\nX \(x) · Y \(y) mil"
    }
    return detail
  }

  func inspector(_ index: Index) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      sectionTitle(L10n.text("Selection"))
      if work.candidates.count > 1, let page = work.page {
        Text(L10n.text("Choose a pin or wire at this point.")).font(.callout).padding(
          .horizontal, 12)
        ScrollView {
          VStack(alignment: .leading, spacing: 5) {
            ForEach(work.candidates, id: \.self) { i in
              let it = page.items[i]
              Button {
                work.choose(i)
              } label: {
                HStack {
                  Text(it.title)
                  Spacer()
                  Text(it.net.map(index.model.netName) ?? "").foregroundStyle(.secondary)
                }
              }.onHover { over in work.preview = over ? i : nil }
            }
          }.padding(10)
        }.frame(maxHeight: 220)
      } else if let it = work.selection {
        VStack(alignment: .leading, spacing: 7) {
          Text(it.title).font(.headline).textSelection(.enabled)
          if let status = it.statusDescription { Text(status).foregroundStyle(.secondary) }
          if let n = it.net {
            Text(index.model.netName(n)).font(.system(.body, design: .monospaced)).foregroundStyle(
              accent)
            Button(L10n.text("Find Connections")) { work.connections() }
          } else if let members = it.members, !members.isEmpty {
            Text(L10n.text("Select a bus member")).foregroundStyle(.secondary)
            Menu(L10n.text("Choose Member…")) {
              ForEach(Array(Set(members)).sorted(), id: \.self) { n in
                Button(index.model.netName(n)) { work.connections(n) }
              }
            }
          } else if it.kind == "pin" && it.status == nil {
            Text(L10n.text("No connection found")).foregroundStyle(.secondary)
          }
        }.padding(.horizontal, 12).padding(.bottom, 12)
      } else {
        Text(L10n.text("Select a pin or wire on the schematic.")).font(.callout).foregroundStyle(
          .secondary
        ).padding(.horizontal, 12)
          .padding(.bottom, 12)
      }
      Divider()
      if let n = work.activeNet {
        let endpoints = index.endpoints[n] ?? []
        sectionTitle(L10n.text("Net Endpoints · %@", String(endpoints.count)))
        Text(index.model.netName(n)).font(.headline).padding(.horizontal, 12).padding(.bottom, 6)
        targetList(endpoints, index)
      }
      Spacer(minLength: 0)
    }
  }
}
