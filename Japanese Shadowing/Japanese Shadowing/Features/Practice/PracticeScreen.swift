import SwiftUI
import UIKit

struct PracticeDestination: Hashable {
    let dialogue: Dialogue
    let clip: PracticeClip?
    let lessonID: Int
    let lessonNo: Int
    let lessonTitle: String
    let partNumber: Int
    let partTitle: String
    let dialoguePosition: Int
    let dialogueCount: Int
}

struct PracticeScreen: View {
    let destination: PracticeDestination
    let language: AppLanguage
    @State private var model: PracticeSessionViewModel
    @State private var navigationGuard: PracticeNavigationGuard
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var audio: AudioController
    @State private var discardAction: DiscardAction?
    @State private var showsTranscript = true
    @State private var showsTranslation = false
    @State private var isSeeking = false
    @State private var seekPosition = 0.0

    init(
        destination: PracticeDestination, language: AppLanguage, history: PracticeHistoryStore,
        navigationGuard: PracticeNavigationGuard
    ) {
        self.language = language
        self.destination = destination
        _navigationGuard = State(initialValue: navigationGuard)
        let controller = AudioController()
        _audio = State(initialValue: controller)
        _model = State(
            initialValue: PracticeSessionViewModel(
                dialogue: destination.dialogue, clip: destination.clip, lessonID: destination.lessonID,
                lessonNo: destination.lessonNo,
                lessonTitle: destination.lessonTitle, language: language, audio: controller, history: history,
                onExitProtectionChange: { navigationGuard.updateTakeProtection($0) }
            ))
    }

