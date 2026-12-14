import SwiftUI
import UIKit
import UserNotifications

// MARK: - Prayer kinds

enum PrayerKind: String, CaseIterable, Identifiable {
    case fajr
    case sunrise
    case dhuhr
    case asr
    case maghrib
    case isha

    var id: String { return rawValue }

    var title: String {
        switch self {
        case .fajr: return T("الفجر", "Fajr")
        case .sunrise: return T("الشروق", "Sunrise")
        case .dhuhr: return T("الظهر", "Dhuhr")
        case .asr: return T("العصر", "Asr")
        case .maghrib: return T("المغرب", "Maghrib")
        case .isha: return T("العشاء", "Isha")
        }
    }

    var icon: String {
        switch self {
        case .fajr: return "moon.stars.fill"
        case .sunrise: return "sunrise.fill"
        case .dhuhr: return "sun.max.fill"
        case .asr: return "sun.min.fill"
        case .maghrib: return "sunset.fill"
        case .isha: return "moon.fill"
        }
    }

    var isPrayer: Bool { return self != .sunrise }
}

struct PrayerDay: Codable {
    var city: String
    var hijri: String
    var dateKey: String
    var times: [String: String]
}

struct PrayerFailure: LocalizedError {
    let message: String
    var errorDescription: String? { return message }
}

// MARK: - Clock helpers (Oman time)

enum PrayerClock {
    static let zone: TimeZone = TimeZone(identifier: "Asia/Muscat") ?? TimeZone.current

    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return cal
    }

    private static let keyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Muscat") ?? TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func key(_ date: Date) -> String {
        return keyFormatter.string(from: date)
    }

    static func date(_ hhmm: String, on day: Date) -> Date? {
        let parts = hhmm.split(separator: ":")
        if parts.count != 2 { return nil }
        guard let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
    }

    static func display(_ hhmm: String, h24: Bool) -> String {
        let parts = hhmm.split(separator: ":")
        if parts.count != 2 { return hhmm }
        guard let hour = Int(parts[0]), let minute = Int(parts[1]) else { return hhmm }
        if h24 { return String(format: "%02d:%02d", hour, minute) }
        let twelve = hour % 12 == 0 ? 12 : hour % 12
        let suffix = hour < 12 ? T("ص", "AM") : T("م", "PM")
        return String(format: "%d:%02d", twelve, minute) + " " + suffix
    }

    static func remaining(_ target: Date, from now: Date) -> String {
        let secs = max(0, Int(target.timeIntervalSince(now)))
        let hours = secs / 3600
        let minutes = (secs % 3600) / 60
        if hours > 0 {
            return String(hours) + T("س ", "h ") + String(minutes) + T("د", "m")
        }
        return String(minutes) + T(" دقيقة", " min")
    }
}

// MARK: - API

enum PrayerAPI {
    static let cities: [String] = "مسقط,ابراء,ادم,ازكي,الأشخرة,البريمي,الجازر,الجمة,الحشمان,الحلانيات,الحمرة,الخابورة,الخضرفي,الخوير,الدقم,الرستاق,العوابي,القابل الشرقية,القابل الظاهرة,الكامل و الوافي,المضيبي,المعمورة,الهويسة,الواسط,الواصل,بخا,بدبد,بدية,بركاء,بهلاء,ثمريت,جدة الحراسيس,جعلان بوحسن,جعلان بوعلي,حبروت,حج,خزان,دبا البيعة,راس الحد,راس مدركة,رخيوت,رمال الوهيبة,ريسوت,سدح,سمائل,سمد الشان,سناو,سويق,سيح الرول,سيق,شليم,شناص,صحار,صحم,صراب,صرفيت,صلالة,صور,ضنك,طاقة,ظلكوت,عبري,فهود,قرن العلم,قريات,كنهات,لوى,محضة,محوت,مدحا,مرباط,مرمور,مرمول,مسندم,مصنعة,مصيرة,مقشن,منح,نخل,نزوى,نمر,هرويل,هيماء,وادي بني خالد,وادي حيبي,ينقل".components(separatedBy: ",")

    private static var unexpected: String {
        return T("شكل الرد غير متوقع من الخدمة", "Unexpected response from the service")
    }

