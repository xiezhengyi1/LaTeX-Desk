import PDFKit

enum AnnotationInk: String, CaseIterable {
  case yellow = "黄", green = "绿", blue = "蓝", pink = "粉", violet = "紫", red = "红"

  var color: NSColor {
    let rgb: (CGFloat, CGFloat, CGFloat)
    switch self {
    case .yellow: rgb = (1, 0.85, 0.34)
    case .green: rgb = (0.52, 0.85, 0.58)
    case .blue: rgb = (0.52, 0.78, 1)
    case .pink: rgb = (1, 0.65, 0.72)
    case .red: rgb = (0.89, 0.24, 0.26)
    case .violet: rgb = (0.81, 0.68, 0.99)
    }
    return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
  }
}

enum InkMarkup {
  case highlight, underline

  var subtype: PDFAnnotationSubtype { self == .highlight ? .highlight : .underline }
  var defaultInk: AnnotationInk { self == .highlight ? .yellow : .red }
  var title: String { self == .highlight ? "高亮" : "下划线" }
  var preferenceKey: String { self == .highlight ? "reader.highlightInk" : "reader.underlineInk" }

  init?(annotation: PDFAnnotation) {
    switch annotation.type {
    case "Highlight": self = .highlight
    case "Underline": self = .underline
    default: return nil
    }
  }
}
