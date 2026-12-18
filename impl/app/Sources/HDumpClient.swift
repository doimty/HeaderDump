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
    let encrypted: Bool?
    private enum CodingKeys: String, CodingKey { case bundleID, name, version, path, executable, encrypted }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decode(String.self, forKey: .version)
        path = try c.decode(String.self, forKey: .path)
        executable = try c.decode(String.self, forKey: .executable)
        encrypted = c.decodeLenientBool(forKey: .encrypted)
    }
}
extension KeyedDecodingContainer {
    // Older hdump builds wrote encrypted as 0/1; accept both forms, and null as unknown.
    func decodeLenientBool(forKey key: Key) -> Bool? {
        if let value = try? decodeIfPresent(Bool.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int.self, forKey: key), value == 0 || value == 1 { return value == 1 }
        return nil
    }
}
func encryptionBadge(_ encrypted: Bool?) -> String? {
    guard let encrypted = encrypted else { return L("encryption_unknown") }
    return encrypted ? L("encrypted") : nil
}
struct DumpImage: Decodable {
    let name: String
    let path: String
    let kind: String
    let encrypted: Bool?
    private enum CodingKeys: String, CodingKey { case name, path, kind, encrypted }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        kind = try c.decode(String.self, forKey: .kind)
        encrypted = c.decodeLenientBool(forKey: .encrypted)
    }
    var roleTitle: String {
        switch kind {
        case "main": return L("image_main")
        case "framework": return L("image_framework")
        case "appex": return L("image_extension")
        case "dylib": return L("image_library")
        case "shared-cache": return L("image_shared_cache")
        default: return L("images")
        }
    }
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
        // APFS limits a path component in bytes. Eighty Han characters plus
        // mode/date/UUID exceed 255 bytes even though the character count fits.
        var safe = ""; var bytes = 0
        for scalar in name.unicodeScalars {
            let piece = CharacterSet.alphanumerics.contains(scalar) || "-_.".unicodeScalars.contains(scalar) ? String(scalar) : "_"
            let length = piece.utf8.count
            guard bytes + length <= 160 else { break }
            safe += piece; bytes += length
        }
        if safe.isEmpty { safe = "HeaderDump" }
        // Export browsing skips hidden entries. Keep dot-prefixed app/image
        // names visible, including their sibling ZIP, after a successful export.
        if safe.hasPrefix(".") { safe = "_" + safe }
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyyMMdd-HHmmss"
        return (outputRoot as NSString).appendingPathComponent("\(safe)-\(mode.rawValue)-\(format.string(from: Date()))-\(UUID().uuidString.prefix(6))")
    }
}

enum ProgressEvent {
    case progress(Int, Int, String), ok(String), error(String), warning(String), diagnostic(String)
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
        if line.hasPrefix("WARN ") { return .warning(String(line.dropFirst(5))) }
        return .diagnostic(line)
    }
}
struct CommandResult { let output: Data; let status: Int32; let error: String?; let directory: String? }

// Cancellation reaches the setuid supervisor even when the app itself is mobile.
// The supervisor owns child termination and temporary injection cleanup.
final class CommandHandle {
    private let lock = NSLock()
    private var input: Int32 = -1
    private var cancelled = false
    func attach(_ fd: Int32) {
        lock.lock(); defer { lock.unlock() }; input = fd
        if cancelled { signalCancellation() }
    }
    func cancel() {
        lock.lock(); defer { lock.unlock() }; cancelled = true; signalCancellation()
    }
    private func signalCancellation() {
        guard input >= 0 else { return }
        var byte: UInt8 = 1
        // The bridge sets SO_NOSIGPIPE. Retry a signal-interrupted send so the
        // UI's one cancellation request cannot be lost after disabling its button.
        var count: Int
        repeat { count = send(input, &byte, 1, MSG_DONTWAIT) } while count < 0 && errno == EINTR
    }
    func finish() {
        lock.lock(); defer { lock.unlock() }
        if input >= 0 { close(input); input = -1 }
    }
}

