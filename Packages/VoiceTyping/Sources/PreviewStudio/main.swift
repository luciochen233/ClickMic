import AppKit
import SwiftUI
import VoiceTyping
import VoiceTypingUI

// Draws the preview into PNG files to look at, without a window:
//
//   swift run PreviewStudio <folder>
//
// Glass needs a window on a screen. Here a blurred copy of the background takes its place.

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: PreviewStudio <folder>\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
@MainActor func draw(_ name: String, _ content: some View) throws {
    for (scheme, look) in [(ColorScheme.light, "light"), (.dark, "dark")] {
        let renderer = ImageRenderer(content: content.environment(\.colorScheme, scheme))
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { fatalError("Cannot draw \(name)") }
        let file = folder.appendingPathComponent("\(name)-\(look).png")
        try data.write(to: file)
        print(file.path)
    }
}

for sheet in Sheet.all { try draw(sheet.name, SheetView(sheet: sheet)) }
try draw("7-page", PageSheet())
try draw("8-readme-en", ReadmeSheet(text: Sample.readme, firstWords: Sample.words, language: .english))
try draw("8-readme-zh-Hans", ReadmeSheet(
    text: Sample.readmeChinese, firstWords: "你能把今天早上的笔记发给我吗", language: .simplifiedChinese
))
