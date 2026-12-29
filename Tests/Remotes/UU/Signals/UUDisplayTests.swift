import Foundation
import Testing
@testable import RemoteUU
@testable import SnugCore

struct UUDisplayTests {
    @Test func identitySurvivesMissingNameAndDoesNotBlockPhysicalScreens() throws {
        let hp = ScreenMode(ioModeID: 7, width: 1280, height: 720, pixelWidth: 2560, pixelHeight: 1440, refreshRate: 60)
        let rule = try #require(UURemote.identity.displayRule)
        func canRestore(_ vendor: UInt32, _ product: UInt32, _ name: String) -> Bool {
            OtherDisplay(id: 10, name: name, mode: hp, bounds: .zero, vendor: vendor, product: product, excluding: [rule]).allowsModeRestore
        }
        #expect(!canRestore(21828, 20993, ""))
        #expect(!canRestore(21828, 20994, "Display"))
        #expect(!canRestore(0, 0, "UU远程 2"))
        #expect(canRestore(0x10ac, 20994, "DELL"))
        #expect(canRestore(0x5544, 123, "UU远程 desk"))
    }

    @Test func helperRestrictsBothModeTypes() throws {
        let hp = ScreenMode(ioModeID: 7, width: 1280, height: 720, pixelWidth: 2560, pixelHeight: 1440, refreshRate: 60)
        let rule = try #require(UURemote.identity.displayRule)
        let normal = ModeTarget.exact(hp, permanently: true)
        let doubled = ModeTarget.hiDPI(width: 1280, height: 720)
        let own = OtherDisplay.Hardware(vendor: ScreenSpec.vendorID, product: ScreenSpec.landscapeProductID, serial: 1)
        let panel = OtherDisplay.Hardware(vendor: 0x10ac, product: 1, serial: 1)
        #expect(own.allows(doubled, excluding: [rule]))
        #expect(!own.allows(normal, excluding: [rule]))
        #expect(!panel.allows(doubled, excluding: [rule]))
        #expect(panel.allows(normal, excluding: [rule]))
        for product: UInt32 in [20993, 20994] {
            let remote = OtherDisplay.Hardware(vendor: 21828, product: product, serial: 1)
            #expect(!remote.allows(normal, excluding: [rule]))
            #expect(!remote.allows(doubled, excluding: [rule]))
        }
    }
}
