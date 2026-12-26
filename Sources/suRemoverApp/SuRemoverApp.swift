import SwiftUI

@main
struct SuRemoverApp: App {
    @StateObject private var model = ScanModel()

    var body: some Scene {
        Window("suRemover", id: "main") {
            ContentView(model: model)
        }
        .defaultSize(width: 980, height: 640)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Scan Again") { model.scan() }
                    .keyboardShortcut("r")
                    .disabled(model.selection == nil)
            }
        }
    }
}
