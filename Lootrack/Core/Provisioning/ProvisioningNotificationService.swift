#if (DEBUG && os(iOS) && !targetEnvironment(macCatalyst)) || PROVISIONING_TESTS
    import Foundation

    enum ProvisioningNotificationPlan: Equatable {
        case cancelPending
        case keepPending
        case schedule(Date)
        case deliverNow

        static func decide(expirationDate: Date?,
                           now: Date,
                           pendingExpiration: Date?,
                           lastScheduledExpiration: Date?) -> Self {
            guard let expirationDate, expirationDate > now else {
                return .cancelPending
            }

            if pendingExpiration == expirationDate {
                return .keepPending
            }

            let warningDate = expirationDate.addingTimeInterval(-ProvisioningValidity.warningLeadTime)
            if warningDate > now {
                return .schedule(warningDate)
            }

            return lastScheduledExpiration == expirationDate ? .cancelPending : .deliverNow
        }
    }
#endif

#if DEBUG && os(iOS) && !targetEnvironment(macCatalyst)
    import OSLog
    import UserNotifications

    @MainActor
    final class ProvisioningNotificationService: NSObject, UNUserNotificationCenterDelegate {
        private nonisolated static let identifier = "lootrack.provisioning-expiration"
        private static let expirationKey = "provisioningExpirationDate"
        private static let lastScheduledKey = "provisioningLastScheduledExpiration"
        private static let didRequestAuthorizationKey = "provisioningDidRequestNotificationAuthorization"
        private static let logger = Logger(subsystem: "com.alessandroesposito.Lootrack", category: "Provisioning")

        private let center = UNUserNotificationCenter.current()
        private let defaults = UserDefaults.standard
        private var isRefreshing = false
        private var didAttemptAuthorization = false

        override init() {
            super.init()
            center.delegate = self
        }

        func refresh(expirationDate: Date?) async {
            guard !isRefreshing else { return }
            isRefreshing = true
            defer { isRefreshing = false }

            guard let expirationDate, expirationDate > .now, await canNotify() else {
                cancelPending()
                return
            }

            let pending = await center.pendingNotificationRequests().first { $0.identifier == Self.identifier }
            let pendingExpiration = pending?.content.userInfo[Self.expirationKey] as? Date
            let lastScheduledExpiration = defaults.object(forKey: Self.lastScheduledKey) as? Date
            let now = Date.now
            let plan = ProvisioningNotificationPlan.decide(expirationDate: expirationDate,
                                                           now: now,
                                                           pendingExpiration: pendingExpiration,
                                                           lastScheduledExpiration: lastScheduledExpiration)

            let trigger: UNNotificationTrigger?
            let content = UNMutableNotificationContent()
            switch plan {
            case .cancelPending:
                cancelPending()
                return
            case .keepPending:
                defaults.set(expirationDate, forKey: Self.lastScheduledKey)
                return
            case let .schedule(warningDate):
                content.title = "Lootrack expires in 2 days"
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, warningDate.timeIntervalSinceNow),
                                                            repeats: false)
            case .deliverNow:
                let validity = ProvisioningValidity(expirationDate: expirationDate, now: now)
                content.title = validity.status == .critical
                    ? "Lootrack expires within 24 hours"
                    : "Lootrack expires within 2 days"
                trigger = nil
            }

            content.body = "Connect your iPhone to your Mac's network to renew Lootrack."
            content.sound = .default
            content.userInfo = [Self.expirationKey: expirationDate]

            if lastScheduledExpiration != expirationDate {
                center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
            }

            do {
                // Adding the same identifier replaces the previous pending warning.
                try await center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger))
                defaults.set(expirationDate, forKey: Self.lastScheduledKey)
            } catch {
                cancelPending()
                Self.logger.error("Could not schedule provisioning warning: \(error.localizedDescription)")
            }
        }

        private func canNotify() async -> Bool {
            switch await center.notificationSettings().authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                return true
            case .notDetermined:
                guard !didAttemptAuthorization, !defaults.bool(forKey: Self.didRequestAuthorizationKey) else {
                    return false
                }
                didAttemptAuthorization = true

                do {
                    let authorized = try await center.requestAuthorization(options: [.alert, .sound])
                    defaults.set(true, forKey: Self.didRequestAuthorizationKey)
                    return authorized
                } catch {
                    Self.logger.error("Could not request notification authorization: \(error.localizedDescription)")
                    return false
                }
            case .denied:
                return false
            @unknown default:
                return false
            }
        }

        private func cancelPending() {
            center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])

            // A warning canceled before it was due can still be sent if tracking resumes.
            if let expiration = defaults.object(forKey: Self.lastScheduledKey) as? Date,
               expiration.timeIntervalSinceNow > ProvisioningValidity.warningLeadTime {
                defaults.removeObject(forKey: Self.lastScheduledKey)
            }
        }

        nonisolated func userNotificationCenter(_: UNUserNotificationCenter,
                                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
            guard notification.request.identifier == Self.identifier else { return [] }

            return [.banner, .list, .sound]
        }
    }
#endif
