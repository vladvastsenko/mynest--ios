import SwiftUI
import UIKit

/// UIKit overlay for the scene's app windows, above presented SwiftUI/UIViewController
/// sheets as well as root content. A redaction view never receives interaction.
struct NestWindowSnapshotCover: UIViewRepresentable {
    func makeUIView(context: Context) -> SnapshotAnchor { SnapshotAnchor() }
    func updateUIView(_ uiView: SnapshotAnchor, context: Context) {}
    static func dismantleUIView(_ uiView: SnapshotAnchor, coordinator: ()) { uiView.disconnect() }
}

@MainActor
final class SnapshotAnchor: UIView {
    private weak var observedScene: UIWindowScene?
    private var covers: [ObjectIdentifier: UIView] = [:]

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scene = window?.windowScene
        guard scene !== observedScene else { return }
        disconnect()
        guard let scene else { return }
        observedScene = scene
        let events = NotificationCenter.default
        events.addObserver(self, selector: #selector(sceneWillHide(_:)), name: UIScene.willDeactivateNotification, object: scene)
        events.addObserver(self, selector: #selector(sceneWillHide(_:)), name: UIScene.didEnterBackgroundNotification, object: scene)
        events.addObserver(self, selector: #selector(sceneDidActivate(_:)), name: UIScene.didActivateNotification, object: scene)
        events.addObserver(self, selector: #selector(sceneDidDisconnect(_:)), name: UIScene.didDisconnectNotification, object: scene)
        if scene.activationState != .foregroundActive { conceal() }
    }

    @objc private func sceneWillHide(_ notification: Notification) { conceal() }
    @objc private func sceneDidActivate(_ notification: Notification) { reveal() }
    @objc private func sceneDidDisconnect(_ notification: Notification) { disconnect() }

    private func conceal() {
        guard let scene = observedScene else { return }
        for window in scene.windows where !window.isHidden {
            let identity = ObjectIdentifier(window)
            let cover = covers[identity] ?? Self.makeCover()
            cover.frame = window.bounds
            if cover.superview !== window { window.addSubview(cover) }
            window.bringSubviewToFront(cover)
            covers[identity] = cover
        }
    }

    private func reveal() {
        covers.values.forEach { $0.removeFromSuperview() }
        covers.removeAll()
    }

    func disconnect() {
        NotificationCenter.default.removeObserver(self)
        observedScene = nil
        reveal()
    }

    private static func makeCover() -> UIView {
        let view = UIView()
        view.backgroundColor = .systemBackground
        view.isOpaque = true
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return view
    }
}
