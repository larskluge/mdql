import Foundation

/// A notice at the top of the page: something the reader asked for failed,
/// was refused, is still under way, or has come right again. Problems show
/// there, where they are seen; what is fine to miss shows in the label at the
/// bottom.
struct PageNotice: Equatable {
    enum Kind: String {
        /// A red warning triangle: what was asked for failed.
        case failed
        /// A grey circle-slash: mdql refused it on purpose.
        case refused
        /// A pulsing amber dot: waiting on something, or watching for it.
        case waiting
        /// A green check: a problem cleared. It fades after a moment.
        case cleared
    }

    /// Names the notice on the page: another with the same id replaces it.
    let id: String
    let kind: Kind
    let text: String
    /// What follows the text after a `·`, quieter: the reason, the detail.
    let detail: String?
    /// Stays until its condition clears, rather than fading after a while.
    let lasting: Bool

    init(id: String, kind: Kind, text: String, detail: String? = nil, lasting: Bool = false) {
        self.id = id
        self.kind = kind
        self.text = text
        self.detail = detail
        self.lasting = lasting
    }

    var page: [String: Any] {
        ["id": id, "kind": kind.rawValue, "text": text, "detail": detail ?? "", "lasting": lasting]
    }
}
