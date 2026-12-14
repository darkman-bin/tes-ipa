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

// MARK: - Logo

struct LogoMark: View {
    let size: CGFloat

    var body: some View {
        let corner = size * 0.23
        let back = RoundedRectangle(cornerRadius: size * 0.12, style: .continuous)
        let front = RoundedRectangle(cornerRadius: size * 0.13, style: .continuous)
        return ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.42, green: 0.27, blue: 0.95),
                                              Color(red: 0.0, green: 0.45, blue: 0.95)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            back
                .fill(Color.white.opacity(0.16))
                .frame(width: size * 0.50, height: size * 0.64)
                .rotationEffect(.degrees(9))
                .offset(x: size * 0.02)
            front
                .fill(Color.white.opacity(0.28))
                .overlay(front.strokeBorder(Color.white.opacity(0.65), lineWidth: max(1, size * 0.012)))
                .frame(width: size * 0.54, height: size * 0.66)
                .rotationEffect(.degrees(-8))
            Image(systemName: "sparkles")
                .font(.system(size: size * 0.24, weight: .bold))
                .foregroundStyle(Color(red: 1.0, green: 0.96, blue: 0.78))
                .offset(x: size * 0.22, y: -size * 0.24)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Splash

struct SplashView: View {
    let onDone: () -> Void
    @AppStorage("accent") private var accent = 0
    @State private var appear = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.03, green: 0.03, blue: 0.08),
                                    Color(red: 0.09, green: 0.05, blue: 0.20)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            RadialGradient(colors: [Palette.color(accent).opacity(0.35), Palette.color(accent).opacity(0)],
                           center: UnitPoint(x: 0.5, y: 0.38), startRadius: 0, endRadius: 320)
                .ignoresSafeArea()
            VStack(spacing: 18) {
                Spacer()
                LogoMark(size: 112)
                    .scaleEffect(appear ? 1 : 0.82)
                    .opacity(appear ? 1 : 0)
                Text(Brand.name)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white)
                    .opacity(appear ? 1 : 0)
                Spacer()
                VStack(spacing: 4) {
                    Text(T("من", "from"))
                        .font(.footnote)
                        .foregroundStyle(Color.white.opacity(0.55))
                    Text(Brand.maker)
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .tracking(2)
                        .foregroundStyle(Color.white)
                }
                .opacity(appear ? 1 : 0)
                .padding(.bottom, 38)
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.6)) { appear = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { onDone() }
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
