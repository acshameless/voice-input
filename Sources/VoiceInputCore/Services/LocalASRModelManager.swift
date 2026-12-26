import CryptoKit
import Foundation

public enum LocalModelDownloadState: Equatable, Sendable {
    case notInstalled
    case downloading(progress: Double, receivedMB: Double, totalMB: Double)
    case installed
    case failed(String)
}

/// Manages on-device GGML Whisper models in `~/Library/Application Support/VoiceInput/Models/`
/// and discovers the local `whisper-server` / `whisper-cli` runtime binaries.
public final class LocalASRModelManager: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    public static let shared = LocalASRModelManager()

    public let modelsDirectory: URL

    private let lock = NSLock()
    private var activeTasks: [String: URLSessionDownloadTask] = [:]
    private var progressHandlers: [String: (Double, Double, Double) -> Void] = [:]
    private var completionHandlers: [String: (Result<URL, Error>) -> Void] = [:]
    private var remainingFallbacks: [String: [ModelDownloadSource]] = [:]
    private lazy var downloadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 3600
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    public init(modelsDirectory: URL? = nil) {
        if let dir = modelsDirectory {
            self.modelsDirectory = dir
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.modelsDirectory = appSupport.appendingPathComponent("VoiceInput/Models", isDirectory: true)
        }
        super.init()
        try? FileManager.default.createDirectory(at: self.modelsDirectory, withIntermediateDirectories: true)
    }

    public func modelURL(for model: LocalWhisperModel) -> URL {
        modelsDirectory.appendingPathComponent(model.filename)
    }

    public func isInstalled(_ model: LocalWhisperModel) -> Bool {
        let path = modelURL(for: model).path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? Int64 else {
            return false
        }
        return size >= model.expectedMinBytes / 2
    }

    public func installedModelURL(id: String) -> URL? {
        let model = LocalWhisperModel.find(id: id)
        guard isInstalled(model) else { return nil }
        return modelURL(for: model)
    }

    public func firstInstalledModel() -> LocalWhisperModel? {
        LocalWhisperModel.catalog.first(where: { isInstalled($0) })
    }

    public func isDownloading(_ modelID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeTasks[modelID] != nil
    }

    public func deleteModel(_ model: LocalWhisperModel) throws {
        cancelDownload(modelID: model.id)
        let url = modelURL(for: model)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func download(
        model: LocalWhisperModel,
        source: ModelDownloadSource = .defaultSource,
        onProgress: @escaping @Sendable (Double, Double, Double) -> Void,
        onCompletion: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        cancelDownload(modelID: model.id)
        try? FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)

        let url = model.downloadURL(for: source)
        let task = downloadSession.downloadTask(with: url)
        task.taskDescription = model.id

        lock.lock()
        activeTasks[model.id] = task
        progressHandlers[model.id] = onProgress
        completionHandlers[model.id] = onCompletion
        remainingFallbacks[model.id] = source.fallbackSources
        lock.unlock()

        task.resume()
    }

    public func cancelDownload(modelID: String) {
        lock.lock()
        let task = activeTasks.removeValue(forKey: modelID)
        progressHandlers.removeValue(forKey: modelID)
        completionHandlers.removeValue(forKey: modelID)
        remainingFallbacks.removeValue(forKey: modelID)
        lock.unlock()
        task?.cancel()
    }

    // MARK: - Runtime Binary Discovery

    public static func findWhisperServerBinary() -> URL? {
        findBinary(named: "whisper-server")
    }

    public static func findWhisperCLIBinary() -> URL? {
        findBinary(named: "whisper-cli")
    }

    public static var isRuntimeAvailable: Bool {
        findWhisperServerBinary() != nil || findWhisperCLIBinary() != nil
    }

    private static func findBinary(named name: String) -> URL? {
        var candidates: [String] = []
        if let resourcePath = Bundle.main.resourcePath {
            candidates.append((resourcePath as NSString).appendingPathComponent("bin/\(name)"))
            candidates.append((resourcePath as NSString).appendingPathComponent(name))
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)"
        ])
        for path in candidates {
            if FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    public static func sha256Hex(of fileURL: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 1_048_576)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func findBrewBinary() -> URL? {
        for path in ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"] {
            if FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// Installs `whisper-cpp` via Homebrew in the background if the user clicks "Install Runtime".
    public static func installRuntimeViaHomebrew(completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        guard let brewURL = findBrewBinary() else {
            completion(.failure(NSError(
                domain: "VoiceInput.LocalASR",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Homebrew not found. Run: brew install whisper-cpp"]
            )))
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = brewURL
            process.arguments = ["install", "whisper-cpp"]
            var env = ProcessInfo.processInfo.environment
            env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
            env["HOMEBREW_NO_ENV_HINTS"] = "1"
            process.environment = env

            let pipe = Pipe()
            process.standardError = pipe
            process.standardOutput = pipe

            do {
                try process.run()
                // Drain combined pipe BEFORE waitUntilExit() to prevent OS pipe buffer deadlock
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus == 0 && Self.isRuntimeAvailable {
                    completion(.success(()))
                } else {
                    let output = String(data: data, encoding: .utf8) ?? "brew install whisper-cpp failed"
                    let tail = String(output.suffix(200))
                    completion(.failure(NSError(
                        domain: "VoiceInput.LocalASR",
                        code: Int(process.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: tail]
                    )))
                }
            } catch {
                completion(.failure(error))
            }
        }
    }

    // MARK: - URLSessionDownloadDelegate

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let modelID = downloadTask.taskDescription else { return }
        let model = LocalWhisperModel.find(id: modelID)
        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : model.expectedMinBytes
        let progress = min(0.99, max(0.0, Double(totalBytesWritten) / Double(expected)))
        let receivedMB = Double(totalBytesWritten) / 1_048_576.0
        let totalMB = Double(expected) / 1_048_576.0

        lock.lock()
        let handler = progressHandlers[modelID]
        lock.unlock()

        if let handler = handler {
            DispatchQueue.main.async {
                handler(progress, receivedMB, totalMB)
            }
        }
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let modelID = downloadTask.taskDescription else { return }
        let model = LocalWhisperModel.find(id: modelID)
        let dest = modelURL(for: model)

        // Verify HTTP 2xx before accepting downloaded file
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            handleDownloadFailure(
                modelID: modelID,
                error: NSError(
                    domain: "VoiceInput.Download",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) downloading \(model.filename)"]
                )
            )
            return
        }

        do {
            try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: location, to: dest)

            guard isInstalled(model) else {
                try? FileManager.default.removeItem(at: dest)
                throw NSError(
                    domain: "VoiceInput.Download",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "Downloaded model file is incomplete."]
                )
            }

            lock.lock()
            activeTasks.removeValue(forKey: modelID)
            progressHandlers.removeValue(forKey: modelID)
            let completion = completionHandlers.removeValue(forKey: modelID)
            remainingFallbacks.removeValue(forKey: modelID)
            lock.unlock()

            if let completion = completion {
                DispatchQueue.main.async {
                    completion(.success(dest))
                }
            }
        } catch {
            handleDownloadFailure(modelID: modelID, error: error)
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error, let modelID = task.taskDescription else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        handleDownloadFailure(modelID: modelID, error: error)
    }

    private func handleDownloadFailure(modelID: String, error: Error) {
        let model = LocalWhisperModel.find(id: modelID)

        // Automatically try remaining fallback sources (e.g. ModelScope -> HF-Mirror -> Hugging Face)
        lock.lock()
        var fallbacks = remainingFallbacks[modelID] ?? []
        let completion = completionHandlers[modelID]
        if !fallbacks.isEmpty && completion != nil {
            let nextSource = fallbacks.removeFirst()
            remainingFallbacks[modelID] = fallbacks
            let fallbackTask = downloadSession.downloadTask(with: model.downloadURL(for: nextSource))
            fallbackTask.taskDescription = modelID
            activeTasks[modelID] = fallbackTask
            lock.unlock()
            fallbackTask.resume()
            return
        }

        activeTasks.removeValue(forKey: modelID)
        progressHandlers.removeValue(forKey: modelID)
        completionHandlers.removeValue(forKey: modelID)
        remainingFallbacks.removeValue(forKey: modelID)
        lock.unlock()

        if let completion = completion {
            DispatchQueue.main.async {
                completion(.failure(error))
            }
        }
    }
}
