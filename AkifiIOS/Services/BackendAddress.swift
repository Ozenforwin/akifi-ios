import Foundation

/// What must survive a move of the backend to another host.
///
/// The address itself is a build setting (`SUPABASE_URL`) and points at our
/// own domain, so the server behind it can change without an app update.
/// Two things still remembered the host they were created on; both are
/// handled here.
enum BackendAddress {
    /// Where the SDK keeps the session in the keychain. By default the SDK
    /// derives this name from the first label of the server's host, so a new
    /// address would look like an empty keychain and sign everyone out. This
    /// is the name every released build has used. It is only a label: it
    /// stays the same wherever the backend lives. Never change it.
    static let sessionStorageKey = "sb-fnvwfrkixjqdifitlifr-auth-token"

    private static let publicFiles = "/storage/v1/object/public/"

    /// Rows store the full address of an uploaded picture, host included
    /// (`avatar_url`, `photo_urls`). Files of our storage are always read
    /// from the current backend; any other address is returned as it is.
    static func current(_ url: URL, backend: String = AppConstants.supabaseURL) -> URL {
        guard url.scheme == "https" || url.scheme == "http",
              url.path.hasPrefix(publicFiles),
              let base = URLComponents(string: backend), base.host != nil,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        parts.scheme = base.scheme
        parts.host = base.host
        parts.port = base.port
        parts.user = nil
        parts.password = nil
        return parts.url ?? url
    }
}
