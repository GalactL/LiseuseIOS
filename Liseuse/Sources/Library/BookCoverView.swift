import CoreGraphics
import ImageIO
import SwiftUI
import UIKit

@MainActor
final class BookCoverImageCache {
    static let shared = BookCoverImageCache()

    struct DataFingerprint: Equatable, Hashable, Sendable {
        let count: Int
        let hash: UInt64

        init(count: Int, hash: UInt64) {
            self.count = count
            self.hash = hash
        }

        init(data: Data) {
            self.count = data.count
            self.hash = BookCoverImageCache.fastFingerprint(for: data)
        }
    }

    private let cache: NSCache<NSString, UIImage>
    private var activeKeysByBookID: [UUID: Set<NSString>] = [:]
    private var activeFingerprintByBookID: [UUID: DataFingerprint] = [:]
    private var globalEvictionGeneration: UInt64 = 0
    private var evictionGenerationByBookID: [UUID: UInt64] = [:]

    init(
        countLimit: Int = 120,
        totalCostLimit: Int = 48 * 1024 * 1024
    ) {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = max(1, countLimit)
        cache.totalCostLimit = max(1, totalCostLimit)
        self.cache = cache
    }

    /// Synchronous decode & cache lookup retained for legacy callers and unit tests.
    func image(for bookID: UUID, data: Data) -> UIImage? {
        guard !data.isEmpty else {
            return nil
        }

        let fingerprint = Self.fingerprint(for: data)
        let key = fullSizeCacheKey(for: bookID, fingerprint: fingerprint)

        if activeFingerprintByBookID[bookID] == fingerprint,
           let cached = cache.object(forKey: key) {
            return cached
        }

        guard let decoded = UIImage(data: data) else {
            return nil
        }

        if let previousFingerprint = activeFingerprintByBookID[bookID],
           previousFingerprint != fingerprint {
            removeImages(for: bookID)
        }

        cache.setObject(
            decoded,
            forKey: key,
            cost: Self.estimatedMemoryCost(for: decoded, fallbackByteCount: data.count)
        )
        activeKeysByBookID[bookID, default: []].insert(key)
        activeFingerprintByBookID[bookID] = fingerprint
        return decoded
    }

    /// Strictly O(1) synchronous memory-cache lookup for a downsampled cover image.
    /// Never decodes image bytes on `@MainActor`.
    func cachedImage(
        for bookID: UUID,
        targetPixelSize: Int,
        data: Data? = nil
    ) -> UIImage? {
        let safePixelSize = max(1, targetPixelSize)
        if let data {
            guard !data.isEmpty else {
                return nil
            }
            let fingerprint = Self.fingerprint(for: data)
            if let existingFingerprint = activeFingerprintByBookID[bookID],
               existingFingerprint != fingerprint {
                removeImages(for: bookID)
                return nil
            }
        }

        let key = downsampledCacheKey(for: bookID, targetPixelSize: safePixelSize)
        return cache.object(forKey: key)
    }

    func storeDownsampledImage(
        _ image: UIImage,
        for bookID: UUID,
        targetPixelSize: Int,
        data: Data? = nil
    ) {
        let safePixelSize = max(1, targetPixelSize)
        if let data, !data.isEmpty {
            let fingerprint = Self.fingerprint(for: data)
            if let existingFingerprint = activeFingerprintByBookID[bookID],
               existingFingerprint != fingerprint {
                removeImages(for: bookID)
            }
            activeFingerprintByBookID[bookID] = fingerprint
        }

        let key = downsampledCacheKey(for: bookID, targetPixelSize: safePixelSize)
        cache.setObject(
            image,
            forKey: key,
            cost: Self.estimatedMemoryCost(for: image, fallbackByteCount: data?.count ?? 0)
        )
        activeKeysByBookID[bookID, default: []].insert(key)
    }

