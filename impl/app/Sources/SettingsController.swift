import UIKit

final class SettingsController: HouseTableController {
    override func viewDidLoad() { super.viewDidLoad(); title = L("tab_settings") }
    override func numberOfSections(in tableView: UITableView) -> Int { 4 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { section == 0 ? 2 : 1 }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        [L("default_mode"), L("output_directory"), L("cli_usage"), L("about")][section]
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 1 { return L("output_help") }
        if section == 3 { return L("about_footer") }
        return nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            let mode = DumpMode.allCases[indexPath.row]
            let cell = row(title: mode.title, symbol: mode == .runtime ? "bolt" : "doc.text.magnifyingglass", disclosure: false)
            markSelected(mode == Preferences.mode, on: cell); return cell
        }
        if indexPath.section == 1 { return row(title: L("output_directory"), detail: Preferences.outputRoot, symbol: "folder") }
        if indexPath.section == 2 { return row(title: L("cli_usage"), detail: Paths.tool, symbol: "terminal") }
        return row(title: "HeaderDump", detail: "0.1.0 · Doimty", image: UIImage(named: "AppIcon60x60"), disclosure: false)
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 { Preferences.mode = DumpMode.allCases[indexPath.row]; tableView.reloadData() }
        if indexPath.section == 1 { editOutput() }
        if indexPath.section == 2 { navigationController?.pushViewController(CLIUsageController(), animated: true) }
    }
    private func editOutput() {
        let alert = UIAlertController(title: L("output_directory"), message: L("output_help"), preferredStyle: .alert)
        alert.addTextField { field in
            field.text = Preferences.outputRoot; field.placeholder = Preferences.defaultRoot
            field.autocapitalizationType = .none; field.autocorrectionType = .no; field.clearButtonMode = .whileEditing
            field.font = Theme.font()
        }
        alert.addAction(UIAlertAction(title: L("cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: L("save"), style: .default) { [weak self, weak alert] _ in
            let value = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let normalized = (value as NSString).standardizingPath
            let hasProtocolControl = value.unicodeScalars.contains {
                $0.value < 32 || $0.value == 127 || $0.value == 0x2028 || $0.value == 0x2029
            }
            guard value.hasPrefix("/"), !hasProtocolControl, normalized != "/", normalized != "/var", normalized != "/var/mobile" else {
                self?.showError(HDError(L("invalid_output"))); return
            }
            Preferences.outputRoot = normalized; self?.tableView.reloadData()
        })
        present(alert, animated: true)
    }
}

final class CLIUsageController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad(); title = L("cli_usage"); navigationItem.largeTitleDisplayMode = .never; view.backgroundColor = Glass.base
        let text = UITextView(); text.backgroundColor = Glass.panel; text.textColor = Glass.text
        text.font = Theme.font(); text.adjustsFontForContentSizeCategory = true; text.isEditable = false
        text.textContainerInset = UIEdgeInsets(top: 24, left: 20, bottom: 32, right: 20)
        text.text = L("cli_intro") + "\n\n" + """
        hdump list apps --json

        hdump list system --json

        hdump list images com.example.app --json

        hdump dump --mode runtime com.example.app --zip

        hdump dump --mode runtime com.example.app --image ExampleFramework --zip

        hdump dump --mode ipsw UIKitCore -o /var/mobile/Documents/HeaderDump/UIKitCore-ipsw --zip

        hdump version
        """ + "\n\n" + L("cli_notes")
        view.addSubview(text); text.pin(to: view)
    }
}
