import SwiftUI
import UIKit
import PhotosUI
import Photos
import Network
import CryptoKit

// MARK: - Images and PDF

enum ImageJobs {
    static func tempURL(_ name: String) -> URL {
        return FileManager.default.temporaryDirectory.appendingPathComponent(name)
    }

    static func sizeText(_ bytes: Int) -> String {
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    static func makePDF(_ images: [UIImage], matchSize: Bool = false, name: String = "images") -> URL? {
        if images.isEmpty { return nil }
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let area = page.insetBy(dx: 20, dy: 20)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let data = renderer.pdfData { context in
            for source in images {
                let image = source.shrunk(to: 2200)
                let width = max(image.size.width, 1)
                let height = max(image.size.height, 1)
                if matchSize {
                    let bounds = CGRect(x: 0, y: 0, width: 595, height: 595 * height / width)
                    context.beginPage(withBounds: bounds, pageInfo: [:])
                    image.draw(in: bounds)
                } else {
                    context.beginPage()
                    let ratio = min(area.width / width, area.height / height)
                    let drawWidth = width * ratio
                    let drawHeight = height * ratio
                    let rect = CGRect(x: area.midX - drawWidth / 2, y: area.midY - drawHeight / 2,
                                      width: drawWidth, height: drawHeight)
                    image.draw(in: rect)
                }
            }
        }
        let url = tempURL(name + "-" + String(Int(Date().timeIntervalSince1970)) + ".pdf")
        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    static func saveJPEGs(_ urls: [URL]) async throws {
        var blobs: [Data] = []
        for url in urls {
            if let data = try? Data(contentsOf: url) { blobs.append(data) }
        }
        let payload = blobs
        try await PHPhotoLibrary.shared().performChanges {
            for data in payload {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }
        }
    }
}

struct ImagesTool: View {
    @State private var picked: [PhotosPickerItem] = []
    @State private var images: [UIImage] = []
    @State private var originalBytes = 0
    @State private var mode = 0
    @State private var side = "1600"
    @State private var quality = 0.7
    @State private var outputs: [URL] = []
    @State private var outputBytes = 0
    @State private var busy = false
    @State private var note: String? = nil
    @State private var noteStyle = "info"

    private let sides: [String] = ["0", "3000", "2000", "1600", "1024", "640"]

    var body: some View {
        ToolPage(title: T("صور و PDF", "Images & PDF")) {
            Picker("", selection: $mode) {
                Text(T("ضغط وتصغير", "Compress")).tag(0)
                Text(T("تحويل إلى PDF", "To PDF")).tag(1)
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { _ in clearOutput() }
            pickerCard
            if !images.isEmpty {
                if mode == 0 { optionsCard }
                runCard
            }
            if busy {
                SpinnerRing().frame(maxWidth: .infinity).padding(10)
            }
            if let note = note {
                NoticeView(text: note, style: noteStyle)
            }
            if !outputs.isEmpty { outputCard }
        }
        .onChange(of: picked) { items in
            Task { await load(items) }
        }
    }

    private var pickerCard: some View {
        VStack(spacing: 12) {
            PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) {
                ActionChip(title: images.isEmpty ? T("اختر صوراً", "Choose photos") : T("تغيير الصور", "Change photos"),
                           icon: "photo.on.rectangle.angled")
            }
            if images.isEmpty {
                Text(T("يمكنك اختيار حتى ١٠ صور", "You can choose up to 10 photos"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<images.count, id: \.self) { index in
                            Image(uiImage: images[index])
                                .resizable()
                                .scaledToFill()
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                Text(String(images.count) + T(" صورة · الحجم الأصلي ", " photos · original size ")
                     + ImageJobs.sizeText(originalBytes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .panel()
    }

    private func sideLabel(_ value: String) -> String {
        if value == "0" { return T("الأصلي", "Original") }
        return value + " px"
    }

    private var optionsCard: some View {
        VStack(spacing: 12) {
            MenuPicker(title: T("أكبر بُعد", "Longest side"), options: sides,
                       label: { (value: String) -> String in sideLabel(value) }, selection: $side)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(T("الجودة", "Quality")).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(Int(quality * 100)) + "%").font(.subheadline.monospacedDigit())
                }
                Slider(value: $quality, in: 0.1...1.0, step: 0.05)
            }
            Text(T("إعادة الحفظ تزيل بيانات الموقع من الصور.", "Re-saving removes location data from photos."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .panel()
    }

    private var runCard: some View {
        Button {
            run()
        } label: {
            Label(mode == 0 ? T("ضغط الآن", "Compress now") : T("إنشاء PDF", "Create PDF"),
                  systemImage: mode == 0 ? "arrow.down.right.and.arrow.up.left" : "doc.richtext.fill")
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(busy)
    }

    private var beforeAfter: String {
        var text = T("قبل: ", "Before: ") + ImageJobs.sizeText(originalBytes)
        text += "   →   "
        text += T("بعد: ", "After: ") + ImageJobs.sizeText(outputBytes)
        return text
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("النتيجة", "Result"), icon: "checkmark.seal.fill")
            if mode == 0 {
                Text(beforeAfter)
                    .font(.subheadline.weight(.semibold))
            } else {
                Text(T("حجم الملف: ", "File size: ") + ImageJobs.sizeText(outputBytes))
                    .font(.subheadline.weight(.semibold))
            }
            HStack(spacing: 10) {
                ShareLink(items: outputs) {
                    ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
                }
                if mode == 0 {
                    Button {
                        saveToPhotos()
                    } label: {
                        ActionChip(title: T("حفظ في الصور", "Save to Photos"), icon: "square.and.arrow.down.fill")
                    }
                }
            }
        }
        .panel()
    }

    private func show(_ message: String, _ style: String) {
        note = message
        noteStyle = style
    }

    private func clearOutput() {
        outputs = []
        outputBytes = 0
        note = nil
    }

    private func load(_ items: [PhotosPickerItem]) async {
        busy = true
        clearOutput()
        var loaded: [UIImage] = []
        var total = 0
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                total += data.count
                if let image = UIImage(data: data) {
                    loaded.append(image.shrunk(to: 3000))
                }
            }
        }
        images = loaded
        originalBytes = total
        busy = false
    }

    private func run() {
        clearOutput()
        busy = true
        let chosen = images
        let limit = CGFloat(Int(side) ?? 0)
        let level = CGFloat(quality)
        let isCompress = mode == 0
        Task {
            if isCompress {
                var urls: [URL] = []
                var total = 0
                for (index, image) in chosen.enumerated() {
                    let work = limit > 0 ? image.shrunk(to: limit) : image
                    if let data = work.jpegData(compressionQuality: level) {
                        let url = ImageJobs.tempURL("compressed-" + String(index + 1) + ".jpg")
                        if (try? data.write(to: url)) != nil {
                            urls.append(url)
                            total += data.count
                        }
                    }
                    await Task.yield()
                }
                outputs = urls
                outputBytes = total
                if urls.isEmpty { show(T("تعذر إنشاء الملفات", "Could not create the files"), "error") }
            } else {
                if let url = ImageJobs.makePDF(chosen) {
                    outputs = [url]
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    outputBytes = (attrs?[.size] as? Int) ?? 0
                } else {
                    show(T("تعذر إنشاء الملف", "Could not create the file"), "error")
                }
            }
            if !outputs.isEmpty { Haptics.success() }
            busy = false
        }
    }

    private func saveToPhotos() {
        let urls = outputs
        Task {
            do {
                try await ImageJobs.saveJPEGs(urls)
                Haptics.success()
                show(T("تم الحفظ في الصور", "Saved to Photos"), "success")
            } catch {
                Haptics.error()
                show(T("تعذر الحفظ. اسمح للتطبيق بإضافة الصور من إعدادات الآيفون",
                       "Could not save. Allow adding photos in iPhone Settings"), "error")
            }
        }
    }
}

// MARK: - Device info

@MainActor
final class NetMonitor: ObservableObject {
    @Published var kind = "…"
    @Published var expensive = false
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] (path: NWPath) in
            let label = NetMonitor.describe(path)
            let costly = path.isExpensive
            Task { @MainActor in
                self?.kind = label
                self?.expensive = costly
            }
        }
        monitor.start(queue: DispatchQueue(label: "net.monitor"))
    }

    deinit {
        monitor.cancel()
    }

    nonisolated static func describe(_ path: NWPath) -> String {
        if path.status != .satisfied { return T("لا يوجد اتصال", "Offline") }
        if path.usesInterfaceType(.wifi) { return "Wi-Fi" }
        if path.usesInterfaceType(.cellular) { return T("بيانات الجوال", "Cellular") }
        if path.usesInterfaceType(.wiredEthernet) { return T("سلكي", "Wired") }
        return T("متصل", "Online")
    }
}

struct InfoRow: Identifiable {
    let title: String
    let value: String
    var id: String { return title }
}

enum DeviceFacts {
    static func machine() -> String {
        var info = utsname()
        uname(&info)
        var text = ""
        let mirror = Mirror(reflecting: info.machine)
        for child in mirror.children {
            if let value = child.value as? Int8, value != 0 {
                text.append(Character(UnicodeScalar(UInt8(bitPattern: value))))
            }
        }
        return text
    }

    static func uptime() -> String {
        let total = Int(ProcessInfo.processInfo.systemUptime)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        var text = ""
        if days > 0 {
            text += String(days) + T(" يوم ", "d ")
        }
        text += String(hours) + T(" س ", "h ")
        text += String(minutes) + T(" د", "m")
        return text
    }

    static func storage() -> (free: Int64, total: Int64) {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return (0, 0) }
        let free = values.volumeAvailableCapacityForImportantUsage ?? 0
        let total = Int64(values.volumeTotalCapacity ?? 0)
        return (free, total)
    }

    static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return T("طبيعية", "Normal")
        case .fair: return T("دافئ قليلاً", "Slightly warm")
        case .serious: return T("ساخن", "Hot")
        case .critical: return T("ساخن جداً", "Critical")
        @unknown default: return "-"
        }
    }

    static func batteryState() -> String {
        switch UIDevice.current.batteryState {
        case .charging: return T("يشحن", "Charging")
        case .full: return T("ممتلئة", "Full")
        case .unplugged: return T("غير موصول", "Unplugged")
        default: return T("غير معروف", "Unknown")
        }
    }
}

