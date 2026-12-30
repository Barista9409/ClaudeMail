import Foundation

public struct MailAddress: Equatable, Hashable, Codable {
    public var name: String
    public var email: String
    public init(name: String = "", email: String) { self.name = name; self.email = email }

    public var display: String { name.isEmpty ? email : name }
    public var full: String {
        guard !name.isEmpty else { return email }
        let special = name.contains { ",;<>@\"()[]:\\".contains($0) }
        let safe = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\(special ? "\"\(safe)\"" : name) <\(email)>"
    }

    public var isValid: Bool {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !parts[1].hasPrefix(".") && !parts[1].hasSuffix(".")
            && !email.contains { $0.isWhitespace || "<>,;\"".contains($0) }
    }

    /// `"山田, 太郎" <a@example.com>, b@example.com` のような並びを分ける。
    public static func parse(_ text: String) -> [MailAddress] {
        var parts: [String] = [], current = "", quoted = false, angle = false, escaped = false
        for c in text {
            if escaped { current.append(c); escaped = false; continue }
            switch c {
            case "\\" where quoted: current.append(c); escaped = true; continue
            case "\"": quoted.toggle()
            case "<" where !quoted: angle = true
            case ">" where !quoted: angle = false
            case ",", ";", "、", "\n":
                if !quoted && !angle { parts.append(current); current = ""; continue }
            default: break
            }
            current.append(c)
        }
        parts.append(current)
        return parts.compactMap { part in
            let part = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !part.isEmpty else { return nil }
            guard let open = part.lastIndex(of: "<"), part.hasSuffix(">") else { return MailAddress(email: part) }
            var name = part[..<open].trimmingCharacters(in: .whitespaces)
            if name.count >= 2, name.hasPrefix("\""), name.hasSuffix("\"") {
                name = String(name.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            }
            let email = part[part.index(after: open)...].dropLast().trimmingCharacters(in: .whitespaces)
            return MailAddress(name: name == email ? "" : name, email: email)
        }
    }
}
