import Foundation
func check(_ value: @autoclosure () -> Bool, _ name: String) {
    if !value() { fatalError("FAIL: " + name) }
    print("PASS: " + name)
}
check(!Gesture.isLong(0.64), "short press")
check(Gesture.isLong(0.65), "long press")
check(Shortcut.defaults.count == 4, "four shortcuts")
check(Set(Shortcut.defaults.map { $0.key }).count == 4, "distinct default keys")
let message = CodeEvent.decode("{\"type\":\"text\",\"sessionID\":\"ses_123\",\"part\":{\"text\":\"hello\"}}")
check(message?.text == "hello" && message?.session == "ses_123", "OpenCode text event")
check(CodeEvent.decode("not json") == nil, "ignore non-JSON")
check(CodeEvent.decode("{\"type\":\"error\",\"error\":{\"data\":{\"message\":\"no model\"}}}")?.text == "no model", "error event")
let args = CodeCommand.arguments(prompt: "--auto", model: "model/test", session: "ses_123", build: false)
check(args.suffix(2) == ["--","--auto"], "prompt separated from CLI options")
check(args.contains("plan") && args.contains("ses_123") && !args.dropLast().contains("--auto"), "plan and session; no auto permissions")
check(CodeCommand.arguments(prompt:"x",model:"",session:nil,build:true).contains("build"), "explicit build")
check(RemoteControl.privateIPv4("192.168.1.2") && RemoteControl.privateIPv4("172.16.5.3") && RemoteControl.privateIPv4("10.3.2.1"), "LAN addresses")
check(!RemoteControl.privateIPv4("0.0.0.0") && !RemoteControl.privateIPv4("8.8.8.8") && !RemoteControl.privateIPv4("172.15.0.1"), "public bind rejected")
check((try? JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(Settings())))?.shortcuts == Shortcut.defaults, "settings roundtrip")
