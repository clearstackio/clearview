import Foundation

/// Capability discovery + capability-gated probe generator & parser for:
/// - Virtual Machine engines (Incus, Colima, OrbStack, Tart, Lima, KVM/libvirt)
/// - Listening Dev Ports & Local LLM runtimes (Ollama)
/// - Multi-session 2026 coding agents (Claude Code, Pi, Codex, Antigravity, Gemini CLI, OpenCode, Cursor, Copilot, Aider, Goose)
/// - MCP servers (configured + live)
///
/// Capabilities are learned ONCE on first connect and cached per host until manual Refresh / Force Refresh.
public enum EcosystemTelemetry {

    /// Fast one-shot capability probe (~15ms, zero sudo).
    /// Checks which binaries and config directories actually exist so steady-state polls never call missing tools.
    /// With `includeAgents` false the script does not even look for agent directories (docs/signin-privacy.md).
    public static func discoverCapabilitiesCommand(includeAgents: Bool) -> String {
        POSIXShell.wrap(discoverTools + (includeAgents ? discoverAgents : "") + "printf \"@@CAPS_END\\n\"\n")
    }

    private static let discoverTools = """
    PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.orbstack/bin:$HOME/.local/bin"
    printf "@@CAPS\\n"
    [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1 && echo "systemd"
    command -v docker >/dev/null 2>&1 && echo "docker"
    command -v incus >/dev/null 2>&1 && echo "incus"
    command -v colima >/dev/null 2>&1 && echo "colima"
    command -v orb >/dev/null 2>&1 && echo "orb"
    command -v tart >/dev/null 2>&1 && echo "tart"
    command -v limactl >/dev/null 2>&1 && echo "lima"
    command -v virsh >/dev/null 2>&1 && echo "virsh"
    command -v ollama >/dev/null 2>&1 && echo "ollama"
    (command -v ss >/dev/null 2>&1 || command -v lsof >/dev/null 2>&1) && echo "ports"

    """

    private static let discoverAgents = """
    [ -d "$HOME/.claude/projects" ] && echo "agent:claudeCode"
    ([ -d "$HOME/.pi/agent/sessions" ] || [ -d "${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/sessions" ]) && echo "agent:pi"
    [ -d "$HOME/.codex/sessions" ] && echo "agent:codex"
    [ -d "$HOME/.gemini/antigravity-cli/brain" ] && echo "agent:antigravity"
    [ -d "$HOME/.gemini/tmp" ] && echo "agent:geminiCLI"
    [ -d "$HOME/.local/share/opencode" ] && echo "agent:openCode"
    [ -d "$HOME/.cursor/chats" ] && echo "agent:cursor"
    [ -d "$HOME/.copilot/session-state" ] && echo "agent:copilot"
    [ -d "$HOME/.local/share/goose" ] && echo "agent:goose"

    """

    public static func parseCapabilities(_ raw: String, learnedAt: Date = Date()) -> HostCapabilities {
        var caps = HostCapabilities(learnedAt: learnedAt)
        var harnesses: [AgentHarness] = []
        let lines = raw.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        for line in lines {
            switch line {
            case "systemd": caps.hasSystemd = true
            case "docker": caps.hasDocker = true
            case "incus": caps.hasIncus = true
            case "colima": caps.hasColima = true
            case "orb": caps.hasOrbStack = true
            case "tart": caps.hasTart = true
            case "lima": caps.hasLima = true
            case "virsh": caps.hasVirsh = true
            case "ollama": caps.hasOllama = true
            case "ports": caps.hasPortProbe = true
            default:
                if line.hasPrefix("agent:"), let harness = AgentHarness(rawValue: String(line.dropFirst(6))),
                   !harnesses.contains(harness) {
                    harnesses.append(harness)
                }
            }
        }
        caps.agentHarnesses = harnesses
        return caps
    }

