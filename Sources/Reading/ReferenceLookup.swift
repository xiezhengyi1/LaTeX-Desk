import Foundation
import PDFKit

struct ReferenceRecord: Codable {
  let identifier: String
  var title: String
  var authors: [String] = []
  var date: String = ""
  var source: URL?
  var doi: String?
  var kind: String?
  var publication: String?
  var publisher: String?
  var volume: String?
  var issue: String?
  var pages: String?
  var abstract: String?
  var language: String?
  var subjects: [String]?
  var pdfLinks: [URL]?

  var suggestedCollection: String {
    let title = title.lowercased()
    if ["standard", "technical-specification"].contains(kind ?? "") { return "标准与规范" }
    if ["book", "monograph", "edited-book", "book-chapter"].contains(kind ?? "") || identifier.hasPrefix("ISBN:") { return "书籍" }
    if kind == "report" { return "技术报告" }
    if kind == "review" || title.range(of: #"\b(?:a survey|systematic review|literature review|meta-analysis)\b"#, options: .regularExpression) != nil { return "综述" }
    if kind == "posted-content" || identifier.hasPrefix("arXiv:") { return "预印本" }
    return "研究论文"
  }
}

enum ReferenceIdentifier {
  case doi(String), isbn(String), pmid(String), arxiv(String), ads(String)

