import SwiftUI

@main
struct CANApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model).tint(.teal)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if model.pairing == nil {
            PairView()
        } else {
            TabView {
                ChatView().tabItem { Label("Sohbet", systemImage: "bubble.left.fill") }
                TodayView().tabItem { Label("Bugün", systemImage: "calendar") }
                ApprovalsView().tabItem { Label("Onaylar", systemImage: "checkmark.shield") }
                    .badge(model.approvalCount)
                PagesView().tabItem { Label("Sayfalar", systemImage: "square.grid.2x2") }
                MoreView().tabItem { Label("Daha", systemImage: "ellipsis") }
            }
            .task(id: phase) {
                if phase == .active { await model.listen() }
            }
        }
    }
}

/// Listelerin üstündeki bağlantı ve hata satırı.
struct Trouble: View {
    let text: String?
    var body: some View {
        if let t = text {
            Label(t, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundColor(.orange)
        }
    }
}
