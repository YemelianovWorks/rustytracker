import SwiftUI

/// Colours of the tracker screen: lamps and paint, on what Materials.swift draws.
enum Theme {
    static let chrome = Color(red: 0.27, green: 0.26, blue: 0.24)
    static let light = Color(red: 0.58, green: 0.55, blue: 0.50)
    static let shade = Color(red: 0.13, green: 0.12, blue: 0.11)
    static let ink = Color(red: 0.04, green: 0.04, blue: 0.04)

    static let note = Color(red: 0.96, green: 0.94, blue: 0.89)
    static let instrument = Color(red: 0.53, green: 0.72, blue: 1.0)
    static let volume = Color(red: 0.45, green: 0.86, blue: 0.62)
    static let effect = Color(red: 1.0, green: 0.72, blue: 0.40)
    static let cursor = Color(red: 1.0, green: 0.38, blue: 0.27)
    /// Neighbouring samples get colours far apart.
    static func sample(_ slot: Int) -> Color {
        Color(hue: (0.58 + Double(slot) * 0.382).truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.95)
    }
    static let playing = Color(red: 0.42, green: 0.25, blue: 0.08)
    /// Letters of a key with a lamp behind them.
    static let legend = Color(red: 1.0, green: 0.87, blue: 0.68)
    /// What the beam of an oscilloscope leaves.
    static let phosphor = Color(red: 0.36, green: 1.0, blue: 0.56)
    /// Letters cut into aluminium.
    static let engraving = Color(red: 0.10, green: 0.10, blue: 0.11)
    /// Red paint on aluminium.
    static let paint = Color(red: 0.62, green: 0.10, blue: 0.07)
}
