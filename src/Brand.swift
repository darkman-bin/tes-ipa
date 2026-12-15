import SwiftUI
import UIKit

enum Brand {
    static let name = "Darkman Hub"
    static let maker = "darkman"

    static var version: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String) ?? "3.0"
    }

    static var build: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleVersion"] as? String) ?? "3"
    }

    static var year: String {
        return String(Calendar.current.component(.year, from: Date()))
    }

    static var creditLine: String {
        return T("صُنع بواسطة ", "Designed & developed by ") + maker
    }
}

// MARK: - App icons

struct AppIconChoice: Identifiable {
    let id: String
    let alternate: String?
    let file: String
    let title: String
}

@MainActor
enum AppIcons {
    static var all: [AppIconChoice] {
        return [
            AppIconChoice(id: "Violet", alternate: nil, file: "AppIcon60x60", title: T("بنفسجي", "Violet")),
            AppIconChoice(id: "Midnight", alternate: "Midnight", file: "IconMidnight60x60", title: T("منتصف الليل", "Midnight")),
            AppIconChoice(id: "Sunset", alternate: "Sunset", file: "IconSunset60x60", title: T("غروب", "Sunset")),
            AppIconChoice(id: "Emerald", alternate: "Emerald", file: "IconEmerald60x60", title: T("زمردي", "Emerald")),
            AppIconChoice(id: "Gold", alternate: "Gold", file: "IconGold60x60", title: T("ذهبي", "Gold")),
            AppIconChoice(id: "Light", alternate: "Light", file: "IconLight60x60", title: T("فاتح", "Light")),
            AppIconChoice(id: "Hub", alternate: "Hub", file: "IconHub60x60", title: T("المحور", "Hub"))
        ]
    }

    private static var cache: [String: UIImage] = [:]

    static func image(_ file: String) -> UIImage? {
        if let known = cache[file] { return known }
        for suffix in ["@3x", "@2x", ""] {
            if let path = Bundle.main.path(forResource: file + suffix, ofType: "png"),
               let image = UIImage(contentsOfFile: path) {
                cache[file] = image
                return image
            }
        }
        return nil
    }

    static var current: AppIconChoice {
        let name = UIApplication.shared.alternateIconName
        return all.first(where: { $0.alternate == name }) ?? all[0]
    }
}

// MARK: - Logo

struct LogoMark: View {
    let size: CGFloat
    var file: String? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        return Group {
            if let image = AppIcons.image(file ?? AppIcons.current.file) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.50, green: 0.33, blue: 1.0),
                                            Color(red: 0.06, green: 0.05, blue: 0.23)],
                                   startPoint: .top, endPoint: .bottom)
                    Text("</>")
                        .font(.system(size: size * 0.36, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    }
}

// MARK: - Splash

struct SplashView: View {
    let onDone: () -> Void
    @AppStorage("accent") private var accent = 0
    @State private var appear = false
    @State private var glow = false

    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.03, blue: 0.07)
                .ignoresSafeArea()
            RadialGradient(colors: [Palette.color(accent).opacity(glow ? 0.40 : 0.18), Color.clear],
                           center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: 300)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer()
                LogoMark(size: 116)
                    .shadow(color: Palette.color(accent).opacity(0.45), radius: glow ? 26 : 8)
                    .scaleEffect(appear ? 1 : 0.86)
                    .opacity(appear ? 1 : 0)
                Text(Brand.name)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white)
                    .padding(.top, 22)
                    .opacity(appear ? 1 : 0)
                    .offset(y: appear ? 0 : 8)
                Text(T("كل أدواتك في مكان واحد", "All your tools in one place"))
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.6))
                    .padding(.top, 6)
                    .opacity(appear ? 1 : 0)
                Spacer()
                HStack(spacing: 6) {
                    Text(T("من", "from"))
                        .foregroundStyle(Color.white.opacity(0.5))
                    Text(Brand.maker)
                        .fontWeight(.heavy)
                        .tracking(1.5)
                        .foregroundStyle(Color.white)
                }
                .font(.system(size: 17, design: .rounded))
                .opacity(appear ? 1 : 0)
                .padding(.bottom, 36)
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { appear = true }
            withAnimation(.easeInOut(duration: 0.9)) { glow = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { onDone() }
        }
    }
}

// MARK: - Icon picker

struct AppIconPicker: View {
    @State private var selected = ""
    @State private var problem: String? = nil

