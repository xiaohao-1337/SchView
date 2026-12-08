import AppKit

struct SheetPalette {
  let surround, paper, ink, wire, selection: NSColor
  private let dimsSourceFills: Bool

  private static let light = SheetPalette(
    surround: rgb(0xE5E7E9), paper: rgb(0xFFFFFF), ink: rgb(0x1F3652),
    wire: rgb(0x19665C), selection: rgb(0xBB4A0A), dimsSourceFills: false)
  private static let dark = SheetPalette(
    surround: rgb(0x101519), paper: rgb(0x20282F), ink: rgb(0xE1EAF0),
    wire: rgb(0x79D7BE), selection: rgb(0xFFAD68), dimsSourceFills: true)

  static func matching(_ appearance: NSAppearance) -> Self {
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
  }

  // Altium stores the red byte first. Tone down solid symbol bodies on dark paper
  // so that pins, text and selection strokes remain legible over them.
  func symbolFill(_ bgr: Int) -> NSColor {
    let source = NSColor(
      srgbRed: CGFloat(bgr & 255) / 255, green: CGFloat((bgr >> 8) & 255) / 255,
      blue: CGFloat((bgr >> 16) & 255) / 255, alpha: 1)
    guard dimsSourceFills else { return source }
    return paper.blended(withFraction: 0.24, of: source) ?? paper
  }

  private static func rgb(_ value: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
            blue: CGFloat(value & 255) / 255, alpha: 1)
  }
}
