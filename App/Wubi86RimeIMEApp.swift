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
            case .inactive, .background:
                // inactive 就放开 flock；等 background 再停 HTTP / 预约刷新。
                UserDictAutoSync.pauseForBackground()
                if phase == .background {
                    RimeFileSyncServer.shared.stop()
                    UserDictAutoSync.scheduleBackgroundRefresh()
                }
            default:
                break
            }
        }
    }
}
