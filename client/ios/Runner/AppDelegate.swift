import Flutter
import Foundation
import Photos
import Security
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    for slot in ["session", "bili", "douyin"] {
      let vault = SessionVault(service: "top.syncwe.xingchen.\(slot)")
      FlutterMethodChannel(
        name: "xingchen/\(slot)", binaryMessenger: messenger,
        codec: FlutterStandardMethodCodec.sharedInstance(),
        taskQueue: messenger.makeBackgroundTaskQueue?()
      ).setMethodCallHandler(vault.handle)
    }
    FlutterMethodChannel(name: "xingchen/background_keepalive", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        switch call.method {
        case "copySensitiveText":
          guard let args = call.arguments as? [String: Any],
                let text = args["text"] as? String, !text.isEmpty else { return result(false) }
          // UIKit's setItems takes a pasteboard UTI. Keep the invitation off Universal Clipboard.
          UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
          result(true)
        case "getStatus", "lastExitReason": result(nil)
        default: result(false)
        }
      }
    FlutterMethodChannel(name: "xingchen/room", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "openAdmin" else { return result(FlutterMethodNotImplemented) }
        guard let raw = call.arguments as? String, let url = URL(string: raw),
              url.scheme == "https", url.host?.isEmpty == false, url.user == nil,
              url.password == nil, url.path == "/admin", url.query == nil, url.fragment == nil
        else { return result(FlutterError(code: "INVALID_URL", message: nil, details: nil)) }
        UIApplication.shared.open(url, options: [:]) { opened in
          result(opened ? nil : FlutterError(code: "NO_BROWSER", message: nil, details: nil))
        }
      }
    FlutterMethodChannel(name: "xingchen/watch_album", binaryMessenger: messenger)
      .setMethodCallHandler(WatchAlbum.handle)
    FlutterMethodChannel(name: "github.com/aaassseee/screen_brightness", binaryMessenger: messenger)
      .setMethodCallHandler(PlayerBrightness().handle)
  }
}

// One serial Flutter task queue per service keeps logout ordered after pending writes.
struct SessionVault {
  let service: String

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let error = FlutterError(code: "SESSION_STORAGE", message: "Session storage unavailable", details: nil)
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: "v1",
    ]
    switch call.method {
    case "read":
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      var data: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &data)
      if status == errSecItemNotFound { return result(nil) }
      guard status == errSecSuccess, let bytes = data as? Data,
            let text = String(data: bytes, encoding: .utf8) else { return result(error) }
      result(text)
    case "write":
      guard let text = call.arguments as? String else { return result(error) }
      let attributes: [String: Any] = [
        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        kSecValueData as String: Data(text.utf8),
      ]
      var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
      if status == errSecItemNotFound {
        query.merge(attributes) { _, new in new }
        status = SecItemAdd(query as CFDictionary, nil)
      }
      result(status == errSecSuccess ? nil : error)
    case "clear":
      let status = SecItemDelete(query as CFDictionary)
      result(status == errSecSuccess || status == errSecItemNotFound ? nil : error)
    default: result(FlutterMethodNotImplemented)
    }
  }
}

private final class PlayerBrightness {
  private var previous: CGFloat?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let screen = UIScreen.main
    switch call.method {
    case "getApplicationScreenBrightness": result(Double(screen.brightness))
    case "setApplicationScreenBrightness":
      guard let args = call.arguments as? [String: Any], let value = args["brightness"] as? Double,
            (0...1).contains(value) else { return result(FlutterMethodNotImplemented) }
      if previous == nil { previous = screen.brightness }
      screen.brightness = CGFloat(value)
      result(nil)
    case "resetApplicationScreenBrightness":
      if let previous = previous { screen.brightness = previous }
      previous = nil
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }
}

private enum WatchAlbum {
  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let error = FlutterError(code: "WATCH_ALBUM", message: "Photo unavailable", details: nil)
    if call.method == "authorizeExport" {
      let reply: (PHAuthorizationStatus) -> Void = { status in
        DispatchQueue.main.async { result(status == .authorized) }
      }
      if #available(iOS 14, *) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly, handler: reply)
      } else {
        PHPhotoLibrary.requestAuthorization(reply)
      }
      return
    }
    let manager = FileManager.default
    guard let root = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
          let args = call.arguments as? [String: Any] else { return result(error) }
    let directory = root.appendingPathComponent("watch_album", isDirectory: true)
    if call.method == "storeFrame" {
      guard let bytes = args["jpeg"] as? FlutterStandardTypedData,
            let position = args["positionMs"] as? NSNumber else { return result(error) }
      DispatchQueue.global(qos: .userInitiated).async { [directory] in
        var folder = directory
        do {
          guard let image = UIImage(data: bytes.data)?.cgImage else {
            return DispatchQueue.main.async { result(error) }
          }
          try manager.createDirectory(at: folder, withIntermediateDirectories: true)
          var flags = URLResourceValues()
          flags.isExcludedFromBackup = true
          try folder.setResourceValues(flags)
          let file = folder.appendingPathComponent(UUID().uuidString.lowercased() + ".jpg")
          try bytes.data.write(to: file, options: [.atomic, .completeFileProtection])
          DispatchQueue.main.async {
            result(["path": file.path, "width": image.width, "height": image.height,
                    "positionMs": position] as [String: Any])
          }
        } catch {
          DispatchQueue.main.async { result(FlutterError(code: "WATCH_ALBUM", message: nil, details: nil)) }
        }
      }
      return
    }
    guard let path = args["path"] as? String else { return result(error) }
    let file = URL(fileURLWithPath: path)
    guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
          file.lastPathComponent == id.uuidString.lowercased() + ".jpg",
          file.resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath()
            .appendingPathComponent(file.lastPathComponent).path else { return result(error) }
    switch call.method {
    case "shareFrame":
      guard manager.fileExists(atPath: path),
            let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
              .first(where: { $0.activationState == .foregroundActive }),
            let presenter = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController,
            presenter.presentedViewController == nil else { return result(error) }
      let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
      if let popover = sheet.popoverPresentationController {
        popover.sourceView = presenter.view
        popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY,
                                    width: 1, height: 1)
        popover.permittedArrowDirections = []
      }
      presenter.present(sheet, animated: true) { result(nil) }
    case "deleteFrame":
      do {
        if manager.fileExists(atPath: path) { try manager.removeItem(at: file) }
        result(nil)
      } catch { result(FlutterError(code: "WATCH_ALBUM", message: nil, details: nil)) }
    case "saveToGallery":
      let options = PHAssetResourceCreationOptions()
      options.originalFilename = args["displayName"] as? String
      PHPhotoLibrary.shared().performChanges({
        PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: file, options: options)
      }) { success, _ in
        DispatchQueue.main.async { result(success ? nil : error) }
      }
    default: result(FlutterMethodNotImplemented)
    }
  }
}
