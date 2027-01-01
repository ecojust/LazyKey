import SwiftUI
import AppKit

private let canvas = Color(red: 0.045, green: 0.065, blue: 0.12)
private let card = Color(red: 0.085, green: 0.12, blue: 0.20)
private let edge = Color(red: 0.16, green: 0.23, blue: 0.35)
private let accent = Color(red: 0.25, green: 0.65, blue: 1)
private let secondary = Color(red: 0.58, green: 0.66, blue: 0.79)

struct VoiceOverlay: View {
    @ObservedObject var model: AssistantModel
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(accent.opacity(0.18)).frame(width: 52, height: 52)
                Image(systemName: "waveform").font(.system(size: 24, weight: .semibold)).foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(model.state).font(.headline).lineLimit(1)
                Text(model.prompt.isEmpty ? (model.continuousEnabled ? "说完停顿即可发送" : "再按一次或点击完成") : model.prompt).font(.caption).foregroundStyle(secondary).lineLimit(2)
            }
            Spacer()
            Button { model.toggleVoice() } label: { Image(systemName: "checkmark.circle.fill").font(.system(size: 22)) }.buttonStyle(.plain).disabled(model.finalizing)
            Button { model.stop() } label: { Image(systemName: "xmark.circle").font(.system(size: 20)) }.buttonStyle(.plain)
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).background(canvas).foregroundStyle(.white).preferredColorScheme(.dark)
    }
}
struct Panel<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content.padding(18).background(card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(edge, lineWidth: 1))
    }
}
struct MainView: View {
    @ObservedObject var model: AssistantModel
    @State private var tab = "助手"
    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(alignment: .leading, spacing: 18) {
                header
                if tab == "助手" { assistant }
                else { settingsView }
            }.padding(26).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 900, minHeight: 650)
        .background(canvas).foregroundStyle(.white).preferredColorScheme(.dark)
        .alert("允许 OpenCode 执行任务？", isPresented: $model.confirmBuild) {
            Button("执行") { model.approveBuild(true) }
            Button("取消", role: .cancel) { model.approveBuild(false) }
        } message: { Text("执行模式可能修改所选项目或运行命令。不会自动批准 OpenCode 的额外权限请求。") }
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack { RoundedRectangle(cornerRadius: 10).fill(accent).frame(width: 36, height: 36); Image(systemName: "bolt.fill").foregroundStyle(.black) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("LazyKey").font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("VOICE WORKSPACE").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(secondary)
                }
            }.padding(.bottom, 26)
            nav("助手", icon: "waveform.circle")
            nav("设置", icon: "slider.horizontal.3")
            Spacer()
            Text("当前引擎").font(.caption).foregroundStyle(secondary)
            HStack(spacing: 7) {
                Circle().fill(model.engineAvailable ? Color.green : Color.orange).frame(width: 7, height: 7)
                Text("OpenCode").font(.system(size: 13, weight: .semibold))
            }
            Text("本地桌面 · 无需硬件").font(.system(size: 10)).foregroundStyle(secondary)
        }.padding(20).frame(width: 190).background(Color.black.opacity(0.18))
    }
    private func nav(_ label: String, icon: String) -> some View {
        Button { tab = label } label: {
            HStack { Image(systemName: icon).frame(width: 20); Text(label); Spacer() }
                .font(.system(size: 14, weight: .medium)).padding(12)
                .background(tab == label ? accent.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(tab == label ? accent : secondary)
        }.buttonStyle(.plain)
    }
    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tab == "助手" ? "你的语音工作台" : "自定义工作流").font(.system(size: 28, weight: .semibold))
                Text(tab == "助手" ? "说出指令，剩下交给 OpenCode。" : "配置模型、语音与键盘控制。").foregroundStyle(secondary).font(.system(size: 13))
            }
            Spacer()
            HStack(spacing: 8) {
                Circle().fill(model.continuousEnabled ? Color.orange : (model.running || model.recording ? accent : Color.green.opacity(0.8))).frame(width: 8, height: 8)
                Text(model.state).font(.system(size: 12)).lineLimit(1)
            }.padding(10).background(card, in: Capsule()).frame(maxWidth: 240)
        }
    }
    private var assistant: some View {
        VStack(spacing: 14) {
            Panel {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("工作目录").font(.caption).foregroundStyle(secondary)
                        Text(model.settings.project.isEmpty ? "尚未选择项目" : model.settings.project).font(.system(size: 13, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("选择目录") { model.selectProject() }.disabled(model.continuousEnabled || model.running || model.recording || model.finalizing)
                    Picker("模式", selection: $model.build) { Text("规划").tag(false); Text("执行").tag(true) }.labelsHidden().frame(width: 100).disabled(model.continuousEnabled || model.running || model.recording || model.finalizing)
                }
            }
            Panel {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("会话").font(.headline)
                        Spacer()
                        Button("新会话") { model.newSession() }.disabled(model.continuousEnabled || model.running)
                        Button("停止") { model.stop() }.disabled(!model.continuousEnabled && !model.running && !model.recording && !model.finalizing)
                    }
                    if model.messages.isEmpty {
                        VStack(spacing: 13) {
                            Image(systemName: "waveform.path.ecg").font(.system(size: 45, weight: .light)).foregroundStyle(accent)
                            Text("准备好了吗？").font(.title2.weight(.semibold))
                            Text("选择一个项目，按下语音键，或者直接输入指令。").foregroundStyle(secondary).font(.caption)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 14) {
                                    ForEach(model.messages) { line in
                                        VStack(alignment: .leading, spacing: 7) {
                                            Text(line.author).font(.caption.weight(.semibold)).foregroundStyle(line.author == "你" ? accent : secondary)
                                            Text(line.text.isEmpty ? "…" : line.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                        }.padding(12).background(canvas.opacity(0.75), in: RoundedRectangle(cornerRadius: 10)).id(line.id)
                                    }
                                }
                            }.onChange(of: model.lastResult) { _ in
                                if let id = model.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Panel {
                HStack(alignment: .center, spacing: 14) {
                    Button { model.toggleVoice() } label: {
                        ZStack {
                            Circle().fill(model.recording ? Color.red : accent).frame(width: 62, height: 62)
                            Image(systemName: model.recording ? "stop.fill" : "mic.fill").font(.system(size: 25)).foregroundStyle(.black)
                        }
                    }.buttonStyle(.plain).disabled(model.running || model.finalizing)
                    VStack(alignment: .leading, spacing: 5) {
                        TextField("输入指令或录制语音…", text: $model.prompt).disabled(model.continuousEnabled).textFieldStyle(.plain).font(.system(size: 16)).onSubmit { model.send() }
                        Text(model.continuousEnabled ? "持续聆听 · 说结束聆听或点击停止" : "Ctrl + Option + F\(model.settings.shortcuts.first(where: { $0.action == .voice })?.key ?? 8) · 按一次开始，再按一次发送 · 长按取消").font(.system(size: 10)).foregroundStyle(secondary)
                    }
                    Button {
                        model.toggleContinuous()
                    } label: {
                        Label(model.continuousEnabled ? "关闭聆听" : "持续聆听", systemImage: model.continuousEnabled ? "ear.badge.waveform" : "ear")
                            .font(.system(size: 12, weight: .semibold))
                    }.disabled(!model.continuousEnabled && (model.recording || model.running || model.finalizing))
                    Button { model.send() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)).foregroundStyle(accent) }.buttonStyle(.plain).disabled(model.continuousEnabled || model.running || model.recording || model.finalizing)
                }
            }
        }
    }
    private var settingsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Panel {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("OpenCode 引擎").font(.headline)
                        HStack { TextField("模型 provider/model（留空使用默认）", text: $model.settings.model).textFieldStyle(.roundedBorder); Button("复制登录命令") { model.copyLogin() } }
                        Toggle("在任务结束后播报结果", isOn: $model.settings.speak)
                        Toggle("仅在设备上识别中文语音（关闭后可能使用 Apple 服务）", isOn: $model.settings.localSpeechOnly)
                        Divider()
                        Text("持续聆听（默认关闭）").font(.headline)
                        Text("唤醒和连续语音始终仅在本机识别；仅唤醒后的指令才会发送给 OpenCode。连续模式只使用规划，不自动执行。").font(.caption).foregroundStyle(secondary)
                        HStack {
                            TextField("唤醒词", text: Binding(get: { model.wakePhrase }, set: { model.settings.wakePhrase = $0 })).textFieldStyle(.roundedBorder).disabled(model.continuousEnabled)
                            Button(model.continuousEnabled ? "关闭聆听" : "开启聆听") { model.toggleContinuous() }
                                .disabled(!model.continuousEnabled && (model.recording || model.running || model.finalizing))
                        }
                        Text("停顿约 1.5 秒自动提交；播报时暂停麦克风；35 秒无后续指令返回等待唤醒。").font(.caption).foregroundStyle(secondary)
                    }
                }
                Panel {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("全局快捷键").font(.headline)
                        Text("统一使用 Ctrl + Option；每行可选择 F6–F12 和功能，长按任意一键停止。").font(.caption).foregroundStyle(secondary)
                        ForEach($model.settings.shortcuts) { $shortcut in
                            HStack {
                                Text("⌃ ⌥").font(.system(.body, design: .monospaced))
                                Picker("按键", selection: $shortcut.key) { ForEach(6...12, id: \.self) { Text("F\($0)").tag($0) } }.labelsHidden().frame(width: 85)
                                Picker("功能", selection: $shortcut.action) { ForEach(LazyAction.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden()
                            }
                        }
                        TextField("预设指令", text: $model.settings.preset).textFieldStyle(.roundedBorder)
                        HStack { Text(model.shortcutStatus).foregroundStyle(secondary).font(.caption); Spacer(); Button("应用快捷键") { model.registerKeys() } }
                    }
                }
                Panel {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("手机遥控 · 可选").font(.headline)
                        Text("仅可信 Wi-Fi 网络，HTTP 不加密；每次开启生成新的临时配对码，不建议公网映射。仅允许远程规划，不允许远程执行模式。").font(.caption).foregroundStyle(secondary)
                        HStack {
                            TextField("Mac 内网 IP，例如 192.168.1.20", text: $model.remoteAddress).textFieldStyle(.roundedBorder).disabled(model.remoteEnabled)
                            Button(model.remoteEnabled ? "关闭遥控" : "开启遥控") { model.toggleRemote() }
                        }
                        Text(model.remoteState).font(.caption).foregroundStyle(secondary)
                        if model.remoteEnabled {
                            HStack { Text("配对码已生成").font(.caption); Spacer(); Button("复制配对码") { model.copyRemoteToken() } }
                        }
                    }
                }
            }
        }
    }
}

@main struct LazyKeyApp: App {
    @StateObject private var model = AssistantModel()
    var body: some Scene {
        WindowGroup("LazyKey · 语音助手", id: "main") { MainView(model: model) }.defaultSize(width: 960, height: 700)
        MenuBarExtra("LazyKey", systemImage: model.continuousEnabled ? "mic.circle.fill" : "waveform.circle.fill") {
            TrayMenu(model: model)
        }
    }
}

struct TrayMenu: View {
    @ObservedObject var model: AssistantModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button(model.continuousEnabled ? "关闭持续聆听" : "开启持续聆听") { model.toggleContinuous() }
        Button(model.recording ? "结束录音并发送" : "开始语音") { model.toggleVoice() }.disabled(model.continuousEnabled)
            Button("停止 / 取消") { model.stop() }
            Button("新建会话") { model.newSession() }
            Divider()
            Button("显示 LazyKey") {
                if NSApp.windows.contains(where: { !($0 is NSPanel) && $0.isVisible && $0.canBecomeMain }) { model.showMain() }
                else { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
            }
            Button("退出 LazyKey") { model.stop(); NSApp.terminate(nil) }
    }
}
