import Foundation

struct WebBookDownloadOption: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let format: BookFormat
    let url: URL
    let fileSizeBytes: Int64?
    let fileName: String

    init(
        id: String? = nil,
        format: BookFormat,
        url: URL,
        fileSizeBytes: Int64? = nil,
        fileName: String
    ) {
        self.id = id ?? "\(format.rawValue):\(url.absoluteString)"
        self.format = format
        self.url = url
        self.fileSizeBytes = fileSizeBytes
        self.fileName = fileName
    }
}

struct WebBookSearchResult: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let sourceID: String
    let title: String
    let author: String?
    let year: String?
    let language: String?
    let downloadOptions: [WebBookDownloadOption]

    init(
        id: String,
        sourceID: String,
        title: String,
        author: String? = nil,
        year: String? = nil,
        language: String? = nil,
        downloadOptions: [WebBookDownloadOption] = []
    ) {
        self.id = id
        self.sourceID = sourceID
        self.title = title
        self.author = author
        self.year = year
        self.language = language
        self.downloadOptions = downloadOptions
    }

    var preferredOption: WebBookDownloadOption? {
        if let epub = downloadOptions.first(where: { $0.format == .epub }) {
            return epub
        }
        return downloadOptions.first(where: { $0.format == .pdf }) ?? downloadOptions.first
    }
}

protocol WebSourceConnector: Sendable {
    var id: String { get }
    var name: String { get }
    var allowedHosts: [String] { get }

    func search(query: String, frenchOnly: Bool) async throws -> [WebBookSearchResult]
    func resolveDownloadOptions(for result: WebBookSearchResult) async throws -> [WebBookDownloadOption]
}
