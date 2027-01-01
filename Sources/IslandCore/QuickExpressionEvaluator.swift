import Foundation

// 安全、純 Swift 遞迴下降四則運算與常用單位換算器（不呼叫 NSExpression，零例外崩潰風險）。
// 支援：+ - * / ^ ( )、百分比（如 250 * 15%）、以及常見單位換算（km/mi、cm/in、kg/lb、c/f、gb/mb/kb、px/pt）。
public enum QuickExpressionEvaluator {
    public struct Result: Equatable {
        public let formatted: String
        public let value: Double
    }

    // 擷取輸入文字最後一行非空行並嘗試計算；非算式時安全回傳 nil。
    public static func evaluateLastLine(of text: String) -> Result? {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let last = lines.last else { return nil }
        return evaluate(last)
    }

    public static func evaluate(_ raw: String) -> Result? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 160 else { return nil }

        // 先檢查單位換算格式："<數值> <來源單位> to/in/-> <目標單位>"
        if let unitResult = evaluateUnitConversion(trimmed) {
            return unitResult
        }

        // 純算式至少需包含一個運算子或括號，避免普通數字（如電話號碼或年份 2027）誤觸計算結果。
        let hasOperator = trimmed.contains(where: { "+-*/^×÷()%".contains($0) })
        guard hasOperator else { return nil }

