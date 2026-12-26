import Foundation
import Testing
@testable import RemoteMic

struct AppSharingTests {
    @Test func qrCodeAndClipboardUseTheSameCanonicalString() throws {
        let url = AppShareLink.url
        var copiedString: String?
        let copied = AppShareClipboard.copy(url) {
            copiedString = $0
            return true
        }

        #expect(copied)
        #expect(copiedString == url.absoluteString)
        #expect(AppShareQRCode.payload(for: url) == Data(url.absoluteString.utf8))
        #expect(AppShareQRCode.image(for: url) != nil)
    }

    @Test func clipboardReportsWriterFailure() {
        let url = AppShareLink.url
        #expect(!AppShareClipboard.copy(url) { _ in false })
    }
}
