import Foundation

enum LazyAction: String, CaseIterable, Codable {
    case voice, newSession, stop, preset, show, continuous
    var label: String {
        switch self {
        case .voice: return "语音录制 / 发送"
        case .newSession: return "新建会话"
        case .stop: return "停止 / 取消"
        case .preset: return "发送预设指令"
        case .show: return "显示助手"
        case .continuous: return "持续聆听 / 关闭"
        }
    }
}
struct Shortcut: Codable, Equatable, Identifiable {
    var id: Int
    var key: Int
    var action: LazyAction
    static let defaults = [
        Shortcut(id: 1, key: 8, action: .voice),
        Shortcut(id: 2, key: 9, action: .newSession),
        Shortcut(id: 3, key: 10, action: .stop),
        Shortcut(id: 4, key: 11, action: .preset)
    ]
}
struct Settings: Codable {
    var project = ""
    var model = ""
    var preset = "检查当前项目的进度，简要总结下一步。"
    var speak = true
    var localSpeechOnly = true
    var shortcuts = Shortcut.defaults
    var wakePhrase: String? = nil
}
enum Gesture {
    static func isLong(_ elapsed: TimeInterval) -> Bool { elapsed >= 0.65 }
}
struct CodeEvent {
    let kind: String
    let session: String?
    let text: String?
    static func decode(_ line: String) -> CodeEvent? {
        guard let data = line.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        let part = object["part"] as? [String: Any]
        let error = object["error"] as? [String: Any]
        let detail = error?["data"] as? [String: Any]
        let message = type == "text" ? part?["text"] as? String : (type == "error" ? detail?["message"] as? String ?? error?["name"] as? String ?? "OpenCode 返回错误" : nil)
        return CodeEvent(kind: type, session: object["sessionID"] as? String, text: message)
    }
}
enum CodeCommand {
    static func arguments(prompt: String, model: String, session: String?, build: Bool) -> [String] {
        var args = ["run", "--format", "json", "--agent", build ? "build" : "plan"]
        if let session = session, !session.isEmpty { args += ["--session=" + session] }
        if !model.isEmpty { args += ["--model=" + model] }
        // The delimiter prevents the prompt from being parsed as CLI options.
        args += ["--", prompt]
        return args
    }
}

enum LAN {
    static func privateIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        let p = parts.compactMap { UInt8($0) }
        guard parts.count == 4, p.count == 4, p.map({ String($0) }).joined(separator: ".") == ip else { return false }
        return p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
    }
}


// All continuous-mode timing is deterministic and independently testable.
enum ContinuousVoice {
    static let defaultWake = "小懒小懒"
    static let silence: TimeInterval = 1.45
    static let followupTimeout: TimeInterval = 35
    static let recognitionWindow: TimeInterval = 40
    static let commandLimit: TimeInterval = 28

    private static func significant(_ c: Character) -> Bool {
        c.isLetter || c.isNumber
    }
    static func command(afterWake phrase: String, in text: String) -> String? {
        let needle = Array(phrase.filter(significant).lowercased())
        guard needle.count >= 2 else { return nil }
        let indices = text.indices.filter { significant(text[$0]) }
        let chars = indices.map { String(text[$0]).lowercased() }
        let tokens = needle.map(String.init)
        guard chars.count >= tokens.count else { return nil }
        // Only the most recent actual wake phrase is treated as the trigger.
        for start in (0...(chars.count - tokens.count)).reversed() {
            if Array(chars[start..<(start + tokens.count)]) == tokens {
                let end = text.index(after: indices[start + tokens.count - 1])
                return clean(String(text[end...]))
            }
        }
        return nil
    }
    static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }
    static func ready(text: String, sinceSpeech: TimeInterval, sinceText: TimeInterval, elapsed: TimeInterval) -> Bool {
        guard !clean(text).isEmpty else { return false }
        return (sinceSpeech >= silence && sinceText >= silence) || elapsed >= commandLimit
    }
    static func sleepCommand(_ text: String) -> Bool {
        ["结束聆听", "停止监听", "停止聆听", "再见小懒", "关闭聆听"].contains(clean(text))
    }
}
