import AppKit
import LefteyeUI

let documentController = DocumentController()
let application = NSApplication.shared
let delegate = AppDelegate(settings: Settings(defaults: .standard))
application.delegate = delegate
application.mainMenu = MainMenu.make()
application.run()
