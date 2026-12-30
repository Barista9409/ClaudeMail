import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

enum Theme {
    static let ink = Color(hex: 0x16202B)
    static let sub = Color(hex: 0x53606C)
    static let line = Color(hex: 0xDCE2E7)
    static let border = Color(hex: 0xBFC9D1)
    static let ground = Color(hex: 0xF2F5F7)
    static let side = Color(hex: 0xE8EDF1)
    static let list = Color(hex: 0xFAFBFC)
    static let selected = Color(hex: 0xD6E4EA)
    static let accent = Color(hex: 0x0B5C7A)
    static let marker = Color(hex: 0xFFF1A8)
    static let ok = Color(hex: 0x2C7A4B)

    static let accountColors: [UInt32] = [0x0B5C7A, 0xB4540A, 0x6B4FA0, 0x2C7A4B, 0xA8325E, 0x5B6B1F]
    static func account(_ a: Account?) -> Color { Color(hex: accountColors[(a?.color ?? 0) % accountColors.count]) }
}

struct ActionStyle: ButtonStyle {
    var primary = false
    /// 横幅いっぱいに広げる。
    var wide = false
    var small = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: primary ? .semibold : .regular))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, small ? 9 : 12)
            .frame(maxWidth: wide ? .infinity : nil)
            .frame(height: small ? 28 : 34)
            .foregroundStyle(primary ? Color.white : Theme.ink)
            .background(primary ? Theme.accent : Color.white, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(primary ? Color.clear : Theme.border))
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

struct ActionLabel: View {
    var title: String
    var icon: String?
    var key: String?
    var body: some View {
        HStack(spacing: 8) {
            if let icon { Image(systemName: icon) }
            Text(title)
            if let key {
                Text(key).font(.system(size: 12))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(lineWidth: 1).opacity(0.7))
            }
        }
    }
}

struct AccountDot: View {
    var account: Account?
    var size: CGFloat = 10
    var body: some View {
        RoundedRectangle(cornerRadius: 3).fill(Theme.account(account)).frame(width: size, height: size)
            .accessibilityLabel("アカウント：\(account?.label ?? "")")
    }
}

/// 小さな絵だけのボタン。
struct IconButton: View {
    var title: String
    var icon: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14)).frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}
