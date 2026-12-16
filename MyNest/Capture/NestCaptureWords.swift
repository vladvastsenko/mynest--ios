import Foundation

enum NestCaptureWords {
    static func value(_ key: String, locale: Locale) -> String {
        NestText.value(key, locale: locale, table: "NestCapture")
    }
}
