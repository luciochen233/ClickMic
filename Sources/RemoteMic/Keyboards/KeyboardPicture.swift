import SwiftUI

/// What a picture of a keyboard shows, in 3D or drawn flat. Keys are named by their ids.
struct KeyboardPictureContent {
    let layout: KeyboardLayout
    var selected: KeyboardKey.ID?
    /// Held down on the real keyboard.
    var pressed: Set<KeyboardKey.ID> = []
    /// These do something else now.
    var changed: Set<KeyboardKey.ID> = []
    /// The name of a key and what it does now, for the label next to the pointer and for VoiceOver.
    var label: (KeyboardKey) -> (title: String, detail: String?) = { ($0.id, nil) }
    /// Nil makes it a picture that cannot be clicked.
    var onSelect: ((KeyboardKey) -> Void)?
}

/// A keyboard in 3D if its model is on this Mac, or else drawn flat.
struct KeyboardPicture: View {
    let content: KeyboardPictureContent

    var body: some View {
        if let model = RemoteModelLibrary.shared.keyboard(content.layout.id) {
            KeyboardModelView(model: model, content: content)
        } else {
            KeyboardDrawing(content: content)
        }
    }
}
