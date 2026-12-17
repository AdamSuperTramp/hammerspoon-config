import Foundation
import CoreGraphics

func line(_ text: String, _ y: CGFloat, x: CGFloat = 0, width: CGFloat = 200, h: CGFloat = 16) -> TextBox {
    TextBox(text: text, rect: CGRect(x: x, y: y, width: width, height: h))
}

func check(_ boxes: [TextBox], _ expected: String) {
    let result = formattedText(boxes)
    precondition(result == expected, "Expected \(expected.debugDescription), got \(result.debugDescription)")
}
check([], "")
check([line("这 是 一段自然折行的中", 0), line("文示例 。", 21, width: 80)], "这是一段自然折行的中文示例。")
check([line("macOS Vision reads", 0), line("English text.", 22)], "macOS Vision reads English text.")
check([line("使用本地 OCR 识别", 0), line("2026 年的资料。", 22)], "使用本地 OCR 识别 2026 年的资料。")
check([line("标题", 0, width: 90, h: 26), line("第一段内容。", 33), line("第二段", 74)], "标题\n第一段内容。\n\n第二段")
check([line("1. 第一项", 0), line("2. 第二项", 20), line("• 说明", 40)], "1. 第一项\n2. 第二项\n• 说明")
check([line("金额", 0, x: 200, width: 30), line("姓名", 1, width: 30), line("数量", 2, x: 100, width: 30),
       line("小明", 22, width: 30), line("2", 22, x: 100, width: 15), line("¥35.20", 22, x: 200, width: 60)],
      "姓名\t数量\t金额\n小明\t2\t¥35.20")
check([line("let value = compute()", 0), line("return value", 20)], "let value = compute()\nreturn value")
check([line("https://example.org", 0), line("下一行", 20)], "https://example.org\n下一行")
check([line("ABC-123", 0, width: 65), line("XYZ-789", 20, width: 65)], "ABC-123\nXYZ-789")
check([line("ORD-0000000000134", 0), line("ORD-0000000000135", 20)], "ORD-0000000000134\nORD-0000000000135")
print("PASS OCR layout, mixed text, paragraphs, lists, columns and literals")