    private let columns = [GridItem(.adaptive(minimum: 72), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(AppIcons.all) { choice in
                    Button {
                        apply(choice)
                    } label: {
                        VStack(spacing: 6) {
                            LogoMark(size: 60, file: choice.file)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 60 * 0.225 + 4, style: .continuous)
                                        .strokeBorder(Color.accentColor, lineWidth: selected == choice.id ? 2.5 : 0)
                                        .padding(-4)
                                )
                            Text(choice.title)
                                .font(.caption2.weight(selected == choice.id ? .bold : .regular))
                                .foregroundStyle(selected == choice.id ? Color.primary : Color.secondary)
                                .lineLimit(1)
                        }
                        .padding(.top, 4)
                    }
                    .buttonStyle(PressStyle())
                }
            }
            if let message = problem {
                NoticeView(text: message, style: "warning")
            }
        }
        .padding(.vertical, 6)
        .onAppear { selected = AppIcons.current.id }
    }

    private func apply(_ choice: AppIconChoice) {
        if choice.id == selected { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            problem = T("هذا الجهاز لا يدعم تغيير الأيقونة", "This device cannot change the icon")
            return
        }
        Haptics.select()
        UIApplication.shared.setAlternateIconName(choice.alternate) { error in
            Task { @MainActor in
                if let error = error {
                    problem = T("تعذر تغيير الأيقونة: ", "Could not change the icon: ") + error.localizedDescription
                } else {
                    problem = nil
                    selected = choice.id
                }
            }
        }
    }
}

// MARK: - About

struct ChangeItem: Identifiable {
    let id: Int
    let icon: String
    let text: String
}

