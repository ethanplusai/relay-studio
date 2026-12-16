@preconcurrency import AVFoundation
import Speech

// Reusable, local-only streaming session. The caller owns insertion, undo and submission.
@MainActor final class PromptSpeech {
  private var engine = AVAudioEngine()
  private var legacy: SFSpeechRecognitionTask?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var current = "", stable = "", problem = ""
  private var done = false, tapped = false
  private var peak: Float = 0
  private var finalize: (() async -> Void)?
  private var abort: (() -> Void)?
  var stamp = Date()
  func state() -> Dict {
    [
      "text": (stable + current).trimmingCharacters(in: .whitespacesAndNewlines), "error": problem,
      "done": done || !engine.isRunning, "peak": peak,
    ]
  }
  private func stopAudio() {
    if tapped {
      engine.inputNode.removeTap(onBus: 0)
      tapped = false
    }
    engine.stop()
  }
  func cancel() {
    stopAudio()
    legacy?.cancel()
    legacy = nil
    request = nil
    abort?()
    abort = nil
    finalize = nil
    done = true
  }
  func finish() async -> Dict {
    stopAudio()
    request?.endAudio()
    if let finalize {
      Task { await finalize() }
    } else {
      legacy?.finish()
    }
    for _ in 0..<300 {
      if done { break }
      try? await Task.sleep(nanoseconds: 50_000_000)
    }
    if !done { problem = "Transcription timed out. Check the partial draft." }
    return state()
  }
  func start(_ d: Dict) async throws -> Dict {
    try await requestMicrophone()
    try Task.checkCancellation()
    let locale = Locale(
      identifier: (d["locale"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Locale
        .preferredLanguages.first ?? "en-US")
    let terms = (d["terms"] as? [String] ?? []).prefix(80).map { String($0.prefix(64)) }
    let format = engine.inputNode.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw Issue("Select an input under System Settings → Sound.")
    }
    var label = "On-device dictation"
    let consume: (AVAudioPCMBuffer) -> Void
    if #available(macOS 26, *), SpeechTranscriber.isAvailable,
      let matched = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
      await SpeechTranscriber.installedLocales.contains(where: {
        $0.identifier == matched.identifier
      })
    {
      consume = try await modern(matched, terms, format)
      label = "SpeechAnalyzer · " + matched.identifier
    } else {
      let status = await withCheckedContinuation { c in
        SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
      }
      try Task.checkCancellation()
      guard status == .authorized else {
        throw Issue("Allow TEMPU in Privacy & Security → Speech Recognition.")
      }
      guard let recognizer = SFSpeechRecognizer(locale: locale),
        recognizer.supportsOnDeviceRecognition
      else {
        throw Issue(
          "On-device speech is unavailable. Install this language in System Settings → Keyboard → Dictation or choose another language."
        )
      }
      let r = SFSpeechAudioBufferRecognitionRequest()
      r.requiresOnDeviceRecognition = true
      r.shouldReportPartialResults = true
      r.addsPunctuation = true
      r.contextualStrings = terms
      r.taskHint = .dictation
      request = r
      legacy = recognizer.recognitionTask(with: r) { [weak self] result, error in
        DispatchQueue.main.async {
          if let result { self?.current = result.bestTranscription.formattedString }
          if let error { self?.problem = error.localizedDescription }
          if error != nil || result?.isFinal == true { self?.done = true }
        }
      }
      consume = { r.append($0) }
    }
    try Task.checkCancellation()
    engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) {
      [weak self] audio, _ in
      consume(audio)
      guard let p = audio.floatChannelData?[0] else { return }
      var level: Float = 0
      for i in 0..<Int(audio.frameLength) { level = max(level, abs(p[i])) }
      let value = level
      DispatchQueue.main.async { self?.peak = value }
    }
    tapped = true
    try engine.start()
    stamp = Date()
    return ["engine": label]
  }

  @available(macOS 26, *)
  func modern(_ locale: Locale, _ terms: [String], _ source: AVAudioFormat) async throws -> (
    AVAudioPCMBuffer
  ) -> Void {
    let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    let context = AnalysisContext()
    context.contextualStrings[.general] = terms
    try await analyzer.setContext(context)
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
      let converter = AVAudioConverter(from: source, to: format)
    else { throw Issue("Cannot convert this microphone format.") }
    converter.primeMethod = .none
    let (stream, writer) = AsyncStream<AnalyzerInput>.makeStream(
      bufferingPolicy: .bufferingOldest(128))
    try await analyzer.prepareToAnalyze(in: format)
    try Task.checkCancellation()
    try await analyzer.start(inputSequence: stream)
    let reader = Task { [weak self] in
      do {
        for try await segment in transcriber.results {
          let phrase = String(segment.text.characters)
          if segment.isFinal {
            self?.stable += phrase
            self?.current = ""
          } else {
            self?.current = phrase
          }
        }
      } catch { self?.problem = error.localizedDescription }
      self?.done = true
    }
    finalize = { [weak self] in
      writer.finish()
      do { try await analyzer.finalizeAndFinishThroughEndOfInput() } catch {
        self?.problem = error.localizedDescription
        self?.done = true
      }
    }
    abort = {
      writer.finish()
      reader.cancel()
      Task { await analyzer.cancelAndFinishNow() }
    }
    return { [weak self] audio in
      let capacity =
        AVAudioFrameCount(ceil(Double(audio.frameLength) * format.sampleRate / source.sampleRate))
        + 16
      guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
        return
      }
      // The converter pulls synchronously before this tap returns.
      nonisolated(unsafe) let inputBuffer = audio
      var supplied = false
      var error: NSError?
      let result = converter.convert(to: converted, error: &error) { _, status in
        if supplied {
          status.pointee = .noDataNow
          return nil
        }
        supplied = true
        status.pointee = .haveData
        return inputBuffer
      }
      if result == .error {
        DispatchQueue.main.async {
          self?.problem = "The microphone format changed."
          self?.done = true
        }
      } else if converted.frameLength > 0 {
        if case .dropped = writer.yield(AnalyzerInput(buffer: converted)) {
          DispatchQueue.main.async {
            self?.problem = "Speech processing fell behind. Check your draft."
            self?.done = true
          }
        }
      }
    }
  }
}
