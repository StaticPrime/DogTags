import AppKit
import SwiftUI

/// Help ▸ Acceptable Use: what DogTags is for, and what it isn't. A statement, not a condition: the license is the only one of those.
/// The README says the same.
final class AcceptableUseWindowController: NSWindowController {
    private static var shared: AcceptableUseWindowController?

    /// Shows the window, creating it the first time.
    static func show() {
        let controller = shared ?? AcceptableUseWindowController()
        shared = controller
        if controller.window?.isVisible != true { controller.window?.center() }
        controller.showWindow(nil)
    }

    private init() {
        let window = AcceptableUseWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "Acceptable Use"
        window.isExcludedFromWindowsMenu = true
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: AcceptableUseView())
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    #if DEBUG
    /// `-DTShowAcceptableUse YES` opens it in front of the badge's window, so `-DTSnapshot` pictures it.
    static func showIfRequested() {
        guard UserDefaults.standard.bool(forKey: "DTShowAcceptableUse") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { show() }
    }
    #endif
}

/// Esc closes it.
private final class AcceptableUseWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

struct AcceptableUseView: View {
    static let points: [(title: String, text: String)] = [
        ("Make badges you have the right to make.",
         "For your own workplace, school, club or event, or for one that asked you to."),
        ("Don’t make government IDs, or anything that could pass for one.",
         "That’s passports, driver’s licenses, national identity cards, and police or military identification. Making or having false identification is a crime in most places. DogTags has no templates, seals or emblems for it, and won’t."),
        ("Don’t pass yourself off as someone else.",
         "Don’t use the name, logo or badge of an organization that hasn’t agreed to it."),
        ("Look after people’s details.",
         "A badge file holds the names, photos and numbers of real people. Keep only what the badge needs, and be careful where you send the file.")
    ]

    static let ending = """
    Security patterns, microtext and signed codes make your own badges harder to copy. They don’t make a badge official.

    This is what we ask of the people who use DogTags. It adds nothing to the license, the GNU General Public License, version 3.
    """

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("DogTags is for making your own badges.")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            ForEach(Self.points, id: \.title) { point in
                VStack(alignment: .leading, spacing: 2) {
                    Text(point.title).fontWeight(.semibold)
                    Text(point.text).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            Divider()
            Text(Self.ending)
                .foregroundStyle(.secondary)
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 460)
    }
}
