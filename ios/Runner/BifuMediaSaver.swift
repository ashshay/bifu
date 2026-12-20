import Flutter
import Photos
import UIKit

/// `bifu/media`：把无水印图片与知乎视频写入 iOS 系统相册。
///
/// 静图按原始字节写入 `.photo` 资源（保留 JPEG/PNG/GIF/WebP 原始格式）；
/// 视频用 `creationRequestForAssetFromVideo` 写入 `.video` 资源，并在 `performChanges`
/// 完成后才回传 Dart，确保 Dart 删除临时文件前 PhotoKit 已完成拷贝。
final class BifuMediaSaver: NSObject {
  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "bifu/media",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      // 强引用 self：通道存活期间回调闭包要一直持有本对象。
      self.handle(call, result: result)
    }
  }

  private func handle(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "saveImage":
      guard let typed = args["bytes"] as? FlutterStandardTypedData,
        !typed.data.isEmpty
      else {
        fail(result, "save_failed", "图片内容为空")
        return
      }
      let name = (args["name"] as? String)?.trimmingCharacters(
        in: .whitespacesAndNewlines
      )
      saveImage(data: typed.data, name: name, result: result)

    case "saveVideo":
      guard let path = args["path"] as? String,
        !path.isEmpty,
        let size = fileSize(atPath: path),
        size > 0
      else {
        fail(result, "save_failed", "视频文件为空")
        return
      }
      saveVideo(atPath: path, result: result)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func saveImage(
    data: Data,
    name: String?,
    result: @escaping FlutterResult
  ) {
    authorizeAdd { granted in
      guard granted else {
        self.fail(result, "permission_denied", "未授予相册写入权限")
        return
      }
      self.performChanges(result) {
        let options = PHAssetResourceCreationOptions()
        if let name = name, !name.isEmpty {
          options.originalFilename = name
        }
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .photo, data: data, options: options)
      }
    }
  }

  private func saveVideo(atPath path: String, result: @escaping FlutterResult) {
    authorizeAdd { granted in
      guard granted else {
        self.fail(result, "permission_denied", "未授予相册写入权限")
        return
      }
      self.performChanges(result) {
        _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(
          atFileURL: URL(fileURLWithPath: path)
        )
      }
    }
  }

  private func authorizeAdd(_ done: @escaping (Bool) -> Void) {
    let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    if status == .authorized || status == .limited {
      done(true)
      return
    }
    if status == .denied || status == .restricted {
      done(false)
      return
    }
    PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
      done(newStatus == .authorized || newStatus == .limited)
    }
  }

  /// PhotoKit 的变更回调在后台队列；统一回主线程再回传 FlutterResult。
  private func performChanges(
    _ result: @escaping FlutterResult,
    _ changes: @escaping () -> Void
  ) {
    PHPhotoLibrary.shared().performChanges(changes) { success, error in
      DispatchQueue.main.async {
        if success {
          result("ph://saved")
        } else {
          result(
            FlutterError(
              code: "save_failed",
              message: error?.localizedDescription ?? "保存失败",
              details: nil
            )
          )
        }
      }
    }
  }

  private func fail(
    _ result: @escaping FlutterResult,
    _ code: String,
    _ message: String
  ) {
    DispatchQueue.main.async {
      result(FlutterError(code: code, message: message, details: nil))
    }
  }

  private func fileSize(atPath path: String) -> UInt64? {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
      let size = attributes[.size] as? NSNumber
    else {
      return nil
    }
    return size.uint64Value
  }
}
