// SPDX-License-Identifier: GPL-2.0-only
import Foundation
import Testing

@testable import Looker

@Test func choosesRelativeAndBestSizedIconAndFallsBackToFaviconIco() throws {
    let page = try #require(URL(string: "https://example.com/docs/guide.html"))

    // No candidates -> /favicon.ico on same origin.
    #expect(Favicon.chooseIconURL(candidates: [], pageURL: page)?.absoluteString == "https://example.com/favicon.ico")

    // Relative URL resolved against page URL.
    let relative = [IconCandidate(rel: "icon", href: "/assets/icon.png", sizes: "32x32")]
    #expect(Favicon.chooseIconURL(candidates: relative, pageURL: page)?.absoluteString == "https://example.com/assets/icon.png")

    // Several sizes -> prefers 32–64 px over tiny 16 px.
    let several = [
        IconCandidate(rel: "icon", href: "/16.png", sizes: "16x16"),
        IconCandidate(rel: "icon", href: "/64.png", sizes: "64x64"),
        IconCandidate(rel: "apple-touch-icon", href: "/180.png", sizes: "180x180"),
    ]
    #expect(Favicon.chooseIconURL(candidates: several, pageURL: page)?.absoluteString == "https://example.com/64.png")

    // SVG-only candidates fall back to /favicon.ico on the same site.
    let svgOnly = [IconCandidate(rel: "icon", href: "/logo.svg", sizes: "any")]
    #expect(Favicon.chooseIconURL(candidates: svgOnly, pageURL: page)?.absoluteString == "https://example.com/favicon.ico")
}

@Test func refusesNonWebSchemesInIconCandidates() throws {
    let page = try #require(URL(string: "https://example.com/"))
    let bad = [
        IconCandidate(rel: "icon", href: "data:image/png;base64,AAAA", sizes: "32x32"),
        IconCandidate(rel: "icon", href: "file:///etc/passwd", sizes: "32x32"),
        IconCandidate(rel: "icon", href: "javascript:alert(1)", sizes: "32x32"),
    ]
    #expect(Favicon.chooseIconURL(candidates: bad, pageURL: page)?.absoluteString == "https://example.com/favicon.ico")
}

@Test func publicPageCannotFetchIconsFromPrivateOrLocalHosts() throws {
    let publicPage = try #require(URL(string: "http://example.com/"))
    let forbidden = [
        "http://localhost/favicon.ico",
        "http://localhost:3000/icon.png",
        "http://127.0.0.1/icon.png",
        "http://2130706433/icon.png",
        "http://0x7f000001/icon.png",
        "http://127.1/icon.png",
        "http://0177.0.0.1/icon.png",
        "http://10.0.0.1/icon.png",
        "http://192.168.1.1/icon.png",
        "http://172.16.0.1/icon.png",
        "http://172.31.255.254/icon.png",
        "http://169.254.169.254/latest/meta-data/",
        "http://[::1]/icon.png",
        "http://[fc00::1]/icon.png",
        "http://[fd12:3456::1]/icon.png",
        "http://[fe80::1]/icon.png",
        "http://printer.local/icon.png",
    ]
    for raw in forbidden {
        let iconURL = try #require(URL(string: raw))
        #expect(!Favicon.isFetchAllowed(iconURL: iconURL, pageURL: publicPage), "Should refuse \(raw)")
    }

    // Public hosts (and 172.32.x.x outside 172.16-31) are allowed.
    let cdn = try #require(URL(string: "https://cdn.example.org/icon.png"))
    let public172 = try #require(URL(string: "https://172.32.0.1/icon.png"))
    #expect(Favicon.isFetchAllowed(iconURL: cdn, pageURL: publicPage))
    #expect(Favicon.isFetchAllowed(iconURL: public172, pageURL: publicPage))
}

@Test func httpsPageRefusesHttpIcon() throws {
    let httpsPage = try #require(URL(string: "https://example.com/"))
    let httpIcon = try #require(URL(string: "http://example.com/favicon.ico"))
    let httpsIcon = try #require(URL(string: "https://example.com/favicon.ico"))
    #expect(!Favicon.isFetchAllowed(iconURL: httpIcon, pageURL: httpsPage))
    #expect(Favicon.isFetchAllowed(iconURL: httpsIcon, pageURL: httpsPage))
}

@Test func localhostPageMayFetchItsOwnIcon() throws {
    let localPage = try #require(URL(string: "http://localhost:3000/app"))
    let ownIcon = try #require(URL(string: "http://localhost:3000/favicon.ico"))
    let otherPrivate = try #require(URL(string: "http://192.168.1.1/icon.png"))
    #expect(Favicon.isFetchAllowed(iconURL: ownIcon, pageURL: localPage))
    #expect(!Favicon.isFetchAllowed(iconURL: otherPrivate, pageURL: localPage))
}
