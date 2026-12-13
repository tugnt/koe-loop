import SwiftUI

struct PracticeReviewControls: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let language: AppLanguage
    let playback: PracticeSessionViewModel.ReviewPlayback
    let isPlaying: Bool
    let hasReference: Bool
    let listen: () -> Void
    let playRecording: () -> Void
    let retry: () -> Void
    let complete: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if hasReference {
                audioButton(
                    .reference, title: "Reference audio", playLabel: "Play reference audio",
                    stopLabel: "Stop reference", action: listen)
            }
            audioButton(
                .recording, title: "Your recording", playLabel: "Play your recording",
                stopLabel: "Stop your take", action: playRecording)
            let layout =
                dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button(action: retry) {
                    Label(AppCopy.text("Try again", language: language), systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity).frame(minHeight: 52)
                }.buttonStyle(SecondaryActionStyle())
                Button(action: complete) {
                    Label(AppCopy.text("Complete", language: language), systemImage: "checkmark")
                        .frame(maxWidth: .infinity).frame(minHeight: 52)
                }.buttonStyle(PrimaryActionStyle())
            }
        }
    }

    private func audioButton(
        _ option: PracticeSessionViewModel.ReviewSource,
        title: String, playLabel: String, stopLabel: String, action: @escaping () -> Void
    ) -> some View {
        let active = playback.activeSource == option
        let status: String? =
            if active {
                playback == .playing(option) && isPlaying ? "Playing" : "Waiting for audio…"
            } else if playback == .failed(option) {
                "Retry"
            } else {
                nil
            }

        return Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: active ? "stop.fill" : "play.fill")
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppCopy.text(title, language: language))
                    if let status {
                        Text(AppCopy.text(status, language: language)).font(.subheadline)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .frame(minHeight: 48)
        }
        .buttonStyle(SecondaryActionStyle())
        .accessibilityLabel(AppCopy.text(active ? stopLabel : playLabel, language: language))
        .accessibilityValue(status.map { AppCopy.text($0, language: language) } ?? "")
    }
}
