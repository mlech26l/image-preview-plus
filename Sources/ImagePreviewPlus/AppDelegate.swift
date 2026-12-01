import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?
    private var pendingOpenURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        let controller = MainWindowController()
        mainWindowController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Check URLs passed via Finder before finishLaunching
        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs.removeAll()
            controller.open(urls: urls)
            return
        }

        // Check command-line file/folder argument (e.g. launching from terminal)
        let args = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-") }
        if let firstArg = args.first {
            let url = URL(fileURLWithPath: firstArg)
            if FileManager.default.fileExists(atPath: url.path) {
                controller.open(urls: [url])
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        if let controller = mainWindowController {
            controller.showWindow(nil)
            controller.open(urls: urls)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            pendingOpenURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindowController?.showWindow(nil)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        mainWindowController?.flushAllRotationsSync()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // MARK: - Menu Bar

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Image Preview Plus", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Image Preview Plus", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Image Preview Plus", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        let openItem = fileMenu.addItem(withTitle: "Open…", action: #selector(openDocument(_:)), keyEquivalent: "o")
        openItem.target = self
        fileMenu.addItem(.separator())
        let moveSelected = fileMenu.addItem(withTitle: "Move Starred to \"Selected\"", action: #selector(MainWindowController.moveStarredToSelectedAction(_:)), keyEquivalent: "")
        moveSelected.target = nil
        let moveTo = fileMenu.addItem(withTitle: "Move Starred to…", action: #selector(MainWindowController.moveStarredToFolderAction(_:)), keyEquivalent: "")
        moveTo.target = nil
        let copyTo = fileMenu.addItem(withTitle: "Copy Starred to…", action: #selector(MainWindowController.copyStarredToFolderAction(_:)), keyEquivalent: "")
        copyTo.target = nil
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit Menu
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Image Menu
        let imageMenuItem = NSMenuItem()
        let imageMenu = NSMenu(title: "Image")
        imageMenu.addItem(withTitle: "Rotate Left", action: #selector(MainWindowController.rotateLeft(_:)), keyEquivalent: "l")
        imageMenu.addItem(withTitle: "Rotate Right", action: #selector(MainWindowController.rotateRight(_:)), keyEquivalent: "r")
        imageMenu.addItem(.separator())
        let cropMenuItem = imageMenu.addItem(withTitle: "Crop", action: #selector(MainWindowController.toggleCropMode(_:)), keyEquivalent: "c")
        cropMenuItem.keyEquivalentModifierMask = []
        let starMenuItem = imageMenu.addItem(withTitle: "Star / Unstar", action: #selector(MainWindowController.toggleStar(_:)), keyEquivalent: "s")
        starMenuItem.keyEquivalentModifierMask = []
        imageMenuItem.submenu = imageMenu
        mainMenu.addItem(imageMenuItem)

        // View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Zoom In", action: #selector(MainWindowController.zoomInAction(_:)), keyEquivalent: "+")
        viewMenu.addItem(withTitle: "Zoom Out", action: #selector(MainWindowController.zoomOutAction(_:)), keyEquivalent: "-")
        viewMenu.addItem(withTitle: "Fit to Window", action: #selector(MainWindowController.zoomToFitAction(_:)), keyEquivalent: "0")
        viewMenu.addItem(withTitle: "Actual Size (100%)", action: #selector(MainWindowController.zoomToActualSizeAction(_:)), keyEquivalent: "1")
        viewMenu.addItem(.separator())
        let sidebarItem = viewMenu.addItem(withTitle: "Toggle Sidebar", action: #selector(MainWindowController.toggleSidebar(_:)), keyEquivalent: "s")
        sidebarItem.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(.separator())
        let fullScreen = viewMenu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.control, .command]
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @objc private func openDocument(_ sender: Any?) {
        mainWindowController?.showOpenPanel()
    }
}
