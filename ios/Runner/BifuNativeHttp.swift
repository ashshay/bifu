import Flutter
import Foundation

/// iOS 原生 HTTP 桥接（`bifu/http` 通道）：把 Dart 侧 Dio / 图片 / 更新请求交给系统 `URLSession`。
///
/// 目的：让接口、图片、视频下载与更新检查在 iOS 上走苹果原生网络栈，自动遵守系统
/// Wi-Fi/PAC 代理、代理软件分流、国行无线数据授权、IPv6/NAT64 与系统证书库，
/// 避免 Dart `HttpClient` 在 iOS 上出现 `WKWebView` 正常而 `Dio` 建连超时的问题。
///
/// 会话是无 Cookie / 无缓存的 ephemeral 配置：知乎协议依赖手写 `Cookie`、`x-zse-96`
/// 签名头并在 App 内管理多账号与游客态，绝不能允许 `HTTPCookieStorage.shared` 静默改写。
final class BifuNativeHttp: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  private static let channelName = "bifu/http"
  private static let defaultTimeoutSeconds: TimeInterval = 30
  private static let defaultMaxRedirects = 5

  private final class RequestState {
    let requestId: Int
    let followRedirects: Bool
    let maxRedirects: Int
    var redirects: [[String: Any]] = []
    var task: URLSessionDataTask?
    private var replied = false

    init(requestId: Int, followRedirects: Bool, maxRedirects: Int) {
      self.requestId = requestId
      self.followRedirects = followRedirects
      self.maxRedirects = maxRedirects
    }

    func markReplied() -> Bool {
      if replied { return false }
      replied = true
      return true
    }
  }

  private let lock = NSLock()
  private var statesByRequestId: [Int: RequestState] = [:]
  private var requestIdByTaskId: [Int: Int] = [:]
  private let delegateQueue: OperationQueue
  private var session: URLSession!

  override init() {
    let queue = OperationQueue()
    queue.name = "com.bifu.app.nativeHttp"
    queue.maxConcurrentOperationCount = 8
    self.delegateQueue = queue
    super.init()
    self.session = URLSession(
      configuration: Self.makeSessionConfiguration(),
      delegate: self,
      delegateQueue: queue
    )
  }

  static func makeSessionConfiguration() -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieAcceptPolicy = .never
    config.httpCookieStorage = nil
    config.urlCache = nil
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.waitsForConnectivity = false
    return config
  }

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [self] call, result in
      self.handle(call, result: result)
    }
  }

  func invalidate() {
    session.invalidateAndCancel()
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "request":
      handleRequest(args, result: result)
    case "cancel":
      if let requestId = args["id"] as? Int {
        cancelRequest(id: requestId)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func handleRequest(
    _ args: [String: Any],
    result: @escaping FlutterResult
  ) {
    guard let requestId = args["id"] as? Int,
      let urlString = args["url"] as? String
    else {
      result(
        FlutterError(
          code: "invalid_request",
          message: "缺少请求编号或目标地址",
          details: nil
        )
      )
      return
    }

    let method = args["method"] as? String ?? "GET"
    let headers = args["headers"] as? [String: Any]
    let body = (args["body"] as? FlutterStandardTypedData)?.data
    let timeoutMs = args["timeoutMs"] as? Int
    let followRedirects = args["followRedirects"] as? Bool ?? true
    let maxRedirects = max(
      0,
      args["maxRedirects"] as? Int ?? Self.defaultMaxRedirects
    )

    guard
      let request = Self.buildRequest(
        method: method,
        urlString: urlString,
        headers: headers,
        body: body,
        timeoutMs: timeoutMs
      )
    else {
      result(
        FlutterError(
          code: "invalid_request",
          message: "无效的请求地址：\(urlString)",
          details: nil
        )
      )
      return
    }

    let state = RequestState(
      requestId: requestId,
      followRedirects: followRedirects,
      maxRedirects: maxRedirects
    )

    let task = session.dataTask(with: request) { [weak self] data, response, error in
      guard let self = self else { return }
      guard let finished = self.finishState(for: requestId) else { return }

      if let error = error {
        let flutterError = Self.makeFlutterError(from: error)
        DispatchQueue.main.async {
          result(flutterError)
        }
        return
      }

      guard let httpResponse = response as? HTTPURLResponse else {
        let flutterError = FlutterError(
          code: "connection_error",
          message: "未收到有效的 HTTP 响应",
          details: nil
        )
        DispatchQueue.main.async {
          result(flutterError)
        }
        return
      }

      let payload = Self.buildResponsePayload(
        response: httpResponse,
        data: data ?? Data(),
        redirects: finished.redirects
      )
      DispatchQueue.main.async {
        result(payload)
      }
    }

    registerState(state, for: task)
    task.resume()
  }

  private func registerState(_ state: RequestState, for task: URLSessionDataTask) {
    lock.lock()
    defer { lock.unlock() }
    state.task = task
    statesByRequestId[state.requestId] = state
    requestIdByTaskId[task.taskIdentifier] = state.requestId
  }

  private func finishState(for requestId: Int) -> RequestState? {
    lock.lock()
    defer { lock.unlock() }
    guard let state = statesByRequestId.removeValue(forKey: requestId) else {
      return nil
    }
    if let taskId = state.task?.taskIdentifier {
      requestIdByTaskId.removeValue(forKey: taskId)
    }
    guard state.markReplied() else {
      return nil
    }
    return state
  }

  private func cancelRequest(id requestId: Int) {
    lock.lock()
    let task = statesByRequestId[requestId]?.task
    lock.unlock()
    task?.cancel()
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    let nextRequest: URLRequest?
    lock.lock()
    if let requestId = requestIdByTaskId[task.taskIdentifier],
      let state = statesByRequestId[requestId]
    {
      if !state.followRedirects || state.redirects.count >= state.maxRedirects {
        nextRequest = nil
      } else {
        let method = request.httpMethod ?? task.originalRequest?.httpMethod ?? "GET"
        let location =
          request.url?.absoluteString
          ?? response.value(forHTTPHeaderField: "Location")
          ?? ""
        state.redirects.append([
          "statusCode": response.statusCode,
          "method": method,
          "location": location,
        ])
        var sanitized = request
        sanitized.httpShouldHandleCookies = false
        nextRequest = sanitized
      }
    } else {
      var sanitized = request
      sanitized.httpShouldHandleCookies = false
      nextRequest = sanitized
    }
    lock.unlock()
    completionHandler(nextRequest)
  }

  static func buildRequest(
    method: String,
    urlString: String,
    headers: [String: Any]?,
    body: Data?,
    timeoutMs: Int?
  ) -> URLRequest? {
    guard let url = URL(string: urlString),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    else {
      return nil
    }

    var request = URLRequest(url: url)
    let normalizedMethod = method
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .uppercased()
    request.httpMethod = normalizedMethod.isEmpty ? "GET" : normalizedMethod
    request.httpShouldHandleCookies = false
    request.cachePolicy = .reloadIgnoringLocalCacheData
    if let timeoutMs = timeoutMs, timeoutMs > 0 {
      request.timeoutInterval = max(1.0, Double(timeoutMs) / 1000.0)
    } else {
      request.timeoutInterval = defaultTimeoutSeconds
    }

    let urlHost = url.host?.lowercased()
    let urlHostWithPort: String? = urlHost.map { host in
      if let port = url.port {
        return "\(host):\(port)"
      }
      return host
    }

    if let headers = headers {
      for (rawKey, rawValue) in headers {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { continue }
        let lower = key.lowercased()
        // Content-Length / Connection 由 URLSession 自动管理，避免手动值与实体冲突。
        // Accept-Encoding 也交给 URLSession：它会协商并在交付前透明解压。
        if lower == "content-length" || lower == "connection" || lower == "accept-encoding" {
          continue
        }
        if let str = rawValue as? String {
          if lower == "host" {
            let trimmed = str
              .trimmingCharacters(in: .whitespacesAndNewlines)
              .lowercased()
            if trimmed == urlHost || trimmed == urlHostWithPort {
              continue
            }
          }
          request.setValue(str, forHTTPHeaderField: key)
        } else if let list = rawValue as? [Any] {
          let values = list.map { "\($0)" }.filter { !$0.isEmpty }
          guard !values.isEmpty else { continue }
          if lower == "cookie" {
            request.setValue(values.joined(separator: "; "), forHTTPHeaderField: key)
          } else {
            for (index, value) in values.enumerated() {
              if index == 0 {
                request.setValue(value, forHTTPHeaderField: key)
              } else {
                request.addValue(value, forHTTPHeaderField: key)
              }
            }
          }
        } else {
          request.setValue("\(rawValue)", forHTTPHeaderField: key)
        }
      }
    }

    if let body = body, !body.isEmpty,
      request.httpMethod != "GET", request.httpMethod != "HEAD"
    {
      request.httpBody = body
    }

    return request
  }

  static func buildResponsePayload(
    response: HTTPURLResponse,
    data: Data,
    redirects: [[String: Any]]
  ) -> [String: Any] {
    let statusCode = response.statusCode
    let headers = normalizeHeaders(from: response, bodyLength: data.count)
    let isRedirect = !redirects.isEmpty || (300..<400).contains(statusCode)
    return [
      "statusCode": statusCode,
      "reasonPhrase": HTTPURLResponse.localizedString(forStatusCode: statusCode),
      "headers": headers,
      "body": FlutterStandardTypedData(bytes: data),
      "isRedirect": isRedirect,
      "redirects": redirects,
    ]
  }

  static func normalizeHeaders(
    from response: HTTPURLResponse,
    bodyLength: Int
  ) -> [String: [String]] {
    var headers: [String: [String]] = [:]
    var rawSetCookies: [String] = []

    for (rawKey, rawValue) in response.allHeaderFields {
      let lower = "\(rawKey)".lowercased()
      let value = "\(rawValue)"
      if lower == "set-cookie" {
        if let list = rawValue as? [Any] {
          for item in list { rawSetCookies.append("\(item)") }
        } else {
          rawSetCookies.append(value)
        }
      } else {
        headers[lower] = [value]
      }
    }

    let rawSetCookie = rawSetCookies.joined(separator: "\n")
    if !rawSetCookie.isEmpty {
      let split = splitSetCookieHeader(rawSetCookie)
      headers["set-cookie"] = split.isEmpty ? [rawSetCookie] : split
    }

    if headers.removeValue(forKey: "content-encoding") != nil {
      headers["content-length"] = ["\(bodyLength)"]
    }

    return headers
  }

  /// `URLSession` 可能把多个 Set-Cookie 合成一个逗号分隔的字符串。
  /// 只在「逗号后紧跟 `token=`」处拆分，Expires 里的 `Wed, 21 Oct ...` 不会被误切。
  static func splitSetCookieHeader(_ raw: String) -> [String] {
    var out: [String] = []
    for line in raw.components(separatedBy: CharacterSet.newlines) {
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty { continue }
      let chars = Array(trimmed)
      var current = ""
      var i = 0
      while i < chars.count {
        let ch = chars[i]
        if ch == "," {
          var j = i + 1
          while j < chars.count && (chars[j] == " " || chars[j] == "\t") {
            j += 1
          }
          var k = j
          while k < chars.count {
            let c = chars[k]
            if c == "=" {
              break
            }
            if c == ";" || c == "," || c == " " || c == "\t" || c == "\r" || c == "\n" {
              k = chars.count
              break
            }
            k += 1
          }
          if k < chars.count && chars[k] == "=" && k > j {
            let cookie = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cookie.isEmpty { out.append(cookie) }
            current = ""
            i = j
            continue
          }
        }
        current.append(ch)
        i += 1
      }
      let last = current.trimmingCharacters(in: .whitespacesAndNewlines)
      if !last.isEmpty { out.append(last) }
    }
    return out
  }

  static func errorCode(for error: Error) -> String {
    let nsError = error as NSError
    guard nsError.domain == NSURLErrorDomain else {
      return "connection_error"
    }
    switch nsError.code {
    case URLError.timedOut.rawValue:
      return "timeout"
    case URLError.cancelled.rawValue:
      return "cancelled"
    case URLError.dataNotAllowed.rawValue:
      return "data_not_allowed"
    case URLError.notConnectedToInternet.rawValue,
      URLError.internationalRoamingOff.rawValue:
      return "not_connected"
    case URLError.cannotFindHost.rawValue,
      URLError.dnsLookupFailed.rawValue:
      return "dns_error"
    case URLError.secureConnectionFailed.rawValue,
      URLError.serverCertificateHasBadDate.rawValue,
      URLError.serverCertificateUntrusted.rawValue,
      URLError.serverCertificateHasUnknownRoot.rawValue,
      URLError.serverCertificateNotYetValid.rawValue,
      URLError.clientCertificateRejected.rawValue,
      URLError.clientCertificateRequired.rawValue:
      return "bad_certificate"
    case URLError.appTransportSecurityRequiresSecureConnection.rawValue:
      return "ats_blocked"
    default:
      return "connection_error"
    }
  }

  static func makeFlutterError(from error: Error) -> FlutterError {
    let nsError = error as NSError
    return FlutterError(
      code: errorCode(for: error),
      message: error.localizedDescription,
      details: [
        "domain": nsError.domain,
        "code": nsError.code,
      ]
    )
  }
}
