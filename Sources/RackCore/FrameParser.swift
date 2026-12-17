import Foundation

/// Turns one collector frame (as produced by `FrameSplitter`) into raw counters.
/// Parsing is forgiving on purpose: hosts differ, and one odd line must not cost the whole sample.
public enum FrameParser {
    /// nil only if there is no valid "@@begin <epoch>" line. Unknown sections ignored. Bad lines skipped.
    public static func parse(_ frame: String) -> Snapshot? {
        var timestamp: Date?
        var sections: [String: [Substring]] = [:]
        var current: String?

        for rawLine in frame.split(omittingEmptySubsequences: true, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            if rawLine.hasPrefix("@@") {
                let parts = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
                let name = String(parts.first?.dropFirst(2) ?? "")
                if name == "begin" {
                    if timestamp == nil, parts.count >= 2, let epoch = Double(parts[1]), epoch.isFinite {
                        timestamp = Date(timeIntervalSince1970: epoch)
                    }
                    current = nil
                } else if name == "end" {
                    current = nil
                } else {
                    current = name
                    // Registering the key matters: an empty section means "zero rows", not "absent".
                    if sections[name] == nil { sections[name] = [] }
                }
                continue
            }
            if let current { sections[current, default: []].append(rawLine) }
        }

        guard let timestamp else { return nil }
        var snap = Snapshot(timestamp: timestamp)
        if let lines = sections["host"] { snap.host = parseHost(lines) }
        if let lines = sections["stat"] { snap.cpu = lines.lazy.compactMap(parseCPU).first }
        if let lines = sections["mem"] { snap.mem = parseMem(lines) }
        if let lines = sections["load"] { snap.load = lines.lazy.compactMap(parseLoad).first }
        snap.net = (sections["net"] ?? []).compactMap(parseNet)
        snap.diskIO = (sections["diskio"] ?? []).compactMap(parseDiskIO)
        snap.filesystems = (sections["df"] ?? []).compactMap(parseDF)
        snap.gpus = (sections["gpu"] ?? []).compactMap(parseGPU)
        snap.runners = parseRunners(sections["runner"] ?? [])
        if let lines = sections["docker"] { snap.containers = parseContainers(lines, stats: sections["dockerstats"] ?? []) }
        if let lines = sections["units"] { snap.failedUnits = lines.compactMap(parseUnit) }
        if let lines = sections["ci"] { snap.ci = parseCI(lines) }
        if let lines = sections["dispatch"] { snap.dispatch = parseDispatch(lines) }
        if let lines = sections["gpuproc"] { snap.gpuProcesses = lines.compactMap(parseGPUProcess) }
        if let lines = sections["topmem"] { snap.topMemory = lines.compactMap(parseTopProcess) }
        return snap
    }

    // MARK: - Sections

    static func fields(_ line: Substring) -> [Substring] {
        line.split(whereSeparator: { $0 == " " || $0 == "\t" })
    }

    static func parseHost(_ lines: [Substring]) -> HostInfo? {
        guard lines.count >= 2 else { return nil }
        let uname = fields(lines[0])
        guard uname.count >= 4,
              let coreField = fields(lines[1]).first, let cores = Int(coreField), cores > 0 else { return nil }
        var uptime: TimeInterval = 0
        if lines.count >= 3, let first = fields(lines[2]).first, let value = Double(first), value.isFinite, value >= 0 {
            uptime = value
        }
        return HostInfo(kernel: "\(uname[0]) \(uname[2])", hostname: String(uname[1]), arch: String(uname[3]),
                        cores: cores, uptime: uptime)
    }

    static func parseCPU(_ line: Substring) -> CPUCounters? {
        let f = fields(line)
        guard f.first == "cpu" else { return nil }
        var values: [UInt64] = []
        for token in f.dropFirst().prefix(8) {
            guard let v = UInt64(token) else { return nil }
            values.append(v)
        }
        // Old kernels stop before iowait/steal; four fields is the minimum /proc/stat ever had.
        guard values.count >= 4 else { return nil }
        while values.count < 8 { values.append(0) }
        return CPUCounters(user: values[0], nice: values[1], system: values[2], idle: values[3],
                           iowait: values[4], irq: values[5], softirq: values[6], steal: values[7])
    }

    static func parseMem(_ lines: [Substring]) -> MemInfo? {
        var kv: [String: UInt64] = [:]
        for line in lines {
            let f = fields(line)
            guard f.count >= 2, f[0].hasSuffix(":"), let v = UInt64(f[1]) else { continue }
            kv[String(f[0].dropLast())] = v
        }
        guard let total = kv["MemTotal"], let available = kv["MemAvailable"] else { return nil }
        return MemInfo(totalKB: total, availableKB: available,
                       swapTotalKB: kv["SwapTotal"] ?? 0, swapFreeKB: kv["SwapFree"] ?? 0,
                       buffersKB: kv["Buffers"], cachedKB: kv["Cached"],
                       sReclaimableKB: kv["SReclaimable"], shmemKB: kv["Shmem"])
    }

