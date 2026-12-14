import SwiftUI
import UIKit
import Photos
import UserNotifications

// MARK: - App

@main
struct MyToolsApp: App {
    init() {
        UNUserNotificationCenter.current().delegate = NotifyDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

// MARK: - Preferences and language

enum Prefs {
    static func string(_ key: String, _ fallback: String) -> String {
        return UserDefaults.standard.string(forKey: key) ?? fallback
    }

    static func bool(_ key: String, _ fallback: Bool) -> Bool {
        if let value = UserDefaults.standard.object(forKey: key) as? Bool { return value }
        return fallback
    }

    static func int(_ key: String, _ fallback: Int) -> Int {
        if let value = UserDefaults.standard.object(forKey: key) as? Int { return value }
        return fallback
    }

    private static let systemIsArabic: Bool = {
        let first = Locale.preferredLanguages.first ?? "en"
        return first.hasPrefix("ar")
    }()

    static var isArabic: Bool {
        let choice = string("lang", "auto")
        if choice == "ar" { return true }
        if choice == "en" { return false }
        return systemIsArabic
    }

    static var timeout: Double {
        return Double(int("timeout", 30))
    }
}

func T(_ ar: String, _ en: String) -> String {
    return Prefs.isArabic ? ar : en
}

var appDirection: LayoutDirection {
    return Prefs.isArabic ? LayoutDirection.rightToLeft : LayoutDirection.leftToRight
}

extension String {
    var trimmed: String {
        return trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var asciiDigits: String {
        var result = ""
        for ch in self {
            switch ch {
            case "٠", "۰": result.append("0")
            case "١", "۱": result.append("1")
            case "٢", "۲": result.append("2")
            case "٣", "۳": result.append("3")
            case "٤", "۴": result.append("4")
            case "٥", "۵": result.append("5")
            case "٦", "۶": result.append("6")
            case "٧", "۷": result.append("7")
            case "٨", "۸": result.append("8")
            case "٩", "۹": result.append("9")
            case "٫": result.append(".")
            default: result.append(ch)
            }
        }
        return result
    }
}

@MainActor
func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                    to: nil, from: nil, for: nil)
}

struct APIError: LocalizedError {
    let message: String
    var errorDescription: String? { return message }
}

// MARK: - Palette

struct Swatch {
    let ar: String
    let en: String
    let color: Color
}

enum Palette {
    static let items: [Swatch] = [
        Swatch(ar: "بنفسجي", en: "Violet", color: Color(red: 0.49, green: 0.30, blue: 1.0)),
        Swatch(ar: "أزرق", en: "Blue", color: Color(red: 0.0, green: 0.48, blue: 1.0)),
        Swatch(ar: "سماوي", en: "Cyan", color: Color(red: 0.12, green: 0.78, blue: 0.92)),
        Swatch(ar: "أخضر", en: "Green", color: Color(red: 0.19, green: 0.74, blue: 0.43)),
        Swatch(ar: "برتقالي", en: "Orange", color: Color(red: 1.0, green: 0.58, blue: 0.1)),
        Swatch(ar: "وردي", en: "Pink", color: Color(red: 1.0, green: 0.30, blue: 0.62)),
        Swatch(ar: "أحمر", en: "Red", color: Color(red: 0.95, green: 0.25, blue: 0.27)),
        Swatch(ar: "ذهبي", en: "Gold", color: Color(red: 0.90, green: 0.70, blue: 0.15))
    ]

    static func color(_ index: Int) -> Color {
        let safe = max(0, min(items.count - 1, index))
        return items[safe].color
    }
}

// MARK: - Haptics

@MainActor
enum Haptics {
    private static let impact = UIImpactFeedbackGenerator(style: .light)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()

    private static var enabled: Bool {
        return Prefs.bool("haptics", true)
    }

    static func tap() {
        if !enabled { return }
        impact.impactOccurred()
        impact.prepare()
    }

    static func select() {
        if !enabled { return }
        selection.selectionChanged()
        selection.prepare()
    }

    static func success() {
        if !enabled { return }
        notification.notificationOccurred(.success)
        notification.prepare()
    }

