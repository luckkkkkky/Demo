import AVFoundation
import Foundation
import Speech

protocol SpeechTranscribing: AnyObject {
    var isRecording: Bool { get }
    func requestMicrophonePermission() async -> Bool
    func startRecording() throws
    func stopRecordingAndTranscribe(
        targetLanguage: AppLanguage,
        preferredSourceLanguage: AppLanguage?
    ) async throws -> SpeechTranscriptResult
    func transcribeSavedAudio(
        named fileName: String,
        targetLanguage: AppLanguage,
        preferredSourceLanguage: AppLanguage?
    ) async throws -> SpeechTranscriptResult
    func speechPackStatus(for language: AppLanguage) async -> OfflinePackAvailability
    func ensureSpeechPack(for language: AppLanguage) async throws
}

enum SpeechServiceError: LocalizedError {
    case microphonePermissionDenied
    case speechPacksMissing
    case recordingNotActive
    case recordingFailed
    case transcriptionFailed
    case unsupportedLanguage(AppLanguage)

    var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "请先允许麦克风权限后再使用语音输入。"
        case .speechPacksMissing:
            return "当前没有可用的语音离线包，请先在离线包列表中下载至少一种语音包。"
        case .recordingNotActive:
            return "当前没有正在进行的录音。"
        case .recordingFailed:
            return "录音失败，请重试。"
        case .transcriptionFailed:
            return "语音未能成功转写，请重试或下载对应语言语音包。"
        case let .unsupportedLanguage(language):
            return "\(language.displayName) 当前不支持离线语音转写。"
        }
    }
}

struct SpeechTranscriptResult {
    let text: String
    let language: AppLanguage
    let audioFileName: String
}

final class AudioRecordingService: NSObject {
    private let fileManager: FileManager
    private let recordingsDirectoryURL: URL
    private var recorder: AVAudioRecorder?
    private var activeRecordingURL: URL?

    init(fileManager: FileManager = .default, baseDirectoryURL: URL? = nil) {
        self.fileManager = fileManager

        if let baseDirectoryURL {
            recordingsDirectoryURL = baseDirectoryURL
        } else {
            let appSupportDirectory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            recordingsDirectoryURL = appSupportDirectory
                .appendingPathComponent("TranslateDemo", isDirectory: true)
                .appendingPathComponent("Recordings", isDirectory: true)
        }

        super.init()
        ensureRecordingsDirectory()
    }

    var isRecording: Bool {
        recorder?.isRecording ?? false
    }

    func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    func startRecording() throws {
        ensureRecordingsDirectory()

        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try audioSession.setActive(true)

        let fileURL = recordingsDirectoryURL.appendingPathComponent("\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        recorder = try AVAudioRecorder(url: fileURL, settings: settings)
        recorder?.isMeteringEnabled = false
        guard recorder?.record() == true else {
            throw SpeechServiceError.recordingFailed
        }

        activeRecordingURL = fileURL
    }

    func stopRecording() throws -> URL {
        guard let recorder, let fileURL = activeRecordingURL else {
            throw SpeechServiceError.recordingNotActive
        }

        recorder.stop()
        self.recorder = nil
        activeRecordingURL = nil
        return fileURL
    }

    func fileURL(for fileName: String) -> URL {
        recordingsDirectoryURL.appendingPathComponent(fileName)
    }

    private func ensureRecordingsDirectory() {
        do {
            try fileManager.createDirectory(at: recordingsDirectoryURL, withIntermediateDirectories: true)
        } catch {
            assertionFailure("Failed to prepare recordings directory: \(error.localizedDescription)")
        }
    }
}

final class OfflineSpeechTranscriptionService: SpeechTranscribing {
    private struct CandidateEvaluation {
        let transcriptLanguage: AppLanguage
        let resolvedLanguage: AppLanguage
        let text: String
        let score: Double
        let shouldShortCircuit: Bool
    }

    private let recorder: AudioRecordingService
    private let detector: LanguageDetecting

    init(recorder: AudioRecordingService, detector: LanguageDetecting) {
        self.recorder = recorder
        self.detector = detector
    }

    var isRecording: Bool {
        recorder.isRecording
    }