    static func kind(forKey key: String) -> PrayerKind? {
        let k = key.lowercased()
        if k.contains("فجر") || k.contains("fajr") { return PrayerKind.fajr }
        if k.contains("شروق") || k.contains("sunrise") || k.contains("shuruq") { return PrayerKind.sunrise }
        if k.contains("ظهر") || k.contains("dhuhr") || k.contains("zuhr") || k.contains("duhr") { return PrayerKind.dhuhr }
        if k.contains("عصر") || k.contains("asr") { return PrayerKind.asr }
        if k.contains("مغرب") || k.contains("maghrib") { return PrayerKind.maghrib }
        if k.contains("عشاء") || k.contains("isha") { return PrayerKind.isha }
        return nil
    }

    /// Turns "4:55 AM", "04:55", "٠٤:٥٥" or a 12-hour time without a marker into "HH:mm".
    static func normalize(_ raw: String, kind: PrayerKind) -> String? {
        let text = raw.asciiDigits
        guard let regex = try? NSRegularExpression(pattern: "(\\d{1,2})[:.](\\d{2})") else { return nil }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        guard let match = regex.firstMatch(in: text, options: [], range: whole) else { return nil }
        let ns = text as NSString
        var hour = Int(ns.substring(with: match.range(at: 1))) ?? -1
        let minute = Int(ns.substring(with: match.range(at: 2))) ?? -1
        if hour < 0 || minute < 0 || hour > 24 || minute > 59 { return nil }
        let lower = text.lowercased()
        let isPM = lower.contains("pm") || text.contains("م")
        let isAM = lower.contains("am") || text.contains("ص")
        if isPM && hour < 12 {
            hour += 12
        } else if isAM && hour == 12 {
            hour = 0
        } else if !isPM && !isAM {
            switch kind {
            case .dhuhr:
                if hour >= 1 && hour <= 5 { hour += 12 }
            case .asr, .maghrib, .isha:
                if hour < 12 { hour += 12 }
            default:
                break
            }
        }
        if hour == 24 { hour = 0 }
        return String(format: "%02d:%02d", hour, minute)
    }

    private static func collect(_ table: [String: Any], into times: inout [String: String]) {
        for (key, value) in table {
            guard let kind = kind(forKey: key) else { continue }
            guard let text = value as? String else { continue }
            if let fixed = normalize(text, kind: kind) {
                times[kind.rawValue] = fixed
            }
        }
    }

    static func fetch(city: String) async throws -> PrayerDay {
        guard var comps = URLComponents(string: "https://api-streamline-pro.vercel.app/api/islamic/prayer-times-om") else {
            throw PrayerFailure(message: unexpected)
        }
        comps.queryItems = [URLQueryItem(name: "city", value: city)]
        guard let url = comps.url else { throw PrayerFailure(message: unexpected) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        var data = Data()
        do {
            let pair = try await URLSession.shared.data(for: request)
            data = pair.0
        } catch {
            throw PrayerFailure(message: T("تعذر الاتصال بالإنترنت", "Could not reach the network"))
        }
        let raw = try? JSONSerialization.jsonObject(with: data)
        guard let object = raw as? [String: Any] else { throw PrayerFailure(message: unexpected) }
        let status = ((object["status"] as? String) ?? "").lowercased()
        if status.contains("fail") || status.contains("error") {
            let text = (object["message"] as? String) ?? ""
            throw PrayerFailure(message: text.isEmpty ? unexpected : text)
        }
        var entry: [String: Any]? = nil
        if let list = object["prayertimes"] as? [[String: Any]] {
            entry = list.first
        } else if let single = object["prayertimes"] as? [String: Any] {
            entry = single
        }
        guard let item = entry else { throw PrayerFailure(message: unexpected) }
        var times: [String: String] = [:]
        if let table = item["prayertimes"] as? [String: Any] {
            collect(table, into: &times)
        }
        if times.count < 5 {
            collect(item, into: &times)
        }
        if times.count < 5 { throw PrayerFailure(message: unexpected) }
        let hijri = (item["hijridate"] as? String) ?? ""
        return PrayerDay(city: city, hijri: hijri, dateKey: PrayerClock.key(Date()), times: times)
    }
}

// MARK: - Store

@MainActor
final class PrayerStore: ObservableObject {
    static let shared = PrayerStore()

