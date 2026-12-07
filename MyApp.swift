import SwiftUI

@main struct MyApp: App {
    var body: some Scene {
        WindowGroup("Traffic Signs") {
            RootView()
        }
        #if os(macOS)
        .defaultSize(
            width: Theme.Size.windowDefault.width, height: Theme.Size.windowDefault.height
        )
        .windowResizability(.contentMinSize)
        #endif
        .commands { AppCommands() }
    }
}
