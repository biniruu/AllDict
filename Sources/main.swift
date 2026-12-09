import Cocoa

LanguagePreference.apply(preferKorean: AppRelauncher.launchPreferKorean)

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
