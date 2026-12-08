import Foundation
import CLibIMobileDevice

private let clientLabel = "iPhoneExplorer"

/// Finds iPhones attached over USB (talks to usbmuxd, which macOS already runs).
enum DeviceDiscovery {
    static func connectedUDIDs() -> [String] {
        var raw: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        var count: Int32 = 0
        guard idevice_get_device_list(&raw, &count) == IDEVICE_E_SUCCESS, let list = raw else { return [] }
        defer { idevice_device_list_free(list) }

        var udids: [String] = []
        for i in 0..<Int(count) {
            if let p = list[i] { udids.append(String(cString: p)) }
        }
        return udids
    }
}

/// An authenticated (paired) lockdown session with one iPhone.
/// Not thread-safe; DeviceSession serialises access.
final class DeviceConnection {
    let udid: String
    private(set) var name = "iPhone"
    private var device: idevice_t?
    private var lockdown: lockdownd_client_t?

    init(udid: String) throws {
        self.udid = udid

        var rawDevice: idevice_t?
        guard idevice_new(&rawDevice, udid) == IDEVICE_E_SUCCESS, let dev = rawDevice else {
            throw DeviceError("Could not open the iPhone. Unplug and reconnect the cable.")
        }

        // The handshake also pairs the first time. The iPhone then shows “Trust This Computer?”.
        var rawLockdown: lockdownd_client_t?
        let err = lockdownd_client_new_with_handshake(dev, &rawLockdown, clientLabel)
        guard err == LOCKDOWN_E_SUCCESS, let ld = rawLockdown else {
            idevice_free(dev)
            throw DeviceError(Self.describe(err))
        }

        self.device = dev
        self.lockdown = ld

        var cname: UnsafeMutablePointer<CChar>?
        if lockdownd_get_device_name(ld, &cname) == LOCKDOWN_E_SUCCESS, let cname {
            name = String(cString: cname)
            free(cname)
        }
    }

    deinit {
        if let lockdown { lockdownd_client_free(lockdown) }
        if let device { idevice_free(device) }
    }

    static func describe(_ error: lockdownd_error_t) -> String {
        switch error {
        case LOCKDOWN_E_PASSWORD_PROTECTED:
            return "The iPhone is locked. Unlock it and keep the screen on."
        case LOCKDOWN_E_PAIRING_DIALOG_RESPONSE_PENDING:
            return "Tap “Trust” on your iPhone, then enter your passcode if asked."
        case LOCKDOWN_E_USER_DENIED_PAIRING:
            return "Pairing was declined on the iPhone. Unplug, reconnect, and tap “Trust”."
        default:
            return "Could not talk to the iPhone (lockdown error \(error.rawValue))."
        }
    }

    // MARK: Roots

    func roots() throws -> [RemoteRoot] {
        var result = [RemoteRoot(id: "media", title: "Photos & Media", kind: .media)]
        result += try fileSharingApps()
        return result
    }

    /// User apps that opted in to iTunes/Finder file sharing (UIFileSharingEnabled).
    private func fileSharingApps() throws -> [RemoteRoot] {
        var rawClient: instproxy_client_t?
        let startErr = instproxy_client_start_service(device, &rawClient, clientLabel)
        guard startErr == INSTPROXY_E_SUCCESS, let client = rawClient else {
            throw DeviceError("Could not list installed apps (error \(startErr.rawValue)).")
        }
        defer { instproxy_client_free(client) }

        // Built with the plist API because the C options helpers are variadic (not callable from Swift).
        let options = plist_new_dict()
        defer { plist_free(options) }
        plist_dict_set_item(options, "ApplicationType", plist_new_string("User"))
        let attributes = plist_new_array()
        for key in ["CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName", "UIFileSharingEnabled"] {
            plist_array_append_item(attributes, plist_new_string(key))
        }
        plist_dict_set_item(options, "ReturnAttributes", attributes)

        var rawResult: plist_t?
        let err = instproxy_browse(client, options, &rawResult)
        guard err == INSTPROXY_E_SUCCESS, let apps = rawResult else {
            throw DeviceError("Could not list installed apps (error \(err.rawValue)).")
        }
        defer { plist_free(apps) }

        var roots: [RemoteRoot] = []
        for i in 0..<plist_array_get_size(apps) {
            guard let app = plist_array_get_item(apps, i) else { continue }
            guard let bundleID = Self.string(app, "CFBundleIdentifier") else { continue }
            guard Self.bool(app, "UIFileSharingEnabled") else { continue }
            let title = Self.string(app, "CFBundleDisplayName") ?? Self.string(app, "CFBundleName") ?? bundleID
            roots.append(RemoteRoot(id: "app:\(bundleID)", title: title, kind: .app(bundleID: bundleID)))
        }
        return roots.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: AFC clients

    func openMediaClient() throws -> AFCClient {
        let service = try startService("com.apple.afc")
        defer { lockdownd_service_descriptor_free(service) }

        var rawAFC: afc_client_t?
        let err = afc_client_new(device, service, &rawAFC)
        guard err == AFC_E_SUCCESS, let afc = rawAFC else {
            throw DeviceError("Could not open the media area (AFC error \(err.rawValue)).")
        }
        return AFCClient(afc: afc)
    }

    func openAppClient(bundleID: String) throws -> AFCClient {
        var rawHouse: house_arrest_client_t?
        let startErr = house_arrest_client_start_service(device, &rawHouse, clientLabel)
        guard startErr == HOUSE_ARREST_E_SUCCESS, let house = rawHouse else {
            throw DeviceError("Could not reach the app’s files (error \(startErr.rawValue)).")
        }

        let cmdErr = house_arrest_send_command(house, "VendDocuments", bundleID)
        guard cmdErr == HOUSE_ARREST_E_SUCCESS else {
            house_arrest_client_free(house)
            throw DeviceError("The iPhone refused file access for \(bundleID) (error \(cmdErr.rawValue)).")
        }

        var rawResult: plist_t?
        _ = house_arrest_get_result(house, &rawResult)
        if let result = rawResult {
            defer { plist_free(result) }
            if let message = Self.string(result, "Error") {
                house_arrest_client_free(house)
                throw DeviceError("The app refused access: \(message)")
            }
        }

        var rawAFC: afc_client_t?
        let err = afc_client_new_from_house_arrest_client(house, &rawAFC)
        guard err == AFC_E_SUCCESS, let afc = rawAFC else {
            house_arrest_client_free(house)
            throw DeviceError("Could not open the app’s Documents folder (AFC error \(err.rawValue)).")
        }
        return AFCClient(afc: afc, house: house)
    }

    private func startService(_ identifier: String) throws -> lockdownd_service_descriptor_t {
        var raw: lockdownd_service_descriptor_t?
        let err = lockdownd_start_service(lockdown, identifier, &raw)
        guard err == LOCKDOWN_E_SUCCESS, let service = raw else {
            throw DeviceError(Self.describe(err))
        }
        return service
    }

    // MARK: plist helpers

    private static func string(_ node: plist_t, _ key: String) -> String? {
        guard let item = plist_dict_get_item(node, key) else { return nil }
        var raw: UnsafeMutablePointer<CChar>?
        plist_get_string_val(item, &raw)
        guard let cstr = raw else { return nil }
        defer { free(cstr) }
        return String(cString: cstr)
    }

    private static func bool(_ node: plist_t, _ key: String) -> Bool {
        guard let item = plist_dict_get_item(node, key) else { return false }
        var value: UInt8 = 0
        plist_get_bool_val(item, &value)
        return value != 0
    }
}
