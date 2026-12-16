import AppKit
import WebKit

// Catch magnification before WebKit's content view can turn it into page zoom.
final class TimelineWindow: NSWindow {
  override func sendEvent(_ event: NSEvent) {
    guard event.type == .magnify, let web = contentView as? WKWebView else {
      super.sendEvent(event)
      return
    }
    let point = web.convert(event.locationInWindow, from: nil)
    let y = web.isFlipped ? point.y : web.bounds.height - point.y
    let delta = event.magnification
    guard delta.isFinite, delta != 0, point.x.isFinite, y.isFinite else { return }
    web.evaluateJavaScript("window.pinchTimeline?.(\(point.x),\(y),\(delta))")
  }
}
