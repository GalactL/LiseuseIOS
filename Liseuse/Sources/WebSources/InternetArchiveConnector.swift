import Foundation

final class InternetArchiveConnector: WebSourceConnector {
    static let connectorID = "internet-archive"
    static let metadataMaxBytes: Int64 = 5 * 1024 * 1024

    private static let defaultAllowedHosts = ["archive.org"]
    private static let drmRejectionMarkers: [String] = [
        "encrypted",
        "lcp",
        "acsm",
        "drm",
        "_lcp",
        "protected"
    ]
    private static let pathSegmentAllowedCharacters: CharacterSet = {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        return allowed
    }()

    let id: String = InternetArchiveConnector.connectorID
    let name: String = "Internet Archive"
    let allowedHosts: [String] = InternetArchiveConnector.defaultAllowedHosts

    private let fetcher: SecureHTTPFetching

    init(fetcher: SecureHTTPFetching = EphemeralSecureHTTPFetcher()) {
        self.fetcher = fetcher
    }

    func buildSearchURL(
        query: String,
        frenchOnly: Bool,
        rows: Int = 20
    ) throws -> URL {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WebSourceError.emptySearchQuery
        }

        let sanitizedQuery = Self.sanitizeLuceneQuery(trimmed)
        guard !sanitizedQuery.isEmpty else {
            throw WebSourceError.emptySearchQuery
        }

        var queryParts: [String] = [
            "(\(sanitizedQuery))",
            "mediatype:(texts)",
            "(format:EPUB OR format:\"Text PDF\" OR format:PDF)"
        ]
        if frenchOnly {
            queryParts.append("language:(fre OR French)")
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "archive.org"
        components.path = "/advancedsearch.php"
        components.queryItems = [
            URLQueryItem(name: "q", value: queryParts.joined(separator: " AND ")),
            URLQueryItem(name: "fl[]", value: "identifier"),
            URLQueryItem(name: "fl[]", value: "title"),
            URLQueryItem(name: "fl[]", value: "creator"),
            URLQueryItem(name: "fl[]", value: "year"),
            URLQueryItem(name: "fl[]", value: "language"),
            URLQueryItem(name: "fl[]", value: "format"),
            URLQueryItem(name: "rows", value: String(min(max(rows, 1), 50))),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "output", value: "json")
        ]

        guard let url = components.url else {
            throw WebSourceError.invalidURL
        }

