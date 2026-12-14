import SwiftUI
import UIKit
import AVFoundation
import Speech
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Errors and files

struct VoiceFailure: LocalizedError {
    let message: String
    var errorDescription: String? { return message }
}

enum AudioFiles {
    static func folder() -> URL {
        let manager = FileManager.default
        let base = manager.urls(for: .documentDirectory, in: .userDomainMask).first ?? manager.temporaryDirectory
        let dir = base.appendingPathComponent("Audio", isDirectory: true)
        try? manager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func temp(_ ext: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("voice", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(UUID().uuidString + "." + ext)
    }

    static func safeName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._-"))
        var out = ""
        for scalar in raw.unicodeScalars {
            out.unicodeScalars.append(allowed.contains(scalar) ? scalar : "_")
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: " ._"))
        return trimmed.isEmpty ? "audio" : String(trimmed.prefix(40))
    }

    static func clock(_ seconds: Double) -> String {
        if !seconds.isFinite || seconds < 0 { return "0:00" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        let pad = rest < 10 ? "0" : ""
        if hours > 0 {
            let minutePad = minutes < 10 ? "0" : ""
            return String(hours) + ":" + minutePad + String(minutes) + ":" + pad + String(rest)
        }
        return String(minutes) + ":" + pad + String(rest)
    }

    static func sizeText(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

// MARK: - Video from Photos

struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let target = AudioFiles.temp(ext)
            try FileManager.default.copyItem(at: received.file, to: target)
            return PickedMovie(url: target)
        }
    }
}

// MARK: - Audio extraction

struct MediaInfo {
    var seconds: Double
    var hasAudio: Bool
    var hasVideo: Bool
}

enum AudioExtractor {
    static func info(_ url: URL) async -> MediaInfo {
        let asset = AVURLAsset(url: url)
        var seconds = 0.0
        if let duration = try? await asset.load(.duration) {
            let value = CMTimeGetSeconds(duration)
            if value.isFinite { seconds = value }
        }
        let audio = (try? await asset.loadTracks(withMediaType: .audio))?.count ?? 0
        let video = (try? await asset.loadTracks(withMediaType: .video))?.count ?? 0
        return MediaInfo(seconds: seconds, hasAudio: audio > 0, hasVideo: video > 0)
    }

    /// Writes the audio of `url` (audio or video) to `out` as .m4a, optionally only a time range.
    static func extract(from url: URL, to out: URL, range: CMTimeRange? = nil) async throws {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw VoiceFailure(message: T("ما قدرت أجهّز استخراج الصوت من هذا الملف", "Could not prepare audio extraction for this file"))
        }
        try? FileManager.default.removeItem(at: out)
        session.outputURL = out
        session.outputFileType = AVFileType.m4a
        if let range = range { session.timeRange = range }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                cont.resume()
            }
        }
        if session.status != .completed {
            let detail = session.error?.localizedDescription ?? ""
            throw VoiceFailure(message: T("فشل استخراج الصوت", "Audio extraction failed") + (detail.isEmpty ? "" : "\n" + detail))
        }
    }
}

// MARK: - Speech permission and locales

enum SpeechAccess {
    static func requestSpeech() async -> Bool {
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    static func requestMic() async -> Bool {
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                cont.resume(returning: granted)
            }
        }
    }

    static func localeOptions() -> [String] {
        let wanted = ["ar-SA", "ar-AE", "en-US", "en-GB", "fr-FR", "tr-TR", "ur-PK", "hi-IN"]
        let supported = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") })
        var list = wanted.filter { supported.contains($0) }
        if list.isEmpty { list = ["ar-SA", "en-US"] }
        return list
    }

    static func label(_ id: String) -> String {
        let display = Locale(identifier: Prefs.isArabic ? "ar" : "en")
        let name = display.localizedString(forIdentifier: id) ?? id
        return name
    }

    static func supportsOnDevice(_ id: String) -> Bool {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: id)) else { return false }
        return recognizer.supportsOnDeviceRecognition
    }
}

