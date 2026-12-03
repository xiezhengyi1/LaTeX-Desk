import Foundation

struct PDFPoint: Equatable {
    let id = UUID()
    let page: Int
    let x: CGFloat
    let y: CGFloat
}

enum PDFSync {
    private static func resolve(_ name: UnsafePointer<CChar>, main: URL) -> URL {
        URL(fileURLWithPath: String(cString: name), relativeTo: main.deletingLastPathComponent())
            .absoluteURL.standardizedFileURL.resolvingSymlinksInPath()
    }

    static func forward(pdf: URL, main: URL, file: URL, line: Int) -> PDFPoint? {
        guard let scanner = synctex_scanner_new_with_output_file(pdf.path, nil, 1) else { return nil }
        defer { synctex_scanner_free(scanner) }
        var input = synctex_scanner_input(scanner)
        while let node = input {
            if let name = synctex_scanner_get_name(scanner, synctex_node_tag(node)),
               resolve(name, main: main) == file.resolvingSymlinksInPath().standardizedFileURL,
               synctex_display_query(scanner, name, Int32(clamping: line), 0, 0) > 0,
               let result = synctex_scanner_next_result(scanner) {
                return PDFPoint(page: Int(synctex_node_page(result)), x: CGFloat(synctex_node_visible_h(result)),
                                y: CGFloat(synctex_node_visible_v(result)))
            }
            input = synctex_node_sibling(node)
        }
        return nil
    }

    static func reverse(pdf: URL, main: URL, point: PDFPoint) -> LineJump? {
        guard let scanner = synctex_scanner_new_with_output_file(pdf.path, nil, 1) else { return nil }
        defer { synctex_scanner_free(scanner) }
        guard synctex_edit_query(scanner, Int32(point.page), Float(point.x), Float(point.y)) > 0,
              let result = synctex_scanner_next_result(scanner),
              let name = synctex_scanner_get_name(scanner, synctex_node_tag(result)) else { return nil }
        return LineJump(source: resolve(name, main: main), line: Int(synctex_node_line(result)))
    }
}
