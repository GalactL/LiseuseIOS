import CoreGraphics
import Foundation
import PDFKit
#if canImport(UIKit)
import UIKit
#endif

final class PDFMarginCropper: @unchecked Sendable {
    enum CachedCropResult: Equatable, Sendable {
        case hit(CGRect?)
        case miss
    }

    static let maxAnalysisWidth: Int = 240
    static let whiteLuminanceThreshold: UInt8 = 245
    static let breathingMarginFraction: CGFloat = 0.02
    static let minMeaningfulReductionFraction: CGFloat = 0.04
    static let maxFullBleedCoverage: CGFloat = 0.92
    static let minContentCoverage: CGFloat = 0.005
    static let minCropDimensionFraction: CGFloat = 0.25
    static let maxCacheEntries: Int = 256

    private struct CacheEntry {
        let cropRect: CGRect?
    }

    private let lock = NSLock()
    private var cache: [Int: CacheEntry] = [:]
    private var cacheOrder: [Int] = []
    private var memoryWarningObserver: NSObjectProtocol?

    internal var cachedEntryCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return cache.count
    }

    init() {
        #if canImport(UIKit)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clearCache()
        }
        #endif
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    func clearCache() {
        lock.lock()
        cache.removeAll()
        cacheOrder.removeAll()
        lock.unlock()
    }

    /// O(1) synchronous cache lookup for `pageIndex` that never performs pixel rendering.
    func cachedCropRect(forPageIndex pageIndex: Int) -> CachedCropResult {
        lock.lock()
        defer { lock.unlock() }
        if let entry = cache[pageIndex] {
            return .hit(entry.cropRect)
        }
        return .miss
    }

    /// Analyzes a top-down 8-bit grayscale bitmap buffer (`row = 0` at top, `row = height - 1` at bottom)
    /// and returns a normalized content rectangle in `[0, 1] x [0, 1]` using **PDF bottom-left origin**
    /// (`y = 0` at bottom, `y = 1` at top), or `nil` when cropping should be skipped.
    static func detectNormalizedContentRect(
        grayscalePixels: [UInt8],
        width: Int,
        height: Int,
        whiteThreshold: UInt8 = whiteLuminanceThreshold
    ) -> CGRect? {
        guard width > 0, height > 0 else {
            return nil
        }
        let (totalPixels, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, totalPixels > 0, grayscalePixels.count >= totalPixels else {
            return nil
        }

        var minCol = width
        var maxCol = -1
        var minRow = height
        var maxRow = -1
        var nonWhiteCount = 0

        for row in 0..<height {
            let rowOffset = row * width
            for col in 0..<width {
                if grayscalePixels[rowOffset + col] < whiteThreshold {
                    nonWhiteCount += 1
                    if col < minCol { minCol = col }
                    if col > maxCol { maxCol = col }
                    if row < minRow { minRow = row }
                    if row > maxRow { maxRow = row }
                }
            }
        }

        guard nonWhiteCount > 0, minCol <= maxCol, minRow <= maxRow else {
            return nil
        }

        let nonWhiteRatio = CGFloat(nonWhiteCount) / CGFloat(totalPixels)
        if nonWhiteRatio < minContentCoverage || nonWhiteRatio > maxFullBleedCoverage {
            return nil
        }

        let widthFloat = CGFloat(width)
        let heightFloat = CGFloat(height)

        // Convert top-down bitmap bounds to normalized PDF bottom-left coordinates.
        let tightMinX = CGFloat(minCol) / widthFloat
        let tightMaxX = CGFloat(maxCol + 1) / widthFloat
        let tightMinY = 1.0 - (CGFloat(maxRow + 1) / heightFloat)
        let tightMaxY = 1.0 - (CGFloat(minRow) / heightFloat)

        let paddedMinX = max(0.0, tightMinX - breathingMarginFraction)
        let paddedMaxX = min(1.0, tightMaxX + breathingMarginFraction)
        let paddedMinY = max(0.0, tightMinY - breathingMarginFraction)
        let paddedMaxY = min(1.0, tightMaxY + breathingMarginFraction)

        let (finalMinX, finalMaxX) = expandInterval(
            minValue: paddedMinX,
            maxValue: paddedMaxX,
            minimumSpan: minCropDimensionFraction
        )
        let (finalMinY, finalMaxY) = expandInterval(
            minValue: paddedMinY,
            maxValue: paddedMaxY,
            minimumSpan: minCropDimensionFraction
        )

        let finalWidth = max(0.0, finalMaxX - finalMinX)
        let finalHeight = max(0.0, finalMaxY - finalMinY)
        let cropArea = finalWidth * finalHeight
        let areaReduction = 1.0 - cropArea

        if cropArea > maxFullBleedCoverage || areaReduction < minMeaningfulReductionFraction {
            return nil
        }

        return CGRect(
            x: finalMinX,
            y: finalMinY,
            width: finalWidth,
            height: finalHeight
        )
    }

    /// Computes or retrieves the cached white-margin crop rectangle for `page` in `mediaBox` PDF coordinates.
    func cropRect(for page: PDFPage, pageIndex: Int) -> CGRect? {
        if let cached = cachedEntry(for: pageIndex) {
            return cached.cropRect
        }

        let computed = computeCropRect(for: page)
        storeCacheEntry(CacheEntry(cropRect: computed), for: pageIndex)
        return computed
    }

    /// Computes or retrieves the cached white-margin crop rectangle for an isolated `CGPDFPage`
    /// in `mediaBox` PDF coordinates, safe to call off the main actor.
    func cropRect(for cgPage: CGPDFPage, pageIndex: Int) -> CGRect? {
        if let cached = cachedEntry(for: pageIndex) {
            return cached.cropRect
        }

        let mediaBox = cgPage.getBoxRect(.mediaBox).standardized
        guard mediaBox.width > 0, mediaBox.height > 0 else {
            storeCacheEntry(CacheEntry(cropRect: nil), for: pageIndex)
            return nil
        }

        let computed = computeCropRectFromCGPDFPage(cgPage, mediaBox: mediaBox)
        storeCacheEntry(CacheEntry(cropRect: computed), for: pageIndex)
        return computed
    }

    // MARK: - Private Helpers

    private func computeCropRect(for page: PDFPage) -> CGRect? {
        let mediaBox = page.bounds(for: .mediaBox).standardized
        guard mediaBox.width > 0, mediaBox.height > 0 else {
            return nil
        }

        if let cgPage = page.pageRef {
            return computeCropRectFromCGPDFPage(cgPage, mediaBox: mediaBox)
        }

        return computeCropRectViaPDFPageDraw(page, mediaBox: mediaBox)
    }

    private func computeCropRectFromCGPDFPage(_ cgPage: CGPDFPage, mediaBox: CGRect) -> CGRect? {
        let (pixelWidth, pixelHeight) = Self.analysisDimensions(for: mediaBox.size)
        guard let pixels = Self.renderGrayscalePixels(width: pixelWidth, height: pixelHeight, draw: { context in
            let scaleX = CGFloat(pixelWidth) / mediaBox.width
            let scaleY = CGFloat(pixelHeight) / mediaBox.height
            context.scaleBy(x: scaleX, y: scaleY)
            context.translateBy(x: -mediaBox.minX, y: -mediaBox.minY)
            context.drawPDFPage(cgPage)
        }),
              let normalizedRect = Self.detectNormalizedContentRect(
                  grayscalePixels: pixels,
                  width: pixelWidth,
                  height: pixelHeight
              ) else {
            return nil
        }

        let pdfCropRect = CGRect(
            x: mediaBox.minX + normalizedRect.minX * mediaBox.width,
            y: mediaBox.minY + normalizedRect.minY * mediaBox.height,
            width: normalizedRect.width * mediaBox.width,
            height: normalizedRect.height * mediaBox.height
        )
        .standardized
        .intersection(mediaBox)

        guard !pdfCropRect.isNull, !pdfCropRect.isEmpty else {
            return nil
        }
        return pdfCropRect
    }

    private func computeCropRectViaPDFPageDraw(_ page: PDFPage, mediaBox: CGRect) -> CGRect? {
        let pageToDisplay = page.transform(for: .mediaBox)
        let determinant = pageToDisplay.a * pageToDisplay.d - pageToDisplay.b * pageToDisplay.c
        guard abs(determinant) > 1e-9 else {
            return nil
        }

        let displayBounds = mediaBox.applying(pageToDisplay).standardized
        guard displayBounds.width > 0, displayBounds.height > 0 else {
            return nil
        }

        let (pixelWidth, pixelHeight) = Self.analysisDimensions(for: displayBounds.size)
        guard let pixels = Self.renderGrayscalePixels(width: pixelWidth, height: pixelHeight, draw: { context in
            let scaleX = CGFloat(pixelWidth) / displayBounds.width
            let scaleY = CGFloat(pixelHeight) / displayBounds.height
            context.scaleBy(x: scaleX, y: scaleY)
            context.translateBy(x: -displayBounds.minX, y: -displayBounds.minY)
            page.draw(with: .mediaBox, to: context)
        }),
              let normalizedRect = Self.detectNormalizedContentRect(
                  grayscalePixels: pixels,
                  width: pixelWidth,
                  height: pixelHeight
              ) else {
            return nil
        }

        let displayCropRect = CGRect(
            x: displayBounds.minX + normalizedRect.minX * displayBounds.width,
            y: displayBounds.minY + normalizedRect.minY * displayBounds.height,
            width: normalizedRect.width * displayBounds.width,
            height: normalizedRect.height * displayBounds.height
        )

        let pdfCropRect = displayCropRect
            .applying(pageToDisplay.inverted())
            .standardized
            .intersection(mediaBox)

        guard !pdfCropRect.isNull, !pdfCropRect.isEmpty else {
            return nil
        }
        return pdfCropRect
    }

    private static func analysisDimensions(for size: CGSize) -> (width: Int, height: Int) {
        let longestSide = max(size.width, size.height)
        let scale = min(1.0, CGFloat(maxAnalysisWidth) / longestSide)
        let pixelWidth = max(1, Int((size.width * scale).rounded()))
        let pixelHeight = max(1, Int((size.height * scale).rounded()))
        return (pixelWidth, pixelHeight)
    }

    private static func renderGrayscalePixels(
        width: Int,
        height: Int,
        draw: (CGContext) -> Void
    ) -> [UInt8]? {
        var pixels = [UInt8](repeating: 255, count: width * height)
        let didRender = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width,
                      space: CGColorSpaceCreateDeviceGray(),
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return false
            }

            context.saveGState()
            context.setFillColor(gray: 1.0, alpha: 1.0)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .low
            draw(context)
            context.restoreGState()
            return true
        }

        return didRender ? pixels : nil
    }

    private static func expandInterval(
        minValue: CGFloat,
        maxValue: CGFloat,
        minimumSpan: CGFloat
    ) -> (CGFloat, CGFloat) {
        let clampedMin = min(max(minValue, 0.0), 1.0)
        let clampedMax = min(max(maxValue, clampedMin), 1.0)
        let span = clampedMax - clampedMin

        guard span < minimumSpan else {
            return (clampedMin, clampedMax)
        }

        let targetSpan = min(minimumSpan, 1.0)
        let center = (clampedMin + clampedMax) * 0.5
        var lower = center - targetSpan * 0.5
        var upper = center + targetSpan * 0.5

        if lower < 0.0 {
            upper = min(1.0, upper - lower)
            lower = 0.0
        }
        if upper > 1.0 {
            lower = max(0.0, lower - (upper - 1.0))
            upper = 1.0
        }

        return (max(0.0, lower), min(1.0, upper))
    }

    private func cachedEntry(for pageIndex: Int) -> CacheEntry? {
        lock.lock()
        defer { lock.unlock() }
        return cache[pageIndex]
    }

    private func storeCacheEntry(_ entry: CacheEntry, for pageIndex: Int) {
        lock.lock()
        defer { lock.unlock() }

        if cache[pageIndex] == nil {
            if cacheOrder.count >= Self.maxCacheEntries {
                let oldestKey = cacheOrder.removeFirst()
                cache.removeValue(forKey: oldestKey)
            }
            cacheOrder.append(pageIndex)
        }
        cache[pageIndex] = entry
    }
}
