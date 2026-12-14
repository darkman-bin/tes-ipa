import SwiftUI
import UIKit
import VisionKit
import CoreLocation

// MARK: - Document scanner

struct DocumentScanner: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> ScannerCoordinator {
        return ScannerCoordinator(onFinish: onFinish, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
}

final class ScannerCoordinator: NSObject, VNDocumentCameraViewControllerDelegate {
    let onFinish: ([UIImage]) -> Void
    let onCancel: () -> Void

    init(onFinish: @escaping ([UIImage]) -> Void, onCancel: @escaping () -> Void) {
        self.onFinish = onFinish
        self.onCancel = onCancel
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                      didFinishWith scan: VNDocumentCameraScan) {
        var pages: [UIImage] = []
        for index in 0..<scan.pageCount {
            pages.append(scan.imageOfPage(at: index))
        }
        onFinish(pages)
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        onCancel()
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                      didFailWithError error: Error) {
        onCancel()
    }
}

struct DocScanTool: View {
    @State private var pages: [UIImage] = []
    @State private var showScanner = false
    @State private var pdfURL: URL? = nil
    @State private var text = ""
    @State private var busy = false
    @State private var note: String? = nil
    @State private var noteStyle = "info"

    var body: some View {
        ToolPage(title: T("ماسح المستندات", "Document scanner")) {
            startCard
            if !pages.isEmpty {
                pagesCard
                outputCard
            }
            if busy {
                SpinnerRing().frame(maxWidth: .infinity).padding(10)
            }
            if let note = note {
                NoticeView(text: note, style: noteStyle)
            }
            if !text.isEmpty { textCard }
        }
        .fullScreenCover(isPresented: $showScanner) {
            DocumentScanner(onFinish: { (images: [UIImage]) -> Void in
                pages.append(contentsOf: images)
                showScanner = false
                text = ""
                rebuildPDF()
                Haptics.success()
            }, onCancel: {
                showScanner = false
            })
            .ignoresSafeArea()
        }
    }

    private var startCard: some View {
        VStack(spacing: 12) {
            IconBadge(symbol: "doc.viewfinder", size: 58)
            Text(T("صوّر الورق بالكاميرا وسيتم قصّه وتحسينه تلقائياً", "Photograph paper and it is cropped and enhanced automatically"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                if VNDocumentCameraViewController.isSupported {
                    showScanner = true
                } else {
                    note = T("الماسح غير مدعوم على هذا الجهاز", "The scanner is not supported on this device")
                    noteStyle = "warning"
                }
            } label: {
                Label(pages.isEmpty ? T("ابدأ المسح", "Start scanning") : T("إضافة صفحات", "Add pages"),
                      systemImage: "camera.viewfinder")
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .glass(24)
    }

    private var pagesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("الصفحات", "Pages") + " (" + String(pages.count) + ")", icon: "square.stack.fill")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(0..<pages.count, id: \.self) { index in
                        thumb(index)
                    }
                }
            }
        }
        .panel()
    }

    private func thumb(_ index: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            Image(uiImage: pages[index])
                .resizable()
                .scaledToFill()
                .frame(width: 92, height: 124)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
            Button {
                remove(index)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.white, Color.black.opacity(0.55))
            }
            .buttonStyle(PressStyle())
            .padding(4)
        }
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("الناتج", "Output"), icon: "doc.richtext.fill")
            HStack(spacing: 10) {
                if let url = pdfURL {
                    ShareLink(item: url) {
                        ActionChip(title: T("مشاركة PDF", "Share PDF"), icon: "square.and.arrow.up.fill")
                    }
                }
                Button {
                    extractText()
                } label: {
                    ActionChip(title: T("استخراج النص", "Extract text"), icon: "text.viewfinder")
                }
                .disabled(busy)
            }
            Button(role: .destructive) {
                pages = []
                pdfURL = nil
                text = ""
                note = nil
            } label: {
                Label(T("مسح كل الصفحات", "Remove all pages"), systemImage: "trash")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
            }
        }
        .panel()
    }

    private var textCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("النص المستخرج", "Extracted text"), icon: "text.alignleft")
            Text(text)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = text
                    Haptics.success()
                } label: {
                    ActionChip(title: T("نسخ", "Copy"), icon: "doc.on.doc.fill")
                }
                ShareLink(item: text) {
                    ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
                }
            }
        }
        .panel()
    }

    private func remove(_ index: Int) {
        if index < pages.count { pages.remove(at: index) }
        text = ""
        rebuildPDF()
    }

    private func rebuildPDF() {
        if pages.isEmpty {
            pdfURL = nil
            return
        }
        pdfURL = ImageJobs.makePDF(pages, matchSize: true, name: "scan")
    }

    private func extractText() {
        let source = pages
        busy = true
        note = nil
        Task {
            var parts: [String] = []
            for image in source {
                let piece = await OCR.read(image)
                if !piece.trimmed.isEmpty { parts.append(piece) }
            }
            text = parts.joined(separator: "\n\n")
            if text.isEmpty {
                note = T("لم أجد نصاً في الصفحات", "No text found in the pages")
                noteStyle = "warning"
            } else {
                Haptics.success()
            }
            busy = false
        }
    }
}