    @Published var day: PrayerDay? = nil
    @Published var loading = false
    @Published var error: String? = nil
    @Published var denied = false

    private init() {
        day = PrayerStore.loadSaved()
    }

    // MARK: Settings

    var city: String {
        get { return Prefs.string("prayer.city", "مسقط") }
        set {
            UserDefaults.standard.set(newValue, forKey: "prayer.city")
            objectWillChange.send()
        }
    }

    var notify: Bool {
        get { return Prefs.bool("prayer.notify", false) }
        set {
            UserDefaults.standard.set(newValue, forKey: "prayer.notify")
            objectWillChange.send()
        }
    }

    var lead: Int {
        get { return Prefs.int("prayer.lead", 0) }
        set {
            UserDefaults.standard.set(newValue, forKey: "prayer.lead")
            objectWillChange.send()
        }
    }

    var h24: Bool {
        get { return Prefs.bool("prayer.h24", false) }
        set {
            UserDefaults.standard.set(newValue, forKey: "prayer.h24")
            objectWillChange.send()
        }
    }

    func enabled(_ kind: PrayerKind) -> Bool {
        return Prefs.bool("prayer.n." + kind.rawValue, kind != .sunrise)
    }

    func setEnabled(_ kind: PrayerKind, _ on: Bool) {
        UserDefaults.standard.set(on, forKey: "prayer.n." + kind.rawValue)
        objectWillChange.send()
    }

    // MARK: Persistence

    private static func loadSaved() -> PrayerDay? {
        guard let data = UserDefaults.standard.data(forKey: "prayer.day") else { return nil }
        return try? JSONDecoder().decode(PrayerDay.self, from: data)
    }

    private func save() {
        if let day = day, let data = try? JSONEncoder().encode(day) {
            UserDefaults.standard.set(data, forKey: "prayer.day")
        }
    }

    // MARK: Fetching

    var isFresh: Bool {
        guard let day = day else { return false }
        return day.dateKey == PrayerClock.key(Date()) && day.city == city
    }

    func refresh() async {
        if loading { return }
        loading = true
        defer { loading = false }
        do {
            let fresh = try await PrayerAPI.fetch(city: city)
            day = fresh
            error = nil
            save()
            await reschedule()
        } catch let failure {
            error = failure.localizedDescription
        }
    }

    /// Called when the app opens: keeps the saved times fresh and the reminders topped up.
    func onLaunch() async {
        if isFresh {
            if notify { await reschedule() }
            return
        }
        if day == nil && !notify { return }
        await refresh()
    }

    func refreshIfNeeded(manual: Bool) async {
        if isFresh { return }
        if !manual && day == nil && !notify { return }
        await refresh()
    }

    // MARK: Next prayer

    func upcoming(from now: Date) -> (kind: PrayerKind, date: Date)? {
        guard let day = day else { return nil }
        let cal = PrayerClock.calendar
        let start = cal.startOfDay(for: now)
        for kind in PrayerKind.allCases where kind.isPrayer {
            guard let hhmm = day.times[kind.rawValue] else { continue }
            guard let moment = PrayerClock.date(hhmm, on: start) else { continue }
            if moment > now { return (kind: kind, date: moment) }
        }
        guard let hhmm = day.times[PrayerKind.fajr.rawValue] else { return nil }
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: start) else { return nil }
        guard let moment = PrayerClock.date(hhmm, on: tomorrow) else { return nil }
        return (kind: PrayerKind.fajr, date: moment)
    }

    // MARK: Notifications

    private func notificationTitle(_ kind: PrayerKind) -> String {
        if lead > 0 {
            return T("بعد ", "In ") + String(lead) + T(" دقيقة: ", " min: ") + kind.title
        }
        if kind == .sunrise { return T("وقت الشروق", "Sunrise time") }
        return T("حان وقت صلاة ", "Time for ") + kind.title
    }

    func reschedule() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let old = pending.map { $0.identifier }.filter { $0.hasPrefix("prayer.") }
        if !old.isEmpty { center.removePendingNotificationRequests(withIdentifiers: old) }
        if !notify { return }
        guard let day = day else { return }

