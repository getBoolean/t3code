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

  static var isAvailable: Bool {
    LegacySpeechRecognizerResolver.isAvailable
  }

  static func prepare(_ identifier: String) async throws -> String? {
    guard isAvailable else { throw Failure.unavailable }
    guard await LegacySpeechRecognizerResolver.requestAuthorizationIfNeeded() == .authorized else {
      throw Failure.permissionDenied
    }
    guard let recognizer = LegacySpeechRecognizerResolver.resolve(for: identifier) else {
      return nil
    }
    guard recognizer.isAvailable else { throw Failure.unavailable }
    return recognizer.locale.identifier
  }

  static func transcribe(_ identifier: String, file: URL) async throws -> String {
    guard file.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
    guard await LegacySpeechRecognizerResolver.requestAuthorizationIfNeeded() == .authorized else {
      throw Failure.permissionDenied
    }
    guard let recognizer = LegacySpeechRecognizerResolver.resolve(for: identifier) else {
      throw Failure.unsupportedLocale(identifier)
    }
    guard recognizer.isAvailable else { throw Failure.unavailable }

    let request = SFSpeechURLRecognitionRequest(url: file)
    request.shouldReportPartialResults = false
    request.addsPunctuation = true
    // Keep audio strictly on-device whenever the hardware and locale support it.
    request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

    return try await LegacySpeechTaskRunner.run(recognizer: recognizer, request: request)
  }
}
