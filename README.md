<p align="center">
  <img src="docs/icon.png" width="128" alt="Looker icon">
</p>

<h1 align="center">Looker</h1>

<p align="center">A small Mac pane that opens over your work with one key to look something up.</p>

<p align="center">
  <img src="docs/screenshot.png" alt="A small pane with a Wikipedia page and two tabs on the left" width="720">
</p>

## What it does

One key brings a small pane over your work; the same key hides it and sends the keyboard back to where you were. Pin it to keep it open, or leave it unpinned so it hides when you click into your work.

It opens web pages, PDFs, books (EPUB) and pictures, SVG included, though it isn't a browser to live in. Type an address or search (DuckDuckGo by default; switch to Google at the magnifying glass).

Open files by dropping them on it, pressing Command+O, or using Open With in Finder. They open where they are and are never changed. PDFs and books remember your place and have a table of contents.

### Books

<p align="center">
  <img src="docs/book.png" alt="A book in the pane: a list of search hits with the words around them, and below it the page with every hit marked" width="720">
</p>

Command+F searches the whole book. Every hit is listed under its chapter with the words around it, and the page only moves when you pick one. Command+[ brings you back to where you were reading, after a footnote too.

Books keep their own look and follow light and dark. Nothing in a book can run code or load anything from the internet. Copy-protected books don't open.

### The rest

Starred sites and files go on the homepage, which starts empty. Tabs appear on the left at two or more (pull the edge for titles), and a button opens the page in your normal browser, where downloads go too.

No Dock icon, and it doesn't start at login by itself. Tabs are gone after a restart, while starred items stay.

## Keys

Hyper is Control+Option+Shift+Command together.

| Key | Action |
| --- | --- |
| Hyper+L | Open or close |
| Command+T | New tab |
| Command+W | Close tab |
| Control+Tab | Next tab |
| Command+D | Star |
| Command+F | Find; in a book, all hits as a list |
| Command+[ and Command+] | Back and forward |
| Left and Right | Previous and next chapter in a book |
| Command+O | Open a file |
| Command+, | Open settings file |
| Command+Shift+, | Reload settings file |
| Command+Q | Quit |

## Settings

Change the key in `~/.config/looker/config` with one line:

```
key = hyper+l
```

## Install

Needs Apple silicon and macOS 27.3.

Download from [Releases](https://github.com/hanswug/looker/releases), unzip, and move to Applications. It is not signed by a registered Apple developer, so run this once in Terminal first:

```sh
xattr -dr com.apple.quarantine /Applications/Looker.app
```

Or build with Xcode 27:

```sh
./build-app.sh
```

## Why it exists

Looking something up in your browser means losing your place. A floating window in a window manager can't stay on top, so this is its own app.

One person makes this for his own Macs. Issues are welcome, no pull requests.

## Thanks and license

Thanks to kai for the idea of handing the keyboard back from [Noot](https://github.com/connect-kai/noot) (MIT). GPL-2.0.
