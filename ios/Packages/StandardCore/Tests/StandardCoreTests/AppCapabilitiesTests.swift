import Foundation
import Testing
@testable import StandardCore

@Suite struct AppCapabilitiesTests {
    /// A provisioning profile as installed: signature bytes around the XML property list.
    func profile(_ entitlements: String) -> Data {
        var data = Data([0x30, 0x82, 0x1F, 0x00, 0x06, 0x09])
        data.append(Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Name</key><string>iOS Team Provisioning Profile</string>
        <key>Entitlements</key><dict>\(entitlements)</dict>
        </dict></plist>
        """.utf8))
        data.append(Data([0xA0, 0x82, 0x0B, 0x00]))
        return data
    }

    @Test func aFreeAppleIDHidesWhatItCannotSign() {
        let free = profile("<key>application-identifier</key><string>ABC.app.lifeos</string><key>get-task-allow</key><true/>")
        #expect(AppCapabilities.from(provisioningProfile: free) == AppCapabilities(iCloud: false, signInWithApple: false, push: false))
    }

    @Test func aPaidProfileShowsEverythingItGrants() {
        let paid = profile("""
        <key>aps-environment</key><string>development</string>
        <key>com.apple.developer.icloud-services</key><array><string>CloudKit</string></array>
        <key>com.apple.developer.applesignin</key><array><string>Default</string></array>
        """)
        #expect(AppCapabilities.from(provisioningProfile: paid) == .all)
        let pushOnly = profile("<key>aps-environment</key><string>production</string>")
        #expect(AppCapabilities.from(provisioningProfile: pushOnly) == AppCapabilities(iCloud: false, signInWithApple: false, push: true))
    }

    @Test func withoutAReadableProfileNothingIsHidden() {
        #expect(AppCapabilities.from(provisioningProfile: nil) == .all, "App Store, TestFlight and Simulator have no profile")
        #expect(AppCapabilities.from(provisioningProfile: Data([0x00, 0x01, 0x02])) == .all)
        #expect(AppCapabilities.from(provisioningProfile: Data("<?xml no plist".utf8)) == .all)
    }
}
