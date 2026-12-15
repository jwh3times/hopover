### Changed

- Both restores add each Claude Code MCP server with `claude mcp add-json`, its settings on
  standard input, so a server whose header or env values, command or arguments hold `"`, `%`, `^`,
  `&`, `|`, `<`, `>` or `!` is added unchanged instead of being left on the to-do list. What the
  restore prints still counts the values and never shows them.

### Fixed

- A server Claude Code refuses to add now goes on the to-do list, by name, instead of only not
  being counted. So does a server whose name isn't letters, digits, `-`, `_` or `.`.
