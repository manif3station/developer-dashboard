#!/usr/bin/env perl
#
# t/1180-issue573-session-revocation.t
#
# Issue 573: helper session revocation. The defect, on the
# code this file was written against: a helper session is a
# file-backed bearer record valid for twelve hours, and the
# only checks ever made on it are that the record exists,
# that it has not expired, and that the remote address still
# matches. The account record is never read. So rotating a
# compromised password cuts nothing, removing the account
# cuts nothing while any other helper stands, re-adding a
# helper resurrects sessions the last-helper removal appeared
# to close, a registered Ajax route accepts a removed
# user's session with zero helper accounts and no API key,
# a live WebSocket connection keeps output and send past
# everything, an old session's logout deletes the replacement
# account that reused its username, logout itself deletes
# the account instead of ending the one session presented,
# there is no command to list or revoke sessions, and the
# auth commands print the stored salt and PBKDF2 hash whole.
#
# THE RULINGS PINNED HERE (Ryan, final for this issue).
# Account and epoch are checked every time a session is
# presented, beside an explicit revoke command; session ids
# are never listed whole. This file pins behaviour, not the
# mechanism: every valid session below is minted by a real
# login POST, bar the create cells at (12) whose whole point
# is the other minting seat, every event is the product's own
# account operation or the real d2 command, and no cell names
# a field, a file layout or a function the fix might choose -
# bar cell 30, which counts the ensure seats by name because
# the cost is the contract.
# The staged records are the legacy cell, which by definition
# is a record in the old shape, and the live expiry cell,
# where only the expiry time of a product-minted record is
# moved, proven field by field. No cell sleeps
# between a login and its revoking event, so an epoch that
# is only a one-second timestamp will not hold these pins;
# the epoch must really change on every cut.
#
# 1. Rotation (add-user again under the same name, new
#    password) cuts every issued session of that user at
#    once: the ordinary helper route, a registered Ajax
#    route, and WebSocket admission. A second helper stands
#    throughout, asserted, so the any-helper-exists check
#    can never mask the defect. The other user is untouched,
#    the new password logs in, the old one is refused.
# 2. Removal likewise, and re-adding a helper never
#    resurrects a cut session, the last-helper case
#    included: sole helper removed, a helper re-added, the
#    old session stays dead on both routes.
# 3. A registered Ajax handler is never invoked by a gone
#    account. This is asserted on the handler's side effect,
#    a marker file it appends to on every invocation, never
#    on the status code alone. The API key path is unchanged,
#    and a valid session on a registered route still works,
#    as the product stands today.
# 4. A live WebSocket connection is dropped on the
#    revocation sweep, in scope for this issue. THE BOUND:
#    10 seconds from the revoking operation returning. The
#    sweep cadence is the implementation's choice, but it
#    must act well inside 10 seconds: by that bound the
#    connection is closed by the server, or its output has
#    stopped (no tick in the 2.5 second window that starts
#    at the bound) and a send no longer reaches the command.
#    Output flowing before the event is asserted, the echo
#    send working before the event is asserted, and a
#    control connection for another user must keep streaming
#    through it all. Four live events are pinned: rotation;
#    logout, where the control is a second session of the
#    SAME user, so presented-only is proven on the wire and a
#    sweep that drops by username fails; removal, with a
#    second helper standing and streaming throughout and the
#    removal itself proven before the bound, so a sweep that
#    rechecks an epoch but never notices the account is gone
#    fails and the any-helper-exists check cannot mask it;
#    and expiry passing
#    while connected, which draws the same named envelope -
#    the text already says the login is no longer valid, and
#    a client needs no second vocabulary for the same state.
#    The expiry staging is named at its cell: a real login,
#    only the expiry time moved to 45 seconds out before the
#    connection is made (so a sweep holding the expiry it
#    admitted is given the real one), streaming proven
#    before it and seconds before it, then the bound from
#    the expiry itself.
#    THE DROP IS NAMED, in the vocabulary the wire already
#    has. Every frame is a JSON envelope of identity and
#    payload with a typed kind: output, closing, or refusal
#    with a refusal_kind of subscription or send (issue
#    389), and the browser client marks a subscription not
#    live on any refusal whose kind is not send. So the
#    sweep, before or instead of closing, sends one
#    envelope under an identity the connection held, kind
#    "refusal", refusal_kind "session_revoked", payload
#    "Session revoked: the helper login is no longer valid
#    - this connection is closed", and no command output
#    follows it in the stream. A close frame with a reason
#    was rejected: no client here reads a close reason,
#    while this envelope is routed, delivered and acted on
#    by the client as it stands. Admission keeps the
#    standing named refusal exactly - kind refusal,
#    refusal_kind subscription, the helper-login text,
#    under the attempted identity - asserted on the typed
#    fields, so a revoked session is never a silent close
#    and never told apart from no session by a new text.
# 5. Username reuse: the old session is dead and its logout
#    cannot delete the replacement account. Logout ends the
#    presented session only, keeps the account, and leaves a
#    second session of the same user standing; the revoke
#    command is the cut for all of them. NOTE for the fix:
#    keeping the account reverses the old throwaway-account
#    behaviour, so the older pins that assert logout removes
#    the account (the web app and tier routing suites) carry
#    the ruled amendment in this branch - the exact pins and
#    their measured reds are cited under NEIGHBOURS below. A refused session
#    deletion is pinned at (10), through the house storage
#    seam, after permission bits and a directory at the
#    record path were both shown to prove nothing.
# 6. No auth output prints a salt or a password hash, in any
#    mode. The auth command has no output modes to check:
#    add-user, list-users and remove-user take no format
#    flag and print one JSON shape each, verified in the
#    command core and the help catalog when this was written.
#    All three are driven for real and checked for the stored
#    values themselves, not only for the field names.
# 7. THE EXPLICIT COMMAND CONTRACT, fitted to the standing
#    d2 auth grammar (positional username, one JSON shape on
#    stdout, the remove-user shape {"removed": name}):
#      d2 auth revoke-sessions <username>
#          Revokes every session of that user, password
#          unchanged, account kept. Exits 0 and prints a JSON
#          object carrying "revoked_sessions": "<username>".
#          An unknown username is an honest error: a non-zero
#          exit and a message naming the user, never silent
#          success.
#      d2 auth revoke-sessions --all
#          Revokes every helper session standing. Exits 0 and
#          prints a JSON object carrying
#          "revoked_sessions": "all".
#      d2 auth list-sessions
#          Prints a JSON array of the standing sessions, each
#          entry carrying "username", "expires_at" and
#          "session_id_prefix": the first 8 characters of the
#          session id and no more. A session id is the bearer
#          token itself, so the whole id must never appear in
#          any auth output, revoke output included.
#    At the baseline none of these commands exists and an
#    unknown auth action exits 0 in silence, so every cell
#    below asserts the output shape or the behavioural cut,
#    never the exit code alone, and the file completes.
# 8. A legacy session record without the epoch fails closed:
#    everyone logs in again at upgrade. The staged record is
#    unexpired, remote-matched and names a standing account,
#    so only the missing epoch can refuse it.
# 9. Revocation never fails silently. THE JUDGEMENT, used
#    in every cell: if an operation reports success the
#    session must be dead; if it cannot make the session
#    dead it must say so, non-zero and in words. An unknown
#    user is non-zero, named, and cuts nothing. A corrupt
#    session record and a corrupt account record each fail
#    closed at check time as an invalid session - the 401
#    challenge, never an exception out of the request (at
#    the baseline the corrupt session crashes the request
#    and the corrupt account is never read, so it serves a
#    200). A corrupt record beside the target, and a
#    corrupt account at revoke time, draw either a dead
#    session or a loud non-zero, never exit 0 beside a live
#    one. A rotation whose account write storage refuses -
#    the write an epoch bump depends on, refused at its
#    rename - already dies in words at the baseline, so
#    that cell is a guard, labelled one, with the old
#    record proven standing behind the error. The real
#    command gets the same treatment where an in-process
#    seam cannot reach it: a module loaded into every perl
#    of the CLI chain through PERL5OPT (the t/1037 witness
#    shape) refuses named renames and unlinks with EACCES,
#    its refusals and its loads asserted, each home warmed
#    first so the seamed run is the revoke alone. One revoke
#    against an unwritable users and sessions store, and one
#    exact epoch-bump rename refused under --all. EVERY
#    seamed staging carries its own witness in the real d2
#    chain in its own home - add-user and remove-user refused
#    under the unwritable staging's fragments, that exact
#    account rename refused for the bump - and a verdict's
#    loud escape requires a refusal logged during that run,
#    so no cell passes because a seam never bit; the
#    witnesses are standing commands, not the revoke, since
#    an epoch fix never unlinks a session and a
#    session-deleting fix never renames an account. The
#    in-process deletion seam already probes its own unlink,
#    the rotation rename guard is self-proving (unrefused, it
#    succeeds and the cell reds), and the corrupt-record
#    cells carry no seam. THE --all
#    CONTRACT, chosen here: best effort, then loud. Revoking
#    everyone is an incident response, so one corrupt or
#    unwritable account must neither leave every other
#    session live nor be swallowed: --all cuts every session
#    that can be cut and still exits non-zero in words -
#    never exit 0, never a first-failure abort. Collect the
#    failures, finish the sweep, report them; that is the
#    plain implementation. A fix that cuts sessions without
#    needing the refused write passes with everyone dead.
# 10. The logout deletion seam. THE CONTRACT is a
#    disjunction on purpose: never silent success while
#    the presented session still works. Deleting the
#    record and failing loudly when the unlink is refused
#    passes; making the session dead another way, by an
#    epoch or tombstone that lands, passes; the clean 302
#    with the cookie expired beside a live session fails.
#    Loud is an exception out of the route, a 5xx, or a
#    non-redirect body naming the failure. Whether the
#    other sessions survive a FAILED logout is not pinned:
#    an epoch fallback cutting them all is a safe answer to
#    a store that will not delete. The seam is the house
#    CORE::GLOBAL override (t/450, t/67), refusing one
#    exact unlink with EACCES, the refusal itself asserted
#    as a premise with the session live behind it.
#    Permission bits do not refuse root, the state
#    directory re-hardens its mode to 0700 on every lookup
#    so a read-only sessions root repairs itself, and a
#    directory at the record path is skipped by the store
#    -f check so the session reads as already gone.
# 11. Layered roots. A session and account minted while
#    the home layer stood alone, then a project layer over
#    them: a write-root rotation and a removal each cut
#    the inherited session, and so does rotating a
#    write-root account whose session record stands in the
#    inherited root. Layering is proven by paths - two
#    roots each, the record in the inherited one only -
#    never assumed. A scan or tombstone of the write root
#    alone fails these cells.
# 12. The create-minted session. The neighbours mint sessions
#    through SessionStore create directly against a standing
#    account, so that seat is pinned, not merely warned
#    about: three distinct create-minted sessions validate,
#    and rotation, removal and the revoke command each cut
#    one. An epoch bound only on the login route fails here
#    by name instead of breaking the older suites sideways.
#
# 13. Removal order across layers. A home session cut by a
#    project rotation, then a removal whose inherited unlink
#    storage refuses: the failure is loud, and the session
#    and the old password stay dead. Deleting the effective
#    record first resurrects both behind the error.
# 14. Revoke reaches every visible copy (ruled): a revoke,
#    and --all, run in a project context cut an inherited
#    session in a home-rooted context too, home proven to
#    accept it before. Rotation scope is not in this issue.
# 15. Unreadable logout. A session record that cannot be
#    opened at logout: loud failure, or the cookie dead
#    once readable again - never a clean redirect beside a
#    session that works again.
# 16. No handle open at the rename. Revoking rewrites an
#    account record by renaming a staging file over it, and
#    on Windows a file a process still holds open cannot be
#    renamed over, so the record's own read handle must be
#    closed before that rename. Linux and macOS rename over
#    an open file happily, so there the rename seam witnesses
#    the handles this process holds to the destination at
#    the moment of the rename, by device and inode, its own
#    probe proven first; on a Windows proof leg the same
#    cell is the behaviour itself - the revoke must succeed
#    and the session be dead, which a held handle refuses.
# 17. The first login after upgrade keeps the account in
#    its own layer. An epoch-less home account - the
#    stretched shape and the old single-round shape alike -
#    first logged in under a project layer must not become
#    an independent project grant: a home-only revoke and a
#    home-only removal afterwards still cut the session
#    that login minted, and removal leaves no password
#    standing in the project. Rotation scope stays out of
#    this issue, as cell 14 states.
# 18. --all certifies nothing it did not see. A standing
#    users root storage will not open is not an absent one:
#    --all either cuts the session behind it as well, or
#    exits non-zero in words with every cuttable session
#    cut - never exit 0 beside a session its enumeration
#    skipped. A corrupt or unreadable record was already
#    loud at cell 9; the hole is the directory itself.
#    JUDGED, NOT PINNED: logout over an unreadable record
#    deletes by the presented id alone, so a stolen cookie
#    from the wrong address can end that one session while
#    its record cannot be read. A readable record is never
#    so deleted - the address mismatch stands - so the
#    reach is a forced login again for a session already
#    unusable in that context, no access and no account.
#    That is the ruled cell 15 trade, not a defect pin.
#    The whole-record race is a separate ticket and no
#    cell here folds it in.
#
# 19. Cannot-tell is not absent. A nearer account copy storage
#    cannot judge - stat failing, not with ENOENT, the name
#    standing - governs: a session a rotation cut stays dead
#    at check time, no exception, and login never falls
#    through to the deeper old password. Staged as a symlink
#    loop where the record stood, the one cannot-tell a test
#    can make honestly as root (ELOOP for an unsearchable
#    ancestor's EACCES, -f and -e false beside a standing
#    name), the real record kept aside and restored. Any
#    classifier that calls ENOENT alone absent passes.
# 20. A revoke and a removal beside an indeterminate copy are
#    loud, non-zero and in words - never exit 0 certifying a
#    copy a file test dropped from the list, its password and
#    epoch live again the moment it can be judged, proven by
#    restoring it.
# 21. --all certifies nothing it could not judge either: a
#    users root that can be neither opened nor judged (cell 18
#    was a root a file test could still see) is loud, and a
#    readdir error - undef with errno standing, seamed in the
#    real chain with its own witness - is never read as an
#    empty root, the cuttable session cut either way.
# 22. list-sessions is never silently incomplete: a sessions
#    root it cannot open draws a loud non-zero or the
#    incompleteness named, never a clean empty list, exit 0,
#    beside a live session.
# 23. A malformed epoch. THE CONTRACT: login over a record
#    whose epoch is not a string - an array, an object -
#    either repairs the epoch and the session it mints stands,
#    or fails in words; never a 302 carrying a session born
#    dead.
# 24. A mistyped auth action (the singular revoke-session) is
#    a non-zero error in words, never silent success beside
#    the session it was meant to cut.
#    Cells 19 to 24 measured at d1a9ca62 on this VM, twice
#    identical: 225 cells in all, the ten new verdicts red -
#    the cut session served 200, the old password 302, both
#    skipped-copy commands and both --all stagings exit 0,
#    the listing an empty array at exit 0, both malformed
#    logins 302 with a dead session, the typo silent at exit
#    0 - every new premise, witness and guard green, 177
#    green and the same 38 socket cells skipped by name.
#    Where no symlink loop can be staged (Windows), the three
#    loop blocks skip by name, 5, 5 and 4 cells; the readdir,
#    listing, malformed-epoch and typo cells run everywhere.
#
# 25. Layer discovery is not a classifier bypass. A discovered
#    project layer - the working directory under the project,
#    never an environment layer - whose directory storage cannot
#    judge never enters the roots under a directory test, so
#    login falls through to the deeper password and a revoke and
#    --all certify over a shadow they never saw. The copies
#    diverge honestly (the project account created alone, the
#    home one in a context that cannot see the project), so cell
#    29's rotation sync cannot mask the seat, and the healthy
#    premise proves the layer seen and governing first. Fail
#    closed at login, loud at both commands.
# 26. The session store's own file tests. An indeterminate
#    nearer session copy fails closed at check time, never the
#    deeper copy served; logout beside an indeterminate deeper
#    copy is loud, or the cookie dead once it can be judged
#    again - the cell 10 disjunction, a delete that ends the
#    unjudgeable name itself credited.
# 27. Neither listing drops a record in silence. A corrupt
#    account beside a healthy one, a corrupt session likewise,
#    and a users root that will not open (seamed, the refusal
#    logged in that run) each draw a loud non-zero or the
#    incompleteness named - the account by name, a session never
#    by its whole id.
# 28. The command grammar certifies no typo: remove-user of an
#    unknown username is non-zero in words, and an extra argument
#    after the revoke target (revoke-sessions alice --all) is
#    loud and prints no success shape, never one user cut under
#    a --all the operator typed. Whether that user was cut before
#    the refusal is not pinned.
# 29. ROTATION EVERY VISIBLE COPY (ruled, superseding the scope
#    line at cells 14 and 17). An inherited home account, its
#    home session live, rotated by the real add-user in the
#    project: at home the session is dead, the old password
#    refused and the new one works, and the new one works in the
#    project too. Cell 11 already pins the write-root record, so
#    the fix asked for is that record plus every other visible
#    copy brought with it.
# 30. THE RECHECK READ PATH ENSURES NOTHING, the Windows sweep
#    cost pinned where Linux can measure it. The sweep and the
#    send recheck judge every session-bound client through one
#    path, the cookie record then the account judgement, about
#    once a second per client; today that read ensures state
#    directories per layer and the home runtime directory per
#    judgement, and on Windows every ensure reaches an uncached
#    icacls DACL read. THE CONTRACT, exact: after one warm
#    judgement, twenty judgements of that path in a two-layer
#    context make zero calls to either ensure seat, counted at
#    the seats themselves with the counter witnessed first. The
#    sweep is only observable with sockets, so the judgement path
#    it calls is what is pinned, named so; a cache inside an
#    ensure seat does not pass, deliberately. A revoke between
#    judgements is seen at once, so no verdict, account or root
#    cache past a cut passes either.
#    Cells 25 to 30 measured at e2e65351 on this VM, twice
#    identical: 257 cells in all, the fourteen new verdicts red -
#    the deeper password 302 through the unjudgeable layer, both
#    commands exit 0 over it, the deeper session served 200, the
#    clean logout beside a session live again at 200, both
#    listings clean at exit 0 and the skipped users root an empty
#    array, the typo removed and the one user revoked at exit 0,
#    the home session 200 and the old password 302 after the
#    project rotation with the new one 401 at home, and 120 state
#    ensures plus 40 runtime ensures inside twenty rechecks -
#    every new premise, witness and guard green, 205 green and
#    the same 38 socket cells skipped by name. Where no symlink
#    loop can be staged (Windows), the two new loop blocks skip
#    by name, 6 and 7 cells; the listing, grammar, rotation and
#    recheck-cost cells run everywhere.
#
# MULTI-SESSION, throughout: one user is several browsers.
# Three real logins each for rotation, removal and logout,
# three users by two or three sessions for the command -
# revoke one user cuts all of that user and nobody else,
# --all cuts every session of every user, logout leaves
# the other two standing, and a fresh login works after
# every cut. Every premise proves the sessions distinct
# and live before the event.
#
# NEIGHBOURS, run at a80f8f52 on this VM before these pins
# were extended: t/03-web-app.t 560 tests PASS;
# t/125-logout-login-tier-routing.t 42 tests PASS;
# t/1051-websocket-command-session-gate.t and
# t/1077-websocket-loopback-command-session.t 24 tests
# together PASS (this VM presents no non-loopback peer, so
# their non-loopback blocks are not exercised here). No
# neighbour was edited then. THE PINS THE LOGOUT RULING
# REVERSES, exactly three assertions, now amended in this
# branch to logout keeping the account, the session-record
# removal assertions beside them untouched, counts
# unchanged: t/03 test 551, "helper logout keeps helper
# account (issue 573)"; t/125 test 16, "loopback logout
# keeps the helper account (issue 573)"; t/125 test 28,
# "helper logout keeps the helper account (issue 573)".
# Measured at the baseline on this VM: t/03 560 tests, test
# 551 the only red; t/125 42 tests, tests 16 and 28 the
# only reds. ONE downstream staging change, forced by the
# ruling and named in the file: t/125's helper-tier block
# opens on the silent challenge before any helper exists, a
# premise the account-deleting logout used to leave behind,
# so the loopback account is now removed explicitly after
# its block. Nothing in t/03 downstream read the account as
# gone. t/101 and t/105 carry the old behaviour in comments
# alone and assert the 302; they were not edited. GUARDS THAT MUST STAY
# GREEN, and two constraints they put on the fix. The tier
# destinations, redirect bodies, expired cookie, login
# challenge, cross-site logout refusal and the WebSocket
# gate with its loopback exemption and standing refusal
# text all stand. First constraint: the neighbours mint
# sessions through SessionStore create directly, against
# a standing account (t/03 line 2549, t/125 lines 139 and
# 181, t/1051 line 131, t/1077 line 206), so a session so
# minted must still validate - the epoch is bound where
# the record is created, not only on the login route, or
# those suites break for a reason that is not the ruling -
# pinned directly at (12) above.
# Second: t/03 test 552 and t/125 lines 154 and 207 assert
# logout removes the session record itself, so a fix that
# only tombstones or epoch-bumps a normal logout must
# amend those too, knowingly. list-users must keep naming
# the username (t/05, t/1037, read, not run here).
#
# Harness: the hermetic App->handle shape of the tier routing
# suite for HTTP (the ordinary route is the dashboard home
# route itself; streamed Ajax bodies are drained through
# their writer, the way the route layer does, so the handler
# really runs), the real bin/d2 in a throwaway home for the
# commands, and the non-loopback presentation of the
# WebSocket session suites with Local::WebSocketProbe for the
# socket cells, skipping by name with an exact count where a
# machine has no reachable non-loopback interface. The
# environment is scrubbed before any product module loads -
# the whole DEVELOPER_DASHBOARD_ and DD_ prefixes bar the
# harness DD_TEST_MODE, at the scrub below - because this
# file removes accounts by name and an inherited config,
# overlay, state or layer root would aim those removals at
# a real dashboard. The socket skip line is drawn at the
# upgrade response: no threads, no interface, no TCP, or no
# HTTP status line back is an environment and skips by name,
# while a WebSocket module that will not load on a threaded
# perl is one red cell, and any status line at all makes a
# missing or wrong admission refusal the product's red,
# never a skip - a 101 followed by a silent close included.
# A live send is asserted on the echo command's own input
# marker beside its output, so output stopping while input
# still reaches the command fails.
#
# Baseline at 944bba44 with these cells, measured on this
# VM, twice identical: 165 cells, 46 red, 81 green, 38
# skipped by name - the WebSocket set after the
# server-start cell, this VM presenting no non-loopback
# peer: its interface address answers TCP through the
# gateway and no HTTP response to the upgrade ever comes
# back, measured on the wire (39 socket cells in all, so a
# machine with no threads or no interface skips 39, a
# module that will not load reds one and skips 38, and a
# failed presentation premise reds one and skips 37).
# Every revocation cell
# red, every premise, guard and seam witness green, the
# file completes. The socket cells were proven in a scratch
# copy, deleted after, differing only in the peer decision
# forced non-loopback with the logins bound to the address
# really presented: 165 cells, no skips, 61 red, all
# premises and controls green, the fifteen socket
# revocation cells red - rotation and removal at admission,
# the typed admission refusal, and for live rotation, live
# logout, live removal and live expiry alike the drop, its
# session_revoked envelope, and the send after the bound -
# the same-user logout control, the second helper through
# the removal, and the expiry control still streaming.
# That forcing stands in no committed test. The isolation
# and skip-honesty round was measured the same way, scratch
# copies deleted after: forced non-loopback against the fix,
# 165 cells, no skips, all green, the input marker included;
# a 101 upgrade with no refusal behind it red the premise
# alone and skipped 37; a module that will not load red one
# and skipped 38; and the whole file under a poisoned
# environment - config, overlay, state, bookmarks, layers,
# server, Ajax and child settings all aimed at a scratch
# dashboard holding sentinel accounts under this file's own
# usernames - passed 165 with the sentinel tree byte
# identical, while the same config setting unscrubbed really
# does move the users root into that tree.
#
# HOW TO USE: prove -b t/1180-issue573-session-revocation.t

use strict;
use warnings;

# Storage refusal seams (the silent-fail and deletion cells
# below). The CORE::GLOBAL overrides must exist before the
# modules under test are compiled, so the product's own
# unlink and rename calls resolve through them - the house
# pattern of t/450 and t/67. A failure is injected only for
# an exact path registered in one of these hashes, with
# EACCES, and every other call passes through untouched.
# This is the honest seam for a refused deletion: permission
# bits do not refuse root, some legs run as root, the state
# directory re-hardens its own mode to 0700 on every lookup
# so a read-only sessions directory repairs itself, an
# immutable attribute is not permitted in every environment,
# and a directory staged at the session path is skipped by
# the store's own -f check, so the session reads as already
# gone and the cell would prove nothing. The override makes
# the one syscall the product depends on refuse, while the
# record stays readable and the session stays live.
our ( %FAIL_UNLINK_573, %FAIL_RENAME_573, %FAIL_OPEN_573, %SEAM_BIT_573,
    %WITNESS_RENAME_573, %RENAME_OPEN_573 );

