import AppKit
import SwiftUI

enum L10n {
  static let supportedBundles: [Bundle] = ["en", "zh-Hans"].compactMap { language in
    Bundle.main.url(forResource: language, withExtension: "lproj").flatMap(Bundle.init(url:))
  }

  static func text(_ key: String, _ args: String..., in bundle: Bundle = .main) -> String {
    format(key, args: args, in: bundle)
  }

  static func format(_ key: String, args: [String], in bundle: Bundle) -> String {
    let template = bundle.localizedString(forKey: key, value: key, table: nil)
    guard !args.isEmpty else { return template }
    let parts = template.components(separatedBy: "%@")
    guard parts.count == args.count + 1 else { return template }
    return zip(args, parts.dropFirst()).reduce(into: parts[0]) { text, pair in
      text += pair.0 + pair.1
    }
  }
}

/// Both cached warnings and fatal reader errors use the same language-neutral payload.
final class ReaderMessage: Decodable {
  let key: String
  let args: [String]?
  let cause: ReaderMessage?

  func localized(in bundle: Bundle = .main) -> String {
    let context = L10n.format(key, args: args ?? [], in: bundle)
    guard let cause else { return context }
    return context + " · " + cause.localized(in: bundle)
  }
}

enum AppLanguage: String, CaseIterable {
  case system
  case chinese = "zh-Hans"
  case english = "en"

  var title: String {
    switch self {
    case .system: return L10n.text("Use System Language")
    case .chinese: return L10n.text("Simplified Chinese")
    case .english: return L10n.text("English")
    }
  }

  static func saved(in defaults: UserDefaults, domain: String) -> Self {
    // The global AppleLanguages value exists even when this app follows the system.
    let languages = defaults.persistentDomain(forName: domain)?["AppleLanguages"] as? [String]
    switch languages?.first?.split(separator: "-").first {
    case "en": return .english
    case "zh": return .chinese
    default: return .system
    }
  }

  func save(in defaults: UserDefaults) {
    if self == .system {
      defaults.removeObject(forKey: "AppleLanguages")
    } else {
      defaults.set([rawValue], forKey: "AppleLanguages")
    }
  }
}

@MainActor struct LanguageMenu: View {
  let work: Workspace
  private var selected: AppLanguage {
    AppLanguage.saved(in: .standard, domain: Bundle.main.bundleIdentifier ?? "")
  }
  var body: some View {
    Menu {
      Picker(L10n.text("Language"), selection: Binding(get: { selected }, set: { choose($0) })) {
        ForEach(AppLanguage.allCases, id: \.self) { language in
          Text(verbatim: language.title).tag(language)
        }
      }.pickerStyle(.inline)
    } label: {
      Label(L10n.text("Language"), systemImage: "globe")
    }.accessibilityLabel(L10n.text("Language")).help(L10n.text("Language"))
  }

  private func choose(_ language: AppLanguage) {
    guard language != selected else { return }
    let alert = NSAlert()
    alert.messageText = L10n.text("Reopen SchView to change the language?")
    alert.informativeText = L10n.text("The new language applies the next time SchView opens.")
    alert.addButton(withTitle: L10n.text("Reopen Now"))
    alert.addButton(withTitle: L10n.text("Cancel")).keyEquivalent = "\u{1b}"
    guard alert.runModal() == .alertFirstButtonReturn else { return }

    // AppKit's menus and system file panels resolve the app language at process launch.
    language.save(in: .standard)
    UserDefaults.standard.synchronize()
    let config = NSWorkspace.OpenConfiguration()
    config.createsNewApplicationInstance = true
    if let file = work.source {
      config.arguments =
        ["--reopen-schematic", file.path]
        + (work.sourceRoot.map { ["--reopen-root", $0.path] } ?? [])
    }
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { app, _ in
      Task { @MainActor in
        if app != nil {
          NSApp.terminate(nil)
        } else {
          let error = NSAlert()
          error.messageText = L10n.text(
            "Unable to reopen SchView. Quit and open it again to apply the language.")
          error.runModal()
        }
      }
    }
  }
}
