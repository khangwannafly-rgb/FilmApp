import SwiftUI

@main
struct FilmAppMain: App {
    @StateObject private var captureManager = CameraCaptureManager()

    var body: some Scene {
        WindowGroup {
            TabView {
                CaptureView(manager: captureManager)
                    .tabItem {
                        Label("Chụp / Capture", systemImage: "camera")
                    }

                CapturesListView(manager: captureManager)
                    .tabItem {
                        Label("Tệp / Files", systemImage: "folder")
                    }

                LogsView()
                    .tabItem {
                        Label("Logs", systemImage: "doc.text.magnifyingglass")
                    }
            }
            .preferredColorScheme(.dark)
        }
    }
}
