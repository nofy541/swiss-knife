import UIKit

enum WalletCardLauncher {
    @discardableResult
    static func openWallet() -> Bool {
        if let obj = objc_getClass("LSApplicationWorkspace") as? NSObject {
            let workspace = obj.perform(Selector(("defaultWorkspace")))?.takeUnretainedValue() as? NSObject
            if let workspace = workspace {
                let success = workspace.perform(Selector(("openApplicationWithBundleID:")), with: "com.apple.Passbook")
                if success != nil {
                    return true
                }
            }
        }
        if let url = URL(string: "shoebox://") {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            return true
        }
        return false
    }
}
