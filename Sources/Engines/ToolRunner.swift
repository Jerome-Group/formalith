import Foundation

struct ToolCommand: Sendable {
    let executable: URL
    let arguments: [String]
    let directory: URL
    let environment: [String: String]
    let limits: RunLimits
}

protocol ToolExchange: Sendable {
    mutating func receive(_ bytes: Data)
    mutating func takeInput() -> Data
    var inputClosed: Bool { get }
}

extension ToolExchange {
    mutating func receive(_ bytes: Data) {}
    mutating func takeInput() -> Data { Data() }
    var inputClosed: Bool { true }
}

private struct NoInput: ToolExchange {}

#if os(macOS)
import Darwin

private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() { lock.withLock { cancelled = true } }
    var isCancelled: Bool { lock.withLock { cancelled } }
}

private struct DescriptorPipe {
    var read: Int32
    var write: Int32

    init() throws {
        var descriptors: [Int32] = [0, 0]
        guard pipe(&descriptors) == 0 else {
            throw processError("open a process pipe", errno)
        }
        read = descriptors[0]
        write = descriptors[1]
        _ = fcntl(read, F_SETFD, FD_CLOEXEC)
        _ = fcntl(write, F_SETFD, FD_CLOEXEC)
    }
}

private func closeDescriptor(_ fd: inout Int32) {
    if fd >= 0 {
        _ = close(fd)
        fd = -1
    }
}

private func processError(_ action: String, _ code: Int32) -> EngineError {
    .launch("Could not \(action): \(String(cString: strerror(code))).")
}

private func checkPOSIX(_ code: Int32, _ action: String) throws {
    if code != 0 { throw processError(action, code) }
}

private func spawn(
    _ command: ToolCommand,
    stdin: Int32,
    stdout: Int32,
    stderr: Int32
) throws -> pid_t {
    var actions: posix_spawn_file_actions_t?
    var attributes: posix_spawnattr_t?
    try checkPOSIX(posix_spawn_file_actions_init(&actions), "prepare process streams")
    defer { posix_spawn_file_actions_destroy(&actions) }
    try checkPOSIX(posix_spawnattr_init(&attributes), "prepare the tool process")
    defer { posix_spawnattr_destroy(&attributes) }
    for (source, destination) in [(stdin, STDIN_FILENO), (stdout, STDOUT_FILENO), (stderr, STDERR_FILENO)] {
        try checkPOSIX(posix_spawn_file_actions_adddup2(&actions, source, destination), "connect process streams")
    }
    let changeDirectory: Int32
    #if compiler(>=6.2)
    if #available(macOS 26.0, *) {
        changeDirectory = posix_spawn_file_actions_addchdir(&actions, command.directory.path)
    } else {
        changeDirectory = posix_spawn_file_actions_addchdir_np(&actions, command.directory.path)
    }
    #else
    changeDirectory = posix_spawn_file_actions_addchdir_np(&actions, command.directory.path)
    #endif
    try checkPOSIX(changeDirectory, "select working directory \(command.directory.path)")
    try checkPOSIX(posix_spawnattr_setpgroup(&attributes, 0), "isolate tool process group")
    var signalMask = sigset_t()
    sigemptyset(&signalMask)
    try checkPOSIX(posix_spawnattr_setsigmask(&attributes, &signalMask), "unblock process signals")
    var defaults = sigset_t()
    sigemptyset(&defaults)
    for signal in [SIGINT, SIGTERM, SIGPIPE, SIGHUP] { sigaddset(&defaults, signal) }
    try checkPOSIX(posix_spawnattr_setsigdefault(&attributes, &defaults), "set default process signals")
    let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK
        | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT
    try checkPOSIX(posix_spawnattr_setflags(&attributes, Int16(truncatingIfNeeded: flags)), "configure tool process")
    var argv = ([command.executable.path] + command.arguments).map { strdup($0) }
    var envp = command.environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") }
    defer {
        argv.forEach { free($0) }
        envp.forEach { free($0) }
    }
    guard argv.allSatisfy({ $0 != nil }), envp.allSatisfy({ $0 != nil }) else {
        throw processError("allocate process arguments", ENOMEM)
    }
    argv.append(nil)
    envp.append(nil)
    var pid: pid_t = 0
    try checkPOSIX(
        posix_spawn(&pid, command.executable.path, &actions, &attributes, &argv, &envp),
        "launch \(command.executable.lastPathComponent)"
    )
    return pid
}