        let normalized = trimmed
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "，", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "＝", with: "")
            .replacingOccurrences(of: "=", with: "")

        guard let tokens = tokenize(normalized), !tokens.isEmpty else { return nil }
        var parser = Parser(tokens: tokens)
        guard let val = parser.parseExpression(), parser.isAtEnd, val.isFinite else { return nil }
        return Result(formatted: formatNumber(val), value: val)
    }

    private static func evaluateUnitConversion(_ raw: String) -> Result? {
        let pattern = #"^\s*([-+]?\d+(?:\.\d+)?)\s*([a-zA-Z°]+)\s*(?:to|in|->|=>|轉)\s*([a-zA-Z°]+)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = raw as NSString
        guard let match = regex.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges == 4,
              let num = Double(ns.substring(with: match.range(at: 1))), num.isFinite else { return nil }
        let from = ns.substring(with: match.range(at: 2)).lowercased().replacingOccurrences(of: "°", with: "")
        let to = ns.substring(with: match.range(at: 3)).lowercased().replacingOccurrences(of: "°", with: "")
        guard from != to else { return nil }

        // 溫度換算
        if (from == "c" || from == "celsius") && (to == "f" || to == "fahrenheit") {
            let v = num * 9.0 / 5.0 + 32.0
            return Result(formatted: "\(formatNumber(v)) °F", value: v)
        }
        if (from == "f" || from == "fahrenheit") && (to == "c" || to == "celsius") {
            let v = (num - 32.0) * 5.0 / 9.0
            return Result(formatted: "\(formatNumber(v)) °C", value: v)
        }

        // 線性比例表（各自轉為基底單位：長度 m、重量 kg、資料量 B）
        let lengthToMeters: [String: (factor: Double, label: String)] = [
            "mm": (0.001, "mm"), "cm": (0.01, "cm"), "m": (1.0, "m"), "km": (1000.0, "km"),
            "in": (0.0254, "in"), "inch": (0.0254, "in"), "ft": (0.3048, "ft"), "mi": (1609.344, "mi")
        ]
        if let f = lengthToMeters[from], let t = lengthToMeters[to] {
            let v = num * f.factor / t.factor
            return Result(formatted: "\(formatNumber(v)) \(t.label)", value: v)
        }

        let massToKg: [String: (factor: Double, label: String)] = [
            "g": (0.001, "g"), "kg": (1.0, "kg"), "oz": (0.028349523125, "oz"), "lb": (0.45359237, "lb"), "lbs": (0.45359237, "lb")
        ]
        if let f = massToKg[from], let t = massToKg[to] {
            let v = num * f.factor / t.factor
            return Result(formatted: "\(formatNumber(v)) \(t.label)", value: v)
        }

        let dataToBytes: [String: (factor: Double, label: String)] = [
            "b": (1.0, "B"), "kb": (1024.0, "KB"), "mb": (1_048_576.0, "MB"),
            "gb": (1_073_741_824.0, "GB"), "tb": (1_099_511_627_776.0, "TB")
        ]
        if let f = dataToBytes[from], let t = dataToBytes[to] {
            let v = num * f.factor / t.factor
            return Result(formatted: "\(formatNumber(v)) \(t.label)", value: v)
        }

        if from == "px" && to == "pt" {
            let v = num * 0.75
            return Result(formatted: "\(formatNumber(v)) pt", value: v)
        }
        if from == "pt" && to == "px" {
            let v = num / 0.75
            return Result(formatted: "\(formatNumber(v)) px", value: v)
        }
        return nil
    }

    private enum Token: Equatable {
        case number(Double)
        case plus, minus, mul, div, pow, percent, lparen, rparen
    }

    private static func tokenize(_ s: String) -> [Token]? {
        var tokens: [Token] = []
        var idx = s.startIndex
        while idx < s.endIndex {
            let ch = s[idx]
            if ch.isWhitespace {
                idx = s.index(after: idx)
                continue
            }
            if ch.isNumber || ch == "." {
                var numStr = ""
                var dotCount = 0
                while idx < s.endIndex, s[idx].isNumber || s[idx] == "." {
                    if s[idx] == "." { dotCount += 1 }
                    if dotCount > 1 { return nil }
                    numStr.append(s[idx])
                    idx = s.index(after: idx)
                }
                guard let v = Double(numStr), v.isFinite else { return nil }
                tokens.append(.number(v))
                continue
            }
            switch ch {
            case "+": tokens.append(.plus)
            case "-": tokens.append(.minus)
            case "*": tokens.append(.mul)
            case "/": tokens.append(.div)
            case "^": tokens.append(.pow)
            case "%": tokens.append(.percent)
            case "(": tokens.append(.lparen)
            case ")": tokens.append(.rparen)
            default: return nil
            }
            idx = s.index(after: idx)
        }
        return tokens
    }

    private struct Parser {
        let tokens: [Token]
        var pos = 0
        var depth = 0

        var isAtEnd: Bool { pos >= tokens.count }
        private var current: Token? { pos < tokens.count ? tokens[pos] : nil }

        mutating func parseExpression() -> Double? {
            guard depth < 32 else { return nil }
            depth += 1
            defer { depth -= 1 }
            guard var lhs = parseTerm() else { return nil }
            while let tok = current {
                if tok == .plus {
                    pos += 1
                    guard let rhs = parseTerm() else { return nil }
                    lhs += rhs
                } else if tok == .minus {
                    pos += 1
                    guard let rhs = parseTerm() else { return nil }
                    lhs -= rhs
                } else {
                    break
                }
            }
            return lhs
        }

        mutating func parseTerm() -> Double? {
            guard var lhs = parsePower() else { return nil }
            while let tok = current {
                if tok == .mul {
                    pos += 1
                    guard let rhs = parsePower() else { return nil }
                    lhs *= rhs
                } else if tok == .div {
                    pos += 1
                    guard let rhs = parsePower(), abs(rhs) > 1e-15 else { return nil }
                    lhs /= rhs
                } else {
                    break
                }
            }
            return lhs
        }

        mutating func parsePower() -> Double? {
            guard var base = parseUnary() else { return nil }
            if current == .pow {
                pos += 1
                guard let exp = parsePower() else { return nil }
                base = Foundation.pow(base, exp)
            }
            return base
        }

        mutating func parseUnary() -> Double? {
            if current == .plus {
                pos += 1
                return parseUnary()
            }
            if current == .minus {
                pos += 1
                guard let v = parseUnary() else { return nil }
                return -v
            }
            return parsePostfix()
        }

        mutating func parsePostfix() -> Double? {
            guard var val = parsePrimary() else { return nil }
            while current == .percent {
                pos += 1
                val /= 100.0
            }
            return val
        }

        mutating func parsePrimary() -> Double? {
            guard let tok = current else { return nil }
            switch tok {
            case .number(let v):
                pos += 1
                return v
            case .lparen:
                pos += 1
                guard let inner = parseExpression(), current == .rparen else { return nil }
                pos += 1
                return inner
            default:
                return nil
            }
        }
    }

    public static func formatNumber(_ value: Double) -> String {
        if abs(value - value.rounded()) < 1e-9 && abs(value) < 1e12 {
            return String(format: "%.0f", value.rounded())
        }
        var str = String(format: "%.4f", value)
        while str.contains(".") && (str.hasSuffix("0") || str.hasSuffix(".")) {
            str.removeLast()
        }
        return str
    }
}
