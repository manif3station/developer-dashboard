package Developer::Dashboard::SessionStore;

use strict;
use warnings;

our $VERSION = '6.59';

use Crypt::URandom qw(urandom);
use Errno qw(ENOENT);
use Fcntl qw(:mode);
use File::Basename qw(dirname);
use File::Spec;
use POSIX qw(strftime);

use Developer::Dashboard::IsoTimestamp qw(_iso8601_to_epoch);
use Developer::Dashboard::JSON qw(json_encode json_decode);
use Developer::Dashboard::TimeUtils qw(_now_iso8601);

# new(%args)
# Constructs the file-backed session store.
# Input: paths object.
# Output: Developer::Dashboard::SessionStore object.
sub new {
    my ( $class, %args ) = @_;
    my $paths = $args{paths} || die 'Missing path registry';
    return bless { paths => $paths }, $class;
}

# create(%args)
# Creates and persists a new browser session record.
# Input: username, role, and optional remote address.
# Output: session hash reference.
sub create {
    my ( $self, %args ) = @_;
    my $username = $args{username} || die 'Missing username';
    my $role     = $args{role}     || 'helper';
    my $ttl      = $args{ttl_seconds} || 43_200;
    # 256 bits straight from the operating system's CSPRNG. This used to hash the
    # pid, the wall-clock second, rand(), the username and the role together,
    # which is the construction CVE-2026-13577 describes: every term but rand()
    # is attacker-observable, and rand() is drand48 seeded with thirty-two bits.
    # Crypt::URandom is imported at compile time on purpose - there is
    # deliberately no fallback, because a SILENT fallback to weak material is
    # the vulnerability itself, not the remedy for it.
    # The separator stands at its default for the draw (issue 573, proof
    # 1166): the first urandom call loads the Windows backend lazily, and
    # its Win32::API type database is read line by line from __DATA__, so
    # an undefined $/ inherited from a slurping caller left every type
    # unknown and killed the process in the system call.
    my $session_id = unpack 'H*', do { local $/ = "\n"; urandom(32) };
    # Issue 573: the epoch is bound where the record is created, not only on
    # the login route - the caller may hand the verified account epoch in,
    # and a direct create against a standing account reads it from that
    # account, so both minting seats issue sessions the shared check can
    # judge and every cut can end. No standing account, or none with an
    # epoch, means no epoch field, and the session fails closed at check time.
    my $epoch = $args{session_epoch};
    $epoch = undef if ref $epoch;
    $epoch = $self->_account_session_epoch($username)
      if !defined $epoch || $epoch eq '';
    my $record = {
        session_id  => $session_id,
        username    => $username,
        role        => $role,
        remote_addr => $args{remote_addr} || '',
        created_at  => _now_iso8601( tz => "utc" ),
        expires_at  => _iso8601_after($ttl),
        updated_at  => _now_iso8601( tz => "utc" ),
        ( defined $epoch && $epoch ne '' ? ( session_epoch => $epoch ) : () ),
    };
    my $file = $self->_session_file($session_id);
    # DD-600: write to a per-writer temp file with an unpredictable name and
    # secure it BEFORE the atomic rename into the final path - never open the
    # final path directly and secure it afterward. The session_id IS the
    # bearer credential for an authenticated session, so a local reader
    # watching the sessions directory for new files could read and reuse it
    # during the window this closed, even without knowing the session_id in
    # advance. Matches Auth.pm::add_user's DD-599 fix and Collector.pm's own
    # correct _atomic_write_text ordering.
    my $tmp = $self->_pending_session_file($file);
    $self->{paths}->atomic_write_secure( $tmp, $file, json_encode($record) );
    return $record;
}

# _pending_session_file($file)
# Builds the per-writer staging path create() writes to before the atomic
# rename into $file. Its own sub (rather than an inline sprintf) exists so a
# coverage test can override it to a fixed, predictable path when it needs to
# pre-stage that exact location to force a write failure. DD-850: pid+wall-
# clock-second alone is NOT collision-safe (see DD-848) - the per-process
# monotonic counter below guarantees no two calls from one process ever
# collide, whatever the timing; cross-process collision remains prevented
# by pid uniqueness among live processes.
# Input: final destination file path string.
# Output: staging file path string.
my $_pending_session_file_seq = 0;

