import Foundation
import FoundationModels
import LeftoverCore

/// Optional: rewords an explanation with Apple's on-device model. It never decides the verdict,
/// because in testing it agreed with real decisions only 25% of the time.
enum AIRewriter {
    static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    static var unavailableReason: String {
        switch SystemLanguageModel.default.availability {
        case .available: return ""
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in System Settings to use this."
        case .unavailable(.deviceNotEligible): return "This Mac does not support Apple Intelligence."
        case .unavailable(.modelNotReady): return "Apple Intelligence is still downloading. Try again later."
        default: return "Apple Intelligence is not available right now."
        }
    }

    static func rewrite(_ explanation: String) async throws -> String {
        let session = LanguageModelSession(instructions: """
        Rewrite the text for someone who is not technical, in at most two short sentences.
        Use only facts that are in the text. Do not add app names, numbers, causes or advice that are not in it.
        Keep its verdict exactly: "Safe to remove", "Check before removing" or "Keep".
        """)
        return try await session.respond(to: explanation).content
    }

    /// Whether a reworded text still gives the verdict in the exact words, and no other verdict.
    static func keepsVerdict(_ text: String, _ verdict: Verdict) -> Bool {
        let said = Verdict.allCases.filter {
            text.range(of: #"\b\#($0.title)\b"#, options: .regularExpression) != nil
        }
        return said == [verdict]
    }
}

/// A reworded explanation, tied to the text it was made from so that it is never shown beside another one.
struct Rewording: Equatable {
    enum State: Equatable { case working, done(String), failed(String) }
    let source: String
    var state: State

    /// Nil when it was made from another text.
    func state(for explanation: String) -> State? { source == explanation ? state : nil }
}
