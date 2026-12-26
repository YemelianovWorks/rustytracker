import SwiftUI

/// Colours of the tracker screen: slate metal around a dark pattern.
enum Theme {
    static let chrome = Color(red: 0.23, green: 0.24, blue: 0.34)
    static let light = Color(red: 0.45, green: 0.47, blue: 0.62)
    static let shade = Color(red: 0.11, green: 0.11, blue: 0.18)
    static let ink = Color(red: 0.04, green: 0.04, blue: 0.08)

    static let note = Color(red: 0.93, green: 0.92, blue: 1.0)
    static let instrument = Color(red: 0.53, green: 0.72, blue: 1.0)
    static let volume = Color(red: 0.45, green: 0.86, blue: 0.62)
    static let effect = Color(red: 1.0, green: 0.72, blue: 0.40)
    static let cursor = Color(red: 1.0, green: 0.42, blue: 0.52)
    /// Neighbouring samples get colours far apart.
    static func sample(_ slot: Int) -> Color {
        Color(hue: (0.58 + Double(slot) * 0.382).truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.95)
    }
    static let playing = Color(red: 0.36, green: 0.39, blue: 0.68)
}

/// Raised edges, or sunken ones while pressed, like a tracker's own buttons.
struct Bevel: ViewModifier {
    var isSunken = false
    var fill = Theme.chrome

    func body(content: Content) -> some View {
        content.background {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(fill))
                var topLeft = Path()
                topLeft.move(to: CGPoint(x: 0.5, y: size.height))
                topLeft.addLine(to: CGPoint(x: 0.5, y: 0.5))
                topLeft.addLine(to: CGPoint(x: size.width, y: 0.5))
                var bottomRight = Path()
                bottomRight.move(to: CGPoint(x: size.width - 0.5, y: 0))
                bottomRight.addLine(to: CGPoint(x: size.width - 0.5, y: size.height - 0.5))
                bottomRight.addLine(to: CGPoint(x: 0, y: size.height - 0.5))
                context.stroke(topLeft, with: .color(isSunken ? Theme.shade : Theme.light))
                context.stroke(bottomRight, with: .color(isSunken ? Theme.light : Theme.shade))
            }
        }
    }
}

struct BevelButtonStyle: ButtonStyle {
    var isOn = false
    var minWidth: CGFloat = 38
    /// Takes an equal share of the row.
    var fills = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .lineLimit(1)
            .padding(.horizontal, fills ? 0 : 6)
            .frame(minWidth: minWidth, maxWidth: fills ? .infinity : nil, maxHeight: .infinity)
            .foregroundStyle(isEnabled ? Theme.note : Theme.light)
            .modifier(Bevel(isSunken: configuration.isPressed || isOn, fill: configuration.isPressed || isOn ? Theme.playing : Theme.chrome))
            .contentShape(.rect)
    }
}
