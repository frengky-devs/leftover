import Foundation
import Testing
@testable import LeftoverCore

/// The demo is what screenshots show, so it must give a realistic mix of suggestions.
@Suite struct DemoHomeTests {
    @Test func demoGivesEachKindOfSuggestion() throws {
        let tmp = try TempDir()
        let roots = try DemoHome.create(at: URL(fileURLWithPath: tmp.path + "/demo"), scale: 0.001)
        let explainer = try Explainer.bundled()
        let items = LeftoverScanner(roots: roots).scan(context: DemoHome.context).map(explainer.item(for:))
        let verdict = Dictionary(items.map { ($0.features.path.replacingOccurrences(of: roots.home, with: "~"), $0.verdict) },
                                 uniquingKeysWith: { a, _ in a })

        #expect(verdict["~/Library/Caches/com.exafunction.windsurf"] == .review)
        #expect(verdict["~/.gradle/jdks"] == .safe)
        #expect(verdict["~/Library/Application Support/Windsurf"] == .review)
        #expect(verdict["~/Library/Application Support/Slack"] == .keep)
        #expect(verdict["~/.nvm/versions/node/v22.11.0"] == .keep)
        #expect(verdict["~/.nvm/versions/node/v18.20.4"] == .review)
        #expect(verdict["~/Projects/weather-app/node_modules"] == .safe)
        #expect(verdict["~/.android/avd/Pixel_8_API_35.avd"] == .review)
        let cleaner = Cleaner(allowedRoot: roots.home, log: nil)
        #expect(items.filter { $0.verdict != .keep }.allSatisfy(cleaner.mayTrash))
        #expect(!items.contains { $0.features.path.contains("/Users/") && !$0.features.path.hasPrefix(roots.home) })
    }
}
