import SwiftUI

/// The one menu that is open in a window or a sheet, and what is asked there.
@MainActor @Observable
final class OpenMenu {
    struct Shown {
        let id = UUID()
        let anchor: CGRect
        let content: () -> AnyView
    }

    fileprivate(set) var shown: Shown?

    fileprivate func open(at anchor: CGRect, _ content: @escaping () -> AnyView) { shown = Shown(anchor: anchor, content: content) }
    fileprivate func close() { shown = nil }

    fileprivate struct Asked: Identifiable {
        let id: UUID
        let question: Question
        let end: () -> Void
    }

    /// The first one is shown, the others wait.
    fileprivate var asked: [Asked] = []

    func ask(_ question: Question, id: UUID, end: @escaping () -> Void) {
        withdraw(id)
        close()
        asked.append(Asked(id: id, question: question, end: end))
    }

    func withdraw(_ id: UUID) { asked.removeAll { $0.id == id } }
}

/// A key that opens a menu of the app's own make.
struct PanelMenu<Content: View, Face: View>: View {
    @ViewBuilder let content: () -> Content
    @ViewBuilder let label: Face
    @Environment(OpenMenu.self) private var menu: OpenMenu?
    @State private var frame = CGRect.zero

    var body: some View {
        Button { menu?.open(at: frame) { AnyView(content()) } } label: { label }
            .buttonStyle(.plain)
            .modifier(FrameReader(frame: $frame))
    }
}

/// Opens a menu when it is held, and acts when it is tapped.
struct HeldMenu<Content: View>: ViewModifier {
    let name: String
    let tapped: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(OpenMenu.self) private var menu: OpenMenu?
    @Environment(\.isEnabled) private var isEnabled
    @State private var frame = CGRect.zero

    func body(content row: Self.Content) -> some View {
        row
            .contentShape(.rect)
            .modifier(FrameReader(frame: $frame))
            .onTapGesture { if isEnabled { tapped() } }
            .onLongPressGesture(minimumDuration: 0.4) { open() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tapped() }
            .accessibilityAction(named: name, open)
    }

    private func open() {
        guard isEnabled else { return }
        menu?.open(at: frame) { AnyView(content()) }
    }
}

private struct FrameReader: ViewModifier {
    @Binding var frame: CGRect

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}

/// Draws the open menu and questions over everything in a window or a sheet.
struct MenuHost: ViewModifier {
    /// Whether the view makes room for the keyboard, for text fields of its own.
    var avoidsKeyboard = false
    @State private var menu = OpenMenu()

    func body(content: Content) -> some View {
        ZStack {
            withMenu(content).ignoresSafeArea(.keyboard, edges: avoidsKeyboard ? [] : .bottom)
            if let asked = menu.asked.first {
                QuestionPanel(question: asked.question) { answer in
                    menu.withdraw(asked.id)
                    asked.end()
                    answer.act()
                }
                .id(asked.id)
            }
        }
    }

    private func withMenu(_ content: Content) -> some View {
        content
            .environment(menu)
            .overlay {
                ZStack {
                    if let shown = menu.shown {
                        MenuPanel(shown: shown, close: { menu.close() }).id(shown.id)
                    }
                }
                // A menu on its way out must not take the next touch.
                .allowsHitTesting(menu.shown != nil)
            }
    }
}

private struct MenuPanel: View {
    let shown: OpenMenu.Shown
    let close: @MainActor @Sendable () -> Void
    @State private var height: CGFloat = 0
    /// Where the menu opened. It grows from there, so that rows stay under the finger.
    @State private var opened: CGFloat?

    private static let width: CGFloat = 270
    private static let margin: CGFloat = 6
    /// Room to scroll in when rows fold out near the bottom of the screen.
    private static let leastHeight: CGFloat = 260

    var body: some View {
        GeometryReader { area in
            let origin = area.frame(in: .global).origin
            let anchor = shown.anchor.offsetBy(dx: -origin.x, dy: -origin.y)
            let most = area.size.height - 2 * Self.margin
            let place = min(opened ?? top(anchor, min(height, most), area.size.height), max(most - Self.leastHeight, Self.margin))
            let shownHeight = min(height, area.size.height - Self.margin - place)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.35).ignoresSafeArea().contentShape(.rect).onTapGesture(perform: close)
                    .accessibilityHidden(true)
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 0) { shown.content() }
                            .padding(.vertical, 6)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .environment(\.revealInMenu) { id in scroll.scrollTo(id, anchor: .top) }
                }
                .frame(width: Self.width, height: shownHeight)
                .background { Surface(kind: .anodised, radius: 8).equatable() }
                .clipShape(.rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(0.7)) }
                .shadow(color: .black.opacity(0.7), radius: 14, y: 8)
                .offset(x: min(max(anchor.midX - Self.width / 2, Self.margin), max(area.size.width - Self.width - Self.margin, Self.margin)),
                        y: place)
                .opacity(opened == nil ? 0 : 1)
                .onChange(of: height) { if opened == nil { opened = top(anchor, min(height, most), area.size.height) } }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("menu")
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape, close)
            }
        }
        .foregroundStyle(Theme.note)
        .buttonStyle(MenuRow())
        .environment(\.closeMenu, close)
    }

    /// Below the key if there is room, else above, else wherever it fits.
    private func top(_ anchor: CGRect, _ height: CGFloat, _ available: CGFloat) -> CGFloat {
        if anchor.maxY + 4 + height <= available - Self.margin { return anchor.maxY + 4 }
        if anchor.minY - 4 - height >= Self.margin { return anchor.minY - 4 - height }
        return max(available - Self.margin - height, Self.margin)
    }
}

