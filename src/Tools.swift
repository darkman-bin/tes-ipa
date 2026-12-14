import SwiftUI
import UIKit
import PhotosUI
import AVFoundation
import Vision
import ImageIO
import NaturalLanguage
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Hub

/// Where an agent navigation request belongs.
enum NavLane {
    case today
    case tools
    case settings
    case none

    static func lane(tab: Int) -> NavLane {
        switch tab {
        case NavCatalog.todayTab: return .today
        case NavCatalog.toolsTab: return .tools
        case NavCatalog.settingsTab: return .settings
        default: return .none
        }
    }

    /// Tab that owns the given agent route.
    static func tab(for id: String) -> Int {
        if let target = NavCatalog.target(id) { return target.tab }
        return NavCatalog.toolsTab
    }
}

struct ToolItem: Identifiable {
    let id: String
    let icon: String
    let color: Int
    let title: String
    let subtitle: String

    static func all() -> [ToolItem] {
        return [
            ToolItem(id: "deploy", icon: "arrow.triangle.2.circlepath.circle.fill", color: 6,
                     title: T("البناء والتحديث", "Build & update"), subtitle: T("GitHub وتنزيل الـIPA", "GitHub and IPA download")),
            ToolItem(id: "studio", icon: "chevron.left.forwardslash.chevron.right", color: 0,
                     title: T("استوديو الكود", "Code studio"), subtitle: T("عدّل وابنِ من الجوال", "Edit and build on the phone")),
            ToolItem(id: "ai", icon: "sparkles", color: 5,
                     title: T("مساعد الذكاء", "AI assistant"), subtitle: T("Claude وعلى الجهاز", "Claude and on-device")),
            ToolItem(id: "voice", icon: "waveform.and.mic", color: 6,
                     title: T("الصوت والنص", "Voice & text"), subtitle: T("فيديو إلى صوت وصوت لنص", "Video to audio, speech to text")),
            ToolItem(id: "prayer", icon: "moon.stars.fill", color: 3,
                     title: T("أوقات الصلاة", "Prayer times"), subtitle: T("عمان مع تنبيهات", "Oman with reminders")),
            ToolItem(id: "json", icon: "curlybraces", color: 1,
                     title: T("أدوات JSON", "JSON tools"), subtitle: T("تنسيق واستعلام ونماذج", "Format, query, models")),
            ToolItem(id: "codec", icon: "lock.open.fill", color: 6,
                     title: T("ترميز وهاش", "Decode & hash"), subtitle: T("JWT وBase64 وURL وUUID", "JWT, Base64, URL, UUID")),
            ToolItem(id: "jsplay", icon: "terminal.fill", color: 4,
                     title: T("ملعب JavaScript", "JS playground"), subtitle: T("شغّل الكود مع console", "Run code with console")),
            ToolItem(id: "snippets", icon: "curlybraces.square.fill", color: 5,
                     title: T("مكتبة المقتطفات", "Snippets"), subtitle: T("احفظ كودك وانسخه", "Save and copy code")),
            ToolItem(id: "qr", icon: "qrcode.viewfinder", color: 1,
                     title: T("رمز QR", "QR code"), subtitle: T("مسح وإنشاء", "Scan and create")),
            ToolItem(id: "scan", icon: "doc.viewfinder", color: 3,
                     title: T("ماسح المستندات", "Document scanner"), subtitle: T("ورق إلى PDF", "Paper to PDF")),
            ToolItem(id: "text", icon: "text.viewfinder", color: 5,
                     title: T("نص وترجمة", "Text & translate"), subtitle: T("من الصور", "From images")),
            ToolItem(id: "clip", icon: "doc.on.clipboard.fill", color: 4,
                     title: T("الحافظة والملاحظات", "Clipboard & notes"), subtitle: T("سجل وملاحظات سريعة", "History and quick notes")),
            ToolItem(id: "images", icon: "photo.stack", color: 3,
                     title: T("صور و PDF", "Images & PDF"), subtitle: T("ضغط وتحويل", "Compress and convert")),
            ToolItem(id: "dates", icon: "calendar", color: 4,
                     title: T("محوّل التاريخ", "Date converter"), subtitle: T("هجري وميلادي والعمر", "Hijri, Gregorian, age")),
            ToolItem(id: "qibla", icon: "location.north.line.fill", color: 2,
                     title: T("اتجاه القبلة", "Qibla"), subtitle: T("بوصلة للكعبة", "Compass to the Kaaba")),
            ToolItem(id: "device", icon: "iphone", color: 2,
                     title: T("معلومات الجهاز", "Device info"), subtitle: T("بطارية وتخزين وشبكة", "Battery, storage, network")),
            ToolItem(id: "password", icon: "key.fill", color: 6,
                     title: T("كلمات السر", "Passwords"), subtitle: T("مولّد قوي", "Strong generator")),
            ToolItem(id: "textools", icon: "textformat.abc", color: 0,
                     title: T("أدوات النصوص", "Text tools"), subtitle: T("تشفير وتنسيق وتنظيف", "Encode, format, clean")),
            ToolItem(id: "convert", icon: "arrow.left.arrow.right", color: 7,
                     title: T("محوّل الوحدات", "Unit converter"), subtitle: T("طول ووزن وحرارة", "Length, weight, temperature"))
        ]
    }
}

