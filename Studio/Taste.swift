import Foundation

let tastePython = home.appendingPathComponent(
  "Library/Application Support/TEMPU Models/runtime/bin/python")
let tasteQueue = DispatchQueue(label: "Studio.MusicAnalysis")
var modelsReady: Bool {
  fm.isExecutableFile(atPath: tastePython.path)
    && fm.isReadableFile(
      atPath: home.appendingPathComponent(
        "Library/Application Support/TEMPU Models/mert/pytorch_model.bin"
      ).path)
}

func musicAnalysis(_ mix: String, _ part: String?) throws -> String {
  guard modelsReady, let script = Bundle.main.path(forResource: "taste", ofType: "py")
  else { throw Issue("Run setup-music.sh first.") }
  let dir = temp.appendingPathComponent(UUID().uuidString)
  try fm.createDirectory(
    at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  defer { try? fm.removeItem(at: dir) }
  var args = ["-I", script]
  for encoded in [mix, part].compactMap({ $0 }) {
    guard encoded.utf8.count <= 2_000_000, let data = Data(base64Encoded: encoded),
      data.count > 44, data.starts(with: Data("RIFF".utf8)),
      data[8..<16].elementsEqual("WAVEfmt ".utf8),
      data[20..<28].elementsEqual([1, 0, 2, 0, 192, 93, 0, 0]),
      data[34..<40].elementsEqual([16, 0, 100, 97, 116, 97])
    else { throw Issue("Invalid music excerpt.") }
    let url = dir.appendingPathComponent(UUID().uuidString + ".wav")
    try data.write(to: url)
    args.append(url.path)
  }
  let output = try run(tastePython.path, args, timeout: 180)
  let marker = "TEMPU_AUDIO "
  guard let line = output.split(separator: "\n").last(where: { $0.hasPrefix(marker) })
  else { throw Issue("No model evidence returned.") }
  return String(line.dropFirst(marker.count))
}

// Keep only anonymous musical changes and optional local audio features.
struct TasteVote: Codable {
  let kept: Bool
  let traits: [String]
  let vector: [Double]?
}

func tasteHistory(_ operation: String, _ input: String) throws -> String {
  let file = support.appendingPathComponent("Taste.json")
  let lock = Darwin.open(
    support.appendingPathComponent(".taste.lock").path, O_CREAT | O_RDWR, 0o600)
  guard lock >= 0 else { throw Issue("Cannot open taste history.") }
  defer { Darwin.close(lock) }
  guard flock(lock, LOCK_EX) == 0 else { throw Issue("Cannot lock taste history.") }
  let decoder = JSONDecoder()
  var votes = [TasteVote]()
  if operation != "tasteReset" && fm.fileExists(atPath: file.path) {
    votes = try decoder.decode([TasteVote].self, from: Data(contentsOf: file))
  }
  if operation == "tasteVote" {
    let vote = try decoder.decode(TasteVote.self, from: Data(input.utf8))
    guard vote.traits.count <= 64,
      vote.traits.allSatisfy({
        $0.range(of: "^[A-Za-z0-9 +.-]{1,48}$", options: .regularExpression) != nil
      }),
      vote.vector.map({ $0.count == 768 && $0.allSatisfy({ abs($0) <= 1 }) }) ?? true
    else { throw Issue("Invalid taste data.") }
    votes.append(vote)
  }
  let bytes = try JSONEncoder().encode(Array(votes.suffix(120)))
  if operation != "tasteRead" { try bytes.write(to: file, options: .atomic) }
  return String(decoding: bytes, as: UTF8.self)
}
