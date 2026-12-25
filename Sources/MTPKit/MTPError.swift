import Foundation
import Lingo
import IOKit

public enum MTPError: Error, Equatable {
    case response(UInt16)
    case disconnected
    case inUse(by: String?)
    case usb(Int32)
    case timedOut
    case cancelled
    case malformed(String)
    case unsupported(String)
    case verificationFailed
    case local(String)

    static func from(_ error: Error) -> MTPError {
        if let error = error as? MTPError { return error }
        if error is CancellationError { return .cancelled }
        if error is WireError { return .malformed(t("incomplete answer")) }
        let ns = error as NSError
        guard ns.domain == NSMachErrorDomain || ns.domain == "IOUSBHostErrorDomain" else { return .local(ns.localizedDescription) }
        let code = Int32(truncatingIfNeeded: ns.code)
        switch code {
        case kReturnNoDevice, kReturnNotAttached, kReturnNotResponding, kReturnAborted, kReturnNotOpen, kReturnOffline: return .disconnected
        case kReturnExclusiveAccess, kReturnBusy: return .inUse(by: nil)
        default: return .usb(code)
        }
    }

    /// The device will not answer again on this connection.
    public var endsConnection: Bool {
        switch self {
        case .disconnected, .timedOut, .usb: true
        default: false
        }
    }
}

// The IOReturn macros do not reach Swift.
private func ioReturn(_ code: UInt32) -> Int32 { Int32(bitPattern: 0xE000_0000 | code) }
private let kReturnNoDevice = ioReturn(0x2C0), kReturnExclusiveAccess = ioReturn(0x2C5), kReturnBusy = ioReturn(0x2D5)
private let kReturnOffline = ioReturn(0x2D7), kReturnNotAttached = ioReturn(0x2D9), kReturnNotOpen = ioReturn(0x2CD)
private let kReturnAborted = ioReturn(0x2EB), kReturnNotResponding = ioReturn(0x2ED)

extension MTPError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .response(let code): Self.explain(code)
        case .disconnected: t("The device has been disconnected.")
        case .inUse(let owner): owner.map { t("\($0) is using the device.") } ?? t("Another program is using the device.")
        case .usb(let code): t("USB failure (0x\(String(UInt32(bitPattern: code), radix: 16))).")
        case .timedOut: t("The device has stopped answering.")
        case .cancelled: t("Cancelled.")
        case .malformed(let what): t("The device has sent something that makes no sense: \(what).")
        case .unsupported(let what): t("This device does not allow \(what).")
        case .verificationFailed: t("The copy is not the same as the original.")
        case .local(let message): message
        }
    }

    private static func explain(_ code: UInt16) -> String {
        switch code {
        case 0x2002: t("The device has refused. If the name has accents or symbols, try without them.")
        case 0x2003: t("The connection with the device has closed.")
        case 0x2005: t("This device does not know how to do that.")
        case 0x2007: t("The copy was left unfinished.")
        case 0x2008, 0x2013: t("That storage is no longer available.")
        case 0x2009: t("That file is no longer on the device.")
        case 0x200C: t("There is no room left on the device.")
        case 0x200D: t("That file is write protected.")
        case 0x200E: t("That storage is read only.")
        case 0x200F: t("The device does not let anybody touch that file or folder.")
        case 0x2010: t("That file has no thumbnail.")
        case 0x2019: t("The device is busy.")
        case 0x201A: t("The destination folder no longer exists.")
        case 0xA809: t("The file is too big for that storage.")
        default: t("The device has answered with error 0x\(String(code, radix: 16)).")
        }
    }
}