// MARK: - Small thread-safe boxes

final class OnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func first() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

final class TextBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""

    var text: String {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        set {
            lock.lock()
            value = newValue
            lock.unlock()
        }
    }
}

final class TaskHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var task: SFSpeechRecognitionTask? = nil

    func set(_ value: SFSpeechRecognitionTask?) {
        lock.lock()
        task = value
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        let current = task
        lock.unlock()
        current?.cancel()
    }
}

final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest? = nil
    private var level: Float = 0

    func set(_ value: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        request = value
        lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let current = request
        lock.unlock()
        current?.append(buffer)
        measure(buffer)
    }

    func endAudio() {
        lock.lock()
        let current = request
        lock.unlock()
        current?.endAudio()
    }

    var currentLevel: Float {
        lock.lock()
        defer { lock.unlock() }
        return level
    }

    private func measure(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let count = Int(buffer.frameLength)
        if count == 0 { return }
        let samples = channels[0]
        var sum: Float = 0
        var index = 0
        while index < count {
            let value = samples[index]
            sum += value * value
            index += 1
        }
        let rms = (sum / Float(count)).squareRoot()
        lock.lock()
        level = min(1, rms * 6)
        lock.unlock()
    }
}

// MARK: - File transcription

enum FileTranscriber {
    private static let chunkSeconds = 55.0

    private static func recognizeOne(_ recognizer: SFSpeechRecognizer, url: URL, onDevice: Bool,
                                     partial: @escaping @Sendable (String) -> Void) async throws -> String {
        let holder = TaskHolder()
        let last = TextBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
                let request = SFSpeechURLRecognitionRequest(url: url)
                request.shouldReportPartialResults = true
                if onDevice { request.requiresOnDeviceRecognition = true }
                let once = OnceBox()
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result = result {
                        let text = result.bestTranscription.formattedString
                        last.text = text
                        partial(text)
                        if result.isFinal {
                            if once.first() { cont.resume(returning: text) }
                            return
                        }
                    }
                    if let error = error {
                        if once.first() {
                            let known = last.text
                            let code = (error as NSError).code
                            if !known.isEmpty || code == 1110 || code == 203 {
                                cont.resume(returning: known)
                            } else {
                                cont.resume(throwing: error)
                            }
                        }
                    }
                }
                holder.set(task)
            }
        } onCancel: {
            holder.cancel()
        }
    }

    static func transcribe(url: URL, localeID: String, seconds: Double,
                           progress: @escaping @Sendable (String, String) -> Void) async throws -> String {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)), recognizer.isAvailable else {
            throw VoiceFailure(message: T("التعرّف على الكلام غير متاح لهذه اللغة الآن", "Speech recognition is not available for this language right now"))
        }
        let onDevice = recognizer.supportsOnDeviceRecognition

        // Normalise everything to a plain .m4a first.
        var source = url
        var madeTemp = false
        if url.pathExtension.lowercased() != "m4a" {
            progress(T("جاري تجهيز الصوت…", "Preparing the audio…"), "")
            let prepared = AudioFiles.temp("m4a")
            try await AudioExtractor.extract(from: url, to: prepared)
            source = prepared
            madeTemp = true
        }
        defer {
            if madeTemp { try? FileManager.default.removeItem(at: source) }
        }

        if onDevice || seconds <= chunkSeconds {
            progress(T("جاري التحويل إلى نص…", "Transcribing…"), "")
            let text = try await recognizeOne(recognizer, url: source, onDevice: onDevice, partial: { text in
                progress(T("جاري التحويل إلى نص…", "Transcribing…"), text)
            })
            return text
        }

        // Online recognition is limited to about a minute per request, so cut the audio into pieces.
        var pieces: [String] = []
        var start = 0.0
        var index = 1
        let total = max(1, Int((seconds / chunkSeconds).rounded(.up)))
        while start < seconds {
            try Task.checkCancellation()
            let length = min(chunkSeconds, seconds - start)
            let part = AudioFiles.temp("m4a")
            let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                    duration: CMTime(seconds: length, preferredTimescale: 600))
            try await AudioExtractor.extract(from: source, to: part, range: range)
            let label = T("جزء ", "Part ") + String(index) + "/" + String(total)
            let soFar = pieces.joined(separator: " ")
            progress(label, soFar)
            let text = try await recognizeOne(recognizer, url: part, onDevice: false, partial: { current in
                let joined = soFar.isEmpty ? current : soFar + " " + current
                progress(label, joined)
            })
            try? FileManager.default.removeItem(at: part)
            if !text.trimmed.isEmpty { pieces.append(text.trimmed) }
            start += chunkSeconds
            index += 1
        }
        return pieces.joined(separator: " ")
    }
}