struct DeviceTool: View {
    @StateObject private var network = NetMonitor()
    @State private var battery: [InfoRow] = []
    @State private var storage: [InfoRow] = []
    @State private var system: [InfoRow] = []
    @State private var level = 0.0
    @State private var freeRatio = 0.0
    @State private var publicIP = ""
    @State private var ipBusy = false
    @State private var ipFailed = false

    private let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        ToolPage(title: T("معلومات الجهاز", "Device info")) {
            batteryCard
            storageCard
            networkCard
            systemCard
        }
        .onAppear { refresh() }
        .onReceive(timer) { _ in refresh() }
    }

    private func rows(_ list: [InfoRow]) -> some View {
        VStack(spacing: 10) {
            ForEach(list) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.title).font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 10)
                    Text(row.value)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func bar(_ value: Double) -> some View {
        let shape = Capsule()
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                shape.fill(Color.primary.opacity(0.1))
                shape.fill(.tint)
                    .frame(width: max(8, proxy.size.width * CGFloat(min(1, max(0, value)))))
            }
        }
        .frame(height: 10)
    }

    private var batteryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("البطارية", "Battery"), icon: "battery.100")
            Text(level >= 0 ? String(Int(level * 100)) + "%" : "-")
                .font(.system(size: 40, weight: .heavy, design: .rounded))
            bar(max(level, 0))
            rows(battery)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(24)
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("التخزين", "Storage"), icon: "internaldrive.fill")
            bar(1 - freeRatio)
            rows(storage)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(24)
    }

    private var networkCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("الشبكة", "Network"), icon: "wifi")
            rows([
                InfoRow(title: T("النوع", "Type"), value: network.kind),
                InfoRow(title: T("اتصال مقيّد", "Costly link"), value: network.expensive ? T("نعم", "Yes") : T("لا", "No"))
            ])
            if !publicIP.isEmpty {
                rows([InfoRow(title: T("عنوان IP العام", "Public IP"), value: publicIP)])
            }
            if ipFailed {
                NoticeView(text: T("تعذر جلب العنوان", "Could not fetch the address"), style: "warning")
            }
            Button {
                fetchIP()
            } label: {
                ActionChip(title: T("أظهر عنوان IP العام", "Show public IP"), icon: "globe")
            }
            .disabled(ipBusy)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(24)
    }

    private var systemCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("النظام", "System"), icon: "iphone")
            rows(system)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(24)
    }

    private func refresh() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let raw = Double(UIDevice.current.batteryLevel)
        level = raw
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        battery = [
            InfoRow(title: T("الحالة", "State"), value: DeviceFacts.batteryState()),
            InfoRow(title: T("وضع الطاقة المنخفضة", "Low Power Mode"), value: lowPower ? T("مفعّل", "On") : T("متوقف", "Off"))
        ]
        let space = DeviceFacts.storage()
        if space.total > 0 {
            freeRatio = Double(space.free) / Double(space.total)
        }
        let used = space.total - space.free
        storage = [
            InfoRow(title: T("المتاح", "Free"), value: ImageJobs.sizeText(Int(space.free))),
            InfoRow(title: T("المستخدم", "Used"), value: ImageJobs.sizeText(Int(used))),
            InfoRow(title: T("الإجمالي", "Total"), value: ImageJobs.sizeText(Int(space.total)))
        ]
        let memory = ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory),
                                               countStyle: .memory)
        system = [
            InfoRow(title: T("الطراز", "Model"), value: DeviceFacts.machine()),
            InfoRow(title: "iOS", value: UIDevice.current.systemVersion),
            InfoRow(title: T("الذاكرة", "Memory"), value: memory),
            InfoRow(title: T("المعالجات", "CPU cores"), value: String(ProcessInfo.processInfo.activeProcessorCount)),
            InfoRow(title: T("الحرارة", "Thermal"), value: DeviceFacts.thermal()),
            InfoRow(title: T("مدة التشغيل", "Uptime"), value: DeviceFacts.uptime())
        ]
    }

    private func fetchIP() {
        ipBusy = true
        ipFailed = false
        Task {
            do {
                let result = try await Net.get("https://api.ipify.org?format=json")
                if let root = result.json as? [String: Any], let ip = root["ip"] as? String {
                    publicIP = ip
                } else {
                    let raw = (result.text ?? "").trimmed
                    if raw.isEmpty { ipFailed = true } else { publicIP = raw }
                }
            } catch {
                ipFailed = true
            }
            ipBusy = false
        }
    }
}

