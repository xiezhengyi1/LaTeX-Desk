import SwiftUI

@MainActor
enum RecentProjects {
    private static let key = "workspace.recentProjectPaths"
    private static var savedPaths: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func record(_ url: URL) {
        let path = url.standardizedFileURL.path
        let paths = [path] + savedPaths.filter { $0 != path }
        UserDefaults.standard.set(Array(paths.prefix(12)), forKey: key)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    static func available() -> [URL] {
        let saved = savedPaths.map { URL(fileURLWithPath: $0) }
        let urls = saved + NSDocumentController.shared.recentDocumentURLs
        var seen = Set<URL>()
        var projects: [URL] = []
        for url in urls {
            guard url.isFileURL,
                  let directory = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory,
                  directory || url.pathExtension.lowercased() == "tex" || MarkdownFile.supports(url) else { continue }
            let project = URL(fileURLWithPath: url.resolvingSymlinksInPath().standardizedFileURL.path, isDirectory: directory)
            if seen.insert(project).inserted { projects.append(project) }
            if projects.count == 5 { break }
        }
        return projects
    }
}

struct WelcomeView: View {
    let choosing: Bool
    let opening: Bool
    let departing: Bool
    let openFolder: () -> Void
    let enterWriting: () -> Void
    let enterReading: () -> Void
    let openProject: (URL) -> Void

    @Environment(\.interfaceScale) private var interfaceScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var recentProjects: [URL] = []

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 24) {
                    Button(action: openFolder) {
                        VStack(spacing: 20) {
                            LaTeXWordmark(preparing: !reduceMotion && (choosing || opening),
                                         departing: !reduceMotion && departing, windowSize: geometry.size)
                                .animation(reduceMotion ? nil : (departing ? LaTeXWordmark.flight : .smooth(duration: 0.20)),
                                           value: choosing || opening)

                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(WelcomePressStyle())
                    .accessibilityLabel("打开项目文件夹")
                    .accessibilityIdentifier("open-project-wordmark")
                    .help("打开项目文件夹（⌘O）")

                    HStack(spacing:14) {
                        Button(action:enterWriting) { Label("写稿",systemImage:"square.and.pencil").frame(minWidth:80) }
                        Button(action:enterReading) { Label("阅读",systemImage:"book").frame(minWidth:80) }
                    }.controlSize(.large).opacity(departing ? 0 : 1)
                    if !recentProjects.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("最近项目")
                                .font(.system(size: 11 * interfaceScale, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.bottom, 4)
                            ForEach(recentProjects, id: \.self) { project in
                                Button { openProject(project) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: project.hasDirectoryPath ? "folder" : "doc.text")
                                            .foregroundStyle(.secondary)
                                        Text(project.lastPathComponent)
                                            .lineLimit(1).truncationMode(.middle).layoutPriority(1)
                                        Spacer(minLength: 4)
                                        Text((project.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                            .font(.system(size: 11 * interfaceScale))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                    .padding(.vertical, 5 * interfaceScale)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(WelcomePressStyle())
                                .help(project.path)
                                .accessibilityIdentifier("recent-project")
                            }
                        }
                        .frame(maxWidth: 480)
                        .opacity(departing ? 0 : 1)
                    }
                }
                .frame(maxWidth: 800)
                .padding(.horizontal, 46)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(departing ? 0 : 1))
        .onAppear(perform: refreshRecents)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshRecents()
        }
    }

    private func refreshRecents() {
        recentProjects = RecentProjects.available()
    }
}

private struct WelcomePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
