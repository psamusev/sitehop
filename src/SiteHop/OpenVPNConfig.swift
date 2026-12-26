import Foundation

/// Settings whose argument is a file OpenVPN reads. Each file is copied next to profile.conf.
let fileDirectives: Set<String> = ["ca", "cert", "key", "tls-auth", "tls-crypt", "tls-crypt-v2",
                                   "pkcs12", "crl-verify", "dh", "extra-certs", "secret"]

/// Settings that make OpenVPN run a program or load a library. A profile with one of them is refused.
private let programDirectives: Set<String> = [
    "up", "down", "route-up", "route-pre-down", "ipchange", "client-connect", "client-disconnect", "client-crresponse",
    "learn-address", "tls-verify", "tls-crypt-v2-verify", "auth-user-pass-verify", "plugin", "iproute",
    "engine", "providers", "pkcs11-providers",
]

/// Settings a client profile may use: they only say how to connect. A setting that names a file, starts a program or
/// writes to disk never belongs here.
private let allowedDirectives: Set<String> = [
    // The connection
    "client", "tls-client", "pull", "remote", "remote-random", "remote-random-hostname", "resolv-retry", "proto", "proto-force",
    "port", "lport", "rport", "local", "bind", "nobind", "float", "dev", "dev-type", "connect-retry", "connect-retry-max",
    "connect-timeout", "server-poll-timeout", "session-timeout", "explicit-exit-notify", "preresolve", "allow-recursive-routing",
    "http-proxy", "http-proxy-option", "http-proxy-retry", "http-proxy-timeout", "socks-proxy", "socks-proxy-retry",
    // Encryption and identity
    "auth", "auth-nocache", "auth-retry", "auth-token", "auth-token-user", "cipher", "data-ciphers", "data-ciphers-fallback",
    "ncp-ciphers", "key-direction", "key-derivation", "tls-cipher", "tls-ciphersuites", "tls-groups", "tls-cert-profile",
    "tls-version-min", "tls-version-max", "tls-timeout", "tls-exit", "ecdh-curve", "prng", "use-prediction-resistance",
    "remote-cert-tls", "remote-cert-ku", "remote-cert-eku", "ns-cert-type", "verify-x509-name", "verify-hash", "peer-fingerprint",
    "hand-window", "tran-window", "reneg-sec", "reneg-bytes", "reneg-pkts", "replay-window", "no-replay", "mute-replay-warnings",
    "push-peer-info", "protocol-flags", "compat-mode",
    // Addresses, routes and names
    "topology", "ifconfig", "ifconfig-ipv6", "ifconfig-noexec", "ifconfig-nowarn", "route", "route-ipv6", "route-gateway",
    "route-ipv6-gateway", "route-metric", "route-delay", "route-nopull", "route-noexec", "max-routes", "redirect-gateway",
    "redirect-private", "allow-pull-fqdn", "block-ipv6", "tun-ipv6", "dhcp-option", "dns", "pull-filter",
    // Packets, timers and messages
    "comp-lzo", "comp-noadapt", "compress", "allow-compression", "tun-mtu", "tun-mtu-extra", "tun-mtu-max", "link-mtu", "udp-mtu",
    "max-packet-size", "mssfix", "fragment", "mtu-disc", "mtu-test", "sndbuf", "rcvbuf", "socket-flags", "tcp-nodelay",
    "tcp-queue-limit", "txqueuelen", "bcast-buffers", "shaper", "passtos", "fast-io", "disable-dco", "disable-occ", "ping",
    "ping-exit", "ping-restart", "ping-timer-rem", "keepalive", "inactive", "remap-usr1", "persist-key", "persist-tun",
    "persist-local-ip", "persist-remote-ip", "suppress-timestamps", "verb", "mute",
]

/// Settings left out: they are about Windows, or about the computer OpenVPN runs on, which is a container here.
private let ignoredDirectives: Set<String> = [
    "block-outside-dns", "register-dns", "rdns-internal", "dhcp-renew", "dhcp-release", "dhcp-pre-release", "dhcp-internal",
    "ip-win32", "win-sys", "windows-driver", "route-method", "tap-sleep", "allow-nonadmin", "pause-exit", "service", "show-net-up",
    "script-security", "up-delay", "up-restart", "down-pre", "setenv-safe", "user", "group", "cd", "chroot", "setcon", "daemon",
    "nice", "mlock", "dev-node", "tmp-dir", "writepid", "replay-persist", "log", "log-append", "syslog", "errors-to-stderr",
    "machine-readable-output", "status", "status-version", "memstats", "echo", "parameter", "gremlin", "keysize", "ncp-disable",
]

/// Blocks such as `<ca>…</ca>` whose content is the value itself.
private let inlineDirectives = fileDirectives.union(["auth-user-pass", "peer-fingerprint", "verify-hash"])

/// OpenVPN reads at most 255 bytes of a line, line break included.
private let maxLineLength = 254