// MARK: - Live dictation

enum AudioTap {
    /// Installed from a nonisolated context because the tap runs on the audio thread.
    static func install(on input: AVAudioInputNode, format: AVAudioFormat, box: RequestBox) {
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            box.append(buffer)
        }
    }
}

@MainActor
final class LiveDictation: ObservableObject {
    @Published var text = ""
    @Published var running = false
    @Published var error: String? = nil
    @Published var seconds = 0.0

    let box = RequestBox()
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer? = nil
    private var task: SFSpeechRecognitionTask? = nil
    private var committed = ""
    private var partial = ""
    private var generation = 0
    private var startedAt = Date()
    private var requestStarted = Date()
    private var quickFailures = 0

    private func joined(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }

    func start(localeID: String) async {
        if running { return }
        error = nil
        guard await SpeechAccess.requestSpeech() else {
            error = T("ما في إذن التعرّف على الكلام. فعّله من إعدادات الآيفون", "Speech recognition permission is off. Turn it on in iPhone settings")
            return
        }
        guard await SpeechAccess.requestMic() else {
            error = T("ما في إذن الميكروفون. فعّله من إعدادات الآيفون", "Microphone permission is off. Turn it on in iPhone settings")
            return
        }
        guard let made = SFSpeechRecognizer(locale: Locale(identifier: localeID)), made.isAvailable else {
            error = T("التعرّف على الكلام غير متاح لهذه اللغة الآن", "Speech recognition is not available for this language right now")
            return
        }
        recognizer = made
        committed = text.trimmed
        partial = ""
        quickFailures = 0
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            beginRequest()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            AudioTap.install(on: input, format: format, box: box)
            engine.prepare()
            try engine.start()
            running = true
            startedAt = Date()
            seconds = 0
        } catch {
            self.error = error.localizedDescription
            finishEngine()
        }
    }

    private func beginRequest() {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if let current = recognizer, current.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        box.set(request)
        generation += 1
        let mine = generation
        requestStarted = Date()
        partial = ""
        task = recognizer?.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isLast = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in
                self?.handle(text: text, isLast: isLast, failed: failed, generation: mine)
            }
        }
    }

    private func handle(text newText: String?, isLast: Bool, failed: Bool, generation gen: Int) {
        if gen != generation { return }
        if let value = newText {
            partial = value
            text = joined(committed, partial)
        }
        seconds = Date().timeIntervalSince(startedAt)
        if isLast || failed {
            committed = joined(committed, partial)
            partial = ""
            text = committed
            if running {
                if Date().timeIntervalSince(requestStarted) < 2 {
                    quickFailures += 1
                } else {
                    quickFailures = 0
                }
                if quickFailures >= 3 {
                    error = T("توقف التعرّف على الكلام", "Speech recognition stopped")
                    stop()
                } else {
                    beginRequest()
                }
            }
        }
    }

    private func finishEngine() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        box.endAudio()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func stop() {
        if !running { return }
        running = false
        seconds = Date().timeIntervalSince(startedAt)
        finishEngine()
    }

    func clear() {
        committed = ""
        partial = ""
        text = ""
        seconds = 0
    }
}

// MARK: - Notes store

