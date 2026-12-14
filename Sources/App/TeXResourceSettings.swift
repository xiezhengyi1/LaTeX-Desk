import SwiftUI

@MainActor
private final class TeXDownload: ObservableObject {
    static let shared = TeXDownload()
    @Published var installed = TeXResources.installed
    @Published var fraction: Double? = 0
    @Published var failure: String?
    @Published var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        installed = TeXResources.installed
        guard installed == nil else { return }
        failure = nil
        fraction = 0
        task = Task {
            defer {
                task = nil
                installed = TeXResources.installed
            }
            do {
                try await TeXResources.download { value in
                    Task { @MainActor in TeXDownload.shared.fraction = value }
                }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    func remove() {
        guard installed == TeXResources.archive else { return }
        do {
            try FileManager.default.trashItem(at: TeXResources.archive, resultingItemURL: nil)
            installed = TeXResources.installed
        } catch { failure = error.localizedDescription }
    }
}

struct TeXResourceSettings: View {
    @ObservedObject private var download = TeXDownload.shared
    @State private var confirmRemove = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("TeX 字体与宏包", systemImage: "shippingbox").fontWeight(.semibold)
            if let file = download.installed {
                Text("完整离线资源已就绪 · v33")
                HStack {
                    Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    if file == TeXResources.archive {
                        Button("移除离线包…") { confirmRemove = true }
                            .confirmationDialog("将完整离线包移到废纸篓？", isPresented: $confirmRemove) {
                                Button("移到废纸篓", role: .destructive) { download.remove() }
                            } message: {
                                Text("下次编译会按需下载缺少的资源，已有按需缓存将保留。")
                            }
                    }
                }
            } else {
                Text("编译时按需下载并缓存。首次编译需要联网，已缓存的资源可离线使用。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let task = download.task {
                    HStack {
                        if let value = download.fraction {
                            ProgressView(value: value)
                            Text(value, format: .percent).monospacedDigit()
                        } else {
                            Text("正在校验 SHA-256…")
                            Spacer()
                        }
                        Button("取消") { task.cancel() }
                    }
                } else {
                    Button("下载完整离线资源包（约 1.5 GB）") { download.start() }
                }
            }
            if let message = download.failure { Text(message).foregroundStyle(.red).textSelection(.enabled) }
        }
        .onAppear { download.installed = TeXResources.installed }
    }
}
