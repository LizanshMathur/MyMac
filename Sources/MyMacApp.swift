import SwiftUI

@main
@MainActor
struct MyMacApp: App {
    @State private var configuration: RuntimeConfigurationState
    @State private var session = PanelSession()

    init() {
        let configuration = RuntimeConfigurationState()
        _configuration = State(initialValue: configuration)
        configuration.reload()
    }

    var body: some Scene {
        MenuBarExtra("My Mac", systemImage: "questionmark.bubble") {
            Panel(configuration: configuration, session: session)
        }
        .menuBarExtraStyle(.window)
    }
}
