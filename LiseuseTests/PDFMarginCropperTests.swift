import CoreGraphics
import Foundation
import PDFKit
import UIKit
import XCTest
@testable import Liseuse

final class PDFMarginCropperTests: XCTestCase {
    private func makeWhiteBuffer(width: Int, height: Int) -> [UInt8] {
        [UInt8](repeating: 255, count: width * height)
    }

    private func fillRect(
        in buffer: inout [UInt8],
        width: Int,
        height: Int,
        cols: Range<Int>,
        rows: Range<Int>,
        value: UInt8 = 20
    ) {
        let clampedRows = max(0, rows.lowerBound)..<min(height, rows.upperBound)
        let clampedCols = max(0, cols.lowerBound)..<min(width, cols.upperBound)
        for row in clampedRows {
            let rowOffset = row * width
            for col in clampedCols {
                buffer[rowOffset + col] = value
            }
        }
    }

    // MARK: - 1. Generous White Borders & PDF Coordinate Orientation

    func testGenerousWhiteBordersDetectTightContentRectWithBreathingMargin() throws {
        let width = 100
        let height = 200
        var pixels = makeWhiteBuffer(width: width, height: height)

        // Dark text block at x: 20..<80 (0.20...0.80), top-down rows: 40..<140
        // In PDF bottom-left Y coordinates: bottom = 1 - 140/200 = 0.30, top = 1 - 40/200 = 0.80
        fillRect(in: &pixels, width: width, height: height, cols: 20..<80, rows: 40..<140, value: 15)

        let rect = try XCTUnwrap(
            PDFMarginCropper.detectNormalizedContentRect(
                grayscalePixels: pixels,
                width: width,
                height: height
            )
        )

        let margin = PDFMarginCropper.breathingMarginFraction
        XCTAssertEqual(rect.minX, 0.20 - margin, accuracy: 0.001)
        XCTAssertEqual(rect.maxX, 0.80 + margin, accuracy: 0.001)
        XCTAssertEqual(rect.minY, 0.30 - margin, accuracy: 0.001)
        XCTAssertEqual(rect.maxY, 0.80 + margin, accuracy: 0.001)
        XCTAssertLessThan(rect.width, 0.70)
        XCTAssertLessThan(rect.height, 0.60)
    }

    func testAsymmetricVerticalContentVerifiesPDFBottomLeftYAxisInversion() throws {
        let width = 100
        let height = 100

        // Content near the TOP of the bitmap (small row indices -> high PDF Y)
        var topPixels = makeWhiteBuffer(width: width, height: height)
        fillRect(in: &topPixels, width: width, height: height, cols: 20..<80, rows: 10..<40, value: 0)

        let topRect = try XCTUnwrap(
            PDFMarginCropper.detectNormalizedContentRect(
                grayscalePixels: topPixels,
                width: width,
                height: height
            )
        )
        XCTAssertEqual(topRect.minY, 0.58, accuracy: 0.001)
        XCTAssertEqual(topRect.maxY, 0.92, accuracy: 0.001)

        // Content near the BOTTOM of the bitmap (large row indices -> low PDF Y)
        var bottomPixels = makeWhiteBuffer(width: width, height: height)
        fillRect(in: &bottomPixels, width: width, height: height, cols: 20..<80, rows: 60..<90, value: 0)

        let bottomRect = try XCTUnwrap(
            PDFMarginCropper.detectNormalizedContentRect(
                grayscalePixels: bottomPixels,
                width: width,
                height: height
            )
        )
        XCTAssertEqual(bottomRect.minY, 0.08, accuracy: 0.001)
        XCTAssertEqual(bottomRect.maxY, 0.42, accuracy: 0.001)
    }

    // MARK: - 2. Blank, Full-Bleed, Negligible Margins, and Invalid Inputs

