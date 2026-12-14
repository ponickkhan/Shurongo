import AppKit
import WebKit

// A session owns one persistent renderer. SwiftUI can keep an outgoing split
// alive while mounting the expanded pane, so each placement needs its own view.
@MainActor final class TerminalMount: NSView {
    private weak var session: Session?
    private weak var search: SessionSearch?
    private var attachment = 0
    private var pending = false

    init(session: Session, search: SessionSearch?) {
        self.session = session
        self.search = search
        let web = session.web
        super.init(frame: web.bounds)
        web.removeFromSuperview()
        web.translatesAutoresizingMaskIntoConstraints = true
        web.autoresizingMask = [.width, .height]
        web.frame = bounds
        addSubview(web)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        attachment += 1
        pending = window != nil
        restoreWhenReady()
    }
    override func layout() {
        super.layout()
        restoreWhenReady()
    }
    private func restoreWhenReady() {
        guard pending, bounds.width > 0, bounds.height > 0 else { return }
        pending = false
        let token = attachment
        DispatchQueue.main.async { [weak self] in
            guard let self, token == self.attachment, let window = self.window,
                  let session = self.session, session.web.superview === self,
                  session.web.window === window, window.attachedSheet == nil,
                  let search = self.search, search.shouldFocus(session) else { return }
            search.focus(session)
        }
    }
}
