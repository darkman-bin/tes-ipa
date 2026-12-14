import SwiftUI
import UIKit
import JavaScriptCore

// MARK: - Runner

struct JSLine: Identifiable {
    let id = UUID()
    let level: String
    let text: String
}

/// One run of user code. Everything touching the JavaScript context happens on `queue`,
/// so a script stuck in a loop never freezes the app.
final class JSRun {
    private let queue = DispatchQueue(label: "darkman.jsrun")
    private let lock = NSLock()
    private var stopped = false
    private var outstanding = 0
    private var nextTimer = 1
    private var live: Set<Int> = []
    private var mainDone = false
    private var finished = false
    private let onLine: (String, String) -> Void
    private let onDone: () -> Void

    init(onLine: @escaping (String, String) -> Void, onDone: @escaping () -> Void) {
        self.onLine = onLine
        self.onDone = onDone
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    func start(_ code: String) {
        queue.async {
            self.execute(code)
        }
    }

    // MARK: Internals

    private func send(_ level: String, _ text: String) {
        if isStopped { return }
        onLine(level, text)
    }

    private func finish() {
        if finished { return }
        finished = true
        if isStopped { return }
        onDone()
    }

    private func checkDone() {
        if mainDone && outstanding == 0 { finish() }
    }

    private func describe(_ exception: JSValue?) -> String {
        var text = exception?.toString() ?? "Error"
        if let line = exception?.objectForKeyedSubscript("line"), line.isNumber {
            text += "  (line " + String(line.toInt32()) + ")"
        }
        return text
    }

    private func execute(_ code: String) {
        guard let context = JSContext() else {
            send("error", "JavaScript is not available")
            finish()
            return
        }
        context.exceptionHandler = { [weak self] _, exception in
            guard let self = self else { return }
            self.send("error", self.describe(exception))
        }
        install(context)
        let result = context.evaluateScript(code)
        mainDone = true
        if let value = result, !value.isUndefined {
            if let formatter = context.objectForKeyedSubscript("__fmt") {
                if let shown = formatter.call(withArguments: [value])?.toString() {
                    send("result", shown)
                }
            }
        }
        checkDone()
    }

    private func install(_ context: JSContext) {
        let emit: @convention(block) (String, String) -> Void = { [weak self] level, text in
            self?.send(level, text)
        }
        context.setObject(emit, forKeyedSubscript: "__emit" as NSString)

        let setTimer: @convention(block) (JSValue, Double, Bool) -> Int = { [weak self] fn, ms, repeating in
            guard let self = self else { return 0 }
            return self.addTimer(fn, ms: ms, repeating: repeating)
        }
        context.setObject(setTimer, forKeyedSubscript: "__setTimer" as NSString)

        let clearTimer: @convention(block) (Int) -> Void = { [weak self] id in
            self?.removeTimer(id)
        }
        context.setObject(clearTimer, forKeyedSubscript: "__clearTimer" as NSString)

        let fetch: @convention(block) (String, String, JSValue, JSValue) -> Void = { [weak self] url, options, ok, fail in
            self?.startFetch(url, options, ok, fail)
        }
        context.setObject(fetch, forKeyedSubscript: "__fetch" as NSString)

        context.evaluateScript(JSRun.prelude)
    }

    // MARK: Timers

    private func addTimer(_ fn: JSValue, ms: Double, repeating: Bool) -> Int {
        let id = nextTimer
        nextTimer += 1
        live.insert(id)
        outstanding += 1
        schedule(id, fn, ms, repeating)
        return id
    }

    private func removeTimer(_ id: Int) {
        if live.remove(id) != nil {
            outstanding -= 1
            checkDone()
        }
    }

    private func schedule(_ id: Int, _ fn: JSValue, _ ms: Double, _ repeating: Bool) {
        let delay = Int(min(max(0, ms), 600_000))
        queue.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
            guard let self = self else { return }
            if self.isStopped || !self.live.contains(id) { return }
            _ = fn.call(withArguments: [])
            if repeating && self.live.contains(id) && !self.isStopped {
                self.schedule(id, fn, max(ms, 10), true)
            } else {
                if self.live.remove(id) != nil { self.outstanding -= 1 }
                self.checkDone()
            }
        }
    }

    // MARK: Fetch