struct VoiceNote: Codable, Identifiable {
    var id = UUID()
    var title: String
    var text: String
    var source: String
    var locale: String
    var seconds: Double
    var created: Date
}

@MainActor
final class VoiceNoteStore: ObservableObject {
    static let shared = VoiceNoteStore()

    @Published var items: [VoiceNote] = []

    private init() {
        load()
    }

    private static func fileURL() -> URL? {
        let manager = FileManager.default
        guard let base = try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                          appropriateFor: nil, create: true) else { return nil }
        return base.appendingPathComponent("voicenotes.json")
    }

    private func load() {
        guard let url = VoiceNoteStore.fileURL(), let data = try? Data(contentsOf: url) else { return }
        if let list = try? JSONDecoder().decode([VoiceNote].self, from: data) {
            items = list
        }
    }

    private func save() {
        guard let url = VoiceNoteStore.fileURL() else { return }
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func item(_ id: UUID) -> VoiceNote? {
        return items.first(where: { $0.id == id })
    }

    func add(text: String, source: String, locale: String, seconds: Double) {
        let clean = text.trimmed
        if clean.isEmpty { return }
        var title = String(clean.prefix(36)).replacingOccurrences(of: "\n", with: " ")
        if clean.count > 36 { title += "…" }
        let note = VoiceNote(title: title, text: clean, source: source, locale: locale, seconds: seconds, created: Date())
        items.insert(note, at: 0)
        save()
    }

    func update(_ note: VoiceNote) {
        if let index = items.firstIndex(where: { $0.id == note.id }) {
            items[index] = note
            save()
        }
    }

    func delete(_ id: UUID) {
        items.removeAll(where: { $0.id == id })
        save()
    }
}

// MARK: - Player

@MainActor
final class AudioPlayerModel: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playing = false
    private var player: AVAudioPlayer? = nil

    func toggle(_ url: URL) {
        if playing {
            stop()
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            let made = try AVAudioPlayer(contentsOf: url)
            made.delegate = self
            made.play()
            player = made
            playing = true
        } catch {
            playing = false
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playing = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.playing = false
        }
    }
}

// MARK: - File job state

@MainActor
final class FileJob: ObservableObject {
    @Published var sourceURL: URL? = nil
    @Published var sourceName = ""
    @Published var info = MediaInfo(seconds: 0, hasAudio: false, hasVideo: false)
    @Published var audioURL: URL? = nil
    @Published var text = ""
    @Published var status = ""
    @Published var busy = false
    @Published var error: String? = nil
    private var task: Task<Void, Never>? = nil

    func load(_ url: URL, name: String) {
        task?.cancel()
        sourceURL = url
        sourceName = name
        audioURL = nil
        text = ""
        status = ""
        error = nil
        info = MediaInfo(seconds: 0, hasAudio: false, hasVideo: false)
        Task { @MainActor [self] in
            let found = await AudioExtractor.info(url)
            info = found
            if !found.hasAudio {
                error = T("هذا الملف ما فيه مسار صوت", "This file has no audio track")
            }
        }
    }

    func extract() {
        guard let url = sourceURL, !busy else { return }
        error = nil
        busy = true
        status = T("جاري استخراج الصوت…", "Extracting audio…")
        task = Task { @MainActor [self] in
            do {
                let base = (sourceName as NSString).deletingPathExtension
                let stamp = String(Int(Date().timeIntervalSince1970))
                let out = AudioFiles.folder().appendingPathComponent(AudioFiles.safeName(base) + "-" + stamp + ".m4a")
                try await AudioExtractor.extract(from: url, to: out)
                audioURL = out
                status = T("تم استخراج الصوت", "Audio extracted")
            } catch {
                self.error = error.localizedDescription
                status = ""
            }
            busy = false
        }
    }

