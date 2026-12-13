import Foundation

@testable import Japanese_Shadowing

enum PracticeTestData {
    static let audioURL = URL(string: "https://example.invalid/reference.wav")!
    static let dialogues = [
        dialogue(id: 1, start: 0.5, end: 1.5),
        dialogue(id: 2, start: 2, end: 4),
    ]
    static let part = LessonPart(
        id: 1, partNo: 1, title: "",
        tracks: [AudioTrack(id: 1, audioURL: audioURL, durationSec: 5)],
        dialogues: dialogues)

    private static func dialogue(id: Int, start: Double, end: Double) -> Dialogue {
        let line = DialogueLine(
            id: id, order: 1, speaker: "", textJa: "会話", kana: "", vi: "",
            startSec: start, endSec: end, isDirection: false)
        return Dialogue(
            id: id, externalID: "test-\(id)", dialogueNo: id, trackID: 1,
            titleJa: nil, titleVi: nil, lines: [line])
    }
}