    /// Downsamples and pre-decodes cover bytes off `@MainActor` via ImageIO + `preparingForDisplay()`.
    func loadDownsampledImage(
        for bookID: UUID,
        data: Data,
        targetPixelSize: Int
    ) async -> UIImage? {
        guard !data.isEmpty else {
            return nil
        }

        let safePixelSize = max(1, targetPixelSize)
        if let cached = cachedImage(for: bookID, targetPixelSize: safePixelSize, data: data) {
            return cached
        }

        let capturedGlobalGeneration = globalEvictionGeneration
        let capturedBookGeneration = evictionGenerationByBookID[bookID] ?? 0

        let decoded = await Task.detached(priority: .userInitiated) {
            BookCoverImageCache.downsampleAndPrepare(data: data, maxPixelSize: safePixelSize)
        }.value

        guard !Task.isCancelled,
              globalEvictionGeneration == capturedGlobalGeneration,
              (evictionGenerationByBookID[bookID] ?? 0) == capturedBookGeneration,
              let decoded else {
            return nil
        }

        storeDownsampledImage(decoded, for: bookID, targetPixelSize: safePixelSize, data: data)
        return decoded
    }

    nonisolated static func downsampleAndPrepare(data: Data, maxPixelSize: Int) -> UIImage? {
        guard !data.isEmpty else {
            return nil
        }

        let safeMaxPixelSize = max(1, maxPixelSize)
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]

        var baseImage: UIImage?
        if let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) {
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: safeMaxPixelSize
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                thumbnailOptions as CFDictionary
            ) {
                baseImage = UIImage(cgImage: cgImage)
            }
        }

        if baseImage == nil {
            baseImage = UIImage(data: data)
        }

        guard let image = baseImage else {
            return nil
        }
        return image.preparingForDisplay() ?? image
    }

    func removeImages(for bookID: UUID) {
        evictionGenerationByBookID[bookID, default: 0] &+= 1
        activeFingerprintByBookID.removeValue(forKey: bookID)
        guard let keys = activeKeysByBookID.removeValue(forKey: bookID) else {
            return
        }
        for key in keys {
            cache.removeObject(forKey: key)
        }
    }

    func removeAll() {
        globalEvictionGeneration &+= 1
        cache.removeAllObjects()
        activeKeysByBookID.removeAll()
        activeFingerprintByBookID.removeAll()
        evictionGenerationByBookID.removeAll()
    }

    private func fullSizeCacheKey(for bookID: UUID, fingerprint: DataFingerprint) -> NSString {
        "\(bookID.uuidString)-full-\(fingerprint.count)-\(fingerprint.hash)" as NSString
    }

    private func downsampledCacheKey(for bookID: UUID, targetPixelSize: Int) -> NSString {
        "\(bookID.uuidString)-px-\(targetPixelSize)" as NSString
    }

    nonisolated static func fingerprint(for data: Data) -> DataFingerprint {
        DataFingerprint(data: data)
    }

    private nonisolated static func fastFingerprint(for data: Data) -> UInt64 {
        data.withUnsafeBytes { rawBuffer in
            let count = rawBuffer.count
            guard count > 0 else {
                return 0
            }

            var hash: UInt64 = 0xcbf29ce484222325
            let prime: UInt64 = 0x100000001b3

            @inline(__always)
            func mix(_ byte: UInt8) {
                hash ^= UInt64(byte)
                hash &*= prime
            }

            if count <= 96 {
                for index in 0..<count {
                    mix(rawBuffer[index])
                }
            } else {
                let sampleLength = 32
                for index in 0..<sampleLength {
                    mix(rawBuffer[index])
                }
                let middleStart = (count - sampleLength) / 2
                for index in middleStart..<(middleStart + sampleLength) {
                    mix(rawBuffer[index])
                }
                let tailStart = count - sampleLength
                for index in tailStart..<count {
                    mix(rawBuffer[index])
                }
            }

            return hash
        }
    }

    private static func estimatedMemoryCost(for image: UIImage, fallbackByteCount: Int) -> Int {
        if let cgImage = image.cgImage {
            let bytes = cgImage.bytesPerRow * cgImage.height
            if bytes > 0 {
                return bytes
            }
        }
        let pixelWidth = Int((image.size.width * image.scale).rounded(.up))
        let pixelHeight = Int((image.size.height * image.scale).rounded(.up))
        let estimated = pixelWidth * pixelHeight * 4
        return max(1, max(fallbackByteCount, estimated))
    }
}

struct BookCoverView: View {
    private struct CoverLoadTaskID: Equatable {
        let bookID: UUID
        let dataFingerprint: BookCoverImageCache.DataFingerprint?
        let hasThumbnail: Bool
        let targetPixelSize: Int
        let reloadGeneration: Int
    }

