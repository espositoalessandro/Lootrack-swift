#if (DEBUG && os(iOS) && !targetEnvironment(macCatalyst)) || PROVISIONING_TESTS
    import Foundation
    import Observation

    @MainActor
    @Observable
    final class ProvisioningService {
        private(set) var expirationDate: Date?

        func refresh() {
            expirationDate = Self.expirationDate(at: Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"))
        }

        static func expirationDate(at url: URL?) -> Date? {
            guard let url, let profile = try? Data(contentsOf: url) else {
                return nil
            }

            return expirationDate(in: profile)
        }

        static func expirationDate(in profile: Data) -> Date? {
            guard let payload = propertyListPayload(in: profile),
                  let properties = (try? PropertyListSerialization.propertyList(from: payload, format: nil)) as? [String: Any],
                  let expirationDate = properties["ExpirationDate"] as? Date,
                  (Date.distantPast ... Date.distantFuture).contains(expirationDate) else {
                return nil
            }

            return expirationDate
        }

        /// Read the encapsulated plist from CMS SignedData. iOS handles signature validation
        /// when it installs and runs the app.
        private static func propertyListPayload(in profile: Data) -> Data? {
            let signedDataOID = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x02])
            let dataOID = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x01])

            var envelope = DERReader(profile)
            guard var contentInfo = envelope.read(0x30),
                  envelope.isEmpty,
                  contentInfo.read(0x06)?.bytes == signedDataOID,
                  var wrapper = contentInfo.read(0xA0),
                  contentInfo.isEmpty,
                  var signedData = wrapper.read(0x30),
                  wrapper.isEmpty,
                  signedData.read(0x02) != nil, // version
                  signedData.read(0x31) != nil, // digestAlgorithms
                  var encapsulated = signedData.read(0x30),
                  encapsulated.read(0x06)?.bytes == dataOID,
                  var content = encapsulated.read(0xA0),
                  encapsulated.isEmpty,
                  let payload = content.read(0x04),
                  content.isEmpty else {
                return nil
            }

            _ = signedData.read(0xA0) // certificates, optional
            _ = signedData.read(0xA1) // revocation lists, optional
            guard signedData.read(0x31) != nil, signedData.isEmpty else { // signerInfos
                return nil
            }

            return payload.bytes
        }
    }

    private struct DERReader {
        private(set) var bytes: Data

        var isEmpty: Bool {
            bytes.isEmpty
        }

        init(_ bytes: Data) {
            self.bytes = bytes
        }

        mutating func read(_ tag: UInt8) -> DERReader? {
            let start = bytes.startIndex
            guard bytes.count >= 2, bytes[start] == tag else {
                return nil
            }

            let firstLengthByte = Int(bytes[start + 1])
            var headerLength = 2
            var length = firstLengthByte

            if firstLengthByte >= 0x80 {
                let lengthByteCount = firstLengthByte & 0x7F
                headerLength += lengthByteCount
                guard (1 ... 4).contains(lengthByteCount), bytes.count >= headerLength else {
                    return nil
                }

                length = bytes.dropFirst(2).prefix(lengthByteCount).reduce(0) { ($0 << 8) | Int($1) }
            }

            guard length <= bytes.count - headerLength else {
                return nil
            }

            let valueStart = start + headerLength
            let valueEnd = valueStart + length
            let value = bytes[valueStart ..< valueEnd]
            bytes = bytes[valueEnd...]
            return DERReader(value)
        }
    }
#endif