// MARK: - Passwords

enum PasswordMaker {
    static func filter(_ text: String, _ skip: Set<Character>) -> [Character] {
        var out: [Character] = []
        for ch in text where !skip.contains(ch) {
            out.append(ch)
        }
        return out
    }

    static func pools(upper: Bool, lower: Bool, digits: Bool, symbols: Bool, clean: Bool) -> [[Character]] {
        var result: [[Character]] = []
        var skip = Set<Character>()
        if clean {
            for ch in "O0oIl1|`'\"" { skip.insert(ch) }
        }
        if upper { result.append(filter("ABCDEFGHIJKLMNOPQRSTUVWXYZ", skip)) }
        if lower { result.append(filter("abcdefghijklmnopqrstuvwxyz", skip)) }
        if digits { result.append(filter("0123456789", skip)) }
        if symbols { result.append(filter("!@#$%^&*()-_=+[]{};:,.?/", skip)) }
        return result
    }

    static func make(length: Int, pools: [[Character]]) -> String {
        if pools.isEmpty { return "" }
        var all: [Character] = []
        for pool in pools { all.append(contentsOf: pool) }
        var chars: [Character] = []
        for pool in pools {
            if let pick = pool.randomElement() { chars.append(pick) }
        }
        while chars.count < length {
            if let pick = all.randomElement() { chars.append(pick) }
        }
        chars.shuffle()
        return String(chars.prefix(length))
    }