sub _pending_session_file {
    my ( $self, $file ) = @_;
    return sprintf '%s.%s.%s.%s.pending', $file, $$, time, ++$_pending_session_file_seq;
}

# get($session_id)
# Loads a session record by session id.
# Input: session id string.
# Output: session hash reference or undef when missing.
sub get {
    my ( $self, $session_id ) = @_;
    return if !defined $session_id || $session_id eq '';
    for my $file ( $self->_session_file_candidates($session_id) ) {
        my ( $state, $error ) = _path_judgement($file);
        next if $state eq 'absent';
        # Issue 573: an indeterminate nearer copy governs, never the
        # deeper copy served past it. The path is not named: it carries
        # the whole session id. from_cookie turns this into fail-closed.
        die "Unable to judge the session record ($error)\n" if $state eq 'indeterminate';
        open my $fh, '<:raw', $file or die "Unable to read the session record: $!";
        local $/;
        my $content = scalar <$fh>;
        close $fh;
        my $record = json_decode($content);
        # Issue 573: the address read from governs, never the id
        # written inside the record - from_cookie names what the
        # record's own word deleted.
        $record->{session_id} = _safe_session_id($session_id) if ref($record) eq 'HASH';
        return $record;
    }
    return;
}

# delete($session_id)
# Deletes a stored session record.
# Input: session id string.
# Output: true value.
sub delete {
    my ( $self, $session_id ) = @_;
    return if !defined $session_id || $session_id eq '';
    # Issue 573: a record that stands and will not unlink is a loud failure,
    # never a logout redirected past a live session. The path is not named:
    # it carries the whole session id, the bearer token itself.
    # An indeterminate copy is not skipped either: its name is unlinked
    # where storage allows, and a refusal dies loud, so logout is never
    # a clean redirect beside a copy live again once it can be judged.
    # Deepest first, stopping at the first refusal (issue 573), as
    # account removal already orders it: unlinking the effective copy
    # first - an expired nearer record over a live deeper one - and
    # then meeting a deeper refusal resurrected the session behind a
    # clean logout. A refusal now leaves the governing copy standing
    # exactly as it governed, so the cookie stays as dead as it was.
    for my $file ( reverse $self->_session_file_candidates($session_id) ) {
        my ($state) = _path_judgement($file);
        next if $state eq 'absent';
        require Developer::Dashboard::PathRegistry;
        next if Developer::Dashboard::PathRegistry::_windows_hold_retry( sub { unlink $file } );
        my $errno = $! + 0;
        my $error = "$!";
        # A copy another process deleted between the judgement and
        # the unlink - or between a Windows hold and its retry -
        # is a dead session and a clean logout, never a 500 over a
        # goal achieved (issue 573). ENOENT alone is not taken for
        # it: the path is judged again, and only genuine absence
        # passes, so a standing or unjudgeable name still dies loud.
        next if $errno == ENOENT && ( _path_judgement($file) )[0] eq 'absent';
        die "Unable to delete the session record: $error\n";
    }
    return 1;
}

# _path_judgement($path)
# Judges one record path three ways (issue 573), the same classifier Auth
# applies: present as a regular file, absent, or indeterminate.
# ENOENT with no name standing alone is absent; any other stat failure, and a standing name that is not
# a regular file, is cannot-tell, which a file test would have read as
# absent.
# Input: record file path string.
# Output: state string, plus the failure in words when indeterminate.
sub _path_judgement {
    my ($path) = @_;
    my @stat = stat $path;
    if ( !@stat ) {
        my $errno = $! + 0;
        my $error = "$!";
        return ( 'indeterminate', $error ) if $errno != ENOENT;
        # Issue 573: ENOENT alone was never absence, at the final
        # name or at any ancestor above it - _missing_judgement.
        return _missing_judgement($path);
    }
    return S_ISREG( $stat[2] ) ? ('present') : ( 'indeterminate', 'not a regular file' );
}

