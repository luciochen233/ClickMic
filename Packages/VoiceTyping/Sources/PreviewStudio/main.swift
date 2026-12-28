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
for sheet in Sheet.all {
    for (scheme, look) in [(ColorScheme.light, "light"), (.dark, "dark")] {
        let renderer = ImageRenderer(content: SheetView(sheet: sheet).environment(\.colorScheme, scheme))
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { fatalError("Cannot draw \(sheet.name)") }
        let file = folder.appendingPathComponent("\(sheet.name)-\(look).png")
        try data.write(to: file)
        print(file.path)
    }
}
