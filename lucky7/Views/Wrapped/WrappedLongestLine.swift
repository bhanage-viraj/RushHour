// Views/Wrapped/WrappedLongestLine.swift
// Apple Intelligence writes the line under the longest session, from what's in the room. Everything stays on the phone.

import CoreGraphics
import Foundation
import FoundationModels

enum WrappedLongestLine {
    @Generable
    nonisolated struct Room {
        @Guide(description: "The most distinctive things in the room, two to four words each, with colour or material. No people, clothes or body parts.", .count(4))
        var things: [String]
    }

    @Generable
    nonisolated struct Story {
        @Guide(description: "One sentence, 9 to 16 words, with you and one thing from the room in it")
        var line: String
    }

    // Two questions on purpose: asked for both at once, it starts talking about itself ("I watched the ceiling").
    // And no finished examples in here, it copies them word for word.
    private static let look = "You list what is clearly visible in pictures of a room. Only name things you are sure about."
    private static let write = """
        You write one line for a playful year-in-review story, about the longest time someone sat down to focus this year.
        Talk to them as "you", like a friend who sat at the next table: warm, dry, a little cheeky. Plain everyday words, a joke instead of poetry.
        Take one thing from the room and treat it like a coworker who watched them stay. Shapes that work, fill in your own words:
        You sat there so long, the ... started to ...
        You kept the ... company like it owed you ...
        By the end, you and the ... were on a first-name basis.
        The ... wanted to go home, but you stayed.
        Never say what they were working on, why, or how they felt. Never mention pictures, videos, days or hours. No emoji, hashtags or quotation marks.
        """

    /// nil without Apple Intelligence or before iOS 27, which can't look at pictures. The story then shows the title and date, as designed.
    static func make(from pictures: [CGImage]) async -> String? {
        guard #available(iOS 27.0, *), SystemLanguageModel.default.isAvailable, !pictures.isEmpty else { return nil }
        do {
            let room = try await LanguageModelSession(instructions: look).respond(generating: Room.self) {
                "What is in this room?"
                for picture in pictures { Attachment(picture) }
            }.content
            let things = room.things.joined(separator: ", ")
            let line = try await LanguageModelSession(instructions: write).respond(to: "In the room: \(things)", generating: Story.self).content.line
            return line.trimmingCharacters(in: CharacterSet(charactersIn: ". "))   // no full stops on screen
        } catch {
            print("WrappedLongestLine: \(error)")
            return nil
        }
    }
}