// Both pipes are drained concurrently, including while waiting for the child, so large
// JSON listings and chatty progress cannot deadlock. argv never passes through a shell.
final class HDumpClient {
    static let shared = HDumpClient()
    @discardableResult
    func run(_ arguments: [String], event: ((ProgressEvent) -> Void)? = nil,
             completion: @escaping (Result<CommandResult, Error>) -> Void) -> CommandHandle {
        let handle = CommandHandle()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let tool = Paths.tool
                guard access(tool, X_OK) == 0 else { throw HDError(LF("missing_cli", tool)) }
                var child = HDChild(pid: -1, stdout_fd: -1, stderr_fd: -1, cancel_fd: -1)
                var argv = ([tool] + arguments).map { strdup($0) }
                argv.append(nil)
                defer { for p in argv { if let p = p { free(p) } } }
                let spawnCode = tool.withCString { path in argv.withUnsafeMutableBufferPointer { hd_spawn(path, $0.baseAddress!, &child) } }
                guard spawnCode == 0 else { throw HDError(String(cString: strerror(spawnCode))) }
                handle.attach(child.cancel_fd); defer { handle.finish() }
                let outputFD = child.stdout_fd, errorFD = child.stderr_fd
                let group = DispatchGroup(); let lock = NSLock()
                var output = Data(); var overflow = false; var commandError: String?; var directory: String?; var readError: String?
                func failedRead(_ code: Int32) {
                    let message = LF("read_output_failed", String(cString: strerror(code)))
                    lock.lock(); if readError == nil { readError = message }; lock.unlock()
                    handle.cancel()
                }
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { close(outputFD); group.leave() }
                    var buffer = [UInt8](repeating: 0, count: 16384)
                    while true {
                        let count = read(outputFD, &buffer, buffer.count)
                        if count < 0 {
                            let code = errno; if code == EINTR { continue }
                            failedRead(code); break
                        }
                        if count == 0 { break }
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
                        if count < 0 {
                            let code = errno; if code == EINTR { continue }
                            failedRead(code); break
                        }
                        if count == 0 { break }
                        pending.append(contentsOf: buffer.prefix(count))
                        while let newline = pending.firstIndex(of: 10) {
                            emit(Data(pending[..<newline])); pending.removeSubrange(...newline)
                        }
                        if pending.count > 256 * 1024 { emit(pending); pending.removeAll(keepingCapacity: true) }
                    }
                    if !pending.isEmpty { emit(pending) }
                }
                let status = hd_wait(child.pid); group.wait()
                lock.lock(); let result = CommandResult(output: output, status: status, error: commandError, directory: directory); let tooLarge = overflow; let readFailure = readError; lock.unlock()
                if let failure = readFailure { throw HDError(failure) }
                if tooLarge { throw HDError(L("output_too_large")) }
                if status != 0 || result.error != nil { throw HDError(result.error ?? LF("exit_status", status)) }
                DispatchQueue.main.async { completion(.success(result)) }
            } catch { DispatchQueue.main.async { completion(.failure(error)) } }
        }
        return handle
    }
    private func decode<Value>(_ result: Result<CommandResult, Error>,
                               transform: @escaping (Data) throws -> Value,
                               completion: @escaping (Result<Value, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let parsed = result.flatMap { command in
                Result { try transform(command.output) }.mapError { error -> Error in
                    // Show what hdump actually printed, so a malformed list can be diagnosed on device.
                    guard error is DecodingError else { return error }
                    let head = String(decoding: command.output.prefix(240), as: UTF8.self)
                        .replacingOccurrences(of: "\n", with: " ")
                    return HDError("hdump JSON: \(error)\nstdout(\(command.output.count)B): \(head.isEmpty ? "<empty>" : head)")
                }
            }
            DispatchQueue.main.async { completion(parsed) }
        }
    }
    func apps(completion: @escaping (Result<[InstalledApp], Error>) -> Void) {
        run(["list", "apps", "--json"]) { result in
            self.decode(result, transform: { data in
                try JSONDecoder().decode([InstalledApp].self, from: data)
                    .filter { !Paths.isOwnApp($0.bundleID, path: $0.path) }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }, completion: completion)
        }
    }
    func images(_ app: InstalledApp, completion: @escaping (Result<[DumpImage], Error>) -> Void) {
        run(["list", "images", app.bundleID, "--json"]) { result in
            self.decode(result, transform: { try JSONDecoder().decode([DumpImage].self, from: $0) }, completion: completion)
        }
    }
    func systemImages(completion: @escaping (Result<[DumpImage], Error>) -> Void) {
        run(["list", "system", "--json"]) { result in
            self.decode(result, transform: { try JSONDecoder().decode([DumpImage].self, from: $0) }, completion: completion)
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
    private(set) var cancelling = false
    private(set) var warnings: [String] = []
    private var command: CommandHandle?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    func start(target: String, name: String, mode: DumpMode, image: String?) throws {
        guard !running else { throw HDError(L("already_exporting")) }
        guard target != "com.doimty.headerdump", !Paths.isOwnApp("", path: target) else { throw HDError(L("self_export")) }
        let directory = Preferences.freshOutput(name: name, mode: mode)
        guard !ExportFiles.isBeingDeleted(Paths.url(directory)) else { throw HDError(L("deletion_in_progress")) }
        running = true; succeeded = false; cancelling = false; warnings = []; fraction = 0; title = name; message = L("preparing")
        output = directory
        var arguments = ["dump", "--mode", mode.rawValue, "-o", directory, "--zip"]
        if let image = image { arguments += ["--image", image] }
        arguments += ["--", target]
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "HeaderDump export") { [weak self] in
            self?.cancel(); self?.endBackgroundTask()
        }
        notify()
        command = HDumpClient.shared.run(arguments, event: { [weak self] event in
            guard let self = self else { return }
            switch event {
            case .progress(let done, let total, let item): self.fraction = Float(done) / Float(total); self.message = "\(done)/\(total)  \(item)"
            case .ok(let directory): self.output = directory; self.message = L("finishing")
            case .error(let message): self.message = message
            case .warning(let warning):
                if self.warnings.count < 32 { self.warnings.append(warning) }
            case .diagnostic: break
            }
            if self.cancelling { self.message = L("cancelling_export") }
            self.notify()
        }) { [weak self] result in
            guard let self = self else { return }; self.running = false; self.cancelling = false; self.command = nil
            switch result {
            case .success(let value):
                if let path = value.directory, path.hasPrefix("/"), !path.isEmpty {
                    self.output = path; self.succeeded = true; self.fraction = 1
                    self.message = L(self.warnings.isEmpty ? "export_complete" : "export_partial")
                } else { self.message = L("missing_ok") }
            case .failure(let error): self.message = error.localizedDescription
            }
            self.endBackgroundTask(); self.notify()
            Feedback.result(self.succeeded && self.warnings.isEmpty)
            NotificationCenter.default.post(name: .exportsChanged, object: nil)
        }
    }
    func cancel() {
        guard running, !cancelling else { return }
        cancelling = true; message = L("cancelling_export"); command?.cancel(); notify()
    }
    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }
    private func notify() { NotificationCenter.default.post(name: .jobChanged, object: nil) }
}