    static func bits(length: Int, poolSize: Int) -> Double {
        if poolSize < 2 || length < 1 { return 0 }
        return Double(length) * log2(Double(poolSize))
    }

    static func poolSize(of text: String) -> Int {
        var hasLower = false
        var hasUpper = false
        var hasDigit = false
        var hasSymbol = false
        for ch in text {
            if ch.isNumber {
                hasDigit = true
            } else if ch.isLetter && ch.isLowercase {
                hasLower = true
            } else if ch.isLetter {
                hasUpper = true
            } else {
                hasSymbol = true
            }
        }
        var size = 0
        if hasLower { size += 26 }
        if hasUpper { size += 26 }
        if hasDigit { size += 10 }
        if hasSymbol { size += 32 }
        return size
    }

    static func label(_ bits: Double) -> (String, Color) {
        if bits < 40 { return (T("ضعيفة", "Weak"), Color.red) }
        if bits < 60 { return (T("متوسطة", "Fair"), Color.orange) }
        if bits < 80 { return (T("جيدة", "Good"), Color.yellow) }
        return (T("ممتازة", "Excellent"), Color.green)
    }
}

struct PasswordTool: View {
    @State private var mode = 0
    @State private var length = 16.0
    @State private var upper = true
    @State private var lower = true
    @State private var digits = true
    @State private var symbols = true
    @State private var clean = false
    @State private var password = ""
    @State private var bits = 0.0
    @State private var checkText = ""
    @State private var copied = false

    private var signature: String {
        return String(mode) + String(Int(length)) + String(upper) + String(lower)
            + String(digits) + String(symbols) + String(clean)
    }

    var body: some View {
        ToolPage(title: T("كلمات السر", "Passwords")) {
            Picker("", selection: $mode) {
                Text(T("كلمة سر", "Password")).tag(0)
                Text(T("رقم PIN", "PIN")).tag(1)
            }
            .pickerStyle(.segmented)
            resultCard
            optionsCard
            checkCard
        }
        .onAppear { generate() }
        .onChange(of: mode) { value in length = value == 1 ? 6 : 16 }
        .onChange(of: signature) { _ in generate() }
    }

    private func colored(_ text: String) -> AttributedString {
        var result = AttributedString()
        for ch in text {
            var piece = AttributedString(String(ch))
            if ch.isNumber {
                piece.foregroundColor = Color.blue
            } else if !ch.isLetter {
                piece.foregroundColor = Color.orange
            }
            result.append(piece)
        }
        return result
    }

