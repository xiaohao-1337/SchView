import AppKit
import SwiftUI

@MainActor final class FileOpenDelegate: NSObject, NSApplicationDelegate {
  static let workspace = Workspace()
  func applicationDidFinishLaunching(_ notification: Notification) {
    let args = Array(CommandLine.arguments.dropFirst())
    if let i = args.firstIndex(of: "--reopen-schematic"), i + 1 < args.count {
      let root = args.firstIndex(of: "--reopen-root").flatMap {
        $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil
      }
      Self.workspace.open(URL(fileURLWithPath: args[i + 1]), root: root)
    }
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    if let file = urls.first { Self.workspace.open(file) }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main struct SchViewApp: App {
  @NSApplicationDelegateAdaptor(FileOpenDelegate.self) private var fileDelegate
  @StateObject private var work = FileOpenDelegate.workspace
  var body: some Scene {
    Window(L10n.text("SchView · Schematic and PCB Viewer"), id: "schematic") {
      Workbench(work: work)
        .onAppear {
          NSApp.setActivationPolicy(.regular)
          NSApp.activate(ignoringOtherApps: true)
        }
    }
    .defaultSize(width: 1340, height: 820)
    .commands {
      CommandGroup(replacing: .newItem) {
        Button(L10n.text("Open Design…")) { work.openPanel() }.keyboardShortcut("o")
        Button(L10n.text("Open Sample Project")) { work.sample() }
        Button(L10n.text("Close File")) { work.closeFile() }.disabled(!work.canCloseFile)
      }
      CommandMenu(L10n.text("Navigate")) {
        Button(L10n.text("Search Project")) {
          NotificationCenter.default.post(name: .focusSchSearch, object: nil)
        }
        .keyboardShortcut("f")
        Button(L10n.text("Back")) { work.back() }.keyboardShortcut("[").disabled(
          work.backStack.isEmpty)
        Button(L10n.text("Forward")) { work.forward() }.keyboardShortcut("]").disabled(
          work.forwardStack.isEmpty)
        Button(L10n.text("Fit Sheet")) { work.fit() }.keyboardShortcut("0")
      }
    }
  }
}
