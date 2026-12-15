import SwiftUI
import UIKit

// MARK: - History

struct HistoryEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var apiID = UUID()
    var apiName = ""
    var date = Date()
    var kind = "text"
    var style = "info"
    var text = ""
    var thumb: Data? = nil
}

@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()
    @Published private(set) var entries: [HistoryEntry] = []
    private let limit = 60

    nonisolated private static func fileURL() -> URL {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? manager.temporaryDirectory
        return base.appendingPathComponent("history.json")
    }

    private init() {
        let url = HistoryStore.fileURL()
        if let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = list
        }
    }

    private func persist() {
        let snapshot = entries
        Task.detached(priority: .utility) {
            let url = HistoryStore.fileURL()
            let folder = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func record(api: APIDef, outcome: Outcome) {
        if !Prefs.bool("history", true) { return }
        if outcome.kind == "error" { return }
        var entry = HistoryEntry()
        entry.apiID = api.id
        entry.apiName = api.name
        entry.kind = outcome.kind
        entry.style = outcome.style
        if outcome.kind == "image", let image = outcome.image {
            entry.thumb = image.shrunk(to: 220).jpegData(compressionQuality: 0.55)
        } else {
            entry.text = String(outcome.text.prefix(1200))
        }
        entries.insert(entry, at: 0)
        if entries.count > limit {
            entries = Array(entries.prefix(limit))
        }
        persist()
    }

    func delete(_ entry: HistoryEntry) {
        entries.removeAll { $0.id == entry.id }
        persist()
    }

    func clear() {
        entries = []
        persist()
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry

    private var preview: String {
        if entry.thumb != nil { return T("نتيجة صورة", "Image result") }
        return entry.text
    }

    @ViewBuilder
    private var leading: some View {
        if let data = entry.thumb, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            IconBadge(symbol: entry.kind == "link" ? "link" : "text.alignleft", size: 44)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(entry.apiName.isEmpty ? "API" : entry.apiName)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(entry.date, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(preview)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(18)
    }
}

struct HistorySheet: View {
    @ObservedObject private var history = HistoryStore.shared
    @State private var confirm = false

    var body: some View {
        SheetPage(title: T("السجل", "History")) {
            if history.entries.isEmpty {
                EmptyState(icon: "clock.arrow.circlepath",
                           title: T("لا يوجد سجل بعد", "No history yet"),
                           text: T("تظهر هنا نتائج الـAPIs التي تشغّلها", "Results of the APIs you run appear here"))
                    .glass(24)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(history.entries) { entry in
                        item(entry)
                    }
                }
                Button(role: .destructive) {
                    confirm = true
                } label: {
                    Label(T("مسح السجل", "Clear history"), systemImage: "trash")
                        .font(.subheadline.bold())
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .glass(18)
                }
            }
        }
        .alert(T("مسح السجل؟", "Clear the history?"), isPresented: $confirm) {
            Button(T("مسح", "Clear"), role: .destructive) { history.clear() }
            Button(T("إلغاء", "Cancel"), role: .cancel) {}
        }
    }

    private func item(_ entry: HistoryEntry) -> some View {
        VStack(spacing: 8) {
            HistoryRow(entry: entry)
            HStack(spacing: 8) {
                if !entry.text.isEmpty {
                    MiniButton(symbol: "doc.on.doc") {
                        UIPasteboard.general.string = entry.text
                        Haptics.success()
                    }
                    ShareLink(item: entry.text) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 30, height: 30)
                            .background(Color.primary.opacity(0.07), in: Circle())
                    }
                }
                Spacer(minLength: 0)
                MiniButton(symbol: "trash", color: Color.red) { history.delete(entry) }
            }
            .padding(.horizontal, 6)
        }
    }
}

// MARK: - Today

struct Shortcut: Identifiable {
    let id: String
    let icon: String
    let title: String
    let color: Int
}

struct TodayScreen: View {
    let go: (Int) -> Void
    @EnvironmentObject private var store: APIStore
    @ObservedObject private var history = HistoryStore.shared
    @ObservedObject private var deploy = DeployStore.shared
    @StateObject private var network = NetMonitor()
    @State private var battery = "-"
    @State private var free = "-"
    @State private var showHistory = false