    private var resultCard: some View {
        let verdict = PasswordMaker.label(bits)
        return VStack(spacing: 14) {
            Text(colored(password))
                .font(.system(size: 24, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity)
                .environment(\.layoutDirection, LayoutDirection.leftToRight)
            HStack(spacing: 6) {
                Circle().fill(verdict.1).frame(width: 10, height: 10)
                Text(verdict.0 + " · " + String(Int(bits)) + T(" بت", " bits"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button {
                    generate()
                    Haptics.select()
                } label: {
                    ActionChip(title: T("جديدة", "New"), icon: "arrow.triangle.2.circlepath")
                }
                Button {
                    UIPasteboard.general.string = password
                    Haptics.success()
                } label: {
                    ActionChip(title: T("نسخ", "Copy"), icon: "doc.on.doc.fill")
                }
                ShareLink(item: password) {
                    ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
                }
            }
        }
        .padding(18)
        .glass(24)
    }

    private var optionsCard: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(T("الطول", "Length")).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(Int(length))).font(.subheadline.monospacedDigit())
                }
                if mode == 0 {
                    Slider(value: $length, in: 6...64, step: 1)
                } else {
                    Slider(value: $length, in: 4...12, step: 1)
                }
            }
            if mode == 0 {
                Toggle(T("أحرف كبيرة A-Z", "Uppercase A-Z"), isOn: $upper)
                Toggle(T("أحرف صغيرة a-z", "Lowercase a-z"), isOn: $lower)
                Toggle(T("أرقام 0-9", "Digits 0-9"), isOn: $digits)
                Toggle(T("رموز !@#", "Symbols !@#"), isOn: $symbols)
                Toggle(T("تجنّب الأحرف المتشابهة", "Avoid look-alike characters"), isOn: $clean)
            }
        }
        .padding(18)
        .glass(24)
    }

    private var checkCard: some View {
        let size = PasswordMaker.poolSize(of: checkText)
        let value = PasswordMaker.bits(length: checkText.count, poolSize: size)
        let verdict = PasswordMaker.label(value)
        return VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: T("افحص قوة كلمة سر", "Check password strength"), icon: "checkmark.shield.fill")
            FieldBox(title: T("اكتب كلمة السر", "Type a password"), icon: "lock.fill", text: $checkText, mono: true)
            if !checkText.isEmpty {
                HStack(spacing: 6) {
                    Circle().fill(verdict.1).frame(width: 10, height: 10)
                    Text(verdict.0 + " · " + String(Int(value)) + T(" بت", " bits"))
                        .font(.footnote.weight(.semibold))
                }
            }
            Text(T("الفحص يتم على جهازك فقط ولا يُرسل شيء.", "The check runs on your device only; nothing is sent."))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(24)
    }

    private func generate() {
        let count = Int(length)
        if mode == 1 {
            let pools = PasswordMaker.pools(upper: false, lower: false, digits: true, symbols: false, clean: false)
            password = PasswordMaker.make(length: count, pools: pools)
            bits = PasswordMaker.bits(length: count, poolSize: 10)
            return
        }
        let pools = PasswordMaker.pools(upper: upper, lower: lower, digits: digits, symbols: symbols, clean: clean)
        if pools.isEmpty {
            password = ""
            bits = 0
            return
        }
        var size = 0
        for pool in pools { size += pool.count }
        password = PasswordMaker.make(length: count, pools: pools)
        bits = PasswordMaker.bits(length: count, poolSize: size)
    }
}

// MARK: - Text tools

struct TextOp: Identifiable {
    let id: String
    let ar: String
    let en: String

    var title: String {
        return Prefs.isArabic ? ar : en
    }

    static let all: [TextOp] = [
        TextOp(id: "b64e", ar: "Base64 ترميز", en: "Base64 encode"),
        TextOp(id: "b64d", ar: "Base64 فك", en: "Base64 decode"),
        TextOp(id: "urle", ar: "URL ترميز", en: "URL encode"),
        TextOp(id: "urld", ar: "URL فك", en: "URL decode"),
        TextOp(id: "upper", ar: "أحرف كبيرة", en: "UPPERCASE"),
        TextOp(id: "lower", ar: "أحرف صغيرة", en: "lowercase"),
        TextOp(id: "title", ar: "أول حرف كبير", en: "Title Case"),
        TextOp(id: "reverse", ar: "عكس النص", en: "Reverse"),
        TextOp(id: "dedupe", ar: "حذف الأسطر المكررة", en: "Remove duplicate lines"),
        TextOp(id: "sort", ar: "ترتيب الأسطر", en: "Sort lines"),
        TextOp(id: "noempty", ar: "حذف الأسطر الفارغة", en: "Remove empty lines"),
        TextOp(id: "trim", ar: "تنظيف المسافات", en: "Clean spaces"),
        TextOp(id: "tashkeel", ar: "حذف التشكيل", en: "Strip Arabic marks"),
        TextOp(id: "digitsEn", ar: "أرقام إنجليزية", en: "Western digits"),
        TextOp(id: "digitsAr", ar: "أرقام عربية", en: "Arabic digits"),
        TextOp(id: "json", ar: "JSON تنسيق", en: "JSON pretty"),
        TextOp(id: "jsonMin", ar: "JSON ضغط", en: "JSON minify"),
        TextOp(id: "sha256", ar: "بصمة SHA-256", en: "SHA-256 hash"),
        TextOp(id: "sha1", ar: "بصمة SHA-1", en: "SHA-1 hash"),
        TextOp(id: "md5", ar: "بصمة MD5", en: "MD5 hash")
    ]
}

enum TextEngine {
    static func hex<D: Digest>(_ digest: D) -> String {
        var out = ""
        for byte in digest {
            out += String(format: "%02x", byte)
        }
        return out
    }

