import CryptoKit
import PDFKit

/// Computed once per build, away from the UI. Both preview windows use the same comparison.
struct PreviewIndex: Sendable {
    struct Destination: Equatable, Sendable {
        let page: Int
        let point: CGPoint
        let zoom: CGFloat
        init?(_ target: PDFDestination?, in document: PDFDocument) {
            guard let target, let page = target.page else { return nil }
            let index = document.index(for: page)
            guard index < document.pageCount else { return nil }
            self.page = index
            point = target.point
            zoom = target.zoom
        }
        func resolved(in document: PDFDocument) -> PDFDestination? {
            guard let page = document.page(at: page) else { return nil }
            let destination = PDFDestination(page: page, at: point)
            destination.zoom = zoom
            return destination
        }
    }
    let file: Data
    let pages: [Data]
    let links: [[Int: Destination]]
    let outline: [Destination?]
    let catalog: Data
    let patchable: Bool

    func equivalent(to other: PreviewIndex) -> Bool {
        file == other.file || (patchable && other.patchable && pages == other.pages && links == other.links &&
                                outline == other.outline && catalog == other.catalog)
    }

    static func read(_ url: URL, previous: PreviewIndex?) -> PreviewIndex? {
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let file = Data(SHA256.hash(data: bytes))
        if previous?.file == file { return previous }
        let fallback = PreviewIndex(file: file, pages: [], links: [], outline: [], catalog: Data(), patchable: false)
        guard let doc = PDFDocument(data: bytes), let ref = doc.documentRef, let catalog = ref.catalog else { return fallback }
        var pages = [Data](), links = [[Int: Destination]](), outline = [Destination?]()
        var meta = SHA256()
        var patchable = !["AcroForm","OCProperties","StructTreeRoot","Threads","Collection","PageLabels","AA"].contains {
            var obj: CGPDFObjectRef?
            return CGPDFDictionaryGetObject(catalog, $0, &obj)
        }
        func addOutline(_ item: PDFOutline) {
            meta.update(data: Data("\(item.numberOfChildren):\(item.label ?? "")\u{0}".utf8))
            let dest = Destination(item.destination, in: doc)
            outline.append(dest)
            if item.action != nil && !(item.action is PDFActionGoTo) { patchable = false }
            for i in 0..<item.numberOfChildren { if let child = item.child(at: i) { addOutline(child) } }
        }
        if let root = doc.outlineRoot { addOutline(root) }
        let resources = PDFResourceDigest()
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i), let signature = autoreleasepool(invoking: {
                Self.signature(page, resources: resources)
            }) else { return fallback }
            var hash = SHA256()
            hash.update(data: signature)
            var destinations: [Int: Destination] = [:]
            for (n, annotation) in page.annotations.enumerated() {
                hash.update(data: Data("\(n) \(annotation.bounds) \(annotation.type ?? "") \(annotation.contents ?? "")".utf8))
                if annotation.type != "Link" { patchable = false }
                if let go = annotation.action as? PDFActionGoTo, let dest = Destination(go.destination, in: doc) {
                    destinations[n] = dest
                } else if let action = annotation.action as? PDFActionURL, let url = action.url {
                    hash.update(data: Data(url.absoluteString.utf8))
                } else { patchable = false }
            }
            links.append(destinations)
            pages.append(Data(hash.finalize()))
        }
        return PreviewIndex(file: file, pages: pages, links: links, outline: outline, catalog: Data(meta.finalize()), patchable: patchable)
    }

    private static func signature(_ page: PDFPage, resources: PDFResourceDigest) -> Data? {
        guard let ref = page.pageRef, let dictionary = ref.dictionary else { return nil }
        var hash = SHA256()
        let box = ref.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        for kind: CGPDFBox in [.mediaBox,.cropBox,.bleedBox,.trimBox,.artBox] {
            hash.update(data: Data(String(describing: ref.getBoxRect(kind)).utf8))
        }
        hash.update(data: Data("\(ref.rotationAngle)\u{0}\(page.string ?? "")".utf8))
        // Compare the actual drawing instructions and image/form resources as well as their rendered appearance.
        for key in ["Contents","Group","UserUnit","Rotate"] {
            var object: CGPDFObjectRef?
            if CGPDFDictionaryGetObject(dictionary,key,&object), let object {
                guard let digest = resources.digest(object) else { return nil }
                hash.update(data: digest)
            }
        }
        var resourceDict: CGPDFDictionaryRef?
        var parent: CGPDFDictionaryRef? = dictionary, depth = 0
        while let dict = parent, depth < 32 {
            if CGPDFDictionaryGetDictionary(dict,"Resources",&resourceDict) { break }
            parent = nil
            CGPDFDictionaryGetDictionary(dict,"Parent",&parent)
            depth += 1
        }
        if let resourceDict {
            // A newly used glyph changes the shared subset font binary on every page. Compare
            // the glyphs actually drawn below, without invalidating all pages that share its font.
            guard let digest = resources.dictionary(resourceDict, excluding: ["Font"]) else { return nil }
            hash.update(data: digest)
        }
        let scale = min(2, 3000 / max(box.width, box.height))
        let w = max(1, Int(ceil(box.width * scale))), h = max(1, Int(ceil(box.height * scale)))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0,y: 0,width: w,height: h))
        ctx.scaleBy(x: scale,y: scale)
        ctx.translateBy(x: -box.minX,y: -box.minY)
        page.draw(with: .mediaBox, to: ctx)
        guard let pixels = ctx.data else { return nil }
        hash.update(bufferPointer: UnsafeRawBufferPointer(start: pixels, count: h*w*4))
        return Data(hash.finalize())
    }
}

