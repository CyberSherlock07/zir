import SwiftUI
import UIKit

@main
struct VX640App: App {
    @StateObject private var model = DeviceModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: DeviceModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ContentView(video: model.video)
            .onAppear {
                UIApplication.shared.isIdleTimerDisabled = true     // екран не гасне під час спостереження
                model.resume()
            }
            .onChange(of: phase) { p in
                if p == .active {
                    model.resume()
                } else if p == .background {
                    model.pause()
                }
            }
    }
}

enum Theme {
    static let bg = Color(red: 0.020, green: 0.043, blue: 0.094)
    static let panel = Color(red: 0.039, green: 0.086, blue: 0.188)
    static let panel2 = Color(red: 0.059, green: 0.122, blue: 0.259)
    static let line = Color(red: 0.110, green: 0.184, blue: 0.361)
    static let text = Color(red: 0.910, green: 0.933, blue: 0.988)
    static let dim = Color(red: 0.561, green: 0.639, blue: 0.812)
    static let accent = Color(red: 0.247, green: 0.878, blue: 0.541)
    static let bad = Color(red: 1.0, green: 0.365, blue: 0.365)
    static let onAccent = Color(red: 0.016, green: 0.129, blue: 0.059)
}