    func requestMicrophonePermission() async -> Bool {
        await recorder.requestMicrophonePermission()
    }

    func startRecording() throws {
        try recorder.startRecording()
    }

    func stopRecordingAndTranscribe(
        targetLanguage: AppLanguage,
        preferredSourceLanguage: AppLanguage?
    ) async throws -> SpeechTranscriptResult {
        let audioURL = try recorder.stopRecording()
        let transcript = try await transcribeAudio(
            at: audioURL,
            targetLanguage: targetLanguage,
            preferredSourceLanguage: preferredSourceLanguage
        )

        return SpeechTranscriptResult(
            text: transcript.text,
            language: transcript.language,
            audioFileName: audioURL.lastPathComponent
        )
    }

    func transcribeSavedAudio(
        named fileName: String,
        targetLanguage: AppLanguage,
        preferredSourceLanguage: AppLanguage?
    ) async throws -> SpeechTranscriptResult {
        let audioURL = recorder.fileURL(for: fileName)
        let transcript = try await transcribeAudio(
            at: audioURL,
            targetLanguage: targetLanguage,
            preferredSourceLanguage: preferredSourceLanguage
        )

        return SpeechTranscriptResult(
            text: transcript.text,
            language: transcript.language,
            audioFileName: fileName
        )
    }

    func speechPackStatus(for language: AppLanguage) async -> OfflinePackAvailability {
        let transcriber = SpeechTranscriber(locale: language.speechLocale, preset: .transcription)
        let status = await AssetInventory.status(forModules: [transcriber])

        switch status {
        case .installed:
            return .installed
        case .supported:
            return .downloadable
        case .downloading:
            return .downloading
        case .unsupported:
            return .unsupported
        @unknown default:
            return .unknown
        }
    }

    func installedSpeechLanguages() async -> [AppLanguage] {
        let locales = await SpeechTranscriber.installedLocales
        return locales.compactMap { AppLanguage.fromLanguageIdentifier($0.identifier) }
    }

