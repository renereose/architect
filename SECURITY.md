# Security

## Reporting a vulnerability

Use GitHub's private vulnerability reporting: open the repository's Security tab, choose
"Report a vulnerability", and describe the problem and how to reproduce it. Please do not open a
public issue for a vulnerability.

## What is in scope

Architect runs on your Mac and does not open network ports. What it does that matters for security:

- It listens on local Unix sockets only: `hooks.sock` (hooks and MCP calls from agents) and the
  terminal daemon's socket, both in its data folder.
- It runs agents' commands in your terminals, as your user.
- It installs Claude Code hooks (`.claude/settings.local.json`) and an MCP server entry in every
  project folder you add.

Reports about these are in scope: another local user or process reaching a socket, an agent message
that makes the app do more than intended, or hooks and MCP entries written outside the project folder.
Problems in Claude Code, SwiftTerm or Monaco belong with those projects.
