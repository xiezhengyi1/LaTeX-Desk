import SwiftUI
import PDFKit
import UniformTypeIdentifiers

struct Paper: Codable, Identifiable {
    var id = UUID()
    var title: String
    var category = "研究论文"
    var progress = "未读"
    var favorite = false
    var bookmarks = [Int]()
    var page = 0
}

@MainActor
final class ReadingLibrary: ObservableObject {
    let directory: URL
    @Published private(set) var papers = [Paper]()
    @Published private(set) var current: UUID?
    @Published var document: PDFDocument?
    @Published var issue = ""
    @Published var page = 0
    @Published private(set) var annotationRevision = 0
    weak var view: PDFView?
    let translation = Translation()
    private var catalogReadable = true
    init(directory: URL = URL.applicationSupportDirectory.appending(path:"LaTeXDesk/Library")) {
        self.directory = directory
        do {
            try FileManager.default.createDirectory(at:directory, withIntermediateDirectories:true)
            let catalog = directory.appending(path:"catalog.json")
            if FileManager.default.fileExists(atPath:catalog.path) {
                papers = try JSONDecoder().decode([Paper].self, from:Data(contentsOf:catalog))
            }
            if let item = papers.first(where:{$0.id.uuidString == UserDefaults.standard.string(forKey:"reader.lastPaper")}) { open(item) }
        } catch { issue = error.localizedDescription; catalogReadable = false }
    }
    var paper: Paper? { papers.first { $0.id == current } }
    func file(_ id: UUID) -> URL { directory.appending(path:id.uuidString+".pdf") }
    private func persist(_ items:[Paper]) throws {
        guard catalogReadable else { throw ProjectFileActions.error("文献目录无法读取。") }
        try JSONEncoder().encode(items).write(to:directory.appending(path:"catalog.json"),options:.atomic)
        papers = items
    }
    func update(_ edit:(inout Paper)->Void) {
        guard let index = papers.firstIndex(where:{$0.id == current}) else { return }
        var items = papers
        edit(&items[index])
        do { try persist(items) } catch { issue = error.localizedDescription }
    }
    func open(_ item:Paper) {
        guard let doc = PDFDocument(url:file(item.id)), !doc.isLocked else { issue = "无法打开这份 PDF。"; return }
        translation.input = ""; UserDefaults.standard.set(item.id.uuidString,forKey:"reader.lastPaper"); current = item.id; page = item.page; document = doc
    }
    func add(_ url:URL) throws {
        let item = Paper(title:url.deletingPathExtension().lastPathComponent)
        guard let doc = PDFDocument(url:url), !doc.isLocked, doc.pageCount > 0 else { throw ProjectFileActions.error("无法导入 \(url.lastPathComponent)，请检查文件或先解锁。") }
        try FileManager.default.copyItem(at:url,to:file(item.id))
        do { try persist(papers+[item]) } catch {try? FileManager.default.removeItem(at:file(item.id)); throw error}
        open(item)
    }
    func choose() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.pdf]; p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for url in p.urls { do { try add(url) } catch { issue = error.localizedDescription; return } }
    }
    func go(_ n:Int) { if let p = document?.page(at:n) { view?.go(to:p) } }
    func saveAnnotations() throws {
        guard let current, let doc = document, let bytes = doc.dataRepresentation() else { throw ProjectFileActions.error("无法保存 PDF。") }
        try bytes.write(to:file(current),options:.atomic)
        annotationRevision += 1
    }
    func annotate(note:String?) {
        guard let doc = document, let currentPage = view?.currentPage, doc.allowsCommenting else { issue = "此 PDF 不允许批注。"; return }
        var changes = [(PDFPage,PDFAnnotation)]()
        if let note {
            let selection = view?.currentSelection
            let p = selection?.pages.first ?? currentPage
            let r = selection?.bounds(for:p) ?? view!.convert(view!.visibleRect,to:p).intersection(p.bounds(for:.cropBox))
            let pageBounds = p.bounds(for:.cropBox)
            let bounds = CGRect(x:max(pageBounds.minX,min(r.minX,pageBounds.maxX-22)),y:max(pageBounds.minY,min(r.maxY-22,pageBounds.maxY-22)),width:22,height:22)
            let a = PDFAnnotation(bounds:bounds,forType:.text,withProperties:nil); a.contents = note
            changes.append((p,a))
        } else {
            for line in view?.currentSelection?.selectionsByLine() ?? [] {
                for p in line.pages {
                    let a = PDFAnnotation(bounds:line.bounds(for:p),forType:.highlight,withProperties:nil)
                    a.color = NSColor.systemYellow.withAlphaComponent(0.45); changes.append((p,a))
                }
            }
        }
        guard !changes.isEmpty else { issue = "请先在 PDF 中选择要高亮的文字。"; return }
        for (p,a) in changes { p.addAnnotation(a) }
        do { try saveAnnotations() } catch { for (p,a) in changes {p.removeAnnotation(a)}; issue = error.localizedDescription }
        view?.needsDisplay = true
    }
    func revise(_ annotation:PDFAnnotation, note:String?) {
        guard let p=annotation.page, p.document===document, document?.allowsCommenting==true else {return}
        let old=annotation.contents
        if let note {annotation.contents=note} else {p.removeAnnotation(annotation)}
        do {try saveAnnotations()} catch {
            if note != nil {annotation.contents=old} else {p.addAnnotation(annotation)}
            issue=error.localizedDescription
        }
        view?.needsDisplay=true
    }
    func export() {
        guard let current, let paper else { return }
        let p = NSSavePanel(); p.allowedContentTypes = [.pdf]; p.nameFieldStringValue = paper.title+".pdf"
        if p.runModal() == .OK, let dest = p.url {
            do { try Data(contentsOf:file(current)).write(to:dest,options:.atomic) } catch { issue = error.localizedDescription }
        }
    }
    func translate(_ text:String?) {
        guard let text, !text.isEmpty else {issue = "请先选择 PDF 文字。";return}
        translation.input = text; translation.translate()
    }
}

