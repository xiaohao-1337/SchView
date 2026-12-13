import CoreGraphics
import Foundation

/// Keep the full device transform and clip so antialiasing is identical across band edges.
final class BoardBands {
  private var contexts: [CGContext] = []

  func clear() {
    contexts.removeAll()
  }

  func draw(
    in target: CGContext, background: CGColor, wholeBitmap: Bool,
    paint: @escaping @Sendable (CGContext, CGRect) -> Void
  ) -> Bool {
    let transform = target.ctm
    let width = target.width, height = target.height
    guard transform.b == 0, transform.c == 0, transform.a > 0, transform.d < 0,
      width > 0, height > 0, target.bitsPerComponent == 8,
      let space = target.colorSpace, space.model == .rgb else { return false }
    let clip = target.boundingBoxOfClipPath.applying(transform)
    let pixels = CGRect(x: clip.minX.rounded(), y: clip.minY.rounded(),
                        width: clip.width.rounded(), height: clip.height.rounded())
    guard pixels.width >= 128, pixels.height >= 256,
      abs(clip.minX - pixels.minX) < 0.001, abs(clip.maxX - pixels.maxX) < 0.001,
      abs(clip.minY - pixels.minY) < 0.001, abs(clip.maxY - pixels.maxY) < 0.001 else { return false }

    // One tile draws directly into the target. Limit the other bitmaps to 36 MiB.
    let stride = (width * 4 + 63) / 64 * 64
    let count = min(4, 1 + 36 * 1024 * 1024 / stride / height)
    guard count >= 2 else { return false }
    if contexts.count != count - 1 || contexts.first?.width != width || contexts.first?.height != height
      || contexts.first?.colorSpace != space {
      contexts.removeAll()
      for _ in 1..<count {
        guard let bitmap = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: stride,
          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
          contexts.removeAll()
          return false
        }
        contexts.append(bitmap)
      }
    }

    // Shorter shared edges mean fewer traces and vias painted by two workers.
    let columns = count == 4 ? 2 : (pixels.width > pixels.height ? count : 1)
    let tileWidth = ceil(pixels.width / CGFloat(columns))
    let tileHeight = ceil(pixels.height / CGFloat(count / columns))
    let bands = (0..<count).map { i in
      CGRect(x: pixels.minX + CGFloat(i % columns) * tileWidth,
             y: pixels.minY + CGFloat(i / columns) * tileHeight,
             width: tileWidth, height: tileHeight).intersection(pixels)
    }
    let group = DispatchGroup()
    let queue = DispatchQueue.global(qos: .userInteractive)
    let inverse = transform.inverted()
    for (i, ctx) in contexts.enumerated() {
      let band = bands[i]
      queue.async(group: group) {
        ctx.saveGState()
        ctx.clip(to: pixels)
        ctx.setFillColor(background)
        ctx.fill(band)
        ctx.concatenate(transform)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        paint(ctx, band.applying(inverse))
        ctx.restoreGState()
      }
    }
    // Overdraw from the main tile is covered by the other tiles' opaque backgrounds.
    paint(target, bands[count - 1].applying(inverse))
    group.wait()
    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    if wholeBitmap, pixels == bounds, copyTiles(bands, to: target) { return true }
    let images = contexts.compactMap { $0.makeImage() }
    guard images.count == contexts.count else {
      target.setFillColor(background)
      target.fill(target.boundingBoxOfClipPath)
      return false
    }
    target.saveGState()
    target.concatenate(inverse)
    target.interpolationQuality = .none
    for (i, image) in images.enumerated() {
      target.saveGState()
      target.clip(to: bands[i])
      target.draw(image, in: bounds)
      target.restoreGState()
    }
    target.restoreGState()
    return true
  }

  // Only owned, unclipped bitmaps can bypass Core Graphics compositing.
  private func copyTiles(_ bands: [CGRect], to target: CGContext) -> Bool {
    let outputStride = target.bytesPerRow
    guard target.bitsPerPixel == 32, target.bitmapInfo == contexts.first?.bitmapInfo,
      outputStride >= target.width * 4 else { return false }
    target.flush()
    guard let output = target.data else { return false }
    for (i, context) in contexts.enumerated() {
      context.flush()
      guard let input = context.data else { return false }
      let inputStride = context.bytesPerRow
      let band = bands[i]
      let x = Int(band.minX) * 4
      let length = Int(band.width) * 4
      // Device coordinates start at the bottom, bitmap rows at the top.
      for row in (target.height - Int(band.maxY))..<(target.height - Int(band.minY)) {
        memcpy(output + row * outputStride + x, input + row * inputStride + x, length)
      }
    }
    return true
  }
}
