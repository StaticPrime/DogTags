import AppKit
import SwiftUI

/// DogTags ▸ About DogTags: the logo, the version and the copyright line from the app's Info.plist.
final class AboutWindowController: NSWindowController {
    private static var shared: AboutWindowController?

    /// Shows the About window, creating it the first time.
    static func show() {
        let controller = shared ?? AboutWindowController()
        shared = controller
        if controller.window?.isVisible != true { controller.window?.center() }
        controller.showWindow(nil)
    }

    private init() {
        let window = AboutWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                                 backing: .buffered, defer: true)
        window.title = "About DogTags"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isExcludedFromWindowsMenu = true
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        // It stays light in Dark Mode, so the logo looks the way it was drawn.
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingController(rootView: AboutView())
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    #if DEBUG
    /// `-DTShowAbout YES` opens the About window once DogTags has opened, in front of the badge's window, so
    /// `-DTSnapshot` pictures it.
    static func showIfRequested() {
        guard UserDefaults.standard.bool(forKey: "DTShowAbout") else { return }
        UpdateController.shared.whenLaunched {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { show() }
        }
    }
    #endif
}

/// Esc closes the window, as it does the standard About panel.
private final class AboutWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

struct AboutView: View {
    /// "Version 1.0.0 (1)", as the standard About panel writes it.
    static var version: String {
        let marketing = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return build.isEmpty || build == marketing ? "Version \(marketing)" : "Version \(marketing) (\(build))"
    }

    /// The copyright line, one sentence per line.
    static var copyright: String {
        (Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "")
            .replacingOccurrences(of: ". ", with: ".\n")
    }

    /// The logo the About window and the splash screen show: AboutLogo from the asset catalog (240 pt, with a 2x
    /// version), or the app's icon if it's ever missing.
    static var logo: NSImage {
        NSImage(named: "AboutLogo") ?? NSApp.applicationIconImage
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: Self.logo)
                .resizable()
                .interpolation(.high)
                .frame(width: 240, height: 240)
                .accessibilityLabel("DogTags")
            Text(Self.version)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.top, 10)
            Text(Self.copyright)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .padding(.top, 8)
        }
        .padding(EdgeInsets(top: 0, leading: 30, bottom: 24, trailing: 30))
        .fixedSize()
    }
}