    /// Generates ONLY the POSIX shell blocks for capabilities that exist on this host.
    public static func probeBlocks(for caps: HostCapabilities, isDarwin: Bool, includeAgents: Bool) -> String {
        var blocks: [String] = []

        // 1. Virtual Machine Engines + Instances (strictly capability-gated)
        if caps.hasAnyVMEngine {
            var vmLines: [String] = ["printf \"@@VMS\\n\""]
            if caps.hasIncus {
                vmLines.append("""
                if incus info >/dev/null 2>&1; then
                  printf "ENG:Incus\\tactive\\t1\\n"
                  incus list --format csv -c n,s,4,t 2>/dev/null | head -n 20 | sed 's/^/INCUS:/' || true
                else
                  printf "ENG:Incus\\tstopped\\t0\\n"
                fi
                """)
            }
            if caps.hasColima {
                vmLines.append("""
                col_out=$(colima list 2>/dev/null | tail -n +2 | head -n 10) || col_out=""
                if printf "%s" "$col_out" | grep -qi "running"; then
                  printf "ENG:Colima\\trunning\\t1\\n"
                else
                  printf "ENG:Colima\\tstopped\\t0\\n"
                fi
                if [ -n "$col_out" ]; then
                  printf "%s\\n" "$col_out" | sed 's/^/COLIMA:/'
                fi
                """)
            }
            if caps.hasOrbStack {
                vmLines.append("""
                orb_out=$(orb list 2>/dev/null | tail -n +2 | head -n 15) || orb_out=""
                if printf "%s" "$orb_out" | grep -qi "running"; then
                  printf "ENG:OrbStack\\trunning\\t1\\n"
                else
                  printf "ENG:OrbStack\\tstopped\\t0\\n"
                fi
                if [ -n "$orb_out" ]; then
                  printf "%s\\n" "$orb_out" | sed 's/^/ORB:/'
                fi
                """)
            }
            if caps.hasTart {
                vmLines.append("""
                tart_out=$(tart list 2>/dev/null | tail -n +2 | head -n 15) || tart_out=""
                if printf "%s" "$tart_out" | grep -qi "running"; then
                  printf "ENG:Tart\\trunning\\t1\\n"
                else
                  printf "ENG:Tart\\tstopped\\t0\\n"
                fi
                if [ -n "$tart_out" ]; then
                  printf "%s\\n" "$tart_out" | sed 's/^/TART:/'
                fi
                """)
            }
            if caps.hasLima {
                vmLines.append("""
                lima_out=$(limactl list --format '{{.Name}}\\t{{.Status}}\\t{{.CPUs}}\\t{{.Memory}}\\t{{.Arch}}' 2>/dev/null | head -n 15) || lima_out=""
                if printf "%s" "$lima_out" | grep -qi "running"; then
                  printf "ENG:Lima\\trunning\\t1\\n"
                else
                  printf "ENG:Lima\\tstopped\\t0\\n"
                fi
                if [ -n "$lima_out" ]; then
                  printf "%s\\n" "$lima_out" | sed 's/^/LIMA:/'
                fi
                """)
            }
            if caps.hasVirsh {
                vmLines.append("""
                virsh_out=$(virsh list --all 2>/dev/null | tail -n +3 | grep -v "^$" | head -n 15) || virsh_out=""
                if [ -n "$virsh_out" ]; then
                  printf "ENG:KVM/libvirt\\tactive\\t1\\n"
                  printf "%s\\n" "$virsh_out" | sed 's/^/VIRSH:/'
                else
                  printf "ENG:KVM/libvirt\\tstopped\\t0\\n"
                fi
                """)
            }
            blocks.append(vmLines.joined(separator: "\n"))
        }

        // 2. Listening Dev Ports (only if ss/lsof available)
        if caps.hasPortProbe {
            if isDarwin {
                blocks.append("""
                printf "@@PORTS\\n"
                lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | tail -n +2 | awk '{print $1"\\t"$9}' | head -n 25 || true
                """)
            } else {
                blocks.append("""
                printf "@@PORTS\\n"
                ss -tlnp 2>/dev/null | tail -n +2 | head -n 25 || true
                """)
            }
            // Published Docker ports name the ports that ss/lsof cannot (root or Docker owns them).
            blocks.append("""
            printf "@@PORTMAP\\n"
            command -v docker >/dev/null 2>&1 && docker ps --format '{{.Names}}\\t{{.Ports}}' 2>/dev/null | head -n 50 || true
            """)
        }

        // 3. Local LLM Runtimes (only if ollama installed)
        if caps.hasOllama {
            blocks.append("""
            printf "@@LLMS\\n"
            ollama ps 2>/dev/null | tail -n +2 | head -n 10 || true
            """)
        }

        // 4 and 5 are AI-agent and MCP details: only when switched on for this host.
        guard includeAgents else { return blocks.joined(separator: "\n") }

        // 4. Coding Agent Processes (executable name ONLY — NEVER collect raw argv/credentials!) + Learned Session Directories
        var agentLines: [String] = ["printf \"@@AGENTS\\n\""]
        if isDarwin {
            agentLines.append("""
            ps -Aceo pid,pcpu,rss,comm 2>/dev/null | grep -Ei "(^|/| )(claude|codex|agy|gemini|opencode|aider|goose|cursor-agent|copilot|pi)( |$)" | grep -v grep | head -n 25 | sed 's/^/PROC:/' || true
            """)
        } else {
            agentLines.append("""
            ps -eo pid,pcpu,rss,comm --no-headers 2>/dev/null | grep -Ei "(^|/| )(claude|codex|agy|gemini|opencode|aider|goose|cursor-agent|copilot|pi)( |$)" | grep -v grep | head -n 25 | sed 's/^/PROC:/' || true
            """)
        }

        // Only scan transcript directories that were learned to exist!
        let statFmt = isDarwin ? "stat -f '%m' \"$f\" 2>/dev/null" : "stat -c '%Y' \"$f\" 2>/dev/null"
        for harness in caps.agentHarnesses {
            switch harness {
            case .claudeCode:
                agentLines.append("""
                for f in $(ls -t "$HOME"/.claude/projects/*/*.jsonl 2>/dev/null | head -n 6); do
                  mt=$(\(statFmt) || echo 0); ln=$(wc -l < "$f" 2>/dev/null | tr -d ' '); dir=$(basename "$(dirname "$f")"); base=$(basename "$f" .jsonl)
                  printf "SESS:claudeCode\\t%s\\t%s\\t%s\\t%s\\n" "$dir" "$base" "$mt" "$ln"
                done
                """)
            case .pi:
                agentLines.append("""
                PI_ROOT="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/sessions"
                for f in $(ls -t "$PI_ROOT"/*/*.jsonl 2>/dev/null | head -n 6); do
                  mt=$(\(statFmt) || echo 0); ln=$(wc -l < "$f" 2>/dev/null | tr -d ' '); dir=$(basename "$(dirname "$f")"); base=$(basename "$f" .jsonl)
                  printf "SESS:pi\\t%s\\t%s\\t%s\\t%s\\n" "$dir" "$base" "$mt" "$ln"
                done
                """)
            case .codex:
                agentLines.append("""
                for f in $(find "$HOME/.codex/sessions" -name "rollout-*.jsonl" -type f -exec ls -t {} + 2>/dev/null | head -n 6); do
                  mt=$(\(statFmt) || echo 0); ln=$(wc -l < "$f" 2>/dev/null | tr -d ' '); base=$(basename "$f" .jsonl)
                  printf "SESS:codex\\tcodex\\t%s\\t%s\\t%s\\n" "$base" "$mt" "$ln"
                done
                """)
            case .antigravity:
                agentLines.append("""
                for f in $(ls -t "$HOME"/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl 2>/dev/null | head -n 6); do
                  mt=$(\(statFmt) || echo 0); ln=$(wc -l < "$f" 2>/dev/null | tr -d ' '); cid=$(basename "$(dirname "$(dirname "$(dirname "$f")")")")
                  printf "SESS:antigravity\\tworkspace\\t%s\\t%s\\t%s\\n" "$cid" "$mt" "$ln"
                done
                """)
            case .geminiCLI:
                agentLines.append("""
                for f in $(ls -t "$HOME"/.gemini/tmp/*/chats/*.json 2>/dev/null | head -n 4); do
                  mt=$(\(statFmt) || echo 0); base=$(basename "$f" .json)
                  printf "SESS:geminiCLI\\tgemini\\t%s\\t%s\\t0\\n" "$base" "$mt"
                done
                """)
            case .openCode:
                agentLines.append("""
                if [ -f "$HOME/.local/share/opencode/opencode.db" ]; then
                  f="$HOME/.local/share/opencode/opencode.db"; mt=$(\(statFmt) || echo 0)
                  printf "SESS:openCode\\topencode\\topencode.db\\t%s\\t0\\n" "$mt"
                fi
                """)
            case .cursor:
                agentLines.append("""
                for f in $(ls -t "$HOME"/.cursor/chats/* 2>/dev/null | head -n 4); do
                  mt=$(\(statFmt) || echo 0); base=$(basename "$f")
                  printf "SESS:cursor\\tcursor\\t%s\\t%s\\t0\\n" "$base" "$mt"
                done
                """)
            case .copilot:
                agentLines.append("""
                for f in $(ls -t "$HOME"/.copilot/session-state/* 2>/dev/null | head -n 4); do
                  mt=$(\(statFmt) || echo 0); base=$(basename "$f")
                  printf "SESS:copilot\\tcopilot\\t%s\\t%s\\t0\\n" "$base" "$mt"
                done
                """)
            case .goose:
                agentLines.append("""
                for f in $(ls -t "$HOME"/.local/share/goose/sessions/* 2>/dev/null | head -n 4); do
                  mt=$(\(statFmt) || echo 0); base=$(basename "$f")
                  printf "SESS:goose\\tgoose\\t%s\\t%s\\t0\\n" "$base" "$mt"
                done
                """)
            case .aider:
                break
            }
        }
        blocks.append(agentLines.joined(separator: "\n"))

        // 5. MCP Server Allowlist Discovery (prints ONLY the server name, its transport and, for HTTP, its port number; never JSON, env, URLs, hosts, paths or commands)
        blocks.append("""
        printf "@@MCP\\n"
        if command -v python3 >/dev/null 2>&1; then
          python3 -c '
        import json, os
        from urllib.parse import urlparse
        sources = [
          ("Antigravity", os.path.expanduser("~/.gemini/config/mcp_config.json")),
          ("Claude Code", os.path.expanduser("~/.claude.json")),
          ("Claude Code", os.path.expanduser("~/.claude/settings.json")),
          ("Cursor", os.path.expanduser("~/.cursor/mcp.json")),
          ("Pi", os.path.expanduser("~/.pi/agent/mcp.json")),
        ]
        for src, path in sources:
          if not os.path.isfile(path):
            continue
          try:
            if os.path.getsize(path) > 8388608:
              continue
            with open(path, "r", encoding="utf-8") as fh:
              data = json.loads(fh.read())
            servers = data.get("mcpServers") if isinstance(data, dict) else None
            if not isinstance(servers, dict):
              continue
            for name, cfg in list(servers.items())[:25]:
              if not isinstance(cfg, dict):
                continue
              url = cfg.get("serverUrl") or cfg.get("url")
              cmd = cfg.get("command")
              if isinstance(url, str) and url:
                u = urlparse(url)
                tr = "sse" if "sse" in (u.path or "").lower() else "http"
                pnum = str(u.port) if u.port else ""
                print(f"MCPITEM\\t{src}\\t{name}\\t{tr}\\t\\t{pnum}")
              elif isinstance(cmd, str) and cmd:
                print(f"MCPITEM\\t{src}\\t{name}\\tstdio\\t\\t")
          except Exception:
            pass
        ' 2>/dev/null || true
        fi
        """)

        return blocks.joined(separator: "\n")
    }