/// Hash resolved PDF objects, independent of xref numbers and dictionary ordering.
private final class PDFResourceDigest {
    private var cache: [CGPDFObjectRef: Data] = [:]
    private var active = Set<CGPDFObjectRef>()

    func dictionary(_ dict: CGPDFDictionaryRef, excluding: Set<String> = []) -> Data? {
        var entries: [(String,CGPDFObjectRef)] = []
        CGPDFDictionaryApplyBlock(dict, { key, value, _ in
            let name = String(cString:key)
            if !excluding.contains(name) { entries.append((name,value)) }
            return true
        }, nil)
        var hash = SHA256()
        for (key,object) in entries.sorted(by: { $0.0 < $1.0 }) {
            guard let value = digest(object) else { return nil }
            hash.update(data: Data((key + "\u{0}").utf8))
            hash.update(data: value)
        }
        return Data(hash.finalize())
    }
    func digest(_ object: CGPDFObjectRef) -> Data? {
        if let result = cache[object] { return result }
        guard active.count < 100, active.insert(object).inserted else { return nil }
        defer { active.remove(object) }
        var hash = SHA256()
        let type = CGPDFObjectGetType(object)
        hash.update(data: Data([UInt8(type.rawValue)]))
        switch type {
        case .null: break
        case .boolean:
            var value: CGPDFBoolean = 0
            CGPDFObjectGetValue(object,type,&value); hash.update(data: Data([value]))
        case .integer:
            var value: CGPDFInteger = 0
            CGPDFObjectGetValue(object,type,&value); hash.update(data: Data(String(value).utf8))
        case .real:
            var value: CGPDFReal = 0
            CGPDFObjectGetValue(object,type,&value); hash.update(data: Data(String(Double(value).bitPattern).utf8))
        case .name:
            var value: UnsafePointer<CChar>?
            if CGPDFObjectGetValue(object,type,&value), let value { hash.update(data: Data(String(cString:value).utf8)) }
        case .string:
            var value: CGPDFStringRef?
            if CGPDFObjectGetValue(object,type,&value), let value, let bytes = CGPDFStringGetBytePtr(value) {
                hash.update(bufferPointer: UnsafeRawBufferPointer(start: bytes,count: CGPDFStringGetLength(value)))
            }
        case .array:
            var array: CGPDFArrayRef?
            guard CGPDFObjectGetValue(object,type,&array), let array else { return nil }
            for i in 0..<CGPDFArrayGetCount(array) {
                var child: CGPDFObjectRef?
                guard CGPDFArrayGetObject(array,i,&child), let child, let value = digest(child) else { return nil }
                hash.update(data: value)
            }
        case .dictionary:
            var dict: CGPDFDictionaryRef?
            guard CGPDFObjectGetValue(object,type,&dict), let dict, let value = dictionary(dict) else { return nil }
            hash.update(data: value)
        case .stream:
            var stream: CGPDFStreamRef?, format = CGPDFDataFormat.raw
            guard CGPDFObjectGetValue(object,type,&stream), let stream,
                  let bytes = CGPDFStreamCopyData(stream,&format),
                  let dict = CGPDFStreamGetDictionary(stream), let attrs = dictionary(dict, excluding:["Length"]) else { return nil }
            hash.update(data: attrs)
            hash.update(data: bytes as Data)
        @unknown default: return nil
        }
        let result = Data(hash.finalize())
        cache[object] = result
        return result
    }
}
