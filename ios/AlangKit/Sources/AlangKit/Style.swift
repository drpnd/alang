// The colors and fonts that a program names in text: ios_style and the
// drawing functions of a canvas.

import SwiftUI
import UIKit

/// A color of a program: "#204060", "#2468" (with opacity), "#204060cc",
/// "rgb(32 64 96)", "rgb(32, 64, 96, 0.5)", "rgb(32 64 96 / 50%)", a name
/// of CSS ("red", "navy", "transparent", ...), or one of iOS that follows
/// dark mode: "primary", "secondary", "accent", "background"; or two of
/// them, for light and for dark: "#ffffff/#101416".
struct AlangColor {
    let color: Color
    /// The opacity, 0 to 1.
    let a: Double

    init?(_ text: String) {
        let s = text.trimmingCharacters(in: .whitespaces).lowercased()
        // two colors, for light and for dark: "#ffffff/#101416" (a / outside
        // the parentheses of rgb(...))
        var depth = 0
        var slash: String.Index?
        for i in s.indices {
            if s[i] == "(" { depth += 1 }
            if s[i] == ")" { depth -= 1 }
            if s[i] == "/" && depth == 0 { slash = i }
        }
        if let slash {
            guard let light = AlangColor(String(s[..<slash])), let dark = AlangColor(String(s[s.index(after: slash)...]))
            else { return nil }
            let l = UIColor(light.color), d = UIColor(dark.color)
            self.init(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? d : l }))
            return
        }
        if s.hasPrefix("#") {
            let digits = Array(s.dropFirst())
            guard digits.allSatisfy(\.isHexDigit) else { return nil }
            var parts: [Double] = []
            switch digits.count {
            case 3, 4:
                parts = digits.map { Double(Int(String($0), radix: 16)! * 17) / 255 }
            case 6, 8:
                parts = stride(from: 0, to: digits.count, by: 2).map {
                    Double(Int(String(digits[$0...$0 + 1]), radix: 16)!) / 255
                }
            default:
                return nil
            }
            self.init(parts[0], parts[1], parts[2], parts.count > 3 ? parts[3] : 1)
        } else if s.hasPrefix("rgb"), let open = s.firstIndex(of: "("), s.hasSuffix(")") {
            let inside = s[s.index(after: open)..<s.index(before: s.endIndex)]
            let words = inside.replacingOccurrences(of: ",", with: " ")
                .replacingOccurrences(of: "/", with: " ")
                .split(separator: " ").map(String.init)
            guard words.count == 3 || words.count == 4 else { return nil }
            var parts: [Double] = []
            for (i, w) in words.enumerated() {
                let percent = w.hasSuffix("%")
                guard let n = Double(percent ? String(w.dropLast()) : w) else { return nil }
                if i < 3 {
                    parts.append(percent ? n / 100 : n / 255)
                } else {
                    parts.append(percent ? n / 100 : n)
                }
            }
            self.init(parts[0], parts[1], parts[2], parts.count > 3 ? parts[3] : 1)
        } else {
            switch s {
            case "primary": self.init(Color.primary)
            case "secondary": self.init(Color.secondary)
            case "accent": self.init(Color.accentColor)
            case "background": self.init(Color(uiColor: .systemBackground))
            case "transparent", "clear": self.init(0, 0, 0, 0)
            default:
                guard let n = AlangColor.names[s] else { return nil }
                self.init(
                    Double((n >> 16) & 255) / 255, Double((n >> 8) & 255) / 255,
                    Double(n & 255) / 255, 1)
            }
        }
    }

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double) {
        let clamp = { (x: Double) in min(max(x, 0), 1) }
        color = Color(.sRGB, red: clamp(r), green: clamp(g), blue: clamp(b), opacity: clamp(a))
        self.a = clamp(a)
    }

    init(_ color: Color) {
        self.color = color
        a = 1
    }

    static let names: [String: Int] = [
        "black": 0x000000, "white": 0xffffff, "red": 0xff0000, "green": 0x008000,
        "blue": 0x0000ff, "gray": 0x808080, "grey": 0x808080, "silver": 0xc0c0c0,
        "orange": 0xffa500, "yellow": 0xffff00, "purple": 0x800080, "pink": 0xffc0cb,
        "brown": 0xa52a2a, "cyan": 0x00ffff, "aqua": 0x00ffff, "magenta": 0xff00ff,
        "fuchsia": 0xff00ff, "navy": 0x000080, "teal": 0x008080, "maroon": 0x800000,
        "olive": 0x808000, "lime": 0x00ff00,
    ]
}

/// A font of ios_draw_text: a size and words, as on a canvas of a web
/// page ("16px", "bold 20px mono", "italic 12px serif").
struct AlangFont {
    var size: CGFloat = 16
    var bold = false
    var italic = false
    var design: Font.Design = .default

    init(_ text: String) {
        for w in text.lowercased().split(separator: " ") {
            let word = String(w)
            let digits = word.hasSuffix("px") || word.hasSuffix("pt") ? String(word.dropLast(2)) : word
            if ["bold", "bolder", "600", "700", "800", "900"].contains(word) {
                bold = true
            } else if ["normal", "lighter", "100", "200", "300", "400", "500"].contains(word) {
                bold = false
            } else if let n = Double(digits), n > 0 {
                size = CGFloat(n)
            } else if word == "italic" || word == "oblique" {
                italic = true
            } else if word == "mono" || word == "monospace" {
                design = .monospaced
            } else if word == "serif" {
                design = .serif
            } else if word == "rounded" {
                design = .rounded
            }
        }
    }

    var font: Font {
        let f = Font.system(size: size, weight: bold ? .bold : .regular, design: design)
        return italic ? f.italic() : f
    }

    /// How far the letters reach above the base line.
    var ascender: CGFloat {
        UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular).ascender
    }
}
