import Foundation
import PebbleOS
import WatchKit

/// Pebble apps' dictation, through watchOS: when an app asks for dictation, watchOS's own text
/// input opens (dictation, Scribble or the keyboard), and the text goes back to the app.
@MainActor
final class TextInput {
    static let shared = TextInput()

    func start() {
        pbl_embed_set_dictation_callback({ _, _ in
            DispatchQueue.main.async { TextInput.shared.ask() }
        }, nil)
    }

    private func ask() {
        guard let controller = WKApplication.shared().visibleInterfaceController
                ?? WKApplication.shared().rootInterfaceController else {
            pbl_embed_dictation_result(nil)
            return
        }
        controller.presentTextInputController(withSuggestions: nil, allowedInputMode: .plain) { results in
            let text = (results?.first as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let text, !text.isEmpty {
                text.withCString { pbl_embed_dictation_result($0) }
            } else {
                pbl_embed_dictation_result(nil)
            }
        }
    }
}
