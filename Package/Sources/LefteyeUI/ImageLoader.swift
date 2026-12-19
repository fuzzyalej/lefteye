import Foundation
import Synchronization

public protocol ImageLoader: Sendable {
    func data(from url: URL) async throws -> Data
}

final class WebImageLoader: ImageLoader {
    static let shared = WebImageLoader()
    static let largestFile = 100_000_000
    static let userAgent = "Mozilla/5.0"
    private static let secondsPerRequest: TimeInterval = 30
    private static let secondsPerImage: TimeInterval = 120
    private static let defaultPorts = [80: 443]

    let session: URLSession
    private let largestFile: Int

    init(configuration: URLSessionConfiguration = .ephemeral, largestFile: Int = WebImageLoader.largestFile) {
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = Self.secondsPerRequest
        configuration.timeoutIntervalForResource = Self.secondsPerImage
        configuration.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept-Language": "", "Accept": "image/*"]
        session = URLSession(configuration: configuration)
        self.largestFile = largestFile
    }

    deinit {
        session.invalidateAndCancel()
    }

    static func request(for url: URL) -> URLRequest {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        if parts?.scheme?.lowercased() == "http" {
            parts?.scheme = "https"
            if let port = parts?.port { parts?.port = defaultPorts[port] ?? port }
        }
        var request = URLRequest(url: parts?.url ?? url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("", forHTTPHeaderField: "Accept-Language")
        return request
    }

    func data(from url: URL) async throws -> Data {
        let download = LimitedDownload(limit: largestFile)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: Self.request(for: url))
                download.start(task, continuation)
            }
        } onCancel: {
            download.cancel()
        }
    }
}

private final class LimitedDownload: NSObject, URLSessionDataDelegate, Sendable {
    private struct State {
        var data = Data()
        var task: URLSessionDataTask?
        var continuation: CheckedContinuation<Data, any Error>?
    }

    private let limit: Int
    private let state = Mutex(State())

    init(limit: Int) {
        self.limit = limit
    }

    func start(_ task: URLSessionDataTask, _ continuation: CheckedContinuation<Data, any Error>) {
        state.withLock {
            $0.task = task
            $0.continuation = continuation
        }
        task.delegate = self
        task.resume()
    }

    func cancel() {
        finish(.failure(CancellationError()))
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            finish(.failure(URLError(.badServerResponse)))
            return .cancel
        }
        guard response.expectedContentLength <= Int64(limit) else {
            finish(.failure(URLError(.dataLengthExceedsMaximum)))
            return .cancel
        }
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let isTooLarge = state.withLock { state in
            state.data.append(data)
            return state.data.count > limit
        }
        if isTooLarge { finish(.failure(URLError(.dataLengthExceedsMaximum))) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let data = state.withLock { $0.data }
        finish(error.map { .failure($0) } ?? .success(data))
    }

    private func finish(_ result: Result<Data, any Error>) {
        let (continuation, task) = state.withLock { state in
            defer {
                state.continuation = nil
                state.task = nil
                state.data = Data()
            }
            return (state.continuation, state.task)
        }
        task?.cancel()
        continuation?.resume(with: result)
    }
}
