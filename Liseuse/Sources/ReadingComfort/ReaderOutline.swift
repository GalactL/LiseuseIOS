import Foundation
import PDFKit

enum ReaderOutlineDestination: Equatable, Hashable, Sendable {
    case pdfPage(Int)
    case epubChapter(chapterIndex: Int, fragment: String?)
}

struct ReaderOutlineItem: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let level: Int
    let destination: ReaderOutlineDestination?
    let pageNumberDisplay: Int?
    let children: [ReaderOutlineItem]

    init(
        id: String,
        title: String,
        level: Int,
        destination: ReaderOutlineDestination?,
        pageNumberDisplay: Int? = nil,
        children: [ReaderOutlineItem] = []
    ) {
        self.id = id
        self.title = title
        self.level = max(0, level)
        self.destination = destination
        self.pageNumberDisplay = pageNumberDisplay
        self.children = children
    }

    static func flatten(_ items: [ReaderOutlineItem]) -> [ReaderOutlineItem] {
        var flattened: [ReaderOutlineItem] = []
        func visit(_ nodes: [ReaderOutlineItem]) {
            for node in nodes {
                flattened.append(node)
                if !node.children.isEmpty {
                    visit(node.children)
                }
            }
        }
        visit(items)
        return flattened
    }
}

enum PDFOutlineExtractor {
    static let maxDepth = 12
    static let maxNodes = 5_000

    static func extract(from document: PDFDocument) -> [ReaderOutlineItem] {
        guard let root = document.outlineRoot,
              root.numberOfChildren > 0 else {
            return []
        }

        var visited = Set<ObjectIdentifier>([ObjectIdentifier(root)])
        var totalNodes = 0
        return extractChildren(
            of: root,
            level: 0,
            pathPrefix: "root",
            document: document,
            visited: &visited,
            totalNodes: &totalNodes
        )
    }

    private static func extractChildren(
        of parent: PDFOutline,
        level: Int,
        pathPrefix: String,
        document: PDFDocument,
        visited: inout Set<ObjectIdentifier>,
        totalNodes: inout Int
    ) -> [ReaderOutlineItem] {
        guard level < maxDepth, totalNodes < maxNodes else {
            return []
        }

        let childCount = parent.numberOfChildren
        guard childCount > 0 else {
            return []
        }

        var results: [ReaderOutlineItem] = []
        results.reserveCapacity(min(childCount, maxNodes - totalNodes))

        for index in 0..<childCount {
            guard totalNodes < maxNodes else {
                break
            }
            guard let child = parent.child(at: index) else {
                continue
            }

            let identifier = ObjectIdentifier(child)
            guard visited.insert(identifier).inserted else {
                continue
            }

            let nodePath = "\(pathPrefix).\(index)"
            let trimmedTitle = normalizedLabel(child.label)

            guard let title = trimmedTitle else {
                if child.numberOfChildren > 0 {
                    let promoted = extractChildren(
                        of: child,
                        level: level,
                        pathPrefix: nodePath,
                        document: document,
                        visited: &visited,
                        totalNodes: &totalNodes
                    )
                    results.append(contentsOf: promoted)
                }
                continue
            }

            totalNodes += 1

            let resolvedPage = child.destination?.page
                ?? (child.action as? PDFActionGoTo)?.destination.page
            let destination: ReaderOutlineDestination?
            let pageNumberDisplay: Int?

            if let page = resolvedPage {
                let pageIndex = document.index(for: page)
                if pageIndex != NSNotFound && pageIndex >= 0 && pageIndex < document.pageCount {
                    destination = .pdfPage(pageIndex)
                    pageNumberDisplay = pageIndex + 1
                } else {
                    destination = nil
                    pageNumberDisplay = nil
                }
            } else {
                destination = nil
                pageNumberDisplay = nil
            }

            let children = extractChildren(
                of: child,
                level: level + 1,
                pathPrefix: nodePath,
                document: document,
                visited: &visited,
                totalNodes: &totalNodes
            )

            results.append(
                ReaderOutlineItem(
                    id: "pdf-\(nodePath)",
                    title: title,
                    level: level,
                    destination: destination,
                    pageNumberDisplay: pageNumberDisplay,
                    children: children
                )
            )
        }

        return results
    }

    private static func normalizedLabel(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }
}