struct ToolSection: Identifiable {
    let id: String
    let title: String
    let icon: String
    let items: [ToolItem]
}

struct ToolsScreen: View {
    private let items: [ToolItem] = ToolItem.all()
    @State private var query = ""
    @State private var path: [String] = []
    @ObservedObject private var nav = NavDriver.shared

    private static let groups: [(String, [String])] = [
        ("dev", ["deploy", "studio", "json", "codec", "jsplay", "snippets"]),
        ("ai", ["ai", "voice", "text", "scan"]),
        ("daily", ["prayer", "qibla", "dates", "clip"])
    ]

    private func sectionTitle(_ id: String) -> (String, String) {
        switch id {
        case "dev": return (T("التطوير", "Development"), "chevron.left.forwardslash.chevron.right")
        case "ai": return (T("الذكاء والصوت والنص", "AI, voice & text"), "sparkles")
        case "daily": return (T("يومي", "Daily"), "sun.max.fill")
        default: return (T("أدوات عامة", "Utilities"), "wrench.and.screwdriver.fill")
        }
    }

    private var sections: [ToolSection] {
        var used = Set<String>()
        var out: [ToolSection] = []
        for group in ToolsScreen.groups {
            let found = group.1.compactMap { id in items.first(where: { $0.id == id }) }
            for item in found { used.insert(item.id) }
            if found.isEmpty { continue }
            let head = sectionTitle(group.0)
            out.append(ToolSection(id: group.0, title: head.0, icon: head.1, items: found))
        }
        let rest = items.filter { !used.contains($0.id) }
        if !rest.isEmpty {
            let head = sectionTitle("other")
            out.append(ToolSection(id: "other", title: head.0, icon: head.1, items: rest))
        }
        return out
    }

