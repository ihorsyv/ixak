import UserNotifications

/// Уведомления о конце 7-дневной подписи: за сутки и за 3 часа.
/// Планируются при каждом запуске заново, поэтому после переустановки сами переезжают на новую дату.
enum SigningReminder {
    private static let prefix = "signing-"
    private static let leads: [(id: String, before: TimeInterval)] = [("1d", 86_400), ("3h", 3 * 3_600)]

    static func schedule() async {
        guard let end = Signing.expiration else { return }
        let center = UNUserNotificationCenter.current()
        // Системный вопрос появится один раз; дальше iOS помнит ответ.
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        center.removePendingNotificationRequests(withIdentifiers: leads.map { prefix + $0.id })

        let time = end.formatted(.dateTime.weekday(.wide).hour().minute().locale(Locale(identifier: "ru_RU")))
        for lead in leads {
            let fire = end.addingTimeInterval(-lead.before)
            guard fire > .now else { continue }
            let c = UNMutableNotificationContent()
            c.title = "Подпись iXAK скоро кончится"
            c.body = "iXAK перестанет открываться: \(time). Подключите iPhone к Mac и переустановите."
            c.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fire.timeIntervalSinceNow, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: prefix + lead.id, content: c, trigger: trigger))
        }
    }
}
