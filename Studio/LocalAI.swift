import Foundation

enum LocalAI {
  static let model = "qwen3:8b"

  private static func request(_ route: String, _ body: Dict, seconds: Int) throws -> Dict {
    let data = try JSONSerialization.data(withJSONObject: body)
    let raw = try run("/usr/bin/curl", [
      "-q", "--noproxy", "*", "--proto", "=http", "-fsS", "--max-time", String(seconds),
      "--max-filesize", "4194304", "-H", "Content-Type: application/json", "--data-binary", "@-",
      "http://127.0.0.1:11434/api/" + route
    ], input: String(decoding: data, as: UTF8.self), timeout: Double(seconds + 2))
    guard let result = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? Dict,
      result["error"] == nil else { throw Issue("Check Ollama and refresh Agents.") }
    return result
  }

  static func ready() -> Bool {
    guard let info = try? request("show", ["model": model], seconds: 3),
      info["remote_host"] == nil, info["remote_model"] == nil,
      let details = info["details"] as? Dict, details["family"] as? String == "qwen3",
      details["format"] as? String == "gguf" else { return false }
    return true
  }

  static func reply(_ prompt: String) throws -> String {
    guard ready() else { throw Issue("Open Ollama, install qwen3:8b and refresh Agents.") }
    let response = try request("chat", [
      "model": model, "stream": false, "think": false, "format": "json",
      "options": ["num_ctx": 16384, "num_predict": 4096, "temperature": 0.25],
      "messages": [
        ["role": "system", "content": "You are TEMPU’s music producer. Follow the supplied schema exactly. Return a single JSON object. Use only available instruments and source IDs."],
        ["role": "user", "content": prompt]
      ]
    ], seconds: 300)
    guard response["done"] as? Bool == true, response["done_reason"] as? String != "length",
      let message = response["message"] as? Dict, let content = message["content"] as? String,
      (try? JSONSerialization.jsonObject(with: Data(content.utf8))) is Dict
    else { throw Issue("Local AI returned an incomplete plan. Try a shorter section.") }
    return content
  }
}
