import Flutter
import UIKit

/// `bifu/share`：拉起 iOS 系统分享面板（`UIActivityViewController`），兼容 iPad 弹窗锚点。
final class BifuShare: NSObject {
  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "bifu/share",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      self.handle(call, result: result)
    }
  }

  private func handle(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard call.method == "shareText" else {
      result(FlutterMethodNotImplemented)
      return
    }
    let args = call.arguments as? [String: Any] ?? [:]
    let text = (args["text"] as? String)?.trimmingCharacters(
      in: .whitespacesAndNewlines
    ) ?? ""
    guard !text.isEmpty else {
      result(false)
      return
    }
    let subject = (args["subject"] as? String)?.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    DispatchQueue.main.async {
      guard let host = Self.topViewController() else {
        result(false)
        return
      }
      let controller = UIActivityViewController(
        activityItems: [text],
        applicationActivities: nil
      )
      if let subject = subject, !subject.isEmpty {
        controller.setValue(subject, forKey: "subject")
      }
      // iPad 必须显式配置 popover 锚点，否则 present 会直接抛异常闪退。
      if let popover = controller.popoverPresentationController {
        popover.sourceView = host.view
        popover.sourceRect = CGRect(
          x: host.view.bounds.midX,
          y: host.view.bounds.midY,
          width: 1,
          height: 1
        )
        popover.permittedArrowDirections = []
      }
      host.present(controller, animated: true) {
        result(true)
      }
    }
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap {
      $0 as? UIWindowScene
    }
    let activeScene = scenes.first { $0.activationState == .foregroundActive }
      ?? scenes.first
    let window = activeScene?.windows.first { $0.isKeyWindow }
      ?? activeScene?.windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }
}
