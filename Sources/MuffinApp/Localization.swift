import Foundation
import SwiftUI

/// The app's resource bundle. Inside MUFFIN.app it lives in Contents/Resources
/// (SwiftPM's generated accessor only looks next to the .app).
let appResources: Bundle = {
    if let url = Bundle.main.resourceURL?.appendingPathComponent("Muffin_MuffinApp.bundle"), let b = Bundle(url: url) { return b }
    return .module
}()

/// UserDefaults key for the in-app language override ("" = follow macOS).
let languageKey = "language"

private func stringsBundle() -> Bundle {
    let code = UserDefaults.standard.string(forKey: languageKey) ?? ""
    if !code.isEmpty, let path = appResources.path(forResource: code, ofType: "lproj"), let b = Bundle(path: path) { return b }
    return appResources
}

/// Localized string by Rufus message ID (e.g. "MSG_210") or MUFFIN key, with printf-style arguments.
func L(_ key: String, _ args: CVarArg...) -> String {
    let format = stringsBundle().localizedString(forKey: key, value: nil, table: nil)
    let fallback = format == key ? appResources.localizedString(forKey: key, value: key, table: "Localizable") : format
    return args.isEmpty ? fallback : String(format: fallback, arguments: args)
}

/// Rufus' "%d device found" / "%d devices found".
func devicesFound(_ n: Int) -> String { L(n == 1 ? "MSG_208" : "MSG_209", n) }

/// Right-to-left for Arabic, Hebrew and Persian.
func layoutDirection(for code: String) -> LayoutDirection {
    let lang = code.isEmpty ? (appResources.preferredLocalizations.first ?? "en") : code
    return Locale.Language(identifier: lang).characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
}

/// Globe menu to pick the UI language, like Rufus' language button.
struct LanguageMenu: View {
    @AppStorage(languageKey) private var language = ""

    var body: some View {
        Menu {
            Picker(L("MUFFIN_LANGUAGE"), selection: $language) {
                Text(L("MUFFIN_SYSTEM")).tag("")
                Divider()
                ForEach(supportedLanguages, id: \.code) { Text($0.name).tag($0.code) }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "globe")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("MSG_273"))
        .accessibilityLabel(L("MSG_273"))
    }
}
