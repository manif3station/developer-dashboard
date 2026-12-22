# Issue 784: Bare Windows Drive Home Paths

On Windows, a home value such as `D:` means the current directory associated
with drive D. It does not mean the drive root `D:\`. `PathRegistry` resolves
bare drive values at intake and provides `home_path` for children. Rooted
homes and drive-relative homes that already contain a path component keep
their spelling.

The central helpers are used by runtime roots, Doctor legacy roots, shared
skill libraries and node modules, the private helper resolver, static assets,
Folder and workspace discovery, source listing, Java source archive lookup,
Config expansion, EnvLoader expansion, and the web owner watcher.

Run the ticket-specific regression test with:

```sh
prove -lv -Ilib -Iblib/lib -Iblib/arch t/1282-issue784-bare-drive-home.t
```

The test includes lexical Win32 path checks on every host. Its native Windows
section uses a temporary directory mapped to an unused drive letter with
`subst`; it checks per-drive current-directory resolution, root canaries and
ACL preservation, then removes the mapping during cleanup. Linux results do
not verify native Windows filesystem or ACL behavior.
