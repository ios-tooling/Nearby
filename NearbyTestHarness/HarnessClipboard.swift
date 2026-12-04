import Foundation

#if os(macOS)
import AppKit
#else
import UIKit
import UniformTypeIdentifiers
#endif

@MainActor
enum HarnessClipboard {
    static func copy(_ text: String) -> Bool {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { return false }
        let changeCount = pasteboard.changeCount
        Task {
            try? await Task.sleep(for: .seconds(120))
            if pasteboard.changeCount == changeCount {
                pasteboard.clearContents()
            }
        }
        #else
        UIPasteboard.general.setItems([[UTType.plainText.identifier: text]], options: [
            .expirationDate: Date.now.addingTimeInterval(120)
        ])
        #endif
        return true
    }
}
