import UIKit
import Darwin

struct HDError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}
enum Paths {
    static func copy(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
        guard let pointer = pointer else { return "" }; defer { free(pointer) }; return String(cString: pointer)
    }
    static var tool: String { copy(hd_copy_tool_path()) }
    static func host(_ path: String) -> String { path.withCString { copy(hd_copy_host_path($0)) } }
    static func real(_ path: String) -> String { path.withCString { copy(hd_copy_real_path($0)) } }
    static func url(_ path: String) -> URL { URL(fileURLWithPath: host(path)) }
    static func isOwnApp(_ id: String, path: String) -> Bool {
        id == "com.doimty.headerdump" || id == Bundle.main.bundleIdentifier ||
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path == Bundle.main.bundleURL.resolvingSymlinksInPath().path
    }
}
struct InstalledApp: Decodable {
    let bundleID: String
    let name: String
    let version: String
    let path: String
    let executable: String
    let encrypted: Bool
}
struct DumpImage: Decodable {
    let name: String
    let path: String
    let kind: String
    let encrypted: Bool?
}
enum DumpMode: String, CaseIterable {
    case runtime, ipsw
    var title: String { L(self == .runtime ? "runtime" : "ipsw") }
}
extension Notification.Name {
    static let exportsChanged = Notification.Name("HDExportsChanged")
    static let settingsChanged = Notification.Name("HDSettingsChanged")
    static let jobChanged = Notification.Name("HDJobChanged")
}
enum Preferences {
    static let defaultRoot = "/var/mobile/Documents/HeaderDump"
    static var mode: DumpMode {
        get { DumpMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "runtime") ?? .runtime }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "mode") }
    }
    static var outputRoot: String {
        get { UserDefaults.standard.string(forKey: "outputRoot") ?? defaultRoot }
        set {
            var roots = knownRoots; if !roots.contains(newValue) { roots.append(newValue) }
            UserDefaults.standard.set(roots, forKey: "outputRoots")
            UserDefaults.standard.set(newValue, forKey: "outputRoot")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }
    static var knownRoots: [String] {
        Array(Set([defaultRoot, outputRootValue] + (UserDefaults.standard.stringArray(forKey: "outputRoots") ?? []))).sorted()
    }
    private static var outputRootValue: String { UserDefaults.standard.string(forKey: "outputRoot") ?? defaultRoot }
    static func freshOutput(name: String, mode: DumpMode) -> String {
        let safe = String(name.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) ? Character(String($0)) : "_" }.prefix(80))
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyyMMdd-HHmmss"
        return (outputRoot as NSString).appendingPathComponent("\(safe)-\(mode.rawValue)-\(format.string(from: Date()))-\(UUID().uuidString.prefix(6))")
    }
}

enum ProgressEvent {
    case progress(Int, Int, String), ok(String), error(String), diagnostic(String)
    static func parse(_ line: String) -> ProgressEvent {
        if line.hasPrefix("PROGRESS ") {
            let payload = line.dropFirst(9)
            let parts = payload.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            let counts = (parts.first ?? "").split(separator: "/", omittingEmptySubsequences: false)
            if counts.count == 2, let done = Int(counts[0]), let total = Int(counts[1]), done >= 0, total > 0, done <= total {
                return .progress(done, total, parts.count > 1 ? String(parts[1]) : "")
            }
        }
        if line.hasPrefix("OK ") { return .ok(String(line.dropFirst(3))) }
        if line.hasPrefix("ERR ") { return .error(String(line.dropFirst(4))) }
        return .diagnostic(line)
    }
}
struct CommandResult { let output: Data; let status: Int32; let error: String?; let directory: String? }