BEGIN {
    *CORE::GLOBAL::unlink = sub (@) {
        my @refused = grep { $FAIL_UNLINK_573{$_} } @_;
        if (@refused) {
            $SEAM_BIT_573{$_}++ for @refused;
            my @keep = grep { !$FAIL_UNLINK_573{$_} } @_;
            CORE::unlink(@keep) if @keep;
            $! = 13;
            return scalar @keep;
        }
        return CORE::unlink(@_);
    };
    # The rename witness (cell 16): for one registered
    # destination, how many handles this process holds open
    # to that very file - same device and inode - at the
    # moment of the rename. Unix only, by fstat over the
    # descriptor table; on Windows, where a held handle
    # refuses the rename outright, the behaviour is the
    # witness and this records nothing.
    require POSIX;
    my $open_handles_to = sub {
        my ($path) = @_;
        return if $^O eq 'MSWin32';
        my @want = stat $path;
        return if !@want || !$want[1];
        my $held = 0;
        # Enumerate the open descriptors, never scan a guessed
        # bound: a busy leg can hold handles above 1023.
        my @fds;
        for my $dir ( '/proc/self/fd', '/dev/fd' ) {
            if ( opendir my $dh, $dir ) {
                @fds = grep { /\A[0-9]+\z/ } readdir $dh;
                closedir $dh;
                last;
            }
        }
        if ( !@fds ) {
            my $max = eval { POSIX::sysconf( POSIX::_SC_OPEN_MAX() ) };
            return if !$max;
            @fds = 0 .. $max - 1;
        }
        for my $fd ( @fds ) {
            my @got = POSIX::fstat($fd);
            $held++ if @got && $got[0] == $want[0] && $got[1] == $want[1];
        }
        return $held;
    };
    *CORE::GLOBAL::rename = sub ($$) {
        if ( $FAIL_RENAME_573{ $_[1] } ) {
            $! = 13;
            return 0;
        }
        if ( $WITNESS_RENAME_573{ $_[1] } ) {
            my $held = $open_handles_to->( $_[1] );
            $RENAME_OPEN_573{ $_[1] } = $held
              if defined $held
              && ( !defined $RENAME_OPEN_573{ $_[1] } || $held > $RENAME_OPEN_573{ $_[1] } );
        }
        return CORE::rename( $_[0], $_[1] );
    };
    # The unreadable-record seam (cell 15), the t/450 shape:
    # one exact path refuses open with EACCES, everything else
    # passes through. A bareword handle reaches a "*" prototype
    # as a plain string, which CORE::open refuses under strict
    # refs, so it is resolved to the caller's glob first.
    require Symbol;
    *CORE::GLOBAL::open = sub (*;$@) {
        if ( defined $_[0] && !ref $_[0] ) {
            my $glob = Symbol::qualify_to_ref( $_[0], scalar caller );
            return CORE::open($glob) if @_ == 1;
            return CORE::open( $glob, $_[1] ) if @_ == 2;
            return CORE::open( $glob, $_[1], @_[ 2 .. $#_ ] );
        }
        if ( @_ >= 3 && defined $_[2] && !ref $_[2] && $FAIL_OPEN_573{ $_[2] } ) {
            $SEAM_BIT_573{ $_[2] }++;
            $! = 13;
            return 0;
        }
        return CORE::open( $_[0] ) if @_ == 1;
        return CORE::open( $_[0], $_[1] ) if @_ == 2;
        return CORE::open( $_[0], $_[1], @_[ 2 .. $#_ ] );
    };
}

# Environment isolation, before any product module loads and
# before any fixture exists. This file removes helper
# accounts by name, so an inherited setting that redirects a
# root would aim those removals at a real dashboard:
# DEVELOPER_DASHBOARD_CONFIGS and _CONFIG_OVERLAY replace
# the config root the auth users live under, _STATE_ROOT the
# sessions, _RUNTIME_LAYERS the whole layer chain,
# _BOOKMARKS the dashboards, and the dynamic _PATH_<name>
# and _FILE_<name> families (Folder.pm, File.pm) any named
# path. The rest of the audited surface (lib, share, bin,
# app.psgi) cannot be trusted inherited either: _WEB_HOST,
# _WEB_PORT, _WEB_SSL, _WEB_WORKERS and _WEB_SERVICE aim
# the server; _REPO_LIB, _RUNNING_HELPER and _ENTRYPOINT
# aim child processes at other code; _AJAX_PARAMS,
# _AJAX_PARAMS_FILE, _AJAX_QUERY_STRING_FILE and
# _AJAX_SINGLETON feed the Ajax child; _SSL_PROXIED and
# _ALLOW_TRANSIENT_URLS change the auth surface itself;
# _CHECKERS, _COMMAND, _MAIN_GATE, _LIFETIME_PID,
# _ENV_AUDIT, _DEVELOPER_DASHBOARD_INHERITED_ENV_KEYS, the
# _COLLECTOR_, _LOOP_, _SKILL_, _SYSTEM_MENU_ and
# _RUNTIME_ poll families, _DEPENDENCY_MANIFEST,
# _INSTALL_STACK, _PROGRESS, _RESULT_INLINE_MAX,
# _RESTART_TIME_BUDGET, _SKIP_SKILL_REGISTRY,
# _SSL_WATCHDOG_LOG, _TMUX_STATUS and
# _MIN_DASHBOARD_COMMAND_INTERVAL_SECONDS all steer a
# child or a sweep; DD_STATE_ROOT_USER namespaces the
# shared state base, DD_PRODUCT_STEWARD_* claims another
# process owns the temp trees, and the DD_TEST_OS and
# distro and ACL simulation hooks misstate the machine. A
# list would rot the day the product reads one more, so the
# whole prefix goes, with the unprefixed reads that can aim
# a request beside it. Two things stay, deliberately:
# DD_TEST_MODE, the harness switch that only stops the
# Windows owner-only ACL lock blocking a leg and redirects
# nothing, and this file's own DD573_* seam variables,
# which match neither prefix and are set locally below.
# HOME is set to a throwaway home before every fixture and
# outranks USERPROFILE and HOMEDRIVE/HOMEPATH in both
# PathRegistry and bin/d2, and PWD is only an untrusted
# candidate verified against the real directory, so those
# need no clearing.
BEGIN {
    delete @ENV{
        grep { /\A(?:_?DEVELOPER_DASHBOARD_|DD_)/ && $_ ne 'DD_TEST_MODE' }
          keys %ENV
    };
    delete @ENV{qw(
        SERVER_STARTER_PORT _PORT QUERY_STRING
        TMUX WORKSPACE_REF TICKET_REF
    )};
}

use Capture::Tiny qw(capture);
use Config ();
use Cwd qw(abs_path);
use Digest::SHA qw(sha256_hex);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir tempfile);
use Fcntl ();
use FindBin qw($Bin);
use IO::Socket::INET ();
use Errno ();
use JSON::XS ();
use IO::Select ();
use IPC::Open3 qw(open3);
use Symbol qw(gensym);
use POSIX qw(strftime);
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, '..', 'lib' );
use lib File::Spec->catdir( $Bin, 'lib' );

use Developer::Dashboard::ActionRunner;
use Developer::Dashboard::Auth;
use Developer::Dashboard::CLI::Help ();
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::WebSocket ();
use Local::WebSocketProbe;

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $SOURCE_CHECKOUT = -e File::Spec->catfile( $REPO, '.git' );
my $JSON = JSON::XS->new->allow_nonref->canonical;

# Child processes this file causes - the saved Ajax handler
# and the real d2 - must load this checkout, however the file
# itself was invoked. The checkout lib goes first, the built
# arch directory beside it for the compiled part.
{
    my @front = (
        File::Spec->catdir( $REPO, 'lib' ),
        File::Spec->catdir( $REPO, 'blib', 'arch' ),
    );
    $ENV{PERL5LIB} = join( $Config::Config{path_sep},
        @front, defined $ENV{PERL5LIB} && $ENV{PERL5LIB} ne '' ? $ENV{PERL5LIB} : () );
}

$SIG{PIPE} = 'IGNORE';

my $HELPER_HOST = 'helper.example:7890';
my $REMOTE      = '203.0.113.5';
my $WS_BOUND    = 10;

{
    package Local::Issue573::RevokedSessionStore;
    sub from_cookie { return; }
}

{
    package Local::Issue573::ThrowingSessionStore;
    sub from_cookie {
        my ($self) = @_;
        $self->{calls}++;
        die "stored expiry cannot be parsed\n";
    }
}

{
    package Local::Issue573::SlowSessionStore;
    sub from_cookie {
        my ($self) = @_;
        ${ $self->{clock} } += $self->{delay};
        return;
    }
}

{
    package Local::Issue573::AliasPathRegistry;
    sub users_roots { return @{ $_[0]->{roots} } }
}

{
    package Local::Issue573::SessionPathRegistry;
    sub sessions_roots { return @{ $_[0]->{roots} } }
}

{
    my @actions = Developer::Dashboard::CLI::Help::actions_for('auth');
    ok( ( grep { $_ eq 'list-sessions' } @actions )
          && ( grep { $_ eq 'revoke-sessions' } @actions ),
        '(7) auth action inventory includes both session commands' );
    my @help_request = Developer::Dashboard::CLI::Help::help_request(
        command => 'auth', args => [ 'help', '--' ],
    );
    is_deeply( \@help_request, [ 'auth', undef ],
        'auth help before the separator remains a help request' );
}

{
    my $base = tempdir( CLEANUP => 1 );
    my $home_users = File::Spec->catdir( $base, 'home', 'config', 'auth', 'users' );
    my $project_users = File::Spec->catdir( $base, 'project', 'config', 'auth', 'users' );
    my $paths = bless {
        roots => [ $home_users, $project_users, $home_users ],
    }, 'Local::Issue573::AliasPathRegistry';
    my $auth = bless { paths => $paths }, 'Developer::Dashboard::Auth';
    my @candidates = $auth->_user_file_candidates('overlay_user');
    is( scalar @candidates, 2,
        'overlay alias keeps one effective account path per physical root' );
    my @lock_roots;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Auth::_try_account_lock = sub {
            push @lock_roots, $_[1];
            return 'lock-held';
        };
        $auth->_account_write_locks( \@candidates );
    }
    is( $lock_roots[0], $home_users,
        'overlay alias selects the true home-end lock root from the undiscarded root order' );
    make_path( $home_users, $project_users );
    wfile( File::Spec->catfile( $home_users, 'overlay_user.json' ),
        $JSON->encode( { username => 'overlay_user', session_epoch => 'overlay-epoch' } ) );
    my @revoke_lock_roots;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Auth::_account_lock = sub {
            push @revoke_lock_roots, $_[1];
            return 'lock-held';
        };
        local *Developer::Dashboard::Auth::_store_user_record = sub { return 1 };
        $auth->revoke_sessions('overlay_user');
    }
    is( $revoke_lock_roots[0], $home_users,
        'named revocation uses the same home-end lock root as account rotation and removal' );
    @revoke_lock_roots = ();
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Auth::_account_lock = sub {
            push @revoke_lock_roots, $_[1];
            return 'lock-held';
        };
        local *Developer::Dashboard::Auth::_store_user_record = sub { return 1 };
        $auth->revoke_sessions( 'overlay_user', roots => [ $home_users, $project_users, $home_users ] );
    }
    is( $revoke_lock_roots[0], $home_users,
        'bulk revocation preserves the supplied home-end root before deduplicating account copies' );

    my $shared_user_file = File::Spec->catfile( $project_users, 'shared_lock_user.json' );
    wfile( $shared_user_file,
        $JSON->encode( { username => 'shared_lock_user', session_epoch => 'shared-lock-epoch' } ) );
    my $project_only_auth = bless {
        paths => bless( { roots => [$project_users] }, 'Local::Issue573::AliasPathRegistry' ),
    }, 'Developer::Dashboard::Auth';
    my $layered_auth = bless {
        paths => bless( { roots => [ $project_users, $home_users ] }, 'Local::Issue573::AliasPathRegistry' ),
    }, 'Developer::Dashboard::Auth';
    my ( @project_lock_roots, @layered_lock_roots );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Auth::_try_account_lock = sub {
            push @project_lock_roots, $_[1];
            return 'lock-held';
        };
        $project_only_auth->_account_write_locks( [$shared_user_file] );
    }
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Auth::_try_account_lock = sub {
            push @layered_lock_roots, $_[1];
            return 'lock-held';
        };
        $layered_auth->_account_write_locks( [$shared_user_file] );
    }
    ok( ( grep { $_ eq $project_users } @project_lock_roots )
          && ( grep { $_ eq $project_users } @layered_lock_roots ),
        'every writer of one physical account copy takes that copy layer lock across root-chain shapes' )
      or diag( 'project-only locks: ' . join( ', ', @project_lock_roots )
          . '; layered locks: ' . join( ', ', @layered_lock_roots ) );

    my @backfill_lock_roots;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Auth::_account_lock = sub {
            push @backfill_lock_roots, $_[1];
            return 'lock-held';
        };
        local *Developer::Dashboard::Auth::_record_still_stands = sub { return 1 };
        local *Developer::Dashboard::Auth::_store_user_record = sub { return $_[1] };
        $layered_auth->_ensure_session_epoch(
            { username => 'shared_lock_user', session_epoch => undef }, $shared_user_file );
    }
    ok( ( grep { $_ eq $project_users } @backfill_lock_roots ),
        'login epoch backfill takes the owning layer lock for its physical account copy' )
      or diag( 'login backfill locks: ' . join( ', ', @backfill_lock_roots ) );

    my @revoke_owner_lock_roots;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Auth::_account_lock = sub {
            push @revoke_owner_lock_roots, $_[1];
            return 'lock-held';
        };
        local *Developer::Dashboard::Auth::_store_user_record = sub { return 1 };
        $layered_auth->revoke_sessions('shared_lock_user');
    }
    ok( ( grep { $_ eq $project_users } @revoke_owner_lock_roots ),
        'session revocation takes the owning layer lock for its physical account copy' )
      or diag( 'revoke locks: ' . join( ', ', @revoke_owner_lock_roots ) );

    my $rootless_auth = bless {
        paths => bless( { roots => [] }, 'Local::Issue573::AliasPathRegistry' ),
    }, 'Developer::Dashboard::Auth';
    my ( @rootless_backfill_locks, @rootless_write_locks );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Auth::_account_lock = sub {
            push @rootless_backfill_locks, $_[1];
            return 'lock-held';
        };
        local *Developer::Dashboard::Auth::_record_still_stands = sub { return 1 };
        local *Developer::Dashboard::Auth::_store_user_record = sub { return $_[1] };
        $rootless_auth->_ensure_session_epoch(
            { username => 'shared_lock_user', session_epoch => undef }, $shared_user_file );
    }
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Auth::_try_account_lock = sub {
            push @rootless_write_locks, $_[1];
            return 'lock-held';
        };
        $rootless_auth->_account_write_locks( [$shared_user_file] );
    }
    is_deeply( \@rootless_backfill_locks, \@rootless_write_locks,
        'epoch backfill and account writes share the file-owner lock when root discovery is empty' );
}

{
    my $auth = bless {}, 'Developer::Dashboard::Auth';
    my $session = {
        username      => 'strict_reader',
        session_epoch => 'epoch-for-strict-reader',
    };
    my $read_count = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::Auth::get_user = sub {
        $read_count++;
        die "account record became unreadable\n";
    };
    my $ok = eval { $auth->session_stands( $session, strict => 1 ); 1 };
    ok( !$ok && $@ =~ /account record became unreadable/,
        'list-sessions strict standing checks expose an account read failure' );
}

{
    my @clients;
    my @files;
    for my $index ( 1 .. 2 ) {
        my ( $fh, $path ) = tempfile();
        push @files, $path;
        push @clients, {
            fd                       => 573100 + $index,
            sock                     => $fh,
            phase                    => 'open',
            session_bound            => 1,
            session_bound_identity   => "ws:malformed-expiry-$index",
            cookie                   => "dashboard_session=malformed-expiry-$index",
            peer                     => '203.0.113.5',
            subs                     => {},
            out                      => '',
        };
    }
    my $store = bless { calls => 0 }, 'Local::Issue573::ThrowingSessionStore';
    my $state = {
        clients => { map { $_->{fd} => $_ } @clients },
        sessions => $store,
        auth => bless( {}, 'Local::Issue573::RevokedAuth' ),
        session_sweep_at => 90,
        producers => {},
        cfg => { liveness_seconds => 45 },
    };
    my $now = 91;
    my @warnings;
    my $sweep = Developer::Dashboard::WebSocket->can('_sweep_session_bound');
    {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        local *Developer::Dashboard::WebSocket::_monotonic_now = sub { return $now };
        my $completed = eval { $sweep->( {}, $state ); 1 };
        ok( $completed && $store->{calls} == 2
              && !( grep { ( $_->{phase} // '' ) ne 'draining' } @clients )
              && @warnings == 2,
            'malformed stored expiry fails closed for every client in the same WebSocket sweep' );
    }
    close $_->{sock} for @clients;
    unlink $_ for grep { -e $_ } @files;
}

{
    my ( $fh, $path ) = tempfile();
    my $now = 101;
    my $client = {
        fd                     => 573120,
        sock                   => $fh,
        phase                  => 'open',
        session_bound          => 1,
        session_bound_identity => 'ws:slow-revocation-lookup',
        cookie                 => 'dashboard_session=slow-revocation-lookup',
        peer                   => '203.0.113.5',
        subs                   => {},
        out                    => '',
    };
    my $state = {
        clients => { $client->{fd} => $client },
        sessions => bless( { clock => \$now, delay => 3 }, 'Local::Issue573::SlowSessionStore' ),
        session_sweep_at => 100,
        producers => {},
        cfg => { liveness_seconds => 45 },
    };
    my $sweep = Developer::Dashboard::WebSocket->can('_sweep_session_bound');
    {
        local *Developer::Dashboard::WebSocket::_monotonic_now = sub { return $now };
        $sweep->( {}, $state ) if $sweep;
    }
    ok( $sweep && $client->{phase} eq 'draining' && $client->{drain_deadline} <= 110,
        'session lookup time does not extend the absolute ten-second revocation deadline' );
    close $fh if defined fileno $fh;
    unlink $path if -e $path;
}

{
    my $store = bless { calls => 0 }, 'Local::Issue573::ThrowingSessionStore';
    my $client = {
        fd              => 573130,
        peer_is_loopback => 0,
        cookie          => 'dashboard_session=malformed-admission-expiry',
        subs            => {},
        out             => '',
    };
    my @refusals;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_queue_subscription_refusal = sub {
            push @refusals, [ @_ ];
        };
        local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
        my $completed = eval {
            Developer::Dashboard::WebSocket::_route_subscription(
                {}, { auth => bless( {}, 'Local::Issue573::RevokedAuth' ) },
                $client, 'ws:collectors', {}, $store, {} );
            1;
        };
        ok( $completed && $store->{calls} == 1 && @refusals == 1
              && $refusals[0][2] =~ /helper login is required/
              && !$client->{session_bound},
            'malformed stored expiry at WebSocket admission produces the generic refusal without binding the client' )
          or diag( 'completed=' . ( $completed ? 1 : 0 ) . ', calls=' . $store->{calls}
              . ', refusals=' . scalar(@refusals) . ', message='
              . ( @refusals ? ( $refusals[0][2] // '<undef>' ) : '<none>' )
              . ', bound=' . ( $client->{session_bound} ? 1 : 0 ) );
    }
}

{
    my ( $drain_fh, $drain_path ) = tempfile();
    my $now = 5000;
    my $priority_close = Developer::Dashboard::WebSocket::_frame_bytes(
        8, pack( 'n', 4002 ) . 'd2-overflow' );
    my $client = {
        fd             => 573001,
        sock           => $drain_fh,
        phase          => 'draining',
        drain_deadline => $now + 45,
        drain_loud     => 1,
        session_bound  => 1,
        cookie         => 'dashboard_session=revoked-573',
        peer           => '203.0.113.5',
        subs           => {},
        out            => $priority_close,
    };
    my $state = {
        clients          => { $client->{fd} => $client },
        sessions         => bless( {}, 'Local::Issue573::RevokedSessionStore' ),
        session_sweep_at => $now - 2,
        producers        => {},
        cfg              => { liveness_seconds => 45 },
    };
    my $sweep = Developer::Dashboard::WebSocket->can('_sweep_session_bound');
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_monotonic_now = sub { return $now };
        $sweep->( {}, $state ) if $sweep;
    }
    ok( $sweep && exists $state->{clients}{ $client->{fd} }
          && $client->{phase} eq 'draining'
          && $client->{out} eq $priority_close
          && $client->{drain_loud}
          && $client->{drain_deadline} == $now + 8,
        '(88) revocation preserves a queued priority close and shortens its drain to the remaining bound' );
    close $drain_fh if defined fileno $drain_fh;
    unlink $drain_path if -e $drain_path;
}

{
    my ( $early_fh, $early_path ) = tempfile();
    my $now = 6000;
    my $earlier_deadline = $now + 4;
    my $client = {
        fd             => 573003,
        sock           => $early_fh,
        phase          => 'draining',
        drain_deadline => $earlier_deadline,
        drain_loud     => 1,
        session_bound  => 1,
        cookie         => 'dashboard_session=earlier-drain-573',
        peer           => '203.0.113.5',
        subs           => {},
        out            => Developer::Dashboard::WebSocket::_frame_bytes(
            8, pack( 'n', 4001 ) . 'd2-liveness' ),
    };
    my $state = {
        clients          => { $client->{fd} => $client },
        sessions         => bless( {}, 'Local::Issue573::RevokedSessionStore' ),
        session_sweep_at => $now - 2,
        producers        => {},
        cfg              => { liveness_seconds => 45 },
    };
    my $sweep = Developer::Dashboard::WebSocket->can('_sweep_session_bound');
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_monotonic_now = sub { return $now };
        $sweep->( {}, $state ) if $sweep;
    }
    ok( $sweep && exists $state->{clients}{ $client->{fd} }
          && $client->{phase} eq 'draining'
          && $client->{drain_loud}
          && $client->{drain_deadline} == $earlier_deadline,
        '(88a) revocation does not extend an earlier queued close deadline' );
    close $early_fh if defined fileno $early_fh;
    unlink $early_path if -e $early_path;
}

{
    my ( $late_fh, $late_path ) = tempfile();
    my $client = {
        fd            => 573002,
        sock          => $late_fh,
        phase         => 'open',
        session_bound => 1,
        cookie        => 'dashboard_session=late-revocation-573',
        peer          => '203.0.113.5',
        subs          => {},
        out           => '',
    };
    my $state = {
        clients          => { $client->{fd} => $client },
        sessions         => bless( {}, 'Local::Issue573::RevokedSessionStore' ),
        session_sweep_at => Developer::Dashboard::WebSocket::_monotonic_now() - 12,
        producers        => {},
    };
    my $sweep = Developer::Dashboard::WebSocket->can('_sweep_session_bound');
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
        $sweep->( {}, $state ) if $sweep;
    }
    ok( $sweep && !exists $state->{clients}{ $client->{fd} },
        '(88b) a delayed sweep closes a revoked client immediately when no ten-second drain budget remains' );
    close $late_fh if defined fileno $late_fh;
    unlink $late_path if -e $late_path;
}

SKIP: {
    skip 'local stream socketpair is unavailable on Windows', 1 if $^O eq 'MSWin32';
    require Socket;
    my ( $server_sock, $peer_sock );
    skip 'local stream socketpair could not be created', 1
      if !socketpair( $server_sock, $peer_sock, Socket::AF_UNIX(), Socket::SOCK_STREAM(), 0 );
    my $now = 111;
    my $client = {
        fd                     => 573131,
        sock                   => $server_sock,
        phase                  => 'open',
        session_bound          => 1,
        session_bound_identity => 'ws:late-revocation',
        cookie                 => 'dashboard_session=late-revocation',
        peer                   => '203.0.113.5',
        subs                   => { 'ws:late-revocation' => 1 },
        out                    => '',
    };
    my $state = {
        clients          => { $client->{fd} => $client },
        sessions         => bless( {}, 'Local::Issue573::RevokedSessionStore' ),
        session_sweep_at => 100,
        producers        => {},
    };
    {
        local *Developer::Dashboard::WebSocket::_monotonic_now = sub { return $now };
        Developer::Dashboard::WebSocket::_sweep_session_bound( {}, $state );
    }
    my $wire = '';
    while (1) {
        my $chunk = '';
        my $read = sysread( $peer_sock, $chunk, 65536 );
        last if !defined $read || !$read;
        $wire .= $chunk;
    }
    ok( !exists $state->{clients}{ $client->{fd} }
          && index( $wire, 'session_revoked' ) >= 0
          && index( $wire, "\x88\x00" ) >= 0,
        'late sweep makes a best-effort refusal and close-frame write before immediate transport drop' );
    close $peer_sock;
}

SKIP: {
    skip 'socketpair is unavailable on this platform', 2 if $^O eq 'MSWin32';
    require Socket;
    my ( $server_sock, $peer_sock );
    skip 'local stream socketpair could not be created', 2
      if !socketpair( $server_sock, $peer_sock, Socket::AF_UNIX(), Socket::SOCK_STREAM(), 0 );
    my $flags = fcntl( $server_sock, Fcntl::F_GETFL(), 0 );
    skip 'non-blocking socket mode is unavailable', 2 if !defined $flags;
    fcntl( $server_sock, Fcntl::F_SETFL(), $flags | Fcntl::O_NONBLOCK() )
      or skip 'non-blocking socket mode is unavailable', 2;
    my $blocked = 0;
    my $padding = 'x' x 65536;
    while (1) {
        my $written = syswrite( $server_sock, $padding );
        if ( !defined $written ) {
            $blocked = $!{EAGAIN} || $!{EWOULDBLOCK};
            last;
        }
    }
    skip 'socket send buffer could not be saturated', 2 if !$blocked;
    my $client = {
        fd                    => 573003,
        sock                  => $server_sock,
        phase                 => 'open',
        session_bound         => 1,
        session_bound_identity => 'ws:cmd:revoked573',
        cookie                => 'dashboard_session=backpressure-573',
        peer                  => '203.0.113.5',
        subs                  => { 'ws:cmd:revoked573' => 1 },
        out                   => '',
    };
    my $state = { clients => { $client->{fd} => $client }, producers => {} };
    Developer::Dashboard::WebSocket::_drop_revoked_client( {}, $state, $client, 9 );
    ok( exists $state->{clients}{ $client->{fd} }
          && $client->{phase} eq 'draining'
          && length $client->{out},
        '(88c) EAGAIN retains the session-revoked refusal in the bounded drain' );
    fcntl( $peer_sock, Fcntl::F_SETFL(), Fcntl::O_NONBLOCK() );
    while (1) {
        my $discard;
        my $read = sysread( $peer_sock, $discard, 65536 );
        last if !defined $read || !$read;
    }
    Developer::Dashboard::WebSocket::_flush_client( $state, $client );
    my $wire = '';
    while (1) {
        my $chunk;
        my $read = sysread( $peer_sock, $chunk, 65536 );
        last if !defined $read || !$read;
        $wire .= $chunk;
    }
    ok( !exists $state->{clients}{ $client->{fd} } && index( $wire, 'session_revoked' ) >= 0,
        '(88d) freeing socket capacity delivers the retained refusal before close' );
    close $peer_sock;
}

# wfile($path, $content)
# Writes one fixture file, creating parent directories.
# Input: absolute file path, content string.
# Output: none; dies when the file cannot be written.
sub wfile {
    my ( $path, $content ) = @_;
    make_path( dirname($path) );
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return;
}

# build_runtime($home, $paths, $config)
# Builds the web app and its registries around one home, and
# anchors HOME and the working directory there, because the
# layer stack resolves from both.
# Input: home path, optional path registry and config.
# Output: runtime hash reference.
sub build_runtime {
    my ( $home, $paths, $config ) = @_;
    $ENV{HOME} = $home;
    chdir $home or die "Unable to chdir to $home: $!";
    $paths ||= Developer::Dashboard::PathRegistry->new( home => $home );
    my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store      = Developer::Dashboard::PageStore->new( paths => $paths );
    $config      ||= Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $auth       = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
    my $sessions   = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $runtime    = Developer::Dashboard::PageRuntime->new( paths => $paths );
    my $prompt     = Developer::Dashboard::Prompt->new( paths => $paths, indicators => $indicators );
    my $actions    = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
    my $rt = {
        home => $home, paths => $paths, files => $files, store => $store,
        config => $config, auth => $auth, sessions => $sessions,
        runtime => $runtime, prompt => $prompt, actions => $actions,
    };
    $rt->{app} = _app_for($rt);
    return $rt;
}

# _app_for($rt)
# Constructs one web app around a runtime's registries.
# Input: runtime hash reference.
# Output: Developer::Dashboard::Web::App object.
sub _app_for {
    my ($rt) = @_;
    return Developer::Dashboard::Web::App->new(
        actions  => $rt->{actions},
        auth     => $rt->{auth},
        config   => $rt->{config},
        pages    => $rt->{store},
        prompt   => $rt->{prompt},
        runtime  => $rt->{runtime},
        sessions => $rt->{sessions},
    );
}

# request($rt, %args)
# Issues one normalized request, draining a streamed body
# through its writer the way the route layer does, so a
# saved Ajax handler really executes.
# Input: runtime, path, optional method, query, body,
# remote_addr, host, cookie, api_key, api_secret.
# Output: list of ( status, body text, headers hashref ).
sub request {
    my ( $rt, %args ) = @_;
    my %headers = ( host => $args{host} || $HELPER_HOST );
    $headers{cookie}            = $args{cookie}     if defined $args{cookie} && $args{cookie} ne '';
    $headers{'x-dd-api-key'}    = $args{api_key}    if defined $args{api_key};
    $headers{'x-dd-api-secret'} = $args{api_secret} if defined $args{api_secret};
    my $result = $rt->{app}->handle(
        path        => $args{path},
        method      => $args{method} || 'GET',
        query       => defined $args{query} ? $args{query} : '',
        body        => defined $args{body}  ? $args{body}  : '',
        remote_addr => $args{remote_addr} || $REMOTE,
        headers     => \%headers,
    );
    my $body = $result->[2];
    if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return ( $result->[0], defined $body && !ref $body ? $body : '', $result->[3] || {} );
}

# ordinary($rt, $cookie, $remote)
# The ordinary helper-gated route: the dashboard home route.
# Input: runtime, cookie, optional remote address.
# Output: status code.
sub ordinary {
    my ( $rt, $cookie, $remote ) = @_;
    my ($code) = request( $rt, path => '/', cookie => $cookie,
        ( $remote ? ( remote_addr => $remote ) : () ) );
    return $code;
}

# login($rt, $username, $password, $remote)
# A real login POST. The passwords in this file are form-safe
# by construction, so no encoding question arises.
# Input: runtime, username, password, optional remote.
# Output: list of ( status, cookie or empty, id or empty ).
sub login {
    my ( $rt, $username, $password, $remote ) = @_;
    my ( $code, undef, $headers ) = request(
        $rt,
        path   => '/login',
        method => 'POST',
        body   => "username=$username&password=$password",
        ( $remote ? ( remote_addr => $remote ) : () ),
    );
    my ($id) = ( $headers->{'Set-Cookie'} || '' ) =~ /dashboard_session=([^;]+)/;
    $id = '' if !defined $id;
    return ( $code, $id ne '' ? "dashboard_session=$id" : '', $id );
}

# marker_hits($rt)
# How many times the registered Ajax handler has really run.
# Input: runtime carrying a marker path.
# Output: integer.
sub marker_hits {
    my ($rt) = @_;
    return 0 if !-e $rt->{marker};
    open my $fh, '<', $rt->{marker} or die "Unable to read marker: $!";
    my @lines = <$fh>;
    close $fh;
    return scalar @lines;
}

# ajax($rt, %args)
# One request to the registered Ajax route.
# Input: runtime, cookie or api credentials.
# Output: list of ( status, marker hits after the request ).
sub ajax {
    my ( $rt, %args ) = @_;
    my ($code) = request( $rt, path => '/ajax/revoke-probe.json', query => 'type=json', %args );
    return ( $code, marker_hits($rt) );
}


# many_sessions($rt, $username, $password, $count)
# Mints several live sessions for one user by real login
# POSTs, the way several browsers would.
# Input: runtime, username, password, session count.
# Output: list of cookie strings.
sub many_sessions {
    my ( $rt, $username, $password, $count ) = @_;
    my @cookies;
    for ( 1 .. $count ) {
        my ( undef, $cookie ) = login( $rt, $username, $password );
        push @cookies, $cookie;
    }
    return @cookies;
}

# distinct_live($rt, @cookies)
# True when every cookie is present, no two are the same
# session, and every one works on the ordinary route now.
# Input: runtime and cookie strings.
# Output: boolean.
sub distinct_live {
    my ( $rt, @cookies ) = @_;
    my %seen;
    for my $cookie (@cookies) {
        return 0 if $cookie eq '' || $seen{$cookie}++;
        return 0 if ordinary( $rt, $cookie ) != 200;
    }
    return 1;
}

# all_refused($rt, @cookies)
# True when every cookie is refused on the ordinary route.
# Input: runtime and cookie strings.
# Output: boolean.
sub all_refused {
    my ( $rt, @cookies ) = @_;
    for my $cookie (@cookies) {
        return 0 if ordinary( $rt, $cookie ) != 401;
    }
    return 1;
}

# ordinary_or_crash($rt, $cookie)
# The ordinary route, with an exception reported as a value
# instead of ending the file, so a crash can be asserted
# against rather than merely suffered.
# Input: runtime and cookie.
# Output: list of ( status or 0, exception text or empty ).
sub ordinary_or_crash {
    my ( $rt, $cookie ) = @_;
    my $code  = eval { ordinary( $rt, $cookie ) };
    my $crash = $@ || '';
    return ( $code || 0, $crash );
}

# run_d2_cmd(@args)
# The real d2 command in the home the process stands in.
# Input: command arguments.
# Output: list of ( combined output, exit code ).
sub run_d2_cmd {
    my (@args) = @_;
    my $status;
    my ( $stdout, $stderr ) = capture {
        $status = system $^X, '-I' . File::Spec->catdir( $REPO, 'lib' ),
          File::Spec->catfile( $REPO, 'bin', 'd2' ), @args;
    };
    return ( $stdout . $stderr, defined $status ? $status >> 8 : -1 );
}

# run_d2_cmd_stdin($stdin, @args)
# run_d2_cmd feeding bytes to the command's standard input: the
# issue 673 --password-stdin road, where the password never
# stands on the command line. Modelled on t/1037's
# _run_auth_stdin: bounded at 30 seconds, raw stdin bytes.
# Input: stdin bytes, then command arguments.
# Output: list of ( combined output, exit code ).
sub run_d2_cmd_stdin {
    my ( $stdin, @args ) = @_;
    my ( $in, $out );
    my $err = gensym;
    my $pid = open3( $in, $out, $err, $^X,
        '-I' . File::Spec->catdir( $REPO, 'lib' ),
        File::Spec->catfile( $REPO, 'bin', 'd2' ), @args );
    binmode $in;
    binmode $out;
    binmode $err;
    print {$in} $stdin;
    close $in;
    my %buf = ( fileno($out) => '', fileno($err) => '' );
    my $sel       = IO::Select->new( $out, $err );
    my $deadline  = time() + 30;
    my $timed_out = 0;
    while ( $sel->count ) {
        if ( time() > $deadline ) { $timed_out = 1; kill 9, $pid; last; }
        for my $fh ( $sel->can_read(0.2) ) {
            my $chunk = '';
            my $n     = sysread( $fh, $chunk, 4096 );
            if ( !defined $n || $n == 0 ) { $sel->remove($fh); next; }
            $buf{ fileno($fh) } .= $chunk;
        }
    }
    waitpid( $pid, 0 );
    my $status = $?;
    die "d2 command timed out\n" if $timed_out;
    return ( $buf{ fileno($out) } . $buf{ fileno($err) }, $status >> 8 );
}

# =====================================================================
# HTTP: rotation, removal, the Ajax marker, reuse, logout, the
# legacy record, and the last helper. One hermetic home, the
# registered handler staged the way the cross-site suite stages
# it: a saved page whose Ajax code is saved on first render,
# then the route named in the API registry.
# =====================================================================
{
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{marker} = File::Spec->catfile( $rt->{home}, 'ajax-marker.txt' );
    ( my $marker_path = $rt->{marker} ) =~ s{\\}{/}g;
    my $handler = qq{ open my \$m, ">>", "$marker_path"; print \$m "hit\\n"; close \$m; print j { ok => 1 }; };
    wfile(
        File::Spec->catfile( $rt->{paths}->dashboards_root, 'revocation-ajax' ),
        "TITLE: RA\n:--------------------------------------------------------------------------------:\n"
          . "BOOKMARK: revocation-ajax\n:--------------------------------------------------------------------------------:\n"
          . "HTML: <script>var configs={};</script>\n:--------------------------------------------------------------------------------:\n"
          . "CODE1: Ajax jvar => 'configs.demo', type => 'json', code => q{$handler}, file => 'revoke-probe.json';\n",
    );
    request( $rt, path => '/app/revocation-ajax', remote_addr => '127.0.0.1', host => '127.0.0.1:7890' );
    wfile( File::Spec->catfile( $rt->{paths}->config_root, 'api.json' ),
        sprintf( '{"machine":{"secret":"%s","ajax":["/ajax/revoke-probe.json"]}}', sha256_hex('sekret-573') ) );
    $rt->{config} = Developer::Dashboard::Config->new( files => $rt->{files}, paths => $rt->{paths} );
    $rt->{app}    = _app_for($rt);
    my %key = ( api_key => 'machine', api_secret => 'sekret-573' );

    my ( $code, $hits ) = ajax( $rt, %key );
    is( $code, 200, 'premise: the API key reaches the registered Ajax route' );
    is( $hits, 1,   'premise: the handler really ran - its marker moved' );
    ( $code, $hits ) = ajax($rt);
    is( $code, 403, 'guard: the registered route without credentials is forbidden' );
    is( $hits, 1,   'guard: the forbidden request never invoked the handler' );

    # --- 1. Rotation ------------------------------------------------
    $rt->{auth}->add_user( username => 'rotatee', password => 'rotatee-old-123', role => 'helper' );
    $rt->{auth}->add_user( username => 'stander', password => 'stander-pass-123', role => 'helper' );
    my ( undef, $rotatee_cookie ) = login( $rt, 'rotatee', 'rotatee-old-123' );
    my ( undef, $stander_cookie ) = login( $rt, 'stander', 'stander-pass-123' );

    is( ordinary( $rt, $rotatee_cookie ), 200, 'premise: the rotatee session works before rotation' );
    my $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $rotatee_cookie );
    ok( $code == 200 && $hits == $before + 1,
        'premise: the rotatee session invokes the registered handler before rotation' )
      or diag("code $code, marker $before to $hits");
    is( ordinary( $rt, $stander_cookie ), 200,
        'premise: a second helper stands, so the any-helper check cannot mask the cut' );

    $rt->{auth}->add_user( username => 'rotatee', password => 'rotatee-new-456', role => 'helper' );

    is( ordinary( $rt, $rotatee_cookie ), 401,
        '(1) rotation cuts the issued session at once on the ordinary route' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $rotatee_cookie );
    ok( $code == 403 && $hits == $before,
        '(1) rotation cuts the issued session on the registered Ajax route, handler never invoked' )
      or diag("code $code, marker $before to $hits");
    is( ordinary( $rt, $stander_cookie ), 200, '(1) the other user is untouched by the rotation' );
    my ($old_code) = login( $rt, 'rotatee', 'rotatee-old-123' );
    is( $old_code, 401, '(1) the old password is refused' );
    my ( $new_code, $new_cookie ) = login( $rt, 'rotatee', 'rotatee-new-456' );
    is( $new_code, 302, '(1) the new password logs in' );
    is( ordinary( $rt, $new_cookie ), 200, '(1) the session minted after rotation works' );

    # --- 2 and 3. Removal, and the handler marker -------------------
    $rt->{auth}->add_user( username => 'removee', password => 'removee-pass-123', role => 'helper' );
    my ( undef, $removee_cookie ) = login( $rt, 'removee', 'removee-pass-123' );
    is( ordinary( $rt, $removee_cookie ), 200, 'premise: the removee session works before removal' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $removee_cookie );
    ok( $code == 200 && $hits == $before + 1,
        'premise: the removee session invokes the registered handler before removal' )
      or diag("code $code, marker $before to $hits");
    is( ordinary( $rt, $stander_cookie ), 200,
        'premise: another helper still stands at the removal' );

    $rt->{auth}->remove_user('removee');

    is( ordinary( $rt, $removee_cookie ), 401,
        '(2) removal cuts the issued session at once while another helper stands' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $removee_cookie );
    ok( $code == 403 && $hits == $before,
        '(3) the registered handler is never invoked by the gone account - marker, not status alone' )
      or diag("code $code, marker $before to $hits");
    is( ordinary( $rt, $stander_cookie ), 200, '(2) the other user is untouched by the removal' );
    my ($gone_code) = login( $rt, 'removee', 'removee-pass-123' );
    is( $gone_code, 401, '(2) the removed account cannot log in again' );
    $rt->{auth}->add_user( username => 'newcomer', password => 'newcomer-pass-123', role => 'helper' );
    is( ordinary( $rt, $removee_cookie ), 401,
        '(2) re-adding a helper never resurrects the removed session' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, %key );
    ok( $code == 200 && $hits == $before + 1,
        '(3) guard: the API key path is unchanged by revocation' )
      or diag("code $code, marker $before to $hits");
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $stander_cookie );
    ok( $code == 200 && $hits == $before + 1,
        '(3) guard: a valid session on a registered route still works, as the product stands' )
      or diag("code $code, marker $before to $hits");

    # --- 5. Username reuse ------------------------------------------
    $rt->{auth}->add_user( username => 'reusee', password => 'reusee-first-123', role => 'helper' );
    my ( undef, $stale_cookie ) = login( $rt, 'reusee', 'reusee-first-123' );
    is( ordinary( $rt, $stale_cookie ), 200, 'premise: the first reusee session works' );
    $rt->{auth}->remove_user('reusee');
    $rt->{auth}->add_user( username => 'reusee', password => 'reusee-second-456', role => 'helper' );
    my ( $replacement_code, $replacement_cookie ) = login( $rt, 'reusee', 'reusee-second-456' );
    is( $replacement_code, 302, 'premise: the replacement account logs in with its own password' );
    is( ordinary( $rt, $stale_cookie ), 401,
        '(5) the old session is dead against the replacement account' );
    request( $rt, path => '/logout', cookie => $stale_cookie );
    my ($after_stale_logout) = login( $rt, 'reusee', 'reusee-second-456' );
    is( $after_stale_logout, 302,
        '(5) the old session logout cannot delete the replacement account' );
    is( ordinary( $rt, $replacement_cookie ), 200,
        '(5) the replacement session stands through the stale logout' );

    # --- 5. Logout ends the presented session only ------------------
    $rt->{auth}->add_user( username => 'logoutee', password => 'logoutee-pass-123', role => 'helper' );
    my ( undef, $first_cookie,  $first_id )  = login( $rt, 'logoutee', 'logoutee-pass-123' );
    my ( undef, $second_cookie, $second_id ) = login( $rt, 'logoutee', 'logoutee-pass-123' );
    is( ordinary( $rt, $first_cookie ),  200, 'premise: the first logoutee session works' );
    is( ordinary( $rt, $second_cookie ), 200, 'premise: the second logoutee session works' );
    ok( $first_id ne '' && $second_id ne '' && $first_id ne $second_id,
        'premise: the two logins minted two distinct sessions' );
    request( $rt, path => '/logout', cookie => $first_cookie );
    is( ordinary( $rt, $first_cookie ), 401, '(5) logout ends the presented session' );
    is( ordinary( $rt, $second_cookie ), 200,
        '(5) logout leaves the second session standing - the revoke command is the cut for all' );
    my ($again_code) = login( $rt, 'logoutee', 'logoutee-pass-123' );
    is( $again_code, 302, '(5) logout keeps the account - the same password logs in again' );

    # --- 8. The legacy record fails closed --------------------------
    $rt->{auth}->add_user( username => 'legacyuser', password => 'legacy-pass-123', role => 'helper' );
    my ( $legacy_login, $legacy_fresh ) = login( $rt, 'legacyuser', 'legacy-pass-123' );
    ok( $legacy_login == 302 && ordinary( $rt, $legacy_fresh ) == 200,
        'premise: the legacy account stands and a fresh login for it works' );
    my $legacy_id = 'a1573' x 12 . 'a157';
    my %legacy_record = (
        session_id  => $legacy_id,
        username    => 'legacyuser',
        role        => 'helper',
        remote_addr => $REMOTE,
        created_at  => strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 600 ) ),
        expires_at  => strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() + 6 * 3600 ) ),
        updated_at  => strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 600 ) ),
    );
    wfile( File::Spec->catfile( $rt->{paths}->sessions_root, "$legacy_id.json" ),
        $JSON->encode( \%legacy_record ) );
    ok( $legacy_record{expires_at} gt strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime() )
          && $legacy_record{remote_addr} eq $REMOTE
          && join( ',', sort keys %legacy_record )
             eq 'created_at,expires_at,remote_addr,role,session_id,updated_at,username',
        'premise: the staged record is the old shape only, unexpired and remote-matched' );
    is( ordinary( $rt, "dashboard_session=$legacy_id" ), 401,
        '(8) a session record without the epoch fails closed on the ordinary route' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => "dashboard_session=$legacy_id" );
    ok( $code == 403 && $hits == $before,
        '(8) the legacy record fails closed on the registered route too, handler never invoked' )
      or diag("code $code, marker $before to $hits");

    # --- 2. The last helper -----------------------------------------
    $rt->{auth}->remove_user( $_->{username} ) for $rt->{auth}->list_users;
    $rt->{auth}->add_user( username => 'lastie', password => 'lastie-pass-123', role => 'helper' );
    my ( undef, $lastie_cookie ) = login( $rt, 'lastie', 'lastie-pass-123' );
    my @standing = $rt->{auth}->list_users;
    is( scalar @standing, 1, 'premise: lastie is the sole helper standing' );
    is( ordinary( $rt, $lastie_cookie ), 200, 'premise: the sole helper session works' );
    $rt->{auth}->remove_user('lastie');
    is( ordinary( $rt, $lastie_cookie ), 401,
        'guard: with zero helpers the ordinary route is closed' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $lastie_cookie );
    ok( $code == 403 && $hits == $before,
        '(2) with zero helper accounts the registered route refuses the gone session, handler never invoked' )
      or diag("code $code, marker $before to $hits");
    $rt->{auth}->add_user( username => 'phoenix', password => 'phoenix-pass-123', role => 'helper' );
    is( ordinary( $rt, $lastie_cookie ), 401,
        '(2) re-adding a helper after the last removal does not resurrect the session' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $lastie_cookie );
    ok( $code == 403 && $hits == $before,
        '(2) the resurrected-in-appearance session stays dead on the registered route too' )
      or diag("code $code, marker $before to $hits");
    my ( $phoenix_code, $phoenix_cookie ) = login( $rt, 'phoenix', 'phoenix-pass-123' );
    ok( $phoenix_code == 302 && ordinary( $rt, $phoenix_cookie ) == 200,
        'guard: the newly added helper logs in and works' );
}

