import SwiftUI

@main
struct CleanerPhoneApp: App {
    @State private var library = Library()
    var body: some Scene {
        WindowGroup { HomeView().environment(library).task { await SigningReminder.schedule() } }
    }
}
