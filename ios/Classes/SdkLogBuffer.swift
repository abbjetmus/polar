import Foundation
import PolarBleSdk

/// Keeps the SDK's most recent log lines in memory so the app can attach them
/// to a failure report. The SDK's own messages never leave the phone
/// otherwise, so a connection that silently goes nowhere leaves no trace of
/// what CoreBluetooth and the SDK were doing.
///
/// One buffer per process: `BleLogger` is a singleton that follows the most
/// recently created API instance, so every engine's API writes here.
final class SdkLogBuffer: PolarBleApiLogger {
  static let shared = SdkLogBuffer()

  private static let capacity = 400
  private static let maxLineLength = 400

  private let lock = NSLock()
  private var buffer = [String]()
  private let formatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm:ss.SSS"
    return f
  }()

  func message(_ str: String) {
    let text = str.count > Self.maxLineLength
      ? String(str.prefix(Self.maxLineLength)) + "…"
      : str
    lock.lock()
    defer { lock.unlock() }
    buffer.append("\(formatter.string(from: Date())) \(text)")
    if buffer.count > Self.capacity {
      buffer.removeFirst(buffer.count - Self.capacity)
    }
  }

  /// The last [limit] lines, oldest first.
  func lines(limit: Int) -> [String] {
    lock.lock()
    defer { lock.unlock() }
    return Array(buffer.suffix(max(0, limit)))
  }
}
