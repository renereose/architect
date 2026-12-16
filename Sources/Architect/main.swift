// One binary, four roles: the app, the background daemon that owns terminals, the MCP server agents start,
// and a self-check.
if CommandLine.arguments.contains("--daemon") {
    Daemon.run()
} else if CommandLine.arguments.contains("--mcp") {
    McpServer.run()
} else if CommandLine.arguments.contains("--check") {
    Check.run()
} else {
    ArchitectApp.main()
}
