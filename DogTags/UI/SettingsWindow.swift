import AppKit
import DogTagsKit
import SwiftUI

/// DogTags ▸ Settings… (⌘,): the units DogTags measures in, and Automatic Updates. They belong to the person rather
/// than to a badge, so they're in a window of their own, open with or without a badge.
final class SettingsWindowController: NSWindowController {
    private static var shared: SettingsWindowController?

    /// Where the units are kept: each new badge window starts with them (see `EditorState.units`).
    static let unitsKey = "Units"

    /// Shows the Settings window, creating it the first time.
    static func show() {
        let controller = shared ?? SettingsWindowController()
        shared = controller
        if controller.window?.isVisible != true { controller.window?.center() }
        controller.showWindow(nil)
    }

    /// The window, if it's open.
    static var visibleWindow: NSWindow? { shared?.window?.isVisible == true ? shared?.window : nil }

    private init() {
        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ProcessInfo.processInfo.processName
        let window = SettingsWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "\(appName) Settings"
        window.isExcludedFromWindowsMenu = true
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: SettingsView(appName: appName, capability: UpdateController.shared.capability))
        host.sizingOptions = [.preferredContentSize]
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Shows every open badge in `unit`, as View ▸ Units does for one window. New windows start with it too, since the
    /// setting is kept under `unitsKey`.
    fileprivate static func showEveryBadge(in unit: LengthUnit) {
        let action = #selector(BadgeCommands.dtSetUnits(_:))
        // The sender View ▸ Units would be: a menu item that carries the unit.
        let item = NSMenuItem()
        item.representedObject = unit.rawValue
        for controller in NSApp.windows.compactMap({ $0.windowController as? BadgeWindowController }) {
            if controller.responds(to: action) {
                _ = NSApp.sendAction(action, to: controller, from: item)
            } else {
                controller.state.units = unit
            }
        }
    }
}

/// Esc and ⌘W close it, as they do any settings window.
private final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

private struct SettingsView: View {
    let appName: String
    let capability: UpdateController.Capability
    @AppStorage(SettingsWindowController.unitsKey) private var units = LengthUnit.millimeters
    @AppStorage(UpdateController.automaticUpdatesKey) private var automaticUpdates = true

    var body: some View {
        Form {
            Section {
                // Only a choice made here changes the open windows: View ▸ Units changes one window, and is kept as
                // the setting too, which this then shows.
                Picker("Units", selection: Binding(get: { units }, set: { unit in
                    units = unit
                    SettingsWindowController.showEveryBadge(in: unit)
                })) {
                    ForEach(LengthUnit.allCases, id: \.self) { unit in
                        Text(unit.title).tag(unit)
                    }
                }
            } header: {
                Text("General")
            } footer: {
                Text("Rulers, sizes and positions show in these units, in every window.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                switch capability {
                case .appStore:
                    LabeledContent("Updates") {
                        Text("The App Store keeps \(appName) up to date. When it has a new version, a banner at the top of the window says so.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case let .none(reason):
                    automaticToggle
                    Text(reason)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                case .updatesItself:
                    automaticToggle
                }
            } header: {
                Text("Updates")
            } footer: {
                Text(AboutView.version)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var automaticToggle: some View {
        Toggle(isOn: $automaticUpdates) {
            Text("Automatic Updates")
            Text("When \(appName) opens, it checks for a new version. With Automatic Updates on, it downloads the new version and installs it, then opens again. With it off, a banner at the top of the window says when a new version is available.")
        }
    }
}