    static func error() {
        if !enabled { return }
        notification.notificationOccurred(.error)
        notification.prepare()
    }
}

// MARK: - Glass styling

struct GlassModifier: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    private var edge: LinearGradient {
        if scheme == .dark {
            return LinearGradient(colors: [Color.white.opacity(0.26), Color.white.opacity(0.04)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(colors: [Color.white.opacity(0.95), Color.black.opacity(0.10)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var flatFill: LinearGradient {
        if scheme == .dark {
            return LinearGradient(colors: [Color.white.opacity(0.13), Color.white.opacity(0.05)],
                                  startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(colors: [Color.white.opacity(0.88), Color.white.opacity(0.62)],
                              startPoint: .top, endPoint: .bottom)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if Prefs.bool("glassFull", false) {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(edge, lineWidth: 1).allowsHitTesting(false))
        } else {
            content
                .background(shape.fill(flatFill))
                .overlay(shape.strokeBorder(edge, lineWidth: 1).allowsHitTesting(false))
        }
    }
}

extension View {
    func glass(_ radius: CGFloat = 26) -> some View {
        modifier(GlassModifier(radius: radius))
    }

    func panel() -> some View {
        self
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(24)
    }

    func tintFill<S: Shape>(_ shape: S) -> some View {
        self.background {
            ZStack {
                shape.fill(.tint)
                shape.fill(LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.0)],
                                          startPoint: .top, endPoint: .bottom))
            }
        }
    }
}

// MARK: - Background

struct BackgroundView: View {
    @AppStorage("accent") private var accent = 0
    @AppStorage("bg") private var style = "aurora"
    @Environment(\.colorScheme) private var scheme

    private var base: Color {
        if scheme == .dark { return Color(red: 0.04, green: 0.04, blue: 0.09) }
        return Color(red: 0.95, green: 0.95, blue: 0.98)
    }

    var body: some View {
        ZStack {
            base
            if style == "aurora" { glow }
            if style == "gradient" { sweep }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var glow: some View {
        let strength: Double = scheme == .dark ? 0.42 : 0.30
        let first = Palette.color(accent).opacity(strength)
        let second = Palette.color(accent + 2).opacity(strength)
        let third = Palette.color(accent + 5).opacity(strength)
        return ZStack {
            spot(first, UnitPoint(x: 0.15, y: 0.05), 420)
            spot(second, UnitPoint(x: 0.95, y: 0.50), 380)
            spot(third, UnitPoint(x: 0.20, y: 1.0), 400)
        }
    }

    private func spot(_ color: Color, _ center: UnitPoint, _ radius: CGFloat) -> some View {
        RadialGradient(colors: [color, color.opacity(0)], center: center, startRadius: 0, endRadius: radius)
    }

    private var sweep: some View {
        let first = Palette.color(accent).opacity(0.45)
        let second = Palette.color(accent + 3).opacity(0.25)
        return LinearGradient(colors: [first, second, Color.clear],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    var compact = false

    struct Content: View {
        let configuration: ButtonStyleConfiguration
        let compact: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(compact ? Font.subheadline.bold() : Font.headline.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 12 : 16)
                .tintFill(Capsule())
                .opacity(enabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.65), value: configuration.isPressed)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration, compact: compact)
    }
}

/// Plain look with a light press response. Cheap: only scale and opacity.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.bold())
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .glass(18)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct ActionChip: View {
    let title: String
    let icon: String

    var body: some View {
        Label(title, systemImage: icon)
            .font(.subheadline.bold())
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .glass(18)
    }
}

// MARK: - Basic components

struct IconBadge: View {
    let symbol: String
    var size: CGFloat = 44
    var color: Color? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        return Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background { fill(shape) }
    }

    @ViewBuilder
    private func fill(_ shape: RoundedRectangle) -> some View {
        ZStack {
            if let color = color {
                shape.fill(color)
            } else {
                shape.fill(.tint)
            }
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.3), Color.white.opacity(0.0)],
                                      startPoint: .top, endPoint: .bottom))
        }
    }
}

struct ScreenHeader: View {
    let title: String
    let subtitle: String
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 14) {
            if let icon = icon {
                IconBadge(symbol: icon, size: 50)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }
}

struct SectionLabel: View {
    let title: String
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let icon = icon {
                Image(systemName: icon).foregroundStyle(.tint)
            }
            Text(title)
                .font(.footnote.weight(.bold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }
}

struct NoticeView: View {
    let text: String
    var style: String = "info"

    private var color: Color {
        switch style {
        case "success": return Color.green
        case "warning": return Color.orange
        case "error": return Color.red
        default: return Color.blue
        }
    }

