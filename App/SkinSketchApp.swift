import SwiftUI

@main
struct SkinSketchApp: App {
    @State private var store = ProjectStore()

    var body: some Scene {
        WindowGroup {
            LibraryView().environment(store)
        }
    }
}
