import Foundation

struct DownloadedBookPayload: Equatable, Sendable {
    let data: Data
    let fileExtension: String
    let suggestedTitle: String?
    let finalURL: URL
}

protocol SecureHTTPFetching: Sendable {
    func fetch(
        request: URLRequest,
        allowedHosts: [String]?,
        maxBytes: Int64
    ) async throws -> (Data, HTTPURLResponse)
}

final class EphemeralSecureHTTPFetcher: NSObject, SecureHTTPFetching, URLSessionTaskDelegate, URLSessionDataDelegate, @unchecked Sendable {
    static let maxRedirects = 5

    private final class TaskState: @unchecked Sendable {
        let allowedHosts: [String]?
        let maxBytes: Int64
        var redirectCount: Int = 0
        var response: HTTPURLResponse?
        var accumulatedData = Data()
        var overrideError: Error?
        var wasCancelledByCaller: Bool = false
        var hasResumedTask: Bool = false
        weak var session: URLSession?
        var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?

        init(allowedHosts: [String]?, maxBytes: Int64) {
            self.allowedHosts = allowedHosts
            self.maxBytes = maxBytes
        }
    }

    private let lock = NSLock()
    private var statesByTaskID: [ObjectIdentifier: TaskState] = [:]
    private let protocolClasses: [AnyClass]?

    init(protocolClasses: [AnyClass]? = nil) {
        self.protocolClasses = protocolClasses
        super.init()
    }

