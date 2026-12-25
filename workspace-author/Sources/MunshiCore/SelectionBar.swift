import Foundation

/// Whether the floating Fix/Polish bar appears for a selection (first rule that applies).
public enum BarDecision: String, CaseIterable {
    case disabled
    case ownApp = "own_app"
    case secure
    case notEditable = "not_editable"
    case empty
    case tooLong = "too_long"
    case show

    public static let munshiBundleID = "app.munshi.mac"
    public static let minimumCharacters = 2
    public static let maximumCharacters = 4000

    /// Characters are user-perceived characters (grapheme clusters).
    public static func decide(text: String, secure: Bool, editable: Bool, app: String?, enabled: Bool) -> BarDecision {
        if !enabled { return .disabled }
        if app == munshiBundleID { return .ownApp }
        if secure { return .secure }
        if !editable { return .notEditable }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).count < minimumCharacters { return .empty }
        if text.count > maximumCharacters { return .tooLong }
        return .show
    }
}
