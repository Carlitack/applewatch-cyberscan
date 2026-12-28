#!/usr/bin/env python3
"""AltStore installed by SideStore has no ALTDeviceID in its Info.plist (only AltServer adds it).
Instead of baking the iPhone UDID into the IPA, AltStore asks for it once at first launch and
keeps it in its own settings."""
import sys

path = sys.argv[1]
source = open(path, encoding="utf-8").read()

old = """        UserDefaults.shared.deviceID = Bundle.main.object(forInfoDictionaryKey: Bundle.Info.deviceID) as? String
"""
new = """        if let udid = Bundle.main.object(forInfoDictionaryKey: Bundle.Info.deviceID) as? String, !udid.isEmpty
        {
            UserDefaults.shared.deviceID = udid
        }
        else if UserDefaults.shared.deviceID == nil
        {
            // Installed by SideStore: no UDID in Info.plist, ask for it once.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                AppDelegate.askForDeviceID()
            }
        }
"""
assert source.count(old) == 1, "deviceID line not found"
source = source.replace(old, new)

source += """

extension AppDelegate
{
    @MainActor
    static func askForDeviceID()
    {
        guard UserDefaults.shared.deviceID == nil else { return }

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        guard var top = (windows.first(where: { $0.isKeyWindow }) ?? windows.first)?.rootViewController else {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                AppDelegate.askForDeviceID()
            }
            return
        }
        while let presented = top.presentedViewController { top = presented }

        let alert = UIAlertController(title: "UDID de l'iPhone",
                                      message: "AltStore a besoin de l'identifiant de cet iPhone. Il se trouve dans SideStore : Settings › Developer Portal Services › Registered Devices, appui long sur l'iPhone › Copy UDID.",
                                      preferredStyle: .alert)
        alert.addTextField { textField in
            textField.placeholder = "00008130-001A2B3C4D5E6F70"
            textField.autocapitalizationType = .allCharacters
            textField.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            let udid = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
            // Not only the length: SideStore's Info.plist can hold the placeholder "XXXXXXXX-XXXXXXXXXXXXXXXX".
            if udid.range(of: "^[0-9A-F]{8}-[0-9A-F]{16}$", options: .regularExpression) != nil
            {
                UserDefaults.shared.deviceID = udid
            }
            else
            {
                Task { @MainActor in AppDelegate.askForDeviceID() }
            }
        })
        top.present(alert, animated: true)
    }
}
"""
open(path, "w", encoding="utf-8").write(source)
print("AppDelegate: UDID demandé au premier lancement")