// MARK: - Hijri and Gregorian dates

enum HijriKit {
    static func displayLocale() -> Locale {
        if Prefs.isArabic { return Locale(identifier: "ar-u-nu-latn") }
        return Locale(identifier: "en_US")
    }

    static func hijri() -> Calendar {
        var cal = Calendar(identifier: .islamicUmmAlQura)
        cal.locale = displayLocale()
        return cal
    }

    static func gregorian() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = displayLocale()
        return cal
    }

    private static func format(_ date: Date, calendar: Calendar, pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = displayLocale()
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    static func hijriString(_ date: Date) -> String {
        let text = format(date, calendar: hijri(), pattern: "d MMMM yyyy")
        return text + (Prefs.isArabic ? " هـ" : " AH")
    }

    static func gregorianString(_ date: Date) -> String {
        return format(date, calendar: gregorian(), pattern: "d MMMM yyyy")
    }

    static func weekday(_ date: Date) -> String {
        return format(date, calendar: gregorian(), pattern: "EEEE")
    }

    static func monthNames() -> [String] {
        return hijri().monthSymbols
    }

    static func date(year: Int, month: Int, day: Int) -> Date? {
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        return hijri().date(from: parts)
    }

    static func daysInMonth(year: Int, month: Int) -> Int {
        guard let first = date(year: year, month: month, day: 1),
              let range = hijri().range(of: .day, in: .month, for: first) else { return 30 }
        return range.count
    }
}

struct DatesTool: View {
    @State private var gDate = Date()
    @State private var hYear = 1447
    @State private var hMonth = 1
    @State private var hDay = 1
    @State private var birth = Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()
    @State private var fromDate = Date()
    @State private var toDate = Date()
    @State private var ready = false

    private var hijriResult: Date? {
        let limit = HijriKit.daysInMonth(year: hYear, month: hMonth)
        return HijriKit.date(year: hYear, month: hMonth, day: min(hDay, limit))
    }

    var body: some View {
        ToolPage(title: T("محوّل التاريخ", "Date converter")) {
            todayCard
            toHijriCard
            toGregorianCard
            ageCard
            differenceCard
        }
        .onAppear { setup() }
    }

    private func setup() {
        if ready { return }
        ready = true
        let parts = HijriKit.hijri().dateComponents([.year, .month, .day], from: Date())
        hYear = parts.year ?? 1447
        hMonth = parts.month ?? 1
        hDay = parts.day ?? 1
    }

