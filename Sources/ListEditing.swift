import Foundation

enum ListEditing {
    private struct Block {
        let name: String
        let opening: NSRange
        let enumDepth: Int
        var items: [NSRange] = []
    }
    private static let commands = try! NSRegularExpression(pattern:
        #"\\verb\*?([^A-Za-z\r\n]).*?\1|%[^\r\n]*|\\(begin|end)\s*\{([^{}\r\n]+)\}(\[[^\]\r\n]*\])?|\\(item)(?![A-Za-z@])(?:\[([^\]\r\n]*)\])?[\t ]*|\\[^A-Za-z\r\n]"#)

    static func edit(in text: NSString, selection: NSRange, requested: String, newline: String) -> TeXFormat.Edit? {
        var stack: [Block] = []
        let literals = ["verbatim","verbatim*","Verbatim","lstlisting","minted","comment"]
        for match in commands.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
            let op = match.range(at: 2)
            if op.location == NSNotFound {
                guard match.range(at: 5).location != NSNotFound, let last = stack.last,
                      ["enumerate","itemize"].contains(last.name) else { continue }
                stack[stack.count-1].items.append(match.range)
                continue
            }
            let name = text.substring(with: match.range(at: 3))
            let closing = text.substring(with: op) == "end"
            if let last = stack.last, literals.contains(last.name), !(closing && name == last.name) { continue }
            if !closing {
                stack.append(Block(name: name, opening: match.range, enumDepth: stack.filter { $0.name == "enumerate" }.count))
            } else if stack.last?.name == name, let block = stack.popLast(), !block.items.isEmpty {
                if let edit = edit(block, closing: match.range, in: text, selection: selection, requested: requested, newline: newline) {
                    return edit
                }
            }
        }
        return nil
    }

    private static func edit(_ block: Block, closing: NSRange, in text: NSString, selection: NSRange,
                             requested: String, newline: String) -> TeXFormat.Edit? {
        func slice(_ from: Int, _ to: Int) -> String { text.substring(with: NSRange(location: from, length: to-from)) }
        func startOfMarker(_ marker: NSRange) -> Int {
            let start = text.lineRange(for: NSRange(location: marker.location, length: 0)).location
            return slice(start, marker.location).allSatisfy { $0 == " " || $0 == "\t" } ? start : marker.location
        }
        let start = startOfMarker(block.opening), end = NSMaxRange(closing)
        let trailing = text.lineRange(for: closing)
        guard selection.location >= start, selection.location <= end,
              NSMaxRange(selection) <= end || (NSMaxRange(selection) <= NSMaxRange(trailing) &&
                  slice(end, NSMaxRange(selection)).allSatisfy(\.isWhitespace)) else { return nil }
        let markers = block.items
        let starts = markers.map(startOfMarker)
        let closeStart = startOfMarker(closing)
        let selectedEnd = selection.length == 0 ? selection.location : NSMaxRange(selection) - 1
        guard let first = starts.lastIndex(where: { $0 <= selection.location }) ?? (selection.length > 0 ? 0 : nil),
              let last = starts.lastIndex(where: { $0 <= selectedEnd }),
              selection.location < closeStart else { return nil }
        let indent = slice(start, block.opening.location)
        let open = slice(start, NSMaxRange(block.opening))
        let close = slice(closeStart, end)
        let same = requested == block.name
        let boundary = last+1 < markers.count ? starts[last+1] : closeStart
        let setup = slice(NSMaxRange(block.opening), starts[0])
        let remaining = last + 1 < markers.count
        let counter = ["enumi","enumii","enumiii","enumiv"][min(3,block.enumDepth)]
        let counterPattern = #"(?m)^[\t ]*\\(?:addto|set)counter\{"# + counter + #"\}\{[-+]?\d+\}[\t ]*(?:\r\n|[\r\n]|$)"#
        let counterSetup = (setup as NSString)
        let counters = (try? NSRegularExpression(pattern:counterPattern))?.matches(in:setup,range:NSRange(location:0,length:counterSetup.length))
            .map { counterSetup.substring(with:$0.range) }.joined() ?? ""
        var prefix = first > 0 ? slice(start, starts[first]) : ""
        if first == 0 && !remaining {
            prefix = setup.replacingOccurrences(of:counterPattern,with:"",options:.regularExpression)
            if prefix.hasPrefix(newline) { prefix.removeFirst(newline.count) }
        }
        func onNewLine(_ value: String) -> String {
            value.isEmpty || value.last?.isNewline == true ? value : value + newline
        }
        if first > 0 { prefix = onNewLine(prefix) + indent + "\\end{" + block.name + "}" + newline }
        var body = ""
        for n in first...last {
            let marker = markers[n]
            let itemEnd = n+1 < markers.count ? starts[n+1] : closeStart
            var label = ""
            if let match = commands.firstMatch(in: text as String, range: marker), match.range(at: 6).location != NSNotFound {
                label = text.substring(with: match.range(at: 6)) + " "
            }
            body += same ? indent + label + slice(NSMaxRange(marker), itemEnd) : slice(starts[n], itemEnd)
        }
        if body.hasSuffix(newline) { body.removeLast(newline.count) }
        if !same {
            prefix = onNewLine(prefix) + indent + "\\begin{" + requested + "}" + newline
        }
        var suffix = same ? "" : newline + indent + "\\end{" + requested + "}"
        if remaining {
            suffix += newline + open + (first == 0 ? setup : newline + counters)
            if block.name == "enumerate", first > 0, block.enumDepth < 4 {
                // Relative adjustment also respects a starting value set by the environment.
                suffix += indent + "  \\addtocounter{" + counter + "}{" + String(first) + "}" + newline
            }
            suffix += slice(boundary, closeStart) + close
        }
        let range = NSRange(location: start, length: end-start)
        return TeXFormat.Edit(range: range, text: prefix+body+suffix,
                              selection: NSRange(location: start+(prefix as NSString).length, length: (body as NSString).length))
    }
}
