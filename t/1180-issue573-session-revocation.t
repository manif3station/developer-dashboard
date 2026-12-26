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
# the cost is the contract, and cell 38, which calls the
# housekeeper's own sweep seat in process for hermeticity,
# justified in the cell.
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
# 31. An unjudgeable layer bricks no unrelated command. Discovery
#    dying loud is right for auth and wrong at core startup, which
#    resolves layers before any command logic: d2 encode, a stdin
#    codec needing no layer or account, still answers as it did
#    when healthy, and auth beside the same layer still fails
#    closed and loud. version and help answer before the core, so
#    pinning them would be vacuous; doctor and paths genuinely
#    inspect the layers and are NOT pinned to succeed.
# 32. Discovery's other doors. A project outside the home is found
#    only through its .git, an ordinary directory test, so a .git
#    storage cannot judge hides the whole layer; and a dangling
#    layer name is ENOENT beside a standing name. Login falls
#    through neither, a revoke beside either is loud.
# 33. A dangling record is not absent, in either classifier: a
#    dangling nearer account never falls through to the deeper old
#    password, a revoke beside one is loud or the cookie dead once
#    the target reappears, and a dangling nearer session fails
#    closed, never the deeper copy served.
# 34. ROTATION IN PLACE ONLY, NEVER A SHADOW (ruled, superseding
#    the write-root record cells 11 and 29 read beside). Rotating
#    a home-only account from a project creates no project copy -
#    the path is the contract, so the path is asserted - the home
#    record is updated, and a home-only removal afterwards reaches
#    everything. A genuinely new account still lands in the write
#    root. AMENDED for this ruling, premises only: cell 11 and cell
#    13 no longer assert a write-root record after a rotation, and
#    cells 19 and 20 restage their two copies divergently as cell
#    25 does, since a rotation may no longer create the nearer
#    copy they loop. No verdict of theirs changed.
# 35. The grammar, every action: a second remove-user username, an
#    extra add-user argument (the unquoted spaced password) and an
#    argument after either listing are each non-zero in words with
#    no success shape. A partial action before the refusal is not
#    pinned, as cell 28 ruled.
# 36. A session deletion unlinks no effective copy first. The
#    copies diverge - the nearer expired over a live deeper one,
#    only its expiry moved - or the order is unobservable and a
#    loud-or-dead cell passes vacuously. The deeper unlink refused
#    at the seam, bitten in the run: the logout is loud, or the
#    cookie stays dead once the seam is lifted.
#    LIMITS, named: the .d2 alias name dangling or unjudgeable
#    beside an absent primary, and the project-runtime-root
#    callers that answer undef on a directory test, are not staged
#    here - the same classifier seat cells 32 and 33 ask for, at
#    doors this file does not separately drive.
#    Cells 31 to 36 measured at fbd4d5eb on this VM, twice
#    identical: 299 cells in all, the fifteen new verdicts red -
#    encode exit 40 at startup, the home password 302 through the
#    unjudgeable .git and the dangling layer and account with every
#    revoke exit 0, the reappeared target's session 200, the deeper
#    session served 200, the shadow created and its password
#    standing past a home-only removal, all four grammar runs exit
#    0, and the clean 302 logout beside a session live again at
#    200, the seam bitten - every new premise, witness and guard
#    green, 246 green and the same 38 socket cells skipped by
#    name. Where no symlink can be staged (Windows), the three new
#    blocks skip by name, 6, 10 and 9 cells; rotation in place,
#    the grammar and the deletion order run everywhere.
# 37. A dangling intermediate is not an absent record. Both
#    classifiers judge the final component only, and a dangling
#    ancestor makes the record under it ENOENT to stat and lstat
#    alike - absence by the letter. A dangling nearer users
#    directory never lets login fall through to the deeper old
#    password and a revoke beside one is loud, never exit 0; a
#    dangling nearer sessions directory fails closed, never the
#    deeper copy served, so a fix in one classifier alone reds by
#    name. The restored sessions prove what stood at risk.
# 38. The housekeeper sweep resurrects nothing. The expiry sweep
#    unlinks the expired governing copy alone, never asking what
#    stands inherited, so routine cleanup serves a live deeper
#    copy again silently. The cell 36 staging, only the expiry
#    moved, no route touching the cookie before the sweep (the
#    route's own expiry cleanup would destroy the staging), the
#    governing copy proven expired through the store's lookup, and
#    the housekeeper's own call over the same paths - the real
#    command around it cleans shared machine trees no hermetic
#    cell may touch. A sole expired session collected beside the
#    victim witnesses the sweep really ran, so a sweep that does
#    nothing does not pass; leaving the governing copy standing
#    and deleting every copy both do.
# 39. An unjudgeable home bricks no unrelated command. Tolerant
#    discovery skips a project layer it cannot judge and then
#    ensures the home root anyway, so a looped or dangling home
#    layer dies in that ensure at core startup and d2 encode is
#    bricked by a home it never reads. Both shapes, the cell 31
#    contract: encode answers as it did when healthy, auth beside
#    the same home still fails closed and loud.
#    LIMITS, named: the dangling intermediate is driven at the
#    users and sessions directories, one per classifier; a
#    dangling config, auth or state-key ancestor above them, and
#    rotation or --all beside a dangling intermediate, are the
#    same classifier seat at doors this file does not separately
#    drive, as the .d2 alias and project-runtime-root limits at
#    cell 36 stand. The sweep's dry-run count and a corrupt or
#    indeterminate deeper copy under an expired governing one are
#    not pinned; doctor and paths beside an unjudgeable home are
#    not pinned to succeed, as cell 31 rules.
#    Cells 37 to 39 measured at 8b11cc6e on this VM: 321 cells in
#    all, the six new verdicts red - the deeper old password 302
#    through the dangling users directory with the revoke exit 0,
#    the deeper session served 200 through the dangling sessions
#    directory, the swept session 200 again with the sweep
#    reporting 2 collected, and encode exit 17 at the home ensure
#    looped and dangling alike - every new premise, witness and
#    guard green, 277 green and the same 38 socket cells skipped
#    by name. Where no symlink can be staged (Windows), the two
#    new blocks skip by name, 9 and 8 cells; the housekeeper
#    sweep runs everywhere.
# 40. A non-core built-in beside an unjudgeable home. Cell 39
#    drove encode alone, a dashboard-core helper, and the core
#    asset is the one shipped helper carrying an executable bit,
#    so the un-bricking was proven at the one seat that could not
#    show the fault: a non-core built-in is handed its shipped
#    asset, the asset is not executable, the runnable test refuses
#    it and the switchboard answers the command typed as unknown.
#    d2 jq over stdin, the hermetic non-core built-in, the cell 39
#    contract: it answers as it did when healthy, auth beside the
#    same home still loud. The looped shape is not driven again -
#    the same unjudgeable judgement cell 39 drives in both shapes.
# 41. No project shadow in its place. That fall-through lets a
#    project cli/jq run in the built-in's place precisely while
#    the home cannot be judged. Healthy precedence is proven in
#    the premise, not assumed - the switchboard resolves a
#    built-in before any custom command, and a real executable
#    shadow, proven to print its marker itself, loses while the
#    home stands - so the dangling home must change nothing about
#    who runs.
# 42. The housekeeper loses no report after cleaning. It removes
#    stale state and temp files and rotates logs first and asks
#    the strict session roots last, unguarded, so beside a
#    dangling home the removals happen and the whole report dies
#    with the sweep. One honest disjunction: the cleanup that can
#    be done is done and the report stands naming the removal and
#    the unjudgeable-layer fault, or the run fails loud naming
#    that fault before it touches anything - never cleaned and
#    lost, never silent success. The temp directory itself is a
#    throwaway for the block, so no shared machine tree is
#    scanned; the healthy run witnesses a sole expired session
#    collected and a stale temp file named in the report, and the
#    expired victim governs a live deeper copy, so a sweep that
#    resurrects it reds on the guard.
# 43. A regular-file home bricks no unrelated command. Judged
#    perfectly well and usable as no layer, so not unjudgeable,
#    and the home fallback is ensured anyway and dies in the
#    mkdir - cell 39's brick with a clearer name. Encode answers
#    as it did when healthy, auth beside the same home still
#    loud. No symlink staged, so the block runs on every leg.
#    LIMITS, named: jq stands for the non-core built-ins, the
#    other names the same switchboard seat; doctor, paths and
#    ps1 beside an unjudgeable home are still not pinned to
#    succeed, as cell 31 rules, since they inspect the layers or
#    the machine; a regular-file home is driven at encode alone,
#    and the housekeeper's dry run, collector rotation and
#    state-root removal beside an unjudgeable layer are the same
#    report seat, not separately driven.
#    Cells 40 to 43 measured at 96e18b01 on this VM: 340 cells in
#    all, the four new verdicts red - jq exit 1 as an unknown
#    command beside the dangling home, the project shadow's
#    marker at exit 0 in its place, the housekeeper's report lost
#    with the stale temp file already removed and the expired
#    nearer copy standing, and encode exit 17 at the mkdir over a
#    regular-file home - every new premise, witness and guard
#    green, 298 green and the same 38 socket cells skipped by
#    name. Where no symlink can be staged (Windows), the two new
#    blocks skip by name, 8 and 6 cells; the regular-file home
#    runs everywhere.
# 44. An unjudgeable layer's state is never stale. Tolerant
#    discovery skips a project layer it cannot judge, its aged
#    state root is therefore no active root, and the stale test
#    asks one file test of the recorded runtime root - a loop, a
#    dangling name and a dead mount all not-a-directory - so the
#    whole root goes, sessions included, as routine cleanup.
#    Held, session standing, no routine removal naming it; an
#    equally aged root whose layer is truly absent collected in
#    the same run is the witness the cleanup ran. The looped
#    shape driven; unsearchable stages nothing as root here, a
#    metadata-absent aged root not separately driven.
# 45. A built-in is terminal on a healthy home too. A managed
#    helper stripped of its executable bit is current by
#    content, staging repairs nothing, the runnable test
#    refuses it and the switchboard falls to a project shadow or
#    an unknown command. Once canonical, it runs or dies loud,
#    never either; a custom command of no built-in name still
#    runs. User-owned, directory and fifo targets are the same
#    seat, not separately driven.
#    Cells 44 and 45 measured at dbc9b4ac on this VM: 351 cells
#    in all, the two new verdicts red - the looped project's
#    aged state root and its session removed as routine cleanup
#    in the same report that names the layer unjudgeable, the
#    truly stale control collected beside it, and the project
#    shadow's marker at exit 0 over a stripped managed helper on
#    a healthy home - every new premise, witness and guard
#    green, 311 green and the same 38 socket cells skipped by
#    name. Where no symlink can be staged the state-root block
#    skips 5; on Windows, which runs a shebang without an
#    executable bit, the terminality block skips 6.
# 46. No metadata is cannot-tell, never stale. An aged state
#    root with no runtime.json, a corrupt one, or one recording
#    no runtime root was stale unconditionally, sessions
#    included, even where the real layer could not be judged.
#    Held whole and named in the report for the operator, a
#    truly absent control collected in the same run. Runs on
#    every leg, no symlink staged.
# 47. A recorded root that is no absolute path is cannot-tell
#    too. The writer records an absolute layer path, only, but
#    metadata recording a bare name, blank space, a number or a
#    relative path was judged against whatever directory the
#    collector stood in, and a name absent there deleted the
#    whole aged root, sessions included, as routine cleanup.
#    Held whole and named, a truly absent absolute control
#    collected and a standing absolute layer kept in the same
#    run. Runs on every leg, no symlink staged.
# 48. A Windows root-relative recorded root is cannot-tell:
#    drive-less, judged against the collector drive, it deleted
#    the aged root whole. Held and named, shapes judged by
#    spelling alone, no absoluteness predicate borrowed. Skips
#    4 by name off Windows.
# 49. A fifo at the staged core hangs no command: auth answers
#    inside twenty seconds, running or loud, the runner killing
#    what outlives the bound. Skips 4 on Windows.
# 50. No housekeeper stage loses the report: a refused temp
#    unlink after a real state removal leaves the report
#    standing, ok false, removal and fault named. Rotation is
#    the same unguarded shape, not separately driven - a fix
#    guarding only the temp stage by name would slip it.
# 51. No extension sibling runs as the built-in: an unrunnable
#    helper name beside an executable jq.pl runs exact or dies
#    loud, a custom .pl still running by its bare name. Skips 5
#    on Windows.
# 52. No user-owned core answers as the built-in: an unmarked
#    regular file at the staged core name, preserved by staging
#    and judged by a file test alone, was execed as d2 auth
#    itself. The shipped core runs or the command dies loud
#    naming the core, the operator file standing untouched.
# 53. A corrupt config loses no whole housekeeper run: the
#    preflight loads the merged config before any stage, so one
#    unparseable config.json died with no cleanup, no report
#    and no session swept. The cleanup that needs no config
#    stands in the report at ok false with the fault named,
#    the expired session swept or that fault naming why not.
# 54. The same at the real CLI: the core loads config at
#    startup before the housekeeper branch, so d2 housekeeper
#    died whole. Report, cleanup and fault named, non-zero.
# 55. No unmarked executable helper answers as the built-in
#    with the managed core standing; operator file untouched.
# 56. A fifo session record hangs no housekeeper: bounded,
#    report at ok false naming it, expired collected. Skips 3
#    on Windows.
# 57. Serve spawns no unmarked staged core: the supervision
#    resolver preferred it where its text mentioned the command,
#    a comment sufficing. The real command builder is judged in
#    process, honestly - no server started to prove whose code
#    it is. Shipped core or loud, operator file untouched.
# 58. No housekeeper report prints a live session id: a fifo
#    shadowing a live deeper copy named the whole bearer id in
#    the report and collector log. Ok false, id nowhere. Skips
#    3 on Windows.
# 59. Invalid rotation loses no whole run at the real CLI: a
#    config loading whole with an unsupported rotation key died
#    before every stage. Report, cleanup, fault named.
# 60. A refused session unlink is never ok true: fault in
#    words, record standing, whole id nowhere.
# 61. An inherited RUNNING_HELPER spawns no unmarked core: the
#    SSL backend and menu worker builders, judged in process as
#    cell 57, name the shipped core or die loud whatever the
#    variable names. The darwin re-exec, same seat, not driven.
# 62. An invalid rotation value loses no whole run at the real
#    CLI, cell 59's contract; t/07's death pin amended with it.
# 63. A corrupt regular session record is never ok true: fault
#    in words, record standing, expired collected, id nowhere.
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
# 64-66. The Windows tail pinned as behaviour, not as files
# standing there: the hold retry over countdown plans in
# process (EACCES twice then landing at the rotation rename,
# the logout and removal unlinks; EPERM and EBUSY; ENOENT and
# ENOSPC exactly once; a permanent EACCES at nineteen attempts
# with its errno in words, the old record standing and no
# staging leftover; POSIX retrying nothing; and a record
# deleted by another process between EACCES and the retry,
# judged honestly - a dead session is a clean logout, never a
# 500), a real child holding account and session records
# against storage itself on Windows, released by the first
# refusal so no clock is raced, and the staged Windows wrapper
# by marker, version and invocation by name, a directory and a
# dangling name keeping the bypass. The bounded runner dies on
# a launch failure, so no cell judges a command that never ran.
#
# 67. Hugo L1, the legacy login race: the derivation seam runs
# the real PBKDF2 whole, spawns the real rotation, removal or
# revocation command into the window behind it, and only then
# answers - so a stale rename reds, a re-read refusal passes,
# and a per-account lock serialises without deadlocking the
# pin. The child carries a progress witness noting entry to
# the account operation itself: startup is waited out
# generously, never reached dies inconclusive, and only a
# child held past thirty seconds FROM that marker reads as
# locked, so no slow leg passes vacuously. The epoch backfill
# seat too, raced by a rotation as well as a removal.
#
# 68. CodeRabbit: a transient first session read at logout,
# fallback readable, never clean beside a live session; the
# readable mismatch guard beside it. Cell 25 likewise: --all
# beside an unjudgeable layer still cuts reachable accounts.
#
# 69. The account lock at a broken home end: the home auth
#    directory itself looped, --all still cuts the reachable
#    project account, judged after the restore, and stays loud
#    over the home account behind it.
# 70. No shipped asset beside an unmanaged staged helper, at
#    the public helper_content seat in a fake install tree:
#    the death names the helper, never an empty path, and the
#    operator body is never the asset.
# 71. Concurrent rotations serialised: the first held between
#    its copies by a rename seam, the second witnessed into
#    the operation and held out whole, one uniform record in
#    both layers at the end under the second password alone.
#
# 72. CodeRabbit major, PR 581: a home auth directory readable
#    but unable to create the account lock bricks no
#    project-only account. The exact home lock open refused,
#    rotation and removal of a project-only account succeed,
#    the old session cut and no home shadow created; layered,
#    the same refusal buys no silent project-only operation -
#    loud in words, or whole, the older home copy never live
#    again. Degraded-lock serialisation is a named limit:
#    cell 71 races the healthy lock, these cells race nothing.
# 73. CodeRabbit major, PR 581: a symlinked config overlay.
#    Strict dies, the tolerant scan dies on the same validator,
#    and the core loads config at startup, so --all at the
#    real CLI cut nobody. Pinned as outcome: loud and non-zero
#    naming the overlay, the healthy project and home sessions
#    really cut, the link never followed, a named revoke still
#    failing closed. The Access qualification of a faulty
#    overlay dying before anything is attempted is superseded
#    here and owed a correction with the fix.
# 74. The same comment: an unjudgeable inner .git adopts no
#    outer project. The tolerant climb must not let --all
#    mutate an account outside the healthy chain - loud, the
#    outer record byte for byte, its session live after.
#
# 75. No home auth directory at all and none can be made
#    (Ryan, 18 Dec 2026): project-only rotation and removal
#    degrade loudly named, never die in the ensure.
# 76. A legacy upgrade refused stale refuses the login whole.
# 77. The logout fallback preserves a live bound record alone.
# 78. The modern seat cell 76 named and never pinned: a
#    PBKDF2 record already carrying its epoch takes no login
#    write, so nothing re-reads it after the derivation. A
#    rotation, revocation or removal in that window must
#    refuse or serialise the login, never a 302 born dead.
# 79. A shape-valid but out-of-range expiry, which the
#    timestamp parser croaks over, on every seat that judges
#    expiry: the request, logout, the housekeeper sweep and
#    the operator listing - fail closed, dead or loud, never
#    an unhandled death and never the healthy records with it.
# 80. The presented id governs, never the id written inside
#    the record: an expired record naming another session
#    deletes no victim, a live one logs out dead or loud with
#    the victim standing, and a refused deletion of an
#    expired record at its own address is loud.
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
our ( %FAIL_UNLINK_573, %FAIL_RENAME_573, %FAIL_OPEN_573, %FAIL_MKDIR_573, %SEAM_BIT_573,
    %WITNESS_RENAME_573, %RENAME_OPEN_573, %PLAN_UNLINK_573,
    %PLAN_RENAME_573, %PLAN_OPEN_573, %ATTEMPT_573, %FIRST_ERRNO_573, %REFUSAL_HOOK_573 );

BEGIN {
    # The hold-retry plans (cell 64): one exact path carries a
    # countdown of errnos, one refused attempt each, and the
    # attempt after the plan runs out is the real operation - so
    # a loop that never retries dies, a loop that retries a
    # non-hold errno lands where it should have died, and both
    # red. A plan step may be a hash carrying an errno and a
    # before action, which is how a concurrent deletion is
    # staged honestly: the record really goes, then storage
    # answers ENOENT, never ENOENT beside a standing record a
    # correct recheck would rightly refuse. An empty plan counts
    # and judges the real operation alone (the Windows hold,
    # cell 65), its first errno kept and a one-shot refusal hook
    # run with that errno restored after it, so the holder child
    # can be released by the very refusal under judgement.
    my $planned_573 = sub {
        my ( $plan, $path ) = @_;
        $ATTEMPT_573{$path}++;
        return undef if !@{$plan};
        my $step = shift @{$plan};
        if ( ref $step eq 'HASH' ) {
            $step->{before}->() if $step->{before};
            $! = $step->{errno};
        }
        else {
            $! = $step;
        }
        $FIRST_ERRNO_573{$path} = $! + 0 if !exists $FIRST_ERRNO_573{$path};
        return 0;
    };
    my $note_refusal_573 = sub {
        my ($path) = @_;
        my $errno = $! + 0;
        $FIRST_ERRNO_573{$path} = $errno if !exists $FIRST_ERRNO_573{$path};
        if ( my $hook = delete $REFUSAL_HOOK_573{$path} ) {
            $hook->();
        }
        $! = $errno;
        return;
    };
    *CORE::GLOBAL::unlink = sub (@) {
        if ( @_ == 1 && exists $PLAN_UNLINK_573{ $_[0] } ) {
            my $planned = $planned_573->( $PLAN_UNLINK_573{ $_[0] }, $_[0] );
            return $planned if defined $planned;
            my $done = CORE::unlink(@_);
            $note_refusal_573->( $_[0] ) if !$done;
            return $done;
        }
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
        if ( exists $PLAN_RENAME_573{ $_[1] } ) {
            my $planned = $planned_573->( $PLAN_RENAME_573{ $_[1] }, $_[1] );
            return $planned if defined $planned;
            my $done = CORE::rename( $_[0], $_[1] );
            $note_refusal_573->( $_[1] ) if !$done;
            return $done;
        }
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
        if ( @_ >= 3 && defined $_[2] && !ref $_[2] && exists $PLAN_OPEN_573{ $_[2] } ) {
            my $planned = $planned_573->( $PLAN_OPEN_573{ $_[2] }, $_[2] );
            if ( defined $planned ) { $SEAM_BIT_573{ $_[2] }++; return $planned }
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
    # The uncreatable-directory seam (cell 75): one exact path
    # refuses mkdir with EACCES, the read-only home whose auth
    # directory never stood. Permission bits refuse no root leg.
    *CORE::GLOBAL::mkdir = sub (_;$) {
        if ( defined $_[0] && $FAIL_MKDIR_573{ $_[0] } ) {
            $SEAM_BIT_573{ $_[0] }++;
            $! = 13;
            return 0;
        }
        return @_ > 1 ? CORE::mkdir( $_[0], $_[1] ) : CORE::mkdir( $_[0] );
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
use Cwd ();
use Digest::SHA qw(sha256_hex);
use File::Basename qw(basename dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir tempfile);
use FindBin qw($Bin);
use IO::Socket::INET ();
use JSON::PP ();
use POSIX qw(strftime);
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, '..', 'lib' );
use lib File::Spec->catdir( $Bin, 'lib' );

use Developer::Dashboard::ActionRunner;
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Platform qw(is_runnable_file);
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Local::WebSocketProbe;

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $JSON = JSON::PP->new->allow_nonref->canonical;

# Child processes this file causes - the saved Ajax handler
# and the real d2 - must load this checkout, however the file
# itself was invoked. The checkout lib goes first, the built
# arch directory beside it for the compiled part.
{
    my @front = (
        File::Spec->catdir( $REPO, 'lib' ),
        File::Spec->catdir( $REPO, 'blib', 'lib' ),
        File::Spec->catdir( $REPO, 'blib', 'arch' ),
    );
    $ENV{PERL5LIB} = join( $Config::Config{path_sep},
        @front, defined $ENV{PERL5LIB} && $ENV{PERL5LIB} ne '' ? $ENV{PERL5LIB} : () );
}

$SIG{PIPE} = 'IGNORE';

my $HELPER_HOST = 'helper.example:7890';
my $REMOTE      = '203.0.113.5';
my $WS_BOUND    = 10;

# wfile($path, $content)
# Writes one fixture file, creating parent directories.
# Input: absolute file path, content string.
# Output: none; dies when the file cannot be written.
sub wfile {
    my ( $path, $content ) = @_;
    make_path( dirname($path) );
    # Raw: a fixture is the exact bytes named. Text mode on
    # Windows landed CRLF, so every raw read-back byte equality
    # (operator files untouched, cells 43, 52, 55, 57, 61)
    # failed where nothing had touched the file - build 1195.
    open my $fh, '>:raw', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return;
}

# A require seam proved package-true before a race leans on it
# (proof 1230): a child under the seam requires a module that
# requires a package-less constants file, the Win32API::File
# and cFile.pc shape whole, and then asks File::Spec for
# case_tolerant - on Windows that is the real Win32API::File
# load that died, on every other leg the fixture alone still
# reds a seam that steals the caller package. Answers whether
# the constants landed in their own package, with the child
# output for the diagnostic.
sub require_seam_package_true_573 {
    my ( $dir, $module ) = @_;
    wfile( File::Spec->catfile( $dir, 'Fake573', 'Api.pm' ), <<'API' );
package Fake573::Api;
use strict;
use warnings;
if ( !defined &GENERIC_READ ) { require "Fake573/cFile.pc" }
sub AUTOLOAD { die "Can't locate method $Fake573::Api::AUTOLOAD via package Fake573::Api" }
1;
API
    wfile( File::Spec->catfile( $dir, 'Fake573', 'cFile.pc' ), <<'PC' );
sub GENERIC_READ () { 1 }
sub FS_CASE_SENSITIVE () { 2 }
1;
PC
    my $script = File::Spec->catfile( $dir, 'seam-probe-573.pl' );
    wfile( $script, <<'PROBE' );
use strict;
use warnings;
require Fake573::Api;
require File::Spec;
print 'FS=' . Fake573::Api::FS_CASE_SENSITIVE()
  . ' GENERIC=' . Fake573::Api::GENERIC_READ()
  . ' CASE=' . File::Spec->case_tolerant . "\n";
PROBE
    my ( $out, $err, $status );
    {
        local $ENV{PERL5LIB};
        local $ENV{PERL5OPT};
        delete $ENV{PERL5LIB};
        delete $ENV{PERL5OPT};
        ( $out, $err, $status ) = capture { system $^X, "-I$dir", "-M$module", $script };
    }
    my $answer = ( $out // '' ) . ( $err // '' );
    return ( $status == 0 && $answer =~ /^FS=2 GENERIC=1 CASE=[01]\r?$/m, "status $status, answer: $answer" );
}

# answer_body($out)
# One command answer without its trailing line ending. A staged
# wrapper and the shipped fallback can end the same answer CRLF
# against LF on Windows (build 1195, cells 39 and 43), which
# moves a length by one while the answer itself stands. Only
# the trailing ending goes; every other byte is still judged.
sub answer_body {
    my ($out) = @_;
    $out = '' if !defined $out;
    $out =~ s/\r?\n\z//;
    return $out;
}

# Every runtime this file builds, kept so its filesystem
# watchers can be released before a directory rename (see
# release_runtime_watchers). Strong references on purpose: a
# dropped app whose config watcher nobody closed leaks its
# native handles for the life of the process, and a weak
# registry would lose the only name that can still close them.
my @RUNTIMES;

# build_runtime($home, $paths, $config)
# Builds the web app and its registries around one home, and
# anchors HOME and the working directory there, because the
# layer stack resolves from both.
# Input: home path, optional path registry and config.
# Output: runtime hash reference.
sub build_runtime {
    my ( $home, $paths, $config ) = @_;
    $ENV{HOME} = $home;
    chdir_to( $home );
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
    push @RUNTIMES, $rt;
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
    # Bounded through the same runner as stdin commands: an
    # unbounded capture hangs a whole leg in silence.
    return run_d2_stdin( '', @args );
}

# chdir_to($dir)
# The one working-directory move this file makes. A plain
# chdir leaves $ENV{PWD} naming the directory just left, and
# the path registry reads PWD as a candidate for the working
# directory (verifying it, but the verification is the
# product's seat, not this file's staging): a shell keeps PWD
# true across a cd, so this file must not stage a stale one
# and then judge discovery over it. PWD is deleted rather
# than rewritten, so the physical directory is the only
# answer available - on Windows Cwd::getcwd writes PWD back
# itself, which is why every move, not only the first, goes
# through here. Dies when the directory cannot be entered.
# Input: directory path. Output: none.
sub chdir_to {
    my ($dir) = @_;
    chdir $dir or die "Unable to chdir to $dir: $!";
    delete $ENV{PWD};
    return;
}

# Scalar tempdir(CLEANUP => 1) removes its directories at END,
# not at scope exit, and Windows cannot remove the process
# working directory or an ancestor of it. The last block here
# stands in a temporary home, so stand back in the checkout
# before that cleanup runs: END blocks run newest first, and
# this one is registered after File::Temp was loaded.
END { release_runtime_watchers(); chdir $REPO if defined $REPO && -d $REPO }

# release_runtime_watchers()
# Closes every filesystem watcher every runtime this file
# built may be holding: the app config snapshot and saved-nav
# watchers, its skill dispatcher's nav watcher, and the
# indicator sync watcher. A watcher is a cache hint alone -
# closed, its handle and signature are gone, so no cache can
# answer from it and the next request reconfigures it over
# the directories as they then stand - so releasing them
# weakens no pin. It is owed because the config watcher
# watches the runtime roots themselves: on Windows that
# handle refuses the rename of a layer this file stages
# aside, and the app teardown closes the saved-nav watcher
# alone. Called before every directory rename and at END,
# before the temporary directories are removed.
# Input: none. Output: none; a close failure dies in words.
sub release_runtime_watchers {
    for my $rt (@RUNTIMES) {
        my $app = $rt->{app} || {};
        my @watchers = (
            $app->{_config_snapshot_watcher},
            $app->{_saved_nav_items_watcher},
            ( $app->{_skill_dispatcher} ? $app->{_skill_dispatcher}{_skill_nav_pages_watcher} : undef ),
            ( $rt->{indicators} ? $rt->{indicators}{_indicator_sync_watcher} : undef ),
        );
        for my $watcher (@watchers) {
            next if !ref($watcher) || !$watcher->can('close');
            $watcher->close
              or die 'Unable to release a runtime filesystem watcher: '
              . ( $watcher->can('last_error') && $watcher->last_error ? $watcher->last_error : 'unknown' );
        }
    }
    return;
}

# rename_dir_outside($from, $to, $back_to, $what)
# The one directory rename this file stages with. Build 1173
# died at cell 25 on Windows renaming the project layer
# aside: the premise before it was green, and the working
# directory stood in the project, not inside the layer - so
# the holder was no cwd of this process inside the target.
# The holder is in this fixture, proven by dumping the
# watchers at that seat: the login and ordinary requests
# before it make the in-process app configure its config
# snapshot watcher over the runtime roots, the project layer
# and its config directory included by name. On Linux that is
# one inotify descriptor and a rename walks straight past it;
# on Windows it is a FindFirstChangeNotificationW handle per
# directory, and a directory so held is refused a rename
# whole, for as long as the app lives - which is why the
# twenty second retry below could never clear it and the run
# truncated at 187. No child process stood, no other handle
# under the home was open, and the cwd stood in the project,
# never the target. The watchers are therefore released
# first, every time; the retry stays for a transient holder
# nobody here owns, a scanner reading what a command wrote. The
# staging therefore stands outside every throwaway tree (the
# checkout), retries a refusal of that class alone - EACCES,
# EPERM or EBUSY - for a bounded twenty seconds, and stands
# back in the directory the caller names, spelled as the
# caller spelled it, so discovery judges the same paths it
# judged before. No other error is retried, a hold that
# outlives the bound still dies loud with its errno and
# attempt count, and every premise after the rename is
# asserted exactly as before: this waits out a lock, it
# weakens no pin. Every populated-directory set-aside and
# restore in this file goes through here, not cell 25 alone,
# so the next proof cannot die the same death one cell on.
# Input: source directory, destination, directory to stand
# in after, words naming the move for the death.
# Output: true, or dies.
sub rename_dir_outside {
    my ( $from, $to, $back_to, $what ) = @_;
    require Errno;
    release_runtime_watchers();
    chdir_to( $REPO );
    my $deadline = Time::HiRes::time() + 20;
    my $attempts = 0;
    my ( $done, $error, $errno );
    while (1) {
        $attempts++;
        $done = CORE::rename( $from, $to );
        last if $done;
        ( $error, $errno ) = ( "$!", $! + 0 );
        last if $errno != Errno::EACCES() && $errno != Errno::EPERM()
          && $errno != Errno::EBUSY();
        last if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep(0.25);
    }
    die "Unable to $what: $error (errno $errno, $attempts attempts, $from to $to)"
      if !$done;
    # A hold waited out is evidence, never silence: a leaked
    # product handle holding a layer for seconds must not read
    # the same in a green leg as a scanner that let go at once.
    diag("staging rename needed $attempts attempts to $what ($from to $to)")
      if $attempts > 1;
    chdir_to( $back_to ) if defined $back_to;
    return 1;
}

# run_d2_bounded($capture, @args)
# The real d2 command under a twenty second bound, for the
# fifo cells whose defect is a command that blocks for ever:
# the timeout is a verdict, never a stuck suite. Launched
# over IPC::Open3, the launch this file already uses for its
# stdin commands, never a direct Perl process split of its
# own (t/246 bans that in lib and t alike). The child's
# stdout and stderr are duped straight onto the capture file
# handle - the '>&' . fileno form, so no pipe stands between
# the child and the file and no volume of output can block it
# while this process only polls - and its stdin is closed at
# once, so nothing can wait on a terminal either. A command
# that outlives the bound is killed and reaped inside a
# further bound. A launch that fails DIES, here and in words:
# answering 127 with the error as output let a runner that
# never launched d2 at all satisfy cell 49's dying-loud arm
# exactly - not timed out, non-zero, a letter in the output,
# never unknown - and cell 56 red only a runner broken for
# good, never a transient launch failure in 49 alone. No
# caller may judge a command that never ran, so the failure
# is the suite's, loud, before any verdict. A waitpid that
# answers -1 is not a child still running (EINTR alone is
# retried), and a signal death is never exit 0: it answers
# 128 plus the signal, the shell spelling.
# Input: capture file path, command arguments.
# Output: list of ( combined output, exit code, timed out ).
sub run_d2_bounded {
    my ( $capture, @args ) = @_;
    return _run_d2_bounded_stdin( $capture, undef, 20, @args );
}
sub _run_d2_bounded_stdin {
    my ( $capture, $stdin, $bound, @args ) = @_;
    require Errno;
    require IPC::Open3;
    open my $capture_fh, '>', $capture
      or die "Unable to open the capture file $capture: $!";
    # No pipes at all: stdin is a regular file too. Cell 31's
    # Windows hang was the file's first Open3 pipe chain -
    # encode slurps stdin to EOF in a grandchild bin/d2 spawns
    # with system, after fresh-home staging spawns icacls with
    # both pipes open - and Windows Open3 handle handling is
    # already on record in this codebase as untrustworthy
    # (SkillDispatcher R211). A regular file gives EOF by
    # construction, whatever the chain does with handles.
    my ( $stdin_fh, $stdin_path ) = tempfile( 'd2-573-in-XXXXXX', TMPDIR => 1, UNLINK => 0 );
    binmode $stdin_fh;
    print {$stdin_fh} ( $stdin // '' );
    close $stdin_fh;
    open my $stdin_read, '<', $stdin_path or die "Unable to open the stdin file $stdin_path: $!";
    my $in       = '<&' . fileno($stdin_read);
    my $out_spec = '>&' . fileno($capture_fh);
    my $pid      = eval {
        IPC::Open3::open3( $in, $out_spec, undef, $^X,
            '-I' . File::Spec->catdir( $REPO, 'lib' ),
            File::Spec->catfile( $REPO, 'bin', 'd2' ), @args );
    };
    if ( !$pid ) {
        my $error = $@ || 'no process was launched';
        close $capture_fh;
        die "Unable to launch the bounded d2 command (@args), so no cell may judge it: $error";
    }
    my ( $status, $timed_out ) = ( undef, 0 );
    my $reap = sub {
        my ($until) = @_;
        while (1) {
            my $done = waitpid( $pid, POSIX::WNOHANG() );
            return $? if $done == $pid;
            if ( $done == -1 ) {
                next if $! + 0 == Errno::EINTR();
                die "Unable to wait for the bounded d2 command (@args), pid $pid: $!";
            }
            return undef if Time::HiRes::time() >= $until;
            Time::HiRes::sleep(0.05);
        }
    };
    $status = $reap->( Time::HiRes::time() + $bound );
    if ( !defined $status ) {
        $timed_out = 1;
        kill 'KILL', $pid;
        $status = $reap->( Time::HiRes::time() + 5 );
        die "The bounded d2 command (@args), pid $pid, was killed at its bound and still would not reap"
          if !defined $status;
    }
    close $capture_fh;
    close $stdin_read;
    CORE::unlink($stdin_path);
    my $out = '';
    if ( open my $fh, '<:raw', $capture ) {
        $out = do { local $/; scalar <$fh> } // '';
        close $fh;
    }
    my $exit = ( $status & 127 ) ? 128 + ( $status & 127 ) : $status >> 8;
    return ( $out, $exit, $timed_out );
}

# run_d2_stdin($stdin, @args)
# Every stdin command in this file, bounded. The first Windows
# proof past cell 25 hung after TAP 218, in cell 31's healthy
# encode: that runner slurped an Open3 stdout pipe to EOF with
# no bound, so any process the command leaves standing with
# the pipe inherited - or the command itself blocking - hangs
# the suite for ever and prints nothing. Output therefore
# goes straight to a capture file and this process polls the
# child itself, never EOF: a grandchild holding a handle
# cannot stall it, and a child outliving sixty seconds is
# killed, named in a diag, and answered as a failure the
# calling cell reds on, never a stuck leg.
sub run_d2_stdin {
    my ( $stdin, @args ) = @_;
    my ( $fh, $capture ) = tempfile( 'd2-573-stdin-XXXXXX', TMPDIR => 1, UNLINK => 0 );
    close $fh;
    my ( $out, $exit, $timed_out ) = _run_d2_bounded_stdin( $capture, $stdin, 60, @args );
    CORE::unlink($capture);
    if ($timed_out) {
        diag("stdin command (@args) timed out at sixty seconds and was killed; output so far: $out");
        return ( $out, -1 );
    }
    return ( $out, $exit );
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

    my ( $add_out, $add_exit ) = $run_d2->( 'auth', 'add-user', 'cli_one', 'cli-one-pass-123' );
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
    chdir_to( $proj );
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    $rt = build_runtime( $home, $paths );
    chdir_to( $proj );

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

    # Rotation over an inherited account and an inherited
    # session. AMENDED (cell 34, ruled in place only): this
    # premise used to assert the rotation landed a record in
    # the write root - the shadow cell 34 now forbids - so it
    # asserts only that the inherited account still stands;
    # where the rotation may write is cell 34's verdict.
    $rt->{auth}->add_user( username => 'lay_old', password => 'lay-old-new-4567', role => 'helper' );
    ok( -f File::Spec->catfile( $user_roots[-1], 'lay_old.json' ),
        'premise: the inherited account still stands after the rotation' );
    is( ordinary( $rt, $old_cookie ), 401,
        '(11) a project-context rotation cuts the inherited-layer session of an inherited account' );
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
    chdir_to( $REPO );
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
    chdir_to( $proj );
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    $rt = build_runtime( $home, $paths );
    chdir_to( $proj );
    my @user_roots = $paths->users_roots;
    my $inherited_user = File::Spec->catfile( $user_roots[-1], 'ord_victim.json' );
    ok( @user_roots == 2 && -f $inherited_user
          && !-e File::Spec->catfile( $user_roots[0], 'ord_victim.json' )
          && ordinary( $rt, $victim_cookie ) == 200,
        'premise: the home session is live under the project layer, account inherited only' );

    $rt->{auth}->add_user( username => 'ord_victim', password => 'ord-new-pass-456', role => 'helper' );
    # AMENDED (cell 34): no write-root record is asserted here
    # either - the rotation cutting the session is the premise
    # this cell needs, in place or not.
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
    chdir_to( $REPO );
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
        chdir_to( $proj );
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $rt = build_runtime( $home, $paths );
        chdir_to( $proj );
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
    $proj_rt->{auth}->add_user(
        username => 'vis_project_only', password => 'vis-project-only-123', role => 'helper' );
    my ( $project_login, $project_cookie ) = login(
        $proj_rt, 'vis_project_only', 'vis-project-only-123' );
    @user_roots = $proj_rt->{paths}->users_roots;
    ok( $project_login == 302
          && -f File::Spec->catfile( $user_roots[0], 'vis_project_only.json' )
          && !-e File::Spec->catfile( $user_roots[-1], 'vis_project_only.json' )
          && ordinary( $proj_rt, $project_cookie ) == 200,
        'premise: the project-only helper and session stand in the project root, with no home account copy' );
    my ( $all_out, $all_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
    ok( $all_exit == 0, 'premise: the project --all revoke succeeded' )
      or diag("exit $all_exit: $all_out");
    is( ordinary( $proj_rt, $project_cookie ), 401,
        '(14) project-context --all cuts the project-only session too' );
    $home_rt = build_runtime($home);
    is( ordinary( $home_rt, $all_cookie ), 401,
        '(14) a project-context --all cuts the inherited session at home too' );
    my ( $fresh, $fresh_cookie ) = login( $home_rt, 'vis_rev', 'vis-rev-pass-123' );
    ok( $fresh == 302 && ordinary( $home_rt, $fresh_cookie ) == 200,
        '(14) guard: the account and password stand at home, a fresh login works' );
    chdir_to( $REPO );
}
{
    # CodeRabbit, PR 581: revocation must rewrite every visible account
    # copy, not only the first one selected by lookup order. Keep one
    # session issued by each layer so either skipped copy is observable.
    my $home = tempdir( CLEANUP => 1 );
    my $home_paths = Developer::Dashboard::PathRegistry->new( home => $home, cwd => $home );
    my $home_rt = build_runtime( $home, $home_paths );
    $home_rt->{auth}->add_user(
        username => 'layer_revoke', password => 'layer-revoke-pass-123', role => 'helper' );
    my $project = File::Spec->catdir( $home, 'layer-revoke-project' );
    make_path( File::Spec->catdir( $project, '.developer-dashboard' ) );
    $ENV{HOME} = $home;
    chdir_to($project);
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home, cwd => $project );
    my $project_rt = build_runtime( $home, $paths );
    chdir_to($project);
    my @roots = $paths->users_roots;
    make_path( $roots[0] );
    my $project_record = File::Spec->catfile( $roots[0], 'layer_revoke.json' );
    wfile( $project_record, $JSON->encode( $home_rt->{auth}->get_user('layer_revoke') ) );
    my ( $home_login, $home_cookie ) = login(
        $home_rt, 'layer_revoke', 'layer-revoke-pass-123' );
    my ( $project_login, $project_cookie ) = login(
        $project_rt, 'layer_revoke', 'layer-revoke-pass-123' );
    ok( @roots == 2 && $home_login == 302 && $project_login == 302
          && ordinary( $home_rt, $home_cookie ) == 200
          && ordinary( $project_rt, $project_cookie ) == 200,
        'premise: project and home account copies each issue a live session' );
    my ( $out, $exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'layer_revoke' );
    ok( $exit == 0, 'layered revoke completes for both standing account copies' )
      or diag("exit $exit, output: $out");
    is( ordinary( $home_rt, $home_cookie ), 401,
        '(14) project revoke cuts the session issued by the home account copy' );
    is( ordinary( $project_rt, $project_cookie ), 401,
        '(14) project revoke cuts the session issued by the project account copy' );
    my $project_epoch = $project_rt->{auth}->get_user('layer_revoke')->{session_epoch};
    my $home_epoch = $home_rt->{auth}->get_user('layer_revoke')->{session_epoch};
    ok( $project_epoch && $home_epoch && $project_epoch ne $home_epoch,
        '(14) both account copies stand with independent post-revoke epochs' );
    chdir_to($REPO);
}
{
    # --- (15) Logout over an unreadable record ------------------
    # The cell 10 disjunction, one seat earlier: the record
    # cannot even be opened. Fail closed for authorisation,
    # but logout must be loud, or the cookie dead once the
    # record is readable again - never a clean 302 beside a
    # session that works again. Delete-by-id and rethrowing
    # the storage error each pass one half; the pin prescribes
    # neither.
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
        ( $lo_code, $lo_body ) = request( $rt, path => '/logout', cookie => $victim_cookie );
        1;
    };
    my $lo_crash = $@ || '';
    my $bit_in_run = $SEAM_BIT_573{$victim_file} > $bits_before;
    delete $FAIL_OPEN_573{$victim_file};
    my ( $after_code, $after_crash ) = ordinary_or_crash( $rt, $victim_cookie );
    my $loud = $bit_in_run && ( !$lo_ok
      || $lo_code >= 500
      || ( $lo_code != 302 && $lo_body =~ /fail|unable|error|could not/i ) );
    ok( $after_code == 401 || $loud,
        '(15) logout over an unreadable record is loud, or the cookie is dead once readable again' )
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
        chdir_to( $proj );
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $rt = build_runtime( $home, $paths );
        chdir_to( $proj );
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
    chdir_to( $REPO );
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
# Raw, never text (proof 1237, Windows): a text-mode
# newline lands CRLF there, and a raw reader judging
# the marker by an anchored line can never match it.
sub _note {
    my ($what) = @_;
    my $log = $ENV{DD573_SEAM_LOG} or return;
    if ( open my $fh, '>>:raw', $log ) { print {$fh} "$what\n"; close $fh }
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
}
1;
SEAM

    # seamed($rename, $unlink, $code) - runs code with the seam
    # loaded into every child perl, refusing the named fragments.
    # Any standing PERL5OPT (a coverage switch, say) is kept.
    my $seamed = sub {
        my ( $rename, $unlink, $code ) = @_;
        local $ENV{PERL5LIB} = join( $Config::Config{path_sep}, $seam_dir, $ENV{PERL5LIB} );
        local $ENV{PERL5OPT} = join( ' ',
            grep { defined $_ && $_ ne '' } ( $ENV{PERL5OPT}, '-MFailStore573' ) );
        local $ENV{DD573_SEAM_LOG}    = $seam_log;
        local $ENV{DD573_FAIL_RENAME} = $rename;
        local $ENV{DD573_FAIL_UNLINK} = $unlink;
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
            sub { run_d2_cmd( 'auth', 'add-user', 'sf_cli_probe_new', 'sf-cli-probe-456' ) } );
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
            sub { run_d2_cmd( 'auth', 'add-user', 'sf_bump_bad', 'sf-bump-probe-456' ) } );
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
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'root_cut', password => 'root-cut-1234567', role => 'helper' );
        my ( undef, $cut_cookie ) = login( $home_rt, 'root_cut', 'root-cut-1234567' );

        my $proj = File::Spec->catdir( $home, 'proj573' );
        make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
        $ENV{HOME} = $home;
        chdir_to( $proj );
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $rt = build_runtime( $home, $paths );
        chdir_to( $proj );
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
        chdir_to( $REPO );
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
    # Ruth's pin check: every symlink block hung on the loop probe,
    # so a machine that stages a dangling name perfectly well but
    # no loop skipped the dangling cells too, under a name that was
    # not their fault. Two probes, each block gated on the shape it
    # really stages: loops for the cannot-tell blocks, a dangling
    # name (standing to lstat, ENOENT to stat) for the dangling ones.
    my $symlinks_work = do {
        my $probe_dir = tempdir( CLEANUP => 1 );
        my $probe     = File::Spec->catfile( $probe_dir, 'dangling573' );
        my $made = eval { symlink File::Spec->catfile( $probe_dir, 'no-such-573' ), $probe };
        my @stat = $made ? stat $probe : ();
        my $errno = $! + 0;
        $made && !@stat && $errno == Errno::ENOENT() && lstat $probe ? 1 : 0;
    };
    my $layer_over = sub {
        my ( $home, $proj_name ) = @_;
        my $proj = File::Spec->catdir( $home, $proj_name );
        make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
        $ENV{HOME} = $home;
        chdir_to( $proj );
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $rt = build_runtime( $home, $paths );
        chdir_to( $proj );
        return $rt;
    };

    # --- (19) An indeterminate nearer copy governs ----------------
    # RESTAGED (cell 34, rotation in place only): the two copies
    # now diverge honestly as cell 25 stages them - the project
    # account created while it stood alone, the home one in a
    # home context - since a rotation may no longer create the
    # nearer copy this cell loops. The nearer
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
        chdir_to( $REPO );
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
        # RESTAGED (cell 34) as cell 19 was: project copies
        # created alone, home copies in a home context, never a
        # rotation shadow.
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
        chdir_to( $REPO );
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
        rename_dir_outside( $user_roots[0], $aside, File::Spec->catdir( $home, 'proj573root' ), 'set the root aside' );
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
        rename_dir_outside( $aside, $user_roots[0], File::Spec->catdir( $home, 'proj573root' ), 'restore the root' );
        is( ordinary( $rt, $hidden_cookie ), 200,
            '(21) guard: the hidden session was really behind that root - restored, it stands, which is why the loudness was owed' );
        chdir_to( $REPO );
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
        chdir_to( $REPO );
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
        chdir_to( $REPO );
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
        chdir_to( $REPO );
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
  SKIP: {
        skip 'no symlink loop can be staged here, so no cannot-tell path - the undiscovered layer cells', 7
          if !$loops_work;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = $layer_over->( $home, 'proj573disc' );
        $rt->{auth}->add_user( username => 'disc_user', password => 'disc-proj-pass-12', role => 'helper' );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'disc_user', password => 'disc-home-pass-12', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'disc_home_only', password => 'disc-only-pass-12', role => 'helper' );
        my ( undef, $only_cookie ) = login( $home_rt, 'disc_home_only', 'disc-only-pass-12' );
        $rt = $layer_over->( $home, 'proj573disc' );
        my ( $proj_code, $proj_cookie ) = login( $rt, 'disc_user', 'disc-proj-pass-12' );
        my ($home_login) = login( $rt, 'disc_user', 'disc-home-pass-12' );
        my @user_roots = $rt->{paths}->users_roots;
        run_d2_cmd( 'auth', 'list-users' );
        my $proj_route = ordinary( $rt, $proj_cookie );
        # Read PWD before any getcwd in the diag below: on
        # Windows Cwd::getcwd rewrites PWD with the physical
        # directory, which would hide the very spelling a
        # failure here needs named.
        my $pwd_standing = $ENV{PWD} // 'unset';
        ok( @user_roots == 2
              && -f File::Spec->catfile( $user_roots[0],  'disc_user.json' )
              && -f File::Spec->catfile( $user_roots[-1], 'disc_user.json' )
              && $proj_code == 302 && $proj_route == 200
              && ordinary( $rt, $only_cookie ) == 200
              && $home_login == 401,
            'premise: the discovered project layer is seen when healthy - its copy governs, the deeper password refused, its session live' )
          or diag( "home $home, cwd " . ( Cwd::getcwd() // 'undef' )
              . ", PWD $pwd_standing"
              . ", users: @user_roots"
              . ', nearer record '
              . ( @user_roots && -f File::Spec->catfile( $user_roots[0], 'disc_user.json' ) ? 1 : 0 )
              . ', deeper record '
              . ( @user_roots && -f File::Spec->catfile( $user_roots[-1], 'disc_user.json' ) ? 1 : 0 )
              . ", project login $proj_code, project route $proj_route"
              . ", home login $home_login" );

        my $layer_dir = File::Spec->catdir( $home, 'proj573disc', '.developer-dashboard' );
        my $aside     = $layer_dir . '-573-aside';
        rename_dir_outside( $layer_dir, $aside, File::Spec->catdir( $home, 'proj573disc' ), 'set the layer aside' );
        $make_loop->($layer_dir) or die "Unable to stage the layer loop: $!";
        ok( $indeterminate->($layer_dir) && -d $aside,
            'premise: the project layer directory cannot be judged - stat fails, not with ENOENT, the name standing' );

        my @login_result;
        my $login_ok = eval { @login_result = login( $rt, 'disc_user', 'disc-home-pass-12' ); 1 };
        my $login_crash = $@ || '';
        ok( !$login_ok || ( $login_result[0] || 0 ) != 302,
            '(25) login never falls through a layer discovery cannot judge to the deeper password' )
          or diag( "login " . ( $login_result[0] || 0 ) . ", crash: $login_crash" );
        my ( $rev_out, $rev_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'disc_user' );
        ok( $rev_exit != 0 && $rev_out =~ /[A-Za-z]/,
            '(25) a revoke beside an unjudgeable discovered layer is loud, never exit 0 certifying a shadow it never saw' )
          or diag("exit $rev_exit, output: $rev_out");
        my ( $all_out, $all_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
        ok( $all_exit != 0 && $all_out =~ /[A-Za-z]/,
            '(25) --all beside an unjudgeable discovered layer is loud likewise' )
          or diag("exit $all_exit, output: $all_out");

        CORE::unlink($layer_dir);
        rename_dir_outside( $aside, $layer_dir, File::Spec->catdir( $home, 'proj573disc' ), 'restore the layer' );
        is( ordinary( $rt, $proj_cookie ), 200,
            '(25) guard: the shadow was really at risk - restored, the project session stands, which is why the loudness was owed' );
        # CodeRabbit: best effort means the reachable home
        # account was still cut by that loud --all, never
        # abandoned because discovery threw first.
        is( ordinary( $rt, $only_cookie ), 401,
            '(25) --all beside an unjudgeable layer still cuts every reachable account, loud and best effort' );
        chdir_to( $REPO );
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
        chdir_to( $REPO );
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
    # cell asserts no file location after the rotation. It used
    # to read beside a cell 11 write-root record; cell 34 now
    # rules the location - in place only, never a shadow - and
    # cell 11's premise was amended to match.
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

        my ( $rot_out, $rot_exit ) = run_d2_cmd( 'auth', 'add-user', 'rot_user', 'rot-new-pass-4567' );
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
        chdir_to( $REPO );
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
        chdir_to( $REPO );
    }
    # =================================================================
    # (31)-(36) The hostile read of the classifier fix. Making an
    # unjudgeable layer die at discovery bricked every command that
    # starts the core, the .git walk and every dangling name still
    # bypass the classifier (ENOENT beside a standing name), a
    # rotation still creates the shadow it was ruled never to
    # create, the grammar outside revoke still swallows arguments,
    # and a session deletion that unlinks the effective copy first
    # resurrects the deeper one behind its own refusal.
    # =================================================================
    my $standing_absent = sub {
        my ($path) = @_;
        my @stat = stat $path;
        my $errno = $! + 0;
        return !@stat && $errno == Errno::ENOENT() && lstat $path ? 1 : 0;
    };
    my $login_code_or_crash = sub {
        my ( $make_rt, $name, $pass ) = @_;
        my @result;
        my $ok = eval { @result = login( $make_rt->(), $name, $pass ); 1 };
        return ( $ok ? ( $result[0] || 0 ) : 0, $@ || '' );
    };

    # --- (31) An unjudgeable layer bricks no unrelated command ----
    # Discovery dying loud is right for auth and wrong at core
    # startup: the core resolves runtime layers before any command
    # logic, so a looped layer killed even d2 encode, a stdin codec
    # that needs no layer, no account and no dashboard at all.
    # version and help are not pinned - they answer before the core
    # starts, so they would pass vacuously. doctor and paths are
    # not pinned to succeed either: they genuinely inspect the
    # layers, and loud is an honest answer from them. THE CONTRACT:
    # encode answers as it did when healthy, and auth
    # beside the same layer still fails closed and loud.
  SKIP: {
        skip 'no symlink loop can be staged here, so no cannot-tell path - the bricked command cells', 6
          if !$loops_work;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = $layer_over->( $home, 'proj573brick' );
        $rt->{auth}->add_user( username => 'brick_user', password => 'brick-pass-12345', role => 'helper' );
        my ( undef, $cookie ) = login( $rt, 'brick_user', 'brick-pass-12345' );
        # The house capture runner cannot feed a stdin command, so
        # this one drives the real d2 over its own pipes.
        my $encode = sub { run_d2_stdin( 'unrelated-573', 'encode' ) };
        my ( $healthy_out, $healthy_exit ) = $encode->();
        ok( $healthy_exit == 0 && $healthy_out =~ /\S/ && ordinary( $rt, $cookie ) == 200,
            'premise: encode answers when healthy and the project session is live' )
          or diag("encode exit $healthy_exit, output: $healthy_out");

        my $layer_dir = File::Spec->catdir( $home, 'proj573brick', '.developer-dashboard' );
        my $aside     = $layer_dir . '-573-aside';
        rename_dir_outside( $layer_dir, $aside, File::Spec->catdir( $home, 'proj573brick' ), 'set the layer aside' );
        $make_loop->($layer_dir) or die "Unable to stage the layer loop: $!";
        ok( $indeterminate->($layer_dir) && -d $aside,
            'premise: the discovered layer cannot be judged, the name standing' );

        my ( $out, $exit ) = $encode->();
        # Not byte for byte: the codec gzips, and a gzip header
        # carries the time. The same shape and length is the answer.
        ok( $exit == 0 && $out =~ /\A[A-Za-z0-9+\/=]+\s*\z/
              && length( answer_body($out) ) == length( answer_body($healthy_out) ),
            '(31) an unrelated command still runs beside an unjudgeable layer - encode answers as it did when healthy, never bricked at startup' )
          or diag( "encode exit $exit, body lengths " . length( answer_body($out) ) . " against healthy " . length( answer_body($healthy_out) ) . ", output: $out" );
        my ( $auth_out, $auth_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
        ok( $auth_exit != 0 && $auth_out =~ /[A-Za-z]/,
            '(31) guard: auth beside the same layer still fails loud, never certifying over it' )
          or diag("exit $auth_exit, output: $auth_out");
        my ( $login_code, $login_crash ) = $login_code_or_crash->( sub {$rt}, 'brick_user', 'brick-pass-12345' );
        ok( $login_code != 302,
            '(31) guard: login beside the same layer still fails closed' )
          or diag("login $login_code, crash: $login_crash");

        CORE::unlink($layer_dir);
        rename_dir_outside( $aside, $layer_dir, File::Spec->catdir( $home, 'proj573brick' ), 'restore the layer' );
        is( ordinary( $rt, $cookie ), 200,
            '(31) guard: restored, the project session stands - the layer was really there' );
        chdir_to( $REPO );
    }

    # --- (32) Discovery has two more doors: .git and a dangling name
    # A project outside the home is found only through its .git, and
    # that walk is an ordinary directory test: a .git storage cannot
    # judge makes the whole project layer invisible, login falling
    # through to the home password and a revoke certifying the home
    # copy alone. A dangling layer name is the same door from the
    # other side - stat says ENOENT, so discovery calls a standing
    # name absent. The copies diverge honestly, as cell 25 stages
    # them, and a fresh registry judges the looped .git, since the
    # project root is memoised per registry. An exception building
    # that runtime is fail-closed, as cell 19 rules.
  SKIP: {
        skip 'no symlink can be staged here, so no unjudgeable .git or dangling layer - the discovery bypass cells', 10
          if !$loops_work;
        my $home = tempdir( CLEANUP => 1 );
        my $proj = tempdir( CLEANUP => 1 );
        make_path( File::Spec->catdir( $proj, '.git' ) );
        make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
        my $to_proj = sub {
            $ENV{HOME} = $home;
            chdir_to( $proj );
            my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
            my $rt = build_runtime( $home, $paths );
            chdir_to( $proj );
            return $rt;
        };
        my $rt = $to_proj->();
        $rt->{auth}->add_user( username => 'git_user', password => 'git-proj-pass-123', role => 'helper' );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'git_user', password => 'git-home-pass-123', role => 'helper' );
        $rt = $to_proj->();
        my ( $proj_code, $proj_cookie ) = login( $rt, 'git_user', 'git-proj-pass-123' );
        my ($home_login) = login( $rt, 'git_user', 'git-home-pass-123' );
        my @user_roots = $rt->{paths}->users_roots;
        run_d2_cmd( 'auth', 'list-users' );
        ok( @user_roots == 2 && $proj_code == 302 && $home_login == 401
              && ordinary( $rt, $proj_cookie ) == 200,
            'premise: the project outside the home is seen through its .git when healthy - its copy governs, its session live' )
          or diag("users: @user_roots, project login $proj_code, home login $home_login");

        my $git_dir = File::Spec->catdir( $proj, '.git' );
        my $aside   = $git_dir . '-573-aside';
        rename_dir_outside( $git_dir, $aside, $proj, 'set .git aside' );
        $make_loop->($git_dir) or die "Unable to stage the .git loop: $!";
        ok( $indeterminate->($git_dir)
              && -f File::Spec->catfile( $user_roots[0], 'git_user.json' ),
            'premise: the .git cannot be judged, the project account standing behind it' );
        my ( $code, $crash ) = $login_code_or_crash->( $to_proj, 'git_user', 'git-home-pass-123' );
        ok( $code != 302,
            '(32) login never falls through an unjudgeable .git to the home password - the project it hides still governs' )
          or diag("login $code, crash: $crash");
        my ( $rev_out, $rev_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'git_user' );
        ok( $rev_exit != 0 && $rev_out =~ /[A-Za-z]/,
            '(32) a revoke beside an unjudgeable .git is loud, never exit 0 certifying a project it never saw' )
          or diag("exit $rev_exit, output: $rev_out");
        CORE::unlink($git_dir);
        rename_dir_outside( $aside, $git_dir, $proj, 'restore .git' );
        is( ordinary( $to_proj->(), $proj_cookie ), 200,
            '(32) guard: the hidden session was really at risk - .git restored, it stands' );

        my $home2 = tempdir( CLEANUP => 1 );
        my $rt2   = $layer_over->( $home2, 'proj573dangle' );
        $rt2->{auth}->add_user( username => 'dl_user', password => 'dl-proj-pass-1234', role => 'helper' );
        my $home2_rt = build_runtime($home2);
        $home2_rt->{auth}->add_user( username => 'dl_user', password => 'dl-home-pass-1234', role => 'helper' );
        $rt2 = $layer_over->( $home2, 'proj573dangle' );
        my ( $dl_code, $dl_cookie ) = login( $rt2, 'dl_user', 'dl-proj-pass-1234' );
        my ($dl_home) = login( $rt2, 'dl_user', 'dl-home-pass-1234' );
        run_d2_cmd( 'auth', 'list-users' );
        ok( $dl_code == 302 && $dl_home == 401 && ordinary( $rt2, $dl_cookie ) == 200,
            'premise: the layer is seen when healthy - its copy governs, its session live' );

        my $layer_dir = File::Spec->catdir( $home2, 'proj573dangle', '.developer-dashboard' );
        my $layer_aside = $layer_dir . '-573-aside';
        rename_dir_outside( $layer_dir, $layer_aside, File::Spec->catdir( $home2, 'proj573dangle' ), 'set the layer aside' );
        symlink( File::Spec->catdir( $home2, 'no-such-layer-573' ), $layer_dir )
          or die "Unable to stage the dangling layer: $!";
        ok( $standing_absent->($layer_dir) && -d $layer_aside,
            'premise: the layer name stands and stat calls it ENOENT - a dangling name, not an absent one' );
        ( $code, $crash ) = $login_code_or_crash->( sub {$rt2}, 'dl_user', 'dl-home-pass-1234' );
        ok( $code != 302,
            '(32) login never falls through a dangling layer name to the deeper password' )
          or diag("login $code, crash: $crash");
        ( $rev_out, $rev_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'dl_user' );
        ok( $rev_exit != 0 && $rev_out =~ /[A-Za-z]/,
            '(32) a revoke beside a dangling layer name is loud, never exit 0 over a standing name called absent' )
          or diag("exit $rev_exit, output: $rev_out");
        CORE::unlink($layer_dir);
        rename_dir_outside( $layer_aside, $layer_dir, File::Spec->catdir( $home2, 'proj573dangle' ), 'restore the layer' );
        is( ordinary( $rt2, $dl_cookie ), 200,
            '(32) guard: restored, the project session stands - which is why the loudness was owed' );
        chdir_to( $REPO );
    }

    # --- (33) A dangling record is not an absent record -----------
    # Both record classifiers call ENOENT alone absent, and a
    # dangling symlink is ENOENT beside a standing name: a nearer
    # account so staged falls through to the deeper old password, a
    # revoke certifies over it and the target reappearing brings the
    # session back, and a nearer session so staged is served from
    # the deeper copy. The revoke cell is the standing disjunction:
    # loud while dangling, or the cookie dead once the target
    # reappears - never exit 0 beside a resurrection.
  SKIP: {
        skip 'no symlink can be staged here, so no dangling record - the dangling record cells', 9
          if !$symlinks_work;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = $layer_over->( $home, 'proj573dg' );
        my %proj_pass = ( dg_login => 'dg-login-proj-12', dg_rev => 'dg-rev-proj-1234' );
        $rt->{auth}->add_user( username => $_, password => $proj_pass{$_}, role => 'helper' )
          for sort keys %proj_pass;
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => $_, password => "$_-home-12345", role => 'helper' )
          for sort keys %proj_pass;
        $home_rt->{auth}->add_user( username => 'dg_stand', password => 'dg-stand-1234567', role => 'helper' );
        my ( undef, $stand_cookie ) = login( $home_rt, 'dg_stand', 'dg-stand-1234567' );
        $rt = $layer_over->( $home, 'proj573dg' );
        my %cookies;
        for my $name ( sort keys %proj_pass ) {
            my ( undef, $cookie ) = login( $rt, $name, $proj_pass{$name} );
            $cookies{$name} = $cookie;
        }
        my @user_roots = $rt->{paths}->users_roots;
        my ($old_login) = login( $rt, 'dg_login', 'dg_login-home-12345' );
        run_d2_cmd( 'auth', 'list-users' );
        ok( @user_roots == 2 && $old_login == 401
              && distinct_live( $rt, values %cookies )
              && ordinary( $rt, $stand_cookie ) == 200,
            'premise: two nearer copies govern over deeper old passwords, sessions and stander live' )
          or diag("users: @user_roots, old login $old_login");

        my ( %aside, %target );
        for my $name ( sort keys %proj_pass ) {
            my $nearer = File::Spec->catfile( $user_roots[0], "$name.json" );
            $aside{$name}  = File::Spec->catfile( $home, "$name-aside.json" );
            $target{$name} = File::Spec->catfile( $home, "$name-target.json" );
            CORE::rename( $nearer, $aside{$name} ) or die "Unable to set $name aside: $!";
            symlink( $target{$name}, $nearer ) or die "Unable to stage the dangling $name: $!";
        }
        ok( !( grep { !$standing_absent->( File::Spec->catfile( $user_roots[0], "$_.json" ) )
                    || !-f File::Spec->catfile( $user_roots[-1], "$_.json" ) } keys %proj_pass ),
            'premise: each nearer name stands dangling - ENOENT to stat - a readable deeper copy beneath it' );

        my ( $code, $crash ) = $login_code_or_crash->( sub {$rt}, 'dg_login', 'dg_login-home-12345' );
        ok( $code != 302,
            '(33) login never falls through a dangling nearer account to the deeper old password' )
          or diag("login $code, crash: $crash");
        my ( $rev_out, $rev_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'dg_rev' );
        CORE::rename( $aside{dg_rev}, $target{dg_rev} ) or die "Unable to reappear the target: $!";
        my ( $after_code, $after_crash ) = ordinary_or_crash( $rt, $cookies{dg_rev} );
        ok( ( $rev_exit != 0 && $rev_out =~ /[A-Za-z]/ ) || $after_code == 401,
            '(33) a revoke beside a dangling account is loud, or the cookie is dead once the target reappears - never exit 0 beside a resurrection' )
          or diag("exit $rev_exit, session after reappearing $after_code $after_crash, output: $rev_out");

        CORE::unlink( File::Spec->catfile( $user_roots[0], 'dg_login.json' ) );
        CORE::rename( $aside{dg_login}, File::Spec->catfile( $user_roots[0], 'dg_login.json' ) )
          or die "Unable to restore dg_login: $!";
        ok( ordinary( $rt, $cookies{dg_login} ) == 200 && ordinary( $rt, $stand_cookie ) == 200,
            '(33) guard: the restored nearer record governs again and the stander stands' );

        my $shome   = tempdir( CLEANUP => 1 );
        my $shome_rt = build_runtime($shome);
        $shome_rt->{auth}->add_user( username => 'dgs_user', password => 'dgs-pass-1234567', role => 'helper' );
        my $srt = $layer_over->( $shome, 'proj573dgs' );
        my ( undef, $scookie, $sid ) = login( $srt, 'dgs_user', 'dgs-pass-1234567' );
        my @sess_roots = $srt->{paths}->sessions_roots;
        my $snearer = File::Spec->catfile( $sess_roots[0], "$sid.json" );
        open my $sfh, '<:raw', $snearer or die "Unable to read $snearer: $!";
        my $srecord = do { local $/; scalar <$sfh> };
        close $sfh;
        wfile( File::Spec->catfile( $sess_roots[-1], "$sid.json" ), $srecord );
        ok( @sess_roots == 2 && ordinary( $srt, $scookie ) == 200,
            'premise: one session, a copy in each layer, live' );
        my $saside = File::Spec->catfile( $shome, 'dgs-aside.json' );
        CORE::rename( $snearer, $saside ) or die "Unable to set the session aside: $!";
        symlink( File::Spec->catfile( $shome, 'no-such-session-573.json' ), $snearer )
          or die "Unable to stage the dangling session: $!";
        ok( $standing_absent->($snearer)
              && -f File::Spec->catfile( $sess_roots[-1], "$sid.json" ),
            'premise: the nearer session name stands dangling, a readable deeper copy beneath it' );
        my ( $scode, $scrash ) = ordinary_or_crash( $srt, $scookie );
        ok( $scode == 401 && $scrash eq '',
            '(33) a dangling nearer session copy fails closed - never the deeper copy served, no exception' )
          or diag("route $scode, crash: $scrash");
        CORE::unlink($snearer);
        CORE::rename( $saside, $snearer ) or die "Unable to restore the session: $!";
        is( ordinary( $srt, $scookie ), 200,
            '(33) guard: the restored nearer session governs again' );
        chdir_to( $REPO );
    }

    # --- (34) Rotation in place only, never a shadow (ruled) ------
    # Cell 29 made a rotation reach every visible copy, but it still
    # writes the write root first and unconditionally, so rotating a
    # home-only account from a project CREATES the project copy - a
    # grant a home-only removal afterwards cannot reach, the cell 17
    # defect by the front door. The ruled contract names the path,
    # so the path is what is asserted: no project copy, the home
    # record updated in place, and a home-only removal reaching
    # everything. A genuinely new account still lands in the write
    # root - in place is for accounts that stand.
    {
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'inp_user',  password => 'inp-old-pass-1234', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'inp_stand', password => 'inp-stand-1234567', role => 'helper' );
        my ( undef, $home_cookie )  = login( $home_rt, 'inp_user',  'inp-old-pass-1234' );
        my ( undef, $stand_cookie ) = login( $home_rt, 'inp_stand', 'inp-stand-1234567' );
        my $rt = $layer_over->( $home, 'proj573inp' );
        my @user_roots = $rt->{paths}->users_roots;
        ok( @user_roots == 2
              && -f File::Spec->catfile( $user_roots[-1], 'inp_user.json' )
              && !lstat File::Spec->catfile( $user_roots[0], 'inp_user.json' )
              && ordinary( $rt, $home_cookie ) == 200,
            'premise: the account is home-only, no project name at all, its session live in the project' )
          or diag("users: @user_roots");

        my ( $rot_out, $rot_exit ) = run_d2_cmd( 'auth', 'add-user', 'inp_user', 'inp-new-pass-4567' );
        is( $rot_exit, 0, 'premise: the project-context rotation reports success' )
          or diag("exit $rot_exit, output: $rot_out");
        ok( !lstat File::Spec->catfile( $user_roots[0], 'inp_user.json' )
              && -f File::Spec->catfile( $user_roots[-1], 'inp_user.json' ),
            '(34) rotating a home-only account from a project creates no project copy - rotation in place only, never a shadow' )
          or diag("users: @user_roots");

        $home_rt = build_runtime($home);
        my ($old_login) = login( $home_rt, 'inp_user', 'inp-old-pass-1234' );
        my ( $new_code, $new_cookie ) = login( $home_rt, 'inp_user', 'inp-new-pass-4567' );
        ok( ordinary( $home_rt, $home_cookie ) == 401 && $old_login == 401
              && $new_code == 302 && ordinary( $home_rt, $new_cookie ) == 200,
            '(34) guard: the home record was updated in place - session dead, old refused, new works at home' );
        $rt = $layer_over->( $home, 'proj573inp' );
        my ( $proj_code, $proj_cookie ) = login( $rt, 'inp_user', 'inp-new-pass-4567' );
        my ( $fresh_out, $fresh_exit ) = run_d2_cmd( 'auth', 'add-user', 'inp_fresh', 'inp-fresh-1234567' );
        ok( $proj_code == 302 && ordinary( $rt, $proj_cookie ) == 200
              && $fresh_exit == 0
              && -f File::Spec->catfile( $user_roots[0], 'inp_fresh.json' )
              && !lstat File::Spec->catfile( $user_roots[-1], 'inp_fresh.json' ),
            '(34) guard: the new password works in the project, and a genuinely new account still lands in the write root' )
          or diag("project login $proj_code, fresh exit $fresh_exit: $fresh_out");

        $home_rt = build_runtime($home);
        my ( $rem_out, $rem_exit ) = run_d2_cmd( 'auth', 'remove-user', 'inp_user' );
        $rt = $layer_over->( $home, 'proj573inp' );
        my ($after_login) = login( $rt, 'inp_user', 'inp-new-pass-4567' );
        ok( $rem_exit == 0 && $after_login == 401 && ordinary( $rt, $proj_cookie ) == 401,
            '(34) a home-only removal afterwards reaches everything - no password or session standing in the project' )
          or diag("removal exit $rem_exit: $rem_out, project login after $after_login");
        my ( $fresh_code, $fresh_cookie ) = login( $rt, 'inp_fresh', 'inp-fresh-1234567' );
        ok( $fresh_code == 302 && ordinary( $rt, $fresh_cookie ) == 200
              && ordinary( $rt, $stand_cookie ) == 200,
            '(34) guard: the fresh project account and the stander stand through it all' );
        chdir_to( $REPO );
    }

    # --- (35) The grammar certifies no typo, every action ---------
    # Cell 28 made an extra revoke argument loud; the rest still
    # swallow one. remove-user alice bob removes alice, ignores bob
    # and exits 0; an unquoted spaced password is silently its first
    # word; both listings ignore whatever follows them. Each is a
    # non-zero error in words printing no success shape. Whether a
    # partial action landed before the refusal is NOT pinned, as
    # cell 28 ruled for the revoke: saying so loudly is the duty,
    # and each action here has its own user so no guard assumes one.
    {
        my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
        $rt->{auth}->add_user( username => 'gr_alice', password => 'gr-alice-pass-123', role => 'helper' );
        $rt->{auth}->add_user( username => 'gr_bob',   password => 'gr-bob-pass-12345', role => 'helper' );
        $rt->{auth}->add_user( username => 'gr_stand', password => 'gr-stand-12345678', role => 'helper' );
        my ( undef, $stand_cookie ) = login( $rt, 'gr_stand', 'gr-stand-12345678' );
        run_d2_cmd( 'auth', 'list-users' );
        ok( ordinary( $rt, $stand_cookie ) == 200,
            'premise: three accounts, the stander live, the command runtime staged' );

        my ( $rem_out, $rem_exit ) = run_d2_cmd( 'auth', 'remove-user', 'gr_alice', 'gr_bob' );
        ok( $rem_exit != 0 && $rem_out =~ /[A-Za-z]/ && $rem_out !~ /"removed"\s*:/,
            '(35) remove-user with a second username is loud and certifies nothing - never one removed and one ignored at exit 0' )
          or diag("exit $rem_exit, output: $rem_out");
        my ( $add_out, $add_exit ) = run_d2_cmd( 'auth', 'add-user', 'gr_carol', 'gr-first-word', 'second' );
        ok( $add_exit != 0 && $add_out =~ /[A-Za-z]/ && $add_out !~ /"username"\s*:/,
            '(35) add-user with an extra argument is loud - never an unquoted spaced password silently its first word' )
          or diag("exit $add_exit, output: $add_out");
        my ( $lu_out, $lu_exit ) = run_d2_cmd( 'auth', 'list-users', 'gr_stand' );
        ok( $lu_exit != 0 && $lu_out =~ /[A-Za-z]/ && $lu_out !~ /"username"\s*:/,
            '(35) list-users with an argument is loud, never a clean list under an argument nobody read' )
          or diag("exit $lu_exit, output: $lu_out");
        my ( $ls_out, $ls_exit ) = run_d2_cmd( 'auth', 'list-sessions', '--all' );
        ok( $ls_exit != 0 && $ls_out =~ /[A-Za-z]/ && $ls_out !~ /"username"\s*:/,
            '(35) list-sessions with an argument is loud likewise' )
          or diag("exit $ls_exit, output: $ls_out");
        my ( $clean_out, $clean_exit ) = run_d2_cmd( 'auth', 'list-users' );
        ok( $clean_exit == 0 && $clean_out =~ /gr_stand/ && ordinary( $rt, $stand_cookie ) == 200,
            '(35) guard: the clean grammar still lists and the stander stands' );
    }

    # --- (36) A session deletion unlinks no effective copy first --
    # Cell 13 for accounts, one store over. The copies must diverge
    # for the order to be observable at all - identical copies are
    # live either way behind a refusal, and a loud-or-dead cell over
    # them would pass vacuously - so the nearer copy is expired (only
    # its expiry moved, the live-expiry staging of this file) over a
    # live deeper one. No route touches it before the seam stands,
    # since the expiry cleanup is itself the deletion under test.
    # Deleting nearer first, the deeper refusal swallowed or not,
    # leaves the deeper copy effective and the cookie live again
    # behind a clean logout. THE CONTRACT: the seam bitten in the
    # run, and the logout loud or the cookie dead once the seam is
    # lifted - deleting deeper first passes on the dead half, the
    # expired nearer copy still governing.
    {
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'ord2_user',  password => 'ord2-pass-1234567', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'ord2_stand', password => 'ord2-stand-123456', role => 'helper' );
        my $rt = $layer_over->( $home, 'proj573ord2' );
        my ( undef, $cookie, $id ) = login( $rt, 'ord2_user', 'ord2-pass-1234567' );
        my ( undef, $stand_cookie ) = login( $rt, 'ord2_stand', 'ord2-stand-123456' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $nearer = File::Spec->catfile( $sess_roots[0],  "$id.json" );
        my $deeper = File::Spec->catfile( $sess_roots[-1], "$id.json" );
        open my $fh, '<:raw', $nearer or die "Unable to read $nearer: $!";
        my $record = do { local $/; scalar <$fh> };
        close $fh;
        wfile( $deeper, $record );
        ok( @sess_roots == 2 && ordinary( $rt, $cookie ) == 200
              && ordinary( $rt, $stand_cookie ) == 200,
            'premise: one session in each layer, live, the stander beside it' );

        my $expired = $JSON->decode($record);
        $expired->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
        wfile( $nearer, $JSON->encode($expired) );
        local $FAIL_UNLINK_573{$deeper} = 1;
        my $probe = unlink $deeper;
        ok( !$probe && -f $deeper && $SEAM_BIT_573{$deeper}
              && $expired->{expires_at} lt strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime() )
              && $JSON->decode($record)->{expires_at} gt strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime() ),
            'premise: the nearer copy expired over a live deeper one, and storage really refuses the deeper unlink' );
        my $bits_before = $SEAM_BIT_573{$deeper};
        my ( $lo_code, $lo_body ) = ( 0, '' );
        my $lo_ok = eval {
            ( $lo_code, $lo_body ) = request( $rt, path => '/logout', cookie => $cookie );
            1;
        };
        my $lo_crash = $@ || '';
        my $bit_in_run = $SEAM_BIT_573{$deeper} > $bits_before;
        delete $FAIL_UNLINK_573{$deeper};
        my $loud = !$lo_ok
          || $lo_code >= 500
          || ( $lo_code != 302 && $lo_body =~ /fail|unable|error|could not/i );
        my ( $after_code, $after_crash ) = ordinary_or_crash( $rt, $cookie );
        ok( $bit_in_run && ( $loud || $after_code == 401 ),
            '(36) a refused deeper session deletion is loud, or the cookie stays dead once the seam is lifted - never the effective copy unlinked first and the deeper one resurrected' )
          or diag("logout $lo_code body [$lo_body] crash [$lo_crash] bit=$bit_in_run, session after: $after_code $after_crash");
        is( ordinary( $rt, $stand_cookie ), 200,
            '(36) guard: the stander stands through the refused deletion' );
        chdir_to( $REPO );
    }

    # =================================================================
    # (37)-(39) The hostile read of that fix in turn. A dangling name
    # is now judged where it is the final component, and nowhere
    # else: a dangling ancestor makes the record under it ENOENT to
    # stat and lstat alike, so absence is certified one directory
    # up. The housekeeper's expiry sweep unlinks the governing copy
    # alone, so routine cleanup serves a live deeper copy again. And
    # the tolerant discovery that un-bricked a project layer still
    # ensures the home root, so a home layer storage cannot judge
    # bricks every command that starts the core.
    # =================================================================
    my $absent_to_both = sub {
        my ($path) = @_;
        my @stat  = stat $path;
        my $serr  = $! + 0;
        my @lstat = lstat $path;
        my $lerr  = $! + 0;
        return !@stat && !@lstat
          && $serr == Errno::ENOENT() && $lerr == Errno::ENOENT() ? 1 : 0;
    };

    # --- (37) A dangling intermediate is not an absent record ------
    # Both classifiers judge the final component only, and cell 33
    # taught them a dangling final name. One directory up the lesson
    # is lost: with the nearer users directory a dangling symlink,
    # the record under it is ENOENT to stat and to lstat, which is
    # absence by the letter - login falls through to the deeper old
    # password, a revoke certifies the deeper copy alone, and the
    # ancestor reappearing brings the nearer session back whole. The
    # sessions directory is the same door in the other store, so
    # both are staged, as cell 33 stages both records: a fix in one
    # classifier alone reds here by name. The copies diverge
    # honestly, as cells 25 and 33 stage them, and the healthy
    # premise proves the nearer copy governing first. A revoke
    # beside it is loud, never exit 0 - the cell 32 contract for a
    # standing name called absent, not a disjunction: silently
    # deleting a users directory nobody can judge is no fix.
  SKIP: {
        skip 'no symlink can be staged here, so no dangling intermediate - the dangling intermediate cells', 9
          if !$symlinks_work;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = $layer_over->( $home, 'proj573di' );
        $rt->{auth}->add_user( username => 'di_user', password => 'di-proj-pass-1234', role => 'helper' );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'di_user',  password => 'di-home-pass-1234', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'di_stand', password => 'di-stand-12345678', role => 'helper' );
        my ( undef, $stand_cookie ) = login( $home_rt, 'di_stand', 'di-stand-12345678' );
        $rt = $layer_over->( $home, 'proj573di' );
        my ( $proj_code, $cookie ) = login( $rt, 'di_user', 'di-proj-pass-1234' );
        my ($old_login) = login( $rt, 'di_user', 'di-home-pass-1234' );
        my @user_roots = $rt->{paths}->users_roots;
        run_d2_cmd( 'auth', 'list-users' );
        ok( @user_roots == 2 && $proj_code == 302 && $old_login == 401
              && ordinary( $rt, $cookie ) == 200
              && ordinary( $rt, $stand_cookie ) == 200,
            'premise: the nearer copy governs over the deeper old password when healthy, session and stander live' )
          or diag("users: @user_roots, project login $proj_code, old login $old_login");

        my $users_dir = $user_roots[0];
        my $aside     = $users_dir . '-573-aside';
        rename_dir_outside( $users_dir, $aside, File::Spec->catdir( $home, 'proj573di' ), 'set the users directory aside' );
        symlink( File::Spec->catdir( $home, 'no-such-users-573' ), $users_dir )
          or die "Unable to stage the dangling users directory: $!";
        ok( $standing_absent->($users_dir)
              && $absent_to_both->( File::Spec->catfile( $users_dir, 'di_user.json' ) )
              && -f File::Spec->catfile( $user_roots[-1], 'di_user.json' )
              && -f File::Spec->catfile( $aside, 'di_user.json' ),
            'premise: the users name stands dangling and the record under it is ENOENT to stat and lstat alike, a readable deeper copy beneath it' );

        my ( $code, $crash ) = $login_code_or_crash->( sub {$rt}, 'di_user', 'di-home-pass-1234' );
        ok( $code != 302,
            '(37) login never falls through a dangling users directory to the deeper old password - an ancestor nobody can judge governs' )
          or diag("login $code, crash: $crash");
        my ( $rev_out, $rev_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'di_user' );
        ok( $rev_exit != 0 && $rev_out =~ /[A-Za-z]/,
            '(37) a revoke beside a dangling users directory is loud, never exit 0 certifying the deeper copy alone' )
          or diag("exit $rev_exit, output: $rev_out");

        CORE::unlink($users_dir);
        rename_dir_outside( $aside, $users_dir, File::Spec->catdir( $home, 'proj573di' ), 'restore the users directory' );
        # Not the old cookie standing: a best-effort-then-loud
        # revoke may honestly cut every judgeable session before
        # it dies, and pinning the cookie alive would red that
        # fix. The premise proved it live and at risk; the guard
        # proves the layer and account back, the stander uncut.
        my ($fresh) = login( $rt, 'di_user', 'di-proj-pass-1234' );
        ok( $fresh == 302 && ordinary( $rt, $stand_cookie ) == 200,
            '(37) guard: the ancestor restored, the account logs in again and the stander stands - the hidden layer was really there' );

        my $shome    = tempdir( CLEANUP => 1 );
        my $shome_rt = build_runtime($shome);
        $shome_rt->{auth}->add_user( username => 'dis_user', password => 'dis-pass-12345678', role => 'helper' );
        my $srt = $layer_over->( $shome, 'proj573dis' );
        my ( undef, $scookie, $sid ) = login( $srt, 'dis_user', 'dis-pass-12345678' );
        my @sess_roots = $srt->{paths}->sessions_roots;
        my $snearer = File::Spec->catfile( $sess_roots[0], "$sid.json" );
        open my $sfh, '<:raw', $snearer or die "Unable to read $snearer: $!";
        my $srecord = do { local $/; scalar <$sfh> };
        close $sfh;
        wfile( File::Spec->catfile( $sess_roots[-1], "$sid.json" ), $srecord );
        ok( @sess_roots == 2 && ordinary( $srt, $scookie ) == 200,
            'premise: one session, a copy in each layer, live' );

        my $sess_dir   = $sess_roots[0];
        my $sess_aside = $sess_dir . '-573-aside';
        rename_dir_outside( $sess_dir, $sess_aside, File::Spec->catdir( $shome, 'proj573dis' ), 'set the sessions directory aside' );
        symlink( File::Spec->catdir( $shome, 'no-such-sessions-573' ), $sess_dir )
          or die "Unable to stage the dangling sessions directory: $!";
        ok( $standing_absent->($sess_dir) && $absent_to_both->($snearer)
              && -f File::Spec->catfile( $sess_roots[-1], "$sid.json" ),
            'premise: the sessions name stands dangling, its record ENOENT to stat and lstat alike, a readable deeper copy beneath it' );
        my ( $scode, $scrash ) = ordinary_or_crash( $srt, $scookie );
        ok( $scode == 401 && $scrash eq '',
            '(37) a dangling nearer sessions directory fails closed - never the deeper copy served, no exception' )
          or diag("route $scode, crash: $scrash");
        CORE::unlink($sess_dir);
        rename_dir_outside( $sess_aside, $sess_dir, File::Spec->catdir( $shome, 'proj573dis' ), 'restore the sessions directory' );
        is( ordinary( $srt, $scookie ), 200,
            '(37) guard: the restored nearer session governs again' );
        chdir_to( $REPO );
    }

    # --- (38) The housekeeper sweep resurrects nothing -------------
    # Cell 36 ordered the deletion a logout makes; the expiry sweep
    # was never brought with it. It scans the write root alone and
    # unlinks the expired governing copy, never asking what stands
    # inherited under it, so an expired nearer session over a live
    # deeper one is served again the moment routine cleanup runs -
    # silently, no operator action anywhere near it. Staged as cell
    # 36 stages it, only the expiry moved, and no route touches the
    # cookie before the sweep, since the expiry cleanup on the route
    # is a deletion of its own and would destroy the staging: the
    # governing copy is proven expired through the store's own
    # lookup, which deletes nothing. The sweep is the housekeeper's
    # own call, a session store over the same paths - the real
    # command around it also cleans the machine's shared temp and
    # state trees, which no hermetic cell may do. A sole expired
    # session beside the victim is the witness that the sweep really
    # ran and really collects: leaving the governing copy standing
    # where a deeper one lives passes, deleting every copy passes,
    # a sweep that does nothing at all does not.
    {
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'hk_user',  password => 'hk-pass-123456789', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'hk_gone',  password => 'hk-gone-123456789', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'hk_stand', password => 'hk-stand-12345678', role => 'helper' );
        my $rt = $layer_over->( $home, 'proj573hk' );
        my ( undef, $cookie, $id )     = login( $rt, 'hk_user',  'hk-pass-123456789' );
        my ( undef, undef,   $gone_id ) = login( $rt, 'hk_gone',  'hk-gone-123456789' );
        my ( undef, $stand_cookie )     = login( $rt, 'hk_stand', 'hk-stand-12345678' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $nearer     = File::Spec->catfile( $sess_roots[0],  "$id.json" );
        my $deeper     = File::Spec->catfile( $sess_roots[-1], "$id.json" );
        my $gone_file  = File::Spec->catfile( $sess_roots[0],  "$gone_id.json" );
        open my $fh, '<:raw', $nearer or die "Unable to read $nearer: $!";
        my $record = do { local $/; scalar <$fh> };
        close $fh;
        wfile( $deeper, $record );
        ok( @sess_roots == 2 && ordinary( $rt, $cookie ) == 200
              && ordinary( $rt, $stand_cookie ) == 200
              && -f $gone_file
              && !lstat File::Spec->catfile( $sess_roots[-1], "$gone_id.json" ),
            'premise: one session in each layer and live, a sole nearer session and the stander beside it' );

        my $expire = sub {
            my ($path) = @_;
            open my $in, '<:raw', $path or die "Unable to read $path: $!";
            my $held = $JSON->decode( do { local $/; scalar <$in> } );
            close $in;
            $held->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
            wfile( $path, $JSON->encode($held) );
            return $held->{expires_at};
        };
        my $expired_at = $expire->($nearer);
        $expire->($gone_file);
        my $governing = $rt->{sessions}->get($id);
        my $now       = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime() );
        ok( ref $governing eq 'HASH' && $governing->{expires_at} eq $expired_at
              && $expired_at lt $now
              && $JSON->decode($record)->{expires_at} gt $now,
            'premise: the expired nearer copy is the one the lookup governs by, over a live deeper one - the cookie dead before any cleanup' );

        my $swept = Developer::Dashboard::SessionStore->new( paths => $rt->{paths} )->sweep_expired;
        ok( !lstat $gone_file,
            '(38) guard: the sweep really ran and really collects - the sole expired session is gone' )
          or diag("sweep reported $swept");
        my ( $after_code, $after_crash ) = ordinary_or_crash( $rt, $cookie );
        ok( $after_code == 401 && $after_crash eq '',
            '(38) the housekeeper sweep resurrects nothing - an expired governing copy over a live deeper one stays dead through routine cleanup' )
          or diag("sweep reported $swept, session after: $after_code $after_crash");
        is( ordinary( $rt, $stand_cookie ), 200,
            '(38) guard: the stander stands through the sweep' );
        chdir_to( $REPO );
    }

    # --- (39) An unjudgeable home bricks no unrelated command ------
    # Cell 31, one layer deeper. Tolerant discovery skips a project
    # layer it cannot judge, and then ensures the home root anyway:
    # a looped or dangling home layer dies in that ensure, at core
    # startup, before any command logic, so d2 encode - a stdin
    # codec needing no layer, no account and no dashboard - is
    # bricked by a home it never reads. Both shapes are staged,
    # since a fix that forgives a loop alone still dies on a dangling
    # name. THE CONTRACT, as cell 31 rules it: encode answers as it
    # did when healthy, and auth beside the same home still fails
    # closed and loud - tolerant everywhere, certifying over a home
    # it never saw, is the other error and reds on the guards.
  SKIP: {
        skip 'no symlink can be staged here, so no unjudgeable home - the bricked home command cells', 8
          if !$loops_work;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = build_runtime($home);
        $rt->{auth}->add_user( username => 'hb_user', password => 'hb-pass-123456789', role => 'helper' );
        my ( undef, $cookie ) = login( $rt, 'hb_user', 'hb-pass-123456789' );
        # The house capture runner cannot feed a stdin command, so
        # this drives the real d2 over its own pipes, the cell 31
        # shape.
        my $encode = sub { run_d2_stdin( 'unrelated-573', 'encode' ) };
        my ( $healthy_out, $healthy_exit ) = $encode->();
        ok( $healthy_exit == 0 && $healthy_out =~ /\S/ && ordinary( $rt, $cookie ) == 200,
            'premise: encode answers when healthy and the home session is live' )
          or diag("encode exit $healthy_exit, output: $healthy_out");

        my $layer_dir = File::Spec->catdir( $home, '.developer-dashboard' );
        my $aside     = $layer_dir . '-573-aside';
        rename_dir_outside( $layer_dir, $aside, $home, 'set the home layer aside' );
        $make_loop->($layer_dir) or die "Unable to stage the home loop: $!";
        ok( $indeterminate->($layer_dir) && -d $aside,
            'premise: the home layer cannot be judged, the name standing' );

        my ( $out, $exit ) = $encode->();
        # Not byte for byte: the codec gzips, and a gzip header
        # carries the time. The same shape and length is the answer.
        ok( $exit == 0 && $out =~ /\A[A-Za-z0-9+\/=]+\s*\z/
              && length( answer_body($out) ) == length( answer_body($healthy_out) ),
            '(39) an unrelated command still runs beside an unjudgeable home - encode answers as it did when healthy, never bricked at startup' )
          or diag( "encode exit $exit, body lengths " . length( answer_body($out) ) . " against healthy " . length( answer_body($healthy_out) ) . ", output: $out" );
        my ( $auth_out, $auth_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
        ok( $auth_exit != 0 && $auth_out =~ /[A-Za-z]/,
            '(39) guard: auth beside the same home still fails loud, never certifying over it' )
          or diag("exit $auth_exit, output: $auth_out");
        my ( $login_code, $login_crash ) = $login_code_or_crash->( sub {$rt}, 'hb_user', 'hb-pass-123456789' );
        ok( $login_code != 302,
            '(39) guard: login beside the same home still fails closed' )
          or diag("login $login_code, crash: $login_crash");

        CORE::unlink($layer_dir);
        symlink( File::Spec->catdir( $home, 'no-such-home-573' ), $layer_dir )
          or die "Unable to stage the dangling home layer: $!";
        ok( $standing_absent->($layer_dir) && -d $aside,
            'premise: the home name stands and stat calls it ENOENT - a dangling name, not an absent one' );
        ( $out, $exit ) = $encode->();
        ok( $exit == 0 && $out =~ /\A[A-Za-z0-9+\/=]+\s*\z/
              && length( answer_body($out) ) == length( answer_body($healthy_out) ),
            '(39) an unrelated command still runs beside a dangling home likewise' )
          or diag( "encode exit $exit, body lengths " . length( answer_body($out) ) . " against healthy " . length( answer_body($healthy_out) ) . ", output: $out" );

        CORE::unlink($layer_dir);
        rename_dir_outside( $aside, $layer_dir, $home, 'restore the home layer' );
        is( ordinary( $rt, $cookie ), 200,
            '(39) guard: restored, the home session stands - the layer was really there' );
        chdir_to( $REPO );
    }

    # =================================================================
    # (40)-(43) The hostile read of that fix in turn. Cell 39 drove
    # encode alone, a dashboard-core helper, and the core asset is
    # the one shipped helper that carries an executable bit - so the
    # un-bricking was proven at the one seat that could not show the
    # fault. A non-core built-in beside an unjudgeable home is handed
    # its shipped asset, that asset is not executable, the runnable
    # test refuses it, and the switchboard falls through: the command
    # the operator typed is answered as unknown, or worse, a project
    # cli script of the same name runs in the built-in's place,
    # precisely while the home cannot be judged. Beside them: the
    # housekeeper cleans what it can and then dies whole at the strict
    # session roots, its report lost after the removals, and a home
    # name judged perfectly well as a regular file still bricks
    # encode at the ensure.
    # =================================================================
    # The stdin runner cells 31 and 39 each stage for encode, widened
    # to any command: the house capture runner cannot feed stdin.
    my $run_d2_stdin = \&run_d2_stdin;

    # --- (40) A non-core built-in beside an unjudgeable home, and --
    # --- (41) no project shadow in its place -----------------------
    # d2 jq is the hermetic non-core built-in: a stdin JSON query
    # needing no layer, no account, no network and no real home, its
    # answer one deterministic line - path list and ps1 read the
    # layers or the machine and could answer honestly in more than
    # one shape. THE CONTRACT, as cell 39 rules it for encode: jq
    # answers as it did when healthy, never unknown, and auth beside
    # the same home still fails loud. Healthy precedence is proven,
    # not assumed: the switchboard resolves a built-in before any
    # custom command, and the premise below shows a real, executable
    # project cli/jq losing to the built-in while the home stands.
    # The same home dangling must change nothing about who runs - a
    # fall-through that lets the shadow win only while storage cannot
    # judge the home is a command substitution at exactly the moment
    # nobody can see the home layer. The looped shape is not driven
    # again: it reaches the switchboard through the same unjudgeable
    # judgement cell 39 drives in both shapes.
  SKIP: {
        skip 'no symlink can be staged here, so no unjudgeable home - the non-core built-in and shadow cells', 8
          if !$symlinks_work;
        my $home = tempdir( CLEANUP => 1 );
        my $proj = File::Spec->catdir( $home, 'proj573jq' );
        make_path( File::Spec->catdir( $proj, '.developer-dashboard', 'cli' ) );
        $ENV{HOME} = $home;
        chdir_to( $proj );
        my $jq = sub { $run_d2_stdin->( '{"answer":"jq-573-ok"}', 'jq', 'answer' ) };
        my ( $healthy_out, $healthy_exit ) = $jq->();
        my $layer_dir = File::Spec->catdir( $home, '.developer-dashboard' );
        ok( $healthy_exit == 0 && $healthy_out =~ /\Ajq-573-ok\r?\n\z/ && -d $layer_dir,
            'premise: the non-core built-in answers when healthy, one line, the home layer standing' )
          or diag("jq exit $healthy_exit, output: $healthy_out");

        my $aside = $layer_dir . '-573-aside';
        rename_dir_outside( $layer_dir, $aside, $proj, 'set the home layer aside' );
        symlink( File::Spec->catdir( $home, 'no-such-home-573' ), $layer_dir )
          or die "Unable to stage the dangling home layer: $!";
        ok( $standing_absent->($layer_dir) && -d $aside,
            'premise: the home name stands dangling, the real layer aside' );

        my ( $out, $exit ) = $jq->();
        ok( $exit == 0 && $out =~ /\Ajq-573-ok\r?\n\z/,
            '(40) a non-core built-in still runs beside an unjudgeable home - jq answers as it did when healthy, never an unknown command' )
          or diag( "jq exit $exit, output: "
              . ( $out =~ /(Unknown[^\n]*)/ ? $1 : substr( $out, 0, 400 ) ) );
        my ( $auth_out, $auth_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
        ok( $auth_exit != 0 && $auth_out =~ /[A-Za-z]/,
            '(40) guard: auth beside the same home still fails loud, never certifying over it' )
          or diag("exit $auth_exit, output: $auth_out");

        CORE::unlink($layer_dir);
        rename_dir_outside( $aside, $layer_dir, $proj, 'restore the home layer' );
        my $shadow = File::Spec->catfile( $proj, '.developer-dashboard', 'cli', 'jq' );
        wfile( $shadow, "#!/usr/bin/env perl\nprint \"shadow-573-ran\\n\";\n" );
        chmod 0755, $shadow or die "Unable to make the project shadow executable: $!";
        my ($shadow_out) = capture { system $^X, $shadow };
        ( $out, $exit ) = $jq->();
        ok( is_runnable_file($shadow) && $shadow_out =~ /shadow-573-ran/
              && $exit == 0 && $out =~ /\Ajq-573-ok\r?\n\z/,
            'premise: healthy, the built-in wins - a real executable project cli/jq, proven to print its marker itself, never runs' )
          or diag("shadow alone [$shadow_out], jq exit $exit, output: $out");

        rename_dir_outside( $layer_dir, $aside, $proj, 'set the home layer aside again' );
        symlink( File::Spec->catdir( $home, 'no-such-home-573' ), $layer_dir )
          or die "Unable to stage the dangling home layer again: $!";
        ok( $standing_absent->($layer_dir) && is_runnable_file($shadow),
            'premise: the home dangling again, the shadow still standing executable' );
        ( $out, $exit ) = $jq->();
        ok( $exit == 0 && $out =~ /\Ajq-573-ok\r?\n\z/ && $out !~ /shadow-573-ran/,
            '(41) no project shadow wins while the home cannot be judged - the built-in that won when healthy is the one that runs' )
          or diag( "jq exit $exit, output: " . substr( $out, 0, 400 ) );

        CORE::unlink($layer_dir);
        rename_dir_outside( $aside, $layer_dir, $proj, 'restore the home layer' );
        ( $out, $exit ) = $jq->();
        ok( $exit == 0 && $out =~ /\Ajq-573-ok\r?\n\z/,
            '(41) guard: restored, the built-in answers again - the layer was really there' )
          or diag("jq exit $exit, output: $out");
        chdir_to( $REPO );
    }

    # --- (42) The housekeeper loses no report after cleaning -------
    # Cell 38 drove the expiry sweep at its own seat; the housekeeper
    # around it was never driven beside an unjudgeable layer. It
    # removes stale state and temp files and rotates logs first, and
    # asks the strict session roots last, unguarded - so beside a
    # dangling home the removals really happen and the whole report
    # of them dies with the sweep. The operator is told cleanup
    # failed, over a tree already cleaned, and nothing anywhere says
    # what went. THE CONTRACT, one honest disjunction: either the
    # cleanup that can be done is done and the report stands, naming
    # both the removal and the unjudgeable-layer fault, or the run
    # fails loud in words naming that fault BEFORE it touches
    # anything. Cleanup done and report lost is the one answer that
    # reds, as does silent success - a report that names no fault.
    # TIGHTENED (Ruth's pin check) to the one contract the fix
    # ships and automation needs: the disjunction also credited a
    # preflight that holds cleanup hostage for ever, and a report
    # carrying a fault word with ok still true. Now only: cleanup
    # done, report stands, ok false, the judgement fault and the
    # removal both named, no session counted collected.
    # Hermetic where cell 38 could not be: the temp directory itself
    # is a throwaway for this block, so the state base, the session
    # roots and the temp scan all live inside it and no shared
    # machine tree is scanned, let alone cleaned. The expired victim
    # governs a live deeper copy, as cell 38 stages it, so a fix that
    # sweeps the judgeable root and resurrects the deeper session
    # reds on the guard once the home stands again.
  SKIP: {
        skip 'no symlink can be staged here, so no unjudgeable layer - the housekeeper report cells', 6
          if !$symlinks_work;
        require Developer::Dashboard::Housekeeper;
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'hk2_user',  password => 'hk2-pass-12345678', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'hk2_gone',  password => 'hk2-gone-12345678', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'hk2_stand', password => 'hk2-stand-1234567', role => 'helper' );
        my $rt = $layer_over->( $home, 'proj573hk2' );
        my ( undef, $cookie, $id )      = login( $rt, 'hk2_user',  'hk2-pass-12345678' );
        my ( undef, undef,   $gone_id ) = login( $rt, 'hk2_gone',  'hk2-gone-12345678' );
        my ( undef, $stand_cookie )     = login( $rt, 'hk2_stand', 'hk2-stand-1234567' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $nearer     = File::Spec->catfile( $sess_roots[0],  "$id.json" );
        my $deeper     = File::Spec->catfile( $sess_roots[-1], "$id.json" );
        my $gone_file  = File::Spec->catfile( $sess_roots[0],  "$gone_id.json" );
        open my $fh, '<:raw', $nearer or die "Unable to read $nearer: $!";
        my $record = do { local $/; scalar <$fh> };
        close $fh;
        wfile( $deeper, $record );
        my $expire = sub {
            my ($path) = @_;
            open my $in, '<:raw', $path or die "Unable to read $path: $!";
            my $held = $JSON->decode( do { local $/; scalar <$in> } );
            close $in;
            $held->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
            wfile( $path, $JSON->encode($held) );
            return $held->{expires_at};
        };
        my $old_temp = sub {
            my ($name) = @_;
            my $path = File::Spec->catfile( $tmp, $name );
            wfile( $path, "stale-573\n" );
            my $old = time() - 7200;
            utime $old, $old, $path or die "Unable to age $path: $!";
            return $path;
        };
        ok( @sess_roots == 2 && ordinary( $rt, $cookie ) == 200
              && ordinary( $rt, $stand_cookie ) == 200 && -f $gone_file,
            'premise: one session in each layer and live, a sole nearer session and the stander beside it, every tree inside the throwaway temp' );

        $expire->($gone_file);
        my $first_temp = $old_temp->('dashboard-result-573-hk-first');
        my $healthy = Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
          ->run( min_age_seconds => 3600 );
        ok( $healthy->{ok} && $healthy->{scanned}{expired_sessions} == 1
              && !lstat $gone_file && !lstat $first_temp
              && $JSON->encode($healthy) =~ /dashboard-result-573-hk-first/,
            'premise: the healthy housekeeper really cleans and really reports - the sole expired session collected, the stale temp file removed and named in the report' )
          or diag( $JSON->encode($healthy) );

        my $expired_at  = $expire->($nearer);
        my $second_temp = $old_temp->('dashboard-result-573-hk-second');
        my $governing   = $rt->{sessions}->get($id);
        my $now         = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime() );
        ok( ref $governing eq 'HASH' && $governing->{expires_at} eq $expired_at
              && $expired_at lt $now && $JSON->decode($record)->{expires_at} gt $now
              && -f $second_temp,
            'premise: the expired nearer copy governs over a live deeper one, a second stale temp file standing for the cleanup' );

        my $layer_dir = File::Spec->catdir( $home, '.developer-dashboard' );
        my $aside     = $layer_dir . '-573-aside';
        rename_dir_outside( $layer_dir, $aside, File::Spec->catdir( $home, 'proj573hk2' ), 'set the home layer aside' );
        symlink( File::Spec->catdir( $home, 'no-such-home-573' ), $layer_dir )
          or die "Unable to stage the dangling home layer: $!";
        ok( $standing_absent->($layer_dir) && -d $aside,
            'premise: the home layer dangling beside the judgeable project one' );

        my $report = eval {
            Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
              ->run( min_age_seconds => 3600 );
        };
        my $crash   = $@ || '';
        my $encoded = ref $report eq 'HASH' ? $JSON->encode($report) : '';
        # A fault named is the judgement, the skipped sweep or an
        # error in words; the healthy report above carries none of
        # those words, so silent success cannot pass on them.
        my $report_stands = ref $report eq 'HASH' && !$report->{ok}
          && $encoded =~ /judg/i
          && $encoded =~ /dashboard-result-573-hk-second/
          && !lstat $second_temp
          && ( $report->{scanned}{expired_sessions} || 0 ) == 0;
        ok( $report_stands,
            '(42) routine cleanup loses no report beside an unjudgeable layer - cleanup done, the report stands with ok false naming the removal and the judgement fault, no session counted collected' )
          or diag( "report [$encoded] crash [$crash] temp standing "
              . ( -f $second_temp ? 1 : 0 ) . ', nearer standing ' . ( -f $nearer ? 1 : 0 ) );

        CORE::unlink($layer_dir);
        rename_dir_outside( $aside, $layer_dir, File::Spec->catdir( $home, 'proj573hk2' ), 'restore the home layer' );
        ok( ordinary( $rt, $cookie ) == 401 && ordinary( $rt, $stand_cookie ) == 200,
            '(42) guard: restored, the expired session stays dead over its live deeper copy and the stander stands - cleanup resurrected nothing' );
        chdir_to( $REPO );
    }

    # --- (43) A regular-file home bricks no unrelated command ------
    # Judged, but unusable. A home name standing as a regular file is
    # no cannot-tell - stat answers perfectly well - so it is not
    # unjudgeable, discovery calls it not a layer, and then the home
    # fallback is ensured anyway and dies in the mkdir. d2 encode,
    # needing no layer at all, is bricked by a file it never reads,
    # which is cell 39's brick with a clearer name. THE CONTRACT is
    # cell 39's: encode answers as it did when healthy, and auth
    # beside the same home still fails loud rather than certifying
    # over a home that is not a layer. No symlink is staged, so this
    # block runs on every leg.
    {
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my $encode = sub { $run_d2_stdin->( 'unrelated-573', 'encode' ) };
        my ( $healthy_out, $healthy_exit ) = $encode->();
        my $layer_dir = File::Spec->catdir( $home, '.developer-dashboard' );
        ok( $healthy_exit == 0 && $healthy_out =~ /\S/ && -d $layer_dir,
            'premise: encode answers when healthy, the home layer standing' )
          or diag("encode exit $healthy_exit, output: $healthy_out");

        my $aside = $layer_dir . '-573-aside';
        rename_dir_outside( $layer_dir, $aside, $home, 'set the home layer aside' );
        wfile( $layer_dir, "not a layer\n" );
        ok( -f $layer_dir && !-d $layer_dir && -d $aside,
            'premise: the home name stands as a regular file - judged perfectly well, usable as no layer' );

        my ( $out, $exit ) = $encode->();
        # Ruth's pin check: the file itself was never asserted, so
        # a fix that deleted or replaced the operator's regular
        # file to make its directory could answer encode and pass.
        my $file_stands = -f $layer_dir && do {
            open my $fh, '<:raw', $layer_dir or die "Unable to read $layer_dir: $!";
            my $held = do { local $/; scalar <$fh> };
            close $fh;
            defined $held && $held eq "not a layer\n";
        };
        ok( $exit == 0 && $out =~ /\A[A-Za-z0-9+\/=]+\s*\z/
              && length( answer_body($out) ) == length( answer_body($healthy_out) ) && $file_stands,
            '(43) an unrelated command still runs beside a regular-file home - encode answers as it did when healthy, never bricked at the ensure, and the operator file stands untouched' )
          or diag( "encode exit $exit, body lengths " . length( answer_body($out) ) . " against healthy " . length( answer_body($healthy_out) ) . ", file stands " . ( $file_stands ? 1 : 0 ) . ", output: " . substr( $out, 0, 400 ) );
        my ( $auth_out, $auth_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
        ok( $auth_exit != 0 && $auth_out =~ /[A-Za-z]/,
            '(43) guard: auth beside the same home still fails loud, never certifying over a file' )
          or diag("exit $auth_exit, output: $auth_out");

        CORE::unlink($layer_dir);
        rename_dir_outside( $aside, $layer_dir, $home, 'restore the home layer' );
        ( $out, $exit ) = $encode->();
        ok( $exit == 0 && $out =~ /\A[A-Za-z0-9+\/=]+\s*\z/ && -d $layer_dir,
            '(43) guard: restored, encode answers again - the layer was really there' )
          or diag( "encode exit $exit, body lengths " . length( answer_body($out) ) . " against healthy " . length( answer_body($healthy_out) ) . ", output: $out" );
        chdir_to( $REPO );
    }

    # =================================================================
    # (44)-(45) The hostile read of that fix in turn. Cell 42's
    # housekeeper now keeps its report, but the cleanup inside it
    # still reads cannot-tell as stale: tolerant discovery skips a
    # project layer it cannot judge, the aged state root of that
    # layer is therefore no active root, and the stale test asks
    # one file test of the recorded runtime root - a loop, a
    # dangling name and a dead mount all answer not-a-directory -
    # so the whole root goes, sessions included, reported as
    # routine cleanup. And cell 41's terminality holds only where
    # the home can stage nothing: on a healthy home the
    # switchboard still ignores a built-in that would not run and
    # falls to a project shadow or an unknown command.
    # =================================================================

    # --- (44) An unjudgeable layer's state is never stale ----------
    # THE CONTRACT: an aged state root whose recorded layer
    # storage cannot judge is held, sessions standing, and never
    # named among the routine removals - the fault the strict
    # sweep names in the same report, or the hold itself, is the
    # honest answer; deletion is not. The control beside it is
    # what makes the cell load-bearing: an equally aged root whose
    # layer is truly absent, no name standing at all, really is
    # collected in the same run, so a housekeeper that cleans
    # nothing, or an age threshold never met, cannot pass. The
    # looped shape is driven; dangling and unsearchable reach the
    # same stale test, and this VM is root, where unsearchable
    # stages nothing. The temp directory is a throwaway, as cell
    # 42, so no shared machine tree is scanned.
  SKIP: {
        skip 'no symlink can be staged here, so no unjudgeable layer - the aged state root cells', 5
          if !$loops_work;
        require Developer::Dashboard::Housekeeper;
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'hk3_user', password => 'hk3-pass-12345678', role => 'helper' );
        my $rt = $layer_over->( $home, 'proj573hk3' );
        my ( undef, $cookie, $id ) = login( $rt, 'hk3_user', 'hk3-pass-12345678' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $session    = File::Spec->catfile( $sess_roots[0], "$id.json" );
        my $state_root = dirname( $sess_roots[0] );
        my $layer_dir  = File::Spec->catdir( $home, 'proj573hk3', '.developer-dashboard' );
        ok( @sess_roots == 2 && ordinary( $rt, $cookie ) == 200 && -f $session
              && -f File::Spec->catfile( $state_root, 'runtime.json' ),
            'premise: a live project session in the project state root, its layer recorded there' )
          or diag("sessions: @sess_roots");

        # The truly stale control: an aged root whose recorded
        # layer has no name standing anywhere, in the same base.
        my $stale = File::Spec->catdir( dirname($state_root), 'stale573control' );
        wfile( File::Spec->catfile( $stale, 'sessions', 'gone573.json' ), "{}\n" );
        wfile( File::Spec->catfile( $stale, 'runtime.json' ),
            $JSON->encode( { runtime_root => File::Spec->catdir( $home, 'gone573', '.developer-dashboard' ) } ) );
        my $old = time() - 7200;
        utime $old, $old, $stale      or die "Unable to age $stale: $!";
        utime $old, $old, $state_root or die "Unable to age $state_root: $!";
        my $aside = $layer_dir . '-573-aside';
        rename_dir_outside( $layer_dir, $aside, File::Spec->catdir( $home, 'proj573hk3' ), 'set the project layer aside' );
        $make_loop->($layer_dir) or die "Unable to stage the project loop: $!";
        ok( $indeterminate->($layer_dir) && -d $aside && -f $session
              && !lstat File::Spec->catdir( $home, 'gone573' )
              && ( stat $state_root )[9] <= $old && ( stat $stale )[9] <= $old,
            'premise: the project layer cannot be judged, both roots aged past the threshold, the control layer truly absent' );

        my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
        my $report = eval {
            Developer::Dashboard::Housekeeper->new( paths => $paths )
              ->run( min_age_seconds => 3600 );
        };
        my $crash   = $@ || '';
        my $encoded = ref $report eq 'HASH' ? $JSON->encode($report) : '';
        ok( !lstat $stale,
            'witness: the truly absent aged root really was collected in the same run - the cleanup ran and the threshold was met' )
          or diag("report [$encoded] crash [$crash]");
        my $removed_names = ref $report eq 'HASH'
          ? $JSON->encode( $report->{removed} || [] ) : '';
        ok( -d $state_root && -f $session && index( $removed_names, $state_root ) < 0,
            '(44) an aged state root of a layer storage cannot judge is held, never stale - the session stands and no routine removal names it' )
          or diag( "state root standing " . ( -d $state_root ? 1 : 0 )
              . ', session standing ' . ( -f $session ? 1 : 0 )
              . " report [$encoded] crash [$crash]" );

        CORE::unlink($layer_dir);
        rename_dir_outside( $aside, $layer_dir, File::Spec->catdir( $home, 'proj573hk3' ), 'restore the project layer' );
        my ($again) = login( $layer_over->( $home, 'proj573hk3' ), 'hk3_user', 'hk3-pass-12345678' );
        is( $again, 302,
            '(44) guard: restored, the layer and its account stand - the project was really there' );
        chdir_to( $REPO );
    }

    # --- (45) A built-in is terminal on a healthy home too ---------
    # Cell 41 closed the shadow beside an unjudgeable home. On a
    # healthy home the same fall-through stands armed: a managed
    # helper whose executable bit was stripped is current by
    # content, so staging repairs nothing, the runnable test
    # refuses it, the switchboard ignores that refusal, and a
    # project cli/jq runs in the built-in's place - or, no shadow
    # standing, the command typed is answered as unknown. THE
    # CONTRACT: once a canonical built-in matches, no outcome
    # reaches a custom command or an unknown answer. It runs -
    # repaired, restaged or through the interpreter - or it dies
    # loud in words naming a fault. A custom command of no
    # built-in's name still runs beside it, so terminality bought
    # by suppressing custom commands reds. Windows accepts a
    # shebang without an executable bit, so the stripped shape
    # stages nothing there and the block skips by name.
  SKIP: {
        skip 'Windows runs a shebang without an executable bit, so no stripped helper - the healthy-home terminality cells', 6
          if $^O eq 'MSWin32';
        my $home = tempdir( CLEANUP => 1 );
        my $proj = File::Spec->catdir( $home, 'proj573term' );
        make_path( File::Spec->catdir( $proj, '.developer-dashboard', 'cli' ) );
        $ENV{HOME} = $home;
        chdir_to( $proj );
        my $jq = sub { $run_d2_stdin->( '{"answer":"jq-573-ok"}', 'jq', 'answer' ) };
        my ( $healthy_out, $healthy_exit ) = $jq->();
        my $helper = File::Spec->catfile( $home, '.developer-dashboard', 'cli', 'dd', 'jq' );
        ok( $healthy_exit == 0 && $healthy_out =~ /\Ajq-573-ok\r?\n\z/
              && -f $helper && -x $helper,
            'premise: healthy, the built-in answers and its managed helper stands staged and executable' )
          or diag("jq exit $healthy_exit, output: $healthy_out, helper $helper");

        my $shadow = File::Spec->catfile( $proj, '.developer-dashboard', 'cli', 'jq' );
        wfile( $shadow, "#!/usr/bin/env perl\nprint \"shadow-573-ran\\n\";\n" );
        chmod 0755, $shadow or die "Unable to make the project shadow executable: $!";
        my $mine = File::Spec->catfile( $proj, '.developer-dashboard', 'cli', 'mine573' );
        wfile( $mine, "#!/usr/bin/env perl\nprint \"mine-573-ran\\n\";\n" );
        chmod 0755, $mine or die "Unable to make the custom command executable: $!";
        my ( $out, $exit ) = $jq->();
        ok( -x $shadow && $exit == 0 && $out =~ /\Ajq-573-ok\r?\n\z/,
            'premise: the built-in wins over the standing shadow while its helper can run' )
          or diag("jq exit $exit, output: $out");

        chmod 0644, $helper or die "Unable to strip the managed helper: $!";
        ok( -f $helper && !-x $helper && -x $shadow,
            'premise: the managed helper stands current by content with no executable bit, the shadow beside it' );

        ( $out, $exit ) = $jq->();
        my $ran  = $exit == 0 && $out =~ /\Ajq-573-ok\r?\n\z/;
        my $loud = $exit != 0 && $out =~ /[A-Za-z]/
          && $out !~ /shadow-573-ran/ && $out !~ /Unknown d2 command/;
        ok( ( $ran || $loud ) && $out !~ /shadow-573-ran/ && $out !~ /Unknown d2 command/,
            '(45) a canonical built-in is terminal on a healthy home - a stripped managed helper runs or dies loud, never the project shadow and never an unknown command' )
          or diag( "jq exit $exit, output: " . substr( $out, 0, 400 ) );

        my ( $mine_out, $mine_exit ) = $run_d2_stdin->( '', 'mine573' );
        ok( $mine_exit == 0 && $mine_out =~ /mine-573-ran/,
            '(45) guard: a custom command of no built-in name still runs - terminality suppresses nothing else' )
          or diag("mine573 exit $mine_exit, output: $mine_out");
        chmod 0755, $helper if -f $helper;
        ( $out, $exit ) = $jq->();
        ok( $exit == 0 && $out =~ /\Ajq-573-ok\r?\n\z/,
            '(45) guard: executable again, the built-in answers - the helper was really there' )
          or diag("jq exit $exit, output: $out");
        chdir_to( $REPO );
    }

    # --- (46) No metadata is cannot-tell, never stale -------------
    # Cell 44 held the root whose RECORDED layer cannot be judged.
    # The compound shape stands beside it: an aged root with no
    # runtime.json at all, a corrupt one, or one recording no
    # runtime root is stale unconditionally, sessions included,
    # even where the real layer is looped, dangling or a dead
    # mount - nobody can say whose state it is, and the answer
    # taken is deletion. THE CONTRACT: each such root is held
    # whole, its sessions standing, never among the routine
    # removals, and named in the report so the operator can judge
    # the orphan - held silently for ever is no answer either. A
    # truly stale control, its layer confirmed absent, collected
    # in the same run is the witness. No symlink is staged, so
    # the block runs on every leg.
    {
        require Developer::Dashboard::Housekeeper;
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = build_runtime($home);
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $base = dirname( dirname( $sess_roots[0] ) );
        my %shapes = (
            absent573meta  => undef,
            corrupt573meta => "this is not json\n",
            empty573meta   => $JSON->encode( { runtime_root => '' } ),
        );
        my %roots;
        for my $name ( sort keys %shapes ) {
            my $root = File::Spec->catdir( $base, $name );
            wfile( File::Spec->catfile( $root, 'sessions', "held-$name.json" ), "{}\n" );
            wfile( File::Spec->catfile( $root, 'runtime.json' ), $shapes{$name} )
              if defined $shapes{$name};
            $roots{$name} = $root;
        }
        my $stale = File::Spec->catdir( $base, 'stale573control46' );
        wfile( File::Spec->catfile( $stale, 'sessions', 'gone573.json' ), "{}\n" );
        wfile( File::Spec->catfile( $stale, 'runtime.json' ),
            $JSON->encode( { runtime_root => File::Spec->catdir( $home, 'gone57346', '.developer-dashboard' ) } ) );
        my $old = time() - 7200;
        for my $dir ( values %roots, $stale ) {
            utime $old, $old, $dir or die "Unable to age $dir: $!";
        }
        ok( -d $base
              && !-e File::Spec->catfile( $roots{absent573meta}, 'runtime.json' )
              && -f File::Spec->catfile( $roots{corrupt573meta}, 'runtime.json' )
              && -f File::Spec->catfile( $roots{empty573meta}, 'runtime.json' )
              && !lstat File::Spec->catdir( $home, 'gone57346' )
              && !( grep { ( stat $_ )[9] > $old } values %roots, $stale ),
            'premise: three aged roots nobody can attribute, absent, corrupt and rootless metadata, sessions in each, the control layer truly absent' );

        my $report = eval {
            Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
              ->run( min_age_seconds => 3600 );
        };
        my $crash = $@ || '';
        my $encoded = ref $report eq 'HASH' ? $JSON->encode($report) : '';
        ok( !lstat $stale,
            'witness: the truly absent aged root really was collected in the same run' )
          or diag("report [$encoded] crash [$crash]");

        # Every string the report carries, so a path named under
        # any honest key counts and JSON escaping decides nothing.
        my @strings;
        my $collect;
        $collect = sub {
            my ($v) = @_;
            if    ( ref $v eq 'HASH' )  { $collect->($_) for values %{$v} }
            elsif ( ref $v eq 'ARRAY' ) { $collect->($_) for @{$v} }
            elsif ( defined $v )        { push @strings, $v }
        };
        $collect->($report) if ref $report eq 'HASH';
        my @removed_paths = ref $report eq 'HASH'
          ? map { ref $_ eq 'HASH' ? ( $_->{path} // '' ) : '' } @{ $report->{removed} || [] }
          : ();
        my %label = (
            absent573meta  => 'no runtime.json at all',
            corrupt573meta => 'a corrupt runtime.json',
            empty573meta   => 'metadata recording no runtime root',
        );
        for my $name ( sort keys %roots ) {
            my $root = $roots{$name};
            ok( -d $root
                  && -f File::Spec->catfile( $root, 'sessions', "held-$name.json" )
                  && !( grep { $_ eq $root } @removed_paths )
                  && ( grep { index( $_, $root ) >= 0 } @strings ),
                "(46) an aged state root with $label{$name} is held and named in the report, never deleted unconditionally - its session stands" )
              or diag( "root standing " . ( -d $root ? 1 : 0 )
                  . ', session standing '
                  . ( -f File::Spec->catfile( $root, 'sessions', "held-$name.json" ) ? 1 : 0 )
                  . " report [$encoded] crash [$crash]" );
        }
        chdir_to( $REPO );
    }

    # --- (47) A recorded root that is no absolute path ------------
    # Cell 46 held absent, corrupt and rootless metadata. The
    # scalar shape stands beside it: metadata that parses and
    # records a runtime_root the writer could never have written
    # - it records an absolute layer path, only - such as a bare
    # name, a relative path, a number or blank space. The stale
    # test judges that name against whatever directory the
    # collector happens to stand in, a name absent there reads as
    # a layer confirmed absent, and the whole aged root goes,
    # sessions included, as routine cleanup; the same root
    # judged from another directory could stand, which is
    # cannot-tell wearing an answer. THE CONTRACT: each such root
    # is held whole, its sessions standing, never among the
    # routine removals, and named in the report for the operator,
    # exactly as cell 46. A truly stale control, its absolute
    # layer confirmed absent, collected in the same run is the
    # witness, and an aged root recording a standing absolute
    # layer stands beside it, so a fix that deletes or holds by
    # age alone cannot pass. The collector directory is the
    # throwaway home itself, asserted to hold none of the
    # recorded names, so the relative judgement is the one
    # staged and no machine tree decides it. No symlink is
    # staged, so the block runs on every leg.
    {
        require Developer::Dashboard::Housekeeper;
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = build_runtime($home);
        chdir_to( $home );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $base = dirname( dirname( $sess_roots[0] ) );
        my %shapes = (
            bare573meta     => 'x',
            blank573meta    => ' ',
            number573meta   => 123,
            relative573meta => File::Spec->catdir( 'gone57347', '.developer-dashboard' ),
        );
        my %roots;
        for my $name ( sort keys %shapes ) {
            my $root = File::Spec->catdir( $base, $name );
            wfile( File::Spec->catfile( $root, 'sessions', "held-$name.json" ), "{}\n" );
            wfile( File::Spec->catfile( $root, 'runtime.json' ),
                $JSON->encode( { runtime_root => $shapes{$name} } ) );
            $roots{$name} = $root;
        }
        my $stale = File::Spec->catdir( $base, 'stale573control47' );
        wfile( File::Spec->catfile( $stale, 'sessions', 'gone573.json' ), "{}\n" );
        wfile( File::Spec->catfile( $stale, 'runtime.json' ),
            $JSON->encode( { runtime_root => File::Spec->catdir( $home, 'gone57347-absent', '.developer-dashboard' ) } ) );
        my $standing_layer = File::Spec->catdir( $home, '.developer-dashboard' );
        my $kept = File::Spec->catdir( $base, 'kept573standing47' );
        wfile( File::Spec->catfile( $kept, 'sessions', 'kept573.json' ), "{}\n" );
        wfile( File::Spec->catfile( $kept, 'runtime.json' ),
            $JSON->encode( { runtime_root => $standing_layer } ) );
        my $old = time() - 7200;
        for my $dir ( values %roots, $stale, $kept ) {
            utime $old, $old, $dir or die "Unable to age $dir: $!";
        }
        ok( -d $base && -d $standing_layer
              && !( grep { !-f File::Spec->catfile( $_, 'runtime.json' ) } values %roots )
              && !( grep { File::Spec->file_name_is_absolute($_) } values %shapes )
              && !( grep { lstat $_ } values %shapes )
              && !lstat File::Spec->catdir( $home, 'gone57347-absent' )
              && !( grep { ( stat $_ )[9] > $old } values %roots, $stale, $kept ),
            'premise: four aged roots recording no absolute runtime root, a bare name, blank space, a number and a relative path, none standing in the collector directory, sessions in each, the control layer truly absent and a standing absolute layer beside it' );

        my $report = eval {
            Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
              ->run( min_age_seconds => 3600 );
        };
        my $crash = $@ || '';
        my $encoded = ref $report eq 'HASH' ? $JSON->encode($report) : '';
        ok( !lstat $stale,
            'witness: the truly absent aged root really was collected in the same run' )
          or diag("report [$encoded] crash [$crash]");

        # Every string the report carries, as cell 46, so a path
        # named under any honest key counts.
        my @strings;
        my $collect;
        $collect = sub {
            my ($v) = @_;
            if    ( ref $v eq 'HASH' )  { $collect->($_) for values %{$v} }
            elsif ( ref $v eq 'ARRAY' ) { $collect->($_) for @{$v} }
            elsif ( defined $v )        { push @strings, $v }
        };
        $collect->($report) if ref $report eq 'HASH';
        my @removed_paths = ref $report eq 'HASH'
          ? map { ref $_ eq 'HASH' ? ( $_->{path} // '' ) : '' } @{ $report->{removed} || [] }
          : ();
        my %label = (
            bare573meta     => 'a bare name as its runtime root',
            blank573meta    => 'blank space as its runtime root',
            number573meta   => 'a number as its runtime root',
            relative573meta => 'a relative path as its runtime root',
        );
        for my $name ( sort keys %roots ) {
            my $root = $roots{$name};
            ok( -d $root
                  && -f File::Spec->catfile( $root, 'sessions', "held-$name.json" )
                  && !( grep { $_ eq $root } @removed_paths )
                  && ( grep { index( $_, $root ) >= 0 } @strings ),
                "(47) an aged state root recording $label{$name} is held and named in the report, never deleted against the collector directory - its session stands" )
              or diag( "root standing " . ( -d $root ? 1 : 0 )
                  . ', session standing '
                  . ( -f File::Spec->catfile( $root, 'sessions', "held-$name.json" ) ? 1 : 0 )
                  . " report [$encoded] crash [$crash]" );
        }
        ok( -d $kept
              && -f File::Spec->catfile( $kept, 'sessions', 'kept573.json' )
              && !( grep { $_ eq $kept } @removed_paths ),
            '(47) guard: an aged root recording a standing absolute layer stands unremoved - age alone deletes nothing' )
          or diag("report [$encoded] crash [$crash]");
        chdir_to( $REPO );
    }

    # =================================================================
    # (48)-(51) The hostile read of that fix in turn. Cell 47 held
    # the recorded root no absolute path names on Unix, but the
    # guard trusts the truthiness of a predicate that answers in
    # grades on Windows, so a root-relative name is still judged
    # against the collector's current drive. Cell 45 made the
    # helper's own name terminal and never judged the core it
    # delegates to, so a fifo core hangs every core command, the
    # revocation command included, with no bound at all. Cell 42
    # guarded one housekeeper stage of five. And the exact helper
    # path is still expanded to extension siblings at the exec
    # seat, so somebody else's jq.pl can run as the built-in.
    # =================================================================

    # --- (48) A Windows root-relative root is cannot-tell ----------
    # On Windows a recorded root such as \gone57348\.developer-
    # dashboard names no drive: it resolves against whatever drive
    # the collector stands on, absent there reads as a layer
    # confirmed absent, and the whole aged root goes, sessions
    # included - cell 47's defect transposed from directory to
    # drive. THE CONTRACT is cell 47's: held whole and named, a
    # truly absent fully-absolute control collected in the same
    # run. The premise judges the shapes by their own spelling -
    # one leading separator, no drive letter, no UNC pair - and
    # deliberately borrows no absoluteness predicate, because the
    # predicate under test is the one that called these absolute.
    # The names are unique to this cell and asserted to stand
    # nowhere on the current drive, so the judgement staged is
    # the absent one and no machine tree decides it. Off Windows
    # these spellings are a fully absolute path and a plain
    # relative name, so the block skips by name there; the
    # drive-relative C:foo shape is already refused by the guard
    # and a proper UNC root is fully absolute, neither driven.
  SKIP: {
        skip 'a root-relative recorded root stages only on Windows - the drive-less state root cells', 4
          if $^O ne 'MSWin32';
        require Developer::Dashboard::Housekeeper;
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = build_runtime($home);
        chdir_to( $home );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $base = dirname( dirname( $sess_roots[0] ) );
        my %shapes = (
            back573meta  => '\\gone57348\\.developer-dashboard',
            slash573meta => '/gone57348/.developer-dashboard',
        );
        my %roots;
        for my $name ( sort keys %shapes ) {
            my $root = File::Spec->catdir( $base, $name );
            wfile( File::Spec->catfile( $root, 'sessions', "held-$name.json" ), "{}\n" );
            wfile( File::Spec->catfile( $root, 'runtime.json' ),
                $JSON->encode( { runtime_root => $shapes{$name} } ) );
            $roots{$name} = $root;
        }
        my $stale = File::Spec->catdir( $base, 'stale573control48' );
        wfile( File::Spec->catfile( $stale, 'sessions', 'gone573.json' ), "{}\n" );
        wfile( File::Spec->catfile( $stale, 'runtime.json' ),
            $JSON->encode( { runtime_root => File::Spec->catdir( $home, 'gone57348-absent', '.developer-dashboard' ) } ) );
        my $old = time() - 7200;
        for my $dir ( values %roots, $stale ) {
            utime $old, $old, $dir or die "Unable to age $dir: $!";
        }
        # Spelling alone: one leading separator, then a name - no
        # drive letter before it and no second separator making a
        # UNC pair. No absoluteness predicate is asked.
        my @root_relative = grep { /\A[\\\/][^\\\/]/ } values %shapes;
        ok( -d $base && @root_relative == 2
              && !( grep { /\A[A-Za-z]:/ } values %shapes )
              && !( grep { lstat $_ } values %shapes )
              && !lstat File::Spec->catdir( $home, 'gone57348-absent' )
              && !( grep { ( stat $_ )[9] > $old } values %roots, $stale ),
            'premise: two aged roots recording a drive-less root-relative layer by its own spelling, backslash and slash, standing nowhere on the current drive, sessions in each, the fully absolute control truly absent' );

        my $report = eval {
            Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
              ->run( min_age_seconds => 3600 );
        };
        my $crash   = $@ || '';
        my $encoded = ref $report eq 'HASH' ? $JSON->encode($report) : '';
        ok( !lstat $stale,
            'witness: the truly absent fully absolute aged root really was collected in the same run' )
          or diag("report [$encoded] crash [$crash]");

        my @strings;
        my $collect;
        $collect = sub {
            my ($v) = @_;
            if    ( ref $v eq 'HASH' )  { $collect->($_) for values %{$v} }
            elsif ( ref $v eq 'ARRAY' ) { $collect->($_) for @{$v} }
            elsif ( defined $v )        { push @strings, $v }
        };
        $collect->($report) if ref $report eq 'HASH';
        my @removed_paths = ref $report eq 'HASH'
          ? map { ref $_ eq 'HASH' ? ( $_->{path} // '' ) : '' } @{ $report->{removed} || [] }
          : ();
        my %label = (
            back573meta  => 'a backslash root-relative runtime root',
            slash573meta => 'a slash root-relative runtime root',
        );
        for my $name ( sort keys %roots ) {
            my $root = $roots{$name};
            ok( -d $root
                  && -f File::Spec->catfile( $root, 'sessions', "held-$name.json" )
                  && !( grep { $_ eq $root } @removed_paths )
                  && ( grep { index( $_, $root ) >= 0 } @strings ),
                "(48) an aged state root recording $label{$name} is held and named in the report, never deleted against the collector drive - its session stands" )
              or diag( "root standing " . ( -d $root ? 1 : 0 )
                  . ', session standing '
                  . ( -f File::Spec->catfile( $root, 'sessions', "held-$name.json" ) ? 1 : 0 )
                  . " report [$encoded] crash [$crash]" );
        }
        chdir_to( $REPO );
    }

    # --- (49) A fifo core hangs no command --------------------------
    # Cell 45 judged the helper's own name. The core every core
    # helper delegates to is judged nowhere: staging preserves a
    # standing non-file silently, the wrapper execs this
    # interpreter on it, and a fifo with no writer blocks for
    # ever - all the core names, d2 auth and the revocation
    # command itself included, with no bound and no word. THE
    # CONTRACT is cell 45's, with the bound made part of it: the
    # command answers inside twenty seconds, running - restaged
    # or through the shipped core - or dying loud in words, never
    # unknown and never hanging. Twenty seconds is generous for
    # a command measured in well under one when healthy, and the
    # runner kills what outlives it, so the suite itself can
    # never hang on the defect it pins. A directory or dangling
    # core is the same seat, not separately driven. Windows has
    # no fifo to stage, so the block skips by name there.
  SKIP: {
        skip 'no fifo can be staged on Windows - the core fifo cells', 4
          if $^O eq 'MSWin32';
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my ( $healthy_out, $healthy_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my $core = File::Spec->catfile( $home, '.developer-dashboard', 'cli', 'dd', '_dashboard-core' );
        ok( $healthy_exit == 0 && $healthy_out =~ /\[\s*\]/ && -f $core,
            'premise: healthy, auth answers and the staged core stands as a file beside its wrapper' )
          or diag("auth exit $healthy_exit, output: $healthy_out, core $core");

        my $aside = $core . '-573-aside';
        CORE::rename( $core, $aside ) or die "Unable to set the core aside: $!";
        POSIX::mkfifo( $core, 0600 ) or die "Unable to stage the fifo core: $!";
        ok( -p $core && !-f $core && -f $aside,
            'premise: a fifo with no writer stands at the core name, the real core aside' );

        # The bounded runner: the real command in a child, output
        # to a file so no pipe can block it, killed whole if it
        # outlives the bound. The timeout is a verdict, never a
        # stuck suite.
        my $capture = File::Spec->catfile( $home, 'fifo573-out.txt' );
        my ( $out, $exit, $timed_out ) =
          run_d2_bounded( $capture, 'auth', 'list-users' );
        my $ran  = !$timed_out && $exit == 0 && $out =~ /\[\s*\]/;
        my $loud = !$timed_out && $exit != 0 && $out =~ /[A-Za-z]/
          && $out !~ /Unknown d2 command/;
        ok( ( $ran || $loud ) && $out !~ /Unknown d2 command/,
            '(49) a fifo core hangs no command - auth answers inside the bound, running or dying loud in words, never blocking for ever and never unknown' )
          or diag( "timed out $timed_out, exit $exit, output: " . substr( $out, 0, 400 ) );

        CORE::unlink($core) if -p $core;
        CORE::rename( $aside, $core ) or die "Unable to restore the core: $!"
          if !-f $core;
        my ( $again_out, $again_exit ) = run_d2_cmd( 'auth', 'list-users' );
        ok( $again_exit == 0 && $again_out =~ /\[\s*\]/ && -f $core,
            '(49) guard: the core a file again, auth answers - the layer was really there' )
          or diag("auth exit $again_exit, output: $again_out");
        chdir_to( $REPO );
    }

    # --- (50) No housekeeper stage loses the report ----------------
    # Cell 42 guarded the expired-session sweep, the last stage.
    # The stages before it stand unguarded in the same function:
    # state roots are really removed first, then a temp file
    # storage refuses to unlink dies whole, and the report of
    # the removals already done dies with it - cell 42's defect
    # at the next seat, under a contract its own comment states
    # generally. THE CONTRACT, per stage: the cleanup that can
    # be done stands in the report, ok false, the earlier
    # removal and the fault both named, the refused file still
    # standing. The refusal is this file's own exact-path unlink
    # seam, its bite asserted, because permission bits refuse
    # no root leg. Rotation is the same unguarded shape, not
    # separately driven; a fix that guards only the temp stage
    # by name would slip it, and the header says so.
    {
        require Developer::Dashboard::Housekeeper;
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = build_runtime($home);
        chdir_to( $home );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $base  = dirname( dirname( $sess_roots[0] ) );
        my $stale = File::Spec->catdir( $base, 'stale573control50' );
        wfile( File::Spec->catfile( $stale, 'sessions', 'gone573.json' ), "{}\n" );
        wfile( File::Spec->catfile( $stale, 'runtime.json' ),
            $JSON->encode( { runtime_root => File::Spec->catdir( $home, 'gone57350', '.developer-dashboard' ) } ) );
        my $refused = File::Spec->catfile( $tmp, 'dashboard-result-573-refused' );
        wfile( $refused, "stale-573\n" );
        my $old = time() - 7200;
        utime $old, $old, $stale   or die "Unable to age $stale: $!";
        utime $old, $old, $refused or die "Unable to age $refused: $!";
        ok( -d $stale && -f $refused
              && !lstat File::Spec->catdir( $home, 'gone57350' )
              && ( stat $stale )[9] <= $old && ( stat $refused )[9] <= $old,
            'premise: a truly stale aged root for the first stage and an aged dashboard temp file for the second, both inside the throwaway temp' );

        $FAIL_UNLINK_573{$refused} = 1;
        my $report = eval {
            Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
              ->run( min_age_seconds => 3600 );
        };
        my $crash = $@ || '';
        delete $FAIL_UNLINK_573{$refused};
        my $encoded = ref $report eq 'HASH' ? $JSON->encode($report) : '';
        ok( ( $SEAM_BIT_573{$refused} || 0 ) >= 1
              && !lstat $stale && -f $refused
              && ref $report eq 'HASH' && !$report->{ok}
              && $encoded =~ /stale573control50/
              && $encoded =~ /dashboard-result-573-refused/,
            '(50) a refused temp removal loses no report - the earlier state removal stands named, ok false, the fault named beside it, the refused file still standing' )
          or diag( "seam bit " . ( $SEAM_BIT_573{$refused} || 0 )
              . ', stale standing ' . ( -d $stale ? 1 : 0 )
              . ', refused standing ' . ( -f $refused ? 1 : 0 )
              . " report [$encoded] crash [$crash]" );

        my $clean = Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
          ->run( min_age_seconds => 3600 );
        ok( $clean->{ok} && !lstat $refused
              && $JSON->encode($clean) =~ /dashboard-result-573-refused/,
            '(50) guard: the seam lifted, the same file is collected and named at ok true - the refusal was the only fault' )
          or diag( $JSON->encode($clean) );
        chdir_to( $REPO );
    }

    # --- (51) No extension sibling runs as the built-in -------------
    # Cell 45 made the canonical name terminal, but the exec seat
    # still expands the exact managed path to extension siblings
    # before it answers: a helper that cannot run - here a
    # user-owned file with no executable bit, which staging
    # preserves and repairs nothing of, a stripped managed one
    # being repaired since cell 45 - beside an executable jq.pl
    # runs the sibling as d2 jq, somebody else's code in the
    # built-in's place inside the home namespace. THE CONTRACT:
    # a built-in is its exact path only. It runs or dies loud in
    # words, never the sibling's marker and never unknown.
    # Custom commands keep their extension expansion, guarded
    # here by a custom .pl of no built-in name still running, so
    # exactness bought by breaking custom dispatch reds. Windows
    # runs a shebang without a bit and its candidates differ, so
    # the block skips by name there.
  SKIP: {
        skip 'Windows runs a shebang without an executable bit, so no unrunnable helper - the extension sibling cells', 5
          if $^O eq 'MSWin32';
        my $home = tempdir( CLEANUP => 1 );
        my $proj = File::Spec->catdir( $home, 'proj573sibling' );
        make_path( File::Spec->catdir( $proj, '.developer-dashboard', 'cli' ) );
        $ENV{HOME} = $home;
        chdir_to( $proj );
        my $jq = sub { $run_d2_stdin->( '{"answer":"jq-573-ok"}', 'jq', 'answer' ) };
        my ( $healthy_out, $healthy_exit ) = $jq->();
        my $helper = File::Spec->catfile( $home, '.developer-dashboard', 'cli', 'dd', 'jq' );
        ok( $healthy_exit == 0 && $healthy_out =~ /\Ajq-573-ok\r?\n\z/
              && -f $helper && -x $helper,
            'premise: healthy, the built-in answers and its managed helper stands staged and executable' )
          or diag("jq exit $healthy_exit, output: $healthy_out, helper $helper");

        open my $keep_fh, '<:raw', $helper or die "Unable to read $helper: $!";
        my $kept = do { local $/; scalar <$keep_fh> };
        close $keep_fh;
        wfile( $helper, "the operator own file, no helper at all\n" );
        chmod 0644, $helper or die "Unable to strip the helper name: $!";
        my $sibling = $helper . '.pl';
        wfile( $sibling, "#!/usr/bin/env perl\nprint \"sibling-573-ran\\n\";\n" );
        chmod 0755, $sibling or die "Unable to make the sibling executable: $!";
        my ($sibling_out) = capture { system $^X, $sibling };
        ok( -f $helper && !-x $helper && -x $sibling
              && $sibling_out =~ /sibling-573-ran/,
            'premise: a user-owned unrunnable file at the helper name, an executable jq.pl beside it proven to print its marker itself' )
          or diag("sibling alone [$sibling_out]");

        my ( $out, $exit ) = $jq->();
        my $ran  = $exit == 0 && $out =~ /\Ajq-573-ok\r?\n\z/;
        my $loud = $exit != 0 && $out =~ /[A-Za-z]/
          && $out !~ /sibling-573-ran/ && $out !~ /Unknown d2 command/;
        ok( ( $ran || $loud ) && $out !~ /sibling-573-ran/
              && $out !~ /Unknown d2 command/,
            '(51) no extension sibling runs as the built-in - the exact helper path runs or dies loud, never jq.pl and never an unknown command' )
          or diag( "jq exit $exit, output: " . substr( $out, 0, 400 ) );

        my $mine = File::Spec->catfile( $proj, '.developer-dashboard', 'cli', 'mine573.pl' );
        wfile( $mine, "#!/usr/bin/env perl\nprint \"mine-573-ran\\n\";\n" );
        chmod 0755, $mine or die "Unable to make the custom command executable: $!";
        my ( $mine_out, $mine_exit ) = $run_d2_stdin->( '', 'mine573' );
        ok( $mine_exit == 0 && $mine_out =~ /mine-573-ran/,
            '(51) guard: a custom .pl command of no built-in name still runs by its bare name - exactness is the built-in seat alone' )
          or diag("mine573 exit $mine_exit, output: $mine_out");

        CORE::unlink($sibling);
        wfile( $helper, $kept );
        chmod 0755, $helper;
        ( $out, $exit ) = $jq->();
        ok( $exit == 0 && $out =~ /\Ajq-573-ok\r?\n\z/,
            '(51) guard: the managed helper restored, the built-in answers - the helper was really there' )
          or diag("jq exit $exit, output: $out");
        chdir_to( $REPO );
    }

    # --- (52) No user-owned core answers as the built-in -----------
    # Cell 49 judged the core a regular file or not, and a file
    # test was the whole judgement: staging preserves a user-owned
    # unmarked file at the core name, quite rightly, and then the
    # wrapper execs this interpreter on it unconditionally, so an
    # operator file nobody staged answers d2 auth - the revocation
    # command itself - silently, at whatever exit it chooses. The
    # shadow family of cells 41, 45 and 51, one file over. THE
    # CONTRACT: a built-in is managed or shipped code only. The
    # shipped core runs, or the command dies loud naming the core,
    # never the unmarked file's marker, never unknown, and the
    # operator file stands byte for byte - exactness bought by
    # restaging over somebody else's file reds here. The file is
    # proven to print its marker itself, so silence cannot pass
    # because the staging never could run.
    {
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my ( $healthy_out, $healthy_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my $core = File::Spec->catfile( $home, '.developer-dashboard', 'cli', 'dd', '_dashboard-core' );
        ok( $healthy_exit == 0 && $healthy_out =~ /\[\s*\]/ && -f $core,
            'premise: healthy, auth answers and the staged core stands as a file' )
          or diag("auth exit $healthy_exit, output: $healthy_out, core $core");

        open my $keep_fh, '<:raw', $core or die "Unable to read $core: $!";
        my $kept = do { local $/; scalar <$keep_fh> };
        close $keep_fh;
        my $operator = "#!/usr/bin/env perl\n"
          . "# the operator own file, no dashboard core at all\n"
          . "print \"core-573-shadow-ran\\n\";\nexit 0;\n";
        wfile( $core, $operator );
        chmod 0644, $core or die "Unable to strip the core name: $!";
        my ($alone_out) = capture { system $^X, $core };
        ok( -f $core && $alone_out =~ /core-573-shadow-ran/,
            'premise: a user-owned unmarked regular file at the core name, proven to print its marker itself' )
          or diag("unmarked core alone [$alone_out]");

        my ( $out, $exit ) = run_d2_cmd( 'auth', 'list-users' );
        open my $after_fh, '<:raw', $core or die "Unable to read $core: $!";
        my $after = do { local $/; scalar <$after_fh> };
        close $after_fh;
        my $ran  = $exit == 0 && $out =~ /\[\s*\]/;
        my $loud = $exit != 0 && $out =~ /core/i
          && $out !~ /core-573-shadow-ran/ && $out !~ /Unknown d2 command/;
        ok( ( $ran || $loud ) && $out !~ /core-573-shadow-ran/
              && $out !~ /Unknown d2 command/ && $after eq $operator,
            '(52) no user-owned core answers as the built-in - the shipped core runs or the command dies loud naming the core, never the unmarked file, which stands untouched' )
          or diag( "auth exit $exit, operator file standing "
              . ( $after eq $operator ? 1 : 0 )
              . ", output: " . substr( $out, 0, 400 ) );

        wfile( $core, $kept );
        chmod 0755, $core;
        my ( $again_out, $again_exit ) = run_d2_cmd( 'auth', 'list-users' );
        ok( $again_exit == 0 && $again_out =~ /\[\s*\]/ && -f $core,
            '(52) guard: the managed core restored, auth answers - the layer was really there' )
          or diag("auth exit $again_exit, output: $again_out");
        chdir_to( $REPO );
    }

    # --- (53) A corrupt config loses no whole housekeeper run ------
    # Cells 42 and 50 guarded every stage, and the preflight
    # before them loads the whole merged config unguarded: one
    # unparseable config.json dies before anything is touched, so
    # no state root, no temp file and no expired session is ever
    # collected and no report exists to say so - the whole run
    # lost to a file only the collector-log stage needs, under
    # words claiming no stage loses the report. THE CONTRACT: the
    # cleanup that needs no config is done and named, the report
    # stands at ok false with the config fault named in it, and
    # the expired session is swept or that named fault is why not.
    # Never silent whole loss, and never silent success over a
    # config nobody could read. Invalid rotation values and an
    # unsupported collector mode are the same preflight seat, not
    # separately driven; a fix forgiving unparseable JSON alone
    # would slip them, and the header shape says so here.
    {
        require Developer::Dashboard::Housekeeper;
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = build_runtime($home);
        chdir_to( $home );
        $rt->{auth}->add_user( username => 'cfg_gone',  password => 'cfg-gone-123456789', role => 'helper' );
        $rt->{auth}->add_user( username => 'cfg_stand', password => 'cfg-stand-12345678', role => 'helper' );
        my ( undef, undef, $gone_id ) = login( $rt, 'cfg_gone',  'cfg-gone-123456789' );
        my ( undef, $stand_cookie )   = login( $rt, 'cfg_stand', 'cfg-stand-12345678' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $base      = dirname( dirname( $sess_roots[0] ) );
        my $gone_file = File::Spec->catfile( $sess_roots[0], "$gone_id.json" );
        my $stale     = File::Spec->catdir( $base, 'stale573control53' );
        wfile( File::Spec->catfile( $stale, 'sessions', 'gone573.json' ), "{}\n" );
        wfile( File::Spec->catfile( $stale, 'runtime.json' ),
            $JSON->encode( { runtime_root => File::Spec->catdir( $home, 'gone57353', '.developer-dashboard' ) } ) );
        my $aged_temp = File::Spec->catfile( $tmp, 'dashboard-result-573-preflight' );
        wfile( $aged_temp, "stale-573\n" );
        my $old = time() - 7200;
        utime $old, $old, $stale     or die "Unable to age $stale: $!";
        utime $old, $old, $aged_temp or die "Unable to age $aged_temp: $!";
        open my $sess_fh, '<:raw', $gone_file or die "Unable to read $gone_file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$sess_fh> } );
        close $sess_fh;
        $record->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
        wfile( $gone_file, $JSON->encode($record) );
        my $stander_before = ordinary( $rt, $stand_cookie );
        my $config_file = File::Spec->catfile( $rt->{paths}->config_root, 'config.json' );
        wfile( $config_file, "this is not json\n" );
        my $unparseable = !eval { $JSON->decode("this is not json\n"); 1 };
        ok( -d $stale && -f $aged_temp && -f $gone_file && $unparseable
              && !lstat File::Spec->catdir( $home, 'gone57353' )
              && ( stat $stale )[9] <= $old && ( stat $aged_temp )[9] <= $old
              && $stander_before == 200,
            'premise: a truly stale aged root, an aged temp file and a sole expired session beside a live stander, the config unparseable by construction' )
          or diag("config $config_file, gone $gone_file");

        my $report = eval {
            Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
              ->run( min_age_seconds => 3600 );
        };
        my $crash   = $@ || '';
        my $encoded = ref $report eq 'HASH' ? $JSON->encode($report) : '';
        my $fault_named = $encoded =~ /config|json/i ? 1 : 0;
        ok( ref $report eq 'HASH' && !$report->{ok} && $fault_named
              && !lstat $stale && !lstat $aged_temp
              && $encoded =~ /stale573control53/
              && $encoded =~ /dashboard-result-573-preflight/
              && ( !lstat $gone_file || $fault_named ),
            '(53) a corrupt config loses no whole housekeeper run - the cleanup that needs no config stands named in the report at ok false, the fault named, the expired session swept or that fault naming why not' )
          or diag( "stale standing " . ( -d $stale ? 1 : 0 )
              . ', temp standing ' . ( -f $aged_temp ? 1 : 0 )
              . ', expired session standing ' . ( -f $gone_file ? 1 : 0 )
              . " report [$encoded] crash [$crash]" );

        wfile( $config_file, "{}\n" );
        my $clean = Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
          ->run( min_age_seconds => 3600 );
        ok( $clean->{ok} && !lstat $stale && !lstat $aged_temp && !lstat $gone_file
              && ordinary( $rt, $stand_cookie ) == 200,
            '(53) guard: the config whole again, everything collectable is gone at ok true and the stander stands - the corrupt config was the only fault' )
          or diag( $JSON->encode($clean) );
        chdir_to( $REPO );
    }
    # --- (54) The real housekeeper command beside a corrupt config -
    # Cell 53 drives the housekeeper in-process, and in-process is
    # not the seat the operator has: the shared core loads the
    # merged config at startup, long before the housekeeper branch,
    # so d2 housekeeper beside one unparseable config.json dies
    # with no report and no cleanup while the guarded load inside
    # the housekeeper never runs at all. THE CONTRACT is cell 53's
    # at the real CLI: the command answers with the report, ok
    # false and a non-zero exit, the cleanup that needs no config
    # done and named in it, the config fault named, the expired
    # session swept or that fault naming why not. Never a raw
    # startup death, never silent success.
    {
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my ( $staged_out, $staged_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my $rt = build_runtime($home);
        $rt->{auth}->add_user( username => 'cli_gone',  password => 'cli-gone-123456789', role => 'helper' );
        $rt->{auth}->add_user( username => 'cli_stand', password => 'cli-stand-12345678', role => 'helper' );
        my ( undef, undef, $gone_id ) = login( $rt, 'cli_gone',  'cli-gone-123456789' );
        my ( undef, $stand_cookie )   = login( $rt, 'cli_stand', 'cli-stand-12345678' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $base      = dirname( dirname( $sess_roots[0] ) );
        my $gone_file = File::Spec->catfile( $sess_roots[0], "$gone_id.json" );
        my $stale     = File::Spec->catdir( $base, 'stale573control54' );
        wfile( File::Spec->catfile( $stale, 'sessions', 'gone573.json' ), "{}\n" );
        wfile( File::Spec->catfile( $stale, 'runtime.json' ),
            $JSON->encode( { runtime_root => File::Spec->catdir( $home, 'gone57354', '.developer-dashboard' ) } ) );
        my $aged_temp = File::Spec->catfile( $tmp, 'dashboard-result-573-cli' );
        wfile( $aged_temp, "stale-573\n" );
        my $old = time() - 7200;
        utime $old, $old, $stale     or die "Unable to age $stale: $!";
        utime $old, $old, $aged_temp or die "Unable to age $aged_temp: $!";
        open my $sess_fh, '<:raw', $gone_file or die "Unable to read $gone_file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$sess_fh> } );
        close $sess_fh;
        $record->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
        wfile( $gone_file, $JSON->encode($record) );
        my $stander_before = ordinary( $rt, $stand_cookie );
        my $config_file = File::Spec->catfile( $rt->{paths}->config_root, 'config.json' );
        wfile( $config_file, "this is not json\n" );
        ok( $staged_exit == 0 && $staged_out =~ /\[\s*\]/
              && -d $stale && -f $aged_temp && -f $gone_file
              && !lstat File::Spec->catdir( $home, 'gone57354' )
              && $stander_before == 200
              && !eval { $JSON->decode("this is not json\n"); 1 },
            'premise: the real command staged and answering while healthy, then a truly stale aged root, an aged temp file and a sole expired session beside a live stander, the config unparseable' )
          or diag("staged exit $staged_exit [$staged_out], config $config_file");

        my ( $out, $exit ) = run_d2_cmd('housekeeper');
        my $fault_named = $out =~ /config|json/i ? 1 : 0;
        ok( $exit != 0 && $out =~ /"ok"\s*:\s*(?:0|false)/
              && $out =~ /removed_count/ && $fault_named
              && !lstat $stale && !lstat $aged_temp
              && $out =~ /stale573control54/
              && $out =~ /dashboard-result-573-cli/
              && ( !lstat $gone_file || $fault_named ),
            '(54) the real housekeeper command beside a corrupt config stands its report at ok false and a non-zero exit, the cleanup that needs no config done and named, the fault named - never a startup death with nothing cleaned' )
          or diag( "exit $exit, stale standing " . ( -d $stale ? 1 : 0 )
              . ', temp standing ' . ( -f $aged_temp ? 1 : 0 )
              . ', expired session standing ' . ( -f $gone_file ? 1 : 0 )
              . ", output: " . substr( $out, 0, 600 ) );

        wfile( $config_file, "{}\n" );
        my ( $clean_out, $clean_exit ) = run_d2_cmd('housekeeper');
        ok( $clean_exit == 0 && $clean_out =~ /"ok"\s*:\s*(?:1|true)/
              && !lstat $stale && !lstat $aged_temp && !lstat $gone_file
              && ordinary( $rt, $stand_cookie ) == 200,
            '(54) guard: the config whole again, the real command answers ok and everything collectable is gone, the stander standing' )
          or diag( "exit $clean_exit, output: " . substr( $clean_out, 0, 600 ) );
        chdir_to( $REPO );
    }

    # --- (55) No unmarked helper answers as the built-in -----------
    # Cell 52 judged the core and only the core: with the managed
    # core standing, an unmarked executable file at the helper's
    # own name is preserved by staging and returned unjudged, so
    # somebody else's code answers d2 auth silently at whatever
    # exit it chooses - managed or shipped only, false at the
    # first name typed. THE CONTRACT is cell 52's one file back:
    # the shipped helper runs, or the command dies loud in words,
    # never the unmarked marker, never unknown, and the operator
    # file stands byte for byte.
    {
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my ( $healthy_out, $healthy_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my $helper = File::Spec->catfile( $home, '.developer-dashboard', 'cli', 'dd', 'auth' );
        my $core   = File::Spec->catfile( $home, '.developer-dashboard', 'cli', 'dd', '_dashboard-core' );
        open my $core_fh, '<:raw', $core or die "Unable to read $core: $!";
        my $core_kept = do { local $/; scalar <$core_fh> };
        close $core_fh;
        ok( $healthy_exit == 0 && $healthy_out =~ /\[\s*\]/ && -f $helper && -f $core,
            'premise: healthy, auth answers and the managed helper and core stand staged' )
          or diag("auth exit $healthy_exit, output: $healthy_out");

        open my $keep_fh, '<:raw', $helper or die "Unable to read $helper: $!";
        my $kept = do { local $/; scalar <$keep_fh> };
        close $keep_fh;
        my $operator = "#!/usr/bin/env perl\n"
          . "# the operator own file, no dashboard helper at all\n"
          . "print \"helper-573-shadow-ran\\n\";\nexit 0;\n";
        wfile( $helper, $operator );
        chmod 0755, $helper or die "Unable to make the unmarked helper executable: $!";
        my ($alone_out) = capture { system $^X, $helper };
        ok( -f $helper && $alone_out =~ /helper-573-shadow-ran/,
            'premise: a user-owned unmarked executable at the helper name, the managed core untouched beside it, proven to print its marker itself' )
          or diag("unmarked helper alone [$alone_out]");

        my ( $out, $exit ) = run_d2_cmd( 'auth', 'list-users' );
        open my $after_fh, '<:raw', $helper or die "Unable to read $helper: $!";
        my $after = do { local $/; scalar <$after_fh> };
        close $after_fh;
        open my $core_after_fh, '<:raw', $core or die "Unable to read $core: $!";
        my $core_after = do { local $/; scalar <$core_after_fh> };
        close $core_after_fh;
        my $ran  = $exit == 0 && $out =~ /\[\s*\]/;
        my $loud = $exit != 0 && $out =~ /[A-Za-z]/
          && $out !~ /helper-573-shadow-ran/ && $out !~ /Unknown d2 command/;
        ok( ( $ran || $loud ) && $out !~ /helper-573-shadow-ran/
              && $out !~ /Unknown d2 command/ && $after eq $operator
              && $core_after eq $core_kept,
            '(55) no unmarked helper answers as the built-in - with the managed core standing the shipped helper runs or the command dies loud, never the unmarked file, which stands untouched' )
          or diag( "auth exit $exit, operator file standing "
              . ( $after eq $operator ? 1 : 0 )
              . ", output: " . substr( $out, 0, 400 ) );

        wfile( $helper, $kept );
        chmod 0755, $helper;
        my ( $again_out, $again_exit ) = run_d2_cmd( 'auth', 'list-users' );
        ok( $again_exit == 0 && $again_out =~ /\[\s*\]/,
            '(55) guard: the managed helper restored, auth answers - the layer was really there' )
          or diag("auth exit $again_exit, output: $again_out");
        chdir_to( $REPO );
    }

    # --- (56) A fifo session hangs no housekeeper ------------------
    # The expired-session sweep opens every .json name in the write
    # root with no regular-file judgement, so a fifo with no writer
    # blocks the open for ever: the stages before it have really
    # cleaned, no report ever answers, and the collector that runs
    # this on a cadence hangs with it. THE CONTRACT, bound included
    # as cell 49: the real command answers inside twenty seconds
    # with the report standing, ok false, the unjudgeable record
    # named in it, the earlier cleanup and the sole expired session
    # collected, the fifo itself left standing - never a hang,
    # never a silent skip at ok true. Windows has no fifo to stage.
  SKIP: {
        skip 'no fifo can be staged on Windows - the fifo session cells', 3
          if $^O eq 'MSWin32';
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my ( undef, $staged_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my $rt = build_runtime($home);
        $rt->{auth}->add_user( username => 'fifo_gone', password => 'fifo-gone-12345678', role => 'helper' );
        my ( undef, undef, $gone_id ) = login( $rt, 'fifo_gone', 'fifo-gone-12345678' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $gone_file = File::Spec->catfile( $sess_roots[0], "$gone_id.json" );
        open my $sess_fh, '<:raw', $gone_file or die "Unable to read $gone_file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$sess_fh> } );
        close $sess_fh;
        $record->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
        wfile( $gone_file, $JSON->encode($record) );
        my $fifo = File::Spec->catfile( $sess_roots[0], 'fifo573record.json' );
        POSIX::mkfifo( $fifo, 0600 ) or die "Unable to stage the fifo session: $!";
        ok( $staged_exit == 0 && -p $fifo && !-f $fifo && -f $gone_file,
            'premise: a fifo with no writer at a session record name in the write root, a sole expired session beside it' );

        my $capture = File::Spec->catfile( $home, 'fifo573-housekeeper.txt' );
        my ( $out, $exit, $timed_out ) =
          run_d2_bounded( $capture, 'housekeeper' );
        ok( !$timed_out && $exit != 0
              && $out =~ /"ok"\s*:\s*(?:0|false)/
              && $out =~ /removed_count/
              && $out =~ /fifo573record/
              && -p $fifo && !lstat $gone_file,
            '(56) a fifo session hangs no housekeeper - the real command answers inside the bound, the report at ok false naming the record, the expired session collected, the fifo standing' )
          or diag( "timed out $timed_out, exit $exit, expired standing "
              . ( -f $gone_file ? 1 : 0 ) . ", output: " . substr( $out, 0, 600 ) );

        CORE::unlink($fifo) if -p $fifo;
        my ( $clean_out, $clean_exit ) = run_d2_cmd('housekeeper');
        ok( $clean_exit == 0 && $clean_out =~ /"ok"\s*:\s*(?:1|true)/
              && !lstat $gone_file,
            '(56) guard: the fifo gone, the real command answers ok - the fifo was the only fault' )
          or diag( "exit $clean_exit, output: " . substr( $clean_out, 0, 600 ) );
        chdir_to( $REPO );
    }
    # --- (57) Serve spawns no unmarked staged core -----------------
    # Cells 52 and 55 judged the typed command. The serve seat was
    # never judged: the shared supervision resolver prefers the
    # staged core if its TEXT mentions the internal command, a
    # comment sufficing, no managed marker asked, and the runtime
    # manager spawns what it returns as web-foreground - the
    # revocation server itself somebody else's code. THE SEAT,
    # honestly named: this cell drives the real command builder
    # the spawn consumes, in process, and judges the argument
    # list it hands the spawn; it starts no server, because
    # starting one to prove whose code it is would run the very
    # file under judgement. THE CONTRACT: the built command
    # names no unmarked staged core - the shipped core stands in
    # its place - or building it dies loud naming the core. The
    # operator file stands untouched.
    {
        require Developer::Dashboard::RuntimeManager;
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my ( $healthy_out, $healthy_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my $rt   = build_runtime($home);
        my $core = File::Spec->catfile( $rt->{paths}->home_runtime_root, 'cli', 'dd', '_dashboard-core' );
        my $manager = Developer::Dashboard::RuntimeManager->new(
            config => $rt->{config}, files => $rt->{files}, paths => $rt->{paths},
            runner => {}, app_builder => sub { } );
        my @healthy = $manager->_background_web_command( host => '127.0.0.1', port => 7890, workers => 1 );
        ok( $healthy_exit == 0 && $healthy_out =~ /\[\s*\]/ && -f $core
              && ( grep { $_ eq 'web-foreground' } @healthy )
              && ( grep { File::Spec->canonpath($_) eq File::Spec->canonpath($core) } @healthy ),
            'premise: healthy, the serve command builder really hands the spawn the staged managed core as web-foreground' )
          or diag("core $core, command @healthy");

        open my $keep_fh, '<:raw', $core or die "Unable to read $core: $!";
        my $kept = do { local $/; scalar <$keep_fh> };
        close $keep_fh;
        my $operator = "#!/usr/bin/env perl\n"
          . "# the operator own file - web-foreground collector-supervisor-foreground\n"
          . "print \"serve-573-shadow-ran\\n\";\nexit 0;\n";
        wfile( $core, $operator );
        my ($alone_out) = capture { system $^X, $core };
        ok( -f $core && $alone_out =~ /serve-573-shadow-ran/
              && $operator =~ /web-foreground/ && $operator !~ /dashboard-managed|managed-helper/i,
            'premise: an unmarked file at the core name mentioning the internal commands in a comment alone, proven to print its marker itself' )
          or diag("unmarked core alone [$alone_out]");

        my $built = eval { [ $manager->_background_web_command( host => '127.0.0.1', port => 7890, workers => 1 ) ] };
        my $crash = $@ || '';
        open my $after_fh, '<:raw', $core or die "Unable to read $core: $!";
        my $after = do { local $/; scalar <$after_fh> };
        close $after_fh;
        my $shipped = ref $built eq 'ARRAY'
          && !( grep { File::Spec->canonpath($_) eq File::Spec->canonpath($core) } @{$built} )
          && ( grep { $_ eq 'web-foreground' } @{$built} )
          && ( grep { /_dashboard-core\z/ && -f $_ } @{$built} );
        my $loud = !defined $built && $crash =~ /core/i;
        ok( ( $shipped || $loud ) && $after eq $operator,
            '(57) serve spawns no unmarked staged core - the command builder hands the spawn the shipped core or dies loud naming the core, a comment mentioning web-foreground earning nothing, the operator file untouched' )
          or diag( "staged core in command "
              . ( ref $built eq 'ARRAY' && ( grep { File::Spec->canonpath($_) eq File::Spec->canonpath($core) } @{$built} ) ? 1 : 0 )
              . ", operator standing " . ( $after eq $operator ? 1 : 0 ) . " crash [$crash]" );

        wfile( $core, $kept );
        chmod 0755, $core;
        my @again = $manager->_background_web_command( host => '127.0.0.1', port => 7890, workers => 1 );
        ok( ( grep { $_ eq 'web-foreground' } @again )
              && ( grep { /_dashboard-core\z/ && -f $_ } @again ),
            '(57) guard: the managed core restored, the serve command builds again - the seat was really there' )
          or diag("command @again");
        chdir_to( $REPO );
    }

    # --- (58) No housekeeper report prints a live session id -------
    # Cell 56 made the fifo fault name the record, and the name is
    # the filename - which, where a fifo shadows a live deeper
    # copy, IS the whole bearer id. The report and the collector
    # log then carry a working token on a cadence; remove the fifo
    # and the logged id works, proven by the guard. Session ids
    # are never listed whole, the ruling this file opens on. THE
    # CONTRACT: the report stands at ok false, the fifo and the
    # deeper record standing, and the whole id appears nowhere in
    # the output. The diagnostics here carry booleans alone, so
    # this cell never prints what it forbids. A prefix or no name
    # at all both pass; cell 56's harmless fixture name is no
    # session, so naming that one stays lawful.
  SKIP: {
        skip 'no fifo can be staged on Windows - the fifo over a live session cells', 3
          if $^O eq 'MSWin32';
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'leak_user', password => 'leak-pass-12345678', role => 'helper' );
        my ( undef, $cookie, $id ) = login( $home_rt, 'leak_user', 'leak-pass-12345678' );
        my $rt = $layer_over->( $home, 'proj573leak' );
        my ( undef, $staged_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $deeper = File::Spec->catfile( $sess_roots[1], "$id.json" );
        my $live_before = ordinary( $rt, $cookie );
        my $fifo = File::Spec->catfile( $sess_roots[0], "$id.json" );
        POSIX::mkfifo( $fifo, 0600 ) or die "Unable to stage the shadowing fifo: $!";
        ok( $staged_exit == 0 && @sess_roots == 2 && -p $fifo && -f $deeper
              && $live_before == 200 && length($id) >= 16,
            'premise: a fifo in the write root shadowing a live deeper session, the session proven live before it' );

        my ( $out, $exit ) = run_d2_cmd('housekeeper');
        ok( $exit != 0 && $out =~ /"ok"\s*:\s*(?:0|false)/
              && $out =~ /removed_count/
              && index( $out, $id ) < 0
              && -p $fifo && -f $deeper,
            '(58) no housekeeper report prints a live session id - the fifo fault stands at ok false with the whole bearer id nowhere in the output, both names standing' )
          or diag( "exit $exit, whole id in output " . ( index( $out, $id ) >= 0 ? 1 : 0 )
              . ', report standing ' . ( $out =~ /removed_count/ ? 1 : 0 )
              . ', fifo standing ' . ( -p $fifo ? 1 : 0 )
              . ', deeper standing ' . ( -f $deeper ? 1 : 0 ) );

        CORE::unlink($fifo) if -p $fifo;
        ok( ordinary( $rt, $cookie ) == 200,
            '(58) guard: the fifo gone, that very session works again - the id at risk was a live bearer token, no fixture name' );
        chdir_to( $REPO );
    }

    # --- (59) Invalid rotation loses no whole run, real CLI --------
    # Cells 53 and 54 guarded the config LOAD. A config that loads
    # perfectly and states a rotation nobody can honour - an
    # unsupported key - is then validated before every stage,
    # outside every guard, so the real command dies whole: no
    # state root, no temp file, no expired session, no report.
    # The cleanup that needs no rotation is most of the run. THE
    # CONTRACT is cell 54's: the report stands at ok false and a
    # non-zero exit, the cleanup done and named, the expired
    # session collected, the rotation fault named in words.
    {
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my ( undef, $staged_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my $rt = build_runtime($home);
        $rt->{auth}->add_user( username => 'rot_gone',  password => 'rot-gone-123456789', role => 'helper' );
        $rt->{auth}->add_user( username => 'rot_stand2', password => 'rot-stand-12345678', role => 'helper' );
        my ( undef, undef, $gone_id ) = login( $rt, 'rot_gone',   'rot-gone-123456789' );
        my ( undef, $stand_cookie )   = login( $rt, 'rot_stand2', 'rot-stand-12345678' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $base      = dirname( dirname( $sess_roots[0] ) );
        my $gone_file = File::Spec->catfile( $sess_roots[0], "$gone_id.json" );
        my $stale     = File::Spec->catdir( $base, 'stale573control59' );
        wfile( File::Spec->catfile( $stale, 'sessions', 'gone573.json' ), "{}\n" );
        wfile( File::Spec->catfile( $stale, 'runtime.json' ),
            $JSON->encode( { runtime_root => File::Spec->catdir( $home, 'gone57359', '.developer-dashboard' ) } ) );
        my $aged_temp = File::Spec->catfile( $tmp, 'dashboard-result-573-rotation' );
        wfile( $aged_temp, "stale-573\n" );
        my $old = time() - 7200;
        utime $old, $old, $stale     or die "Unable to age $stale: $!";
        utime $old, $old, $aged_temp or die "Unable to age $aged_temp: $!";
        open my $sess_fh, '<:raw', $gone_file or die "Unable to read $gone_file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$sess_fh> } );
        close $sess_fh;
        $record->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
        wfile( $gone_file, $JSON->encode($record) );
        my $stander_before = ordinary( $rt, $stand_cookie );
        my $config_file = File::Spec->catfile( $rt->{paths}->config_root, 'config.json' );
        wfile( $config_file, $JSON->encode(
            { collectors => [ { name => 'rot573job', rotation => { fortnights => 1 } } ] } ) );
        ok( $staged_exit == 0 && -d $stale && -f $aged_temp && -f $gone_file
              && !lstat File::Spec->catdir( $home, 'gone57359' )
              && $stander_before == 200,
            'premise: the real command staged while healthy, then a truly stale aged root, an aged temp file and a sole expired session beside a live stander, the config loading whole with one unsupported rotation key' );

        my ( $out, $exit ) = run_d2_cmd('housekeeper');
        ok( $exit != 0 && $out =~ /"ok"\s*:\s*(?:0|false)/
              && $out =~ /removed_count/ && $out =~ /rotation|fortnights/i
              && !lstat $stale && !lstat $aged_temp && !lstat $gone_file
              && $out =~ /stale573control59/
              && $out =~ /dashboard-result-573-rotation/,
            '(59) invalid rotation loses no whole housekeeper run at the real CLI - the report stands at ok false and a non-zero exit, the cleanup that needs no rotation done and named, the expired session collected, the fault named' )
          or diag( "exit $exit, stale standing " . ( -d $stale ? 1 : 0 )
              . ', temp standing ' . ( -f $aged_temp ? 1 : 0 )
              . ', expired standing ' . ( -f $gone_file ? 1 : 0 )
              . ", output: " . substr( $out, 0, 600 ) );

        wfile( $config_file, "{}\n" );
        my ( $clean_out, $clean_exit ) = run_d2_cmd('housekeeper');
        ok( $clean_exit == 0 && $clean_out =~ /"ok"\s*:\s*(?:1|true)/
              && !lstat $stale && !lstat $aged_temp && !lstat $gone_file
              && ordinary( $rt, $stand_cookie ) == 200,
            '(59) guard: the rotation gone, the real command answers ok and everything collectable is gone, the stander standing' )
          or diag( "exit $clean_exit, output: " . substr( $clean_out, 0, 600 ) );
        chdir_to( $REPO );
    }

    # --- (60) A refused session unlink is never ok true ------------
    # The sweep counts a removal only where the unlink answers, and
    # says nothing where it refuses: ok true, exit clean, the
    # expired record standing for ever with nobody told. THE
    # CONTRACT: the report stands at ok false with a fault in
    # words, the record standing, the whole session id nowhere in
    # it - cell 58's rule at this seat too. The refusal is this
    # file's exact-path unlink seam, its bite asserted, because
    # permission bits refuse no root leg.
    {
        require Developer::Dashboard::Housekeeper;
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = build_runtime($home);
        chdir_to( $home );
        $rt->{auth}->add_user( username => 'ref_gone', password => 'ref-gone-123456789', role => 'helper' );
        my ( undef, undef, $id ) = login( $rt, 'ref_gone', 'ref-gone-123456789' );
        my $gone_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$id.json" );
        open my $sess_fh, '<:raw', $gone_file or die "Unable to read $gone_file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$sess_fh> } );
        close $sess_fh;
        $record->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
        wfile( $gone_file, $JSON->encode($record) );
        ok( -f $gone_file && length($id) >= 16,
            'premise: a sole expired session in the write root, collectable but for the refusal' );

        $FAIL_UNLINK_573{$gone_file} = 1;
        my $report = eval {
            Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
              ->run( min_age_seconds => 3600 );
        };
        my $crash = $@ || '';
        delete $FAIL_UNLINK_573{$gone_file};
        my $encoded = ref $report eq 'HASH' ? $JSON->encode($report) : '';
        my $shown = $encoded;
        $shown =~ s/\Q$id\E/<session-id>/g;
        $crash =~ s/\Q$id\E/<session-id>/g;
        ok( ( $SEAM_BIT_573{$gone_file} || 0 ) >= 1
              && -f $gone_file
              && ref $report eq 'HASH' && !$report->{ok}
              && ref $report->{faults} eq 'ARRAY' && @{ $report->{faults} }
              && index( $encoded, $id ) < 0,
            '(60) a refused session unlink is never silent success - the report stands at ok false with a fault in words, the expired record standing, its whole id nowhere in the report' )
          or diag( "seam bit " . ( $SEAM_BIT_573{$gone_file} || 0 )
              . ', expired standing ' . ( -f $gone_file ? 1 : 0 )
              . ', whole id in report ' . ( index( $encoded, $id ) >= 0 ? 1 : 0 )
              . " report [$shown] crash [$crash]" );

        my $clean = Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
          ->run( min_age_seconds => 3600 );
        ok( $clean->{ok} && !lstat $gone_file,
            '(60) guard: the seam lifted, the same expired session is collected at ok true - the refusal was the only fault' );
        chdir_to( $REPO );
    }
    # --- (61) An inherited RUNNING_HELPER spawns no unmarked core --
    # Cells 52, 55 and 57 judged the typed command and the serve
    # builder. The variable seats were never judged: the core sets
    # DEVELOPER_DASHBOARD_RUNNING_HELPER only where nobody set it
    # first, the staged wrapper exports it to every child, and the
    # SSL backend and menu worker builders take the _dashboard-core
    # beside whatever it names, unjudged. An inherited staged value
    # beside an unmarked core therefore spawns somebody else's code
    # as the backend and the worker, a fifo there hanging it. An
    # inherited environment variable is input, never proof of
    # provenance. THE SEAT, honestly named as cell 57: the real
    # command builders the spawns consume, in process, the argument
    # lists they hand the spawns judged; nothing is spawned, because
    # spawning to prove whose code it is would run the very file
    # under judgement. THE CONTRACT: neither builder names the
    # unmarked staged core - a standing shipped core stands in its
    # place, or building dies loud naming the core or the helper.
    # The operator file stands untouched. LIMIT, named: the darwin
    # fork-safety re-exec is the same variable seat and execs, so it
    # is not driven here; a fix judging only these two builders by
    # name would slip it, and the staged wrapper likewise.
    {
        require Developer::Dashboard::Web::Server;
        require Developer::Dashboard::SystemMenu::Runner;
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my ( undef, $healthy_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my $rt   = build_runtime($home);
        my $core = File::Spec->catfile( $rt->{paths}->home_runtime_root, 'cli', 'dd', '_dashboard-core' );
        {
            no strict 'refs';
            *{'DD573Daemon::internal_sockhost'} = sub { '127.0.0.1' };
            *{'DD573Daemon::internal_sockport'} = sub { 7891 };
            *{'DD573Store::list_indicators'}    = sub { [] };
        }
        my $server = Developer::Dashboard::Web::Server->new(
            app => sub { }, paths => $rt->{paths}, workers => 1 );
        my $runner = Developer::Dashboard::SystemMenu::Runner->new(
            config => {}, store => bless( {}, 'DD573Store' ), platform => $^O );
        my $daemon = bless {}, 'DD573Daemon';
        local $ENV{DEVELOPER_DASHBOARD_RUNNING_HELPER} = $core;
        my $ssl_healthy  = $server->_ssl_backend_command($daemon);
        my $menu_healthy = $runner->_default_worker_command;
        my $names_staged = sub {
            my ($built) = @_;
            return ref $built eq 'ARRAY'
              && ( grep { File::Spec->canonpath($_) eq File::Spec->canonpath($core) } @{$built} ) ? 1 : 0;
        };
        ok( $healthy_exit == 0 && -f $core
              && $names_staged->($ssl_healthy) && $names_staged->($menu_healthy),
            'premise: healthy, the inherited variable naming the staged managed core, both builders really hand their spawns that core' )
          or diag("core $core, ssl @{$ssl_healthy}, menu @{$menu_healthy}");

        open my $keep_fh, '<:raw', $core or die "Unable to read $core: $!";
        my $kept = do { local $/; scalar <$keep_fh> };
        close $keep_fh;
        my $operator = "#!/usr/bin/env perl\n"
          . "# the operator own file - web-ssl-backend-foreground system-menu-foreground\n"
          . "print \"running-573-shadow-ran\\n\";\nexit 0;\n";
        wfile( $core, $operator );
        my ($alone_out) = capture { system $^X, $core };
        ok( -f $core && $alone_out =~ /running-573-shadow-ran/
              && $operator !~ /dashboard-managed|managed-helper/i,
            'premise: an unmarked file at the staged core name, the inherited variable still naming it, proven to print its marker itself' )
          or diag("unmarked core alone [$alone_out]");

        my $judge = sub {
            my ($build) = @_;
            my $built = eval { $build->() };
            my $crash = $@ || '';
            my $shipped = ref $built eq 'ARRAY' && !$names_staged->($built)
              && ( grep { /_dashboard-core\z/ && -f $_ } @{$built} );
            my $loud = !defined $built && $crash =~ /core|helper/i;
            return ( ( $shipped || $loud ) ? 1 : 0, $names_staged->($built), $crash );
        };
        my ( $ssl_ok,  $ssl_staged,  $ssl_crash )  = $judge->( sub { $server->_ssl_backend_command($daemon) } );
        my ( $menu_ok, $menu_staged, $menu_crash ) = $judge->( sub { $runner->_default_worker_command } );
        open my $after_fh, '<:raw', $core or die "Unable to read $core: $!";
        my $after = do { local $/; scalar <$after_fh> };
        close $after_fh;
        ok( $ssl_ok && $menu_ok && $after eq $operator,
            '(61) an inherited RUNNING_HELPER spawns no unmarked core - the SSL backend and menu worker builders hand their spawns the shipped core or die loud, the variable earning nothing, the operator file untouched' )
          or diag( "staged core in ssl $ssl_staged, in menu $menu_staged, operator standing "
              . ( $after eq $operator ? 1 : 0 ) . " crashes [$ssl_crash] [$menu_crash]" );

        wfile( $core, $kept );
        chmod 0755, $core;
        ok( $names_staged->( $server->_ssl_backend_command($daemon) )
              && $names_staged->( $runner->_default_worker_command ),
            '(61) guard: the managed core restored, both builders name it again - the seats were really there' );
        chdir_to( $REPO );
    }

    # --- (62) An invalid rotation VALUE loses no whole run ---------
    # Cell 59 closed the unsupported key. A supported key stating a
    # value nobody can honour - weeks "soon" - is re-died before
    # every stage, order-dependent on the sorted keys, so the real
    # command loses the whole run all the same: no state root, no
    # temp file, no expired session, no report. A stated retention
    # nobody can honour is that job's fault, not a reason to abandon
    # cleanup that needs no rotation. THE CONTRACT is cell 59's,
    # word for word. The older suite pinning the death explicitly
    # (t/07) carries the amendment in this branch, so the suites
    # never contradict. LIMIT: a non-hash rotation is the same
    # preflight seat, not separately driven.
    {
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my ( undef, $staged_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my $rt = build_runtime($home);
        $rt->{auth}->add_user( username => 'val_gone',   password => 'val-gone-123456789', role => 'helper' );
        $rt->{auth}->add_user( username => 'val_stand2', password => 'val-stand-12345678', role => 'helper' );
        my ( undef, undef, $gone_id ) = login( $rt, 'val_gone',   'val-gone-123456789' );
        my ( undef, $stand_cookie )   = login( $rt, 'val_stand2', 'val-stand-12345678' );
        my @sess_roots = $rt->{paths}->sessions_roots;
        my $base      = dirname( dirname( $sess_roots[0] ) );
        my $gone_file = File::Spec->catfile( $sess_roots[0], "$gone_id.json" );
        my $stale     = File::Spec->catdir( $base, 'stale573control62' );
        wfile( File::Spec->catfile( $stale, 'sessions', 'gone573.json' ), "{}\n" );
        wfile( File::Spec->catfile( $stale, 'runtime.json' ),
            $JSON->encode( { runtime_root => File::Spec->catdir( $home, 'gone57362', '.developer-dashboard' ) } ) );
        my $aged_temp = File::Spec->catfile( $tmp, 'dashboard-result-573-value' );
        wfile( $aged_temp, "stale-573\n" );
        my $old = time() - 7200;
        utime $old, $old, $stale     or die "Unable to age $stale: $!";
        utime $old, $old, $aged_temp or die "Unable to age $aged_temp: $!";
        open my $sess_fh, '<:raw', $gone_file or die "Unable to read $gone_file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$sess_fh> } );
        close $sess_fh;
        $record->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
        wfile( $gone_file, $JSON->encode($record) );
        my $stander_before = ordinary( $rt, $stand_cookie );
        my $config_file = File::Spec->catfile( $rt->{paths}->config_root, 'config.json' );
        wfile( $config_file, $JSON->encode(
            { collectors => [ { name => 'val573job', rotation => { weeks => 'soon' } } ] } ) );
        ok( $staged_exit == 0 && -d $stale && -f $aged_temp && -f $gone_file
              && !lstat File::Spec->catdir( $home, 'gone57362' )
              && $stander_before == 200,
            'premise: the real command staged while healthy, then a truly stale aged root, an aged temp file and a sole expired session beside a live stander, the config loading whole with one supported rotation key stating a value nobody can honour' );

        my ( $out, $exit ) = run_d2_cmd('housekeeper');
        ok( $exit != 0 && $out =~ /"ok"\s*:\s*(?:0|false)/
              && $out =~ /removed_count/ && $out =~ /rotation|weeks/i
              && !lstat $stale && !lstat $aged_temp && !lstat $gone_file
              && $out =~ /stale573control62/
              && $out =~ /dashboard-result-573-value/,
            '(62) an invalid rotation value loses no whole housekeeper run at the real CLI - the report stands at ok false and a non-zero exit, the cleanup that needs no rotation done and named, the expired session collected, the fault named' )
          or diag( "exit $exit, stale standing " . ( -d $stale ? 1 : 0 )
              . ', temp standing ' . ( -f $aged_temp ? 1 : 0 )
              . ', expired standing ' . ( -f $gone_file ? 1 : 0 )
              . ", output: " . substr( $out, 0, 600 ) );

        wfile( $config_file, "{}\n" );
        my ( $clean_out, $clean_exit ) = run_d2_cmd('housekeeper');
        ok( $clean_exit == 0 && $clean_out =~ /"ok"\s*:\s*(?:1|true)/
              && !lstat $stale && !lstat $aged_temp && !lstat $gone_file
              && ordinary( $rt, $stand_cookie ) == 200,
            '(62) guard: the rotation gone, the real command answers ok and everything collectable is gone, the stander standing' )
          or diag( "exit $clean_exit, output: " . substr( $clean_out, 0, 600 ) );
        chdir_to( $REPO );
    }

    # --- (63) A corrupt regular session record is never ok true ----
    # One line above the unlink fix of cell 60, a regular record
    # nobody can parse is skipped in silence: ok true, exit clean,
    # the record standing for ever with nobody told, every cadence.
    # THE CONTRACT: the report stands at ok false with a fault in
    # words, the corrupt record standing - cleanup deletes nothing
    # it cannot judge - the expired session beside it collected, and
    # the whole session id nowhere in the report, cell 58's rule at
    # this seat too, the filename being the bearer name itself.
    # LIMIT: an unreadable regular record is the same silent skip,
    # not separately driven, permission bits refusing no root leg.
    {
        require Developer::Dashboard::Housekeeper;
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{TEMP}   = $tmp;
        local $ENV{TMP}    = $tmp;
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = build_runtime($home);
        chdir_to( $home );
        $rt->{auth}->add_user( username => 'bad_rec',  password => 'bad-rec-1234567890', role => 'helper' );
        $rt->{auth}->add_user( username => 'bad_gone', password => 'bad-gone-123456789', role => 'helper' );
        my ( undef, $bad_cookie, $bad_id ) = login( $rt, 'bad_rec',  'bad-rec-1234567890' );
        my ( undef, undef, $gone_id )      = login( $rt, 'bad_gone', 'bad-gone-123456789' );
        my $bad_file  = File::Spec->catfile( $rt->{paths}->sessions_root, "$bad_id.json" );
        my $gone_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$gone_id.json" );
        my $live_before = ordinary( $rt, $bad_cookie );
        open my $sess_fh, '<:raw', $gone_file or die "Unable to read $gone_file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$sess_fh> } );
        close $sess_fh;
        $record->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
        wfile( $gone_file, $JSON->encode($record) );
        wfile( $bad_file, "{ not-json-573 }\n" );
        ok( $live_before == 200 && -f $bad_file && -f $gone_file && length($bad_id) >= 16,
            'premise: a session proven live, its regular record then corrupt, a sole expired session beside it' );

        my $report = eval {
            Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
              ->run( min_age_seconds => 3600 );
        };
        my $crash = $@ || '';
        my $encoded = ref $report eq 'HASH' ? $JSON->encode($report) : '';
        my $shown = $encoded;
        $shown =~ s/\Q$bad_id\E/<session-id>/g;
        $shown =~ s/\Q$gone_id\E/<session-id>/g;
        $crash =~ s/\Q$bad_id\E/<session-id>/g;
        ok( -f $bad_file && !lstat $gone_file
              && ref $report eq 'HASH' && !$report->{ok}
              && ref $report->{faults} eq 'ARRAY' && @{ $report->{faults} }
              && index( $encoded, $bad_id ) < 0,
            '(63) a corrupt regular session record is never silent success - the report stands at ok false with a fault in words, the record standing, the expired session collected, the whole id nowhere in the report' )
          or diag( "corrupt standing " . ( -f $bad_file ? 1 : 0 )
              . ', expired standing ' . ( -f $gone_file ? 1 : 0 )
              . ', whole id in report ' . ( index( $encoded, $bad_id ) >= 0 ? 1 : 0 )
              . " report [$shown] crash [$crash]" );

        CORE::unlink($bad_file);
        my $clean = Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} )
          ->run( min_age_seconds => 3600 );
        ok( $clean->{ok} && !lstat $bad_file,
            '(63) guard: the corrupt record gone, the run answers ok true - the record was the only fault' );
        chdir_to( $REPO );
    }

}

# =====================================================================
# (64)-(66) The Windows tail's own behaviour, pinned. The retry
# and the wrapper staging landed with no cell for what they do:
# every refusal cell above is a permanent EACCES that passed
# before them and passes after, more slowly, and the one wrapper
# cell asked only that a file stand there. A mutant deleting the
# retry loop, retrying every errno, or staging an empty wrapper
# passed the whole file. These cells drive the loop in process
# over countdown plans, the real hold and the real wrapper on a
# real Windows leg, skipping by name where storage cannot stage
# them. LIMITS, named: a stale managed or empty standing wrapper
# is never repaired by the bypass and no ruling says whether it
# should be, so it is not pinned either way; the bound is per
# file, not wall clock, and a layered copy or a --all incident
# paying it per record is not driven; the housekeeper session
# unlink is not retried and is not claimed to be.
# =====================================================================
{
    require Errno;
    my %E573 = map { $_ => Errno->can($_)->() } qw(EACCES EPERM EBUSY ENOENT ENOSPC);
    my $errno_words = sub { local $! = $_[0]; return "$!" };
    # The t/07 seat: the retry asks this one predicate whether
    # storage is Windows, so localising it drives the real loop
    # on every leg. It claims nothing about what a real Windows
    # hold answers - that is cell 65, on storage itself.
    my $as_windows = sub {
        my ($code) = @_;
        no warnings 'redefine';
        local *Developer::Dashboard::PathRegistry::_native_windows_paths = sub { 1 };
        return $code->();
    };
    my $slurp573 = sub {
        my ($path) = @_;
        open my $fh, '<:raw', $path or return undef;
        my $text = do { local $/; scalar <$fh> };
        close $fh;
        return defined $text ? $text : '';
    };

    # --- (64) A brief hold is retried, every other refusal loud ----
    # THE CONTRACT, from the seat's own words: on Windows the
    # record rename and the checked unlinks retry the operation
    # itself, bounded under a second, only where storage answered
    # EACCES, EPERM or EBUSY; every other refusal, and a hold that
    # outlasts the bound, reaches the caller loud with its own
    # errno, the old record standing and no staging file left
    # beside it. Never unlink-then-rename: the rename attempts are
    # counted at the destination and the old record is the one
    # judged after a permanent refusal. POSIX retries nothing.
    {
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = build_runtime($home);
        $rt->{auth}->add_user( username => 'hold_stand', password => 'hold-stand-12345', role => 'helper' );
        my ( undef, $stand_cookie ) = login( $rt, 'hold_stand', 'hold-stand-12345' );

        $rt->{auth}->add_user( username => 'hold_rot', password => 'hold-rot-old-123', role => 'helper' );
        my ( undef, $rot_cookie ) = login( $rt, 'hold_rot', 'hold-rot-old-123' );
        my $rot_file = File::Spec->catfile( $rt->{paths}->users_root, 'hold_rot.json' );
        ok( ordinary( $rt, $rot_cookie ) == 200 && ordinary( $rt, $stand_cookie ) == 200
              && -f $rot_file,
            'premise: the rotation user and a second helper are live, the account record standing' );
        $PLAN_RENAME_573{$rot_file} = [ $E573{EACCES}, $E573{EACCES} ];
        my $rot_ok = $as_windows->( sub {
            eval {
                $rt->{auth}->add_user( username => 'hold_rot', password => 'hold-rot-new-456', role => 'helper' );
                1;
            };
        } );
        my $rot_error = $@ || '';
        my $rot_tries = $ATTEMPT_573{$rot_file} || 0;
        delete $PLAN_RENAME_573{$rot_file};
        my ($new_login) = $rot_ok ? login( $rt, 'hold_rot', 'hold-rot-new-456' ) : (0);
        ok( $rot_ok && $rot_tries == 3 && ordinary( $rt, $rot_cookie ) == 401
              && $new_login == 302 && ordinary( $rt, $stand_cookie ) == 200,
            '(64) a rotation rename refused EACCES twice lands on the retry - three attempts at the record, the old session cut, the new password live, the stander untouched' )
          or diag("ok=" . ( $rot_ok || 0 ) . " attempts $rot_tries new login $new_login error: $rot_error");

        $rt->{auth}->add_user( username => 'hold_out', password => 'hold-out-pass-123', role => 'helper' );
        my ( undef, $out_cookie, $out_id ) = login( $rt, 'hold_out', 'hold-out-pass-123' );
        my $out_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$out_id.json" );
        ok( ordinary( $rt, $out_cookie ) == 200 && -f $out_file,
            'premise: the logout session is live and its record stands' );
        $PLAN_UNLINK_573{$out_file} = [ $E573{EACCES}, $E573{EACCES} ];
        my ( $out_code, $out_body ) = $as_windows->( sub {
            my @answer = eval { request( $rt, path => '/logout', cookie => $out_cookie ) };
            return @answer ? @answer[ 0, 1 ] : ( 0, $@ || '' );
        } );
        my $out_tries = $ATTEMPT_573{$out_file} || 0;
        delete $PLAN_UNLINK_573{$out_file};
        ok( $out_code == 302 && $out_tries == 3 && !lstat $out_file
              && ordinary( $rt, $out_cookie ) == 401,
            '(64) a logout unlink refused EACCES twice lands on the retry - three attempts, the clean redirect only with the record gone and the cookie dead' )
          or diag("logout $out_code attempts $out_tries body: $out_body");

        $rt->{auth}->add_user( username => 'hold_gone', password => 'hold-gone-1234567', role => 'helper' );
        my ( undef, $gone_cookie ) = login( $rt, 'hold_gone', 'hold-gone-1234567' );
        my $gone_file = File::Spec->catfile( $rt->{paths}->users_root, 'hold_gone.json' );
        ok( ordinary( $rt, $gone_cookie ) == 200 && ordinary( $rt, $stand_cookie ) == 200
              && -f $gone_file,
            'premise: the removal user is live beside the standing helper' );
        $PLAN_UNLINK_573{$gone_file} = [ $E573{EACCES}, $E573{EACCES} ];
        my $gone_ok = $as_windows->( sub { eval { $rt->{auth}->remove_user('hold_gone'); 1 } } );
        my $gone_error = $@ || '';
        my $gone_tries = $ATTEMPT_573{$gone_file} || 0;
        delete $PLAN_UNLINK_573{$gone_file};
        ok( $gone_ok && $gone_tries == 3 && !lstat $gone_file
              && ordinary( $rt, $gone_cookie ) == 401 && ordinary( $rt, $stand_cookie ) == 200,
            '(64) a removal unlink refused EACCES twice lands on the retry - three attempts, the account gone, its session dead beside a live stander' )
          or diag("ok=" . ( $gone_ok || 0 ) . " attempts $gone_tries error: $gone_error");

        # The other two hold errnos, one seat each, and the
        # non-hold errnos exactly once. A plan of one refusal is
        # the discrimination both ways: a loop that drops EPERM or
        # EBUSY from its list dies where it should land, and a
        # loop that retries ENOENT or ENOSPC lands on the real
        # operation behind the plan where it should have died.
        my $hold_dir = File::Spec->catdir( $home, 'hold573' );
        my $eperm_file = File::Spec->catfile( $hold_dir, 'eperm.json' );
        wfile( $eperm_file, "old-eperm-573\n" );
        my $eperm_before = $slurp573->($eperm_file);
        $PLAN_RENAME_573{$eperm_file} = [ $E573{EPERM} ];
        my $eperm_ok = $as_windows->( sub {
            eval {
                $rt->{paths}->atomic_write_secure( $eperm_file . '.pending', $eperm_file, "new-eperm-573\n" );
                1;
            };
        } );
        my $eperm_error = $@ || '';
        my $eperm_tries = $ATTEMPT_573{$eperm_file} || 0;
        delete $PLAN_RENAME_573{$eperm_file};
        ok( $eperm_before =~ /old-eperm-573/ && $eperm_ok && $eperm_tries == 2
              && $slurp573->($eperm_file) eq "new-eperm-573\n",
            '(64) EPERM is a hold too - the record rename retries it and the new record lands whole' )
          or diag("ok=" . ( $eperm_ok || 0 ) . " attempts $eperm_tries error: $eperm_error");

        $rt->{auth}->add_user( username => 'hold_busy', password => 'hold-busy-1234567', role => 'helper' );
        my ( undef, $busy_cookie, $busy_id ) = login( $rt, 'hold_busy', 'hold-busy-1234567' );
        my $busy_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$busy_id.json" );
        my $busy_before = ordinary( $rt, $busy_cookie );
        $PLAN_UNLINK_573{$busy_file} = [ $E573{EBUSY} ];
        my $busy_ok = $as_windows->( sub { eval { $rt->{sessions}->delete($busy_id); 1 } } );
        my $busy_error = $@ || '';
        my $busy_tries = $ATTEMPT_573{$busy_file} || 0;
        delete $PLAN_UNLINK_573{$busy_file};
        ok( $busy_before == 200 && $busy_ok && $busy_tries == 2 && !lstat $busy_file
              && ordinary( $rt, $busy_cookie ) == 401,
            '(64) EBUSY is a hold too - the session unlink retries it, the record gone and the cookie dead' )
          or diag("ok=" . ( $busy_ok || 0 ) . " attempts $busy_tries error: $busy_error");

        # ENOENT at the rename, where it is a fault and not a goal
        # already achieved: a staging file gone under the writer
        # is loud at once. The unlink spelling of ENOENT is the
        # concurrent deletion below, judged as what it is.
        my $enoent_file = File::Spec->catfile( $hold_dir, 'enoent.json' );
        wfile( $enoent_file, "old-enoent-573\n" );
        my $enoent_before = $slurp573->($enoent_file);
        $PLAN_RENAME_573{$enoent_file} = [ $E573{ENOENT} ];
        my $enoent_ok = $as_windows->( sub {
            eval {
                $rt->{paths}->atomic_write_secure( $enoent_file . '.pending', $enoent_file, "new-enoent-573\n" );
                1;
            };
        } );
        my $enoent_error = $@ || '';
        my $enoent_tries = $ATTEMPT_573{$enoent_file} || 0;
        delete $PLAN_RENAME_573{$enoent_file};
        ok( !$enoent_ok && $enoent_tries == 1
              && index( $enoent_error, $errno_words->( $E573{ENOENT} ) ) >= 0
              && $enoent_before =~ /old-enoent-573/ && $slurp573->($enoent_file) eq $enoent_before
              && !lstat $enoent_file . '.pending',
            '(64) a rename ENOENT is tried exactly once and dies with its own errno in words, the old record standing, no staging leftover' )
          or diag("ok=" . ( $enoent_ok || 0 ) . " attempts $enoent_tries error: $enoent_error");

        $rt->{auth}->add_user( username => 'hold_full', password => 'hold-full-1234567', role => 'helper' );
        my ( undef, $full_cookie, $full_id ) = login( $rt, 'hold_full', 'hold-full-1234567' );
        my $full_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$full_id.json" );
        my $full_before = ordinary( $rt, $full_cookie );
        $PLAN_UNLINK_573{$full_file} = [ $E573{ENOSPC} ];
        my $full_ok = $as_windows->( sub { eval { $rt->{sessions}->delete($full_id); 1 } } );
        my $full_error = $@ || '';
        my $full_tries = $ATTEMPT_573{$full_file} || 0;
        delete $PLAN_UNLINK_573{$full_file};
        ok( $full_before == 200 && !$full_ok && $full_tries == 1
              && index( $full_error, $errno_words->( $E573{ENOSPC} ) ) >= 0
              && -f $full_file && ordinary( $rt, $full_cookie ) == 200,
            '(64) an unlink ENOSPC is tried exactly once and dies with its own errno in words, the session standing exactly as it stood' )
          or diag("ok=" . ( $full_ok || 0 ) . " attempts $full_tries error: $full_error");

        # The bound itself: thirty refusals stand in the plan, so
        # a loop with no bound lands on the thirty-first attempt
        # and reds here rather than hanging a leg. Nineteen
        # attempts is the shipped bound - the operation and
        # eighteen retries under a second of sleep - and the wall
        # clock is judged with room for a loaded box and none for
        # a busy spin or a second bound hiding behind the first.
        my $perm_file = File::Spec->catfile( $hold_dir, 'permanent.json' );
        wfile( $perm_file, "old-permanent-573\n" );
        my $perm_before = $slurp573->($perm_file);
        $PLAN_RENAME_573{$perm_file} = [ ($E573{EACCES}) x 30 ];
        my $perm_start = Time::HiRes::time();
        my $perm_ok = $as_windows->( sub {
            eval {
                $rt->{paths}->atomic_write_secure( $perm_file . '.pending', $perm_file, "new-permanent-573\n" );
                1;
            };
        } );
        my $perm_elapsed = Time::HiRes::time() - $perm_start;
        my $perm_error = $@ || '';
        my $perm_tries = $ATTEMPT_573{$perm_file} || 0;
        delete $PLAN_RENAME_573{$perm_file};
        ok( !$perm_ok && $perm_tries == 19 && $perm_elapsed >= 0.4 && $perm_elapsed < 6
              && index( $perm_error, $errno_words->( $E573{EACCES} ) ) >= 0
              && $perm_before =~ /old-permanent-573/ && $slurp573->($perm_file) eq $perm_before
              && !lstat $perm_file . '.pending',
            '(64) a permanent EACCES rename stops at its bound - nineteen attempts, slept not spun, loud with EACCES in words, the old record standing and no staging leftover' )
          or diag("ok=" . ( $perm_ok || 0 ) . " attempts $perm_tries elapsed $perm_elapsed error: $perm_error");

        $rt->{auth}->add_user( username => 'hold_perm', password => 'hold-perm-1234567', role => 'helper' );
        my ( undef, $psess_cookie, $psess_id ) = login( $rt, 'hold_perm', 'hold-perm-1234567' );
        my $psess_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$psess_id.json" );
        my $psess_before = ordinary( $rt, $psess_cookie );
        $PLAN_UNLINK_573{$psess_file} = [ ($E573{EACCES}) x 30 ];
        my $psess_start = Time::HiRes::time();
        my $psess_ok = $as_windows->( sub { eval { $rt->{sessions}->delete($psess_id); 1 } } );
        my $psess_elapsed = Time::HiRes::time() - $psess_start;
        my $psess_error = $@ || '';
        my $psess_tries = $ATTEMPT_573{$psess_file} || 0;
        delete $PLAN_UNLINK_573{$psess_file};
        ok( $psess_before == 200 && !$psess_ok && $psess_tries == 19
              && $psess_elapsed >= 0.4 && $psess_elapsed < 6
              && index( $psess_error, $errno_words->( $E573{EACCES} ) ) >= 0
              && -f $psess_file && ordinary( $rt, $psess_cookie ) == 200,
            '(64) a permanent EACCES unlink stops at the same bound - nineteen attempts, loud with EACCES in words, the live session never certified gone' )
          or diag("ok=" . ( $psess_ok || 0 ) . " attempts $psess_tries elapsed $psess_elapsed error: $psess_error");

      SKIP: {
            skip 'this leg is Windows, where the hold retry is the contract - the POSIX non-retry cell', 1
              if $^O eq 'MSWin32';
            my $posix_file = File::Spec->catfile( $hold_dir, 'posix.json' );
            wfile( $posix_file, "old-posix-573\n" );
            my $posix_before = $slurp573->($posix_file);
            $PLAN_RENAME_573{$posix_file} = [ $E573{EACCES} ];
            my $posix_ok = eval {
                $rt->{paths}->atomic_write_secure( $posix_file . '.pending', $posix_file, "new-posix-573\n" );
                1;
            };
            my $posix_error = $@ || '';
            my $posix_tries = $ATTEMPT_573{$posix_file} || 0;
            delete $PLAN_RENAME_573{$posix_file};
            ok( !$posix_ok && $posix_tries == 1
                  && index( $posix_error, $errno_words->( $E573{EACCES} ) ) >= 0
                  && $posix_before =~ /old-posix-573/ && $slurp573->($posix_file) eq $posix_before
                  && !lstat $posix_file . '.pending',
                '(64) POSIX retries no hold - one EACCES attempt, loud in words, the old record standing' )
              or diag("ok=" . ( $posix_ok || 0 ) . " attempts $posix_tries error: $posix_error");
        }

        # The errno changing under the loop, judged as the honest
        # contract and not as the code stands: EACCES, another
        # process deletes the record, the retry answers ENOENT
        # beside a record really gone. The goal of a logout is a
        # dead session and it is dead; a 500 for it is the defect
        # this cell exists to show, and the plan deletes for real
        # before answering, so a fix that rechecks absence passes
        # and one that merely swallows ENOENT beside a standing
        # record is not what is asked for here. Removal is the
        # same judgement at its own seat.
        $rt->{auth}->add_user( username => 'hold_race', password => 'hold-race-1234567', role => 'helper' );
        my ( undef, $race_cookie, $race_id ) = login( $rt, 'hold_race', 'hold-race-1234567' );
        my $race_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$race_id.json" );
        my $race_before = ordinary( $rt, $race_cookie );
        $PLAN_UNLINK_573{$race_file} = [
            $E573{EACCES},
            { errno => $E573{ENOENT}, before => sub { CORE::unlink($race_file) } },
        ];
        my ( $race_code, $race_body ) = $as_windows->( sub {
            my @answer = eval { request( $rt, path => '/logout', cookie => $race_cookie ) };
            return @answer ? @answer[ 0, 1 ] : ( 0, $@ || '' );
        } );
        my $race_tries = $ATTEMPT_573{$race_file} || 0;
        delete $PLAN_UNLINK_573{$race_file};
        ok( $race_before == 200 && $race_tries >= 2 && $race_code == 302
              && !lstat $race_file && ordinary( $rt, $race_cookie ) == 401,
            '(64) a session deleted by another process between the hold and the retry logs out clean - EACCES then ENOENT beside a record really gone is a dead session, never a 500' )
          or diag("before $race_before logout $race_code attempts $race_tries body: $race_body");

        $rt->{auth}->add_user( username => 'hold_rgone', password => 'hold-rgone-123456', role => 'helper' );
        my ( undef, $rgone_cookie ) = login( $rt, 'hold_rgone', 'hold-rgone-123456' );
        my $rgone_file = File::Spec->catfile( $rt->{paths}->users_root, 'hold_rgone.json' );
        my $rgone_before = ordinary( $rt, $rgone_cookie );
        $PLAN_UNLINK_573{$rgone_file} = [
            $E573{EACCES},
            { errno => $E573{ENOENT}, before => sub { CORE::unlink($rgone_file) } },
        ];
        my $rgone_ok = $as_windows->( sub { eval { $rt->{auth}->remove_user('hold_rgone'); 1 } } );
        my $rgone_error = $@ || '';
        my $rgone_tries = $ATTEMPT_573{$rgone_file} || 0;
        delete $PLAN_UNLINK_573{$rgone_file};
        ok( $rgone_before == 200 && $rgone_tries >= 2 && $rgone_ok
              && !lstat $rgone_file && ordinary( $rt, $rgone_cookie ) == 401
              && ordinary( $rt, $stand_cookie ) == 200,
            '(64) an account removed by another process between the hold and the retry is removed - EACCES then ENOENT beside a record really gone never dies loud over a goal achieved' )
          or diag("before $rgone_before ok=" . ( $rgone_ok || 0 ) . " attempts $rgone_tries error: $rgone_error");
        chdir_to( $REPO );
    }

    # --- (65) A real Windows hold, on storage itself ----------------
    # Cell 64 hardcodes the errnos, so it can never show that a
    # real sharing violation answers one of them, for a rename
    # over a held record or for its unlink, which need not agree.
    # A child process holds the record open read - the sweep
    # reader and the scanner of the defect - and is released by
    # the very first refusal under judgement, through the seam's
    # one-shot hook with the errno restored after it, then lets
    # go a tenth of a second later, inside the bound and after a
    # retry has had to happen. No clock is raced: a hold that
    # cleared before the operation records no refusal and one
    # attempt, and reds; an errno outside the list is never
    # retried, dies loud, and reds with the errno named. The
    # revoke is the rename, the session delete the unlink.
  SKIP: {
        skip 'no Windows storage here to hold a record against its rename or unlink - the real hold cells', 4
          if $^O ne 'MSWin32';
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = build_runtime($home);
        $rt->{auth}->add_user( username => 'real_stand', password => 'real-stand-12345', role => 'helper' );
        my ( undef, $stand_cookie ) = login( $rt, 'real_stand', 'real-stand-12345' );
        my $holder = File::Spec->catfile( $home, 'hold573-child.pl' );
        wfile( $holder, <<'HOLDER573' );
use strict;
use warnings;
my ( $ready, $release, $record ) = @ARGV;
open my $held, '<:raw', $record or die "holder cannot open $record: $!";
my $read = <$held>;
open my $fh, '>', $ready or die "holder cannot write $ready: $!";
print {$fh} "held\n";
close $fh or die "holder cannot close $ready: $!";
my $deadline = time() + 15;
while ( !-e $release && time() < $deadline ) {
    select undef, undef, undef, 0.01;
}
select undef, undef, undef, 0.12;
close $held;
exit 0;
HOLDER573
        my $hold_record = sub {
            my ( $record, $tag ) = @_;
            require IPC::Open3;
            my $ready   = File::Spec->catfile( $home, "hold573-$tag-ready" );
            my $release = File::Spec->catfile( $home, "hold573-$tag-release" );
            my ( $in, $out );
            my $pid = IPC::Open3::open3( $in, $out, undef, $^X, $holder, $ready, $release, $record );
            close $in;
            my $deadline = Time::HiRes::time() + 10;
            while ( !-e $ready && Time::HiRes::time() < $deadline ) {
                Time::HiRes::sleep(0.01);
            }
            if ( !-e $ready ) {
                kill 'KILL', $pid;
                waitpid $pid, 0;
                die "the holder child never held $record, so no hold cell may judge it";
            }
            $REFUSAL_HOOK_573{$record} = sub {
                open my $fh, '>', $release or return;
                print {$fh} "go\n";
                close $fh;
            };
            return ( $pid, $out, $ready, $release );
        };
        my $let_go = sub {
            my ( $pid, $out, $release ) = @_;
            if ( !-e $release ) {
                open my $fh, '>', $release;
                print {$fh} "go\n" if $fh;
                close $fh if $fh;
            }
            waitpid $pid, 0;
            close $out if $out;
            return;
        };
        my %hold_errno = map { $E573{$_} => 1 } qw(EACCES EPERM EBUSY);

        $rt->{auth}->add_user( username => 'real_revoke', password => 'real-revoke-12345', role => 'helper' );
        my ( undef, $revoke_cookie ) = login( $rt, 'real_revoke', 'real-revoke-12345' );
        my $revoke_file = File::Spec->catfile( $rt->{paths}->users_root, 'real_revoke.json' );
        my $revoke_before = ordinary( $rt, $revoke_cookie );
        my ( $rpid, $rout, $rready, $rrelease ) = $hold_record->( $revoke_file, 'revoke' );
        ok( $revoke_before == 200 && -f $revoke_file && -e $rready,
            'premise: a live session, and another process holding its account record open read, proven by its own ready file' );
        $PLAN_RENAME_573{$revoke_file} = [];
        my $revoke_ok = eval { $rt->{auth}->revoke_sessions('real_revoke'); 1 };
        my $revoke_error = $@ || '';
        my $revoke_tries = $ATTEMPT_573{$revoke_file} || 0;
        my $revoke_errno = $FIRST_ERRNO_573{$revoke_file};
        delete $PLAN_RENAME_573{$revoke_file};
        delete $REFUSAL_HOOK_573{$revoke_file};
        $let_go->( $rpid, $rout, $rrelease );
        ok( $revoke_ok && $revoke_tries >= 2 && defined $revoke_errno
              && $hold_errno{$revoke_errno}
              && ordinary( $rt, $revoke_cookie ) == 401
              && ordinary( $rt, $stand_cookie ) == 200,
            '(65) a revoke over a really held account record lands inside the bound - storage refused the rename first, with a hold errno, and the session is cut' )
          or diag( "ok=" . ( $revoke_ok || 0 ) . " attempts $revoke_tries first errno "
              . ( defined $revoke_errno ? "$revoke_errno (" . $errno_words->($revoke_errno) . ')' : 'none recorded' )
              . " error: $revoke_error" );

        $rt->{auth}->add_user( username => 'real_out', password => 'real-out-pass-123', role => 'helper' );
        my ( undef, $out_cookie, $out_id ) = login( $rt, 'real_out', 'real-out-pass-123' );
        my $out_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$out_id.json" );
        my $out_before = ordinary( $rt, $out_cookie );
        my ( $opid, $oout, $oready, $orelease ) = $hold_record->( $out_file, 'session' );
        ok( $out_before == 200 && -f $out_file && -e $oready,
            'premise: a live session, and another process holding its session record open read' );
        $PLAN_UNLINK_573{$out_file} = [];
        my $out_ok = eval { $rt->{sessions}->delete($out_id); 1 };
        my $out_error = $@ || '';
        my $out_tries = $ATTEMPT_573{$out_file} || 0;
        my $out_errno = $FIRST_ERRNO_573{$out_file};
        delete $PLAN_UNLINK_573{$out_file};
        delete $REFUSAL_HOOK_573{$out_file};
        $let_go->( $opid, $oout, $orelease );
        ok( $out_ok && $out_tries >= 2 && defined $out_errno && $hold_errno{$out_errno}
              && !lstat $out_file && ordinary( $rt, $out_cookie ) == 401,
            '(65) a session delete against a really held record lands inside the bound - storage refused the unlink first, with a hold errno, and the cookie is dead' )
          or diag( "ok=" . ( $out_ok || 0 ) . " attempts $out_tries first errno "
              . ( defined $out_errno ? "$out_errno (" . $errno_words->($out_errno) . ')' : 'none recorded' )
              . " error: $out_error" );
        chdir_to( $REPO );
    }

    # --- (66) The Windows wrapper, staged and invoked by name -------
    # The bypass ensured the core alone, so a fresh home never got
    # cli/dd/auth at all. Cell 55 asks only that a file stand
    # there, which an empty file satisfies whole, and nothing
    # invokes the name the staging exists for. THE CONTRACT: a
    # fresh-home command stages the managed wrapper - ownership
    # and version markers, the core it delegates to named in it -
    # and the wrapper answers by its own name, writing and reading
    # the same store the switchboard does. A standing name keeps
    # the bypass byte for byte: a directory and a dangling name
    # alike, the command still answering and the core staged
    # beside them. Only a real Windows leg takes this seat.
  SKIP: {
        skip 'the switchboard bypasses no wrapper off Windows - the staged wrapper cells', 7
          if $^O ne 'MSWin32';
        require Developer::Dashboard::InternalCLI;
        my $version = $Developer::Dashboard::InternalCLI::VERSION;
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        chdir_to( $home );
        my $wrapper = File::Spec->catfile( $home, '.developer-dashboard', 'cli', 'dd', 'auth' );
        my $core    = File::Spec->catfile( $home, '.developer-dashboard', 'cli', 'dd', '_dashboard-core' );
        ok( !lstat $wrapper && !lstat $core && defined $version && $version ne '',
            'premise: a fresh home with no wrapper and no core standing anywhere' );
        my ( $healthy_out, $healthy_exit ) = run_d2_cmd( 'auth', 'list-users' );
        my $staged = -f $wrapper ? $slurp573->($wrapper) : '';
        ok( $healthy_exit == 0 && $healthy_out =~ /\[\s*\]/ && -f $wrapper && -f $core
              && $staged =~ /^# developer-dashboard-managed-helper: auth\r?$/m
              && $staged =~ /^# developer-dashboard-managed-helper-version: \Q$version\E\r?$/m
              && $staged =~ /_dashboard-core/ && length($staged) > 200,
            '(66) a fresh-home Windows command stages the managed wrapper whole - ownership and current version markers, the core it delegates to, never an empty name' )
          or diag( "exit $healthy_exit wrapper " . ( -f $wrapper ? length($staged) . ' bytes' : 'absent' )
              . " core " . ( -f $core ? 1 : 0 ) . ", output: $healthy_out" );

        my $by_name = sub {
            my (@args) = @_;
            my $status;
            my ( $stdout, $stderr ) = capture { $status = system $^X, $wrapper, @args };
            return ( $stdout . $stderr, defined $status ? $status >> 8 : -1 );
        };
        my ( $add_out, $add_exit )   = $by_name->( 'add-user', 'wrap573', 'wrap-pass-123456' );
        my ( $list_out, $list_exit ) = $by_name->('list-users');
        my ( $d2_out, $d2_exit )     = run_d2_cmd( 'auth', 'list-users' );
        ok( $add_exit == 0 && $add_out =~ /wrap573/ && $list_exit == 0
              && $list_out =~ /wrap573/ && $d2_exit == 0 && $d2_out =~ /wrap573/,
            '(66) cli/dd/auth answers by its own name - it adds a user, lists it, and the switchboard reads the same store' )
          or diag("add $add_exit [$add_out] list $list_exit [$list_out] d2 $d2_exit [$d2_out]");

        my $dir_home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $dir_home;
        chdir_to( $dir_home );
        my $dir_wrapper = File::Spec->catfile( $dir_home, '.developer-dashboard', 'cli', 'dd', 'auth' );
        my $dir_core    = File::Spec->catfile( $dir_home, '.developer-dashboard', 'cli', 'dd', '_dashboard-core' );
        my $operator    = File::Spec->catfile( $dir_wrapper, 'operator-573.txt' );
        wfile( $operator, "the operator own directory-573\n" );
        my $operator_before = $slurp573->($operator);
        ok( -d $dir_wrapper && !lstat $dir_core
              && $operator_before =~ /operator own directory-573/ && $slurp573->($operator) eq $operator_before,
            'premise: a directory standing at the wrapper name in a fresh home, an operator file inside it, no core yet' );
        my ( $dir_out, $dir_exit ) = run_d2_cmd( 'auth', 'list-users' );
        ok( $dir_exit == 0 && $dir_out =~ /\[\s*\]/ && -d $dir_wrapper
              && $operator_before =~ /operator own directory-573/ && $slurp573->($operator) eq $operator_before
              && -f $dir_core,
            '(66) a directory at the wrapper name keeps the bypass byte for byte - auth answers, the directory and its file untouched, the core staged beside them' )
          or diag("exit $dir_exit, output: $dir_out");

      SKIP: {
            my $link_home = tempdir( CLEANUP => 1 );
            $ENV{HOME} = $link_home;
            chdir_to( $link_home );
            my $link_wrapper = File::Spec->catfile( $link_home, '.developer-dashboard', 'cli', 'dd', 'auth' );
            my $link_core    = File::Spec->catfile( $link_home, '.developer-dashboard', 'cli', 'dd', '_dashboard-core' );
            my $target       = File::Spec->catfile( $link_home, 'no-such-wrapper-573' );
            make_path( dirname($link_wrapper) );
            my $made = eval { symlink $target, $link_wrapper };
            skip 'no symlink can be staged on this Windows leg - the dangling wrapper cells', 2
              if !$made || !lstat $link_wrapper;
            my $pointed = readlink $link_wrapper;
            ok( lstat $link_wrapper && !-e $link_wrapper && !lstat $target
                  && defined $pointed && $pointed ne '' && !lstat $link_core,
                'premise: a dangling name standing at the wrapper in a fresh home, its target nowhere, no core yet' );
            my ( $link_out, $link_exit ) = run_d2_cmd( 'auth', 'list-users' );
            ok( $link_exit == 0 && $link_out =~ /\[\s*\]/ && lstat $link_wrapper
                  && !-e $link_wrapper && !lstat $target
                  && ( readlink $link_wrapper // '' ) eq $pointed && -f $link_core,
                '(66) a dangling wrapper name keeps the bypass exactly - auth answers, the name still dangling where it pointed, nothing created at its target, the core staged beside it' )
              or diag("exit $link_exit, output: $link_out");
        }
        chdir_to( $REPO );
    }
}

# =====================================================================
# (67) Hugo L1: the legacy login race. A legacy login reads the
# record, pays the PBKDF2 derivation (about 0.6 seconds), then
# renames a record built from that stale read, with no lock and
# no re-read. A rotation, revocation or removal landing in that
# window is overwritten or recreated, and the login walks away
# with a fresh-epoch session: the old password stands again, a
# removed account returns, a revoked epoch resurrects. The epoch
# backfill is the same seat - the derivation is the verify, the
# rename is the backfill. THE CONTRACT: the record is re-read
# before the rename and a changed or vanished record refuses the
# stale write, under a per-account lock; a removed account is
# never recreated. Either honest order passes: re-read refusal
# (the raced login gets no live session) or lock serialisation
# (the incident command lands after the login and still wins).
# The seam is the derivation itself, wrapped in process: the
# real derivation runs whole, then the real d2 command is spawned
# as a child into the window before the derivation answers.
# SLOW IS NOT LOCKED (Sana, pin attack): a child that merely
# started slowly on a loaded Windows leg, given thirty seconds
# in the window and sixty after it, lands after the login and
# wins anyway - a vacuous pass that never raced anything. So the
# child carries a progress witness (PERL5OPT, the standing seam
# shape): entry to the real account operation itself - add_user,
# remove_user, revoke_sessions - writes a marker, before any
# lock that operation may take. The window waits generously for
# that marker (startup, however loaded, is not the pin), and a
# child that never reaches the operation dies loud as
# inconclusive, never passes. Once reached, the operation is
# small (one derivation at most), so thirty seconds from the
# marker separates landed-in-window from held at the lock: a
# locking fix holds it there, the login finishes, the child then
# lands and must still win - the pin can never deadlock the fix
# it asks for, and no slow start can masquerade as that lock.
# =====================================================================
{
    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    $rt->{auth}->add_user( username => 'race_stand', password => 'race-stand-12345', role => 'helper' );
    my ( undef, $stand_cookie ) = login( $rt, 'race_stand', 'race-stand-12345' );
    # Stage the CLI in this home once, so a child command in the
    # window is the command itself, never first-run staging.
    run_d2_cmd( 'auth', 'list-users' );

    # The child progress witness: loaded into every perl of the
    # chain through PERL5OPT, it wraps the account operations the
    # moment Auth is required and notes entry to one, in the
    # marker file the parent names. Entry is before any lock the
    # operation itself may take, which is exactly the line
    # between a slow start and a held child.
    my $wit_dir = tempdir( CLEANUP => 1 );
    wfile( File::Spec->catfile( $wit_dir, 'RaceWitness573.pm' ), <<'WITNESS' );
package RaceWitness573;
use strict;
use warnings;
# Raw, never text: see Lock573, proof 1237 Windows CRLF.
sub _note {
    my ($what) = @_;
    my $marker = $ENV{DD573_RACE_MARKER} or return;
    if ( open my $fh, '>>:raw', $marker ) { print {$fh} "$what\n"; close $fh }
    return;
}
my $wrapped = 0;
sub _wrap {
    return if $wrapped++;
    my $pkg = 'Developer::Dashboard::Auth';
    for my $method (qw(add_user remove_user revoke_sessions revoke_all_sessions)) {
        my $real = $pkg->can($method) or next;
        no strict 'refs';
        no warnings 'redefine';
        *{"${pkg}::$method"} = sub { _note("reached $method"); return $real->(@_) };
    }
    return;
}
BEGIN {
    *CORE::GLOBAL::require = sub (_) {
        my ($what) = @_;

        # The real require runs in the CALLER package, never
        # this seam's (proof 1230, Windows): a required file
        # with no package line of its own takes its caller's
        # package, and Win32API::File requires exactly such a
        # file, cFile.pc, for its constants. Called plainly
        # from here, FS_CASE_SENSITIVE and every sibling landed
        # in the seam package, the module read as loaded, and
        # File::Spec::Win32::case_tolerant died on the missing
        # constant before any raced command reached the
        # operation. The line directive keeps a failed require
        # naming the place that asked for it, not this eval.
        my ( $caller, $file, $line ) = caller();
        $caller = 'main'
          if !defined $caller || $caller !~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/;
        my $where = ( defined $file && $file !~ /["\r\n]/
              && defined $line && $line =~ /\A[0-9]+\z/ )
          ? qq{#line $line "$file"\n} : '';
        my $answer = eval "package $caller;\n$where" . 'CORE::require($what)';
        my $error  = $@;
        die $error if defined $error && $error ne '';
        _wrap() if defined $what && $what =~ m{Developer/Dashboard/Auth\.pm$};
        return $answer;
    };
}
1;
WITNESS

    my $legacy = sub {
        my ( $name, $pass, %extra ) = @_;
        my $salt = "legacy-salt-for-$name";
        my $file = File::Spec->catfile( $rt->{paths}->users_root, "$name.json" );
        wfile( $file, $JSON->encode( {
            username      => $name,
            role          => 'helper',
            salt          => $salt,
            password_hash => sha256_hex( join ':', $salt, $name, $pass ),
            updated_at    => '2026-01-01T00:00:00Z',
            %extra,
        } ) );
        return $file;
    };

    # Spawn one real d2 command without waiting: file stdin and
    # capture, no pipes, the standing runner shape.
    my $spawn_d2 = sub {
        my ( $marker, @args ) = @_;
        require IPC::Open3;
        local $ENV{PERL5LIB} = join( $Config::Config{path_sep}, $wit_dir, $ENV{PERL5LIB} );
        local $ENV{PERL5OPT} = join( ' ',
            grep { defined $_ && $_ ne '' } ( $ENV{PERL5OPT}, '-MRaceWitness573' ) );
        local $ENV{DD573_RACE_MARKER} = $marker;
        my ( $cfh, $capture ) = tempfile( 'd2-573-race-XXXXXX', TMPDIR => 1, UNLINK => 0 );
        my ( $ifh, $in_path ) = tempfile( 'd2-573-race-in-XXXXXX', TMPDIR => 1, UNLINK => 0 );
        close $ifh;
        open my $in_read, '<', $in_path or die "Unable to open $in_path: $!";
        my $pid = IPC::Open3::open3( '<&' . fileno($in_read), '>&' . fileno($cfh), undef,
            $^X, '-I' . File::Spec->catdir( $REPO, 'lib' ),
            File::Spec->catfile( $REPO, 'bin', 'd2' ), @args );
        die "Unable to launch the raced d2 command (@args)" if !$pid;
        return { pid => $pid, capture => $capture, cfh => $cfh,
            in_read => $in_read, in_path => $in_path, args => \@args };
    };
    my $poll_child = sub {
        my ($child) = @_;
        return @{ $child->{answer} } if $child->{answer};
        my $done = waitpid( $child->{pid}, POSIX::WNOHANG() );
        return if $done != $child->{pid};
        my $status = $?;
        close $child->{cfh};
        close $child->{in_read};
        CORE::unlink( $child->{in_path} );
        my $out = '';
        if ( open my $fh, '<:raw', $child->{capture} ) {
            $out = do { local $/; scalar <$fh> } // '';
            close $fh;
        }
        CORE::unlink( $child->{capture} );
        $child->{answer} = [ $out, ( $status & 127 ) ? 128 + ( $status & 127 ) : $status >> 8 ];
        return @{ $child->{answer} };
    };
    my $wait_child = sub {
        my ( $child, $bound ) = @_;
        my $until = Time::HiRes::time() + $bound;
        while (1) {
            my @answer = $poll_child->($child);
            return @answer if @answer;
            return if Time::HiRes::time() >= $until;
            Time::HiRes::sleep(0.05);
        }
    };

    {
        my ( $true, $diag ) = require_seam_package_true_573( $wit_dir, 'RaceWitness573' );
        ok( $true,
            'premise: the witness require seam is package-true - a package-less constants file lands in its own module and case_tolerant answers, never the seam package' )
          or diag($diag);
    }

    # The witness proved before any race leans on it: one real
    # command, the marker must name the operation it reached. A
    # chain that drops PERL5OPT fails here by name, never as a
    # race that looked locked.
    {
        my $marker = File::Spec->catfile( $wit_dir, 'premise.marker' );
        my $child  = $spawn_d2->( $marker, 'auth', 'add-user', 'race_wit', 'race-wit-pass-123' );
        my @answer = $wait_child->( $child, 120 );
        my $noted  = '';
        if ( open my $fh, '<', $marker ) { $noted = do { local $/; scalar <$fh> } // ''; close $fh }
        ok( @answer && $answer[1] == 0 && $noted =~ /^reached add_user$/m,
            'premise: the progress witness really notes the account operation a real child reaches' )
          or diag( "answer @answer, marker: $noted" );
    }

    # One raced login: the first derivation of the login runs
    # whole, the incident command is spawned into the window
    # behind it, and only then does the derivation answer.
    my $raced_login = sub {
        my ( $name, $pass, @command ) = @_;
        my $real  = \&Developer::Dashboard::Auth::_pbkdf2_hmac_sha256_hex;
        my $fired = 0;
        my ( $child, $in_window, @child_answer );
        my @login_answer;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::Auth::_pbkdf2_hmac_sha256_hex = sub {
                my $derived = $real->(@_);
                if ( !$fired++ ) {
                    my $marker = File::Spec->catfile( $wit_dir, "race-$name.marker" );
                    $child = $spawn_d2->( $marker, @command );

                    # Startup first, generously: however loaded
                    # the leg, the child must REACH the operation
                    # before the window can judge anything. Never
                    # reached is inconclusive and dies loud - the
                    # slow child Sana named cannot pass as a lock.
                    my $until = Time::HiRes::time() + 120;
                    while ( !-e $marker ) {
                        @child_answer = $poll_child->($child);
                        die "the raced command (@command) finished without reaching the account "
                          . "operation, so nothing was raced: @child_answer"
                          if @child_answer;
                        die "the raced command (@command) never reached the account operation "
                          . "in 120 seconds - a slow child, inconclusive, never a lock"
                          if Time::HiRes::time() >= $until;
                        Time::HiRes::sleep(0.05);
                    }

                    # Reached. The operation is small - one
                    # derivation at most - so thirty seconds from
                    # the marker is the honest line: out inside it
                    # landed in the window, still in past it is
                    # held, at the lock the fix may take.
                    @child_answer = $wait_child->( $child, 30 );
                    $in_window = @child_answer ? 1 : 0;
                }
                return $derived;
            };
            @login_answer = login( $rt, $name, $pass );
        }
        die "the derivation seam never fired for $name, so nothing was raced" if !$fired;
        if ( !@child_answer ) {
            @child_answer = $wait_child->( $child, 60 );
            if ( !@child_answer ) {
                kill 'KILL', $child->{pid};
                $wait_child->( $child, 5 );
                die "the raced command (@command) never finished, in the window or after it";
            }
        }
        return ( @login_answer, @child_answer, $in_window );
    };

    # Rotation in the window.
    my $rot_file = $legacy->( 'race_rot', 'race-rot-old-1234' );
    ok( -f $rot_file && ordinary( $rt, $stand_cookie ) == 200,
        'premise: a legacy single-round account standing, the stander live beside it' );
    my ( $rot_code, $rot_cookie, undef, $rot_out, $rot_exit, $rot_window ) = $raced_login->(
        'race_rot', 'race-rot-old-1234', 'auth', 'add-user', 'race_rot', 'race-rot-new-5678' );
    my ( $new_code, $new_cookie ) = login( $rt, 'race_rot', 'race-rot-new-5678' );
    my ($old_code) = login( $rt, 'race_rot', 'race-rot-old-1234' );
    ok( $rot_exit == 0 && $new_code == 302 && ordinary( $rt, $new_cookie ) == 200
          && $old_code == 401 && ordinary( $rt, $rot_cookie ) == 401
          && ordinary( $rt, $stand_cookie ) == 200,
        '(67) a rotation in the legacy derivation window is never overwritten - the new password stands, the old is refused, the raced login holds no live session' )
      or diag( "child exit $rot_exit in-window $rot_window, raced login $rot_code, new $new_code, old $old_code, "
          . "raced cookie " . ordinary( $rt, $rot_cookie ) . ", child output: $rot_out" );

    # Removal in the window.
    my $gone_file = $legacy->( 'race_gone', 'race-gone-pass-12' );
    my ( $gone_code, $gone_cookie, undef, $gone_out, $gone_exit, $gone_window ) = $raced_login->(
        'race_gone', 'race-gone-pass-12', 'auth', 'remove-user', 'race_gone' );
    my ($gone_again) = login( $rt, 'race_gone', 'race-gone-pass-12' );
    ok( $gone_exit == 0 && !lstat $gone_file && $gone_again == 401
          && ordinary( $rt, $gone_cookie ) == 401 && ordinary( $rt, $stand_cookie ) == 200,
        '(67) a removal in the window is never recreated - no record stands, the password is refused, the raced login holds nothing' )
      or diag( "child exit $gone_exit in-window $gone_window, raced login $gone_code, record standing "
          . ( lstat $gone_file ? 1 : 0 ) . ", login again $gone_again, child output: $gone_out" );

    # Revocation in the window, a live session bound to the
    # legacy record own epoch standing before it.
    my $epoch = 'e573' x 16;
    $legacy->( 'race_rev', 'race-rev-pass-123', session_epoch => $epoch );
    my $rev_id = 'b1573' x 12 . 'b157';
    wfile( File::Spec->catfile( $rt->{paths}->sessions_root, "$rev_id.json" ),
        $JSON->encode( {
            session_id    => $rev_id,
            username      => 'race_rev',
            role          => 'helper',
            remote_addr   => $REMOTE,
            session_epoch => $epoch,
            created_at    => strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 600 ) ),
            expires_at    => strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() + 6 * 3600 ) ),
            updated_at    => strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 600 ) ),
        } ) );
    my $rev_cookie = "dashboard_session=$rev_id";
    ok( ordinary( $rt, $rev_cookie ) == 200,
        'premise: a session bound to the legacy record epoch is live before the race' );
    my ( $rev_code, $raced_cookie, undef, $rev_out, $rev_exit, $rev_window ) = $raced_login->(
        'race_rev', 'race-rev-pass-123', 'auth', 'revoke-sessions', 'race_rev' );
    my ( $fresh_code, $fresh_cookie ) = login( $rt, 'race_rev', 'race-rev-pass-123' );
    ok( $rev_exit == 0 && ordinary( $rt, $rev_cookie ) == 401
          && ordinary( $rt, $raced_cookie ) == 401
          && $fresh_code == 302 && ordinary( $rt, $fresh_cookie ) == 200
          && ordinary( $rt, $stand_cookie ) == 200,
        '(67) a revocation in the window never resurrects - the old epoch stays cut, the raced login holds nothing, the password logs in fresh' )
      or diag( "child exit $rev_exit in-window $rev_window, raced login $rev_code, old cookie "
          . ordinary( $rt, $rev_cookie ) . ", raced cookie " . ordinary( $rt, $raced_cookie )
          . ", fresh $fresh_code, child output: $rev_out" );

    ok( !$rev_window || $rev_code != 302,
        '(76) CodeRabbit minor: a legacy login whose upgrade was refused stale in the window is never a 302 with a born-dead cookie - refused or serialised, never false success' )
      or diag("in-window $rev_window, raced login $rev_code, cookie [$raced_cookie]");

    # The epoch backfill seat: a stretched epoch-less record,
    # the derivation is the verify itself.
    $rt->{auth}->add_user( username => 'race_bf', password => 'race-bf-pass-1234', role => 'helper' );
    my $bf_file = File::Spec->catfile( $rt->{paths}->users_root, 'race_bf.json' );
    {
        open my $fh, '<:raw', $bf_file or die "Unable to read $bf_file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$fh> } );
        close $fh;
        delete $record->{session_epoch};
        wfile( $bf_file, $JSON->encode($record) );
    }
    my ( $bf_code, $bf_cookie, undef, $bf_out, $bf_exit, $bf_window ) = $raced_login->(
        'race_bf', 'race-bf-pass-1234', 'auth', 'remove-user', 'race_bf' );
    my ($bf_again) = login( $rt, 'race_bf', 'race-bf-pass-1234' );
    ok( $bf_exit == 0 && !lstat $bf_file && $bf_again == 401
          && ordinary( $rt, $bf_cookie ) == 401 && ordinary( $rt, $stand_cookie ) == 200,
        '(67) the epoch backfill likewise - a removal during the verify derivation is never recreated by the backfill rename' )
      or diag( "child exit $bf_exit in-window $bf_window, raced login $bf_code, record standing "
          . ( lstat $bf_file ? 1 : 0 ) . ", login again $bf_again, child output: $bf_out" );

    # The backfill seat raced by a rotation, not only a removal
    # (Sana, pin attack): removal proves never-recreate, but a
    # backfill that re-reads only for absence still overwrites a
    # rotation whole with the stale record and its old password.
    $rt->{auth}->add_user( username => 'race_bfr', password => 'race-bfr-old-1234', role => 'helper' );
    my $bfr_file = File::Spec->catfile( $rt->{paths}->users_root, 'race_bfr.json' );
    {
        open my $fh, '<:raw', $bfr_file or die "Unable to read $bfr_file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$fh> } );
        close $fh;
        delete $record->{session_epoch};
        wfile( $bfr_file, $JSON->encode($record) );
    }
    my ( $bfr_code, $bfr_cookie, undef, $bfr_out, $bfr_exit, $bfr_window ) = $raced_login->(
        'race_bfr', 'race-bfr-old-1234', 'auth', 'add-user', 'race_bfr', 'race-bfr-new-5678' );
    my ( $bfr_new_code, $bfr_new_cookie ) = login( $rt, 'race_bfr', 'race-bfr-new-5678' );
    my ($bfr_old_code) = login( $rt, 'race_bfr', 'race-bfr-old-1234' );
    ok( $bfr_exit == 0 && $bfr_new_code == 302 && ordinary( $rt, $bfr_new_cookie ) == 200
          && $bfr_old_code == 401 && ordinary( $rt, $bfr_cookie ) == 401
          && ordinary( $rt, $stand_cookie ) == 200,
        '(67) the epoch backfill likewise - a rotation during the verify derivation is never overwritten, the new password stands and the raced login holds nothing' )
      or diag( "child exit $bfr_exit in-window $bfr_window, raced login $bfr_code, new $bfr_new_code, "
          . "old $bfr_old_code, raced cookie " . ordinary( $rt, $bfr_cookie ) . ", child output: $bfr_out" );

    # Amazon Q, 19 Dec 2026: the stale backfill returns the
    # epoch-less record, said to mint a born-dead cookie. The
    # route refuses a record with no valid epoch in words
    # (App.pm _handle_login), so no cookie is issued - pinned
    # on the status itself here, where the cells above judged
    # only that the raced login holds no live session.
    ok( !$bf_window || $bf_code != 302,
        '(82) a backfill refused stale by a removal in the window is never a 302 - the epoch-less record mints no cookie' )
      or diag("in-window $bf_window, raced login $bf_code, cookie [$bf_cookie]");
    ok( !$bfr_window || $bfr_code != 302,
        '(82) a backfill refused stale by a rotation in the window is never a 302 either' )
      or diag("in-window $bfr_window, raced login $bfr_code, cookie [$bfr_cookie]");

    # Guard: an unraced legacy login still upgrades and lives.
    $legacy->( 'race_calm', 'race-calm-pass-12' );
    my ( $calm_code, $calm_cookie ) = login( $rt, 'race_calm', 'race-calm-pass-12' );
    ok( $calm_code == 302 && ordinary( $rt, $calm_cookie ) == 200
          && ordinary( $rt, $stand_cookie ) == 200,
        '(67) guard: an unraced legacy login still works whole, the stander standing' )
      or diag("calm login $calm_code");

    # --- (78) The modern login raced, the seat cell 76 named ----
    # A PBKDF2 record already carrying a valid epoch takes no
    # login write at all: no upgrade, no backfill, and so no
    # re-read stands between the derivation and the session
    # minted from the record as it was. The legacy cells above
    # cannot see this seat - their writes re-read - and this is
    # the record every current account actually holds. Same
    # seam, same witness, same conditioning: landed in the
    # window means the login is refused, held at a lock means
    # the child lands after and still wins. Never a 302 whose
    # cookie is dead on its first request.
    my $modern_record = sub {
        my ($name) = @_;
        my $file = File::Spec->catfile( $rt->{paths}->users_root, "$name.json" );
        open my $fh, '<:raw', $file or die "Unable to read $file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$fh> } );
        close $fh;
        return $record;
    };
    $rt->{auth}->add_user( username => 'm_rot',  password => 'm-rot-old-12345',  role => 'helper' );
    $rt->{auth}->add_user( username => 'm_rev',  password => 'm-rev-pass-12345', role => 'helper' );
    $rt->{auth}->add_user( username => 'm_gone', password => 'm-gone-pass-1234', role => 'helper' );
    my @modern = map { $modern_record->($_) } qw(m_rot m_rev m_gone);
    my ( undef, $m_rev_live ) = login( $rt, 'm_rev', 'm-rev-pass-12345' );
    ok( ( grep { ( $_->{password_scheme} || '' ) eq 'pbkdf2-hmac-sha256'
              && defined $_->{session_epoch} && !ref $_->{session_epoch}
              && $_->{session_epoch} ne '' } @modern ) == 3
          && ordinary( $rt, $m_rev_live ) == 200,
        'premise: three modern PBKDF2 records already carrying their epoch - no login write stands in any of them - and a live session beside the revocation' )
      or diag( 'schemes ' . join( ',', map { $_->{password_scheme} // 'none' } @modern )
          . ', epochs ' . join( ',', map { defined $_->{session_epoch} ? 'set' : 'none' } @modern ) );

    my ( $m_rot_code, $m_rot_cookie, undef, $m_rot_out, $m_rot_exit, $m_rot_window ) = $raced_login->(
        'm_rot', 'm-rot-old-12345', 'auth', 'add-user', 'm_rot', 'm-rot-new-56789' );
    ok( !$m_rot_window || $m_rot_code != 302,
        '(78) a modern login raced by a rotation in the derivation window is never a 302 with a born-dead cookie - refused or serialised, never false success' )
      or diag( "in-window $m_rot_window, raced login $m_rot_code, its cookie then "
          . ordinary( $rt, $m_rot_cookie ) . ", child exit $m_rot_exit, child output: $m_rot_out" );
    my ( $m_new_code, $m_new_cookie ) = login( $rt, 'm_rot', 'm-rot-new-56789' );
    my ($m_old_code) = login( $rt, 'm_rot', 'm-rot-old-12345' );
    ok( $m_rot_exit == 0 && $m_new_code == 302 && ordinary( $rt, $m_new_cookie ) == 200
          && $m_old_code == 401 && ordinary( $rt, $m_rot_cookie ) == 401
          && ordinary( $rt, $stand_cookie ) == 200,
        '(78) the rotation stands whole either way - the new password alone logs in, the raced login holds no live session, the stander standing' )
      or diag("child exit $m_rot_exit in-window $m_rot_window, new $m_new_code, old $m_old_code");

    my ( $m_rev_code, $m_rev_cookie, undef, $m_rev_out, $m_rev_exit, $m_rev_window ) = $raced_login->(
        'm_rev', 'm-rev-pass-12345', 'auth', 'revoke-sessions', 'm_rev' );
    ok( !$m_rev_window || $m_rev_code != 302,
        '(78) a modern login raced by a revocation in the window is never a 302 bound to the cut epoch - the password still standing is no ground for a dead cookie' )
      or diag( "in-window $m_rev_window, raced login $m_rev_code, its cookie then "
          . ordinary( $rt, $m_rev_cookie ) . ", child exit $m_rev_exit, child output: $m_rev_out" );
    my ( $m_fresh_code, $m_fresh_cookie ) = login( $rt, 'm_rev', 'm-rev-pass-12345' );
    ok( $m_rev_exit == 0 && ordinary( $rt, $m_rev_live ) == 401
          && ordinary( $rt, $m_rev_cookie ) == 401
          && $m_fresh_code == 302 && ordinary( $rt, $m_fresh_cookie ) == 200
          && ordinary( $rt, $stand_cookie ) == 200,
        '(78) the revocation stands whole either way - the old session cut, the raced login holding nothing, the same password logging in fresh' )
      or diag("child exit $m_rev_exit in-window $m_rev_window, fresh $m_fresh_code");

    my $m_gone_file = File::Spec->catfile( $rt->{paths}->users_root, 'm_gone.json' );
    my ( $m_gone_code, $m_gone_cookie, undef, $m_gone_out, $m_gone_exit, $m_gone_window ) = $raced_login->(
        'm_gone', 'm-gone-pass-1234', 'auth', 'remove-user', 'm_gone' );
    ok( !$m_gone_window || $m_gone_code != 302,
        '(78) a modern login raced by a removal in the window is never a 302 for an account that no longer stands' )
      or diag( "in-window $m_gone_window, raced login $m_gone_code, its cookie then "
          . ordinary( $rt, $m_gone_cookie ) . ", child exit $m_gone_exit, child output: $m_gone_out" );
    my ($m_gone_again) = login( $rt, 'm_gone', 'm-gone-pass-1234' );
    ok( $m_gone_exit == 0 && !lstat $m_gone_file && $m_gone_again == 401
          && ordinary( $rt, $m_gone_cookie ) == 401 && ordinary( $rt, $stand_cookie ) == 200,
        '(78) the removal stands whole either way - no record recreated, the password refused, the raced login holding nothing' )
      or diag("child exit $m_gone_exit in-window $m_gone_window, login again $m_gone_again");

    # Guard: an unraced modern login is untouched by any re-read
    # or lock the cells above ask for.
    my ( $m_calm_code, $m_calm_cookie ) = login( $rt, 'm_rot', 'm-rot-new-56789' );
    ok( $m_calm_code == 302 && ordinary( $rt, $m_calm_cookie ) == 200,
        '(78) guard: an unraced modern login still works whole' )
      or diag("calm modern login $m_calm_code");
    chdir_to( $REPO );
}

# =====================================================================
# (68) CodeRabbit: logout clean beside a live session when the
# first read fails and the fallback succeeds. A transient hold
# makes from_cookie answer no session; delete_unreadable_presented
# re-reads, finds the live record, deletes nothing and answers
# nought, which the caller discards - clean 302, token standing.
# CONTRACT as cell 10: dead or loud, never clean beside live.
# The readable mismatch guard stands beside it: another address
# must not end a live session, so delete-always reds.
# =====================================================================
{
    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    $rt->{auth}->add_user( username => 'lo_victim', password => 'lo-victim-pass-12', role => 'helper' );
    $rt->{auth}->add_user( username => 'lo_stand',  password => 'lo-stand-pass-123', role => 'helper' );
    my ( undef, $cookie, $id ) = login( $rt, 'lo_victim', 'lo-victim-pass-12' );
    my ( undef, $stand_cookie ) = login( $rt, 'lo_stand', 'lo-stand-pass-123' );
    my $file = File::Spec->catfile( $rt->{paths}->sessions_root, "$id.json" );

    # The plan shape proved on a probe: first open refused,
    # second real.
    my $probe = File::Spec->catfile( $home, 'probe573.txt' );
    wfile( $probe, "probe\n" );
    $PLAN_OPEN_573{$probe} = [13];
    my $first  = open my $pfh, '<', $probe;
    my $second = open my $pfh2, '<', $probe;
    close $pfh2 if $second;
    delete $PLAN_OPEN_573{$probe};
    ok( !$first && $second && ordinary( $rt, $cookie ) == 200 && -f $file,
        'premise: one refused open then the real one, and the logout session live' );

    $PLAN_OPEN_573{$file} = [13];
    my $bit_before = $SEAM_BIT_573{$file} || 0;
    my ( $lo_code, $lo_body ) = ( 0, '' );
    my $lo_ok = eval {
        ( $lo_code, $lo_body ) = request( $rt, path => '/logout', cookie => $cookie );
        1;
    };
    my $lo_crash = $@ || '';
    delete $PLAN_OPEN_573{$file};
    my $after = ordinary( $rt, $cookie );
    my $loud  = !$lo_ok || $lo_code >= 500
      || ( $lo_code != 302 && $lo_body =~ /fail|unable|error|could not/i );
    ok( ( $SEAM_BIT_573{$file} || 0 ) > $bit_before && ( $after == 401 || $loud )
          && ordinary( $rt, $stand_cookie ) == 200,
        '(68) a transient first read never logs out clean beside a live session - dead or loud' )
      or diag("seam bit " . ( $SEAM_BIT_573{$file} || 0 ) . ", logout $lo_code [$lo_body] crash [$lo_crash], after $after");

    # Guard: readable, another address - the session stands.
    my ( undef, $guard_cookie ) = login( $rt, 'lo_victim', 'lo-victim-pass-12' );
    request( $rt, path => '/logout', cookie => $guard_cookie, remote_addr => '198.51.100.9' );
    ok( ordinary( $rt, $guard_cookie ) == 200,
        '(68) guard: another address cannot end a readable live session' );
    chdir_to( $REPO );
}

# =====================================================================
# WebSocket: admission after rotation and removal, and the live
# connection dropped or stopped inside the stated bound. The
# non-loopback presentation is the session suites' own: connect
# through the machine's non-loopback interface so the peer is
# that address, and skip by name where none is reachable.
# =====================================================================

my $GATE_REFUSAL = 'Subscription refused: the helper login is required before this subscription is accepted';
my $WS_CELLS     = 46;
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
    my ( $sock, $identity ) = @_;
    my ($drained) = read_frames( $sock, 1.5 );
    my @seen = tick_numbers( $identity, @{$drained} );
    my $high = @seen ? $seen[-1] : 0;
    my ($more) = read_frames( $sock, 2.5, sub {
        my @ticks = tick_numbers( $identity, @{ $_[0] } );
        return @ticks && $ticks[-1] > $high;
    } );
    my @more_ticks = tick_numbers( $identity, @{$more} );
    return ( @more_ticks && $more_ticks[-1] > $high ) ? 1 : 0;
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
    die 'DD_REQUIRE_NON_LOOPBACK=1 but no reachable non-loopback peer can be presented'
      if $ENV{DD_REQUIRE_NON_LOOPBACK} && $loaded && !$lan;

    SKIP: {
        skip 'this perl is built without interpreter threads', $WS_CELLS
          if !$Config::Config{useithreads};
        if ( !$loaded ) {
            ok( 0, 'the WebSocket module loads on a threaded perl' )
              or diag("load error: $load_error");
            skip 'the WebSocket module did not load - see the red above', $WS_CELLS - 1;
        }
        # A revoked connection can be full at the exact moment its
        # refusal is queued. The close must wait for the non-blocking
        # socket to accept the whole refusal, rather than dropping it
        # after one EAGAIN or partial write.
        require Errno;
        require Socket;
        {
            no warnings qw(redefine once);
            my $revocation_client = {
                fd => 7001, phase => 'open', out => '', overflow => 0,
                subs => { 'ws:cmd@wsfixture.echo?clock-revoked573' => 1 },
                session_bound => 1,
                session_bound_identity => 'ws:cmd@wsfixture.echo?clock-revoked573',
            };
            my $revocation_state = {
                cfg => { liveness_seconds => 45 },
                clients => { 7001 => $revocation_client },
                producers => {},
            };
            local *Time::HiRes::time = sub { 86_400 };
            local *Developer::Dashboard::WebSocket::_monotonic_now = sub { 100 };
            local *Developer::Dashboard::WebSocket::_queue_envelope = sub { return };
            local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
            Developer::Dashboard::WebSocket::_drop_revoked_client(
                {}, $revocation_state, $revocation_client );
            is( $revocation_client->{drain_deadline}, 109,
                '(102) revoked WebSocket drain uses monotonic time and stays within the ten-second contract' )
              or diag( 'drain deadline: ' . ( $revocation_client->{drain_deadline} // 'undef' ) );
        }
        {
            no warnings qw(redefine once);
            my $now = 0;
            my $drops = 0;
            my $draining_client = {
                fd => 7002, phase => 'draining', drain_deadline => 109,
                session_bound => 1, subs => {}, out => '', overflow => 0,
            };
            my $draining_state = {
                session_sweep_at => 0,
                clients => { 7002 => $draining_client },
            };
            local *Time::HiRes::time = sub { $now += 2; return $now };
            local *Developer::Dashboard::WebSocket::_client_session_stands = sub { return 0 };
            local *Developer::Dashboard::WebSocket::_drop_revoked_client = sub { ++$drops; return };
            Developer::Dashboard::WebSocket::_sweep_session_bound( {}, $draining_state );
            Developer::Dashboard::WebSocket::_sweep_session_bound( {}, $draining_state );
            ok( !$drops && $draining_client->{drain_deadline} == 109,
                '(103) session sweeps leave an existing revoked-client drain and deadline untouched' )
              or diag( 'restarted drains: ' . $drops . ', deadline: ' . $draining_client->{drain_deadline} );
        }
        {
            no warnings qw(redefine once);
            my $overflow_client = {
                fd => 7003, phase => 'open', out => '', overflow => 0,
                subs => { 'ws:cmd@wsfixture.echo?overflow-revoked573' => 1 },
                session_bound => 1,
                session_bound_identity => 'ws:cmd@wsfixture.echo?overflow-revoked573',
            };
            my $overflow_state = {
                cfg => { liveness_seconds => 6 },
                clients => { 7003 => $overflow_client },
                producers => {},
            };
            local *Developer::Dashboard::WebSocket::_queue_envelope = sub {
                $_[0]{overflow} = 1;
                return;
            };
            local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
            Developer::Dashboard::WebSocket::_drop_revoked_client(
                {}, $overflow_state, $overflow_client );
            my $overflow_close = Developer::Dashboard::WebSocket::_frame_bytes(
                8, pack( 'n', 4002 ) . 'd2-overflow' );
            ok( $overflow_client->{phase} eq 'draining'
                  && $overflow_client->{out} eq $overflow_close,
                '(104) a refused revoke envelope that overflows keeps the priority 4002 output-loss close' )
              or diag( 'close frame bytes: ' . unpack( 'H*', $overflow_client->{out} ) );
        }
        my $blocked_pair = sub {
            my $listen = IO::Socket::INET->new(
                LocalAddr => '127.0.0.1', LocalPort => 0,
                Listen => 1, ReuseAddr => 1 ) or return;
            my $peer = IO::Socket::INET->new(
                PeerAddr => '127.0.0.1', PeerPort => $listen->sockport ) or return;
            my $sock = $listen->accept or return;
            close $listen;
            for my $handle ( $sock, $peer ) {
                binmode $handle;
                $handle->blocking(0);
            }
            setsockopt( $sock, Socket::SOL_SOCKET(), Socket::SO_SNDBUF(), 4096 );
            setsockopt( $peer, Socket::SOL_SOCKET(), Socket::SO_RCVBUF(), 4096 );
            my ( $bytes, $blocked ) = ( 0, 0 );
            for ( 1 .. 400 ) {
                my $written = syswrite( $sock, 'K' x 8192 );
                if ( !defined $written ) {
                    my $error = 0 + $!;
                    $blocked = $error == Errno::EAGAIN() || $error == Errno::EWOULDBLOCK();
                    last;
                }
                $bytes += $written;
            }
            return ( $sock, $peer, $bytes ) if $blocked && $bytes > 0;
            close $sock;
            close $peer;
            return;
        };
        my ( $blocked_sock, $blocked_peer, $filler_bytes ) = $blocked_pair->();
        SKIP: {
            skip 'platform will not stage a full non-blocking socket buffer', 4
              if !$blocked_sock;
            my $fd = fileno $blocked_sock;
            my $identity = 'ws:cmd@wsfixture.echo?revoked-drain573';
            my $client = {
                fd => $fd, phase => 'open', sock => $blocked_sock,
                subs => { $identity => 1 }, out => '', overflow => 0,
                session_bound => 1, session_bound_identity => $identity,
            };
            my $state = {
                cfg => { liveness_seconds => 6 },
                clients => { $fd => $client },
                producers => { $identity => {
                    kind => 'cmd', name => 'wsfixture.echo', command => 'wsfixture.echo',
                    args => 'revoked-drain573', identity => $identity,
                    subscribers => { $fd => $client },
                } },
            };
            ok( $filler_bytes > 0 && $state->{clients}{$fd},
                'premise: the socket send buffer is full and the revoked client still stands' );
            Developer::Dashboard::WebSocket::_drop_revoked_client( {}, $state, $client );
            ok( $state->{clients}{$fd}
                  && $client->{phase} eq 'draining'
                  && length( $client->{out} ) > 0
                  && !keys %{ $client->{subs} }
                  && !keys %{ $state->{producers}{$identity}{subscribers} },
                'a blocked revocation refusal remains queued while the slot and producer subscription are reclaimed' );

            $blocked_peer->blocking(1);
            my $wire = '';
            while ( length($wire) < $filler_bytes ) {
                my $remaining = $filler_bytes - length($wire);
                my $read = sysread( $blocked_peer, my $chunk, $remaining );
                die 'the socket closed before the staged filler was drained' if !defined $read || !$read;
                $wire .= $chunk;
            }
            Developer::Dashboard::WebSocket::_flush_pending($state);
            while (1) {
                my $read = sysread( $blocked_peer, my $chunk, 65536 );
                last if defined $read && !$read;
                die "Unable to read the drained refusal: $!" if !defined $read;
                $wire .= $chunk;
            }
            substr( $wire, 0, $filler_bytes, '' );
            ok( $wire =~ /session_revoked/ && $wire =~ /helper login is no longer valid/,
                'the resumed writer delivers the session_revoked refusal before closing' )
              or diag( 'drained WebSocket bytes: ' . unpack( 'H*', $wire ) );
            ok( !$state->{clients}{$fd},
                'the client is dropped after the refusal has drained' );
            close $blocked_peer;

            my $partial_listen = IO::Socket::INET->new(
                LocalAddr => '127.0.0.1', LocalPort => 0,
                Listen => 1, ReuseAddr => 1 );
            my $partial_peer = $partial_listen && IO::Socket::INET->new(
                PeerAddr => '127.0.0.1', PeerPort => $partial_listen->sockport );
            my $partial_sock = $partial_peer && $partial_listen->accept;
            SKIP: {
                skip 'unable to stage a second local socket for a partial-write pin', 3
                  if !$partial_sock;
                close $partial_listen;
                binmode $partial_sock;
                binmode $partial_peer;
                $partial_sock->blocking(0);
                $partial_peer->blocking(0);
                setsockopt( $partial_sock, Socket::SOL_SOCKET(), Socket::SO_SNDBUF(), 4096 );
                my $partial_fd = fileno $partial_sock;
                my $partial_identity = 'ws:cmd@wsfixture.echo?partial-revoked573';
                my $partial_client = {
                    fd => $partial_fd, phase => 'open', sock => $partial_sock,
                    subs => { $partial_identity => 1 }, out => 'P' x ( 256 * 1024 ),
                    overflow => 0, session_bound => 1,
                    session_bound_identity => $partial_identity,
                };
                my $partial_state = {
                    cfg => { liveness_seconds => 6 },
                    clients => { $partial_fd => $partial_client },
                    producers => { $partial_identity => {
                        kind => 'cmd', name => 'wsfixture.echo', command => 'wsfixture.echo',
                        args => 'partial-revoked573', identity => $partial_identity,
                        subscribers => { $partial_fd => $partial_client },
                    } },
                };
                my $queued_length = length $partial_client->{out};
                Developer::Dashboard::WebSocket::_drop_revoked_client(
                    {}, $partial_state, $partial_client );
                ok( $partial_state->{clients}{$partial_fd}
                      && $partial_client->{phase} eq 'draining'
                      && length( $partial_client->{out} ) > 0
                      && length( $partial_client->{out} ) < $queued_length
                      && $partial_client->{out} =~ /session_revoked/,
                    'a positive partial write leaves the refusal queued behind the remaining bytes' );
                my $partial_wire = '';
                for ( 1 .. 2000 ) {
                    while (1) {
                        my $read = sysread( $partial_peer, my $chunk, 65536 );
                        last if !defined $read || !$read;
                        $partial_wire .= $chunk;
                    }
                    last if !$partial_state->{clients}{$partial_fd};
                    Developer::Dashboard::WebSocket::_flush_pending($partial_state);
                    select( undef, undef, undef, 0.001 );
                }
                ok( $partial_wire =~ /session_revoked/,
                    'the refusal follows the partially written backlog onto the wire' )
                  or diag( 'partial-write bytes: ' . unpack( 'H*', $partial_wire ) );
                ok( !$partial_state->{clients}{$partial_fd},
                    'the partial-write client closes only after the refusal drains' );
                close $partial_peer;
            }
        }
        # Ruth's pin check: no interface used to skip all 39 here,
        # the server-start cell included, though the server needs
        # no LAN to start. The skip now stands after that cell.

        chdir_to( File::Spec->tmpdir );
        my $home = Local::WebSocketProbe::make_home();
        $ENV{HOME} = $home;
        chdir_to( $home );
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
        my $echo_input = File::Spec->catfile( $home, "echo-input-573-'quoted.txt" );
        local $ENV{DD573_ECHO_INPUT} = $echo_input;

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
            my $cli_dir = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
            make_path($cli_dir);
            my $lines = File::Spec->catfile( $cli_dir, 'lines' );
            wfile( $lines,
                  "#!$^X\nuse strict; use warnings;\n\$| = 1;\n"
                . "print 'args: ', join( ' ', \@ARGV ), \"\\n\";\n"
                . "for my \$i ( 1 .. 900 ) { print \"tick \$i\\n\"; select( undef, undef, undef, 0.2 ); }\n" );
            chmod 0755, $lines;
            my $echo = File::Spec->catfile( $cli_dir, 'echo' );
            wfile( $echo,
                  "#!$^X\nuse strict; use warnings;\n\$| = 1;\n"
                . "while (my \$line = <STDIN>) { chomp \$line; \$line =~ s/\\r\\z//; "
                . "open my \$m, '>>', \$ENV{DD573_ECHO_INPUT} or die \$!; print \$m \"\$line\\n\"; close \$m; "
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
            { host => '0.0.0.0', websocket_port => $port, ssl_subject_alt_names => [ $lan || '127.0.0.1' ] } );
        # The expiry control must outlive the real 45-second expiry
        # window without being evicted by the independent idle-transport
        # bound; keep that bound explicitly longer for this fixture.
        my $server  = Developer::Dashboard::WebSocket->new(
            paths => $paths, liveness_seconds => 90 );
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
            skip 'no non-loopback interface address on this machine - the server-start cell above still ran', $WS_CELLS - 1
              if !$lan;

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

            die 'DD_REQUIRE_NON_LOOPBACK=1 but the non-loopback WebSocket peer gave no HTTP response'
              if $ENV{DD_REQUIRE_NON_LOOPBACK} && ( !$probe_sock || !$answered );

            SKIP: {
                # Ruth's pin check: silence on the LAN address alone
                # cannot tell an unpresentable peer from a server
                # that answers nobody, and the second is the
                # product's red, never an environment skip. The
                # same server is asked on loopback: answering there
                # proves the environment and the set skips by that
                # name; silent there too reds one cell and the rest
                # skip behind it.
                if ( !$probe_sock || !$answered ) {
                    my ( $lo_sock, $lo_status ) =
                      Local::WebSocketProbe::ws_handshake( $port, host => '127.0.0.1' );
                    close $lo_sock if $lo_sock;
                    skip 'no non-loopback peer could be presented - no TCP or no HTTP response on the interface address, the same server proven answering on loopback',
                      $WS_CELLS - 1
                      if defined $lo_status && $lo_status =~ /\S/;
                    ok( 0, 'the started WebSocket server answers an upgrade request - silent on loopback as well as the interface address' )
                      or diag( 'interface status: ' . ( $probe_status // '(none)' )
                          . ', loopback status: ' . ( $lo_status // '(none)' ) );
                    skip 'the server answers nobody - see the red above', $WS_CELLS - 2;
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
                read_frames( $exp_sock, $to_window ) if $to_window > 0;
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
                my $exp_stand_live = still_streaming( $exp_stand, $exp_stand_id );
                ok( $exp_stand_live,
                    '(4) the control keeps streaming through the expiry' )
                  or do {
                    my ( $after_control, $control_closed ) = read_frames( $exp_stand, 1 );
                    diag( 'expiry control closed=' . ( $control_closed ? 1 : 0 )
                          . ', frames=' . join( ' | ', @{$after_control} ) );
                  };
                close $exp_stand if $exp_stand;
                }
            }
        }
        eval { $server->stop } if $server;
    }
}

# =====================================================================
# (69)-(71) The account lock and the unmanaged asset, hostile.
# The lock stands at the home end, so a home end storage cannot
# judge must not abandon the reachable accounts --all promises
# to cut (69); an unmanaged staged helper beside no shipped
# asset must die naming the helper, never reading an empty path
# (70); and two rotations of one layered account, the first
# held between its copies, must serialise to one uniform record
# (71).
# =====================================================================
{
    require Errno;
    my $lock_indeterminate = sub {
        my ($path) = @_;
        my @stat = stat $path;
        my $errno = $! + 0;
        return !@stat && $errno != 0 && $errno != Errno::ENOENT()
          && !-f $path && !-e $path && lstat $path ? 1 : 0;
    };
    my $lock_make_loop = sub {
        my ($path) = @_;
        my $name = ( File::Spec->splitpath($path) )[2];
        return eval { symlink $name, $path } ? 1 : 0;
    };
    my $lock_loops_work = do {
        my $probe_dir = tempdir( CLEANUP => 1 );
        my $probe     = File::Spec->catfile( $probe_dir, 'loop573lock' );
        $lock_make_loop->($probe) && $lock_indeterminate->($probe) ? 1 : 0;
    };
    my $lock_layer_over = sub {
        my ( $home, $proj_name ) = @_;
        my $proj = File::Spec->catdir( $home, $proj_name );
        make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
        $ENV{HOME} = $home;
        chdir_to($proj);
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $rt = build_runtime( $home, $paths );
        chdir_to($proj);
        return $rt;
    };
    my $lock_slurp = sub {
        my ($path) = @_;
        open my $fh, '<:raw', $path or die "Unable to read $path: $!";
        local $/;
        my $text = scalar <$fh>;
        close $fh;
        return defined $text ? $text : '';
    };

    # --- (69) --all beside a broken home end cuts the reachable --
    # The Access contract: --all is best effort then loud, every
    # account the reachable roots enumerate attempted, accounts
    # behind an unjudgeable layer uncut and never certified. The
    # one account lock stands in the home-end auth directory, so
    # looping THAT directory - not the users root under it, which
    # cell 21 loops and which leaves the lock seat healthy - is
    # the shape that can abandon a healthy project account: the
    # lock open dies before its copy is ever attempted. The cut
    # is judged only after the home end is restored, so a check
    # failing closed over the loop itself can never pass this
    # vacuously; the home session standing after is why the
    # loudness was owed. A named revoke is not pinned here:
    # strict seats may fail closed whole.
  SKIP: {
        skip 'no symlink loop can be staged here, so no cannot-tell path - the broken home end cells', 5
          if !$lock_loops_work;
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'lock_home_hidden', password => 'lock-home-123456', role => 'helper' );
        my ( undef, $home_cookie ) = login( $home_rt, 'lock_home_hidden', 'lock-home-123456' );
        my $rt = $lock_layer_over->( $home, 'proj573lockend' );
        $rt->{auth}->add_user( username => 'lock_proj_cut', password => 'lock-proj-123456', role => 'helper' );
        my ( undef, $proj_cookie ) = login( $rt, 'lock_proj_cut', 'lock-proj-123456' );
        my @user_roots = $rt->{paths}->users_roots;
        my $home_auth  = dirname( $user_roots[-1] );
        run_d2_cmd( 'auth', 'list-users' );
        ok( @user_roots == 2
              && -f File::Spec->catfile( $user_roots[0], 'lock_proj_cut.json' )
              && !-e File::Spec->catfile( $user_roots[-1], 'lock_proj_cut.json' )
              && -f File::Spec->catfile( $user_roots[-1], 'lock_home_hidden.json' )
              && ordinary( $rt, $proj_cookie ) == 200
              && ordinary( $rt, $home_cookie ) == 200,
            'premise: a healthy project account and a home account, both sessions live, the command runtime already staged' )
          or diag("users: @user_roots");

        my $aside = $home_auth . '-573-aside';
        rename_dir_outside( $home_auth, $aside, File::Spec->catdir( $home, 'proj573lockend' ), 'set the home auth aside' );
        $lock_make_loop->($home_auth) or die "Unable to stage the home auth loop: $!";
        my $opened = opendir my $probe_dh, $user_roots[-1];
        my $open_errno = $! + 0;
        closedir $probe_dh if $opened;
        ok( $lock_indeterminate->($home_auth) && !$opened && $open_errno != Errno::ENOENT()
              && -f File::Spec->catfile( $user_roots[0], 'lock_proj_cut.json' ),
            'premise: the home-end auth directory cannot be judged or opened, neither failure ENOENT, the project record still reachable' )
          or diag("opendir errno $open_errno, home auth $home_auth");

        my ( $out, $exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
        ok( $exit != 0 && $out =~ /[A-Za-z]/,
            '(69) --all beside a broken home end is loud and non-zero, never a success certified over the unseen home accounts' )
          or diag("exit $exit, output: $out");

        CORE::unlink($home_auth);
        rename_dir_outside( $aside, $home_auth, File::Spec->catdir( $home, 'proj573lockend' ), 'restore the home auth' );
        my ( $cut_code, $cut_crash ) = ordinary_or_crash( $rt, $proj_cookie );
        ok( $cut_code == 401 && $cut_crash eq '',
            '(69) the reachable project session was really cut while the home end stood broken - dead after the restore, never abandoned at the lock' )
          or diag("exit $exit, project route $cut_code, crash $cut_crash, output: $out");
        my ( $fresh, $fresh_cookie ) = login( $rt, 'lock_proj_cut', 'lock-proj-123456' );
        ok( $fresh == 302 && ordinary( $rt, $fresh_cookie ) == 200
              && ordinary( $rt, $home_cookie ) == 200,
            '(69) guard: the project password stands and a fresh login works, and the home session behind the loop really stood uncut, which is why the loudness was owed' );
        chdir_to($REPO);
    }

    # --- (70) No shipped asset dies naming the helper -------------
    # Honest seat, named: the public helper_content of the real
    # InternalCLI module, copied byte for byte into a fake
    # install tree that ships no share asset at all - the real
    # d2 chain cannot stage this, because the checkout it runs
    # from always ships one. The staged home root holds an
    # unmanaged core beside an unmanaged doctor, the shape that
    # makes that root the fallback: the operator body must never
    # be handed back as the asset, and the death must name the
    # helper an operator has to go and fix, never an empty path
    # ("Unable to read :"). Where a Developer-Dashboard dist is
    # really installed on the leg a shipped asset stands, so
    # the cell skips by name rather than judging it.
    {
        my $tree    = tempdir( CLEANUP => 1 );
        my $lib     = File::Spec->catdir( $tree, 'lib' );
        my $module  = File::Spec->catfile( $lib, 'Developer', 'Dashboard', 'InternalCLI.pm' );
        my $shipped = File::Spec->catfile( $REPO, 'lib', 'Developer', 'Dashboard', 'InternalCLI.pm' );
        wfile( $module, $lock_slurp->($shipped) );
        my $fake_home = File::Spec->catdir( $tree, 'home' );
        my $staged    = File::Spec->catdir( $fake_home, '.developer-dashboard', 'cli', 'dd' );
        my $core_body   = "#!/usr/bin/env perl\nprint \"OPERATOR573 core\\n\";\n";
        my $doctor_body = "#!/usr/bin/env perl\nprint \"OPERATOR573 doctor\\n\";\n";
        wfile( File::Spec->catfile( $staged, '_dashboard-core' ), $core_body );
        wfile( File::Spec->catfile( $staged, 'doctor' ),          $doctor_body );
        my $script = File::Spec->catfile( $tree, 'probe.pl' );
        wfile( $script, <<'PROBE' );
use strict;
use warnings;
my $dist = eval { require File::ShareDir; File::ShareDir::dist_dir('Developer-Dashboard') };
print 'DIST=' . ( defined $dist && $dist ne '' ? $dist : 'none' ) . "\n";
require Developer::Dashboard::InternalCLI;
print 'INC=' . ( $INC{'Developer/Dashboard/InternalCLI.pm'} || '' ) . "\n";
my $content = eval { Developer::Dashboard::InternalCLI::helper_content('doctor') };
my $error = $@ || '';
$error =~ s/\s+/ /g;
print "ERROR=$error\n";
print 'CONTENT=' . ( defined $content ? $content : 'undef' ) . "\n";
PROBE
        my ( $out, $err, $status );
        {
            local $ENV{HOME} = $fake_home;
            local $ENV{PERL5LIB};
            local $ENV{PERL5OPT};
            delete $ENV{PERL5LIB};
            delete $ENV{PERL5OPT};
            ( $out, $err, $status ) = capture { system $^X, "-I$lib", $script };
        }
        my $answer = ( $out // '' ) . ( $err // '' );
      SKIP: {
            skip 'a Developer-Dashboard dist is installed on this leg, so a shipped asset stands - the missing asset cells', 3
              if $answer !~ /^DIST=none$/m;
            my ($inc) = $answer =~ /^INC=(.*)$/m;
            ( $inc = defined $inc ? $inc : '' ) =~ s{\\}{/}g;
            my $module_norm = $module;
            $module_norm =~ s{\\}{/}g;
            ok( $lock_slurp->($module) eq $lock_slurp->($shipped)
                  && $inc eq $module_norm
                  && !-e File::Spec->catdir( $tree, 'share' )
                  && !-e File::Spec->catdir( $lib, 'auto' ),
                'premise: the real module whole in a tree shipping no asset, an unmanaged core and doctor staged at home' )
              or diag("status $status, answer: $answer");
            my ($error) = $answer =~ /^ERROR=(.*)$/m;
            $error = '' if !defined $error;
            ok( $error =~ /doctor/ && $error !~ /Unable to read\s*:/
                  && $answer =~ /^CONTENT=undef$/m && $answer !~ /OPERATOR573/,
                '(70) helper_content with no shipped asset dies naming the helper, never an empty path, and never hands back the operator body' )
              or diag("status $status, answer: $answer");
            ok( $lock_slurp->( File::Spec->catfile( $staged, 'doctor' ) ) eq $doctor_body
                  && $lock_slurp->( File::Spec->catfile( $staged, '_dashboard-core' ) ) eq $core_body,
                '(70) guard: both operator files stand untouched, byte for byte' );
        }
    }

    # --- (71) Concurrent rotations serialise, one uniform record -
    # Deterministic, not a race hoped for: a PERL5OPT seam in
    # the first real rotation holds it between its two copies -
    # the first record rename lands, the second is held before
    # it lands, a marker saying so - and only then is the second
    # real rotation launched, carrying the cell 67 progress
    # witness so a slow start is never read as a lock. Without
    # serialisation the second rotation finishes whole inside
    # the hold and the first then lands its stale copy over one
    # layer: a split account, both commands exit 0. With it,
    # the second is still in its operation thirty seconds from
    # reaching it (one derivation at most, the cell 67 line),
    # and the final record is uniform in both layers under the
    # second password alone. Either copy order passes: exactly
    # one copy moved at the hold is all the premise asks.
    {
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = $lock_layer_over->( $home, 'proj573lockrace' );
        $rt->{auth}->add_user( username => 'lock_race', password => 'lock-race-proj-1', role => 'helper' );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'lock_race', password => 'lock-race-home-1', role => 'helper' );
        $rt = $lock_layer_over->( $home, 'proj573lockrace' );
        my ( undef, $cookie ) = login( $rt, 'lock_race', 'lock-race-proj-1' );
        my @user_roots = $rt->{paths}->users_roots;
        my @records = map { File::Spec->catfile( $_, 'lock_race.json' ) } @user_roots;
        run_d2_cmd( 'auth', 'list-users' );
        my @before = map { $lock_slurp->($_) } @records;
        ok( @user_roots == 2 && $before[0] ne $before[1] && ordinary( $rt, $cookie ) == 200,
            'premise: one layered account, a copy in each layer and the two divergent, its session live' )
          or diag("users: @user_roots");

        my $seam_dir = tempdir( CLEANUP => 1 );
        wfile( File::Spec->catfile( $seam_dir, 'Lock573.pm' ), <<'SEAM' );
package Lock573;
use strict;
use warnings;
# Raw, never text (proof 1237, Windows): a text-mode
# newline lands CRLF there, and a raw reader judging
# the marker by an anchored line can never match it.
sub _note {
    my ( $path, $what ) = @_;
    return if !defined $path || $path eq '';
    if ( open my $fh, '>>:raw', $path ) { print {$fh} "$what\n"; close $fh }
    return;
}
my $wrapped = 0;
sub _wrap {
    return if $wrapped++;
    my $pkg  = 'Developer::Dashboard::Auth';
    my $real = $pkg->can('add_user') or return;
    no strict 'refs';
    no warnings 'redefine';
    *{"${pkg}::add_user"} = sub { _note( $ENV{DD573_LOCK_MARKER}, 'reached add_user' ); return $real->(@_) };
    return;
}
BEGIN {
    *CORE::GLOBAL::require = sub (_) {
        my ($what) = @_;

        # The real require runs in the CALLER package, never
        # this seam's (proof 1230, Windows): a required file
        # with no package line of its own takes its caller's
        # package, and Win32API::File requires exactly such a
        # file, cFile.pc, for its constants. Called plainly
        # from here, FS_CASE_SENSITIVE and every sibling landed
        # in the seam package, the module read as loaded, and
        # File::Spec::Win32::case_tolerant died on the missing
        # constant before any raced command reached the
        # operation. The line directive keeps a failed require
        # naming the place that asked for it, not this eval.
        my ( $caller, $file, $line ) = caller();
        $caller = 'main'
          if !defined $caller || $caller !~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/;
        my $where = ( defined $file && $file !~ /["\r\n]/
              && defined $line && $line =~ /\A[0-9]+\z/ )
          ? qq{#line $line "$file"\n} : '';
        my $answer = eval "package $caller;\n$where" . 'CORE::require($what)';
        my $error  = $@;
        die $error if defined $error && $error ne '';
        _wrap() if defined $what && $what =~ m{Developer/Dashboard/Auth\.pm$};
        return $answer;
    };
    my $renames = 0;
    *CORE::GLOBAL::rename = sub ($$) {
        my ( $from, $to ) = @_;
        if ( ( $ENV{DD573_LOCK_HOLD} || '' ) ne ''
            && defined $to && $to =~ m{[/\\]lock_race\.json\z} && ++$renames == 2 )
        {
            _note( $ENV{DD573_LOCK_HOLD}, 'held between copies' );
            my $until = time() + 180;
            while ( !-e $ENV{DD573_LOCK_RELEASE} && time() < $until ) {
                select undef, undef, undef, 0.05;
            }
        }
        return CORE::rename( $from, $to );
    };
}
1;
SEAM
        {
            my ( $true, $diag ) = require_seam_package_true_573( $seam_dir, 'Lock573' );
            ok( $true,
                'premise: the lock seam require is package-true likewise - the constants in their own module, case_tolerant answering' )
              or diag($diag);
        }
        my $spawn = sub {
            my ( $env, @args ) = @_;
            require IPC::Open3;
            local $ENV{PERL5LIB} = join( $Config::Config{path_sep}, $seam_dir, $ENV{PERL5LIB} );
            local $ENV{PERL5OPT} = join( ' ',
                grep { defined $_ && $_ ne '' } ( $ENV{PERL5OPT}, '-MLock573' ) );
            local @ENV{ keys %{$env} } = @{$env}{ keys %{$env} };
            my ( $cfh, $capture ) = tempfile( 'd2-573-lock-XXXXXX', TMPDIR => 1, UNLINK => 0 );
            my ( $ifh, $in_path ) = tempfile( 'd2-573-lock-in-XXXXXX', TMPDIR => 1, UNLINK => 0 );
            close $ifh;
            open my $in_read, '<', $in_path or die "Unable to open $in_path: $!";
            my $pid = IPC::Open3::open3( '<&' . fileno($in_read), '>&' . fileno($cfh), undef,
                $^X, '-I' . File::Spec->catdir( $REPO, 'lib' ),
                File::Spec->catfile( $REPO, 'bin', 'd2' ), @args );
            die "Unable to launch the concurrent d2 command (@args)" if !$pid;
            return { pid => $pid, capture => $capture, cfh => $cfh,
                in_read => $in_read, in_path => $in_path, args => \@args };
        };
        my $poll = sub {
            my ($child) = @_;
            return @{ $child->{answer} } if $child->{answer};
            my $done = waitpid( $child->{pid}, POSIX::WNOHANG() );
            return if $done != $child->{pid};
            my $status = $?;
            close $child->{cfh};
            close $child->{in_read};
            CORE::unlink( $child->{in_path} );
            my $out = -e $child->{capture} ? $lock_slurp->( $child->{capture} ) : '';
            CORE::unlink( $child->{capture} );
            $child->{answer} = [ $out, ( $status & 127 ) ? 128 + ( $status & 127 ) : $status >> 8 ];
            return @{ $child->{answer} };
        };
        my $wait_for = sub {
            my ( $child, $bound ) = @_;
            my $until = Time::HiRes::time() + $bound;
            while (1) {
                my @answer = $poll->($child);
                return @answer if @answer;
                return if Time::HiRes::time() >= $until;
                Time::HiRes::sleep(0.05);
            }
        };
        my $held    = File::Spec->catfile( $seam_dir, 'held.marker' );
        my $release = File::Spec->catfile( $seam_dir, 'release' );
        my $marker  = File::Spec->catfile( $seam_dir, 'second.marker' );
        my $first   = $spawn->(
            { DD573_LOCK_HOLD => $held, DD573_LOCK_RELEASE => $release, DD573_LOCK_MARKER => '' },
            'auth', 'add-user', 'lock_race', 'lock-race-first-2' );
        my $until = Time::HiRes::time() + 120;
        while ( !-s $held ) {
            my @answer = $poll->($first);
            die "the first rotation finished without standing between its copies, so nothing was held: @answer"
              if @answer;
            if ( Time::HiRes::time() >= $until ) {
                wfile( $release, "go\n" );
                die 'the first rotation never stood between its copies in 120 seconds - inconclusive, never a lock';
            }
            Time::HiRes::sleep(0.05);
        }
        my @mid   = map { $lock_slurp->($_) } @records;
        my $moved = grep { $mid[$_] ne $before[$_] } 0, 1;
        my $second = $spawn->(
            { DD573_LOCK_HOLD => '', DD573_LOCK_RELEASE => $release, DD573_LOCK_MARKER => $marker },
            'auth', 'add-user', 'lock_race', 'lock-race-second-3' );
        $until = Time::HiRes::time() + 120;
        while ( !-s $marker ) {
            my @answer = $poll->($second);
            if ( @answer || Time::HiRes::time() >= $until ) {
                wfile( $release, "go\n" );
                die "the second rotation never reached the account operation while the first stood held - inconclusive: @answer";
            }
            Time::HiRes::sleep(0.05);
        }
        ok( $moved == 1 && $lock_slurp->($held) =~ /^held between copies$/m
              && $lock_slurp->($marker) =~ /^reached add_user$/m,
            'premise: the first rotation really stands between its copies, exactly one moved, and the second has reached the account operation itself' )
          or diag( "copies moved $moved, held marker [" . $lock_slurp->($held) . "], reached marker [" . $lock_slurp->($marker) . "]" );

        my @second_early = $wait_for->( $second, 30 );
        my @still = map { $lock_slurp->($_) } @records;
        wfile( $release, "go\n" );
        ok( !@second_early && $still[0] eq $mid[0] && $still[1] eq $mid[1],
            '(71) the second rotation is held out whole while the first stands between its copies - not finished thirty seconds from reaching the operation, no copy touched' )
          or diag("second answered inside the hold: @second_early");

        my @first_answer  = $wait_for->( $first,  120 );
        my @second_answer = @second_early ? @second_early : $wait_for->( $second, 120 );
        die 'a concurrent rotation never finished after the release'
          if !@first_answer || !@second_answer;
        my @final = map { $JSON->decode( $lock_slurp->($_) ) } @records;
        my ( $second_code, $second_cookie ) = login( $rt, 'lock_race', 'lock-race-second-3' );
        my ($first_code) = login( $rt, 'lock_race', 'lock-race-first-2' );
        ok( $first_answer[1] == 0 && $second_answer[1] == 0
              && $final[0]{password_hash} eq $final[1]{password_hash}
              && $final[0]{salt} eq $final[1]{salt}
              && $final[0]{session_epoch} ne $final[1]{session_epoch}
              && $second_code == 302 && ordinary( $rt, $second_cookie ) == 200
              && $first_code == 401 && ordinary( $rt, $cookie ) == 401,
            '(71) both rotations exit 0 with one final password and separate per-layer epochs, the second password alone standing and the old session cut - never a split account' )
          or diag( "exits $first_answer[1] and $second_answer[1], second login $second_code, first login $first_code, "
              . "outputs: $first_answer[0] | $second_answer[0]" );
        chdir_to($REPO);
    }
    # --- (72) A home lock that cannot be created bricks no -------
    # --- project-only account (CodeRabbit major, PR 581) ----------
    # The one account lock stands at the home end and is taken
    # before the copies are judged, so a home auth directory that
    # reads perfectly well but will not create the lock file - a
    # read-only home - kills the rotation and the removal of an
    # account that stands in the project alone, its one copy
    # writable throughout. A compromised project password then
    # cannot be rotated or removed at all. The seam is the house
    # in-process open refusal (cell 15), one exact path, the home
    # .accounts.lock, refused EACCES and proven refusing in the
    # premise; permission bits refuse no root leg, and looping
    # the directory (cell 69) is a different fault, one where the
    # home copies cannot even be judged. Here they can: the home
    # end reads, the home copy is judged absent, and only the
    # lock seat refuses. No lock location or mechanism is pinned
    # - a lock in a writable layer, a per-copy lock, any
    # serialisation that stands - only the outcome. HONEST LIMIT,
    # named: serialisation under the degraded lock is not raced
    # here; cell 71 races the healthy lock whole, and a fix that
    # simply skipped locking whenever the home seat refused
    # would pass these cells and still owe that race. The layered
    # guards are the safeguard the other way: where a home copy
    # DOES stand, the refused home lock must never buy a silent
    # project-only operation certified whole - a rotation either
    # fails in words or leaves one uniform record, and a removal
    # either fails in words with the effective copy standing or
    # removes every copy, never the effective copy gone beside
    # the older home copy live again.
    {
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = $lock_layer_over->( $home, 'proj573lockro' );
        $rt->{auth}->add_user( username => 'ro_rot', password => 'ro-rot-old-12345', role => 'helper' );
        $rt->{auth}->add_user( username => 'ro_rm',  password => 'ro-rm-pass-12345', role => 'helper' );
        $rt->{auth}->add_user( username => 'ro_lrot', password => 'ro-lrot-proj-123', role => 'helper' );
        $rt->{auth}->add_user( username => 'ro_lrm',  password => 'ro-lrm-proj-1234', role => 'helper' );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'ro_lrot', password => 'ro-lrot-home-123', role => 'helper' );
        $home_rt->{auth}->add_user( username => 'ro_lrm',  password => 'ro-lrm-home-1234', role => 'helper' );
        $rt = $lock_layer_over->( $home, 'proj573lockro' );
        my ( undef, $rot_cookie ) = login( $rt, 'ro_rot', 'ro-rot-old-12345' );
        my ( undef, $rm_cookie )  = login( $rt, 'ro_rm',  'ro-rm-pass-12345' );
        my @user_roots = $rt->{paths}->users_roots;
        my $home_auth  = dirname( $user_roots[-1] );
        my $home_lock  = File::Spec->catfile( $home_auth, '.accounts.lock' );
        my $record     = sub { File::Spec->catfile( $user_roots[ $_[0] ], "$_[1].json" ) };
        my $proj_probe = File::Spec->catfile( dirname( $user_roots[0] ), 'writable-573.probe' );
        wfile( $proj_probe, "writable\n" );
        my $proj_writable = -f $proj_probe ? 1 : 0;
        CORE::unlink($proj_probe);
        my $home_dh;
        my $home_read = opendir $home_dh, $home_auth;
        closedir $home_dh if $home_read;
        ok( @user_roots == 2 && $home_read && $proj_writable
              && -f $record->( 0, 'ro_rot' ) && !-e $record->( -1, 'ro_rot' )
              && -f $record->( 0, 'ro_rm' )  && !-e $record->( -1, 'ro_rm' )
              && ordinary( $rt, $rot_cookie ) == 200
              && ordinary( $rt, $rm_cookie ) == 200,
            'premise: two project-only accounts, sessions live, no home copy of either, the home auth directory readable and the project layer writable' )
          or diag("users: @user_roots, home auth $home_auth");

        my $seam_before = $SEAM_BIT_573{$home_lock} || 0;
        my $probe_open  = do {
            local $FAIL_OPEN_573{$home_lock} = 1;
            open my $probe_fh, '>>', $home_lock;
        };
        ok( !$probe_open && ( $SEAM_BIT_573{$home_lock} || 0 ) > $seam_before
              && -f $record->( 0, 'ro_rot' ),
            'premise: the seam really refuses the home lock open itself, that one exact path, the project record standing beside it' )
          or diag("home lock $home_lock");
        my $attempt = sub {
            my ($code) = @_;
            local $FAIL_OPEN_573{$home_lock} = 1;
            my $done = eval { $code->(); 1 };
            return ( $done ? 1 : 0, $@ || '' );
        };

        my ( $rot_done, $rot_error ) = $attempt->( sub {
            $rt->{auth}->add_user( username => 'ro_rot', password => 'ro-rot-new-45678', role => 'helper' );
        } );
        ok( $rot_done,
            '(72) rotating a project-only account succeeds beside a home lock that cannot be created - never dead at a lock in a layer the account does not stand in' )
          or diag("rotation error: $rot_error");
        my ( $new_code, $new_cookie ) = login( $rt, 'ro_rot', 'ro-rot-new-45678' );
        my ($old_code) = login( $rt, 'ro_rot', 'ro-rot-old-12345' );
        ok( $new_code == 302 && ordinary( $rt, $new_cookie ) == 200
              && $old_code == 401 && ordinary( $rt, $rot_cookie ) == 401
              && !-e $record->( -1, 'ro_rot' ),
            '(72) the new password stands, the old password and the old session are cut, and no home copy was created - never a shadow bought by the fallback' )
          or diag("new login $new_code, old login $old_code, rotation error: $rot_error");

        my ( $rm_done, $rm_error ) = $attempt->( sub { $rt->{auth}->remove_user('ro_rm') } );
        ok( $rm_done,
            '(72) removing a project-only account succeeds beside the same refused home lock' )
          or diag("removal error: $rm_error");
        my ($gone_code) = login( $rt, 'ro_rm', 'ro-rm-pass-12345' );
        ok( !-e $record->( 0, 'ro_rm' ) && !-e $record->( -1, 'ro_rm' )
              && ordinary( $rt, $rm_cookie ) == 401 && $gone_code == 401,
            '(72) the project copy is really gone, its session cut and its password refused, no copy left in any layer' )
          or diag("removed login $gone_code, removal error: $rm_error");

        my ( $lrot_code, undef ) = login( $rt, 'ro_lrot', 'ro-lrot-proj-123' );
        my ($lrot_home_code) = login( $rt, 'ro_lrot', 'ro-lrot-home-123' );
        ok( -f $record->( 0, 'ro_lrot' ) && -f $record->( -1, 'ro_lrot' )
              && -f $record->( 0, 'ro_lrm' ) && -f $record->( -1, 'ro_lrm' )
              && $lock_slurp->( $record->( 0, 'ro_lrot' ) ) ne $lock_slurp->( $record->( -1, 'ro_lrot' ) )
              && $lrot_code == 302 && $lrot_home_code == 401,
            'premise: two layered accounts, a divergent copy in each layer, the project copy governing' )
          or diag("layered project login $lrot_code, home password $lrot_home_code");

        my ( $grot_done, $grot_error ) = $attempt->( sub {
            $rt->{auth}->add_user( username => 'ro_lrot', password => 'ro-lrot-new-4567', role => 'helper' );
        } );
        my $uniform = eval {
            -f $record->( 0, 'ro_lrot' ) && -f $record->( -1, 'ro_lrot' )
              && $JSON->encode( $JSON->decode( $lock_slurp->( $record->( 0, 'ro_lrot' ) ) ) )
              eq $JSON->encode( $JSON->decode( $lock_slurp->( $record->( -1, 'ro_lrot' ) ) ) );
        };
        my ($grot_new) = login( $rt, 'ro_lrot', 'ro-lrot-new-4567' );
        ok( ( !$grot_done && $grot_error =~ /[A-Za-z]/ )
              || ( $grot_done && $uniform && $grot_new == 302 ),
            '(72) guard: a layered rotation beside the refused home lock fails in words or leaves one uniform record under the new password - never the project copy alone certified whole' )
          or diag("done $grot_done, uniform " . ( $uniform ? 1 : 0 ) . ", new login $grot_new, error: $grot_error");

        my ( $grm_done, $grm_error ) = $attempt->( sub { $rt->{auth}->remove_user('ro_lrm') } );
        my ($grm_home_code) = login( $rt, 'ro_lrm', 'ro-lrm-home-1234' );
        ok( !( !-e $record->( 0, 'ro_lrm' ) && -e $record->( -1, 'ro_lrm' ) )
              && $grm_home_code != 302
              && ( $grm_done
                ? ( !-e $record->( 0, 'ro_lrm' ) && !-e $record->( -1, 'ro_lrm' ) )
                : $grm_error =~ /[A-Za-z]/ ),
            '(72) guard: a layered removal beside the refused home lock fails in words with the effective copy standing, or removes every copy - the older home copy never live again' )
          or diag("done $grm_done, home password login $grm_home_code, error: $grm_error");
        chdir_to($REPO);
    }

    # --- (73) A faulty config overlay cuts nobody in --all --------
    # (CodeRabbit major, PR 581). DEVELOPER_DASHBOARD_CONFIG_OVERLAY
    # naming a symbolic link: strict discovery dies over it, as it
    # should, and the tolerant scan --all falls back to calls the
    # same validator uncaught and dies again, so the incident
    # command cuts nobody at all and every healthy base session
    # keeps its epoch. Measured at the real CLI when this was
    # written, the fault is wider still: the core loads config at
    # startup, so even an unrelated command dies over the overlay
    # before any auth seat is reached. The pin is therefore the
    # real command and its outcome alone, wherever the fix stands:
    # --all beside the symlinked overlay is loud and non-zero,
    # naming the overlay, AND the healthy project and home
    # sessions are really cut. The Access words that qualified a
    # faulty overlay as dying before anything is attempted are
    # superseded by this cell and owed a correction with the fix.
    # The strict seats stay strict: a named revoke beside the same
    # overlay fails closed, cutting nothing, never best effort by
    # the back door; and the link is never followed, its target
    # standing empty throughout.
  SKIP: {
        my $ov_tree = tempdir( CLEANUP => 1 );
        my $ov_real = File::Spec->catdir( $ov_tree, 'real-overlay' );
        my $ov_link = File::Spec->catdir( $ov_tree, 'link-overlay' );
        make_path($ov_real);
        my $linked = eval { symlink $ov_real, $ov_link } && -l $ov_link ? 1 : 0;
        skip 'no symlink can be staged here, so no symlinked config overlay - the faulty overlay cells', 6
          if !$linked;
        my $home    = tempdir( CLEANUP => 1 );
        my $home_rt = build_runtime($home);
        $home_rt->{auth}->add_user( username => 'ov_home', password => 'ov-home-1234567', role => 'helper' );
        my ( undef, $home_cookie ) = login( $home_rt, 'ov_home', 'ov-home-1234567' );
        my $rt = $lock_layer_over->( $home, 'proj573overlay' );
        $rt->{auth}->add_user( username => 'ov_proj', password => 'ov-proj-1234567', role => 'helper' );
        my ( undef, $proj_cookie ) = login( $rt, 'ov_proj', 'ov-proj-1234567' );
        my @user_roots = $rt->{paths}->users_roots;
        run_d2_cmd( 'auth', 'list-users' );
        ok( @user_roots == 2
              && -f File::Spec->catfile( $user_roots[0],  'ov_proj.json' )
              && -f File::Spec->catfile( $user_roots[-1], 'ov_home.json' )
              && ordinary( $rt, $proj_cookie ) == 200
              && ordinary( $rt, $home_cookie ) == 200,
            'premise: a healthy project account and a healthy home account, both sessions live, the command runtime already staged' )
          or diag("users: @user_roots");
        my $overlay_entries = sub {
            opendir my $dh, $ov_real or die "Unable to open $ov_real: $!";
            my @entries = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
            closedir $dh;
            return @entries;
        };
        ok( -l $ov_link && -d $ov_real && !$overlay_entries->(),
            'premise: the overlay name is a symbolic link to an empty directory, the shape the validator refuses' );
        my $under_overlay = sub {
            local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY} = $ov_link;
            return run_d2_cmd(@_);
        };

        my ( $out, $exit ) = $under_overlay->( 'auth', 'revoke-sessions', '--all' );
        ok( $exit != 0 && $out =~ /overlay/i,
            '(73) --all beside a symlinked config overlay is loud and non-zero, naming the overlay - never a success certified over a layer nobody may read' )
          or diag("exit $exit, output: $out");
        my ( $proj_code, $proj_crash ) = ordinary_or_crash( $rt, $proj_cookie );
        my ( $home_code, $home_crash ) = ordinary_or_crash( $rt, $home_cookie );
        ok( $proj_code == 401 && $proj_crash eq '' && $home_code == 401 && $home_crash eq '',
            '(73) both healthy base sessions were really cut beside the faulty overlay - the incident command reaches the reachable accounts, startup included, never dead whole at the validator' )
          or diag("exit $exit, project route $proj_code $proj_crash, home route $home_code $home_crash, output: $out");
        my ( $fresh, $fresh_cookie ) = login( $rt, 'ov_proj', 'ov-proj-1234567' );
        ok( $fresh == 302 && ordinary( $rt, $fresh_cookie ) == 200 && !$overlay_entries->(),
            '(73) guard: the base password stands and a fresh login works, and the link was never followed - its target stands empty' )
          or diag("fresh login $fresh, overlay target: " . join( ', ', $overlay_entries->() ));

        my ( $named_out, $named_exit ) = $under_overlay->( 'auth', 'revoke-sessions', 'ov_proj' );
        ok( $named_exit != 0 && $named_out =~ /overlay/i
              && ordinary( $rt, $fresh_cookie ) == 200,
            '(73) guard: a named revoke beside the same overlay still fails closed, loud and cutting nothing - only the bulk seat is best effort' )
          or diag("exit $named_exit, output: $named_out");
        chdir_to($REPO);
    }

    # --- (74) An unjudgeable inner .git adopts no outer project ---
    # (CodeRabbit, in the same PR 581 comment.) A project inside
    # another, each found through its own .git: loop the inner
    # marker and strict discovery dies loud, but the tolerant
    # walk --all falls back to reads the loop as no project here,
    # climbs to the OUTER .git, and adopts a project the healthy
    # chain never contained - so the incident command mutates
    # accounts outside its own chain, cutting sessions it had no
    # business touching. The contract is only the boundary: loud,
    # and the outer record untouched byte for byte with its
    # session live after the restore. Whether the inner and home
    # accounts are cut beside an unjudgeable marker is the fix's
    # honest choice and is not pinned here.
  SKIP: {
        skip 'no symlink loop can be staged here, so no cannot-tell path - the inner marker cells', 11
          if !$lock_loops_work;
        my $home  = tempdir( CLEANUP => 1 );
        my $outer = tempdir( CLEANUP => 1 );
        my $inner = File::Spec->catdir( $outer, 'inner573' );
        make_path( File::Spec->catdir( $outer, '.git' ) );
        make_path( File::Spec->catdir( $outer, '.developer-dashboard' ) );
        make_path( File::Spec->catdir( $inner, '.git' ) );
        make_path( File::Spec->catdir( $inner, '.developer-dashboard' ) );
        my $to_dir = sub {
            my ($dir) = @_;
            $ENV{HOME} = $home;
            chdir_to($dir);
            my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
            my $rt = build_runtime( $home, $paths );
            chdir_to($dir);
            return $rt;
        };
        my $outer_rt = $to_dir->($outer);
        $outer_rt->{auth}->add_user( username => 'git_outer', password => 'git-outer-123456', role => 'helper' );
        my ( undef, $outer_cookie ) = login( $outer_rt, 'git_outer', 'git-outer-123456' );
        my $outer_users = ( $outer_rt->{paths}->users_roots )[0];
        run_d2_cmd( 'auth', 'list-users' );
        my $rt = $to_dir->($inner);
        $rt->{auth}->add_user( username => 'git_inner', password => 'git-inner-123456', role => 'helper' );
        my ( undef, $inner_cookie ) = login( $rt, 'git_inner', 'git-inner-123456' );
        my @user_roots = $rt->{paths}->users_roots;
        run_d2_cmd( 'auth', 'list-users' );
        my $outer_record = File::Spec->catfile( $outer_users, 'git_outer.json' );
        ok( @user_roots == 2 && !grep( { $_ eq $outer_users } @user_roots )
              && -f $outer_record
              && ordinary( $rt, $inner_cookie ) == 200,
            'premise: the healthy inner chain is the inner project and the home alone - the outer account stands outside it, the inner session live' )
          or diag("inner users: @user_roots, outer users $outer_users");

        my $git_dir = File::Spec->catdir( $inner, '.git' );
        my $aside   = $git_dir . '-573-aside';
        my $before  = $lock_slurp->($outer_record);
        rename_dir_outside( $git_dir, $aside, $inner, 'set the inner .git aside' );
        $lock_make_loop->($git_dir) or die "Unable to stage the inner .git loop: $!";
        ok( $lock_indeterminate->($git_dir) && -f $outer_record,
            'premise: the inner .git cannot be judged, the outer account standing behind the climb' );

        my ( $out, $exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--all' );
        ok( $exit != 0 && $out =~ /[A-Za-z]/,
            '(74) --all beside an unjudgeable inner .git is loud and non-zero, never a success certified over a marker nobody could judge' )
          or diag("exit $exit, output: $out");
        ok( $lock_slurp->($outer_record) eq $before,
            '(74) the outer record stands untouched byte for byte - the tolerant walk adopts no project outside the chain and the bulk command mutates nothing there' )
          or diag("exit $exit, output: $out");

        CORE::unlink($git_dir);
        rename_dir_outside( $aside, $git_dir, $outer, 'restore the inner .git' );
        my $restored_rt = $to_dir->($outer);
        is( ordinary( $restored_rt, $outer_cookie ), 200,
            '(74) guard: restored, the outer session is live in its own project - the account really stood at risk and was not cut' );
        chdir_to($REPO);

        # Discovery must be fresh for the bulk-revoke fallback. A path
        # registry that saw the outer project before the inner marker
        # existed must not reuse that answer after the new inner .git
        # becomes unjudgeable and thereby mutate the outer project.
        my $cache_home = tempdir( CLEANUP => 1 );
        my $cache_outer = tempdir( CLEANUP => 1 );
        my $cache_inner = File::Spec->catdir( $cache_outer, 'cached-inner573' );
        make_path( File::Spec->catdir( $cache_outer, '.git' ) );
        make_path( File::Spec->catdir( $cache_outer, '.developer-dashboard' ) );
        make_path( File::Spec->catdir( $cache_inner, '.developer-dashboard' ) );
        my $cache_outer_rt = $to_dir->($cache_outer);
        $cache_outer_rt->{auth}->add_user(
            username => 'cached_outer', password => 'cached-outer-123456', role => 'helper' );
        my ( undef, $cache_outer_cookie ) = login(
            $cache_outer_rt, 'cached_outer', 'cached-outer-123456' );
        my $cached_outer_users = $cache_outer_rt->{paths}->users_root;
        my $cached_outer_record = File::Spec->catfile( $cached_outer_users, 'cached_outer.json' );
        my $cached_outer_before = $lock_slurp->($cached_outer_record);
        $ENV{HOME} = $cache_home;
        chdir_to($cache_inner);
        my $cache_paths = Developer::Dashboard::PathRegistry->new( home => $cache_home );
        my $cached_root = $cache_paths->current_project_root;
        my $cache_inner_rt = build_runtime( $cache_home, $cache_paths );
        chdir_to($cache_inner);
        ok( defined $cached_root && $cached_root eq $cache_outer
              && ordinary( $cache_outer_rt, $cache_outer_cookie ) == 200,
            'premise: the retained path registry cached the healthy outer project and its account session stands' );
        my $cached_git = File::Spec->catdir( $cache_inner, '.git' );
        $lock_make_loop->($cached_git) or die "Unable to stage the cached inner .git loop: $!";
        ok( $lock_indeterminate->($cached_git),
            'premise: after the cache was populated, the new inner .git became unjudgeable' );
        my ( $cached_roots, $cached_discovery_failure ) = $cache_paths->users_roots_best_effort;
        ok( defined $cached_discovery_failure
              && !grep { $_ eq $cached_outer_users } @{$cached_roots},
            '(74) the fresh best-effort root list reports the marker and excludes the cached outer users root' )
          or diag( 'cached roots: ' . join( ' | ', @{$cached_roots} )
              . '; failure: ' . ( $cached_discovery_failure || '(none)' )
              . '; outer users: ' . $cached_outer_users );
        my @cached_failures = $cache_inner_rt->{auth}->revoke_all_sessions;
        ok( @cached_failures,
            '(74) bulk fallback reports the unjudgeable marker after reusing the retained path registry' )
          or diag( 'bulk discovery failures: ' . join( ' | ', @cached_failures ) );
        is( $lock_slurp->($cached_outer_record), $cached_outer_before,
            '(74) bulk fallback leaves the cached outer project account byte-for-byte untouched' );
        CORE::unlink($cached_git);
        chdir_to($cache_outer);
        is( ordinary( $cache_outer_rt, $cache_outer_cookie ), 200,
            '(74) guard: after restoring a healthy context, the outer project session remains live' );
        chdir_to($REPO);
    }

    # --- (75) No home auth directory at all, and none can be made -
    # (Ryan, 18 Dec 2026, on the residual Stefan named at
    # 20ab64a9.) Cell 72 degraded where the home auth directory
    # stood and only its lock open refused. Where the directory
    # itself never stood and a read-only home will not create
    # it, the ensure before the open dies, so a project-only
    # compromised password is bricked by a layer it does not
    # stand in all over again. Ruled: degrade, loudly named,
    # never die in the ensure. Pinned as outcome: rotation and
    # removal succeed under a warning naming the home auth
    # seat that could not be made, the old session cut, no home
    # directory or shadow conjured; an unknown removal is loud
    # unknown, never the ensure death. The mkdir seam refuses
    # that one exact path EACCES and is proven refusing first.
    {
        my $home = tempdir( CLEANUP => 1 );
        my $rt   = $lock_layer_over->( $home, 'proj573noauth' );
        $rt->{auth}->add_user( username => 'na_rot', password => 'na-rot-old-12345', role => 'helper' );
        $rt->{auth}->add_user( username => 'na_rm',  password => 'na-rm-pass-12345', role => 'helper' );
        my ( undef, $rot_cookie ) = login( $rt, 'na_rot', 'na-rot-old-12345' );
        my ( undef, $rm_cookie )  = login( $rt, 'na_rm',  'na-rm-pass-12345' );
        my @user_roots = $rt->{paths}->users_roots;
        my $home_auth  = dirname( $user_roots[-1] );
        my $aside      = $home_auth . '-573-aside';
        rename_dir_outside( $home_auth, $aside, File::Spec->catdir( $home, 'proj573noauth' ), 'set the home auth aside' );
        my $record = sub { File::Spec->catfile( $user_roots[ $_[0] ], "$_[1].json" ) };
        ok( @user_roots == 2 && !-e $home_auth
              && -f $record->( 0, 'na_rot' ) && -f $record->( 0, 'na_rm' )
              && ordinary( $rt, $rot_cookie ) == 200
              && ordinary( $rt, $rm_cookie ) == 200,
            'premise: two project-only accounts live, and the home auth directory does not stand at all' )
          or diag("users: @user_roots, home auth $home_auth");
        my $seam_before = $SEAM_BIT_573{$home_auth} || 0;
        my $probe = do { local $FAIL_MKDIR_573{$home_auth} = 1; mkdir $home_auth };
        ok( !$probe && ( $SEAM_BIT_573{$home_auth} || 0 ) > $seam_before && !-e $home_auth,
            'premise: the seam really refuses creating that one exact home auth directory' );
        my $attempt = sub {
            my ($code) = @_;
            my @warnings;
            local $FAIL_MKDIR_573{$home_auth} = 1;
            local $SIG{__WARN__} = sub { push @warnings, @_ };
            my $done = eval { $code->(); 1 };
            return ( $done ? 1 : 0, $@ || '', join( '', @warnings ) );
        };
        my ( $rot_done, $rot_error, $rot_warn ) = $attempt->( sub {
            $rt->{auth}->add_user( username => 'na_rot', password => 'na-rot-new-45678', role => 'helper' );
        } );
        ok( $rot_done && !-e $home_auth,
            '(75) rotating a project-only account degrades and succeeds where no home auth directory stands or can be made - never dead in the ensure' )
          or diag("rotation error: $rot_error, warnings: $rot_warn");
        ok( $rot_warn =~ /\Q$home_auth\E/ || $rot_warn =~ /\.accounts\.lock/,
            '(75) the degrade is loud and named - a warning naming the home auth seat that could not be made, never a silent fallback' )
          or diag("done $rot_done, error: $rot_error, warnings: $rot_warn");
        my ( $new_code, $new_cookie ) = login( $rt, 'na_rot', 'na-rot-new-45678' );
        my ($old_code) = login( $rt, 'na_rot', 'na-rot-old-12345' );
        ok( $new_code == 302 && ordinary( $rt, $new_cookie ) == 200
              && $old_code == 401 && ordinary( $rt, $rot_cookie ) == 401
              && !-e $record->( -1, 'na_rot' ),
            '(75) the new password stands, the old password and session are cut, and no home shadow was created' )
          or diag("new login $new_code, old login $old_code, error: $rot_error");

        # Login may have ensured the directory back; set it aside
        # again so removal judges the same absent seat.
        if ( -e $home_auth ) {
            my $again = $home_auth . '-573-again';
            rename_dir_outside( $home_auth, $again, File::Spec->catdir( $home, 'proj573noauth' ), 'set the remade home auth aside' );
        }
        my ( $rm_done, $rm_error, $rm_warn ) = $attempt->( sub { $rt->{auth}->remove_user('na_rm') } );
        ok( $rm_done && ( $rm_warn =~ /\Q$home_auth\E/ || $rm_warn =~ /\.accounts\.lock/ ),
            '(75) removing a project-only account degrades the same way, loud and named' )
          or diag("removal error: $rm_error, warnings: $rm_warn");
        my ($gone_code) = login( $rt, 'na_rm', 'na-rm-pass-12345' );
        ok( !-e $record->( 0, 'na_rm' ) && ordinary( $rt, $rm_cookie ) == 401 && $gone_code == 401,
            '(75) the project copy is really gone, its session cut and its password refused' )
          or diag("removed login $gone_code, error: $rm_error");

        if ( -e $home_auth ) {
            my $third = $home_auth . '-573-third';
            rename_dir_outside( $home_auth, $third, File::Spec->catdir( $home, 'proj573noauth' ), 'set the home auth aside again' );
        }
        my ( $un_done, $un_error, $un_warn ) = $attempt->( sub { $rt->{auth}->remove_user('na_nobody_573') } );
        ok( !$un_done && $un_error =~ /na_nobody_573|unknown|no such|not found/i
              && $un_error !~ /mkdir/i,
            '(75) guard: an unknown removal beside the uncreatable home auth is loud unknown - never the ensure death, never certified removed' )
          or diag("done $un_done, error: $un_error, warnings: $un_warn");
        chdir_to($REPO);
    }
}

# (77) CodeRabbit minors, PR 581: the logout fallback guard.
# A readable record bound elsewhere is preserved without
# looking at expiry, so a refused deletion of an EXPIRED
# other-address record is swallowed into a clean 302; and
# with no address presented at all, the published
# delete_unreadable_presented contract deletes a live bound
# record. One correct guard: readable, live, bound, and the
# presented address is not the bound one, undef included.
{
    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    $rt->{auth}->add_user( username => 'fb_user', password => 'fb-user-pass-1234', role => 'helper' );
    $rt->{auth}->add_user( username => 'fb_stand', password => 'fb-stand-pass-123', role => 'helper' );
    my ( undef, $stand_cookie ) = login( $rt, 'fb_stand', 'fb-stand-pass-123' );
    my $expire = sub {
        my ($file) = @_;
        open my $fh, '<:raw', $file or die "read $file: $!";
        my $r = $JSON->decode( do { local $/; scalar <$fh> } ); close $fh;
        $r->{expires_at} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
        wfile( $file, $JSON->encode($r) ); return $r;
    };
    my ( undef, $cookie, $id ) = login( $rt, 'fb_user', 'fb-user-pass-1234' );
    my $file = File::Spec->catfile( $rt->{paths}->sessions_root, "$id.json" );
    my $live = ordinary( $rt, $cookie );
    my $rec = $expire->($file);
    ok( $live == 200 && -f $file && $rec->{remote_addr} eq $REMOTE,
        'premise: a session live at its own address, then expired in place, still bound there' );
    my ( $code, $body, $okrun );
    {
        local $FAIL_UNLINK_573{$file} = 1;
        $okrun = eval { ( $code, $body ) = request( $rt, path => '/logout', cookie => $cookie, remote_addr => '198.51.100.9' ); 1 };
    }
    my $crash = $@ || '';
    ok( ( !$okrun || $code >= 500 || ( $code != 302 && $body =~ /fail|unable|error|could not/i ) )
          && -f $file && ordinary( $rt, $stand_cookie ) == 200,
        '(77) a refused deletion of an expired other-address record is loud by name - never a clean 302 swallowing the error' )
      or diag("logout $code [$body] crash [$crash]");
    my ( $clean_code ) = request( $rt, path => '/logout', cookie => $cookie, remote_addr => '198.51.100.9' );
    ok( $clean_code == 302 && !-e $file,
        '(77) guard: the same expired record with storage healthy logs out clean and is gone - normal expiry never 500s' )
      or diag("clean logout $clean_code");

    my ( undef, $c2, $id2 ) = login( $rt, 'fb_user', 'fb-user-pass-1234' );
    my $f2 = File::Spec->catfile( $rt->{paths}->sessions_root, "$id2.json" );
    my $gone = $rt->{sessions}->delete_unreadable_presented($c2);
    ok( !$gone && -f $f2 && ordinary( $rt, $c2 ) == 200,
        '(77) delete_unreadable_presented with no address preserves a readable live bound session - undef is not the bound address' )
      or diag("returned $gone, file " . ( -f $f2 ? 1 : 0 ));
    my ( undef, $c2b, $id2b ) = login( $rt, 'fb_user', 'fb-user-pass-1234' );
    my $f2b = File::Spec->catfile( $rt->{paths}->sessions_root, "$id2b.json" );
    $expire->($f2b);
    ok( $rt->{sessions}->delete_unreadable_presented($c2b) && !-e $f2b,
        '(77) guard: an expired bound record with no address is still ended - the expiry exception stands' );

    my ( undef, $c3, $id3 ) = login( $rt, 'fb_user', 'fb-user-pass-1234' );
    my $f3 = File::Spec->catfile( $rt->{paths}->sessions_root, "$id3.json" );
    wfile( $f3, "not json\n" );
    ok( $rt->{sessions}->delete_unreadable_presented($c3) && !-e $f3
          && ordinary( $rt, $stand_cookie ) == 200,
        '(77) guard: a corrupt record with no address is still deleted, the original purpose, stander standing' );
    chdir_to($REPO);
}

# =====================================================================
# (79)-(80) Expiry, hostile (Ryan, 18 Dec 2026). Cell 77 closed
# the logout fallback guard, and its fix named the next seat in
# its own comment: a shape-valid but out-of-range expiry is one
# the timestamp parser croaks over, on_error zero notwithstanding
# - that contract covers a shape that does not match, never a
# month of thirteen. The fallback alone was wrapped. The request
# judgement (which the WebSocket admission and sweep share), the
# logout first read, the housekeeper sweep and the operator
# listing all judge the same field. And the expiry cleanup
# deletes the id written inside the record, not the id
# presented, so a record naming another session can end a
# victim or log out clean beside itself still live.
# =====================================================================
{
    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    $rt->{auth}->add_user( username => 'exp_user',  password => 'exp-user-pass-12',  role => 'helper' );
    $rt->{auth}->add_user( username => 'exp_stand', password => 'exp-stand-pass-1',  role => 'helper' );
    my ( undef, $stand_cookie, $stand_id ) = login( $rt, 'exp_stand', 'exp-stand-pass-1' );
    my $stand_file = File::Spec->catfile( $rt->{paths}->sessions_root, "$stand_id.json" );
    my $edit = sub {
        my ( $file, %fields ) = @_;
        open my $fh, '<:raw', $file or die "read $file: $!";
        my $r = $JSON->decode( do { local $/; scalar <$fh> } ); close $fh;
        $r->{$_} = $fields{$_} for keys %fields;
        wfile( $file, $JSON->encode($r) );
        return $r;
    };
    my $past = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 3600 ) );
    # Shape-valid, out of range: the one expiry the parser croaks
    # over rather than answering the fail-closed nought.
    my $out_of_range = '2027-13-01T00:00:00Z';
    my $stage = sub {
        my ( undef, $cookie, $id ) = login( $rt, 'exp_user', 'exp-user-pass-12' );
        my $file = File::Spec->catfile( $rt->{paths}->sessions_root, "$id.json" );
        return ( $cookie, $id, $file );
    };

    my ( $oor_cookie, undef, $oor_file ) = $stage->();
    my $was_live = ordinary( $rt, $oor_cookie );
    $edit->( $oor_file, expires_at => $out_of_range );
    ok( $was_live == 200 && -f $oor_file && ordinary( $rt, $stand_cookie ) == 200,
        'premise: a session live at its own address, then given a shape-valid out-of-range expiry in place, the stander live beside it' );

    my $oor_code = 0;
    my $oor_ok = eval { $oor_code = ordinary( $rt, $oor_cookie ); 1 };
    my $oor_crash = $@ || '';
    ok( $oor_ok && $oor_code == 401 && ordinary( $rt, $stand_cookie ) == 200,
        '(79) an out-of-range expiry fails closed on the request - 401, never an unhandled death out of the judgement the WebSocket seats share' )
      or diag("request $oor_code, crash [$oor_crash]");

    my ( $lo_cookie, undef, $lo_file ) = $stage->();
    $edit->( $lo_file, expires_at => $out_of_range );
    my ( $lo_code, $lo_body ) = ( 0, '' );
    my $lo_ok = eval { ( $lo_code, $lo_body ) = request( $rt, path => '/logout', cookie => $lo_cookie ); 1 };
    my $lo_crash = $@ || '';
    ok( $lo_ok && ( ( $lo_code == 302 && !-e $lo_file ) || $lo_code >= 500 )
          && ordinary( $rt, $stand_cookie ) == 200,
        '(79) logout over an out-of-range expiry ends it or answers loud by name - never a death before the fallback that exists to end it' )
      or diag("logout $lo_code [$lo_body], crash [$lo_crash], file " . ( -e $lo_file ? 1 : 0 ));

    # The housekeeper sweep: the out-of-range record beside a
    # plain expired one and the live stander. Collected as dead
    # or left as a named fault are both honest; dying whole,
    # with the expired records beside it uncollected by entry
    # order, is not. No fault carries a session id.
    my ( undef, $sw_id, $sw_file ) = $stage->();
    $edit->( $sw_file, expires_at => $out_of_range );
    my ( undef, undef, $dead_file ) = $stage->();
    $edit->( $dead_file, expires_at => $past );
    my @faults;
    my $sw_ok = eval { $rt->{sessions}->sweep_expired( faults => \@faults ); 1 };
    my $sw_crash = $@ || '';
    ok( $sw_ok && !-e $dead_file && -f $stand_file
          && ( !-e $sw_file || @faults )
          && !( grep { /\Q$sw_id\E/ } @faults ),
        '(79) the sweep survives an out-of-range expiry - the expired record beside it collected, the stander standing, the bad record collected or a fault in words carrying no session id' )
      or diag( "crash [$sw_crash], expired standing " . ( -e $dead_file ? 1 : 0 )
          . ", bad standing " . ( -e $sw_file ? 1 : 0 ) . ", faults [@faults]" );

    # The operator listing, the guard shape: corrupt may die
    # loud there by contract, and a fail-closed nought may skip
    # it as expired - either stands, listing it live never does.
    my ( undef, undef, $list_file ) = $stage->();
    $edit->( $list_file, expires_at => $out_of_range, username => 'exp_listed_never' );
    my @listed;
    my $list_ok = eval { @listed = $rt->{sessions}->list_records; 1 };
    my $list_crash = $@ || '';
    ok( !$list_ok
          || ( !( grep { ( $_->{username} || '' ) eq 'exp_listed_never' } @listed )
              && ( grep { ( $_->{username} || '' ) eq 'exp_stand' } @listed ) ),
        '(79) guard: the listing dies loud over an out-of-range expiry or skips it as dead with the stander listed - never a live line for it' )
      or diag("crash [$list_crash], listed " . join( ',', map { $_->{username} // '?' } @listed ));
    CORE::unlink($list_file);
    CORE::unlink($sw_file);

    # (80) The presented id governs. An expired record whose
    # inner id names a live victim: presenting it must end
    # nothing but itself.
    my ( $victim_cookie, $victim_id, $victim_file ) = $stage->();
    my ( $bad_cookie, undef, $bad_file ) = $stage->();
    $edit->( $bad_file, expires_at => $past, session_id => $victim_id );
    my $bad_code = ordinary( $rt, $bad_cookie );
    ok( $bad_code == 401 && -f $victim_file && ordinary( $rt, $victim_cookie ) == 200
          && ordinary( $rt, $stand_cookie ) == 200,
        '(80) an expired record naming another session inside deletes no victim - the presented id governs the cleanup, never the record own word' )
      or diag( "expired $bad_code, victim file " . ( -e $victim_file ? 1 : 0 )
          . ", victim then " . ordinary( $rt, $victim_cookie ) );
    CORE::unlink($bad_file);

    # The same word at logout, live: clean beside itself still
    # live, the victim gone, is the cell 10 contract broken by
    # the inner id alone.
    my ( $victim2_cookie, $victim2_id, $victim2_file ) = $stage->();
    my ( $live_bad_cookie, undef, $live_bad_file ) = $stage->();
    $edit->( $live_bad_file, session_id => $victim2_id );
    my ( $lb_code, $lb_body ) = ( 0, '' );
    my $lb_ok = eval { ( $lb_code, $lb_body ) = request( $rt, path => '/logout', cookie => $live_bad_cookie ); 1 };
    my $lb_crash = $@ || '';
    my $lb_after = ordinary( $rt, $live_bad_cookie );
    ok( -f $victim2_file && ordinary( $rt, $victim2_cookie ) == 200
          && ( $lb_after == 401 || !$lb_ok || $lb_code >= 500 ),
        '(80) logout of a live record naming another session ends the presented one or is loud - never clean beside itself live with the victim deleted' )
      or diag( "logout $lb_code [$lb_body] crash [$lb_crash], presented then $lb_after, victim file "
          . ( -e $victim2_file ? 1 : 0 ) );
    CORE::unlink($live_bad_file);

    # Expired at its own address, the deletion refused: cell 77
    # pinned the other address, and the first read here swallows
    # its own cleanup refusal, so only the fallback can be loud.
    my ( $own_cookie, undef, $own_file ) = $stage->();
    $edit->( $own_file, expires_at => $past );
    my ( $own_code, $own_body ) = ( 0, '' );
    my $own_ok;
    {
        local $FAIL_UNLINK_573{$own_file} = 1;
        $own_ok = eval { ( $own_code, $own_body ) = request( $rt, path => '/logout', cookie => $own_cookie ); 1 };
    }
    my $own_crash = $@ || '';
    ok( ( !$own_ok || $own_code >= 500 || ( $own_code != 302 && $own_body =~ /fail|unable|error|could not/i ) )
          && -f $own_file && ordinary( $rt, $stand_cookie ) == 200,
        '(80) a refused deletion of an expired record at its own address is loud - the swallowed cleanup refusal never certifies a clean logout' )
      or diag("logout $own_code [$own_body] crash [$own_crash]");
    my ($own_clean) = request( $rt, path => '/logout', cookie => $own_cookie );
    ok( $own_clean == 302 && !-e $own_file,
        '(80) guard: storage healthy, the same expired record logs out clean and is gone' )
      or diag("clean logout $own_clean");

    # Guard: plain expiry on the request is unchanged by any of
    # this - dead, collected, the stander standing.
    my ( $plain_cookie, undef, $plain_file ) = $stage->();
    $edit->( $plain_file, expires_at => $past );
    ok( ordinary( $rt, $plain_cookie ) == 401 && !-e $plain_file
          && ordinary( $rt, $stand_cookie ) == 200,
        '(79) guard: a plain expired session is still dead and collected on its first request' );
    chdir_to($REPO);
}

# =====================================================================
# (81) Account inner username (Ryan, 19 Dec 2026). Cell 80 closed
# the session record own word; the account mirror stands: a record
# resolved by filename for A but naming B inside mints, on A own
# correct password, a session for B carrying A epoch - a 302 whose
# cookie is dead on its first request, no race needed. A missing
# inner name dies unhandled in session creation. Either honest
# shape stands: the presented username governs and the login is
# live as A, or the record is refused handled and fail closed.
# Born-dead success and an unhandled death never do.
# =====================================================================
{
    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    $rt->{auth}->add_user( username => 'inner_a', password => 'inner-a-pass-123', role => 'helper' );
    $rt->{auth}->add_user( username => 'inner_b', password => 'inner-b-pass-123', role => 'helper' );
    my ( undef, $b_cookie ) = login( $rt, 'inner_b', 'inner-b-pass-123' );
    my $a_file = File::Spec->catfile( $rt->{paths}->users_root, 'inner_a.json' );
    open my $afh, '<:raw', $a_file or die "read $a_file: $!";
    my $original = $JSON->decode( do { local $/; scalar <$afh> } ); close $afh;
    my ( $pre_code, $pre_cookie ) = login( $rt, 'inner_a', 'inner-a-pass-123' );
    ok( $pre_code == 302 && ordinary( $rt, $pre_cookie ) == 200
          && ordinary( $rt, $b_cookie ) == 200 && $original->{username} eq 'inner_a',
        'premise: A and B both live on their own passwords before A record is edited in place' );

    my $judge = sub {
        my ($label) = @_;
        my ( $code, $cookie ) = ( 0, '' );
        my $lived = eval { ( $code, $cookie ) = login( $rt, 'inner_a', 'inner-a-pass-123' ); 1 };
        my $crash = $@ || '';
        my $after = $cookie ne '' ? ordinary( $rt, $cookie ) : 0;
        # Live as the presented user, or a handled refusal minting
        # no live cookie. A 302 dead on first request, a cookie
        # beside a refusal that works, and a crash all red.
        my $honest = $lived && ( ( $code == 302 && $after == 200 )
            || ( ( $code == 401 || $code >= 500 ) && $after != 200 ) );
        ok( $honest && ordinary( $rt, $b_cookie ) == 200,
            "(81) $label: presented username governs live or the record is refused handled - never born-dead success, never unhandled, B standing" )
          or diag("login $code, first request $after, crash [$crash]");
    };

    my %mismatch = %{$original}; $mismatch{username} = 'inner_b';
    wfile( $a_file, $JSON->encode( \%mismatch ) );
    $judge->('A record naming B inside');

    my %missing = %{$original}; delete $missing{username};
    wfile( $a_file, $JSON->encode( \%missing ) );
    $judge->('A record with no inner username');

    my %empty = %{$original}; $empty{username} = '';
    wfile( $a_file, $JSON->encode( \%empty ) );
    $judge->('A record with an empty inner username');

    wfile( $a_file, $JSON->encode($original) );
    my ( $back_code, $back_cookie ) = login( $rt, 'inner_a', 'inner-a-pass-123' );
    ok( $back_code == 302 && ordinary( $rt, $back_cookie ) == 200
          && ordinary( $rt, $b_cookie ) == 200,
        '(81) guard: the record restored, A logs in live again and B was never touched' );
    chdir_to($REPO);
}

# =====================================================================
# (82) Amazon Q, 19 Dec 2026, the other two items judged.
# JSON canonicality: verify_user judges the record that would
# mint whole against a re-read by json_encode equality, so a
# non-canonical encoder could spuriously refuse valid logins.
# Developer::Dashboard::JSON::json_encode is canonical on both
# backends (JSON::XS and the JSON::PP salvage, same settings);
# pinned direct and at the real seat - a modern record on disk
# with keys in reverse order, a numeric epoch and numeric,
# boolean, null and nested hand-edit fields logs in live, so
# key order and scalar type move nothing.
# WebSocket envelope identity: no pin added, deliberately. The
# ruled contract (cell 4) is one refusal envelope under AN
# identity the connection held, best effort, the drop not; the
# alphabetically first held subscription is a held identity,
# and the live cells hold two subscriptions and accept either.
# The session-binding raw string is the last gated subscription
# attempted, which an attach or unknown refusal can leave never
# held at all - preferring it could break the held contract.
# =====================================================================
{
    require Developer::Dashboard::JSON;
    my $enc = \&Developer::Dashboard::JSON::json_encode;
    my $dec = \&Developer::Dashboard::JSON::json_decode;
    ok( $enc->( $dec->('{"z":1,"a":{"y":0,"b":true},"n":12345,"x":null}') )
          eq $enc->( $dec->('{"x":null,"n":12345,"a":{"b":true,"y":0},"z":1}') ),
        '(82) json_encode is canonical - shuffled keys, nested, numeric, boolean and null encode byte-identical' );

    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    for my $case ( [ 'canon_n', 12345 ], [ 'canon_z', 0 ] ) {
        my ( $name, $epoch ) = @{$case};
        $rt->{auth}->add_user( username => $name, password => "$name-pass-12345", role => 'helper' );
        my $file = File::Spec->catfile( $rt->{paths}->users_root, "$name.json" );
        open my $fh, '<:raw', $file or die "read $file: $!";
        my $record = $JSON->decode( do { local $/; scalar <$fh> } ); close $fh;
        $record->{session_epoch} = $epoch + 0;
        $record->{zz_extra} = { y => 0, b => JSON::PP::true(), n => undef, list => [ 3, 2, 1 ] };
        $record->{aa_count} = 7;
        # Keys on disk in reverse order, by hand, so no encoder
        # in the test can canonicalise the staging away.
        my @keys = reverse sort keys %{$record};
        wfile( $file, '{' . join( ',', map { $JSON->encode($_) . ':' . $JSON->encode( $record->{$_} ) } @keys ) . "}\n" );
        my ( $code, $cookie ) = login( $rt, $name, "$name-pass-12345" );
        ok( $code == 302 && ordinary( $rt, $cookie ) == 200,
            "(82) a modern record with reverse-order keys, numeric epoch $epoch and typed hand-edit fields logs in live - the whole-record re-read refuses nobody spuriously" )
          or diag("login $code, first request " . ( $cookie ne '' ? ordinary( $rt, $cookie ) : 0 ));
    }
    chdir_to($REPO);
}

# =====================================================================
# (83) Recomposition against master b2eb8ee05, 19 Dec 2026.
# The usage line promises --all, so the catalogue must offer it:
# master's t/1183 usage-versus-catalogue guard reds any usage
# option options_for does not return, and completion and the
# action help Options list read the same catalogue. 573 put
# --all in the usage and never in %OPTIONS.
# =====================================================================
{
    require Developer::Dashboard::CLI::Help;
    my @options = Developer::Dashboard::CLI::Help::options_for( 'auth', 'revoke-sessions' );
    is_deeply( \@options, [qw(--all -h --help)],
        '(83) options_for auth revoke-sessions offers exactly --all beside the help forms' )
      or diag( 'options: ' . join q{ }, @options );
    my $help = Developer::Dashboard::CLI::Help::help_text( 'auth', 'revoke-sessions' );
    ok( $help =~ /^Options:\n  --all$/m,
        '(83) the action help lists --all under Options, not only in the usage line' );
    ok( $help =~ /\[--\].*literal username.*--all/is,
        '(89) the action help explains -- before a literal --all username' );
    my @actions = Developer::Dashboard::CLI::Help::actions_for('auth');
    ok( !( grep { $_ eq 'revoke' } @actions ),
        '(83) guard: revoke stays command-seat only, never a catalogue action' )
      or diag( 'actions: ' . join q{ }, @actions );
}

# =====================================================================
# (84) Amazon Q, 19 Dec 2026, ruled real by Ryan: verify_user
# returns the record whole when its epoch is invalid, before
# the final re-read that judges the record as it stands now.
# The login route refuses that record today, so no cookie is
# minted there (cell 82), but verify_user itself answers an
# authenticated user for an account removed, rotated or
# revoked in the derivation window - the one check every
# future caller would trust. In that raced window an invalid
# or missing epoch must not authenticate: no user back, a revoked session in that
# state staying refused, and a repairable epoch-less account
# still logging in live. Elif's re-attack, 19 Dec 2026, bounded
# the other seat: Ryan's 401 ruling covers the raced or gone
# account only. Unraced, with the record standing exact and
# storage refusing the backfill, no user back would turn a
# correct password into the generic invalid-username-or-
# password words, hiding a storage fault behind the password
# and deleting the deliberate named refusal the login route
# already makes. That seat is therefore judged at HTTP, never
# by demanding verify_user answer nobody: the standing named
# 500 exact, so it names no account and no record state, no
# cookie, no session minted, the record exact, and the same
# account logging in live once storage stands again. A wrong
# password never reaches the write, so the 500 reaches nobody
# but the correct-credential holder. The raced login answer
# is pinned
# exact, never any non-302: no user is the ordinary refused
# login, 401 and the invalid-username-or-password words, no
# cookie - never a 500 naming epoch storage for an account
# that no longer stands, which is what the stale record draws
# today. Each staged epoch state is asserted before its
# derivation, so broken staging reds by name instead of a
# modern record refusing at the final re-read for the wrong
# reason.
# The window is staged in process: the derivation runs whole,
# the incident lands on disk, then the derivation answers, so
# the backfill meets a record that no longer stands exactly
# as the child-raced cells above stage it.
# =====================================================================
{
    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    my %pass = map { $_ => "$_-pass-12345" } qw(q_gone q_rot q_rev q_login q_stuck q_calm);
    $rt->{auth}->add_user( username => $_, password => $pass{$_}, role => 'helper' )
      for sort keys %pass;
    my ( undef, $rev_cookie ) = login( $rt, 'q_rev', $pass{q_rev} );
    my $file_of = sub { File::Spec->catfile( $rt->{paths}->users_root, "$_[0].json" ) };
    my $record_of = sub {
        open my $fh, '<:raw', $file_of->( $_[0] ) or die "read $_[0]: $!";
        my $record = $JSON->decode( do { local $/; scalar <$fh> } );
        close $fh;
        return $record;
    };
    my $set_epoch = sub {
        my ( $name, $epoch ) = @_;
        my $record = $record_of->($name);
        if ( defined $epoch ) { $record->{session_epoch} = $epoch }
        else                  { delete $record->{session_epoch} }
        wfile( $file_of->($name), $JSON->encode($record) );
    };
    ok( ordinary( $rt, $rev_cookie ) == 200
          && ( grep { defined $record_of->($_)->{session_epoch} } sort keys %pass ) == 6,
        'premise: six modern accounts carrying their epoch, the revocation session live' );
    my $bytes_of = sub {
        open my $fh, '<:raw', $file_of->( $_[0] ) or die "read bytes $_[0]: $!";
        my $bytes = do { local $/; scalar <$fh> };
        close $fh;
        return defined $bytes ? $bytes : '';
    };

    # in_derivation($mutate, $action) - the first derivation
    # runs whole, $mutate lands the incident, then the answer.
    my $in_derivation = sub {
        my ( $mutate, $action ) = @_;
        my $real  = \&Developer::Dashboard::Auth::_pbkdf2_hmac_sha256_hex;
        my $fired = 0;
        my $answer;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::Auth::_pbkdf2_hmac_sha256_hex = sub {
                my $derived = $real->(@_);
                $mutate->() if !$fired++;
                return $derived;
            };
            $answer = $action->();
        }
        die 'the derivation seam never fired, so nothing was raced' if !$fired;
        return $answer;
    };
    my $verify = sub {
        my ($name) = @_;
        return sub {
            my $user;
            my $lived = eval {
                $user = $rt->{auth}->verify_user( username => $name, password => $pass{$name} );
                1;
            };
            return [ $user, $lived ? '' : ( $@ || 'died' ) ];
        };
    };

    $set_epoch->( 'q_gone', undef );
    ok( !exists $record_of->('q_gone')->{session_epoch},
        'premise: q_gone really stands with no epoch key before its derivation' );
    my ( $gone_user, $gone_crash ) = @{ $in_derivation->(
        sub { CORE::unlink( $file_of->('q_gone') ) or die "remove q_gone: $!" },
        $verify->('q_gone') ) };
    ok( !lstat( $file_of->('q_gone') ) && !$gone_user && $gone_crash eq '',
        '(84) a missing epoch and a removal in the derivation window authenticate nobody - verify_user answers no user, never the stale record' )
      or diag( 'user ' . ( $gone_user ? ( $gone_user->{username} // 'unnamed' ) : 'none' )
          . ", crash [$gone_crash]" );

    $set_epoch->( 'q_rot', [] );
    ok( ref $record_of->('q_rot')->{session_epoch} eq 'ARRAY'
          && !@{ $record_of->('q_rot')->{session_epoch} },
        'premise: q_rot really stands with an empty-list epoch before its derivation' );
    my ( $rot_user, $rot_crash ) = @{ $in_derivation->(
        sub {
            my $record = $record_of->('q_rot');
            $record->{session_epoch} = 'f573' x 16;
            $record->{password_hash} = '0' x 64;
            wfile( $file_of->('q_rot'), $JSON->encode($record) );
        },
        $verify->('q_rot') ) };
    ok( $record_of->('q_rot')->{password_hash} eq '0' x 64 && !$rot_user && $rot_crash eq '',
        '(84) an invalid epoch and a rotation in the window authenticate nobody - the old password proven against a record that no longer stands is no user' )
      or diag( 'user ' . ( $rot_user ? ( $rot_user->{username} // 'unnamed' ) : 'none' )
          . ", crash [$rot_crash]" );

    $rt->{auth}->revoke_sessions('q_rev');
    my $cut = ordinary( $rt, $rev_cookie );
    $set_epoch->( 'q_rev', '' );
    ok( defined $record_of->('q_rev')->{session_epoch}
          && $record_of->('q_rev')->{session_epoch} eq '',
        'premise: q_rev really stands with an empty epoch before its derivation' );
    my ( $rev_user, $rev_crash ) = @{ $in_derivation->(
        sub { $set_epoch->( 'q_rev', 'a573' x 16 ) },
        $verify->('q_rev') ) };
    ok( $cut == 401 && !$rev_user && $rev_crash eq ''
          && ordinary( $rt, $rev_cookie ) == 401,
        '(84) a revoked session in the invalid-epoch state stays refused, and the raced verify answers no user beside it' )
      or diag( "cut $cut, user " . ( $rev_user ? ( $rev_user->{username} // 'unnamed' ) : 'none' )
          . ", crash [$rev_crash], session then " . ordinary( $rt, $rev_cookie ) );

    $set_epoch->( 'q_login', undef );
    ok( !exists $record_of->('q_login')->{session_epoch},
        'premise: q_login really stands with no epoch key before its derivation' );
    my ( $login_code, $login_body, $login_cookie, $login_crash ) = @{ $in_derivation->(
        sub { CORE::unlink( $file_of->('q_login') ) or die "remove q_login: $!" },
        sub {
            my ( $code, $body, $cookie ) = ( 0, '', '' );
            my $lived = eval {
                my $headers;
                ( $code, $body, $headers ) = request( $rt,
                    path => '/login', method => 'POST',
                    body => "username=q_login&password=$pass{q_login}" );
                ($cookie) = ( $headers->{'Set-Cookie'} || '' ) =~ /(dashboard_session=[^;]+)/;
                $cookie = '' if !defined $cookie;
                1;
            };
            return [ $code, $body, $cookie, $lived ? '' : ( $@ || 'died' ) ];
        } ) };
    ok( $login_code == 401 && $login_body =~ /Invalid username or password\./
          && $login_cookie eq '' && $login_crash eq '',
        '(84) the login seat answers exact - 401, the invalid username or password words, no cookie, no unhandled death, never a 500 naming epoch storage for a gone account' )
      or diag( "login $login_code, cookie [$login_cookie], crash [$login_crash], body ["
          . substr( $login_body, 0, 200 ) . ']' );

    # The unraced seat, judged at HTTP (Elif's re-attack,
    # 19 Dec 2026): nothing moves in any window, the record
    # stands exact, and storage refuses the backfill write
    # itself. The refusal stands at the one write seat every
    # account record goes through, counted, so a fix that
    # reroutes the write reds here by name rather than passing
    # unattempted; every other destination takes the real
    # write. Ryan's generic 401 is bounded to the raced or
    # gone account above: here the password is right and the
    # account stands, so the deliberate named 500 must survive
    # the raced fix - exact words, naming no account, path or
    # record state, no cookie, no session file minted or moved
    # in any visible root, the record exact. verify_user is
    # deliberately not demanded nobody here, because its sole
    # product caller is this login route and nobody is the
    # generic 401. A wrong password under the same refusal
    # never reaches the write and draws that generic 401, so
    # the 500 tells nobody but the correct-credential holder
    # anything. The guard below then proves the password was
    # right by logging the same account in live the moment
    # storage stands again.
    $set_epoch->( 'q_stuck', undef );
    ok( !exists $record_of->('q_stuck')->{session_epoch},
        'premise: q_stuck really stands with no epoch key, unraced' );
    my $stuck_bytes = $bytes_of->('q_stuck');
    my $sessions_snapshot = sub {
        my @rows;
        for my $root ( $rt->{paths}->sessions_roots ) {
            next if !-d $root;
            opendir my $dh, $root or die "read sessions root $root: $!";
            my @names = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
            closedir $dh;
            for my $name (@names) {
                my $file = File::Spec->catfile( $root, $name );
                next if !-f $file;
                open my $fh, '<:raw', $file or die "read session $file: $!";
                my $bytes = do { local $/; scalar <$fh> };
                close $fh;
                push @rows, join "\0", $root, $name, defined $bytes ? $bytes : '';
            }
        }
        return join "\0\0", @rows;
    };
    my $sessions_before = $sessions_snapshot->();
    my $stuck_attempts  = 0;
    my ( $stuck_http, $stuck_body, $stuck_set_cookie, $stuck_crash ) = ( 0, '', '', '' );
    my ( $wrong_http, $wrong_body, $wrong_set_cookie, $wrong_crash ) = ( 0, '', '', '' );
    my ( $attempts_after_stuck, $sessions_after_stuck, $sessions_after_wrong,
        @stuck_warnings ) = (0);
    {
        my $real_write = \&Developer::Dashboard::PathRegistry::atomic_write_secure;
        no warnings 'redefine';
        local *Developer::Dashboard::PathRegistry::atomic_write_secure = sub {
            my ( $self, $tmp, $dest, @rest ) = @_;
            if ( defined $dest && $dest =~ m{[/\\]q_stuck\.json\z} ) {
                $stuck_attempts++;
                die "storage refused the q_stuck backfill\n";
            }
            return $real_write->( $self, $tmp, $dest, @rest );
        };
        local $SIG{__WARN__} = sub { push @stuck_warnings, $_[0] };
        my $post_login = sub {
            my ($given) = @_;
            my ( $code, $body, $headers ) = request( $rt,
                path => '/login', method => 'POST',
                body => 'username=q_stuck&password=' . $given );
            return ( $code, $body, $headers->{'Set-Cookie'} // '' );
        };
        my $lived = eval {
            ( $stuck_http, $stuck_body, $stuck_set_cookie )
              = $post_login->( $pass{q_stuck} );
            1;
        };
        $stuck_crash         = $lived ? '' : ( $@ || 'died' );
        $attempts_after_stuck = $stuck_attempts;
        $sessions_after_stuck = $sessions_snapshot->();
        $lived = eval {
            ( $wrong_http, $wrong_body, $wrong_set_cookie )
              = $post_login->('q_stuck-wrong-12345');
            1;
        };
        $wrong_crash          = $lived ? '' : ( $@ || 'died' );
        $sessions_after_wrong = $sessions_snapshot->();
    }
    ok( $sessions_before ne '' && $attempts_after_stuck >= 1 && $stuck_http == 500
          && $stuck_body eq "Login refused: unable to store the session epoch for this account\n"
          && $stuck_set_cookie eq '' && $stuck_crash eq ''
          && $sessions_after_stuck eq $sessions_before
          && $bytes_of->('q_stuck') eq $stuck_bytes,
        '(84) an unraced backfill storage refuses draws the standing named 500 exact at HTTP - write really attempted, no account or record state named, no cookie, no session minted or moved, record standing exact, never the generic password words' )
      or diag( "attempts $attempts_after_stuck, login $stuck_http, "
          . "set-cookie [$stuck_set_cookie], crash [$stuck_crash], "
          . 'sessions moved ' . ( $sessions_after_stuck eq $sessions_before ? 'no' : 'yes' )
          . ", body [" . substr( $stuck_body, 0, 200 ) . "], warnings [@stuck_warnings]" );
    ok( $wrong_http == 401 && $wrong_body =~ /Invalid username or password\./
          && $wrong_body !~ /session epoch|q_stuck\.json/
          && $wrong_set_cookie eq '' && $wrong_crash eq ''
          && $stuck_attempts == $attempts_after_stuck
          && $sessions_after_wrong eq $sessions_before
          && $bytes_of->('q_stuck') eq $stuck_bytes,
        '(84) guard: a wrong password under the same storage refusal never reaches the write - generic 401, no epoch or record state, no cookie or session, so the named 500 reaches the correct-credential holder alone' )
      or diag( "wrong login $wrong_http, attempts $stuck_attempts against "
          . "$attempts_after_stuck, set-cookie [$wrong_set_cookie], "
          . "crash [$wrong_crash], body [" . substr( $wrong_body, 0, 200 ) . ']' );
    my ( $stuck_code, $stuck_cookie ) = login( $rt, 'q_stuck', $pass{q_stuck} );
    ok( $stuck_code == 302 && ordinary( $rt, $stuck_cookie ) == 200
          && defined $record_of->('q_stuck')->{session_epoch}
          && $sessions_snapshot->() ne $sessions_before,
        '(84) guard: storage standing again, the same account and password backfill and log in live, the session snapshot really moving - the refusal above was the write, never the record, and its no-session judgement was load-bearing' )
      or diag("stuck login then $stuck_code");

    $set_epoch->( 'q_calm', undef );
    ok( !exists $record_of->('q_calm')->{session_epoch},
        'premise: q_calm really stands with no epoch key before the guard login' );
    my ( $calm_code, $calm_cookie ) = login( $rt, 'q_calm', $pass{q_calm} );
    ok( $calm_code == 302 && ordinary( $rt, $calm_cookie ) == 200
          && defined $record_of->('q_calm')->{session_epoch},
        '(84) guard: an unraced epoch-less account still backfills and logs in live - repairable is never refused' )
      or diag("calm login $calm_code");
    chdir_to($REPO);
}

# =====================================================================
# (85) Hugo, 19 Dec 2026, medium, ruled in scope by Ryan: the
# WebSocket gate calls only 0.0.0.0 wide open, and gates only
# a wide bind, a command or an attach. Bound to one specific
# LAN address, a non-loopback peer streams a collector log
# and the all-collectors snapshot with no session at all, so
# revocation cannot cut what was never admitted by session.
# Contract: every non-loopback peer needs a valid session on
# every bind, collector streams included, the peer judged
# loopback or not per connection as recorded; loopback
# unchanged. Staged through start() on the real interface
# address, never a hand-built gate record, so the fix may
# stand in the bind judgement or the gate alike. Each
# collector log carries its own marker, so a refusal beside
# the data still reds.
# Elif's pin attack, 19 Dec 2026, closed here: admission alone
# never proves revocation, so a valid collector stream is
# held live, revoked, and must be dropped or named refused
# inside the standing bound with a run written after the
# bound never delivered, a second user's stream standing
# beside it - a refusal special-case that never binds the
# connection to its session reds there. The all-collectors
# stream carries valid-session and loopback controls, so
# refusing it for everyone reds. Every admission read drains
# the quiet window behind its settling frame, so data queued
# behind a refusal is judged, never read past. The revoked
# cookie is proven live at the LAN remote before its cut, the
# cut itself checked, and the reads take the wide cells'
# standing fifteen seconds, never six on a slow leg.
# =====================================================================
{
    my $LAN_CELLS = 15;
    my $loaded    = $Config::Config{useithreads}
      ? eval { require Developer::Dashboard::WebSocket; 1 }
      : undef;
  SKIP: {
        skip 'this perl is built without interpreter threads', $LAN_CELLS
          if !$Config::Config{useithreads};
        skip 'the WebSocket module did not load - red above', $LAN_CELLS if !$loaded;
        require Developer::Dashboard::Collector;
        chdir_to( File::Spec->tmpdir );
        my $home = Local::WebSocketProbe::make_home();
        $ENV{HOME} = $home;
        chdir_to($home);
        my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
        my $rt    = build_runtime( $home, $paths, $config );
        my $store = Developer::Dashboard::Collector->new( paths => $paths );
        my @jobs;
        my $priority = 0;
        for my $name (qw(lan573valid lan573none lan573rev lan573loop lan573live lan573control)) {
            # The indicator row is what the all-collectors
            # snapshot is built from: without it the snapshot
            # stands empty, a refusal cell's no-collector-named
            # half passes on nothing and no valid control can
            # ever name one (measured, forced peer).
            my $job = {
                name      => $name,
                command   => q{perl -e "print 1"},
                cwd       => 'home',
                interval  => 3600,
                indicator => { name => $name, icon => 'L', priority => ++$priority },
            };
            push @jobs, $job;
            $store->write_job( $name, $job );
            wfile( File::Spec->catfile( $paths->collector_dir($name), 'combined' ),
                "SECRET573-$name\n" );
        }
        $config->save_global( { %{ $config->load_global }, collectors => \@jobs } );

        # ask($port, $host, $identity, $cookie) - one admission,
        # read at the wide cells' standing bound until the frame
        # that settles it, then the quiet window behind that
        # frame drained whole: absence is judged over both, so a
        # product that queues the refusal and then the log reds.
        my $ask = sub {
            my ( $port, $host, $identity, $cookie ) = @_;
            my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake(
                $port, host => $host, $cookie ? ( cookie => $cookie ) : () );
            return ( undef, $status, [] ) if !$sock || ( $status // '' ) !~ m{\AHTTP/1\.[01] 101\b};
            Local::WebSocketProbe::ws_send_text( $sock, $identity );
            my ( $frames, $closed ) = read_frames( $sock, 15, sub {
                my $raw = join "\n", @{ $_[0] };
                return $raw =~ /Subscription refused|SECRET573-|lan573valid/;
            } );
            if ( !$closed ) {
                my ($quiet) = read_frames( $sock, 2.5 );
                push @{$frames}, @{$quiet};
            }
            close $sock;
            return ( 1, $status, $frames );
        };

        # Loopback first, on its own bind: the guards every fix
        # must keep, and they need no LAN to run.
        my $lo_port = Local::WebSocketProbe::free_port();
        Local::WebSocketProbe::set_web_config( $config,
            { host => '127.0.0.1', websocket_port => $lo_port } );
        my $lo_server  = Developer::Dashboard::WebSocket->new( paths => $paths );
        my $lo_started = eval { $lo_server->start; 1 };
        ok( $lo_started, '(85) premise: the loopback server starts' );
        my ( undef, undef, $lo_frames ) = $lo_started
          ? $ask->( $lo_port, '127.0.0.1', 'ws:collector:lan573loop', undef )
          : ( undef, undef, [] );
        ok( ( join "\n", @{$lo_frames} ) =~ /SECRET573-lan573loop/,
            '(85) guard: a loopback peer still streams a collector with no session' )
          or diag( 'frames: ' . join( ' | ', @{$lo_frames} ) );
        my ( undef, undef, $lo_all ) = $lo_started
          ? $ask->( $lo_port, '127.0.0.1', 'ws:collectors', undef )
          : ( undef, undef, [] );
        eval { $lo_server->stop } if $lo_server;
        my $lo_all_raw = join "\n", @{$lo_all};
        ok( $lo_all_raw =~ /lan573valid/ && $lo_all_raw !~ /\Q$GATE_REFUSAL\E/,
            '(85) guard: a loopback peer still streams the all-collectors snapshot naming its collectors, no session asked' )
          or diag("frames: $lo_all_raw");

        my $lan = lan_ip();
      SKIP: {
            skip 'no non-loopback interface address on this machine - the specific LAN bind cells', 12
              if !$lan;
            my $port = Local::WebSocketProbe::free_port();
            Local::WebSocketProbe::set_web_config( $config,
                { host => $lan, websocket_port => $port, ssl_subject_alt_names => [$lan] } );
            my $server  = Developer::Dashboard::WebSocket->new( paths => $paths );
            my $started = eval { $server->start; 1 };
            ok( $started, '(85) the server starts bound to one specific LAN address, never 0.0.0.0' )
              or diag( 'bind ' . $lan . ': ' . ( $@ || '' ) );
          SKIP: {
                skip 'specific LAN server did not start', 11 if !$started;
                # A command is gated on every bind today, so its
                # refusal proves the peer really presented as
                # non-loopback. No HTTP answer at all is the
                # unpresentable machine the wide cells above
                # already name; any answer makes the rest the
                # product's.
                my ( $up, $status, $probe ) =
                  $ask->( $port, $lan, 'ws:cmd:lan573probe:wsfixture.lines?lan573', undef );
                die 'DD_REQUIRE_NON_LOOPBACK=1 but the specific-address WebSocket peer gave no upgrade response'
                  if $ENV{DD_REQUIRE_NON_LOOPBACK} && ( !defined $status || $status !~ /\S/ );
                skip 'no non-loopback peer could be presented - no upgrade answer on the interface address', 11
                  if !defined $status || $status !~ /\S/;
                my $gated = $up && ( join "\n", @{$probe} ) =~ /\Q$GATE_REFUSAL\E/;
                ok( $gated,
                    'premise: the presented peer is non-loopback - a command with no session draws the named refusal on the specific bind' )
                  or diag( 'status ' . ( $status // 'none' ) . ', frames: ' . join( ' | ', @{$probe} ) );
              SKIP: {
                    skip 'the presentation premise failed - see the red above', 10 if !$gated;

                    $rt->{auth}->add_user( username => 'lan_valid', password => 'lan-valid-1234', role => 'helper' );
                    $rt->{auth}->add_user( username => 'lan_rev',   password => 'lan-rev-pass-12', role => 'helper' );
                    my ( undef, $valid_cookie ) = login( $rt, 'lan_valid', 'lan-valid-1234', $lan );
                    my ( undef, $rev_cookie )   = login( $rt, 'lan_rev',   'lan-rev-pass-12', $lan );
                    my $rev_before = $rev_cookie ne '' ? ordinary( $rt, $rev_cookie, $lan ) : 0;
                    my $rev_cut    = $rt->{auth}->revoke_sessions('lan_rev');
                    ok( $valid_cookie ne '' && ordinary( $rt, $valid_cookie, $lan ) == 200
                          && $rev_before == 200 && $rev_cut
                          && ordinary( $rt, $rev_cookie, $lan ) == 401,
                        'premise: both cookies live at the LAN remote first, the revoke itself answers true, and the cut cookie is refused on the ordinary route - never a broken login wearing a revocation' )
                      or diag( "rev before $rev_before, cut " . ( $rev_cut ? 1 : 0 )
                          . ', rev then ' . ordinary( $rt, $rev_cookie, $lan ) );

                    my ( undef, undef, $none ) = $ask->( $port, $lan, 'ws:collector:lan573none', undef );
                    my $none_raw = join "\n", @{$none};
                    ok( $none_raw =~ /\Q$GATE_REFUSAL\E/ && $none_raw !~ /SECRET573-/,
                        '(85) a non-loopback peer with no session is refused a collector log on a specific LAN bind, no log line beside or behind the refusal' )
                      or diag("frames: $none_raw");

                    my ( undef, undef, $all ) = $ask->( $port, $lan, 'ws:collectors', undef );
                    my $all_raw = join "\n", @{$all};
                    ok( $all_raw =~ /\Q$GATE_REFUSAL\E/ && $all_raw !~ /lan573valid|SECRET573-/,
                        '(85) the all-collectors snapshot likewise - refused, no collector named beside or behind it' )
                      or diag("frames: $all_raw");

                    my ( undef, undef, $bad ) = $ask->( $port, $lan, 'ws:collectors',
                        'dashboard_session=' . ( 'd573' x 16 ) );
                    my $bad_raw = join "\n", @{$bad};
                    ok( $bad_raw =~ /\Q$GATE_REFUSAL\E/ && $bad_raw !~ /lan573valid|SECRET573-/,
                        '(85) an invented session is no session on the specific bind either' )
                      or diag("frames: $bad_raw");

                    my ( undef, undef, $rev ) = $ask->( $port, $lan, 'ws:collector:lan573rev', $rev_cookie );
                    my $rev_raw = join "\n", @{$rev};
                    ok( $rev_raw =~ /\Q$GATE_REFUSAL\E/ && $rev_raw !~ /SECRET573-/,
                        '(85) a revoked session cannot stream a collector on the specific bind - revocation effective here' )
                      or diag("frames: $rev_raw");

                    my ( undef, undef, $valid ) = $ask->( $port, $lan, 'ws:collector:lan573valid', $valid_cookie );
                    my $valid_raw = join "\n", @{$valid};
                    ok( $valid_raw =~ /SECRET573-lan573valid/ && $valid_raw !~ /\Q$GATE_REFUSAL\E/,
                        '(85) guard: a valid session still streams its collector on the specific LAN bind' )
                      or diag("frames: $valid_raw");

                    my ( undef, undef, $valid_all ) = $ask->( $port, $lan, 'ws:collectors', $valid_cookie );
                    my $valid_all_raw = join "\n", @{$valid_all};
                    ok( $valid_all_raw =~ /lan573valid/ && $valid_all_raw !~ /\Q$GATE_REFUSAL\E/,
                        '(85) guard: a valid session still streams the all-collectors snapshot naming its collectors on the specific LAN bind - never refused for everyone' )
                      or diag("frames: $valid_all_raw");

                    # The live half, requirement 1 on this bind: a
                    # collector stream admitted by session, held
                    # open, then revoked. Admission refusal alone
                    # cannot pass it - only a connection really
                    # bound to its session is cut. A second user's
                    # stream stands beside it and takes a fresh
                    # run after the cut, so a sweep that drops
                    # everyone, or a producer that merely stopped,
                    # reds beside the victim.
                    $rt->{auth}->add_user( username => 'lan_live',    password => 'lan-live-12345',    role => 'helper' );
                    $rt->{auth}->add_user( username => 'lan_control', password => 'lan-control-1234', role => 'helper' );
                    my ( undef, $live_cookie )    = login( $rt, 'lan_live',    'lan-live-12345',    $lan );
                    my ( undef, $control_cookie ) = login( $rt, 'lan_control', 'lan-control-1234', $lan );
                    my $open_stream = sub {
                        my ( $identity, $cookie, $marker ) = @_;
                        my ( $sock, $answer ) = Local::WebSocketProbe::ws_handshake(
                            $port, host => $lan, cookie => $cookie );
                        return ( undef, [] )
                          if !$sock || ( $answer // '' ) !~ m{\AHTTP/1\.[01] 101\b};
                        Local::WebSocketProbe::ws_send_text( $sock, $identity );
                        my ($frames) = read_frames( $sock, 15, sub {
                            ( join "\n", @{ $_[0] } ) =~ /\Q$marker\E|Subscription refused/;
                        } );
                        return ( $sock, $frames );
                    };
                    my ( $victim, $victim_first ) =
                      $open_stream->( 'ws:collector:lan573live', $live_cookie, 'SECRET573-lan573live' );
                    my ( $control, $control_first ) =
                      $open_stream->( 'ws:collector:lan573control', $control_cookie, 'SECRET573-lan573control' );
                    ok( $victim && $control
                          && $live_cookie ne '' && ordinary( $rt, $live_cookie, $lan ) == 200
                          && $control_cookie ne '' && ordinary( $rt, $control_cookie, $lan ) == 200
                          && ( join "\n", @{$victim_first} ) =~ /SECRET573-lan573live/
                          && ( join "\n", @{$control_first} ) =~ /SECRET573-lan573control/,
                        'premise: two valid collector streams really flowing on the specific bind, the victim and the control, both sessions live at the LAN remote' )
                      or diag( 'victim: ' . join( ' | ', @{$victim_first} )
                          . ' control: ' . join( ' | ', @{$control_first} ) );

                    my $live_cut = $rt->{auth}->revoke_sessions('lan_live');
                    my ( $bound_frames, $bound_closed ) =
                      $victim ? read_frames( $victim, $WS_BOUND ) : ( [], 0 );
                    my @bound_envelopes = envelopes_of( @{$bound_frames} );
                    my ($named_at) = grep {
                        ( $bound_envelopes[$_]{kind} // '' ) eq 'refusal'
                          && ( $bound_envelopes[$_]{refusal_kind} // '' ) eq 'session_revoked'
                          && ( $bound_envelopes[$_]{payload} // '' ) eq $REVOKED_TEXT
                          && ( $bound_envelopes[$_]{identity} // '' ) eq 'ws:collector:lan573live'
                    } 0 .. $#bound_envelopes;
                    my @data_after_named = defined $named_at
                      ? grep {
                            defined $_->{payload} && !ref $_->{payload}
                              && $_->{payload} =~ /SECRET573-|AFTER573-/
                        } @bound_envelopes[ $named_at + 1 .. $#bound_envelopes ]
                      : ();
                    # A fresh run only after the bound: data inside
                    # the bound is the sweep's lawful window, data
                    # behind it is a stream revocation never cut.
                    # The new content differs in size as well as
                    # words, so no stat signature can call it the
                    # run already delivered.
                    wfile( File::Spec->catfile( $paths->collector_dir('lan573live'), 'combined' ),
                        "AFTER573-lan573live-post-revocation-run\n" );
                    my ($late_frames) = $victim ? read_frames( $victim, 5 ) : ([]);
                    my $late_raw = join "\n", @{$late_frames};
                    close $victim if $victim;
                    ok( $live_cut && ( $bound_closed || defined $named_at )
                          && !@data_after_named && $late_raw !~ /AFTER573-/,
                        "(85) a live collector stream on the specific LAN bind is dropped, or named session_revoked under its held identity, within $WS_BOUND seconds of revocation - and a run written after the bound never reaches it" )
                      or diag( 'cut ' . ( $live_cut ? 1 : 0 )
                          . ', closed ' . ( $bound_closed ? 1 : 0 )
                          . ', named ' . ( defined $named_at ? $named_at : 'never' )
                          . ', bound frames: ' . join( ' | ', @{$bound_frames} )
                          . " late: $late_raw" );

                    wfile( File::Spec->catfile( $paths->collector_dir('lan573control'), 'combined' ),
                        "AFTER573-lan573control-standing-run\n" );
                    my ($control_more) = $control
                      ? read_frames( $control, 15, sub {
                            ( join "\n", @{ $_[0] } ) =~ /AFTER573-lan573control|Subscription refused|Session revoked/;
                        } )
                      : ([]);
                    close $control if $control;
                    my $control_raw = join "\n", @{$control_more};
                    ok( $control_raw =~ /AFTER573-lan573control-standing-run/
                          && $control_raw !~ /\Q$REVOKED_TEXT\E/
                          && ordinary( $rt, $control_cookie, $lan ) == 200,
                        '(85) guard: the control stream stands through the revocation and takes its fresh run - the cut is the victim session, never the bind, the producer or everyone' )
                      or diag("control frames: $control_raw");
                }
            }
            eval { $server->stop } if $server;
        }
        chdir_to($REPO);
    }
}

# =====================================================================
# (86) Hostile pin gap 1, 19 Dec 2026: storage refusal or lock
# death beside an incident. A refused backfill write must not
# skip the final whole-record judgement: an account removed or
# rotated inside the write, or removed in the derivation when
# the lock dies before any stale re-read, authenticates nobody.
# Mutation-proven gap: skipping the final judgement for an
# invalid epoch reds these cells while (84) stays green. The
# unraced lock-death guard keeps the named 500 seat.
# (87) Hostile pin gap 2: the mapped-IP table. IPv4-mapped
# loopback is loopback in every spelling; mapped LAN, compatible
# and NAT64 forms, zone ids, leading zeros and junk fail closed;
# trust tier elevates nothing and rebinding stays held.
# =====================================================================
{
    my $home = tempdir( CLEANUP => 1 );
    my $rt   = build_runtime($home);
    my @names = qw(g_wgone g_wrot g_lock g_lockcalm);
    $rt->{auth}->add_user( username => $_, password => "$_-pass-12345", role => 'helper' ) for @names;
    my $file_of = sub { File::Spec->catfile( $rt->{paths}->users_root, "$_[0].json" ) };
    my $record_of = sub {
        open my $fh, '<:raw', $file_of->( $_[0] ) or die "read $_[0]: $!";
        my $r = $JSON->decode( do { local $/; scalar <$fh> } ); close $fh; $r;
    };
    for my $n (@names) { my $r=$record_of->($n); delete $r->{session_epoch}; wfile($file_of->($n),$JSON->encode($r)); }
    ok( ( grep { !exists $record_of->($_)->{session_epoch} } @names ) == 4,
        'premise: four epoch-less accounts standing' );
    my $verify = sub { my $n=shift; my $u; my $lived=eval { $u=$rt->{auth}->verify_user(username=>$n,password=>"$n-pass-12345"); 1 }; [ $u, $lived?'':($@||'died') ] };
    my $refusing = sub {
        my ( $name, $incident ) = @_; my $attempts=0; my $answer;
        my $real = \&Developer::Dashboard::PathRegistry::atomic_write_secure;
        { no warnings 'redefine';
          local *Developer::Dashboard::PathRegistry::atomic_write_secure = sub {
            my ($self,$tmp,$dest,@rest)=@_;
            if ( defined $dest && $dest =~ m{[/\\]\Q$name\E\.json\z} ) { $attempts++; $incident->(); die "storage refused $name\n"; }
            return $real->($self,$tmp,$dest,@rest); };
          local $SIG{__WARN__}=sub{};
          $answer = $verify->($name); }
        return ( $answer, $attempts );
    };
    my ( $wg, $wg_n ) = $refusing->( 'g_wgone', sub { CORE::unlink($file_of->('g_wgone')) or die $! } );
    ok( $wg_n==1 && !lstat($file_of->('g_wgone')) && !$wg->[0] && $wg->[1] eq '',
        '(86) write refusal plus removal inside the write: no user, no crash, write really attempted' )
      or diag("attempts $wg_n crash [$wg->[1]] user ".($wg->[0]?'yes':'none'));
    my ( $wr, $wr_n ) = $refusing->( 'g_wrot', sub { my $r=$record_of->('g_wrot'); $r->{password_hash}='0'x64; $r->{session_epoch}='e'x32; wfile($file_of->('g_wrot'),$JSON->encode($r)); } );
    ok( $wr_n==1 && $record_of->('g_wrot')->{session_epoch} eq 'e'x32 && !$wr->[0] && $wr->[1] eq '',
        '(86) write refusal plus rotation inside the write: no user, rotated record standing' );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Auth::_account_lock = sub { die "lock refused\n" };
        local $SIG{__WARN__}=sub{};
        my $real = \&Developer::Dashboard::Auth::_pbkdf2_hmac_sha256_hex; my $fired=0; my $answer;
        { local *Developer::Dashboard::Auth::_pbkdf2_hmac_sha256_hex = sub { my $d=$real->(@_); if(!$fired++){ CORE::unlink($file_of->('g_lock')) or die $! } $d };
          $answer = $verify->('g_lock'); }
        ok( $fired && !lstat($file_of->('g_lock')) && !$answer->[0] && $answer->[1] eq '',
            '(86) lock death plus raced removal: final judgement gives no user' );
        my $calm = $verify->('g_lockcalm');
        ok( $calm->[0] && !defined $calm->[0]{session_epoch} && $calm->[1] eq '',
            '(86) guard: lock death unraced keeps the epoch-less record for the named 500 seat' );
    }
    my %ip = ( '127.0.0.1'=>1,'127.255.0.9'=>1,'127.0.0.999'=>0,'0127.0.0.1'=>0,'127.000.0.1'=>0,
        '0.0.0.0'=>0,'192.168.1.5'=>0,'::1'=>1,'0:0:0:0:0:0:0:1'=>1,'::'=>0,
        '::ffff:127.0.0.1'=>1,'::FFFF:7f00:0001'=>1,'::ffff:192.168.1.5'=>0,'::ffff:127.0.0.999'=>0,
        '::127.0.0.1'=>0,'fe80::1'=>0,'::1%lo'=>0,'localhost'=>0,''=>0,' 127.0.0.1 '=>1,
        '::ffff:0:127.0.0.1'=>0,'64:ff9b::127.0.0.1'=>0 );
    my @wrong = grep { ($rt->{auth}->ip_is_loopback($_)?1:0) != $ip{$_} } sort keys %ip;
    ok( !@wrong && !$rt->{auth}->ip_is_loopback(undef),
        '(87) mapped-IP table whole: mapped loopback loopback, mapped LAN and every lookalike fail closed, undef not loopback' )
      or diag('wrong: '.join(', ',@wrong));
    ok( $rt->{auth}->trust_tier(remote_addr=>'::ffff:192.168.1.5',host=>'127.0.0.1') eq 'helper'
          && $rt->{auth}->trust_tier(remote_addr=>'::ffff:127.0.0.1',host=>'evil.example') eq 'helper',
        '(87) mapped LAN with loopback Host elevates nothing, mapped loopback with foreign Host stays helper - rebinding held' );
    chdir_to($REPO);
}

{
    # A home login issued after joint rotation must not be accepted by a
    # project context whose separate account copy happened to share the
    # same epoch. The account layers each need an independent revocation
    # generation.
    my $home = tempdir( CLEANUP => 1 );
    my $home_rt = build_runtime($home);
    $home_rt->{auth}->add_user(
        username => 'copy_epoch', password => 'copy-epoch-old-123', role => 'helper' );

    my $project = File::Spec->catdir( $home, 'copy-epoch-project' );
    make_path( File::Spec->catdir( $project, '.developer-dashboard' ) );
    $ENV{HOME} = $home;
    chdir_to($project);
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home, cwd => $project );
    my $project_rt = build_runtime( $home, $paths );
    chdir_to($project);
    my @user_roots = $paths->users_roots;
    my $home_record = $home_rt->{auth}->get_user('copy_epoch');
    my $project_file = File::Spec->catfile( $user_roots[0], 'copy_epoch.json' );
    wfile( $project_file, $JSON->encode($home_record) );
    ok( @user_roots == 2 && -f $project_file,
        'premise: the same helper stands in both project and home account layers' );

    my $rotated_record = $project_rt->{auth}->add_user(
        username => 'copy_epoch', password => 'copy-epoch-new-456', role => 'helper' );
    my $project_epoch = $project_rt->{auth}->get_user('copy_epoch')->{session_epoch};
    chdir_to($home);
    my $home_epoch = $home_rt->{auth}->get_user('copy_epoch')->{session_epoch};
    isnt( $project_epoch, $home_epoch,
        '(82) a rotation gives each standing account copy an independent session epoch' );
    is( $rotated_record->{session_epoch}, $project_epoch,
        '(82) rotation returns the effective project copy record and its persisted epoch' );

    my ( $login_code, $home_cookie ) = login( $home_rt, 'copy_epoch', 'copy-epoch-new-456' );
    is( $login_code, 302, 'premise: the rotated home account accepts the new password' );
    is( ordinary( $home_rt, $home_cookie ), 200,
        'premise: the home-issued session stands against its own account copy' );
    is( $home_rt->{auth}->revoke_sessions('copy_epoch'), 1,
        'premise: the home account copy accepts its own home-only revoke' );
    is( ordinary( $home_rt, $home_cookie ), 401,
        '(82) the home-only revoke cuts its home-issued session' );
    chdir_to($project);
    is( ordinary( $project_rt, $home_cookie ), 401,
        '(82) the home-revoked session cannot cross-authorize against the project copy' );
    chdir_to($REPO);
}

{
    # Revocation and removal must reject a username that only becomes a
    # different account after filename sanitisation.
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user(
        username => 'alex_example', password => 'alex-example-pass-123', role => 'helper' );
    my ( undef, $cookie, $session_id ) = login( $rt, 'alex_example', 'alex-example-pass-123' );

    my ( $revoke_out, $revoke_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', 'alex@example' );
    ok( $revoke_exit != 0 && $revoke_out =~ /unsupported|invalid|username/i
          && ordinary( $rt, $cookie ) == 200,
        '(88) an invalid revoke target is rejected before it can alias another helper name' )
      or diag("exit $revoke_exit, output: $revoke_out");

    my ( $remove_out, $remove_exit ) = run_d2_cmd( 'auth', 'remove-user', 'alex@example' );
    ok( $remove_exit != 0 && $remove_out =~ /unsupported|invalid|username/i
          && ordinary( $rt, $cookie ) == 200,
        '(88) an invalid removal target is rejected before it can alias another helper name' )
      or diag("exit $remove_exit, output: $remove_out");

    $rt->{auth}->add_user(
        username => '--all', password => 'all-literal-pass-123', role => 'helper' );
    $rt->{auth}->add_user(
        username => 'all_guard', password => 'all-guard-pass-123', role => 'helper' );
    my ( undef, $all_cookie, $all_session_id ) = login( $rt, '--all', 'all-literal-pass-123' );
    my ( undef, $guard_cookie ) = login( $rt, 'all_guard', 'all-guard-pass-123' );
    my ( $literal_out, $literal_exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--', '--all' );
    ok( $literal_exit == 0 && $literal_out =~ /"revoked_sessions"\s*:\s*"--all"/
          && ordinary( $rt, $all_cookie ) == 401 && ordinary( $rt, $guard_cookie ) == 200
          && index( $literal_out, $all_session_id ) < 0,
        '(89) the literal --all account can be revoked alone with -- and no bearer id is printed' )
      or diag("exit $literal_exit, output: $literal_out");
    chdir_to($REPO);
}

{
    # A final account-file symlink is an account directory entry in its own
    # right. Deduplicate symlinked parent directories, but never collapse the
    # project entry into its home target: removal must unlink both names so
    # the original account and its issued session cannot survive unnoticed.
    my $home = tempdir( CLEANUP => 1 );
    my $home_rt = build_runtime($home);
    $home_rt->{auth}->add_user(
        username => 'final_link573', password => 'final-link-pass-123', role => 'helper' );
    my $project = File::Spec->catdir( $home, 'proj573-final-link' );
    make_path( File::Spec->catdir( $project, '.developer-dashboard' ),
        File::Spec->catdir( $project, '.git' ) );
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home, cwd => $project );
    my $rt = build_runtime( $home, $paths );
    chdir_to($project);
    my @roots = $paths->users_roots;
    my ($project_root) = grep { index( $_, 'proj573-final-link' ) >= 0 } @roots;
    my ($home_root) = grep { index( $_, 'proj573-final-link' ) < 0 } @roots;
    my $home_file = defined $home_root
      ? File::Spec->catfile( $home_root, 'final_link573.json' ) : '';
    my $project_file = defined $project_root
      ? File::Spec->catfile( $project_root, 'final_link573.json' ) : '';
    SKIP: {
        die "The final account-file test did not discover both account layers\n"
          if !defined $project_root || !defined $home_root || !-f $home_file;
        make_path($project_root);
        my $linked = eval { symlink $home_file, $project_file } && -l $project_file;
        skip 'final account-file symlink could not be staged', 2 if !$linked;
        my @candidates = $rt->{auth}->_user_file_candidates('final_link573');
        is( scalar @candidates, 2,
            '(105) a final account symlink remains a distinct entry from its home target' )
          or diag( 'account candidates: ' . join q{, }, @candidates );
        my ( undef, $cookie ) = login( $rt, 'final_link573', 'final-link-pass-123' );
        my $removed = eval { $rt->{auth}->remove_user('final_link573'); 1 };
        ok( $removed && !-e $project_file && !-l $project_file && !-e $home_file
              && ordinary( $rt, $cookie ) == 401,
            '(105) removal unlinks both account entries and the linked name cannot leave its session alive' )
          or diag( 'remove completed: ' . ( $removed ? 1 : 0 ) . ', error: ' . ( $@ || '' )
              . ', project entry: ' . ( -l $project_file ? 'symlink' : -e $project_file ? 'file' : 'absent' )
              . ', home entry: ' . ( -e $home_file ? 'present' : 'absent' ) );
    }
    chdir_to($REPO);
}

{
    # A session listing must fail loudly when an account needed to judge a
    # readable session cannot be decoded, rather than silently omitting it.
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user(
        username => 'ls_corrupt', password => 'ls-corrupt-pass-123', role => 'helper' );
    my ( undef, $cookie, $session_id ) = login( $rt, 'ls_corrupt', 'ls-corrupt-pass-123' );
    my $account_file = File::Spec->catfile( $rt->{paths}->users_root, 'ls_corrupt.json' );
    open my $account_fh, '<:raw', $account_file or die "Unable to read $account_file: $!";
    my $account_text = do { local $/; scalar <$account_fh> };
    close $account_fh or die "Unable to close $account_file: $!";
    wfile( $account_file, '{ corrupt account record' );
    my ( $out, $exit ) = run_d2_cmd( 'auth', 'list-sessions' );
    ok( $exit != 0 && $out =~ /ls_corrupt/ && index( $out, $session_id ) < 0,
        '(90) list-sessions reports an unreadable governing account without printing a bearer id' )
      or diag("exit $exit, output: $out");
    wfile( $account_file, $account_text );
    is( ordinary( $rt, $cookie ), 200,
        'guard: restoring the account makes the original session stand again' );
    chdir_to($REPO);
}

{
    # A malformed, oversized login name is absent just like every other
    # unsupported name; it must not turn an ordinary refusal into a storage
    # error from a too-long filename component.
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user(
        username => 'oversize_guard', password => 'oversize-guard-pass-123', role => 'helper' );
    my $user;
    my $completed = eval {
        $user = $rt->{auth}->verify_user(
            username => ( 'x' x 300 ),
            password => 'unknown-user-pass-123',
        );
        1;
    };
    ok( $completed && !defined $user,
        '(91) an oversized login name follows the absent-user refusal path without a filesystem error' )
      or diag( 'verification completed: ' . ( $completed ? 1 : 0 ) . ', error: ' . ( $@ || '' ) );
    chdir_to($REPO);
}

{
    # A session ID that disappears from the nearer root before it is
    # judged must not mask the deeper copy that becomes effective.
    my $home = tempdir( CLEANUP => 1 );
    my $home_rt = build_runtime($home);
    $home_rt->{auth}->add_user(
        username => 'list_race', password => 'list-race-pass-123', role => 'helper' );
    my ( undef, undef, $session_id ) = login( $home_rt, 'list_race', 'list-race-pass-123' );
    my $project = File::Spec->catdir( $home, 'proj573-list-race' );
    make_path( File::Spec->catdir( $project, '.developer-dashboard' ) );
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home, cwd => $project );
    my $rt = build_runtime( $home, $paths );
    chdir_to($project);
    my @roots = $paths->sessions_roots;
    ok( @roots == 2,
        'premise: the project and home session roots both stand for the listing race' )
      or diag( 'session roots: ' . join q{, }, @roots );
    if ( @roots == 2 ) {
        my ($source_root) = grep { -f File::Spec->catfile( $_, "$session_id.json" ) } @roots;
        die "Unable to find the home session record for the listing race\n" if !defined $source_root;
        my $source = File::Spec->catfile( $source_root, "$session_id.json" );
        my $near = File::Spec->catfile( $roots[0], "$session_id.json" );
        my $far = File::Spec->catfile( $roots[1], "$session_id.json" );
        open my $source_fh, '<:raw', $source or die "Unable to read $source: $!";
        my $record = do { local $/; scalar <$source_fh> };
        close $source_fh or die "Unable to close $source: $!";
        wfile( $near, $record );
        wfile( $far, $record );
        my $original = \&Developer::Dashboard::SessionStore::_path_judgement;
        my $removed = 0;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::SessionStore::_path_judgement = sub {
                my ($path) = @_;
                if ( !$removed && $path eq $near ) {
                    $removed = 1;
                    CORE::unlink($near) or die "Unable to stage the listing race: $!";
                }
                return $original->(@_);
            };
            my @listed = $rt->{sessions}->list_records;
            ok( $removed && scalar(grep { ($_->{session_id} // '') eq $session_id } @listed) == 1,
                '(92) a disappearing nearer session does not mask the deeper copy that stands at listing time' )
              or diag( 'nearer entry removed: ' . ( $removed ? 1 : 0 )
                  . ', listed session IDs: ' . join q{, }, map { $_->{session_id} // '' } @listed );
        }
        CORE::unlink($far);
    }
    chdir_to($REPO);
}

{
    # A config overlay reached through a symlinked parent can be a second
    # spelling of the home config root. Account candidates must collapse
    # that alias while keeping the distinct project account entry.
    my $home = tempdir( CLEANUP => 1 );
    my $home_rt = build_runtime($home);
    $home_rt->{auth}->add_user(
        username => 'alias_copy', password => 'alias-copy-pass-123', role => 'helper' );
    my $project = File::Spec->catdir( $home, 'proj573-alias-copy' );
    make_path( File::Spec->catdir( $project, '.developer-dashboard' ) );
    my $alias = File::Spec->catdir( dirname($home), basename($home) . '-alias' );
    my $linked = eval { symlink $home, $alias } ? 1 : 0;
  SKIP: {
        skip 'directory symlinks are unavailable', 1 if !$linked;
        local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY} =
          File::Spec->catdir( $alias, '.developer-dashboard', 'config' );
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home, cwd => $project );
        my $rt = build_runtime( $home, $paths );
        chdir_to($project);
        my @roots = $paths->users_roots;
        my @candidates = $rt->{auth}->_user_file_candidates('alias_copy');
        my ($project_root) = grep { index( $_, 'proj573-alias-copy' ) >= 0 } @roots;
        if ( defined $project_root ) {
            my $record = $home_rt->{auth}->get_user('alias_copy');
            wfile( File::Spec->catfile( $project_root, 'alias_copy.json' ), $JSON->encode($record) );
            @candidates = $rt->{auth}->_user_file_candidates('alias_copy');
        }
        ok( @roots == 3 && defined $project_root && @candidates == 2,
            '(95) directory-entry identity removes the config-overlay alias but preserves project and home account copies' )
          or diag( 'root count: ' . scalar(@roots) . ', candidate count: ' . scalar(@candidates) );

        # A project-issued session can be refused while the aliased home
        # account governs lookup, then become live again if that governing
        # account is removed before a project unlink refusal. The first
        # spelling of the aliased home entry must remain in lookup order so
        # deepest-first removal attempts the distinct project entry first.
        my $project_file = File::Spec->catfile( $project_root, 'alias_copy.json' );
        my $project_record = $home_rt->{auth}->get_user('alias_copy');
        $project_record->{session_epoch} = 'a' x 64;
        wfile( $project_file, $JSON->encode($project_record) );
        my $project_epoch_cookie;
        {
            local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
            my $project_paths = Developer::Dashboard::PathRegistry->new( home => $home, cwd => $project );
            my $project_rt = build_runtime( $home, $project_paths );
            chdir_to($project);
            my ( $project_login, $project_cookie ) = login(
                $project_rt, 'alias_copy', 'alias-copy-pass-123' );
            $project_epoch_cookie = $project_cookie;
            ok( $project_login == 302 && ordinary( $project_rt, $project_epoch_cookie ) == 200,
                'premise: the project-epoch session stands before the home overlay takes precedence' );
        }
        chdir_to($project);
        my $effective_before = $rt->{auth}->get_user('alias_copy')->{session_epoch};
        ok( $effective_before ne $project_record->{session_epoch}
              && ordinary( $rt, $project_epoch_cookie ) == 401,
            'premise: the aliased home copy governs lookup and refuses the project-epoch session' );
        local $FAIL_UNLINK_573{$project_file} = 1;
        my $remove_ok = eval { $rt->{auth}->remove_user('alias_copy'); 1 };
        my $remove_error = $@ || '';
        ok( !$remove_ok && $remove_error =~ /alias_copy|Unable/i
              && -f $project_file
              && $rt->{auth}->get_user('alias_copy')->{session_epoch} eq $effective_before
              && ordinary( $rt, $project_epoch_cookie ) == 401,
            '(95) a refused project unlink preserves the aliased effective account and cannot restore its older session' )
          or diag( 'remove completed: ' . ( $remove_ok ? 1 : 0 ) . ', error: ' . $remove_error
              . ', project file stands: ' . ( -f $project_file ? 1 : 0 ) );
        CORE::unlink($alias) or die "Unable to remove test alias $alias: $!";
        ok( !-l $alias, '(96) the config-overlay alias symlink is removed after the alias-path check' );
        chdir_to($REPO);
    }
    chdir_to($REPO);
}

{
    # The absent-user path is also used by a session listing. A sweep fault
    # must never print a full session ID, even with no deeper copy present.
  SKIP: {
        skip 'no fifo can be staged on Windows', 1 if $^O eq 'MSWin32';
        my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
        $rt->{auth}->add_user(
            username => 'sweep_redact', password => 'sweep-redact-pass-123', role => 'helper' );
        my ( undef, undef, $session_id ) = login( $rt, 'sweep_redact', 'sweep-redact-pass-123' );
        my $file = File::Spec->catfile( $rt->{paths}->sessions_root, "$session_id.json" );
        open my $session_fh, '<:raw', $file or die "Unable to read $file: $!";
        my $session_record = do { local $/; scalar <$session_fh> };
        close $session_fh or die "Unable to close $file: $!";
        CORE::unlink($file) or die "Unable to stage a fifo over the session: $!";
        POSIX::mkfifo( $file, 0600 ) or die "Unable to stage a fifo over the session: $!";
        my @faults;
        my $swept = eval { $rt->{sessions}->sweep_expired( faults => \@faults ); 1 };
        ok( $swept && @faults && !( grep { /\Q$session_id\E/ } @faults ),
            '(93) a session sweep never exposes the complete bearer ID in an unjudgeable-record fault' )
          or diag( 'sweep completed: ' . ( $swept ? 1 : 0 )
              . ', fault count: ' . scalar(@faults) );
        CORE::unlink($file) or die "Unable to remove the staged fifo: $!";
        wfile( $file, $session_record );
    }
    chdir_to($REPO);
}

{
    # Collector timeout sentinels belong to CollectorRunner. Housekeeper
    # must propagate one rather than certify it as an ordinary stage fault.
    require Developer::Dashboard::Housekeeper;
    my $home = tempdir( CLEANUP => 1 );
    my $rt = build_runtime($home);
    my $housekeeper = Developer::Dashboard::Housekeeper->new( paths => $rt->{paths} );
    my $completed;
    my $error;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Housekeeper::_cleanup_state_roots = sub {
            die "__COLLECTOR_TIMEOUT__\n";
        };
        $completed = eval { $housekeeper->run; 1 };
        $error = $@;
    }
    ok( !$completed && $error =~ /\A__COLLECTOR_TIMEOUT__\s*\z/,
        '(94) Housekeeper propagates the collector timeout sentinel to its runner' )
      or diag( 'completed: ' . ( $completed ? 1 : 0 ) . ', error: ' . ( $error || '' ) );
    chdir_to($REPO);
}

{
    # The built-in housekeeper collector must preserve Housekeeper's failure
    # result as a nonzero collector exit so CollectorRunner records failure.
    require Developer::Dashboard::Config;
    require Developer::Dashboard::Housekeeper;
    my $jobs = Developer::Dashboard::Config::_builtin_collectors();
    my $result;
    my $error;
    my ( $stdout, $stderr ) = capture {
        no warnings qw(redefine once);
        local *Developer::Dashboard::Housekeeper::run = sub {
            return { ok => 0, faults => [ { kind => 'collector-logs', fault => 'invalid rotation' } ] };
        };
        $result = eval $jobs->[0]{code};
        $error = $@;
    };
    ok( !$error && defined $result && $result != 0 && $stdout =~ /"ok"\s*:\s*(?:0|false)/i,
        '(96) the built-in housekeeper collector returns nonzero when its report is not ok' )
      or diag( 'result: ' . ( defined $result ? $result : 'undef' ) . ', error: ' . ( $error || '' )
          . ', stderr: ' . ( $stderr || '' ) );
    chdir_to($REPO);
}

{
    # Reserved action words remain valid usernames when the operator marks
    # the next argument literal with --.
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{auth}->add_user( username => 'help', password => 'help-literal-pass-123', role => 'helper' );
    $rt->{auth}->add_user( username => 'help_guard', password => 'help-guard-pass-123', role => 'helper' );
    my ( undef, $help_cookie ) = login( $rt, 'help', 'help-literal-pass-123' );
    my ( undef, $guard_cookie ) = login( $rt, 'help_guard', 'help-guard-pass-123' );
    my ( $out, $exit ) = run_d2_cmd( 'auth', 'revoke-sessions', '--', 'help' );
    ok( $exit == 0 && $out =~ /"revoked_sessions"\s*:\s*"help"/
          && ordinary( $rt, $help_cookie ) == 401 && ordinary( $rt, $guard_cookie ) == 200,
        '(97) the literal help account can be revoked through the -- target form without help interception' )
      or diag("exit $exit, output: $out");
    chdir_to($REPO);
}

{
    # The Issue 573 branch added a job to the existing Issue 725 workflow.
    # Its condition must preserve all original push/manual triggers and both
    # existing branch spellings for pull requests. Workflow files are not
    # shipped in the release archive, so these five checkout-only pins skip
    # there while the session tests remain part of the distribution.
    my $workflow_path = File::Spec->catfile( $REPO, '.github', 'workflows', 'issue-725-platform-proof.yml' );
    SKIP: {
        skip 'workflow files are excluded from release archives', 5 if !-f $workflow_path;
        open my $workflow_fh, '<:raw', $workflow_path or die "Unable to read $workflow_path: $!";
        my $workflow = do { local $/; scalar <$workflow_fh> };
        close $workflow_fh or die "Unable to close $workflow_path: $!";
        my ($job) = $workflow =~ /^  issue-725:\n(.*?)(?=^  issue-573-nonloopback:)/ms;
        ok( defined $job
              && $job =~ /github\.event_name\s*==\s*'workflow_dispatch'/
              && $job =~ /github\.event_name\s*==\s*'push'/
              && $job =~ /github\.ref_name/
              && $job =~ /test\/issue725-corrupt-bookmark/
              && $job =~ /codex\/issue-725/
              && $job =~ /github\.event_name\s*==\s*'pull_request'/
              && $job =~ /github\.head_ref/
              && $job =~ /issue-725/,
            '(98) the Issue 725 matrix retains manual, configured push, and both pull-request branch triggers' )
          or diag( 'Issue 725 job condition does not preserve its configured branch and event triggers' );
        my ($proof_job) = $workflow =~ /^  issue-573-nonloopback:\n(.*)\z/ms;
        ok( defined $proof_job
              && $proof_job =~ /perl Makefile\.PL/
              && $proof_job =~ /make -j 10/,
            '(99) the non-loopback workflow builds the native XS bundle before starting the ticket proof' )
          or diag( 'Issue 573 workflow does not build its native XS bundle before the proof' );
        ok( defined $proof_job
              && $proof_job =~ /prove -b -j 10 -lv t\/1180-issue573-session-revocation\.t/,
            '(99) the ticket workflow runs t/1180 through the built blib tree' )
          or diag( 'Issue 573 workflow does not run t/1180 from the built blib tree' );
        ok( defined $proof_job
              && $proof_job =~ /test -f "\$OPENSSL_PREFIX\/lib64\/libssl\.so\.3"/
              && $proof_job =~ /test -f "\$OPENSSL_PREFIX\/lib64\/libcrypto\.so\.3"/
              && $proof_job =~ /LD_LIBRARY_PATH=\$OPENSSL_PREFIX\/lib64/,
            '(100) the ticket proof pairs hosted Perl with its bundled OpenSSL libraries' )
          or diag( 'Issue 573 workflow does not select and verify the OpenSSL libraries bundled with hosted Perl' );
        my $ssl_probe = index( $proof_job // '', 'perl -MNet::SSLeay -MIO::Socket::SSL' );
        my $proof_run = index( $proof_job // '', 'prove -b -j 10 -lv t/1180-issue573-session-revocation.t' );
        ok( defined $proof_job && $ssl_probe >= 0 && $proof_run > $ssl_probe,
            '(101) the ticket workflow loads both Perl SSL modules before the non-loopback proof' )
          or diag( 'Issue 573 workflow does not smoke-load the SSL modules before running t/1180' );
    }
    chdir_to($REPO);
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
fails closed on both routes. Final account-file symlinks remain distinct
from their target entries, so removal deletes the project link and the
home account instead of leaving the original account and its sessions
active. Every cut is also proven over several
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
is the contract. The hostile read of that fix is pinned too: an
unjudgeable layer bricks no unrelated command, d2 encode answering
as it did when healthy while auth beside it still fails closed; an
unjudgeable .git and a dangling layer, account or session name are
never read as absent, a revoke beside a dangling account loud or
the cookie dead once the target reappears; rotation is in place
only, never a shadow, so a home-only removal afterwards reaches
everything while a new account still lands in the write root, the
earlier shadow premises amended and named in the header; every auth
action refuses an extra argument loudly; and a session deletion
whose deeper unlink is refused is loud or leaves the cookie dead,
never the effective copy unlinked first. The hostile read of that
fix in turn is pinned beside it: a dangling intermediate is not an
absent record, the record under a dangling users or sessions
directory being ENOENT to stat and lstat alike, so login never falls
through to the deeper old password, a revoke beside one is loud and
never exit 0, and the deeper session copy is never served, a fix in
one classifier alone redding by name; the housekeeper expiry sweep
resurrects nothing, an expired governing copy over a live deeper one
staying dead through routine cleanup with a sole expired session
collected beside it as the witness the sweep really ran; and an
unjudgeable or dangling home bricks no unrelated command, d2 encode
answering as it did when healthy while auth beside the same home
still fails closed and loud. The hostile read of that fix in turn is
pinned beside it: a non-core built-in, d2 jq over stdin, still runs
beside an unjudgeable home rather than being answered as an unknown
command, encode having been the one core seat that could not show
the fault; no project cli shadow wins while the home cannot be
judged, healthy built-in precedence proven in the premise with a
real executable shadow; the housekeeper loses no report beside an
unjudgeable layer, the report standing and naming the removal and
the fault or the run failing loud before it touches anything, never
cleaned and lost, every tree inside a throwaway temp directory; and
a regular-file home, judged perfectly well and usable as no layer,
bricks no unrelated command either, auth beside it still loud. The
next hostile read is pinned likewise: an aged state root of a layer
storage cannot judge is held with its sessions standing, never
removed as stale, a truly absent aged root collected in the same
run as the witness; and a canonical built-in is terminal on a
healthy home too, a managed helper stripped of its executable bit
running or dying loud, never a project shadow and never an unknown
command, a custom command of no built-in name still running; and an aged
state root with absent, corrupt or rootless metadata is held whole
and named in the report, never deleted unconditionally, a truly
absent control collected beside it; and an aged root recording no
absolute runtime root - a bare name, blank space, a number or a
relative path, none of which the writer can have written - is held
and named likewise, never deleted against whatever directory the
collector happens to stand in; and the seats the next hostile read
found around those: a Windows root-relative recorded root, drive-less
and judged by spelling alone in the premise, held and named rather
than deleted against the collector drive; a fifo at the staged core
hanging no command, auth answering inside a stated bound, running or
loud; no housekeeper stage losing the report, a refused temp removal
after a real state removal leaving both named at ok false; and no
extension sibling running as the built-in, the exact helper path only,
a custom .pl still running by its bare name; no user-owned unmarked
core answering as the built-in, the shipped core running or the
command loud naming the core, the operator file untouched; and no
corrupt config losing the whole housekeeper run, the cleanup that
needs no config standing named at ok false with the fault named.
The same corrupt config at the real housekeeper command, whose core
loads config at startup; no unmarked executable helper answering as
the built-in beside the managed core; and no fifo session record
hanging the housekeeper, the report bounded, ok false and naming it;
serve spawning no unmarked staged core, the command builder judged
in process; no housekeeper report printing a live session id where
a fifo shadows a deeper copy; invalid rotation losing no whole run
at the real CLI; a refused session unlink never ok true; an inherited
RUNNING_HELPER spawning no unmarked core at the SSL and menu builders;
an invalid rotation value losing no whole run; and a corrupt regular
session record never ok true. The CodeRabbit majors on PR 581 are
pinned likewise: a home lock that cannot be created bricking no
project-only rotation or removal, layered copies never silently
half done beside it; a symlinked config overlay beside which the
bulk command at the real CLI stays loud naming the overlay and
still cuts the healthy base sessions, strict seats failing
closed; and an unjudgeable inner project marker adopting no outer
project into the bulk command.
The header records the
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
request is answered, a missing or wrong refusal fails. The live-connection
bound is 10 seconds from the revoking operation returning: the monotonic
drain lasts at most nine seconds after the roughly one-second sweep. The
workflow pins check that the Linux non-loopback job selects the OpenSSL
libraries paired with hosted Perl and loads C<Net::SSLeay> and
C<IO::Socket::SSL> before starting the proof. Those five workflow pins
skip in release archives, which do not ship C<.github/>. Storage refusal is
staged through the house CORE::GLOBAL seam, one exact unlink or rename
refused with EACCES, because permission bits do not refuse root and
the state directory re-hardens its own mode on every lookup; for the
real command, a child process that seam cannot reach, the same
refusals ride a module loaded into every perl of the chain through
PERL5OPT, as t/1037 witnesses the auth chain, each staging with its
own real-command witness. The live expiry cell
waits out a real 45 second window, so a machine with a non-loopback
peer runs this file minutes longer than one that skips the sockets.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. Developers
changing the web auth boundary, the session store, the WebSocket gate
or the auth commands, and the full test suite, rely on it to keep
revocation real on every seat. It uses Local::WebSocketProbe for the
socket client and the hermetic web app shape the tier routing suite
uses.

=head1 EXAMPLES

Example 1:

  prove -b t/1180-issue573-session-revocation.t

Run the revocation pins standalone while changing the session check.

Example 2:

  prove -b t/1180-issue573-session-revocation.t t/125-logout-login-tier-routing.t

Run them together to confirm the logout contract and the tier
destinations agree after the throwaway-account amendment.

Example 3:

  prove -b t/1180-issue573-session-revocation.t t/1077-websocket-loopback-command-session.t

Run the socket cells beside the standing session gate pins when
changing the WebSocket sweep.

=cut
