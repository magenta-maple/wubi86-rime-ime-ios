import SwiftUI

@main
struct Wubi86RimeIMEApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UserDictAutoSync.registerBackgroundTask()
        UserDictAutoSync.activate()
    }

    var body: some Scene {
        WindowGroup {
            SetupGuideView()
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                UserDictAutoSync.activate()
            case .background:
                // 挂起前放开 flock / 停本地 HTTP，避免 RunningBoard 0xdead10cc。
                UserDictAutoSync.pauseForBackground()
                RimeFileSyncServer.shared.stop()
                UserDictAutoSync.scheduleBackgroundRefresh()
            default:
                break
            }
        }
    }
}
