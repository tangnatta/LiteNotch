import XCTest

@testable import LiteNotchUI

final class SettingsSearchTests: XCTestCase {
    func testMatching() {
        XCTAssertEqual(SettingsSearch.matches(""), SettingsSection.allCases)
        XCTAssertEqual(SettingsSearch.matches("  "), SettingsSection.allCases)
        XCTAssertEqual(SettingsSearch.matches("keep awake").first, .keepAwake, "by section name")
        XCTAssertEqual(SettingsSearch.matches("LID"), [.keepAwake], "by row label, any case")
        XCTAssertEqual(SettingsSearch.matches("history"), [.wellness, .clipboard, .keyboard])
        XCTAssertEqual(SettingsSearch.matches("zzz"), [])
    }

    func testResultsNameTheRowAndItsSection() {
        XCTAssertEqual(SettingsSearch.results(" "), [])
        XCTAssertEqual(
            SettingsSearch.results("quiet during"), [.init(section: .notifications, label: "Quiet during meetings")])
        XCTAssertTrue(SettingsSearch.results("keep awake").contains(.init(section: .keepAwake, label: nil)), "a section by name")
        // Found by its caption only ("Ignores what password managers copy.").
        XCTAssertEqual(SettingsSearch.results("password managers"), [.init(section: .clipboard, label: "Skip passwords")])
        XCTAssertEqual(SettingsSearch.results("zzz"), [])
    }

    /// Every literal caption must be in `help` under its row's title, so a
    /// search finds help text and the table cannot drift from the panes.
    func testEveryCaptionIsInTheHelpTable() throws {
        let url = URL(fileURLWithPath: #filePath)
            .appendingPathComponent("../../../Sources/LiteNotchUI/SettingsTab.swift").standardizedFileURL
        let text = try String(contentsOf: url, encoding: .utf8)
        let str = #""((?:[^"\\\n]|\\[^(\n])*)""#
        let call = #"\b(?:toggle|row|wideRow|stepper)\("#
        let re = try NSRegularExpression(
            pattern: call + #"\s*"# + str + #"(?:(?!"# + call + #")[^{}])*?caption:\s*"# + str)
        var n = 0
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let t = Range(m.range(at: 1), in: text), let c = Range(m.range(at: 2), in: text) else { continue }
            let title = String(text[t])
            // The source spells escapes out (`\u{2019}`); the table, compiled, holds the characters.
            let caption = String(text[c]).replacingOccurrences(of: #"\u{2019}"#, with: "\u{2019}")
                .replacingOccurrences(of: #"\u{203A}"#, with: "\u{203A}")
            guard !caption.isEmpty else { continue }
            n += 1
            XCTAssertTrue(
                SettingsSearch.help[title]?.contains(caption) ?? false, "add \"\(caption)\" to SettingsSearch.help[\"\(title)\"]")
        }
        XCTAssertGreaterThan(n, 30, "the scan is broken")
    }

    /// Every literal row title must be searchable in its section. Read from
    /// the source, so rows behind a switch or a hardware notch count too.
    func testEveryRowLabelIsInTheSearchTable() throws {
        let dir = URL(fileURLWithPath: #filePath)
            .appendingPathComponent("../../../Sources/LiteNotchUI").standardizedFileURL
        func source(_ name: String) throws -> String {
            try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
        }
        func captures(_ pattern: String, _ text: String) throws -> [String] {
            let re = try NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
            return re.matches(in: text, range: NSRange(text.startIndex..., in: text))
                .compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        }
        // A title with an interpolation (a version number) is not searchable.
        let title = #""((?:[^"\\\n]|\\[^(\n])*)""#
        let call = #"\b(?:toggle|row|wideRow|stepper|option)\(\s*"# + title

        // SettingsTab's members by name, so a section includes its helpers' rows.
        var members: [String: String] = [:]
        var current: String?
        for line in try source("SettingsTab.swift").components(separatedBy: "\n") {
            if line == "}" { current = nil }
            let declared = try captures(#"^    (?:@ViewBuilder )?(?:private )?(?:var|func) (\w+)"#, line)
            if let name = declared.first { current = name }
            if let current { members[current, default: ""] += line + "\n" }
        }
        let sections = Set(SettingsSection.allCases.map { "\($0)" })
        func body(of name: String, seen: inout Set<String>) throws -> String {
            guard seen.insert(name).inserted, let own = members[name] else { return "" }
            var all = own
            // Not `draft.day`, and never another section's pane.
            for used in try captures(#"(?<![.\w"])([a-z]\w*)\b"#, own) where !sections.contains(used) {
                all += try body(of: used, seen: &seen)
            }
            return all
        }

        for s in SettingsSection.allCases {
            var seen: Set<String> = []
            var found = try captures(call, body(of: "\(s)", seen: &seen))
            // Rows drawn by views in other files.
            switch s {
            case .general: found += try captures(#"static let title = "# + title, source("LoginItem.swift"))
            case .notch: found += try captures(call, source("NotchPriority.swift"))
            case .agents: found += try captures(#"\bname: "# + title, source("AgentSettings.swift"))
            default: break
            }
            XCTAssertFalse(found.isEmpty, "no rows found for \(s): the scan is broken")
            let missing = Set(found).subtracting(SettingsSearch.labels(s)).sorted()
            XCTAssertEqual(missing, [], "add to SettingsSearch.labels(.\(s))")
        }
    }
}
