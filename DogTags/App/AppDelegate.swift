import AppKit
import DogTagsKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Made first, so it's the shared document controller.
        _ = BadgeDocumentController()
        NSApp.mainMenu = MenuBuilder.makeMainMenu()
        UserDefaults.standard.register(defaults: ["NSFullScreenMenuItemEverywhere": false])
        // The splash screen and the update check, before any badge opens.
        UpdateController.shared.start()
    }

    // MARK: Opening badges, once DogTags has opened (see UpdateController)

    func application(_ application: NSApplication, open urls: [URL]) {
        UpdateController.shared.whenLaunched(opening: urls)
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        UpdateController.shared.whenLaunchedOpenUntitled()
        return true
    }

    /// Never while macOS's installer is changing the app.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        UpdateController.shared.isInstalling ? .terminateCancel : .terminateNow
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // AppKit opens no untitled badge while the splash screen is up, so the update controller does, when this launch
        // is one that would have.
        UpdateController.shared.launchIsDefault = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? false
        #if DEBUG
        DebugLaunchOptions.runIfRequested()
        RecordsCheck.runIfRequested()
        DatabaseCheck.runIfRequested()
        DoctorCheck.runIfRequested()
        DevicesCheck.runIfRequested()
        DirectCheck.runIfRequested()
        KeysCheck.runIfRequested()
        VerifyCheck.runIfRequested()
        ChipsCheck.runIfRequested()
        PassCheck.runIfRequested()
        AboutWindowController.showIfRequested()
        AcceptableUseWindowController.showIfRequested()
        #endif
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: The DogTags menu

    @objc func showAboutWindow(_ sender: Any?) { AboutWindowController.show() }

    /// DogTags ▸ Check for Updates…: what it finds shows on the window in front.
    @objc func checkForUpdates(_ sender: Any?) {
        UpdateController.shared.checkForUpdates(in: NSApp.mainWindow ?? NSApp.keyWindow)
    }

    @objc func showSettings(_ sender: Any?) { SettingsWindowController.show() }

    // MARK: The File menu

    /// File ▸ Printer Doctor, with or without a badge open.
    @objc func showPrinterDoctor(_ sender: Any?) { PrinterDoctorWindowController.show() }

    /// File ▸ Verify Badge, with or without a badge open.
    @objc func showVerifyBadge(_ sender: Any?) { VerifyWindowController.show() }

    /// File ▸ Signing Keys, with or without a badge open.
    @objc func showSigningKeys(_ sender: Any?) { SigningKeysWindowController.show() }

    // MARK: The Help menu

    /// Help ▸ Acceptable Use, with or without a badge open.
    @objc func showAcceptableUse(_ sender: Any?) { AcceptableUseWindowController.show() }
}