    static func makeEphemeralConfiguration(
        protocolClasses: [AnyClass]? = nil
    ) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        if let protocolClasses {
            configuration.protocolClasses = protocolClasses
        }
        return configuration
    }

    static func validateRedirect(
        from currentURL: URL?,
        to targetURL: URL?,
        redirectCount: Int,
        maxRedirects: Int = EphemeralSecureHTTPFetcher.maxRedirects,
        allowedHosts: [String]?
    ) throws -> URL {
        guard redirectCount < maxRedirects else {
            throw WebSourceError.tooManyRedirects
        }

        guard let targetURL else {
            throw WebSourceError.invalidURL
        }

        let resolvedURL: URL
        if targetURL.scheme == nil,
           let baseURL = currentURL,
           let resolved = URL(string: targetURL.relativeString, relativeTo: baseURL)?.absoluteURL {
            resolvedURL = resolved
        } else {
            resolvedURL = targetURL.absoluteURL
        }

        do {
            return try URLSecurityValidator.validateHTTPSURL(
                resolvedURL,
                allowedHosts: allowedHosts
            )
        } catch WebSourceError.blockedDomain(let blockedHost) {
            throw WebSourceError.downloadRedirectBlocked(blockedHost)
        }
    }

    static func validateResponseHeaders(
        _ response: URLResponse,
        maxBytes: Int64
    ) throws -> HTTPURLResponse {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw WebSourceError.networkFailure
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            throw WebSourceError.invalidServerResponse(statusCode: httpResponse.statusCode)
        }

        if httpResponse.expectedContentLength > maxBytes {
            throw WebSourceError.fileTooLarge(maxBytes: maxBytes)
        }

        if let contentLengthHeader = httpResponse.value(forHTTPHeaderField: "Content-Length")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           let declaredLength = Int64(contentLengthHeader),
           declaredLength > maxBytes {
            throw WebSourceError.fileTooLarge(maxBytes: maxBytes)
        }

        return httpResponse
    }

    static func appendBoundedChunk(
        _ chunk: Data,
        to buffer: inout Data,
        maxBytes: Int64
    ) throws {
        let currentSize = Int64(buffer.count)
        let incomingSize = Int64(chunk.count)
        if incomingSize > maxBytes || currentSize > maxBytes - incomingSize {
            throw WebSourceError.fileTooLarge(maxBytes: maxBytes)
        }
        buffer.append(chunk)
    }

    func fetch(
        request: URLRequest,
        allowedHosts: [String]?,
        maxBytes: Int64
    ) async throws -> (Data, HTTPURLResponse) {
        guard let rawURL = request.url else {
            throw WebSourceError.invalidURL
        }

        let validatedURL = try URLSecurityValidator.validateHTTPSURL(
            rawURL,
            allowedHosts: allowedHosts
        )
        let effectiveMaxBytes = max(1, maxBytes)

        var sanitizedRequest = request
        sanitizedRequest.url = validatedURL
        sanitizedRequest.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        sanitizedRequest.httpShouldHandleCookies = false

        let configuration = Self.makeEphemeralConfiguration(protocolClasses: protocolClasses)
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let dataTask = session.dataTask(with: sanitizedRequest)
        let taskKey = ObjectIdentifier(dataTask)
        let state = TaskState(allowedHosts: allowedHosts, maxBytes: effectiveMaxBytes)
        state.session = session

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.lock.lock()
                if state.wasCancelledByCaller {
                    self.lock.unlock()
                    session.invalidateAndCancel()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                state.continuation = continuation
                state.hasResumedTask = true
                self.statesByTaskID[taskKey] = state
                self.lock.unlock()

                dataTask.resume()
            }
        } onCancel: {
            self.lock.lock()
            state.wasCancelledByCaller = true
            let shouldCancel = state.hasResumedTask
            self.lock.unlock()

            if shouldCancel {
                dataTask.cancel()
                session.invalidateAndCancel()
            }
        }
    }

    // MARK: - URLSessionTaskDelegate

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let taskKey = ObjectIdentifier(task)

        lock.lock()
        guard let state = statesByTaskID[taskKey] else {
            lock.unlock()
            completionHandler(nil)
            return
        }

        if state.overrideError != nil {
            lock.unlock()
            completionHandler(nil)
            task.cancel()
            return
        }

        let currentURL = response.url ?? task.currentRequest?.url ?? task.originalRequest?.url
        let redirectCount = state.redirectCount
        let allowedHosts = state.allowedHosts
        lock.unlock()

        do {
            let validatedRedirectURL = try Self.validateRedirect(
                from: currentURL,
                to: request.url,
                redirectCount: redirectCount,
                maxRedirects: Self.maxRedirects,
                allowedHosts: allowedHosts
            )

            lock.lock()
            state.redirectCount += 1
            lock.unlock()

            var sanitizedRedirect = request
            sanitizedRedirect.url = validatedRedirectURL
            sanitizedRedirect.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            sanitizedRedirect.httpShouldHandleCookies = false
            sanitizedRedirect.setValue(nil, forHTTPHeaderField: "Cookie")
            if let oldHost = currentURL?.host?.lowercased(),
               let newHost = validatedRedirectURL.host?.lowercased(),
               oldHost != newHost {
                sanitizedRedirect.setValue(nil, forHTTPHeaderField: "Authorization")
            }

            completionHandler(sanitizedRedirect)
        } catch {
            VaultLogger.warning("Blocked an unsafe HTTP redirect during secure download")
            lock.lock()
            if state.overrideError == nil {
                state.overrideError = error
            }
            lock.unlock()
            completionHandler(nil)
            task.cancel()
        }
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let taskKey = ObjectIdentifier(dataTask)

        lock.lock()
        guard let state = statesByTaskID[taskKey] else {
            lock.unlock()
            completionHandler(.cancel)
            return
        }

        if state.overrideError != nil {
            lock.unlock()
            completionHandler(.cancel)
            return
        }

        let maxBytes = state.maxBytes
        lock.unlock()

        do {
            let httpResponse = try Self.validateResponseHeaders(response, maxBytes: maxBytes)
            lock.lock()
            state.response = httpResponse
            lock.unlock()
            completionHandler(.allow)
        } catch {
            VaultLogger.warning("Rejected HTTP response headers during secure download")
            lock.lock()
            if state.overrideError == nil {
                state.overrideError = error
            }
            lock.unlock()
            completionHandler(.cancel)
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        let taskKey = ObjectIdentifier(dataTask)

        lock.lock()
        guard let state = statesByTaskID[taskKey] else {
            lock.unlock()
            return
        }

        if state.overrideError != nil {
            lock.unlock()
            return
        }

        do {
            try Self.appendBoundedChunk(data, to: &state.accumulatedData, maxBytes: state.maxBytes)
            lock.unlock()
        } catch {
            state.overrideError = error
            state.accumulatedData = Data()
            lock.unlock()
            VaultLogger.warning("Cancelled secure download because streaming size cap was exceeded")
            dataTask.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let taskKey = ObjectIdentifier(task)

        lock.lock()
        let state = statesByTaskID.removeValue(forKey: taskKey)
        let continuation = state?.continuation
        state?.continuation = nil
        let overrideError = state?.overrideError
        let wasCancelledByCaller = state?.wasCancelledByCaller ?? false
        let response = state?.response
        let accumulatedData = state?.accumulatedData ?? Data()
        lock.unlock()

        session.finishTasksAndInvalidate()

        guard let continuation else {
            return
        }

        if let overrideError {
            continuation.resume(throwing: overrideError)
            return
        }

        if let error {
            if wasCancelledByCaller {
                continuation.resume(throwing: CancellationError())
            } else if let webError = error as? WebSourceError {
                continuation.resume(throwing: webError)
            } else {
                VaultLogger.error("Secure HTTP fetch failed", code: "secure_fetch_failed")
                continuation.resume(throwing: WebSourceError.networkFailure)
            }
            return
        }

        guard let response else {
            continuation.resume(throwing: WebSourceError.networkFailure)
            return
        }

        continuation.resume(returning: (accumulatedData, response))
    }
}