    private var symbol: String {
        switch style {
        case "success": return "checkmark.circle.fill"
        case "warning": return "exclamationmark.triangle.fill"
        case "error": return "xmark.octagon.fill"
        default: return "info.circle.fill"
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text)
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.14), in: shape)
        .overlay(shape.strokeBorder(color.opacity(0.35), lineWidth: 1))
    }
}

struct SpinnerRing: View {
    @AppStorage("accent") private var accent = 0
    @State private var spin = false

    var body: some View {
        let colors: [Color] = [Palette.color(accent), Palette.color(accent + 2), Palette.color(accent + 5)]
        return Circle()
            .trim(from: 0, to: 0.7)
            .stroke(AngularGradient(gradient: Gradient(colors: colors), center: .center),
                    style: StrokeStyle(lineWidth: 6, lineCap: .round))
            .frame(width: 56, height: 56)
            .rotationEffect(.degrees(spin ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                    spin = true
                }
            }
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 76, height: 76)
                .background(Circle().fill(Color.primary.opacity(0.06)))
            Text(title).font(.headline)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
    }
}

struct FieldBox: View {
    let title: String
    let icon: String
    @Binding var text: String
    var placeholder: String = ""
    var link = false
    var multiline = false
    var secure = false
    var number = false
    var mono = false

    private var hint: String {
        return placeholder.isEmpty ? title : placeholder
    }

    private var capitalization: TextInputAutocapitalization {
        return (link || mono) ? TextInputAutocapitalization.never : TextInputAutocapitalization.sentences
    }

    private var keyboard: UIKeyboardType {
        if number { return UIKeyboardType.decimalPad }
        if link { return UIKeyboardType.URL }
        return UIKeyboardType.default
    }

    private var fieldFont: Font {
        return mono ? Font.system(.body, design: .monospaced) : Font.body
    }

    private var direction: LayoutDirection {
        if link || mono || number { return LayoutDirection.leftToRight }
        return appDirection
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                input
                if link { pasteButton }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.primary.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    @ViewBuilder
    private var input: some View {
        if secure {
            SecureField(hint, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } else if multiline {
            TextField(hint, text: $text, axis: .vertical)
                .lineLimit(2...8)
                .font(fieldFont)
                .textInputAutocapitalization(capitalization)
                .autocorrectionDisabled(link || mono)
                .environment(\.layoutDirection, mono ? LayoutDirection.leftToRight : appDirection)
                .onChange(of: text) { value in fixQuotes(value) }
        } else {
            TextField(hint, text: $text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(capitalization)
                .autocorrectionDisabled(link || mono)
                .submitLabel(.done)
                .font(fieldFont)
                .environment(\.layoutDirection, direction)
                .onChange(of: text) { value in fixQuotes(value) }
        }
    }

    /// Smart punctuation would turn straight quotes into curly ones and break code and links.
    private func fixQuotes(_ value: String) {
        if !(mono || link) { return }
        var fixed = value
        fixed = fixed.replacingOccurrences(of: "\u{201C}", with: "\"")
        fixed = fixed.replacingOccurrences(of: "\u{201D}", with: "\"")
        fixed = fixed.replacingOccurrences(of: "\u{2018}", with: "'")
        fixed = fixed.replacingOccurrences(of: "\u{2019}", with: "'")
        if fixed != value { text = fixed }
    }

    private var pasteButton: some View {
        PasteButton(payloadType: String.self) { items in
            if let value = items.first { text = value }
        }
        .labelStyle(.iconOnly)
        .buttonBorderShape(.capsule)
    }
}

struct MenuPicker: View {
    let title: String
    let options: [String]
    let label: (String) -> String
    @Binding var selection: String

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(label(option)).tag(option)
                }
            }
            .pickerStyle(.menu)
        }
    }
}

struct ToolPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            BackgroundView()
            ScrollView {
                VStack(spacing: 16) {
                    content
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

struct SheetPage<Content: View>: View {
    let title: String
    var saveTitle: String? = nil
    var canSave = true
    var onSave: (() -> Void)? = nil
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                BackgroundView()
                ScrollView {
                    VStack(spacing: 16) {
                        content
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(T("إغلاق", "Close")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let action = onSave {
                        Button(saveTitle ?? T("حفظ", "Save")) {
                            action()
                            dismiss()
                        }
                        .disabled(!canSave)
                    }
                }
            }
        }
    }
}

// MARK: - Images

enum PhotoSaver {
    static func save(_ image: UIImage) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }
}

