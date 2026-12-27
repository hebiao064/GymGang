import Foundation

/// CSV 文本的读写，只管格式，不管内容含义
enum CSVText {
    private static let quote = UInt8(ascii: "\""), cr = UInt8(ascii: "\r"), lf = UInt8(ascii: "\n")
    private static let bom: [UInt8] = [0xEF, 0xBB, 0xBF]

    // MARK: 写

    /// 含逗号、引号、换行或首尾空格时加引号，引号写成两个
    static func field(_ text: String) -> String {
        let special = text.utf8.contains { $0 == quote || $0 == cr || $0 == lf || $0 == UInt8(ascii: ",") }
        guard special || text.first == " " || text.last == " " else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// UTF-8 带 BOM、CRLF 换行，Excel 能直接打开中文
    static func encode(_ rows: [[String]]) -> Data {
        Data(bom) + Data(rows.map { $0.map(field).joined(separator: ",") + "\r\n" }.joined().utf8)
    }

    // MARK: 读

    /// 中文版 Excel 另存的 CSV 常是 GBK，UTF-8 读不出来时再试
    static func decode(_ data: Data) -> String? {
        if data.starts(with: bom) { return String(data: data.dropFirst(bom.count), encoding: .utf8) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        if let text = String(data: data, encoding: .utf8) { return text }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: gb18030))
    }

    /// 引号内的分隔符和换行都算内容。空行会跳过，引号没闭合时读到文件末尾。
    static func parse(_ text: String, delimiter: Character? = nil) -> [[String]] {
        let bytes = Array(text.utf8)
        let separator = (delimiter ?? Self.delimiter(of: text)).asciiValue ?? UInt8(ascii: ",")
        var rows: [[String]] = [], row: [String] = [], field: [UInt8] = []
        var isQuoted = false

        func endField() {
            row.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
        }
        func endRow() {
            endField()
            if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
            row.removeAll(keepingCapacity: true)
        }

        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            let next = i + 1 < bytes.count ? bytes[i + 1] : nil
            if isQuoted {
                if b != quote { field.append(b) } else if next == quote {
                    field.append(quote)
                    i += 1
                } else { isQuoted = false }
            } else if b == quote, field.isEmpty {
                isQuoted = true
            } else if b == separator {
                endField()
            } else if b == cr || b == lf {
                if b == cr, next == lf { i += 1 }
                endRow()
            } else {
                field.append(b)
            }
            i += 1
        }
        endRow()
        return rows
    }

    /// 按表头里引号外出现最多的符号判断；部分 App 用分号
    static func delimiter(of text: String) -> Character {
        var counts: [Character: Int] = [:]
        var isQuoted = false
        for c in text {
            if c == "\"" { isQuoted.toggle() }
            if !isQuoted, c.isNewline { break }
            if !isQuoted, [",", ";", "\t"].contains(c) { counts[c, default: 0] += 1 }
        }
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ","
    }
}
