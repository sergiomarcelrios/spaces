import Testing
import Foundation
@testable import SpacesCore

@Suite struct IPCTests {
    @Test func socketPathInAppSupport() {
        #expect(IPC.socketPath.hasSuffix("Application Support/Spaces/ctl.sock"))
    }
    @Test func addressFitsSunPath() {
        let a = IPC.makeAddress(IPC.socketPath)
        #expect(a.sun_family == sa_family_t(AF_UNIX))
    }
}
