import Foundation

struct BuildDiagnostic: Identifiable, Sendable {
    enum Level: String, Sendable { case error, warning }

    let id = UUID()
    let level: Level
    let message: String
    let source: URL?
    let line: Int?
    var context: String? = nil
}

struct BuildResult: Sendable {
    var previewIndex: PreviewIndex? = nil
    let pdf: URL?
    let log: String
    let diagnostics: [BuildDiagnostic]
}

enum TeXCompiler {
    static var bundledExecutable: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("bin/tectonic")
    }

    static func compile(main: URL, output: URL, control: BuildControl = BuildControl()) throws -> BuildResult {
        guard let engine = bundledExecutable,
              FileManager.default.isExecutableFile(atPath: engine.path) else {
            throw CocoaError(.executableNotLoadable, userInfo: [
                NSLocalizedDescriptionKey: "应用内找不到 Tectonic 编译器，请重新构建此应用。"
            ])
        }

        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let logURL = output.appendingPathComponent("build-output.txt")
        try Data().write(to: logURL)
        let logHandle = try FileHandle(forWritingTo: logURL)
        defer { try? logHandle.close() }

        let process = Process()
        process.executableURL = engine
        process.currentDirectoryURL = main.deletingLastPathComponent()
        var arguments = ["--synctex", "--untrusted", "--color", "never", "--keep-logs", "--outdir", output.path,
                         "./" + main.lastPathComponent]
        if let bundle = Bundle.main.url(forResource: "texlive", withExtension: "zip") {
            arguments.insert(contentsOf: ["--bundle", bundle.path], at: 0)
        } else if Bundle.main.object(forInfoDictionaryKey: "LaTeXDeskUseTeXCache") as? Bool == true {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            if let bundle = support?.appendingPathComponent("LaTeX Desk/TeX/texlive.zip"),
               FileManager.default.isReadableFile(atPath: bundle.path) {
                arguments.insert(contentsOf: ["--bundle", bundle.path], at: 0)
            }
        } else {
            throw ProjectFileActions.error("安装包缺少离线 TeX 资源，请重新安装。")
        }
        process.arguments = arguments
        process.standardOutput = logHandle
        process.standardError = logHandle
        try control.start(process)
        process.waitUntilExit()
        if control.wasCancelled { throw CancellationError() }

        let log = String(decoding: try Data(contentsOf: logURL), as: UTF8.self)
        let stem = output.appendingPathComponent(main.deletingPathExtension().lastPathComponent)
        let pdf = stem.appendingPathExtension("pdf")
        let transcript = (try? String(contentsOf: stem.appendingPathExtension("log"), encoding: .utf8)) ?? log
        let succeeded = process.terminationStatus == 0 && FileManager.default.fileExists(atPath: pdf.path)
        var issues = diagnostics(from: log, transcript: transcript, main: main)
        if !succeeded && !issues.contains(where: { $0.level == .error }) {
            issues.append(BuildDiagnostic(
                level: .error,
                message: "编译未生成 PDF（退出状态 \(process.terminationStatus)）。",
                source: nil,
                line: nil
            ))
        }
        return BuildResult(pdf: succeeded ? pdf : nil, log: log, diagnostics: issues)
    }

    private static func diagnostics(from log: String, transcript: String, main: URL) -> [BuildDiagnostic] {
        let location = try! NSRegularExpression(pattern: #"^(.+?):(\d+)(?::\d+)?:\s*(.+)$"#)
        var seen = Set<String>()
        let issues: [BuildDiagnostic] = log.split(whereSeparator: \.isNewline).compactMap { rawLine in
            let text = String(rawLine)
            guard seen.insert(text).inserted else { return nil }
            let level: BuildDiagnostic.Level
            if text.hasPrefix("error: ") {
                level = .error
            } else if text.hasPrefix("warning: "), !text.hasPrefix("warning: warnings were issued") {
                level = .warning
            } else {
                return nil
            }
            let body = String(text.dropFirst(level.rawValue.count + 2))
            if body == "something bad happened inside XeTeX; its output follows:" ||
                body == "the XeTeX engine had an unrecoverable error" { return nil }
            if level == .error, body.contains("File ended while scanning"),
               let (source, line) = DiagnosticLocation.unfinishedArgument(transcript, main: main) {
                return BuildDiagnostic(level: level, message: "参数未闭合。请检查这一行开始的花括号。", source: source, line: line,
                                       context: body)
            }
            if level == .error, body.contains("Emergency stop"), log.contains("no legal \\end found"),
               let line = DiagnosticLocation.lastContentLine(in: main) {
                return BuildDiagnostic(level: level, message: "读到文件末尾时，LaTeX 文档仍未结束。请检查 \\end{document} 和未闭合的环境。",
                                       source: main, line: line, context: body)
            }
            let nsBody = body as NSString
            guard let match = location.firstMatch(in: body, range: NSRange(location: 0, length: nsBody.length)) else {
                return BuildDiagnostic(level: level, message: body, source: nil, line: nil)
            }
            let file = nsBody.substring(with: match.range(at: 1))
            let line = Int(nsBody.substring(with: match.range(at: 2)))
            let message = nsBody.substring(with: match.range(at: 3))
            let resolved = DiagnosticLocation.source(named: file, relativeTo: main)
            var detail = message
            if message.localizedCaseInsensitiveContains("Package svg Error"), message.contains("is missing"),
               let line, let source = try? SourceFile(url: resolved) {
                let lines = source.text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
                if lines.indices.contains(line - 1),
                   let pattern = try? NSRegularExpression(pattern: #"\\includesvg\s*(?:\[[^\]]*\]\s*)?\{([^{}]+)\}"#),
                   let match = pattern.firstMatch(in: lines[line - 1], range: NSRange(location: 0, length: (lines[line - 1] as NSString).length)) {
                    var figure = (lines[line - 1] as NSString).substring(with: match.range(at: 1))
                    if (figure as NSString).pathExtension.isEmpty { figure += ".svg" }
                    detail = "无法使用 \(figure) 的转换文件。请用 Inkscape 预生成 svg 宏包所需的 PDF 和文字文件。\n" + message
                }
            }
            return BuildDiagnostic(level: level, message: detail, source: resolved.resolvingSymlinksInPath().standardizedFileURL, line: line)
        }
        return issues.filter { $0.level == .error } + issues.filter { $0.level == .warning }
    }
}