extension UIImage {
    func shrunk(to maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height, 1)
        let ratio = min(1, maxSide / longest)
        if ratio >= 1 { return self }
        let target = CGSize(width: size.width * ratio, height: size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            self.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

struct ImageActions: View {
    let image: UIImage
    var onMessage: (String, String) -> Void = { _, _ in }

    var body: some View {
        HStack(spacing: 10) {
            Button { save() } label: {
                ActionChip(title: T("حفظ", "Save"), icon: "square.and.arrow.down.fill")
            }
            ShareLink(item: Image(uiImage: image),
                      preview: SharePreview(T("صورة", "Image"), image: Image(uiImage: image))) {
                ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
            }
            Button { copy() } label: {
                ActionChip(title: T("نسخ", "Copy"), icon: "doc.on.doc.fill")
            }
        }
    }

    private func save() {
        Task {
            do {
                try await PhotoSaver.save(image)
                Haptics.success()
                onMessage(T("تم الحفظ في الصور", "Saved to Photos"), "success")
            } catch {
                Haptics.error()
                onMessage(T("تعذر الحفظ. اسمح للتطبيق بإضافة الصور من إعدادات الآيفون",
                            "Could not save. Allow adding photos in iPhone Settings"), "error")
            }
        }
    }

    private func copy() {
        UIPasteboard.general.image = image
        Haptics.success()
        onMessage(T("تم نسخ الصورة", "Image copied"), "success")
    }
}

// MARK: - Root

struct RootView: View {
    @AppStorage("lang") private var lang = "auto"
    @AppStorage("theme") private var theme = "dark"
    @AppStorage("accent") private var accent = 0
    @AppStorage("textSize") private var textSize = 1
    @AppStorage("glassFull") private var glassFull = false
    @State private var tab = Prefs.int("startTab", 0)
    @State private var showSplash = Prefs.bool("splash", true)
    @ObservedObject private var nav = NavDriver.shared

    private var scheme: ColorScheme? {
        if theme == "light" { return ColorScheme.light }
        if theme == "dark" { return ColorScheme.dark }
        return nil
    }

    private var rebuildKey: String {
        return lang + (glassFull ? "-full" : "-lite")
    }

    var body: some View {
        ZStack {
            MainTabs(tab: $tab)
                .id(rebuildKey)
            if showSplash {
                SplashView {
                    withAnimation(.easeOut(duration: 0.35)) { showSplash = false }
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .modifier(TextScale(level: textSize))
        .environment(\.layoutDirection, appDirection)
        .environment(\.locale, Locale(identifier: Prefs.isArabic ? "ar" : "en"))
        .tint(Palette.color(accent))
        .preferredColorScheme(scheme)
    }
}

struct TextScale: ViewModifier {
    let level: Int

    @ViewBuilder
    func body(content: Content) -> some View {
        if level == 0 {
            content.dynamicTypeSize(.small)
        } else if level == 2 {
            content.dynamicTypeSize(.xxLarge)
        } else {
            content
        }
    }
}

struct MainTabs: View {
    @Binding var tab: Int
    @StateObject private var apiStore = APIStore()
    @ObservedObject private var nav = NavDriver.shared

    var body: some View {
        TabView(selection: $tab) {
            TodayScreen(go: { (index: Int) -> Void in tab = index })
                .tabItem { Label(T("اليوم", "Today"), systemImage: "sun.max.fill") }
                .tag(0)
            AgentScreen()
                .tabItem { Label(T("الوكيل", "Agent"), systemImage: "sparkles") }
                .tag(1)
            APIsScreen()
                .tabItem { Label(T("الـAPIs", "APIs"), systemImage: "curlybraces") }
                .tag(2)
            ToolsScreen()
                .tabItem { Label(T("الأدوات", "Tools"), systemImage: "square.grid.2x2.fill") }
                .tag(3)
            SettingsScreen()
                .tabItem { Label(T("الإعدادات", "Settings"), systemImage: "gearshape.fill") }
                .tag(4)
        }
        .environmentObject(apiStore)
        .onChange(of: nav.request) { request in
            guard let id = request else { return }
            let target = NavCatalog.target(id)
            let wanted = target?.tab ?? NavCatalog.toolsTab
            if tab != wanted {
                withAnimation(.easeInOut(duration: 0.22)) { tab = wanted }
            }
        }
    }
}
