import Foundation

/// Localised string lookup. English and French are bundled as a start; add more under Resources/<lang>.lproj.
enum L10n {
    static func t(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }
    static func f(_ key: String, _ args: CVarArg...) -> String { String(format: t(key), arguments: args) }
}
