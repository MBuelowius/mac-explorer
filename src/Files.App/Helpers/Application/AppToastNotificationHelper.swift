// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import UserNotifications

@MainActor
enum AppToastNotificationHelper {
    static func requestAuthorization() async -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) == true
    }

    static func notifyFileOperation(_ result: ReturnResult, elapsed: Duration) {
        guard shouldNotify(result, elapsed: elapsed, appIsActive: NSApp.isActive),
              Bundle.main.bundleURL.pathExtension == "app" else { return }

        let center = UNUserNotificationCenter.current()
        Task {
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = (result == .success ? "MacOS.FileOperationFinished" : "MacOS.FileOperationFailed").getLocalizedResource()
            content.body = "MacOS.OpenStatusCenterForDetails".getLocalizedResource()
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            try? await center.add(request)
        }
    }

    static func shouldNotify(_ result: ReturnResult, elapsed: Duration, appIsActive: Bool) -> Bool {
        !appIsActive && elapsed >= .seconds(10) && (result == .success || result == .failed)
    }
}
