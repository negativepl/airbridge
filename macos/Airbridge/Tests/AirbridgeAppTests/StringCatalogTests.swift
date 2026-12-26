import XCTest

/// Every text of the Mac app in every language it offers. A text missing from
/// the catalog is found by scripts/update-strings.sh, which reads the source.
final class StringCatalogTests: XCTestCase {
    private static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources")

    /// The plural forms each language needs. Without one of them the app would
    /// fall back to "other", which reads wrong for that number.
    private static let pluralForms: [String: Set<String>] = [
        "de": ["one", "other"],
        "fr": ["one", "many", "other"], "es": ["one", "many", "other"],
        "it": ["one", "many", "other"], "pt-BR": ["one", "many", "other"],
        "pl": ["one", "few", "many", "other"], "uk": ["one", "few", "many", "other"],
        "cs": ["one", "few", "many", "other"],
    ]

    private struct Catalog: Decodable {
        struct Entry: Decodable {
            let extractionState: String?
            let shouldTranslate: Bool?
            let localizations: [String: Localization]?
        }
        struct Localization: Decodable {
            struct Unit: Decodable { let state: String; let value: String }
            struct Variations: Decodable { let plural: [String: Localization] }
            let stringUnit: Unit?
            let variations: Variations?

            var units: [Unit] { (stringUnit.map { [$0] } ?? []) + (variations?.plural.values.flatMap(\.units) ?? []) }
        }
        let strings: [String: Entry]
    }

    private func languages(of plist: String) throws -> [String] {
        let data = try Data(contentsOf: Self.resources.appendingPathComponent(plist))
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        return try XCTUnwrap(info["CFBundleLocalizations"] as? [String])
    }

    /// The values a text takes, in the order they are passed: "%2$@ %1$lld" is ["lld", "@"].
    private func arguments(of text: String) -> [String] {
        var found: [(Int, String)] = []
        for match in text.replacingOccurrences(of: "%%", with: "").matches(of: /%(?:(\d+)\$)?(lld|@)/) {
            found.append((match.1.flatMap { Int($0) } ?? found.count + 1, String(match.2)))
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }

    func testEveryTextIsTranslatedIntoEveryLanguage() throws {
        let catalog = try JSONDecoder().decode(
            Catalog.self, from: Data(contentsOf: Self.resources.appendingPathComponent("Localizable.xcstrings")))
        let languages = try languages(of: "Info.plist").filter { $0 != "en" }
        XCTAssertTrue(languages.contains("pl"))
        for (key, entry) in catalog.strings where entry.shouldTranslate != false {
            XCTAssertNotEqual(entry.extractionState, "stale", "“\(key)” is no longer used")
            for language in languages {
                let units = entry.localizations?[language]?.units ?? []
                if let forms = entry.localizations?[language]?.variations?.plural.keys {
                    XCTAssertEqual(Set(forms), try XCTUnwrap(Self.pluralForms[language]), "“\(key)” in \(language)")
                }
                XCTAssertFalse(units.isEmpty, "“\(key)” has no \(language) text")
                for unit in units {
                    XCTAssertEqual(unit.state, "translated", "“\(key)” in \(language)")
                    XCTAssertFalse(unit.value.isEmpty, "“\(key)” in \(language)")
                    XCTAssertEqual(arguments(of: unit.value), arguments(of: key), "“\(key)” in \(language)")
                }
            }
        }
    }

    /// The Finder item and the system's permission questions come from
    /// separate files, and the widget from its own list of languages.
    func testEveryLanguageHasTheSystemTexts() throws {
        let languages = try languages(of: "Info.plist")
        XCTAssertEqual(Set(languages), Set(try self.languages(of: "Widget-Info.plist")))
        for table in ["InfoPlist.strings", "ServicesMenu.strings"] {
            let keys = try languages.map { language in
                let file = Self.resources.appendingPathComponent("\(language).lproj/\(table)")
                return Set(try XCTUnwrap(NSDictionary(contentsOf: file) as? [String: String], file.path).keys)
            }
            XCTAssertEqual(Set(keys).count, 1, "\(table) differs between languages")
        }
    }
}
