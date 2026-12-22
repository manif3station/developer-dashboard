# UTF-8 collector labels in the prompt

The compiled prompt engine counts valid UTF-8 code points when deciding
whether collector text fits the tmux status width. It validates continuation
bytes and Unicode scalar limits before advancing through a sequence.

Malformed and truncated sequences are deterministic: each byte that cannot
start a complete scalar counts once. The helper stops at the string's NUL
terminator and does not inspect bytes after it. Valid UTF-8 labels and their
rendered output remain unchanged.

The engine and ticket pin share the portable helper definitions in
`xlib/Utf8Bounds.h`. Native Windows runs compile and exercise the helper
directly; Unix runs also exercise the complete tmux renderer path.

Run the ticket regression with:

```sh
prove -j 10 -q t/1252-issue714-utf8-bounds.t
```
