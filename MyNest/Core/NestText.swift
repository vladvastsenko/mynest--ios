import Foundation

enum NestText {
    static let languages = ["en", "fi", "ru", "et", "sv", "nb", "da", "it", "fr", "es", "de", "pl", "lt", "lv", "nl", "pt", "cs", "sk", "hu", "ro", "bg", "hr", "sl", "el", "uk"]
    private static let flags = ["🇬🇧", "🇫🇮", "🇷🇺", "🇪🇪", "🇸🇪", "🇳🇴", "🇩🇰", "🇮🇹", "🇫🇷", "🇪🇸", "🇩🇪", "🇵🇱", "🇱🇹", "🇱🇻", "🇳🇱", "🇵🇹", "🇨🇿", "🇸🇰", "🇭🇺", "🇷🇴", "🇧🇬", "🇭🇷", "🇸🇮", "🇬🇷", "🇺🇦"]

    static func label(_ code: String) -> String {
        let local = Locale(identifier: code)
        let flag = languages.firstIndex(of: code).map { flags[$0] } ?? ""
        return flag + " " + (local.localizedString(forLanguageCode: code)?.capitalized(with: local) ?? code)
    }

    static func value(_ key: String, locale: Locale, table: String? = nil) -> String {
        let language = locale.language.languageCode?.identifier ?? "en"
        if let location = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: location) {
            let value = bundle.localizedString(forKey: key, value: nil, table: table)
            if value != key { return value }
        }
        let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:))
        return english?.localizedString(forKey: key, value: nil, table: table)
            ?? Bundle.main.localizedString(forKey: key, value: nil, table: table)
    }

    static var suggested: String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return languages.contains(code) ? code : "en"
    }
}
