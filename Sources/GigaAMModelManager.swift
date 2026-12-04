import Foundation
import Combine
import CoreML
import CryptoKit
import os

private let modelManagerLog = OSLog(subsystem: "com.nick8cyber.omniflow", category: "LocalTranscription")

/// Installation lifecycle of the on-device GigaAM-v4 CoreML weights (spec 22 §4a).
enum GigaAMModelState: Equatable {
    case notInstalled
    case downloading(progress: Double)
    case verifying
    case compiling
    case ready
    case failed(String)
}

private struct GigaAMInstallReceipt: Codable {
    struct ArtifactRecord: Codable {
        let path: String
        let sha256: String
    }

    let modelID: String
    let revision: String
    let totalByteCount: Int64
    let installedAt: String
    let artifacts: [ArtifactRecord]
}

/// Manages user-initiated download, SHA-256 verification, CoreML compilation,
/// and deletion of the GigaAM-v4 on-device model.
final class GigaAMModelManager: ObservableObject {
    @Published private(set) var state: GigaAMModelState = .notInstalled
    @Published private(set) var isDeleting: Bool = false

    private let modelDirectory: URL
    private let lock = NSLock()
    private var installTask: Task<Void, Never>?
    private var activeDownloadTask: URLSessionDownloadTask?
    private var downloadGeneration: UInt64 = 0
    private var isDeletingLocked: Bool = false

    init(modelDirectory: URL = GigaAMModelManager.defaultModelDirectory()) {
        self.modelDirectory = modelDirectory
        self.state = Self.isInstalled(at: modelDirectory) ? .ready : .notInstalled
        Self.cleanupStagingDirectories(in: modelDirectory)
    }

    static func defaultModelDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent(AppName.displayName, isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
            .appendingPathComponent(GigaAMModelCatalog.modelID, isDirectory: true)
    }

    static func isInstalled(at modelDirectory: URL) -> Bool {
        let fm = FileManager.default
        let receiptURL = modelDirectory.appendingPathComponent("install_receipt.json")
        guard let receiptData = try? Data(contentsOf: receiptURL),
              let receipt = try? JSONDecoder().decode(GigaAMInstallReceipt.self, from: receiptData),
              receipt.modelID == GigaAMModelCatalog.modelID,
              receipt.revision == GigaAMModelCatalog.revision else {
            return false
        }
        let tokensURL = modelDirectory.appendingPathComponent("tokens.json")
        guard fm.fileExists(atPath: tokensURL.path) else { return false }
        let compiledDir = modelDirectory.appendingPathComponent("Compiled", isDirectory: true)
        for name in GigaAMModelCatalog.compiledModelNames {
            let compiledURL = compiledDir.appendingPathComponent("\(name).mlmodelc", isDirectory: true)
            if !fm.fileExists(atPath: compiledURL.path) {
                return false
            }
        }
        return true
    }

    func refreshState() {
        guard !isDeleting else { return }
        switch state {
        case .downloading, .verifying, .compiling:
            return
        case .notInstalled, .ready, .failed:
            break
        }
        Self.cleanupStagingDirectories(in: modelDirectory)
        let installed = Self.isInstalled(at: modelDirectory)
        publishState(installed ? .ready : .notInstalled)
    }

