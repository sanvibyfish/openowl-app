import AppKit
import UniformTypeIdentifiers

/// One clipboard representation: a MIME type plus a binary payload.
///
/// libghostty 1.4 made clipboard contents binary-safe and MIME-driven
/// (OSC 52 plus the Kitty clipboard protocol, OSC 5522), so data is carried
/// as `Data` instead of a NUL-terminated string.
struct GhosttyClipboardRepresentation {
    let mime: String
    let data: Data
}

/// Bridges `NSPasteboard` to the MIME-based clipboard API used by libghostty.
enum GhosttyClipboard {
    /// Backing pasteboard for `GHOSTTY_CLIPBOARD_SELECTION`. macOS has no
    /// PRIMARY selection, so a private named pasteboard mirrors Ghostty's
    /// macOS behavior (cmd+click selection paste, middle-click paste).
    static let selectionPasteboard = NSPasteboard(name: .init("com.openowl.selection"))

    /// MIME types openOwl serves for plain text, matching what libghostty asks for.
    static let plainTextMimeTypes: Set<String> = [
        "text/plain",
        "text/plain;charset=utf-8",
        "text/plain;charset=UTF-8"
    ]

    /// The pasteboard backing a `ghostty_clipboard_e`, or `nil` when macOS
    /// can't serve it (libghostty then reports the read as unsupported).
    static func pasteboard(for location: ghostty_clipboard_e) -> NSPasteboard? {
        switch location {
        case GHOSTTY_CLIPBOARD_STANDARD:
            return .general
        case GHOSTTY_CLIPBOARD_SELECTION:
            return selectionPasteboard
        default:
            // macOS has no primary selection.
            return nil
        }
    }

    /// Opinionated plain-text rendering: copied files become shell-escaped
    /// paths so a Finder copy pastes something the shell can use.
    static func plainText(from pasteboard: NSPasteboard) -> String? {
        let items = pasteboard.pasteboardItems ?? []
        let strings: [String] = items.compactMap { item in
            if let plist = item.propertyList(forType: .fileURL),
               let url = NSURL(pasteboardPropertyList: plist, ofType: .fileURL) as URL?,
               url.isFileURL {
                return TerminalNSView.shellEscapedPath(url.path)
            }
            return item.string(forType: .string)
        }
        guard !strings.isEmpty else { return nil }
        return strings.joined(separator: " ")
    }

    /// File URLs on the pasteboard (a Finder copy).
    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.pasteboardItems ?? []).compactMap { item in
            guard let plist = item.propertyList(forType: .fileURL),
                  let url = NSURL(pasteboardPropertyList: plist, ofType: .fileURL) as URL?,
                  url.isFileURL else { return nil }
            return url
        }
    }

    /// Pasteboard type for a MIME type string, best-effort through UTType.
    static func pasteboardType(forMime mime: String) -> NSPasteboard.PasteboardType? {
        switch mime {
        case "text/plain":
            return .string
        case "text/uri-list":
            return .fileURL
        default:
            guard let type = UTType(mimeType: mime) else {
                return NSPasteboard.PasteboardType(mime)
            }
            return NSPasteboard.PasteboardType(type.identifier)
        }
    }

    /// MIME type for a declared pasteboard type, when one can be derived.
    static func mime(for type: NSPasteboard.PasteboardType) -> String? {
        guard let mime = UTType(type.rawValue)?.preferredMIMEType else { return nil }
        // Normalize the charset-suffixed variant to the canonical type.
        return mime == "text/plain;charset=utf-8" ? "text/plain" : mime
    }

    /// Payload for one MIME type, if the pasteboard can serve it.
    ///
    /// Only the requested representation is read, so unrelated (potentially
    /// large, lazy) clipboard contents are never loaded.
    static func data(forMime mime: String, from pasteboard: NSPasteboard) -> Data? {
        if plainTextMimeTypes.contains(mime) {
            guard let text = plainText(from: pasteboard) else { return nil }
            return Data(text.utf8)
        }

        if mime == "text/uri-list" {
            let urls = fileURLs(from: pasteboard)
            guard !urls.isEmpty else { return nil }
            return Data(urls.map { $0.absoluteString + "\r\n" }.joined().utf8)
        }

        guard let type = pasteboardType(forMime: mime) else { return nil }
        return pasteboard.data(forType: type)
    }

    /// Best-effort MIME listing of the pasteboard contents.
    ///
    /// Only declared types are inspected, never their data: mode 5522 paste
    /// events and Kitty clipboard listing must stay metadata-only.
    static func availableMimes(from pasteboard: NSPasteboard) -> [String] {
        var result: [String] = []
        var seen = Set<String>()

        let types = pasteboard.types ?? []
        let hasFileURL = types.contains(.fileURL)
        let hasPlainText = hasFileURL || types.contains { mime(for: $0) == "text/plain" }

        if hasPlainText {
            result.append("text/plain")
            seen.insert("text/plain")
        }
        if hasFileURL {
            result.append("text/uri-list")
            seen.insert("text/uri-list")
        }

        for type in types {
            guard let mime = mime(for: type), !seen.contains(mime) else { continue }
            seen.insert(mime)
            result.append(mime)
        }

        return result
    }

    /// Representations matching the requested MIME types, in request order.
    ///
    /// An empty request falls back to plain text, which is what OSC 52 reads
    /// and the paste path rely on.
    static func representations(
        forMimes mimes: [String],
        from pasteboard: NSPasteboard
    ) -> [GhosttyClipboardRepresentation] {
        let requested = mimes.isEmpty ? ["text/plain"] : mimes
        var contents: [GhosttyClipboardRepresentation] = []
        var seen = Set<String>()

        for mime in requested {
            guard !seen.contains(mime) else { continue }
            seen.insert(mime)
            guard let data = data(forMime: mime, from: pasteboard) else { continue }
            contents.append(GhosttyClipboardRepresentation(mime: mime, data: data))
        }

        return contents
    }
}

