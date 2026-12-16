import UIKit

final class AppDelegate: UIResponder, UIApplicationDelegate, UITabBarControllerDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        Glass.install(on: window)
        let tabs = UITabBarController()
        tabs.delegate = self
        let pages: [(UIViewController, String, String)] = [
            (CatalogController(system: false), "tab_apps", "square.grid.2x2"),
            (CatalogController(system: true), "tab_system", "shippingbox"),
            (ExportsController(), "tab_exports", "folder"),
            (SettingsController(), "tab_settings", "gearshape")]
        tabs.viewControllers = pages.map { controller, key, symbol in
            let navigation = UINavigationController(rootViewController: controller)
            navigation.tabBarItem = UITabBarItem(title: L(key), image: UIImage(systemName: symbol), selectedImage: UIImage(systemName: symbol + ".fill") ?? UIImage(systemName: symbol))
            return navigation
        }
        window.rootViewController = tabs; window.makeKeyAndVisible(); self.window = window
        return true
    }
    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        Feedback.selection(); return true
    }
}
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
