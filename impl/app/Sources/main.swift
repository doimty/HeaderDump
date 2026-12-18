import UIKit

final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        Glass.install(on: window)
        let tabs = UITabBarController()
        let pages: [(UIViewController, String, String)] = [
            (CatalogController(system: false), "tab_apps", "square.grid.2x2"),
            (CatalogController(system: true), "tab_system", "shippingbox"),
            (ExportsController(), "tab_exports", "folder"),
            (SettingsController(), "tab_settings", "gearshape")]
        tabs.viewControllers = pages.map { controller, key, symbol in
            let navigation = UINavigationController(rootViewController: controller)
            navigation.additionalSafeAreaInsets.bottom = GlassTabBar.contentClearance
            navigation.tabBarItem = UITabBarItem(title: L(key), image: UIImage(systemName: symbol), selectedImage: UIImage(systemName: symbol + ".fill") ?? UIImage(systemName: symbol))
            return navigation
        }
        tabs.tabBar.isHidden = true
        let glassTabBar = GlassTabBar(items: pages.map { (title: L($0.1), symbol: $0.2) })
        glassTabBar.translatesAutoresizingMaskIntoConstraints = false
        glassTabBar.onSelectionChanged = { [weak tabs] index in tabs?.selectedIndex = index }
        tabs.view.addSubview(glassTabBar)
        NSLayoutConstraint.activate([
            glassTabBar.leadingAnchor.constraint(equalTo: tabs.view.leadingAnchor, constant: 16),
            glassTabBar.trailingAnchor.constraint(equalTo: tabs.view.trailingAnchor, constant: -16),
            glassTabBar.heightAnchor.constraint(equalToConstant: GlassTabBar.barHeight),
            glassTabBar.bottomAnchor.constraint(equalTo: tabs.view.safeAreaLayoutGuide.bottomAnchor, constant: -4)
        ])
        window.rootViewController = tabs; window.makeKeyAndVisible(); self.window = window
        return true
    }
}
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
