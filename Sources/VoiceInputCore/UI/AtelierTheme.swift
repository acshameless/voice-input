import AppKit
import SwiftUI

/// Shared Vienna Secession / Atelier visual tokens aligned 1-to-1 with https://voice.shameless.top.
public enum AtelierTheme {
    // Core brand palette from site/index.html
    public static let emerald = NSColor(srgbRed: 13/255, green: 53/255, blue: 46/255, alpha: 1.0)         // #0D352E
    public static let emeraldDeep = NSColor(srgbRed: 8/255, green: 36/255, blue: 31/255, alpha: 1.0)     // #08241F
    public static let parchment = NSColor(srgbRed: 245/255, green: 240/255, blue: 228/255, alpha: 1.0)   // #F5F0E4
    public static let parchmentTint = NSColor(srgbRed: 235/255, green: 227/255, blue: 209/255, alpha: 1.0) // #EBE3D1
    public static let gold = NSColor(srgbRed: 198/255, green: 154/255, blue: 75/255, alpha: 1.0)         // #C69A4B
    public static let goldBright = NSColor(srgbRed: 231/255, green: 201/255, blue: 131/255, alpha: 1.0)  // #E7C983
    public static let goldInk = NSColor(srgbRed: 132/255, green: 96/255, blue: 30/255, alpha: 1.0)       // #84601E
    public static let ivory = NSColor(srgbRed: 248/255, green: 243/255, blue: 232/255, alpha: 1.0)       // #F8F3E8
    public static let ivoryMuted = NSColor(srgbRed: 198/255, green: 212/255, blue: 205/255, alpha: 1.0)  // #C6D4CD
    public static let statusRed = NSColor(srgbRed: 229/255, green: 72/255, blue: 77/255, alpha: 1.0)     // #E5484D
    public static let statusGreen = NSColor(srgbRed: 47/255, green: 168/255, blue: 102/255, alpha: 1.0)  // #2FA866

    // Adaptive Settings surfaces that harmonize with both macOS Light & Dark appearances
    public static var settingsBackground: NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 12/255, green: 28/255, blue: 25/255, alpha: 1.0)
                : parchment
        }
    }

    public static var cardBackground: NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 16/255, green: 42/255, blue: 37/255, alpha: 1.0)
                : NSColor(srgbRed: 252/255, green: 249/255, blue: 242/255, alpha: 1.0)
        }
    }

    public static var cardBorder: NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? gold.withAlphaComponent(0.30)
                : goldInk.withAlphaComponent(0.22)
        }
    }

    public static var accentText: NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? goldBright : goldInk
        }
    }

    /// Editorial serif display font matching Cormorant Garamond / Noto Serif SC feel on macOS.
    public static func displayFont(size: CGFloat, weight: NSFont.Weight = .semibold) -> NSFont {
        if let descriptor = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(.serif),
           let serif = NSFont(descriptor: descriptor, size: size) {
            return serif
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }
}
