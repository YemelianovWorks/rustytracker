import SwiftUI

/// A piece of what the app is made of, drawn by a shader.
struct Surface: View, Equatable {
    enum Kind: Equatable { case aluminium, anodised, walnut, plastic, key, ivory, ebony, lamp, display, phosphor, glass }

    let kind: Kind
    var isSunken = false
    var radius: CGFloat = 0
    /// Where the piece was when it appeared. It keeps its marks when it is scrolled.
    @State private var seed: CGPoint?

    nonisolated static func == (one: Surface, other: Surface) -> Bool {
        one.kind == other.kind && one.isSunken == other.isSunken && one.radius == other.radius
    }

    var body: some View {
        GeometryReader { area in
            let place = area.frame(in: .global).origin
            Rectangle()
                .fill(.black)
                .colorEffect(shader(area.size, seed ?? place))
                .onAppear { seed = place }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func shader(_ size: CGSize, _ seed: CGPoint) -> Shader {
        let library = ShaderLibrary.default
        let size = Shader.Argument.float2(size), seed = Shader.Argument.float2(seed)
        let raised = Shader.Argument.float(isSunken ? -1 : 1), radius = Shader.Argument.float(radius)
        func plastic(_ red: Double, _ green: Double, _ blue: Double, lit: Double = 0, behind: Double = 0) -> Shader {
            library.plastic(size, seed, .float3(red, green, blue), raised, radius, .float(lit), .float(behind))
        }
        return switch kind {
        case .aluminium: library.aluminium(size, seed, .float3(0.77, 0.775, 0.775), raised, radius)
        case .anodised: library.aluminium(size, seed, .float3(0.165, 0.17, 0.18), raised, radius)
        case .walnut: library.walnut(size, seed)
        case .plastic: plastic(0.175, 0.17, 0.165)
        case .key: plastic(0.135, 0.13, 0.125, behind: 1)
        case .ivory: plastic(0.90, 0.855, 0.745)
        case .ebony: plastic(0.085, 0.08, 0.078)
        case .lamp: plastic(0.93, 0.47, 0.11, lit: 1)
        case .display: library.display(size, seed, radius)
        case .phosphor: library.phosphor(size, seed, radius)
        case .glass: library.glass(size, seed)
        }
    }
}

/// A key of matte plastic. The lamp behind it shows through the legend, and
/// through the whole key while it is on.
struct Key: ViewModifier {
    var isOn = false
    var isPressed = false

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isOn ? Theme.engraving : Theme.legend)
            .shadow(color: isOn ? .clear : Theme.effect.opacity(isPressed ? 0.6 : 0.28), radius: 2.5)
            .background { Surface(kind: isOn ? .lamp : .key, isSunken: isPressed || isOn, radius: 3).equatable().padding(1) }
            .contentShape(.rect)
    }
}

/// A plate of brushed aluminium. What is written on it is `engraved`.
struct Plate: ViewModifier {
    func body(content: Content) -> some View {
        content.background { Surface(kind: .aluminium, radius: 2).equatable().padding(1) }
    }
}

/// A dark display behind glass.
struct Display: ViewModifier {
    /// The height of the keys above the glass.
    var keys: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // Keys are not behind the glass; what is below them sinks by itself.
            .sunken(keys == 0 ? Recess.display : 0)
            .background { Surface(kind: .display, radius: 3).equatable() }
            .overlay { ZStack { Recess(); Surface(kind: .glass).equatable() }.padding(.top, keys) }
            .clipShape(.rect(cornerRadius: 3))
            .padding(1)
    }
}

/// The machine itself: an aluminium panel between walnut cheeks, which lie where
/// the screen has its rounded corners.
struct Chassis: View {
    var body: some View {
        ZStack {
            Surface(kind: .walnut).equatable().ignoresSafeArea()
            Surface(kind: .aluminium).equatable()
        }
    }
}

struct KeyStyle: ButtonStyle {
    var isOn = false
    var minWidth: CGFloat = 38
    /// Takes an equal share of the row.
    var fills = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .lineLimit(1)
            .opacity(isEnabled ? 1 : 0.35)
            .offset(y: configuration.isPressed ? 1 : 0)
            .padding(.horizontal, fills ? 0 : 6)
            .frame(minWidth: minWidth, maxWidth: fills ? .infinity : nil, maxHeight: .infinity)
            .modifier(Key(isOn: isOn, isPressed: configuration.isPressed))
            .contentShape(.rect)
    }
}

extension Font {
    /// The lettering of road signs and of machines.
    static func panel(_ size: CGFloat, relativeTo style: TextStyle = .body) -> Font { .custom("DINAlternate-Bold", size: size, relativeTo: style) }
}

extension View {
    /// Cut into aluminium: dark, with light on the lower edge of each letter.
    func engraved(_ color: Color = Theme.engraving) -> some View {
        foregroundStyle(color)
            .shadow(color: .white.opacity(0.75), radius: 0, y: 0.8)
            .shadow(color: .black.opacity(0.25), radius: 0.3, y: -0.4)
    }
}

