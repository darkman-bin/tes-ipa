import SwiftUI
import UIKit

// MARK: - Hub

struct CardsHub: View {
    @State private var mode = 0
    @StateObject private var cardRunner = APIRunner()
    @StateObject private var bannerRunner = APIRunner()
    @StateObject private var questionRunner = APIRunner()

    var body: some View {
        NavigationStack {
            ZStack {
                BackgroundView()
                ScrollView {
                    VStack(spacing: 16) {
                        ScreenHeader(title: T("البطاقات", "Cards"),
                                     subtitle: T("بطاقات وبانرات وأسئلة بلمسة واحدة", "Cards, banners and questions in one tap"),
                                     icon: "wand.and.stars")
                        picker
                        section
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear { questionRunner.recordsHistory = false }
    }

    private var picker: some View {
        Picker("", selection: $mode) {
            Text(T("بطاقة ترحيب", "Welcome")).tag(0)
            Text(T("بانر", "Banner")).tag(1)
            Text(T("أسئلة", "Questions")).tag(2)
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private var section: some View {
        switch mode {
        case 1:
            BannerView(runner: bannerRunner)
        case 2:
            QuestionView(runner: questionRunner)
        default:
            WelcomeCardView(runner: cardRunner)
        }
    }
}

// MARK: - Shared preview

struct ImageOutcomePanel: View {
    @ObservedObject var runner: APIRunner
    let icon: String
    let hint: String
    @State private var note: String? = nil
    @State private var noteStyle = "info"

    private var picture: UIImage? {
        guard let outcome = runner.outcome, outcome.kind == "image" else { return nil }
        return outcome.image
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                if let image = picture {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                } else {
                    placeholder
                }
                if runner.loading { SpinnerRing() }
            }
            .animation(.spring(response: 0.6, dampingFraction: 0.75), value: runner.loading)
            if let image = picture {
                ImageActions(image: image) { text, style in
                    note = text
                    noteStyle = style
                }
            }
            if let outcome = runner.outcome, outcome.kind != "image" {
                NoticeView(text: outcome.text, style: outcome.style)
            }
            if let note = note {
                NoticeView(text: note, style: noteStyle)
            }
        }
        .padding(14)
        .glass(28)
        .onChange(of: runner.loading) { value in
            if value { note = nil }
        }
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 52))
                .foregroundStyle(.tint)
            Text(hint)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 190)
        .opacity(runner.loading ? 0.2 : 1)
    }
}

// MARK: - Welcome card

struct WelcomeCardView: View {
    @ObservedObject var runner: APIRunner
    @AppStorage("profile") private var profile = ""
    @AppStorage("background") private var background = ""
    @AppStorage("topText") private var topText = ""
    @AppStorage("username") private var username = ""
    @AppStorage("member") private var member = ""

    var body: some View {
        VStack(spacing: 16) {
            ImageOutcomePanel(runner: runner, icon: "sparkles.rectangle.stack.fill",
                              hint: T("بطاقتك تظهر هنا", "Your card appears here"))
            form
            Button {
                generate()
            } label: {
                Label(runner.loading ? T("جاري التصميم...", "Designing...") : T("اصنع البطاقة", "Make the card"),
                      systemImage: "wand.and.stars")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(runner.loading)
        }
    }

    private var form: some View {
        VStack(spacing: 16) {
            FieldBox(title: T("رابط الصورة الشخصية", "Profile image link"), icon: "person.crop.circle.fill",
                     text: $profile, link: true)
            FieldBox(title: T("رابط الخلفية", "Background link"), icon: "photo.fill",
                     text: $background, link: true)
            FieldBox(title: T("النص العلوي", "Top text"), icon: "textformat", text: $topText,
                     placeholder: T("أهلاً وسهلاً", "Welcome"))
            FieldBox(title: T("الاسم", "Name"), icon: "signature", text: $username,
                     placeholder: T("اسمك هنا", "Your name"))
            FieldBox(title: T("العبارة", "Phrase"), icon: "quote.bubble.fill", text: $member,
                     placeholder: T("نورتنا", "Glad to have you"))
        }
        .panel()
    }

    private func generate() {
        hideKeyboard()
        Haptics.tap()
        let values: [String: String] = [
            "profile": profile,
            "bg": background,
            "toptext": topText,
            "username": username,
            "member": member
        ]
        Task { await runner.run(Templates.card(), values: values) }
    }
}

// MARK: - Banner

struct BannerView: View {
    @ObservedObject var runner: APIRunner
    @AppStorage("bannerUID") private var uid = "442819905"

    var body: some View {
        VStack(spacing: 16) {
            ImageOutcomePanel(runner: runner, icon: "photo.artframe",
                              hint: T("البانر يظهر هنا", "Your banner appears here"))
            VStack(spacing: 8) {
                FieldBox(title: "UID", icon: "number", text: $uid, placeholder: "442819905", number: true)
                Text(T("يتم الطلب من ffbanner.lovable.app", "Requests go to ffbanner.lovable.app"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .panel()
            Button {
                hideKeyboard()
                Haptics.tap()
                Task { await runner.run(Templates.banner(), values: ["uid": uid]) }
            } label: {
                Label(runner.loading ? T("جاري التصميم...", "Designing...") : T("اصنع البانر", "Make the banner"),
                      systemImage: "wand.and.stars")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(runner.loading)
        }
    }
}

// MARK: - Questions

struct QuestionView: View {
    @ObservedObject var runner: APIRunner
    @State private var question = ""
    @State private var count = 0
    @State private var drag: CGSize = .zero
    @State private var failure: String? = nil

    var body: some View {
        VStack(spacing: 18) {
            card
                .offset(x: drag.width)
                .rotationEffect(.degrees(Double(drag.width) / 18))
                .gesture(swipe)
            if let failure = failure {
                NoticeView(text: failure, style: "error")
            }
            if count > 0 { actions }
            Button {
                load()
            } label: {
                Label(T("سؤال جديد", "New question"), systemImage: "dice.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(runner.loading)
        }
    }

    private var card: some View {
        VStack(spacing: 22) {
            Image(systemName: "questionmark.bubble.fill")
                .font(.system(size: 54))
                .foregroundStyle(.tint)
            Text(question.isEmpty ? T("اضغط الزر وابدأ", "Tap the button to start") : question)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .id(count)
                .transition(.scale.combined(with: .opacity))
            if count > 0 {
                Text(T("السؤال رقم ", "Question #") + String(count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, minHeight: 300)
        .glass(34)
        .overlay(alignment: .top) {
            if runner.loading { SpinnerRing().scaleEffect(0.5) }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                UIPasteboard.general.string = question
                Haptics.success()
            } label: {
                ActionChip(title: T("نسخ", "Copy"), icon: "doc.on.doc.fill")
            }
            ShareLink(item: question) {
                ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
            }
        }
    }

    private var swipe: some Gesture {
        DragGesture()
            .onChanged { value in drag = value.translation }
            .onEnded { value in
                if abs(value.translation.width) > 100 { load() }
                withAnimation(.spring()) { drag = .zero }
            }
    }

    private func load() {
        Haptics.tap()
        failure = nil
        Task {
            await runner.run(Templates.question(), values: [:])
            guard let result = runner.outcome else { return }
            if result.kind == "error" {
                failure = result.text
                return
            }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.7)) {
                question = result.text.trimmed
                count += 1
            }
        }
    }
}
