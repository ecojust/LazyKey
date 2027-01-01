import AppKit
import AVFoundation
import SwiftUI

struct ChatLine: Identifiable {
    let id = UUID()
    let author: String
    var text: String
}
final class AssistantModel: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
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
    @Published private(set) var continuousEnabled = false
    @Published private(set) var waitingForWake = false
    var wakePhrase: String { settings.wakePhrase ?? ContinuousVoice.defaultWake }
    private enum ListenPhase: Equatable { case wake, followup, paused }
    private var phase: ListenPhase = .paused
    private var voiceTimer: Timer?
    private var windowStart = Date()
    private var voiceAt = Date()
    private var textAt = Date()
    private var commandStart: Date?
    private var lastTranscript: String = ""
    private var recognitionFailures = 0
    private var spokenReply: AVSpeechUtterance?
    private var listenGeneration = UUID()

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
    override init() {
        if let data = UserDefaults.standard.data(forKey: "settings-v1"), let saved = try? JSONDecoder().decode(Settings.self, from: data) { settings = saved }
        else { settings = Settings() }
        super.init()
        speaker.delegate = self
        capture.onText = { [weak self] text in self?.receiveSpeech(text) }
        capture.onActivity = { [weak self] in self?.voiceAt = Date() }
        capture.onStarted = { [weak self] in self?.captureStarted() }
        capture.onReady = { [weak self] in
            guard let self = self else { return }
            if self.continuousEnabled { self.capture.stop() }
            else { self.state = "已识别，等待你再次按键发送" }
        }
        capture.onError = { [weak self] text in self?.speechFailed(text) }
        capture.onRecognitionError = { [weak self] text in self?.recognitionFailed(text) }
        capture.onFinish = { [weak self] text in
            guard let self = self else { return }
            self.recording = false; self.finalizing = false
            self.hidePanel()
            if self.continuousEnabled { self.completeContinuous(text); return }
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
                guard !self.continuousEnabled, !self.running, !self.recording, !self.finalizing, !self.confirmBuild else { return ["status": "电脑正在处理任务"] }
                self.prompt = String(text.prefix(4000)); self.send(forcePlan: true)
            case "voice":
                // Remote may control the Mac microphone only after local pairing;
                // never let remote recording trigger build mode.
                if self.continuousEnabled { return ["status": "电脑已开启持续聆听，请在 Mac 关闭后再使用远程语音"] }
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
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self, self.continuousEnabled else { return }
            self.stop()
        }
    }
    func registerKeys() {
        let failed = hotkeys.register(settings.shortcuts)
        shortcutStatus = failed.isEmpty ? "全局快捷键已注册" : "快捷键冲突：\(failed.map { "F\($0)" }.joined(separator: "、"))"
    }
    func selectProject() {
        guard !continuousEnabled else { return }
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
        case .preset: if !continuousEnabled { prompt = settings.preset; send() }
        case .show: showMain()
        case .continuous: toggleContinuous()
        }
    }
    func toggleVoice() {
        guard !running, !finalizing, !confirmBuild else { return }
        if continuousEnabled && waitingForWake {
            beginContinuous(.followup); return
        }
        if continuousEnabled && !recording { return }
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
    func toggleContinuous() {
        if continuousEnabled { stop(); return }
        guard !running, !recording, !finalizing, !confirmBuild else { return }
        guard !settings.project.isEmpty else { state = "请先选择项目"; showMain(); return }
        guard ContinuousVoice.command(afterWake: wakePhrase, in: wakePhrase) != nil else {
            state = "唤醒词至少需要两个字"; return
        }
        build = false
        speaker.stopSpeaking(at: .immediate)
        continuousEnabled = true
        recognitionFailures = 0
        beginContinuous(.wake)
    }
    private func beginContinuous(_ next: ListenPhase) {
        guard continuousEnabled, !running, !confirmBuild else { return }
        voiceTimer?.invalidate(); voiceTimer = nil
        capture.cancel()
        listenGeneration = UUID()
        phase = next; waitingForWake = next == .wake
        lastTranscript = ""; prompt = ""; commandStart = nil
        recording = true; finalizing = false
        windowStart = Date(); voiceAt = windowStart; textAt = windowStart
        state = waitingForWake ? "准备本地唤醒…" : "正在准备聆听…"
        if waitingForWake { hidePanel() } else { showPanel() }
        // Ambient and follow-up audio must never use cloud speech recognition.
        capture.start(localOnly: true)
    }
    private func captureStarted() {
        guard continuousEnabled else { return }
        windowStart = Date(); voiceAt = windowStart; textAt = windowStart
        state = waitingForWake ? "等待唤醒：\(wakePhrase)" : "正在聆听 · 停顿自动发送"
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tickContinuous() }
        voiceTimer?.invalidate(); voiceTimer = t
        RunLoop.main.add(t, forMode: .common)
    }
    private func receiveSpeech(_ text: String) {
        guard continuousEnabled else { prompt = text; return }
        guard phase != .paused else { return }
        if text != lastTranscript { lastTranscript = text; textAt = Date() }
        if !text.isEmpty { recognitionFailures = 0 }
        if phase == .wake {
            guard let command = ContinuousVoice.command(afterWake: wakePhrase, in: text) else {
                waitingForWake = true; prompt = ""; commandStart = nil
                state = "等待唤醒：\(wakePhrase)"; hidePanel(); return
            }
            waitingForWake = false
            prompt = command
            state = "已唤醒 · 请讲"
            if commandStart == nil { commandStart = Date(); showPanel() }
        } else {
            prompt = ContinuousVoice.clean(text)
            if !prompt.isEmpty && commandStart == nil { commandStart = Date() }
        }
    }
    private func tickContinuous() {
        guard continuousEnabled, recording, !finalizing, phase != .paused else { return }
        let now = Date()
        if let started = commandStart {
            let quiet = now.timeIntervalSince(voiceAt)
            let stable = now.timeIntervalSince(textAt)
            // A wake word alone is not a request. End that segment and arm a follow-up.
            if ContinuousVoice.ready(text: prompt, sinceSpeech: quiet, sinceText: stable, elapsed: now.timeIntervalSince(started)) ||
                (phase == .wake && prompt.isEmpty && ((quiet >= ContinuousVoice.silence && stable >= ContinuousVoice.silence) || now.timeIntervalSince(started) >= ContinuousVoice.commandLimit)) {
                recording = false; finalizing = true; state = "正在识别…"; capture.stop()
            }
        } else if now.timeIntervalSince(windowStart) >= (phase == .wake ? ContinuousVoice.recognitionWindow : ContinuousVoice.followupTimeout) {
            beginContinuous(.wake)
        }
    }
    private func completeContinuous(_ raw: String) {
        voiceTimer?.invalidate(); voiceTimer = nil
        let previous = phase
        let candidate = previous == .wake ? ContinuousVoice.command(afterWake: wakePhrase, in: raw) : ContinuousVoice.clean(raw)
        guard let command = candidate else { beginContinuous(.wake); return }
        if command.isEmpty { beginContinuous(previous == .wake ? .followup : .wake); return }
        if ContinuousVoice.sleepCommand(command) { stop(); state = "持续聆听已关闭"; return }
        phase = .paused; waitingForWake = false
        prompt = command
        send(forcePlan: true, continuousRequest: true)
        if !running { disableContinuous() }
    }
    private func recognitionFailed(_ reason: String) {
        guard continuousEnabled else { speechFailed("识别失败：\(reason)"); return }
        voiceTimer?.invalidate(); voiceTimer = nil
        // Restart normal recognizer timeouts; stop after repeated rapid failures.
        recognitionFailures = Date().timeIntervalSince(windowStart) > 10 ? 0 : recognitionFailures + 1
        if recognitionFailures >= 3 { speechFailed("持续聆听识别失败：\(reason)"); return }
        recording = false; finalizing = true; waitingForWake = true; prompt = ""; hidePanel()
        state = "正在恢复本地聆听…"
        let id = listenGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self, self.continuousEnabled, self.listenGeneration == id else { return }
            self.beginContinuous(.wake)
        }
    }
    private func speechFailed(_ reason: String) {
        disableContinuous()
        recording = false; finalizing = false; state = reason; hidePanel()
    }
    private func disableContinuous() {
        guard continuousEnabled else { return }
        continuousEnabled = false; waitingForWake = false; phase = .paused
        voiceTimer?.invalidate(); voiceTimer = nil
        listenGeneration = UUID(); spokenReply = nil
        capture.cancel(); recording = false; finalizing = false
        hidePanel()
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.continuousEnabled, self.spokenReply === utterance else { return }
            self.spokenReply = nil
            let id = self.listenGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self = self, self.continuousEnabled, self.listenGeneration == id else { return }
                self.beginContinuous(.followup)
            }
        }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.continuousEnabled, self.spokenReply === utterance else { return }
            self.speechFailed("播报中断，持续聆听已关闭")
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
    func send(forcePlan: Bool = false, continuousRequest: Bool = false) {
        guard !continuousEnabled || (continuousRequest && phase == .paused) else { return }
        guard !running, !recording, !finalizing, !confirmBuild else { return }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { state = "请输入指令"; return }
        guard !settings.project.isEmpty else { state = "请先选择项目"; showMain(); return }
        if build && !forcePlan && !continuousRequest {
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
        else if code != 0 || runError { if !runError { state = "OpenCode 退出（\(code)），请检查项目、模型与登录状态。" }; disableContinuous() }
        else if lastResult.isEmpty { state = "任务结束，未返回文本"; disableContinuous() }
        else {
            state = "已完成"
            if settings.speak {
                speaker.stopSpeaking(at: .immediate)
                let utterance = AVSpeechUtterance(string: String(lastResult.prefix(1000)))
                utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
                if continuousEnabled {
                    spokenReply = utterance
                    state = "正在播报 · 麦克风暂停"
                }
                speaker.speak(utterance)
            } else if continuousEnabled {
                beginContinuous(.followup)
            }
        }
        if let id = outputLine, let index = messages.firstIndex(where: { $0.id == id }), messages[index].text.isEmpty { messages[index].text = state }
        outputLine = nil
    }
    func stop() {
        if continuousEnabled { disableContinuous(); prompt = ""; state = "持续聆听已关闭" }
        if confirmBuild { approveBuild(false) }
        if recording || finalizing { capture.cancel(); recording = false; finalizing = false; hidePanel(); state = "已取消语音" }
        if running { stopRequested = true; runner.stop(); state = "正在停止…" }
        speaker.stopSpeaking(at: .immediate)
    }
    func newSession() {
        guard !continuousEnabled && !running && !recording && !finalizing && !confirmBuild else { state = "请先完成或停止当前任务"; return }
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