        return try URLSecurityValidator.validateHTTPSURL(url, allowedHosts: allowedHosts)
    }

    func search(query: String, frenchOnly: Bool) async throws -> [WebBookSearchResult] {
        let searchURL = try buildSearchURL(query: query, frenchOnly: frenchOnly)
        var request = URLRequest(url: searchURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await fetcher.fetch(
            request: request,
            allowedHosts: allowedHosts,
            maxBytes: Self.metadataMaxBytes
        )

        guard (200...299).contains(response.statusCode) else {
            throw WebSourceError.invalidServerResponse(statusCode: response.statusCode)
        }

        return try Self.parseSearchResponse(data)
    }

    func resolveDownloadOptions(
        for result: WebBookSearchResult
    ) async throws -> [WebBookDownloadOption] {
        let metadataURL = try Self.buildMetadataURL(
            identifier: result.id,
            allowedHosts: allowedHosts
        )

        var request = URLRequest(url: metadataURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await fetcher.fetch(
            request: request,
            allowedHosts: allowedHosts,
            maxBytes: Self.metadataMaxBytes
        )

        guard (200...299).contains(response.statusCode) else {
            throw WebSourceError.invalidServerResponse(statusCode: response.statusCode)
        }

        return try Self.parseMetadataFiles(data, identifier: result.id)
    }

    static func parseSearchResponse(_ data: Data) throws -> [WebBookSearchResult] {
        let decoded: SearchResponseEnvelope
        do {
            decoded = try JSONDecoder().decode(SearchResponseEnvelope.self, from: data)
        } catch {
            VaultLogger.warning("Failed to decode Internet Archive search response JSON")
            throw WebSourceError.invalidSearchResponse
        }

        guard let docs = decoded.response?.docs else {
            throw WebSourceError.invalidSearchResponse
        }

        var results: [WebBookSearchResult] = []
        var seenIDs = Set<String>()

        for doc in docs {
            guard let rawIdentifier = doc.identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
                  isSafeIdentifier(rawIdentifier),
                  seenIDs.insert(rawIdentifier).inserted else {
                continue
            }

            guard let title = doc.title?.joinedString(separator: " — "),
                  !title.isEmpty else {
                continue
            }

            let author = doc.creator?.joinedString(separator: ", ")
            let year = doc.year?.firstNonEmpty
            let language = doc.language?.joinedString(separator: ", ")

            results.append(
                WebBookSearchResult(
                    id: rawIdentifier,
                    sourceID: connectorID,
                    title: title,
                    author: author,
                    year: year,
                    language: language,
                    downloadOptions: []
                )
            )
        }

        return results
    }

    static func parseMetadataFiles(
        _ data: Data,
        identifier: String
    ) throws -> [WebBookDownloadOption] {
        let trimmedIdentifier = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSafeIdentifier(trimmedIdentifier) else {
            throw WebSourceError.invalidURL
        }

        let decoded: MetadataResponseEnvelope
        do {
            decoded = try JSONDecoder().decode(MetadataResponseEnvelope.self, from: data)
        } catch {
            VaultLogger.warning("Failed to decode Internet Archive metadata JSON")
            throw WebSourceError.invalidSearchResponse
        }

        guard let files = decoded.files else {
            throw WebSourceError.invalidSearchResponse
        }

        var epubCandidates: [(rank: Int, option: WebBookDownloadOption)] = []
        var pdfCandidates: [(rank: Int, option: WebBookDownloadOption)] = []

        for file in files {
            guard let rawName = file.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawName.isEmpty,
                  isSafeMetadataFilePath(rawName) else {
                continue
            }

            if file.isPrivateFlag {
                continue
            }

            let rawFormat = file.format?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let lowerName = rawName.lowercased()
            let lowerFormat = rawFormat.lowercased()

            if containsDRMMarker(lowerName) || containsDRMMarker(lowerFormat) {
                continue
            }

            let fileSizeBytes = file.parsedSizeBytes

            if lowerName.hasSuffix(".epub") || (lowerFormat == "epub" && !lowerName.hasSuffix(".pdf")) {
                guard let downloadURL = try? buildDownloadURL(
                    identifier: trimmedIdentifier,
                    fileName: rawName,
                    allowedHosts: defaultAllowedHosts
                ) else {
                    continue
                }

                let option = WebBookDownloadOption(
                    format: .epub,
                    url: downloadURL,
                    fileSizeBytes: fileSizeBytes,
                    fileName: rawName
                )
                let rank = epubRank(fileName: lowerName, format: lowerFormat, sizeBytes: fileSizeBytes)
                epubCandidates.append((rank: rank, option: option))
            } else if lowerName.hasSuffix(".pdf") {
                guard let downloadURL = try? buildDownloadURL(
                    identifier: trimmedIdentifier,
                    fileName: rawName,
                    allowedHosts: defaultAllowedHosts
                ) else {
                    continue
                }

                let option = WebBookDownloadOption(
                    format: .pdf,
                    url: downloadURL,
                    fileSizeBytes: fileSizeBytes,
                    fileName: rawName
                )
                let rank = pdfRank(format: lowerFormat, sizeBytes: fileSizeBytes)
                pdfCandidates.append((rank: rank, option: option))
            }
        }

        var sortedOptions: [WebBookDownloadOption] = []

        if let bestEPUB = selectBestCandidate(from: epubCandidates) {
            sortedOptions.append(bestEPUB)
        }

        if let bestPDF = selectBestCandidate(from: pdfCandidates) {
            sortedOptions.append(bestPDF)
        }

        return sortedOptions
    }

    // MARK: - Private Helpers

    private static func buildMetadataURL(
        identifier: String,
        allowedHosts: [String]
    ) throws -> URL {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSafeIdentifier(trimmed),
              let encodedIdentifier = trimmed.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowedCharacters) else {
            throw WebSourceError.invalidURL
        }

        let urlString = "https://archive.org/metadata/\(encodedIdentifier)"
        return try URLSecurityValidator.validateHTTPSURL(urlString, allowedHosts: allowedHosts)
    }

    private static func buildDownloadURL(
        identifier: String,
        fileName: String,
        allowedHosts: [String]
    ) throws -> URL {
        guard let encodedIdentifier = identifier.addingPercentEncoding(
            withAllowedCharacters: pathSegmentAllowedCharacters
        ) else {
            throw WebSourceError.invalidURL
        }

        let pathSegments = fileName.split(separator: "/", omittingEmptySubsequences: false)
        var encodedSegments: [String] = []
        for segment in pathSegments {
            guard !segment.isEmpty, segment != ".", segment != "..",
                  let encoded = String(segment).addingPercentEncoding(
                      withAllowedCharacters: pathSegmentAllowedCharacters
                  ) else {
                throw WebSourceError.invalidURL
            }
            encodedSegments.append(encoded)
        }

        let encodedPath = encodedSegments.joined(separator: "/")
        let urlString = "https://archive.org/download/\(encodedIdentifier)/\(encodedPath)"
        return try URLSecurityValidator.validateHTTPSURL(urlString, allowedHosts: allowedHosts)
    }

    private static func isSafeIdentifier(_ identifier: String) -> Bool {
        guard !identifier.isEmpty else {
            return false
        }
        return !identifier.contains("/") &&
            !identifier.contains("\\") &&
            !identifier.contains("..") &&
            !identifier.contains("?") &&
            !identifier.contains("#") &&
            identifier.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
    }

    private static func isSafeMetadataFilePath(_ path: String) -> Bool {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              !path.contains("?"),
              !path.contains("#") else {
            return false
        }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        return !segments.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
    }

    private static func containsDRMMarker(_ text: String) -> Bool {
        drmRejectionMarkers.contains { text.contains($0) }
    }

    private static func epubRank(
        fileName: String,
        format: String,
        sizeBytes: Int64?
    ) -> Int {
        var score = 0
        if format != "epub" {
            score += 10
        }
        if fileName.contains("_images") {
            score += 20
        }
        if let sizeBytes, sizeBytes > SecureBookDownloader.maxDownloadBytes {
            score += 100
        }
        return score
    }

    private static func pdfRank(
        format: String,
        sizeBytes: Int64?
    ) -> Int {
        var score: Int
        switch format {
        case "text pdf":
            score = 0
        case "additional text pdf":
            score = 10
        case "standard luratech pdf":
            score = 20
        case "pdf":
            score = 30
        default:
            score = 50
        }

        if let sizeBytes, sizeBytes > SecureBookDownloader.maxDownloadBytes {
            score += 100
        }

        return score
    }

    private static func selectBestCandidate(
        from candidates: [(rank: Int, option: WebBookDownloadOption)]
    ) -> WebBookDownloadOption? {
        candidates.min { lhs, rhs in
            if lhs.rank != rhs.rank {
                return lhs.rank < rhs.rank
            }
            let lhsSize = lhs.option.fileSizeBytes ?? Int64.max
            let rhsSize = rhs.option.fileSizeBytes ?? Int64.max
            if lhsSize != rhsSize {
                return lhsSize < rhsSize
            }
            return lhs.option.fileName.count < rhs.option.fileName.count
        }?.option
    }

    private static func sanitizeLuceneQuery(_ query: String) -> String {
        let filteredScalars = query.unicodeScalars.map { scalar -> UnicodeScalar in
            if CharacterSet.controlCharacters.contains(scalar) {
                return " "
            }
            return scalar
        }
        let collapsed = String(String.UnicodeScalarView(filteredScalars))
            .replacingOccurrences(of: "\\", with: " ")
            .replacingOccurrences(of: "\"", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed
    }

    // MARK: - Decodable Wire Models

    private struct FlexibleStringField: Decodable {
        let values: [String]

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let single = try? container.decode(String.self) {
                self.values = [single]
            } else if let array = try? container.decode([String].self) {
                self.values = array
            } else if let intValue = try? container.decode(Int.self) {
                self.values = [String(intValue)]
            } else if let intArray = try? container.decode([Int].self) {
                self.values = intArray.map(String.init)
            } else {
                self.values = []
            }
        }

        var firstNonEmpty: String? {
            values
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty })
        }

        func joinedString(separator: String) -> String? {
            let cleaned = values
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !cleaned.isEmpty else {
                return nil
            }
            return cleaned.joined(separator: separator)
        }
    }

    private struct SearchResponseEnvelope: Decodable {
        let response: SearchResponseBody?
    }

    private struct SearchResponseBody: Decodable {
        let docs: [SearchDoc]?
    }

    private struct SearchDoc: Decodable {
        let identifier: String?
        let title: FlexibleStringField?
        let creator: FlexibleStringField?
        let year: FlexibleStringField?
        let language: FlexibleStringField?
        let format: FlexibleStringField?
    }

    private struct MetadataResponseEnvelope: Decodable {
        let files: [MetadataFile]?
    }

    private struct MetadataFile: Decodable {
        let name: String?
        let format: String?
        let size: FlexibleStringField?
        let privateFlag: FlexibleBoolOrString?

        private enum CodingKeys: String, CodingKey {
            case name
            case format
            case size
            case privateFlag = "private"
        }

        var parsedSizeBytes: Int64? {
            guard let raw = size?.firstNonEmpty else {
                return nil
            }
            return Int64(raw)
        }

        var isPrivateFlag: Bool {
            privateFlag?.boolValue ?? false
        }
    }

    private struct FlexibleBoolOrString: Decodable {
        let boolValue: Bool

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let bool = try? container.decode(Bool.self) {
                self.boolValue = bool
            } else if let string = try? container.decode(String.self) {
                self.boolValue = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
            } else {
                self.boolValue = false
            }
        }
    }
}
