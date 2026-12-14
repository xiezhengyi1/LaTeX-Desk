import Combine
import Darwin
import Foundation

struct LocalTranslationModel: Codable, Equatable {
    var modelPath = ""
    var runnerPath = ""
    var idleSeconds = 60

    var model: URL {
        if !modelPath.isEmpty { return URL(fileURLWithPath: modelPath) }
        return URL.applicationSupportDirectory.appending(path: "LaTeXDesk/Models/Hy-MT2-1.8B-Q8_0.gguf")
    }

    var runner: URL? {
        let bundled = Bundle.main.url(forResource: "llama-server", withExtension: nil, subdirectory: "bin")?.path
        let choices = runnerPath.isEmpty ? [bundled, "/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"].compactMap { $0 } : [runnerPath]
        return choices.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    func validate() throws -> URL {
        guard model.pathExtension.lowercased() == "gguf",
              (try? model.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              FileManager.default.isReadableFile(atPath: model.path) else {
            throw ProjectFileActions.error("请选择本机可读取的 GGUF 模型权重。")
        }
        guard let runner else { throw ProjectFileActions.error("找不到 llama-server。请在设置中选择已安装的推理程序。") }
        return runner
    }
}

@MainActor
final class LocalTranslation: ObservableObject {
    static let shared = LocalTranslation()
    @Published private(set) var status = "权重未加载"
    @Published private(set) var canUnload = false

    private final class Worker {
        let model: LocalTranslationModel
        let process: Process
        let base: URL
        let key: String
        let alias: String
        var requests = 0
        var ready = false
        var retiring = false

        init(model: LocalTranslationModel, process: Process, base: URL, key: String, alias: String) {
            self.model = model
            self.process = process
            self.base = base
            self.key = key
            self.alias = alias
        }
    }

    private var worker: Worker?
    private var idleTask: Task<Void, Never>?

    func translate(_ text: String, to target: TranslationTarget, with model: LocalTranslationModel,
                   timeout: TimeInterval) async throws -> String {
        let worker = try await acquire(model)
        defer { finish(worker) }
        try await waitUntilReady(worker, timeout: min(timeout, 30))
        try Task.checkCancellation()
        updateStatus()
        let prompt = target == .english
            ? "Translate the following text into English. Return only the translation and preserve formulas, citations, and formatting:\n"
            : "将以下文本翻译为简体中文，保留公式、引用和原有格式。只输出译文：\n"
        let body: [String: Any] = [
            "model": worker.alias, "messages": [["role": "user", "content": prompt + text]],
            "stream": false, "max_tokens": min(2048, max(512, text.utf8.count + 256)), "temperature": 0.7, "top_p": 0.6,
            "top_k": 20, "repeat_penalty": 1.05, "chat_template_kwargs": ["enable_thinking": false]
        ]
        let (data, code): (Data, Int)
        do {
            (data, code) = try await request(worker, route: "v1/chat/completions", body: body, timeout: timeout)
        } catch {
            // Free a stuck worker once all its requests have returned.
            if (error as? URLError)?.code == .timedOut { worker.retiring = true }
            throw error
        }
        if code == 400 || code == 413 {
            throw ProjectFileActions.error("本机模型无法处理这一整段文字，请缩短选区后重试。")
        }
        guard code == 200,
              let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (reply["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw ProjectFileActions.error("本机模型未返回译文（HTTP \(code)）。")
        }
        guard choice["finish_reason"] as? String != "length" else {
            throw ProjectFileActions.error("译文超过本机模型的输出限制，请缩短选区后重试。")
        }
        let result = content.replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw ProjectFileActions.error("本机模型返回了空译文。") }
        return result
    }

    func unload() {
        idleTask?.cancel()
        idleTask = nil
        guard let worker else { return }
        worker.retiring = true
        if worker.requests == 0, worker.process.isRunning { worker.process.terminate() }
        updateStatus()
    }

    func shutdown() {
        idleTask?.cancel()
        if let worker, worker.process.isRunning { worker.process.terminate() }
    }

    private func acquire(_ model: LocalTranslationModel) async throws -> Worker {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while let previous = worker {
            try Task.checkCancellation()
            if !previous.process.isRunning { worker = nil; break }
            if previous.model == model && !previous.retiring {
                idleTask?.cancel()
                previous.requests += 1
                updateStatus()
                return previous
            }
            if previous.requests > 0 {
                throw ProjectFileActions.error("另一份本机模型正在翻译，完成后即可切换。")
            }
            if !previous.retiring { unload() }
            guard clock.now < deadline else {
                throw ProjectFileActions.error("等待本机模型卸载超时，请重试翻译。")
            }
            try await Task.sleep(for: .milliseconds(80))
        }
        try Task.checkCancellation()
        let runner = try model.validate()
        let port = try Self.availablePort()
        let key = UUID().uuidString + UUID().uuidString
        let alias = "latexdesk-" + UUID().uuidString
        let process = Process()
        process.executableURL = runner
        process.arguments = [
            "-m", model.model.path, "--alias", alias, "--host", "127.0.0.1", "--port", String(port),
            "-c", "8192", "-np", "1", "-t", "2", "--poll", "0", "-ngl", "99",
            "--no-context-shift", "--sleep-idle-seconds", String(max(1, model.idleSeconds)), "--no-webui", "--log-disable"
        ]
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("LLAMA_") }
        environment["LLAMA_API_KEY"] = key
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let next = Worker(model: model, process: process, base: URL(string: "http://127.0.0.1:\(port)")!, key: key, alias: alias)
        process.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                guard let self, self.worker?.process === finished else { return }
                self.worker = nil
                self.updateStatus()
            }
        }
        try process.run()
        next.requests = 1
        worker = next
        updateStatus()
        return next
    }

    private func waitUntilReady(_ worker: Worker, timeout: TimeInterval) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(timeout))
        while !worker.ready && clock.now < deadline {
            try Task.checkCancellation()
            guard worker.process.isRunning else {
                throw ProjectFileActions.error("本机模型启动失败，请检查 GGUF 权重和 llama-server 版本。")
            }
            // Verify the worker's unique alias before sending any document text.
            if let (data, code) = try? await request(worker, route: "v1/models", timeout: 1), code == 200,
               let catalog = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let models = catalog["data"] as? [[String: Any]], models.contains(where: { $0["id"] as? String == worker.alias }),
               let (_, health) = try? await request(worker, route: "health", timeout: 1), health == 200 {
                worker.ready = true
                return
            }
            try await Task.sleep(for: .milliseconds(160))
        }
        guard worker.ready else {
            worker.retiring = true
            throw ProjectFileActions.error("本机模型加载超时，请检查可用内存或换用较小的权重。")
        }
    }

    private func finish(_ worker: Worker) {
        worker.requests -= 1
        guard self.worker === worker else { return }
        guard worker.requests == 0 else { updateStatus(); return }
        if worker.retiring || !worker.ready { unload(); return }
        updateStatus()
        idleTask?.cancel()
        idleTask = Task { [weak self, weak worker] in
            guard let worker else { return }
            try? await Task.sleep(for: .seconds(max(1, worker.model.idleSeconds)))
            guard !Task.isCancelled, let self, self.worker === worker, worker.requests == 0 else { return }
            self.unload()
        }
    }

    private func updateStatus() {
        canUnload = worker.map { $0.requests == 0 && !$0.retiring && $0.ready } ?? false
        guard let worker else { status = "权重未加载"; return }
        if worker.retiring && worker.requests == 0 { status = "正在卸载权重…" }
        else if !worker.ready { status = "正在加载权重…" }
        else if worker.requests > 0 { status = "本机翻译中…" }
        else { status = "权重已加载" }
    }

    private func request(_ worker: Worker, route: String, body: [String: Any]? = nil,
                         timeout: TimeInterval) async throws -> (Data, Int) {
        var request = URLRequest(url: worker.base.appending(path: route), timeoutInterval: timeout)
        request.setValue("Bearer " + worker.key, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = timeout
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration, delegate: TranslationRedirectPolicy(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static func availablePort() throws -> UInt16 {
        let descriptor = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard descriptor >= 0 else { throw ProjectFileActions.error("无法创建本机模型连接。") }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0
            }
        }
        guard result else { throw ProjectFileActions.error("无法分配本机模型端口。") }
        return UInt16(bigEndian: address.sin_port)
    }
}
