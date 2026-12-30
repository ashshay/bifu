import Flutter
import Foundation
import os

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
  private static let slowLogThresholdMs = 800
  private static let logger = Logger(subsystem: "com.bifu.app", category: "nativeHttp")
  private static let apiHosts: Set<String> = [
    "www.zhihu.com",
    "api.zhihu.com",
    "zhuanlan.zhihu.com",
    "news-at.zhihu.com",
    "daily.zhihu.com",
  ]

  private struct TaskKey: Hashable {
    let sessionId: ObjectIdentifier
    let taskId: Int
  }

  private final class RequestState {
    let requestId: Int
    let followRedirects: Bool
    let maxRedirects: Int
    var redirects: [[String: Any]] = []
    var sessionId: ObjectIdentifier?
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
  private var requestIdByTaskKey: [TaskKey: Int] = [:]
  private let apiDelegateQueue: OperationQueue
  private let bulkDelegateQueue: OperationQueue
  private var apiSession: URLSession!
  private var bulkSession: URLSession!

  override init() {
    let apiQueue = OperationQueue()
    apiQueue.name = "com.bifu.app.nativeHttp.api"
    apiQueue.maxConcurrentOperationCount = 8
    apiQueue.qualityOfService = .userInitiated
    self.apiDelegateQueue = apiQueue

    let bulkQueue = OperationQueue()
    bulkQueue.name = "com.bifu.app.nativeHttp.bulk"
    bulkQueue.maxConcurrentOperationCount = 6
    bulkQueue.qualityOfService = .utility
    self.bulkDelegateQueue = bulkQueue

    super.init()
    self.apiSession = URLSession(
      configuration: Self.makeSessionConfiguration(
        maxConnectionsPerHost: 8,
        serviceType: .responsiveData,
        resourceTimeoutSeconds: 45
      ),
      delegate: self,
      delegateQueue: apiQueue
    )
    self.bulkSession = URLSession(
      configuration: Self.makeSessionConfiguration(
        maxConnectionsPerHost: 6,
        serviceType: .default,
        resourceTimeoutSeconds: 60
      ),
      delegate: self,
      delegateQueue: bulkQueue
    )
  }

  static func makeSessionConfiguration(
    maxConnectionsPerHost: Int = 6,
    serviceType: NSURLRequest.NetworkServiceType = .default,
    resourceTimeoutSeconds: TimeInterval = 60
  ) -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieAcceptPolicy = .never
    config.httpCookieStorage = nil
    config.urlCache = nil
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.waitsForConnectivity = false
    config.httpMaximumConnectionsPerHost = maxConnectionsPerHost
    config.networkServiceType = serviceType
    config.timeoutIntervalForResource = resourceTimeoutSeconds
    return config
  }

  static func isApiRequest(url: URL?, headers: [String: Any]?) -> Bool {
    guard let host = url?.host?.lowercased(), apiHosts.contains(host) else {
      return false
    }
    if let headers = headers {
      for (key, value) in headers where key.lowercased() == "accept" {
        if "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
          .lowercased()
          .hasPrefix("image/")
        {
          return false
        }
      }
    }
    return true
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
    apiSession.invalidateAndCancel()
    bulkSession.invalidateAndCancel()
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
    let isApi = Self.isApiRequest(url: request.url, headers: headers)
    let targetSession: URLSession = isApi ? apiSession : bulkSession

    let task = targetSession.dataTask(with: request) { [weak self] data, response, error in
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
    task.priority = isApi ? URLSessionTask.highPriority : URLSessionTask.defaultPriority

    registerState(state, session: targetSession, for: task)
    task.resume()
  }

  private func registerState(
    _ state: RequestState,
    session: URLSession,
    for task: URLSessionDataTask
  ) {
    let sessionId = ObjectIdentifier(session)
    let key = TaskKey(sessionId: sessionId, taskId: task.taskIdentifier)
    lock.lock()
    defer { lock.unlock() }
    state.sessionId = sessionId
    state.task = task
    statesByRequestId[state.requestId] = state
    requestIdByTaskKey[key] = state.requestId
  }

  private func finishState(for requestId: Int) -> RequestState? {
    lock.lock()
    defer { lock.unlock() }
    guard let state = statesByRequestId.removeValue(forKey: requestId) else {
      return nil
    }
    if let sessionId = state.sessionId, let taskId = state.task?.taskIdentifier {
      requestIdByTaskKey.removeValue(forKey: TaskKey(sessionId: sessionId, taskId: taskId))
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
    let key = TaskKey(sessionId: ObjectIdentifier(session), taskId: task.taskIdentifier)
    let nextRequest: URLRequest?
    lock.lock()
    if let requestId = requestIdByTaskKey[key],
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

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didFinishCollecting metrics: URLSessionTaskMetrics
  ) {
    let totalMs = Int((metrics.taskInterval.duration * 1000).rounded())
    let url = task.originalRequest?.url
    let host = url?.host?.lowercased() ?? ""
    let isApiHost = Self.apiHosts.contains(host)
    guard isApiHost || totalMs >= Self.slowLogThresholdMs else { return }

    let path = url?.path ?? ""
    guard let tx = metrics.transactionMetrics.last else {
      Self.logger.notice(
        "BIFU_T nativeHttp \(host, privacy: .public)\(path, privacy: .public) total=\(totalMs)ms bytes=\(task.countOfBytesReceived)"
      )
      return
    }
    let dnsMs = Self.elapsedMs(tx.domainLookupStartDate, tx.domainLookupEndDate)
    let tcpMs = Self.elapsedMs(tx.connectStartDate, tx.connectEndDate)
    let tlsMs = Self.elapsedMs(tx.secureConnectionStartDate, tx.secureConnectionEndDate)
    let ttfbMs = Self.elapsedMs(tx.requestStartDate, tx.responseStartDate)
    let dlMs = Self.elapsedMs(tx.responseStartDate, tx.responseEndDate)
    let proto = tx.networkProtocolName ?? "unknown"
    let reused = tx.isReusedConnection ? 1 : 0
    Self.logger.notice(
      "BIFU_T nativeHttp \(host, privacy: .public)\(path, privacy: .public) proto=\(proto, privacy: .public) reused=\(reused) dns=\(dnsMs)ms tcp=\(tcpMs)ms tls=\(tlsMs)ms ttfb=\(ttfbMs)ms dl=\(dlMs)ms total=\(totalMs)ms bytes=\(task.countOfBytesReceived)"
    )
  }

  private static func elapsedMs(_ start: Date?, _ end: Date?) -> Int {
    guard let start = start, let end = end else { return -1 }
    return max(0, Int((end.timeIntervalSince(start) * 1000).rounded()))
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
