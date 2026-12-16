import SwiftUI

enum NestGuideText {
    static let sectionIDs = ["scan", "documents", "backups", "notifications", "premium"]

    static func title(_ locale: Locale) -> String {
        text("guide_title", locale)
    }

    static func text(_ key: String, _ locale: Locale) -> String {
        NestText.value(key, locale: locale, table: "NestGuide")
    }
}

/// A short, bundled reference. No browser, web content or network fetch.
struct NestQuickGuide: View {
    @Environment(\.locale) private var locale

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(NestGuideText.sectionIDs, id: \.self) { topic in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: NestGuideText.text("guide_" + topic + "_title", locale))
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text(verbatim: NestGuideText.text("guide_" + topic + "_body", locale))
                            .font(.body)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(24)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(NestGuideText.title(locale))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("nestQuickGuide")
    }
}