private final class ReadingPDF: PDFView, DeskSelectionTranslating {
    weak var library: ReadingLibrary?
    @objc func translateDeskSelection(_ sender:Any?) { library?.translate(currentSelection?.string) }
}
private struct ReaderCanvas: NSViewRepresentable {
    let library: ReadingLibrary
    let document: PDFDocument?
    func makeNSView(context:Context)->ReadingPDF {
        let view = ReadingPDF(); view.autoScales = true; view.displayMode = .singlePageContinuous
        view.library = library; library.view = view; return view
    }
    func updateNSView(_ view:ReadingPDF,context:Context) {
        guard view.document !== document else { return }
        let n = library.paper?.page ?? 0
        view.document = document
        if let p = document?.page(at:n) {view.go(to:p)}
    }
}

struct ReadingDesk: View {
    @ObservedObject var library: ReadingLibrary
    @State private var filter = "全部"
    @State private var query = ""
    @State private var note = ""
    @State private var addingNote = false
    @State private var editingNote: PDFAnnotation?
    private let progress = ["未读","在读","已读"]
    private let types = ["研究论文","综述","标准与规范","技术报告","书籍","其他"]
    private var filtered:[Paper] {
        library.papers.filter { p in
            (query.isEmpty || p.title.localizedCaseInsensitiveContains(query)) &&
            (filter=="全部" || (filter=="收藏" && p.favorite) || p.category==filter || p.progress==filter)
        }
    }
    var body: some View {
        HSplitView {
            VStack(alignment:.leading) {
                HStack { Text("文献库").font(.headline);Spacer();Button { library.choose() } label:{Image(systemName:"plus")}.help("导入 PDF") }
                TextField("搜索文献",text:$query)
                Picker("筛选",selection:$filter) { ForEach(["全部","收藏"]+progress+types,id:\.self){ Text($0).tag($0) } }
                List(filtered) { p in
                    Button { library.open(p) } label:{ HStack { Text(p.title);Spacer();if p.favorite { Image(systemName:"star.fill") } }.contentShape(Rectangle()) }.buttonStyle(.plain).listRowBackground(p.id==library.current ? Color.secondary.opacity(0.15):.clear)
                }
                if let p = library.paper {
                    Picker("类型",selection:Binding(get:{p.category},set:{ value in library.update{$0.category=value} })) {ForEach(types,id:\.self){Text($0)}}
                    Picker("进度",selection:Binding(get:{p.progress},set:{ value in library.update{$0.progress=value} })) {ForEach(progress,id:\.self){Text($0)}}
                    Toggle("收藏",isOn:Binding(get:{p.favorite},set:{v in library.update{$0.favorite=v}}))
                }
            }.padding(10).frame(minWidth:145,idealWidth:200,maxWidth:350)
            VStack {
                if library.document != nil {
                    HStack {
                        Button("高亮"){library.annotate(note:nil)}
                        Button("批注"){ editingNote=nil; note=""; addingNote=true }
                        Button("书签"){ let n=library.page;library.update{p in if !p.bookmarks.contains(n){p.bookmarks.append(n)} } }
                        Button("翻译"){library.translate(library.view?.currentSelection?.string)}
                        Spacer();Button("导出 PDF"){library.export()}
                    }.padding(6)
                    ReaderCanvas(library:library,document:library.document)
                } else {
                    ContentUnavailableView {Label("文献库",systemImage:"books.vertical")} actions:{Button("导入 PDF…"){library.choose()}}
                }
            }.frame(minWidth:300,maxWidth:.infinity,maxHeight:.infinity)
            VSplitView {
                List {
                    Section("导航") {
                        if let root=library.document?.outlineRoot,root.numberOfChildren>0 {
                            OutlineRows(root:root,library:library)
                        } else {
                            ForEach(0..<(library.document?.pageCount ?? 0),id:\.self){n in Button("第 \(n+1) 页"){library.go(n)}}
                        }
                    }
                    Section("本页批注") {
                        ForEach(library.document?.page(at:library.page)?.annotations.filter { ["Text","Highlight"].contains($0.type ?? "") } ?? [],id:\.self) { a in
                            HStack {
                                Button((a.contents?.isEmpty == false ? a.contents : nil) ?? (a.type=="Highlight" ? "高亮" : "批注")) {
                                    editingNote=a;note=a.contents ?? "";addingNote=true
                                }.lineLimit(2)
                                Spacer()
                                Button {library.revise(a,note:nil)} label:{Image(systemName:"trash")}.help("删除标记")
                            }
                        }
                    }
                    Section("书签") { ForEach(library.paper?.bookmarks.sorted() ?? [],id:\.self){ n in
                        HStack {Button("第 \(n+1) 页"){library.go(n)};Spacer();Button {library.update{$0.bookmarks.removeAll{$0==n}}} label:{Image(systemName:"minus.circle")} }
                    } }
                }.buttonStyle(.plain).frame(minHeight:100)
                TranslationPane(docked:false,model:library.translation).frame(minHeight:110)
            }.frame(minWidth:160,idealWidth:215,maxWidth:400)
        }.frame(minWidth:690,minHeight:450)
        .onReceive(NotificationCenter.default.publisher(for:.PDFViewPageChanged)) { event in
            guard let view = event.object as? PDFView,view===library.view,let doc=view.document,doc===library.document,let p=view.currentPage else{return}
            let n=doc.index(for:p)
            DispatchQueue.main.async {
                guard library.document===doc,view.currentPage===p,library.paper?.page != n else{return}
                library.page=n;library.update{$0.page=n}
            }
        }
        .sheet(isPresented:$addingNote) {
            VStack(alignment:.leading){Text("PDF 批注").font(.headline);TextEditor(text:$note).frame(width:340,height:100)
                HStack{Spacer();Button("取消"){addingNote=false};Button("保存"){if let editingNote {library.revise(editingNote,note:note)} else {library.annotate(note:note)};addingNote=false}.disabled(note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}
            }.padding()
        }
        .alert("阅读视图",isPresented:Binding(get:{!library.issue.isEmpty},set:{if !$0{library.issue=""}})){Button("好"){library.issue=""}} message:{Text(library.issue)}
    }
}
private struct OutlineRows:View {
    let root:PDFOutline
    let library:ReadingLibrary
    var body:some View {
        ForEach(0..<root.numberOfChildren,id:\.self){ i in
            if let child=root.child(at:i) {
                let link=Button(child.label ?? "章节"){if let d=child.destination ?? (child.action as? PDFActionGoTo)?.destination{library.view?.go(to:d)}}
                if child.numberOfChildren>0 { DisclosureGroup { OutlineRows(root:child,library:library) } label:{link} } else {link}
            }
        }
    }
}