    func startDownload() {
        guard GigaAMModelCatalog.isRuntimeSupported else {
            publishState(.failed(GigaAMModelCatalog.unsupportedRuntimeMessage))
            return
        }
        guard !isDeleting else { return }
        switch state {
        case .downloading, .verifying, .compiling:
            return
        case .notInstalled, .ready, .failed:
            break
        }

        lock.lock()
        if isDeletingLocked || installTask != nil {
            lock.unlock()
            return
        }
        downloadGeneration &+= 1
        let generation = downloadGeneration
        lock.unlock()

        publishState(.downloading(progress: 0), for: generation)
        let targetDirectory = modelDirectory

        let task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let stagingDirectory = targetDirectory.appendingPathComponent(
                ".staging-\(UUID().uuidString)",
                isDirectory: true
            )
            defer {
                try? FileManager.default.removeItem(at: stagingDirectory)
                self.clearTasks(for: generation)
            }

            do {
                try FileManager.default.createDirectory(at: stagingDirectory,
                                                        withIntermediateDirectories: true)
                let artifacts = GigaAMModelCatalog.artifacts
                let totalBytes = Double(GigaAMModelCatalog.totalByteCount)
                var completedBytes: Int64 = 0

                for artifact in artifacts {
                    try Task.checkCancellation()
                    guard self.isCurrentGeneration(generation) else { throw CancellationError() }
                    let destinationURL = stagingDirectory.appendingPathComponent(artifact.relativePath)
                    try FileManager.default.createDirectory(
                        at: destinationURL.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    let baseBytes = completedBytes
                    try await self.downloadFile(from: artifact.remoteURL,
                                                to: destinationURL,
                                                generation: generation) { written in
                        let ratio = min(1.0, max(0.0, Double(baseBytes + written) / totalBytes))
                        self.publishState(.downloading(progress: ratio), for: generation)
                    }
                    completedBytes += artifact.byteCount
                    let ratio = min(1.0, max(0.0, Double(completedBytes) / totalBytes))
                    self.publishState(.downloading(progress: ratio), for: generation)
                }

                try Task.checkCancellation()
                guard self.isCurrentGeneration(generation) else { throw CancellationError() }
                self.publishState(.verifying, for: generation)

                var didEnterCompiling = false
                try Self.installVerifiedArtifacts(
                    stagingDirectory: stagingDirectory,
                    modelDirectory: targetDirectory,
                    artifacts: artifacts
                ) { packageURL in
                    try Task.checkCancellation()
                    guard self.isCurrentGeneration(generation) else { throw CancellationError() }
                    if !didEnterCompiling {
                        didEnterCompiling = true
                        self.publishState(.compiling, for: generation)
                    }
                    return try MLModel.compileModel(at: packageURL)
                }

                try Task.checkCancellation()
                guard self.isCurrentGeneration(generation) else { throw CancellationError() }
                try Self.validateInstalledModels(in: targetDirectory)
                guard self.isCurrentGeneration(generation) else { throw CancellationError() }
                try Self.writeInstallReceipt(in: targetDirectory, artifacts: artifacts)
                os_log(.info, log: modelManagerLog, "installed and compiled on-device model")
                self.publishState(.ready, for: generation)
                if self.isCurrentGeneration(generation),
                   targetDirectory.standardizedFileURL == Self.defaultModelDirectory().standardizedFileURL {
                    let mode = GigaAMComputeMode(
                        rawValue: UserDefaults.standard.string(forKey: GigaAMComputeMode.storageKey) ?? ""
                    ) ?? .cpuExact
                    Task.detached(priority: .utility) {
                        await GigaAMModelRuntime.shared.prewarmIfNeeded(computeMode: mode)
                    }
                }
            } catch is CancellationError {
                self.publishState(.notInstalled, for: generation)
            } catch let error as DownloadTransportError {
                os_log(.error, log: modelManagerLog, "on-device model download failed")
                self.publishState(.failed(error.userMessage), for: generation)
            } catch let error as TranscriptionError {
                os_log(.error, log: modelManagerLog, "on-device model verification or compilation failed")
                self.publishState(.failed(error.localizedDescription), for: generation)
            } catch {
                os_log(.error, log: modelManagerLog, "on-device model installation failed")
                self.publishState(.failed("Could not install the on-device model. Please try again."),
                                  for: generation)
            }
        }

        lock.lock()
        if downloadGeneration == generation {
            installTask = task
            lock.unlock()
        } else {
            lock.unlock()
            task.cancel()
        }
    }

    func cancelDownload() {
        lock.lock()
        downloadGeneration &+= 1
        let task = installTask
        let download = activeDownloadTask
        installTask = nil
        activeDownloadTask = nil
        lock.unlock()

        download?.cancel()
        task?.cancel()
        Self.cleanupStagingDirectories(in: modelDirectory)
        publishState(.notInstalled)
    }