    static func lines(_ text: String) -> [String] {
        return text.components(separatedBy: "\n")
    }

    static func apply(_ id: String, _ text: String) -> String? {
        switch id {
        case "b64e":
            return Data(text.utf8).base64EncodedString()
        case "b64d":
            return decodeBase64(text)
        case "urle":
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            return text.addingPercentEncoding(withAllowedCharacters: allowed)
        case "urld":
            return text.removingPercentEncoding
        case "upper":
            return text.uppercased()
        case "lower":
            return text.lowercased()
        case "title":
            return text.capitalized
        case "reverse":
            return String(text.reversed())
        case "dedupe":
            var seen = Set<String>()
            var out: [String] = []
            for line in lines(text) where !seen.contains(line) {
                seen.insert(line)
                out.append(line)
            }
            return out.joined(separator: "\n")
        case "sort":
            let sorted = lines(text).sorted { (a: String, b: String) -> Bool in
                return a.localizedStandardCompare(b) == .orderedAscending
            }
            return sorted.joined(separator: "\n")
        case "noempty":
            var out: [String] = []
            for line in lines(text) where !line.trimmed.isEmpty {
                out.append(line)
            }
            return out.joined(separator: "\n")
        case "trim":
            var out: [String] = []
            for line in lines(text) {
                let words = line.components(separatedBy: .whitespaces).filter { (w: String) -> Bool in !w.isEmpty }
                out.append(words.joined(separator: " "))
            }
            return out.joined(separator: "\n")
        case "tashkeel":
            return stripMarks(text)
        case "digitsEn":
            return text.asciiDigits
        case "digitsAr":
            return arabicDigits(text)
        case "json":
            return json(text, pretty: true)
        case "jsonMin":
            return json(text, pretty: false)
        case "sha256":
            return hex(SHA256.hash(data: Data(text.utf8)))
        case "sha1":
            return hex(Insecure.SHA1.hash(data: Data(text.utf8)))
        case "md5":
            return hex(Insecure.MD5.hash(data: Data(text.utf8)))
        default:
            return nil
        }
    }

    static func decodeBase64(_ text: String) -> String? {
        var clean = text.trimmed
        clean = clean.replacingOccurrences(of: "-", with: "+")
        clean = clean.replacingOccurrences(of: "_", with: "/")
        clean = clean.replacingOccurrences(of: "\n", with: "")
        while clean.count % 4 != 0 { clean += "=" }
        guard let data = Data(base64Encoded: clean) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func stripMarks(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let isMark = (value >= 0x064B && value <= 0x065F) || value == 0x0670 || value == 0x0640
            if !isMark { out.append(scalar) }
        }
        return String(out)
    }

    static func arabicDigits(_ text: String) -> String {
        var out = ""
        for ch in text {
            if let digit = ch.wholeNumberValue, ch.isASCII, let scalar = UnicodeScalar(0x0660 + digit) {
                out.append(Character(scalar))
            } else {
                out.append(ch)
            }
        }
        return out
    }

    static func json(_ text: String, pretty: Bool) -> String? {
        let data = Data(text.trimmed.utf8)
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .fragmentsAllowed]
        if pretty { options.insert(.prettyPrinted) }
        guard let out = try? JSONSerialization.data(withJSONObject: object, options: options) else { return nil }
        return String(data: out, encoding: .utf8)
    }

    static func wordCount(_ text: String) -> Int {
        var count = 0
        var inside = false
        for ch in text {
            if ch.isWhitespace || ch.isNewline {
                inside = false
            } else if !inside {
                inside = true
                count += 1
            }
        }
        return count
    }
}

struct TextUtilsTool: View {
    @State private var input = ""
    @State private var output = ""
    @State private var failed = false
    @State private var lastOp = ""

