import Foundation

/// Asks ipapi.is, which needs no account, where an address is.
enum NetworkLookup {
    private struct Response: Decodable {
        let ip: String?
        let hostname: String?
        let company: Name?
        let asn: Name?
        let city: String?
        let region: String?
        let country: String?
        let lat: Double?
        let lon: Double?
        let timezone: String?
        let location: Location?

        struct Location: Decodable {
            let city: String?
            let state: String?
            let country: String?
            let latitude: Double?
            let longitude: Double?
            let timezone: String?
        }

        /// The service sends a plain name or an object, depending on the plan.
        struct Name: Decodable {
            let value: String?

            private enum Key: String, CodingKey { case name, org }

            init(from decoder: Decoder) throws {
                if let text = try? decoder.singleValueContainer().decode(String.self) {
                    value = text
                } else {
                    let container = try decoder.container(keyedBy: Key.self)
                    value = try container.decodeIfPresent(String.self, forKey: .name) ?? container.decodeIfPresent(String.self, forKey: .org)
                }
            }
        }
    }

    /// Whether a query names a host, and isn't a word to filter the present facts with.
    static func isHost(_ text: String) -> Bool {
        if isAddress(text) { return true }
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, let last = labels.last, last.count > 1, last.allSatisfy(\.isLetter) else { return false }
        return labels.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }
    }

    private static func isAddress(_ text: String) -> Bool {
        var v4 = in_addr()
        var v6 = in6_addr()
        return inet_pton(AF_INET, text, &v4) == 1 || inet_pton(AF_INET6, text, &v6) == 1
    }

    static func facts(host: String?) async -> [AppEntry] {
        var address = host
        if let host, !isAddress(host) {
            address = await Task.detached { resolve(host) }.value
            guard address != nil else { return [fact("Host not found", host, symbol: "exclamationmark.triangle.fill#yellow")] }
        }
        var components = URLComponents(string: "https://api.ipapi.is/")!
        if let address { components.queryItems = [URLQueryItem(name: "q", value: address)] }
        var request = URLRequest(url: components.url!, timeoutInterval: 10)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let response = try? await URLSession.shared.data(for: request).0
        var facts = response.flatMap { try? JSONDecoder().decode(Response.self, from: $0) }.map(entries)
            ?? [fact("Lookup failed", "Check your internet connection", symbol: "wifi.exclamationmark#yellow")]
        if host == nil, let local = localAddress() { facts.insert(fact("Local IP", local, symbol: "house.fill#green"), at: min(1, facts.count)) }
        return facts
    }

    private static func entries(_ response: Response) -> [AppEntry] {
        let place = response.location
        let where_ = [response.city ?? place?.city, response.region ?? place?.state, response.country ?? place?.country]
            .compactMap(\.self).joined(separator: ", ")
        var result = [
            response.ip.map { fact("IP Address", $0, symbol: "network#blue") },
            where_.isEmpty ? nil : fact("Location", where_, symbol: "mappin.and.ellipse#red"),
            response.company?.value.map { fact("Company", $0, symbol: "building.2.fill#brown") },
            response.asn?.value.map { fact("Network", $0, symbol: "point.3.connected.trianglepath.dotted#purple") },
            response.hostname.map { fact("Host Name", $0, symbol: "server.rack#indigo") },
            (response.timezone ?? place?.timezone).map { fact("Time Zone", $0, symbol: "clock.fill#orange") },
        ].compactMap(\.self)
        if let latitude = response.lat ?? place?.latitude, let longitude = response.lon ?? place?.longitude {
            result.append(fact("Coordinates", "\(latitude), \(longitude)", symbol: "location.fill#teal"))
            if let map = URL(string: "https://maps.apple.com/?ll=\(latitude),\(longitude)&z=10") {
                result.append(.item(id: "fact:map", name: "Show in Maps", ScopeItem(action: .open(map), iconURL: URL(string: "symbol:map.fill#green")!)))
            }
        }
        return result
    }

    private static func fact(_ label: String, _ value: String, symbol: String) -> AppEntry {
        .item(id: "fact:\(label)", name: value, ScopeItem(action: .copy(value), iconURL: URL(string: "symbol:\(symbol)")!, detail: label))
    }

    private static func resolve(_ host: String) -> String? {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }
        return numeric(first.pointee.ai_addr, length: first.pointee.ai_addrlen)
    }

    private static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).lazy.compactMap { $0?.pointee }
            .filter { $0.ifa_addr?.pointee.sa_family == UInt8(AF_INET) && String(cString: $0.ifa_name).hasPrefix("en") }
            .compactMap { numeric($0.ifa_addr, length: socklen_t(MemoryLayout<sockaddr_in>.size)) }
            .first
    }

    private static func numeric(_ address: UnsafeMutablePointer<sockaddr>?, length: socklen_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard let address, getnameinfo(address, length, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}