    // MARK: - Parsers

    public struct EcosystemResult: Sendable {
        public let vmEngines: [VMEngineStatus]
        public let virtualMachines: [VirtualMachine]
        public let devPorts: [DevPortItem]
        public let localLLMs: [LocalLLMModel]
        public let agentSessions: [AgentSession]
        public let mcpServers: [MCPServerItem]
    }

    public static func parse(
        sections: [String: [String]],
        collectedAt: Date
    ) -> EcosystemResult {
        let (engines, vms) = parseVMs(sections["VMS", default: []])
        let ports = parsePorts(sections["PORTS", default: []], containers: parsePortMap(sections["PORTMAP", default: []]))
        let llms = parseLLMs(sections["LLMS", default: []])
        let agents = parseAgents(sections["AGENTS", default: []], collectedAt: collectedAt)
        let mcps = parseMCPs(sections["MCP", default: []], ports: ports, agentRawLines: sections["AGENTS", default: []])
        return EcosystemResult(
            vmEngines: engines,
            virtualMachines: vms,
            devPorts: ports,
            localLLMs: llms,
            agentSessions: agents,
            mcpServers: mcps
        )
    }

    public static func parseVMs(_ lines: [String]) -> ([VMEngineStatus], [VirtualMachine]) {
        var engines: [VMEngineStatus] = []
        var vms: [VirtualMachine] = []

        for line in lines {
            if line.hasPrefix("ENG:") {
                let parts = line.dropFirst(4).split(separator: "\t")
                if parts.count >= 3 {
                    engines.append(VMEngineStatus(
                        name: String(parts[0]),
                        state: String(parts[1]),
                        isRunning: parts[2] == "1"
                    ))
                }
            } else if line.hasPrefix("INCUS:") {
                let cols = line.dropFirst(6).split(separator: ",", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
                guard cols.count >= 2, !cols[0].isEmpty else { continue }
                let ip = cols.count >= 3 ? cols[2].split(separator: " ").first.map(String.init) : nil
                let typeLabel = cols.count >= 4 && !cols[3].isEmpty ? cols[3] : "Incus"
                vms.append(VirtualMachine(
                    name: cols[0],
                    engine: "Incus",
                    state: cols[1].capitalized,
                    ipAddress: ip?.nilIfEmpty,
                    osLabel: typeLabel
                ))
            } else if line.hasPrefix("COLIMA:") {
                let cols = line.dropFirst(7).split(whereSeparator: \.isWhitespace).map(String.init)
                guard cols.count >= 2 else { continue }
                let cpus = cols.count >= 4 ? Int(cols[3]) : nil
                let mem = cols.count >= 5 ? cols[4] : nil
                let arch = cols.count >= 3 ? cols[2] : nil
                vms.append(VirtualMachine(
                    name: cols[0],
                    engine: "Colima",
                    state: cols[1].capitalized,
                    vcpus: cpus,
                    memSummary: mem,
                    osLabel: arch
                ))
            } else if line.hasPrefix("ORB:") {
                let cols = line.dropFirst(4).split(whereSeparator: \.isWhitespace).map(String.init)
                guard cols.count >= 2 else { continue }
                let osLabel = cols.count >= 3 ? cols[2] : nil
                vms.append(VirtualMachine(
                    name: cols[0],
                    engine: "OrbStack",
                    state: cols[1].capitalized,
                    osLabel: osLabel
                ))
            } else if line.hasPrefix("TART:") {
                let cols = line.dropFirst(5).split(whereSeparator: \.isWhitespace).map(String.init)
                guard cols.count >= 2 else { continue }
                let state = cols.last?.lowercased() == "running" ? "Running" : "Stopped"
                vms.append(VirtualMachine(
                    name: cols.count >= 2 ? cols[1] : cols[0],
                    engine: "Tart",
                    state: state,
                    osLabel: "Apple Silicon VM"
                ))
            } else if line.hasPrefix("LIMA:") {
                let cols = line.dropFirst(5).split(separator: "\t").map(String.init)
                guard cols.count >= 2 else { continue }
                vms.append(VirtualMachine(
                    name: cols[0],
                    engine: "Lima",
                    state: cols[1].capitalized,
                    vcpus: cols.count >= 3 ? Int(cols[2]) : nil,
                    memSummary: cols.count >= 4 ? cols[3] : nil,
                    osLabel: cols.count >= 5 ? cols[4] : nil
                ))
            } else if line.hasPrefix("VIRSH:") {
                let cols = line.dropFirst(6).split(whereSeparator: \.isWhitespace).map(String.init)
                guard cols.count >= 3 else { continue }
                let state = cols.dropFirst(2).joined(separator: " ").capitalized
                vms.append(VirtualMachine(
                    name: cols[1],
                    engine: "KVM/libvirt",
                    state: state
                ))
            }
        }

        let sortedVMs = vms.sorted { a, b in
            if a.isRunning != b.isRunning { return a.isRunning }
            return a.name < b.name
        }
        return (engines, sortedVMs)
    }

    /// Host port → container name, from `docker ps --format '{{.Names}}\t{{.Ports}}'`, whose ports look like
    /// "0.0.0.0:5432->5432/tcp, [::]:5432->5432/tcp" or "127.0.0.1:8000-8002->8000-8002/tcp". A port without "->"
    /// is not published on the host, and a UDP mapping is not a TCP listener: both are skipped.
    public static func parsePortMap(_ lines: [String]) -> [Int: String] {
        var map: [Int: String] = [:]
        for line in lines {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = String(parts[0]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.count <= 128,
                  name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "_.-".unicodeScalars.contains($0) })
            else { continue }
            for mapping in parts[1].split(separator: ",") {
                // Only TCP: the chips are TCP listeners, and a UDP port must not name one.
                guard mapping.hasSuffix("/tcp"), let arrow = mapping.range(of: "->") else { continue }
                let hostSide = mapping[..<arrow.lowerBound]
                guard let colon = hostSide.lastIndex(of: ":") else { continue }
                let range = hostSide[hostSide.index(after: colon)...].split(separator: "-").compactMap { Int($0) }
                guard let low = range.first, let high = range.last, low <= high, high - low < 100,
                      low > 0, high < 65536 else { continue }
                for port in low...high where map[port] == nil { map[port] = name }
            }
        }
        return map
    }

