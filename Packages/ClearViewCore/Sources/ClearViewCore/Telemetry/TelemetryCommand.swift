import Foundation

/// POSIX-safe single-pass quoting helper so inner single quotes in `awk`/`sed`/format templates
/// are NEVER broken by the remote login shell.
public enum POSIXShell {
    public static func wrap(_ scriptBody: String) -> String {
        let escaped = scriptBody.replacingOccurrences(of: "'", with: "'\\''")
        return "sh -c '\(escaped)'"
    }
}

/// Compile-time constant, zero-sudo POSIX telemetry commands.
/// Never interpolates user input; every optional probe isolates errors with `2>/dev/null || true`.
public enum TelemetryCommand {
    public static func probe(includeDockerStats: Bool, includeAgents: Bool = false, capabilities: HostCapabilities? = nil) -> String {
        let shouldCheckSystemd = capabilities?.hasSystemd ?? true
        let shouldCheckDocker = capabilities?.hasDocker ?? true

        let systemdBlock = shouldCheckSystemd
            ? """
            printf "@@SYS\\n"
            if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
              printf "SYS:OK\\n"
              out=$(systemctl --failed --no-legend --no-pager 2>/dev/null) || out=""
              if [ -n "$out" ]; then
                printf "%s\\n" "$out" | head -n 50
              fi
            else
              printf "SYS:NONE\\n"
            fi
            """
            : "printf \"@@SYS\\nSYS:NONE\\n\""

        let dockerStatsBlock = includeDockerStats
            ? """
            printf "@@DOCKER_STATS\\n"
            docker stats --no-stream --format "{{.Name}}\\t{{.CPUPerc}}\\t{{.MemUsage}}\\t{{.MemPerc}}\\t{{.NetIO}}\\t{{.PIDs}}" 2>/dev/null || true
            """
            : ""

        let dockerBlock = shouldCheckDocker
            ? """
            printf "@@DOCKER\\n"
            if command -v docker >/dev/null 2>&1; then
              ver=$(docker version --format "{{.Server.Version}}" 2>/dev/null)
              if [ -n "$ver" ]; then
                printf "DOCKER:OK:%s\\n" "$ver"
                docker ps -a --format "{{.Names}}\\t{{.State}}\\t{{.Status}}\\t{{.Image}}" 2>/dev/null || true
                \(dockerStatsBlock)
              elif [ -S /var/run/docker.sock ] && [ ! -r /var/run/docker.sock -o ! -w /var/run/docker.sock ]; then
                printf "DOCKER:DENIED\\n"
              else
                printf "DOCKER:STOPPED\\n"
              fi
            else
              printf "DOCKER:NONE\\n"
            fi
            """
            : "printf \"@@DOCKER\\nDOCKER:NONE\\n\""

        let ecosystemBlock = capabilities.map { EcosystemTelemetry.probeBlocks(for: $0, isDarwin: false, includeAgents: includeAgents) } ?? ""

        let body = """
        PATH="$PATH:/usr/local/bin:$HOME/.local/bin"
        printf "@@BEGIN\\n"
        printf "H:%s\\nR:%s\\nM:%s\\n" "$(uname -n 2>/dev/null)" "$(uname -r 2>/dev/null)" "$(uname -m 2>/dev/null)"
        grep "^PRETTY_NAME=" /etc/os-release 2>/dev/null | head -n 1 || true
        printf "@@UPTIME\\n"; cat /proc/uptime 2>/dev/null || true
        printf "@@LOAD\\n"; cat /proc/loadavg 2>/dev/null || true
        printf "@@STAT\\n"; head -n 1 /proc/stat 2>/dev/null || true; grep -c "^cpu[0-9]" /proc/stat 2>/dev/null || true
        printf "@@MEM\\n"; grep -E "^(MemTotal|MemAvailable|MemFree|Buffers|Cached|SwapTotal|SwapFree):" /proc/meminfo 2>/dev/null || true
        printf "@@DF\\n"; df -lkP 2>/dev/null || df -kP 2>/dev/null || true
        printf "@@DISKIO\\n"; awk '{if($4+$8>0) print $3,$6,$10}' /proc/diskstats 2>/dev/null || true
        printf "@@NET\\n"; cat /proc/net/dev 2>/dev/null || true
        printf "@@TEMP\\n"; cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || true
        printf "@@PS\\n"; ps -eo pid,user:16,pcpu,pmem,comm --no-headers --sort=-pcpu 2>/dev/null | head -n 10 || ps -eo pid,user,pcpu,pmem,comm 2>/dev/null | tail -n +2 | head -n 10 || true
        \(systemdBlock)
        \(dockerBlock)
        \(ecosystemBlock)
        printf "@@END\\n"
        """

        return POSIXShell.wrap(body)
    }
}