private struct ProcessIdentity: Equatable {
    let seconds: UInt64
    let microseconds: UInt64
    let group: pid_t

    init?(_ pid: pid_t) {
        var info = proc_bsdinfo()
        let size = MemoryLayout<proc_bsdinfo>.size
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(size)) == size else { return nil }
        seconds = info.pbi_start_tvsec
        microseconds = info.pbi_start_tvusec
        group = pid_t(info.pbi_pgid)
    }
}

private struct ProcessFamily {
    let leader: pid_t
    private var detached: [pid_t: ProcessIdentity] = [:]

    init(leader: pid_t) { self.leader = leader }

    mutating func observe() {
        // Jupyter kernels create a separate session. Track its descendants while the driver is still alive.
        detached = detached.filter { ProcessIdentity($0.key) == $0.value }
        var queue = [leader] + Array(detached.keys)
        var visited: Set<pid_t> = []
        var pids = [pid_t](repeating: 0, count: 256)
        while let pid = queue.popLast(), visited.count < 2048 {
            guard visited.insert(pid).inserted else { continue }
            let capacity = Int32(pids.count * MemoryLayout<pid_t>.stride)
            let count = proc_listchildpids(pid, &pids, capacity)
            guard count > 0 else { continue }
            for child in pids.prefix(Int(count)) where child > 0 {
                queue.append(child)
                if let identity = ProcessIdentity(child), identity.group != leader { detached[child] = identity }
            }
        }
    }

    func terminate(_ signal: Int32) {
        _ = kill(-leader, signal)
        for (pid, recorded) in detached where ProcessIdentity(pid) == recorded {
            _ = kill(pid, signal)
        }
    }
}