    var body: some View {
        ToolPage(title: T("أدوات النصوص", "Text tools")) {
            VStack(spacing: 10) {
                FieldBox(title: T("النص", "Text"), icon: "text.alignleft", text: $input, multiline: true)
                HStack(spacing: 10) {
                    PasteButton(payloadType: String.self) { items in
                        if let value = items.first { input = value }
                    }
                    .labelStyle(.titleAndIcon)
                    Spacer(minLength: 0)
                    MiniButton(symbol: "xmark") {
                        input = ""
                        output = ""
                        failed = false
                    }
                }
                Text(stats)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .panel()
            opsGrid
            if failed {
                NoticeView(text: T("تعذر تنفيذ العملية على هذا النص", "This operation does not work on this text"),
                           style: "warning")
            }
            if !output.isEmpty { outputCard }
        }
        .onAppear {
            if let value = AppNav.shared.takeHandoff("textools") { input = value }
        }
    }

    private var stats: String {
        let chars = input.count
        let words = TextEngine.wordCount(input)
        let lineCount = input.isEmpty ? 0 : input.components(separatedBy: "\n").count
        var text = String(chars) + T(" حرف · ", " chars · ")
        text += String(words) + T(" كلمة · ", " words · ")
        text += String(lineCount) + T(" سطر", " lines")
        return text
    }

    private var opsGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(TextOp.all) { op in
                Button {
                    run(op)
                } label: {
                    Text(op.title)
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .padding(.horizontal, 6)
                        .background {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(lastOp == op.id ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.06))
                        }
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("الناتج", "Output"), icon: "checkmark.seal.fill")
            Text(output)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = output
                    Haptics.success()
                } label: {
                    ActionChip(title: T("نسخ", "Copy"), icon: "doc.on.doc.fill")
                }
                ShareLink(item: output) {
                    ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
                }
                Button {
                    input = output
                    Haptics.select()
                } label: {
                    ActionChip(title: T("استخدمه", "Use it"), icon: "arrow.up.doc.fill")
                }
            }
        }
        .panel()
    }

    private func run(_ op: TextOp) {
        hideKeyboard()
        lastOp = op.id
        if input.isEmpty {
            output = ""
            failed = true
            return
        }
        if let result = TextEngine.apply(op.id, input) {
            output = result
            failed = false
            Haptics.select()
        } else {
            output = ""
            failed = true
            Haptics.error()
        }
    }
}

// MARK: - Unit converter

struct UnitDef: Identifiable {
    let id: String
    let name: String
    let factor: Double
}

struct UnitGroup: Identifiable {
    let id: String
    let title: String
    let units: [UnitDef]
}

enum UnitCatalog {
    static func groups() -> [UnitGroup] {
        return [
            UnitGroup(id: "length", title: T("الطول", "Length"), units: [
                UnitDef(id: "m", name: T("متر", "Meter"), factor: 1),
                UnitDef(id: "km", name: T("كيلومتر", "Kilometer"), factor: 1000),
                UnitDef(id: "cm", name: T("سنتيمتر", "Centimeter"), factor: 0.01),
                UnitDef(id: "mm", name: T("ملّيمتر", "Millimeter"), factor: 0.001),
                UnitDef(id: "mi", name: T("ميل", "Mile"), factor: 1609.344),
                UnitDef(id: "yd", name: T("ياردة", "Yard"), factor: 0.9144),
                UnitDef(id: "ft", name: T("قدم", "Foot"), factor: 0.3048),
                UnitDef(id: "in", name: T("بوصة", "Inch"), factor: 0.0254)
            ]),
            UnitGroup(id: "weight", title: T("الوزن", "Weight"), units: [
                UnitDef(id: "kg", name: T("كيلوغرام", "Kilogram"), factor: 1),
                UnitDef(id: "g", name: T("غرام", "Gram"), factor: 0.001),
                UnitDef(id: "mg", name: T("ملّيغرام", "Milligram"), factor: 0.000001),
                UnitDef(id: "t", name: T("طن", "Tonne"), factor: 1000),
                UnitDef(id: "lb", name: T("باوند", "Pound"), factor: 0.45359237),
                UnitDef(id: "oz", name: T("أونصة", "Ounce"), factor: 0.028349523125)
            ]),
            UnitGroup(id: "temp", title: T("الحرارة", "Temperature"), units: [
                UnitDef(id: "c", name: T("مئوية °C", "Celsius °C"), factor: 1),
                UnitDef(id: "f", name: T("فهرنهايت °F", "Fahrenheit °F"), factor: 1),
                UnitDef(id: "k", name: T("كلفن K", "Kelvin K"), factor: 1)
            ]),
            UnitGroup(id: "volume", title: T("الحجم", "Volume"), units: [
                UnitDef(id: "l", name: T("لتر", "Liter"), factor: 1),
                UnitDef(id: "ml", name: T("ملّيلتر", "Milliliter"), factor: 0.001),
                UnitDef(id: "m3", name: T("متر مكعب", "Cubic meter"), factor: 1000),
                UnitDef(id: "gal", name: T("غالون أمريكي", "US gallon"), factor: 3.785411784),
                UnitDef(id: "cup", name: T("كوب أمريكي", "US cup"), factor: 0.2365882365),
                UnitDef(id: "floz", name: T("أونصة سائلة", "US fl oz"), factor: 0.0295735295625)
            ]),
            UnitGroup(id: "data", title: T("البيانات", "Data"), units: [
                UnitDef(id: "b", name: T("بايت", "Byte"), factor: 1),
                UnitDef(id: "kb", name: "KB", factor: 1000),
                UnitDef(id: "mb", name: "MB", factor: 1000000),
                UnitDef(id: "gb", name: "GB", factor: 1000000000),
                UnitDef(id: "tb", name: "TB", factor: 1000000000000),
                UnitDef(id: "bit", name: T("بت", "Bit"), factor: 0.125)
            ]),
            UnitGroup(id: "speed", title: T("السرعة", "Speed"), units: [
                UnitDef(id: "ms", name: "m/s", factor: 1),
                UnitDef(id: "kmh", name: "km/h", factor: 0.2777777778),
                UnitDef(id: "mph", name: "mph", factor: 0.44704),
                UnitDef(id: "kn", name: T("عقدة", "Knot"), factor: 0.5144444444)
            ]),
            UnitGroup(id: "area", title: T("المساحة", "Area"), units: [
                UnitDef(id: "m2", name: "m²", factor: 1),
                UnitDef(id: "km2", name: "km²", factor: 1000000),
                UnitDef(id: "ha", name: T("هكتار", "Hectare"), factor: 10000),
                UnitDef(id: "ft2", name: "ft²", factor: 0.09290304),
                UnitDef(id: "ac", name: T("فدّان/أكر", "Acre"), factor: 4046.8564224)
            ]),
            UnitGroup(id: "time", title: T("الوقت", "Time"), units: [
                UnitDef(id: "s", name: T("ثانية", "Second"), factor: 1),
                UnitDef(id: "min", name: T("دقيقة", "Minute"), factor: 60),
                UnitDef(id: "h", name: T("ساعة", "Hour"), factor: 3600),
                UnitDef(id: "d", name: T("يوم", "Day"), factor: 86400),
                UnitDef(id: "w", name: T("أسبوع", "Week"), factor: 604800)
            ])
        ]
    }

