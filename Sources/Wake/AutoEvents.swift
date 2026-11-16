/// Reserved names for the events the SDK logs itself. A `$` can't appear in an app's
/// own enum case, so these never collide with its events.
enum AutoEvent {
    static let firstLaunch = "$firstLaunch"
    static let appForegrounded = "$appForegrounded"
    static let appBackgrounded = "$appBackgrounded"
    static let purchase = "$purchase"

    static let originalDownloadTS = "original_download_ts"
}