  init(_ raw: String) throws {
    let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    func strip(_ pattern: String) -> String {
      input.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func matches(_ value: String, _ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) != nil }
    let doi = strip(#"^(doi:\s*|https?://(?:dx\.)?doi\.org/)"#)
    let arxiv = strip(#"^(arxiv:\s*|https?://arxiv\.org/abs/)"#)
    let ads = strip(#"^(ads:\s*|https?://ui\.adsabs\.harvard\.edu/abs/)"#).replacingOccurrences(of: "/abstract", with: "")
    let book = strip(#"^isbn(?:-1[03])?:?\s*"#).filter { !$0.isWhitespace && $0 != "-" }.uppercased()
    let pmid = strip(#"^(pmid:\s*|https?://pubmed\.ncbi\.nlm\.nih\.gov/)"#).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    if matches(doi, #"(?i)^10\.\d{4,9}/\S+$"#) { self = .doi(doi.lowercased()) }
    else if matches(ads, #"^\d{4}[A-Za-z][A-Za-z0-9.&]{13}[A-Za-z.]$"#) { self = .ads(ads) }
    else if matches(arxiv, #"(?i)^(\d{4}\.\d{4,5}|[a-z][a-z.\-]+/\d{7})(v\d+)?$"#) { self = .arxiv(arxiv) }
    else if matches(book, #"^(97[89]\d{10}|\d{9}[\dX])$"#) {
      let digits = book.map { $0.wholeNumberValue ?? 10 }
      let sum = digits.enumerated().reduce(0) { partial, entry in
        partial + entry.element * (digits.count == 10 ? 10 - entry.offset : entry.offset.isMultiple(of: 2) ? 1 : 3)
      }
      guard sum.isMultiple(of: digits.count == 10 ? 11 : 10) else { throw ProjectFileActions.error("ISBN 校验位不正确。") }
      self = .isbn(book)
    }
    else if matches(pmid, #"^[1-9]\d{0,8}$"#) { self = .pmid(pmid) }
    else { throw ProjectFileActions.error("请输入 ISBN、DOI、PMID、arXiv ID 或 ADS Bibcode。") }
  }

  func lookup() async throws -> ReferenceRecord {
    switch self {
    case .doi(let id):
      let url = URL(string: "https://doi.org")!.appending(path: id)
      let endpoint = URL(string: "https://api.crossref.org/works")!.appending(path: id)
      let crossref = try? await Self.json(endpoint)["message"] as? [String: Any]
      let obj: [String: Any]
      if let crossref { obj = crossref }
      else { obj = try await Self.json(url, accept: "application/vnd.citationstyles.csl+json") }
      let authors = (obj["author"] as? [[String:Any]] ?? []).map { a in
        a["literal"] as? String ?? [a["given"],a["family"]].compactMap { $0 as? String }.joined(separator: " ")
      }
      let date = ((obj["issued"] as? [String:Any])?["date-parts"] as? [[Int]])?.first ?? []
      var record = try Self.record("DOI:" + id, Self.field(obj["title"]), authors,
                                   date.enumerated().map { $0.offset == 0 ? String($0.element) : String(format: "%02d", $0.element) }.joined(separator: "-"),
                                   Self.link(obj["resource"].flatMap { ($0 as? [String: Any])?["primary"] }.flatMap { ($0 as? [String: Any])?["URL"] }) ?? url, doi: id)
      record.kind = Self.field(obj["type"])
      record.publication = Self.field(obj["container-title"])
      record.publisher = Self.field(obj["publisher"])
      record.volume = Self.field(obj["volume"])
      record.issue = Self.field(obj["issue"])
      record.pages = Self.field(obj["page"])
      record.abstract = Self.cleanMarkup(Self.field(obj["abstract"]))
      record.language = Self.field(obj["language"])
      record.subjects = obj["subject"] as? [String]
      record.pdfLinks = (obj["link"] as? [[String: Any]] ?? []).compactMap { entry in
        guard Self.field(entry["content-type"])?.lowercased().contains("pdf") == true,
              Self.field(entry["intended-application"]) != "text-mining" else { return nil }
        return Self.link(entry["URL"])
      }
      return record
    case .isbn(let id):
      let key = "ISBN:" + id
      let url = Self.url("https://openlibrary.org/api/books", ["bibkeys": key,"format":"json","jscmd":"data"])
      let book = try await Self.json(url)[key] as? [String:Any] ?? [:]
      let authors = (book["authors"] as? [[String:Any]] ?? []).compactMap { $0["name"] as? String }
      var record = try Self.record(key, book["title"], authors, book["publish_date"] as? String ?? "", URL(string: "https://openlibrary.org/isbn/" + id))
      record.kind = "book"
      record.publisher = (book["publishers"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", ")
      record.subjects = (book["subjects"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
      record.pdfLinks = (book["ebooks"] as? [[String: Any]] ?? []).compactMap { edition in
        guard Self.field(edition["preview"]) == "full" else { return nil }
        let format = (edition["formats"] as? [String: Any])?["pdf"] as? [String: Any]
        return Self.link(format?["url"])
      }
      return record
    case .pmid(let id):
      let url = Self.url("https://eutils.ncbi.nlm.nih.gov/entrez/eutils/esummary.fcgi", ["db":"pubmed","retmode":"json","id":id])
      let result = try await Self.json(url)["result"] as? [String:Any]
      let item = result?[id] as? [String:Any] ?? [:]
      let authored = (item["authors"] as? [[String:Any]] ?? []).compactMap { $0["name"] as? String }
      let ids = item["articleids"] as? [[String:Any]] ?? []
      let doi = ids.first { ($0["idtype"] as? String) == "doi" }?["value"] as? String
      var record = try Self.record("PMID:" + id, item["title"], authored, item["pubdate"] as? String ?? "", URL(string:"https://pubmed.ncbi.nlm.nih.gov/" + id + "/"), doi: doi)
      record.kind = (item["pubtype"] as? [String])?.contains("Review") == true ? "review" : "journal-article"
      record.publication = Self.field(item["fulljournalname"])
      record.volume = Self.field(item["volume"]); record.issue = Self.field(item["issue"]); record.pages = Self.field(item["pages"])
      return record
    case .arxiv(let id):
      let url = URL(string:"https://arxiv.org/abs/")!.appending(path:id)
      let data = try await Self.fetch(url)
      let html = try XMLDocument(data: data, options: [.documentTidyHTML])
      func values(_ name: String) -> [String] {
        (try? html.nodes(forXPath: "//meta[@name='" + name + "']/@content").compactMap(\.stringValue)) ?? []
      }
      var record = try Self.record("arXiv:" + id, values("citation_title").first, values("citation_author"), values("citation_date").first ?? "", url, doi: values("citation_doi").first)
      record.kind = "posted-content"; record.publication = "arXiv"
      record.abstract = (try? html.nodes(forXPath: "//meta[@name='description']/@content").first?.stringValue) ?? nil
      record.pdfLinks = [URL(string:"https://arxiv.org/pdf/")!.appending(path:id)]
      return record
    case .ads(let id):
      let bootstrap = try await Self.json(URL(string:"https://api.adsabs.harvard.edu/v1/accounts/bootstrap")!)
      guard let token = bootstrap["access_token"] as? String else { throw ProjectFileActions.error("ADS 暂时无法提供查询会话。") }
      let url = Self.url("https://api.adsabs.harvard.edu/v1/search/query", ["q":"bibcode:\"" + id + "\"","fl":"title,author,year,doi,pub,volume,issue,page,abstract","rows":"1"])
      let result = try await Self.json(url, token: token)["response"] as? [String:Any]
      let item = (result?["docs"] as? [[String:Any]])?.first ?? [:]
      var record = try Self.record("ADS:" + id, (item["title"] as? [String])?.first, item["author"] as? [String] ?? [], Self.field(item["year"]) ?? "", URL(string:"https://ui.adsabs.harvard.edu/abs/" + id), doi: (item["doi"] as? [String])?.first)
      record.publication = Self.field(item["pub"]); record.volume = Self.field(item["volume"])
      record.issue = Self.field(item["issue"]); record.pages = Self.field(item["page"])
      record.abstract = Self.cleanMarkup(Self.field(item["abstract"]))
      return record
    }
  }
  private static func field(_ value: Any?) -> String? {
    (value as? String) ?? (value as? [String])?.first ?? (value as? NSNumber)?.stringValue
  }
  private static func link(_ value: Any?) -> URL? {
    guard let string = value as? String else { return nil }
    return URL(string: string)
  }
  private static func cleanMarkup(_ value: String?) -> String? {
    value?.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  static func downloadPDF(for record: ReferenceRecord) async throws -> (Data, URL)? {
    var seen = Set<URL>()
    func fetchPDF(_ urls: [URL]) async throws -> (Data, URL)? {
      for url in urls where url.scheme?.lowercased() == "https" && url.host != nil && seen.insert(url).inserted {
        try Task.checkCancellation()
        if let pdf = try? await readPDF(url) { return (pdf, url) }
      }
      try Task.checkCancellation()
      return nil
    }
    if let pdf = try await fetchPDF(record.pdfLinks ?? []) { return pdf }
    if let doi = record.doi ?? (record.identifier.hasPrefix("DOI:") ? String(record.identifier.dropFirst(4)) : nil) {
      let graph = URL(string: "https://api.semanticscholar.org/graph/v1/paper")!.appending(path: "DOI:" + doi)
      let query = url(graph.absoluteString, ["fields": "openAccessPdf,externalIds"])
      if let item = try? await json(query) {
        let open = link((item["openAccessPdf"] as? [String: Any])?["url"])
        let arxiv = ((item["externalIds"] as? [String: Any])?["ArXiv"] as? String).map {
          URL(string:"https://arxiv.org/pdf/")!.appending(path:$0)
        }
        if let pdf = try await fetchPDF([open, arxiv].compactMap { $0 }) { return pdf }
      }
    }
    if record.identifier.hasPrefix("PMID:") || record.doi != nil {
      let query = record.identifier.hasPrefix("PMID:") ? "EXT_ID:" + record.identifier.dropFirst(5) + " AND SRC:MED"
        : "DOI:\"" + (record.doi ?? "") + "\""
      let endpoint = url("https://www.ebi.ac.uk/europepmc/webservices/rest/search",
                         ["query":query,"format":"json","resultType":"core","pageSize":"1"])
      if let result = try? await json(endpoint)["resultList"] as? [String: Any],
         let item = (result["result"] as? [[String: Any]])?.first {
        let entries = (item["fullTextUrlList"] as? [String: Any])?["fullTextUrl"] as? [[String: Any]] ?? []
        let links = entries.compactMap { entry -> URL? in
          guard field(entry["documentStyle"])?.lowercased() == "pdf",
                ["open access","free"].contains(field(entry["availability"])?.lowercased() ?? "") else { return nil }
          return link(entry["url"])
        }
        if let pdf = try await fetchPDF(links) { return pdf }
      }
    }
    if let source = record.source, source.scheme == "https",
       let (data, response) = try? await downloadSession.data(for: URLRequest(url: source, timeoutInterval: 12)),
       data.count < 4_000_000, let html = try? XMLDocument(data: data, options: [.documentTidyHTML]) {
      let entries = (try? html.nodes(forXPath: "//meta[@name='citation_pdf_url']/@content")) ?? []
      let urls = entries.compactMap { $0.stringValue.flatMap { URL(string: $0, relativeTo: response.url)?.absoluteURL } }
      if let pdf = try await fetchPDF(urls) { return pdf }
    }
    try Task.checkCancellation()
    return nil
  }

  private static let downloadSession: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 60
    return URLSession(configuration: config)
  }()

  private static func readPDF(_ url: URL) async throws -> Data {
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.setValue("application/pdf, application/octet-stream;q=0.8", forHTTPHeaderField: "Accept")
    let (file, response) = try await downloadSession.download(for: request)
    defer { try? FileManager.default.removeItem(at: file) }
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), http.url?.scheme == "https",
          let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 5, size <= 150_000_000 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
    guard bytes.prefix(1024).range(of: Data("%PDF-".utf8)) != nil,
          let pdf = PDFDocument(data: bytes), !pdf.isLocked, pdf.pageCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
    return bytes
  }
  private static func record(_ key: String, _ rawTitle: Any?, _ authors: [String], _ date: String, _ url: URL?, doi: String? = nil) throws -> ReferenceRecord {
    guard let raw = rawTitle as? String, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ProjectFileActions.error("未找到这个标识符对应的书目。") }
    return ReferenceRecord(identifier:key, title:raw, authors:authors, date:date, source:url, doi:doi)
  }
  private static func url(_ base: String, _ parameters: [String:String]) -> URL {
    var url = URLComponents(string:base)!
    url.queryItems = parameters.map { URLQueryItem(name:$0.key,value:$0.value) }
    return url.url!
  }
  private static func fetch(_ url: URL, accept: String? = nil, token: String? = nil) async throws -> Data {
    var r = URLRequest(url:url,timeoutInterval:20)
    if let accept {r.setValue(accept,forHTTPHeaderField:"Accept")}
    if let token {r.setValue("Bearer " + token,forHTTPHeaderField:"Authorization")}
    let (data,response) = try await URLSession.shared.data(for:r)
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw ProjectFileActions.error("查询服务未返回书目信息，请核对编号或稍后重试。") }
    return data
  }
  private static func json(_ url: URL, accept: String? = nil, token: String? = nil) async throws -> [String:Any] {
    let data = try await fetch(url, accept:accept,token:token)
    return try JSONSerialization.jsonObject(with:data) as? [String:Any] ?? [:]
  }
}
