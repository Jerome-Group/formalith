import Darwin
import Foundation

enum CatalogHTTP {
    enum Redirects: Sendable {
        case sameHost, publicPDF
    }

    struct Response: Sendable {
        let data: Data
        let url: URL
        let mimeType: String?
    }

    static func fetch(_ url: URL, accept: String, limit: Int, redirects: Redirects = .sameHost) async throws -> Response {
        let policy = RedirectPolicy(original: url, redirects: redirects)
        guard policy.allows(url) else { throw Problem.message("The source must use a public HTTPS address.") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 90
        let session = URLSession(configuration: configuration, delegate: policy, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("Formalith/1.0", forHTTPHeaderField: "User-Agent")
        let (bytes, rawResponse) = try await session.bytes(for: request)
        guard let response = rawResponse as? HTTPURLResponse,
              let finalURL = response.url, isPublicHTTPS(finalURL) else {
            throw Problem.message("The server returned an invalid response.")
        }
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 429 {
                throw Problem.message("The provider is rate limiting requests. Try again shortly.")
            }
            if (300..<400).contains(response.statusCode) {
                throw Problem.message("The provider redirected to an address that cannot be opened safely.")
            }
            throw Problem.message("The provider returned HTTP \(response.statusCode). Check the source and try again.")
        }
        guard response.expectedContentLength <= Int64(limit) else { throw tooLarge(limit) }
        var data = Data()
        if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
        for try await byte in bytes {
            guard data.count < limit else { throw tooLarge(limit) }
            data.append(byte)
        }
        return Response(data: data, url: finalURL, mimeType: response.mimeType)
    }

    static func isPublicHTTPS(_ url: URL) -> Bool {
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: true),
              value.scheme?.lowercased() == "https", value.user == nil, value.password == nil,
              value.port == nil || value.port == 443,
              let host = value.host?.lowercased(), host.count <= 253 else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let last = labels.last, last.first?.isLetter == true,
              !["local", "localhost", "internal", "lan", "home", "onion"].contains(last) else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-" &&
            label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    private static func tooLarge(_ limit: Int) -> Problem {
        .message("The server response exceeds \(limit / (1024 * 1024)) MB.")
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let original: URL
        let redirects: Redirects
        private var count = 0

        init(original: URL, redirects: Redirects) {
            self.original = original
            self.redirects = redirects
        }

        func allows(_ url: URL) -> Bool {
            guard CatalogHTTP.isPublicHTTPS(url) else { return false }
            switch redirects {
            case .sameHost: return url.host?.lowercased() == original.host?.lowercased()
            case .publicPDF: return url.host.map(publicAddresses) == true
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            count += 1
            guard count <= 5, let url = request.url, allows(url) else {
                completionHandler(nil)
                return
            }
            var redirected = request
            redirected.setValue(nil, forHTTPHeaderField: "Authorization")
            redirected.setValue(nil, forHTTPHeaderField: "Cookie")
            redirected.setValue(nil, forHTTPHeaderField: "Referer")
            completionHandler(redirected)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let serverTrust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            completionHandler(serverTrust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
        }

        private func publicAddresses(_ host: String) -> Bool {
            var hints = addrinfo()
            hints.ai_family = AF_UNSPEC
            hints.ai_socktype = SOCK_STREAM
            var list: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return false }
            defer { freeaddrinfo(first) }

            var node: UnsafeMutablePointer<addrinfo>? = first
            while let current = node {
                let value = current.pointee
                switch value.ai_family {
                case AF_INET:
                    let address = value.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                        UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                    }
                    if !Self.isPublicIPv4(address) { return false }
                case AF_INET6:
                    let address = value.ai_addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                        $0.pointee.sin6_addr
                    }
                    if !withUnsafeBytes(of: address, Self.isPublicIPv6) { return false }
                default: return false
                }
                node = value.ai_next
            }
            return true
        }

        private static func isPublicIPv4(_ address: UInt32) -> Bool {
            let reserved: [(UInt32, Int)] = [
                (0x00000000, 8), (0x0a000000, 8), (0x64400000, 10), (0x7f000000, 8),
                (0xa9fe0000, 16), (0xac100000, 12), (0xc0000000, 24), (0xc0000200, 24),
                (0xc0586300, 24), (0xc0a80000, 16), (0xc6120000, 15), (0xc6336400, 24),
                (0xcb007100, 24), (0xe0000000, 3),
            ]
            return !reserved.contains { network, prefix in address >> (32 - prefix) == network >> (32 - prefix) }
        }

        private static func isPublicIPv6(_ address: UnsafeRawBufferPointer) -> Bool {
            guard address[0] & 0xe0 == 0x20 else { return false }
            if address[0] == 0x20, address[1] == 0x02 { return false }
            if address[0] == 0x20, address[1] == 0x01 {
                if address[2] < 0x02 || (address[2] == 0x0d && address[3] == 0xb8) { return false }
            }
            return !(address[0] == 0x3f && address[1] == 0xff)
        }
    }
}
