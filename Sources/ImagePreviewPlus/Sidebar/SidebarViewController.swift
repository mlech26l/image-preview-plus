import AppKit
import ImagePreviewPlusCore

final class SidebarViewController: NSViewController {
    enum Tab: Int {
        case info = 0
        case browser = 1
    }

    private static let selectedTabDefaultsKey = "SidebarSelectedTab"

    let infoVC = InfoTabViewController()
    let browserVC: BrowserTabViewController

    private let backgroundView = NSVisualEffectView()
    private let tabControl = NSSegmentedControl(labels: ["Info", "Browser"], trackingMode: .selectOne, target: nil, action: nil)
    private let contentContainer = NSView()
    private var currentTab: Tab = .info

    init(thumbnailCache: ImageCache) {
        self.browserVC = BrowserTabViewController(thumbnailCache: thumbnailCache)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        backgroundView.material = .sidebar
        backgroundView.blendingMode = .withinWindow
        backgroundView.state = .followsWindowActiveState
        self.view = backgroundView

        tabControl.segmentStyle = .rounded
        tabControl.target = self
        tabControl.action = #selector(handleTabChanged)
        tabControl.translatesAutoresizingMaskIntoConstraints = false

        let headerSep = NSBox()
        headerSep.boxType = .separator
        headerSep.translatesAutoresizingMaskIntoConstraints = false

        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        backgroundView.addSubview(tabControl)
        backgroundView.addSubview(headerSep)
        backgroundView.addSubview(contentContainer)

        NSLayoutConstraint.activate([
            tabControl.topAnchor.constraint(equalTo: backgroundView.topAnchor, constant: 10),
            tabControl.leadingAnchor.constraint(equalTo: backgroundView.leadingAnchor, constant: 12),
            tabControl.trailingAnchor.constraint(equalTo: backgroundView.trailingAnchor, constant: -12),

            headerSep.topAnchor.constraint(equalTo: tabControl.bottomAnchor, constant: 10),
            headerSep.leadingAnchor.constraint(equalTo: backgroundView.leadingAnchor),
            headerSep.trailingAnchor.constraint(equalTo: backgroundView.trailingAnchor),

            contentContainer.topAnchor.constraint(equalTo: headerSep.bottomAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: backgroundView.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: backgroundView.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: backgroundView.trailingAnchor)
        ])

        addChild(infoVC)
        addChild(browserVC)

        for vc in [infoVC, browserVC] as [NSViewController] {
            vc.view.translatesAutoresizingMaskIntoConstraints = false
            contentContainer.addSubview(vc.view)
            NSLayoutConstraint.activate([
                vc.view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                vc.view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
                vc.view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                vc.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
            ])
        }

        let savedRaw = UserDefaults.standard.integer(forKey: Self.selectedTabDefaultsKey)
        let initialTab = Tab(rawValue: savedRaw) ?? .info
        selectTab(initialTab, persist: false)
    }

    func selectTab(_ tab: Tab, persist: Bool = true) {
        currentTab = tab
        tabControl.selectedSegment = tab.rawValue
        infoVC.view.isHidden = (tab != .info)
        browserVC.view.isHidden = (tab != .browser)
        if persist {
            UserDefaults.standard.set(tab.rawValue, forKey: Self.selectedTabDefaultsKey)
        }
    }

    @objc private func handleTabChanged() {
        let tab = Tab(rawValue: tabControl.selectedSegment) ?? .info
        selectTab(tab, persist: true)
    }
}
