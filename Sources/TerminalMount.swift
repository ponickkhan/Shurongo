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
        super.init(frame:NSRect(x:0,y:0,width:900,height:600))
        #if canImport(SwiftTerm)
        if let native=session.native {
            wantsLayer=true
            layer?.backgroundColor=native.nativeBackgroundColor.cgColor
        }
        #endif
    }
    // Split views also create offscreen copies to measure their children.
    // Only a placement attached to a real window may take the live renderer.
    private func mountIfReady() {
        guard window != nil, let session,
              bounds.width > 26, bounds.height > 10,
              bounds.width < 100_000, bounds.height < 100_000 else { return }
        let surface=session.surface
        if surface.superview !== self {
            guard pending else { return }
            surface.removeFromSuperview()
            surface.translatesAutoresizingMaskIntoConstraints=true
            surface.autoresizingMask=[]
            addSubview(surface)
        }
        var rect=bounds
        #if canImport(SwiftTerm)
        // Match Terminal/index.html. The 1 pt pane edge puts the first
        // column at the same 14 pt inset as the handle above it.
        if session.native != nil { rect=rect.insetBy(dx:13,dy:5) }
        #endif
        if surface.frame != rect { surface.frame=rect }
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
        mountIfReady()
        guard pending, session?.surface.superview === self else { return }
        pending = false
        let token = attachment
        // A click or keyboard action in the meantime overrides restoration.
        let responder = window?.firstResponder
        DispatchQueue.main.async { [weak self] in
            guard let self, token == self.attachment, let window = self.window,
                  window.firstResponder === responder || window.firstResponder === window,
                  let session = self.session, session.surface.superview === self,
                  session.surface.window === window, window.attachedSheet == nil,
                  let search = self.search, search.shouldFocus(session) else { return }
            search.focus(session)
        }
    }
}
