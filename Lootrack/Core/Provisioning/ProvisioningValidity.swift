#if (DEBUG && os(iOS) && !targetEnvironment(macCatalyst)) || PROVISIONING_TESTS
    import Foundation

    struct ProvisioningValidity {
        enum Status {
            case healthy
            case warning
            case critical
            case expired
        }

        private static let hour: TimeInterval = 60 * 60
        private static let day = 24 * hour
        static let warningLeadTime = 2 * day

        let remaining: TimeInterval

        init(expirationDate: Date, now: Date) {
            remaining = max(0, expirationDate.timeIntervalSince(now))
        }

        var status: Status {
            if remaining == 0 {
                return .expired
            }
            if remaining < Self.day {
                return .critical
            }
            if remaining <= Self.warningLeadTime {
                return .warning
            }
            return .healthy
        }

        func formatted(locale: Locale) -> String {
            if status == .expired {
                return String(localized: "Expired", locale: locale)
            }

            if remaining < 60 {
                return String(localized: "Less than a minute", locale: locale)
            }

            let showsDays = remaining >= Self.day
            let smallestUnit = showsDays ? Self.hour : 60
            let wholeSeconds = (remaining / smallestUnit).rounded(.down) * smallestUnit
            let units: [Duration.UnitsFormatStyle.Unit] = showsDays ? [.days, .hours] : [.hours, .minutes]
            let style = Duration.UnitsFormatStyle(allowedUnits: Set(units), width: .wide).locale(locale)
            return Duration.seconds(wholeSeconds).formatted(style)
        }
    }
#endif
