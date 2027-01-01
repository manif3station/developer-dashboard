# Uneditable Standing Bookmarks

The web editor checks the destination on the server before it saves. If an
entry is standing on disk but the editor could not load it, Save, Play, and
autosave refuse the write and leave the entry unchanged. This also applies to
skill pages reached through bookmark aliases or direct skill routes.

The active runtime layer is the write target. A directory, symlink, or
non-directory ancestor there retains PageStore's existing HTTP 400 refusal,
even when a lower layer contains an uneditable entry. The lower entry is left
unchanged. The editor's uneditable-entry response is used only when the write
path itself is valid.

The focused regression coverage is in
`t/1257-issue725-uneditable-entry.t`; run it with:

```sh
prove -lv t/1257-issue725-uneditable-entry.t
```
