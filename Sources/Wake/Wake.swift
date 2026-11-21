/// Wake's public namespace.
public enum Wake {
    /// SDK version, stamped on every event.
    public static let sdkVersion = "0.10.0-alpha.6"

    /// The package the app installed, sent with every upload so Wake can tell which SDK built
    /// an event.
    static let sdk = "swift"
}
