import SwiftUI

/// Pages in a sheet that lead to each other, each with a `panelBar`.
struct PanelPages<Page: View>: View {
    @ViewBuilder let page: Page

    var body: some View {
        NavigationStack { page.background { SwipeBack() } }
            .modifier(MenuHost(avoidsKeyboard: true))
            .preferredColorScheme(.dark)
            .tint(Theme.effect)
    }
}

extension View {
    /// The top of a page: an engraved title between keys.
    func panelBar(_ title: String, @ViewBuilder leading: () -> some View = { EmptyView() },
                  @ViewBuilder trailing: () -> some View = { EmptyView() }) -> some View {
        safeAreaInset(edge: .top, spacing: 0) { PanelBar(title: title, leading: leading(), trailing: trailing()) }
            .toolbar(.hidden, for: .navigationBar)
    }

    /// The top of a page that another one led to.
    func panelBarWithBack(_ title: String) -> some View { modifier(BarWithBack(title: title)) }
}

/// A key of a bar.
struct BarKey: View {
    let title: String
    let act: () -> Void

    var body: some View { Button(action: act) { Text(title).font(.panel(15, relativeTo: .subheadline)) } }
}

private struct BarWithBack: ViewModifier {
    let title: String
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.panelBar(title, leading: { Button("Back", systemImage: "chevron.left") { dismiss() } })
    }
}

private struct PanelBar<Leading: View, Trailing: View>: View {
    let title: String
    let leading: Leading
    let trailing: Trailing

    var body: some View {
        ZStack {
            Text(title).font(.panel(18, relativeTo: .headline)).engraved().lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 76)
                .accessibilityAddTraits(.isHeader)
            HStack { leading; Spacer(); trailing }
        }
        .buttonStyle(KeyStyle(minWidth: 56))
        .foregroundStyle(Theme.note)
        .frame(height: 38)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background { Surface(kind: .aluminium).equatable().ignoresSafeArea(edges: .top) }
        .overlay(alignment: .bottom) { Color.black.opacity(0.6).frame(height: 1) }
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField(prompt, text: $text)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .accessibilityAddTraits(.isSearchField)
            if !text.isEmpty {
                Button("Clear the search", systemImage: "xmark.circle.fill") { text = "" }.labelStyle(.iconOnly).buttonStyle(.plain)
            }
        }
        .font(.panel(16))
        .foregroundStyle(Theme.effect)
        .padding(.horizontal, 10)
        .frame(height: 40)
        .modifier(Display())
        .padding(.horizontal, 12)
        .padding(.bottom, 9)
        .background { Surface(kind: .aluminium).equatable() }
    }
}

/// Without its own bar, a navigation stack no longer goes back with a swipe unless
/// something allows it.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            allow(navigationController?.interactivePopGestureRecognizer)
            // This one starts anywhere, as in a sheet on an iPad, which does not
            // reach the edge of the screen.
            if #available(iOS 26, *) { allow(navigationController?.interactiveContentPopGestureRecognizer) }
        }

        private func allow(_ recognizer: UIGestureRecognizer?) {
            recognizer?.delegate = self
            recognizer?.isEnabled = true
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}
