import AppKit

/// Showing an error on the Mac. What is said and logged is in Core/Errors.swift.
extension ErrorReporter {
    static func show(_ e: AppError) { present(e, title: e.code.summary) }

    /// Shows the error with its code. `actions` become extra buttons; returns
    /// the index of the action picked, or nil.
    @discardableResult
    static func present(_ e: AppError, title: String, actions: [String] = []) -> Int? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        let lead = title == e.code.summary ? "" : e.code.summary + "\n\n"
        alert.informativeText = "\(lead)\(e.details.isEmpty ? "" : e.details + "\n\n")\(e.code.hint)\n\nError code: \(e.code.rawValue)"
        alert.addButton(withTitle: "OK")
        for a in actions { alert.addButton(withTitle: a) }
        alert.addButton(withTitle: "Copy Error Details")
        alert.addButton(withTitle: "Open Error List")
        alert.layout()
        alert.window.contentView?.toolTip = hover
        addTooltips(alert.window.contentView)
        let r = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        if r == actions.count + 1 {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(details(e), forType: .string)
        } else if r == actions.count + 2 {
            if let url = URL(string: listPage) { NSWorkspace.shared.open(url) }
        } else if r >= 1 && r <= actions.count {
            return r - 1
        }
        return nil
    }

    private static func addTooltips(_ view: NSView?) {
        guard let view else { return }
        if view is NSTextField { view.toolTip = hover }
        view.subviews.forEach(addTooltips)
    }
}