    func transcribe(localeID: String) {
        guard let url = sourceURL, !busy else { return }
        error = nil
        text = ""
        busy = true
        status = T("جاري التجهيز…", "Getting ready…")
        let length = info.seconds
        task = Task { @MainActor [self] in
            do {
                guard await SpeechAccess.requestSpeech() else {
                    throw VoiceFailure(message: T("ما في إذن التعرّف على الكلام. فعّله من إعدادات الآيفون",
                                                 "Speech recognition permission is off. Turn it on in iPhone settings"))
                }
                let source = audioURL ?? url
                let result = try await FileTranscriber.transcribe(url: source, localeID: localeID, seconds: length, progress: { label, partial in
                    Task { @MainActor in
                        self.status = label
                        if !partial.isEmpty { self.text = partial }
                    }
                })
                text = result
                if result.trimmed.isEmpty {
                    error = T("ما قدرت أسمع كلام واضح في الملف", "No clear speech was found in the file")
                }
                status = ""
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
                status = ""
            }
            busy = false
        }
    }

    func cancel() {
        task?.cancel()
        busy = false
        status = ""
    }
}

// MARK: - Screen

struct VoiceTool: View {
    @State private var mode = 0
    @StateObject private var live = LiveDictation()
    @StateObject private var job = FileJob()
    @StateObject private var player = AudioPlayerModel()
    @ObservedObject private var notes = VoiceNoteStore.shared
    @AppStorage("voice.locale") private var localeID = "ar-SA"
    @State private var pickedItem: PhotosPickerItem? = nil
    @State private var showFiles = false
    @State private var openedNote: VoiceNote? = nil
    @State private var savedFlash = false

    private var localeChoices: [String] {
        var list = SpeechAccess.localeOptions()
        if !list.contains(localeID) { list.append(localeID) }
        return list
    }

    var body: some View {
        ToolPage(title: T("الصوت والنص", "Voice & text")) {
            Picker("", selection: $mode) {
                Text(T("تسجيل مباشر", "Live")).tag(0)
                Text(T("ملف / فيديو", "File / video")).tag(1)
                Text(T("المحفوظات", "Saved")).tag(2)
            }
            .pickerStyle(.segmented)
            if mode == 0 {
                liveSection
            } else if mode == 1 {
                fileSection
            } else {
                notesSection
            }
        }
        .sheet(item: $openedNote) { note in
            VoiceNoteSheet(noteID: note.id)
        }
        .onChange(of: pickedItem) { item in
            guard let item = item else { return }
            Task { @MainActor in
                do {
                    if let movie = try await item.loadTransferable(type: PickedMovie.self) {
                        job.load(movie.url, name: "video.mov")
                    } else {
                        job.error = T("ما قدرت أقرأ الفيديو", "Could not read the video")
                    }
                } catch {
                    job.error = error.localizedDescription
                }
                pickedItem = nil
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [UTType.audio, UTType.movie], allowsMultipleSelection: false) { result in
            importFile(result)
        }
        .onDisappear {
            live.stop()
            player.stop()
        }
    }

    private func importFile(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            job.error = error.localizedDescription
        case .success(let urls):
            guard let picked = urls.first else { return }
            let scoped = picked.startAccessingSecurityScopedResource()
            defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
            let ext = picked.pathExtension.isEmpty ? "m4a" : picked.pathExtension
            let copy = AudioFiles.temp(ext)
            do {
                try FileManager.default.copyItem(at: picked, to: copy)
                job.load(copy, name: picked.lastPathComponent)
            } catch {
                job.error = error.localizedDescription
            }
        }
    }

    private func localePicker() -> some View {
        MenuPicker(title: T("لغة الكلام", "Spoken language"),
                   options: localeChoices,
                   label: { (value: String) -> String in SpeechAccess.label(value) },
                   selection: $localeID)
    }

    private func save(_ text: String, source: String, seconds: Double) {
        notes.add(text: text, source: source, locale: localeID, seconds: seconds)
        Haptics.success()
        savedFlash = true
    }

    // MARK: Live

