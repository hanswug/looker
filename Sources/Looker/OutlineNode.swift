// SPDX-License-Identifier: GPL-2.0-only
import Foundation
import PDFKit

/// Shared table-of-contents node for both PDFs and EPUBs, used directly by NSOutlineView.
@MainActor
final class OutlineNode {
    enum Target {
        case pdf(PDFOutline)
        case epub(spineIndex: Int, fragment: String?)
        case none
    }

    let title: String
    let target: Target
    let children: [OutlineNode]

    init(title: String, target: Target, children: [OutlineNode] = []) {
        self.title = title
        self.target = target
        self.children = children
    }

    static func from(pdfRoot: PDFOutline) -> OutlineNode? {
        let kids = buildPDFChildren(of: pdfRoot)
        guard !kids.isEmpty else { return nil }
        return OutlineNode(title: "", target: .none, children: kids)
    }

    private static func buildPDFChildren(of outline: PDFOutline) -> [OutlineNode] {
        var result: [OutlineNode] = []
        let count = outline.numberOfChildren
        result.reserveCapacity(count)
        for i in 0..<count {
            guard let child = outline.child(at: i) else { continue }
            result.append(OutlineNode(
                title: child.label ?? "",
                target: .pdf(child),
                children: buildPDFChildren(of: child)
            ))
        }
        return result
    }

    static func from(epubContents: [EpubBook.TocItem]) -> OutlineNode? {
        let kids = epubContents.map(buildEpubNode)
        guard !kids.isEmpty else { return nil }
        return OutlineNode(title: "", target: .none, children: kids)
    }

    private static func buildEpubNode(_ item: EpubBook.TocItem) -> OutlineNode {
        let target: Target = item.spineIndex.map { .epub(spineIndex: $0, fragment: item.fragment) } ?? .none
        return OutlineNode(
            title: item.title,
            target: target,
            children: item.children.map(buildEpubNode)
        )
    }
}
