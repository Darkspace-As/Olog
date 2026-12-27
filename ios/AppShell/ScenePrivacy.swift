import SwiftUI
import UIKit

/// The app-switcher snapshot is taken per scene. Place the cover above the
/// hosting view so that sheets presented in that window are covered as well.
@MainActor struct ScenePrivacy: UIViewRepresentable {
    static let preference = "onelog.privacy.hideInSwitcher"
    @AppStorage(ScenePrivacy.preference) private var enabled = true

    func makeUIView(context: Context) -> Probe { Probe(frame: .zero) }
    func updateUIView(_ uiView: Probe, context: Context) { uiView.configure(enabled) }
    static func dismantleUIView(_ uiView: Probe, coordinator: ()) { uiView.detach() }

    final class Probe: UIView {
        private let shield = Shield()

        private var enabled = UserDefaults.standard.object(forKey: ScenePrivacy.preference) as? Bool ?? true

        func configure(_ value: Bool) {
            enabled = value
            if !value { shield.hide() }
            else if let scene = window?.windowScene, scene.activationState != .foregroundActive { conceal(nil) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
            guard let scene = window?.windowScene else { return }
            let center = NotificationCenter.default
            for name in [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification] {
                center.addObserver(self, selector: #selector(conceal(_:)), name: name, object: scene)
            }
            center.addObserver(self, selector: #selector(reveal(_:)),
                               name: UIScene.didActivateNotification, object: scene)
            // A SwiftUI remount can occur after willDeactivate has fired.
            if scene.activationState != .foregroundActive { conceal(nil) }
        }

        func detach() {
            for name in [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification,
                         UIScene.didActivateNotification] {
                NotificationCenter.default.removeObserver(self, name: name, object: nil)
            }
            shield.hide()
        }

        @objc private func conceal(_ notification: Notification?) {
            if enabled, let window { shield.show(on: window) }
        }

        @objc private func reveal(_ notification: Notification) { shield.hide() }
    }

    @MainActor final class Shield {
        private weak var cover: UIView?

        func show(on window: UIWindow) {
            if let cover, cover.superview === window {
                window.bringSubviewToFront(cover)
                return
            }
            hide()
            let view = UIView(frame: window.bounds)
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.backgroundColor = UIColor(red: 0.09, green: 0.16, blue: 0.29, alpha: 1)
            view.isOpaque = true
            view.isAccessibilityElement = true
            view.accessibilityViewIsModal = true
            view.accessibilityLabel = "OneLog，内容已隐藏"
            view.accessibilityIdentifier = "shell.scene.privacy"
            let brand = UILabel()
            brand.text = "OneLog"
            brand.textColor = .white
            brand.font = .preferredFont(forTextStyle: .title2)
            brand.adjustsFontForContentSizeCategory = true
            brand.textAlignment = .center
            brand.frame = view.bounds
            brand.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(brand)
            window.addSubview(view)
            cover = view
        }

        func hide() {
            cover?.removeFromSuperview()
            cover = nil
        }
    }
}