    func deleteModel() {
        guard !isDeleting else { return }
        isDeleting = true

        lock.lock()
        isDeletingLocked = true
        downloadGeneration &+= 1
        let task = installTask
        let download = activeDownloadTask
        installTask = nil
        activeDownloadTask = nil
        lock.unlock()

        download?.cancel()
        task?.cancel()

        let directory = modelDirectory
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.setDeletingLocked(false)
                self.isDeleting = false
            }
            await GigaAMModelRuntime.shared.unload()
            do {
                if FileManager.default.fileExists(atPath: directory.path) {
                    try FileManager.default.removeItem(at: directory)
                }
                self.state = .notInstalled
            } catch {
                os_log(.error, log: modelManagerLog, "failed to delete on-device model directory")
                self.state = .failed("Could not delete the on-device model. Please try again.")
            }
        }
    }

    static func verifyArtifact(_ artifact: GigaAMArtifactFile, at fileURL: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            throw TranscriptionError.localModelInvalid("checksum mismatch for \(artifact.relativePath)")
        }
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fm.attributesOfItem(atPath: fileURL.path)
        } catch {
            throw TranscriptionError.localModelInvalid("checksum mismatch for \(artifact.relativePath)")
        }
        guard let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
              fileSize == artifact.byteCount else {
            throw TranscriptionError.localModelInvalid("checksum mismatch for \(artifact.relativePath)")
        }

        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: fileURL)
        } catch {
            throw TranscriptionError.localModelInvalid("checksum mismatch for \(artifact.relativePath)")
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 1_048_576
        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: chunkSize)
            } catch {
                throw TranscriptionError.localModelInvalid("checksum mismatch for \(artifact.relativePath)")
            }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }

        let digest = hasher.finalize()
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        guard hex == artifact.sha256.lowercased() else {
            throw TranscriptionError.localModelInvalid("checksum mismatch for \(artifact.relativePath)")
        }
    }

    static func installVerifiedArtifacts(stagingDirectory: URL,
                                         modelDirectory: URL,
                                         artifacts: [GigaAMArtifactFile],
                                         compileModel: (URL) throws -> URL) throws {
        // Strictly verify every artifact's exact size and SHA-256 BEFORE any
        // call to `compileModel` and before creating `Compiled/`.
        for artifact in artifacts {
            let stagedFile = stagingDirectory.appendingPathComponent(artifact.relativePath)
            try verifyArtifact(artifact, at: stagedFile)
        }

        let fm = FileManager.default
        let compiledDir = modelDirectory.appendingPathComponent("Compiled", isDirectory: true)
        try fm.createDirectory(at: compiledDir, withIntermediateDirectories: true)

        for name in GigaAMModelCatalog.compiledModelNames {
            let packageURL = stagingDirectory.appendingPathComponent("\(name).mlpackage", isDirectory: true)
            let compiledTempURL = try compileModel(packageURL)
            let destinationURL = compiledDir.appendingPathComponent("\(name).mlmodelc", isDirectory: true)
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: compiledTempURL)
            } else {
                try fm.moveItem(at: compiledTempURL, to: destinationURL)
            }
        }

        for metadataFile in ["tokens.json", "model_info.json"] {
            let src = stagingDirectory.appendingPathComponent(metadataFile)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = modelDirectory.appendingPathComponent(metadataFile)
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            try fm.copyItem(at: src, to: dst)
        }
    }

    // MARK: - Private helpers

    private struct DownloadTransportError: Error {
        let userMessage: String
    }

    private func downloadFile(from url: URL,
                              to destinationURL: URL,
                              generation: UInt64,
                              onProgress: @escaping @Sendable (Int64) -> Void) async throws {
        let delegate = DownloadSessionDelegate(destinationURL: destinationURL, onProgress: onProgress)
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 3600
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                delegate.setContinuation(continuation)
                let downloadTask = session.downloadTask(with: request)
                if self.setActiveDownloadTask(downloadTask, for: generation) {
                    downloadTask.resume()
                } else {
                    downloadTask.cancel()
                    delegate.finishCancelled()
                }
            }
        } onCancel: {
            self.cancelActiveDownloadTask(for: generation)
        }
    }

    private static func validateInstalledModels(in modelDirectory: URL) throws {
        let fm = FileManager.default
        let compiledDir = modelDirectory.appendingPathComponent("Compiled", isDirectory: true)
        let tokensURL = modelDirectory.appendingPathComponent("tokens.json")
        let modelInfoURL = modelDirectory.appendingPathComponent("model_info.json")
        do {
            _ = try LiveGigaAMCoreMLBackend(compiledDirectory: compiledDir, computeMode: .cpuExact)
            _ = try GigaAMTokenizer(contentsOf: tokensURL)
        } catch {
            try? fm.removeItem(at: compiledDir)
            try? fm.removeItem(at: tokensURL)
            try? fm.removeItem(at: modelInfoURL)
            if let transcriptionError = error as? TranscriptionError {
                throw transcriptionError
            }
            throw TranscriptionError.localModelInvalid("compiled CoreML validation failed")
        }
    }

    private static func writeInstallReceipt(in modelDirectory: URL,
                                            artifacts: [GigaAMArtifactFile]) throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        let receipt = GigaAMInstallReceipt(
            modelID: GigaAMModelCatalog.modelID,
            revision: GigaAMModelCatalog.revision,
            totalByteCount: GigaAMModelCatalog.totalByteCount,
            installedAt: formatter.string(from: Date()),
            artifacts: artifacts.map {
                GigaAMInstallReceipt.ArtifactRecord(path: $0.relativePath, sha256: $0.sha256)
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(receipt)
        let receiptURL = modelDirectory.appendingPathComponent("install_receipt.json")
        try data.write(to: receiptURL, options: [.atomic])
    }

    private static func cleanupStagingDirectories(in modelDirectory: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: modelDirectory,
                                                        includingPropertiesForKeys: nil) else {
            return
        }
        for entry in entries where entry.lastPathComponent.hasPrefix(".staging-") {
            try? fm.removeItem(at: entry)
        }
    }

    private func setDeletingLocked(_ value: Bool) {
        lock.lock()
        isDeletingLocked = value
        lock.unlock()
    }

    private func isCurrentGeneration(_ generation: UInt64) -> Bool {
        lock.lock()
        let matches = (downloadGeneration == generation)
        lock.unlock()
        return matches
    }

    private func setActiveDownloadTask(_ task: URLSessionDownloadTask, for generation: UInt64) -> Bool {
        lock.lock()
        guard downloadGeneration == generation else {
            lock.unlock()
            return false
        }
        activeDownloadTask = task
        lock.unlock()
        return true
    }

    private func cancelActiveDownloadTask(for generation: UInt64) {
        lock.lock()
        guard downloadGeneration == generation else {
            lock.unlock()
            return
        }
        let download = activeDownloadTask
        activeDownloadTask = nil
        lock.unlock()
        download?.cancel()
    }

    private func clearTasks(for generation: UInt64) {
        lock.lock()
        if downloadGeneration == generation {
            installTask = nil
            activeDownloadTask = nil
        }
        lock.unlock()
    }

    private func publishState(_ newState: GigaAMModelState, for generation: UInt64? = nil) {
        if let generation, !isCurrentGeneration(generation) {
            return
        }
        if Thread.isMainThread {
            if let generation, !isCurrentGeneration(generation) { return }
            if state != newState {
                state = newState
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let generation, !self.isCurrentGeneration(generation) { return }
                guard self.state != newState else { return }
                self.state = newState
            }
        }
    }

    private final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let destinationURL: URL
        private let onProgress: @Sendable (Int64) -> Void
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>?
        private var pendingResult: Result<Void, Error>?
        private var finished = false

        init(destinationURL: URL, onProgress: @escaping @Sendable (Int64) -> Void) {
            self.destinationURL = destinationURL
            self.onProgress = onProgress
        }

        func setContinuation(_ value: CheckedContinuation<Void, Error>) {
            lock.lock()
            if let result = pendingResult {
                lock.unlock()
                value.resume(with: result)
                return
            }
            continuation = value
            lock.unlock()
        }

        func finishCancelled() {
            finish(.failure(CancellationError()))
        }

        private func finish(_ result: Result<Void, Error>) {
            lock.lock()
            if finished {
                lock.unlock()
                return
            }
            finished = true
            let target = continuation
            continuation = nil
            if target == nil {
                pendingResult = result
            }
            lock.unlock()
            target?.resume(with: result)
        }

        func urlSession(_ session: URLSession,
                        downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            onProgress(totalBytesWritten)
        }

        func urlSession(_ session: URLSession,
                        downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            guard let httpResponse = downloadTask.response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                finish(.failure(DownloadTransportError(
                    userMessage: "Download failed. Check your connection and try again."
                )))
                return
            }
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: destinationURL.path) {
                    try fm.removeItem(at: destinationURL)
                }
                try fm.moveItem(at: location, to: destinationURL)
                finish(.success(()))
            } catch {
                finish(.failure(DownloadTransportError(
                    userMessage: "Download failed. Check your connection and try again."
                )))
            }
        }

        func urlSession(_ session: URLSession,
                        task: URLSessionTask,
                        didCompleteWithError error: Error?) {
            guard let error else { return }
            if let urlError = error as? URLError, urlError.code == .cancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(DownloadTransportError(
                    userMessage: "Download failed. Check your connection and try again."
                )))
            }
        }
    }
}
