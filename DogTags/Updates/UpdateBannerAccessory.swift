import AppKit
import Observation
import PuggleUpdate
import SwiftUI

/// Puts the update banner under the toolbar of every badge's window while there's a newer version to offer, and takes
/// it away once it's dismissed or an update is underway. The banner is a title bar accessory, so the window's own
/// layout stays as it is: what's under the toolbar moves down to make room for it, and back up after.
enum UpdateBannerPlacement {
    private static var banner: UpdateBanner?
    nonisolated(unsafe) private static var observers: [NSObjectProtocol] = []

    /// Starts following `banner`, and the badge windows as they open.
    static func start(_ banner: UpdateBanner) {
        guard self.banner == nil else { return }
        self.banner = banner
        // A badge window that opens while there's a version to offer gets the banner too.
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeMainNotification, NSWindow.didChangeOcclusionStateNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { notification in
                let window = notification.object as? NSWindow
                MainActor.assumeIsolated {
                    if let window { place(in: window) }
                }
            })
        }
        follow()
    }

    /// Brings every badge window into line with the banner, and keeps watching it.
    private static func follow() {
        guard let banner else { return }
        withObservationTracking {
            _ = banner.visibleUpdate
        } onChange: {
            DispatchQueue.main.async { follow() }
        }
        for window in NSApp.windows { place(in: window) }
    }

    /// Adds the banner to `window`, if it's a badge's, while there's a version to offer, and removes it otherwise.
    private static func place(in window: NSWindow) {
        guard let banner, window.windowController is BadgeWindowController else { return }
        let index = window.titlebarAccessoryViewControllers.firstIndex { $0 is UpdateBannerAccessory }
        if banner.visibleUpdate != nil {
            if index == nil { window.addTitlebarAccessoryViewController(UpdateBannerAccessory(banner: banner)) }
        } else if let index {
            window.removeTitlebarAccessoryViewController(at: index)
        }
    }
}

/// The banner as a strip under a badge window's toolbar, one line high. It stays in full screen, too.
private final class UpdateBannerAccessory: NSTitlebarAccessoryViewController {
    private static let height: CGFloat = 36
    private let banner: UpdateBanner

    init(banner: UpdateBanner) {
        self.banner = banner
        super.init(nibName: nil, bundle: nil)
        layoutAttribute = .bottom
        automaticallyAdjustsSize = false
        fullScreenMinHeight = Self.height
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let host = NSHostingView(rootView: UpdateBannerView(banner: banner))
        // The strip gives the banner its size, rather than the banner the strip.
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: 640, height: Self.height)
        view = host
    }
}

/// What the banner says when there's a newer version: Click Here installs it (or, for a copy from the App Store, opens
/// its page there), and Dismiss hides it until DogTags next opens. It follows Light and Dark Mode, as the window does.
private struct UpdateBannerView: View {
    let banner: UpdateBanner

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ProcessInfo.processInfo.processName
    }

    var body: some View {
        if let update = banner.visibleUpdate {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(Color.accentColor)
                    .padding(.trailing, 4)
                    .accessibilityHidden(true)
                // The whole sentence when there's room for it, a shorter one when the window is narrow.
                ViewThatFits(in: .horizontal) {
                    message(update, saying: update.isFromAppStore
                            ? "A new version of \(appName) (\(update.version.description)) is available on the App Store."
                            : "A new version of \(appName) (\(update.version.description)) is available.")
                    message(update, saying: update.isFromAppStore
                            ? "\(appName) \(update.version.description) is on the App Store."
                            : "\(appName) \(update.version.description) is available.")
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                Button("Dismiss") { banner.isDismissed = true }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .fixedSize()
            }
            .font(.system(size: 12.5))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A fill of its own, so it's noticed whether or not the window is in front.
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor.opacity(0.14)))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
    }

    /// The sentence, then Click Here and "to update.", which keep their size: when even the shorter sentence doesn't
    /// fit, it's the sentence that's cut short.
    private func message(_ update: AvailableUpdate, saying words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(words)
                .foregroundStyle(.primary)
            Button("Click Here") { UpdateController.shared.installFromBanner() }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .help(update.isFromAppStore ? "Open \(appName) in the App Store" : "Download and install version \(update.version.description)")
                .fixedSize()
            Text("to update.")
                .foregroundStyle(.primary)
                .fixedSize()
        }
    }
}
