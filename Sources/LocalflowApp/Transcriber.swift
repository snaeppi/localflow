import FluidAudio
import Foundation
import os

/// On-device speech-to-text on the Neural Engine, with one of three models (`SpeechModels`): NVIDIA Parakeet
/// Unified 0.6B for English (punctuated and capitalized; `ParakeetUnified`), Parakeet TDT v3 0.6B for 25
/// European languages (`ParakeetV3`), both with FluidAudio's models and pipelines and Localflow's own
/// decoders, or Cohere Transcribe 2 Nano for 14 languages, Chinese, Japanese, Korean, Arabic and Vietnamese
/// among them, through FluidAudio's `CoherePipeline`.
///
/// Chosen from benchmarks on an M4 Pro (see bench/README.md): on dictation-style speech Unified matches
/// Cohere Transcribe 2B's accuracy at ~50 ms per utterance, and unlike GPU models its latency doesn't
/// degrade while other GPU work (e.g. training) is running.
///
/// The models are downloaded by `SpeechModels` and FluidAudio's own downloader is switched off, so
/// nothing here touches the network.
actor Transcriber {
    enum Failure: LocalizedError {
        case modelMissing
        case notLoaded
        var errorDescription: String? {
            switch self {
            case .modelMissing: "No speech model"
            case .notLoaded: "Speech model is not loaded"
            }
        }
    }

    private enum Manager {
        case unified(ParakeetUnified)
        case v3(ParakeetV3)
        case nano(CoherePipeline, CoherePipeline.LoadedModels)
    }

    private var manager: Manager?
    private var kind: SpeechModels.Kind?
    private let log = Logger(subsystem: "io.github.snaeppi.localflow", category: "asr")

    init() {
        ModelHub.offlineMode = true
    }

    /// Loads `kind` unless it's loaded already, replacing another model.
    func load(_ kind: SpeechModels.Kind) async throws {
        if manager != nil, self.kind == kind { return }
        unload()
        let directory = kind.directory
        guard FileManager.default.fileExists(atPath: directory.path) else { throw Failure.modelMissing }
        let t0 = ContinuousClock.now
        let manager: Manager
        switch kind {
        case .english:
            manager = .unified(try await ParakeetUnified(directory: directory))
        case .european:
            manager = .v3(try await ParakeetV3(directory: directory))
        case .global:
            let files = directory.appending(path: "q8", directoryHint: .isDirectory)
            let models = try await CoherePipeline.loadModels(
                encoderDir: files, decoderDir: files, vocabDir: files, model: .transcribe2Nano, decoderVariant: .v4,
                wordTimestamps: false)
            manager = .nano(CoherePipeline(), models)
        }
        self.manager = manager
        self.kind = kind
        // The first inference places the encoder on the Neural Engine; pay that now rather
        // than on the user's first dictation. (After a download, or after the app folder moved,
        // CoreML also compiles the model once, which takes several seconds.)
        _ = try? await transcribe(Self.warmupAudio, language: .english)
        log.info("Model \(kind.rawValue, privacy: .public) ready in \((ContinuousClock.now - t0).milliseconds, privacy: .public) ms")
    }

    /// Frees the model (Advanced settings › Model active duration). Loading it again takes ~60 ms plus
    /// the ~60 ms warm-up for Parakeet, ~130 ms plus ~190 ms for Nano (measured with localflow-bench on an
    /// M4 Pro), done while the user speaks.
    func unload() {
        guard manager != nil else { return }
        manager = nil   // the pipelines' deinits free them
        kind = nil
        log.info("Model unloaded")
    }

    /// `language` is the Global model's (Settings › Models); the Parakeet models recognize the language
    /// themselves.
    func transcribe(_ samples: [Float], language: SpeechModels.Language) async throws -> String {
        guard let manager else { throw Failure.notLoaded }
        var audio = samples
        // Very short clips are padded with silence to one second.
        if audio.count < 16_000 { audio += [Float](repeating: 0, count: 16_000 - audio.count) }
        switch manager {
        case .unified(let unified):
            return Self.finalize(try await unified.transcribe(audio))
        case .v3(let v3):
            return Self.finalize(try await v3.transcribe(audio))
        case .nano(let pipeline, let models):
            // Clean mode: Nano leaves out fillers and repeated words itself, as cleanup (English only) would
            // otherwise. On dictation-like speech it was as accurate as verbatim mode; it scored worse only on
            // conversation, whose references keep the fillers (bench/README.md).
            let result = try await pipeline.transcribeLong(
                audio: audio, models: models, language: Self.cohereLanguage(for: language),
                transcriptMode: .clean)
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return language == .japanese ? text : Self.fullWidthPunctuation(text)
        }
    }

    /// Parakeet often omits the closing period when the audio stops right at the last word,
    /// as push-to-talk clips do. Closing multi-word dictations consistently cut formatting
    /// errors by 10–30% in testing (bench/README.md); one- and two-word inputs such as search
    /// terms are left alone. (Nano ends its sentences itself.)
    static func finalize(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = text.last, last.isLetter || last.isNumber || "%)\"'".contains(last),
            text.split(separator: " ").count >= 3
        else { return text }
        return text + "."
    }

    /// Nano writes ASCII commas and question marks in Chinese (the original model does too), where Chinese
    /// uses full-width ones: on FLEURS Mandarin this took the character error rate counting punctuation from
    /// 13.1% to 10.2% (bench/README.md). Japanese, recognized by its kana, already gets 、 and 。.
    static func fullWidthPunctuation(_ text: String) -> String {
        guard !text.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) else { return text }
        let fullWidth: [Character: Character] = [",": "，", "?": "？", "!": "！", ":": "：", ";": "；"]
        var result = ""
        var previous: Character?
        for character in text {
            if let replacement = fullWidth[character], let previous, isHan(previous) {
                result.append(replacement)
            } else {
                result.append(character)
            }
            previous = character
        }
        return result
    }

    private static func cohereLanguage(for language: SpeechModels.Language) -> CohereAsrConfig.Language? {
        switch language {
        case .automatic: nil
        case .arabic: .arabic
        case .chinese: .chinese
        case .dutch: .dutch
        case .english: .english
        case .french: .french
        case .german: .german
        case .greek: .greek
        case .italian: .italian
        case .japanese: .japanese
        case .korean: .korean
        case .polish: .polish
        case .portuguese: .portuguese
        case .spanish: .spanish
        case .vietnamese: .vietnamese
        }
    }

    static func isHan(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return (0x3400...0x4DBF).contains(scalar) || (0x4E00...0x9FFF).contains(scalar)
            || (0xF900...0xFAFF).contains(scalar) || (0x20000...0x3134F).contains(scalar)
    }

    /// One second of faint noise: enough to exercise the whole pipeline.
    private static let warmupAudio: [Float] = (0..<16_000).map { _ in Float.random(in: -0.001...0.001) }
}