private struct CloseMenuKey: EnvironmentKey { static let defaultValue: @MainActor @Sendable () -> Void = {} }
private struct RevealKey: EnvironmentKey { static let defaultValue: @MainActor @Sendable (UUID) -> Void = { _ in } }

private extension EnvironmentValues {
    var closeMenu: @MainActor @Sendable () -> Void { get { self[CloseMenuKey.self] } set { self[CloseMenuKey.self] = newValue } }
    var revealInMenu: @MainActor @Sendable (UUID) -> Void { get { self[RevealKey.self] } set { self[RevealKey.self] = newValue } }
}

// MARK: Rows

/// A row that closes the menu before it acts, so that a dialog can follow.
private struct MenuRow: PrimitiveButtonStyle {
    @Environment(\.closeMenu) private var close

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) { close(); configuration.trigger() } label: { configuration.label }
            .buttonStyle(MenuRowFace())
    }
}

private struct MenuRowFace: ButtonStyle {
    var isIndented = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(MenuLabel())
            .font(.panel(16))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.horizontal, 14)
            .foregroundStyle(configuration.role == .destructive ? Theme.cursor : Theme.note)
            .opacity(isEnabled ? 1 : 0.35)
            .background(configuration.isPressed ? Theme.playing : .clear)
            .contentShape(.rect)
    }
}

private struct MenuLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.foregroundStyle(Theme.effect).frame(width: 24)
            configuration.title
        }
    }
}

/// A line cut across the menu.
struct MenuLine: View {
    var body: some View {
        VStack(spacing: 0) {
            Color.black.opacity(0.8).frame(height: 1)
            Color.white.opacity(0.14).frame(height: 1)
        }
        .padding(.vertical, 5)
        .accessibilityHidden(true)
    }
}

/// Rows that a row of the menu folds out.
struct MenuFold<Content: View>: View {
    let title: String
    let image: String
    @ViewBuilder let content: Content
    @State private var isOpen = false
    @State private var id = UUID()
    @Environment(\.revealInMenu) private var reveal

    var body: some View {
        VStack(spacing: 0) {
            Button { isOpen.toggle() } label: {
                HStack {
                    Label(title, systemImage: image)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(Theme.light).rotationEffect(.degrees(isOpen ? 180 : 0))
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(MenuRowFace())
            .accessibilityLabel(title)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                VStack(spacing: 0) { content }
                    .padding(.leading, 14)
                    .background(.black.opacity(0.35))
            }
        }
        .id(id)
        .onChange(of: isOpen) {
            guard isOpen else { return }
            reveal(id)
        }
    }
}

/// A choice between rows, with a lamp at the one that is on.
struct MenuChoice<Choice: Hashable>: View {
    let choices: [Choice]
    @Binding var chosen: Choice
    let name: (Choice) -> String

    var body: some View {
        ForEach(choices, id: \.self) { choice in
            Button { chosen = choice } label: {
                HStack(spacing: 12) {
                    Surface(kind: choice == chosen ? .lamp : .display, radius: 4).frame(width: 9, height: 9)
                    Text(name(choice))
                }
            }
            .accessibilityAddTraits(choice == chosen ? .isSelected : [])
        }
    }
}

/// The things used most, side by side as keys.
struct MenuKeys<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .buttonStyle(MenuKey())
            .frame(height: 54)
            .padding(.horizontal, 6)
            .padding(.bottom, 4)
    }
}

private struct MenuKey: PrimitiveButtonStyle {
    @Environment(\.closeMenu) private var close

    func makeBody(configuration: Configuration) -> some View {
        Button { close(); configuration.trigger() } label: { configuration.label.labelStyle(Stacked()) }
            .buttonStyle(Face())
    }

    private struct Stacked: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            VStack(spacing: 4) {
                configuration.icon.foregroundStyle(Theme.effect)
                configuration.title.font(.panel(11, relativeTo: .caption2)).minimumScaleFactor(0.7)
            }
        }
    }

    private struct Face: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .lineLimit(1)
                .opacity(isEnabled ? 1 : 0.35)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(Key(isPressed: configuration.isPressed))
        }
    }
}

/// A key that shows what is chosen and opens the choices.
struct MenuPicker<Choice: Hashable>: View {
    let name: String
    let choices: [Choice]
    @Binding var chosen: Choice
    let text: (Choice) -> String

    var body: some View {
        PanelMenu {
            MenuChoice(choices: choices, chosen: $chosen, name: text)
        } label: {
            HStack(spacing: 6) {
                Text(text(chosen)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small).foregroundStyle(Theme.effect)
            }
            .font(.panel(15))
            .foregroundStyle(Theme.effect)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .modifier(Display())
            .contentShape(.rect)
        }
        .accessibilityLabel(name)
        .accessibilityValue(text(chosen))
    }
}