    private func startFetch(_ urlText: String, _ options: String, _ ok: JSValue, _ fail: JSValue) {
        guard let url = URL(string: urlText) else {
            _ = fail.call(withArguments: ["Invalid URL"])
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        if let raw = options.data(using: .utf8) {
            let parsed = try? JSONSerialization.jsonObject(with: raw)
            if let object = parsed as? [String: Any] {
                if let method = object["method"] as? String { request.httpMethod = method.uppercased() }
                if let headers = object["headers"] as? [String: Any] {
                    for (name, value) in headers {
                        request.setValue(String(describing: value), forHTTPHeaderField: name)
                    }
                }
                if let body = object["body"] as? String { request.httpBody = Data(body.utf8) }
            }
        }
        outstanding += 1
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            self.queue.async {
                self.outstanding -= 1
                if self.isStopped { return }
                if let error = error {
                    _ = fail.call(withArguments: [error.localizedDescription])
                } else {
                    let http = response as? HTTPURLResponse
                    let status = http?.statusCode ?? 0
                    let body = String(decoding: data ?? Data(), as: UTF8.self)
                    var headers: [String: String] = [:]
                    if let fields = http?.allHeaderFields {
                        for (name, value) in fields {
                            headers[String(describing: name)] = String(describing: value)
                        }
                    }
                    var headerText = "{}"
                    if let raw = try? JSONSerialization.data(withJSONObject: headers) {
                        headerText = String(decoding: raw, as: UTF8.self)
                    }
                    _ = ok.call(withArguments: [status, body, headerText])
                }
                self.checkDone()
            }
        }.resume()
    }

    // MARK: JavaScript side

    static let prelude = """
    var __fmt = function (v) {
      if (typeof v === 'string') return v;
      if (v === undefined) return 'undefined';
      if (v === null) return 'null';
      if (typeof v === 'function') return String(v);
      if (v instanceof Error) return String(v.stack || v);
      try {
        if (typeof v === 'object') return JSON.stringify(v, null, 2);
        return String(v);
      } catch (e) { return String(v); }
    };
    var __args = function (list) { return Array.prototype.map.call(list, __fmt).join(' '); };
    var console = {
      log: function () { __emit('log', __args(arguments)); },
      info: function () { __emit('info', __args(arguments)); },
      warn: function () { __emit('warn', __args(arguments)); },
      error: function () { __emit('error', __args(arguments)); },
      debug: function () { __emit('log', __args(arguments)); },
      table: function (v) { __emit('log', __fmt(v)); },
      clear: function () { __emit('clear', ''); }
    };
    var print = console.log;
    var setTimeout = function (f, ms) {
      var extra = Array.prototype.slice.call(arguments, 2);
      return __setTimer(function () { f.apply(null, extra); }, ms || 0, false);
    };
    var setInterval = function (f, ms) {
      var extra = Array.prototype.slice.call(arguments, 2);
      return __setTimer(function () { f.apply(null, extra); }, ms || 0, true);
    };
    var clearTimeout = function (id) { __clearTimer(id); };
    var clearInterval = clearTimeout;
    var fetch = function (url, opts) {
      return new Promise(function (resolve, reject) {
        __fetch(String(url), JSON.stringify(opts || {}), function (status, body, headers) {
          resolve({
            ok: status >= 200 && status < 300,
            status: status,
            url: String(url),
            headers: JSON.parse(headers),
            text: function () { return Promise.resolve(body); },
            json: function () {
              try { return Promise.resolve(JSON.parse(body)); } catch (e) { return Promise.reject(e); }
            }
          });
        }, function (message) { reject(new Error(message)); });
      });
    };
    """
}

// MARK: - Model

@MainActor
final class JSPlayModel: ObservableObject {
    @Published var lines: [JSLine] = []
    @Published var running = false
    private var run: JSRun? = nil
    private var token = UUID()

    func start(_ code: String) {
        run?.stop()
        lines = []
        running = true
        let mine = UUID()
        token = mine
        let job = JSRun(onLine: { [weak self] level, text in
            Task { @MainActor in
                self?.append(level, text, mine)
            }
        }, onDone: { [weak self] in
            Task { @MainActor in
                self?.finish(mine)
            }
        })
        run = job
        job.start(code)
    }

    func stop() {
        run?.stop()
        run = nil
        if running {
            running = false
            lines.append(JSLine(level: "system", text: T("تم الإيقاف", "Stopped")))
        }
    }

    func clear() {
        lines = []
    }

    private func append(_ level: String, _ text: String, _ owner: UUID) {
        if owner != token { return }
        if level == "clear" {
            lines = []
            return
        }
        lines.append(JSLine(level: level, text: text))
        if lines.count > 500 { lines.removeFirst(lines.count - 500) }
    }

    private func finish(_ owner: UUID) {
        if owner != token { return }
        running = false
        run = nil
    }
}

// MARK: - Screen

struct JSExample: Identifiable {
    let id: String
    let title: String
    let code: String
}

