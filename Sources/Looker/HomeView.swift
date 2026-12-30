// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import SwiftUI

struct HomeView: View {
    let store: HomeStore
    let onOpen: (HomeSite) -> Void
    let onOpenInNewTab: (HomeSite) -> Void
    let onRename: (HomeSite) -> Void

    private let columns = [GridItem(.adaptive(minimum: 108, maximum: 132), spacing: 16)]

    var body: some View {
        Group {
            if store.sites.isEmpty {
                VStack {
                    Spacer()
                    Text("Click the star in the bar above to keep a page or file here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(32)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(store.sites) { site in
                            HomeTile(
                                site: site,
                                thumbnailURL: site.isFile ? store.thumbnailURL(for: site.id) : nil,
                                thumbnailVersion: store.thumbnailVersion,
                                onOpen: {
                                    if NSEvent.modifierFlags.contains(.command) {
                                        onOpenInNewTab(site)
                                    } else {
                                        onOpen(site)
                                    }
                                },
                                onOpenInNewTab: { onOpenInNewTab(site) },
                                onRename: { onRename(site) },
                                onRemove: { store.remove(id: site.id) }
                            )
                        }
                    }
                    .padding(28)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct HomeTile: View {
    let site: HomeSite
    let thumbnailURL: URL?
    // The address stays the same when the picture arrives, so without this the tile isn't drawn again.
    let thumbnailVersion: Int
    let onOpen: () -> Void
    let onOpenInNewTab: () -> Void
    let onRename: () -> Void
    let onRemove: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 8) {
                iconView
                    .frame(width: 84, height: 76, alignment: .bottom)
                Text(site.title)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 34, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(site.isFile ? site.url.path : (site.url.host ?? site.url.absoluteString))
        .contextMenu {
            Button("Open in New Tab", action: onOpenInNewTab)
            Button("Rename…", action: onRename)
            Divider()
            Button("Remove", role: .destructive, action: onRemove)
        }
    }

    @ViewBuilder
    private var iconView: some View {
        if let thumbnailURL, let image = NSImage(contentsOf: thumbnailURL) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
                }
        } else if site.isFile {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .frame(width: 56, height: 56)
                .overlay {
                    Image(systemName: fileSymbol)
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
                }
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tileColor)
                .frame(width: 56, height: 56)
                .overlay {
                    Text(initial)
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
        }
    }

    private var fileSymbol: String {
        if SupportedFile.isEPUB(site.url) { return "book.closed" }
        return SupportedFile.isPDF(site.url) ? "doc.richtext" : "photo"
    }

    private var initial: String {
        SiteBadge.initial(title: site.title, url: site.url)
    }

    private var tileColor: Color {
        SiteBadge.swiftUIColor(title: site.title, url: site.url)
    }
}
