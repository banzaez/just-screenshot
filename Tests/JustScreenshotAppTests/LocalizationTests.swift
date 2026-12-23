import Testing
import Foundation
@testable import JustScreenshotApp

@Suite("Localization Tests", .serialized)
struct LocalizationTests {

    @Test func testLanguageDetectionExactPrimarySubtag() {
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["est-EE"]) == .english)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["uk-UA"]) == .ukrainian)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["ru_RU"]) == .russian)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["zh-Hans-CN"]) == .simplifiedChinese)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["ja-JP"]) == .japanese)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["de-AT"]) == .german)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["fr-CA"]) == .french)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["es-419"]) == .spanish)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["fi-FI", "de-DE"]) == .german)
    }

    @Test func testAllLanguagesHaveNamesAndFlags() {
        for lang in AppLanguage.allCases {
            #expect(!lang.localizedName.isEmpty)
            #expect(!lang.flagIcon.isEmpty)
        }
    }

    @Test func testAllLanguagesCompleteRawKeyAndFormatParity() {
        let englishKeys = LocalizationCatalog.englishStrings.keys.sorted()
        #expect(!englishKeys.isEmpty)

        for key in englishKeys {
            let enValue = LocalizationCatalog.rawTranslation(key, for: .english)!
            let enSpecifiers = extractFormatSpecifiers(from: enValue)

            for lang in AppLanguage.allCases {
                let raw = LocalizationCatalog.rawTranslation(key, for: lang)
                #expect(raw != nil, "Missing raw translation key '\(key)' for language \(lang.rawValue)")
                if let raw {
                    #expect(!raw.isEmpty, "Empty translation for key '\(key)' in \(lang.rawValue)")
                    let langSpecifiers = extractFormatSpecifiers(from: raw)
                    #expect(
                        langSpecifiers == enSpecifiers,
                        "Format specifier mismatch for '\(key)' in \(lang.rawValue): \(langSpecifiers) vs \(enSpecifiers)"
                    )
                }
            }
        }
    }

    @Test @MainActor func testLocalizationManagerSwitching() {
        let manager = LocalizationManager.shared
        let previous = manager.currentLanguage
        defer { manager.setLanguage(previous) }

        manager.setLanguage(.english)
        #expect(manager.currentLanguage == .english)
        #expect(L("editor.close") == "Close")

        manager.setLanguage(.russian)
        #expect(manager.currentLanguage == .russian)
        #expect(L("editor.close") == "Закрыть")

        manager.setLanguage(.ukrainian)
        #expect(manager.currentLanguage == .ukrainian)
        #expect(L("editor.close") == "Закрити")

        manager.setLanguage(.german)
        #expect(manager.currentLanguage == .german)
        #expect(L("editor.close") == "Schließen")

        manager.setLanguage(.french)
        #expect(manager.currentLanguage == .french)
        #expect(L("editor.close") == "Fermer")

        manager.setLanguage(.spanish)
        #expect(manager.currentLanguage == .spanish)
        #expect(L("editor.close") == "Cerrar")

        manager.setLanguage(.simplifiedChinese)
        #expect(manager.currentLanguage == .simplifiedChinese)
        #expect(L("editor.close") == "关闭")

        manager.setLanguage(.japanese)
        #expect(manager.currentLanguage == .japanese)
        #expect(L("editor.close") == "閉じる")
    }
}

extension LocalizationTests {
    @Test func permissionSummaryUsesActualTotal() throws {
        for language in AppLanguage.allCases {
            let format = try #require(LocalizationCatalog.rawTranslation("permissions.summary_partial", for: language))
            for total in [2, 3] {
                let text = String(format: format, 1, total)
                #expect(text.contains("1") && text.contains(String(total)))
            }
            let complete = try #require(LocalizationCatalog.rawTranslation("permissions.summary_all_granted", for: language))
            #expect(!complete.contains("2/2"))
        }
    }
}