struct CheckedConfig {
    var lines: [String] = []
    var hasRemote = false
    var needsCredentials = false
}

/// Checks an OpenVPN client profile and writes it out again with only the settings SiteHop knows. Lines are read as
/// OpenVPN reads them (quotes, backslashes, a leading `--`, how a block ends) and written in one plain form, so nothing
/// can mean one thing here and another in OpenVPN. Used at import and before every start, because a profile may have
/// been imported by a version that checked less. `file` returns the path to write for a file a setting names.
func checkOpenVPNConfig(_ data: Data, file: (_ directive: String, _ path: String) throws -> String) throws -> CheckedConfig {
    guard String(data: data, encoding: .utf8) != nil, !data.contains(0) else {
        throw SetupError("The profile isn’t a UTF-8 text file.")
    }
    var bytes = Array(data)
    if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
    return try checkLines(bytes.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false), nested: false, file: file)
}

private func checkLines(_ lines: [ArraySlice<UInt8>], nested: Bool,
                        file: (_ directive: String, _ path: String) throws -> String) throws -> CheckedConfig {
    var result = CheckedConfig()
    // Names the profile itself allows OpenVPN not to know.
    var optionalNames = Set<String>()
    var allOptional = false
    var index = 0
    while index < lines.count {
        var words = try openVPNWords(lines[index])
        index += 1
        guard !words.isEmpty else { continue }
        if words[0].hasPrefix("--"), words[0].utf8.count >= 3 { words[0].removeFirst(2) }

        if words.count == 1, words[0].hasPrefix("<"), words[0].hasSuffix(">"), words[0].count > 2 {
            let name = words[0].dropFirst().dropLast().lowercased()
            guard inlineDirectives.contains(name) || (name == "connection" && !nested) else {
                throw programDirectives.contains(name) ? runsProgram(name) : unsupported("<\(name)>")
            }
            let body = try blockBody(lines, &index, name: name)
            result.lines.append("<\(name)>")
            if name == "connection" {
                result.lines += try checkLines(body, nested: true, file: file).lines
            } else {
                result.lines += body.map { String(decoding: $0.last == 13 ? $0.dropLast() : $0, as: UTF8.self) }
            }
            result.lines.append("</\(name)>")
            continue
        }

        // `setenv opt x` is the setting x, which OpenVPN may not know.
        var optional = false
        if words[0].lowercased() == "setenv", words.count > 2, words[1] == "opt" {
            words.removeFirst(2)
            optional = true
        }
        let directive = words[0].lowercased()
        let arguments = Array(words.dropFirst())
        if programDirectives.contains(directive) { throw runsProgram(directive) }

        switch directive {
        case "auth-user-pass":
            // Gluetun supplies the credentials from its secret files.
            result.needsCredentials = true
            result.lines.append(directive)
        case "setenv":
            if arguments.first == "FORWARD_COMPATIBLE" { allOptional = true }
            if let name = arguments.first, isHarmlessVariable(name) { result.lines.append(try line(directive, arguments)) }
        case "ignore-unknown-option":
            optionalNames.formUnion(arguments.map { $0.lowercased() })
        case "http-proxy", "socks-proxy":
            // A third argument is a file with a login, which OpenVPN would send to that proxy.
            guard arguments.count <= 2 else {
                throw SetupError("The profile connects through a proxy with a login (“\(directive)”). SiteHop doesn’t support that.")
            }
            result.lines.append(try line(directive, arguments))
        case "remote":
            guard let host = arguments.first, isHostName(host) else {
                throw SetupError("The profile has a remote line without a valid server name.")
            }
            result.hasRemote = true
            result.lines.append(try line(directive, arguments))
        case _ where fileDirectives.contains(directive):
            guard let path = arguments.first, !path.isEmpty else {
                throw SetupError("The profile’s \(directive) line has no file name.")
            }
            let target = path == "[inline]" ? path : try file(directive, path)
            result.lines.append(try line(directive, [target] + arguments.dropFirst()))
        case _ where allowedDirectives.contains(directive):
            result.lines.append(try line(directive, arguments))
        case _ where ignoredDirectives.contains(directive) || directive.hasPrefix("management"):
            break
        default:
            guard optional || allOptional || optionalNames.contains(directive) else { throw unsupported(directive) }
        }
    }
    return result
}

/// The lines up to the block's end, which `index` moves past. OpenVPN ends a block at a line that starts with the closing
/// tag, and reads long lines in pieces, so a closing tag further into a line is refused.
private func blockBody(_ lines: [ArraySlice<UInt8>], _ index: inout Int, name: String) throws -> [ArraySlice<UInt8>] {
    var body: [ArraySlice<UInt8>] = []
    let end = "</\(name)>"
    while index < lines.count {
        let line = lines[index]
        index += 1
        let text = String(decoding: line.drop(while: isSpace), as: UTF8.self).lowercased()
        if text.hasPrefix(end) { return body }
        guard !text.contains(end) else { throw SetupError("The profile’s <\(name)> block doesn’t end on a line of its own.") }
        body.append(line)
    }
    throw SetupError("The profile’s <\(name)> block is never closed.")
}

