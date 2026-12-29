// Runs a command and puts his clipboard back afterwards, every kind of content, never printed.
import AppKit
let pb = NSPasteboard.general
let saved = (pb.pasteboardItems ?? []).map { i in i.types.compactMap { t in i.data(forType: t).map { (t, $0) } } }
let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = ["-c", CommandLine.arguments[1]]; try! p.run(); p.waitUntilExit()
pb.clearContents()
pb.writeObjects(saved.map { s in let i = NSPasteboardItem(); for (t, d) in s { i.setData(d, forType: t) }; return i })
