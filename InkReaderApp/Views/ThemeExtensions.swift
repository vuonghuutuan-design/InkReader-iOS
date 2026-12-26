import InkReaderCore
import SwiftUI
import UIKit

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 3:
            (r, g, b, a) = ((int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17, 255)
        case 6:
            (r, g, b, a) = (int >> 16, int >> 8 & 0xFF, int & 0xFF, 255)
        case 8:
            (r, g, b, a) = (int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF, int >> 24)
        default:
            (r, g, b, a) = (0, 0, 0, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

extension UIColor {
    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = CGFloat((int >> 16) & 0xFF) / 255.0
        let g = CGFloat((int >> 8) & 0xFF) / 255.0
        let b = CGFloat(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }
}

extension OLEDReaderTheme {
    var bgColor: Color { Color(hex: backgroundHex) }
    var fgColor: Color { Color(hex: textHex) }
    var secondaryFgColor: Color { Color(hex: secondaryTextHex) }
    var surfaceColor: Color { Color(hex: surfaceHex) }
    var uiBgColor: UIColor { UIColor(hex: backgroundHex) }
    var uiFgColor: UIColor { UIColor(hex: textHex) }
    var uiSecondaryFgColor: UIColor { UIColor(hex: secondaryTextHex) }
    var accentTintColor: Color {
        isDark ? Color(hex: "#D4B475") : Color(hex: "#2B5B84")
    }
    var preferredColorScheme: ColorScheme {
        isDark ? .dark : .light
    }
}

func formatByteSize(_ bytes: Int64) -> String {
    guard bytes > 0 else { return "0 KB" }
    let kb = Double(bytes) / 1024.0
    if kb < 1024 {
        return String(format: "%.0f KB", max(1, kb))
    }
    let mb = kb / 1024.0
    if mb < 1024 {
        return String(format: "%.1f MB", mb)
    }
    return String(format: "%.2f GB", mb / 1024.0)
}

func formatReadingDuration(_ ms: Int64) -> String {
    let mins = ms / 60_000
    if mins < 1 { return "< 1 phút" }
    if mins < 60 { return "\(mins) phút" }
    let hrs = mins / 60
    let rem = mins % 60
    return rem == 0 ? "\(hrs) giờ" : "\(hrs)g \(rem)p"
}

enum HapticTrigger {
    static func light(enabled: Bool) {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func selection(enabled: Bool) {
        guard enabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func success(enabled: Bool) {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
