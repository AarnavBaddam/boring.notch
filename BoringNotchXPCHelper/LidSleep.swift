//
//  LidSleep.swift
//  BoringNotchXPCHelper
//
//  Whether closing the lid puts the Mac to sleep. A sandboxed app may not decide that, so the helper does.
//

import Foundation
import IOKit
import IOKit.pwr_mgt

final class LidSleep {
    static let shared = LidSleep()

    /// kPMSetClamshellSleepState in IOKit/pwr_mgt/IOPMLibDefs.h, which Swift doesn't see.
    private static let setClamshellSleepState: UInt32 = 12

    private let queue = DispatchQueue(label: "LidSleep")
    private var isPrevented = false

    func set(allowed: Bool, reply: @escaping (Bool) -> Void) {
        queue.async { reply(self.apply(allowed)) }
    }

    /// The notch has gone, and with it whoever would have allowed it again.
    func restore() {
        queue.sync { if isPrevented { _ = apply(true) } }
    }

    private func apply(_ allowed: Bool) -> Bool {
        let port = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard port != 0 else { return false }
        defer { IOServiceClose(port) }
        var isDisabled: UInt64 = allowed ? 0 : 1
        guard IOConnectCallScalarMethod(port, Self.setClamshellSleepState, &isDisabled, 1, nil, nil) == kIOReturnSuccess else { return false }
        isPrevented = !allowed
        return true
    }
}
