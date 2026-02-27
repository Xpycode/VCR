import SwiftUI

/// Custom NSView subclass that applies an autosave name to the nearest NSSplitView
/// once the view is fully installed in the window hierarchy.
private final class SplitViewAutosaveView: NSView {
    let autosaveName: String
    private var didApply = false

    init(autosaveName: String) {
        self.autosaveName = autosaveName
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !didApply else { return }

        var current = superview
        while let view = current {
            if let splitView = view as? NSSplitView {
                splitView.autosaveName = autosaveName
                didApply = true
                return
            }
            current = view.superview
        }
    }
}

/// NSViewRepresentable wrapper that embeds the autosave helper view.
private struct SplitViewAutosaveHelper: NSViewRepresentable {
    let autosaveName: String

    func makeNSView(context: Context) -> NSView {
        SplitViewAutosaveView(autosaveName: autosaveName)
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension View {
    /// Enables divider position autosaving for a SwiftUI `HSplitView` or `VSplitView`.
    ///
    /// Embeds a helper `NSView` that traverses up the view hierarchy to find the
    /// parent `NSSplitView` and sets its `autosaveName` property.
    func autosaveSplitView(named name: String) -> some View {
        self.background(SplitViewAutosaveHelper(autosaveName: name))
    }
}