    private var liveSection: some View {
        VStack(spacing: 14) {
            VStack(spacing: 14) {
                localePicker()
                micButton
                if live.running {
                    TimelineView(.periodic(from: Date(), by: 0.1)) { _ in
                        levelBar(live.box.currentLevel)
                    }
                }
                Text(live.running ? T("أسمعك… تكلّم", "Listening… speak") : T("اضغط الميكروفون وابدأ تتكلم", "Tap the microphone and start talking"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if SpeechAccess.supportsOnDevice(localeID) {
                    Text(T("يشتغل على الجهاز بدون إنترنت", "Runs on the device, no internet needed"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .panel()
            if let message = live.error {
                NoticeView(text: message, style: "error")
            }
            if !live.text.isEmpty {
                transcriptCard(text: live.text, source: "mic", seconds: live.seconds, onClear: { live.clear() })
            }
            if !live.running && !live.text.trimmed.isEmpty {
                AIQuickPanel(text: live.text)
            }
        }
    }

    private var micButton: some View {
        Button {
            Haptics.tap()
            if live.running {
                live.stop()
            } else {
                Task { @MainActor in await live.start(localeID: localeID) }
            }
        } label: {
            Image(systemName: live.running ? "stop.fill" : "mic.fill")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 88, height: 88)
                .background {
                    Circle().fill(live.running ? Color.red : Color.accentColor)
                }
                .shadow(color: (live.running ? Color.red : Color.accentColor).opacity(0.4), radius: 14, y: 6)
        }
        .buttonStyle(PressStyle())
    }

    private func levelBar(_ level: Float) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(8, geo.size.width * CGFloat(level)))
            }
        }
        .frame(height: 8)
        .padding(.horizontal, 30)
    }

    private func transcriptCard(text: String, source: String, seconds: Double, onClear: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(title: T("النص", "Transcript"), icon: "text.quote")
                MiniButton(symbol: "trash", action: onClear)
            }
            Text(text)
                .font(.body)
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
                Button {
                    save(text, source: source, seconds: seconds)
                } label: {
                    ActionChip(title: savedFlash ? T("انحفظ", "Saved") : T("حفظ", "Save"), icon: "square.and.arrow.down.fill")
                }
            }
        }
        .panel()
    }

    // MARK: File

    private var fileSection: some View {
        VStack(spacing: 14) {
            VStack(spacing: 10) {
                PhotosPicker(selection: $pickedItem, matching: .videos) {
                    ActionChip(title: T("اختر فيديو من الصور", "Pick a video from Photos"), icon: "video.fill")
                }
                Button {
                    showFiles = true
                } label: {
                    ActionChip(title: T("اختر ملف صوت أو فيديو", "Pick an audio or video file"), icon: "folder.fill")
                }
            }
            .panel()
            if job.sourceURL != nil {
                sourceCard
                if job.info.hasAudio { actionCard }
            }
            if let message = job.error {
                NoticeView(text: message, style: "error")
            }
            if !job.status.isEmpty || job.busy {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(job.status)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if job.busy {
                        Button(T("إيقاف", "Stop")) { job.cancel() }
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .padding(14)
                .glass(18)
            }
            if let audio = job.audioURL { audioCard(audio) }
            if !job.text.isEmpty {
                transcriptCard(text: job.text, source: job.info.hasVideo ? "video" : "audio",
                               seconds: job.info.seconds, onClear: { job.text = "" })
                if !job.busy { AIQuickPanel(text: job.text) }
            }
        }
    }

    private var sourceCard: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: job.info.hasVideo ? "video.fill" : "waveform", size: 44, color: Palette.color(1))
            VStack(alignment: .leading, spacing: 3) {
                Text(job.sourceName)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                Text(AudioFiles.clock(job.info.seconds) + (job.info.hasVideo ? " · " + T("فيديو", "Video") : " · " + T("صوت", "Audio")))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .panel()
    }

    private var actionCard: some View {
        VStack(spacing: 12) {
            localePicker()
            Button {
                Haptics.tap()
                job.transcribe(localeID: localeID)
            } label: {
                Label(T("حوّل الصوت إلى نص", "Transcribe to text"), systemImage: "text.badge.checkmark")
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
            .disabled(job.busy)
            Button {
                Haptics.tap()
                job.extract()
            } label: {
                ActionChip(title: T("استخرج الصوت (m4a)", "Extract the audio (m4a)"), icon: "waveform.badge.plus")
            }
            .disabled(job.busy)
        }
        .panel()
    }

    private func audioCard(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: T("الصوت المستخرج", "Extracted audio"), icon: "waveform")
            Text(url.lastPathComponent + " · " + AudioFiles.sizeText(url))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(spacing: 10) {
                Button {
                    player.toggle(url)
                } label: {
                    ActionChip(title: player.playing ? T("إيقاف", "Stop") : T("تشغيل", "Play"),
                               icon: player.playing ? "stop.fill" : "play.fill")
                }
                ShareLink(item: url) {
                    ActionChip(title: T("مشاركة / حفظ", "Share / save"), icon: "square.and.arrow.up.fill")
                }
            }
            Text(T("نسخة أيضاً في تطبيق الملفات: على iPhone ثم Darkman Hub ثم Audio.",
                   "A copy is also in the Files app: On My iPhone, Darkman Hub, Audio."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .panel()
    }

    // MARK: Notes

    private var notesSection: some View {
        VStack(spacing: 10) {
            if notes.items.isEmpty {
                EmptyState(icon: "waveform.and.mic", title: T("ما في ملاحظات صوتية", "No voice notes"),
                           text: T("سجّل أو حوّل ملفاً ثم اضغط حفظ", "Record or transcribe a file, then tap Save"))
            }
            ForEach(notes.items) { note in
                Button {
                    openedNote = note
                } label: {
                    noteRow(note)
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private func noteRow(_ note: VoiceNote) -> some View {
        let icon = note.source == "mic" ? "mic.fill" : (note.source == "video" ? "video.fill" : "waveform")
        return HStack(spacing: 12) {
            IconBadge(symbol: icon, size: 40, color: Palette.color(3))
            VStack(alignment: .leading, spacing: 3) {
                Text(note.title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                Text(GHDate.ago(note.created))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .glass(18)
    }
}

// MARK: - Note sheet

struct VoiceNoteSheet: View {
    let noteID: UUID
    @ObservedObject private var store = VoiceNoteStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft: VoiceNote? = nil

    var body: some View {
        SheetPage(title: T("ملاحظة صوتية", "Voice note"),
                  saveTitle: T("حفظ", "Save"),
                  canSave: draft != nil,
                  onSave: {
                      if let value = draft { store.update(value) }
                  }) {
            if draft != nil {
                editor
            } else {
                EmptyState(icon: "questionmark.folder", title: T("غير موجودة", "Not found"),
                           text: T("ربما انحذفت هذه الملاحظة", "This note may have been deleted"))
            }
        }
        .onAppear {
            if draft == nil { draft = store.item(noteID) }
        }
    }

    private var titleBinding: Binding<String> {
        return Binding<String>(
            get: { draft?.title ?? "" },
            set: { value in draft?.title = value })
    }

    private var textBinding: Binding<String> {
        return Binding<String>(
            get: { draft?.text ?? "" },
            set: { value in draft?.text = value })
    }

    @ViewBuilder
    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            FieldBox(title: T("العنوان", "Title"), icon: "textformat", text: titleBinding)
            Text(T("النص", "Text"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            TextEditor(text: textBinding)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 200)
                .padding(8)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = draft?.text ?? ""
                    Haptics.success()
                } label: {
                    ActionChip(title: T("نسخ", "Copy"), icon: "doc.on.doc.fill")
                }
                ShareLink(item: draft?.text ?? "") {
                    ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
                }
            }
        }
        .panel()
        AIQuickPanel(text: draft?.text ?? "")
        Button(role: .destructive) {
            store.delete(noteID)
            draft = nil
            dismiss()
        } label: {
            Text(T("حذف الملاحظة", "Delete note"))
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
    }
}