    let book: Book
    let thumbnailData: Data?
    var isCompact: Bool = false
    var showBadges: Bool = true
    var showFormatBadge: Bool = false
    private let store: LibraryStore?

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase

    @State private var loadedImage: UIImage? = nil
    @State private var loadedBookID: UUID? = nil
    @State private var loadedPixelSize: Int = 0
    @State private var loadedFingerprint: BookCoverImageCache.DataFingerprint? = nil
    @State private var reloadGeneration: Int = 0
    @State private var memoryWarningRecoveryTask: Task<Void, Never>? = nil

    init(
        book: Book,
        thumbnailData: Data?,
        isCompact: Bool = false,
        showBadges: Bool = true,
        showFormatBadge: Bool = false
    ) {
        self.book = book
        self.thumbnailData = thumbnailData
        self.isCompact = isCompact
        self.showBadges = showBadges
        self.showFormatBadge = showFormatBadge
        self.store = nil
    }

    init(
        book: Book,
        store: LibraryStore,
        isCompact: Bool = false,
        showBadges: Bool = true,
        showFormatBadge: Bool = false
    ) {
        self.book = book
        self.thumbnailData = nil
        self.isCompact = isCompact
        self.showBadges = showBadges
        self.showFormatBadge = showFormatBadge
        self.store = store
    }

