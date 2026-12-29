import Foundation

// Single-use session. All delegate state is confined to its serial queue.
final class UpdateDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let product: UpdateProduct
  private let limit: Int
  private let progress: @Sendable (Int) -> Void
  private var received = Data()
  private var redirects = 0
  private var reported = 0
  private var cancelled = false
  private var continuation: CheckedContinuation<Data, Error>?

  private init(product: UpdateProduct, limit: Int, progress: @escaping @Sendable (Int) -> Void) {
    self.product = product
    self.limit = limit
    self.progress = progress
  }

  static func permits(_ url: URL, product: UpdateProduct) -> Bool {
    guard url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
      url.fragment == nil
    else { return false }
    switch url.host?.lowercased() {
    case "github.com": return url.absoluteString.hasPrefix(product.base + "/")
    case "release-assets.githubusercontent.com", "objects.githubusercontent.com": return true
    default: return false
    }
  }

  static func fetch(
    _ product: UpdateProduct, offer: UpdateOffer? = nil,
    progress: @escaping @Sendable (Int) -> Void = { _ in }
  ) async throws -> Data {
    let delegate = UpdateDownload(
      product: product, limit: offer?.bytes ?? UpdateOffer.feedLimit, progress: progress)
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.timeoutIntervalForRequest = 25
    config.timeoutIntervalForResource = offer == nil ? 35 : 480
    config.httpAdditionalHeaders = [
      "User-Agent": "\(product.archivePrefix)-Update", "Accept-Encoding": "identity",
    ]
    let url = offer.map(product.archive) ?? product.feed
    guard permits(url, product: product) else { throw UpdateFailure.network }
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
    defer { session.invalidateAndCancel() }
    let task = session.dataTask(with: url)
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      let data: Data = try await withCheckedThrowingContinuation { continuation in
        queue.addOperation {
          guard !delegate.cancelled else {
            continuation.resume(throwing: CancellationError())
            return
          }
          delegate.continuation = continuation
          task.resume()
        }
      }
      try Task.checkCancellation()
      return data
    } onCancel: {
      queue.addOperation {
        delegate.cancelled = true
        task.cancel()
      }
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    redirects += 1
    guard redirects <= 4, let url = request.url, Self.permits(url, product: product) else {
      completionHandler(nil)
      return
    }
    completionHandler(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    completionHandler(
      challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    guard let http = response as? HTTPURLResponse, http.statusCode == 200, let url = response.url,
      Self.permits(url, product: product), response.expectedContentLength <= limit
    else {
      completionHandler(.cancel)
      return
    }
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard data.count <= limit - received.count else {
      dataTask.cancel()
      return
    }
    received.append(data)
    if received.count - reported >= 262144 || received.count == limit {
      reported = received.count
      progress(reported)
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let result = continuation
    continuation = nil
    guard error == nil, !received.isEmpty, (task.response as? HTTPURLResponse)?.statusCode == 200
    else {
      result?.resume(throwing: UpdateFailure.network)
      return
    }
    result?.resume(returning: received)
  }
}
