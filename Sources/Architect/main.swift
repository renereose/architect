import AppKit

// One binary, four roles: the app, the background daemon that owns terminals, the MCP server agents start,
// and a self-check.
if CommandLine.arguments.contains("--daemon") {
    Daemon.run()
} else if CommandLine.arguments.contains("--mcp") {
    McpServer.run()
} else if CommandLine.arguments.contains("--check") {
    Check.run()
} else if let pid = HookServer.owner() {
    // Two copies on the same data would write over each other's projects, so this one only brings the other forward.
    // ponytail: the other copy listens about a second after it starts; a lock file if two starts that close ever happen
    print("Architect is already running (process \(pid)).")
    NSRunningApplication(processIdentifier: pid)?.activate()
} else {
    ArchitectApp.main()
}
