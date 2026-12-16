import SwiftUI
import UIKit

enum NestForegroundShieldPolicy {
    enum Action: Equatable { case redact, drainPresentations, reveal }

    static func action(
        uiSceneActive: Bool, swiftUISceneActive: Bool, awaitingLockUnmount: Bool,
        protectedContentMounted: Bool, presentationsDrained: Bool
    ) -> Action {
        guard uiSceneActive, swiftUISceneActive, !awaitingLockUnmount else { return .redact }
        if !protectedContentMounted, !presentationsDrained { return .drainPresentations }
        return .reveal
    }
}

struct NestWindowSnapshotCover: UIViewRepresentable {
    let swiftUISceneActive: Bool
    let lockEnabled: Bool
    let protectedContentMounted: Bool
    let onBackground: @MainActor () -> Void

    func makeUIView(context: Context) -> SnapshotAnchor { SnapshotAnchor() }

    func updateUIView(_ uiView: SnapshotAnchor, context: Context) {
        uiView.configure(
            swiftUISceneActive: swiftUISceneActive, lockEnabled: lockEnabled,
            protectedContentMounted: protectedContentMounted, onBackground: onBackground
        )
    }

    static func dismantleUIView(_ uiView: SnapshotAnchor, coordinator: ()) { uiView.disconnect() }
}

@MainActor
final class SnapshotAnchor: UIView {
    private weak var observedScene: UIWindowScene?
    private var covers: [ObjectIdentifier: UIView] = [:]
    private var swiftUISceneActive = false
    private var deactivating = true
    private var lockEnabled = false
    private var protectedContentMounted = false
    private var awaitingLockUnmount = false
    private var presentationsDrained = false
    private var drainScheduled = false
    private var generation = 0
    private var onBackground: (@MainActor () -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scene = window?.windowScene
        guard scene !== observedScene else { return }
        disconnect()
        guard let scene else { return }
        observedScene = scene
        deactivating = scene.activationState != .foregroundActive
        let events = NotificationCenter.default
        events.addObserver(self, selector: #selector(sceneWillDeactivate(_:)), name: UIScene.willDeactivateNotification, object: scene)
        events.addObserver(self, selector: #selector(sceneDidEnterBackground(_:)), name: UIScene.didEnterBackgroundNotification, object: scene)
        events.addObserver(self, selector: #selector(sceneDidActivate(_:)), name: UIScene.didActivateNotification, object: scene)
        events.addObserver(self, selector: #selector(sceneDidDisconnect(_:)), name: UIScene.didDisconnectNotification, object: scene)
        reconcile()
    }

    func configure(
        swiftUISceneActive: Bool, lockEnabled: Bool, protectedContentMounted: Bool,
        onBackground: @escaping @MainActor () -> Void
    ) {
        self.swiftUISceneActive = swiftUISceneActive
        self.lockEnabled = lockEnabled
        if self.protectedContentMounted != protectedContentMounted {
            invalidatingDrain()
            self.protectedContentMounted = protectedContentMounted
        }
        self.onBackground = onBackground
        if !protectedContentMounted || !lockEnabled { awaitingLockUnmount = false }
        reconcile()
    }

    @objc private func sceneWillDeactivate(_ notification: Notification) {
        deactivating = true
        conceal()
    }

    @objc private func sceneDidEnterBackground(_ notification: Notification) {
        deactivating = true
        conceal()
        if lockEnabled {
            // Foreground UIKit notifications can precede the SwiftUI view diff.
            awaitingLockUnmount = protectedContentMounted
            invalidatingDrain()
            onBackground?()
        }
    }

    @objc private func sceneDidActivate(_ notification: Notification) {
        deactivating = false
        reconcile()
    }
    @objc private func sceneDidDisconnect(_ notification: Notification) { disconnect() }

    private func invalidatingDrain() {
        generation &+= 1
        presentationsDrained = false
        drainScheduled = false
    }

    private func reconcile() {
        guard let scene = observedScene else { return }
        let action = NestForegroundShieldPolicy.action(
            uiSceneActive: scene.activationState == .foregroundActive && !deactivating,
            swiftUISceneActive: swiftUISceneActive,
            awaitingLockUnmount: awaitingLockUnmount,
            protectedContentMounted: protectedContentMounted,
            presentationsDrained: presentationsDrained
        )
        switch action {
        case .redact: conceal()
        case .drainPresentations: conceal(); scheduleDrain()
        case .reveal: reveal()
        }
    }

    private func scheduleDrain() {
        guard !drainScheduled else { return }
        drainScheduled = true
        let ticket = generation
        // Run after the SwiftUI update has removed the protected hierarchy.
        DispatchQueue.main.async { [weak self] in self?.drainPresentations(ticket: ticket) }
    }

    private func drainPresentations(ticket: Int) {
        guard ticket == generation else { return }
        guard let scene = observedScene, scene.activationState == .foregroundActive,
              swiftUISceneActive, !deactivating, !protectedContentMounted, !awaitingLockUnmount else {
            drainScheduled = false
            return
        }
        let presenters = scene.windows.filter { !$0.isHidden }
            .compactMap(\.rootViewController).filter { $0.presentedViewController != nil }
        guard !presenters.isEmpty else {
            presentationsDrained = true
            drainScheduled = false
            reconcile()
            return
        }
        for presenter in presenters where presenter.presentedViewController?.isBeingDismissed != true {
            presenter.dismiss(animated: false)
        }
        // Keep the shield until the scene confirms the presentations have been removed.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) { [weak self] in
            self?.drainPresentations(ticket: ticket)
        }
    }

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
        deactivating = true
        awaitingLockUnmount = false
        invalidatingDrain()
        reveal()
    }

    private static func makeCover() -> UIView {
        let view = UIView()
        view.backgroundColor = .systemBackground
        view.isOpaque = true
        // Eat input only during redaction; remove the view once safe to reveal.
        view.isUserInteractionEnabled = true
        view.isAccessibilityElement = true
        view.accessibilityLabel = "MyNest"
        view.accessibilityViewIsModal = true
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return view
    }
}
