### Changed

- For contributors, `AGENTS.md`'s Windows PowerShell 5.1 "Watch for" list names the BOM-less `.ps1`
  trap: 5.1 reads such a file in the ANSI code page, so a literal non-ASCII character is garbled in
  5.1 only. Keep `*.ps1` files ASCII and build such a character from its code point
  (`[char]0x00E9`); PSScriptAnalyzer's `PSUseBOMForUnicodeEncodedFile` warning flags the slip.
