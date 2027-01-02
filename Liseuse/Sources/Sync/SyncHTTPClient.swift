import Foundation

enum SyncHTTPError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL
    case unauthorized
    case notFound
    case vaultAlreadyInitialized
    case vaultNotInitialized
    case missingBlobs([String])
    case payloadTooLarge
    case rateLimited(retryAfterSeconds: Int?)
    case checksumMismatch
    case badRequest(String)
    case serverError(statusCode: Int, message: String?)
    case networkUnavailable(String)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "L'adresse HTTPS du serveur de synchronisation est invalide."
        case .unauthorized:
            return "Jeton d'accès refusé par le serveur (401)."
        case .notFound:
            return "Ressource introuvable sur le serveur de synchronisation."
        case .vaultAlreadyInitialized:
            return "Le coffre distant est déjà initialisé."
        case .vaultNotInitialized:
            return "Le coffre distant n'est pas encore initialisé."
        case .missingBlobs:
            return "Un ou plusieurs fichiers chiffrés sont manquants sur le serveur."
        case .payloadTooLarge:
            return "Le fichier dépasse la taille maximale autorisée par le serveur."
        case .rateLimited:
            return "Trop de requêtes vers le serveur. Réessayez dans quelques instants."
        case .checksumMismatch:
            return "Erreur d'intégrité lors du transfert du fichier chiffré."
        case .badRequest(let detail):
            return "Requête refusée par le serveur : \(detail)"
        case .serverError(let statusCode, let message):
            if let message, !message.isEmpty {
                return "Erreur serveur (\(statusCode)) : \(message)"
            }
            return "Erreur serveur (\(statusCode))."
        case .networkUnavailable:
            return "Impossible de joindre le serveur de synchronisation. Vérifiez votre connexion internet."
        case .decodingFailed:
            return "Réponse inattendue du serveur de synchronisation."
        }
    }
}

struct SyncBlobMetadata: Equatable, Sendable {
    let contentLength: Int64
    let ciphertextSHA256: String?
}

struct SyncBlobDownload: Equatable, Sendable {
    let data: Data
    let ciphertextSHA256: String?
}

protocol SyncTransportProtocol: Sendable {
    func checkHealth(serverUrl: String) async throws -> SyncHealthResponse
    func getVault(serverUrl: String, accessToken: String) async throws -> SyncVaultResponse?
    func putVault(_ request: SyncVaultPutRequest, serverUrl: String, accessToken: String) async throws -> SyncVaultResponse
    func deleteVault(serverUrl: String, accessToken: String) async throws -> SyncVaultResetResponse
    func getChanges(since: Int64, limit: Int, serverUrl: String, accessToken: String) async throws -> SyncChangesGetResponse
    func postChanges(_ request: SyncChangesPostRequest, serverUrl: String, accessToken: String) async throws -> SyncChangesPostResponse
    func headBlob(blobId: String, serverUrl: String, accessToken: String) async throws -> SyncBlobMetadata?
    func putBlob(blobId: String, data: Data, ciphertextSHA256: String, serverUrl: String, accessToken: String) async throws -> SyncBlobPutResponse
    func getBlob(blobId: String, serverUrl: String, accessToken: String) async throws -> SyncBlobDownload
}

