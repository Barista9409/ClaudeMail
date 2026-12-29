import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// 同じ Mac の中だけで待ち受ける窓口。フォルダもソケットも本人しか使えない。
public final class BridgeServer {
    public let token: String
    private let socketPath: String
    private let tokenPath: String
    private let handler: (Data) -> Data
    private var listener: Int32 = -1
    private static let maxRequest = 1 << 20

    public init(directory: URL, handler: @escaping (_ request: Data, _ token: String) -> Data) throws {
        let token = UUID().uuidString + UUID().uuidString
        self.token = token
        self.handler = { handler($0, token) }
        socketPath = directory.appendingPathComponent("bridge.sock").path
        tokenPath = directory.appendingPathComponent("bridge-token").path

        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try? files.removeItem(atPath: tokenPath)
        guard files.createFile(atPath: tokenPath, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw BridgeError("接続用のファイルを作れませんでした。")
        }
        try listen()
    }

    public func stop() {
        guard listener >= 0 else { return }
        close(listener)
        listener = -1
        unlink(socketPath)
        unlink(tokenPath)
    }

    private func listen() throws {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socketPath.utf8)
        guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { throw BridgeError("保存場所の名前が長すぎます。") }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }

        #if canImport(Darwin)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { throw BridgeError("窓口を開けませんでした。") }
        unlink(socketPath)
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) }
        }
        chmod(socketPath, 0o600)
        guard bound == 0, systemListen(fd, 8) == 0 else {
            close(fd)
            throw BridgeError("窓口を開けませんでした。")
        }
        listener = fd
        let thread = Thread { [weak self] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 {
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    return
                }
                guard let self else { close(client); return }
                self.serve(client)
            }
        }
        thread.name = "ClaudeMail bridge"
        thread.start()
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, size)
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, size)
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let flags: Int32 = 0
        #else
        let flags = Int32(MSG_NOSIGNAL)
        #endif

        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while !request.contains(0x0A) {
            let count = recv(client, &buffer, buffer.count, 0)
            if count <= 0 || request.count + count > Self.maxRequest { return }
            request.append(contentsOf: buffer[0..<count])
        }
        var reply = handler(request.prefix { $0 != 0x0A })
        reply.append(0x0A)
        reply.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = send(client, bytes.baseAddress! + sent, bytes.count - sent, flags)
                if count <= 0 { return }
                sent += count
            }
        }
    }
}

private func systemListen(_ fd: Int32, _ backlog: Int32) -> Int32 {
    #if canImport(Darwin)
    return Darwin.listen(fd, backlog)
    #else
    return Glibc.listen(fd, backlog)
    #endif
}
