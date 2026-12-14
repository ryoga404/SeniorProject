import AVFoundation
import AudioToolbox
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var proximityChannel: FlutterMethodChannel?
  private var ringtoneChannel: FlutterMethodChannel?
  private var pushChannel: FlutterMethodChannel?

  private var apiBaseUrl: String?
  private var authToken: String?
  private var activeCallRoomId: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    setupCallChannels(messenger: engineBridge.applicationRegistrar.messenger())
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    UIDevice.current.isProximityMonitoringEnabled = false
    IOSCallRingtonePlayer.shared.stopAll()
    if let roomId = activeCallRoomId, !roomId.isEmpty {
      activeCallRoomId = nil
      sendLeaveCallBestEffort(roomId: roomId)
    }
    super.applicationWillTerminate(application)
  }

  private func setupCallChannels(messenger: FlutterBinaryMessenger) {
    let proximity = FlutterMethodChannel(
      name: "nexus/call_proximity",
      binaryMessenger: messenger
    )
    proximity.setMethodCallHandler { call, result in
      switch call.method {
      case "setEnabled":
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? false
        DispatchQueue.main.async {
          UIDevice.current.isProximityMonitoringEnabled = enabled
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    proximityChannel = proximity

    let ringtone = FlutterMethodChannel(
      name: "nexus/call_ringtone",
      binaryMessenger: messenger
    )
    ringtone.setMethodCallHandler { call, result in
      switch call.method {
      case "startRinging":
        IOSCallRingtonePlayer.shared.startRinging()
        result(nil)
      case "stopRinging":
        IOSCallRingtonePlayer.shared.stopRinging()
        result(nil)
      case "startRingback":
        IOSCallRingtonePlayer.shared.startRingback()
        result(nil)
      case "stopRingback":
        IOSCallRingtonePlayer.shared.stopRingback()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    ringtoneChannel = ringtone

    let push = FlutterMethodChannel(
      name: "nexus/call_push",
      binaryMessenger: messenger
    )
    push.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "getPushRegistration":
        // 無料 Apple ID 環境では APNs / PushKit VoIP Push を使わないため nil を返す
        result(nil)
      case "consumePendingAction":
        result(nil)
      case "saveApiConfig":
        let args = call.arguments as? [String: Any]
        if let base = args?["baseUrl"] as? String {
          let trimmed = base.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
          if !trimmed.isEmpty {
            self.apiBaseUrl = trimmed
          }
        }
        if let token = args?["authToken"] as? String, !token.isEmpty {
          self.authToken = token
        } else {
          self.authToken = nil
        }
        result(nil)
      case "setActiveCallRoom":
        let args = call.arguments as? [String: Any]
        if let roomId = args?["roomId"] as? String, !roomId.isEmpty {
          self.activeCallRoomId = roomId
        } else {
          self.activeCallRoomId = nil
        }
        result(nil)
      case "reportCallConnected":
        IOSCallRingtonePlayer.shared.stopRinging()
        result(nil)
      case "reportCallEnded":
        IOSCallRingtonePlayer.shared.stopAll()
        DispatchQueue.main.async {
          UIDevice.current.isProximityMonitoringEnabled = false
        }
        result(nil)
      case "canUseFullScreenIntent":
        result(true)
      case "getSleepCallReadiness":
        result([
          "notificationsEnabled": true,
          "fullScreenIntentAllowed": true,
          "ignoringBatteryOptimizations": true,
        ])
      case "openFullScreenIntentSettings", "openAppSettings":
        DispatchQueue.main.async {
          if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
          }
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    pushChannel = push
  }

  /// 通話中にアプリをスワイプ終了された際、サーバーへ /call/leave をベストエフォート送信する。
  private func sendLeaveCallBestEffort(roomId: String) {
    guard
      let baseUrl = apiBaseUrl, !baseUrl.isEmpty,
      let token = authToken, !token.isEmpty,
      let encodedRoom = roomId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
      let url = URL(string: "\(baseUrl)/chat/rooms/\(encodedRoom)/call/leave")
    else {
      return
    }

    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 1.5
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data("{}".utf8)

    let semaphore = DispatchSemaphore(value: 0)
    let task = URLSession.shared.dataTask(with: request) { _, _, _ in
      semaphore.signal()
    }
    task.resume()
    _ = semaphore.wait(timeout: .now() + 1.5)
  }
}

/// iOS 向けの着信音（バイブ付き）および発信中の日本標準呼出音（400Hz / 16Hz 変調）再生ヘルパー。
///
/// LiveKit の AVAudioSession 管理と競合しないよう、stop 時に setActive(false) は呼ばず、
/// 発信呼出音（startRingback）ではカテゴリを上書きせずに既存の通話オーディオ経路へ乗せる。
private final class IOSCallRingtonePlayer {
  static let shared = IOSCallRingtonePlayer()

  private var ringtonePlayer: AVAudioPlayer?
  private var vibrateTimer: Timer?
  private var isRinging = false

  private var ringbackPlayer: AVAudioPlayer?
  private var isRingbackPlaying = false

  private lazy var ringtoneWavData: Data = Self.buildRingtoneWav()
  private lazy var ringbackWavData: Data = Self.buildJapaneseRingbackWav()

  private init() {}

  func startRinging() {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.stopRingbackOnMain()
      guard !self.isRinging else { return }
      self.isRinging = true

      // .ambient は端末のマナーモード（サイレントスイッチ）に自動で従う
      try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
      try? AVAudioSession.sharedInstance().setActive(true)

      if let player = try? AVAudioPlayer(data: self.ringtoneWavData) {
        player.numberOfLoops = -1
        player.prepareToPlay()
        player.play()
        self.ringtonePlayer = player
      }

      AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
      self.vibrateTimer?.invalidate()
      self.vibrateTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: true) { [weak self] _ in
        guard let self, self.isRinging else { return }
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
      }
    }
  }

  func stopRinging() {
    DispatchQueue.main.async { [weak self] in
      self?.stopRingingOnMain()
    }
  }

  func startRingback() {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.stopRingingOnMain()
      guard !self.isRingbackPlaying else { return }

      if let player = try? AVAudioPlayer(data: self.ringbackWavData) {
        player.numberOfLoops = -1
        player.prepareToPlay()
        player.play()
        self.ringbackPlayer = player
        self.isRingbackPlaying = true
      }
    }
  }

  func stopRingback() {
    DispatchQueue.main.async { [weak self] in
      self?.stopRingbackOnMain()
    }
  }

  func stopAll() {
    DispatchQueue.main.async { [weak self] in
      self?.stopRingingOnMain()
      self?.stopRingbackOnMain()
    }
  }

  private func stopRingingOnMain() {
    isRinging = false
    vibrateTimer?.invalidate()
    vibrateTimer = nil
    ringtonePlayer?.stop()
    ringtonePlayer = nil
  }

  private func stopRingbackOnMain() {
    isRingbackPlaying = false
    ringbackPlayer?.stop()
    ringbackPlayer = nil
  }

  /// 日本の標準呼出音（400 Hz を 16 Hz で振幅変調、1.0 秒鳴動・2.0 秒休止）を WAV 形式で生成する。
  private static func buildJapaneseRingbackWav() -> Data {
    let sampleRate = 16_000
    let toneSamples = sampleRate
    let totalSamples = sampleRate * 3
    let fadeSamples = (sampleRate * 15) / 1000
    let maxAmp = Double(Int16.max) * 0.35

    var samples = [Int16](repeating: 0, count: totalSamples)
    for i in 0..<toneSamples {
      let t = Double(i) / Double(sampleRate)
      let carrier = sin(2.0 * .pi * 400.0 * t)
      let envelope = 0.5 + 0.5 * sin(2.0 * .pi * 16.0 * t)
      var fade = 1.0
      if i < fadeSamples {
        fade = 0.5 * (1.0 - cos(.pi * Double(i) / Double(fadeSamples)))
      } else {
        let fromEnd = toneSamples - 1 - i
        if fromEnd < fadeSamples {
          fade = 0.5 * (1.0 - cos(.pi * Double(fromEnd) / Double(fadeSamples)))
        }
      }
      samples[i] = Int16((carrier * envelope * fade * maxAmp).rounded())
    }
    return buildWavData(samples: samples, sampleRate: UInt32(sampleRate))
  }

  /// 着信時の繰り返しチャイム音（2.4 秒周期）を WAV 形式で生成する。
  private static func buildRingtoneWav() -> Data {
    let sampleRate = 16_000
    let totalSamples = Int(Double(sampleRate) * 2.4)
    let pulseLen = Int(Double(sampleRate) * 0.35)
    let pulseStarts = [0, Int(Double(sampleRate) * 0.45)]
    let fadeSamples = (sampleRate * 15) / 1000
    let maxAmp = Double(Int16.max) * 0.45

    var samples = [Int16](repeating: 0, count: totalSamples)
    for start in pulseStarts {
      for offset in 0..<pulseLen {
        let idx = start + offset
        guard idx < totalSamples else { break }
        let t = Double(offset) / Double(sampleRate)
        let tone = 0.65 * sin(2.0 * .pi * 523.25 * t) + 0.35 * sin(2.0 * .pi * 659.25 * t)
        var fade = 1.0
        if offset < fadeSamples {
          fade = 0.5 * (1.0 - cos(.pi * Double(offset) / Double(fadeSamples)))
        } else {
          let fromEnd = pulseLen - 1 - offset
          if fromEnd < fadeSamples {
            fade = 0.5 * (1.0 - cos(.pi * Double(fromEnd) / Double(fadeSamples)))
          }
        }
        samples[idx] = Int16((tone * fade * maxAmp).rounded())
      }
    }
    return buildWavData(samples: samples, sampleRate: UInt32(sampleRate))
  }

  private static func buildWavData(samples: [Int16], sampleRate: UInt32) -> Data {
    let dataSize = UInt32(samples.count * MemoryLayout<Int16>.size)
    let chunkSize = 36 + dataSize
    let byteRate = sampleRate * 2
    let blockAlign: UInt16 = 2
    let bitsPerSample: UInt16 = 16
    let audioFormat: UInt16 = 1
    let numChannels: UInt16 = 1
    let subchunk1Size: UInt32 = 16

    var data = Data(capacity: 44 + Int(dataSize))
    data.append("RIFF".data(using: .ascii)!)
    var leChunkSize = chunkSize.littleEndian
    data.append(Data(bytes: &leChunkSize, count: 4))
    data.append("WAVE".data(using: .ascii)!)
    data.append("fmt ".data(using: .ascii)!)
    var leSub1 = subchunk1Size.littleEndian
    data.append(Data(bytes: &leSub1, count: 4))
    var leFmt = audioFormat.littleEndian
    data.append(Data(bytes: &leFmt, count: 2))
    var leCh = numChannels.littleEndian
    data.append(Data(bytes: &leCh, count: 2))
    var leRate = sampleRate.littleEndian
    data.append(Data(bytes: &leRate, count: 4))
    var leByteRate = byteRate.littleEndian
    data.append(Data(bytes: &leByteRate, count: 4))
    var leAlign = blockAlign.littleEndian
    data.append(Data(bytes: &leAlign, count: 2))
    var leBits = bitsPerSample.littleEndian
    data.append(Data(bytes: &leBits, count: 2))
    data.append("data".data(using: .ascii)!)
    var leDataSize = dataSize.littleEndian
    data.append(Data(bytes: &leDataSize, count: 4))

    samples.withUnsafeBufferPointer { ptr in
      if let base = ptr.baseAddress {
        data.append(UnsafeBufferPointer(start: base, count: samples.count))
      }
    }
    return data
  }
}
