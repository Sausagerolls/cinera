import SwiftUI
import CineraCore

/// "Who's Watching?" with the iPhone and iPad sign-in flow for adding users.
struct AccountSwitcherSheet: View {
    @State private var adding = false
    var body: some View {
        AccountSwitcherView { adding = true }
            .sheet(isPresented: $adding) { NavigationStack { ConnectView(adding: true) } }
    }
}
