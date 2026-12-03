import SwiftUI

enum CommanderStyle {
    static let chrome = Color(white: 0.925)
    static let border = Color(white: 0.66)
    static let folder = Color(red: 0.84, green: 0.59, blue: 0.12)
    static let green = Color(red: 0.30, green: 0.57, blue: 0.20)
    static let blue = Color(red: 0.22, green: 0.47, blue: 0.76)
}

struct CommanderToolButton: View {
    let icon: String
    let help: String
    var color: Color = CommanderStyle.blue
    var selected = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(disabled ? Color.gray.opacity(0.45) : color)
                .frame(width: 31, height: 25)
                .background(selected ? Color.white.opacity(0.9) : .clear, in: RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help).disabled(disabled)
    }
}

struct CommanderToolGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 3).padding(.vertical, 1)
            .background(LinearGradient(colors: [Color(white: 0.96), CommanderStyle.chrome], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.black.opacity(0.09)))
    }
}

struct CommanderActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity).frame(height: 27)
            .background(Color(white: configuration.isPressed ? 0.79 : 0.88), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
    }
}
