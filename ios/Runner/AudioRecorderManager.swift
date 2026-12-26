import AVFoundation
import Flutter
import Foundation

/// iOS 原生 AAC (.m4a) 卡片录音管理器，与 Android 端 `mecard/audio_recorder` 通道协议完全一致。
final class AudioRecorderManager {
  private var recorder: AVAudioRecorder?
  private var activeFileURL: URL?

  func start(completion: @escaping (Result<Bool, Error>) -> Void) {
    requestMicrophonePermission { [weak self] granted in
      DispatchQueue.main.async {
        guard let self else {
          completion(.success(false))
          return
        }
        guard granted else {
          completion(.success(false))
          return
        }
        do {
          try self.beginRecording()
          completion(.success(true))
        } catch {
          self.cancel()
          completion(.failure(error))
        }
      }
    }
  }

  func stop() -> [String: Any]? {
    guard let currentRecorder = recorder else { return nil }
    let fileURL = activeFileURL
    recorder = nil
    activeFileURL = nil

    currentRecorder.stop()
    deactivateAudioSession()

    guard let url = fileURL, FileManager.default.fileExists(atPath: url.path) else {
      return nil
    }
    defer { try? FileManager.default.removeItem(at: url) }

    guard let data = try? Data(contentsOf: url), !data.isEmpty else {
      return nil
    }
    return [
      "fileName": url.lastPathComponent,
      "bytes": FlutterStandardTypedData(bytes: data),
    ]
  }

  func cancel() {
    let currentRecorder = recorder
    let fileURL = activeFileURL
    recorder = nil
    activeFileURL = nil

    if let currentRecorder {
      if currentRecorder.isRecording {
        currentRecorder.stop()
      }
      deactivateAudioSession()
    }
    if let url = fileURL {
      try? FileManager.default.removeItem(at: url)
    }
  }

  private func beginRecording() throws {
    cancel()

    let session = AVAudioSession.sharedInstance()
    try session.setCategory(
      .playAndRecord,
      mode: .default,
      options: [.defaultToSpeaker, .allowBluetooth]
    )
    try session.setActive(true)

    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "HHmmss"
    let fileName = "mecard_rec_\(formatter.string(from: Date())).m4a"
    let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
    try? FileManager.default.removeItem(at: outURL)

    let settings: [String: Any] = [
      AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
      AVSampleRateKey: 44100.0,
      AVNumberOfChannelsKey: 1,
      AVEncoderBitRateKey: 96000,
      AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
    ]

    let newRecorder = try AVAudioRecorder(url: outURL, settings: settings)
    guard newRecorder.prepareToRecord(), newRecorder.record() else {
      throw NSError(
        domain: "MecardAudioRecorder",
        code: -2,
        userInfo: [NSLocalizedDescriptionKey: "无法启动麦克风录音"]
      )
    }
    recorder = newRecorder
    activeFileURL = outURL
  }

  private func deactivateAudioSession() {
    try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
  }

  private func requestMicrophonePermission(_ completion: @escaping (Bool) -> Void) {
    if #available(iOS 17.0, *) {
      switch AVAudioApplication.shared.recordPermission {
      case .granted:
        completion(true)
      case .denied:
        completion(false)
      case .undetermined:
        AVAudioApplication.requestRecordPermission(completionHandler: completion)
      @unknown default:
        completion(false)
      }
    } else {
      let session = AVAudioSession.sharedInstance()
      switch session.recordPermission {
      case .granted:
        completion(true)
      case .denied:
        completion(false)
      case .undetermined:
        session.requestRecordPermission(completion)
      @unknown default:
        completion(false)
      }
    }
  }
}