    static func toCelsius(_ value: Double, from id: String) -> Double {
        if id == "f" { return (value - 32) * 5 / 9 }
        if id == "k" { return value - 273.15 }
        return value
    }

    static func fromCelsius(_ value: Double, to id: String) -> Double {
        if id == "f" { return value * 9 / 5 + 32 }
        if id == "k" { return value + 273.15 }
        return value
    }

    static func convert(_ value: Double, from: UnitDef, to: UnitDef, group: String) -> Double {
        if group == "temp" {
            let celsius = toCelsius(value, from: from.id)
            return fromCelsius(celsius, to: to.id)
        }
        return value * from.factor / to.factor
    }

    static func format(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 6
        formatter.usesGroupingSeparator = false
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}

struct ConverterTool: View {
    @State private var groupID = "length"
    @State private var fromID = "m"
    @State private var input = "1"
    private let groups: [UnitGroup] = UnitCatalog.groups()

    private var group: UnitGroup {
        for item in groups where item.id == groupID { return item }
        return groups[0]
    }

    private var fromUnit: UnitDef {
        for unit in group.units where unit.id == fromID { return unit }
        return group.units[0]
    }

    private var value: Double? {
        let cleaned = input.asciiDigits.replacingOccurrences(of: ",", with: ".").trimmed
        return Double(cleaned)
    }

    var body: some View {
        ToolPage(title: T("محوّل الوحدات", "Unit converter")) {
            chips
            VStack(spacing: 12) {
                valueField
                MenuPicker(title: T("من", "From"), options: group.units.map { (u: UnitDef) -> String in u.id },
                           label: { (id: String) -> String in unitName(id) }, selection: $fromID)
            }
            .panel()
            results
        }
        .onChange(of: groupID) { _ in
            fromID = group.units[0].id
        }
    }

    private var valueField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(T("القيمة", "Value"), systemImage: "number")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField(T("القيمة", "Value"), text: $input)
                .keyboardType(.numbersAndPunctuation)
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .environment(\.layoutDirection, LayoutDirection.leftToRight)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color.primary.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func unitName(_ id: String) -> String {
        for unit in group.units where unit.id == id { return unit.name }
        return id
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(groups) { item in
                    Button {
                        groupID = item.id
                        Haptics.select()
                    } label: {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .foregroundStyle(groupID == item.id ? Color.white : Color.primary)
                            .background {
                                Capsule().fill(groupID == item.id ? Color.accentColor : Color.primary.opacity(0.08))
                            }
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        if let number = value {
            VStack(spacing: 0) {
                ForEach(group.units) { unit in
                    let converted = UnitCatalog.convert(number, from: fromUnit, to: unit, group: group.id)
                    let text = UnitCatalog.format(converted)
                    Button {
                        UIPasteboard.general.string = text
                        Haptics.success()
                    } label: {
                        HStack {
                            Text(unit.name).font(.subheadline).foregroundStyle(.secondary)
                            Spacer(minLength: 10)
                            Text(text)
                                .font(.system(.body, design: .rounded).weight(.semibold))
                                .foregroundStyle(unit.id == fromUnit.id ? Color.accentColor : Color.primary)
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    if unit.id != group.units.last?.id {
                        Divider().opacity(0.4)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            .glass(24)
            Text(T("اضغط أي نتيجة لنسخها", "Tap any result to copy it"))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            EmptyState(icon: "number", title: T("اكتب رقماً", "Enter a number"),
                       text: T("تظهر التحويلات هنا", "Conversions appear here"))
                .glass(24)
        }
    }
}
