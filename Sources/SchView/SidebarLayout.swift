import SwiftUI

enum Sidebar: CaseIterable {
  case project, inspector

  func toggleTitle(isVisible: Bool) -> String {
    switch self {
    case .project:
      return isVisible ? L10n.text("Hide Project Sidebar") : L10n.text("Show Project Sidebar")
    case .inspector: return isVisible ? L10n.text("Hide Inspector") : L10n.text("Show Inspector")
    }
  }
  var other: Self { self == .project ? .inspector : .project }
}

final class SidebarLayout: ObservableObject {
  static let dividerWidth: CGFloat = 8
  private static let minimumWidth: CGFloat = 170
  private static let minimumCanvasWidth: CGFloat = 360

  @Published var referenceFilter = ""
  @Published var showObjectFilters = false
  @Published var showBoardSearchTypes = false
  @Published private(set) var visible = Set(Sidebar.allCases)
  private var beforeCanvasOnly = Set(Sidebar.allCases)
  @Published private var preferred: [Sidebar: CGFloat] = [.project: 226, .inspector: 262]

  func toggle(_ side: Sidebar) {
    if visible.contains(side) { visible.remove(side) } else { visible.insert(side) }
    beforeCanvasOnly = Set(Sidebar.allCases)
  }

  func toggleCanvasOnly() {
    if visible.isEmpty {
      visible = beforeCanvasOnly
    } else {
      beforeCanvasOnly = visible
      visible.removeAll()
    }
  }

  private func available(in window: CGFloat) -> CGFloat {
    max(0, window - Self.minimumCanvasWidth - CGFloat(visible.count) * Self.dividerWidth)
  }

  func width(_ side: Sidebar, in window: CGFloat) -> CGFloat {
    guard visible.contains(side) else { return 0 }
    // Compress the space above each minimum proportionally when the window narrows.
    let available = available(in: window)
    let minimum = min(Self.minimumWidth, available / CGFloat(visible.count))
    let surplus = visible.reduce(CGFloat.zero) { $0 + (preferred[$1] ?? minimum) - minimum }
    let ratio = min(1, (available - minimum * CGFloat(visible.count)) / max(1, surplus))
    return minimum + ((preferred[side] ?? minimum) - minimum) * ratio
  }

  func resize(_ side: Sidebar, to proposed: CGFloat, in window: CGFloat) {
    guard visible.contains(side) else { return }
    let otherWidth = width(side.other, in: window)
    let limit = max(0, available(in: window) - otherWidth)
    var updated = preferred
    if visible.contains(side.other) { updated[side.other] = otherWidth }
    updated[side] = min(limit, max(Self.minimumWidth, proposed))
    if updated != preferred { preferred = updated }
  }
}

/// The visible line is thin, but its full eight-point strip accepts a drag.
struct SidebarDivider: NSViewRepresentable {
  let side: Sidebar
  let width: CGFloat
  let onResize: (CGFloat) -> Void

  func makeNSView(context: Context) -> Handle {
    let view = Handle()
    view.setAccessibilityElement(true)
    view.setAccessibilityRole(.splitter)
    view.setAccessibilityOrientation(.vertical)
    return view
  }
  func updateNSView(_ view: Handle, context: Context) {
    view.side = side
    view.paneWidth = width
    view.onResize = onResize
    view.toolTip =
      side == .project
      ? L10n.text("Drag to resize the project sidebar") : L10n.text("Drag to resize the inspector")
    view.setAccessibilityLabel(
      side == .project ? L10n.text("Project sidebar divider") : L10n.text("Inspector divider"))
    view.setAccessibilityValue(NSNumber(value: Double(width)))
  }

  final class Handle: NSView {
    var side = Sidebar.project
    var paneWidth: CGFloat = 0
    var onResize: ((CGFloat) -> Void)?
    private var startX: CGFloat = 0
    private var startWidth: CGFloat = 0

    override func resetCursorRects() {
      super.resetCursorRects()
      addCursorRect(bounds, cursor: .resizeLeftRight)
    }
    override func draw(_ dirtyRect: NSRect) {
      NSColor.separatorColor.setFill()
      NSRect(x: floor(bounds.midX), y: 0, width: 1, height: bounds.height).fill()
    }
    override func mouseDown(with event: NSEvent) {
      startX = event.locationInWindow.x
      startWidth = paneWidth
    }
    override func mouseDragged(with event: NSEvent) {
      let delta = event.locationInWindow.x - startX
      onResize?(startWidth + (side == .project ? delta : -delta))
    }
    override func accessibilityPerformIncrement() -> Bool {
      onResize?(paneWidth + 16)
      return true
    }
    override func accessibilityPerformDecrement() -> Bool {
      onResize?(paneWidth - 16)
      return true
    }
  }
}