        let settings = await center.notificationSettings()
        var allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        if settings.authorizationStatus == .notDetermined {
            let granted = try? await center.requestAuthorization(options: [.alert, .sound])
            allowed = granted ?? false
        }
        denied = !allowed
        if !allowed { return }

        let now = Date()
        let cal = PrayerClock.calendar
        let start = cal.startOfDay(for: now)
        let leadSeconds = Double(lead * 60)
        var offset = 0
        while offset < 3 {
            defer { offset += 1 }
            guard let base = cal.date(byAdding: .day, value: offset, to: start) else { continue }
            for kind in PrayerKind.allCases where enabled(kind) {
                guard let hhmm = day.times[kind.rawValue] else { continue }
                guard let moment = PrayerClock.date(hhmm, on: base) else { continue }
                let fire = moment.addingTimeInterval(-leadSeconds)
                let wait = fire.timeIntervalSince(now)
                if wait < 5 { continue }
                let content = UNMutableNotificationContent()
                content.title = notificationTitle(kind)
                content.body = day.city + " · " + PrayerClock.display(hhmm, h24: h24)
                content.sound = UNNotificationSound.default
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
                let identifier = "prayer." + PrayerClock.key(base) + "." + kind.rawValue
                let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
                try? await center.add(request)
            }
        }
    }
}

/// Lets prayer reminders show up as banners while the app is open.
final class NotifyDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotifyDelegate()

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

// MARK: - Screen

struct PrayerTool: View {
    @ObservedObject private var store = PrayerStore.shared
    @Environment(\.openURL) private var openURL

    private var cityBinding: Binding<String> {
        return Binding<String>(
            get: { store.city },
            set: { value in
                store.city = value
                Task { @MainActor in await store.refresh() }
            })
    }

    var body: some View {
        ToolPage(title: T("أوقات الصلاة", "Prayer times")) {
            headerCard
            if let message = store.error {
                NoticeView(text: message, style: "error")
            }
            if store.day != nil {
                nextCard
                timesCard
            } else if store.loading {
                SpinnerRing().frame(maxWidth: .infinity).padding(20)
            } else {
                EmptyState(icon: "moon.stars.fill", title: T("ما في أوقات بعد", "No times yet"),
                           text: T("اختر مدينتك وسيتم جلب الأوقات", "Pick your city and the times are fetched"))
            }
            notifyCard
        }
        .task { await store.refreshIfNeeded(manual: true) }
        .refreshable { await store.refresh() }
    }

