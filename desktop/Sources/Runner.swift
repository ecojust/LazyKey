import Foundation

final class CodeRunner {
    private var process: Process?
    private var generation = UUID()
    var onEvent: ((CodeEvent) -> Void)?
    var onOutput: ((String) -> Void)?
    var onFinished: ((Int32) -> Void)?
    var executable: URL? {
        guard let url = Bundle.main.url(forResource: "opencode", withExtension: nil),
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }
    func start(prompt: String, project: String, model: String, session: String?, build: Bool) throws {
        guard process == nil else { throw NSError(domain: "LazyKey", code: 1, userInfo: [NSLocalizedDescriptionKey: "任务正在运行"]) }
        guard let binary = executable else { throw NSError(domain: "LazyKey", code: 2, userInfo: [NSLocalizedDescriptionKey: "安装包缺少 OpenCode 引擎"]) }
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: project, isDirectory: &directory), directory.boolValue else {
            throw NSError(domain: "LazyKey", code: 3, userInfo: [NSLocalizedDescriptionKey: "请选择一个有效项目文件夹"])
        }
        let p = Process()
        p.executableURL = binary
        p.currentDirectoryURL = URL(fileURLWithPath: project)
        p.arguments = CodeCommand.arguments(prompt: prompt, model: model, session: session, build: build)
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.opencode/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        let output = Pipe()
        let errors = Pipe()
        p.standardOutput = output
        p.standardError = errors
        let id = UUID(); generation = id
        process = p
        // Dedicated read queues prevent a full stderr pipe from blocking the engine.
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { group.leave() }
            var pending = Data()
            while true {
                let data = output.fileHandleForReading.availableData
                if data.isEmpty { break }
                pending.append(data)
                while let index = pending.firstIndex(of: 10) {
                    let line = String(decoding: pending[..<index], as: UTF8.self)
                    pending.removeSubrange(...index)
                    if let event = CodeEvent.decode(line) {
                        DispatchQueue.main.async { [weak self] in
                            guard self?.generation == id else { return }; self?.onEvent?(event)
                        }
                    }
                }
            }
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            defer { group.leave() }
            while true {
                let data = errors.fileHandleForReading.availableData
                if data.isEmpty { break }
                let text = String(decoding: data, as: UTF8.self)
                DispatchQueue.main.async { [weak self] in
                    guard self?.generation == id else { return }; self?.onOutput?(text)
                }
            }
        }
        p.terminationHandler = { [weak self] proc in
            group.notify(queue: .main) {
                guard let self = self, self.generation == id else { return }
                self.process = nil
                self.onFinished?(proc.terminationStatus)
            }
        }
        do { try p.run() } catch {
            process = nil
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            throw error
        }
        try? output.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()
    }
    func stop() {
        guard let p = process, p.isRunning else { return }
        p.interrupt()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if p.isRunning { p.terminate() }
        }
    }
}
