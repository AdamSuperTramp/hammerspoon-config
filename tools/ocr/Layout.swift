import Foundation
import CoreGraphics

struct TextBox {
    let text: String
    // Image pixels, top-left origin. Vision's normalized axes have different scales.
    let rect: CGRect
}

private func structured(_ s: String) -> Bool {
    if s.contains("\t") { return true }
    // Don't join standalone IDs, amounts, email addresses or code-like lines.
    if s.range(of: #"^[A-Za-z0-9_.@+%:/,¥$-]+$"#, options: .regularExpression) != nil,
       s.rangeOfCharacter(from: .decimalDigits) != nil || s.contains("@") { return true }
    return s.range(of: #"^(?:[-*+•·▪◦→✓☐#>]|[（(]?[0-9一二三四五六七八九十]+[）)、]|[0-9]+\.(?![0-9])|[a-zA-Z][.)] |https?://|www\.|[{}\[\]]|(?:let|var|if|def|class|func|import|return|const|for)\s)|(?:=>|==|:=|\s=\s|[;{}]$)"#, options: .regularExpression) != nil
}

private func compactCJK(_ s: String) -> String {
    s.replacingOccurrences(of: #"(?<=\p{Han}) +(?=[\p{Han}，。！？；：、])"#,
                           with: "", options: .regularExpression)
}

private func separator(_ left: String, _ right: String) -> String {
    guard let a = left.last, let b = right.first else { return "" }
    if "，。？！、；：）】”’.,!?)]".contains(b) || "（【“‘([".contains(a) { return "" }
    if a == "-" && b.isASCII { return "" }
    if !a.isASCII && !b.isASCII { return "" }
    return " "
}

func formattedText(_ blocks: [TextBox]) -> String {
    // Sort fragments into rows before considering paragraph reflow.
    var groups: [[TextBox]] = []
    for block in blocks.sorted(by: { $0.rect.midY < $1.rect.midY }) {
        let r = block.rect
        let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !r.isEmpty else { continue }
        let cell = TextBox(text: text, rect: r)
        if let a = groups.last?.first?.rect, abs(a.midY - r.midY) < 0.45 * min(r.height, a.height) {
            groups[groups.count-1].append(cell)
        } else {
            groups.append([cell])
        }
    }
    let rows = groups.map { group -> TextBox in
        var text = ""
        var frame = CGRect.null
        for cell in group.sorted(by: { $0.rect.minX < $1.rect.minX }) {
            if !frame.isNull {
                let gap = cell.rect.minX - frame.maxX
                text += gap > frame.height * 1.4 ? "\t" : separator(text, cell.text)
            }
            text += cell.text
            frame = frame.union(cell.rect)
        }
        return TextBox(text: text, rect: frame)
    }
    guard !rows.isEmpty else { return "" }
    let edge = rows.map { $0.rect.maxX }.max()!
    var output = ""
    var previous: TextBox?
    for row in rows {
        let r = row.rect
        if let last = previous {
            let a = last.rect
            let h = max(r.height, a.height)
            let gap = r.minY - a.maxY
            let aligned = abs(r.minX - a.minX) < h * 0.8 && min(r.height, a.height) >= h * 0.7
            let filled = edge - a.maxX < 1.6 * h && a.width >= 8 * h
            let end = last.text.last.map { "。！？!?：:；;.…".contains($0) } ?? false
            if gap > h && !row.text.contains("\t") && !last.text.contains("\t") {
                output += "\n\n"
            } else if aligned && filled && gap < 0.85 * h && !end &&
                        !structured(last.text) && !structured(row.text) {
                output += separator(last.text, row.text)
            } else {
                output += "\n"
            }
        }
        output += row.text.contains("\t") ? row.text : compactCJK(row.text)
        previous = row
    }
    return output
}