    private var palette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: reduceTransparency)
            ?? reduceTransparency
    }

    private var cornerRadius: CGFloat {
        isCompact ? LiquidGlassRadii.coverCompact : LiquidGlassRadii.cover
    }

    private var targetPixelSize: Int {
        let scale = displayScale.isFinite && displayScale > 0 ? displayScale : 2.0
        let longestPointDimension: CGFloat = isCompact ? 112 : 285
        return max(64, Int((longestPointDimension * scale).rounded()))
    }

    private var currentFingerprint: BookCoverImageCache.DataFingerprint? {
        thumbnailData.map(BookCoverImageCache.DataFingerprint.init(data:))
    }

    @MainActor
    private var resolvedImage: UIImage? {
        if let cached = BookCoverImageCache.shared.cachedImage(
            for: book.id,
            targetPixelSize: targetPixelSize,
            data: thumbnailData
        ) {
            return cached
        }
        if let loadedImage,
           loadedBookID == book.id,
           loadedPixelSize == targetPixelSize,
           loadedFingerprint == currentFingerprint {
            return loadedImage
        }
        return nil
    }

    private var coverLoadTaskID: CoverLoadTaskID {
        CoverLoadTaskID(
            bookID: book.id,
            dataFingerprint: currentFingerprint,
            hasThumbnail: book.hasThumbnail,
            targetPixelSize: targetPixelSize,
            reloadGeneration: reloadGeneration
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                coverContent
            }
            .overlay {
                spineSheenOverlay
            }
            .overlay(alignment: .topTrailing) {
                if showBadges && book.isFavorite {
                    favoriteBadge
                        .padding(isCompact ? 4 : 8)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if showBadges && showFormatBadge {
                    formatBadge
                        .padding(isCompact ? 4 : 8)
                }
            }
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(palette.glassOuterRim, lineWidth: 0.75)
            }
            .shadow(
                color: palette.shadowColor.opacity(palette.isDark ? 0.55 : 0.65),
                radius: isCompact ? 4 : 7,
                x: 0,
                y: isCompact ? 2 : 4
            )
            .task(id: coverLoadTaskID) {
                await loadCoverIfNeeded()
            }
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .background:
                    memoryWarningRecoveryTask?.cancel()
                    memoryWarningRecoveryTask = nil
                    loadedImage = nil
                    loadedFingerprint = nil
                    loadedBookID = nil
                case .active:
                    if resolvedImage == nil {
                        reloadGeneration &+= 1
                    }
                default:
                    break
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: UIApplication.didReceiveMemoryWarningNotification
                )
            ) { _ in
                guard scenePhase == .active,
                      book.hasThumbnail,
                      resolvedImage == nil else {
                    return
                }
                memoryWarningRecoveryTask?.cancel()
                memoryWarningRecoveryTask = Task { @MainActor in
                    await Task.yield()
                    guard !Task.isCancelled else {
                        return
                    }
                    memoryWarningRecoveryTask = nil
                    guard scenePhase == .active,
                          book.hasThumbnail,
                          resolvedImage == nil else {
                        return
                    }
                    reloadGeneration &+= 1
                }
            }
            .onDisappear {
                memoryWarningRecoveryTask?.cancel()
                memoryWarningRecoveryTask = nil
            }
            .accessibilityHidden(true)
    }

    @MainActor
    private func loadCoverIfNeeded() async {
        guard scenePhase != .background else {
            return
        }

        let pixelSize = targetPixelSize
        let fingerprint = currentFingerprint

        if let cached = BookCoverImageCache.shared.cachedImage(
            for: book.id,
            targetPixelSize: pixelSize,
            data: thumbnailData
        ) {
            loadedImage = cached
            loadedBookID = book.id
            loadedPixelSize = pixelSize
            loadedFingerprint = fingerprint
            return
        }

        let decoded: UIImage?
        if let store {
            decoded = await store.loadDownsampledThumbnail(
                for: book.id,
                targetPixelSize: pixelSize
            )
        } else if let thumbnailData, !thumbnailData.isEmpty {
            decoded = await BookCoverImageCache.shared.loadDownsampledImage(
                for: book.id,
                data: thumbnailData,
                targetPixelSize: pixelSize
            )
        } else {
            decoded = nil
        }

        guard !Task.isCancelled, scenePhase != .background else {
            return
        }

        loadedImage = decoded
        loadedBookID = book.id
        loadedPixelSize = pixelSize
        loadedFingerprint = fingerprint
    }

    @ViewBuilder
    private var coverContent: some View {
        if let image = resolvedImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            typographicFallbackCover
        }
    }

    private var spineSheenOverlay: some View {
        LinearGradient(
            stops: [
                .init(color: Color.white.opacity(palette.isDark ? 0.14 : 0.24), location: 0.0),
                .init(color: Color.black.opacity(palette.isDark ? 0.24 : 0.08), location: 0.035),
                .init(color: Color.white.opacity(palette.isDark ? 0.08 : 0.12), location: 0.065),
                .init(color: .clear, location: 0.15)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .allowsHitTesting(false)
    }

    private var typographicFallbackCover: some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [palette.coverFallbackTop, palette.coverFallbackBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Rectangle()
                .fill(palette.hairline)
                .frame(width: 1)
                .padding(.leading, isCompact ? 5 : 10)

            VStack(alignment: .leading, spacing: isCompact ? 3 : 6) {
                Text(book.title)
                    .font(
                        .system(
                            isCompact ? .caption2 : .subheadline,
                            design: .serif
                        )
                        .weight(.medium)
                    )
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(isCompact ? 3 : 4)
                    .multilineTextAlignment(.leading)

                if !isCompact, let author = book.author, !author.isEmpty {
                    Text(author)
                        .font(.caption2)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)
            }
            .padding(.top, isCompact ? 6 : 14)
            .padding(.leading, isCompact ? 10 : 18)
            .padding(.trailing, isCompact ? 6 : 12)
            .padding(.bottom, isCompact ? 6 : 24)
        }
    }

    private var favoriteBadge: some View {
        Image(systemName: "star.fill")
            .font(.system(size: isCompact ? 9 : 11.5, weight: .semibold))
            .foregroundStyle(palette.favoriteStar)
            .frame(width: isCompact ? 20 : 26, height: isCompact ? 20 : 26)
            .background {
                Circle()
                    .fill(isReducedGlass ? palette.reducedTransparencyNavBg : palette.coverBadgeBg)
            }
            .overlay {
                Circle()
                    .strokeBorder(palette.coverBadgeBorder, lineWidth: 0.8)
            }
    }

    private var formatBadge: some View {
        Text(book.format.displayName)
            .font(.system(.caption2, design: .monospaced).weight(.semibold))
            .foregroundStyle(palette.coverBadgeText)
            .padding(.horizontal, isCompact ? 5 : 7)
            .padding(.vertical, isCompact ? 2 : 3)
            .background {
                Capsule()
                    .fill(isReducedGlass ? palette.reducedTransparencyNavBg : palette.coverBadgeBg)
            }
            .overlay {
                Capsule()
                    .strokeBorder(palette.coverBadgeBorder, lineWidth: 0.75)
            }
    }
}
