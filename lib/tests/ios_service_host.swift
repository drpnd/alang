// A host for the notification service extension of ios/app
// (NotificationService.swift) without the system's notifications: a
// program for the simulator (xcrun simctl spawn) that is linked as the
// extension is, with AlangCore and the program of the extension
// (ios_wake_service.al), and calls the extension with a notification as
// iOS does.  xcrun simctl push does not start a notification service
// extension, so run_ios_tests.sh runs it this way.
//
//   ios_service_host PORT
//
// prints the program's lines, then the title and the text that the
// extension gave, and the memory of the process (phys_footprint) at the
// start, before the call and at its end; the status is 1 when no answer
// came within 10 seconds.

import Foundation
import UserNotifications

private func footprint() -> Int64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return kr == KERN_SUCCESS ? Int64(info.phys_footprint) : -1
}

@main
struct ServiceHost {
    static func main() {
        let start = footprint()
        let port = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1]) ?? 0 : 0
        let content = UNMutableNotificationContent()
        content.title = "Wake"
        content.body = "as sent"
        content.userInfo = [
            "aps": ["alert": ["title": "Wake", "body": "as sent"], "mutable-content": 1],
            "port": port,
        ]
        let request = UNNotificationRequest(identifier: "test", content: content, trigger: nil)
        let service = NotificationService()
        Alang.start()
        let before = footprint()
        service.didReceive(request) { shown in
            print("shown title: \(shown.title)")
            print("shown body: \(shown.body)")
            print("memory at start: \(start)")
            print("memory before the call: \(before)")
            print("memory at the end: \(footprint())")
            exit(0)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 10))
        print("FAIL: the extension did not answer within 10 seconds")
        exit(1)
    }
}
