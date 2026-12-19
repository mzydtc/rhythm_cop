import Foundation
import CryptoKit
import Darwin

let fm = FileManager.default
let job = URL(fileURLWithPath: fm.currentDirectoryPath)
let args = CommandLine.arguments
enum Failure: String, Error { case package, signature, location, busy, cancelled, restart }
func require(_ condition: Bool, _ error: Failure = .package) throws {
    if !condition { throw error }
}

func digest(_ url: URL) throws -> Data {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var hash = SHA256()
    while let chunk = try file.read(upToCount: 1048576), !chunk.isEmpty { hash.update(data: chunk) }
    return Data(hash.finalize())
}

// Bind every regular file, executable bit and symlink, including both Mach-O slices.
func inventory(_ app: URL) throws -> Data {
    var hash = SHA256()
    for name in try fm.subpathsOfDirectory(atPath: app.path).sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
        let url = app.appendingPathComponent(name)
        let attributes = try fm.attributesOfItem(atPath: url.path)
        let type = attributes[.type] as? FileAttributeType
        if type == .typeDirectory { continue }
        hash.update(data: Data((name + "\0").utf8))
        if type == .typeSymbolicLink {
            let link = try fm.destinationOfSymbolicLink(atPath: url.path)
            try require(!link.hasPrefix("/") && url.resolvingSymlinksInPath().path.hasPrefix(app.path + "/"))
            hash.update(data: Data(("link\0" + link + "\0").utf8))
        } else {
            try require(type == .typeRegular)
            hash.update(data: Data([fm.isExecutableFile(atPath: url.path) ? 1 : 0]))
            hash.update(data: try digest(url))
        }
    }
    return Data(hash.finalize())
}

