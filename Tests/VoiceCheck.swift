import AVFoundation
import Foundation

@main struct VoiceCheck {
  static func schedule(_ player: AVAudioPlayerNode, _ src: AVAudioPCMBuffer) {
    player.scheduleBuffer(src, completionHandler: nil)
  }
  static func main() async throws {
    registerVocal()
    let unit = try await AVAudioUnit.instantiate(with: vocalDescription(), options: .loadInProcess)
    let rate = 48000.0
    let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    engine.attach(player)
    engine.attach(unit)
    engine.connect(player, to: unit, format: f)
    engine.connect(unit, to: engine.mainMixerNode, format: f)
    try engine.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 256)
    let n = 48000
    let src = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!
    src.frameLength = src.frameCapacity
    var dry = [Float](repeating: 0, count: n)
    for i in 0..<n { dry[i] = Float(sin(2 * Double.pi * 230 * Double(i) / rate) * 0.3) }
    src.floatChannelData![0].update(from: dry, count: n)
    try engine.start()
    var settings = VocalSettings()
    settings.mask = 1 << 9
    settings.amount = 1
    settings.blend = 1
    setVocal(unit.auAudioUnit, settings, 0.5)
    precondition(armVocal(unit.auAudioUnit, 0.1, 120, false, 0.75))
    schedule(player, src)
    player.play()
    let out = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 256)!
    var rendered = [Float]()
    while rendered.count < n {
      let status = try engine.renderOffline(256, to: out)
      precondition(status == .success)
      rendered.append(
        contentsOf: UnsafeBufferPointer(
          start: out.floatChannelData![0], count: Int(out.frameLength)))
    }
    engine.stop()
    let meter = vocalMeter(unit.auAudioUnit)
    print("frames", meter.frames, "level", rendered.max()!)
    precondition(meter.frames == 36000)
    let raw = vocalSamples(unit.auAudioUnit)!
    precondition((0..<36000).allSatisfy { abs(raw[$0] - dry[$0 + 4800]) < 0.00001 })
    let crossings = (12000..<48000).filter { rendered[$0 - 1] < 0 && rendered[$0] >= 0 }
    let hz = Double(crossings.count - 1) * rate / Double(crossings.last! - crossings.first!)
    print("live pitch", hz)
    precondition(abs(hz - 220) < 1)
    renderVocal(&dry, Int32(n), Float(rate), settings)
    let error = (12000..<46000).map { abs(dry[$0] * 0.5 - rendered[$0 + 768]) }.max()!
    print("offline mismatch", error)
    precondition(error < 0.0001)
    print("PASS • dry capture, timing, real Audio Unit, offline parity")
  }
}
