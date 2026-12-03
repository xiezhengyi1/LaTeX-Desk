import Foundation
import Security

enum TranslationAPI: String, Codable, CaseIterable {
    case hy = "Hy Translator", chat = "OpenAI 兼容", claude = "Anthropic Messages", ollama = "Ollama"
    var endpoint: String {
        switch self {
        case .hy: return "http://127.0.0.1:17865/api/translate"
        case .chat: return "https://api.openai.com/v1/chat/completions"
        case .claude: return "https://api.anthropic.com/v1/messages"
        case .ollama: return "http://localhost:11434/api/chat"
        }
    }
}

struct TranslationService: Codable, Equatable {
    var api = TranslationAPI.hy
    var endpoint = TranslationAPI.hy.endpoint
    var model = ""
    static var saved: Self {
        UserDefaults.standard.data(forKey: "translation.service").flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }
    var url: URL {
        get throws {
            guard let u = URL(string: endpoint), let scheme = u.scheme?.lowercased(), ["http","https"].contains(scheme),
                  u.host?.isEmpty == false, u.user == nil, u.password == nil, u.fragment == nil, u.query == nil else {
                throw ProjectFileActions.error("请输入完整的 HTTP 或 HTTPS 接口地址。")
            }
            guard api == .hy || !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ProjectFileActions.error("请填写服务端使用的模型名称。")
            }
            return u
        }
    }
    private var keyQuery: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"LaTeX Desk Translation",
         kSecAttrAccount as String:api.rawValue + "|" + endpoint]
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
    func save(key: String?) throws {
        _ = try url
        if let key {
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
        UserDefaults.standard.set(try JSONEncoder().encode(self), forKey:"translation.service")
    }
    func translate(_ text: String, key: String) async throws -> String {
        var request = URLRequest(url:try url)
        request.timeoutInterval = 300
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField:"Content-Type")
        let instruction = "Translate the user's passage into Simplified Chinese. If it is already Chinese, translate it into English. Preserve equations, citations and technical terms. Return only the translation."
        var body: [String:Any]
        switch api {
        case .hy:
            var token = key
            if token.isEmpty && endpoint == TranslationAPI.hy.endpoint {
                let file = URL.applicationSupportDirectory.appending(path:"HyTranslator/data/api-token")
                token = (try? String(contentsOf:file, encoding:.utf8))?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            }
            if !token.isEmpty { request.setValue(token, forHTTPHeaderField:"X-Hy-Token") }
            body = ["text":text,"direction":"auto","style":"technical"]
        case .chat, .ollama:
            body = ["model":model,"messages":[["role":"system","content":instruction],["role":"user","content":text]],"stream":false]
            if !key.isEmpty { request.setValue("Bearer "+key, forHTTPHeaderField:"Authorization") }
        case .claude:
            request.setValue(key, forHTTPHeaderField:"x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField:"anthropic-version")
            body = ["model":model,"max_tokens":8192,"system":instruction,"messages":[["role":"user","content":text]]]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject:body)
        let session = URLSession(configuration:.ephemeral, delegate:TranslationRedirectPolicy(), delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for:request)
        guard let code = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            throw ProjectFileActions.error("服务返回 HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)，请检查地址、模型、密钥和配额。")
        }
        let reply = try JSONSerialization.jsonObject(with:data) as? [String:Any]
        var value: String?
        switch api {
        case .hy: value = reply?["translation"] as? String
        case .chat: value = (((reply?["choices"] as? [[String:Any]])?.first?["message"]) as? [String:Any])?["content"] as? String
        case .ollama: value = (reply?["message"] as? [String:Any])?["content"] as? String
        case .claude: value = (reply?["content"] as? [[String:Any]])?.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator:"\n")
        }
        guard let value, !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw ProjectFileActions.error("响应中没有译文，请核对接口协议。") }
        return value
    }
}

private final class TranslationRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }
}