// Both pipes are drained concurrently, including while waiting for the child, so large
// JSON listings and chatty progress cannot deadlock. argv never passes through a shell.
final class HDumpClient {
    static let shared = HDumpClient()
    func run(_ arguments: [String], event: ((ProgressEvent) -> Void)? = nil,
             completion: @escaping (Result<CommandResult, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let tool = Paths.tool
                guard access(tool, X_OK) == 0 else { throw HDError(LF("missing_cli", tool)) }
                var child = HDChild(pid: -1, stdout_fd: -1, stderr_fd: -1)
                var argv = ([tool] + arguments).map { strdup($0) }
                argv.append(nil)
                defer { for p in argv { if let p = p { free(p) } } }
                let spawnCode = tool.withCString { path in argv.withUnsafeMutableBufferPointer { hd_spawn(path, $0.baseAddress!, &child) } }
                guard spawnCode == 0 else { throw HDError(String(cString: strerror(spawnCode))) }
                let outputFD = child.stdout_fd, errorFD = child.stderr_fd
                let group = DispatchGroup(); let lock = NSLock()
                var output = Data(); var overflow = false; var commandError: String?; var directory: String?
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { close(outputFD); group.leave() }
                    var buffer = [UInt8](repeating: 0, count: 16384)
                    while true {
                        let count = read(outputFD, &buffer, buffer.count)
                        if count < 0 && errno == EINTR { continue }; if count <= 0 { break }
                        lock.lock()
                        if output.count + count <= 32 * 1024 * 1024 { output.append(contentsOf: buffer.prefix(count)) } else { overflow = true }
                        lock.unlock()
                    }
                }
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { close(errorFD); group.leave() }
                    var buffer = [UInt8](repeating: 0, count: 4096); var pending = Data()
                    func emit(_ data: Data) {
                        let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
                        guard !line.isEmpty else { return }
                        let parsed = ProgressEvent.parse(line)
                        lock.lock()
                        if case .error(let value) = parsed { commandError = value }
                        if case .ok(let value) = parsed { directory = value }
                        lock.unlock()
                        if let event = event { DispatchQueue.main.async { event(parsed) } }
                    }
                    while true {
                        let count = read(errorFD, &buffer, buffer.count)
                        if count < 0 && errno == EINTR { continue }; if count <= 0 { break }
                        pending.append(contentsOf: buffer.prefix(count))
                        while let newline = pending.firstIndex(of: 10) {
                            emit(Data(pending[..<newline])); pending.removeSubrange(...newline)
                        }
                        if pending.count > 256 * 1024 { emit(pending); pending.removeAll(keepingCapacity: true) }
                    }
                    if !pending.isEmpty { emit(pending) }
                }
                let status = hd_wait(child.pid); group.wait()
                lock.lock(); let result = CommandResult(output: output, status: status, error: commandError, directory: directory); let tooLarge = overflow; lock.unlock()
                if tooLarge { throw HDError(L("output_too_large")) }
                if status != 0 || result.error != nil { throw HDError(result.error ?? LF("exit_status", status)) }
                DispatchQueue.main.async { completion(.success(result)) }
            } catch { DispatchQueue.main.async { completion(.failure(error)) } }
        }
    }
    func apps(completion: @escaping (Result<[InstalledApp], Error>) -> Void) {
        run(["list", "apps", "--json"]) { result in
            completion(result.flatMap { value in Result {
                try JSONDecoder().decode([InstalledApp].self, from: value.output)
                    .filter { !Paths.isOwnApp($0.bundleID, path: $0.path) }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            } })
        }
    }
    func images(_ app: InstalledApp, completion: @escaping (Result<[DumpImage], Error>) -> Void) {
        run(["list", "images", app.bundleID, "--json"]) { result in
            completion(result.flatMap { value in Result { try JSONDecoder().decode([DumpImage].self, from: value.output) } })
        }
    }
    func systemImages(completion: @escaping (Result<[DumpImage], Error>) -> Void) {
        run(["list", "system", "--json"]) { result in
            completion(result.flatMap { value in Result { try JSONDecoder().decode([DumpImage].self, from: value.output) } })
        }
    }
}

final class ExportJob {
    static let shared = ExportJob()
    private(set) var running = false
    private(set) var output: String?
    private(set) var title = ""
    private(set) var message = ""
    private(set) var fraction: Float = 0
    private(set) var succeeded = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    func start(target: String, name: String, mode: DumpMode, image: String?) throws {
        guard !running else { throw HDError(L("already_exporting")) }
        guard target != "com.doimty.headerdump", !Paths.isOwnApp("", path: target) else { throw HDError(L("self_export")) }
        running = true; succeeded = false; fraction = 0; title = name; message = L("preparing")
        let directory = Preferences.freshOutput(name: name, mode: mode); output = directory
        var arguments = ["dump", "--mode", mode.rawValue, "-o", directory, "--zip"]
        if let image = image { arguments += ["--image", image] }
        arguments += ["--", target]
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "HeaderDump export") { [weak self] in
            // Keep the child supervisor in charge of cleanup; iOS may suspend the UI.
            self?.endBackgroundTask()
        }
        notify()
        HDumpClient.shared.run(arguments, event: { [weak self] event in
            guard let self = self else { return }
            switch event {
            case .progress(let done, let total, let item): self.fraction = Float(done) / Float(total); self.message = "\(done)/\(total)  \(item)"
            case .ok(let directory): self.output = directory; self.message = L("finishing")
            case .error(let message): self.message = message
            case .diagnostic: break
            }
            self.notify()
        }) { [weak self] result in
            guard let self = self else { return }; self.running = false
            switch result {
            case .success(let value):
                if let path = value.directory, path.hasPrefix("/"), !path.isEmpty {
                    self.output = path; self.succeeded = true; self.fraction = 1; self.message = L("export_complete")
                } else { self.message = L("missing_ok") }
            case .failure(let error): self.message = error.localizedDescription
            }
            self.endBackgroundTask(); self.notify()
            NotificationCenter.default.post(name: .exportsChanged, object: nil)
        }
    }
    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }
    private func notify() { NotificationCenter.default.post(name: .jobChanged, object: nil) }
}
