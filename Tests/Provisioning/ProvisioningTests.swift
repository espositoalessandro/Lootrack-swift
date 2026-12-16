import Foundation

private struct FailedCheck: Error, CustomStringConvertible {
    let description: String
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw FailedCheck(description: message)
    }
}

@main
struct ProvisioningTests {
    static func main() throws {
        try checkParsing()
        try checkValidity()
        try checkNotificationPlans()

        if CommandLine.arguments.count == 3 {
            let profile = URL(fileURLWithPath: CommandLine.arguments[1])
            let expected = ISO8601DateFormatter().date(from: CommandLine.arguments[2])
            try check(expected != nil && ProvisioningService.expirationDate(at: profile) == expected,
                      "The embedded profile expiration must match the independently decoded date")
        }

        print("Provisioning tests passed")
    }

    private static func checkParsing() throws {
        let expiration = Date(timeIntervalSinceReferenceDate: 820_000_000)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["ExpirationDate": expiration],
                                                       format: .xml,
                                                       options: 0)
        let profile = wrapInCMS(plist)
        try check(ProvisioningService.expirationDate(in: profile) == expiration, "Read the CMS payload date")
        try check(ProvisioningService.expirationDate(in: profile.dropLast()) == nil, "Ignore a truncated CMS envelope")
        try check(ProvisioningService.expirationDate(in: profile + Data([0])) == nil, "Ignore trailing CMS data")
        try check(ProvisioningService.expirationDate(in: plist) == nil, "Ignore a missing CMS envelope")
        try check(ProvisioningService.expirationDate(in: wrapInCMS(Data("not a plist".utf8))) == nil,
                  "Ignore malformed payloads")

        for properties in [[:], ["ExpirationDate": "2030-01-01"]] {
            let invalidPlist = try PropertyListSerialization.data(fromPropertyList: properties, format: .xml, options: 0)
            try check(ProvisioningService.expirationDate(in: wrapInCMS(invalidPlist)) == nil,
                      "Ignore an absent or mistyped ExpirationDate")
        }

        let missingFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try check(ProvisioningService.expirationDate(at: nil) == nil, "Ignore a missing bundle resource")
        try check(ProvisioningService.expirationDate(at: missingFile) == nil, "Ignore a file that cannot be read")
    }

    private static func checkValidity() throws {
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
        let hour: TimeInterval = 3600
        let locale = Locale(identifier: "en_US")

        func validity(after seconds: TimeInterval) -> ProvisioningValidity {
            ProvisioningValidity(expirationDate: now.addingTimeInterval(seconds), now: now)
        }

        let sixDaysAndTwelveHours = validity(after: 156 * hour)
        try check(sixDaysAndTwelveHours.remaining == 156 * hour, "Compute validity from the supplied date")
        try check(sixDaysAndTwelveHours.formatted(locale: locale) == "6 days, 12 hours", "Format days and hours")
        try check(validity(after: 48 * hour + 1).status == .healthy, "Over 48 hours is healthy")
        try check(validity(after: 48 * hour).status == .warning, "Exactly 48 hours starts the warning period")
        try check(validity(after: 24 * hour).status == .warning, "Exactly 24 hours is still a warning")
        try check(validity(after: 24 * hour - 1).status == .critical, "Under 24 hours is critical")
        try check(validity(after: 1).formatted(locale: locale) == "Less than a minute", "Format sub-minute validity")
        try check(validity(after: 0).status == .expired, "The expiration instant is expired")
        try check(validity(after: -1).remaining == 0, "Expired profiles have no remaining validity")
    }

    private static func checkNotificationPlans() throws {
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
        let hour: TimeInterval = 3600
        let late = now.addingTimeInterval(6 * hour)
        let threshold = now.addingTimeInterval(48 * hour)
        let renewed = now.addingTimeInterval(7 * 24 * hour)
        let warningDate = now.addingTimeInterval(5 * 24 * hour)

        func plan(_ expiration: Date?, pending: Date? = nil, lastScheduled: Date? = nil) -> ProvisioningNotificationPlan {
            .decide(expirationDate: expiration, now: now, pendingExpiration: pending, lastScheduledExpiration: lastScheduled)
        }

        try check(plan(nil, pending: renewed) == .cancelPending, "Missing information cancels old warnings")
        try check(plan(now, pending: renewed) == .cancelPending, "Expired profiles cancel old warnings")
        try check(plan(renewed) == .schedule(warningDate), "Schedule exactly 48 hours before expiration")
        try check(plan(renewed, pending: late, lastScheduled: late) == .schedule(warningDate), "Renewal replaces an old warning")
        try check(plan(renewed, pending: renewed) == .keepPending, "Keep the same profile's pending warning")
        try check(plan(renewed, lastScheduled: renewed) == .schedule(warningDate), "Restore a missing warning before it is due")
        try check(plan(threshold) == .deliverNow, "The exact 48-hour threshold is already due")
        try check(plan(late, pending: renewed, lastScheduled: renewed) == .deliverNow, "A new near-expiry profile is due immediately")
        try check(plan(late, pending: late, lastScheduled: late) == .keepPending, "Keep a due request the system is processing")
        try check(plan(late, lastScheduled: late) == .cancelPending, "Skip repeat alerts after the warning was queued")
    }

    private static func wrapInCMS(_ plist: Data) -> Data {
        let oidPrefix: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07]
        let dataOID = der(0x06, Data(oidPrefix + [0x01]))
        let signedDataOID = der(0x06, Data(oidPrefix + [0x02]))
        let payload = der(0x30, dataOID + der(0xA0, der(0x04, plist)))
        let signedData = der(0x30, der(0x02, Data([1])) + der(0x31, Data()) + payload + der(0x31, Data()))
        return der(0x30, signedDataOID + der(0xA0, signedData))
    }

    private static func der(_ tag: UInt8, _ content: Data) -> Data {
        if content.count < 128 {
            return Data([tag, UInt8(content.count)]) + content
        }

        let length = content.count
        let lengthBytes = length < 256 ? [UInt8(length)] : [UInt8(length >> 8), UInt8(truncatingIfNeeded: length)]
        return Data([tag, 0x80 | UInt8(lengthBytes.count)] + lengthBytes) + content
    }
}
