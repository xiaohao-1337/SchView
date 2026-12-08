import SwiftUI

extension Notification.Name { static let focusSchSearch = Notification.Name("SchView.focusSearch") }

struct Workbench: View {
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
              sidebar(index).frame(width: panels.width(.project, in: geometry.size.width)).clipped()
              divider(.project, in: geometry.size.width)
            }
            sheetArea.frame(maxWidth: .infinity, maxHeight: .infinity)
            if panels.visible.contains(.inspector) {
              divider(.inspector, in: geometry.size.width)
              inspector(index).frame(width: panels.width(.inspector, in: geometry.size.width))
                .clipped()
                .onDisappear { work.preview = nil }
            }
          }
        }
        Divider()
        HStack(spacing: 14) {
          Label(L10n.text("Read-only"), systemImage: "lock").foregroundStyle(accent)
          Text(L10n.text("Format %@", index.model.format))
          Text(L10n.text("Sheets · %@", String(index.model.pages.count)))
          Text(index.cached ? L10n.text("Index reused") : L10n.text("Index built"))
          Spacer()
          if !work.allWarnings.isEmpty {
            Button(L10n.text("Import warnings · %@", String(work.allWarnings.count))) {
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
              "Open an OrCAD or Altium schematic to find connections by reference, pin, or net.")
          ).foregroundStyle(.secondary)
          HStack {
            Button(L10n.text("Open Schematic…")) { work.openPanel() }.buttonStyle(
              .borderedProminent
            ).tint(accent)
            Button(L10n.text("Try the Clay R6 Sample")) { work.sample() }
          }.controlSize(.large)
        }.padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        Color(nsColor: .windowBackgroundColor)
      }
    }
    .overlay {
      if work.busy {
        ProgressView(L10n.text("Reading schematic…")).padding(24).background(
          .regularMaterial, in: RoundedRectangle(cornerRadius: 12))
      }
    }
    .frame(minWidth: 900, minHeight: 540)
    .toolbar {
      ToolbarItemGroup(placement: .navigation) {
        Button {
          work.openPanel()
        } label: {
          Label(L10n.text("Open Schematic"), systemImage: "folder")
        }.help(L10n.text("Open schematic (⌘O)"))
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
            panels.visible.isEmpty ? L10n.text("Restore Sidebars") : L10n.text("Schematic Only")
          ) { panels.toggleCanvasOnly() }
        }
      }
      ToolbarItem(placement: .primaryAction) { LanguageMenu(work: work) }
      ToolbarItem { if let file = work.source { Text(file.lastPathComponent).font(.headline) } }
    }
    .onReceive(NotificationCenter.default.publisher(for: .focusSchSearch)) { _ in
      guard work.index != nil else { return }
      if panels.visible.contains(.project) {
        searchFocus = true
      } else {
        panels.toggle(.project)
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
          Button(L10n.text("Locate Subsheet Folder…")) {
            work.diagnostics = false
            work.resolveDirectory()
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
        Text(work.page?.breadcrumb ?? "").font(.callout).lineLimit(1)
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
        Text(work.view.zoom.formatted(.percent.precision(.fractionLength(0))))
          .monospacedDigit().font(.caption)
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

  func sidebar(_ index: Index) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(L10n.text("Search references, pins, nets…"), text: $work.query).textFieldStyle(
          .plain
        ).focused($searchFocus)
        if !work.query.isEmpty {
          Button {
            work.query = ""
          } label: {
            Image(systemName: "xmark.circle.fill").accessibilityLabel(L10n.text("Clear Search"))
          }.buttonStyle(.plain)
        }
      }.padding(8).background(.background, in: RoundedRectangle(cornerRadius: 7)).padding(10)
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
              Text(p.breadcrumb).font(.caption).foregroundStyle(.secondary).lineLimit(2)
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