    private var shortcuts: [Shortcut] {
        return [
            Shortcut(id: "qr", icon: "qrcode.viewfinder", title: T("رمز QR", "QR code"), color: 1),
            Shortcut(id: "scan", icon: "doc.viewfinder", title: T("ماسح", "Scanner"), color: 3),
            Shortcut(id: "text", icon: "text.viewfinder", title: T("نص وترجمة", "Translate"), color: 5),
            Shortcut(id: "clip", icon: "doc.on.clipboard.fill", title: T("الحافظة", "Clipboard"), color: 4),
            Shortcut(id: "qibla", icon: "location.north.line.fill", title: T("القبلة", "Qibla"), color: 2),
            Shortcut(id: "dates", icon: "calendar", title: T("التاريخ", "Dates"), color: 7)
        ]
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour >= 5 && hour < 12 { return T("صباح الخير", "Good morning") }
        if hour >= 12 && hour < 18 { return T("طاب يومك", "Good afternoon") }
        return T("مساء الخير", "Good evening")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                BackgroundView()
                ScrollView {
                    VStack(spacing: 18) {
                        hero
                        statusRow
                        if deploy.updateRun != nil {
                            UpdateBanner()
                        }
                        PrayerCard()
                        shortcutGrid
                        favoritesSection
                        recentSection
                        brandFooter
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                ToolRouter.view(id)
            }
            .navigationDestination(for: UUID.self) { id in
                apiDestination(id)
            }
        }
        .sheet(isPresented: $showHistory) {
            HistorySheet()
        }
        .onAppear { refresh() }
        .task { await DeployStore.shared.autoCheckOnce() }
        .task { await PrayerStore.shared.onLaunch() }
    }

    // MARK: Sections

    private var hero: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(greeting)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                Text(HijriKit.weekday(Date()) + " · " + HijriKit.gregorianString(Date()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(HijriKit.hijriString(Date()))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
            }
            Spacer(minLength: 0)
            LogoMark(size: 46)
                .padding(.top, 4)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 16)
    }

    private var statusRow: some View {
        HStack(spacing: 10) {
            statTile(icon: "battery.100", title: T("البطارية", "Battery"), value: battery)
            statTile(icon: "internaldrive.fill", title: T("المتاح", "Free"), value: free)
            statTile(icon: "wifi", title: T("الشبكة", "Network"), value: network.kind)
        }
    }

    private func statTile(icon: String, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.tint)
            Text(value)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(18)
    }

    private var shortcutGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10),
                       GridItem(.flexible(), spacing: 10)]
        return VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: T("اختصارات سريعة", "Quick shortcuts"), icon: "bolt.fill")
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(shortcuts) { item in
                    NavigationLink(value: item.id) {
                        VStack(spacing: 8) {
                            IconBadge(symbol: item.icon, size: 42, color: Palette.color(item.color))
                            Text(item.title)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity)
                        .glass(18)
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: T("المفضلة", "Favorites"), icon: "star.fill")
            if store.favoriteItems.isEmpty {
                Text(T("اضغط النجمة على أي API ليظهر هنا", "Tap the star on any API and it shows up here"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .glass(18)
            } else {
                ForEach(store.favoriteItems) { api in
                    NavigationLink(value: api.id) {
                        APIRow(api: api, showChevron: true)
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    @ViewBuilder
    private var recentSection: some View {
        if !history.entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel(title: T("آخر النتائج", "Recent results"), icon: "clock.arrow.circlepath")
                    Button(T("عرض الكل", "See all")) { showHistory = true }
                        .font(.footnote.weight(.semibold))
                }
                ForEach(Array(history.entries.prefix(3))) { entry in
                    HistoryRow(entry: entry)
                }
            }
        }
    }

    private var brandFooter: some View {
        VStack(spacing: 4) {
            Text(Brand.name)
                .font(.footnote.weight(.bold))
            Text(Brand.creditLine)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func apiDestination(_ id: UUID) -> some View {
        if let api = store.items.first(where: { $0.id == id }) {
            RunScreen(api: api)
        } else {
            EmptyView()
        }
    }

    private func refresh() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        battery = level < 0 ? "-" : String(Int(level * 100)) + "%"
        free = ImageJobs.sizeText(Int(DeviceFacts.storage().free))
    }
}
