import Foundation
import Speech

/// Resolves authorization and selects the best available SFSpeechRecognizer for a locale,
/// preferring on-device models whenever the device supports them.
enum LegacySpeechRecognizerResolver {
  static var isAvailable: Bool {
    SFSpeechRecognizer.authorizationStatus() != .restricted
      && !SFSpeechRecognizer.supportedLocales().isEmpty
  }

  static func requestAuthorizationIfNeeded() async -> SFSpeechRecognizerAuthorizationStatus {
    let current = SFSpeechRecognizer.authorizationStatus()
    if current != .notDetermined { return current }
    return await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
    }
  }

  static func resolve(for identifier: String) -> SFSpeechRecognizer? {
    let requested = Locale(identifier: identifier)
    let direct = SFSpeechRecognizer(locale: requested)
    if let direct, direct.supportsOnDeviceRecognition {
      return direct
    }
    guard let languageCode = requested.language.languageCode?.identifier else {
      return direct
    }
    let sameLanguage = SFSpeechRecognizer.supportedLocales()
      .filter { $0.language.languageCode?.identifier == languageCode }
    if let onDevice = sameLanguage.compactMap(SFSpeechRecognizer.init(locale:)).first(where: { $0.supportsOnDeviceRecognition }) {
      return onDevice
    }
    return direct ?? sameLanguage.first.flatMap(SFSpeechRecognizer.init(locale:))
  }
}

/// Bridges an SFSpeechRecognitionTask callback into Swift structured concurrency with cancellation
/// and nil-task protection so the continuation can never leak.
final class LegacySpeechTaskRunner: @unchecked Sendable {
  private let lock = NSLock()
  private var finished = false
  private var task: SFSpeechRecognitionTask?
  private var continuation: CheckedContinuation<String, any Error>?

  static func run(
    recognizer: SFSpeechRecognizer,
    request: SFSpeechURLRecognitionRequest
  ) async throws -> String {
    let runner = LegacySpeechTaskRunner()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        runner.attach(continuation: continuation)
        let task = recognizer.recognitionTask(with: request) { result, error in
          if let error {
            runner.finish(with: .failure(error))
            return
          }
          guard let result, result.isFinal else { return }
          let text = result.bestTranscription.formattedString
            .trimmingCharacters(in: .whitespacesAndNewlines)
          runner.finish(with: .success(text))
        }
        runner.attach(task: task)
      }
    } onCancel: {
      runner.cancel()
    }
  }

  func attach(continuation: CheckedContinuation<String, any Error>) {
    let resumeCancelled: Bool = lock.withLock {
      if finished { return true }
      self.continuation = continuation
      return false
    }
    if resumeCancelled {
      continuation.resume(throwing: CancellationError())
    }
  }

  func attach(task: SFSpeechRecognitionTask?) {
    guard let task else {
      finish(with: .failure(LegacyAppleSpeechEngine.Failure.unavailable))
      return
    }
    let shouldCancel: Bool = lock.withLock {
      if finished { return true }
      self.task = task
      return false
    }
    if shouldCancel {
      task.cancel()
    }
  }

  func finish(with result: Result<String, any Error>) {
    let cont: CheckedContinuation<String, any Error>? = lock.withLock {
      if finished { return nil }
      finished = true
      let current = continuation
      continuation = nil
      task = nil
      return current
    }
    cont?.resume(with: result)
  }

  func cancel() {
    let pair: (SFSpeechRecognitionTask?, CheckedContinuation<String, any Error>?) = lock.withLock {
      let currentTask = task
      task = nil
      let currentCont = finished ? nil : continuation
      finished = true
      continuation = nil
      return (currentTask, currentCont)
    }
    pair.0?.cancel()
    pair.1?.resume(throwing: CancellationError())
  }
}
