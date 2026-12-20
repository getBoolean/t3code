import Foundation
import Speech

/// On-device Apple Speech fallback for iOS 17-25 using SFSpeechRecognizer.
/// iOS 26+ continues to use AppleSpeechEngine (SpeechAnalyzer / SpeechTranscriber).
enum LegacyAppleSpeechEngine {
  enum Failure: LocalizedError {
    case unavailable
    case permissionDenied
    case unsupportedLocale(String)

    var errorDescription: String? {
      switch self {
      case .unavailable:
        return "Speech recognition is not available on this device."
      case .permissionDenied:
        return "Allow Speech Recognition for T3 Code in iOS Settings to dictate on this device."
      case .unsupportedLocale(let locale):
        return "Locale not supported: \(locale)"
      }
    }
  }

  private final class RecognitionState: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var task: SFSpeechRecognitionTask?
    private var continuation: CheckedContinuation<String, any Error>?

    func setContinuation(_ continuation: CheckedContinuation<String, any Error>) {
      lock.lock()
      if finished {
        lock.unlock()
        continuation.resume(throwing: CancellationError())
        return
      }
      self.continuation = continuation
      lock.unlock()
    }

    func setTask(_ task: SFSpeechRecognitionTask?) {
      lock.lock()
      if finished {
        lock.unlock()
        task?.cancel()
        return
      }
      self.task = task
      lock.unlock()
    }

    func finish(with result: Result<String, any Error>) {
      lock.lock()
      if finished {
        lock.unlock()
        return
      }
      finished = true
      let cont = continuation
      continuation = nil
      task = nil
      lock.unlock()
      cont?.resume(with: result)
    }

    func cancel() {
      lock.lock()
      let current = task
      task = nil
      let cont = finished ? nil : continuation
      finished = true
      continuation = nil
      lock.unlock()
      current?.cancel()
      cont?.resume(throwing: CancellationError())
    }
  }

  static var isAvailable: Bool {
    SFSpeechRecognizer.authorizationStatus() != .restricted
      && !SFSpeechRecognizer.supportedLocales().isEmpty
  }

  static func prepare(_ identifier: String) async throws -> String? {
    guard isAvailable else { throw Failure.unavailable }
    let status = await requestAuthorizationIfNeeded()
    guard status == .authorized else {
      throw Failure.permissionDenied
    }
    guard let resolved = resolveRecognizer(for: identifier) else {
      return nil
    }
    return resolved.locale.identifier
  }

  static func transcribe(_ identifier: String, file: URL) async throws -> String {
    guard file.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
    let status = await requestAuthorizationIfNeeded()
    guard status == .authorized else {
      throw Failure.permissionDenied
    }
    guard let recognizer = resolveRecognizer(for: identifier), recognizer.isAvailable else {
      throw Failure.unavailable
    }

    let request = SFSpeechURLRecognitionRequest(url: file)
    request.shouldReportPartialResults = false
    request.addsPunctuation = true
    // Keep audio strictly on-device whenever the hardware and locale support it.
    request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

    let state = RecognitionState()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        state.setContinuation(continuation)
        let task = recognizer.recognitionTask(with: request) { result, error in
          if let error {
            state.finish(with: .failure(error))
            return
          }
          guard let result, result.isFinal else { return }
          let text = result.bestTranscription.formattedString
            .trimmingCharacters(in: .whitespacesAndNewlines)
          state.finish(with: .success(text))
        }
        state.setTask(task)
      }
    } onCancel: {
      state.cancel()
    }
  }

  private static func requestAuthorizationIfNeeded() async -> SFSpeechRecognizerAuthorizationStatus {
    let current = SFSpeechRecognizer.authorizationStatus()
    if current != .notDetermined {
      return current
    }
    return await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { status in
        continuation.resume(returning: status)
      }
    }
  }

  private static func resolveRecognizer(for identifier: String) -> SFSpeechRecognizer? {
    let requested = Locale(identifier: identifier)
    if let direct = SFSpeechRecognizer(locale: requested), direct.supportsOnDeviceRecognition {
      return direct
    }
    let languageCode = requested.language.languageCode?.identifier
    let supported = SFSpeechRecognizer.supportedLocales()
    if let languageCode {
      if let onDeviceMatch = supported
        .filter({ $0.language.languageCode?.identifier == languageCode })
        .compactMap({ SFSpeechRecognizer(locale: $0) })
        .first(where: { $0.supportsOnDeviceRecognition })
      {
        return onDeviceMatch
      }
    }
    if let direct = SFSpeechRecognizer(locale: requested) {
      return direct
    }
    if let languageCode {
      return supported
        .first(where: { $0.language.languageCode?.identifier == languageCode })
        .flatMap { SFSpeechRecognizer(locale: $0) }
    }
    return nil
  }
}
