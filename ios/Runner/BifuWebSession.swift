import Flutter
import WebKit

/// `bifu/cookies`：与 Android `MainActivity.kt` 的 CookieManager 通道一一对应。
///
/// 网页登录、风控安全验证页与 App 共用 `WKWebsiteDataStore.default()`，网页登录
/// 写下的 `z_c0` / `d_c0` / `_xsrf` 等凭据可被原生侧读出并入库；进入登录页或验证页前
/// 也会先在这里清理旧账号的知乎 Cookie 与站点数据，杜绝多账号串号。
@MainActor
final class BifuWebSession {
  /// 与 Android `cookieUrls` 保持一致的三个知乎域名与合并顺序。
  private static let targets: [URL] = [
    URL(string: "https://www.zhihu.com/")!,
    URL(string: "https://zhuanlan.zhihu.com/")!,
    URL(string: "https://api.zhihu.com/")!,
  ]

  private let dataStore = WKWebsiteDataStore.default()
  private var pendingOperation: Task<Void, Never>?

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "bifu/cookies",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      // 登录、安全验证、退出可能连续发起清空与注入；按到达顺序串行，防止竞态。
      let previous = self.pendingOperation
      self.pendingOperation = Task {
        await previous?.value
        await self.handle(call, result: result)
      }
    }
  }

  private func handle(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) async {
    let arguments = call.arguments as? [String: Any]
    switch call.method {
    case "read":
      result(await readCookies())
    case "inject":
      let cookies = arguments?["cookies"] as? [String: String] ?? [:]
      await plantCookies(cookies)
      result(nil)
    case "clear":
      await clear()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// 读出三个知乎域各自匹配的 Cookie 并合并为扁平 `name -> value`（与 Kotlin `readCookies` 同契约）。
  private func readCookies() async -> [String: String] {
    let stored = await dataStore.httpCookieStore.allCookies()
    var merged: [String: String] = [:]
    for url in Self.targets {
      for cookie in Self.matchingCookies(stored, for: url) {
        merged[cookie.name] = cookie.value
      }
    }
    return merged
  }

  /// 直接以 `HTTPCookie(properties:)` 写入 `.zhihu.com`，避免 `d_c0` 等含引号与竖线的
  /// Cookie 值在 Set-Cookie 字符串解析时被截断或改写。
  private func plantCookies(_ cookies: [String: String]) async {
    guard !cookies.isEmpty else { return }
    let store = dataStore.httpCookieStore
    let expiry = Date(timeIntervalSinceNow: 60 * 60 * 24 * 30)
    for (rawKey, rawValue) in cookies {
      let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
      let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !key.isEmpty, !value.isEmpty else { continue }
      let props: [HTTPCookiePropertyKey: Any] = [
        .name: key,
        .value: value,
        .domain: ".zhihu.com",
        .path: "/",
        .expires: expiry,
      ]
      guard let cookie = HTTPCookie(properties: props) else { continue }
      await store.setCookie(cookie)
    }
  }

  /// 清理知乎系 Cookie 与站点存储，不影响内置网页中其它域的数据。
  private func clear() async {
    let cookieStore = dataStore.httpCookieStore
    let stored = await cookieStore.allCookies()
    for cookie in stored where Self.isZhihuDomain(cookie.domain) {
      await cookieStore.deleteCookie(cookie)
    }
    let dataTypes = WKWebsiteDataStore.allWebsiteDataTypes()
    let records = await dataStore.dataRecords(ofTypes: dataTypes)
    let targets = records.filter {
      Self.isZhihuDomain($0.displayName.lowercased())
    }
    if !targets.isEmpty {
      await dataStore.removeData(ofTypes: dataTypes, for: targets)
    }
  }

  /// 按 URL 匹配 Cookie：域名、路径、过期时间均参与；宽域在前、更具体域与更长路径在后，
  /// 同名项后者覆盖前者（对齐 Android `CookieManager.getCookie(url)` 语义）。
  static func matchingCookies(
    _ cookies: [HTTPCookie],
    for url: URL
  ) -> [HTTPCookie] {
    guard let host = url.host?.lowercased(), !host.isEmpty else { return [] }
    let rawPath = url.path
    let path = rawPath.isEmpty ? "/" : rawPath
    let now = Date()
    let applicable = cookies.filter { cookie in
      guard !cookie.name.isEmpty, !cookie.value.isEmpty else { return false }
      let domain = cookie.domain.lowercased()
      let isDomainCookie = domain.hasPrefix(".")
      let plainDomain = isDomainCookie ? String(domain.dropFirst()) : domain
      guard isZhihuDomain(plainDomain) else { return false }
      let domainMatches = host == plainDomain
        || (isDomainCookie && host.hasSuffix(domain))
      let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
      let pathPrefix = cookiePath.hasSuffix("/")
        ? cookiePath
        : cookiePath + "/"
      let pathMatches = path == cookiePath || path.hasPrefix(pathPrefix)
      let alive = (cookie.expiresDate ?? .distantFuture) > now
      return domainMatches && pathMatches && alive
    }.sorted { first, second in
      priority(for: first) < priority(for: second)
    }

    var merged: [String: HTTPCookie] = [:]
    for cookie in applicable {
      merged[cookie.name] = cookie
    }
    return merged.values.sorted { $0.name < $1.name }
  }

  private static func priority(for cookie: HTTPCookie) -> (Int, Int, Int) {
    let domain = cookie.domain.lowercased()
    let isDomainCookie = domain.hasPrefix(".")
    let plain = isDomainCookie ? String(domain.dropFirst()) : domain
    return (plain.count, isDomainCookie ? 0 : 1, cookie.path.count)
  }

  static func isZhihuDomain(_ domain: String) -> Bool {
    let bare = domain
      .lowercased()
      .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    guard !bare.isEmpty else { return false }
    for base in ["zhihu.com", "zhimg.com"] {
      if bare == base || bare.hasSuffix(".\(base)") {
        return true
      }
    }
    return false
  }
}
