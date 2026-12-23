# Issue 764: CPAN Audit Guard Scope

The CPAN audit gate checks `app.psgi`, `bin`, `lib` and `share` for code that
would invalidate the Dancer2, XSendfile or File::Temp advisory dispositions.
Documentation and comments must not trigger those guards.

Before checking, `script/cpan-audit-project` creates a private source copy. The
copy omits POD, `.pod` files, text after `__END__` or `__DATA__`, full-line and
trailing comments, and JavaScript. It keeps the relevant activation syntax and
preserves line positions. Source symlinks are refused instead of followed. A
source-copy or grep error is reported as an unusable audit (exit status 4);
only a genuine match is a disposition failure (status 1).

The focused contract test is:

```sh
prove -Ilib -Iblib/lib -Iblib/arch t/1278-issue764-audit-guard-pod.t
```

The test stages documentation, comments, JavaScript and activation examples in
isolated trees, verifies the matching guard names the source file, and proves
the real checkout reaches the audit shim.
