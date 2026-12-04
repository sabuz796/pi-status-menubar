import Foundation

// One JSONL file shared by the app and the pi extension (logFilePath in
// AppPaths; the extension builds the same path itself). Every record is
// {ts, level, source, event, ...fields}. The file rotates to log.jsonl.1 once
// it passes the cap, so at most two files exist on disk.
//
// Events are appended, never read back, so the append path stays a single
// write.
private let logCapBytes = 256 * 1024

func logEvent(level: String, source: String, event: String,
              _ fields: [String: String] = [:], to path: String = logFilePath) {
    let dir = (path as NSString).deletingLastPathComponent
    // The log names sessions, commands and stderr. The app's private state
    // root can vanish while it runs; recreate it closed rather than with the
    // umask default (the dashboard cache path already does this).
    if !FileManager.default.fileExists(atPath: dir) {
        makePrivateDirectory(dir)
    }
    if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
       let size = attrs[.size] as? Int, size > logCapBytes {
        // rename(2) replaces the old .1 in one step. Removing it first lets
        // the other writer delete the generation this one just moved.
        _ = rename(path, path + ".1")
    }
    var record: [String: Any] = [
        "ts": ISO8601DateFormatter().string(from: Date()),
        "level": level,
        "source": source,
        "event": event,
    ]
    for (key, value) in fields { record[key] = value }
    guard var data = try? JSONSerialization.data(withJSONObject: record) else { return }
    data.append(0x0A)
    // O_APPEND makes the offset+write atomic for both writers; FileHandle's
    // seek-then-write could land on a record the extension appended meanwhile.
    let fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
    guard fd >= 0 else {
        try? data.write(to: URL(fileURLWithPath: path))
        return
    }
    data.withUnsafeBytes { raw in
        guard var buffer = raw.baseAddress else { return }
        var remaining = raw.count
        while remaining > 0 {
            let written = write(fd, buffer, remaining)
            if written < 0 {
                if errno == EINTR { continue }
                break
            }
            if written == 0 { break }
            buffer += written
            remaining -= written
        }
    }
    close(fd)
}
