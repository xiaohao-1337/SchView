import CoreGraphics

/// One screen frame, retained only during a pan on the same board.
@MainActor struct BoardPanFrame {
  private let image: CGImage
  private let transform: CGAffineTransform
  private let visibility: BoardVisibility
  private let net, selected: Int?
  private let zoom: CGFloat
  let reusedPixels: Bool

  init(image: CGImage, transform: CGAffineTransform, workspace: Workspace, reusedPixels: Bool) {
    self.image = image
    self.transform = transform
    visibility = workspace.boardVisibility
    net = workspace.activeNet
    selected = workspace.view.selected
    zoom = workspace.view.zoom
    self.reusedPixels = reusedPixels
  }

  func reuse(in bitmap: CGContext, transform next: CGAffineTransform, workspace: Workspace) -> [CGRect]? {
    guard transform.a == next.a, transform.d == next.d, zoom == workspace.view.zoom,
      image.width == bitmap.width, image.height == bitmap.height, image.colorSpace == bitmap.colorSpace,
      visibility == workspace.boardVisibility, net == workspace.activeNet, selected == workspace.view.selected
    else { return nil }

    let x = next.tx - transform.tx, y = next.ty - transform.ty
    let dx = x.rounded(), dy = y.rounded()
    let pixels = CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
    // Fractional shifts require resampling. Repaint those frames at the new transform.
    guard abs(x - dx) < 0.000001, abs(y - dy) < 0.000001,
      abs(dx) < pixels.width / 2, abs(dy) < pixels.height / 2 else { return nil }

    bitmap.saveGState()
    bitmap.interpolationQuality = .none
    bitmap.setBlendMode(.copy)
    bitmap.draw(image, in: pixels.offsetBy(dx: dx, dy: dy))
    bitmap.restoreGState()
    let (column, remaining) = pixels.divided(atDistance: abs(dx), from: dx > 0 ? .minXEdge : .maxXEdge)
    let (row, _) = remaining.divided(atDistance: abs(dy), from: dy > 0 ? .minYEdge : .maxYEdge)
    return [column, row].filter { !$0.isEmpty }
  }
}
