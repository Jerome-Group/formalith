import Darwin
import Foundation

struct Invocation: Codable, Sendable {
    var version = 1
    var workspace: UUID
    var root: String
    var operation: UUID
    var arguments: [String]
    var cwd: String
    var instance: UUID?
    var command: String { arguments.first ?? "help" }
    var replySeconds: Int { command == "ask" ? HostWork.answerSeconds + 60 : 660 }

    init(library: Library, operation: UUID = UUID(), arguments: [String], instance: UUID? = nil) {
        workspace = library.id
        root = library.root.path
        self.operation = operation
        self.arguments = arguments
        cwd = FileManager.default.currentDirectoryPath
        self.instance = instance
    }
}

struct Reply: Codable, Sendable {
    var code: Int32
    var data: Data

    static func success<T: Encodable>(_ output: T) throws -> Reply {
        try Reply(code: 0, data: Codec.encode(output, pretty: true))
    }

    static func failure(_ error: Error, operation: UUID? = nil) -> Reply {
        var fields = ["error": error.localizedDescription]
        if let operation { fields["operation"] = operation.uuidString }
        return Reply(code: 1, data: (try? Codec.encode(fields)) ?? Data())
    }
}

private final class LocalSocket: @unchecked Sendable {
    let fd: Int32
    init(_ socket: Int32 = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)) throws {
        guard socket >= 0 else { throw Writer.systemError() }
        fd = socket
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        timeout(15)
    }

    deinit { Darwin.close(fd) }

    func timeout(_ seconds: Int) {
        var interval = timeval(tv_sec: seconds, tv_usec: 0)
        for key in [SO_RCVTIMEO, SO_SNDTIMEO] {
            setsockopt(fd, SOL_SOCKET, key, &interval, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    func address(_ path: String, listen: Bool) throws {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let chars = path.utf8CString
        guard chars.count <= MemoryLayout.size(ofValue: addr.sun_path) else { throw Problem.message("Local socket name too long.") }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: chars.map(UInt8.init(bitPattern:))) }
        let size = socklen_t(addr.sun_len)
        let status = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                listen ? Darwin.bind(fd, $0, size) : Darwin.connect(fd, $0, size)
            }
        }
        if status != 0 { throw Writer.systemError() }
        if listen {
            guard Darwin.listen(fd, 16) == 0 else { throw Writer.systemError() }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        } else { try checkOwner() }
    }

    func checkOwner() throws {
        var user: uid_t = 0
        var group: gid_t = 0
        guard getpeereid(fd, &user, &group) == 0, user == geteuid() else {
            throw Problem.message("The local writer belongs to another account.")
        }
    }

    func send<T: Encodable>(_ value: T) throws {
        let data = try Codec.encode(value)
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let amount = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if amount < 0 && errno == EINTR { continue }
                guard amount > 0 else { throw Writer.systemError() }
                offset += amount
            }
        }
        Darwin.shutdown(fd, SHUT_WR)
    }

    func receive<T: Decodable>(_ type: T.Type, limit: Int) throws -> T {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 32768)
        while true {
            let amount = Darwin.read(fd, &buffer, buffer.count)
            if amount == 0 { break }
            if amount < 0 && errno == EINTR { continue }
            guard amount > 0 else { throw Writer.systemError() }
            guard data.count + amount <= limit else { throw Problem.message("Writer message exceeds the size limit.") }
            data.append(buffer, count: amount)
        }
        return try Codec.decode(type, data)
    }
}

final class Writer: @unchecked Sendable {
    let instance = UUID()
    private let fd: Int32
    private let path: String
    private let library: Library
    private var listener: DispatchSourceRead?

    static func systemError() -> Problem { .message("Local writer: " + String(cString: strerror(errno))) }

    private static func location(_ library: Library, create: Bool) throws -> String {
        let dir = "/private/tmp/formalith-\(geteuid())"
        if create, mkdir(dir, 0o700) != 0 && errno != EEXIST { throw systemError() }
        var info = stat()
        guard lstat(dir, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFDIR,
              info.st_mode & 0o077 == 0 else { throw Problem.message("The private writer directory is unavailable.") }
        return dir + "/" + String((library.root.path + library.id.uuidString).utf8Data.digest.prefix(48))
    }

    init?(library: Library) throws {
        self.library = library
        path = try Self.location(library, create: true)
        let descriptor = open(path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw Self.systemError() }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            Darwin.close(descriptor)
            if code == EWOULDBLOCK { return nil }
            throw Problem.message("Failed to take the workspace lock.")
        }
        fd = descriptor
        unlink(path + ".sock")
    }

    func serve(_ handle: @escaping @Sendable (Invocation) async -> Reply) throws {
        let socket = try LocalSocket()
        try socket.address(path + ".sock", listen: true)
        let source = DispatchSource.makeReadSource(fileDescriptor: socket.fd, queue: DispatchQueue(label: "org.jeromegroup.formalith.writer"))
        let workspace = library.id, root = library.root.path, instance = self.instance
        source.setEventHandler {
            while let connection = try? LocalSocket(accept(socket.fd, nil, nil)) {
                _ = fcntl(connection.fd, F_SETFL, 0)
                Task.detached {
                    do {
                        try connection.checkOwner()
                        let request = try connection.receive(Invocation.self, limit: 8 << 20)
                        guard request.version == 1, request.workspace == workspace, request.root == root,
                              request.instance == nil || request.instance == instance else {
                            throw Problem.message("Workspace, owner instance or protocol changed.")
                        }
                        try connection.send(await handle(request))
                    } catch { try? connection.send(Reply.failure(error)) }
                }
            }
        }
        listener = source
        source.resume()
    }

    static func forward(_ request: Invocation, to library: Library) throws -> Reply {
        let path = try location(library, create: false)
        let connection = try LocalSocket()
        do { try connection.address(path + ".sock", listen: false) }
        catch { throw Problem.message("The workspace writer is busy or opening. Retry when it is ready.") }
        try connection.send(request)
        connection.timeout(request.replySeconds)
        do { return try connection.receive(Reply.self, limit: 64 << 20) }
        catch { throw Problem.message("Writer reply unavailable. Check operation \(request.operation) before retrying.") }
    }

    deinit {
        listener?.cancel()
        unlink(path + ".sock")
        Darwin.close(fd)
    }
}