final class SecureBookDownloader: Sendable {
    static let maxDownloadBytes: Int64 = 250 * 1024 * 1024

    private let fetcher: SecureHTTPFetching
    private let maxBytes: Int64

    init(
        fetcher: SecureHTTPFetching = EphemeralSecureHTTPFetcher(),
        maxBytes: Int64 = SecureBookDownloader.maxDownloadBytes
    ) {
        self.fetcher = fetcher
        self.maxBytes = max(1, maxBytes)
    }

    func downloadBook(
        from rawURLString: String,
        allowedHosts: [String]? = nil,
        suggestedTitle: String? = nil
    ) async throws -> DownloadedBookPayload {
        let validatedURL = try URLSecurityValidator.validateHTTPSURL(
            rawURLString,
            allowedHosts: allowedHosts
        )
        return try await downloadBook(
            from: validatedURL,
            allowedHosts: allowedHosts,
            suggestedTitle: suggestedTitle
        )
    }

    func downloadBook(
        from url: URL,
        allowedHosts: [String]? = nil,
        suggestedTitle: String? = nil
    ) async throws -> DownloadedBookPayload {
        let validatedURL = try URLSecurityValidator.validateHTTPSURL(
            url,
            allowedHosts: allowedHosts
        )

        var request = URLRequest(url: validatedURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.httpShouldHandleCookies = false
        request.setValue(
            "application/epub+zip, application/pdf;q=0.9, application/octet-stream;q=0.5",
            forHTTPHeaderField: "Accept"
        )

        let (data, response) = try await fetcher.fetch(
            request: request,
            allowedHosts: allowedHosts,
            maxBytes: maxBytes
        )

        guard (200...299).contains(response.statusCode) else {
            throw WebSourceError.invalidServerResponse(statusCode: response.statusCode)
        }

        let finalURL: URL
        if let responseURL = response.url {
            do {
                finalURL = try URLSecurityValidator.validateHTTPSURL(
                    responseURL,
                    allowedHosts: allowedHosts
                )
            } catch WebSourceError.blockedDomain(let blockedHost) {
                throw WebSourceError.downloadRedirectBlocked(blockedHost)
            }
        } else {
            finalURL = validatedURL
        }

        guard !data.isEmpty else {
            throw WebSourceError.emptyDownload
        }

        guard Int64(data.count) <= maxBytes else {
            throw WebSourceError.fileTooLarge(maxBytes: maxBytes)
        }

        let fileExtension: String
        if PDFValidator.hasValidPDFHeader(data) {
            _ = try PDFValidator.validate(data)
            fileExtension = BookFormat.pdf.fileExtension
        } else if EPUBValidator.hasValidZIPHeader(data) {
            _ = try EPUBValidator.validate(data)
            fileExtension = BookFormat.epub.fileExtension
        } else {
            throw WebSourceError.unsupportedDownloadFormat
        }

        let resolvedTitle = Self.resolveSuggestedTitle(
            explicitTitle: suggestedTitle,
            response: response,
            finalURL: finalURL
        )

        return DownloadedBookPayload(
            data: data,
            fileExtension: fileExtension,
            suggestedTitle: resolvedTitle,
            finalURL: finalURL
        )
    }

    // MARK: - Title Extraction Helpers

    static func resolveSuggestedTitle(
        explicitTitle: String?,
        response: HTTPURLResponse,
        finalURL: URL
    ) -> String? {
        if let explicitTitle {
            let trimmed = sanitizeTitle(explicitTitle)
            if !trimmed.isEmpty {
                return trimmed
            }
        }

        if let contentDisposition = response.value(forHTTPHeaderField: "Content-Disposition"),
           let filename = extractFilenameFromContentDisposition(contentDisposition) {
            let cleaned = stripBookExtensionAndSanitize(filename)
            if !cleaned.isEmpty {
                return cleaned
            }
        }

        let lastPathComponent = finalURL.lastPathComponent
        if !lastPathComponent.isEmpty && lastPathComponent != "/" {
            let decoded = lastPathComponent.removingPercentEncoding ?? lastPathComponent
            let cleaned = stripBookExtensionAndSanitize(decoded)
            if !cleaned.isEmpty {
                return cleaned
            }
        }

        return nil
    }

    private static func extractFilenameFromContentDisposition(_ header: String) -> String? {
        let segments = header.split(separator: ";").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Prefer RFC 5987 filename*=UTF-8''...
        for segment in segments {
            let lower = segment.lowercased()
            if lower.hasPrefix("filename*=") {
                var value = String(segment.dropFirst("filename*=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                value = unquote(value)
                if let encodingRange = value.range(of: "''") {
                    let encodedPart = String(value[encodingRange.upperBound...])
                    if let decoded = encodedPart.removingPercentEncoding, !decoded.isEmpty {
                        return decoded
                    }
                    if !encodedPart.isEmpty {
                        return encodedPart
                    }
                } else if let decoded = value.removingPercentEncoding, !decoded.isEmpty {
                    return decoded
                }
            }
        }

        // Fallback to standard filename="..."
        for segment in segments {
            let lower = segment.lowercased()
            if lower.hasPrefix("filename=") {
                let rawValue = String(segment.dropFirst("filename=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let unquoted = unquote(rawValue)
                if !unquoted.isEmpty {
                    return unquoted
                }
            }
        }

        return nil
    }

    private static func unquote(_ value: String) -> String {
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    private static func stripBookExtensionAndSanitize(_ rawFilename: String) -> String {
        let normalizedSeparators = rawFilename.replacingOccurrences(of: "\\", with: "/")
        let lastComponent = normalizedSeparators
            .split(separator: "/")
            .last
            .map(String.init) ?? normalizedSeparators

        var candidate = sanitizeTitle(lastComponent)
        let lower = candidate.lowercased()
        if lower.hasSuffix(".epub") {
            candidate = String(candidate.dropLast(5))
        } else if lower.hasSuffix(".pdf") {
            candidate = String(candidate.dropLast(4))
        }
        return sanitizeTitle(candidate)
    }

    private static func sanitizeTitle(_ text: String) -> String {
        let filteredScalars = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(filteredScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