/// The words of a line, split as OpenVPN's parse_line does. Empty for a blank line or a comment.
private func openVPNWords(_ line: ArraySlice<UInt8>) throws -> [String] {
    enum State { case between, plain, doubleQuoted, singleQuoted }
    var words: [String] = []
    var word: [UInt8] = []
    var state = State.between
    var backslash = false
    func finish() {
        words.append(String(decoding: word, as: UTF8.self))
        word = []
        state = .between
    }
    for byte in line {
        if !backslash, byte == UInt8(ascii: "\\"), state != .singleQuoted {
            backslash = true
            continue
        }
        var kept = true
        switch state {
        case .between:
            if isSpace(byte) {
                kept = false
            } else if byte == UInt8(ascii: "#") || byte == UInt8(ascii: ";") {
                return words
            } else if !backslash, byte == UInt8(ascii: "\"") {
                (state, kept) = (.doubleQuoted, false)
            } else if !backslash, byte == UInt8(ascii: "'") {
                (state, kept) = (.singleQuoted, false)
            } else {
                state = .plain
            }
        case .plain:
            if !backslash, isSpace(byte) { finish(); kept = false }
        case .doubleQuoted:
            if !backslash, byte == UInt8(ascii: "\"") { finish(); kept = false }
        case .singleQuoted:
            if byte == UInt8(ascii: "'") { finish(); kept = false }
        }
        if kept {
            if backslash, byte != UInt8(ascii: "\\"), byte != UInt8(ascii: "\""), !isSpace(byte) {
                throw SetupError("The profile has a line with a single backslash, which OpenVPN can’t read.")
            }
            word.append(byte)
        }
        backslash = false
    }
    if state == .doubleQuoted || state == .singleQuoted {
        throw SetupError("The profile’s \(words.first ?? "first") line has an unmatched quote.")
    }
    if state == .plain { finish() }
    return words
}

private func isSpace(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }

private func line(_ directive: String, _ arguments: [String]) throws -> String {
    let text = try ([directive] + arguments.map(quoted)).joined(separator: " ")
    guard text.utf8.count <= maxLineLength else { throw SetupError("The profile’s \(directive) line is too long for OpenVPN.") }
    return text
}

private func quoted(_ word: String) throws -> String {
    guard !word.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
        throw SetupError("The profile has a line with control characters.")
    }
    if !word.isEmpty, !word.contains(where: { " \"'\\#;".contains($0) }) { return word }
    return "\"" + word.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

/// `setenv` names that say something to the server or to OpenVPN itself. The others are for programs OpenVPN would run,
/// and can change what those load.
private func isHarmlessVariable(_ name: String) -> Bool {
    ["FORWARD_COMPATIBLE", "PUSH_PEER_INFO", "SERVER_POLL_TIMEOUT"].contains(name)
        || name.range(of: #"^UV_[A-Za-z0-9_]+$"#, options: .regularExpression) != nil
}

private func isHostName(_ text: String) -> Bool {
    text.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.:-]*$"#, options: .regularExpression) != nil
}

private func runsProgram(_ directive: String) -> SetupError {
    SetupError("The profile runs a program with “\(directive)”. SiteHop doesn’t use profiles that run programs.")
}

private func unsupported(_ directive: String) -> SetupError {
    SetupError("The profile uses “\(directive)”, which SiteHop doesn’t support.")
}

/// Whether the content is what the setting expects: a certificate, a key or a list, not just any file. Without this, a
/// profile could have SiteHop copy other files into the VPN's folder.
func isKeyMaterial(_ data: Data, for directive: String) -> Bool {
    // PKCS #12 is binary: an ASN.1 sequence whose first item is version 3.
    if directive == "pkcs12" { return data.first == 0x30 && data.prefix(16).range(of: Data([0x02, 0x01, 0x03])) != nil }
    let labels = switch directive {
    case "ca", "cert", "extra-certs": ["CERTIFICATE", "X509 CERTIFICATE", "TRUSTED CERTIFICATE"]
    case "key": ["PRIVATE KEY", "ENCRYPTED PRIVATE KEY", "RSA PRIVATE KEY", "EC PRIVATE KEY", "DSA PRIVATE KEY"]
    case "crl-verify": ["X509 CRL"]
    case "dh": ["DH PARAMETERS", "X9.42 DH PARAMETERS"]
    case "tls-crypt-v2": ["OpenVPN tls-crypt-v2 client key"]
    default: ["OpenVPN Static key V1"]
    }
    let text = String(decoding: data, as: UTF8.self)
    return labels.contains { text.contains("-----BEGIN \($0)-----") }
}
