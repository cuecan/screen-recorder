/// An overlay on the edit's timeline, such as `o_9`.
public struct OverlayID: PrefixedID {
    public static let prefix = "o"
    public let number: Int
    public init(number: Int) { self.number = number }
}
