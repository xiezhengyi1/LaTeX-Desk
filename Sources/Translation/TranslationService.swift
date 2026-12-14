import Foundation
import Security

enum TranslationAPI: String, Codable, CaseIterable {
    case local = "本机模型", chat = "OpenAI 兼容", claude = "Anthropic Messages", ollama = "Ollama"
    var endpoint: String {
        switch self {
        case .local: return ""
        case .chat: return "https://api.openai.com/v1/chat/completions"
        case .claude: return "https://api.anthropic.com/v1/messages"
        case .ollama: return "http://localhost:11434/api/chat"
        }
    }
}

struct TranslationService: Codable, Equatable {
    private static let preferenceKey = "translation.service"
    var api = TranslationAPI.local
    var endpoint = ""
    var model = ""
    var local: LocalTranslationModel?

    var localModel: LocalTranslationModel { local ?? LocalTranslationModel() }
    static var saved: Self {
        load(preferenceKey) ?? Self()
    }
    static func profile(for api: TranslationAPI) -> Self {
        let active = saved
        if active.api == api { return active }
        return load(profileKey(api)) ?? Self(api: api, endpoint: api.endpoint)
    }
    private static func profileKey(_ api: TranslationAPI) -> String { preferenceKey + "." + api.rawValue }
    private static func load(_ key: String) -> Self? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
    var url: URL {
        get throws {
            guard let u = URL(string: endpoint), let scheme = u.scheme?.lowercased(), ["http","https"].contains(scheme),
                  u.host?.isEmpty == false, u.user == nil, u.password == nil, u.fragment == nil, u.query == nil else {
                throw ProjectFileActions.error("请输入完整的 HTTP 或 HTTPS 接口地址。")
            }
            guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ProjectFileActions.error("请填写服务端使用的模型名称。")
            }
            return u
        }
    }
    private var keyQuery: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"LaTeX Desk Translation",
         kSecAttrAccount as String:api.rawValue + "|" + endpoint]
    }
    func hasStoredKey() -> Bool {
        SecItemCopyMatching(keyQuery as CFDictionary, nil) == errSecSuccess
    }
    func key() throws -> String {
        var q = keyQuery
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let code = SecItemCopyMatching(q as CFDictionary, &item)
        if code == errSecItemNotFound { return "" }
        try check(code)
        return (item as? Data).flatMap { String(data:$0, encoding:.utf8) } ?? ""
    }
    private func check(_ code: OSStatus) throws {
        if code != errSecSuccess { throw NSError(domain:NSOSStatusErrorDomain, code:Int(code)) }
    }
    @MainActor func save(key: String?) throws {
        if api == .local { _ = try localModel.validate() }
        else { _ = try url }
        let previous = Self.saved
        let data = try JSONEncoder().encode(self)
        if api != .local, let key {
            let data = Data(key.utf8), query = keyQuery as CFDictionary
            if key.isEmpty {
                let code = SecItemDelete(query)
                if code != errSecItemNotFound { try check(code) }
            } else {
                let attrs = [kSecValueData as String:data]
                let code = SecItemUpdate(query, attrs as CFDictionary)
                if code == errSecItemNotFound {
                    try check(SecItemAdd(keyQuery.merging(attrs) { _, v in v } as CFDictionary,nil))
                } else { try check(code) }
            }
        }
        let defaults = UserDefaults.standard
        if previous.api != api {
            defaults.set(try JSONEncoder().encode(previous), forKey: Self.profileKey(previous.api))
        }
        defaults.set(data, forKey: Self.preferenceKey)
        if previous.api == .local, api != .local || previous.localModel != localModel { LocalTranslation.shared.unload() }
    }
    func translate(_ text: String, key: String? = nil, timeout: TimeInterval? = nil,
                   progress: @MainActor (String, Int, Int) -> Void = { _, _, _ in }) async throws -> String {
        try Task.checkCancellation()
        let key = api == .local ? "" : try key ?? self.key()
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = TranslationTarget(source: source)
        let parts = TranslationPassage.split(source, byteLimit: api == .local ? 2000 : 4000)
        let deadline = timeout ?? 60
        var output = ""
        await progress(output, 0, parts.count)
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            do {
                let translated: String
                if api == .local {
                    translated = try await LocalTranslation.shared.translate(part.text, to: target, with: localModel, timeout: deadline)
                } else {
                    translated = try await translateRemote(part.text, to: target, key: key, timeout: deadline)
                }
                try Task.checkCancellation()
                if index > 0 {
                    let separator = parts[index - 1].separator
                    output += separator.isEmpty && target == .english ? " " : separator
                }
                output += translated
                await progress(output, index + 1, parts.count)
            } catch {
                try Task.checkCancellation()
                let prefix = parts.count > 1 ? "第 \(index + 1) / \(parts.count) 段。" : ""
                let notice = (error as? URLError)?.code == .timedOut
                    ? "翻译服务响应超时。" : error.localizedDescription
                throw ProjectFileActions.error(prefix + notice)
            }
        }
        return output
    }

    private func translateRemote(_ text: String, to target: TranslationTarget, key: String,
                                 timeout: TimeInterval) async throws -> String {
        var request = URLRequest(url:try url)
        request.timeoutInterval = timeout
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField:"Content-Type")
        let instruction = "Translate the user's passage into \(target.rawValue). Preserve formatting, equations, citations and technical terms. Return only the translation."
        var body: [String:Any]
        switch api {
        case .local: preconditionFailure("Local translations use the managed worker.")
        case .chat, .ollama:
            body = ["model":model,"messages":[["role":"system","content":instruction],["role":"user","content":text]],"stream":false]
            if !key.isEmpty { request.setValue("Bearer "+key, forHTTPHeaderField:"Authorization") }
        case .claude:
            request.setValue(key, forHTTPHeaderField:"x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField:"anthropic-version")
            body = ["model":model,"max_tokens":8192,"system":instruction,"messages":[["role":"user","content":text]]]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject:body)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: configuration, delegate:TranslationRedirectPolicy(), delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for:request)
        guard let code = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            throw ProjectFileActions.error("服务返回 HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)，请检查地址、模型、密钥和配额。")
        }
        let reply = try JSONSerialization.jsonObject(with:data) as? [String:Any]
        var value: String?
        switch api {
        case .local: break
        case .chat:
            let choice = (reply?["choices"] as? [[String:Any]])?.first
            try checkOutputLimit(choice?["finish_reason"], limit: "length")
            value = (choice?["message"] as? [String:Any])?["content"] as? String
        case .ollama:
            try checkOutputLimit(reply?["done_reason"], limit: "length")
            value = (reply?["message"] as? [String:Any])?["content"] as? String
        case .claude:
            try checkOutputLimit(reply?["stop_reason"], limit: "max_tokens")
            value = (reply?["content"] as? [[String:Any]])?.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator:"\n")
        }
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            throw ProjectFileActions.error("响应中没有译文，请核对接口协议。")
        }
        return value
    }

    private func checkOutputLimit(_ reason: Any?, limit: String) throws {
        if reason as? String == limit {
            throw ProjectFileActions.error("译文达到模型的输出限制，请缩短选区后重试。")
        }
    }
}

final class TranslationRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }
}
