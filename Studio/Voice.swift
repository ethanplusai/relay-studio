import AVFoundation
import Cocoa
import WebKit

func vocalSettings(_ d: Dict) -> VocalSettings {
  func get(_ k: String, _ initial: Float = 0, _ lo: Float = 0, _ hi: Float = 1) -> Float {
    guard let n = d[k] as? NSNumber, n.floatValue.isFinite else { return initial }
    return min(hi, max(lo, n.floatValue))
  }
  return VocalSettings(
    mask: Int32(get("mask", 4095, 1, 4095)), amount: get("amount"), speed: get("speed", 35, 0, 200),
    shift: get("shift", 0, -12, 12), human: get("human"), gate: get("gate"),
    squeeze: get("squeeze"),
    air: get("air"), deess: get("deess"), space: get("space"), blend: get("blend", 1))
}

func vocalRender(_ key: String, _ d: Dict) throws -> String {
  let file = try AVAudioFile(forReading: asset(key))
  let format = file.processingFormat
  let rate = format.sampleRate
  guard (16000...192000).contains(rate), file.length > 0, file.length <= Int64(rate * 900),
    file.length <= 80_000_000, format.channelCount <= 2,
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
  else {
    throw Issue("Use a mono or stereo take under 15 minutes at a standard sample rate.")
  }
  try file.read(into: buffer)
  guard let data = buffer.floatChannelData else { throw Issue("Cannot decode vocal take.") }
  for i in 0..<Int(format.channelCount) {
    renderVocal(data[i], Int32(buffer.frameLength), Float(rate), vocalSettings(d))
  }
  let url = temp.appendingPathComponent(UUID().uuidString + ".wav")
  defer { try? fm.removeItem(at: url) }
  try writePCM(buffer, to: url)
  return try Data(contentsOf: url).base64EncodedString()
}

private func writePCM(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
  let settings: Dict = [
    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: buffer.format.sampleRate,
    AVNumberOfChannelsKey: buffer.format.channelCount, AVLinearPCMBitDepthKey: 24,
    AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
    AVLinearPCMIsNonInterleaved: false,
  ]
  let file = try AVAudioFile(forWriting: url, settings: settings)
  try file.write(from: buffer)
}

func requestMicrophone() async throws {
  guard !testing, await AVCaptureDevice.requestAccess(for: .audio) else {
    throw Issue(
      "Enable TEMPU in System Settings → Privacy & Security → Microphone, then try again.")
  }
}

final class TakeEngine: @unchecked Sendable {
  let engine = AVAudioEngine()
  private var effect: AVAudioUnit?
  private var rate = 0.0
  private var observer: NSObjectProtocol?
  var interrupted = false
  var armed = false
  var recordingLimit = 0.0
  var stamp = Date()
  func prepare(_ d: Dict) async throws -> Dict {
    try await requestMicrophone()
    try Task.checkCancellation()
    registerVocal()
    let unit = try await AVAudioUnit.instantiate(with: vocalDescription(), options: .loadInProcess)
    try Task.checkCancellation()
    return try await MainActor.run {
      try Task.checkCancellation()
      return try self.attach(unit, d)
    }
  }
  private func attach(_ unit: AVAudioUnit, _ d: Dict) throws -> Dict {
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    rate = format.sampleRate
    guard format.channelCount > 0, (16000...192000).contains(rate),
      engine.outputNode.outputFormat(forBus: 0).channelCount > 0,
      let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)
    else {
      throw Issue(
        "Choose a microphone and output in System Settings → Sound. Use wired headphones for monitoring."
      )
    }
    let mixer = AVAudioMixerNode()
    engine.attach(mixer)
    engine.attach(unit)
    engine.connect(input, to: mixer, format: format)
    engine.connect(mixer, to: unit, format: mono)
    engine.connect(unit, to: engine.mainMixerNode, format: mono)
    effect = unit
    engine.prepare()
    try engine.start()
    update(d)
    stamp = Date()
    observer = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in
      guard let self else { return }
      self.interrupted = true
      self.stop()
    }
    return [
      "rate": rate, "input": AVCaptureDevice.default(for: .audio)?.localizedName ?? "System input",
      "latency": Int(
        (0.016 + input.presentationLatency + engine.outputNode.presentationLatency) * 1000),
    ]
  }
  func update(_ d: Dict) {
    if let unit = effect?.auAudioUnit {
      let volume =
        (d["monitor"] as? Bool == true) ? min(0.85, max(0, d["volume"] as? Double ?? 0.35)) : 0
      setVocal(unit, vocalSettings(d), Float(volume))
    }
  }
  func arm(_ d: Dict) throws -> Dict {
    guard let unit = effect?.auAudioUnit, engine.isRunning, !armed else {
      throw Issue("Reconnect your input first.")
    }
    let bpm = min(240, max(40, d["bpm"] as? Double ?? 120))
    let lead = Double(min(8, max(0, d["count"] as? Int ?? 4))) * 60 / bpm
    recordingLimit = min(300, max(0.25, d["limit"] as? Double ?? 300))
    guard armVocal(unit, lead, bpm, d["click"] as? Bool == true, recordingLimit) else {
      throw Issue("Could not allocate the take.")
    }
    armed = true
    return ["lead": lead]
  }
  func meter() -> Dict {
    guard let unit = effect?.auAudioUnit else { return [:] }
    let m = vocalMeter(unit)
    return [
      "peak": m.peak, "note": m.note, "target": m.target, "time": m.time, "clipped": m.clipped,
      "full": m.limit > 0 && m.frames == m.limit, "interrupted": interrupted || !engine.isRunning,
    ]
  }
  func stop() {
    if let observer {
      NotificationCenter.default.removeObserver(observer)
      self.observer = nil
    }
    if let u = effect?.auAudioUnit { setVocal(u, vocalSettings([:]), 0) }
    engine.stop()
  }
  func save() throws -> Dict {
    guard armed, let unit = effect?.auAudioUnit, let samples = vocalSamples(unit) else {
      throw Issue("No recording.")
    }
    let m = vocalMeter(unit)
    guard Double(m.frames) > rate * 0.10,
      let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(m.frames))
    else {
      throw Issue("Stopped before a take was captured.")
    }
    buffer.frameLength = buffer.frameCapacity
    buffer.floatChannelData![0].update(from: samples, count: Int(m.frames))
    let id = UUID().uuidString
    try writePCM(buffer, to: asset(id))
    try? id.write(to: lastRecording, atomically: true, encoding: .utf8)
    return ["asset": id, "name": "Vocal", "clipped": m.clipped]
  }
  deinit { stop() }
}

