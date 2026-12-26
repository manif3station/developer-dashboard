# Issue 548: WebSocket Command Status

The command closing frame carries numeric-or-null `exit_code` and `signal`
fields. The browser resolves a command only when `exit_code` is zero; a
non-zero code or signal rejects it as a command failure, and unknown status
rejects as an error without inventing a code.

The collector status fallback retains the last valid managed rows and reads
unmanaged rows afresh. It now sorts the combined inventory with the same
priority, collector-order, and name rules as the valid indicator inventory.

Windows spawn retains each native process handle before resuming the child.
This preserves the real exit code for a fast child that exits before Perl
returns from spawn. Reaping or releasing the child closes that handle and any
associated Job Object. The focused regression lives in
`t/1173-issue548-missed-delta-false-success.t`.