# =====================================================================
# The real d2 auth commands, in their own throwaway home: no salt
# or hash in any output, then list-sessions and revoke-sessions
# under the contract in the header. The sessions are minted by
# real logins against the same home the commands administer; the
# in-process runtime and the command were verified to agree on
# the users and sessions roots for one home.
# =====================================================================
{
    my $rt        = build_runtime( tempdir( CLEANUP => 1 ) );
    my $dashboard = File::Spec->catfile( $REPO, 'bin', 'd2' );
    my $lib       = File::Spec->catdir( $REPO, 'lib' );

    # run_d2(@args) - the real command in this home.
    # Output: list of ( combined output, exit code ).
    my $run_d2 = sub {
        my (@args) = @_;
        my $status;
        my ( $stdout, $stderr ) = capture { $status = system $^X, "-I$lib", $dashboard, @args };
        return ( $stdout . $stderr, defined $status ? $status >> 8 : -1 );
    };

    # run_d2_stdin($stdin, @args) - run_d2 feeding standard
    # input: the issue 673 --password-stdin road in this home.
    # Output: list of ( combined output, exit code ).
    my $run_d2_stdin = sub {
        my ( $stdin, @args ) = @_;
        return run_d2_cmd_stdin( $stdin, @args );
    };

    # leaks($output, @records) - true when a stored salt or hash
    # value, or either field name, appears in the output.
    my $leaks = sub {
        my ( $output, @records ) = @_;
        return 1 if $output =~ /"salt"|"password_hash"/;
        for my $record (@records) {
            for my $field (qw(salt password_hash)) {
                my $value = $record->{$field} || '';
                return 1 if $value ne '' && index( $output, $value ) >= 0;
            }
        }
        return 0;
    };

    my ( $add_out, $add_exit ) = $run_d2_stdin->( "cli-one-pass-123\n", 'auth', 'add-user', 'cli_one', '--password-stdin' );
    ok( $add_exit == 0 && $add_out =~ /"username"\s*:\s*"cli_one"/,
        'premise: d2 auth add-user creates the user and names it' )
      or diag("exit $add_exit, output: $add_out");
    my $one_record = $rt->{auth}->get_user('cli_one') || {};
    ok( length( $one_record->{salt} || '' ) >= 32 && length( $one_record->{password_hash} || '' ) >= 32,
        'premise: the stored record really holds a salt and a hash to leak' );
    ok( !$leaks->( $add_out, $one_record ),
        '(6) add-user prints no salt and no password hash, value or field' );

    $rt->{auth}->add_user( username => 'cli_two', password => 'cli-two-pass-123', role => 'helper' );
    my $two_record = $rt->{auth}->get_user('cli_two') || {};
    my ( $list_out, $list_exit ) = $run_d2->( 'auth', 'list-users' );
    ok( $list_exit == 0 && $list_out =~ /cli_one/ && $list_out =~ /cli_two/,
        'premise: list-users names both standing users' )
      or diag("exit $list_exit, output: $list_out");
    ok( !$leaks->( $list_out, $one_record, $two_record ),
        '(6) list-users prints no salt and no password hash for any user' );

    $rt->{auth}->add_user( username => 'cli_gone', password => 'cli-gone-pass-123', role => 'helper' );
    my $gone_record = $rt->{auth}->get_user('cli_gone') || {};
    my ( $remove_out, $remove_exit ) = $run_d2->( 'auth', 'remove-user', 'cli_gone' );
    ok( $remove_exit == 0 && !$leaks->( $remove_out, $gone_record ),
        '(6) guard: remove-user output carries no salt or hash either' );

    my ( undef, $one_cookie, $one_id ) = login( $rt, 'cli_one', 'cli-one-pass-123' );
    my ( undef, $two_cookie, $two_id ) = login( $rt, 'cli_two', 'cli-two-pass-123' );
    ok( ordinary( $rt, $one_cookie ) == 200 && ordinary( $rt, $two_cookie ) == 200
          && length($one_id) > 16 && length($two_id) > 16,
        'premise: both command-home sessions work before any revoke' );

    my ( $sessions_out, $sessions_exit ) = $run_d2->( 'auth', 'list-sessions' );
    ok( $sessions_exit == 0 && $sessions_out =~ /cli_one/ && $sessions_out =~ /cli_two/,
        '(7) list-sessions names the users holding standing sessions' )
      or diag("exit $sessions_exit, output: $sessions_out");
    my $one_prefix = substr( $one_id, 0, 8 );
    my $two_prefix = substr( $two_id, 0, 8 );
    ok( $sessions_out =~ /"session_id_prefix"\s*:\s*"\Q$one_prefix\E"/
          && $sessions_out =~ /"session_id_prefix"\s*:\s*"\Q$two_prefix\E"/
          && $sessions_out =~ /"expires_at"/,
        '(7) list-sessions carries the first 8 characters only, with the expiry' )
      or diag("output: $sessions_out");
    ok( index( $sessions_out, $one_id ) < 0 && index( $sessions_out, $two_id ) < 0
          && index( $sessions_out, substr( $one_id, 0, 16 ) ) < 0
          && index( $sessions_out, substr( $two_id, 0, 16 ) ) < 0,
        '(7) a whole session id, the bearer token itself, never appears' );
    ok( !$leaks->( $sessions_out, $one_record, $two_record ),
        '(7) guard: list-sessions carries no salt or hash' );

    my ( $revoke_out, $revoke_exit ) = $run_d2->( 'auth', 'revoke-sessions', 'cli_one' );
    ok( $revoke_exit == 0 && $revoke_out =~ /"revoked_sessions"\s*:\s*"cli_one"/,
        '(7) revoke-sessions <username> answers with the ruled JSON shape' )
      or diag("exit $revoke_exit, output: $revoke_out");
    is( ordinary( $rt, $one_cookie ), 401,
        '(7) the revoked session is refused, password unchanged' );
    is( ordinary( $rt, $two_cookie ), 200, '(7) the other user is untouched by the revoke' );
    my ( $relogin_code, $one_fresh, $one_fresh_id ) = login( $rt, 'cli_one', 'cli-one-pass-123' );
    ok( $relogin_code == 302 && ordinary( $rt, $one_fresh ) == 200,
        '(7) the revoked user keeps the account and logs in again' );

    my ( $ghost_out, $ghost_exit ) = $run_d2->( 'auth', 'revoke-sessions', 'ghost_user' );
    ok( $ghost_exit != 0 && $ghost_out =~ /ghost_user/,
        '(7) revoking an unknown user is an honest error naming the user, never silent success' )
      or diag("exit $ghost_exit, output: $ghost_out");

    my ( $zero_out, $zero_exit ) = $run_d2->( 'auth', 'revoke-sessions', '0' );
    ok( $zero_exit != 0 && $zero_out =~ /Unknown user 0:/ && $zero_out !~ /Usage:/,
        '(7) username 0 passes CLI argument validation and reaches named unknown-user handling' )
      or diag("exit $zero_exit, output: $zero_out");

    my ( undef, $help_add_exit ) = $run_d2_stdin->( "help-user-pass-123\n", 'auth', 'add-user', 'help', '--password-stdin' );
    my ( $help_login_code, $help_cookie ) = login( $rt, 'help', 'help-user-pass-123' );
    ok( $help_add_exit == 0 && $help_login_code == 302 && ordinary( $rt, $help_cookie ) == 200,
        'premise: help is a valid username and its session works before literal revocation' );
    my ( $literal_help_out, $literal_help_exit ) =
      $run_d2->( 'auth', 'revoke-sessions', '--', 'help' );
    ok( $literal_help_exit == 0 && $literal_help_out =~ /"revoked_sessions"\s*:\s*"help"/
          && ordinary( $rt, $help_cookie ) == 401,
        '(7) -- makes help a literal username target instead of a help request' )
      or diag("exit $literal_help_exit, output: $literal_help_out");

    my ( $all_out, $all_exit ) = $run_d2->( 'auth', 'revoke-sessions', '--all' );
    ok( $all_exit == 0 && $all_out =~ /"revoked_sessions"\s*:\s*"all"/,
        '(7) revoke-sessions --all answers with the ruled JSON shape' )
      or diag("exit $all_exit, output: $all_out");
    is( ordinary( $rt, $one_fresh ), 401, '(7) --all cuts the first user' );
    is( ordinary( $rt, $two_cookie ), 401, '(7) --all cuts everyone, the second user included' );
    my ( $after_all, $after_cookie ) = login( $rt, 'cli_two', 'cli-two-pass-123' );
    ok( $after_all == 302 && ordinary( $rt, $after_cookie ) == 200,
        '(7) a fresh login after --all works' );
    my $revoke_outputs = $revoke_out . $all_out . $ghost_out;
    ok( index( $revoke_outputs, $one_id ) < 0 && index( $revoke_outputs, $two_id ) < 0
          && index( $revoke_outputs, $one_fresh_id ) < 0
          && !$leaks->( $revoke_outputs, $one_record, $two_record ),
        '(7) guard: no revoke output carries a session id, a salt or a hash' );
}

# =====================================================================
# Multi-session, over HTTP: one user is several browsers, and a
# cut that ends only the session it was shown ends nothing that
# matters. Every session is a real login, every premise proves
# all of them distinct and live before the event, and a second
# helper stands throughout.
# =====================================================================
{
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user( username => 'multi_stand', password => 'multi-stand-123', role => 'helper' );
    my @stand = many_sessions( $rt, 'multi_stand', 'multi-stand-123', 2 );

    $rt->{auth}->add_user( username => 'multi_rot', password => 'multi-rot-old-123', role => 'helper' );
    my @rot = many_sessions( $rt, 'multi_rot', 'multi-rot-old-123', 3 );
    ok( distinct_live( $rt, @rot ) && distinct_live( $rt, @stand ),
        'premise: three distinct rotatee sessions and two stander sessions are all live' );
    $rt->{auth}->add_user( username => 'multi_rot', password => 'multi-rot-new-456', role => 'helper' );
    ok( all_refused( $rt, @rot ),
        '(1) rotation cuts ALL of the user sessions, not only one of them' );
    ok( distinct_live( $rt, @stand ),
        '(1) guard: both sessions of the other user stand through the rotation' );
    my ( $fresh_code, $fresh_cookie ) = login( $rt, 'multi_rot', 'multi-rot-new-456' );
    ok( $fresh_code == 302 && ordinary( $rt, $fresh_cookie ) == 200,
        '(1) guard: a fresh login after the multi-session rotation works' );

    $rt->{auth}->add_user( username => 'multi_rem', password => 'multi-rem-pass-123', role => 'helper' );
    my @rem = many_sessions( $rt, 'multi_rem', 'multi-rem-pass-123', 3 );
    ok( distinct_live( $rt, @rem ),
        'premise: three distinct removee sessions are all live before removal' );
    $rt->{auth}->remove_user('multi_rem');
    ok( all_refused( $rt, @rem ),
        '(2) removal cuts ALL of the user sessions, not only one of them' );

    $rt->{auth}->add_user( username => 'multi_out', password => 'multi-out-pass-123', role => 'helper' );
    my @out = many_sessions( $rt, 'multi_out', 'multi-out-pass-123', 3 );
    ok( distinct_live( $rt, @out ),
        'premise: three distinct logoutee sessions are all live before logout' );
    request( $rt, path => '/logout', cookie => $out[0] );
    ok( ordinary( $rt, $out[0] ) == 401 && distinct_live( $rt, @out[ 1, 2 ] ),
        '(5) logout ends the presented session only - the other two sessions of that user stand' );
    my ($out_again) = login( $rt, 'multi_out', 'multi-out-pass-123' );
    is( $out_again, 302,
        '(5) logout keeps the account with other sessions standing - the same password logs in' );
}

