import SwiftUI
import UniformTypeIdentifiers

struct TranslationSettings: View {
    private enum Field: Hashable { case endpoint, model, key }
    private enum Status {
        case idle, testing, saved, connected(String), failed(String)
    }

    private struct Draft {
        var service: TranslationService
        var secret = ""
        var removesKey = false

        var endpoint: String { service.endpoint.trimmingCharacters(in: .whitespacesAndNewlines) }
        var model: String { service.model.trimmingCharacters(in: .whitespacesAndNewlines) }
        var keyChange: String? {
            if removesKey { return "" }
            let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        var prepared: TranslationService { TranslationService(api: service.api, endpoint: endpoint, model: model, local: service.local) }
    }

    @Environment(\.interfaceScale) private var scale
    @FocusState private var focused: Field?
    @State private var api = TranslationService.saved.api
    @State private var drafts: [TranslationAPI: Draft] = [:]
    @State private var storedKeyLocation: String?
    @State private var status = Status.idle
    @State private var testTask: Task<Void, Never>?
    @State private var saved = TranslationService.saved
    @ObservedObject private var runtime = LocalTranslation.shared

    private var draft: Draft { drafts[api] ?? Draft(service: TranslationService.profile(for: api)) }
    private var credentialLocation: String { api.rawValue + "|" + draft.endpoint }
    private var hasStoredKey: Bool { storedKeyLocation == credentialLocation }
    private var testing: Bool { if case .testing = status { return true }; return false }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("翻译方式", selection: $api) {
                        ForEach(TranslationAPI.allCases, id: \.self) { provider in
                            Text(provider.title).tag(provider)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: api) { _, _ in
                        focused = nil
                        resetTest()
                    }
                    configuration
                }
                .padding(.horizontal, 22).padding(.vertical, 16)
            }
            .accessibilityIdentifier("translation-configuration")
            DeskRule()
            footer
        }
        .task(id: credentialLocation) {
            let location = credentialLocation
            let service = draft.prepared
            if service.api != .local, !service.endpoint.isEmpty {
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled else { return }
                storedKeyLocation = service.hasStoredKey() ? location : nil
            }
        }
        .onDisappear { testTask?.cancel() }
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(api.title)
                    .font(.system(size: 17 * scale, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(api.detail).font(.system(size: 12 * scale)).foregroundStyle(.secondary)
            }
            if api == .local {
                localConfiguration
            } else {
                remoteConfiguration
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var localConfiguration: some View {
        let model = draft.service.localModel
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    fieldTitle("模型权重")
                    Spacer()
                    Button("选择 GGUF…") { chooseLocalFile(modelFile: true) }.buttonStyle(.link)
                }
                fileLabel(model.model.lastPathComponent, path: model.model.path)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    fieldTitle("推理程序")
                    Spacer()
                    if !model.runnerPath.isEmpty {
                        Button("自动查找") { editLocal { $0.runnerPath = "" } }.buttonStyle(.link)
                    }
                    Button("选择…") { chooseLocalFile(modelFile: false) }.buttonStyle(.link)
                }
                let path = model.runner?.path ?? model.runnerPath
                fileLabel(path.isEmpty ? "未找到 llama-server" : path, path: path)
            }
            Picker("空闲后卸载权重", selection: Binding(get: { model.idleSeconds }, set: { seconds in
                editLocal { $0.idleSeconds = seconds }
            })) {
                Text("30 秒").tag(30)
                Text("1 分钟").tag(60)
                Text("2 分钟").tag(120)
                Text("5 分钟").tag(300)
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Label(runtime.status, systemImage: "memorychip")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("立即卸载") { runtime.unload() }.disabled(!runtime.canUnload)
            }
        }
    }

    private func fileLabel(_ name: String, path: String) -> some View {
        Label(name, systemImage: "doc")
            .font(.system(size: 12 * scale))
            .lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(DeskChrome.tabStrip, in: RoundedRectangle(cornerRadius: DeskChrome.controlRadius))
            .help(path)
            .accessibilityValue(path)
    }

    private var remoteConfiguration: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    fieldTitle("服务地址")
                    Spacer()
                    if draft.endpoint != api.endpoint {
                        Button("恢复默认") { editEndpoint(api.endpoint) }
                            .buttonStyle(.link).font(.system(size: 11 * scale))
                    }
                }
                TextField("https://…", text: Binding(get: { draft.service.endpoint }, set: editEndpoint))
                    .accessibilityLabel("服务地址").accessibilityIdentifier("translation-endpoint")
                    .font(.system(size: 12 * scale, design: .monospaced))
                    .translationField()
                    .focused($focused, equals: .endpoint)
            }
            VStack(alignment: .leading, spacing: 6) {
                fieldTitle("模型名称")
                TextField("输入服务端提供的模型名称", text: Binding(get: { draft.service.model }, set: { model in
                    edit { $0.service.model = model }
                }))
                .accessibilityLabel("模型名称").accessibilityIdentifier("translation-model")
                .translationField()
                .focused($focused, equals: .model)
            }
            keyField
            Text(destinationNote)
                .font(.system(size: 11 * scale)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var keyField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                fieldTitle("API 密钥")
                if hasStoredKey {
                    Label(draft.removesKey ? "保存后移除" : "已存入钥匙串",
                          systemImage: draft.removesKey ? "trash" : "lock")
                        .font(.system(size: 11 * scale)).foregroundStyle(.secondary)
                }
                Spacer()
                if hasStoredKey {
                    Button(draft.removesKey ? "撤销移除" : "移除") {
                        edit { $0.secret = ""; $0.removesKey.toggle() }
                    }.buttonStyle(.link).font(.system(size: 11 * scale))
                }
            }
            SecureField(hasStoredKey && !draft.removesKey ? "输入新密钥以替换现有密钥" : "按服务要求填写",
                        text: Binding(get: { draft.secret }, set: { value in
                            edit { $0.secret = value; $0.removesKey = false }
                        }))
                .accessibilityLabel("API 密钥").accessibilityIdentifier("translation-api-key")
                .translationField()
                .focused($focused, equals: .key)

        }
    }

    private var destinationNote: String {
        guard let host = URL(string: draft.endpoint)?.host(), !host.isEmpty else {
            return "选中文字会发送到所填地址。"
        }
        let loopback = ["localhost", "127.0.0.1", "::1", "[::1]"]
        if loopback.contains(host.lowercased()) { return "选中文字会发送到本机服务。密钥存放在 macOS 钥匙串。" }
        return "选中文字会发送到 \(host)。密钥存放在 macOS 钥匙串。"
    }

    private func fieldTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 12 * scale, weight: .semibold)).accessibilityHidden(true)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if case .saved = status {
                Label("已保存", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
            if case .connected(let sample) = status {
                Label("连接成功", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    .accessibilityIdentifier("translation-test-connected")
                Text(verbatim: sample).font(.system(size: 11 * scale)).foregroundStyle(.secondary)
                    .lineLimit(2).help(sample).textSelection(.enabled)
            }
            if case .failed(let message) = status {
                Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    .font(.system(size: 12 * scale)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("translation-test-error")
            }
            HStack(spacing: 9) {
                if testing { ProgressView().controlSize(.small).accessibilityLabel("正在测试连接") }
                Button(testing ? "停止测试" : "测试连接") {
                    if testing { resetTest() } else { testConnection() }
                }
                .help("发送一条固定示例，检查这份配置")
                .accessibilityIdentifier("translation-test")
                Spacer()
                if draft.prepared != saved || draft.keyChange != nil {
                    Button("还原") { revert() }
                }
                Button { save() } label: {
                    Text("保存").fontWeight(.semibold)
                        .padding(.horizontal, 17).padding(.vertical, 6)
                        .foregroundStyle(DeskChrome.canvas)
                        .background(Color.primary, in: RoundedRectangle(cornerRadius: DeskChrome.controlRadius))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction).accessibilityIdentifier("translation-save")
            }.controlSize(.large)
        }
        .padding(.horizontal, 20).padding(.vertical, 13)
    }

    private func edit(_ update: (inout Draft) -> Void) {
        resetTest()
        var edited = draft
        update(&edited)
        drafts[api] = edited
    }

    private func editLocal(_ update: (inout LocalTranslationModel) -> Void) {
        edit {
            var model = $0.service.localModel
            update(&model)
            $0.service.local = model
        }
    }

    private func chooseLocalFile(modelFile: Bool) {
        let panel = NSOpenPanel()
        panel.title = modelFile ? "选择 GGUF 权重" : "选择 llama-server"
        panel.directoryURL = modelFile ? draft.service.localModel.model.deletingLastPathComponent()
            : draft.service.localModel.runner?.deletingLastPathComponent()
        panel.resolvesAliases = true
        if modelFile, let type = UTType(filenameExtension: "gguf") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        editLocal {
            if modelFile { $0.modelPath = url.path }
            else { $0.runnerPath = url.path }
        }
    }

    private func revert() {
        resetTest()
        drafts.removeAll()
        api = saved.api
        focused = nil
    }

    private func editEndpoint(_ endpoint: String) {
        edit {
            if endpoint.trimmingCharacters(in: .whitespacesAndNewlines) != $0.endpoint {
                $0.secret = ""
                $0.removesKey = false
            }
            $0.service.endpoint = endpoint
        }
    }

    private func resetTest() {
        testTask?.cancel()
        testTask = nil
        status = .idle
    }

    private func testConnection() {
        resetTest()
        let snapshot = draft
        let service = snapshot.prepared
        do {
            if service.api == .local { _ = try service.localModel.validate() }
            else { _ = try service.url }
        }
        catch { status = .failed(error.localizedDescription); return }
        status = .testing
        testTask = Task {
            do {
                let reply = try await service.translate("The experimental results are reproducible.", key: snapshot.keyChange, timeout: 15)
                guard !Task.isCancelled else { return }
                status = .connected(reply)
            } catch {
                guard !Task.isCancelled else { return }
                status = .failed(error.localizedDescription)
            }
            testTask = nil
        }
    }

    private func save() {
        resetTest()
        let snapshot = draft
        do {
            try snapshot.prepared.save(key: snapshot.keyChange)
            saved = snapshot.prepared
            drafts[api] = Draft(service: saved)
            storedKeyLocation = api != .local && saved.hasStoredKey() ? credentialLocation : nil
            status = .saved
        } catch { status = .failed(error.localizedDescription) }
    }
}

private extension View {
    func translationField() -> some View {
        textFieldStyle(.roundedBorder).controlSize(.large)
    }
}

private extension TranslationAPI {
    var title: String { self == .claude ? "Anthropic" : rawValue }

    var detail: String {
        switch self {
        case .local: "在本机翻译选区。首次请求自动加载权重，空闲后释放内存。"
        case .chat: "连接 OpenAI 或其他兼容 Chat Completions 的服务。"
        case .claude: "通过 Anthropic Messages API 翻译。"
        case .ollama: "填入已在 Ollama 中安装的模型名称。"
        }
    }
}