    // MARK: Cards

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(title: T("المدينة", "City"), icon: "mappin.and.ellipse")
                if store.loading { ProgressView() }
                MiniButton(symbol: "arrow.clockwise") {
                    Task { @MainActor in await store.refresh() }
                }
            }
            MenuPicker(title: T("اختر المدينة", "Choose city"), options: PrayerAPI.cities,
                       label: { (value: String) -> String in value },
                       selection: cityBinding)
            Text(HijriKit.weekday(Date()) + " · " + HijriKit.gregorianString(Date()))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(HijriKit.hijriString(Date()))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tint)
        }
        .panel()
    }

    private var nextCard: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { context in
            VStack(spacing: 6) {
                if let next = store.upcoming(from: context.date) {
                    Text(T("الصلاة القادمة", "Next prayer"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Image(systemName: next.kind.icon)
                            .font(.title2)
                            .foregroundStyle(.tint)
                        Text(next.kind.title)
                            .font(.title2.bold())
                    }
                    Text(countdown(next.date, context.date))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(18)
            .glass(24)
        }
    }

    private func countdown(_ target: Date, _ now: Date) -> String {
        let secs = max(0, Int(target.timeIntervalSince(now)))
        return String(format: "%d:%02d:%02d", secs / 3600, (secs % 3600) / 60, secs % 60)
    }

    private var timesCard: some View {
        let nextKind = store.upcoming(from: Date())?.kind
        return VStack(spacing: 4) {
            ForEach(PrayerKind.allCases) { kind in
                timeRow(kind, highlighted: kind == nextKind)
            }
        }
        .panel()
    }

    private func timeRow(_ kind: PrayerKind, highlighted: Bool) -> some View {
        let hhmm = store.day?.times[kind.rawValue] ?? "--:--"
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return HStack(spacing: 12) {
            Image(systemName: kind.icon)
                .font(.body)
                .foregroundStyle(highlighted ? Color.white : Color.accentColor)
                .frame(width: 26)
            Text(kind.title)
                .font(.body.weight(highlighted ? .bold : .regular))
                .foregroundStyle(highlighted ? Color.white : Color.primary)
            Spacer(minLength: 0)
            if store.notify && store.enabled(kind) {
                Image(systemName: "bell.fill")
                    .font(.caption)
                    .foregroundStyle(highlighted ? Color.white.opacity(0.85) : Color.secondary)
            }
            Text(PrayerClock.display(hhmm, h24: store.h24))
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(highlighted ? Color.white : Color.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(highlighted ? Color.accentColor : Color.clear, in: shape)
    }

    private var leadOptions: [String] {
        return ["0", "5", "10", "15", "20", "30"]
    }

    private var leadBinding: Binding<String> {
        return Binding<String>(
            get: { String(store.lead) },
            set: { value in
                store.lead = Int(value) ?? 0
                Task { @MainActor in await store.reschedule() }
            })
    }

    private var notifyBinding: Binding<Bool> {
        return Binding<Bool>(
            get: { store.notify },
            set: { value in
                store.notify = value
                Task { @MainActor in await store.reschedule() }
            })
    }

    private var h24Binding: Binding<Bool> {
        return Binding<Bool>(
            get: { store.h24 },
            set: { value in store.h24 = value })
    }

    private func kindBinding(_ kind: PrayerKind) -> Binding<Bool> {
        return Binding<Bool>(
            get: { store.enabled(kind) },
            set: { value in
                store.setEnabled(kind, value)
                Task { @MainActor in await store.reschedule() }
            })
    }

    private var notifyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("التنبيهات", "Reminders"), icon: "bell.badge.fill")
            Toggle(T("تنبيه وقت الصلاة", "Prayer time reminders"), isOn: notifyBinding)
                .font(.subheadline.weight(.semibold))
            if store.notify {
                MenuPicker(title: T("وقت التنبيه", "Alert time"), options: leadOptions,
                           label: { (value: String) -> String in
                               if value == "0" { return T("عند الأذان", "At the time") }
                               return T("قبل ", "") + value + T(" دقيقة", " min before")
                           },
                           selection: leadBinding)
                ForEach(PrayerKind.allCases) { kind in
                    Toggle(kind.title, isOn: kindBinding(kind))
                        .font(.subheadline)
                }
                if store.denied {
                    NoticeView(text: T("التنبيهات مقفلة لهذا التطبيق في إعدادات الآيفون", "Notifications are turned off for this app in iPhone settings"),
                               style: "warning")
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        Label(T("افتح الإعدادات", "Open Settings"), systemImage: "gearshape.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                }
                Text(T("تُجدول التنبيهات لثلاثة أيام وتتجدد كلما فتحت التطبيق. أوقات اليومين التاليين تقريبية.",
                       "Reminders are scheduled for three days and refreshed whenever you open the app. The next two days are approximate."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle(T("نظام 24 ساعة", "24-hour time"), isOn: h24Binding)
                .font(.subheadline)
        }
        .panel()
    }
}

// MARK: - Today card

struct PrayerCard: View {
    @ObservedObject private var store = PrayerStore.shared

    var body: some View {
        NavigationLink(value: "prayer") {
            TimelineView(.periodic(from: Date(), by: 30)) { context in
                HStack(spacing: 12) {
                    IconBadge(symbol: "moon.stars.fill", size: 42, color: Palette.color(3))
                    VStack(alignment: .leading, spacing: 3) {
                        if let next = store.upcoming(from: context.date), let hhmm = store.day?.times[next.kind.rawValue] {
                            Text(T("الصلاة القادمة: ", "Next: ") + next.kind.title)
                                .font(.subheadline.weight(.bold))
                            Text(PrayerClock.display(hhmm, h24: store.h24) + " · " + PrayerClock.remaining(next.date, from: context.date))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(T("أوقات الصلاة", "Prayer times"))
                                .font(.subheadline.weight(.bold))
                            Text(T("اضغط لاختيار مدينتك وتفعيل التنبيهات", "Tap to choose your city and enable reminders"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .glass(20)
            }
        }
        .buttonStyle(PressStyle())
    }
}