    /// Usual services on well-known ports, shown as a guess when nothing better names a port.
    static let wellKnownPorts: [Int: String] = [
        80: "http", 443: "https", 3100: "loki", 3306: "mysql", 5432: "postgres", 5672: "rabbitmq",
        6379: "redis", 8086: "influxdb", 8200: "vault", 8384: "syncthing", 8500: "consul", 9090: "prometheus",
        9100: "node-exporter", 9200: "elasticsearch", 11434: "ollama",
    ]

    /// Names a port: the listening process when the server shows it, else the container that publishes it,
    /// else the usual service on that port (a guess), else "listen".
    static func namedPort(_ port: Int, process: String?, containers: [Int: String], isMCP: Bool) -> DevPortItem {
        if let process, !process.isEmpty, !process.hasPrefix("docker-proxy") {
            return DevPortItem(port: port, process: process, isMCP: isMCP, source: .process)
        }
        if let container = containers[port] {
            return DevPortItem(port: port, process: container, isMCP: isMCP, source: .container)
        }
        if let guess = wellKnownPorts[port] {
            return DevPortItem(port: port, process: guess, isMCP: isMCP, source: .guess)
        }
        return DevPortItem(port: port, process: process ?? "listen", isMCP: isMCP, source: process == nil ? .unknown : .process)
    }

