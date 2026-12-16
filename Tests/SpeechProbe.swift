import AVFoundation

typealias Dict = [String: Any]
struct Issue: Error {
  let why: String
  init(_ s: String) { why = s }
}
func requestMicrophone() async throws { fatalError("No microphone in offline tests") }
@main struct Probe {
  @MainActor static func main() async throws {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[1]))
    let s = PromptSpeech()
    let consume = try await s.modern(
      Locale(identifier: "en_US"),
      ["BPM", "F sharp minor", "Auto-Tune", "TEMPU", "808", "hi-hats"], file.processingFormat)
    while file.framePosition < file.length {
      let audio = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096)!
      try file.read(into: audio)
      consume(audio)
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    let result = await s.finish()
    print(result["text"] as? String ?? "")
    precondition(!(result["text"] as? String ?? "").isEmpty)
    s.cancel()
  }
}