    private var dialogue: Dialogue { destination.dialogue }
    private var clipDuration: Double {
        guard let range = destination.clip?.range else { return 0.1 }
        return max(0.1, range.upperBound - range.lowerBound)
    }
    private var canControlReference: Bool { model.phase == .ready || model.phase == .listening }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                transcriptActions
                transcript
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .scrollBounceBehavior(.always)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            audioPanel
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    requestBackNavigation()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 19, weight: .medium))
                        .frame(width: 44, height: 44)
                        .background(Theme.surface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppCopy.text("Back", language: language))
            }

            ToolbarItem(placement: .principal) {
                Text(AppCopy.text("Practice", language: language))
                    .font(.headline)
            }

            ToolbarItem(placement: .topBarTrailing) {
                if model.phase == .completed {
                    Button(AppCopy.text("common.done", language: language)) { dismiss() }
                } else {
                    Menu {
                        Button(AppCopy.text("Restart audio", language: language), systemImage: "arrow.counterclockwise")
                        {
                            model.seekReference(to: 0)
                        }
                        .disabled(!canControlReference)

                        Button(
                            AppCopy.text(showsTranscript ? "Hide text" : "Show text", language: language),
                            systemImage: showsTranscript ? "eye.slash" : "eye"
                        ) {
                            showsTranscript.toggle()
                        }

                        Button(
                            AppCopy.text(
                                showsTranslation ? "Hide translation" : "Show translation", language: language),
                            systemImage: "character.bubble"
                        ) {
                            showsTranslation.toggle()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .background(Theme.surface, in: Circle())
                    }
                    .accessibilityLabel(AppCopy.text("More options", language: language))
                }
            }
        }
        .alert(AppCopy.text("practice.discardConfirmation", language: language), isPresented: discardAlertPresented) {
            Button(discardConfirmationTitle, role: .destructive) { confirmDiscardAction() }
            Button(AppCopy.text("Cancel", language: language), role: .cancel) { discardAction = nil }
        } message: {
            Text(
                AppCopy.text("This recording is not saved yet. Leaving practice will delete it.", language: language))
        }
        .onAppear { navigationGuard.updateTakeProtection(model.phase.protectsUnfinishedTake) }
        .onChange(of: navigationGuard.exitRequestID) { _, _ in
            guard model.phase.protectsUnfinishedTake, model.phase != .saving else { return }
            discardAction = .leave
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .saving { discardAction = nil }
        }
        .onDisappear(perform: model.closeAudioForNavigationIfSafe)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.backgrounded() }
        }
        .onChange(of: audio.referenceElapsed) { _, elapsed in
            if !isSeeking { seekPosition = elapsed }
        }
    }

    private enum DiscardAction {
        case leave
        case retry
    }

    private var discardAlertPresented: Binding<Bool> {
        Binding(
            get: { discardAction != nil },
            set: { if !$0 { discardAction = nil } }
        )
    }

    private var discardConfirmationTitle: String {
        switch discardAction {
        case .leave: AppCopy.text("practice.discardTake", language: language)
        case .retry: AppCopy.text("Discard and record again", language: language)
        case nil: AppCopy.text("practice.discardTake", language: language)
        }
    }

    private func requestBackNavigation() {
        guard model.phase != .saving else { return }
        guard navigationGuard.protectsUnfinishedTake else {
            dismiss()
            return
        }
        discardAction = .leave
    }

    private func requestRetry() {
        if navigationGuard.protectsUnfinishedTake {
            discardAction = .retry
        } else {
            Task { await model.retry() }
        }
    }

    private func confirmDiscardAction() {
        guard model.phase.protectsUnfinishedTake, model.phase != .saving else {
            discardAction = nil
            return
        }
        let action = discardAction
        discardAction = nil
        switch action {
        case .leave:
            model.discardTakeForExit()
            dismiss()
        case .retry:
            Task { await model.retry() }
        case nil:
            break
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !destination.lessonTitle.isEmpty {
                Text(destination.lessonTitle)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(partHeading)
                .font(.subheadline)
                .foregroundStyle(Theme.muted)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    dialogueHeading
                        .frame(maxWidth: .infinity, alignment: .leading)
                    dialoguePosition
                }

                VStack(alignment: .leading, spacing: 4) {
                    dialogueHeading
                    dialoguePosition
                }
            }
            .padding(.top, 8)
        }
        .accessibilityElement(children: .contain)
    }

    private var dialogueHeading: some View {
        Text(AppCopy.text("Dialogue %lld", language: language, dialogue.dialogueNo))
            .font(.largeTitle.weight(.bold))
            .foregroundStyle(Theme.primaryText)
            .accessibilityAddTraits(.isHeader)
    }

    private var dialoguePosition: some View {
        Text("\(destination.dialoguePosition) / \(destination.dialogueCount)")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(Theme.muted)
            .accessibilityLabel("\(destination.dialoguePosition) / \(destination.dialogueCount)")
    }

    private var partHeading: String {
        let prefix = "Phần \(destination.partNumber) · "
        let rawDifficulty =
            destination.partTitle.hasPrefix(prefix)
            ? String(destination.partTitle.dropFirst(prefix.count))
            : ""
        let difficulty: String
        switch rawDifficulty {
        case "Trung cấp": difficulty = AppCopy.text("Intermediate", language: language)
        case "上級", "Thượng cấp": difficulty = AppCopy.text("Advanced", language: language)
        default: difficulty = rawDifficulty
        }
        let part = AppCopy.text("Part %lld", language: language, destination.partNumber)
        return difficulty.isEmpty ? part : "\(part) · \(difficulty)"
    }

    private var transcriptActions: some View {
        HStack(spacing: 16) {
            Button {
                showsTranscript.toggle()
            } label: {
                Label(
                    AppCopy.text(showsTranscript ? "Hide text" : "Show text", language: language),
                    systemImage: showsTranscript ? "eye" : "eye.slash"
                )
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            Button {
                showsTranslation.toggle()
            } label: {
                HStack(spacing: 7) {
                    Text(AppCopy.text("Translation", language: language))
                    Image(systemName: showsTranslation ? "minus" : "plus")
                        .font(.caption.weight(.semibold))
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Theme.ink)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    private var transcript: some View {
        let spokenLines = dialogue.spokenLines
        return Group {
            if showsTranscript {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(spokenLines) { line in
                        HStack(alignment: .top, spacing: 16) {
                            if !line.speaker.isEmpty {
                                Text(line.speaker)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.muted)
                                    .frame(width: 20, alignment: .leading)
                                    .padding(.top, 7)
                            }

                            VStack(alignment: .leading, spacing: 7) {
                                Text(line.textJa)
                                    .font(.title3.weight(.medium))
                                    .foregroundStyle(Theme.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)

                                if showsTranslation && !line.vi.isEmpty {
                                    Text(line.vi)
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 17)

                        if line.id != spokenLines.last?.id {
                            Theme.line.frame(height: 1)
                                .accessibilityHidden(true)
                        }
                    }
                }
            } else {
                Text(AppCopy.text("Transcript hidden", language: language))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            }
        }
    }

    private var audioPanel: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(practiceStep)
                    .font(.headline)
                Spacer()
                Text(playerStatus)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }

            if let message = model.displayedErrorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
            }

            if showsTimeline {
                Slider(value: $seekPosition, in: 0...clipDuration) { editing in
                    isSeeking = editing
                    if !editing { model.seekReference(to: seekPosition) }
                }
                .tint(Theme.ink)
                .disabled(!canControlReference)
                .accessibilityLabel(AppCopy.text("Audio position", language: language))

                HStack {
                    Text(timeLabel(isSeeking ? seekPosition : audio.referenceElapsed))
                    Spacer()
                    Text(timeLabel(clipDuration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.muted)
            }

            phaseControls
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background(Theme.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private var practiceStep: String {
        switch model.phase {
        case .startingRecording, .recording, .finalizing, .failure: AppCopy.text("Speak", language: language)
        case .reviewing, .saving, .completed: AppCopy.text("Review", language: language)
        case .ready where destination.clip == nil: AppCopy.text("Speak", language: language)
        default: AppCopy.text("Listen", language: language)
        }
    }

    private var showsTimeline: Bool {
        switch model.phase {
        case .ready, .startingPlayback, .listening: destination.clip != nil
        default: false
        }
    }

    private var playerStatus: String {
        switch model.phase {
        case .startingPlayback, .startingRecording, .finalizing:
            AppCopy.text("Getting ready…", language: language)
        case .ready:
            AppCopy.text("Ready", language: language)
        case .listening:
            audio.isPlaying ? AppCopy.text("Playing", language: language) : AppCopy.text("Paused", language: language)
        case .recording:
            AppCopy.text("Recording", language: language)
        case .reviewing:
            AppCopy.text("Reviewing your take", language: language)
        case .saving:
            AppCopy.text("Saving practice…", language: language)
        case .completed:
            AppCopy.text("Completed", language: language)
        case .failure:
            AppCopy.text("Audio unavailable", language: language)
        }
    }

    @ViewBuilder
    private var phaseControls: some View {
        switch model.phase {
        case .ready, .startingPlayback, .listening:
            if destination.clip != nil { transportControls }
            Button {
                model.startRecording()
            } label: {
                Label(AppCopy.text("Start speaking", language: language), systemImage: "mic")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Theme.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.ink)

        case .startingRecording, .finalizing:
            HStack(spacing: 10) {
                ProgressView()
                Text(AppCopy.text("Getting ready…", language: language))
                    .font(.subheadline)
            }
            .frame(maxWidth: .infinity, minHeight: 52)

        case .saving:
            HStack(spacing: 10) {
                ProgressView()
                Text(AppCopy.text("practice.savingProgress", language: language))
                    .font(.subheadline)
            }
            .frame(maxWidth: .infinity, minHeight: 52)

        case .recording:
            HStack(spacing: 12) {
                RecordingElapsed(audio: audio)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: model.stop) {
                    Label(AppCopy.text("Stop recording", language: language), systemImage: "stop.fill")
                        .frame(maxWidth: .infinity, minHeight: 54)
                }
                .buttonStyle(RecordingActionStyle())
            }

        case .reviewing:
            PracticeReviewControls(
                language: language, playback: model.reviewPlayback, isPlaying: audio.isPlaying,
                hasReference: destination.clip != nil, listen: { model.listen() },
                playRecording: model.playRecording, retry: requestRetry,
                complete: { Task { await model.complete() } }
            )

        case .failure:
            if model.microphoneDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button(AppCopy.text("Open Settings", language: language)) { openURL(settings) }
                    .buttonStyle(.bordered)
            }
            Button(action: { Task { await model.retry() } }) {
                Label(AppCopy.text("practice.retry", language: language), systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(PrimaryActionStyle())

        case .completed:
            Label(AppCopy.text("Practice saved", language: language), systemImage: "checkmark.circle")
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            if destination.clip != nil {
                Button {
                    model.listen()
                } label: {
                    Label(AppCopy.text("Listen again", language: language), systemImage: "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(SecondaryActionStyle())
            }
        }
    }

    private var transportControls: some View {
        HStack(spacing: 8) {
            playbackRateMenu
            transportButton(AppCopy.text("Back 5 seconds", language: language), symbol: "gobackward.5") {
                model.skipReference(by: -5)
            }
            .disabled(!canControlReference)

            Button {
                if model.phase == .listening { model.pauseListening() } else { model.listen() }
            } label: {
                Group {
                    if model.phase == .startingPlayback {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: model.phase == .listening ? "pause.fill" : "play.fill")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 64, height: 64)
                .background(Theme.actionFill, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.phase == .startingPlayback)
            .accessibilityLabel(
                AppCopy.text(
                    model.phase == .listening ? "Pause reference audio" : "practice.playAudio",
                    language: language)
            )
            .accessibilityValue(
                model.phase == .startingPlayback ? AppCopy.text("Getting ready…", language: language) : "")

            transportButton(AppCopy.text("Forward 5 seconds", language: language), symbol: "goforward.5") {
                model.skipReference(by: 5)
            }
            .disabled(!canControlReference)

            Button(action: model.toggleRepeat) {
                Image(systemName: "repeat.1")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(model.repeatsReference ? Theme.ink : Theme.primaryText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canControlReference)
            .accessibilityLabel(AppCopy.text("Repeat dialogue", language: language))
            .accessibilityValue(
                model.repeatsReference
                    ? AppCopy.text("On", language: language) : AppCopy.text("Off", language: language))
        }
        .frame(maxWidth: .infinity)
    }

    private var playbackRateMenu: some View {
        Menu {
            ForEach([0.75, 1.0, 1.25, 1.5], id: \.self) { rate in
                Button {
                    model.setReferenceRate(Float(rate))
                } label: {
                    if audio.referenceRate == Float(rate) {
                        Label(rateLabel(rate), systemImage: "checkmark")
                    } else {
                        Text(rateLabel(rate))
                    }
                }
            }
        } label: {
            Text(rateLabel(Double(audio.referenceRate)))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(Theme.primaryText)
        .disabled(!canControlReference)
        .accessibilityLabel(AppCopy.text("Playback speed", language: language))
    }

    private func transportButton(_ label: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.medium))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.primaryText)
        .accessibilityLabel(label)
    }

    private func rateLabel(_ rate: Double) -> String {
        let value = rate == rate.rounded() ? String(Int(rate)) : String(rate)
        return "\(value)×"
    }

    private func timeLabel(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(0, seconds)).formatted(.time(pattern: .minuteSecond).locale(language.locale))
    }

}

private struct RecordingElapsed: View {
    let audio: AudioController

    var body: some View {
        Label {
            Text(Duration.seconds(audio.elapsed).formatted(.time(pattern: .minuteSecond)))
        } icon: {
            Image(systemName: "record.circle.fill")
                .accessibilityHidden(true)
        }
        .monospacedDigit()
        .foregroundStyle(Theme.recording)
    }
}