    func testBlankPageAndInvalidBuffersReturnNil() {
        let blank = makeWhiteBuffer(width: 100, height: 100)
        XCTAssertNil(
            PDFMarginCropper.detectNormalizedContentRect(grayscalePixels: blank, width: 100, height: 100)
        )

        // Near-blank page below minContentCoverage (0.5%)
        var almostBlank = blank
        almostBlank[50 * 100 + 50] = 0
        almostBlank[50 * 100 + 51] = 0
        XCTAssertNil(
            PDFMarginCropper.detectNormalizedContentRect(grayscalePixels: almostBlank, width: 100, height: 100)
        )

        // Invalid dimensions and truncated buffers
        XCTAssertNil(PDFMarginCropper.detectNormalizedContentRect(grayscalePixels: blank, width: 0, height: 100))
        XCTAssertNil(PDFMarginCropper.detectNormalizedContentRect(grayscalePixels: blank, width: 100, height: 0))
        XCTAssertNil(PDFMarginCropper.detectNormalizedContentRect(grayscalePixels: blank, width: -10, height: 100))
        XCTAssertNil(PDFMarginCropper.detectNormalizedContentRect(grayscalePixels: [0, 0, 0], width: 10, height: 10))
    }

    func testFullBleedDarkPageReturnsNil() {
        var pixels = makeWhiteBuffer(width: 100, height: 100)
        // 96% dark coverage (> 92% maxFullBleedCoverage)
        fillRect(in: &pixels, width: 100, height: 100, cols: 1..<99, rows: 1..<99, value: 30)

        XCTAssertNil(
            PDFMarginCropper.detectNormalizedContentRect(grayscalePixels: pixels, width: 100, height: 100)
        )
    }

    func testTinyNegligibleMarginsReturnNil() {
        // Thin frame near all four edges: low pixel coverage (~8%) but bounding box reduces area by < 4%
        var pixels = makeWhiteBuffer(width: 100, height: 100)
        fillRect(in: &pixels, width: 100, height: 100, cols: 2..<98, rows: 2..<4, value: 10)
        fillRect(in: &pixels, width: 100, height: 100, cols: 2..<98, rows: 96..<98, value: 10)
        fillRect(in: &pixels, width: 100, height: 100, cols: 2..<4, rows: 2..<98, value: 10)
        fillRect(in: &pixels, width: 100, height: 100, cols: 96..<98, rows: 2..<98, value: 10)

        XCTAssertNil(
            PDFMarginCropper.detectNormalizedContentRect(grayscalePixels: pixels, width: 100, height: 100)
        )
    }

    // MARK: - 3. Minimum Crop Dimension Floor for Sparse Title Pages

    func testSmallCenteredAndCornerContentRespectMinimumCropDimensionFloor() throws {
        var centered = makeWhiteBuffer(width: 100, height: 100)
        // 10x10 centered title block (1% pixel coverage >= 0.5%)
        fillRect(in: &centered, width: 100, height: 100, cols: 45..<55, rows: 45..<55, value: 0)

        let centeredRect = try XCTUnwrap(
            PDFMarginCropper.detectNormalizedContentRect(grayscalePixels: centered, width: 100, height: 100)
        )
        XCTAssertGreaterThanOrEqual(centeredRect.width, PDFMarginCropper.minCropDimensionFraction - 0.0001)
        XCTAssertGreaterThanOrEqual(centeredRect.height, PDFMarginCropper.minCropDimensionFraction - 0.0001)
        XCTAssertEqual(centeredRect.midX, 0.5, accuracy: 0.001)
        XCTAssertEqual(centeredRect.midY, 0.5, accuracy: 0.001)

        // Sparse content near top-left corner must expand within [0, 1] without shrinking below 25%
        var corner = makeWhiteBuffer(width: 100, height: 100)
        fillRect(in: &corner, width: 100, height: 100, cols: 2..<12, rows: 2..<12, value: 0)

        let cornerRect = try XCTUnwrap(
            PDFMarginCropper.detectNormalizedContentRect(grayscalePixels: corner, width: 100, height: 100)
        )
        XCTAssertGreaterThanOrEqual(cornerRect.width, PDFMarginCropper.minCropDimensionFraction - 0.0001)
        XCTAssertGreaterThanOrEqual(cornerRect.height, PDFMarginCropper.minCropDimensionFraction - 0.0001)
        XCTAssertGreaterThanOrEqual(cornerRect.minX, 0.0)
        XCTAssertLessThanOrEqual(cornerRect.maxX, 1.0)
        XCTAssertGreaterThanOrEqual(cornerRect.minY, 0.0)
        XCTAssertLessThanOrEqual(cornerRect.maxY, 1.0)
    }

