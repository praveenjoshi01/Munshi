// The rule that decides whether the floating Fix/Polish bar appears. Foundation only.
import Foundation

public struct SelectionContext {
    public var text: String
    public var secure: Bool
    public var editable: Bool
    public var appBundleID: String?
    public init(text: String, secure: Bool = false, editable: Bool = true, appBundleID: String? = nil) {
        self.text = text; self.secure = secure; self.editable = editable; self.appBundleID = appBundleID
    }
}

public enum BarDecision: String {
    case show, disabled, empty
    case tooLong = "too_long"
    case secure
    case notEditable = "not_editable"
    case ownApp = "own_app"
}

public enum SelectionBar {
    public static let maxCharacters = 4000
    public static let ownBundleID = "app.munshi.mac"

    public static func decide(_ c: SelectionContext, enabled: Bool) -> BarDecision {
        if !enabled { return .disabled }
        if c.appBundleID == ownBundleID { return .ownApp }
        if c.secure { return .secure }
        if !c.editable { return .notEditable }
        if c.text.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 { return .empty }
        if c.text.count > maxCharacters { return .tooLong }
        return .show
    }
}
