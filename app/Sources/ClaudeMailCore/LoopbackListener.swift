import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Google のログインから戻ってくる先。127.0.0.1 だけで待ち、1 回受け取ったら閉じる。
public final class LoopbackListener: @unchecked Sendable {
    public let port: UInt16
    private let fd: Int32
    private let lock = NSLock()
    private var cancelled = false

    public init() throws {
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, size) == 0 && listen(fd, 4) == 0 && getsockname(fd, $0, &size) == 0
            }
        }
        self.fd = fd
        port = UInt16(bigEndian: address.sin_port)
        guard ok else { close(fd); throw GoogleError("ログインの準備ができませんでした。") }
    }

    deinit { close(fd) }

    public func cancel() { lock.withLock { cancelled = true } }

    /// `/?code=…` の部分を返す。ほかの要求（favicon など）は読み飛ばす。
    public func wait(seconds: TimeInterval = 300) async throws -> String {
        try await withCheckedThrowingContinuation { done in
            Thread.detachNewThread {
                let limit = Date().addingTimeInterval(seconds)
                while Date() < limit {
                    if self.lock.withLock({ self.cancelled }) { break }
                    var poller = pollfd(fd: self.fd, events: Int16(POLLIN), revents: 0)
                    guard poll(&poller, 1, 300) > 0 else { continue }
                    let client = accept(self.fd, nil, nil)
                    guard client >= 0 else { continue }
                    let path = self.answer(client)
                    if let path, path.contains("state=") { done.resume(returning: path); return }
                }
                done.resume(throwing: GoogleError("ログインが終わりませんでした。もう一度お試しください。"))
            }
        }
    }

    private func answer(_ client: Int32) -> String? {
        defer { close(client) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var buffer = [UInt8](repeating: 0, count: 16_384)
        let count = recv(client, &buffer, buffer.count, 0)
        guard count > 0 else { return nil }
        let line = String(decoding: buffer[0..<count], as: UTF8.self).prefix { $0 != "\r" && $0 != "\n" && $0 != "\r\n" }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else { return nil }
        let html = "<!doctype html><meta charset=utf-8><title>ClaudeMail</title><body style='font:17px sans-serif;text-align:center;padding-top:20vh'>ClaudeMail に戻ってください。このページは閉じて構いません。"
        let reply = Array("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)".utf8)
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = send(client, reply, reply.count, 0)
        #else
        _ = send(client, reply, reply.count, Int32(MSG_NOSIGNAL))
        #endif
        return String(parts[1])
    }
}
