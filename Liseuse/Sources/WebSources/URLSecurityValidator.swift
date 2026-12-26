import Darwin
import Foundation

enum URLSecurityValidator {
    private static let allowedHostSeparators = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: ","))

    private static let blockedLocalSuffixes: [String] = [
        ".localhost",
        ".local",
        ".internal",
        ".home.arpa"
    ]

    static func normalizeHost(_ rawHost: String) -> String {
        var host = rawHost
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        while host.hasSuffix(".") {
            host.removeLast()
        }

        if host.hasPrefix("["), host.hasSuffix("]"), host.count >= 2 {
            host = String(host.dropFirst().dropLast())
            host = host.trimmingCharacters(in: .whitespacesAndNewlines)
            while host.hasSuffix(".") {
                host.removeLast()
            }
        }

        return host
    }

    static func parseAllowedHostsInput(_ input: String) -> [String] {
        let tokens = input.components(separatedBy: allowedHostSeparators)
        var results: [String] = []
        var seen = Set<String>()

        for rawToken in tokens {
            let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                continue
            }

            var candidate = extractHostCandidate(from: trimmed)
            while candidate.hasPrefix("*.") {
                candidate.removeFirst(2)
            }

            let normalized = normalizeHost(candidate)
            guard !normalized.isEmpty else {
                continue
            }

            if seen.insert(normalized).inserted {
                results.append(normalized)
            }
        }

        return results
    }

    static func hostMatchesAllowedHosts(_ host: String, allowedHosts: [String]) -> Bool {
        let normalizedHost = normalizeHost(host)
        guard !normalizedHost.isEmpty else {
            return false
        }

        for rawAllowed in allowedHosts {
            var candidate = rawAllowed.trimmingCharacters(in: .whitespacesAndNewlines)
            while candidate.hasPrefix("*.") {
                candidate.removeFirst(2)
            }
            let allowed = normalizeHost(candidate)
            guard !allowed.isEmpty else {
                continue
            }
            if normalizedHost == allowed || normalizedHost.hasSuffix("." + allowed) {
                return true
            }
        }

        return false
    }

    static func isLocalOrPrivateHost(_ rawHost: String) -> Bool {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return true
        }

        // Reject IPv6 zone IDs (%en0, %25en0), credentials, path separators, or control whitespace.
        if trimmed.contains("%") ||
            trimmed.contains("@") ||
            trimmed.contains("/") ||
            trimmed.contains("\\") ||
            trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            return true
        }

        let host = normalizeHost(trimmed)
        guard !host.isEmpty else {
            return true
        }

        if host == "localhost" || blockedLocalSuffixes.contains(where: { host.hasSuffix($0) }) {
            return true
        }

        // IPv6 literal check.
        if host.contains(":") {
            guard let ipv6Bytes = parseIPv6Bytes(host) else {
                return true
            }
            return isPrivateOrReservedIPv6(ipv6Bytes)
        }

        // Reject single-label hosts without a dot (intranet names and single-integer decimal/hex IPs).
        if !host.contains(".") {
            return true
        }

        // Canonical dotted-quad IPv4 check.
        if let canonicalIPv4 = parseCanonicalIPv4(host) {
            return isPrivateOrReservedIPv4(canonicalIPv4)
        }

        // Belt-and-suspenders inet_pton check for any dotted IPv4 representation.
        if let systemIPv4 = parseSystemIPv4(host) {
            return isPrivateOrReservedIPv4(systemIPv4)
        }

        // Reject any non-canonical / obfuscated IPv4 form (octal, hex, shorthand 127.1, leading zeros)
        // to eliminate parser-differential SSRF.
        if looksLikeObfuscatedIPv4(host) {
            return true
        }

        return false
    }

    static func validateHTTPSURL(
        _ urlString: String,
        allowedHosts: [String]? = nil
    ) throws -> URL {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WebSourceError.invalidURL
        }

        if let rawScheme = extractLeadingScheme(from: trimmed), rawScheme != "https" {
            throw WebSourceError.nonHTTPSURL
        }

        if let rawAuthority = extractRawAuthority(from: trimmed) {
            if rawAuthority.contains("@") {
                throw WebSourceError.credentialsInURL
            }
            if rawAuthority.contains("\\") {
                throw WebSourceError.invalidURL
            }
            if rawAuthority.hasPrefix("["), rawAuthority.contains("%") {
                throw WebSourceError.localOrPrivateHost
            }
        }

        guard let components = URLComponents(string: trimmed) else {
            throw WebSourceError.invalidURL
        }

        guard let scheme = components.scheme?.lowercased(), !scheme.isEmpty else {
            throw WebSourceError.invalidURL
        }

        guard scheme == "https" else {
            throw WebSourceError.nonHTTPSURL
        }

        guard let rawAuthority = extractRawAuthority(from: trimmed), !rawAuthority.isEmpty else {
            throw WebSourceError.invalidURL
        }

        if rawAuthority.contains("@") {
            throw WebSourceError.credentialsInURL
        }

        if rawAuthority.contains("\\") {
            throw WebSourceError.invalidURL
        }

        if components.user != nil ||
            components.password != nil ||
            components.percentEncodedUser != nil ||
            components.percentEncodedPassword != nil {
            throw WebSourceError.credentialsInURL
        }

        if let encodedHost = components.percentEncodedHost, encodedHost.contains("%") {
            throw WebSourceError.localOrPrivateHost
        }

        guard let host = components.host, !host.isEmpty else {
            throw WebSourceError.invalidURL
        }

        let rawHostFromAuthority = extractHostFromAuthority(rawAuthority)
        if let rawHostFromAuthority, isLocalOrPrivateHost(rawHostFromAuthority) {
            throw WebSourceError.localOrPrivateHost
        }

        if isLocalOrPrivateHost(host) {
            throw WebSourceError.localOrPrivateHost
        }

        if let allowedHosts {
            guard hostMatchesAllowedHosts(host, allowedHosts: allowedHosts) else {
                throw WebSourceError.blockedDomain(normalizeHost(host))
            }
        }

        guard let validatedURL = components.url else {
            throw WebSourceError.invalidURL
        }

        return validatedURL
    }

    static func validateHTTPSURL(
        _ url: URL,
        allowedHosts: [String]? = nil
    ) throws -> URL {
        return try validateHTTPSURL(url.absoluteURL.absoluteString, allowedHosts: allowedHosts)
    }

    // MARK: - Private Parsing Helpers

    private static func extractHostCandidate(from token: String) -> String {
        if token.contains("://"),
           let components = URLComponents(string: token),
           let host = components.host,
           !host.isEmpty {
            return host
        }

        if token.contains("/") || (!token.hasPrefix("[") && token.filter({ $0 == ":" }).count == 1) {
            if let components = URLComponents(string: "https://" + token),
               let host = components.host,
               !host.isEmpty {
                return host
            }
            if let slashIndex = token.firstIndex(of: "/") {
                return String(token[..<slashIndex])
            }
        }

        return token
    }

    private static func extractLeadingScheme(from urlString: String) -> String? {
        guard let colonIndex = urlString.firstIndex(of: ":"),
              colonIndex > urlString.startIndex else {
            return nil
        }

        let schemeSlice = urlString[..<colonIndex]
        guard let first = schemeSlice.first,
              let firstASCII = first.asciiValue,
              (firstASCII >= 65 && firstASCII <= 90) || (firstASCII >= 97 && firstASCII <= 122) else {
            return nil
        }

        for char in schemeSlice.dropFirst() {
            guard let ascii = char.asciiValue else {
                return nil
            }
            let isAlpha = (ascii >= 65 && ascii <= 90) || (ascii >= 97 && ascii <= 122)
            let isDigit = ascii >= 48 && ascii <= 57
            let isSchemeSymbol = ascii == 43 || ascii == 45 || ascii == 46 // +, -, .
            if !isAlpha && !isDigit && !isSchemeSymbol {
                return nil
            }
        }

        return schemeSlice.lowercased()
    }

    private static func extractRawAuthority(from urlString: String) -> String? {
        guard let schemeEnd = urlString.range(of: "://") else {
            return nil
        }
        let afterScheme = urlString[schemeEnd.upperBound...]
        if let delimiterIndex = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            return String(afterScheme[..<delimiterIndex])
        }
        return String(afterScheme)
    }

    private static func extractHostFromAuthority(_ authority: String) -> String? {
        guard !authority.isEmpty else {
            return nil
        }

        if authority.hasPrefix("[") {
            guard let closeBracket = authority.firstIndex(of: "]") else {
                return authority
            }
            return String(authority[...closeBracket])
        }

        if let colonIndex = authority.lastIndex(of: ":") {
            let portPart = authority[authority.index(after: colonIndex)...]
            if portPart.allSatisfy({ $0.isASCII && $0.isNumber }) {
                return String(authority[..<colonIndex])
            }
        }

        return authority
    }

    private static func parseCanonicalIPv4(_ host: String) -> UInt32? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else {
            return nil
        }

        var result: UInt32 = 0
        for part in parts {
            guard !part.isEmpty, part.count <= 3 else {
                return nil
            }
            guard part.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                return nil
            }
            if part.count > 1 && part.first == "0" {
                return nil
            }
            guard let octet = UInt32(part), octet <= 255 else {
                return nil
            }
            result = (result << 8) | octet
        }

        return result
    }

    private static func parseSystemIPv4(_ host: String) -> UInt32? {
        var addr = in_addr()
        let conversionResult = host.withCString { cString in
            inet_pton(AF_INET, cString, &addr)
        }
        guard conversionResult == 1 else {
            return nil
        }
        return withUnsafeBytes(of: &addr) { rawBuffer in
            let b0 = UInt32(rawBuffer[0]) << 24
            let b1 = UInt32(rawBuffer[1]) << 16
            let b2 = UInt32(rawBuffer[2]) << 8
            let b3 = UInt32(rawBuffer[3])
            return b0 | b1 | b2 | b3
        }
    }

    private static func looksLikeObfuscatedIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else {
            return true
        }

        // Empty label (e.g. "127..0.1" or ".example.com") is invalid.
        if parts.contains(where: \.isEmpty) {
            return true
        }

        // Any 1..4-part host whose labels are all numeric (decimal, octal, or 0x hex)
        // is an obfuscated/shorthand IPv4 literal (e.g. 127.1, 0177.0.0.1, 0x7f.0.0.1).
        if parts.count <= 4 && parts.allSatisfy({ isNumericIPv4Component($0) }) {
            return true
        }

        // A valid DNS TLD is never purely numeric or 0x-hex.
        if let lastPart = parts.last, isNumericIPv4Component(lastPart) {
            return true
        }

        return false
    }

    private static func isNumericIPv4Component(_ component: Substring) -> Bool {
        guard !component.isEmpty else {
            return false
        }

        if component.hasPrefix("0x") || component.hasPrefix("0X") {
            let hexDigits = component.dropFirst(2)
            return !hexDigits.isEmpty && hexDigits.allSatisfy { isASCIIHexDigit($0) }
        }

        return component.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func isASCIIHexDigit(_ char: Character) -> Bool {
        guard let scalar = char.asciiValue else {
            return false
        }
        return (scalar >= 48 && scalar <= 57) ||
            (scalar >= 65 && scalar <= 70) ||
            (scalar >= 97 && scalar <= 102)
    }

    private static func isPrivateOrReservedIPv4(_ ip: UInt32) -> Bool {
        let a = (ip >> 24) & 0xFF
        let b = (ip >> 16) & 0xFF
        let c = (ip >> 8) & 0xFF

        if a == 0 { return true }                          // 0.0.0.0/8 (current network)
        if a == 10 { return true }                         // 10.0.0.0/8 (RFC 1918)
        if a == 100 && (b & 0xC0) == 64 { return true }    // 100.64.0.0/10 (CGNAT)
        if a == 127 { return true }                        // 127.0.0.0/8 (loopback)
        if a == 169 && b == 254 { return true }            // 169.254.0.0/16 (link-local)
        if a == 172 && (b & 0xF0) == 16 { return true }    // 172.16.0.0/12 (RFC 1918)
        if a == 192 && b == 0 && c == 0 { return true }    // 192.0.0.0/24 (IETF protocol)
        if a == 192 && b == 0 && c == 2 { return true }    // 192.0.2.0/24 (TEST-NET-1)
        if a == 192 && b == 168 { return true }            // 192.168.0.0/16 (RFC 1918)
        if a == 198 && (b & 0xFE) == 18 { return true }    // 198.18.0.0/15 (benchmarking)
        if a >= 224 { return true }                        // 224.0.0.0/4 multicast + 240.0.0.0/4 reserved/broadcast

        return false
    }

    private static func parseIPv6Bytes(_ host: String) -> [UInt8]? {
        var addr = in6_addr()
        let conversionResult = host.withCString { cString in
            inet_pton(AF_INET6, cString, &addr)
        }
        guard conversionResult == 1 else {
            return nil
        }
        return withUnsafeBytes(of: &addr) { Array($0.prefix(16)) }
    }

    private static func isPrivateOrReservedIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else {
            return true
        }

        // :: (unspecified) and ::1 (loopback) and deprecated ::/96 IPv4-compatible
        let firstTwelveZero = bytes[0..<12].allSatisfy { $0 == 0 }
        if firstTwelveZero {
            return true
        }

        // fc00::/7 (Unique Local Addresses)
        if (bytes[0] & 0xFE) == 0xFC {
            return true
        }

        // fe80::/10 (Link-local) and fec0::/10 (Deprecated site-local)
        if bytes[0] == 0xFE && ((bytes[1] & 0xC0) == 0x80 || (bytes[1] & 0xC0) == 0xC0) {
            return true
        }

        // ff00::/8 (Multicast)
        if bytes[0] == 0xFF {
            return true
        }

        // 100::/64 (Discard-only RFC 6666)
        if bytes[0] == 0x01 && bytes[1] == 0x00 && bytes[2..<8].allSatisfy({ $0 == 0 }) {
            return true
        }

        // ::ffff:0:0/96 (IPv4-mapped IPv6)
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            let embeddedIPv4 = makeUInt32(bytes[12], bytes[13], bytes[14], bytes[15])
            return isPrivateOrReservedIPv4(embeddedIPv4)
        }

        // ::ffff:0:0:0/96 (IPv4-translated IPv6)
        if bytes[0..<8].allSatisfy({ $0 == 0 }) &&
            bytes[8] == 0xFF && bytes[9] == 0xFF &&
            bytes[10] == 0x00 && bytes[11] == 0x00 {
            let embeddedIPv4 = makeUInt32(bytes[12], bytes[13], bytes[14], bytes[15])
            return isPrivateOrReservedIPv4(embeddedIPv4)
        }

        // 64:ff9b::/96 (NAT64 well-known prefix)
        if bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B &&
            bytes[4..<12].allSatisfy({ $0 == 0 }) {
            let embeddedIPv4 = makeUInt32(bytes[12], bytes[13], bytes[14], bytes[15])
            return isPrivateOrReservedIPv4(embeddedIPv4)
        }

        // 2002::/16 (6to4 embedding IPv4 in bytes 2..5)
        if bytes[0] == 0x20 && bytes[1] == 0x02 {
            let embeddedIPv4 = makeUInt32(bytes[2], bytes[3], bytes[4], bytes[5])
            return isPrivateOrReservedIPv4(embeddedIPv4)
        }

        return false
    }

    private static func makeUInt32(
        _ b0: UInt8,
        _ b1: UInt8,
        _ b2: UInt8,
        _ b3: UInt8
    ) -> UInt32 {
        (UInt32(b0) << 24) | (UInt32(b1) << 16) | (UInt32(b2) << 8) | UInt32(b3)
    }
}