    func ensureSpeechPack(for language: AppLanguage) async throws {
        let transcriber = SpeechTranscriber(locale: language.speechLocale, preset: .transcription)
        let status = await AssetInventory.status(forModules: [transcriber])

        switch status {
        case .installed:
            _ = try await AssetInventory.reserve(locale: language.speechLocale)
        case .supported:
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
                throw SpeechServiceError.unsupportedLanguage(language)
            }
            _ = try await AssetInventory.reserve(locale: language.speechLocale)
            try await request.downloadAndInstall()
        case .downloading:
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
                return
            }
            _ = try await AssetInventory.reserve(locale: language.speechLocale)
            try await request.downloadAndInstall()
        case .unsupported:
            throw SpeechServiceError.unsupportedLanguage(language)
        @unknown default:
            throw SpeechServiceError.unsupportedLanguage(language)
        }
    }

    private func transcribeAudio(
        at audioURL: URL,
        targetLanguage: AppLanguage,
        preferredSourceLanguage: AppLanguage?
    ) async throws -> (text: String, language: AppLanguage) {
        let candidateLanguages = try await recognitionCandidates(
            targetLanguage: targetLanguage,
            preferredSourceLanguage: preferredSourceLanguage
        )

        guard !candidateLanguages.isEmpty else {
            throw SpeechServiceError.speechPacksMissing
        }

        var bestCandidate: CandidateEvaluation?

        for (index, language) in candidateLanguages.enumerated() {
            do {
                let text = try await transcribe(audioURL: audioURL, language: language)
                let evaluation = evaluateCandidate(
                    text: text,
                    transcriptLanguage: language,
                    order: index
                )

                if bestCandidate == nil || evaluation.score > (bestCandidate?.score ?? 0) {
                    bestCandidate = evaluation
                }

                if evaluation.shouldShortCircuit {
                    return (evaluation.text, evaluation.resolvedLanguage)
                }
            } catch {
                continue
            }
        }

        guard let bestCandidate else {
            throw SpeechServiceError.transcriptionFailed
        }

        return (bestCandidate.text, bestCandidate.resolvedLanguage)
    }

    private func recognitionCandidates(
        targetLanguage: AppLanguage,
        preferredSourceLanguage: AppLanguage?
    ) async throws -> [AppLanguage] {
        var ordered: [AppLanguage] = []
        let installedLanguages = await installedSpeechLanguages()
        let installedSet = Set(installedLanguages)

        if let preferredSourceLanguage, preferredSourceLanguage != targetLanguage {
            try? await ensureSpeechPack(for: preferredSourceLanguage)
            ordered.append(preferredSourceLanguage)
        }

        if targetLanguage != .chinese, installedSet.contains(.chinese) {
            ordered.append(.chinese)
        }

        if let systemLanguage = AppLanguage.systemPreferredLanguage(), systemLanguage != targetLanguage {
            try? await ensureSpeechPack(for: systemLanguage)
            ordered.append(systemLanguage)
        }

        ordered.append(contentsOf: installedLanguages.filter { $0 != targetLanguage })

        var deduplicated: [AppLanguage] = []
        for language in ordered where !deduplicated.contains(language) {
            deduplicated.append(language)
        }

        return deduplicated
    }

    private func evaluateCandidate(
        text: String,
        transcriptLanguage: AppLanguage,
        order: Int
    ) -> CandidateEvaluation {
        let resolvedLanguage = resolvedLanguage(for: text, fallbackLanguage: transcriptLanguage)
        let signal = TextLanguageHeuristics.signal(for: text)
        var score = detector.confidence(for: text, matching: resolvedLanguage)

        if resolvedLanguage == transcriptLanguage {
            score += 0.12
        } else {
            score -= 0.08
        }

        switch signal {
        case .chineseHanOnly:
            if resolvedLanguage == .chinese {
                score += 0.24
            }
            if transcriptLanguage == .chinese {
                score += 0.14
            }
            if transcriptLanguage == .japanese {
                score -= 0.16
            }
        case .japaneseKana:
            if resolvedLanguage == .japanese {
                score += 0.26
            }
        case .koreanHangul:
            if resolvedLanguage == .korean {
                score += 0.26
            }
        case .latin, .cyrillic, .unknown:
            break
        }

        score -= Double(order) * 0.01

        let shouldShortCircuit: Bool
        switch signal {
        case .japaneseKana:
            shouldShortCircuit = resolvedLanguage == .japanese
        case .koreanHangul:
            shouldShortCircuit = resolvedLanguage == .korean
        case .chineseHanOnly:
            shouldShortCircuit = resolvedLanguage == .chinese && transcriptLanguage == .chinese
        case .latin, .cyrillic, .unknown:
            shouldShortCircuit = score >= 0.92 && resolvedLanguage == transcriptLanguage
        }

        return CandidateEvaluation(
            transcriptLanguage: transcriptLanguage,
            resolvedLanguage: resolvedLanguage,
            text: text,
            score: score,
            shouldShortCircuit: shouldShortCircuit
        )
    }

    private func resolvedLanguage(for text: String, fallbackLanguage: AppLanguage) -> AppLanguage {
        if let heuristicLanguage = TextLanguageHeuristics.dominantLanguage(for: text) {
            return heuristicLanguage
        }

        return detector.detectLanguage(for: text) ?? fallbackLanguage
    }

    private func transcribe(audioURL: URL, language: AppLanguage) async throws -> String {
        try await ensureSpeechPack(for: language)

        let transcriber = SpeechTranscriber(locale: language.speechLocale, preset: .transcription)
        let audioFile = try AVAudioFile(forReading: audioURL)
        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: .init(priority: .userInitiated, modelRetention: .whileInUse)
        )

        let collector = Task<String, Error> {
            var latestText = ""

            for try await result in transcriber.results {
                let currentText = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !currentText.isEmpty {
                    latestText = currentText
                }
            }

            return latestText
        }

        do {
            if let lastSample = try await analyzer.analyzeSequence(from: audioFile) {
                try await analyzer.finalizeAndFinish(through: lastSample)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            collector.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }

        let transcript = try await collector.value
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)

        guard !transcript.isEmpty else {
            throw SpeechServiceError.transcriptionFailed
        }

        return transcript
    }
}