struct AboutSheet: View {
    private var changes: [ChangeItem] {
        return [
            ChangeItem(id: 27, icon: "hand.tap.fill",
                       text: T("الوكيل يتحكم بالتطبيق كامل: يفتح أي شاشة أو قسم، يغيّر أي إعداد، يضيف ويعدّل الـAPIs، ويدير الملاحظات والتذكيرات", "The agent controls the whole app: opens any screen or section, changes any setting, adds and edits APIs, and manages notes and reminders")),
            ChangeItem(id: 26, icon: "hand.raised.fill",
                       text: T("قسم «الأذونات» في الإعدادات يعرض حالة كل إذن ويطلبه بضغطة", "A Permissions section in Settings shows every permission and asks for it in one tap")),
            ChangeItem(id: 25, icon: "square.and.arrow.down",
                       text: T("استيراد APIs أذكى: يقبل JSON ناقص أو بأسماء حقول مختلفة", "Smarter API import: accepts JSON with missing or differently named keys")),
            ChangeItem(id: 24, icon: "text.bubble.fill",
                       text: T("جلسات للوكيل: محادثات متعددة مع بحث وإعادة تسمية وحذف", "Agent sessions: many chats with search, rename and delete")),
            ChangeItem(id: 23, icon: "rectangle.topthird.inset.filled",
                       text: T("شريط علوي ثابت في الوكيل، زر النزول للأسفل، تعديل آخر رسالة وإعادة التوليد", "A pinned top bar in the agent, a jump-to-bottom button, edit the last message and regenerate")),
            ChangeItem(id: 22, icon: "cpu",
                       text: T("كل موديلات MiraiAPI (Claude وGPT وDeepSeek وQwen وKimi وGLM) مع سعر كل موديل، وعرض أوضح للعناوين والقوائم والجداول", "All MiraiAPI models (Claude, GPT, DeepSeek, Qwen, Kimi, GLM) with each model's price, and clearer headings, lists and tables")),
            ChangeItem(id: 21, icon: "network",
                       text: T("مزوّد ذكاء مخصص (مثل MiraiAPI) بصيغة Anthropic أو OpenAI مع اختبار الاتصال", "A custom AI provider (such as MiraiAPI) in Anthropic or OpenAI format, with a connection test")),
            ChangeItem(id: 20, icon: "chevron.left.forwardslash.chevron.right",
                       text: T("أيقونة </> جديدة و7 تصاميم تختار منها من الإعدادات، وشاشة بداية جديدة", "A new </> icon, 7 designs to choose from in Settings, and a new splash screen")),
            ChangeItem(id: 19, icon: "paintbrush.pointed.fill",
                       text: T("تحسين التصميم: أقسام وبحث في الأدوات، ولمسة ضغط أنعم، وتفاصيل أنظف", "Design polish: tool sections and search, a softer press effect and cleaner details")),
            ChangeItem(id: 18, icon: "sparkles",
                       text: T("الوكيل: يستخدم أدوات التطبيق بنفسه من طلب واحد بالعربي", "The agent: uses the app's tools by itself from one request")),
            ChangeItem(id: 17, icon: "hammer.fill",
                       text: T("وضع المطوّر: الوكيل يعدّل كود التطبيق ويبنيه ويصلح أخطاءه", "Developer mode: the agent edits the app's code, builds it and fixes its errors")),
            ChangeItem(id: 16, icon: "camera.viewfinder",
                       text: T("عين الذكاء: أرسل صورة أو لقطة شاشة والوكيل يقرأها", "AI vision: send a photo or screenshot and the agent reads it")),
            ChangeItem(id: 15, icon: "chevron.left.forwardslash.chevron.right",
                       text: T("استوديو الكود: عدّل الكود وارفعه وابنِ التطبيق من الجوال", "Code studio: edit the code, commit it and build the app from the phone")),
            ChangeItem(id: 14, icon: "sparkles",
                       text: T("مساعد ذكاء (Claude أو على الجهاز) يصلح أخطاء البناء ويلخّص ويترجم", "An AI assistant (Claude or on-device) that fixes build errors, summarizes and translates")),
            ChangeItem(id: 13, icon: "waveform.and.mic",
                       text: T("استخراج الصوت من الفيديو وتحويل الصوت إلى نص عربي", "Extract audio from video and turn speech into Arabic text")),
            ChangeItem(id: 12, icon: "moon.stars.fill",
                       text: T("أوقات الصلاة لمدن عُمان مع تنبيهات وعدّاد للصلاة القادمة", "Oman prayer times with reminders and a countdown to the next prayer")),
            ChangeItem(id: 11, icon: "curlybraces",
                       text: T("أدوات JSON: تنسيق وفحص واستعلام وتحويل إلى نماذج Swift وTypeScript", "JSON tools: format, validate, query and convert to Swift and TypeScript models")),
            ChangeItem(id: 10, icon: "lock.open.fill",
                       text: T("فك JWT وBase64 وURL مع هاش وUUID", "Decode JWT, Base64 and URL, plus hashes and UUIDs")),
            ChangeItem(id: 9, icon: "terminal.fill",
                       text: T("ملعب JavaScript مع console وfetch ومكتبة مقتطفات", "A JavaScript playground with console and fetch, plus a snippets library")),
            ChangeItem(id: 7, icon: "arrow.triangle.2.circlepath.circle.fill",
                       text: T("البناء والتحديث من داخل التطبيق عبر GitHub وتنزيل الـIPA", "Build and update from inside the app through GitHub, and download the IPA")),
            ChangeItem(id: 0, icon: "bolt.fill",
                       text: T("أداء أسرع وحركة أنعم بخلفية وزجاج أخف", "Faster, smoother motion with a lighter background and glass")),
            ChangeItem(id: 1, icon: "sun.max.fill",
                       text: T("شاشة «اليوم» باختصاراتك وحالة جهازك", "A Today screen with your shortcuts and device status")),
            ChangeItem(id: 2, icon: "doc.viewfinder",
                       text: T("ماسح مستندات يحوّل الورق إلى PDF", "Document scanner that turns paper into PDF")),
            ChangeItem(id: 3, icon: "calendar",
                       text: T("محوّل التاريخ الهجري والميلادي وحاسبة العمر", "Hijri and Gregorian converter with an age calculator")),
            ChangeItem(id: 4, icon: "location.north.line.fill",
                       text: T("بوصلة اتجاه القبلة", "Qibla direction compass")),
            ChangeItem(id: 5, icon: "terminal.fill",
                       text: T("استيراد API من أمر cURL", "Import an API from a cURL command")),
            ChangeItem(id: 6, icon: "clock.arrow.circlepath",
                       text: T("سجل النتائج والـAPIs المفضلة", "Result history and favorite APIs"))
        ]
    }

    private var copyright: String {
        var line = "© " + Brand.year
        line += " " + Brand.maker + ". "
        line += T("جميع الحقوق محفوظة", "All rights reserved")
        return line
    }

    var body: some View {
        SheetPage(title: T("حول", "About")) {
            VStack(spacing: 10) {
                LogoMark(size: 96)
                Text(Brand.name)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Text(T("الإصدار ", "Version ") + Brand.version + " (" + Brand.build + ")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            VStack(spacing: 6) {
                Text(Brand.creditLine)
                    .font(.subheadline.weight(.semibold))
                Text(T("أداة متكاملة تسهّل استخدام الآيفون", "An all-in-one toolkit that makes your iPhone easier"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(16)
            .glass(22)
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(title: T("الجديد في هذا الإصدار", "What's new"), icon: "sparkles")
                ForEach(changes) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.icon)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.tint)
                            .frame(width: 24)
                        Text(item.text)
                            .font(.subheadline)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(22)
            Text(copyright)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
        }
    }
}
