/// A photo or file the user added to a chat. The export only names it here;
/// its content is never read.
public struct Upload: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case photo
        case file
    }

    /// The export's id for the upload, used only to count it once.
    /// It never goes into `ScanReport`. `nil` when the export has no usable id.
    public let id: String?
    public let kind: Kind

    public init(id: String?, kind: Kind) {
        self.id = id
        self.kind = kind
    }
}