    static func parseLoad(_ line: Substring) -> LoadAvg? {
        let f = fields(line)
        guard f.count >= 3, let a = Double(f[0]), let b = Double(f[1]), let c = Double(f[2]),
              a.isFinite, b.isFinite, c.isFinite else { return nil }
        return LoadAvg(one: a, five: b, fifteen: c)
    }

    static func parseNet(_ line: Substring) -> NetCounters? {
        // The kernel pads names to 6 columns, so long names end up glued to the first number: "eth0:123".
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let name = line[..<colon].trimmingCharacters(in: .whitespaces)
        let numbers = fields(line[line.index(after: colon)...])
        guard !name.isEmpty, numbers.count >= 9, let rx = UInt64(numbers[0]), let tx = UInt64(numbers[8]) else { return nil }
        return NetCounters(interface: name, rxBytes: rx, txBytes: tx)
    }

    static func parseDiskIO(_ line: Substring) -> DiskIOCounters? {
        let f = fields(line)
        guard f.count >= 3, let r = UInt64(f[1]), let w = UInt64(f[2]) else { return nil }
        return DiskIOCounters(device: String(f[0]), sectorsRead: r, sectorsWritten: w)
    }

    static func parseDF(_ line: Substring) -> Filesystem? {
        let f = fields(line)
        guard f.count >= 6, let size = UInt64(f[1]), let used = UInt64(f[2]), let avail = UInt64(f[3]),
              f[4].hasSuffix("%") else { return nil }
        // Mount points may contain spaces, so take the raw remainder after the 5th field rather than f[5].
        var rest = line[...]
        for _ in 0..<5 {
            rest = rest.drop(while: { $0 == " " || $0 == "\t" })
            rest = rest.drop(while: { $0 != " " && $0 != "\t" })
        }
        let mount = rest.trimmingCharacters(in: .whitespaces)
        guard !mount.isEmpty else { return nil }
        return Filesystem(device: String(f[0]), mount: mount, sizeKB: size, usedKB: used, availableKB: avail)
    }

    static func parseGPU(_ line: Substring) -> GPUStat? {
        let f = line.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard f.count >= 2, let index = Int(f[0]), !f[1].isEmpty else { return nil }
        func value(_ i: Int) -> Double? {
            guard i < f.count, let v = Double(f[i]), v.isFinite else { return nil }
            return v
        }
        // Columns 7+ (power.limit, fan.speed, uuid) only come from newer collectors.
        let uuid = f.count > 9 && f[9].hasPrefix("GPU-") ? f[9] : nil
        return GPUStat(index: index, name: f[1], utilization: value(2), memoryUsedMB: value(3),
                       memoryTotalMB: value(4), temperatureC: value(5), powerW: value(6),
                       powerLimitW: value(7), fanPercent: value(8), uuid: uuid)
    }

    /// "GPU-uuid, pid, process_name, used_memory". Old drivers print "[N/A]" for every field
    /// but the uuid; those rows say nothing and are dropped.
    static func parseGPUProcess(_ line: Substring) -> GPUProcess? {
        let f = line.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard f.count >= 4, let pid = Int(f[1]), pid > 0 else { return nil }
        // A process name may itself contain commas; the memory is always the last column.
        let name = f[2..<(f.count - 1)].joined(separator: ", ")
        let used = Double(f[f.count - 1]).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        return GPUProcess(gpuUUID: f[0], pid: pid, name: name, usedMemoryMB: used)
    }

    /// "rss pid comm"; comm can contain spaces ("tmux: server").
    static func parseTopProcess(_ line: Substring) -> TopProcess? {
        let f = fields(line)
        guard f.count >= 3, let rss = UInt64(f[0]), let second = Int(f[1]) else { return nil }
        // Grouped "rss count pid name"; plain "rss pid name" from older collectors.
        let grouped = f.count >= 4 && Int(f[2]) != nil
        let pid = grouped ? Int(f[2])! : second
        let count = grouped ? second : 1
        guard pid > 0, count > 0 else { return nil }
        var rest = line[...]
        for _ in 0..<(grouped ? 3 : 2) {
            rest = rest.drop(while: { $0 == " " || $0 == "\t" })
            rest = rest.drop(while: { $0 != " " && $0 != "\t" })
        }
        let name = rest.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return TopProcess(pid: pid, name: name, rssKB: rss, count: count)
    }