struct JSPlayTool: View {
    @StateObject private var model = JSPlayModel()
    @State private var code = UserDefaults.standard.string(forKey: "js.draft") ?? JSPlayTool.starter
    @State private var copied = false

    static let starter = """
    // اكتب كود JavaScript واضغط تشغيل
    const nums = [1, 2, 3, 4, 5];
    const squares = nums.map(n => n * n);
    console.log('squares:', squares);
    console.log({ total: squares.reduce((a, b) => a + b, 0) });
    squares.length
    """

    private static let examples: [JSExample] = [
        JSExample(id: "fetch", title: "fetch JSON", code: """
        // طلب API وعرض النتيجة
        (async () => {
          const res = await fetch('https://api.github.com/repos/apple/swift');
          const data = await res.json();
          console.log(data.full_name, '⭐', data.stargazers_count);
        })();
        """),
        JSExample(id: "timers", title: "setTimeout / setInterval", code: """
        let n = 0;
        const id = setInterval(() => {
          n++;
          console.log('tick', n);
          if (n === 3) { clearInterval(id); console.log('done'); }
        }, 500);
        """),
        JSExample(id: "objects", title: "Objects & arrays", code: """
        const people = [
          { name: 'Ali', age: 31 },
          { name: 'Sara', age: 27 },
          { name: 'Omar', age: 35 }
        ];
        console.log(people.filter(p => p.age > 28).map(p => p.name));
        const byAge = [...people].sort((a, b) => a.age - b.age);
        console.log(byAge);
        """),
        JSExample(id: "dates", title: "Dates & JSON", code: """
        const now = new Date();
        console.log(now.toISOString());
        const text = JSON.stringify({ a: 1, b: [true, null] });
        console.log(text);
        console.log(JSON.parse(text).b.length);
        """)
    ]

    var body: some View {
        ToolPage(title: T("ملعب JavaScript", "JavaScript playground")) {
            VStack(spacing: 12) {
                CodeEditorBox(title: T("الكود", "Code"), text: $code, minHeight: 240)
                HStack(spacing: 10) {
                    if model.running {
                        Button {
                            model.stop()
                            Haptics.select()
                        } label: {
                            Label(T("إيقاف", "Stop"), systemImage: "stop.fill")
                        }
                        .buttonStyle(PrimaryButtonStyle(compact: true))
                    } else {
                        Button {
                            hideKeyboard()
                            Haptics.tap()
                            model.start(code)
                        } label: {
                            Label(T("تشغيل", "Run"), systemImage: "play.fill")
                        }
                        .buttonStyle(PrimaryButtonStyle(compact: true))
                    }
                    Menu {
                        ForEach(JSPlayTool.examples) { example in
                            Button(example.title) { code = example.code }
                        }
                    } label: {
                        ActionChip(title: T("أمثلة", "Examples"), icon: "text.book.closed.fill")
                    }
                }
                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = code
                        copied = true
                        Haptics.success()
                    } label: {
                        ActionChip(title: copied ? T("تم النسخ", "Copied") : T("نسخ الكود", "Copy code"), icon: "doc.on.doc.fill")
                    }
                    ShareLink(item: code) {
                        ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
                    }
                }
            }
            .panel()
            consoleCard
            Text(T("يشتغل الكود في الخلفية. لو علّق في حلقة لا نهائية اضغط إيقاف. تتوفر console وsetTimeout وfetch.",
                   "Code runs in the background. If it hangs in an endless loop, press Stop. console, setTimeout and fetch are available."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: code) { value in
            UserDefaults.standard.set(value, forKey: "js.draft")
            copied = false
        }
        .onDisappear { model.stop() }
    }

    private func color(_ level: String) -> Color {
        switch level {
        case "warn": return Color.orange
        case "error": return Color.red
        case "result": return Color.blue
        case "system": return Color.secondary
        default: return Color.primary
        }
    }

    private func prefix(_ level: String) -> String {
        switch level {
        case "warn": return "⚠ "
        case "error": return "✖ "
        case "result": return "← "
        default: return ""
        }
    }

    private var consoleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(title: T("الناتج", "Console"), icon: "terminal.fill")
                if model.running {
                    ProgressView()
                }
                MiniButton(symbol: "trash") { model.clear() }
            }
            if model.lines.isEmpty {
                Text(T("اضغط تشغيل لرؤية الناتج هنا", "Press Run to see the output here"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(model.lines) { line in
                        Text(prefix(line.level) + line.text)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(color(line.level))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .environment(\.layoutDirection, LayoutDirection.leftToRight)
                    }
                }
            }
        }
        .panel()
    }
}
