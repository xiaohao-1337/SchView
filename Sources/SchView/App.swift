import AppKit
import SwiftUI

@MainActor final class FileOpenDelegate: NSObject, NSApplicationDelegate {
  let windows = DesignWindows()
  func applicationDidFinishLaunching(_ notification: Notification) {
    windows.reopen(arguments: Array(CommandLine.arguments.dropFirst()))
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    for file in urls { windows.open(file) }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

private struct WindowAttachment: NSViewRepresentable {
  let attach: (NSWindow) -> Void

  final class Anchor: NSView {
    var attach: ((NSWindow) -> Void)?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      DispatchQueue.main.async { [weak self] in
        guard let self, let window = self.window else { return }
        self.attach?(window)
      }
    }
  }

  func makeNSView(context: Context) -> Anchor {
    let anchor = Anchor()
    anchor.attach = attach
    return anchor
  }
  func updateNSView(_ anchor: Anchor, context: Context) { anchor.attach = attach }
}

private struct DesignWindow: View {
  let id: UUID
  let windows: DesignWindows
  @StateObject private var work = Workspace()
  @Environment(\.openWindow) private var openWindow
  var body: some View {
    Workbench(work: work)
      .environmentObject(windows)
      .focusedSceneObject(work)
      .navigationTitle(work.source?.lastPathComponent ?? L10n.text("SchView · Schematic and PCB Viewer"))
      .background(WindowAttachment { window in
        windows.attach(window, id: id, work: work) { [openWindow] in openWindow(id: "design", value: $0) }
      })
  }
}

private struct DesignCommands: Commands {
  let windows: DesignWindows
  @FocusedObject private var work: Workspace?
  var body: some Commands {
    CommandGroup(replacing: .newItem) {
      Button(L10n.text("Open Design…")) { windows.openPanel(from: work) }.keyboardShortcut("o")
      Button(L10n.text("Open Sample Project")) { windows.sample(from: work) }
      Button(L10n.text("Close File")) { work?.closeFile() }.disabled(work?.canCloseFile != true)
    }
    CommandMenu(L10n.text("Navigate")) {
      Button(L10n.text("Search Project")) {
        if let work { NotificationCenter.default.post(name: .focusSchSearch, object: work) }
      }.keyboardShortcut("f").disabled(work?.index == nil)
      Button(L10n.text("Back")) { work?.back() }.keyboardShortcut("[").disabled(work?.backStack.isEmpty != false)
      Button(L10n.text("Forward")) { work?.forward() }.keyboardShortcut("]").disabled(work?.forwardStack.isEmpty != false)
      Button(L10n.text("Fit Sheet")) { work?.fit() }.keyboardShortcut("0").disabled(work?.index == nil)
    }
  }
}

@main struct SchViewApp: App {
  @NSApplicationDelegateAdaptor(FileOpenDelegate.self) private var fileDelegate
  var body: some Scene {
    WindowGroup(id: "design", for: UUID.self) { id in
      DesignWindow(id: id.wrappedValue, windows: fileDelegate.windows)
    } defaultValue: { UUID() }
    .defaultSize(width: 1340, height: 820)
    .commands { DesignCommands(windows: fileDelegate.windows) }
  }
}
