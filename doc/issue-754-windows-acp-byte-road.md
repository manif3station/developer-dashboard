# Issue 754: Windows ACP byte paths

Issue 754 restores one byte-to-wide conversion rule at the two Windows wide
filesystem boundaries in scope: `PageStore::_windows_reparse` and the native
directory watcher. Page identifiers stay UTF-8 bytes on disk, and filesystem
calls receive the exact byte path. The wide calls must interpret those bytes
through the active Windows ANSI code page (ACP), so neither may guess UTF-8 or
reinterpret unreadable UTF-8 bytes as Latin-1.

When `GetACP()` returns 65001, the reparse conversion uses Encode's `UTF-8`
name. It does not construct a `cp65001` alias, which is unavailable in the
Windows Encode environment covered by this ticket.

The page reparse guard reads the active code page, encodes flagged Perl text to
that code page, and decodes path bytes through it before calling
`GetFileAttributesW`. It continues to refuse a standing path when the wide
attribute lookup is unreadable, and it continues to reject a reparse-point
attribute. The watcher XS boundary now reads the product path as bytes and
converts them with `MultiByteToWideChar(CP_ACP, MB_ERR_INVALID_CHARS, ...)`
before calling `FindFirstChangeNotificationW`.

The contract covers the non-ASCII path bytes the product places on disk and
their exact interpretation through the active ACP, including CP1252 punctuation
and multibyte ACP names such as CP932. Names outside the active ACP are not
made visible or supported by this change. Linux and macOS path behavior is
unchanged.

Run the ticket test with:

```sh
prove -b -lv t/1276-issue754-windows-acp-byte-road.t
```

Linux runs pin deterministic CP1252 and CP932 conversion cases and the XS
source contract. The Windows workflow builds the native extension and runs the
same test against a real ACP-byte directory, a real junction, and
`FindFirstChangeNotificationW`. That workflow is the deciding runtime proof;
Linux results do not stand in for Windows evidence.