# _missing_judgement($path)
# Judges an ENOENT (issue 573): absence only when no name stands in the
# way. A dangling final name is ENOENT beside a standing name, and a
# dangling intermediate - the users or sessions directory, or any
# ancestor above them - makes everything under it ENOENT to stat and
# lstat alike, so judging the final component alone certified a nearer
# record absent and served the deeper copy under it. The walk therefore
# climbs to the first name that stands: the path itself standing is a
# dangling name, an ancestor standing as a plain directory proves the
# names below it genuinely absent, and an ancestor standing any other
# way cannot be judged. Stats only, and only on ENOENT, so the read
# path ensures nothing and a present record costs no extra look.
# Input: path string storage answered ENOENT for.
# Output: 'absent', or 'indeterminate' plus the reason in words.
sub _missing_judgement {
    my ($path) = @_;
    my $current = $path;
    my $first   = 1;
    while (1) {
        if ( lstat $current ) {
            return ( 'indeterminate', 'the name stands but its target does not' ) if $first;
            my @stat = stat $current;
            return ('absent') if @stat && S_ISDIR( $stat[2] );
            return ( 'indeterminate', 'an ancestor name stands but cannot be judged as a directory' );
        }
        my $errno = $! + 0;
        my $error = "$!";
        return ( 'indeterminate', $error ) if $errno != ENOENT;
        my $parent = dirname($current);
        return ('absent') if $parent eq $current;
        $current = $parent;
        $first   = 0;
    }
}

# _account_session_epoch($username)
# Reads the session epoch of the standing account in the effective lookup
# order, for create(). The first record that stands governs, exactly as
# Auth::get_user resolves it; a missing, corrupt or epoch-less account
# yields nothing, so the session is born without an epoch and fails closed.
# Input: username string.
# Output: epoch string or undef.
sub _account_session_epoch {
    my ( $self, $username ) = @_;
    return if !$self->{paths}->can('users_roots');
    my $safe = $username;
    $safe =~ s/[^A-Za-z0-9_.-]+/_/g;
    for my $root ( $self->{paths}->users_roots( read_only => 1 ) ) {
        my $file = File::Spec->catfile( $root, "$safe.json" );
        my ($state) = _path_judgement($file);
        next if $state eq 'absent';
        # Cannot-tell governs here as it does in Auth (issue 573): a nearer
        # copy storage cannot judge yields no epoch, never the deeper
        # record's, so the session is born without one and fails closed.
        return if $state eq 'indeterminate';
        my $user = eval {
            open my $fh, '<:raw', $file or die "Unable to read account record: $!";
            local $/;
            json_decode( scalar <$fh> );
        };
        return if $@ || ref($user) ne 'HASH';
        my $epoch = $user->{session_epoch};
        return defined $epoch && !ref $epoch && $epoch ne '' ? $epoch : undef;
    }
    return;
}

