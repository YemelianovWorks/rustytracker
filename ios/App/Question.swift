import SwiftUI

/// Something the app asks or tells, over everything in a window or a sheet.
struct Question {
    struct Answer {
        let title: String
        var role: ButtonRole?
        var act: () -> Void = {}

        static var cancel: Answer { Answer(title: "Cancel", role: .cancel) }
    }

    struct Field {
        let name: String
        let text: Binding<String>
        var keyboard = UIKeyboardType.default
    }

    let title: String
    let message: String
    let field: Field?
    let answers: [Answer]
}

extension View {
    /// Needs a `MenuHost` around it.
    func asks(_ title: String, _ message: String = "", when isAsking: Binding<Bool>, field: Question.Field? = nil,
              answers: [Question.Answer] = [.init(title: "OK")]) -> some View {
        modifier(Asking(question: Question(title: title, message: message, field: field, answers: answers), isAsking: isAsking))
    }
}

private struct Asking: ViewModifier {
    let question: Question
    @Binding var isAsking: Bool
    @Environment(OpenMenu.self) private var host: OpenMenu?
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content.onChange(of: isAsking, initial: true) {
            if isAsking {
                host?.ask(question, id: id) { isAsking = false }
            } else {
                host?.withdraw(id)
            }
        }
    }
}

struct QuestionPanel: View {
    let question: Question
    let answer: (Question.Answer) -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().contentShape(.rect).accessibilityHidden(true)
            VStack(spacing: 14) {
                Text(question.title).font(.panel(19, relativeTo: .headline)).accessibilityAddTraits(.isHeader)
                if !question.message.isEmpty {
                    ViewThatFits(in: .vertical) {
                        message
                        ScrollView { message }
                    }
                }
                if let field = question.field {
                    TextField(field.name, text: field.text)
                        .keyboardType(field.keyboard)
                        .focused($isTyping)
                        .foregroundStyle(Theme.effect)
                        .padding(.horizontal, 10)
                        .frame(height: 42)
                        .modifier(Display())
                }
                HStack(spacing: 0) {
                    ForEach(question.answers, id: \.title) { choice in
                        Button { answer(choice) } label: {
                            Text(choice.title).font(.panel(16)).minimumScaleFactor(0.7)
                                .foregroundStyle(choice.role == .destructive ? Theme.cursor : Theme.note)
                        }
                        .buttonStyle(KeyStyle(fills: true))
                    }
                }
                .frame(height: 48)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.note)
            .padding(16)
            .background { Surface(kind: .anodised, radius: 8).equatable() }
            .clipShape(.rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(0.7)) }
            .shadow(color: .black.opacity(0.7), radius: 14, y: 8)
            .frame(maxWidth: 360)
            .padding(12)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("question")
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { if let cancel = question.answers.first(where: { $0.role == .cancel }) ?? question.answers.first { answer(cancel) } }
        }
        .onAppear { isTyping = question.field != nil }
    }

    private var message: some View { Text(question.message).font(.panel(15)).fixedSize(horizontal: false, vertical: true) }
}
