// The notification service extension around a program of alang (an
// extension of ios/alang-xcode.py, --extension).  Before a remote
// notification with "mutable-content": 1 shows, iOS starts the extension:
// it runs main of the program once (Alang.start()) and calls the
// program's handler of "notification" (ios_on_app) with the JSON of the
// notification's userInfo, the payload that was sent ("aps" and the keys
// of the sender).  The program answers with ios_reply(n, bytes): a JSON
// object whose keys set what shows,
//
//   "title", "subtitle", "body"   texts
//   "badge"                       a number on the app's icon
//   "sound"                       "default", or "" for none
//   "thread"                      the thread of the notification
//   "level"                       "passive": no light and no sound;
//                                 "active" (as it came); "time-sensitive"
//                                 (with its entitlement)
//   "show"                        false: nothing shows, which iOS allows
//                                 only to an extension with the
//                                 entitlement com.apple.developer.
//                                 usernotifications.filtering (Apple gives
//                                 it on request); without it the
//                                 notification shows as it came
//
// An empty answer, ios_done, or none before the time is over (about 30
// seconds) shows the notification as it came.  An extension with more to
// do in Swift gives its own file (--swift) and Info.plist keys (--plist).

import Foundation
import UserNotifications

#if canImport(AlangCore)
import AlangCore
#endif

class NotificationService: UNNotificationServiceExtension {
    private let lock = NSLock()
    private var handler: ((UNNotificationContent) -> Void)?
    private var content: UNNotificationContent?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        lock.withLock {
            handler = contentHandler
            content = request.content
        }
        Alang.start()
        Alang.call("notification", Alang.json(request.content.userInfo)) { reply in
            self.show(reply)
        }
    }

    override func serviceExtensionTimeWillExpire() {
        show(nil)
    }

    /// The notification with what the program answered, once.
    private func show(_ reply: Data?) {
        let (handler, content) = lock.withLock {
            let pair = (self.handler, self.content)
            self.handler = nil
            return pair
        }
        guard let handler, let content,
            let c = content.mutableCopy() as? UNMutableNotificationContent
        else { return }
        if let reply, !reply.isEmpty,
            let d = try? JSONSerialization.jsonObject(with: reply) as? [String: Any]
        {
            if let t = d["title"] as? String { c.title = t }
            if let t = d["subtitle"] as? String { c.subtitle = t }
            if let t = d["body"] as? String { c.body = t }
            if let n = d["badge"] as? NSNumber { c.badge = n }
            if let s = d["sound"] as? String { c.sound = s.isEmpty ? nil : .default }
            if let t = d["thread"] as? String { c.threadIdentifier = t }
            switch d["level"] as? String {
            case "passive": c.interruptionLevel = .passive
            case "active": c.interruptionLevel = .active
            case "time-sensitive": c.interruptionLevel = .timeSensitive
            default: break
            }
            if let show = d["show"] as? Bool, !show {
                handler(UNNotificationContent())
                return
            }
        }
        handler(c)
    }
}