    static func parseRunners(_ lines: [Substring]) -> [RunnerStatus] {
        struct Entry { var name: String; var listener: TimeInterval?; var worker: TimeInterval? }
        var order: [String] = []
        var entries: [String: Entry] = [:]
        for line in lines {
            let f = fields(line)
            guard f.count >= 2, let etimes = Double(f[0]), etimes.isFinite else { continue }
            let components = f[1].split(separator: "/")
            // Listener runs from bin/, but the Worker runs from a versioned bin.X.Y.Z/ after a
            // self-update, so the runner directory is whatever sits above any bin* component.
            guard components.count >= 3, let exe = components.last, exe.hasPrefix("Runner."),
                  components[components.count - 2].hasPrefix("bin") else { continue }
            let dirComponents = components.dropLast(2)
            guard let name = dirComponents.last else { continue }
            let key = dirComponents.joined(separator: "/")
            if entries[key] == nil {
                order.append(key)
                entries[key] = Entry(name: String(name))
            }
            if exe == "Runner.Listener" {
                entries[key]?.listener = etimes
            } else if exe == "Runner.Worker" {
                entries[key]?.worker = etimes
            }
        }
        return order.compactMap { key in
            guard let e = entries[key] else { return nil }
            return RunnerStatus(name: e.name, busy: e.worker != nil, uptime: e.listener ?? e.worker ?? 0)
        }
    }

    static func parseContainers(_ lines: [Substring], stats: [Substring]) -> [Container] {
        struct Stat { var cpu: Double?; var mem: Double?; var memPercent: Double? }
        var byID: [String: Stat] = [:]
        for line in stats {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count >= 4 else { continue }
            let id = f[0].trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty else { continue }
            let used = f[2].split(separator: "/").first.flatMap { parseByteSize(String($0)) }
            byID[id] = Stat(cpu: parsePercent(f[1]), mem: used, memPercent: parsePercent(f[3]))
        }
        return lines.compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count >= 4 else { return nil }
            let id = f[0].trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty else { return nil }
            let status = f[3...].joined(separator: "\t")
            var c = Container(id: id, name: String(f[1]), state: String(f[2]), status: status)
            if let s = byID[id] {
                c.cpuPercent = s.cpu; c.memUsedBytes = s.mem; c.memPercent = s.memPercent
            }
            return c
        }
    }

    static func parseUnit(_ line: Substring) -> FailedUnit? {
        var f = fields(line)
        // Without --plain (or on some versions) systemctl prefixes a status bullet.
        if let first = f.first, first == "●" || first == "*" { f.removeFirst() }
        guard f.count >= 4 else { return nil }
        let unit = String(f[0])
        // Description keeps its own spacing: take the remainder after the 4th field.
        var rest = line[...]
        if let range = rest.range(of: unit) { rest = rest[range.upperBound...] }
        for _ in 0..<3 {
            rest = rest.drop(while: { $0 == " " || $0 == "\t" })
            rest = rest.drop(while: { $0 != " " && $0 != "\t" })
        }
        return FailedUnit(unit: unescapeUnitName(unit), description: rest.trimmingCharacters(in: .whitespaces))
    }

    /// systemd escapes bytes in unit names as `\xNN` (`mnt-Old\x2dDisk.mount`). Decode them so
    /// alerts read like the mount path; invalid sequences are kept as they are.
    static func unescapeUnitName(_ name: String) -> String {
        guard name.contains("\\x") else { return name }
        var bytes: [UInt8] = []
        let u = Array(name.utf8)
        var i = 0
        while i < u.count {
            if u[i] == UInt8(ascii: "\\"), i + 3 < u.count, u[i + 1] == UInt8(ascii: "x"),
               let v = UInt8(String(decoding: u[(i + 2)...(i + 3)], as: UTF8.self), radix: 16) {
                bytes.append(v); i += 4
            } else {
                bytes.append(u[i]); i += 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: - Values

    static func parsePercent(_ s: Substring) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces)
        let body = t.hasSuffix("%") ? String(t.dropLast()) : t
        guard let v = Double(body), v.isFinite else { return nil }
        return v
    }

    /// docker mixes binary (MiB) and decimal (kB, MB) units in the same output, so both are honoured.
    static func parseByteSize(_ text: String) -> Double? {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard let split = s.firstIndex(where: { !($0.isNumber || $0 == ".") }) else {
            return Double(s).flatMap { $0.isFinite ? $0 : nil }
        }
        guard let number = Double(s[..<split]), number.isFinite else { return nil }
        let unit = s[split...].trimmingCharacters(in: .whitespaces)
        let multipliers: [String: Double] = [
            "B": 1,
            "kB": 1e3, "KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12,
            "KiB": 1024, "MiB": 1024 * 1024, "GiB": 1024 * 1024 * 1024, "TiB": 1024 * 1024 * 1024 * 1024,
        ]
        guard let m = multipliers[unit] else { return nil }
        return number * m
    }
}
