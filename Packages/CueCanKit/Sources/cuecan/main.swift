// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

// The `cuecan` command-line tool, shipped at CueCan.app/Contents/Helpers/cuecan. `cuecan mcp` runs the MCP
// server Claude edits with; the same tools run as subcommands for the terminal and for scripts.
import Foundation

exit(await CuecanCommand.run(Array(CommandLine.arguments.dropFirst())))