    private var matches: [ToolItem] {
        let needle = query.trimmed.lowercased()
        return items.filter { ($0.title + " " + $0.subtitle).lowercased().contains(needle) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                BackgroundView()
                ScrollView {
                    VStack(spacing: 16) {
                        ScreenHeader(title: T("الأدوات", "Tools"),
                                     subtitle: String(items.count) + T(" أداة في مكان واحد", " tools in one place"),
                                     icon: "square.grid.2x2.fill")
                        searchField
                        if query.trimmed.isEmpty {
                            ForEach(sections) { section in
                                VStack(alignment: .leading, spacing: 10) {
                                    SectionLabel(title: section.title, icon: section.icon)
                                        .padding(.horizontal, 4)
                                    grid(section.items)
                                }
                            }
                        } else if matches.isEmpty {
                            EmptyState(icon: "magnifyingglass", title: T("ما لقيت أداة", "No tool found"),
                                       text: T("جرّب كلمة ثانية", "Try another word"))
                        } else {
                            grid(matches)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                destination(id)
            }
        }
        .onChange(of: nav.request) { request in
            applyNav(request)
        }
        .onAppear {
            // The tab may be created after the request arrived (tab switch), so catch it here too.
            applyNav(nav.request)
        }
    }

    private func applyNav(_ request: String?) {
        guard let id = request else { return }
        let lane = NavLane.lane(tab: NavLane.tab(for: id))
        if lane == .tools {
            if let route = NavCatalog.target(id)?.route {
                path = [route]
            } else if id == "tools" {
                path = []
            }
            nav.consume(id)
            return
        }
        if lane == .none && !path.isEmpty { path = [] }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(T("ابحث عن أداة", "Search tools"), text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .glass(18)
    }

    private func grid(_ list: [ToolItem]) -> some View {
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(list) { item in
                NavigationLink(value: item.id) {
                    tile(item)
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private func tile(_ item: ToolItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            IconBadge(symbol: item.icon, size: 42, color: Palette.color(item.color))
            Spacer(minLength: 0)
            Text(item.title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(item.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .glass(22)
    }

    @ViewBuilder
    private func destination(_ id: String) -> some View {
        ToolRouter.view(id)
    }
}

enum ToolRouter {
    @ViewBuilder
    static func view(_ id: String) -> some View {
        switch id {
        case "deploy": DeployTool()
        case "studio": StudioTool()
        case "ai": AIChatTool()
        case "voice": VoiceTool()
        case "prayer": PrayerTool()
        case "json": JSONStudio()
        case "codec": CodecTool()
        case "jsplay": JSPlayTool()
        case "snippets": SnippetsTool()
        case "qr": QRTool()
        case "scan": DocScanTool()
        case "text": TextTranslateTool()
        case "clip": ClipboardTool()
        case "images": ImagesTool()
        case "dates": DatesTool()
        case "qibla": QiblaTool()
        case "device": DeviceTool()
        case "password": PasswordTool()
        case "textools": TextUtilsTool()
        case "convert": ConverterTool()
        default:
            if id.hasPrefix("snip:") {
                SnippetDetail(snippetID: UUID(uuidString: String(id.dropFirst(5))) ?? UUID())
            } else if id.hasPrefix("studio:") {
                StudioEditor.from(id)
            } else {
                EmptyView()
            }
        }
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: - QR code

struct QRTool: View {
    @State private var mode = 0

    var body: some View {
        ToolPage(title: T("رمز QR", "QR code")) {
            Picker("", selection: $mode) {
                Text(T("مسح", "Scan")).tag(0)
                Text(T("إنشاء", "Create")).tag(1)
            }
            .pickerStyle(.segmented)
            if mode == 0 {
                QRScanPanel()
            } else {
                QRCreatePanel()
            }
        }
    }
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var finished = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black
        configure()
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        let wanted: [AVMetadataObject.ObjectType] = [.qr, .ean13, .ean8, .code128, .code39, .pdf417, .aztec, .dataMatrix, .upce]
        var types: [AVMetadataObject.ObjectType] = []
        for type in output.availableMetadataObjectTypes where wanted.contains(type) {
            types.append(type)
        }
        output.metadataObjectTypes = types
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        finished = false
        let running = session
        DispatchQueue.global(qos: .userInitiated).async {
            if !running.isRunning { running.startRunning() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let running = session
        DispatchQueue.global(qos: .userInitiated).async {
            if running.isRunning { running.stopRunning() }
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        if finished { return }
        guard let item = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = item.stringValue else { return }
        finished = true
        onCode?(value)
    }
}

struct ScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.onCode = onCode
        return controller
    }

    func updateUIViewController(_ controller: ScannerController, context: Context) {}
}

enum QRReader {
    static func read(_ image: UIImage) async -> [String] {
        return await Task.detached(priority: .userInitiated) { () -> [String] in
            guard let cg = image.cgImage else { return [] }
            let request = VNDetectBarcodesRequest()
            let orientation = CGImagePropertyOrientation(image.imageOrientation)
            let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
            try? handler.perform([request])
            var found: [String] = []
            for item in request.results ?? [] {
                if let text = item.payloadStringValue { found.append(text) }
            }
            return found
        }.value
    }
}

struct QRScanPanel: View {
    @State private var result: String? = nil
    @State private var token = 0
    @State private var photo: PhotosPickerItem? = nil
    @State private var message: String? = nil

    var body: some View {
        VStack(spacing: 14) {
            camera
            Text(T("وجّه الكاميرا نحو الرمز. إذا لم تظهر الصورة اسمح للتطبيق بالكاميرا من إعدادات الآيفون.",
                   "Point the camera at a code. If nothing shows, allow camera access in iPhone Settings."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            PhotosPicker(selection: $photo, matching: .images) {
                ActionChip(title: T("قراءة الرمز من صورة", "Read a code from a photo"), icon: "photo")
            }
            if let message = message {
                NoticeView(text: message, style: "warning")
            }
            if let value = result {
                resultCard(value)
            }
        }
        .onChange(of: photo) { item in
            guard let item = item else { return }
            photo = nil
            Task { await decode(item) }
        }
    }

    private var camera: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return ZStack {
            ScannerView { code in
                result = code
                Haptics.success()
            }
            .id(token)
            shape
                .strokeBorder(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [14, 10]))
                .padding(36)
        }
        .frame(height: 320)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
    }

    private func resultCard(_ value: String) -> some View {
        let link = URL(string: value)
        let isLink = link?.scheme?.hasPrefix("http") ?? false
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("النتيجة", "Result"), icon: "checkmark.seal.fill")
            Text(value)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = value
                    Haptics.success()
                } label: {
                    ActionChip(title: T("نسخ", "Copy"), icon: "doc.on.doc.fill")
                }
                if isLink, let url = link {
                    Link(destination: url) {
                        ActionChip(title: T("فتح", "Open"), icon: "safari.fill")
                    }
                }
                ShareLink(item: value) {
                    ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
                }
            }
            Button {
                result = nil
                token += 1
            } label: {
                Label(T("مسح رمز آخر", "Scan another"), systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
        }
        .panel()
    }

    private func decode(_ item: PhotosPickerItem) async {
        message = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            message = T("تعذر قراءة الصورة", "Could not read the image")
            return
        }
        let codes = await QRReader.read(image)
        if let first = codes.first {
            result = first
            Haptics.success()
        } else {
            message = T("لم أجد رمزاً داخل الصورة", "No code found in the image")
            Haptics.error()
        }
    }
}

enum QRMaker {
    private static let context = CIContext()

    static func image(_ text: String) -> UIImage? {
        if text.isEmpty { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        let margin: CGFloat = 48
        let width = CGFloat(cg.width)
        let height = CGFloat(cg.height)
        let size = CGSize(width: width + margin * 2, height: height + margin * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { drawing in
            UIColor.white.setFill()
            drawing.fill(CGRect(origin: CGPoint.zero, size: size))
            drawing.cgContext.interpolationQuality = .none
            UIImage(cgImage: cg).draw(in: CGRect(x: margin, y: margin, width: width, height: height))
        }
    }
}

struct QRCreatePanel: View {
    @State private var kind = "text"
    @State private var text = ""
    @State private var ssid = ""
    @State private var password = ""
    @State private var security = "WPA"
    @State private var phone = ""
    @State private var email = ""
    @State private var note: String? = nil
    @State private var noteStyle = "info"

    private func escaped(_ value: String) -> String {
        var result = ""
        for ch in value {
            if ch == "\\" || ch == ";" || ch == "," || ch == ":" || ch == "\"" { result.append("\\") }
            result.append(ch)
        }
        return result
    }

    private var payload: String {
        switch kind {
        case "wifi":
            if ssid.isEmpty { return "" }
            var code = "WIFI:T:" + security
            code += ";S:" + escaped(ssid)
            code += ";P:" + escaped(password)
            return code + ";;"
        case "phone":
            return phone.isEmpty ? "" : "tel:" + phone.asciiDigits
        case "email":
            return email.isEmpty ? "" : "mailto:" + email
        default:
            return text
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Picker("", selection: $kind) {
                Text(T("نص/رابط", "Text/Link")).tag("text")
                Text("Wi-Fi").tag("wifi")
                Text(T("هاتف", "Phone")).tag("phone")
                Text(T("بريد", "Email")).tag("email")
            }
            .pickerStyle(.segmented)
            form
            preview
        }
    }

    @ViewBuilder
    private var form: some View {
        VStack(spacing: 14) {
            switch kind {
            case "wifi":
                FieldBox(title: T("اسم الشبكة", "Network name"), icon: "wifi", text: $ssid)
                FieldBox(title: T("كلمة السر", "Password"), icon: "key.fill", text: $password, mono: true)
                MenuPicker(title: T("الأمان", "Security"), options: ["WPA", "WEP", "nopass"],
                           label: { $0 }, selection: $security)
            case "phone":
                FieldBox(title: T("رقم الهاتف", "Phone number"), icon: "phone.fill", text: $phone, number: true)
            case "email":
                FieldBox(title: T("البريد", "Email"), icon: "envelope.fill", text: $email, link: true)
            default:
                FieldBox(title: T("النص أو الرابط", "Text or link"), icon: "text.alignleft", text: $text,
                         multiline: true)
            }
        }
        .panel()
    }

    @ViewBuilder
    private var preview: some View {
        if let image = QRMaker.image(payload) {
            VStack(spacing: 12) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                ImageActions(image: image) { message, style in
                    note = message
                    noteStyle = style
                }
                if let note = note {
                    NoticeView(text: note, style: noteStyle)
                }
            }
            .panel()
        } else {
            EmptyState(icon: "qrcode", title: T("اكتب بياناتك", "Enter your data"),
                       text: T("يظهر الرمز هنا فور الكتابة", "The code appears here as you type"))
                .glass(24)
        }
    }
}

// MARK: - Text from images and translation

struct LangOption: Identifiable {
    let id: String
    let ar: String
    let en: String
    let voice: String

    var title: String {
        return Prefs.isArabic ? ar : en
    }

    static let all: [LangOption] = [
        LangOption(id: "ar", ar: "العربية", en: "Arabic", voice: "ar-SA"),
        LangOption(id: "en", ar: "الإنجليزية", en: "English", voice: "en-US"),
        LangOption(id: "fr", ar: "الفرنسية", en: "French", voice: "fr-FR"),
        LangOption(id: "es", ar: "الإسبانية", en: "Spanish", voice: "es-ES"),
        LangOption(id: "de", ar: "الألمانية", en: "German", voice: "de-DE"),
        LangOption(id: "tr", ar: "التركية", en: "Turkish", voice: "tr-TR"),
        LangOption(id: "ru", ar: "الروسية", en: "Russian", voice: "ru-RU"),
        LangOption(id: "hi", ar: "الهندية", en: "Hindi", voice: "hi-IN"),
        LangOption(id: "ur", ar: "الأردية", en: "Urdu", voice: "ur-PK"),
        LangOption(id: "fa", ar: "الفارسية", en: "Persian", voice: "fa-IR"),
        LangOption(id: "it", ar: "الإيطالية", en: "Italian", voice: "it-IT"),
        LangOption(id: "pt", ar: "البرتغالية", en: "Portuguese", voice: "pt-PT"),
        LangOption(id: "ja", ar: "اليابانية", en: "Japanese", voice: "ja-JP"),
        LangOption(id: "ko", ar: "الكورية", en: "Korean", voice: "ko-KR"),
        LangOption(id: "zh-CN", ar: "الصينية", en: "Chinese", voice: "zh-CN")
    ]
}

enum OCR {
    static func read(_ image: UIImage) async -> String {
        return await Task.detached(priority: .userInitiated) { () -> String in
            guard let cg = image.cgImage else { return "" }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            let orientation = CGImagePropertyOrientation(image.imageOrientation)
            let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
            try? handler.perform([request])
            var lines: [String] = []
            for item in request.results ?? [] {
                if let best = item.topCandidates(1).first { lines.append(best.string) }
            }
            return lines.joined(separator: "\n")
        }.value
    }
}

enum Translator {
    static func detect(_ text: String) -> String {
        let raw = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "und"
        if raw == "und" { return "Autodetect" }
        if raw.hasPrefix("zh") { return "zh-CN" }
        return raw
    }

    static func chunks(_ text: String, limit: Int) -> [String] {
        var result: [String] = []
        var current = ""
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmed
            if line.isEmpty { continue }
            var pieces: [String] = []
            if line.count <= limit {
                pieces = [line]
            } else {
                var buffer = ""
                for word in line.split(separator: " ") {
                    if buffer.count + word.count + 1 > limit && !buffer.isEmpty {
                        pieces.append(buffer)
                        buffer = String(word)
                    } else {
                        buffer = buffer.isEmpty ? String(word) : buffer + " " + String(word)
                    }
                }
                if !buffer.isEmpty { pieces.append(buffer) }
            }
            for piece in pieces {
                if current.count + piece.count + 1 > limit && !current.isEmpty {
                    result.append(current)
                    current = piece
                } else {
                    current = current.isEmpty ? piece : current + "\n" + piece
                }
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    static func translate(_ text: String, to target: String) async throws -> String {
        let source = detect(text)
        if source == target { return text }
        var output: [String] = []
        for chunk in chunks(text, limit: 400) {
            guard var parts = URLComponents(string: "https://api.mymemory.translated.net/get") else {
                throw APIError(message: T("رابط غير صالح", "Invalid URL"))
            }
            parts.queryItems = [
                URLQueryItem(name: "q", value: chunk),
                URLQueryItem(name: "langpair", value: source + "|" + target)
            ]
            let encoded = parts.percentEncodedQuery ?? ""
            parts.percentEncodedQuery = encoded.replacingOccurrences(of: "+", with: "%2B")
            guard let url = parts.url else {
                throw APIError(message: T("رابط غير صالح", "Invalid URL"))
            }
            let net = try await Net.send(URLRequest(url: url))
            guard let root = net.json as? [String: Any],
                  let data = root["responseData"] as? [String: Any],
                  let translated = data["translatedText"] as? String else {
                throw APIError(message: T("رد غير متوقع من خدمة الترجمة", "Unexpected answer from the translation service"))
            }
            let status = JSONTool.string(root["responseStatus"])
            if status != "200" && status != "" {
                throw APIError(message: translated)
            }
            output.append(translated)
        }
        return output.joined(separator: "\n")
    }
}

enum Speaker {
    private static let synthesizer = AVSpeechSynthesizer()

    static func speak(_ text: String, voice: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: voice)
        synthesizer.speak(utterance)
    }
}

struct TextTranslateTool: View {
    @State private var text = ""
    @State private var translated = ""
    @State private var target = "ar"
    @State private var photo: PhotosPickerItem? = nil
    @State private var busy = false
    @State private var note: String? = nil
    @State private var noteStyle = "info"

    private var targetVoice: String {
        for option in LangOption.all where option.id == target { return option.voice }
        return "en-US"
    }

    var body: some View {
        ToolPage(title: T("نص وترجمة", "Text & translate")) {
            sources
            inputCard
            translateCard
            if let note = note {
                NoticeView(text: note, style: noteStyle)
            }
            if !translated.isEmpty { resultCard }
        }
        .onChange(of: photo) { item in
            guard let item = item else { return }
            photo = nil
            Task { await load(item) }
        }
    }

    private var sources: some View {
        HStack(spacing: 10) {
            PhotosPicker(selection: $photo, matching: .images) {
                ActionChip(title: T("من صورة", "From photo"), icon: "photo")
            }
            Button {
                if let image = UIPasteboard.general.image {
                    read(image)
                } else {
                    show(T("لا توجد صورة في الحافظة", "No image in the clipboard"), "warning")
                }
            } label: {
                ActionChip(title: T("من الحافظة", "From clipboard"), icon: "doc.on.clipboard")
            }
        }
    }

    private var inputCard: some View {
        VStack(spacing: 12) {
            FieldBox(title: T("النص", "Text"), icon: "text.alignleft", text: $text, multiline: true)
            HStack(spacing: 10) {
                PasteButton(payloadType: String.self) { items in
                    if let value = items.first { text = value }
                }
                .labelStyle(.titleAndIcon)
                Spacer(minLength: 0)
                MiniButton(symbol: "xmark") {
                    text = ""
                    translated = ""
                }
                MiniButton(symbol: "doc.on.doc") {
                    UIPasteboard.general.string = text
                    Haptics.success()
                }
            }
            if busy {
                SpinnerRing().scaleEffect(0.6)
            }
        }
        .panel()
    }

    private var translateCard: some View {
        VStack(spacing: 12) {
            HStack {
                Text(T("الترجمة إلى", "Translate to"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Picker(T("اللغة", "Language"), selection: $target) {
                    ForEach(LangOption.all) { option in
                        Text(option.title).tag(option.id)
                    }
                }
                .pickerStyle(.menu)
            }
            Button {
                translate()
            } label: {
                Label(T("ترجم", "Translate"), systemImage: "character.bubble.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(busy || text.trimmed.isEmpty)
            Text(T("الترجمة تحتاج إنترنت وتُرسل النص إلى خدمة MyMemory",
                   "Translation needs internet and sends the text to the MyMemory service"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .panel()
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("الترجمة", "Translation"), icon: "character.bubble.fill")
            Text(translated)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = translated
                    Haptics.success()
                } label: {
                    ActionChip(title: T("نسخ", "Copy"), icon: "doc.on.doc.fill")
                }
                ShareLink(item: translated) {
                    ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
                }
                Button {
                    Speaker.speak(translated, voice: targetVoice)
                } label: {
                    ActionChip(title: T("استماع", "Listen"), icon: "speaker.wave.2.fill")
                }
            }
        }
        .panel()
    }

    private func show(_ message: String, _ style: String) {
        note = message
        noteStyle = style
    }

    private func load(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            show(T("تعذر قراءة الصورة", "Could not read the image"), "error")
            return
        }
        read(image)
    }

    private func read(_ image: UIImage) {
        busy = true
        note = nil
        Task {
            let recognized = await OCR.read(image)
            busy = false
            if recognized.trimmed.isEmpty {
                show(T("لم أجد نصاً في الصورة", "No text found in the image"), "warning")
                Haptics.error()
            } else {
                text = recognized
                translated = ""
                Haptics.success()
            }
        }
    }

    private func translate() {
        hideKeyboard()
        let source = text.trimmed
        if source.isEmpty { return }
        busy = true
        note = nil
        Task {
            do {
                translated = try await Translator.translate(source, to: target)
                Haptics.success()
            } catch let failure as APIError {
                show(failure.message, "error")
                Haptics.error()
            } catch {
                show(T("تعذر الاتصال: ", "Connection failed: ") + error.localizedDescription, "error")
                Haptics.error()
            }
            busy = false
        }
    }
}

// MARK: - Clipboard and notes

struct Clip: Codable, Identifiable, Hashable {
    var id = UUID()
    var text = ""
    var title = ""
    var date = Date()
    var pinned = false
    var isNote = false
}

@MainActor
final class ClipStore: ObservableObject {
    static let shared = ClipStore()
    @Published var items: [Clip] = []
    private let storageKey = "clips.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let list = try? JSONDecoder().decode([Clip].self, from: data) {
            items = list
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    func addClip(_ text: String) {
        let value = text.trimmed
        if value.isEmpty { return }
        if let index = items.firstIndex(where: { !$0.isNote && $0.text == value }) {
            var existing = items.remove(at: index)
            existing.date = Date()
            items.insert(existing, at: 0)
        } else {
            items.insert(Clip(text: value, date: Date()), at: 0)
        }
        var plain = 0
        var kept: [Clip] = []
        for item in items {
            if item.isNote || item.pinned {
                kept.append(item)
            } else if plain < 100 {
                plain += 1
                kept.append(item)
            }
        }
        items = kept
        save()
    }

    func upsert(_ clip: Clip) {
        if let index = items.firstIndex(where: { $0.id == clip.id }) {
            items[index] = clip
        } else {
            items.insert(clip, at: 0)
        }
        save()
    }

    func togglePin(_ clip: Clip) {
        if let index = items.firstIndex(where: { $0.id == clip.id }) {
            items[index].pinned.toggle()
            save()
        }
    }

    func delete(_ clip: Clip) {
        items.removeAll { $0.id == clip.id }
        save()
    }

    func clear(notes: Bool) {
        items.removeAll { $0.isNote == notes && !$0.pinned }
        save()
    }
}

struct ClipboardTool: View {
    @ObservedObject private var store = ClipStore.shared
    @State private var mode = 0
    @State private var query = ""
    @State private var editing: Clip? = nil
    @State private var note: String? = nil
    @State private var confirmClear = false

    private var filtered: [Clip] {
        let wantNotes = mode == 1
        var base: [Clip] = []
        for item in store.items where item.isNote == wantNotes {
            base.append(item)
        }
        let needle = query.trimmed
        if !needle.isEmpty {
            base = base.filter { (item: Clip) -> Bool in
                return item.text.localizedCaseInsensitiveContains(needle)
                    || item.title.localizedCaseInsensitiveContains(needle)
            }
        }
        return base.sorted { (a: Clip, b: Clip) -> Bool in
            if a.pinned != b.pinned { return a.pinned }
            return a.date > b.date
        }
    }

    var body: some View {
        ToolPage(title: T("الحافظة والملاحظات", "Clipboard & notes")) {
            Picker("", selection: $mode) {
                Text(T("الحافظة", "Clipboard")).tag(0)
                Text(T("ملاحظات", "Notes")).tag(1)
            }
            .pickerStyle(.segmented)
            adder
            FieldBox(title: T("بحث", "Search"), icon: "magnifyingglass", text: $query)
            if let note = note {
                NoticeView(text: note, style: "success")
            }
            if filtered.isEmpty {
                EmptyState(icon: mode == 0 ? "doc.on.clipboard" : "note.text",
                           title: T("لا يوجد شيء هنا", "Nothing here yet"),
                           text: mode == 0
                               ? T("اضغط «لصق» لحفظ ما نسخته", "Tap Paste to save what you copied")
                               : T("اضغط «ملاحظة جديدة» للبدء", "Tap New note to start"))
                    .glass(24)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(filtered) { item in
                        row(item)
                    }
                }
                clearButton
            }
        }
        .sheet(item: $editing) { clip in
            NoteEditor(initial: clip) { saved in store.upsert(saved) }
        }
        .alert(T("مسح السجل؟", "Clear this list?"), isPresented: $confirmClear) {
            Button(T("مسح", "Clear"), role: .destructive) { store.clear(notes: mode == 1) }
            Button(T("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(T("العناصر المثبتة لن تُحذف", "Pinned items are kept"))
        }
    }

    @ViewBuilder
    private var adder: some View {
        if mode == 0 {
            VStack(spacing: 8) {
                HStack {
                    PasteButton(payloadType: String.self) { items in
                        if let value = items.first {
                            store.addClip(value)
                            Haptics.success()
                        }
                    }
                    .labelStyle(.titleAndIcon)
                    Spacer(minLength: 0)
                }
                Text(T("آيفون لا يسمح بمراقبة الحافظة في الخلفية، لذلك احفظ ما تنسخه بزر اللصق.",
                       "iPhone does not allow watching the clipboard in the background, so save items with the Paste button."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .panel()
        } else {
            Button {
                editing = Clip(isNote: true)
            } label: {
                Label(T("ملاحظة جديدة", "New note"), systemImage: "square.and.pencil")
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private var clearButton: some View {
        Button(role: .destructive) {
            confirmClear = true
        } label: {
            Label(T("مسح القائمة", "Clear list"), systemImage: "trash")
                .font(.subheadline.bold())
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .glass(18)
        }
    }

    private func row(_ item: Clip) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if item.pinned {
                    Image(systemName: "pin.fill").font(.caption).foregroundStyle(.tint)
                }
                if !item.title.isEmpty {
                    Text(item.title).font(.subheadline.weight(.bold)).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(item.date, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(item.text)
                .font(.callout)
                .lineLimit(5)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                MiniButton(symbol: "doc.on.doc") {
                    UIPasteboard.general.string = item.text
                    Haptics.success()
                    note = T("تم النسخ", "Copied")
                }
                MiniButton(symbol: item.pinned ? "pin.slash" : "pin") {
                    store.togglePin(item)
                }
                if item.isNote {
                    MiniButton(symbol: "pencil") { editing = item }
                }
                ShareLink(item: item.text) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.07), in: Circle())
                }
                Spacer(minLength: 0)
                MiniButton(symbol: "trash", color: Color.red) { store.delete(item) }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(20)
    }
}

struct NoteEditor: View {
    @State private var clip: Clip
    let onSave: (Clip) -> Void

    init(initial: Clip, onSave: @escaping (Clip) -> Void) {
        _clip = State(initialValue: initial)
        self.onSave = onSave
    }

    var body: some View {
        SheetPage(title: T("ملاحظة", "Note"),
                  canSave: !clip.text.trimmed.isEmpty,
                  onSave: {
                      var saved = clip
                      saved.date = Date()
                      onSave(saved)
                  }) {
            FieldBox(title: T("العنوان (اختياري)", "Title (optional)"), icon: "textformat", text: $clip.title)
                .panel()
            FieldBox(title: T("الملاحظة", "Note"), icon: "note.text", text: $clip.text, multiline: true)
                .panel()
        }
    }
}