    public static func parsePorts(_ lines: [String], containers: [Int: String] = [:]) -> [DevPortItem] {
        var seen = Set<Int>()
        var items: [DevPortItem] = []

        for line in lines {
            // Darwin lsof format: "ruby\t*:3000" or "Paper\t127.0.0.1:29979"
            if line.contains("\t") {
                let parts = line.split(separator: "\t", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let proc = String(parts[0]).trimmingCharacters(in: .whitespaces)
                let addr = String(parts[1])
                guard let colon = addr.lastIndex(of: ":"),
                      let port = Int(addr[addr.index(after: colon)...].prefix(while: \.isNumber)),
                      isInterestingDevPort(port),
                      !seen.contains(port)
                else { continue }
                seen.insert(port)
                let isMCP = proc.lowercased().contains("mcp") || proc.lowercased().contains("paper") || port == 29979
                // Docker Desktop and OrbStack own every published port on a Mac.
                let owner = ["com.docker", "com.docke", "OrbStack", "vpnkit"].contains { proc.hasPrefix($0) } ? nil : proc
                items.append(namedPort(port, process: owner, containers: containers, isMCP: isMCP))
            } else {
                // Linux ss -tlnp format
                let cols = line.split(whereSeparator: \.isWhitespace)
                guard cols.count >= 4 else { continue }
                let localAddr = String(cols[3])
                guard let colon = localAddr.lastIndex(of: ":"),
                      let port = Int(localAddr[localAddr.index(after: colon)...].prefix(while: \.isNumber)),
                      isInterestingDevPort(port),
                      !seen.contains(port)
                else { continue }
                seen.insert(port)
                // "users:(("nginx",pid=812,fd=6))" appears only for the signed-in user's own processes.
                var proc: String?
                if let q1 = line.firstIndex(of: "\""), let q2 = line[line.index(after: q1)...].firstIndex(of: "\"") {
                    proc = String(line[line.index(after: q1)..<q2])
                }
                let isMCP = proc?.lowercased().contains("mcp") == true || port == 29979
                items.append(namedPort(port, process: proc, containers: containers, isMCP: isMCP))
            }
        }
        return items.sorted { $0.port < $1.port }.prefix(12).map { $0 }
    }

    private static func isInterestingDevPort(_ port: Int) -> Bool {
        // Common dev servers, databases, Ollama, MCP servers, local web apps
        if port == 22 || port == 53 || port == 631 || port == 5353 || port == 7000 { return false }
        return (port >= 3000 && port <= 9999) || port == 11434 || port == 29979 || port == 80 || port == 443 || port == 8080
    }

    public static func parseLLMs(_ lines: [String]) -> [LocalLLMModel] {
        var models: [LocalLLMModel] = []
        for line in lines {
            let cols = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard cols.count >= 2 else { continue }
            let name = cols[0]
            let size = cols.count >= 4 ? "\(cols[2]) \(cols[3])" : nil
            models.append(LocalLLMModel(runtime: "Ollama", modelName: name, sizeText: size))
        }
        return models
    }

    public static func parseAgents(_ lines: [String], collectedAt: Date) -> [AgentSession] {
        struct LiveProc {
            let harness: AgentHarness
            let pid: Int
            let cpu: Double
            let memBytes: UInt64
            let commandLine: String
        }

        var procs: [LiveProc] = []
        var sessions: [AgentSession] = []

        for line in lines {
            if line.hasPrefix("PROC:") {
                let body = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                let cols = body.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
                guard cols.count >= 4,
                      let pid = Int(cols[0]),
                      let cpu = Double(cols[1]), cpu.isFinite,
                      let rssKB = UInt64(cols[2])
                else { continue }
                let (memBytes, overflow) = rssKB.multipliedReportingOverflow(by: 1024)
                guard !overflow else { continue }
                let comm = String(cols[3])
                guard let harness = classifyHarness(comm: comm, args: comm) else { continue }
                procs.append(LiveProc(
                    harness: harness,
                    pid: pid,
                    cpu: cpu,
                    memBytes: memBytes,
                    commandLine: URL(fileURLWithPath: comm).lastPathComponent
                ))
            } else if line.hasPrefix("SESS:") {
                let cols = line.dropFirst(5).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard cols.count >= 5,
                      let harness = AgentHarness(rawValue: cols[0])
                else { continue }
                let project = decodeProjectLabel(cols[1])
                let sessionId = String(cols[2].prefix(12))
                let mtime = TimeInterval(cols[3]) ?? 0
                let lineCount = Int(cols[4]) ?? 0
                // A time that is not a number, or more than a minute ahead of this poll (clock skew), is unknown,
                // so the session is dropped below instead of showing an age no clock can have.
                let lastActive = mtime > 0 && mtime.isFinite && mtime <= collectedAt.timeIntervalSince1970 + 60
                    ? Date(timeIntervalSince1970: mtime) : nil
                let age = lastActive.map { max(0, collectedAt.timeIntervalSince($0)) } ?? 99999

                // Only keep sessions active in the last 60 minutes
                guard age <= 3600 else { continue }

                let state: AgentActivityState = age < 25 ? .working : (age < 300 ? .waiting : .recent)
                let turns = lineCount > 0 ? max(1, lineCount / 2) : nil
                let detail = turns.map { "\($0) turns · \(harness.sessionRootHint)" } ?? harness.sessionRootHint

                sessions.append(AgentSession(
                    id: "\(harness.rawValue):\(project):\(sessionId)",
                    harness: harness,
                    project: project,
                    sessionLabel: sessionId,
                    state: state,
                    pid: nil,
                    cpuPercent: nil,
                    memBytes: nil,
                    turns: turns,
                    detail: detail,
                    lastActiveAt: lastActive
                ))
            }
        }

        // Merge live processes with transcript sessions (or emit standalone live process sessions)
        var usedProcPIDs = Set<Int>()
        for idx in sessions.indices {
            if let match = procs.first(where: { $0.harness == sessions[idx].harness && !usedProcPIDs.contains($0.pid) }) {
                usedProcPIDs.insert(match.pid)
                let upgradedState: AgentActivityState = match.cpu >= 1.0 ? .working : (sessions[idx].state == .recent ? .waiting : sessions[idx].state)
                sessions[idx] = AgentSession(
                    id: sessions[idx].id,
                    harness: sessions[idx].harness,
                    project: sessions[idx].project,
                    sessionLabel: sessions[idx].sessionLabel,
                    state: upgradedState,
                    pid: match.pid,
                    cpuPercent: match.cpu,
                    memBytes: match.memBytes,
                    turns: sessions[idx].turns,
                    detail: sessions[idx].detail,
                    lastActiveAt: sessions[idx].lastActiveAt ?? collectedAt
                )
            }
        }

        for proc in procs where !usedProcPIDs.contains(proc.pid) {
            let state: AgentActivityState = proc.cpu >= 1.0 ? .working : .waiting
            sessions.append(AgentSession(
                id: "\(proc.harness.rawValue):pid:\(proc.pid)",
                harness: proc.harness,
                project: proc.harness.displayName.lowercased(),
                sessionLabel: "pid \(proc.pid)",
                state: state,
                pid: proc.pid,
                cpuPercent: proc.cpu,
                memBytes: proc.memBytes,
                turns: nil,
                detail: "live process",
                lastActiveAt: collectedAt
            ))
        }

        return sessions.sorted { a, b in
            if a.state.sortRank != b.state.sortRank { return a.state.sortRank < b.state.sortRank }
            return (a.lastActiveAt ?? .distantPast) > (b.lastActiveAt ?? .distantPast)
        }
    }

    /// Transport and port only. MCP commands, URLs and endpoints are never kept (docs/signin-privacy.md).
    public static func mcpTransport(urlString: String?, command: String?) -> (transport: String, port: Int?)? {
        if let urlString, !urlString.isEmpty {
            let transport = urlString.lowercased().contains("sse") ? "sse" : "http"
            return (transport, URL(string: urlString)?.port)
        }
        if let command, !command.trimmingCharacters(in: .whitespaces).isEmpty {
            return ("stdio", nil)
        }
        return nil
    }

    public static func parseMCPs(
        _ lines: [String],
        ports: [DevPortItem],
        agentRawLines: [String]
    ) -> [MCPServerItem] {
        var items: [MCPServerItem] = []
        var currentSource: String?
        var buffer = ""

        func flushJSON(source: String, jsonText: String) {
            guard let data = jsonText.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let servers = root["mcpServers"] as? [String: Any]
            else { return }

            for (name, rawVal) in servers.prefix(25) {
                guard let dict = rawVal as? [String: Any] else { continue }
                let urlStr = (dict["serverUrl"] as? String) ?? (dict["url"] as? String)
                let cmdStr = dict["command"] as? String
                guard let safe = mcpTransport(urlString: urlStr, command: cmdStr) else { continue }
                let running: Bool = {
                    if let p = safe.port {
                        return ports.contains(where: { $0.port == p })
                    }
                    return agentRawLines.contains(where: { $0.localizedCaseInsensitiveContains(name) })
                }()

                items.append(MCPServerItem(
                    name: name,
                    transport: safe.transport,
                    source: source,
                    isRunning: running
                ))
            }
        }

        for line in lines {
            if line.hasPrefix("MCPITEM\t") {
                let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard cols.count >= 6 else { continue }
                let src = cols[1]
                let name = cols[2]
                let transport = cols[3]
                guard ["http", "sse", "stdio"].contains(transport) else { continue }
                let port = Int(cols[5]).flatMap { (1...65_535).contains($0) ? $0 : nil }
                let running = port.map { p in ports.contains(where: { $0.port == p }) }
                    ?? agentRawLines.contains(where: { $0.localizedCaseInsensitiveContains(name) })
                items.append(MCPServerItem(
                    name: name,
                    transport: transport,
                    source: src,
                    isRunning: running
                ))
            } else if line.hasPrefix("MCPFILE:") {
                currentSource = String(line.dropFirst(8))
                buffer = ""
            } else if line == "--MCPFILE_END--" {
                if let src = currentSource {
                    flushJSON(source: src, jsonText: buffer)
                }
                currentSource = nil
                buffer = ""
            } else if currentSource != nil {
                buffer.append(line)
            }
        }

        // The same server is often configured in several tools (Claude Code, Pi, a second Claude profile…):
        // show it once, with every tool that lists it, and running if any entry is.
        var merged: [String: MCPServerItem] = [:]
        for item in items {
            guard let seen = merged[item.name] else { merged[item.name] = item; continue }
            let sources = seen.source.components(separatedBy: " · ")
            let transports = seen.transport.components(separatedBy: " · ")
            merged[item.name] = MCPServerItem(
                name: item.name,
                transport: transports.contains(item.transport) ? seen.transport : seen.transport + " · " + item.transport,
                source: sources.contains(item.source) ? seen.source : seen.source + " · " + item.source,
                isRunning: seen.isRunning || item.isRunning
            )
        }
        return merged.values.sorted { a, b in
            if a.isRunning != b.isRunning { return a.isRunning }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private static func classifyHarness(comm: String, args: String) -> AgentHarness? {
        let lower = "\(comm) \(args)".lowercased()
        if lower.contains("claude") { return .claudeCode }
        if lower.contains("codex") { return .codex }
        if lower.contains("antigravity") || lower.contains("agy") { return .antigravity }
        if lower.contains("gemini") { return .geminiCLI }
        if lower.contains("opencode") { return .openCode }
        if lower.contains("cursor-agent") { return .cursor }
        if lower.contains("copilot") { return .copilot }
        if lower.contains("aider") { return .aider }
        if lower.contains("goose") { return .goose }
        let base = URL(fileURLWithPath: comm).lastPathComponent.lowercased()
        if base == "pi" || lower.contains("pi-coding-agent") { return .pi }
        return nil
    }

    private static func decodeProjectLabel(_ raw: String) -> String {
        // Claude Code / Pi encode `/opt/apps/foo/bar` as `-opt-apps-foo-bar`
        if raw.hasPrefix("-") {
            let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let parts = trimmed.split(separator: "-")
            if parts.count >= 2 {
                return parts.suffix(2).joined(separator: "/")
            }
            return trimmed
        }
        return raw.isEmpty ? "session" : raw
    }
}
