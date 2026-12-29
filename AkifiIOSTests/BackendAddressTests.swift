import XCTest
@testable import AkifiIOS

final class BackendAddressTests: XCTestCase {
    private let backend = "https://api.example.com"

    private func current(_ address: String) -> String {
        BackendAddress.current(URL(string: address)!, backend: backend).absoluteString
    }

    func testOwnFilesAreReadFromTheCurrentBackend() {
        XCTAssertEqual(
            current("https://old.supabase.co/storage/v1/object/public/avatars/avatars/u1.jpg?t=5"),
            "https://api.example.com/storage/v1/object/public/avatars/avatars/u1.jpg?t=5"
        )
        XCTAssertEqual(
            current("http://localhost:54321/storage/v1/object/public/journal-photos/u/n/p.jpg"),
            "https://api.example.com/storage/v1/object/public/journal-photos/u/n/p.jpg"
        )
    }

    func testEscapedPathsAreKept() {
        XCTAssertEqual(
            current("https://old.supabase.co/storage/v1/object/public/a/%D1%84%20b.jpg"),
            "https://api.example.com/storage/v1/object/public/a/%D1%84%20b.jpg"
        )
    }

    func testOtherAddressesAreLeftAlone() {
        for address in [
            "https://lh3.googleusercontent.com/a/photo=s96-c",
            "https://t.me/i/userpic/320/x.jpg",
            "akifi-local://journal-photos/u/n/p.jpg",
            "https://old.supabase.co/rest/v1/profiles",
        ] {
            XCTAssertEqual(current(address), address)
        }
    }

    func testBackendPortIsUsed() {
        let url = BackendAddress.current(
            URL(string: "https://old.supabase.co/storage/v1/object/public/a/b.jpg")!, backend: "http://127.0.0.1:54321")
        XCTAssertEqual(url.absoluteString, "http://127.0.0.1:54321/storage/v1/object/public/a/b.jpg")
    }

    /// The name released builds store the session under. Changing it signs
    /// every user out.
    func testSessionStorageKeyIsPinned() {
        XCTAssertEqual(BackendAddress.sessionStorageKey, "sb-fnvwfrkixjqdifitlifr-auth-token")
    }
}