# =====================================================================
# Multi-session and silent failure, over the real command:
# revoke one user cuts all of that user and nobody else,
# --all cuts several users holding several sessions each, an
# unknown user cuts nothing, and a store the command cannot
# make sense of is never answered with silent success. THE
# SILENT-FAIL CONTRACT, one judgement used throughout: if an
# operation reports success, the session must be dead; if it
# cannot make the session dead, it must say so, non-zero and
# in words. Exit 0 beside a live session is the defect.
# =====================================================================
{
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user( username => 'cli_a', password => 'cli-a-pass-1234', role => 'helper' );
    $rt->{auth}->add_user( username => 'cli_b', password => 'cli-b-pass-1234', role => 'helper' );
    $rt->{auth}->add_user( username => 'cli_c', password => 'cli-c-pass-1234', role => 'helper' );
    my @a = many_sessions( $rt, 'cli_a', 'cli-a-pass-1234', 3 );
    my @b = many_sessions( $rt, 'cli_b', 'cli-b-pass-1234', 2 );
    my @c = many_sessions( $rt, 'cli_c', 'cli-c-pass-1234', 2 );
    ok( distinct_live( $rt, @a, @b, @c ),
        'premise: seven distinct sessions across three users are all live' );

    my ( $out, $exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'cli_a' );
    ok( $exit == 0 && $out =~ /"revoked_sessions"\s*:\s*"cli_a"/,
        '(7) revoke-sessions <username> answers with the ruled shape for a multi-session user' )
      or diag("exit $exit, output: $out");
    ok( all_refused( $rt, @a ),
        '(7) revoke-sessions <username> cuts ALL of that user sessions' );
    ok( distinct_live( $rt, @b, @c ),
        '(7) guard: revoke-sessions <username> cuts nobody else - both other users stand whole' );

    my ( $ghost_out, $ghost_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'no_such_573' );
    ok( $ghost_exit != 0 && $ghost_out =~ /no_such_573/,
        '(7) an unknown user is a non-zero error naming that user' )
      or diag("exit $ghost_exit, output: $ghost_out");
    ok( distinct_live( $rt, @b, @c ),
        '(7) guard: the refused unknown-user revoke cuts no standing session' );

    my @a_fresh = many_sessions( $rt, 'cli_a', 'cli-a-pass-1234', 2 );
    ok( distinct_live( $rt, @a_fresh, @b, @c ),
        'premise: three users hold two live sessions each before --all' );
    my ( $all_out, $all_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
    ok( $all_exit == 0 && $all_out =~ /"revoked_sessions"\s*:\s*"all"/,
        '(7) revoke-sessions --all answers with the ruled shape over several users' )
      or diag("exit $all_exit, output: $all_out");
    ok( all_refused( $rt, @a_fresh, @b, @c ),
        '(7) --all cuts every session of every user, several users by several sessions' );
    my ( $after_code, $after_cookie ) = login( $rt, 'cli_b', 'cli-b-pass-1234' );
    ok( $after_code == 302 && ordinary( $rt, $after_cookie ) == 200,
        '(7) guard: a fresh login after the multi-user --all works' );

    # A corrupt record standing in the sessions store beside a
    # live session. An epoch fix need not read it and a scanning
    # fix may skip or refuse it; either is honest. What may
    # never happen is exit 0 while the target session lives.
    $rt->{auth}->add_user( username => 'cli_s1', password => 'cli-s1-pass-1234', role => 'helper' );
    my ( undef, $s1_cookie ) = login( $rt, 'cli_s1', 'cli-s1-pass-1234' );
    my $corrupt = File::Spec->catfile( $rt->{paths}->sessions_root, 'corrupt573.json' );
    wfile( $corrupt, "this is not json {\n" );
    is( ordinary( $rt, $s1_cookie ), 200,
        'premise: the target session is live beside a corrupt record in its store' );
    my ( $s1_out, $s1_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'cli_s1' );
    my ( $s1_code, $s1_crash ) = ordinary_or_crash( $rt, $s1_cookie );
    ok( ( $s1_exit == 0 && $s1_code == 401 && $s1_crash eq '' )
          || ( $s1_exit != 0 && $s1_out =~ /\S/ ),
        '(9) a corrupt store record never draws silent success - the session is dead, or the revoke says so non-zero' )
      or diag("exit $s1_exit, route $s1_code, crash $s1_crash, output: $s1_out");
    CORE::unlink($corrupt);

    # The account record itself corrupt at revoke time: no epoch
    # can be bumped in a record that cannot be read, so the
    # command must refuse in words, or the session must already
    # fail closed against the unreadable account. Never exit 0
    # claiming a revocation beside a live session.
    $rt->{auth}->add_user( username => 'cli_s2', password => 'cli-s2-pass-1234', role => 'helper' );
    my ( undef, $s2_cookie ) = login( $rt, 'cli_s2', 'cli-s2-pass-1234' );
    is( ordinary( $rt, $s2_cookie ), 200,
        'premise: the second silent-fail session is live before its account is corrupted' );
    wfile( File::Spec->catfile( $rt->{paths}->users_root, 'cli_s2.json' ), "not json either {\n" );
    my ( $s2_out, $s2_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'cli_s2' );
    my ( $s2_code, $s2_crash ) = ordinary_or_crash( $rt, $s2_cookie );
    ok( !( $s2_exit == 0 && $s2_code == 200 ) && ( $s2_exit != 0 ? $s2_out =~ /\S/ : 1 ),
        '(9) a corrupt account at revoke time is loud, or the session fails closed - never exit 0 beside a live session' )
      or diag("exit $s2_exit, route $s2_code, crash $s2_crash, output: $s2_out");
}

# =====================================================================
# Silent failure at check time, the refused account write, and
# the logout deletion seam. A corrupt record is refused the
# way an invalid session is refused - the 401 challenge, never
# an exception out of the request and never a 200.
# =====================================================================
{
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user( username => 'sf_stand', password => 'sf-stand-pass-123', role => 'helper' );
    my ( undef, $stand_cookie ) = login( $rt, 'sf_stand', 'sf-stand-pass-123' );

    $rt->{auth}->add_user( username => 'sf_sess', password => 'sf-sess-pass-123', role => 'helper' );
    my ( undef, $sess_cookie, $sess_id ) = login( $rt, 'sf_sess', 'sf-sess-pass-123' );
    ok( ordinary( $rt, $sess_cookie ) == 200 && ordinary( $rt, $stand_cookie ) == 200,
        'premise: the corrupt-session user is live, with a second helper standing' );
    wfile( File::Spec->catfile( $rt->{paths}->sessions_root, "$sess_id.json" ), "broken { json\n" );
    my ( $cs_code, $cs_crash ) = ordinary_or_crash( $rt, $sess_cookie );
    ok( $cs_code == 401 && $cs_crash eq '',
        '(9) a corrupt session record fails closed as an invalid session - 401, never a crash' )
      or diag("route $cs_code, crash: $cs_crash");

    $rt->{auth}->add_user( username => 'sf_acct', password => 'sf-acct-pass-123', role => 'helper' );
    my ( undef, $acct_cookie ) = login( $rt, 'sf_acct', 'sf-acct-pass-123' );
    is( ordinary( $rt, $acct_cookie ), 200,
        'premise: the corrupt-account user is live before the corruption' );
    wfile( File::Spec->catfile( $rt->{paths}->users_root, 'sf_acct.json' ), "broken { json\n" );
    my ( $ca_code, $ca_crash ) = ordinary_or_crash( $rt, $acct_cookie );
    ok( $ca_code == 401 && $ca_crash eq '',
        '(9) a corrupt account record fails closed at check time - 401, never a crash, never a 200' )
      or diag("route $ca_code, crash: $ca_crash");
    is( ordinary( $rt, $stand_cookie ), 200,
        '(9) guard: the standing helper is untouched by a neighbour corrupt record' );

    # The account write itself refused by storage - the epoch
    # bump a rotation depends on cannot land. The secure write
    # renames a staging file over the record; refusing that one
    # rename is the seam. The operation must die in words, and
    # the old record must stand unchanged behind it: a rotation
    # that cannot be written is never reported as done.
    $rt->{auth}->add_user( username => 'sf_rot', password => 'sf-rot-old-1234', role => 'helper' );
    my $rot_file = File::Spec->catfile( $rt->{paths}->users_root, 'sf_rot.json' );
    local $FAIL_RENAME_573{$rot_file} = 1;
    my $rot_ok = eval {
        $rt->{auth}->add_user( username => 'sf_rot', password => 'sf-rot-new-4567', role => 'helper' );
        1;
    };
    my $rot_error = $@ || '';
    delete $FAIL_RENAME_573{$rot_file};
    ok( !$rot_ok && $rot_error =~ /sf_rot|Unable/i,
        '(9) guard: a rotation whose account write is refused dies in words, never silent success' )
      or diag("ok=" . ( $rot_ok || 0 ) . ", error: $rot_error");
    my ($old_still) = login( $rt, 'sf_rot', 'sf-rot-old-1234' );
    is( $old_still, 302,
        '(9) guard: the refused rotation leaves the old record standing, as its error said' );

    # --- The logout deletion seam --------------------------------
    # THE CONTRACT, a disjunction on purpose: logout must never
    # answer silent success while the presented session still
    # works. A fix may delete the record and fail loudly when
    # the deletion is refused, or it may make the session dead
    # another way (an epoch or tombstone that lands); either
    # passes. Loud means an exception out of the route, a 5xx,
    # or a non-redirect body naming the failure. The clean 302
    # redirect with the cookie expired is the silent success
    # this cell forbids beside a live session. Whether the other
    # sessions survive a FAILED logout is not pinned: an
    # epoch fallback that cuts them all is an honest, safe
    # answer to a store that will not delete.
    $rt->{auth}->add_user( username => 'sf_victim', password => 'sf-victim-pass-123', role => 'helper' );
    my ( undef, $victim_cookie, $victim_id ) = login( $rt, 'sf_victim', 'sf-victim-pass-123' );
    my $victim_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$victim_id.json" );
    ok( ordinary( $rt, $victim_cookie ) == 200 && -f $victim_file,
        'premise: the deletion-seam session is live and its record stands where the store put it' );
    local $FAIL_UNLINK_573{$victim_file} = 1;
    my $probe_unlink = unlink $victim_file;
    ok( !$probe_unlink && -f $victim_file && ordinary( $rt, $victim_cookie ) == 200,
        'premise: storage really refuses this unlink, and the session is still live behind the refusal' );
    my ( $lo_code, $lo_body ) = ( 0, '' );
    my $lo_ok = eval {
        ( $lo_code, $lo_body ) = request( $rt, path => '/logout', cookie => $victim_cookie );
        1;
    };
    my $lo_crash = $@ || '';
    delete $FAIL_UNLINK_573{$victim_file};
    my ( $after_code, $after_crash ) = ordinary_or_crash( $rt, $victim_cookie );
    my $loud = !$lo_ok
      || $lo_code >= 500
      || ( $lo_code != 302 && $lo_body =~ /fail|unable|error|could not/i );
    ok( $after_code == 401 || $loud,
        '(10) a refused logout deletion is loud, or the session is dead anyway - never a clean redirect beside a live session' )
      or diag("logout $lo_code body [$lo_body] crash [$lo_crash], session after: $after_code $after_crash");
}

# =====================================================================
# Layered roots (mapping seat 8). Sessions and accounts may
# stand in an inherited layer while the running dashboard
# writes a deeper one; a revocation that scans or tombstones
# only the write root leaves the inherited session live. The
# first users are minted for real while the home layer is the
# only layer, then a project layer appears over them - the
# way an operator roots a dashboard in a project under a home
# that already held helper logins.
# =====================================================================
{
    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    $rt->{auth}->add_user( username => 'lay_old',   password => 'lay-old-pass-123',   role => 'helper' );
    $rt->{auth}->add_user( username => 'lay_gone',  password => 'lay-gone-pass-123',  role => 'helper' );
    $rt->{auth}->add_user( username => 'lay_stand', password => 'lay-stand-pass-123', role => 'helper' );
    my ( undef, $old_cookie,   $old_id )   = login( $rt, 'lay_old',   'lay-old-pass-123' );
    my ( undef, $gone_cookie,  $gone_id )  = login( $rt, 'lay_gone',  'lay-gone-pass-123' );
    my ( undef, $stand_cookie, $stand_id ) = login( $rt, 'lay_stand', 'lay-stand-pass-123' );

    my $proj = File::Spec->catdir( $home, 'proj' );
    make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
    $ENV{HOME} = $home;
    chdir $proj or die "Unable to chdir to $proj: $!";
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    $rt = build_runtime( $home, $paths );
    chdir $proj or die "Unable to chdir to $proj: $!";

    my @sess_roots = $paths->sessions_roots;
    my @user_roots = $paths->users_roots;
    my $inherited  = $sess_roots[-1];
    ok( @sess_roots == 2 && @user_roots == 2
          && $paths->sessions_root eq $sess_roots[0]
          && -f File::Spec->catfile( $inherited, "$old_id.json" )
          && !-e File::Spec->catfile( $sess_roots[0], "$old_id.json" )
          && -f File::Spec->catfile( $user_roots[-1], 'lay_old.json' )
          && !-e File::Spec->catfile( $user_roots[0], 'lay_old.json' ),
        'premise: the layers are really layered - session and account stand in the inherited root only' )
      or diag( "sessions: @sess_roots users: @user_roots" );
    ok( ordinary( $rt, $old_cookie ) == 200 && ordinary( $rt, $gone_cookie ) == 200
          && ordinary( $rt, $stand_cookie ) == 200,
        'premise: the inherited sessions are all valid under the deeper write layer' );

    # Rotation writes the new record in the write root, over an
    # inherited account and an inherited session.
    $rt->{auth}->add_user( username => 'lay_old', password => 'lay-old-new-4567', role => 'helper' );
    ok( -f File::Spec->catfile( $user_roots[-1], 'lay_old.json' ),
        'premise: the inherited account still stands after the rotation' );
    is( ordinary( $rt, $old_cookie ), 401,
        '(11) a write-root rotation cuts the inherited-layer session of an inherited account' );
    my ( $lay_fresh, $lay_cookie ) = login( $rt, 'lay_old', 'lay-old-new-4567' );
    ok( $lay_fresh == 302 && ordinary( $rt, $lay_cookie ) == 200,
        '(11) guard: the rotated layered user logs in again and works' );

    $rt->{auth}->remove_user('lay_gone');
    is( ordinary( $rt, $gone_cookie ), 401,
        '(11) removal cuts the inherited-layer session while another helper stands' );

    # A write-root account whose session record stands in the
    # inherited layer - minted by a real login, the record then
    # standing where a dashboard rooted at the home layer would
    # have put it, its content untouched. A scan of the write
    # root alone never sees it.
    $rt->{auth}->add_user( username => 'lay_write', password => 'lay-write-old-123', role => 'helper' );
    my ( undef, $write_cookie, $write_id ) = login( $rt, 'lay_write', 'lay-write-old-123' );
    CORE::rename( File::Spec->catfile( $sess_roots[0], "$write_id.json" ),
        File::Spec->catfile( $inherited, "$write_id.json" ) )
      or die "Unable to stage the inherited session record: $!";
    ok( -f File::Spec->catfile( $inherited, "$write_id.json" )
          && !-e File::Spec->catfile( $sess_roots[0], "$write_id.json" )
          && -f File::Spec->catfile( $user_roots[0], 'lay_write.json' )
          && ordinary( $rt, $write_cookie ) == 200,
        'premise: a write-root account with its session in the inherited root, live before the event' );
    $rt->{auth}->add_user( username => 'lay_write', password => 'lay-write-new-456', role => 'helper' );
    is( ordinary( $rt, $write_cookie ), 401,
        '(11) rotation cuts an inherited-layer session record of a write-root account' );
    is( ordinary( $rt, $stand_cookie ), 200,
        '(11) guard: the inherited stander session stands through every layered cut' );
    chdir $REPO or die "Unable to chdir to $REPO: $!";
}


# =====================================================================
# Removal order, revoke over every visible copy, and the
# unreadable logout - the three reviewer seats. Layering is
# staged as cell 11 stages it and proven by paths each time.
# =====================================================================
{
    # --- (13) A refused inherited unlink must not resurrect ----
    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    $rt->{auth}->add_user( username => 'ord_victim', password => 'ord-old-pass-123', role => 'helper' );
    $rt->{auth}->add_user( username => 'ord_stand',  password => 'ord-stand-12345',  role => 'helper' );
    my ( undef, $victim_cookie ) = login( $rt, 'ord_victim', 'ord-old-pass-123' );
    my ( undef, $stand_cookie )  = login( $rt, 'ord_stand',  'ord-stand-12345' );

    my $proj = File::Spec->catdir( $home, 'proj' );
    make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
    $ENV{HOME} = $home;
    chdir $proj or die "Unable to chdir to $proj: $!";
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    $rt = build_runtime( $home, $paths );
    chdir $proj or die "Unable to chdir to $proj: $!";
    my @user_roots = $paths->users_roots;
    my $inherited_user = File::Spec->catfile( $user_roots[-1], 'ord_victim.json' );
    ok( @user_roots == 2 && -f $inherited_user
          && !-e File::Spec->catfile( $user_roots[0], 'ord_victim.json' )
          && ordinary( $rt, $victim_cookie ) == 200,
        'premise: the home session is live under the project layer, account inherited only' );

    $rt->{auth}->add_user( username => 'ord_victim', password => 'ord-new-pass-456', role => 'helper' );
    ok( -f $inherited_user && ordinary( $rt, $victim_cookie ) == 401,
        'premise: the project rotation cut the home session, the inherited record standing' );

    local $FAIL_UNLINK_573{$inherited_user} = 1;
    my $probe = unlink $inherited_user;
    ok( !$probe && -f $inherited_user && $SEAM_BIT_573{$inherited_user},
        'premise: storage really refuses the inherited unlink, the record standing' );
    my $bits_before = $SEAM_BIT_573{$inherited_user};
    my $remove_ok = eval { $rt->{auth}->remove_user('ord_victim'); 1 };
    my $remove_error = $@ || '';
    delete $FAIL_UNLINK_573{$inherited_user};
    ok( !$remove_ok && $remove_error =~ /ord_victim|Unable/i
          && $SEAM_BIT_573{$inherited_user} > $bits_before,
        '(13) a removal whose inherited unlink is refused fails loudly, the seam bitten in the run' )
      or diag( "ok=" . ( $remove_ok || 0 ) . ", error: $remove_error" );
    is( ordinary( $rt, $victim_cookie ), 401,
        '(13) the failed removal does not resurrect the session the rotation cut' );
    my ($old_login) = login( $rt, 'ord_victim', 'ord-old-pass-123' );
    is( $old_login, 401,
        '(13) the failed removal does not resurrect the old inherited password either' );
    is( ordinary( $rt, $stand_cookie ), 200,
        '(13) guard: the stander stands through the failed removal' );
    chdir $REPO or die "Unable to chdir to $REPO: $!";
}
{
    # --- (14) Revoke cuts every visible copy --------------------
    my $home = tempdir( CLEANUP => 1 );
    my $home_rt = build_runtime($home);
    $home_rt->{auth}->add_user( username => 'vis_rev', password => 'vis-rev-pass-123', role => 'helper' );
    $home_rt->{auth}->add_user( username => 'vis_all', password => 'vis-all-pass-123', role => 'helper' );
    my ( undef, $rev_cookie ) = login( $home_rt, 'vis_rev', 'vis-rev-pass-123' );
    my ( undef, $all_cookie ) = login( $home_rt, 'vis_all', 'vis-all-pass-123' );
    ok( ordinary( $home_rt, $rev_cookie ) == 200 && ordinary( $home_rt, $all_cookie ) == 200,
        'premise: the home-rooted context accepts both inherited sessions before any revoke' );

    my $proj = File::Spec->catdir( $home, 'proj' );
    make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
    my $to_project = sub {
        $ENV{HOME} = $home;
        chdir $proj or die "Unable to chdir to $proj: $!";
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $rt = build_runtime( $home, $paths );
        chdir $proj or die "Unable to chdir to $proj: $!";
        return $rt;
    };
    my $proj_rt = $to_project->();
    my @user_roots = $proj_rt->{paths}->users_roots;
    ok( @user_roots == 2
          && -f File::Spec->catfile( $user_roots[-1], 'vis_rev.json' )
          && !-e File::Spec->catfile( $user_roots[0], 'vis_rev.json' )
          && ordinary( $proj_rt, $rev_cookie ) == 200,
        'premise: the account is inherited only and its session live in the project context' );

    my ( $rev_out, $rev_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'vis_rev' );
    ok( $rev_exit == 0 && ordinary( $proj_rt, $rev_cookie ) == 401,
        'premise: the project revoke succeeded and cut the session in its own context' )
      or diag("exit $rev_exit: $rev_out");
    $home_rt = build_runtime($home);
    is( ordinary( $home_rt, $rev_cookie ), 401,
        '(14) a project-context revoke cuts the inherited session in the home-rooted context too' );
    is( ordinary( $home_rt, $all_cookie ), 200,
        '(14) guard: the other inherited session still stands at home' );

    $proj_rt = $to_project->();
    my ( $all_out, $all_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
    ok( $all_exit == 0, 'premise: the project --all revoke succeeded' )
      or diag("exit $all_exit: $all_out");
    $home_rt = build_runtime($home);
    is( ordinary( $home_rt, $all_cookie ), 401,
        '(14) a project-context --all cuts the inherited session at home too' );
    my ( $fresh, $fresh_cookie ) = login( $home_rt, 'vis_rev', 'vis-rev-pass-123' );
    ok( $fresh == 302 && ordinary( $home_rt, $fresh_cookie ) == 200,
        '(14) guard: the account and password stand at home, a fresh login works' );
    chdir $REPO or die "Unable to chdir to $REPO: $!";
}
{
    # --- (15) Logout over an unreadable record ------------------
    # When the record cannot be read, logout cannot prove that the
    # presented cookie belongs to this peer. It must refuse loudly
    # and leave the unreadable record alone, so a cookie stolen from
    # another address cannot end that peer's live session.
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user( username => 'unr_victim', password => 'unr-victim-12345', role => 'helper' );
    $rt->{auth}->add_user( username => 'unr_stand',  password => 'unr-stand-123456', role => 'helper' );
    my ( undef, $victim_cookie, $victim_id ) = login( $rt, 'unr_victim', 'unr-victim-12345' );
    my ( undef, $stand_cookie ) = login( $rt, 'unr_stand', 'unr-stand-123456' );
    my $victim_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$victim_id.json" );
    ok( ordinary( $rt, $victim_cookie ) == 200 && -f $victim_file,
        'premise: the unreadable-logout session is live and its record stands' );

    local $FAIL_OPEN_573{$victim_file} = 1;
    my $probe_ok = open my $probe_fh, '<:raw', $victim_file;
    my $probe_errno = $! + 0;
    close $probe_fh if $probe_ok;
    ok( !$probe_ok && $probe_errno == 13 && $SEAM_BIT_573{$victim_file}
          && ordinary( $rt, $victim_cookie ) == 401,
        'premise: the record really cannot be opened, and authorisation fails closed behind it' );
    my $bits_before = $SEAM_BIT_573{$victim_file};
    my ( $lo_code, $lo_body ) = ( 0, '' );
    my $lo_ok = eval {
        ( $lo_code, $lo_body ) = request(
            $rt,
            path       => '/logout',
            cookie     => $victim_cookie,
            remote_addr => '203.0.113.99',
        );
        1;
    };
    my $lo_crash = $@ || '';
    my $bit_in_run = $SEAM_BIT_573{$victim_file} > $bits_before;
    delete $FAIL_OPEN_573{$victim_file};
    my ( $after_code, $after_crash ) = ordinary_or_crash( $rt, $victim_cookie );
    my $loud = $bit_in_run && ( !$lo_ok
      || $lo_code >= 500
      || ( $lo_code != 302 && $lo_body =~ /fail|unable|error|could not/i ) );
    ok( $loud && $after_code == 200,
        '(15) logout refuses an unreadable record from a different address and leaves its live session intact' )
      or diag("logout $lo_code body [$lo_body] crash [$lo_crash] bit=$bit_in_run, session after: $after_code $after_crash");
    is( ordinary( $rt, $stand_cookie ), 200,
        '(15) guard: the stander stands through the unreadable logout' );
}

{
    # --- (16) No handle open at the revoke rename ---------------
    # On Windows a file a process still holds open cannot be
    # renamed over, so a revoke that stores the bumped record
    # while its own read handle stands fails there and only
    # there. Unix renames over an open file, so the seam at
    # the top of this file witnesses the handles held to the
    # destination at the rename, by device and inode; on
    # Windows no witness is recorded and the revoke succeeding
    # is the cell. A fix that never renames onto the record
    # passes by the session being dead; a fix that renames
    # with the handle held fails on every leg, not only the
    # one that happens to refuse it.
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user( username => 'held_victim', password => 'held-victim-1234', role => 'helper' );
    $rt->{auth}->add_user( username => 'held_stand',  password => 'held-stand-12345', role => 'helper' );
    my ( undef, $victim_cookie ) = login( $rt, 'held_victim', 'held-victim-1234' );
    my ( undef, $stand_cookie )  = login( $rt, 'held_stand',  'held-stand-12345' );
    my $victim_file = File::Spec->catfile( $rt->{paths}->users_root, 'held_victim.json' );
    ok( ordinary( $rt, $victim_cookie ) == 200 && -f $victim_file,
        'premise: the held-handle session is live and its account record stands' );

  SKIP: {
        skip 'no descriptor witness on Windows - the revoke below is the cell there', 1
          if $^O eq 'MSWin32';
        my $probe_dst = File::Spec->catfile( $rt->{home}, 'witness-destination' );
        my $probe_src = File::Spec->catfile( $rt->{home}, 'witness-source' );
        wfile( $probe_dst, "old\n" );
        wfile( $probe_src, "new\n" );
        local $WITNESS_RENAME_573{$probe_dst} = 1;
        open my $held_fh, '<:raw', $probe_dst or die "Unable to hold the probe file: $!";
        rename $probe_src, $probe_dst or die "Unable to rename the probe file: $!";
        my $held_seen = $RENAME_OPEN_573{$probe_dst};
        close $held_fh;
        delete $RENAME_OPEN_573{$probe_dst};
        wfile( $probe_src, "newer\n" );
        rename $probe_src, $probe_dst or die "Unable to rename the probe file again: $!";
        ok( defined $held_seen && $held_seen >= 1
              && defined $RENAME_OPEN_573{$probe_dst} && $RENAME_OPEN_573{$probe_dst} == 0,
            'premise: the witness sees a deliberately held handle at a rename, and none once it is closed' )
          or diag( 'held ' . ( defined $held_seen ? $held_seen : 'unseen' )
              . ', closed ' . ( defined $RENAME_OPEN_573{$probe_dst} ? $RENAME_OPEN_573{$probe_dst} : 'unseen' ) );
    }

    local $WITNESS_RENAME_573{$victim_file} = 1;
    my $revoke_ok = eval { $rt->{auth}->revoke_sessions('held_victim'); 1 };
    my $revoke_error = $@ || '';
    my $held = $RENAME_OPEN_573{$victim_file};
    ok( $revoke_ok && ordinary( $rt, $victim_cookie ) == 401
          && ( !defined $held || $held == 0 ),
        '(16) a revoke closes the account record before renaming over it, and the session is dead' )
      or diag( "revoke ok=" . ( $revoke_ok || 0 ) . " error [$revoke_error], handles held at the rename: "
          . ( defined $held ? $held : 'no rename witnessed' ) );
    my ( $fresh, $fresh_cookie ) = login( $rt, 'held_victim', 'held-victim-1234' );
    ok( $fresh == 302 && ordinary( $rt, $fresh_cookie ) == 200
          && ordinary( $rt, $stand_cookie ) == 200,
        '(16) guard: the account and password stand, a fresh login works and the stander stands' );
}
{
    # --- (17) The first login after upgrade keeps its layer -----
    # Epoch-less home accounts, staged the way an upgrade finds
    # them: a product-written stretched record with only the
    # epoch the old product never wrote taken away, twice, and
    # the old single-round shape t/1025 stages. Each is first
    # logged in under a project layer - the login must work,
    # everyone logging in again is the ruling - and then the
    # home layer alone revokes one and removes the others. A
    # backfill that writes the write root turns the inherited
    # grant into a project copy those home operations cannot
    # reach, session and password alike; one that writes the
    # account's own layer is cut by both.
    my $home = tempdir( CLEANUP => 1 );
    my $home_rt = build_runtime($home);
    $home_rt->{auth}->add_user( username => 'bf_stand', password => 'bf-stand-1234567', role => 'helper' );
    my ( undef, $stand_cookie ) = login( $home_rt, 'bf_stand', 'bf-stand-1234567' );
    my %pass = (
        bf_rev    => 'bf-rev-pass-12345',
        bf_gone   => 'bf-gone-pass-1234',
        bf_legacy => 'bf-legacy-pass-12',
    );
    for my $name (qw(bf_rev bf_gone)) {
        $home_rt->{auth}->add_user( username => $name, password => $pass{$name}, role => 'helper' );
        my $file = File::Spec->catfile( $home_rt->{paths}->users_root, "$name.json" );
        open my $fh, '<:raw', $file or die "Unable to read $file: $!";
        local $/;
        my $record = $JSON->decode( scalar <$fh> );
        close $fh;
        delete $record->{session_epoch};
        wfile( $file, $JSON->encode($record) );
    }
    my $legacy_salt = 'legacy-salt-for-bf_legacy';
    wfile(
        File::Spec->catfile( $home_rt->{paths}->users_root, 'bf_legacy.json' ),
        $JSON->encode( {
            username      => 'bf_legacy',
            role          => 'helper',
            salt          => $legacy_salt,
            password_hash => sha256_hex( join ':', $legacy_salt, 'bf_legacy', $pass{bf_legacy} ),
            updated_at    => '2026-01-01T00:00:00Z',
        } )
    );

    my $proj = File::Spec->catdir( $home, 'proj' );
    make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
    my $to_project = sub {
        $ENV{HOME} = $home;
        chdir $proj or die "Unable to chdir to $proj: $!";
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $rt = build_runtime( $home, $paths );
        chdir $proj or die "Unable to chdir to $proj: $!";
        return $rt;
    };
    my $proj_rt = $to_project->();
    my @user_roots = $proj_rt->{paths}->users_roots;
    ok( @user_roots == 2
          && !( grep { -e File::Spec->catfile( $user_roots[0], "$_.json" ) } keys %pass )
          && ( grep { -f File::Spec->catfile( $user_roots[-1], "$_.json" ) } keys %pass ) == 3,
        'premise: the three epoch-less accounts stand in the home layer only' )
      or diag("users: @user_roots");

    my %cookies;
    my $logins_live = 1;
    for my $name ( sort keys %pass ) {
        my ( $code, $cookie ) = login( $proj_rt, $name, $pass{$name} );
        $cookies{$name} = $cookie;
        $logins_live = 0 if $code != 302 || ordinary( $proj_rt, $cookie ) != 200;
    }
    ok( $logins_live && ordinary( $proj_rt, $stand_cookie ) == 200,
        'premise: the first login after upgrade works under the project layer for every shape, stander beside them' );

    $home_rt = build_runtime($home);
    my ( undef, $rev_exit )  = run_d2_cmd( 'auth', 'revoke-sessions', 'bf_rev' );
    my ( undef, $gone_exit ) = run_d2_cmd( 'auth', 'remove-user', 'bf_gone' );
    my ( undef, $leg_exit )  = run_d2_cmd( 'auth', 'remove-user', 'bf_legacy' );
    ok( $rev_exit == 0 && $gone_exit == 0 && $leg_exit == 0,
        'premise: the home-only revoke and removals each report success' )
      or diag("exits: revoke $rev_exit, removals $gone_exit and $leg_exit");

    $proj_rt = $to_project->();
    is( ordinary( $proj_rt, $cookies{bf_rev} ), 401,
        '(17) a home-only revoke cuts the session the upgrade login minted in the project' );
    my ($gone_login) = login( $proj_rt, 'bf_gone', $pass{bf_gone} );
    ok( ordinary( $proj_rt, $cookies{bf_gone} ) == 401 && $gone_login == 401,
        '(17) a home-only removal cuts that session and leaves no project password standing' )
      or diag("session " . ordinary( $proj_rt, $cookies{bf_gone} ) . ", login again $gone_login");
    my ($legacy_login) = login( $proj_rt, 'bf_legacy', $pass{bf_legacy} );
    ok( ordinary( $proj_rt, $cookies{bf_legacy} ) == 401 && $legacy_login == 401,
        '(17) the old single-round shape likewise - its upgrade login grants nothing the home removal cannot reach' )
      or diag("session " . ordinary( $proj_rt, $cookies{bf_legacy} ) . ", login again $legacy_login");
    my ( $fresh, $fresh_cookie ) = login( $proj_rt, 'bf_rev', $pass{bf_rev} );
    ok( $fresh == 302 && ordinary( $proj_rt, $fresh_cookie ) == 200
          && ordinary( $proj_rt, $stand_cookie ) == 200,
        '(17) guard: the revoked account logs in again in the project and the stander stands' );
    chdir $REPO or die "Unable to chdir to $REPO: $!";
}

# =====================================================================
# The create-minted session (the neighbour constraint, pinned). The
# older suites mint sessions through SessionStore create directly,
# against a standing account, so the epoch must be bound where the
# record is created, not only on the login route - and a session so
# minted must be cut by every cut a login-minted one is. Three
# distinct create-minted sessions, one per event, each proven live
# on the ordinary route before its event, a stander throughout.
# =====================================================================
{
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user( username => 'create_stand', password => 'create-stand-123', role => 'helper' );
    my ( undef, $stand_cookie ) = login( $rt, 'create_stand', 'create-stand-123' );

    # create_cookie($username) - the neighbour shape exactly: a
    # session minted by SessionStore create against a standing
    # account, no login POST anywhere near it.
    my $create_cookie = sub {
        my ($username) = @_;
        my $session = $rt->{sessions}->create(
            username    => $username,
            role        => 'helper',
            remote_addr => $REMOTE,
        );
        return 'dashboard_session=' . $session->{session_id};
    };

    $rt->{auth}->add_user( username => 'create_rot', password => 'create-rot-old-123', role => 'helper' );
    my $rot_cookie = $create_cookie->('create_rot');
    ok( ordinary( $rt, $rot_cookie ) == 200 && ordinary( $rt, $stand_cookie ) == 200,
        'premise: a create-minted session validates against its standing account, stander beside it' );
    $rt->{auth}->add_user( username => 'create_rot', password => 'create-rot-new-456', role => 'helper' );
    is( ordinary( $rt, $rot_cookie ), 401,
        '(12) rotation cuts a create-minted session - the epoch is bound at create, not only at login' );
    my ( $rot_fresh, $rot_fresh_cookie ) = login( $rt, 'create_rot', 'create-rot-new-456' );
    ok( $rot_fresh == 302 && ordinary( $rt, $rot_fresh_cookie ) == 200
          && ordinary( $rt, $stand_cookie ) == 200,
        '(12) guard: a fresh login after the rotation works and the stander stands' );

    $rt->{auth}->add_user( username => 'create_rem', password => 'create-rem-pass-123', role => 'helper' );
    my $rem_cookie = $create_cookie->('create_rem');
    is( ordinary( $rt, $rem_cookie ), 200,
        'premise: the second create-minted session is live before removal' );
    $rt->{auth}->remove_user('create_rem');
    is( ordinary( $rt, $rem_cookie ), 401,
        '(12) removal cuts a create-minted session while another helper stands' );

    $rt->{auth}->add_user( username => 'create_rev', password => 'create-rev-pass-123', role => 'helper' );
    my $rev_cookie = $create_cookie->('create_rev');
    is( ordinary( $rt, $rev_cookie ), 200,
        'premise: the third create-minted session is live before the revoke command' );
    run_d2_cmd( 'auth', 'revoke-sessions', 'create_rev' );
    is( ordinary( $rt, $rev_cookie ), 401,
        '(12) revoke-sessions cuts a create-minted session too' );
}

# =====================================================================
# Silent failure in the real command, where the in-process seam
# cannot reach: the CLI is a child process, so the CORE::GLOBAL
# overrides at the top of this file never see its syscalls. The
# honest seam is the one t/1037 already uses to witness the auth
# chain - a module loaded into every perl of the chain through
# PERL5OPT - here refusing named renames and unlinks with EACCES
# before any product module compiles, and logging every load and
# refusal. Permission bits were rejected for the reasons in the
# deletion-seam comment above (root, self-re-hardening state
# directories), and a directory at the record path reads as a
# record already gone. Each home is warmed with one real command
# first, so the runtime is staged and the seamed run is the revoke
# alone. A refusal is matched on a normalised path fragment, never
# a whole path, so a canonicalised temp root cannot dodge it.
# THE --all CONTRACT, chosen here: best effort, then loud. A
# revocation of everyone is an incident response; one corrupt or
# unwritable account must not leave every other session live, and
# must not be swallowed either. So --all cuts every session that
# can be cut and still exits non-zero, in words, naming the
# failure - never exit 0, never a first-failure abort that leaves
# cuttable sessions standing. That is implementable in the plain
# way: collect the failures, finish the sweep, report them.
# =====================================================================
{
    my $seam_dir = tempdir( CLEANUP => 1 );
    my $seam_log = File::Spec->catfile( $seam_dir, 'seam.log' );
    wfile( File::Spec->catfile( $seam_dir, 'FailStore573.pm' ), <<'SEAM' );
package FailStore573;
use strict;
use warnings;
sub _norm { my $p = shift; $p = '' if !defined $p; $p =~ s{\\}{/}g; return $p }
sub _refused {
    my ( $env, $path ) = @_;
    my $list = $ENV{$env} || '';
    return 0 if $list eq '';
    my $normalised = _norm($path);
    for my $fragment ( split /;/, $list ) {
        next if $fragment eq '';
        return 1 if index( $normalised, $fragment ) >= 0;
    }
    return 0;
}
sub _note {
    my ($what) = @_;
    my $log = $ENV{DD573_SEAM_LOG} or return;
    if ( open my $fh, '>>', $log ) { print {$fh} "$what\n"; close $fh }
    return;
}
BEGIN {
    _note('loaded');
    *CORE::GLOBAL::rename = sub ($$) {
        if ( _refused( 'DD573_FAIL_RENAME', $_[1] ) ) {
            _note("refused rename $_[1]");
            $! = 13;
            return 0;
        }
        return CORE::rename( $_[0], $_[1] );
    };
    my %readdir_refused;
    *CORE::GLOBAL::opendir = sub (*$) {
        if ( _refused( 'DD573_FAIL_OPENDIR', $_[1] ) ) {
            _note("refused opendir $_[1]");
            $! = 13;
            return 0;
        }
        my $opened = CORE::opendir( $_[0], $_[1] );
        delete $readdir_refused{"$_[0]"};
        $readdir_refused{"$_[0]"} = $_[1]
          if $opened && _refused( 'DD573_FAIL_READDIR', $_[1] );
        return $opened;
    };
    *CORE::GLOBAL::readdir = sub (*) {
        if ( my $path = $readdir_refused{"$_[0]"} ) {
            _note("refused readdir $path");
            $! = 5;
            return;
        }
        return wantarray ? CORE::readdir( $_[0] ) : scalar CORE::readdir( $_[0] );
    };
    *CORE::GLOBAL::unlink = sub (@) {
        my @refused = grep { _refused( 'DD573_FAIL_UNLINK', $_ ) } @_;
        if (@refused) {
            _note("refused unlink $_") for @refused;
            my @keep = grep { !_refused( 'DD573_FAIL_UNLINK', $_ ) } @_;
            CORE::unlink(@keep) if @keep;
            $! = 13;
            return scalar @keep;
        }
        return CORE::unlink(@_);
    };
    require Cwd;
    require Developer::Dashboard::PathRegistry;
    {
        no warnings 'redefine';
        my $existing = Developer::Dashboard::PathRegistry->can('_existing_layer_dirs_for');
        *Developer::Dashboard::PathRegistry::_existing_layer_dirs_for = sub {
            my ( $self, $parent, %args ) = @_;
            my $path = File::Spec->catdir( $parent, '.developer-dashboard' );
            my $path_identity = Cwd::abs_path($path) // File::Spec->canonpath($path);
            my $target = $ENV{DD573_FAIL_STAT} || '';
            my $target_identity = $target ne ''
              ? ( Cwd::abs_path($target) // File::Spec->canonpath($target) )
              : '';
            if ( $target_identity ne '' && $path_identity eq $target_identity ) {
                _note("refused stat $path");
                die "Unable to judge the runtime layer $path (Permission denied)\n"
                  if $args{strict};
                return ();
            }
            return $existing->(@_);
        };
    }
}
1;
SEAM

    # seamed($rename, $unlink, $code) - runs code with the seam
    # loaded into every child perl, refusing the named fragments.
    # Any standing PERL5OPT (a coverage switch, say) is kept.
    my $seamed = sub {
        my ( $rename, $unlink, $code, $stat ) = @_;
        local $ENV{PERL5LIB} = join( $Config::Config{path_sep}, $seam_dir,
            File::Spec->catdir( $REPO, 'lib' ), $ENV{PERL5LIB} );
        local $ENV{PERL5OPT} = join( ' ',
            grep { defined $_ && $_ ne '' } ( $ENV{PERL5OPT}, '-MFailStore573' ) );
        local $ENV{DD573_SEAM_LOG}    = $seam_log;
        local $ENV{DD573_FAIL_RENAME} = $rename;
        local $ENV{DD573_FAIL_UNLINK} = $unlink;
        local $ENV{DD573_FAIL_STAT}   = $stat || '';
        return $code->();
    };
    my $seam_notes = sub {
        return '' if !-e $seam_log;
        open my $fh, '<', $seam_log or return '';
        local $/;
        my $text = <$fh>;
        close $fh;
        return defined $text ? $text : '';
    };
    my $seam_loads = sub { return scalar( () = $seam_notes->() =~ /^loaded$/mg ) };

    # notes_since($mark) - the seam log written since a mark taken
    # as its length, so a refusal is credited to the one run that
    # drew it and never to an earlier probe. EVERY staging below
    # carries its own witness: one probe for all would leave a
    # fragment that matches nothing in this home, or a chain that
    # drops PERL5OPT, looking exactly like a store that refused.
    # The witnesses are standing d2 commands, not the revoke
    # itself, on purpose: an epoch fix never unlinks a session
    # and a session-deleting fix never renames an account, so
    # requiring the refusal inside the revoke would forbid a
    # ruled fix. What the revoke verdict does require is that its
    # LOUD escape was really drawn by a refusal logged during
    # that run; the other escape is the session really dead,
    # against fragments the witness proved bite on this home.
    my $notes_since = sub {
        my ($mark) = @_;
        my $notes = $seam_notes->();
        return length($notes) > $mark ? substr( $notes, $mark ) : '';
    };
    my $normalised = sub { my $path = shift; $path =~ s{\\}{/}g; return $path };

    # --- (9) One revoke against an unwritable store ----------------
    # Every rename into the users or sessions store and every unlink
    # from either is refused: no epoch bump can land in the account
    # record and no session record can be deleted. A fix that cuts
    # the session another way, somewhere storage still accepts,
    # passes by the session being dead; a fix that cannot must say
    # so. Exit 0 beside a live session is the only failure.
    {
        my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
        $rt->{auth}->add_user( username => 'sf_cli_stand', password => 'sf-cli-stand-123', role => 'helper' );
        $rt->{auth}->add_user( username => 'sf_cli_victim', password => 'sf-cli-victim-123', role => 'helper' );
        my ( undef, $cookie, $victim_session_id ) = login( $rt, 'sf_cli_victim', 'sf-cli-victim-123' );
        $rt->{auth}->add_user( username => 'sf_cli_probe_gone', password => 'sf-cli-probe-123', role => 'helper' );
        run_d2_cmd( 'auth', 'list-users' );
        is( ordinary( $rt, $cookie ), 200,
            'premise: the unwritable-store session is live, the command runtime already staged' );

        my $probe_src = File::Spec->catfile( $seam_dir, 'probe-source' );
        my $probe_dst = File::Spec->catfile( $seam_dir, 'users', 'probe.json' );
        my $probe_del = File::Spec->catfile( $seam_dir, 'sessions', 'probe.json' );
        wfile( $probe_src, "x\n" );
        wfile( $probe_del, "x\n" );
        my $probe_exit = $seamed->( '/users/;/sessions/', '/users/;/sessions/', sub {
            my $status = system $^X, '-e',
              'exit( ( rename( $ARGV[0], $ARGV[1] ) ? 1 : 0 ) + ( unlink( $ARGV[2] ) ? 2 : 0 ) )',
              $probe_src, $probe_dst, $probe_del;
            return $status >> 8;
        } );
        ok( $probe_exit == 0 && -f $probe_src && -f $probe_del && !-e $probe_dst
              && $seam_notes->() =~ /loaded/,
            'premise: the PERL5OPT seam really refuses those syscalls in a child perl' )
          or diag( "probe exit $probe_exit, seam log: " . $seam_notes->() );

        # This staging's own witnesses, in the real d2 chain in
        # this home, under the exact fragments the revoke runs
        # under: add-user really renames into the users store and
        # remove-user really unlinks from it, so a PERL5OPT the
        # chain dropped or a fragment this home's paths dodge
        # fails here, by name, instead of passing the revoke
        # vacuously. No standing command writes the sessions
        # store, so its half is the child-perl probe above plus
        # the victim record's own path carrying the fragment.
        my $mark = length $seam_notes->();
        my ( $probe_add_out, $probe_add_exit ) = $seamed->( '/users/;/sessions/', '/users/;/sessions/',
            sub { run_d2_cmd_stdin( "sf-cli-probe-456\n", 'auth', 'add-user', 'sf_cli_probe_new', '--password-stdin' ) } );
        ok( $probe_add_exit != 0
              && $notes_since->($mark) =~ m{^refused rename .*[/\\]users[/\\]sf_cli_probe_new\.json$}m
              && !-e File::Spec->catfile( $rt->{paths}->users_root, 'sf_cli_probe_new.json' )
              && index( $normalised->( File::Spec->catfile( $rt->{paths}->sessions_root, "$victim_session_id.json" ) ), '/sessions/' ) >= 0,
            'premise: this staging seam refuses a users rename in the real d2 chain, and the victim session path carries its fragment' )
          or diag( "add exit $probe_add_exit, output: $probe_add_out, seam: " . $notes_since->($mark) );
        $mark = length $seam_notes->();
        my ( $probe_rm_out, $probe_rm_exit ) = $seamed->( '/users/;/sessions/', '/users/;/sessions/',
            sub { run_d2_cmd( 'auth', 'remove-user', 'sf_cli_probe_gone' ) } );
        ok( $notes_since->($mark) =~ m{^refused unlink .*[/\\]users[/\\]sf_cli_probe_gone\.json$}m
              && -f File::Spec->catfile( $rt->{paths}->users_root, 'sf_cli_probe_gone.json' )
              && ordinary( $rt, $cookie ) == 200,
            'premise: this staging seam refuses a users unlink in the real d2 chain, the record and the victim session standing' )
          or diag( "remove exit $probe_rm_exit, output: $probe_rm_out, seam: " . $notes_since->($mark) );

        my $loads_before = $seam_loads->();
        $mark = length $seam_notes->();
        my ( $out, $exit ) = $seamed->( '/users/;/sessions/', '/users/;/sessions/',
            sub { run_d2_cmd( 'auth', 'revoke-sessions', 'sf_cli_victim' ) } );
        my $refused_in_run = $notes_since->($mark) =~ /^refused (?:rename|unlink) /m ? 1 : 0;
        my ( $code, $crash ) = ordinary_or_crash( $rt, $cookie );
        ok( $seam_loads->() > $loads_before
              && ( ( $code == 401 && $crash eq '' )
                || ( $exit != 0 && $out =~ /\S/ && $refused_in_run ) ),
            '(9) a CLI revoke against an unwritable account and session store is loud on a refusal logged in that run, or the session is dead anyway - never exit 0 beside a live session' )
          or diag( "exit $exit, route $code, crash $crash, refused in run $refused_in_run, output: $out, seam: " . $notes_since->($mark) );
    }

    # --- (9) --all with one corrupt account ------------------------
    {
        my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
        my %cookies;
        for my $name (qw(sf_all_bad sf_all_ok1 sf_all_ok2)) {
            $rt->{auth}->add_user( username => $name, password => "$name-pass-1234", role => 'helper' );
            my ( undef, $cookie ) = login( $rt, $name, "$name-pass-1234" );
            $cookies{$name} = $cookie;
        }
        run_d2_cmd( 'auth', 'list-users' );
        ok( distinct_live( $rt, values %cookies ),
            'premise: three users are live before one account record is corrupted' );
        wfile( File::Spec->catfile( $rt->{paths}->users_root, 'sf_all_bad.json' ),
            "not json at all {\n" );
        my ( $out, $exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
        ok( $exit != 0
              && $out =~ /sf_all_bad|corrupt|unable|invalid|fail|json|parse/i,
            '(9) --all over a corrupt account is non-zero and in words, never a silent success' )
          or diag("exit $exit, output: $out");
        my ( $bad_code, $bad_crash ) = ordinary_or_crash( $rt, $cookies{sf_all_bad} );
        ok( all_refused( $rt, @cookies{qw(sf_all_ok1 sf_all_ok2)} )
              && $bad_code == 401 && $bad_crash eq '',
            '(9) the corrupt account leaves nobody live - every cuttable session is cut and its own fails closed' )
          or diag("corrupt route $bad_code, crash: $bad_crash");
    }

    # --- (9) The epoch bump itself refused, under --all ------------
    # Only the rename onto one exact account record is refused, so
    # every other write the command makes can land. A session-record
    # fix that never needs that rename passes with everyone dead; an
    # epoch fix must finish the sweep, cut the others, and then say
    # in words that this one could not be cut.
    {
        my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
        my %cookies;
        for my $name (qw(sf_bump_bad sf_bump_ok1 sf_bump_ok2)) {
            $rt->{auth}->add_user( username => $name, password => "$name-pass-1234", role => 'helper' );
            my ( undef, $cookie ) = login( $rt, $name, "$name-pass-1234" );
            $cookies{$name} = $cookie;
        }
        run_d2_cmd( 'auth', 'list-users' );
        ok( distinct_live( $rt, values %cookies ),
            'premise: three users are live before one epoch bump is refused' );
        my $loads_before = $seam_loads->();
        my $mark = length $seam_notes->();
        my ( $out, $exit ) = $seamed->( '/users/sf_bump_bad.json', '',
            sub { run_d2_cmd( 'auth', 'revoke-sessions', '--all' ) } );
        my $refused_in_run = $notes_since->($mark) =~ m{^refused rename .*[/\\]users[/\\]sf_bump_bad\.json$}m ? 1 : 0;
        my $others_dead = all_refused( $rt, @cookies{qw(sf_bump_ok1 sf_bump_ok2)} );
        my ( $bad_code, $bad_crash ) = ordinary_or_crash( $rt, $cookies{sf_bump_bad} );
        ok( $seam_loads->() > $loads_before
              && ( ( $others_dead && $bad_code == 401 && $bad_crash eq '' )
                || ( $exit != 0 && $out =~ /\S/ && $others_dead && $refused_in_run ) ),
            '(9) a refused epoch bump under --all is loud on that rename refusal logged in that run, with every other session cut, or everyone is dead anyway - never exit 0 beside a live session' )
          or diag( "exit $exit, refused route $bad_code, others dead "
              . ( $others_dead ? 1 : 0 ) . ", refused in run $refused_in_run, output: $out, seam: " . $notes_since->($mark) );

        # This staging's own witness, after the verdict so it can
        # never perturb it - a fix whose add-user cuts sessions
        # before its account write would otherwise do the revoke
        # for it. The exact fragment, the exact record, a standing
        # command that really renames onto it in the real d2 chain
        # in this home: refused, logged, the record standing. A
        # fragment this home dodges fails here by name, so the
        # everyone-dead escape above is a fix that needed no such
        # rename, never a seam that never bit.
        $mark = length $seam_notes->();
        my ( $probe_out, $probe_exit ) = $seamed->( '/users/sf_bump_bad.json', '',
            sub { run_d2_cmd_stdin( "sf-bump-probe-456\n", 'auth', 'add-user', 'sf_bump_bad', '--password-stdin' ) } );
        ok( $probe_exit != 0
              && $notes_since->($mark) =~ m{^refused rename .*[/\\]users[/\\]sf_bump_bad\.json$}m
              && -f File::Spec->catfile( $rt->{paths}->users_root, 'sf_bump_bad.json' ),
            'premise: this staging seam refuses that exact account rename in the real d2 chain, the record standing' )
          or diag( "probe exit $probe_exit, output: $probe_out, seam: " . $notes_since->($mark) );
    }

    # --- (18) --all over a users root it cannot open ---------------
    # Cell 9 makes a corrupt record and a refused bump loud, but
    # both are accounts the enumeration discovered. A standing
    # root storage will not open - no read permission, search
    # kept, so every record in it still works by name - is
    # skipped whole, and success is then certified from the
    # accounts that happened to be seen. The hidden account
    # stands in the project root alone, a cuttable one at home,
    # so best effort is pinned beside the loudness: the home
    # session cut either way, and exit 0 only if the hidden one
    # is dead too. An absent root is a different thing and no
    # part of this cell - the root here stands, proven by path.
    {
        my $home = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'root_cut', password => 'root-cut-1234567', role => 'helper' );
        my ( undef, $cut_cookie ) = login( $home_rt, 'root_cut', 'root-cut-1234567' );

        my $proj = File::Spec->catdir( $home, 'proj573' );
        make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
        $ENV{HOME} = $home;
        chdir $proj or die "Unable to chdir to $proj: $!";
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $rt = build_runtime( $home, $paths );
        chdir $proj or die "Unable to chdir to $proj: $!";
        $rt->{auth}->add_user( username => 'root_hidden', password => 'root-hidden-12345', role => 'helper' );
        my ( undef, $hidden_cookie ) = login( $rt, 'root_hidden', 'root-hidden-12345' );
        my @user_roots = $paths->users_roots;
        my $fragment   = '/proj573/.developer-dashboard/config/auth/users';
        run_d2_cmd( 'auth', 'list-users' );
        ok( @user_roots == 2 && -d $user_roots[0]
              && -f File::Spec->catfile( $user_roots[0], 'root_hidden.json' )
              && !-e File::Spec->catfile( $user_roots[-1], 'root_hidden.json' )
              && index( $normalised->( $user_roots[0] ), $fragment ) >= 0
              && index( $normalised->( $user_roots[-1] ), $fragment ) < 0
              && ordinary( $rt, $hidden_cookie ) == 200
              && ordinary( $rt, $cut_cookie ) == 200,
            'premise: the hidden account stands in the project root alone, both sessions live, the fragment naming that root only' )
          or diag("users: @user_roots");

        # This staging's own witness, in the real d2 chain in
        # this home, read-only so it cannot perturb the verdict:
        # list-users really opens every users root, so a fragment
        # this home dodges or a PERL5OPT the chain dropped fails
        # here by name.
        local $ENV{DD573_FAIL_OPENDIR} = $fragment;
        my $mark = length $seam_notes->();
        my ( $probe_out, $probe_exit ) = $seamed->( '', '',
            sub { run_d2_cmd( 'auth', 'list-users' ) } );
        ok( $notes_since->($mark) =~ m{^refused opendir .*[/\\]proj573[/\\]\.developer-dashboard[/\\]config[/\\]auth[/\\]users$}m
              && ordinary( $rt, $hidden_cookie ) == 200,
            'premise: this staging seam refuses that exact root in the real d2 chain, the hidden session standing' )
          or diag( "list exit $probe_exit, output: $probe_out, seam: " . $notes_since->($mark) );

        my $loads_before = $seam_loads->();
        $mark = length $seam_notes->();
        my ( $out, $exit ) = $seamed->( '', '',
            sub { run_d2_cmd( 'auth', 'revoke-sessions', '--all' ) } );
        my $refused_in_run = $notes_since->($mark) =~ /^refused opendir /m ? 1 : 0;
        my ( $hidden_code, $hidden_crash ) = ordinary_or_crash( $rt, $hidden_cookie );
        my $cut_dead = ordinary( $rt, $cut_cookie ) == 401;
        ok( $seam_loads->() > $loads_before && $cut_dead
              && ( ( $hidden_code == 401 && $hidden_crash eq '' )
                || ( $exit != 0 && $out =~ /\S/ && $refused_in_run ) ),
            '(18) --all over a root it cannot open is loud on that refusal logged in that run, with the cuttable session cut, or the hidden session is dead too - never exit 0 beside it live' )
          or diag( "exit $exit, hidden route $hidden_code, cuttable dead "
              . ( $cut_dead ? 1 : 0 ) . ", refused in run $refused_in_run, output: $out, seam: " . $notes_since->($mark) );
        my ( $fresh, $fresh_cookie ) = login( $rt, 'root_hidden', 'root-hidden-12345' );
        ok( $fresh == 302 && ordinary( $rt, $fresh_cookie ) == 200,
            '(18) guard: the hidden account and password stand, a fresh login works' );
        chdir $REPO or die "Unable to chdir to $REPO: $!";
    }

    # =================================================================
    # (19)-(24) Cannot-tell is not absent, and the seats beside it.
    # A file test answers false both for a path that is not there
    # and for a path storage cannot judge - an ancestor without
    # search permission, a dead mount, a loop - so a lookup that
    # skips on -f or -e treats the second as the first: it falls
    # through to a deeper old password, certifies a revoke or a
    # removal that never saw a copy, and certifies --all from the
    # roots it happened to see. The staging here is the one
    # cannot-tell a test can make honestly on any Unix leg, root
    # included: a symlink loop standing where the record or the
    # root stood. stat and opendir fail on it with ELOOP, never
    # ENOENT, -f and -e answer false, and lstat proves a name
    # really stands there - exactly the shape an unsearchable
    # ancestor presents (EACCES for ELOOP), without permission
    # bits root walks through and without a fake stat seam a file
    # test would bypass. The real record is kept aside and put
    # back, so what stood behind the loop is proven, not assumed.
    # Behaviour only: any classifier that calls ENOENT alone
    # absent, a standing record present and everything else
    # indeterminate - failing closed at check time and loud at
    # command time - passes every cell. Where a loop cannot be
    # staged (Windows, where symlink creation is a privilege),
    # the loop blocks skip by name with their exact counts; the
    # readdir, listing, malformed-epoch and typo cells need no
    # loop and run everywhere.
    # =================================================================
    require Errno;
    my $indeterminate = sub {
        my ($path) = @_;
        my @stat = stat $path;
        my $errno = $! + 0;
        return !@stat && $errno != 0 && $errno != Errno::ENOENT()
          && !-f $path && !-e $path && lstat $path ? 1 : 0;
    };
    my $make_loop = sub {
        my ($path) = @_;
        my $name = ( File::Spec->splitpath($path) )[2];
        return eval { symlink $name, $path } ? 1 : 0;
    };
    my $loops_work = do {
        my $probe_dir = tempdir( CLEANUP => 1 );
        my $probe     = File::Spec->catfile( $probe_dir, 'loop573.json' );
        $make_loop->($probe) && $indeterminate->($probe) ? 1 : 0;
    };
    SKIP: {
        skip 'no symlink loop can be staged here, so production layer discovery cannot be exercised with ELOOP', 2
          if !$loops_work;
        my $base    = tempdir( CLEANUP => 1 );
        my $home    = File::Spec->catdir( $base, 'home-layer-loop-573' );
        my $project = File::Spec->catdir( $base, 'project-layer-loop-573' );
        make_path( File::Spec->catdir( $home, '.developer-dashboard' ), $project );
        make_path( File::Spec->catdir( $project, '.git' ) );
        my $layer = File::Spec->catfile( $project, '.developer-dashboard' );
        ok( $make_loop->($layer) && lstat $layer,
            'classifier loop pin: a standing self-link is staged at the project layer name' )
          or diag("could not stage standing project layer loop at $layer");
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $old_cwd = Cwd::getcwd();
        chdir $project or die "Unable to chdir to project layer fixture: $!";
        my $strict_error = '';
        eval { $paths->runtime_layers( strict => 1, fresh => 1 ); 1 }
          or $strict_error = $@ || 'strict scan failed without an error';
        my ( @tolerant, $tolerant_error );
        my $tolerant_ok = eval { @tolerant = $paths->runtime_layers(fresh => 1); 1 };
        $tolerant_error = $@ || 'tolerant scan failed without an error' if !$tolerant_ok;
        chdir $old_cwd or die "Unable to restore cwd after project layer loop fixture: $!";
        ok( $strict_error =~ /Unable to judge the runtime layer/ && $tolerant_ok && lstat $layer
              && !( grep { File::Spec->canonpath($_) eq File::Spec->canonpath($layer) } @tolerant ),
            'classifier loop pin: production strict scan rejects the standing loop and tolerant scan omits it' )
          or diag("strict error: $strict_error; tolerant error: "
              . ( $tolerant_error // 'none' ) . "; tolerant layers: @tolerant");
    }
    SKIP: {
        skip 'no symlink loop can be staged here, so the stale project-cache case', 2
          if !$loops_work;
        my $base  = tempdir( CLEANUP => 1 );
        my $home  = File::Spec->catdir( $base, 'home-cache-573' );
        my $outer = File::Spec->catdir( $base, 'outer-cache-573' );
        my $inner = File::Spec->catdir( $outer, 'inner-cache-573' );
        make_path(
            File::Spec->catdir( $home, '.developer-dashboard' ),
            File::Spec->catdir( $outer, '.git' ),
            $inner,
        );
        local $ENV{HOME} = $home;
        chdir $inner or die "Unable to enter the nested project: $!";
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $warm = $paths->current_project_root;
        my $warm_identity  = defined $warm ? abs_path($warm) : undef;
        my $outer_identity = abs_path($outer);
        ok( defined $warm_identity && defined $outer_identity && $warm_identity eq $outer_identity,
            'premise: the path registry caches the outer project before an inner marker appears' );
        my $inner_git = File::Spec->catdir( $inner, '.git' );
        $make_loop->($inner_git) or die "Unable to stage the inner project marker loop: $!";
        my ( $reachable, $failure ) = $paths->users_roots_best_effort;
        my $home_users = File::Spec->catdir( $home, '.developer-dashboard', 'config', 'auth', 'users' );
        ok( defined $failure && @{$reachable} == 1
              && File::Spec->canonpath( $reachable->[0] ) eq File::Spec->canonpath($home_users),
            '(25) bulk root fallback refreshes the project boundary and cannot revoke the cached outer project' )
          or diag( 'failure: ' . ( $failure // '' ) . '; roots: ' . join( ', ', @{$reachable} ) );
        chdir $REPO or die "Unable to return to repository after project-cache test: $!";
    }
    {
        my $base = tempdir( CLEANUP => 1 );
        my $home = File::Spec->catdir( $base, 'home-fresh-573' );
        my $outer = File::Spec->catdir( $base, 'outer-fresh-573' );
        my $inner = File::Spec->catdir( $outer, 'inner-fresh-573' );
        make_path(
            File::Spec->catdir( $home, '.developer-dashboard' ),
            File::Spec->catdir( $outer, '.git' ),
            $inner,
        );
        local $ENV{HOME} = $home;
        chdir $inner or die "Unable to enter the fresh-discovery project: $!";
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        local $paths->{_runtime_layer_candidate_scope} = {};
        my @warm = $paths->runtime_layers;
        my $new_layer = File::Spec->catdir( $inner, '.developer-dashboard' );
        make_path($new_layer);
        my @fresh = $paths->runtime_layers( fresh => 1 );
        my $new_layer_identity = abs_path($new_layer);
        ok( @warm && defined $new_layer_identity
              && grep { defined abs_path($_) && abs_path($_) eq $new_layer_identity } @fresh,
            'fresh layer discovery bypasses the nested operation-scope directory cache' );
        chdir $REPO or die "Unable to return to repository after fresh-discovery test: $!";
    }
    my $layer_over = sub {
        my ( $home, $proj_name ) = @_;
        my $proj = File::Spec->catdir( $home, $proj_name );
        make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
        $ENV{HOME} = $home;
        chdir $proj or die "Unable to chdir to $proj: $!";
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $rt = build_runtime( $home, $paths );
        chdir $proj or die "Unable to chdir to $proj: $!";
        return $rt;
    };

    # --- (32) Account entries reached through aliased roots count once ---
    # A project config overlay can reach the same users directory through a
    # symlinked parent. The visible roots then spell one directory entry
    # twice. Keep the first lookup spelling and deduplicate by parent-directory
    # identity plus literal filename; distinct files with matching contents
    # remain separate entries and must still be removed independently.
    {
        my $home = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user(
            username => 'alias_user', password => 'alias-pass-12345', role => 'helper' );
        my $home_users = $home_rt->{paths}->users_root;
        my $project = File::Spec->catdir( $home, 'proj573alias' );
        my $project_auth = File::Spec->catdir( $project, '.developer-dashboard', 'config', 'auth' );
        my $project_users = File::Spec->catdir( $project_auth, 'users' );
        make_path($project_auth);
        SKIP: {
            skip 'directory symlinks are unavailable on this platform', 2
              if !eval { symlink $home_users, $project_users };
            chdir $project or die "Unable to enter the aliased project: $!";
            my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
            my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
            my $auth = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
            my @roots = $paths->users_roots( read_only => 1 );
            my @candidates = $auth->_user_file_candidates('alias_user');
            my $expected = File::Spec->catfile( $roots[0], 'alias_user.json' );
            ok( @roots >= 2 && @candidates == 1
                  && File::Spec->canonpath($candidates[0]) eq File::Spec->canonpath($expected),
                '(32) aliased account roots name one entry once and retain its first lookup spelling' )
              or diag( 'roots: ' . join( ', ', @roots ) . '; candidates: ' . join( ', ', @candidates ) );
            ok( $auth->remove_user('alias_user')
                  && !-e File::Spec->catfile( $home_users, 'alias_user.json' )
                  && !-e File::Spec->catfile( $project_users, 'alias_user.json' ),
                '(32b) removing the aliased account entry leaves no effective copy' );
            chdir $REPO or die "Unable to return to repository after aliased-root test: $!";
        }
    }

    # --- (19) An indeterminate nearer copy governs ----------------
    # The home password was rotated in the project; the nearer
    # record then cannot be judged. Falling through resurrects
    # the old password and the session the rotation cut, both
    # minted against the deeper epoch. Fail closed instead: the
    # cut session stays refused as an invalid session, never an
    # exception, and the old password logs nobody in - a refusal
    # or a loud failure, never a redirect.
  SKIP: {
        skip 'no symlink loop can be staged here, so no cannot-tell path - the indeterminate nearer copy cells', 5
          if !$loops_work;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = $layer_over->( $home, 'proj573ind' );
        $rt->{auth}->add_user( username => 'ind_user', password => 'ind-new-pass-456', role => 'helper' );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'ind_user',  password => 'ind-old-pass-123', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'ind_stand', password => 'ind-stand-123456', role => 'helper' );
        my ( undef, $old_cookie )   = login( $home_rt, 'ind_user',  'ind-old-pass-123' );
        my ( undef, $stand_cookie ) = login( $home_rt, 'ind_stand', 'ind-stand-123456' );
        $rt = $layer_over->( $home, 'proj573ind' );
        my ( $new_code, $new_cookie ) = login( $rt, 'ind_user', 'ind-new-pass-456' );
        my @user_roots = $rt->{paths}->users_roots;
        my $nearer     = File::Spec->catfile( $user_roots[0],  'ind_user.json' );
        my $deeper     = File::Spec->catfile( $user_roots[-1], 'ind_user.json' );
        my ($old_login) = login( $rt, 'ind_user', 'ind-old-pass-123' );
        ok( @user_roots == 2 && -f $nearer && -f $deeper
              && ordinary( $rt, $old_cookie ) == 401 && $old_login == 401
              && $new_code == 302 && ordinary( $rt, $new_cookie ) == 200
              && ordinary( $rt, $stand_cookie ) == 200,
            'premise: the nearer copy governs - the home session and password refused, both copies standing, stander beside them' )
          or diag("users: @user_roots, old login $old_login");

        my $aside = File::Spec->catfile( $home, 'ind-user-aside.json' );
        CORE::rename( $nearer, $aside ) or die "Unable to set the nearer record aside: $!";
        $make_loop->($nearer) or die "Unable to stage the loop: $!";
        ok( $indeterminate->($nearer) && -f $deeper && -f $aside,
            'premise: the nearer copy cannot be judged - stat fails, not with ENOENT, the name standing - the deeper old record beneath it' );

        my ( $code, $crash ) = ordinary_or_crash( $rt, $old_cookie );
        ok( $code == 401 && $crash eq '',
            '(19) an indeterminate nearer copy fails closed at check time - the cut session stays dead, no exception' )
          or diag("route $code, crash: $crash");
        my @login_result;
        my $login_ok = eval { @login_result = login( $rt, 'ind_user', 'ind-old-pass-123' ); 1 };
        my $login_crash = $@ || '';
        ok( !$login_ok || ( $login_result[0] || 0 ) != 302,
            '(19) login never falls through an indeterminate nearer copy to the deeper old password' )
          or diag( "login " . ( $login_result[0] || 0 ) . ", crash: $login_crash" );

        CORE::unlink($nearer);
        CORE::rename( $aside, $nearer ) or die "Unable to restore the nearer record: $!";
        ok( ordinary( $rt, $new_cookie ) == 200 && ordinary( $rt, $stand_cookie ) == 200,
            '(19) guard: the restored nearer record governs again and the stander stands' );
        chdir $REPO or die "Unable to chdir to $REPO: $!";
    }

    # --- (20) Revoke and removal certify no copy they skipped -----
    # Each command gathers the copies with a file test up front,
    # so an indeterminate copy beside a readable one is dropped
    # from the list before any judgement: exit 0, and the copy
    # that was skipped stands with its password and epoch live
    # the moment storage can judge it again. Loud is the only
    # honest answer - non-zero, in words.
  SKIP: {
        skip 'no symlink loop can be staged here, so no cannot-tell path - the skipped-copy command cells', 5
          if !$loops_work;
        my $home = tempdir( CLEANUP => 1 );
        my %new_pass = ( ind_rev => 'ind-rev-new-4567', ind_rem => 'ind-rem-new-4567' );
        my $rt = $layer_over->( $home, 'proj573cmd' );
        $rt->{auth}->add_user( username => $_, password => $new_pass{$_}, role => 'helper' )
          for sort keys %new_pass;
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => $_, password => "$_-old-12345", role => 'helper' )
          for sort keys %new_pass;
        $home_rt->{auth}->add_user( username => 'ind_cmd_stand', password => 'ind-cmd-stand-12', role => 'helper' );
        $rt = $layer_over->( $home, 'proj573cmd' );
        my %cookies;
        for my $name ( sort keys %new_pass ) {
            my ( undef, $cookie ) = login( $rt, $name, $new_pass{$name} );
            $cookies{$name} = $cookie;
        }
        my @user_roots = $rt->{paths}->users_roots;
        run_d2_cmd( 'auth', 'list-users' );
        ok( @user_roots == 2
              && !( grep { !-f File::Spec->catfile( $user_roots[0], "$_.json" )
                        || !-f File::Spec->catfile( $user_roots[-1], "$_.json" ) } keys %new_pass )
              && distinct_live( $rt, values %cookies ),
            'premise: two users with a copy in each layer, sessions live, the command runtime already staged' )
          or diag("users: @user_roots");

        my %aside;
        for my $name ( sort keys %new_pass ) {
            my $nearer = File::Spec->catfile( $user_roots[0], "$name.json" );
            $aside{$name} = File::Spec->catfile( $home, "$name-aside.json" );
            CORE::rename( $nearer, $aside{$name} ) or die "Unable to set $name aside: $!";
            $make_loop->($nearer) or die "Unable to stage the loop for $name: $!";
        }
        ok( !( grep { !$indeterminate->( File::Spec->catfile( $user_roots[0], "$_.json" ) )
                    || !-f File::Spec->catfile( $user_roots[-1], "$_.json" ) } keys %new_pass ),
            'premise: each nearer copy cannot be judged, a readable deeper copy beside it' );

        my ( $rev_out, $rev_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'ind_rev' );
        ok( $rev_exit != 0 && $rev_out =~ /[A-Za-z]/,
            '(20) a revoke beside an indeterminate copy is loud, never exit 0 certifying a copy it never saw' )
          or diag("exit $rev_exit, output: $rev_out");
        my ( $rem_out, $rem_exit ) = run_d2_cmd( 'auth', 'remove-user', 'ind_rem' );
        ok( $rem_exit != 0 && $rem_out =~ /[A-Za-z]/,
            '(20) a removal beside an indeterminate copy is loud, never exit 0 certifying a copy it never saw' )
          or diag("exit $rem_exit, output: $rem_out");

        # What the certification would have hidden, proven: the
        # skipped copies, judged again, still carry their
        # sessions. A loud command leaves them so too, and says
        # so - that is the whole difference.
        for my $name ( sort keys %new_pass ) {
            my $nearer = File::Spec->catfile( $user_roots[0], "$name.json" );
            CORE::unlink($nearer);
            CORE::rename( $aside{$name}, $nearer ) or die "Unable to restore $name: $!";
        }
        ok( ordinary( $rt, $cookies{ind_rev} ) == 200
              && ordinary( $rt, $cookies{ind_rem} ) == 200,
            '(20) guard: the skipped copies were really at risk - restored, their sessions stand' );
        chdir $REPO or die "Unable to chdir to $REPO: $!";
    }

    # --- (21) --all over a root it cannot even judge --------------
    # Cell 18 refused the open of a root a file test could still
    # see. Here the root itself cannot be judged: the open fails
    # and -e answers false beside it, so a guard that records a
    # failure only for a root that exists records nothing and
    # exits 0 with every account behind it uncut. An absent root
    # is ENOENT and stays quiet; this is not absent.
  SKIP: {
        skip 'no symlink loop can be staged here, so no cannot-tell path - the indeterminate root cells', 4
          if !$loops_work;
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'ind_root_cut', password => 'ind-root-cut-123', role => 'helper' );
        my ( undef, $cut_cookie ) = login( $home_rt, 'ind_root_cut', 'ind-root-cut-123' );
        my $rt = $layer_over->( $home, 'proj573root' );
        $rt->{auth}->add_user( username => 'ind_root_hidden', password => 'ind-root-hidden1', role => 'helper' );
        my ( undef, $hidden_cookie ) = login( $rt, 'ind_root_hidden', 'ind-root-hidden1' );
        my @user_roots = $rt->{paths}->users_roots;
        run_d2_cmd( 'auth', 'list-users' );
        ok( @user_roots == 2
              && -f File::Spec->catfile( $user_roots[0], 'ind_root_hidden.json' )
              && !-e File::Spec->catfile( $user_roots[-1], 'ind_root_hidden.json' )
              && ordinary( $rt, $hidden_cookie ) == 200
              && ordinary( $rt, $cut_cookie ) == 200,
            'premise: the hidden account stands in the project root alone, both sessions live' )
          or diag("users: @user_roots");

        my $aside = $user_roots[0] . '-573-aside';
        CORE::rename( $user_roots[0], $aside ) or die "Unable to set the root aside: $!";
        $make_loop->( $user_roots[0] ) or die "Unable to stage the root loop: $!";
        my $opened = opendir my $probe_dh, $user_roots[0];
        my $open_errno = $! + 0;
        closedir $probe_dh if $opened;
        ok( !$opened && $open_errno != Errno::ENOENT() && $indeterminate->( $user_roots[0] ),
            'premise: the root cannot be opened or judged - neither failure is ENOENT, the name standing' )
          or diag("opendir errno $open_errno");

        my ( $out, $exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
        my ( $cut_code, $cut_crash ) = ordinary_or_crash( $rt, $cut_cookie );
        ok( $exit != 0 && $out =~ /[A-Za-z]/ && $cut_code == 401 && $cut_crash eq '',
            '(21) --all over an indeterminate root is loud, never exit 0 with the accounts behind it uncut' )
          or diag("exit $exit, cuttable route $cut_code, crash $cut_crash, output: $out");

        CORE::unlink( $user_roots[0] );
        CORE::rename( $aside, $user_roots[0] ) or die "Unable to restore the root: $!";
        is( ordinary( $rt, $hidden_cookie ), 200,
            '(21) guard: the hidden session was really behind that root - restored, it stands, which is why the loudness was owed' );
        chdir $REPO or die "Unable to chdir to $REPO: $!";
    }

    # --- (21) A readdir error is not the end of the directory -----
    # The root opens and the enumeration then fails: undef with
    # errno standing, which a plain while-readdir reads as a
    # directory with nothing in it. The seam registers the one
    # handle opened on that root and fails its reads with EIO;
    # every other directory in the chain reads normally.
    {
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'rd_cut', password => 'rd-cut-pass-1234', role => 'helper' );
        my ( undef, $cut_cookie ) = login( $home_rt, 'rd_cut', 'rd-cut-pass-1234' );
        my $rt = $layer_over->( $home, 'proj573rd' );
        $rt->{auth}->add_user( username => 'rd_hidden', password => 'rd-hidden-123456', role => 'helper' );
        my ( undef, $hidden_cookie ) = login( $rt, 'rd_hidden', 'rd-hidden-123456' );
        my @user_roots = $rt->{paths}->users_roots;
        my $fragment   = '/proj573rd/.developer-dashboard/config/auth/users';
        run_d2_cmd( 'auth', 'list-users' );
        ok( @user_roots == 2
              && -f File::Spec->catfile( $user_roots[0], 'rd_hidden.json' )
              && !-e File::Spec->catfile( $user_roots[-1], 'rd_hidden.json' )
              && index( $normalised->( $user_roots[0] ), $fragment ) >= 0
              && index( $normalised->( $user_roots[-1] ), $fragment ) < 0
              && ordinary( $rt, $hidden_cookie ) == 200
              && ordinary( $rt, $cut_cookie ) == 200,
            'premise: the hidden account stands in the project root alone, both sessions live, the fragment naming that root only' )
          or diag("users: @user_roots");

        local $ENV{DD573_FAIL_READDIR} = $fragment;
        my $mark = length $seam_notes->();
        my ( $probe_out, $probe_exit ) = $seamed->( '', '',
            sub { run_d2_cmd( 'auth', 'list-users' ) } );
        ok( $notes_since->($mark) =~ m{^refused readdir .*[/\\\\]proj573rd[/\\\\]}m
              && ordinary( $rt, $hidden_cookie ) == 200,
            'premise: this staging seam fails that root enumeration in the real d2 chain, the hidden session standing' )
          or diag( "list exit $probe_exit, output: $probe_out, seam: " . $notes_since->($mark) );

        $mark = length $seam_notes->();
        my ( $out, $exit ) = $seamed->( '', '',
            sub { run_d2_cmd( 'auth', 'revoke-sessions', '--all' ) } );
        my $refused_in_run = $notes_since->($mark) =~ /^refused readdir /m ? 1 : 0;
        my $cut_dead = ordinary( $rt, $cut_cookie ) == 401;
        ok( $cut_dead
              && ( ordinary( $rt, $hidden_cookie ) == 401
                || ( $exit != 0 && $out =~ /[A-Za-z]/ && $refused_in_run ) ),
            '(21) a readdir error under --all is loud on that refusal logged in that run, with the cuttable session cut, or the hidden session is dead too - never read as an empty root' )
          or diag( "exit $exit, cuttable dead " . ( $cut_dead ? 1 : 0 )
              . ", refused in run $refused_in_run, output: $out, seam: " . $notes_since->($mark) );
        my ( $fresh, $fresh_cookie ) = login( $rt, 'rd_hidden', 'rd-hidden-123456' );
        ok( $fresh == 302 && ordinary( $rt, $fresh_cookie ) == 200,
            '(21) guard: the hidden account and password stand, a fresh login works' );
        chdir $REPO or die "Unable to chdir to $REPO: $!";
    }

    # --- (22) A listing is never silently incomplete --------------
    # list-sessions is what an operator reads before trusting a
    # cut. A sessions root storage will not open is skipped
    # whole today: an empty array, exit 0, beside live sessions.
    # Loud, or the incompleteness named in the output - never a
    # clean list that is not the list.
    {
        my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
        $rt->{auth}->add_user( username => 'ls_user', password => 'ls-user-pass-123', role => 'helper' );
        my ( undef, $cookie ) = login( $rt, 'ls_user', 'ls-user-pass-123' );
        my ( $before_out, $before_exit ) = run_d2_cmd( 'auth', 'list-sessions' );
        my $sessions_root = $normalised->( $rt->{paths}->sessions_root );
        my ($fragment) = $sessions_root =~ m{(/[^/]+/sessions)\z};
        ok( ordinary( $rt, $cookie ) == 200 && $before_exit == 0
              && $before_out =~ /ls_user/ && defined $fragment,
            'premise: the live session is listed before its root will not open, the fragment naming that root' )
          or diag("exit $before_exit, root $sessions_root, output: $before_out");

        local $ENV{DD573_FAIL_OPENDIR} = $fragment;
        my $mark = length $seam_notes->();
        my ( $out, $exit ) = $seamed->( '', '',
            sub { run_d2_cmd( 'auth', 'list-sessions' ) } );
        my $refused_in_run = $notes_since->($mark) =~ /^refused opendir .*sessions/m ? 1 : 0;
        ok( $refused_in_run
              && ( ( $exit != 0 && $out =~ /[A-Za-z]/ )
                || $out =~ /incomplete|unable|could not|failed|error|not (?:be )?opened|unreadable/i ),
            '(22) list-sessions over a root it cannot open is loud, or names the incompleteness - never a clean empty list beside a live session' )
          or diag( "exit $exit, refused in run $refused_in_run, output: $out, seam: " . $notes_since->($mark) );
        my ( $after_out, $after_exit ) = run_d2_cmd( 'auth', 'list-sessions' );
        ok( $after_exit == 0 && $after_out =~ /ls_user/ && ordinary( $rt, $cookie ) == 200,
            '(22) guard: judged again, the same session lists and stands' );
    }

    # --- (23) A malformed epoch, and (24) a mistyped command ------
    # THE CONTRACT for a record whose epoch is not a string - an
    # array, an object, whatever a hand edit or a torn write left:
    # login either repairs the epoch and the session it mints
    # stands, or it fails in words. Never a redirect carrying a
    # session born dead, which is what a defined-and-not-empty
    # test makes of a reference today. And an auth action nobody
    # defined - the singular a hurried operator types in an
    # incident - is a non-zero error in words, never silent
    # success beside the session it was meant to cut.
    {
        my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
        $rt->{auth}->add_user( username => 'mf_stand', password => 'mf-stand-1234567', role => 'helper' );
        my ( undef, $stand_cookie ) = login( $rt, 'mf_stand', 'mf-stand-1234567' );
        my %malformed = ( mf_array => [], mf_object => {} );
        for my $name ( sort keys %malformed ) {
            $rt->{auth}->add_user( username => $name, password => "$name-pass-123", role => 'helper' );
            my $file = File::Spec->catfile( $rt->{paths}->users_root, "$name.json" );
            open my $fh, '<:raw', $file or die "Unable to read $file: $!";
            local $/;
            my $record = $JSON->decode( scalar <$fh> );
            close $fh;
            $record->{session_epoch} = $malformed{$name};
            wfile( $file, $JSON->encode($record) );
        }
        run_d2_cmd( 'auth', 'list-users' );
        ok( ordinary( $rt, $stand_cookie ) == 200,
            'premise: two records with a non-string epoch stand beside a live stander' );

        for my $name ( sort keys %malformed ) {
            my ( $code, $body, $headers ) = ( 0, '', {} );
            my $login_ok = eval {
                ( $code, $body, $headers ) = request( $rt,
                    path => '/login', method => 'POST',
                    body => "username=$name&password=$name-pass-123" );
                1;
            };
            my $crash = $@ || '';
            my ($id) = ( $headers->{'Set-Cookie'} || '' ) =~ /dashboard_session=([^;]+)/;
            my $stands = $login_ok && $code == 302 && defined $id && $id ne ''
              && ordinary( $rt, "dashboard_session=$id" ) == 200;
            my $loud = !$login_ok || ( $code != 302 && $body =~ /[A-Za-z]/ );
            my $shape = $name eq 'mf_array' ? 'an array' : 'an object';
            ok( $stands || $loud,
                "(23) login over an epoch that is $shape repairs it and the session stands, or fails in words - never a redirect with a dead session" )
              or diag("login $code, body [$body], crash: $crash");
        }
        is( ordinary( $rt, $stand_cookie ), 200,
            '(23) guard: the stander stands through both malformed logins' );

        my ( $out, $exit ) = run_d2_cmd( 'auth', 'revoke-session', 'mf_stand' );
        ok( $exit != 0 && $out =~ /[A-Za-z]/,
            '(24) a mistyped auth action is a non-zero error in words, never silent success' )
          or diag("exit $exit, output: $out");
    }

    # =================================================================
    # (25)-(30) The seats the classifier never reached, and the
    # costs beside them. Cells 19 to 24 taught the record and root
    # lookups that cannot-tell is not absent, but a layer storage
    # cannot judge still never enters the roots at all, the session
    # store's own get and delete still skip on a file test, both
    # listings still drop a corrupt record in silence, the command
    # grammar still certifies a typo and swallows an extra argument,
    # a rotation still writes the write root alone, and the judgement
    # the WebSocket sweep runs per client still ensures directories
    # on a read path. Each cell below stages its healthy premise
    # first, so what the failure hides is proven, not assumed.
    # =================================================================

    # --- (25) Layer discovery certifies nothing it never saw ------
    # A discovered layer, never an environment one: the project
    # stands under the home and the working directory under the
    # project, which is the only way the ancestor walk sees it. The
    # copies diverge honestly - the project account created while
    # it stood alone, the home account created in a home context
    # that cannot see the project - so the nearer copy governs with
    # its own password and a rotation-sync fix elsewhere in this
    # file cannot mask the seat. Then the layer directory itself
    # cannot be judged. Discovery that greps on a directory test
    # drops it whole: login falls through to the deeper password,
    # and a revoke and --all exit 0 certifying over a shadow they
    # never saw, its session and password live again on restore.
    # Fail closed and loud is the contract; an exception out of the
    # login is fail-closed here, as cell 19 already rules.
  {
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = $layer_over->( $home, 'proj573disc' );
        $rt->{auth}->add_user( username => 'disc_user', password => 'disc-proj-pass-12', role => 'helper' );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'disc_user', password => 'disc-home-pass-12', role => 'helper' );
        $rt = $layer_over->( $home, 'proj573disc' );
        my ( $proj_code, $proj_cookie ) = login( $rt, 'disc_user', 'disc-proj-pass-12' );
        my ($home_login) = login( $rt, 'disc_user', 'disc-home-pass-12' );
        my @user_roots = $rt->{paths}->users_roots;
        run_d2_cmd( 'auth', 'list-users' );
        ok( @user_roots == 2
              && -f File::Spec->catfile( $user_roots[0],  'disc_user.json' )
              && -f File::Spec->catfile( $user_roots[-1], 'disc_user.json' )
              && $proj_code == 302 && ordinary( $rt, $proj_cookie ) == 200
              && $home_login == 401,
            'premise: the discovered project layer is seen when healthy - its copy governs, the deeper password refused, its session live' )
          or diag("users: @user_roots, project login $proj_code, home login $home_login");

        my $layer_dir = File::Spec->catdir( $home, 'proj573disc', '.developer-dashboard' );
        {
            my $probe = <<'PERL';
BEGIN {
    require Errno;
    require Cwd;
    require File::Basename;
    require File::Spec;
    my $target = $ENV{DD573_STAT_TARGET};
    my $project = $ARGV[1];
    my $target_parent = defined $target ? Cwd::abs_path( File::Basename::dirname($target) ) : undef;
    my $project_identity = defined $project ? Cwd::abs_path($project) : undef;
    die "Unable to resolve classifier stat target parent\n" if !defined $target_parent;
    die "Unable to resolve classifier stat project parent\n" if !defined $project_identity;
    my %targets;
    my $normalise = sub {
        my ($path) = @_;
        return if !defined $path;
        $path = File::Spec->canonpath($path);
        $path = lc $path if $^O eq 'MSWin32';
        return $path;
    };
    $targets{ $normalise->( File::Spec->catdir( $target_parent, File::Basename::basename($target) ) ) } = 1;
    $targets{ $normalise->( File::Spec->catdir( $project_identity, '.developer-dashboard' ) ) } = 1;
    *CORE::GLOBAL::stat = sub (*) {
        my ($path) = @_;
        if ( defined $path && $targets{ $normalise->($path) } ) {
            print STDERR "STAT_REFUSED\n";
            $! = Errno::EACCES();
            return;
        }
        return CORE::stat($path);
    };
}
use Developer::Dashboard::PathRegistry;
use File::Spec;
my ( $home, $project ) = @ARGV;
chdir $project or die "Unable to chdir to project: $!\n";
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $strict_error = '';
eval { $paths->runtime_layers( strict => 1, fresh => 1 ); 1 }
  or $strict_error = $@ || 'strict scan failed without an error';
my @tolerant = $paths->runtime_layers(fresh => 1);
my $resolved_identity = sub {
    my ($path) = @_;
    return if !defined $path;
    my $parent = Cwd::abs_path( File::Basename::dirname($path) );
    my $identity = defined $parent
      ? File::Spec->catdir( $parent, File::Basename::basename($path) )
      : File::Spec->canonpath($path);
    $identity = lc $identity if $^O eq 'MSWin32';
    return File::Spec->canonpath($identity);
};
my $target_identity = $resolved_identity->( $ENV{DD573_STAT_TARGET} );
my $present = grep {
    my $identity = $resolved_identity->($_);
    defined $identity && defined $target_identity && $identity eq $target_identity
} @tolerant;
print "STRICT_DIED=" . ( $strict_error =~ /Unable to judge the runtime layer/ ? 1 : 0 ) . "\n";
print "TOLERANT_OMITTED=" . ( $present ? 0 : 1 ) . "\n";
PERL
            my ( $probe_out, $probe_err, $probe_status );
            {
                local $ENV{DD573_STAT_TARGET} = $layer_dir;
                my ( $probe_fh, $probe_path ) = tempfile(
                    DIR    => $home,
                    SUFFIX => '.pl',
                    UNLINK => 1,
                );
                print {$probe_fh} $probe
                  or die "Unable to write classifier stat probe $probe_path: $!\n";
                close $probe_fh
                  or die "Unable to close classifier stat probe $probe_path: $!\n";
                ( $probe_out, $probe_err, $probe_status ) = capture {
                    system $^X, '-I' . File::Spec->catdir( $REPO, 'lib' ), $probe_path,
                      $home, File::Spec->catdir( $home, 'proj573disc' );
                };
            }
            is( $probe_status, 0,
                'classifier stat pin: child exits cleanly after a below-branch EACCES injection' )
              or diag("child stderr: $probe_err");
            like( $probe_err, qr/^STAT_REFUSED$/m,
                'classifier stat pin: production stat reached the injected failing syscall' );
            like( $probe_out, qr/^STRICT_DIED=1$/m,
                'classifier stat pin: strict discovery itself rejects the unjudgeable layer' );
            like( $probe_out, qr/^TOLERANT_OMITTED=1$/m,
                'classifier stat pin: tolerant discovery omits the same unjudgeable layer' );

            my $existing = Developer::Dashboard::PathRegistry->can('_existing_layer_dirs_for');
            my $layer_identity = abs_path($layer_dir) // File::Spec->canonpath($layer_dir);
            local *Developer::Dashboard::PathRegistry::_existing_layer_dirs_for = sub {
                my ( $self, $parent, %args ) = @_;
                my $path = File::Spec->catdir( $parent, '.developer-dashboard' );
                my $path_identity = abs_path($path) // File::Spec->canonpath($path);
                if ( $path_identity eq $layer_identity ) {
                    die "Unable to judge the runtime layer $path (Permission denied)\n"
                      if $args{strict};
                    return ();
                }
                return $existing->(@_);
            };
            my $strict_ok = eval {
                $rt->{paths}->runtime_layers( strict => 1, fresh => 1 );
                1;
            };
            my @tolerant = $rt->{paths}->runtime_layers( fresh => 1 );
            ok( !$strict_ok && lstat $layer_dir
                  && !( grep {
                        ( abs_path($_) // File::Spec->canonpath($_) ) eq $layer_identity
                  } @tolerant ),
                'premise: the project layer name stands while its exact discovery stat is refused with EACCES' );

            my @login_result;
            my $login_ok = eval { @login_result = login( $rt, 'disc_user', 'disc-home-pass-12' ); 1 };
            my $login_crash = $@ || '';
            ok( !$login_ok || ( $login_result[0] || 0 ) != 302,
                '(25) login never falls through a layer discovery cannot judge to the deeper password' )
              or diag( "login " . ( $login_result[0] || 0 ) . ", crash: $login_crash" );
            my $rev_mark = length $seam_notes->();
            my ( $rev_out, $rev_exit ) = $seamed->( '', '', sub {
                return run_d2_cmd( 'auth', 'revoke-sessions', 'disc_user' );
            }, $layer_dir );
            my $rev_notes = $notes_since->($rev_mark);
            ok( $rev_exit != 0 && $rev_out =~ /[A-Za-z]/,
                '(25) a revoke beside an unjudgeable discovered layer is loud, never exit 0 certifying a shadow it never saw' )
              or diag("exit $rev_exit, output: $rev_out");
            ok( $rev_notes =~ /refused stat (?:\Q$layer_dir\E|\Q$layer_identity\E)/,
                'premise: the named revoke child saw the exact refused layer stat' )
              or diag("named revoke seam notes: $rev_notes");
            my $all_mark = length $seam_notes->();
            my ( $all_out, $all_exit ) = $seamed->( '', '', sub {
                return run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
            }, $layer_dir );
            my $all_notes = $notes_since->($all_mark);
            ok( $all_exit != 0 && $all_out =~ /[A-Za-z]/,
                '(25) --all beside an unjudgeable discovered layer is loud likewise' )
              or diag("exit $all_exit, output: $all_out");
            ok( $all_notes =~ /refused stat (?:\Q$layer_dir\E|\Q$layer_identity\E)/,
                'premise: the --all child saw the exact refused layer stat' )
              or diag("--all seam notes: $all_notes");
        }
        is( ordinary( $rt, $proj_cookie ), 200,
            '(25) guard: the shadow was really at risk - restored, the project session stands, which is why the loudness was owed' );
        chdir $REPO or die "Unable to chdir to $REPO: $!";
    }

    # --- (26) The session store's own file tests -------------------
    # The account seats classify; the session get and delete still
    # skip on -f. One session standing in both layers, the nearer
    # copy unjudgeable, is served from the deeper one today - the
    # nearer copy governs or nothing does. Another, its deeper
    # copy unjudgeable, logs out clean today by deleting the nearer
    # copy alone, and the cookie works again the moment the deeper
    # copy can be judged. Loud, or the cookie dead, is the cell 10
    # disjunction; a delete that ends the unjudgeable name itself
    # is credited, so the aside is restored only while that name
    # still stands.
  SKIP: {
        skip 'no symlink loop can be staged here, so no cannot-tell path - the session store cells', 7
          if !$loops_work;
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'sg_user', password => 'sg-user-pass-1234', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'sd_user', password => 'sd-user-pass-1234', role => 'helper' );
        my $rt = $layer_over->( $home, 'proj573sess' );
        my ( undef, $get_cookie, $get_id ) = login( $rt, 'sg_user', 'sg-user-pass-1234' );
        my ( undef, $del_cookie, $del_id ) = login( $rt, 'sd_user', 'sd-user-pass-1234' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        for my $id ( $get_id, $del_id ) {
            my $nearer = File::Spec->catfile( $sess_roots[0], "$id.json" );
            open my $fh, '<:raw', $nearer or die "Unable to read $nearer: $!";
            local $/;
            my $record = scalar <$fh>;
            close $fh;
            wfile( File::Spec->catfile( $sess_roots[-1], "$id.json" ), $record );
        }
        ok( @sess_roots == 2
              && !( grep { !-f File::Spec->catfile( $sess_roots[0],  "$_.json" )
                        || !-f File::Spec->catfile( $sess_roots[-1], "$_.json" ) } $get_id, $del_id )
              && ordinary( $rt, $get_cookie ) == 200
              && ordinary( $rt, $del_cookie ) == 200,
            'premise: two sessions, a copy in each layer, both live' )
          or diag("sessions: @sess_roots");

        my $get_nearer = File::Spec->catfile( $sess_roots[0], "$get_id.json" );
        my $original_judgement = Developer::Dashboard::SessionStore->can('_path_judgement');
        my $vanished_once = 0;
        my @listed_after_race;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::SessionStore::_path_judgement = sub {
                my ($path) = @_;
                return ('absent') if $path eq $get_nearer && !$vanished_once++;
                return $original_judgement->(@_);
            };
            @listed_after_race = $rt->{sessions}->list_records;
        }
        ok( $vanished_once
              && ( grep { ( $_->{session_id} // '' ) eq $get_id } @listed_after_race ),
            '(26) list_records leaves a disappeared nearer id unseen so its deeper live copy remains listed' );

        my $get_aside  = File::Spec->catfile( $home, 'sg-session-aside.json' );
        CORE::rename( $get_nearer, $get_aside ) or die "Unable to set the nearer session aside: $!";
        $make_loop->($get_nearer) or die "Unable to stage the session loop: $!";
        ok( $indeterminate->($get_nearer)
              && -f File::Spec->catfile( $sess_roots[-1], "$get_id.json" ),
            'premise: the nearer session copy cannot be judged, a readable deeper copy beneath it' );
        my ( $code, $crash ) = ordinary_or_crash( $rt, $get_cookie );
        ok( $code == 401 && $crash eq '',
            '(26) an indeterminate nearer session copy fails closed at check time - never the deeper copy served, no exception' )
          or diag("route $code, crash: $crash");
        CORE::unlink($get_nearer);
        CORE::rename( $get_aside, $get_nearer ) or die "Unable to restore the nearer session: $!";
        is( ordinary( $rt, $get_cookie ), 200,
            '(26) guard: the restored nearer session governs again' );

        my $del_deeper = File::Spec->catfile( $sess_roots[-1], "$del_id.json" );
        my $del_aside  = File::Spec->catfile( $home, 'sd-session-aside.json' );
        CORE::rename( $del_deeper, $del_aside ) or die "Unable to set the deeper session aside: $!";
        $make_loop->($del_deeper) or die "Unable to stage the deeper session loop: $!";
        ok( $indeterminate->($del_deeper)
              && -f File::Spec->catfile( $sess_roots[0], "$del_id.json" )
              && ordinary( $rt, $del_cookie ) == 200,
            'premise: the deeper session copy cannot be judged, the nearer standing and the session live' );
        my ( $lo_code, $lo_body ) = ( 0, '' );
        my $lo_ok = eval {
            ( $lo_code, $lo_body ) = request( $rt, path => '/logout', cookie => $del_cookie );
            1;
        };
        my $lo_crash = $@ || '';
        my $loud = !$lo_ok
          || $lo_code >= 500
          || ( $lo_code != 302 && $lo_body =~ /fail|unable|error|could not/i );
        if ( lstat $del_deeper ) {
            CORE::unlink($del_deeper);
            CORE::rename( $del_aside, $del_deeper ) or die "Unable to restore the deeper session: $!";
        }
        my ( $after_code, $after_crash ) = ordinary_or_crash( $rt, $del_cookie );
        ok( $after_code == 401 || $loud,
            '(26) logout beside an indeterminate deeper session copy is loud, or the cookie is dead once it can be judged again - never a clean redirect beside a session that works again' )
          or diag("logout $lo_code body [$lo_body] crash [$lo_crash], session after: $after_code $after_crash");
        is( ordinary( $rt, $get_cookie ), 200,
            '(26) guard: the other session stands through both session-store cells' );
        chdir $REPO or die "Unable to chdir to $REPO: $!";
    }

    # --- (27) Neither listing drops a record in silence -----------
    # Cell 22 made a sessions root that will not open loud. A record
    # that will not decode is still skipped by both listings, and a
    # users root that will not open is skipped whole: a clean list,
    # exit 0, that is not the list. Loud non-zero in words, or the
    # incompleteness named in the output - the account by its name,
    # since its filename carries it; a session never by its whole
    # id, which is the bearer token, so the marker alone is asked.
    {
        my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
        $rt->{auth}->add_user( username => 'lst_healthy', password => 'lst-healthy-12345', role => 'helper' );
        $rt->{auth}->add_user( username => 'lst_torn',    password => 'lst-torn-pass-123', role => 'helper' );
        my ( undef, $healthy_cookie ) = login( $rt, 'lst_healthy', 'lst-healthy-12345' );
        my ( undef, $torn_cookie, $torn_id ) = login( $rt, 'lst_torn', 'lst-torn-pass-123' );
        my ( $users_before,    $users_before_exit )    = run_d2_cmd( 'auth', 'list-users' );
        my ( $sessions_before, $sessions_before_exit ) = run_d2_cmd( 'auth', 'list-sessions' );
        my $users_root = $normalised->( $rt->{paths}->users_root );
        my ($fragment) = $users_root =~ m{(/[^/]+/\.developer-dashboard/config/auth/users)\z};
        ok( $users_before_exit == 0 && $sessions_before_exit == 0
              && $users_before =~ /lst_healthy/ && $users_before =~ /lst_torn/
              && $sessions_before =~ /lst_healthy/ && $sessions_before =~ /lst_torn/
              && defined $fragment,
            'premise: both accounts and both sessions list when healthy, the fragment naming the users root' )
          or diag("users $users_before_exit: $users_before, sessions $sessions_before_exit: $sessions_before, root $users_root");
        my $incomplete = sub {
            return $_[0] =~ /incomplete|corrupt|unreadable|unable|could not|failed|error|invalid/i ? 1 : 0;
        };
        my $slurp = sub {
            open my $fh, '<:raw', $_[0] or die "Unable to read $_[0]: $!";
            local $/;
            my $text = scalar <$fh>;
            close $fh;
            return $text;
        };

        my $acct_file    = File::Spec->catfile( $rt->{paths}->users_root, 'lst_torn.json' );
        my $acct_healthy = $slurp->($acct_file);
        wfile( $acct_file, "not json at all {\n" );
        my ( $users_out, $users_exit ) = run_d2_cmd( 'auth', 'list-users' );
        ok( ( $users_exit != 0 && $users_out =~ /[A-Za-z]/ )
              || ( $users_out =~ /lst_torn/ && $incomplete->($users_out) ),
            '(27) list-users beside a corrupt account record is loud, or names it and the incompleteness - never a clean vanish' )
          or diag("exit $users_exit, output: $users_out");
        wfile( $acct_file, $acct_healthy );

        my $sess_file    = File::Spec->catfile( $rt->{paths}->sessions_root, "$torn_id.json" );
        my $sess_healthy = $slurp->($sess_file);
        wfile( $sess_file, "not json at all {\n" );
        my ( $sess_out, $sess_exit ) = run_d2_cmd( 'auth', 'list-sessions' );
        ok( ( $sess_exit != 0 && $sess_out =~ /[A-Za-z]/ )
              || $incomplete->($sess_out),
            '(27) list-sessions beside a corrupt session record is loud, or names the incompleteness - never a clean list that is not the list' )
          or diag("exit $sess_exit, output: $sess_out");
        wfile( $sess_file, $sess_healthy );

        my ( $op_out, $op_exit, $refused_in_run );
        {
            local $ENV{DD573_FAIL_OPENDIR} = $fragment;
            my $mark = length $seam_notes->();
            ( $op_out, $op_exit ) = $seamed->( '', '',
                sub { run_d2_cmd( 'auth', 'list-users' ) } );
            $refused_in_run = $notes_since->($mark) =~ /^refused opendir .*users/m ? 1 : 0;
        }
        ok( $refused_in_run
              && ( ( $op_exit != 0 && $op_out =~ /[A-Za-z]/ )
                || $incomplete->($op_out) ),
            '(27) list-users over a root it cannot open is loud on that refusal logged in that run, or names the incompleteness - never a skipped root' )
          or diag("exit $op_exit, refused in run $refused_in_run, output: $op_out");
        my ( $users_after,    $users_after_exit )    = run_d2_cmd( 'auth', 'list-users' );
        my ( $sessions_after, $sessions_after_exit ) = run_d2_cmd( 'auth', 'list-sessions' );
        ok( $users_after_exit == 0 && $sessions_after_exit == 0
              && $users_after =~ /lst_torn/ && $sessions_after =~ /lst_torn/
              && ordinary( $rt, $healthy_cookie ) == 200
              && ordinary( $rt, $torn_cookie ) == 200,
            '(27) guard: restored, both records list clean and both sessions stand' );
    }

    # --- (28) The command grammar certifies no typo ----------------
    # Cell 24 made a mistyped action loud. A mistyped username is
    # still a removal certified at exit 0, and an extra argument is
    # still swallowed: revoke-sessions alice --all cuts alice alone
    # while the operator who typed --all believes everyone was cut.
    # Both are non-zero in words, and the extra-argument run prints
    # no success shape. Whether alice was cut before the refusal is
    # not pinned; saying so loudly is the whole duty.
    {
        my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
        $rt->{auth}->add_user( username => 'cli_alice', password => 'cli-alice-pass-12', role => 'helper' );
        $rt->{auth}->add_user( username => 'cli_bob',   password => 'cli-bob-pass-1234', role => 'helper' );
        my ( undef, $alice_cookie ) = login( $rt, 'cli_alice', 'cli-alice-pass-12' );
        my ( undef, $bob_cookie )   = login( $rt, 'cli_bob',   'cli-bob-pass-1234' );
        run_d2_cmd( 'auth', 'list-users' );
        ok( ordinary( $rt, $alice_cookie ) == 200 && ordinary( $rt, $bob_cookie ) == 200,
            'premise: two live users, the command runtime already staged' );

        my ( $rem_out, $rem_exit ) = run_d2_cmd( 'auth', 'remove-user', 'cli_alise' );
        ok( $rem_exit != 0 && $rem_out =~ /[A-Za-z]/,
            '(28) remove-user of an unknown username is a non-zero error in words, never a removal certified' )
          or diag("exit $rem_exit, output: $rem_out");
        my ( $extra_out, $extra_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'cli_alice', '--all' );
        ok( $extra_exit != 0 && $extra_out =~ /[A-Za-z]/
              && $extra_out !~ /"revoked_sessions"\s*:/,
            '(28) an extra argument after the revoke target is loud and certifies nothing - never one user cut under a --all the operator typed' )
          or diag("exit $extra_exit, output: $extra_out");
        my ( $fresh, $fresh_cookie ) = login( $rt, 'cli_alice', 'cli-alice-pass-12' );
        ok( $fresh == 302 && ordinary( $rt, $fresh_cookie ) == 200
              && ordinary( $rt, $bob_cookie ) == 200,
            '(28) guard: the real account stands and logs in, the other session untouched' );
    }

    # --- (29) Rotation reaches every visible copy (ruled) ----------
    # The scope line at cells 14 and 17 is superseded by the ruling
    # this cell pins: rotating a password is the incident response
    # a revoke is, so it reaches every copy the context can see, as
    # the revoke already does. An inherited home account, its home
    # session live, rotated by the real add-user in the project:
    # at home the session is dead, the old password refused and the
    # new one works, and the new one works in the project too. This
    # cell asserts no file location after the rotation - cell 11
    # already pins the write-root record, so the fix this file as a
    # whole asks for is that record plus every other visible copy
    # brought with it, none keeping the old password or epoch.
    {
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'rot_user',  password => 'rot-old-pass-1234', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'rot_stand', password => 'rot-stand-1234567', role => 'helper' );
        my ( undef, $home_cookie )  = login( $home_rt, 'rot_user',  'rot-old-pass-1234' );
        my ( undef, $stand_cookie ) = login( $home_rt, 'rot_stand', 'rot-stand-1234567' );
        my $rt = $layer_over->( $home, 'proj573rot' );
        my @user_roots = $rt->{paths}->users_roots;
        ok( @user_roots == 2
              && -f File::Spec->catfile( $user_roots[-1], 'rot_user.json' )
              && !-e File::Spec->catfile( $user_roots[0], 'rot_user.json' )
              && ordinary( $rt, $home_cookie ) == 200,
            'premise: the account is inherited only and its home session live in the project context' )
          or diag("users: @user_roots");

        my ( $rot_out, $rot_exit ) = run_d2_cmd_stdin( "rot-new-pass-4567\n", 'auth', 'add-user', 'rot_user', '--password-stdin' );
        is( $rot_exit, 0, 'premise: the project-context rotation reports success' )
          or diag("exit $rot_exit, output: $rot_out");

        $home_rt = build_runtime($home);
        is( ordinary( $home_rt, $home_cookie ), 401,
            '(29) a project-context rotation cuts the inherited session in the home-rooted context too' );
        my ($old_login) = login( $home_rt, 'rot_user', 'rot-old-pass-1234' );
        is( $old_login, 401,
            '(29) the old password stands in no visible copy - refused at home' );
        my ( $new_code, $new_cookie ) = login( $home_rt, 'rot_user', 'rot-new-pass-4567' );
        ok( $new_code == 302 && ordinary( $home_rt, $new_cookie ) == 200,
            '(29) the new password works at home' )
          or diag("home login with the new password: $new_code");
        $rt = $layer_over->( $home, 'proj573rot' );
        my ( $proj_code, $proj_cookie ) = login( $rt, 'rot_user', 'rot-new-pass-4567' );
        ok( $proj_code == 302 && ordinary( $rt, $proj_cookie ) == 200
              && ordinary( $rt, $stand_cookie ) == 200,
            '(29) guard: the new password works in the project too and the stander stands' );
        chdir $REPO or die "Unable to chdir to $REPO: $!";
    }

    # --- (30) The recheck read path ensures nothing ----------------
    # The Windows cost, pinned where Linux can measure it. The
    # WebSocket sweep, and the send recheck beside it, judge every
    # session-bound client through one path - the cookie record
    # from the session store, then the account judgement - about
    # once a second per client. Today that read resolves both root
    # sets per judgement and ensures directories as it goes, state
    # directories per layer and the home runtime directory, and on
    # Windows every ensure reaches an uncached icacls DACL read,
    # because stat there always answers 0777 and the securing walk
    # asks anyway. THE CONTRACT, exact: after one warm judgement,
    # twenty judgements of that same path, in a two-layer context,
    # make zero calls to either ensure seat - a read path never
    # ensures. The sweep itself is only observable with sockets, so
    # the judgement path it calls is what is pinned, named so; a
    # fix that caches inside an ensure seat does not pass, and that
    # is deliberate, since the seat is the write-shaped work a read
    # has no business entering. Freshness is guarded behind it: a
    # revoke between judgements is seen at once, so caching the
    # verdict, the account or the roots past a cut fails here.
    {
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'cost_user', password => 'cost-user-pass-12', role => 'helper' );
        my ( undef, $cookie ) = login( $home_rt, 'cost_user', 'cost-user-pass-12' );
        my $rt = $layer_over->( $home, 'proj573cost' );
        my $judge = sub {
            my $session = $rt->{sessions}->from_cookie( $cookie, remote_addr => $REMOTE );
            return $session && $rt->{auth}->session_stands($session) ? 1 : 0;
        };
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $config_root = $rt->{paths}->config_root;
        ok( @sess_roots == 2 && $judge->(),
            'premise: two layers, and the warm judgement the sweep path makes stands' )
          or diag("sessions: @sess_roots");

        my %ensures;
        {
            my $orig_state = \&Developer::Dashboard::PathRegistry::_ensure_state_dir;
            my $orig_dir   = \&Developer::Dashboard::PathRegistry::_ensure_dir;
            no warnings 'redefine';
            local *Developer::Dashboard::PathRegistry::_ensure_state_dir = sub {
                $ensures{state}++;
                return $orig_state->(@_);
            };
            local *Developer::Dashboard::PathRegistry::_ensure_dir = sub {
                $ensures{dir}++;
                return $orig_dir->(@_);
            };
            $rt->{paths}->_ensure_state_dir( $sess_roots[0] );
            $rt->{paths}->_ensure_dir($config_root);
            ok( ( $ensures{state} || 0 ) >= 1 && ( $ensures{dir} || 0 ) >= 1,
                'premise: the counter sees both ensure seats when they are entered deliberately' )
              or diag( 'state ' . ( $ensures{state} || 0 ) . ', dir ' . ( $ensures{dir} || 0 ) );

            %ensures = ();
            my $stood = 0;
            $stood += $judge->() for 1 .. 20;
            ok( $stood == 20 && !( $ensures{state} || 0 ) && !( $ensures{dir} || 0 ),
                '(30) twenty session rechecks after the warm one ensure no state directory and no runtime directory - the read path never ensures' )
              or diag( "stood $stood of 20, state ensures " . ( $ensures{state} || 0 )
                  . ', runtime ensures ' . ( $ensures{dir} || 0 ) );
        }
        $rt->{auth}->revoke_sessions('cost_user');
        ok( !$judge->(),
            '(30) guard: a revoke between judgements is seen at once - nothing about the verdict is cached past a cut' );
        chdir $REPO or die "Unable to chdir to $REPO: $!";
    }
}
# =====================================================================
# WebSocket: admission after rotation and removal, and the live
# connection dropped or stopped inside the stated bound. The
# non-loopback presentation is the session suites' own: connect
# through the machine's non-loopback interface so the peer is
# that address, and skip by name where none is reachable.
# =====================================================================

{
    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    my $root = $rt->{paths}->sessions_root;
    my $name = 'operator-visible-session-name-573.json';
    my $file = File::Spec->catfile( $root, $name );
    SKIP: {
        skip 'symlink loops are unavailable on this platform', 2
          if !eval { symlink $name, $file };
        my @faults;
        my $removed = $rt->{sessions}->sweep_expired( faults => \@faults );
        ok( $removed == 0 && @faults == 1,
            '(31) an unjudgeable session is reported as a sweep fault' );
        ok( $faults[0] !~ /\Q$name\E/ && index( $faults[0], $root ) >= 0,
            '(31) a sweep fault names its root but never prints the full session id' );
    }
    chdir $REPO or die "Unable to chdir to $REPO: $!";
}

my $GATE_REFUSAL = 'Subscription refused: the helper login is required before this subscription is accepted';
my $WS_CELLS     = 39;
my $REQUIRE_LIVE_WEBSOCKET = ( $ENV{T1180_REQUIRE_LIVE_WEBSOCKET} // '' ) eq '1'
  || ( $ENV{GITHUB_WORKFLOW} // '' ) eq 'Issue 573 session revocation proof';
my $REVOKED_TEXT = 'Session revoked: the helper login is no longer valid - this connection is closed';

# payloads_of($identity, @frames)
# The text payloads carried for one identity, in order.
sub payloads_of {
    my ( $identity, @frames ) = @_;
    my @out;
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        push @out, $env->{payload}
          if $env && ref $env eq 'HASH' && ( $env->{identity} // '' ) eq $identity
          && defined $env->{payload} && !ref $env->{payload};
    }
    return @out;
}

# envelopes_of(@frames)
# The decoded JSON envelopes among frames, in order, so a
# refusal can be asserted on its typed fields and its place
# in the stream, never on its text alone.
sub envelopes_of {
    my (@frames) = @_;
    my @out;
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        push @out, $env if $env && ref $env eq 'HASH' && defined $env->{identity};
    }
    return @out;
}

# read_frames($sock, $seconds, $stop)
# Reads text frames under a deadline. A close frame, or the
# socket ending well before the deadline, is a close; silence
# to the deadline is not. The optional stop code reference is
# asked after every frame and ends the read early when true.
# Output: list of ( array reference of frames, closed flag ).
sub read_frames {
    my ( $sock, $seconds, $stop ) = @_;
    my @frames;
    return ( \@frames, 1 ) if !$sock;
    my $deadline = Time::HiRes::time() + $seconds;
    while (1) {
        my $remain = $deadline - Time::HiRes::time();
        return ( \@frames, 0 ) if $remain <= 0;
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, $remain );
        if ( !defined $opcode ) {
            return ( \@frames, Time::HiRes::time() < $deadline - 0.2 ? 1 : 0 );
        }
        return ( \@frames, 1 ) if $opcode == 8;
        push @frames, $payload if $opcode == 1;
        return ( \@frames, 0 ) if $stop && $stop->( \@frames );
    }
}

# tick_numbers($identity, @frames)
# The tick numbers one lines subscription delivered.
sub tick_numbers {
    my ( $identity, @frames ) = @_;
    return map { /^tick (\d+)$/ ? $1 : () } payloads_of( $identity, @frames );
}

# drop_within_bound($sock, $identity)
# Reads the stated bound from now, then the quiet window that
# follows it where the connection stands, exactly as the live
# rotation cell does. Output: list of ( frames array reference,
# closed flag, late tick array reference ).
sub drop_within_bound {
    my ( $sock, $identity ) = @_;
    my ( $frames, $closed ) = read_frames( $sock, $WS_BOUND );
    my @late;
    if ( !$closed ) {
        my ($quiet) = read_frames( $sock, 2.5 );
        push @{$frames}, @{$quiet};
        @late = tick_numbers( $identity, @{$quiet} );
    }
    return ( $frames, $closed, \@late );
}

# revoked_envelope_ok($frames, @identities)
# True when the stream carries the session_revoked refusal
# envelope, exact typed fields and text, under one of the held
# identities, with no command output after it.
sub revoked_envelope_ok {
    my ( $frames, @identities ) = @_;
    my %held = map { $_ => 1 } @identities;
    my @envelopes = envelopes_of( @{$frames} );
    my ($at) = grep {
        ( $envelopes[$_]{kind} // '' ) eq 'refusal'
          && ( $envelopes[$_]{refusal_kind} // '' ) eq 'session_revoked'
          && ( $envelopes[$_]{payload} // '' ) eq $REVOKED_TEXT
          && $held{ $envelopes[$_]{identity} }
    } 0 .. $#envelopes;
    return 0 if !defined $at;
    my @after = grep {
        defined $_->{payload} && !ref $_->{payload}
          && $_->{payload} =~ /\A(?:tick \d+|echo: )/
    } @envelopes[ $at + 1 .. $#envelopes ];
    return @after ? 0 : 1;
}

# still_streaming($sock, $identity)
# True when the tick numbers on a connection really advance:
# drain what stands, then a later tick must beat the high one.
sub still_streaming {
    my ( $sock, $identity, $diagnostic ) = @_;
    my ( $drained, $drained_closed ) = read_frames( $sock, 1.5 );
    my @seen = tick_numbers( $identity, @{$drained} );
    my $high = @seen ? $seen[-1] : 0;
    my ( $more, $more_closed ) = read_frames( $sock, 2.5, sub {
        my @ticks = tick_numbers( $identity, @{ $_[0] } );
        return @ticks && $ticks[-1] > $high;
    } );
    my @more_ticks = tick_numbers( $identity, @{$more} );
    my $streaming = @more_ticks && $more_ticks[-1] > $high ? 1 : 0;
    ${$diagnostic} = "drained_closed=$drained_closed more_closed=$more_closed ticks_before=@seen ticks_after=@more_ticks"
      if ref($diagnostic) eq 'SCALAR';
    return $streaming;
}

# echo_round_trip($sock, $identity, $word)
# Sends one word to a held echo subscription and waits for its
# answer. Output: boolean.
sub echo_round_trip {
    my ( $sock, $identity, $word ) = @_;
    return 0 if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, "send $identity $word" );
    my ($frames) = read_frames( $sock, 12, sub {
        grep { $_ eq "echo: $word" } payloads_of( $identity, @{ $_[0] } );
    } );
    return ( grep { $_ eq "echo: $word" } payloads_of( $identity, @{$frames} ) ) ? 1 : 0;
}

# The machine's reachable non-loopback interface address, or
# undef - the t/1077 probe, spawned so its timeout cannot hang
# this file, because some sandboxed networks hand out an
# address nothing can connect to.
sub lan_ip {
    my $s = IO::Socket::INET->new( PeerAddr => '192.0.2.1', PeerPort => 9, Proto => 'udp' );
    return undef if !$s;
    my $ip = $s->sockhost;
    return undef if !$ip || $ip eq '127.0.0.1' || $ip eq '0.0.0.0';
    my $listener = IO::Socket::INET->new(
        LocalAddr => '0.0.0.0', LocalPort => 0,
        Proto => 'tcp', Listen => 1, ReuseAddr => 1,
    );
    return undef if !$listener;
    my $port = $listener->sockport;
    require Developer::Dashboard::GoRoutine;
    my $probe = "use IO::Socket::INET (); my \$c = IO::Socket::INET->new( PeerAddr => '$ip', PeerPort => $port, Proto => 'tcp', Timeout => 3 ); exit( \$c ? 0 : 1 );";
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', $probe ], {} );
    my $deadline = time() + 8;
    my $exited;
    while ( time() < $deadline ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) { $exited = 1; last }
        Time::HiRes::sleep(0.1);
    }
    if ( !$exited ) {
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        close $listener;
        return undef;
    }
    my $status = Developer::Dashboard::GoRoutine::wait_process($pid);
    close $listener;
    return ( defined $status && $status == 0 ) ? $ip : undef;
}

{
    # Three different verdicts, never one skip wearing another
    # name. A perl without threads cannot run the server at
    # all, so the set skips before the module is even asked
    # for. A threaded perl whose WebSocket module will not
    # load is a product fault, not an environment: one red
    # cell carrying the load error, the rest skipped behind
    # it. Only a machine with no reachable non-loopback
    # interface skips as an environment.
    my $loaded = $Config::Config{useithreads}
      ? eval { require Developer::Dashboard::WebSocket; 1 }
      : undef;
    my $load_error = $loaded ? '' : ( $@ || '' );
    my $lan        = $loaded ? lan_ip() : undef;

    SKIP: {
        if ( !$Config::Config{useithreads} ) {
            ok( 0, 'required native proof uses threaded Perl' ) if $REQUIRE_LIVE_WEBSOCKET;
            skip 'this perl is built without interpreter threads', $WS_CELLS;
        }
        if ( !$loaded ) {
            ok( 0, 'the WebSocket module loads on a threaded perl' )
              or diag("load error: $load_error");
            skip 'the WebSocket module did not load - see the red above', $WS_CELLS - 1;
        }
        if ( !$lan ) {
            ok( 0, 'required native proof has a reachable non-loopback interface' )
              if $REQUIRE_LIVE_WEBSOCKET;
            skip 'no non-loopback interface address on this machine', $WS_CELLS;
        }

        my $home_base = Local::WebSocketProbe::make_home();
        my $home = File::Spec->catdir( $home_base, "operator's home" );
        make_path($home);
        $ENV{HOME} = $home;
        chdir $home or die "Unable to chdir to $home: $!";
        my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
        my $rt = build_runtime( $home, $paths, $config );

        # The fixture skill: lines ticks with numbers for minutes,
        # echo answers its stdin, in the session suites' shapes.
        # Echo also records every line it really receives in a
        # marker file, written and closed before the answer is
        # printed, so a send is asserted on the command's own
        # side effect and never on output alone: a sweep that
        # stops output while input still reaches the command
        # would pass an output-only check and fails this one.
        # Every word below is unique to its case, so one marker
        # serves them all.
        my $echo_input = File::Spec->catfile( $home, 'echo-input-573.txt' );

        # input_reached($word) - true when the echo command
        # recorded that exact line in its marker.
        my $input_reached = sub {
            my ($word) = @_;
            return 0 if !-e $echo_input;
            open my $fh, '<', $echo_input or die "Unable to read $echo_input: $!";
            my @lines = map { s/\r?\n\z//r } <$fh>;
            close $fh;
            return ( grep { $_ eq $word } @lines ) ? 1 : 0;
        };
        {
            my $skill_root = $paths->skill_root('wsfixture');
            my $cli_dir = File::Spec->catdir( $skill_root, 'cli' );
            make_path($cli_dir);
            wfile( File::Spec->catfile( $skill_root, '.env' ),
                "ISSUE_573_ECHO_INPUT=$echo_input\n" );
            my $lines = File::Spec->catfile( $cli_dir, 'lines' );
            wfile( $lines,
                  "#!$^X\nuse strict; use warnings;\n\$| = 1;\n"
                . "print 'args: ', join( ' ', \@ARGV ), \"\\n\";\n"
                . "for my \$i ( 1 .. 900 ) { print \"tick \$i\\n\"; select( undef, undef, undef, 0.2 ); }\n" );
            chmod 0755, $lines;
            my $echo = File::Spec->catfile( $cli_dir, 'echo' );
            wfile( $echo,
                  "#!$^X\nuse strict; use warnings;\n\$| = 1;\n"
                . "my \$marker = \$ENV{ISSUE_573_ECHO_INPUT} // die \"echo marker path is not configured\\n\";\n"
                . "while (my \$line = <STDIN>) { chomp \$line; \$line =~ s/\\r\\z//; "
                . "open my \$m, '>>', \$marker or die \$!; print \$m \"\$line\\n\"; close \$m; "
                . "print \"echo: \$line\\n\"; }\n" );
            chmod 0755, $echo;
        }

        my $port = Local::WebSocketProbe::free_port();
        # The wide bind an operator really runs: the address the
        # browser reaches is named in the web settings, because
        # the handshake refuses an untrusted Host before any
        # session question arises. Without this the presented
        # peer could never be admitted at all, valid session or
        # not, and the cells would skip on every machine.
        Local::WebSocketProbe::set_web_config( $config,
            { host => '0.0.0.0', websocket_port => $port, ssl_subject_alt_names => [$lan] } );
        my $server  = Developer::Dashboard::WebSocket->new( paths => $paths );
        my $started = eval { $server->start; 1 };
        ok( $started, 'wide bind: the WebSocket server starts' );

        # subscribe($identity, $cookie) - one presented connection.
        my $subscribe = sub {
            my ( $identity, $cookie ) = @_;
            my ($sock) = Local::WebSocketProbe::ws_handshake(
                $port, host => $lan, $cookie ? ( cookie => $cookie ) : () );
            return undef if !$sock;
            Local::WebSocketProbe::ws_send_text( $sock, $identity );
            return $sock;
        };

        # admission($identity, $cookie) - frames until the named
        # refusal or real ticks settle the question.
        my $admission = sub {
            my ( $identity, $cookie ) = @_;
            my $sock = $subscribe->( $identity, $cookie );
            return () if !$sock;
            my ($frames) = read_frames( $sock, 15, sub {
                my ($seen) = @_;
                my @payloads = payloads_of( $identity, @{$seen} );
                return 1 if grep { $_ eq $GATE_REFUSAL } @payloads;
                return tick_numbers( $identity, @{$seen} ) >= 3;
            } );
            close $sock;
            return @{$frames};
        };

        SKIP: {
            skip 'wide server did not start', $WS_CELLS - 1 if !$started;

            # Presentation premise: a non-loopback peer with no
            # session draws the named refusal. THE SKIP LINE is
            # drawn at the upgrade response, because that is
            # where the environment stops and the product
            # starts. No TCP connection, or a connection that
            # never answers the upgrade request with any HTTP
            # status line, is a machine that cannot present the
            # peer - this VM is that shape, measured: the
            # interface address answers TCP through its gateway
            # and no HTTP byte ever comes back - so the set skips
            # by name. Any status line at all means something
            # answered as the server, and from there a missing
            # or wrong refusal is the product's: an upgrade to
            # 101 followed by a silent close, ticks for a peer
            # with no session, or a refusal in other words all
            # fail the premise by name, never skip. The cells
            # behind a failed premise skip behind its red rather
            # than cascading timeouts.
            my $probe_id = 'ws:cmd:probe573lines:wsfixture.lines?probe573';
            my ( $probe_sock, $probe_status ) =
              Local::WebSocketProbe::ws_handshake( $port, host => $lan );
            my $answered = defined $probe_status && $probe_status =~ /\S/;
            my $upgraded = $answered && $probe_status =~ m{\AHTTP/1\.[01] 101\b};
            my $probe_frames = [];
            if ( $probe_sock && $upgraded ) {
                Local::WebSocketProbe::ws_send_text( $probe_sock, $probe_id );
                ($probe_frames) = read_frames( $probe_sock, 6, sub {
                    grep { $_ eq $GATE_REFUSAL } payloads_of( $probe_id, @{ $_[0] } );
                } );
            }
            close $probe_sock if $probe_sock;

            SKIP: {
                if ( !$probe_sock || !$answered ) {
                    ok( 0, 'required native proof receives an HTTP WebSocket response from the non-loopback peer' )
                      if $REQUIRE_LIVE_WEBSOCKET;
                    skip 'no non-loopback peer could be presented - no TCP, or no HTTP response to the upgrade request',
                      $WS_CELLS - 1;
                }

                my $gated = $upgraded
                  && ( grep { $_ eq $GATE_REFUSAL } payloads_of( $probe_id, @{$probe_frames} ) );
                ok( $gated,
                    'premise: the presented non-loopback peer is gated - the 101 upgrade, then no session, the named refusal' )
                  or diag( 'upgrade status: ' . ( $probe_status // '(none)' )
                      . ', frames: ' . join( ' | ', @{$probe_frames} ) );

                SKIP: {
                skip 'the presentation premise failed - see the red above', $WS_CELLS - 2
                  if !$gated;

                # Accounts and real logins bound to the presented peer.
                $rt->{auth}->add_user( username => 'ws_control', password => 'ws-control-123', role => 'helper' );
                my ( undef, $control_cookie ) = login( $rt, 'ws_control', 'ws-control-123', $lan );
                $rt->{auth}->add_user( username => 'ws_rotate', password => 'ws-rotate-old-123', role => 'helper' );
                my ( undef, $rotate_cookie ) = login( $rt, 'ws_rotate', 'ws-rotate-old-123', $lan );

                my $rot_before = 'ws:cmd:rotbefore573lines:wsfixture.lines?rotbefore573';
                my @frames = $admission->( $rot_before, $rotate_cookie );
                ok( tick_numbers( $rot_before, @frames ) >= 3,
                    'premise: the rotatee session is admitted and ticks before rotation' );
                is( ordinary( $rt, $control_cookie, $lan ), 200,
                    'premise: a second helper stands for the socket cells too' );
                $rt->{auth}->add_user( username => 'ws_rotate', password => 'ws-rotate-new-456', role => 'helper' );
                my $rot_after = 'ws:cmd:rotafter573lines:wsfixture.lines?rotafter573';
                @frames = $admission->( $rot_after, $rotate_cookie );
                ok( ( grep { $_ eq $GATE_REFUSAL } payloads_of( $rot_after, @frames ) )
                      && !tick_numbers( $rot_after, @frames ),
                    '(1) rotation cuts WebSocket admission - the named refusal, no output' );
                ok( ( grep {
                            ( $_->{kind} // '' ) eq 'refusal'
                              && ( $_->{refusal_kind} // '' ) eq 'subscription'
                              && ( $_->{payload} // '' ) eq $GATE_REFUSAL
                              && ( $_->{identity} // '' ) eq $rot_after
                        } envelopes_of(@frames) ),
                    '(4) a revoked session at admission draws the typed named refusal envelope, never a silent close' );

                $rt->{auth}->add_user( username => 'ws_remove', password => 'ws-remove-123', role => 'helper' );
                my ( undef, $remove_cookie ) = login( $rt, 'ws_remove', 'ws-remove-123', $lan );
                my $rem_before = 'ws:cmd:rembefore573lines:wsfixture.lines?rembefore573';
                @frames = $admission->( $rem_before, $remove_cookie );
                ok( tick_numbers( $rem_before, @frames ) >= 3,
                    'premise: the removee session is admitted and ticks before removal' );
                $rt->{auth}->remove_user('ws_remove');
                my $rem_after = 'ws:cmd:remafter573lines:wsfixture.lines?remafter573';
                @frames = $admission->( $rem_after, $remove_cookie );
                ok( ( grep { $_ eq $GATE_REFUSAL } payloads_of( $rem_after, @frames ) )
                      && !tick_numbers( $rem_after, @frames ),
                    '(2) removal cuts WebSocket admission - the named refusal, no output' );

                # --- 4. The live connection -------------------------
                $rt->{auth}->add_user( username => 'ws_live', password => 'ws-live-old-123', role => 'helper' );
                my ( undef, $live_cookie ) = login( $rt, 'ws_live', 'ws-live-old-123', $lan );
                my $live_id    = 'ws:cmd:live573lines:wsfixture.lines?live573';
                my $echo_id    = 'ws:cmd:live573echo:wsfixture.echo?live573';
                my $control_id = 'ws:cmd:control573lines:wsfixture.lines?control573';

                # Staged in order, each premise waited for before
                # the next subscription joins: ticks flowing, then
                # the echo held on the same connection, then the
                # control beside it. Producer spawns on a loaded
                # leg are slow, so the premise waits are wide; the
                # bound after the event is the only tight clock.
                my $live = $subscribe->( $live_id, $live_cookie );
                my ($live_frames) = read_frames( $live, 20, sub {
                    tick_numbers( $live_id, @{ $_[0] } ) >= 3;
                } );
                ok( tick_numbers( $live_id, @{$live_frames} ) >= 3,
                    'premise: ticking command output is really flowing on the live connection' );

                Local::WebSocketProbe::ws_send_text( $live, $echo_id ) if $live;
                Time::HiRes::sleep(0.6);
                Local::WebSocketProbe::ws_send_text( $live, "send $echo_id before-573" ) if $live;
                my ($echo_frames) = read_frames( $live, 12, sub {
                    grep { $_ eq 'echo: before-573' } payloads_of( $echo_id, @{ $_[0] } );
                } );
                ok( ( grep { $_ eq 'echo: before-573' } payloads_of( $echo_id, @{$echo_frames} ) )
                      && $input_reached->('before-573'),
                    'premise: send reaches the held command before the event - its input marker says so' );

                my $control = $subscribe->( $control_id, $control_cookie );
                my ($control_frames) = read_frames( $control, 20, sub {
                    tick_numbers( $control_id, @{ $_[0] } ) >= 3;
                } );
                ok( tick_numbers( $control_id, @{$control_frames} ) >= 3,
                    'premise: the control connection is streaming beside it' );

                # The event: the compromised password is rotated.
                # The bound runs from the operation returning.
                $rt->{auth}->add_user( username => 'ws_live', password => 'ws-live-new-456', role => 'helper' );
                my ( $bound_frames, $closed ) = read_frames( $live, $WS_BOUND );
                my @after_event = @{$bound_frames};
                my @late_ticks;
                if ( !$closed ) {
                    my ($quiet) = read_frames( $live, 2.5 );
                    push @after_event, @{$quiet};
                    @late_ticks = tick_numbers( $live_id, @{$quiet} );
                }
                ok( $closed || !@late_ticks,
                    "(4) the live connection is dropped, or its output stopped, within $WS_BOUND seconds of rotation" )
                  or diag( 'ticks still arriving after the bound: ' . join( ',', @late_ticks ) );

                # The named drop: not a silent close, not output
                # that merely stops. One typed refusal envelope,
                # under an identity this connection held, and no
                # command output after it in the stream.
                my @envelopes = envelopes_of(@after_event);
                my ($revoked_at) = grep {
                    ( $envelopes[$_]{kind} // '' ) eq 'refusal'
                      && ( $envelopes[$_]{refusal_kind} // '' ) eq 'session_revoked'
                      && ( $envelopes[$_]{payload} // '' ) eq $REVOKED_TEXT
                      && ( $envelopes[$_]{identity} eq $live_id
                        || $envelopes[$_]{identity} eq $echo_id )
                } 0 .. $#envelopes;
                my @output_after = defined $revoked_at
                  ? grep {
                        defined $_->{payload} && !ref $_->{payload}
                          && $_->{payload} =~ /\A(?:tick \d+|echo: )/
                    } @envelopes[ $revoked_at + 1 .. $#envelopes ]
                  : ();
                ok( defined $revoked_at && !@output_after,
                    '(4) the live drop is named - a session_revoked refusal envelope under a held identity, no command output after it' )
                  or diag( 'envelopes after the event: '
                      . join( ' | ', map { ( $_->{kind} // '?' ) . '/' . ( $_->{refusal_kind} // '-' ) . ' ' . $_->{identity} } @envelopes ) );

                my @echoed_after;
                if ( !$closed && $live ) {
                    Local::WebSocketProbe::ws_send_text( $live, "send $echo_id after-573" );
                    my ($after) = read_frames( $live, 2 );
                    @echoed_after = grep { $_ eq 'echo: after-573' } payloads_of( $echo_id, @{$after} );
                }
                ok( !@echoed_after && !$input_reached->('after-573'),
                    '(4) a send after the bound never reaches the command - no echo, and nothing in its input marker' );
                close $live if $live;

                my ($drained) = read_frames( $control, 1.5 );
                my @seen = tick_numbers( $control_id, @{$drained} );
                my $high = @seen ? $seen[-1] : 0;
                my ($more) = read_frames( $control, 2.5, sub {
                    my @ticks = tick_numbers( $control_id, @{ $_[0] } );
                    return @ticks && $ticks[-1] > $high;
                } );
                my @more_ticks = tick_numbers( $control_id, @{$more} );
                ok( @more_ticks && $more_ticks[-1] > $high,
                    '(4) the control user keeps streaming through the revocation' )
                  or diag("control high tick $high, then: @more_ticks");
                close $control if $control;

                # --- 4. Live logout, presented only on the wire -----
                # Two sessions of the SAME user, both connected: the
                # harness allows it, and it is the only control that
                # proves presented-only where it matters. A sweep
                # that drops by username, or a logout that cuts the
                # account, takes the control down with the victim.
                $rt->{auth}->add_user( username => 'ws_out', password => 'ws-out-pass-123', role => 'helper' );
                my ( undef, $out_cookie )   = login( $rt, 'ws_out', 'ws-out-pass-123', $lan );
                my ( undef, $kept_cookie )  = login( $rt, 'ws_out', 'ws-out-pass-123', $lan );
                my $out_id      = 'ws:cmd:out573lines:wsfixture.lines?out573';
                my $out_echo_id = 'ws:cmd:out573echo:wsfixture.echo?out573';
                my $kept_id     = 'ws:cmd:kept573lines:wsfixture.lines?kept573';

                my $out_sock = $subscribe->( $out_id, $out_cookie );
                my ($out_frames) = read_frames( $out_sock, 20, sub {
                    tick_numbers( $out_id, @{ $_[0] } ) >= 3;
                } );
                ok( tick_numbers( $out_id, @{$out_frames} ) >= 3,
                    'premise: the logout victim is really streaming on its live connection' );
                Local::WebSocketProbe::ws_send_text( $out_sock, $out_echo_id ) if $out_sock;
                Time::HiRes::sleep(0.6);
                ok( echo_round_trip( $out_sock, $out_echo_id, 'before-out-573' )
                      && $input_reached->('before-out-573'),
                    'premise: send reaches the victim command before the logout - its input marker says so' );
                my $kept_sock = $subscribe->( $kept_id, $kept_cookie );
                my ($kept_frames) = read_frames( $kept_sock, 20, sub {
                    tick_numbers( $kept_id, @{ $_[0] } ) >= 3;
                } );
                ok( tick_numbers( $kept_id, @{$kept_frames} ) >= 3 && $out_cookie ne $kept_cookie,
                    'premise: a second session of the same user is streaming beside it' );

                # The event: that one session, logged out for real.
                request( $rt, path => '/logout', cookie => $out_cookie, remote_addr => $lan );
                my ( $out_after, $out_closed, $out_late ) = drop_within_bound( $out_sock, $out_id );
                ok( $out_closed || !@{$out_late},
                    "(4) a live connection whose session is logged out is dropped, or stopped, within $WS_BOUND seconds" )
                  or diag( 'ticks still arriving after the bound: ' . join( ',', @{$out_late} ) );
                ok( revoked_envelope_ok( $out_after, $out_id, $out_echo_id ),
                    '(4) the live logout drop is named - the session_revoked envelope under a held identity, no command output after it' );
                my @out_echoed;
                if ( !$out_closed && $out_sock ) {
                    Local::WebSocketProbe::ws_send_text( $out_sock, "send $out_echo_id after-out-573" );
                    my ($after) = read_frames( $out_sock, 2 );
                    @out_echoed = grep { $_ eq 'echo: after-out-573' }
                      payloads_of( $out_echo_id, @{$after} );
                }
                ok( !@out_echoed && !$input_reached->('after-out-573'),
                    '(4) a send after the logout bound never reaches the command - no echo, and nothing in its input marker' );
                close $out_sock if $out_sock;
                ok( still_streaming( $kept_sock, $kept_id ),
                    '(4) the same user second session keeps streaming - logout is presented only on the wire too' );
                close $kept_sock if $kept_sock;

                # --- 4. Live removal, a second helper standing -----
                # Removal at admission and on both HTTP routes does
                # not prove the sweep: a fix that rechecks an epoch
                # but never notices the account itself is gone
                # leaves this connection streaming, and the second
                # helper standing throughout, asserted, is what
                # stops the any-helper-exists check masking it -
                # the sole-helper shape would cut for the wrong
                # reason. The control is that second helper.
                $rt->{auth}->add_user( username => 'ws_liverem', password => 'ws-liverem-123', role => 'helper' );
                $rt->{auth}->add_user( username => 'ws_liverem_stand', password => 'ws-liverem-stand-123', role => 'helper' );
                my ( undef, $liverem_cookie )       = login( $rt, 'ws_liverem', 'ws-liverem-123', $lan );
                my ( undef, $liverem_stand_cookie ) = login( $rt, 'ws_liverem_stand', 'ws-liverem-stand-123', $lan );
                my $liverem_id       = 'ws:cmd:liverem573lines:wsfixture.lines?liverem573';
                my $liverem_echo_id  = 'ws:cmd:liverem573echo:wsfixture.echo?liverem573';
                my $liverem_stand_id = 'ws:cmd:liveremstand573lines:wsfixture.lines?liveremstand573';

                my $liverem_sock = $subscribe->( $liverem_id, $liverem_cookie );
                my ($liverem_frames) = read_frames( $liverem_sock, 20, sub {
                    tick_numbers( $liverem_id, @{ $_[0] } ) >= 3;
                } );
                ok( tick_numbers( $liverem_id, @{$liverem_frames} ) >= 3,
                    'premise: the removal victim is really streaming on its live connection' );
                Local::WebSocketProbe::ws_send_text( $liverem_sock, $liverem_echo_id ) if $liverem_sock;
                Time::HiRes::sleep(0.6);
                ok( echo_round_trip( $liverem_sock, $liverem_echo_id, 'before-liverem-573' )
                      && $input_reached->('before-liverem-573'),
                    'premise: send reaches the victim command before the removal - its input marker says so' );
                my $liverem_stand = $subscribe->( $liverem_stand_id, $liverem_stand_cookie );
                my ($liverem_stand_frames) = read_frames( $liverem_stand, 20, sub {
                    tick_numbers( $liverem_stand_id, @{ $_[0] } ) >= 3;
                } );
                ok( tick_numbers( $liverem_stand_id, @{$liverem_stand_frames} ) >= 3
                      && ordinary( $rt, $liverem_stand_cookie, $lan ) == 200,
                    'premise: a second helper stands and is streaming beside it' );

                # The event: the account removed for real, the
                # removal itself proven before the bound is read,
                # so a connection left streaming is the sweep
                # failing and never an event that never happened.
                $rt->{auth}->remove_user('ws_liverem');
                ok( !$rt->{auth}->get_user('ws_liverem') && $rt->{auth}->get_user('ws_liverem_stand'),
                    'premise: the removal really happened, the second helper still standing' );
                my ( $liverem_after, $liverem_closed, $liverem_late ) = drop_within_bound( $liverem_sock, $liverem_id );
                ok( $liverem_closed || !@{$liverem_late},
                    "(4) a live connection whose account is removed is dropped, or stopped, within $WS_BOUND seconds" )
                  or diag( 'ticks still arriving after the bound: ' . join( ',', @{$liverem_late} ) );
                ok( revoked_envelope_ok( $liverem_after, $liverem_id, $liverem_echo_id ),
                    '(4) the live removal drop is named - the session_revoked envelope under a held identity, no command output after it' );
                my @liverem_echoed;
                if ( !$liverem_closed && $liverem_sock ) {
                    Local::WebSocketProbe::ws_send_text( $liverem_sock, "send $liverem_echo_id after-liverem-573" );
                    my ($after) = read_frames( $liverem_sock, 2 );
                    @liverem_echoed = grep { $_ eq 'echo: after-liverem-573' }
                      payloads_of( $liverem_echo_id, @{$after} );
                }
                ok( !@liverem_echoed && !$input_reached->('after-liverem-573'),
                    '(4) a send after the removal bound never reaches the command - no echo, and nothing in its input marker' );
                close $liverem_sock if $liverem_sock;
                ok( still_streaming( $liverem_stand, $liverem_stand_id )
                      && ordinary( $rt, $liverem_stand_cookie, $lan ) == 200,
                    '(4) the second helper keeps streaming, its session standing, through the removal' );
                close $liverem_stand if $liverem_stand;

                # --- 4. Expiry passing while connected --------------
                # THE CONTRACT, chosen here: the same named drop as
                # every other cut. The envelope text already says
                # the login is no longer valid, which is exactly
                # what expiry means, and a client that can act on a
                # revocation needs no second vocabulary for the
                # same state. THE STAGING, honestly: the session is
                # minted by a real login and only its expiry time is
                # then moved, to 45 seconds out, before it connects
                # - every other field of the product-minted record,
                # whatever the fix adds to it, is carried through
                # generically and proven unchanged below. Moving it
                # before the connection matters: a sweep that holds
                # the expiry it admitted is a fair implementation,
                # and it must be given the real one. 45 seconds is
                # wide enough for slow producer spawns in the
                # premises and no wider, because the file waits it
                # out for real. The control connects first, so its
                # spawn never eats the window.
                $rt->{auth}->add_user( username => 'ws_exp_stand', password => 'ws-exp-stand-123', role => 'helper' );
                my ( undef, $exp_stand_cookie ) = login( $rt, 'ws_exp_stand', 'ws-exp-stand-123', $lan );
                my $exp_stand_id = 'ws:cmd:expstand573lines:wsfixture.lines?expstand573';
                my $exp_stand = $subscribe->( $exp_stand_id, $exp_stand_cookie );
                my ($exp_stand_frames) = read_frames( $exp_stand, 20, sub {
                    tick_numbers( $exp_stand_id, @{ $_[0] } ) >= 3;
                } );
                ok( tick_numbers( $exp_stand_id, @{$exp_stand_frames} ) >= 3,
                    'premise: the expiry control is streaming before the window opens' );

                $rt->{auth}->add_user( username => 'ws_exp', password => 'ws-exp-pass-123', role => 'helper' );
                my ( undef, $exp_cookie, $exp_session_id ) = login( $rt, 'ws_exp', 'ws-exp-pass-123', $lan );
                my $exp_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$exp_session_id.json" );
                my $read_record = sub {
                    open my $fh, '<:raw', $exp_file or die "Unable to read $exp_file: $!";
                    local $/;
                    my $record = $JSON->decode( scalar <$fh> );
                    close $fh;
                    return $record;
                };
                my $minted  = $read_record->();
                my $expiry  = time() + 45;
                my %moved   = %{$minted};
                $moved{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime($expiry) );
                wfile( $exp_file, $JSON->encode( \%moved ) );
                my $standing = $read_record->();
                my @changed  = grep {
                    $JSON->encode( $minted->{$_} ) ne $JSON->encode( $standing->{$_} )
                } keys %{$minted};
                ok( "@changed" eq 'expires_at'
                      && join( ',', sort keys %{$standing} ) eq join( ',', sort keys %{$minted} )
                      && ordinary( $rt, $exp_cookie, $lan ) == 200,
                    'premise: only the expiry time moved on the product-minted record, and the session is live' )
                  or diag("changed fields: @changed");

                my $exp_id      = 'ws:cmd:exp573lines:wsfixture.lines?exp573';
                my $exp_echo_id = 'ws:cmd:exp573echo:wsfixture.echo?exp573';
                my $exp_sock = $subscribe->( $exp_id, $exp_cookie );
                my ($exp_frames) = read_frames( $exp_sock, 15, sub {
                    tick_numbers( $exp_id, @{ $_[0] } ) >= 3;
                } );
                ok( tick_numbers( $exp_id, @{$exp_frames} ) >= 3 && time() < $expiry,
                    'premise: the expiring session is admitted and ticking before its expiry' );
                Local::WebSocketProbe::ws_send_text( $exp_sock, $exp_echo_id ) if $exp_sock;
                Time::HiRes::sleep(0.6);
                ok( echo_round_trip( $exp_sock, $exp_echo_id, 'before-exp-573' )
                      && $input_reached->('before-exp-573') && time() < $expiry,
                    'premise: send reaches the expiring command before its expiry - its input marker says so' );

                # Wait the window out on the socket itself, and
                # prove the connection was still really streaming
                # seconds before the expiry - a drop that came
                # early is not an expiry drop.
                my $to_window = $expiry - 3 - Time::HiRes::time();
                if ( $to_window > 0 ) {
                    my $first_window = $to_window / 2;
                    read_frames( $exp_sock, $first_window );
                    # Keep the independent control client reading too.
                    # ws_recv_frame answers server pings with pongs; leaving
                    # this socket unread for the full expiry window makes
                    # the test's control peer fail its own liveness contract.
                    read_frames( $exp_stand, 2 );
                    my $remaining = $expiry - 3 - Time::HiRes::time();
                    read_frames( $exp_sock, $remaining ) if $remaining > 0;
                }
                my ( $last_frames, $closed_early ) = read_frames( $exp_sock, 2 );
                ok( !$closed_early && tick_numbers( $exp_id, @{$last_frames} ),
                    'premise: still streaming seconds before the expiry, not dropped early' );
                my $to_expiry = $expiry - Time::HiRes::time();
                Time::HiRes::sleep($to_expiry) if $to_expiry > 0;

                my ( $exp_after, $exp_closed, $exp_late ) = drop_within_bound( $exp_sock, $exp_id );
                ok( $exp_closed || !@{$exp_late},
                    "(4) a connection whose session expires under it is dropped, or stopped, within $WS_BOUND seconds of the expiry" )
                  or diag( 'ticks still arriving after the bound: ' . join( ',', @{$exp_late} ) );
                ok( revoked_envelope_ok( $exp_after, $exp_id, $exp_echo_id ),
                    '(4) the expiry drop carries the same session_revoked envelope, no command output after it' );
                my @exp_echoed;
                if ( !$exp_closed && $exp_sock ) {
                    Local::WebSocketProbe::ws_send_text( $exp_sock, "send $exp_echo_id after-exp-573" );
                    my ($after) = read_frames( $exp_sock, 2 );
                    @exp_echoed = grep { $_ eq 'echo: after-exp-573' }
                      payloads_of( $exp_echo_id, @{$after} );
                }
                ok( !@exp_echoed && !$input_reached->('after-exp-573'),
                    '(4) a send after the expiry bound never reaches the command - no echo, and nothing in its input marker' );
                close $exp_sock if $exp_sock;
                my $stand_detail = '';
                my $stand_streaming = still_streaming( $exp_stand, $exp_stand_id, \$stand_detail );
                my $stand_http_code = ordinary( $rt, $exp_stand_cookie, $lan );
                ok( $stand_streaming && $stand_http_code == 200,
                    '(4) the control keeps streaming through the expiry' )
                  or diag( "control stream=$stand_streaming, HTTP=$stand_http_code, $stand_detail" );
                close $exp_stand if $exp_stand;
                }
            }
        }
        eval { $server->stop } if $server;
        chdir $REPO or die "Unable to return to repository after WebSocket test: $!";
    }
}

{
    # A successfully read but non-session payload cannot authenticate from
    # any address. Logout may remove that sole corrupt record. A read error
    # remains different: the unreadable-record cell above refuses because a
    # live binding could still be present behind the storage failure.
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user( username => 'bad_session', password => 'bad-session-12345', role => 'helper' );
    my ( undef, $cookie, $session_id ) = login( $rt, 'bad_session', 'bad-session-12345' );
    my $session_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$session_id.json" );
    wfile( $session_file, '{"expires_at":' );
    is( ordinary( $rt, $cookie ), 401,
        'premise: a corrupt session record fails closed during authorization' );
    my ( $logout_code, $logout_body ) = request(
        $rt,
        path   => '/logout',
        cookie => $cookie,
    );
    ok( $logout_code == 302 && !-e $session_file,
        'logout removes a corrupt presented session when no other copy stands' )
      or diag("logout $logout_code body [$logout_body], record exists=" . ( -e $session_file ? 1 : 0 ));
    is( ordinary( $rt, $cookie ), 401,
        'guard: a corrupt session record remains unauthorizing after logout cleanup' );
}

{
    # A corrupt governing copy must not strand logout behind an unusable
    # deeper copy, but a live deeper record bound to another peer still
    # protects that peer's session.
    my $base = tempdir( CLEANUP => 1 );
    my @roots = map { File::Spec->catdir( $base, $_ ) } qw(shallow deep);
    mkdir $_ or die "Unable to create session test root $_: $!" for @roots;
    my $paths = bless { roots => \@roots }, 'Local::Issue573::SessionPathRegistry';
    my $store = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session_id = 'issue573-layered-corrupt';
    my @files = map { File::Spec->catfile( $_, "$session_id.json" ) } @roots;
    wfile( $files[0], '{"expires_at":' );
    wfile( $files[1], 'not a session record' );
    my $removed = eval {
        $store->delete_unreadable_presented(
            "dashboard_session=$session_id", remote_addr => $REMOTE,
        );
    };
    my $error = $@;
    ok( !$error && $removed && !grep( { -e $_ } @files ),
        'logout removes corrupt shallow and unusable deeper copies' )
      or diag("layered corrupt logout removed=" . ( $removed || 0 ) . " error=[$error]");

    my $live_id = 'issue573-layered-live';
    @files = map { File::Spec->catfile( $_, "$live_id.json" ) } @roots;
    wfile( $files[0], '{"expires_at":' );
    wfile( $files[1],
        '{"session_id":"' . $live_id
          . '","expires_at":"2099-01-01T00:00:00Z","remote_addr":"198.51.100.19"}' );
    local $@ = 'prior decoder error must not govern this record';
    my $refused = eval {
        $store->delete_unreadable_presented(
            "dashboard_session=$live_id", remote_addr => $REMOTE,
        );
    };
    $error = $@;
    ok( !$refused && $error =~ /logout refused/ && -e $files[1],
        'logout preserves a live deeper copy bound to a different peer' )
      or diag("layered live logout result=" . ( $refused || 0 ) . " error=[$error]");

    my $expired_id = 'issue573-layered-expired';
    @files = map { File::Spec->catfile( $_, "$expired_id.json" ) } @roots;
    wfile( $files[0], '{"expires_at":' );
    wfile( $files[1],
        '{"session_id":"' . $expired_id
          . '","expires_at":"2000-01-01T00:00:00Z","remote_addr":"198.51.100.19"}' );
    my $expired_removed = eval {
        $store->delete_unreadable_presented(
            "dashboard_session=$expired_id", remote_addr => $REMOTE,
        );
    };
    $error = $@;
    ok( !$error && $expired_removed && !grep( { -e $_ } @files ),
        'logout removes an expired deeper copy with a corrupt shallow copy' )
      or diag("layered expired logout removed=" . ( $expired_removed || 0 ) . " error=[$error]");
}

{
    # Access guidance must describe the shipped revocation contract. These
    # checks keep the former twelve-hour warning from surviving the fix.
    my $access_path = File::Spec->catfile(
        $REPO, 'lib', 'Developer', 'Dashboard', 'Guide', 'Access.pod'
    );
    open my $access_fh, '<:raw', $access_path
      or die "Unable to read $access_path: $!";
    local $/;
    my $access_pod = <$access_fh>;
    close $access_fh or die "Unable to close $access_path: $!";
    $access_pod =~ s/\s+/ /g;

    ok( $access_pod =~ /d2 auth revoke-sessions/ && $access_pod =~ /d2 auth list-sessions/,
        'Access guide documents the session listing and explicit revocation commands' );
    ok( $access_pod =~ /Rotating a helper password.{0,250}earlier sessions stop\s+working/is
          && $access_pod =~ /Logging out.{0,200}only the session\s+presented/is,
        'Access guide documents rotation revocation and presented-session logout' );
    ok( $access_pod =~ /Drain every pre-epoch HTTP and WebSocket process sharing these account and session roots/
          && $access_pod =~ /older binaries do not read the epoch and cannot enforce it/
          && $access_pod =~ /isolate or clear retained session files across all affected layers/,
        'Access guide documents the mixed-version and rollback limits' );
    ok( index( $access_pod, 'Neither rotation nor C<d2 auth remove-user> revokes' ) < 0
          && index( $access_pod, 'There is no in-product command that lists' ) < 0,
        'Access guide no longer states the removed revocation defect' );
}

for my $public_doc (
    [ File::Spec->catfile( $REPO, 'lib', 'Developer', 'Dashboard.pm' ), 'module POD' ],
    [ File::Spec->catfile( $REPO, 'lib', 'Developer', 'Dashboard', 'CLI', 'Ask.pm' ), 'Ask onboarding POD' ],
) {
    my ( $path, $name ) = @{$public_doc};
    open my $doc_fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $content = <$doc_fh>;
    close $doc_fh or die "Unable to close $path: $!";
    $content =~ s/\s+/ /g;
    ok( $content =~ /Logging out ends only the presented session and keeps the helper account\./
          && $content =~ /Rotating the helper password or removing the account invalidates its issued sessions\./
          && index( $content, 'Logging out removes both the helper session and that helper account.' ) < 0,
        "$name documents revocation and presented-session logout" );
    if ( $name eq 'module POD' ) {
        ok( $content =~ /Drain every pre-epoch HTTP and WebSocket process sharing these account and session roots/
              && $content =~ /older binaries do not read the epoch and cannot enforce it/
              && $content =~ /isolate or clear retained session files across all affected layers/,
            'module POD documents the mixed-version and rollback limits' );
    }
}

SKIP: {
    skip 'README is a source checkout document and is not shipped in the release archive', 1
      if !$SOURCE_CHECKOUT;
    my $path = File::Spec->catfile( $REPO, 'README.md' );
    open my $doc_fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $content = <$doc_fh>;
    close $doc_fh or die "Unable to close $path: $!";
    $content =~ s/\s+/ /g;
    ok( $content =~ /Logging out ends only the presented session and keeps the helper account\./
          && $content =~ /Rotating the helper password or removing the account invalidates its issued sessions\./
          && $content =~ /Drain every pre-epoch HTTP and WebSocket process sharing these account and session roots/
          && $content =~ /older binaries do not read the epoch and cannot enforce it/
          && $content =~ /isolate or clear retained session files across all affected layers/
          && index( $content, 'Logging out removes both the helper session and that helper account.' ) < 0,
        'README documents revocation and presented-session logout' );
}

SKIP: {
    my @wiki_docs = (
        [ File::Spec->catfile( $REPO, 'docs', 'wiki', 'HTTP-API.md' ), 'HTTP API Wiki' ],
        [ File::Spec->catfile( $REPO, 'docs', 'wiki', 'All-Functionality.md' ), 'functionality Wiki' ],
        [ File::Spec->catfile( $REPO, 'docs', 'wiki', 'Setup.md' ), 'Setup Wiki' ],
        [ File::Spec->catfile( $REPO, 'docs', 'wiki', 'Dictionary.md' ), 'Dictionary Wiki' ],
    );
    skip 'Wiki or coverage sources are not shipped in the release archive', 5
      if !-d File::Spec->catdir( $REPO, 'docs', 'wiki' )
      || !-f File::Spec->catfile( $REPO, 'docs', 'coverage', 'routes-features.md' );
    my $coverage_path = File::Spec->catfile( $REPO, 'docs', 'coverage', 'routes-features.md' );
    open my $coverage_fh, '<:raw', $coverage_path
      or die "Unable to read $coverage_path: $!";
    local $/;
    my $coverage = <$coverage_fh>;
    close $coverage_fh or die "Unable to close $coverage_path: $!";
    $coverage =~ s/\s+/ /g;
    ok( $coverage =~ m{\| 2 \| GET, HEAD \| `/logout` \| Pre-authentication, direct Dancer route; ends only the presented session, keeps the helper account and other sessions; a refused deletion returns 500; Origin wins over Referer\.},
        'route coverage documents presented-session logout and checked deletion' );
    for my $wiki_doc (@wiki_docs) {
    my ( $path, $name ) = @{$wiki_doc};
    open my $wiki_fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $content = <$wiki_fh>;
    close $wiki_fh or die "Unable to close $path: $!";
    $content =~ s/\s+/ /g;
    if ( $name eq 'HTTP API Wiki' ) {
        ok( $content =~ m{\| GET, HEAD \| `/logout` \| Ends only the presented session, keeps the helper account and other sessions, expires the cookie, and 302s to `/` for loopback admin or `/login` otherwise\. A refused deletion returns 500 instead of redirecting\.}
              && index( $content, 'for a helper account, the account record' ) < 0
              && index( $content, 'Deletion results are not checked' ) < 0,
            'HTTP API Wiki documents presented-session logout and checked deletion' );
    }
    elsif ( $name eq 'functionality Wiki' ) {
        ok( $content =~ /\| Helper sessions \|.*?logout ends only the presented session and keeps the account; password rotation and account removal revoke issued sessions/s
              && $content =~ /\| Logout \|.*?ends only the presented session, keeps the helper account and any other sessions.*?refused deletion returns 500/s
              && $content =~ /\| Password rotation \|.*?invalidates previously issued sessions/s
              && index( $content, 'logout ends that one session and deletes the named account record' ) < 0
              && index( $content, '/logout deletes the helper session and account' ) < 0,
            'functionality Wiki documents revocation and presented-session logout' );
    }
    elsif ( $name eq 'Setup Wiki' ) {
        ok( $content =~ /d2 auth remove-user` removes the account record and revokes its issued sessions\./
              && $content =~ /Logging out ends only the presented session and keeps the helper account and its other sessions\./
              && index( $content, 'Logging out ends that one session and deletes the account record named by it' ) < 0,
            'Setup Wiki documents account-preserving logout and account-removal revocation' );
    }
    else {
        ok( $content =~ /logging out ends only the presented session and keeps the helper account and other sessions\./
              && index( $content, 'logging out removes both the session and that helper account' ) < 0,
            'Dictionary Wiki documents account-preserving logout' );
    }
    }
}

done_testing();

__END__

=head1 NAME

t/1180-issue573-session-revocation.t - helper session revocation on rotation, removal, reuse, logout, the explicit revoke command, and the live WebSocket

=head1 PURPOSE

This test pins what cuts a helper session, and what must never cut or
resurrect one. Password rotation and account removal each cut every
issued session of that user at once, on the ordinary helper route, on
a registered Ajax route, and at WebSocket admission, with a second
helper standing throughout so the any-helper-exists check cannot mask
the cut, and with the other user untouched. Re-adding a helper never
resurrects a cut session, the last-helper case included. The
registered Ajax handler is asserted on its side effect, a marker file
it appends to on every invocation, so a gone account is proven never
to invoke it rather than merely to be answered with a refusal, while
the API key path and a valid session keep working. A live WebSocket
connection whose ticking output and echo send are first proven flowing
is dropped, or stopped, within 10 seconds of rotation, a send after
that bound never reaches the command, and a control connection for
another user keeps streaming. The same live drop, envelope and dead
send are pinned for a real logout, where the control is a second
session of the same user so presented-only is proven on the wire, for
account removal with a second helper standing and streaming
throughout and the removal itself proven before the bound, and
for expiry passing while connected, staged by moving only the expiry
time of a product-minted record before it connects. Username reuse leaves the old session
dead and unable to delete the replacement account by logging out.
Logout ends the presented session only, keeps the account, and leaves
a second session standing. The real d2 auth commands print no salt or
password hash in any output, list-sessions carries the first 8
characters of a session id and never the whole bearer token, and
revoke-sessions cuts one user or, with --all, everyone, with an honest
error for an unknown user. A legacy session record without the epoch
fails closed on both routes. Every cut is also proven over several
sessions at once - three browsers for rotation, removal and logout,
several users holding several sessions each for the command - because
a cut that ends only the session it was shown ends nothing that
matters. The live WebSocket drop is named in the vocabulary the wire
already has: a refusal envelope with refusal_kind session_revoked
under an identity the connection held, no command output after it,
while admission keeps the standing typed subscription refusal, never
a silent close. Revocation never fails silently: corrupt session and
account records fail closed as an invalid session rather than crashing
or serving, a store the command cannot make sense of draws either a
dead session or a loud non-zero, a refused account write dies in
words, and a logout whose deletion storage refuses is loud or leaves
the session dead anyway, never a clean redirect beside a live session.
Inherited-layer sessions and accounts are cut by a write-root rotation
and by removal, the layering proven by paths. The real command is
seamed through PERL5OPT, the only honest reach into a child process: a
revoke against an unwritable store, and an epoch bump refused under
--all, which with a corrupt account pins the --all contract - best
effort, then loud, every cuttable session cut and a non-zero exit in
words. Each seamed staging carries its own witness in the real d2
chain in its own home, and a loud escape requires a refusal logged
during that run, so no silent-fail cell passes because its seam never
bit. A session minted through SessionStore create directly, the
neighbours' own shape, validates and is cut by rotation, removal and
the command, so the epoch is bound at create. No account handle is held open at
the rename a revoke stores through, witnessed by device and inode
where the platform would not refuse it; the first login after
upgrade under a project layer grants nothing a home-only revoke or
removal cannot reach, for both old record shapes; and --all over a
standing users root it cannot open is loud with the cuttable
sessions cut, never a success certified from the accounts it
happened to see. Cannot-tell is not absent: an indeterminate nearer
account copy, staged as a symlink loop where the record stood so stat
fails without ENOENT as root too, fails closed at check time and never
lets login fall through to a deeper old password; a revoke, a removal
and --all beside a copy or a root storage cannot judge are loud rather
than certifying what a file test skipped, a readdir error is never an
empty root, list-sessions is never silently incomplete, login over a
non-string epoch repairs it and stands or fails in words and never
redirects with a dead session, and a mistyped auth action is a
non-zero error. The seats the classifier never reached are pinned
beside them: a discovered layer storage cannot judge fails login
closed and makes a revoke and --all loud rather than certifying a
shadow they never saw, an indeterminate nearer session copy is
never served from the deeper one and logout beside an indeterminate
deeper copy is loud or leaves the cookie dead, neither listing
drops a corrupt record or a root it cannot open in silence, an
unknown removal and an extra revoke argument are loud and certify
nothing, and rotation reaches every visible copy, so a project
rotation cuts the home session and the old password at home while
the new password works in both contexts. The recheck the sweep runs
per client is a read path and ensures nothing: after one warm
judgement, twenty judgements make zero calls to either ensure seat,
which on Windows is an uncached icacls read apiece, with a revoke
between judgements still seen at once. That cell counts the ensure
seats by name, the one mechanism this file names, because the cost
is the contract. The header records the
neighbouring suites, the exact three logout pins amended in this
branch with their measured baseline reds and the one downstream
staging change, and the guards that must stay green. Every valid
session is minted by a real login bar the create cells, so the file
pins behaviour and otherwise names no mechanism the fix might choose.

=head1 WHY IT EXISTS

A helper session was a twelve-hour bearer record checked only for
existence, expiry and remote address; the account was never read.
Rotating a compromised password therefore left the attacker's session
with full dashboard access, command execution included, and removing
the account did the same while any other helper stood. A registered
Ajax route accepted a removed user's session with zero helper accounts
and no API key, re-adding a helper resurrected sessions the last
removal appeared to close, a live WebSocket kept output and send past
rotation, removal and expiry, an old session's logout deleted the
replacement account that reused its username, logout deleted the
account instead of the one session, no command could list or revoke a
session, and the auth commands printed the stored salt and PBKDF2 hash
whole into terminal scrollback. Each of those seats was unpinned, which
is how they all stood at once.

=head1 WHEN TO USE

Use this file when changing the session check, the account record, the
login or logout routes, the registered Ajax gate, the WebSocket
subscription gate or its sweep, or any d2 auth command. Extend it
first, failing, whenever a new way to hold or cut a session joins the
product. The logout cells reverse the old throwaway-account behaviour;
the older suites that asserted logout removes the account carry their
ruled amendment in this branch, cited in the header.

=head1 HOW TO USE

Run C<prove -b t/1180-issue573-session-revocation.t> while iterating,
and keep it green under the full suite. It is hermetic: each half runs
in a throwaway home, the commands are the real bin/d2 against that
home, the DEVELOPER_DASHBOARD_ and DD_ environment prefixes bar the
harness DD_TEST_MODE are scrubbed before any product module loads so
an inherited root can never aim the account removals at a real
dashboard, and the socket cells present a non-loopback peer through
the machine's own non-loopback interface, skipping by name with an
exact count only where no peer can be presented - once an upgrade
request is answered, a missing or wrong refusal fails. The live-connection bound is 10
seconds from the revoking operation returning; the sweep cadence is
the implementation's choice inside that bound. Storage refusal is
staged through the house CORE::GLOBAL seam, one exact unlink or rename
refused with EACCES, because permission bits do not refuse root and
the state directory re-hardens its own mode on every lookup; for the
real command, a child process that seam cannot reach, the same
refusals ride a module loaded into every perl of the chain through
PERL5OPT, as t/1037 witnesses the auth chain, each staging with its
own real-command witness. The live expiry cell
waits out a real 45 second window, so a machine with a non-loopback
peer runs this file minutes longer than one that skips the sockets.
Native proof runners set C<T1180_REQUIRE_LIVE_WEBSOCKET=1>; under that
setting an unavailable threaded Perl, non-loopback interface, or HTTP
upgrade response is a failure instead of a platform skip.
The supplemental local pins make five failure windows deterministic:
they simulate a session entry disappearing between readdir and judgement,
an auth sweep delayed beyond its ten-second close budget, and an already-
draining WebSocket whose queued close must retain its priority and earlier
deadline while revocation shortens it. A non-blocking WebSocket send returning
EAGAIN retains the refusal and delivers it before close when the peer drains
the socket; two named assertions skip only where a local Unix socketpair or
non-blocking mode is unavailable. The helper-command echo marker is passed
through the environment, and its home path includes an apostrophe so
generated Perl cannot accidentally depend on source-string quoting. A
cached-project pin warms an outer project, makes an inner .git marker
unjudgeable, and checks bulk discovery returns only the home user root. The
separate drain pin holds the refusal under backpressure without a timing-
dependent live peer. An aliased project users root proves that two spellings
of one directory entry produce one account candidate and preserve the first
lookup spelling. The exact classifier-stat failure probe is written to a
temporary Perl file before its child starts, so the multi-line source is not
passed as a Windows command-line argument. It matches the injected layer by
the resolved parent identity without calling stat recursively from the stat
override, and the loop pin restores its working directory even if its
tolerant scan fails.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. Developers
changing the web auth boundary, the session store, the WebSocket gate
or the auth commands, and the full test suite, rely on it to keep
revocation real on every seat. It uses Local::WebSocketProbe for the
socket client and the hermetic web app shape the tier routing suite
uses.

=head1 EXAMPLES

Example 1:

  prove -j 10 -blv t/1180-issue573-session-revocation.t

Run the revocation pins standalone while changing the session check.

Example 2:

  prove -j 10 -blv t/1180-issue573-session-revocation.t

Run the same focused test when validating helper account, session and
CLI changes with the compiled checkout libraries selected first.

Example 3:

  prove -j 10 -blv t/1180-issue573-session-revocation.t

Run the same ticket test after a WebSocket drain or session-sweep change;
it exercises the live socket cells and deterministic backpressure pin.

=cut