@MainActor final class MicController {
  var saving = false
  var take: TakeEngine?
  var speech: PromptSpeech?
  var starting: Task<Void, Never>?
  var safety: Timer?
  func reset() {
    starting?.cancel()
    starting = nil
    take?.stop()
    take = nil
    speech?.cancel()
    speech = nil
    safety?.invalidate()
    safety = nil
  }
  func handle(_ op: String, _ d: Dict, _ reply: @escaping (Any?, String?) -> Void) {
    if op == "micCancel" {
      reset()
      reply(true, nil)
      return
    }
    if op == "micBegin" || op == "micDictate" {
      guard starting == nil, take == nil, speech == nil else {
        reply(nil, "Finish the current microphone session first.")
        return
      }
      starting = Task {
        do {
          let result: Dict
          if op == "micDictate" {
            let s = PromptSpeech()
            self.speech = s
            result = try await s.start(d)
          } else {
            let t = TakeEngine()
            self.take = t
            result = try await t.prepare(d)
          }
          try Task.checkCancellation()
          starting = nil
          safety = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
              guard let self else { return }
              if let t = self.take, -t.stamp.timeIntervalSinceNow > 6 {
                t.stop()
                t.interrupted = true
              }
              if let s = self.speech, -s.stamp.timeIntervalSinceNow > 6 { s.cancel() }
            }
          }
          reply(result, nil)
        } catch {
          if !Task.isCancelled { reset() }
          reply(nil, error.localizedDescription)
        }
      }
      return
    }
    if let s = speech {
      s.stamp = Date()
      if op == "micMeter" {
        reply(s.state(), nil)
        return
      }
      if op == "micEnd" {
        safety?.invalidate()
        Task {
          let result = await s.finish()
          if self.speech === s { self.reset() }
          reply(result, nil)
        }
        return
      }
    }
    guard let t = take else {
      reply(nil, "Microphone disconnected. Please try again.")
      return
    }
    t.stamp = Date()
    do {
      switch op {
      case "micSettings":
        t.update(d)
        reply(true, nil)
      case "micArm": reply(try t.arm(d), nil)
      case "micMeter": reply(t.meter(), nil)
      case "micEnd":
        saving = true
        t.stop()
        take = nil
        safety?.invalidate()
        queue.async {
          do {
            let data = try t.save()
            DispatchQueue.main.async {
              self.saving = false
              reply(data, nil)
            }
          } catch {
            DispatchQueue.main.async {
              self.saving = false
              reply(nil, error.localizedDescription)
            }
          }
        }
      default: throw Issue("Invalid microphone command")
      }
    } catch { reply(nil, error.localizedDescription) }
  }
}

private let lastRecording = support.appendingPathComponent("LastTake.txt")
func lastTake() throws -> Dict {
  guard let id = try? String(contentsOf: lastRecording, encoding: .utf8),
    let path = try? asset(id), fm.fileExists(atPath: path.path)
  else { throw Issue("There’s no recent take on this Mac.") }
  return ["name": "Recovered vocal", "asset": id]
}
func syntheticTake() throws -> Dict {
  let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
  let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
  audio.frameLength = 48000
  for i in 0..<48000 {
    audio.floatChannelData![0][i] = Float(0.25 * sin(Double(i) * 230 * 2 * Double.pi / 48000))
  }
  let key = UUID().uuidString
  try writePCM(audio, to: asset(key))
  try key.write(to: lastRecording, atomically: true, encoding: .utf8)
  return ["asset": key, "name": "Test vocal", "clipped": 0]
}
