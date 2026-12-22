import Foundation
import CryptoKit

enum TeXResources {
    static let folder = URL.applicationSupportDirectory.appending(path: "LaTeX Desk/TeX")
    static let name = "texlive-v33.zip"
    static let archive = folder.appendingPathComponent(name)
    static var release: URL {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.5.62"
        return URL(string: "https://github.com/xiezhengyi1/LaTeX-Desk/releases/download/v\(version)/")!
    }

    // Older local builds kept an unversioned archive here. Never overwrite it.
    static var installed: URL? {
        [archive, folder.appendingPathComponent("texlive.zip")].first {
            guard let info = try? $0.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) else { return false }
            return info.isRegularFile == true && (info.fileSize ?? 0) > 0 && FileManager.default.isReadableFile(atPath: $0.path)
        }
    }

    static func checkResponse(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https" else { throw URLError(.badServerResponse) }
    }

    static func checksum() async throws -> String {
        let data: Data
        if let file = Bundle.main.url(forResource: "texlive-v33", withExtension: "sha256") {
            data = try Data(contentsOf: file)
        } else {
            // Local builds can also be made without downloading the release assets.
            let (bytes, response) = try await URLSession.shared.data(from: release.appendingPathComponent("SHA256SUMS.txt"))
            try checkResponse(response)
            data = bytes
        }
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.count == 2, fields[1] == name, fields[0].count == 64, fields[0].allSatisfy(\.isHexDigit) {
                return fields[0].lowercased()
            }
        }
        throw ProjectFileActions.error("无法读取离线资源校验码。")
    }

    static func verify(_ file: URL, expected: String) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var sha = SHA256()
        while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            sha.update(data: data)
        }
        guard sha.finalize().map({ String(format: "%02x", $0) }).joined() == expected else {
            throw ProjectFileActions.error("离线资源校验失败，请重新下载。")
        }
    }

    static func download(progress: @escaping @Sendable (Double?) -> Void) async throws {
        let expected = try await checksum()
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let stage = folder.appendingPathComponent(UUID().uuidString + ".part")
        defer { try? manager.removeItem(at: stage) }
        let (events, completion) = AsyncThrowingStream<Void, Error>.makeStream()
        let request = session.downloadTask(with: release.appendingPathComponent(name)) { temp, response, error in
            // URLSession owns the temporary file only until this closure returns.
            // Hand the file to the verifier on the same volume as the final archive.
            do {
                if let error { throw error }
                guard let temp, let response else { throw URLError(.badServerResponse) }
                try checkResponse(response)
                try FileManager.default.moveItem(at: temp, to: stage)
                completion.finish()
            } catch { completion.finish(throwing: error) }
        }
        let reporter = Task {
            while !Task.isCancelled {
                let total = request.countOfBytesExpectedToReceive
                if total > 0 { progress(Double(request.countOfBytesReceived) / Double(total)) }
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { reporter.cancel() }
        request.resume()
        try await withTaskCancellationHandler {
            for try await _ in events {}
        } onCancel: { request.cancel() }
        reporter.cancel()
        _ = await reporter.result
        try Task.checkCancellation()
        progress(nil)
        try verify(stage, expected: expected)
        try Task.checkCancellation()
        try manager.moveItem(at: stage, to: archive)
    }
}
