import Foundation

nonisolated struct LessonSummary: Decodable, Identifiable, Hashable, Sendable {
    let id: Int
    let lessonNo: Int
    let slug: String?
    let titleVi: String
    let topicJa: String
    let topicVi: String
    let totalParts: Int
    let totalItems: Int
    let totalDurationSec: Double

    enum CodingKeys: String, CodingKey {
        case id, slug
        case lessonNo = "lesson_no"
        case titleVi = "title_vi"
        case topicJa = "topic_ja"
        case topicVi = "topic_vi"
        case totalParts = "total_parts"
        case totalItems = "total_items"
        case totalDurationSec = "total_duration_sec"
    }
}

nonisolated struct LessonListResponse: Decodable, Sendable { let lessons: [LessonSummary] }

nonisolated struct LessonDetail: Decodable, Identifiable, Sendable {
    let id: Int
    let lessonNo: Int
    let titleVi: String
    let topic: Topic
    let parts: [LessonPart]

    enum CodingKeys: String, CodingKey {
        case id
        case lessonNo = "lesson_no"
        case titleVi = "title_vi"
        case topic, parts
    }
}

nonisolated struct Topic: Decodable, Sendable {
    let ja: String
    let vi: String
}

nonisolated struct LessonPart: Decodable, Identifiable, Sendable {
    let id: Int
    let partNo: Int
    let title: String
    let tracks: [AudioTrack]
    let dialogues: [Dialogue]

    enum CodingKeys: String, CodingKey {
        case id
        case partNo = "part_no"
        case title, tracks, dialogues
    }
}

nonisolated struct AudioTrack: Decodable, Identifiable, Sendable {
    let id: Int
    let audioURL: URL
    let durationSec: Double

    enum CodingKeys: String, CodingKey {
        case id
        case audioURL = "audio_url"
        case durationSec = "duration_sec"
    }
}

nonisolated struct Dialogue: Decodable, Identifiable, Hashable, Sendable {
    let id: Int
    let externalID: String
    let dialogueNo: Int
    let trackID: Int
    let titleJa: String?
    let titleVi: String?
    let lines: [DialogueLine]

    enum CodingKeys: String, CodingKey {
        case id
        case externalID = "external_id"
        case dialogueNo = "dialogue_no"
        case trackID = "track_id"
        case titleJa = "title_ja"
        case titleVi = "title_vi"
        case lines
    }

    var spokenLines: [DialogueLine] {
        lines.filter { !$0.isDirection }
    }

    var clipRange: ClosedRange<Double>? {
        let spans = spokenLines.compactMap { line -> ClosedRange<Double>? in
            guard let start = line.startSec, let end = line.endSec,
                start.isFinite, end.isFinite, start >= 0, end > start
            else { return nil }
            return start...end
        }
        guard let start = spans.map(\.lowerBound).min(),
            let end = spans.map(\.upperBound).max()
        else { return nil }
        return start...end
    }
}

nonisolated struct DialogueLine: Decodable, Identifiable, Hashable, Sendable {
    let id: Int
    let order: Int
    let speaker: String
    let textJa: String
    let kana: String
    let vi: String
    let startSec: Double?
    let endSec: Double?
    let isDirection: Bool

    enum CodingKeys: String, CodingKey {
        case id, order, speaker
        case textJa = "text_ja"
        case kana, vi
        case startSec = "start_sec"
        case endSec = "end_sec"
        case isDirection = "is_direction"
    }
}

nonisolated struct PracticeClip: Hashable, Sendable {
    let dialogue: Dialogue
    let audioURL: URL
    let range: ClosedRange<Double>
}

extension LessonPart {
    nonisolated func practiceClip(for dialogue: Dialogue) -> PracticeClip? {
        guard let range = dialogue.clipRange,
            let track = tracks.first(where: { $0.id == dialogue.trackID })
        else { return nil }
        return PracticeClip(dialogue: dialogue, audioURL: track.audioURL, range: range)
    }
}
