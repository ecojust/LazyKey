import Foundation
import AVFoundation
import Speech

final class VoiceCapture {
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var installed = false
    private var generation = UUID()
    private var ending = false
    private var finalReady = false
    var transcript = ""
    var onText: ((String) -> Void)?
    var onFinish: ((String) -> Void)?
    var onReady: (() -> Void)?
    var onStarted: (() -> Void)?
    var onActivity: (() -> Void)?
    var onRecognitionError: ((String) -> Void)?
    var onError: ((String) -> Void)?

    func start(localOnly: Bool) {
        cancel()
        let id = generation
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            AVCaptureDevice.requestAccess(for: .audio) { allowed in
                DispatchQueue.main.async {
                    guard let self = self, self.generation == id, !self.ending else { return }
                    guard status == .authorized, allowed else {
                        self.onError?("请在系统设置中允许麦克风与语音识别权限。"); return
                    }
                    self.begin(localOnly: localOnly, id: id)
                }
            }
        }
    }
    private func begin(localOnly: Bool, id: UUID) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable else { onError?("中文语音识别当前不可用。"); return }
        guard !localOnly || recognizer.supportsOnDeviceRecognition else {
            onError?("当前 Mac 不支持本地中文识别，可在设置明确允许系统联网识别或使用文字输入。"); return
        }
        self.recognizer = recognizer
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = localOnly
        request = req
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onError?("未检测到有效麦克风。"); cancel(); return
        }
        var lastMeter = Date.distantPast
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            req.append(buffer)
            let now = Date()
            guard now.timeIntervalSince(lastMeter) >= 0.10 else { return }
            lastMeter = now
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
            if sqrt(sum / Float(buffer.frameLength)) > 0.012 {
                DispatchQueue.main.async {
                    guard let self = self, self.generation == id else { return }
                    self.onActivity?()
                }
            }
        }
        installed = true
        engine.prepare()
        do { try engine.start() } catch {
            cancel(); onError?("麦克风启动失败：\(error.localizedDescription)"); return
        }
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self, self.generation == id else { return }
                if let result = result {
                    self.transcript = result.bestTranscription.formattedString
                    self.onText?(self.transcript)
                    if result.isFinal {
                        self.finalReady = true
                        self.stopAudio()
                        if self.ending { self.finish(id) } else { self.onReady?() }
                        return
                    }
                }
                if let error = error {
                    if self.finalReady { return }
                    if self.ending && !self.transcript.isEmpty { self.finish(id) }
                    else { self.cancel(); if let handler = self.onRecognitionError { handler(error.localizedDescription) } else { self.onError?("识别失败：\(error.localizedDescription)") } }
                }
            }
        }
        onStarted?()
    }
    func stop() {
        let id = generation
        ending = true
        if finalReady { finish(id); return }
        stopAudio()
        request?.endAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.finish(id)
        }
    }
    private func stopAudio() {
        engine.stop()
        if installed { engine.inputNode.removeTap(onBus: 0); installed = false }
    }
    private func finish(_ id: UUID) {
        guard generation == id else { return }
        let text = transcript
        cancel()
        onFinish?(text)
    }
    func cancel() {
        generation = UUID()
        stopAudio()
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        recognizer = nil
        transcript = ""
        ending = false
        finalReady = false
    }
}