// MARK: - libghostty clipboard completion

/// A clipboard confirmation the host has to answer: either paste protection
/// fired, or a program asked to read the clipboard (OSC 52 / Kitty clipboard).
struct GhosttyClipboardConfirmation {
    let title: String
    let message: String
    let allowButtonTitle: String
    let canRemember: Bool
}


extension GhosttyAppManager {
    /// Contents captured from a confirmation request before it goes async.
    /// libghostty frees the callback payload once the callback returns.
    struct PendingClipboardConfirmation {
        let contents: [GhosttyClipboardRepresentation]
        let available: [String]
    }

    /// Serves a clipboard read (paste, OSC 52 read, Kitty read/list).
    ///
    /// Returns `GHOSTTY_CLIPBOARD_READ_STARTED` when completion is deferred to
    /// the next main-loop turn, `UNAVAILABLE` when the pasteboard can't satisfy
    /// the request, and `UNSUPPORTED` when macOS can't serve that clipboard.
    func beginClipboardRead(
        surface: ghostty_surface_t,
        location: ghostty_clipboard_e,
        state: UnsafeMutableRawPointer?,
        requestedMimes: [String],
        listOnly: Bool
    ) -> ghostty_clipboard_read_result_e {
        guard let pasteboard = GhosttyClipboard.pasteboard(for: location) else {
            return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED
        }

        let contents = GhosttyClipboard.representations(forMimes: requestedMimes, from: pasteboard)
        let available = listOnly ? GhosttyClipboard.availableMimes(from: pasteboard) : []

        if contents.isEmpty && !listOnly {
            return GHOSTTY_CLIPBOARD_READ_UNAVAILABLE
        }

        // Must defer completion to avoid reentrancy crash:
        // ghostty_surface_key → paste binding → read_clipboard_cb →
        // ghostty_surface_complete_clipboard_request would crash if synchronous.
        DispatchQueue.main.async {
            guard self.isSurfaceAlive(surface) else { return }
            Self.completeClipboardRequest(
                surface: surface,
                contents: contents,
                available: available,
                state: state
            )
        }

        return GHOSTTY_CLIPBOARD_READ_STARTED
    }

    /// Captures a confirmation request payload into Swift-owned values.
    static func pendingConfirmation(
        from confirm: UnsafePointer<ghostty_clipboard_confirm_s>?
    ) -> PendingClipboardConfirmation {
        guard let confirm else {
            return PendingClipboardConfirmation(contents: [], available: [])
        }

        let value = confirm.pointee

        var contents: [GhosttyClipboardRepresentation] = []
        if let base = value.contents {
            for index in 0..<Int(value.contents_len) {
                let entry = base[index]
                guard let mimePtr = entry.mime, let dataPtr = entry.data else { continue }
                contents.append(GhosttyClipboardRepresentation(
                    mime: String(cString: mimePtr),
                    data: Data(bytes: dataPtr, count: Int(entry.len))
                ))
            }
        }

        var available: [String] = []
        if let base = value.available {
            for index in 0..<Int(value.available_len) {
                guard let ptr = base[index] else { continue }
                available.append(String(cString: ptr))
            }
        }

        return PendingClipboardConfirmation(contents: contents, available: available)
    }