    private var todayCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title: T("اليوم", "Today"), icon: "sun.max.fill")
            Text(HijriKit.weekday(Date()))
                .font(.title3.weight(.bold))
            Text(HijriKit.hijriString(Date()))
                .font(.headline)
                .foregroundStyle(.tint)
            Text(HijriKit.gregorianString(Date()))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(24)
    }

    private var toHijriCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("ميلادي ← هجري", "Gregorian → Hijri"), icon: "arrow.left.arrow.right")
            DatePicker(T("التاريخ", "Date"), selection: $gDate, displayedComponents: .date)
            resultLine(HijriKit.weekday(gDate), HijriKit.hijriString(gDate))
        }
        .panel()
    }

    private var toGregorianCard: some View {
        let names = HijriKit.monthNames()
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("هجري ← ميلادي", "Hijri → Gregorian"), icon: "arrow.left.arrow.right")
            HStack(spacing: 10) {
                Picker(T("اليوم", "Day"), selection: $hDay) {
                    ForEach(1...30, id: \.self) { value in
                        Text(String(value)).tag(value)
                    }
                }
                .pickerStyle(.menu)
                Picker(T("الشهر", "Month"), selection: $hMonth) {
                    ForEach(0..<names.count, id: \.self) { index in
                        Text(names[index]).tag(index + 1)
                    }
                }
                .pickerStyle(.menu)
                Spacer(minLength: 0)
            }
            Stepper(value: $hYear, in: 1300...1600) {
                Text(T("السنة: ", "Year: ") + String(hYear))
                    .font(.subheadline.weight(.semibold))
            }
            if let date = hijriResult {
                resultLine(HijriKit.weekday(date), HijriKit.gregorianString(date))
            }
        }
        .panel()
    }

    private var ageCard: some View {
        let parts = HijriKit.gregorian().dateComponents([.year, .month, .day], from: birth, to: Date())
        let days = HijriKit.gregorian().dateComponents([.day], from: birth, to: Date()).day ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("حاسبة العمر", "Age calculator"), icon: "birthday.cake.fill")
            DatePicker(T("تاريخ الميلاد", "Birth date"), selection: $birth, in: ...Date(),
                       displayedComponents: .date)
            resultLine(ageText(parts), T("إجمالي الأيام: ", "Total days: ") + String(days))
        }
        .panel()
    }

    private func ageText(_ parts: DateComponents) -> String {
        let years = parts.year ?? 0
        let months = parts.month ?? 0
        let days = parts.day ?? 0
        var text = String(years) + T(" سنة، ", " years, ")
        text += String(months) + T(" شهر، ", " months, ")
        text += String(days) + T(" يوم", " days")
        return text
    }

    private var differenceCard: some View {
        let cal = HijriKit.gregorian()
        let start = cal.startOfDay(for: fromDate)
        let end = cal.startOfDay(for: toDate)
        let days = cal.dateComponents([.day], from: start, to: end).day ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("الفرق بين تاريخين", "Days between dates"), icon: "calendar.badge.clock")
            DatePicker(T("من", "From"), selection: $fromDate, displayedComponents: .date)
            DatePicker(T("إلى", "To"), selection: $toDate, displayedComponents: .date)
            resultLine(String(abs(days)) + T(" يوم", " days"), T("بين التاريخين", "between the two dates"))
        }
        .panel()
    }

    private func resultLine(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Qibla

@MainActor
final class QiblaModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var heading = 0.0
    @Published var display = 0.0
    @Published var bearing = 0.0
    @Published var distanceKm = 0.0
    @Published var status: CLAuthorizationStatus = .notDetermined
    @Published var hasLocation = false
    private var lastHeading = 0.0
    private var hasHeading = false
    private let manager = CLLocationManager()

    var headingAvailable: Bool {
        return CLLocationManager.headingAvailable()
    }

    var allowed: Bool {
        return status == .authorizedWhenInUse || status == .authorizedAlways
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.headingFilter = 2
        status = manager.authorizationStatus
    }

    func start() {
        if status == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if allowed {
            begin()
        }
    }

    func stop() {
        manager.stopUpdatingHeading()
        manager.stopUpdatingLocation()
    }

    private func begin() {
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() {
            manager.startUpdatingHeading()
        }
    }

    fileprivate func apply(status newStatus: CLAuthorizationStatus) {
        status = newStatus
        if allowed { begin() }
    }

    fileprivate func apply(latitude: Double, longitude: Double) {
        bearing = QiblaMath.bearing(latitude: latitude, longitude: longitude)
        distanceKm = QiblaMath.distanceKm(latitude: latitude, longitude: longitude)
        hasLocation = true
    }

    fileprivate func apply(heading value: Double) {
        if hasHeading {
            var delta = value - lastHeading
            while delta > 180 { delta -= 360 }
            while delta < -180 { delta += 360 }
            display += delta
        } else {
            display = value
            hasHeading = true
        }
        lastHeading = value
        heading = value
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        let latitude = last.coordinate.latitude
        let longitude = last.coordinate.longitude
        Task { @MainActor in
            self.apply(latitude: latitude, longitude: longitude)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let value = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        Task { @MainActor in
            self.apply(heading: value)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let newStatus = manager.authorizationStatus
        Task { @MainActor in
            self.apply(status: newStatus)
        }
    }

    nonisolated func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool {
        return true
    }
}

enum QiblaMath {
    static let kaabaLatitude = 21.4225
    static let kaabaLongitude = 39.8262

    static func bearing(latitude: Double, longitude: Double) -> Double {
        let toRad = Double.pi / 180.0
        let phi1 = latitude * toRad
        let phi2 = kaabaLatitude * toRad
        let dLon = (kaabaLongitude - longitude) * toRad
        let y = sin(dLon) * cos(phi2)
        let x1 = cos(phi1) * sin(phi2)
        let x2 = sin(phi1) * cos(phi2) * cos(dLon)
        var degrees = atan2(y, x1 - x2) * 180.0 / Double.pi
        if degrees < 0 { degrees += 360 }
        return degrees
    }

    static func distanceKm(latitude: Double, longitude: Double) -> Double {
        let here = CLLocation(latitude: latitude, longitude: longitude)
        let kaaba = CLLocation(latitude: kaabaLatitude, longitude: kaabaLongitude)
        return here.distance(from: kaaba) / 1000.0
    }
}

struct QiblaTool: View {
    @StateObject private var model = QiblaModel()
    @State private var aligned = false

    private var delta: Double {
        var diff = model.bearing - model.heading
        while diff > 180 { diff -= 360 }
        while diff < -180 { diff += 360 }
        return diff
    }

    var body: some View {
        ToolPage(title: T("اتجاه القبلة", "Qibla direction")) {
            if model.status == .denied || model.status == .restricted {
                deniedCard
            } else if !model.headingAvailable {
                NoticeView(text: T("هذا الجهاز لا يحتوي بوصلة", "This device has no compass"), style: "warning")
            } else {
                compassCard
                infoCard
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: delta) { value in
            let nowAligned = model.hasLocation && abs(value) < 4
            if nowAligned != aligned {
                aligned = nowAligned
                if nowAligned { Haptics.success() }
            }
        }
    }

    private var deniedCard: some View {
        VStack(spacing: 12) {
            EmptyState(icon: "location.slash.fill",
                       title: T("الموقع غير مسموح", "Location is not allowed"),
                       text: T("اسمح للتطبيق بالوصول للموقع من إعدادات الآيفون لحساب اتجاه القبلة",
                               "Allow location access in iPhone Settings to calculate the Qibla direction"))
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Label(T("فتح الإعدادات", "Open Settings"), systemImage: "gear")
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
        }
        .padding(16)
        .glass(24)
    }

    private var compassCard: some View {
        let size: CGFloat = 280
        let tint: Color = aligned ? Color.green : Color.accentColor
        return ZStack {
            dial(size: size)
                .rotationEffect(.degrees(-model.display))
                .animation(.easeOut(duration: 0.2), value: model.display)
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 22))
                .foregroundStyle(tint)
                .offset(y: -(size / 2) - 6)
            Circle()
                .fill(tint.opacity(0.9))
                .frame(width: 10, height: 10)
        }
        .frame(width: size + 20, height: size + 36)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .glass(28)
    }

    private func dial(size: CGFloat) -> some View {
        let radius = size / 2
        return ZStack {
            Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 2)
            ForEach(0..<36, id: \.self) { index in
                let major = index % 9 == 0
                Capsule()
                    .fill(Color.primary.opacity(major ? 0.7 : 0.25))
                    .frame(width: major ? 3 : 2, height: major ? 16 : 8)
                    .offset(y: -(radius - 14))
                    .rotationEffect(.degrees(Double(index) * 10))
            }
            Text("N")
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.red)
                .offset(y: -(radius - 44))
            Text("E")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .offset(x: radius - 44)
            Text("S")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .offset(y: radius - 44)
            Text("W")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .offset(x: -(radius - 44))
            Text("🕋")
                .font(.system(size: 32))
                .offset(y: -(radius - 78))
                .rotationEffect(.degrees(model.bearing))
        }
        .frame(width: size, height: size)
        .drawingGroup()
    }

    private var infoCard: some View {
        VStack(spacing: 10) {
            if model.hasLocation {
                Text(String(Int(model.bearing.rounded())) + "°")
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                Text(T("اتجاه القبلة من الشمال", "Qibla bearing from north"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(T("المسافة إلى الكعبة: ", "Distance to the Kaaba: ") + distanceText)
                    .font(.subheadline.weight(.semibold))
                if aligned {
                    Label(T("أنت باتجاه القبلة", "You are facing the Qibla"), systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.green)
                }
            } else {
                SpinnerRing().scaleEffect(0.6)
                Text(T("جاري تحديد موقعك...", "Finding your location..."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(T("امسك الهاتف أفقياً وابتعد عن المغناطيس والمعادن. حرّك الهاتف على شكل ٨ إذا طلب المعايرة.",
                   "Hold the phone flat and keep away from magnets and metal. Move it in a figure 8 if it asks to calibrate."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .glass(24)
    }

    private var distanceText: String {
        let value = Int(model.distanceKm.rounded())
        return String(value) + T(" كم", " km")
    }
}