#if SIGNER
umask(0o077)
let keyFile = fm.homeDirectoryForCurrentUser.appendingPathComponent(".beatpeck-signing/mac-update.key")
try fm.createDirectory(at: keyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
if args.count == 2 && args[1] == "init" && !fm.fileExists(atPath: keyFile.path) {
    try Curve25519.Signing.PrivateKey().rawRepresentation.write(to: keyFile, options: .withoutOverwriting)
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: keyFile))
if args.count == 2 && args[1] == "init" {
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
    try require(args.count == 3)
    let app = URL(fileURLWithPath: args[1])
    let pub = try Data(contentsOf: app.appendingPathComponent("Contents/Resources/UpdateKey"))
    try require(pub == key.publicKey.rawRepresentation, .signature)
    try key.signature(for: inventory(app)).write(to: URL(fileURLWithPath: args[2]))
}
#else
func run(_ path: String, _ arguments: [String]) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    try p.run()
    p.waitUntilExit()
    try require(p.terminationStatus == 0)
}
func marker(_ name: String) -> URL { job.appendingPathComponent(name) }
func exists(_ name: String) -> Bool { fm.fileExists(atPath: marker(name).path) }
func mark(_ name: String, _ value: String = "") throws {
    try Data(value.utf8).write(to: marker(name), options: .atomic)
}
func validate(_ app: URL, _ version: String, _ key: Data, _ signature: Data) throws {
    let pub = try Curve25519.Signing.PublicKey(rawRepresentation: key)
    try require(pub.isValidSignature(signature, for: try inventory(app)), .signature)
    try require(try Data(contentsOf: app.appendingPathComponent("Contents/Resources/UpdateKey")) == key, .signature)
    try run("/usr/bin/codesign", ["--verify","--deep","--strict","--all-architectures",app.path])
    let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    try require(info?["CFBundleIdentifier"] as? String == "com.example.beatpeck" &&
                info?["CFBundleShortVersionString"] as? String == version)
    for name in ["MacOS/BeatPeck","Helpers/BeatPeckUpdater","Helpers/ffmpeg","Frameworks/libaudio_core.dylib"] {
        try require(fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/" + name).path))
    }
}

func start(_ app: URL, rollback: Bool) throws -> Bool {
    let child = Process()
    child.executableURL = app.appendingPathComponent("Contents/MacOS/BeatPeck")
    child.currentDirectoryURL = fm.homeDirectoryForCurrentUser
    var env = ProcessInfo.processInfo.environment
    env["BEATPECK_UPDATE_JOB"] = job.lastPathComponent
    env["BEATPECK_ROLLBACK"] = rollback ? "1" : "0"
    child.environment = env
    try child.run()
    for _ in 0..<240 {
        if !child.isRunning { return false }
        if (try? String(contentsOf: marker("started"), encoding: .utf8)) == String(child.processIdentifier) {
            return true
        }
        Thread.sleep(forTimeInterval: 0.25)
    }
    if child.isRunning {
        child.terminate()
        for _ in 0..<20 where child.isRunning { Thread.sleep(forTimeInterval: 0.25) }
        if child.isRunning { kill(child.processIdentifier, SIGKILL) }
        child.waitUntilExit()
    }
    return false
}

func update() throws {
    try require(args.count == 5 && job.lastPathComponent.hasPrefix(".beatpeck-update-"))
    guard let pid = Int32(args[1]), pid > 1 else { throw Failure.package }
    let app = URL(fileURLWithPath: args[0]).resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let parent = app.deletingLastPathComponent()
    let cache = job.deletingLastPathComponent()
    let image = URL(fileURLWithPath: args[4])
    let key = try Data(contentsOf: app.appendingPathComponent("Contents/Resources/UpdateKey"))
    try require(app.pathExtension == "app" && !app.path.contains("/AppTranslocation/") &&
                fm.isWritableFile(atPath: parent.path) && fm.isWritableFile(atPath: app.path), .location)
    let lock = open(cache.appendingPathComponent("install.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    try require(lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0, .busy)
    defer { close(lock) }
    _ = fcntl(lock, F_SETFD, FD_CLOEXEC)
    let stage = parent.appendingPathComponent(".beatpeck-" + UUID().uuidString)
    try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var keepBackup = false
    defer { if !keepBackup { try? fm.removeItem(at: stage) } }
    let next = stage.appendingPathComponent("BeatPeck.app")
    let mount = marker("volume")
    try require(try digest(image).map { String(format:"%02x", $0) }.joined() == args[3])
    do {
        try run("/usr/bin/hdiutil", ["attach","-readonly","-nobrowse","-noautoopen","-mountpoint",mount.path,image.path])
        defer { try? run("/usr/bin/hdiutil", ["detach",mount.path]) }
        let source = mount.appendingPathComponent("BeatPeck.app")
        try require(try source.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false)
        guard let signature = try? Data(contentsOf: mount.appendingPathComponent(".beatpeck.sig")),
              signature.count == 64 else { throw Failure.signature }
        try fm.copyItem(at: source, to: next)
        try validate(next, args[2], key, signature)
    }
    try mark("ready")
    for _ in 0..<900 {
        if exists("cancel") { throw Failure.cancelled }
        if exists("apply") && kill(pid, 0) != 0 && errno == ESRCH { break }
        Thread.sleep(forTimeInterval: 0.2)
    }
    try require(exists("apply") && !exists("cancel") && kill(pid, 0) != 0 && errno == ESRCH, .cancelled)
    func swap() throws {
        try require(renamex_np(next.path, app.path, UInt32(RENAME_SWAP)) == 0, .location)
    }
    do { try swap() } catch {
        _ = try? start(app, rollback: true)
        throw error
    }
    keepBackup = true
    if (try? start(app, rollback: false)) == true {
        keepBackup = false
        try? fm.removeItem(at: image)
        return
    }
    try swap()
    keepBackup = false
    try require(try start(app, rollback: true), .restart)
}
do {
    try update()
} catch {
    try? mark("error", (error as? Failure)?.rawValue ?? "package")
}
try? mark("finished")
#endif