    // MARK: - 4. Real PDFPage Rendering, PDF Y-Axis Orientation & Caching

    func testRealPDFPageCropRectCoversDrawnRectangleAndCachesLookups() throws {
        let pageSize = CGSize(width: 612, height: 792)
        let pageBounds = CGRect(origin: .zero, size: pageSize)
        // Draw asymmetrically near the TOP in UIKit coordinates (y = 120...320 from top)
        let uiKitDrawnRect = CGRect(x: 150, y: 120, width: 312, height: 200)
        // Expected PDF bottom-left coordinates: y = 792 - (120 + 200) = 472...672
        let expectedPDFRect = CGRect(
            x: uiKitDrawnRect.minX,
            y: pageSize.height - uiKitDrawnRect.maxY,
            width: uiKitDrawnRect.width,
            height: uiKitDrawnRect.height
        )

        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        let pdfData = renderer.pdfData { context in
            // Page 0: white page with centered-top black block
            context.beginPage()
            UIColor.white.setFill()
            context.fill(pageBounds)
            UIColor.black.setFill()
            context.fill(uiKitDrawnRect)

            // Page 1: completely blank white page
            context.beginPage()
            UIColor.white.setFill()
            context.fill(pageBounds)
        }

        let document = try XCTUnwrap(PDFDocument(data: pdfData))
        let contentPage = try XCTUnwrap(document.page(at: 0))
        let blankPage = try XCTUnwrap(document.page(at: 1))
        let mediaBox = contentPage.bounds(for: .mediaBox)

        let cropper = PDFMarginCropper()
        XCTAssertEqual(cropper.cachedEntryCount, 0)

        let firstCropRect = try XCTUnwrap(cropper.cropRect(for: contentPage, pageIndex: 0))
        XCTAssertEqual(cropper.cachedEntryCount, 1)

        // Strictly inside mediaBox and significantly cropped
        XCTAssertTrue(mediaBox.contains(firstCropRect))
        XCTAssertLessThan(firstCropRect.width, mediaBox.width * 0.75)
        XCTAssertLessThan(firstCropRect.height, mediaBox.height * 0.50)

        // Covers the drawn black rectangle in PDF bottom-left coordinates (verifying Y orientation)
        XCTAssertLessThanOrEqual(firstCropRect.minX, expectedPDFRect.minX + 4)
        XCTAssertGreaterThanOrEqual(firstCropRect.maxX, expectedPDFRect.maxX - 4)
        XCTAssertLessThanOrEqual(firstCropRect.minY, expectedPDFRect.minY + 4)
        XCTAssertGreaterThanOrEqual(firstCropRect.maxY, expectedPDFRect.maxY - 4)

        // Subsequent lookup returns cached result without adding duplicate entries
        let cachedCropRect = cropper.cropRect(for: contentPage, pageIndex: 0)
        XCTAssertEqual(cachedCropRect, firstCropRect)
        XCTAssertEqual(cropper.cachedEntryCount, 1)

        // Blank page returns nil and caches the miss
        XCTAssertNil(cropper.cropRect(for: blankPage, pageIndex: 1))
        XCTAssertEqual(cropper.cachedEntryCount, 2)

        cropper.clearCache()
        XCTAssertEqual(cropper.cachedEntryCount, 0)

        // Rotated page still returns crop rect in mediaBox coordinates covering drawn content
        contentPage.rotation = 90
        let rotatedCropRect = try XCTUnwrap(cropper.cropRect(for: contentPage, pageIndex: 0))
        XCTAssertTrue(mediaBox.contains(rotatedCropRect))
        XCTAssertLessThanOrEqual(rotatedCropRect.minX, expectedPDFRect.minX + 4)
        XCTAssertGreaterThanOrEqual(rotatedCropRect.maxX, expectedPDFRect.maxX - 4)
        XCTAssertLessThanOrEqual(rotatedCropRect.minY, expectedPDFRect.minY + 4)
        XCTAssertGreaterThanOrEqual(rotatedCropRect.maxY, expectedPDFRect.maxY - 4)
    }
}
