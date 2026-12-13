import SwiftUI

enum Theme {
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let hero = Color(uiColor: .systemIndigo).opacity(0.09)
    static let ink = Color(uiColor: .systemIndigo)
    static let actionFill = Color(red: 0.27, green: 0.24, blue: 0.69)
    static let primaryText = Color.primary
    static let muted = Color.secondary
    static let line = Color(uiColor: .separator)
    static let recording = Color(uiColor: .systemRed)
    static let recordingFill = Color(red: 0.67, green: 0.16, blue: 0.23)
}

struct PrimaryActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12).foregroundStyle(.white)
            .background(
                Theme.actionFill.opacity(configuration.isPressed ? 0.78 : 1), in: RoundedRectangle(cornerRadius: 17))
    }
}

struct SecondaryActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12).foregroundStyle(Theme.ink)
            .background(
                Theme.surface.opacity(configuration.isPressed ? 0.68 : 1), in: RoundedRectangle(cornerRadius: 17)
            )
            .overlay(RoundedRectangle(cornerRadius: 17).stroke(Theme.line, lineWidth: 1))
    }
}

struct RecordingActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12).foregroundStyle(.white)
            .background(
                Theme.recordingFill.opacity(configuration.isPressed ? 0.76 : 1), in: RoundedRectangle(cornerRadius: 17))
    }
}
