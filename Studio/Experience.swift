import AppKit
import WebKit

extension Host {
  func studioMenus(_ root: NSMenu) {
    func menu(_ name: String) -> NSMenu {
      if let existing = root.item(withTitle: name)?.submenu { return existing }
      let sub = NSMenu(title: name)
      root.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = sub
      return sub
    }
    func command(
      _ name: String, _ title: String, _ id: String, _ key: String = "", _ position: Int? = nil
    ) {
      let m = menu(name)
      let item = NSMenuItem(title: title, action: #selector(studioAction(_:)), keyEquivalent: key)
      item.representedObject = id
      item.target = self
      m.insertItem(item, at: position ?? m.numberOfItems)
    }
    func divider(_ name: String) { menu(name).addItem(.separator()) }
    let app = menu("TEMPU")
    app.insertItem(.separator(), at: 1)
    command("TEMPU", "Settings…", "settings", ",", 2)
    command("TEMPU", "Check for Updates…", "updates", "", 3)
    app.insertItem(.separator(), at: 4)
    menu("File").item(at: 0)?.title = "New Blank Session"
    command("File", "Open Demo", "demo", "", 1)
    command("File", "Rename Project…", "rename", "", 3)
    menu("Edit").insertItem(.separator(), at: 2)
    menu("Edit").insertItem(.separator(), at: 7)
    command("Edit", "Join Regions", "join")
    command("Edit", "Make Independent Layer", "detach")
    command("Edit", "Slice at Transients", "transients")
    for (a, b, k) in [
      ("Arrange", "arrange", "1"), ("Mixer", "mix", "2"), ("Crate", "crate", "3"),
      ("Zoom In", "zoomin", "="), ("Zoom Out", "zoomout", "-"),
    ].reversed() { command("View", a, b, k, 0) }
    menu("View").insertItem(.separator(), at: 3)
    menu("View").insertItem(.separator(), at: 7)
    for (a, b) in [
      ("Add Layer…", "add"), ("Browse Apple Loops…", "loops"), ("Render Layer to Crate", "bounce"),
      ("References…", "refs"),
    ] { command("Track", a, b) }
    for (a, b) in [
      ("Play or Pause", "play"), ("Return to Start", "rewind"), ("Toggle Cycle", "cycle"),
    ] { command("Playback", a, b) }
    command("Track", "Record Audio…", "recordVoice", "r")
    command("Track", "Recover Last Recording", "recoverTake")
    command("Studio", "Dictate Prompt", "dictate", "D")
    command("Studio", "Dictation Settings…", "speechPreferences")
    command("Studio", "Focus Chat", "focus", "l")
    command("Studio", "Manage Agents…", "agents")
    divider("Studio")
    command("Studio", "Create Recordings…", "create")
    command("Studio", "Music Generation…", "music")
    command("Help", "Welcome to TEMPU", "welcome")
    command("Help", "Keyboard Shortcuts", "shortcuts", "/")
    command("Help", "User Guide", "guide")
    command("Help", "Report an Issue…", "issue")
    NSApp.helpMenu = menu("Help")
  }
  @objc func studioAction(_ item: NSMenuItem) {
    guard let name = item.representedObject as? String else { return }
    js("window.studioCommand?.('\(name)')")
  }
}
let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
func checkRelease(_ reply: @escaping (Any?, String?) -> Void) {
  let session = URLSession(configuration: .ephemeral)
  let url = URL(string: "https://api.github.com/repos/ethanplusai/tempu/releases/latest")!
  session.dataTask(with: url) { data, response, _ in
    defer { session.finishTasksAndInvalidate() }
    let code = (response as? HTTPURLResponse)?.statusCode
    var version: String?
    if code == 404 { version = "" }
    if code == 200, let data, let release = try? JSONSerialization.jsonObject(with: data) as? Dict,
      let tag = release["tag_name"] as? String,
      tag.range(of: #"^v[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
      let files = release["assets"] as? [Dict],
      let file = files.first(where: { $0["name"] as? String == "TEMPU.zip" }),
      file["state"] as? String == "uploaded", (file["size"] as? Int ?? 0) > 0,
      file["browser_download_url"] as? String ==
        "https://github.com/ethanplusai/tempu/releases/download/\(tag)/TEMPU.zip",
      let digest = file["digest"] as? String,
      digest.range(of: #"^sha256:[a-f0-9]{64}$"#, options: .regularExpression) != nil,
      let notes = release["body"] as? String,
      notes.contains("Apple notarization accepted"), notes.contains(String(digest.dropFirst(7)))
    {
      version =
        tag.compare("v" + appVersion, options: .numeric) == .orderedDescending ? tag : "current"
    }
    let answer = version
    DispatchQueue.main.async {
      reply(answer, answer == nil ? "Couldn’t check for updates. Try again later." : nil)
    }
  }.resume()
}
