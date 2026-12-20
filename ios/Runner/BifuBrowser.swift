import Flutter
import UIKit

/// `bifu/browser` 与 `bifu/deeplink`：
/// - `open`：把外链交给系统打开（拒绝本地敏感协议与 Android 专属 `intent://`）；
/// - `initialLink`：消费冷启动携带的自定义协议深链（如 `zhihu://...`）；
/// - `bifu/deeplink`（EventChannel）：推送热启动收到的深链给 Flutter 主壳。
final class BifuBrowser: NSObject, FlutterStreamHandler {
  static let shared = BifuBrowser()

  private static let blockedSchemes: Set<String> = [
    "file", "content", "javascript", "data", "blob", "about", "chrome", "intent",
  ]

  private let lock = NSLock()
  private var coldStartLink: String?
  private var eventSink: FlutterEventSink?
  private var pendingLinks: [String] = []

  func register(with messenger: FlutterBinaryMessenger) {
    let browserChannel = FlutterMethodChannel(
      name: "bifu/browser",
      binaryMessenger: messenger
    )
    browserChannel.setMethodCallHandler { call, result in
      self.handle(call, result: result)
    }

    let deepLinkChannel = FlutterEventChannel(
      name: "bifu/deeplink",
      binaryMessenger: messenger
    )
    deepLinkChannel.setStreamHandler(self)
  }

  func rememberColdStart(_ url: URL) {
    let link = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !link.isEmpty else { return }
    lock.lock()
    coldStartLink = link
    lock.unlock()
  }

  func deliver(_ url: URL) {
    let link = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !link.isEmpty else { return }
    lock.lock()
    let sink = eventSink
    if sink == nil {
      pendingLinks.append(link)
    }
    lock.unlock()
    if let sink = sink {
      DispatchQueue.main.async {
        sink(link)
      }
    }
  }

  private func handle(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    switch call.method {
    case "open":
      let args = call.arguments as? [String: Any] ?? [:]
      let raw = (args["url"] as? String)?.trimmingCharacters(
        in: .whitespacesAndNewlines
      ) ?? ""
      guard !raw.isEmpty,
        let url = URL(string: raw),
        let scheme = url.scheme?.lowercased(),
        !Self.blockedSchemes.contains(scheme)
      else {
        result(false)
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(url, options: [:]) { opened in
          DispatchQueue.main.async {
            result(opened)
          }
        }
      }

    case "initialLink":
      lock.lock()
      let link = coldStartLink
      coldStartLink = nil
      lock.unlock()
      result(link)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    lock.lock()
    eventSink = events
    let queued = pendingLinks
    pendingLinks.removeAll()
    lock.unlock()
    if !queued.isEmpty {
      DispatchQueue.main.async {
        for link in queued {
          events(link)
        }
      }
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    lock.lock()
    eventSink = nil
    lock.unlock()
    return nil
  }
}
