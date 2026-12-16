import Cocoa
import WebKit

// Use the audio transport's frame numbers. A delayed snapshot holds the
// previous image instead of pushing all subsequent pictures out of sync.
final class FilmFrames {
  private var previous: Data?
  private var last = -1
  static let size = NSSize(width: 1440, height: 960)

  func capture(_ web: WKWebView, frame: Int, reply: @escaping (Any?, String?) -> Void) {
    guard frame > last, frame <= 900 * 30, frame - last <= 150, isatty(STDOUT_FILENO) == 0
    else { return reply(nil, "Invalid film frame or stalled capture") }
    let config = WKSnapshotConfiguration()
    config.afterScreenUpdates = true
    web.takeSnapshot(with: config) { [self] image, _ in
      let w = Int(Self.size.width), h = Int(Self.size.height)
      guard let source = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
        let bitmap = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
          bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let bytes = bitmap.data
      else { return reply(nil, "Could not capture the session window") }
      bitmap.draw(source, in: CGRect(origin: .zero, size: Self.size))
      let pixels = Data(bytes: bytes, count: w * h * 4)
      do {
        for _ in (last + 1)..<frame {
          try FileHandle.standardOutput.write(contentsOf: previous ?? pixels)
        }
        try FileHandle.standardOutput.write(contentsOf: pixels)
        last = frame
        previous = pixels
        reply(true, nil)
      } catch { reply(nil, error.localizedDescription) }
    }
  }
}