/// A fader in a slot milled into the panel.
struct Fader: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var spokenValue: String?
    /// Called once with the value where the cap is let go.
    var letGo: (Double) -> Void = { _ in }
    /// The value from which a drag moves the cap.
    @GestureState private var start: Double?
    @State private var isMoving = false

    private static let cap: CGFloat = 34

    var body: some View {
        GeometryReader { area in
            let reach = max(area.size.width - Self.cap, 1)
            let part = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack(alignment: .leading) {
                Canvas { context, size in
                    for mark in 0...12 {
                        let x = Self.cap / 2 + reach * CGFloat(mark) / 12
                        let height: CGFloat = mark % 6 == 0 ? 7 : 4
                        for y in [size.height / 2 - 8 - height, size.height / 2 + 8] {
                            context.fill(Path(CGRect(x: x - 0.5, y: y, width: 1, height: height)), with: .color(Theme.engraving))
                            context.fill(Path(CGRect(x: x + 0.5, y: y + 0.5, width: 0.6, height: height)), with: .color(.white.opacity(0.6)))
                        }
                    }
                }
                Surface(kind: .display, radius: 2.5).equatable().frame(height: 6).padding(.horizontal, Self.cap / 2 - 5)
                Surface(kind: .plastic, radius: 3).equatable()
                    .overlay { Rectangle().fill(Theme.note).frame(width: 2) }
                    .overlay { HStack(spacing: 4) { ForEach(0..<6, id: \.self) { _ in Rectangle().fill(.black.opacity(0.35)).frame(width: 1) } } }
                    .frame(width: Self.cap, height: 24)
                    .shadow(color: .black.opacity(0.55), radius: 2, y: 2)
                    .offset(x: reach * part)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 5)
                .updating($start) { drag, start, _ in
                    // The cap is held where it was taken; elsewhere it jumps to the finger.
                    if start == nil { start = isOnCap(drag.startLocation.x, reach) ? value : place(drag.startLocation.x, reach) }
                }
                .onChanged { drag in
                    let from = start ?? (isOnCap(drag.startLocation.x, reach) ? value : place(drag.startLocation.x, reach))
                    isMoving = true
                    value = limited(from + Double(drag.translation.width / reach) * (range.upperBound - range.lowerBound))
                }
                .onEnded { _ in finish(value) })
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                value = place(tap.location.x, reach)
                finish(place(tap.location.x, reach))
            })
        }
        // A list that starts to scroll takes the finger away.
        .onChange(of: start) { if start == nil, isMoving { finish(value) } }
        .frame(minHeight: 32)
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: 1) { Text(name) } onEditingChanged: { if !$0 { letGo(value) } }
                .accessibilityValue(spokenValue ?? "\(Int(value))")
        }
    }

    private func isOnCap(_ x: CGFloat, _ reach: CGFloat) -> Bool {
        abs(x - Self.cap / 2 - reach * (value - range.lowerBound) / (range.upperBound - range.lowerBound)) <= Self.cap / 2 + 6
    }

    private func place(_ x: CGFloat, _ reach: CGFloat) -> Double {
        limited(range.lowerBound + Double((x - Self.cap / 2) / reach) * (range.upperBound - range.lowerBound))
    }

    private func limited(_ value: Double) -> Double { min(max(value.rounded(), range.lowerBound), range.upperBound) }

    private func finish(_ value: Double) {
        isMoving = false
        letGo(value)
    }
}

/// A list on walnut, with rows of black aluminium.
struct PanelList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        List { Group { content }.listRowBackground(Surface(kind: .anodised).equatable()) }.modifier(OnWalnut())
    }
}

struct PanelForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { Group { content }.listRowBackground(Surface(kind: .anodised).equatable()) }.modifier(OnWalnut())
    }
}

/// A choice between a few things, with a key for each.
struct KeyRow<Choice: Hashable>: View {
    let choices: [Choice]
    @Binding var chosen: Choice
    let name: (Choice) -> String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { choice in
                Button { chosen = choice } label: { Text(name(choice)).font(.panel(13, relativeTo: .footnote)).minimumScaleFactor(0.7) }
                    .buttonStyle(KeyStyle(isOn: choice == chosen, fills: true))
                    .accessibilityAddTraits(choice == chosen ? .isSelected : [])
            }
        }
        .frame(height: 38)
    }
}

/// A number set with two keys.
struct KeyStepper: View {
    let title: String
    /// What the number counts.
    var unit = ""
    @Binding var value: Int
    let range: ClosedRange<Int>
    var format = "%3d"

    var body: some View {
        HStack(spacing: 0) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            Text(unit).fixedSize().padding(.trailing, 8)
            Readout(text: String(format: format, value), height: 18).padding(.trailing, 4)
            Button("Less", systemImage: "minus") { value -= 1 }.disabled(value <= range.lowerBound)
            Button("More", systemImage: "plus") { value += 1 }.disabled(value >= range.upperBound)
        }
        .buttonRepeatBehavior(.enabled)
        .buttonStyle(KeyStyle(minWidth: 46))
        .frame(height: 36)
        .accessibilityElement()
        .accessibilityLabel("\(title): \(String(format: format, value).trimmingCharacters(in: .whitespaces)) \(unit)".trimmingCharacters(in: .whitespaces))
        .accessibilityAdjustableAction { direction in
            value = min(max(value + (direction == .increment ? 1 : -1), range.lowerBound), range.upperBound)
        }
    }
}

/// A metal slide switch with a lamp.
struct SlideSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.label.frame(maxWidth: .infinity, alignment: .leading)
            Surface(kind: configuration.isOn ? .lamp : .display, radius: 4).frame(width: 8, height: 8)
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Surface(kind: .display, radius: 5).equatable()
                Surface(kind: .aluminium, radius: 3).equatable().frame(width: 25).padding(3)
            }
            .frame(width: 54, height: 28)
        }
        .contentShape(.rect)
        .onTapGesture { withAnimation(.snappy(duration: 0.15)) { configuration.isOn.toggle() } }
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

private struct OnWalnut: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.panel(17))
            .foregroundStyle(Theme.note)
            .scrollContentBackground(.hidden)
            .background { Surface(kind: .walnut).equatable().ignoresSafeArea() }
            .tint(Theme.effect)
            .toggleStyle(SlideSwitch())
            .modifier(MenuHost(avoidsKeyboard: true))
            .preferredColorScheme(.dark)
    }
}