    /// Answers a pending clipboard read with the given representations.
    ///
    /// Everything is copied into C memory for the duration of the call because
    /// libghostty only borrows the payload.
    static func completeClipboardRequest(
        surface: ghostty_surface_t,
        contents: [GhosttyClipboardRepresentation],
        available: [String],
        state: UnsafeMutableRawPointer?,
        confirmed: Bool = false,
        remember: Bool = false
    ) {
        var allocatedStrings: [UnsafeMutablePointer<CChar>] = []
        var allocatedData: [UnsafeMutableRawPointer] = []
        defer {
            allocatedStrings.forEach { free($0) }
            allocatedData.forEach { $0.deallocate() }
        }

        var cContents: [ghostty_clipboard_content_s] = []
        for entry in contents {
            guard let mime = strdup(entry.mime) else { continue }
            allocatedStrings.append(mime)

            let buffer = UnsafeMutableRawPointer.allocate(
                byteCount: max(entry.data.count, 1),
                alignment: 1
            )
            allocatedData.append(buffer)
            entry.data.withUnsafeBytes { source in
                if let base = source.baseAddress {
                    buffer.copyMemory(from: base, byteCount: source.count)
                }
            }

            cContents.append(ghostty_clipboard_content_s(
                mime: mime,
                data: buffer.assumingMemoryBound(to: CChar.self),
                len: entry.data.count
            ))
        }

        var cAvailable: [UnsafePointer<CChar>?] = []
        for mime in available {
            guard let ptr = strdup(mime) else { continue }
            allocatedStrings.append(ptr)
            cAvailable.append(UnsafePointer(ptr))
        }

        cContents.withUnsafeBufferPointer { contentsBuffer in
            cAvailable.withUnsafeBufferPointer { availableBuffer in
                var complete = ghostty_clipboard_complete_s(
                    contents: contentsBuffer.baseAddress,
                    contents_len: contentsBuffer.count,
                    available: availableBuffer.baseAddress,
                    available_len: availableBuffer.count,
                    confirmed: confirmed,
                    remember: remember
                )
                ghostty_surface_complete_clipboard_request(surface, &complete, state)
            }
        }
    }

    /// Declines a pending clipboard read (permission denied by the user).
    static func denyClipboardRequest(surface: ghostty_surface_t, state: UnsafeMutableRawPointer?) {
        ghostty_surface_deny_clipboard_request(surface, state)
    }

    /// Builds the alert copy for a confirmation request.
    ///
    /// `confirm.name` is the credential name a Kitty clipboard client supplied;
    /// `can_remember` is only true when that client sent a password, which is the
    /// only case where "remember for this session" is meaningful.
    static func confirmationRequest(
        from confirm: UnsafePointer<ghostty_clipboard_confirm_s>?,
        kind: ghostty_clipboard_request_e,
        contents: [GhosttyClipboardRepresentation]
    ) -> GhosttyClipboardConfirmation {
        let clientName: String? = confirm.flatMap { pointer in
            guard let name = pointer.pointee.name else { return nil }
            let value = String(cString: name)
            return value.isEmpty ? nil : value
        }
        let canRemember = confirm?.pointee.can_remember ?? false

        let preview: String? = contents
            .first { GhosttyClipboard.plainTextMimeTypes.contains($0.mime) }
            .flatMap { entry in String(data: entry.data, encoding: .utf8) }
            .map(Self.clipboardPreview)

        switch kind {
        case GHOSTTY_CLIPBOARD_REQUEST_PASTE:
            var message = "This text looks like it could run a command when pasted."
            if let preview, !preview.isEmpty {
                message += "\n\n" + preview
            }
            return GhosttyClipboardConfirmation(
                title: "Paste potentially dangerous text?",
                message: message,
                allowButtonTitle: "Paste",
                canRemember: canRemember
            )

        default:
            let requester = clientName.map { "\"\($0)\"" } ?? "A program in this terminal"
            return GhosttyClipboardConfirmation(
                title: "Allow clipboard access?",
                message: "\(requester) is asking to read the contents of your clipboard.",
                allowButtonTitle: "Allow",
                canRemember: canRemember
            )
        }
    }

    /// Trims a clipboard preview to something an alert can render.
    private static func clipboardPreview(_ text: String) -> String {
        let limit = 400
        var trimmed = text.count > limit ? String(text.prefix(limit)) : text
        if text.count > limit { trimmed += "…" }
        return trimmed
    }

    /// Asks the user and reports the answer asynchronously.
    ///
    /// Runs as a sheet on the key window when there is one, so a background
    /// window can never swallow the prompt.
    func presentClipboardConfirmation(
        _ request: GhosttyClipboardConfirmation,
        completion: @escaping (_ confirmed: Bool, _ remember: Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = request.title
        alert.informativeText = request.message
        alert.alertStyle = .warning
        alert.addButton(withTitle: request.allowButtonTitle)
        alert.addButton(withTitle: "Cancel")

        var rememberButton: NSButton?
        if request.canRemember {
            let checkbox = NSButton(
                checkboxWithTitle: "Remember for this terminal",
                target: nil,
                action: nil
            )
            checkbox.state = .off
            alert.accessoryView = checkbox
            rememberButton = checkbox
        }

        let finish: (NSApplication.ModalResponse) -> Void = { response in
            completion(
                response == .alertFirstButtonReturn,
                rememberButton?.state == .on
            )
        }

        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}