final class SyncHTTPClient: SyncTransportProtocol, @unchecked Sendable {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieAcceptPolicy = .never
            configuration.httpShouldSetCookies = false
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 300
            self.session = URLSession(configuration: configuration)
        }
    }

    func checkHealth(serverUrl: String) async throws -> SyncHealthResponse {
        let url = try buildURL(base: serverUrl, path: "/v1/health")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await perform(request)
        try validateStatusCode(response, data: data, allowed: [200])
        return try decodeJSON(SyncHealthResponse.self, from: data)
    }

    func getVault(serverUrl: String, accessToken: String) async throws -> SyncVaultResponse? {
        let url = try buildURL(base: serverUrl, path: "/v1/vault")
        var request = try buildAuthenticatedRequest(url: url, method: "GET", accessToken: accessToken)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await perform(request)
        if response.statusCode == 404 {
            return nil
        }
        try validateStatusCode(response, data: data, allowed: [200])
        return try decodeJSON(SyncVaultResponse.self, from: data)
    }

    func putVault(
        _ body: SyncVaultPutRequest,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncVaultResponse {
        let url = try buildURL(base: serverUrl, path: "/v1/vault")
        var request = try buildAuthenticatedRequest(url: url, method: "PUT", accessToken: accessToken)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try encodeJSON(body)
        let (data, response) = try await perform(request)
        try validateStatusCode(response, data: data, allowed: [200, 201])
        return try decodeJSON(SyncVaultResponse.self, from: data)
    }

    func deleteVault(serverUrl: String, accessToken: String) async throws -> SyncVaultResetResponse {
        let url = try buildURL(base: serverUrl, path: "/v1/vault")
        var request = try buildAuthenticatedRequest(url: url, method: "DELETE", accessToken: accessToken)
        request.setValue("true", forHTTPHeaderField: "X-Liseuse-Confirm-Reset")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await perform(request)
        try validateStatusCode(response, data: data, allowed: [200])
        return try decodeJSON(SyncVaultResetResponse.self, from: data)
    }

    func getChanges(
        since: Int64,
        limit: Int,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncChangesGetResponse {
        let safeSince = max(0, since)
        let safeLimit = min(max(limit, 1), 500)
        let url = try buildURL(
            base: serverUrl,
            path: "/v1/changes",
            queryItems: [
                URLQueryItem(name: "since", value: String(safeSince)),
                URLQueryItem(name: "limit", value: String(safeLimit))
            ]
        )
        var request = try buildAuthenticatedRequest(url: url, method: "GET", accessToken: accessToken)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await perform(request)
        try validateStatusCode(response, data: data, allowed: [200])
        return try decodeJSON(SyncChangesGetResponse.self, from: data)
    }

    func postChanges(
        _ body: SyncChangesPostRequest,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncChangesPostResponse {
        let url = try buildURL(base: serverUrl, path: "/v1/changes")
        var request = try buildAuthenticatedRequest(url: url, method: "POST", accessToken: accessToken)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try encodeJSON(body)
        let (data, response) = try await perform(request)
        try validateStatusCode(response, data: data, allowed: [200])
        return try decodeJSON(SyncChangesPostResponse.self, from: data)
    }

    func headBlob(
        blobId: String,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncBlobMetadata? {
        guard SyncHex.isValidLowercaseHex64(blobId) else {
            throw SyncHTTPError.badRequest("invalid_blob_id")
        }
        let url = try buildURL(base: serverUrl, path: "/v1/blobs/\(blobId)")
        let request = try buildAuthenticatedRequest(url: url, method: "HEAD", accessToken: accessToken)
        let (data, response) = try await perform(request)
        if response.statusCode == 404 {
            return nil
        }
        try validateStatusCode(response, data: data, allowed: [200])
        let contentLength = Int64(response.value(forHTTPHeaderField: "Content-Length") ?? "") ?? response.expectedContentLength
        let sha256 = response.value(forHTTPHeaderField: "X-Blob-Sha256")?.lowercased()
        return SyncBlobMetadata(contentLength: max(0, contentLength), ciphertextSHA256: sha256)
    }

    func putBlob(
        blobId: String,
        data: Data,
        ciphertextSHA256: String,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncBlobPutResponse {
        guard SyncHex.isValidLowercaseHex64(blobId) else {
            throw SyncHTTPError.badRequest("invalid_blob_id")
        }
        guard data.count >= SyncCrypto.minCombinedAEADBytes else {
            throw SyncHTTPError.badRequest("ciphertext_too_short")
        }
        let url = try buildURL(base: serverUrl, path: "/v1/blobs/\(blobId)")
        var request = try buildAuthenticatedRequest(url: url, method: "PUT", accessToken: accessToken)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(ciphertextSHA256.lowercased(), forHTTPHeaderField: "X-Blob-Sha256")
        request.httpBody = data
        let (responseData, response) = try await perform(request)
        try validateStatusCode(response, data: responseData, allowed: [200, 201])
        return try decodeJSON(SyncBlobPutResponse.self, from: responseData)
    }

    func getBlob(
        blobId: String,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncBlobDownload {
        guard SyncHex.isValidLowercaseHex64(blobId) else {
            throw SyncHTTPError.badRequest("invalid_blob_id")
        }
        let url = try buildURL(base: serverUrl, path: "/v1/blobs/\(blobId)")
        let request = try buildAuthenticatedRequest(url: url, method: "GET", accessToken: accessToken)
        let (data, response) = try await perform(request)
        try validateStatusCode(response, data: data, allowed: [200])
        let sha256 = response.value(forHTTPHeaderField: "X-Blob-Sha256")?.lowercased()
        if let sha256, !sha256.isEmpty {
            let computed = SyncHex.sha256Hex(of: data)
            guard computed == sha256 else {
                throw SyncHTTPError.checksumMismatch
            }
        }
        return SyncBlobDownload(data: data, ciphertextSHA256: sha256)
    }

    // MARK: - Private Helpers

    private func buildURL(
        base: String,
        path: String,
        queryItems: [URLQueryItem] = []
    ) throws -> URL {
        let normalizedBase: String
        do {
            normalizedBase = try SyncServerURLValidator.validate(base)
        } catch {
            throw SyncHTTPError.invalidURL
        }

        let fullString = normalizedBase + path
        guard var components = URLComponents(string: fullString) else {
            throw SyncHTTPError.invalidURL
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url, url.scheme?.lowercased() == "https" else {
            throw SyncHTTPError.invalidURL
        }
        return url
    }

    private func buildAuthenticatedRequest(
        url: URL,
        method: String,
        accessToken: String
    ) throws -> URLRequest {
        let validToken: String
        do {
            validToken = try SyncServerURLValidator.validateAccessToken(accessToken)
        } catch {
            throw SyncHTTPError.unauthorized
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(validToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let rawResponse: URLResponse
        do {
            (data, rawResponse) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SyncHTTPError.networkUnavailable(error.localizedDescription)
        }

        guard let httpResponse = rawResponse as? HTTPURLResponse else {
            throw SyncHTTPError.decodingFailed("Non-HTTP response")
        }
        return (data, httpResponse)
    }

    private func validateStatusCode(
        _ response: HTTPURLResponse,
        data: Data,
        allowed: Set<Int>
    ) throws {
        guard !allowed.contains(response.statusCode) else {
            return
        }

        let errorEnvelope = try? SyncJSONCoding.makeDecoder().decode(SyncErrorResponse.self, from: data)
        let code = errorEnvelope?.error
        let message = errorEnvelope?.message

        switch response.statusCode {
        case 400:
            if code == "checksum_mismatch" {
                throw SyncHTTPError.checksumMismatch
            }
            throw SyncHTTPError.badRequest(message ?? code ?? "bad_request")
        case 401:
            throw SyncHTTPError.unauthorized
        case 404:
            throw SyncHTTPError.notFound
        case 409:
            if code == "missing_blob" {
                throw SyncHTTPError.missingBlobs(errorEnvelope?.missingBlobIds ?? [])
            }
            if code == "vault_already_initialized" {
                throw SyncHTTPError.vaultAlreadyInitialized
            }
            if code == "vault_not_initialized" {
                throw SyncHTTPError.vaultNotInitialized
            }
            throw SyncHTTPError.serverError(statusCode: 409, message: message ?? code)
        case 413:
            throw SyncHTTPError.payloadTooLarge
        case 429:
            let retryAfter = Int(response.value(forHTTPHeaderField: "Retry-After") ?? "")
            throw SyncHTTPError.rateLimited(retryAfterSeconds: retryAfter)
        default:
            throw SyncHTTPError.serverError(statusCode: response.statusCode, message: message ?? code)
        }
    }

    private func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        do {
            return try SyncJSONCoding.makeEncoder().encode(value)
        } catch {
            throw SyncHTTPError.badRequest("encoding_failed")
        }
    }

    private func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try SyncJSONCoding.makeDecoder().decode(type, from: data)
        } catch {
            throw SyncHTTPError.decodingFailed(error.localizedDescription)
        }
    }
}
