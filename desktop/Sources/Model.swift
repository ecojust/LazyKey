import AppKit
import AVFoundation
import SwiftUI

struct ChatLine: Identifiable {
    let id = UUID()
    let author: String
    var text: String
}
final class AssistantModel: ObservableObject {
    @Published var settings: Settings {
        didSet { if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "settings-v1") } }
    }
    @Published var prompt = ""
    @Published var state = "就绪"
    @Published var messages: [ChatLine] = []
    @Published var recording = false
    @Published var finalizing = false
    @Published var running = false
    @Published var build = false
    @Published var shortcutStatus = ""
    @Published var remoteAddress = ""
    @Published var remoteToken = ""
    @Published var remoteState = "未开启"
    @Published var remoteEnabled = false
    @Published var confirmBuild = false
    @Published var lastResult = ""
    private var pendingBuild = ""
    private var session: String?
    private var sessionProject = ""
    private let capture = VoiceCapture()
    private let runner = CodeRunner()
    private let speaker = AVSpeechSynthesizer()
    private let hotkeys = Hotkeys()
    private let remote = RemoteControl()
    private var floating: NSPanel?
    private var outputLine: UUID?
    private var runError = false
    private var stopRequested = false
    var engineAvailable: Bool { runner.executable != nil }
    init() {
        if let data = UserDefaults.standard.data(forKey: "settings-v1"), let saved = try? JSONDecoder().decode(Settings.self, from: data) { settings = saved }
        else { settings = Settings() }
        capture.onText = { [weak self] text in self?.prompt = text }
        capture.onReady = { [weak self] in self?.state = "已识别，等待你再次按键发送" }
        capture.onError = { [weak self] text in
            self?.recording = false; self?.finalizing = false; self?.state = text; self?.hidePanel()
        }
        capture.onFinish = { [weak self] text in
            guard let self = self else { return }
            self.recording = false; self.finalizing = false
            self.hidePanel()
            self.prompt = text
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { self.state = "未识别到语音" }
            else { self.send() }
        }
        runner.onEvent = { [weak self] event in self?.consume(event) }
        runner.onOutput = { [weak self] line in
            guard let self = self else { return }
            if self.lastResult.isEmpty { self.state = String(line.suffix(240)).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        runner.onFinished = { [weak self] code in self?.finished(code) }
        hotkeys.action = { [weak self] id, long in
            guard let self = self, let shortcut = self.settings.shortcuts.first(where: { $0.id == id }) else { return }
            self.perform(shortcut.action, long: long)
        }
        remote.onState = { [weak self] state in self?.remoteState = state; if state.hasPrefix("启动失败") { self?.remoteEnabled = false } }
        remote.onRequest = { [weak self] action, text in
            guard let self = self else { return ["status": "不可用"] }
            switch action {
            case "send":
                guard !self.running, !self.recording, !self.finalizing, !self.confirmBuild else { return ["status": "电脑正在处理任务"] }
                self.prompt = String(text.prefix(4000)); self.send(forcePlan: true)
            case "voice":
                // Remote may control the Mac microphone only after local pairing;
                // never let remote recording trigger build mode.
                if self.build { return ["status": "请在 Mac 切换为规划模式后再使用远程语音"] }
                self.toggleVoice()
            case "stop": self.stop()
            case "new": self.newSession()
            case "status": break
            default: return ["status": "未知动作"]
            }
            return ["status": self.state, "result": String(self.lastResult.suffix(4000))]
        }
        registerKeys()
    }
    func registerKeys() {
        let failed = hotkeys.register(settings.shortcuts)
        shortcutStatus = failed.isEmpty ? "全局快捷键已注册" : "快捷键冲突：\(failed.map { "F\($0)" }.joined(separator: "、"))"
    }
    func selectProject() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
        panel.prompt = "选择项目"
        if panel.runModal() == .OK, let url = panel.url {
            settings.project = url.path; newSession()
        }
    }
    func showMain() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { !($0 is NSPanel) && $0.canBecomeMain }) { window.makeKeyAndOrderFront(nil) }
    }
    func perform(_ action: LazyAction, long: Bool = false) {
        if long { stop(); return }
        switch action {
        case .voice: toggleVoice()
        case .newSession: newSession()
        case .stop: stop()
        case .preset: prompt = settings.preset; send()
        case .show: showMain()
        }
    }
    func toggleVoice() {
        guard !running, !finalizing, !confirmBuild else { return }
        if recording {
            recording = false; finalizing = true; state = "正在识别…"; capture.stop()
        } else {
            speaker.stopSpeaking(at: .immediate)
            prompt = ""; recording = true; state = "正在准备麦克风…"
            showPanel()
            capture.start(localOnly: settings.localSpeechOnly)
            state = "正在聆听"
        }
    }
    private func showPanel() {
        if floating == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 118),
                styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: VoiceOverlay(model: self))
            floating = panel
        }
        if let panel = floating, let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.minY + 100))
            panel.orderFrontRegardless()
        }
    }
    private func hidePanel() { floating?.orderOut(nil) }
    func send(forcePlan: Bool = false) {
        guard !running, !recording, !finalizing, !confirmBuild else { return }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { state = "请输入指令"; return }
        guard !settings.project.isEmpty else { state = "请先选择项目"; showMain(); return }
        if build && !forcePlan {
            pendingBuild = text; confirmBuild = true; showMain()
        } else { run(text, build: false) }
    }
    func approveBuild(_ approved: Bool) {
        confirmBuild = false
        let text = pendingBuild; pendingBuild = ""
        if approved { run(text, build: true) } else { state = "已取消执行" }
    }
    private func run(_ text: String, build mode: Bool) {
        if sessionProject != settings.project { session = nil; sessionProject = settings.project }
        do {
            try runner.start(prompt: text, project: settings.project, model: settings.model.trimmingCharacters(in: .whitespaces), session: session, build: mode)
            prompt = ""; lastResult = ""; runError = false; stopRequested = false
            messages.append(ChatLine(author: "你", text: text))
            let answer = ChatLine(author: "OpenCode", text: "")
            outputLine = answer.id; messages.append(answer)
            running = true; state = "OpenCode 正在工作…"
        } catch { state = error.localizedDescription }
    }
    private func consume(_ event: CodeEvent) {
        if let s = event.session { session = s }
        if event.kind == "error" { runError = true; state = event.text ?? "OpenCode 错误"; return }
        if event.kind == "text", let text = event.text {
            if !lastResult.isEmpty { lastResult += "\n" }
            lastResult += text
            if let id = outputLine, let index = messages.firstIndex(where: { $0.id == id }) { messages[index].text = lastResult }
        } else if event.kind == "tool_use" { state = "OpenCode 正在调用工具…" }
    }
    private func finished(_ code: Int32) {
        running = false
        if stopRequested { state = "已停止" }
        else if code != 0 || runError { if !runError { state = "OpenCode 退出（\(code)），请检查项目、模型与登录状态。" } }
        else if lastResult.isEmpty { state = "任务结束，未返回文本" }
        else {
            state = "已完成"
            if settings.speak {
                speaker.stopSpeaking(at: .immediate)
                let utterance = AVSpeechUtterance(string: String(lastResult.prefix(1000)))
                utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
                speaker.speak(utterance)
            }
        }
        if let id = outputLine, let index = messages.firstIndex(where: { $0.id == id }), messages[index].text.isEmpty { messages[index].text = state }
        outputLine = nil
    }
    func stop() {
        if confirmBuild { approveBuild(false) }
        if recording || finalizing { capture.cancel(); recording = false; finalizing = false; hidePanel(); state = "已取消语音" }
        if running { stopRequested = true; runner.stop(); state = "正在停止…" }
        speaker.stopSpeaking(at: .immediate)
    }
    func newSession() {
        guard !running && !recording && !finalizing && !confirmBuild else { state = "请先完成或停止当前任务"; return }
        session = nil; messages = []; lastResult = ""; prompt = ""; state = "新会话"
    }
    func copyLogin() {
        guard let path = runner.executable?.path else { return }
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(quoted + " auth login", forType: .string)
        state = "已复制登录命令，请在终端粘贴运行"
    }
    func toggleRemote() {
        if remoteEnabled { remote.stop(); remoteToken = ""; remoteState = "未开启"; remoteEnabled = false; return }
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        do {
            try remote.start(address: remoteAddress.trimmingCharacters(in: .whitespaces), token: token)
            remoteToken = token; remoteEnabled = true; remoteState = "正在启动…"
        } catch { remoteState = error.localizedDescription }
    }
    func copyRemoteToken() {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(remoteToken, forType: .string)
    }
}
