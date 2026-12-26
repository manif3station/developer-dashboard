# Issue 573: Session Revocation

Helper sessions are file-backed and bind to the effective account record's
session epoch. Password rotation, account removal, username reuse, and explicit
revocation make earlier sessions fail at the next admission check. Each
visible account copy has an independent epoch, so a session issued against a
different layer cannot cross-authorise after a layer-specific revoke. Failed
storage operations remain errors; an account copy that could not be cut is
reported as standing, and operators must retry revocation after storage
recovers.

`d2 auth list-sessions` prints usernames, expiry times, and only the first
eight characters of each session ID. It fails when an account needed to judge
the inventory is unreadable. `d2 auth revoke-sessions <username>` revokes one
account, while `d2 auth revoke-sessions --all` attempts every reachable
account copy. Prefix a literal reserved account name with `--`, for example
`d2 auth revoke-sessions -- --all`.

Logout ends only the presented session and keeps the account. Session-gated
WebSocket connections are checked about once a second and before each send.
After revocation, they leave their subscriptions and drain the refusal through
a bounded close; a blocked peer may miss the refusal, and receives no later
command output.

The focused acceptance proof is:

```sh
d2 exec prove -b -j 10 -lv t/1180-issue573-session-revocation.t
```
