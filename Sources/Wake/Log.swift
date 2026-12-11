extension Wake {

    /// Activates collection. Call it once, at the app's own launch.
    ///
    /// Everything the SDK does is behind this call: before it, nothing is written,
    /// nothing is uploaded, and every log call is a no-op. Re-starting is harmless
    /// and keeps the install's identity.
    ///
    /// - Parameter dictionaryRevision: The revision of the app's dictionary this code was
    ///   written with, as Wake's `save_dictionaries` returned it. Every event carries it, so
    ///   Wake can tell what each release changed.
    public static func start(apiKey: String, dictionaryRevision: Int? = nil) {
        Core.shared.start(apiKey: apiKey, dictionaryRevision: dictionaryRevision)
    }

    /// Provides the app's state, which the SDK attaches to every event that starts or
    /// ends an experience.
    ///
    /// The closure runs on the main thread, as the event is logged. An event logged from
    /// another thread gets the most recent snapshot instead.
    @MainActor
    public static func state<State: Encodable>(_ provider: @escaping @MainActor () -> State) {
        Core.shared.setStateProvider { EventReader.readState(provider()) }
    }

    /// Stops collection and erases the subject, locally and server-side.
    public static func deleteData() {
        Core.shared.deleteData()
    }
}