private func execute<Exchange: ToolExchange>(
    _ command: ToolCommand,
    cancellation: CancellationFlag,
    exchange: inout Exchange
) throws -> ToolRun {
    var input = try DescriptorPipe()
    defer {
        closeDescriptor(&input.read)
        closeDescriptor(&input.write)
    }
    var output = try DescriptorPipe()
    defer {
        closeDescriptor(&output.read)
        closeDescriptor(&output.write)
    }
    var errors = try DescriptorPipe()
    defer {
        closeDescriptor(&errors.read)
        closeDescriptor(&errors.write)
    }

    let startedAt = Date()
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(command.limits.timeout)
    var stdout = Data()
    var stderr = Data()

    func receipt(_ outcome: RunOutcome) -> ToolRun {
        ToolRun(
            executable: command.executable, arguments: command.arguments,
            workingDirectory: command.directory, effectivePATH: command.environment["PATH"] ?? "",
            startedAt: startedAt, finishedAt: Date(), outcome: outcome, stdout: stdout, stderr: stderr
        )
    }

    guard !cancellation.isCancelled else { return receipt(.cancelled) }
    let pid = try spawn(command, stdin: input.read, stdout: output.write, stderr: errors.write)
    closeDescriptor(&input.read)
    closeDescriptor(&output.write)
    closeDescriptor(&errors.write)
    for fd in [input.write, output.read, errors.read] {
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
    }
    _ = fcntl(input.write, F_SETNOSIGPIPE, 1)
    if exchange.inputClosed { closeDescriptor(&input.write) }

    var family = ProcessFamily(leader: pid)
    var nextFamilyScan = clock.now
    var pending = Data()
    var terminal: RunOutcome?
    var forced: RunOutcome?
    var forceAt: ContinuousClock.Instant?
    var finishDrainingAt: ContinuousClock.Instant?
    var buffer = [UInt8](repeating: 0, count: 16 * 1024)

    while true {
        if terminal == nil, clock.now >= nextFamilyScan {
            family.observe()
            nextFamilyScan = clock.now + .milliseconds(50)
        }
        if forced == nil, terminal == nil {
            if cancellation.isCancelled {
                forced = .cancelled
            } else if clock.now >= deadline {
                forced = .timedOut
            }
        }
        if forced != nil, forceAt == nil {
            family.observe()
            family.terminate(SIGTERM)
            forceAt = clock.now + .milliseconds(200)
            closeDescriptor(&input.write)
        }
        if let forceAt, clock.now >= forceAt, terminal == nil {
            family.terminate(SIGKILL)
        }

        if terminal == nil {
            var status: Int32 = 0
            let waited = waitpid(pid, &status, WNOHANG)
            if waited == pid {
                let signal = status & 0x7f
                terminal = signal == 0 ? .exited((status >> 8) & 0xff) : .signaled(signal)
                family.terminate(SIGKILL)
                closeDescriptor(&input.write)
                finishDrainingAt = clock.now + .milliseconds(250)
            } else if waited < 0, errno != EINTR {
                family.terminate(SIGKILL)
                throw processError("collect tool exit status", errno)
            }
        }

        if input.write >= 0 {
            pending.append(exchange.takeInput())
            if !pending.isEmpty {
                let amount = pending.withUnsafeBytes { write(input.write, $0.baseAddress, $0.count) }
                if amount > 0 {
                    pending.removeFirst(amount)
                } else if amount < 0, errno != EAGAIN, errno != EINTR {
                    closeDescriptor(&input.write)
                }
            }
            if pending.isEmpty, exchange.inputClosed { closeDescriptor(&input.write) }
        }

        func drain(_ fd: inout Int32, into capture: inout Data, informsExchange: Bool) {
            guard fd >= 0 else { return }
            let amount = Darwin.read(fd, &buffer, buffer.count)
            if amount > 0 {
                let retained = min(amount, command.limits.maximumOutputBytes - capture.count)
                if retained > 0 {
                    let bytes = Data(buffer.prefix(retained))
                    capture.append(bytes)
                    if informsExchange { exchange.receive(bytes) }
                }
                if retained < amount, forced == nil { forced = .outputLimit }
            } else if amount == 0 || (errno != EAGAIN && errno != EINTR) {
                closeDescriptor(&fd)
            }
        }

        drain(&output.read, into: &stdout, informsExchange: true)
        drain(&errors.read, into: &stderr, informsExchange: false)
        if let terminal, let finishDrainingAt,
           (output.read < 0 && errors.read < 0) || clock.now >= finishDrainingAt {
            return receipt(forced ?? terminal)
        }

        var fds = [
            pollfd(fd: output.read, events: Int16(POLLIN), revents: 0),
            pollfd(fd: errors.read, events: Int16(POLLIN), revents: 0),
            pollfd(fd: pending.isEmpty ? -1 : input.write, events: Int16(POLLOUT), revents: 0),
        ]
        _ = poll(&fds, nfds_t(fds.count), 20)
    }
}
#endif

func runTool(_ command: ToolCommand) async throws -> ToolRun {
    try await runTool(command, exchange: NoInput()).0
}

func runTool<Exchange: ToolExchange>(
    _ command: ToolCommand, exchange initial: Exchange
) async throws -> (ToolRun, Exchange) {
    let limits = command.limits
    guard limits.timeout.isFinite, limits.timeout > 0, limits.timeout <= 86_400,
          (1...64 * 1024 * 1024).contains(limits.maximumOutputBytes),
          (1...256 * 1024 * 1024).contains(limits.maximumArtifactBytes) else {
        throw EngineError.invalidInput("Run limits must be positive and at most 24 hours, 64 MiB per stream, and 256 MiB per artifact.")
    }
    #if os(macOS)
    let cancellation = CancellationFlag()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    var exchange = initial
                    let run = try execute(command, cancellation: cancellation, exchange: &exchange)
                    return (run, exchange)
                })
            }
        }
    } onCancel: {
        cancellation.cancel()
    }
    #else
    throw EngineError.unsupportedPlatform
    #endif
}

extension ToolEnvironment {
    func run(
        _ executable: URL,
        _ arguments: [String],
        at directory: URL,
        limits: RunLimits,
        variables overrides: [String: String] = [:]
    ) async throws -> ToolRun {
        try await runTool(ToolCommand(executable: executable, arguments: arguments, directory: directory,
                                      environment: variables.merging(overrides) { _, override in override }, limits: limits))
    }
}