# list_records()
# Lists the unexpired session records standing across the layered roots,
# the effective copy of each session only. Expired records are skipped
# and a corrupt one dies loud (issue 573): this is the operator listing behind d2 auth list-sessions, which
# projects username, expiry and an 8-character id prefix and never prints a
# whole session id or an epoch.
# Input: none.
# Output: list of session hash references, sorted by username.
sub list_records {
    my ($self) = @_;
    my %seen;
    my @records;
    for my $root ( $self->{paths}->sessions_roots( read_only => 1 ) ) {
        my $dh;
        if ( !opendir $dh, $root ) {
            my $errno = $! + 0;
            my $error = "$!";
            # ENOENT alone is an absent root (issue 573). Any other refusal
            # dies loud: this listing is what an operator reads before
            # trusting a cut, and a clean list that is not the list is
            # worse than no list at all.
            die "Unable to open the sessions root $root ($error): the session listing would be incomplete\n"
              if $errno != ENOENT || ( _missing_judgement($root) )[0] eq 'indeterminate';
            next;
        }
        while (1) {
            $! = 0;
            my $entry = readdir $dh;
            if ( !defined $entry ) {
                my $error = "$!";
                die "Unable to read the sessions root $root ($error): the session listing would be incomplete\n"
                  if $!;
                last;
            }
            next if $entry !~ /\A.+\.json\z/;
            my $file = File::Spec->catfile( $root, $entry );
            my ( $state, $error ) = _path_judgement($file);
            next if $state eq 'absent';
            # Claim this name only after its current layer still stands.
            # If it vanished between readdir and judgement, a deeper copy
            # may now be the effective record and must remain visible.
            next if $seen{$entry}++;
            # The record is not named: its filename is the whole session id.
            die "Unable to judge a session record in $root ($error): the session listing would be incomplete\n"
              if $state eq 'indeterminate';
            my $record = eval {
                open my $fh, '<:raw', $file or die "Unable to read session record: $!";
                local $/;
                json_decode( scalar <$fh> );
            };
            # A corrupt record is never dropped in silence (issue 573),
            # and never named: its filename is the whole session id.
            die "A session record in $root is corrupt or unreadable: the session listing would be incomplete\n"
              if $@ || ref($record) ne 'HASH';
            next if _iso8601_to_epoch( $record->{expires_at}, on_error => 'zero' ) <= time;
            # Issue 573: the filename governs the listing too, so the
            # prefix an operator reads is the record standing there,
            # never another session the record names inside itself.
            ( $record->{session_id} = $entry ) =~ s/\.json\z//;
            push @records, $record;
        }
        closedir $dh;
    }
    return sort { ( $a->{username} // '' ) cmp( $b->{username} // '' ) } @records;
}

# _cookie_session_id($cookie)
# Reads the dashboard session id out of a Cookie header, the one parse
# from_cookie and the logout seat share, so the two can never disagree
# about which record was presented.
# Input: raw cookie header string or undef.
# Output: session id string or undef when none was presented.
sub _cookie_session_id {
    my ($cookie) = @_;
    return if !defined $cookie || $cookie eq '';
    my %pairs;
    for my $part ( split /;\s*/, $cookie ) {
        my ( $k, $v ) = split /=/, $part, 2;
        next if !defined $k || $k eq '';
        $pairs{$k} = defined $v ? $v : '';
    }
    return $pairs{dashboard_session};
}

# delete_unreadable_presented($cookie)
# The logout half of failing closed (issue 573). from_cookie answers an
# unreadable or corrupt record as no session. Logout refuses a path or I/O
# error because it cannot verify the remote-address binding; a successfully
# read malformed or non-session record cannot authenticate and is removed
# unless a live deeper copy bound to another peer must be preserved. A readable session on this
# second look is ended too - matching, unbound or expired, an expired
# one bound elsewhere included, so a refused deletion there is loud
# rather than a clean redirect swallowing the error - and the one
# record preserved is a live one bound to an address other than the one
# presented, none presented included: another address must not end a
# live session by presenting its cookie, and no address is not the
# bound address. No cookie, no id and no standing record are the plain
# nothing-to-do.
# Input: raw cookie header string or undef, plus optional remote address.
# Output: true when a standing record was deleted, false otherwise;
# dies when a standing record will not unlink.
sub delete_unreadable_presented {
    my ( $self, $cookie, %args ) = @_;
    my $session_id = _cookie_session_id($cookie);
    return 0 if !defined $session_id || $session_id eq '';
    my @candidates = $self->_session_file_candidates($session_id);
    my $record;
    my $governing_index;
    for my $index ( 0 .. $#candidates ) {
        my ($state) = _path_judgement( $candidates[$index] );
        next if $state eq 'absent';
        die "Unable to verify the presented session binding; logout refused\n"
          if $state eq 'indeterminate';
        $governing_index = $index;
        my $fh;
        open $fh, '<:raw', $candidates[$index]
          or die "Unable to verify the presented session binding; logout refused\n";
        my $content = '';
        while (1) {
            my $chunk;
            my $read = read( $fh, $chunk, 65536 );
            if ( !defined $read ) {
                close $fh;
                die "Unable to verify the presented session binding; logout refused\n";
            }
            last if $read == 0;
            $content .= $chunk;
        }
        close $fh
          or die "Unable to verify the presented session binding; logout refused\n";
        my $decoded;
        my $decode_ok = eval {
            $decoded = json_decode($content);
            1;
        };
        if ( $decode_ok && ref($decoded) eq 'HASH' ) {
            $decoded->{session_id} = _safe_session_id($session_id);
            $record = $decoded;
        }
        last;
    }
    return 0 if !defined $governing_index;
    if ( ref($record) ne 'HASH' ) {
        # A readable malformed/non-session record cannot authenticate.
        # Do not remove it if doing so could expose a live deeper copy
        # bound to another peer. An unusable or expired deeper copy cannot
        # authenticate and is safe to remove with the corrupt governing one.
        for my $index ( $governing_index + 1 .. $#candidates ) {
            my ($state) = _path_judgement( $candidates[$index] );
            next if $state eq 'absent';
            die "Unable to verify the presented session binding; logout refused\n"
              if $state eq 'indeterminate';
            my $deeper_fh;
            open $deeper_fh, '<:raw', $candidates[$index]
              or die "Unable to verify the presented session binding; logout refused\n";
            my $deeper_content = '';
            while (1) {
                my $chunk;
                my $read = read( $deeper_fh, $chunk, 65536 );
                if ( !defined $read ) {
                    close $deeper_fh;
                    die "Unable to verify the presented session binding; logout refused\n";
                }
                last if $read == 0;
                $deeper_content .= $chunk;
            }
            close $deeper_fh
              or die "Unable to verify the presented session binding; logout refused\n";
            my $deeper;
            my $deeper_decode_ok = eval {
                $deeper = json_decode($deeper_content);
                1;
            };
            next if !$deeper_decode_ok || ref($deeper) ne 'HASH';
            my $deeper_expiry = eval {
                _iso8601_to_epoch( $deeper->{expires_at}, on_error => 'zero' );
            };
            $deeper_expiry = 0 if $@ || !defined $deeper_expiry;
            next if $deeper_expiry <= time;
            my $bound_peer = defined $deeper->{remote_addr} && $deeper->{remote_addr} ne '';
            die "Unable to verify the presented session binding; logout refused\n"
              if $bound_peer
              && ( !defined $args{remote_addr} || $deeper->{remote_addr} ne $args{remote_addr} );
        }
        $self->delete($session_id);
        return 1;
    }
    # Issue 573: readable on this second look is not nothing to do.
    # A transient first read made from_cookie answer no session, and
    # leaving the now-readable record logged out clean beside a live
    # token. The one record another address must not end is a live
    # one bound elsewhere; everything else presented here - matching,
    # unbound or expired - is ended. Live is from_cookie's own judgement,
    # the same boundary: an expiry it calls dead is dead here, a malformed
    # one epoch 0, and a shape-valid but out-of-range one dead likewise.
    my $expiry = eval { _iso8601_to_epoch( $record->{expires_at}, on_error => 'zero' ) };
    $expiry = 0 if $@ || !defined $expiry;
    return 0
      if $expiry > time
      && defined $record->{remote_addr} && $record->{remote_addr} ne ''
      && ( !defined $args{remote_addr} || $record->{remote_addr} ne $args{remote_addr} );
    $self->delete($session_id);
    return 1;
}

# from_cookie($cookie, %args)
# Resolves a dashboard session from a Cookie header and validates it.
# Input: raw cookie header string plus optional remote address.
# Output: session hash reference or undef when not present/invalid.
sub from_cookie {
    my ( $self, $cookie, %args ) = @_;
    return if !defined $cookie || $cookie eq '';
    # Issue 573: a corrupt session record fails closed as an invalid
    # session, never an exception out of the request.
    my $presented = _cookie_session_id($cookie);
    my $session = eval { $self->get($presented) };
    return if $@ || ref($session) ne 'HASH';
    # Issue 573: the presented id governs, never the id written
    # inside the record. A record naming another session deleted
    # that victim in the expiry cleanup, and logged out clean
    # beside itself still live with the victim gone - the record's
    # own word over the address it was read from. The id it carries
    # from here is the presented address, set in get, so every seat
    # downstream - cleanup, logout, the session check - ends or
    # judges the record that was actually read.
    # DD-764: no truthiness guard on expires_at - _iso8601_to_epoch already
    # returns 0 for undef/''/'0'/malformed input, which compares as long
    # expired. A missing expiry must fail CLOSED the same way a malformed
    # one already does, never be treated as "never expires".
    if ( _iso8601_to_epoch( $session->{expires_at}, on_error => 'zero' ) <= time ) {
        eval { $self->delete( $session->{session_id} ) };    # expiry cleanup never crashes a request
        return;
    }
    if ( defined $args{remote_addr} && defined $session->{remote_addr} && $session->{remote_addr} ne '' ) {
        return if $session->{remote_addr} ne $args{remote_addr};
    }
    return $session;
}

# _safe_session_id($session_id)
# Neutralizes a caller-supplied session id before it is interpolated into an
# on-disk path, mirroring the charset sanitization Auth applies to usernames.
# Session ids created here are always CSPRNG-derived hex, but get()/delete() accept the
# raw value from the request cookie; without this a value such as
# "../../etc/passwd" would let the store read or unlink files outside the
# session directory (path traversal). Stripping everything outside the safe
# charset removes the "/" and "\" separators (and NUL) that make traversal
# possible while preserving legitimate ids, which only contain safe characters.
# Input: raw session id string (may be undef).
# Output: sanitized id containing only [A-Za-z0-9_.-]; '' when the id is undef.
sub _safe_session_id {
    my ($session_id) = @_;
    return '' if !defined $session_id;
    $session_id =~ s/[^A-Za-z0-9_.-]+/_/g;
    return $session_id;
}

# _session_file($session_id)
# Resolves the session storage file path.
# Input: session id string.
# Output: file path string.
sub _session_file {
    my ( $self, $session_id ) = @_;
    my $safe = _safe_session_id($session_id);
    return File::Spec->catfile( $self->{paths}->sessions_root, "$safe.json" );
}

# _session_file_candidates($session_id)
# Returns all candidate session file paths in effective lookup order.
# Input: session id string.
# Output: ordered list of session file path strings.
sub _session_file_candidates {
    my ( $self, $session_id ) = @_;
    my $safe = _safe_session_id($session_id);
    return map { File::Spec->catfile( $_, "$safe.json" ) } $self->{paths}->sessions_roots( read_only => 1 );
}

# sweep_expired()
# Garbage-collects expired session files from the write-target session root.
# create() writes one file per login and from_cookie only deletes a record when
# that exact cookie is presented again, so expired sessions otherwise pile up
# forever; this is the reclaim pass a cleanup service (Housekeeper) can invoke.
# It scans only the current write-target root (where create() writes) so it
# never touches inherited or shared parent-layer session stores - and for
# the same reason an expired copy with another copy standing, or
# unjudgeable, in a deeper root is left standing rather than unlinked
# (issue 573): removing the governing expired copy alone served a live
# deeper one again silently, and deleting every copy would reach into
# the inherited stores this sweep promises never to touch. The expired
# copy goes on governing, so the cookie stays dead; a presented cookie
# still deletes every copy, deepest first, through from_cookie, and a
# sole expired session is collected exactly as before. Dry run counts
# only what a real sweep would remove, so a held copy is not counted.
# Files it cannot
# read or parse as a session record are left untouched on purpose: the sweep only
# removes records it can positively confirm are expired. A standing
# name that is no regular file, or one storage cannot judge, is a
# fault, never an open (issue 573): the sweep opened every .json
# name unjudged, so a fifo with no writer blocked the housekeeper
# for ever after the earlier stages had really cleaned, no report
# ever answering. Judged first, exactly as get and the operator
# listing judge a record, such a name is left standing, the expired
# records beside it are still collected, and the fault names its
# storage root without reflecting the filename, because that filename
# is the whole session id. A refused expired-session unlink is a fault
# in words too, unnamed.
# Input: optional dry_run boolean - when true, counts what would be removed
# without unlinking anything (DD-613, for Housekeeper's preview mode), and
# an optional faults array reference the unjudgeable-record faults are
# pushed into in words; with no sink, such a fault dies loud after the
# sweep rather than passing in silence.
# Output: number of expired session files removed (or that would be removed).
sub sweep_expired {
    my ( $self, %args ) = @_;
    my $root = $self->{paths}->sessions_root;
    opendir my $dh, $root or die "Unable to read sessions root $root: $!";
    my @entries = readdir $dh;
    closedir $dh;
    my $removed = 0;
    my $now     = time;
    # The roots a copy could stand in under this one (issue 573): every
    # lookup root after the write root, or - if the write root is not
    # among them by spelling - every other root, never none by default.
    my @lookup = $self->{paths}->can('sessions_roots')
      ? $self->{paths}->sessions_roots( read_only => 1 ) : ();
    my @deeper;
    for my $candidate (@lookup) {
        if ( File::Spec->canonpath($candidate) eq File::Spec->canonpath($root) ) {
            @deeper     = ();
            next;
        }
        push @deeper, $candidate;
    }
    my @unjudgeable;
    my @unreadable;
    for my $entry (@entries) {
        next if $entry !~ /\A.+\.json\z/;
        my $file = File::Spec->catfile( $root, $entry );
        # Issue 573: judged before any open, so a fifo hangs nothing.
        my ( $state, $error ) = _path_judgement($file);
        next if $state eq 'absent';
        if ( $state eq 'indeterminate' ) {
            # Session record filenames are bearer identifiers. Diagnostics
            # name the affected root without reflecting any filename.
            push @unjudgeable,
              "a session record in $root cannot be judged ($error) and was left standing";
            next;
        }
        # Issue 573: a corrupt or unreadable regular record is
        # never silent success. Skipped in silence it stood for
        # ever with nobody told, ok true every cadence. Where the
        # caller carries a report - the housekeeper, the one
        # production caller - it is a fault in words at ok false,
        # unnamed because its filename is the whole session id,
        # the record standing: cleanup deletes nothing it cannot
        # judge. A bare caller with no report to carry the fault
        # keeps the standing count-only shape. A name already
        # gone is a race, no fault either way.
        my $fh;
        if ( !open $fh, '<:raw', $file ) {
            my $refusal = "$!";
            push @unreadable,
              "a session record in $root could not be read ($refusal) and was left standing"
              if ( _path_judgement($file) )[0] ne 'absent';
            next;
        }
        local $/;
        my $json = <$fh>;
        close $fh;
        my $record = eval { json_decode($json) };
        if ( !$record || ref($record) ne 'HASH' ) {
            push @unreadable,
              "a corrupt session record in $root cannot be judged as a record and was left standing";
            next;
        }
        # DD-764: a missing or empty expires_at used to be skipped here,
        # leaving such a record both immortal (from_cookie never expired
        # it) and uncollectable (cleanup never removed it). Let it fall
        # through to the epoch comparison below, which already collects a
        # malformed value correctly (_iso8601_to_epoch returns 0 for it).
        my $expires_at = $record->{expires_at};
        next if _iso8601_to_epoch( $expires_at, on_error => 'zero' ) > $now;
        # Issue 573: a deeper copy standing, or one storage cannot
        # judge, holds this expired governing copy in place - routine
        # cleanup resurrects nothing, and a corrupt deeper record is
        # a standing name like any other, so it holds it too.
        next if grep { ( _path_judgement( File::Spec->catfile( $_, $entry ) ) )[0] ne 'absent' } @deeper;
        if ( $args{dry_run} ) { $removed++; next; }
        if ( unlink $file ) { $removed++; next; }

        # Issue 573: a refused session unlink is never ok true. The
        # sweep counted a removal only where the unlink answered and
        # said nothing where it refused, so the expired record stood
        # for ever with nobody told. A name already gone is a race
        # somebody else won, no fault; a standing record storage
        # refused is a fault in words at ok false, unnamed, because
        # its filename is the whole session id.
        my $refusal = "$!";
        next if ( _path_judgement($file) )[0] eq 'absent';
        # Report-carrying callers only, as with a corrupt record
        # above: a bare caller keeps its count-only shape.
        push @unreadable,
          "an expired session record in $root could not be removed ($refusal) and was left standing";
    }
    if (@unjudgeable) {
        die join( "\n", @unjudgeable ) . "\n" if ref( $args{faults} ) ne 'ARRAY';
        push @{ $args{faults} }, @unjudgeable;
    }
    push @{ $args{faults} }, @unreadable
      if @unreadable && ref( $args{faults} ) eq 'ARRAY';
    return $removed;
}

# _iso8601_after($seconds)
# Returns an ISO-8601 timestamp that is the given number of seconds in the future.
# Input: ttl seconds integer.
# Output: timestamp string.
sub _iso8601_after {
    my ($seconds) = @_;
    my $epoch = time + ( $seconds || 0 );
    my @t = gmtime($epoch);
    return strftime( '%Y-%m-%dT%H:%M:%SZ', @t );
}

1;

__END__

=head1 NAME

Developer::Dashboard::SessionStore - file-backed browser sessions

=head1 SYNOPSIS

  my $sessions = Developer::Dashboard::SessionStore->new(paths => $paths);
  my $session  = $sessions->create(
      username => 'mvu', remote_addr => $remote_addr );
  # against a standing account; an epoch-less account mints a
  # session that fails closed at check time

=head1 DESCRIPTION

This module stores helper login sessions on disk so the web application can
persist authenticated helper access between requests.

=head1 METHODS

=head2 new, create, get, delete, delete_unreadable_presented, from_cookie, sweep_expired, list_records

Construct and manage session records, and reclaim expired ones with
C<sweep_expired>. C<create> binds the standing account's session epoch into
the record (issue 573), the verified epoch the caller hands in or the
account's own read directly, and a missing, corrupt or epoch-less account
means no epoch field, so the session fails closed at check time, C<delete> unlinks the lowest-precedence copy first and
dies when a standing record will not unlink, so a refusal never
resurrects a deeper copy behind the effective one, a dangling nearer
name or intermediate fails closed rather than serving the deeper copy,
C<sweep_expired> leaves an expired governing copy standing where
another copy stands or cannot be judged beneath it, so routine cleanup
resurrects nothing and touches no inherited store, and judges every
standing session name before any open, so a fifo or other non-regular
record hangs nothing: left standing, a fault in words naming its
storage root but never the filename, because the filename is the whole
session id - the expired records
beside it still collected, a refused expired-session unlink a fault
in words too where a faults sink was handed in, the record standing
and its whole id nowhere, a non-regular name dying loud where no
faults sink was handed in, a corrupt or unreadable
regular record an unnamed fault in the report where a faults sink
was handed in - the housekeeper, the one production caller - standing,
the expired records beside it collected, a bare caller keeping the
count-only shape, a corrupt record
fails closed in C<from_cookie>,
C<delete_unreadable_presented> lets logout end a record that stands but
cannot be read, by the presented id, and likewise one readable only on
the second look after a transient first read - never clean beside a
live token - while a live record bound to an address other than the
one presented, none presented included, stands, an expired record
ended either way and a refused deletion loud, and
C<list_records> lists the unexpired effective records for the operator
listing, dying loud rather than returning an incomplete list over a
corrupt or unjudgeable record or a standing root it cannot open or read,
an absent root quiet; the listing itself never prints a whole session id
or an epoch. Judging a session against its account is
Auth's C<session_stands>, called by the surfaces that admit a session, not
by this store. The address a record was read from governs its id
everywhere, never the id written inside it (issue 573), and an expiry
naming no real moment is dead at every seat, never an unhandled death.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module stores helper login sessions with remote-address binding and expiry metadata. It is the persistence layer behind helper login cookies and the helper-only browser access model.

=head1 WHY IT EXISTS

It exists because helper authentication needs durable session state with explicit security rules. By keeping that state in one store, login, logout, and request-auth checks all validate the same session contract.

=head1 WHEN TO USE

Use this file when changing helper session lifetime, binding rules, or the stored session record shape.

=head1 HOW TO USE

Construct it with the active path registry and use its session create/load/delete methods from the auth-aware web routes instead of reading session files directly.

=head1 WHAT USES IT

It is used by the web app login/logout flow, by auth tests that verify expiry and remote binding, and by helper-access integration smoke.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::SessionStore -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/03-web-app.t t/08-web-update-coverage.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
