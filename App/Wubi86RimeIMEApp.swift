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
                UserDictAutoSync.scheduleBackgroundRefresh()
            default:
                break
            }
        }
    }
}
