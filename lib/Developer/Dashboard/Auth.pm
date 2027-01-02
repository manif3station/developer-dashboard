package Developer::Dashboard::Auth;

use strict;
use warnings;

our $VERSION = '6.59';

use Crypt::URandom qw(urandom);
use Errno qw(ENOENT);
use Fcntl qw(:mode :flock);
use Digest::SHA qw(sha256_hex hmac_sha256);
use Encode qw(encode);
use File::Basename qw(basename dirname);
use File::Spec;
use Socket qw(AF_INET AF_INET6 SOCK_STREAM getaddrinfo inet_ntoa inet_ntop unpack_sockaddr_in unpack_sockaddr_in6);
use String::Compare::ConstantTime ();

use Developer::Dashboard::JSON qw(json_encode json_decode);
use Developer::Dashboard::PathIdentity qw(_path_identity);
use Developer::Dashboard::Crypto::PBKDF2;
use Developer::Dashboard::TimeUtils qw(_now_iso8601);

# Work factor for the PBKDF2-HMAC-SHA256 helper-password scheme. This is the
# iteration count new helper passwords are stretched with; it is also recorded
# per-record so each stored hash is always verified with its own work factor.
# Performance budget (DD-628): a single derivation at this iteration count is
# expected to complete in well under a second on a reference host - the
# deliberate security/usability tradeoff is stretching enough to resist
# offline brute force without making every login noticeably slow.
# t/82-auth-coverage.t's PBKDF2 timing test guards against a regression here
# (an accidental iteration-count change, or an unexpectedly slow crypto
# backend) going unnoticed until users complain.
my $PBKDF2_ITERATIONS = 210_000;

# Scheme label stored in a helper-user record so verify_user knows which
# derivation to reproduce. Records without this key are legacy single-round
# SHA-256 hashes and are still accepted for backward compatibility.
my $PBKDF2_SCHEME = 'pbkdf2-hmac-sha256';

# Salt for the decoy derivation verify_user runs when no user record exists
# (DD-783). Its value is irrelevant and it is never compared against anything -
# its only job is to give the absent-user path the same work as a present one,
# so the elapsed time of a login attempt stops disclosing which accounts exist.
# A fixed literal is correct here: a random salt would cost an entropy read on
# every failed login and buy nothing, because the result is discarded.
my $ABSENT_USER_SALT = 'dd783-absent-user-decoy-salt';

# new(%args)
# Constructs an auth manager bound to file and path registries.
# Input: files and paths objects.
# Output: Developer::Dashboard::Auth object.
sub new {
    my ( $class, %args ) = @_;
    my $paths = $args{paths} || die 'Missing path registry';
    my $files = $args{files} || die 'Missing file registry';
    return bless {
        paths => $paths,
        files => $files,
    }, $class;
}

# trust_tier(%args)
# Classifies a request as trusted admin or helper tier.
# Input: remote_addr and host values from the current request, plus optional
# extra_loopback_hosts array reference for configured local-only alias hosts.
# Output: tier string, currently 'admin' or 'helper'.
sub trust_tier {
    my ( $self, %args ) = @_;
    my $remote_addr = $self->_canonical_ip( $args{remote_addr} );
    my $host = $self->_canonical_host( $args{host} );
    # Behind the SSL front-proxy every backend connection arrives from the
    # proxy's loopback socket, so remote_addr is ALWAYS loopback and can no
    # longer prove the real client is local. Never grant the loopback-admin
    # shortcut in that mode -- require an explicit helper login instead.
    return 'helper' if $args{ssl_proxied};
    return 'admin' if $self->_request_is_loopback_admin(
        remote_addr          => $remote_addr,
        host                 => $host,
        extra_loopback_hosts => $args{extra_loopback_hosts},
    );
    return 'helper';
}

# add_user(%args)
# Creates or replaces a file-backed helper user record.
# Input: username, password, and optional role.
# Output: saved user hash reference; the stored password is stretched with
# PBKDF2-HMAC-SHA256 and the scheme/iteration work factor is recorded alongside
# it so verification can reproduce the exact derivation later. In list
# context a second value reports this call's own locked judgement: true
# when a copy of the account stood under the account write locks and was
# rotated in place (a replace), undef when no copy stood and the account
# was created new. The create-versus-replace signal is decided here,
# inside the locks, never by a caller's unlocked pre-read (issue 861).
sub add_user {
    my ( $self, %args ) = @_;
    my $username = $args{username} || die 'Missing username';
    my $password = $args{password} || die 'Missing password';
    my $role     = $args{role}     || 'helper';
    die 'Username contains unsupported characters'
      if $username !~ /\A[A-Za-z0-9_.-]{1,64}\z/;
    die 'Password must be at least 8 characters long'
      if length($password) < 8;
    # 256 bits straight from the operating system's CSPRNG. This used to hash
    # the pid, the wall-clock second, rand() and the username together, the
    # exact CVE-2026-13577 construction (DD-452/453) already fixed for
    # SessionStore.pm's session ids: every term but rand() is attacker-
    # observable, and rand() is drand48 seeded with thirty-two bits - and
    # inside this project's own container deployment $$ is always 1,
    # contributing zero entropy at all (DD-900). Crypt::URandom is imported
    # at compile time on purpose - there is deliberately no fallback,
    # because a SILENT fallback to weak material is the vulnerability
    # itself, not the remedy for it.
    my $salt       = unpack 'H*', _csprng_bytes(32);
    my $iterations = $PBKDF2_ITERATIONS;
    my $record     = {
        username        => $username,
        role            => $role,
        salt            => $salt,
        password_scheme => $PBKDF2_SCHEME,
        iterations      => $iterations,
        password_hash   => _pbkdf2_hmac_sha256_hex( $password, $salt, $iterations ),
        session_epoch   => _mint_session_epoch(),
        updated_at      => _now_iso8601( tz => "utc" ),
    };
    # Issue 573, ruled: rotation in place only, never a shadow, and it
    # reaches every copy that stands. Writing the write root first and
    # unconditionally created a project copy of a home-only account - a
    # grant a home-only removal afterwards could not reach, the old
    # defect by the front door. So the copies are judged first: an
    # account that stands anywhere is rewritten in exactly the copies
    # that stand, none created where none stood, best effort across
    # them then loud - a copy storage cannot judge (a dangling name
    # included) or will not rewrite is named, never certified rotated.
    # A judged name that is not a regular file is attempted in place,
    # so storage itself refuses it in words. Only a genuinely new
    # account - no name standing in any layer - lands in the write root.
    my @candidates = $self->_user_file_candidates($username);
    my ( $account_locks, $copies, $judgements, $new_file ) = $self->_account_write_locks(
        \@candidates,
        new_file => sub { $self->_user_file($username) },
    );
    my ( @standing, @failures );
    for my $index ( 0 .. $#{$copies} ) {
        my $copy = $copies->[$index];
        my ( $state, $error ) = @{ $judgements->[$index] };
        next if $state eq 'absent';
        if ( $state eq 'indeterminate' && $error ne 'not a regular file' ) {
            push @failures, "the account record in $copy could not be judged ($error), so that copy was not rotated";
            next;
        }
        push @standing, $copy;
    }
    if ( !@standing && !@failures ) {
        my $file = defined $new_file ? $new_file : $self->_user_file($username);
        # DD-599: write to a per-writer temp file with an unpredictable name and
        # secure it BEFORE the atomic rename into the final, predictable path -
        # never open the final path directly and secure it afterward. The final
        # path is a guessable username.json, so a window where it exists there
        # with loose (umask-determined) permissions is a real exposure for the
        # credential record it holds; the temp name is unpredictable, so an
        # equivalent brief window on it is not. Matches Collector.pm's own
        # correct _atomic_write_text ordering. _store_user_record is that
        # same route for the standing copies below.
        my $tmp = $self->_pending_user_file($file);
        $self->{paths}->atomic_write_secure( $tmp, $file, json_encode($record) );
        return wantarray ? ( $record, undef ) : $record;
    }
    my %copy_epochs;
    my $effective_record;
    for my $copy (@standing) {
        my %copy_record = %{$record};
        do {
            $copy_record{session_epoch} = _mint_session_epoch();
        } while $copy_epochs{ $copy_record{session_epoch} }++;
        $effective_record = \%copy_record if !defined $effective_record;
        my $ok = eval { $self->_store_user_record( \%copy_record, $copy ); 1 };
        if ( !$ok ) { my $e = $@ || 'unknown error'; chomp $e; push @failures, $e; }
    }
    die "Unable to rotate every copy of $username: " . join( '; ', @failures ) . "\n" if @failures;
    return wantarray ? ( $effective_record, 1 ) : $effective_record;
}

# _pending_user_file($file)
# Builds the per-writer staging path add_user writes to before the atomic
# rename into $file. Its own sub (rather than an inline sprintf) exists so a
# coverage test can override it to a fixed, predictable path when it needs to
# pre-stage that exact location to force a write failure. DD-850: pid+wall-
# clock-second alone is NOT collision-safe (see DD-848) - the per-process
# monotonic counter below guarantees no two calls from one process ever
# collide, whatever the timing; cross-process collision remains prevented
# by pid uniqueness among live processes.
# Input: final destination file path string.
# Output: staging file path string.
my $_pending_user_file_seq = 0;

sub _pending_user_file {
    my ( $self, $file ) = @_;
    return sprintf '%s.%s.%s.%s.pending', $file, $$, time, ++$_pending_user_file_seq;
}

# verify_user(%args)
# Verifies a username/password pair against stored auth data.
# Input: username and password.
# Output: user hash reference on success or undef on failure. New records are
# verified with PBKDF2-HMAC-SHA256; pre-existing single-round SHA-256 records
# stay verifiable so upgrading the scheme never locks out established users.
sub verify_user {
    my ( $self, %args ) = @_;
    my $username = $args{username} || return;
    my $password = $args{password} || return;
    # Issue 573: validate the supported account-name grammar before building
    # any filesystem path. Unsupported names are absent users, not storage
    # errors, and a decoy derivation keeps their refusal on the normal path.
    if ( ref $username || $username !~ /\A[A-Za-z0-9_.-]{1,64}\z/ ) {
        _pbkdf2_hmac_sha256_hex( $password, $ABSENT_USER_SALT, $PBKDF2_ITERATIONS );
        return;
    }
    my ( $user, $user_file ) = $self->_load_user($username);
    if ( !$user ) {
        # DD-783: burn an equivalent derivation before refusing, so an absent
        # account costs what a present one costs. This used to return here
        # immediately: measured 0.0000s for an unknown username against
        # 0.6082s for a known one, while both produced the identical response
        # body. The body resisted enumeration and the clock did not, on a
        # service whose default bind is 127.0.0.1 (a wider bind only when a
        # host is explicitly configured).
        #
        # HONEST LIMIT, recorded rather than glossed: this matches the cost of
        # a PBKDF2 record, which is what add_user has written since stretching
        # landed. A LEGACY single-round SHA-256 record is still cheaper than
        # this decoy and so remains distinguishable by timing - but only
        # until its owner's next successful login, when verify_user rehashes
        # it to the PBKDF2 scheme (see _upgrade_legacy_record). The records
        # that stay distinguishable are the ones whose owners never log in;
        # closing that gap means making the legacy path pay the same,
        # and it is a smaller leak than the one this closes - see the card.
        _pbkdf2_hmac_sha256_hex( $password, $ABSENT_USER_SALT, $PBKDF2_ITERATIONS );
        return;
    }
    my $expected = $self->_expected_password_hash( $user, $username, $password );
    return if !_secure_compare( $expected, $user->{password_hash} );
    my $verified = ( $user->{password_scheme} || '' ) ne $PBKDF2_SCHEME
      ? $self->_upgrade_legacy_record( $user, $password, $user_file )
      : $user;
    # Issue 573: no record back is the stale refusal - the account
    # changed or vanished in the derivation window, so the password
    # was proven against a record that no longer stands. The login
    # is refused whole, never a success carrying a session bound to
    # the old epoch and born dead.
    return if !$verified;
    my $ready = $self->_ensure_session_epoch( $verified, $user_file );
    # Issue 573, cell 84: no record back from the backfill is the
    # same stale refusal as the legacy upgrade above - the record
    # a missing or invalid epoch would have been repaired in
    # changed or vanished in the derivation window, so nobody is
    # authenticated, never the stale record whole for a caller to
    # trust and never a named epoch-storage refusal for an account
    # that no longer stands. A record back without a valid epoch
    # is storage alone refusing the write, and it is NOT returned
    # here either: it takes the whole-record judgement below like
    # every other record, so an incident landing beside that
    # refusal - after the write seat's own re-read, or where the
    # lock itself would not stand and that re-read never ran - is
    # still no user, and only a record standing exact reaches the
    # login route's named 500. That bound is what keeps the 500
    # honest: unraced, the password right and the account standing
    # exact, a storage fault is named, never hidden behind the
    # generic password words; raced or gone, the answer is the
    # ordinary refused login. A wrong password never reaches any
    # of this, so the named refusal tells nobody but the
    # correct-credential holder anything.
    return if !$ready;
    # Issue 573: a modern record already carrying its epoch takes
    # no login write at all, so neither write seat's re-read stands
    # between the derivation and the session minted from the record
    # as it was - a rotation, revocation or removal in that window
    # answered a success whose cookie was dead on its first request.
    # The record that would mint the session is therefore judged,
    # whole and exact, against the effective record as it stands
    # now, the very lookup the session check governs by - whole
    # apart from the username written inside it, which no read
    # trusts (cell 81 below), so an inner-name-only edit moves
    # nothing that governs: changed,
    # vanished, a nearer copy appearing, or storage that can no
    # longer judge it all refuse the login, never a born-dead
    # success. Whole, not the epoch alone, so a password or role
    # changed without an epoch bump is no ground either; the
    # effective copy alone, so a deeper copy that does not govern
    # this context locks nobody out. Lockless, as every reader here
    # is - a strict lock would brick a modern login beside a
    # refused home end, and one released before the session is
    # minted closes almost nothing. HONEST LIMIT: this re-read is
    # the judgement point; an incident landing after it cuts the
    # new session on its first request, exactly as one landing
    # just after the redirect would.
    my ($standing) = eval { $self->_load_user($username) };
    return if !$standing || ref $standing ne 'HASH'
      || json_encode($standing) ne json_encode($ready);
    return $ready;
}

# _account_lock($users_root)
# The one account lock every account writer normally takes, in
# the layer named (issue 573; _account_write_locks below is the
# one degraded seat, add, rotation and removal alone): without
# it two concurrent rotations could interleave their
# per-copy renames and split a layered account - project one
# password and epoch, home another - both reporting success, and
# a revoke could overwrite a rotation with the old password
# fields. Per-copy re-reads cannot prevent that; multi-file
# writes need serialisation. The lock set includes the home-end
# root and each layer that owns a standing account copy. Every
# writer that can touch one physical copy takes that copy layer's
# lock, so different root-chain shapes still meet at the same
# lock. Roots are deduplicated by lock-file identity and acquired
# in canonical order, so overlapping chains cannot deadlock.
# Derivations stand outside; judgement and every rename or unlink
# inside.
# Readers never take it, so a session check mid-rotation can see
# the effective copy new and a deeper one old transiently, never
# a split at completion. The stable lock file is never renamed or
# unlinked, the standing house shape.
# Input: last visible users root, or none to discover strict.
# Output: lexical lock handle, released on close or scope exit.
sub _account_lock {
    my ( $self, $users_root ) = @_;
    my $lock = $self->_try_account_lock($users_root);
    die $lock->{message} if ref $lock eq 'HASH';
    return $lock;
}

# _account_locks_for_roots($roots)
# Acquires account locks in a stable order for all supplied layer roots. A
# physical account file is always protected by the lock beside its owning
# users root, so different root-chain shapes still share that lock.
# Input: array reference of users-root paths; duplicates and aliases allowed.
# Output: array reference of lexical lock handles, released when it goes out
#         of scope; dies before callers write if any required lock is refused.
sub _account_locks_for_roots {
    my ( $self, $roots ) = @_;
    my %seen;
    my @unique = grep {
        defined $_ && !$seen{ _account_lock_identity($_) }++
    } @{$roots};
    @unique = sort {
        _account_lock_identity($a) cmp _account_lock_identity($b)
    } @unique;
    my @locks = map { $self->_account_lock($_) } @unique;
    return \@locks;
}

# _try_account_lock($users_root)
# Takes the account lock in one layer, reporting a refused open
# instead of dying over it (issue 573): the degraded seat below
# may fall back only where the open itself was refused EACCES,
# EPERM or EROFS - a read-only or unwritable home end - judged
# by errno name, never by number or by the words storage chose.
# An auth directory that never stood and cannot be made is the
# same refusal one step earlier: the ensure's failure is caught
# rather than died over, and where the directory still does not
# stand one mkdir of the shallowest missing component judges
# the errno firsthand, because the ensure's own error carries
# none and the exact path beside a missing ancestor would
# answer ENOENT over the ancestor's refusal. Any other open or
# creation failure carries the same message _account_lock always
# died with, for the caller to die with unchanged, and a flock
# failure still dies here: a lock file that opens but will not
# lock is no ground for writing under another lock.
# Input: users root, or none to discover strict.
# Output: lexical lock handle, undef where no root stands, or a
#         hash reference of refused boolean and the die message.
sub _try_account_lock {
    my ( $self, $users_root ) = @_;
    $users_root = ( $self->{paths}->users_roots( read_only => 1 ) )[-1]
      if !defined $users_root;
    return if !defined $users_root;
    my $root = dirname($users_root);
    if ( !-d $root ) {
        my $ensured = eval { $self->{paths}->_ensure_dir($root); 1 };
        if ( !$ensured ) {
            my $message = $@ || "Unable to create $root\n";
            # Standing after all is a hardening failure, not a
            # refusal to create: the original death, unchanged.
            die $message if -d $root;
            my $missing = $root;
            while ( !-d dirname($missing) && dirname($missing) ne $missing ) {
                $missing = dirname($missing);
            }
            if ( !mkdir $missing ) {
                return {
                    refused => ( $!{EACCES} || $!{EPERM} || $!{EROFS} ) ? 1 : 0,
                    message => $message,
                };
            }
            # The probe made it - the ground moved between the
            # ensure and here - so harden it as the ensure would
            # have and take the lock in it below.
            $self->{paths}->_ensure_dir($root);
        }
    }
    my $lock = File::Spec->catfile( $root, '.accounts.lock' );
    my $fh;
    if ( !open $fh, '>>', $lock ) {
        my $error = "$!";
        return {
            refused => ( $!{EACCES} || $!{EPERM} || $!{EROFS} ) ? 1 : 0,
            message => "Unable to open $lock: $error\n",
        };
    }
    flock( $fh, LOCK_EX ) or die "Unable to lock $lock: $!\n";
    return $fh;
}

# _account_write_locks($candidates, new_file => $coderef)
# The locks an add, rotation or removal writes under (issue 573).
# It judges the candidates, then takes the home-end lock and each
# standing copy's owning-layer lock, deduplicated and sorted by
# physical lock identity. A new account also locks its write layer.
# It judges every copy again while those locks stand before any
# write. Only a refused home lock may degrade, and only when no
# standing copy or new write target is in that home layer; every
# copy-layer lock must still succeed. That path warns explicitly.
# Any other lock failure, an indeterminate copy, or a changed copy
# set dies before writing. Bulk revoke and login backfill take the
# same owning-layer lock for every file they rewrite.
# Input: candidate record paths in lookup order, and for an add
#        a coderef naming the write file of a new account.
# Output: lock handles, the deduplicated copies, their
#         inside-lock judgements in the same order, and the new
#         account file where the degraded seat named it.
sub _account_write_locks {
    my ( $self, $candidates, %args ) = @_;
    my ( @copies, %seen_copy );
    for my $copy ( @{$candidates} ) {
        my $identity = _account_path_identity($copy);
        next if $seen_copy{$identity}++;
        push @copies, $copy;
    }
    return ( [], \@copies, [], undef ) if !@{$candidates};
    # The home end is the deepest configured users root, even when an
    # overlay aliases that root earlier and candidate deduplication removes
    # its later spelling. The lock must stay at the same home-end seat.
    my @roots = $self->{paths}->users_roots( read_only => 1 );
    my $home_root = @roots ? $roots[-1] : dirname( $candidates->[-1] );
    my $home_lock_identity = _account_lock_identity($home_root);
    my @judgements = map { [ _path_judgement($_) ] } @copies;
    my @standing = map { $copies[$_] }
      grep { $judgements[$_][0] eq 'present' } 0 .. $#copies;
    my $new_file;
    if ( !@standing && $args{new_file} ) {
        $new_file = $args{new_file}->();
    }
    my @lock_roots = ( $home_root, map { dirname($_) } @standing );
    push @lock_roots, dirname($new_file) if defined $new_file;
    my %seen_root;
    @lock_roots = grep {
        !$seen_root{ _account_lock_identity($_) }++
    } @lock_roots;
    @lock_roots = sort {
        _account_lock_identity($a) cmp _account_lock_identity($b)
    } @lock_roots;
    my ( @locks, $home_lock );
    for my $root (@lock_roots) {
        my $identity = _account_lock_identity($root);
        my $lock = $self->_try_account_lock($root);
        if ( ref $lock eq 'HASH' ) {
            if ( $identity eq $home_lock_identity && $lock->{refused} ) {
                $home_lock = $lock;
                next;
            }
            die $lock->{message};
        }
        push @locks, $lock if defined $lock;
    }
    if ($home_lock) {
        my $home_has_copy = grep {
            _account_lock_identity( dirname($_) ) eq $home_lock_identity
        } @standing;
        my $new_file_in_home = defined $new_file
          && _account_lock_identity( dirname($new_file) ) eq $home_lock_identity;
        die $home_lock->{message} if $home_has_copy || $new_file_in_home;
        return ( [], \@copies, \@judgements, undef )
          if !@standing && !defined $new_file;
    }
    my @inside = map { [ _path_judgement($_) ] } @copies;
    die "the account copies changed while the degraded account locks were taken, so nothing was changed\n"
      if grep { $inside[$_][0] ne $judgements[$_][0] } 0 .. $#copies;
    if ($home_lock) {
        my $reason = $home_lock->{message};
        chomp $reason;
        warn "Auth: the home-end account lock in " . dirname($home_root) . " could not be taken ($reason); "
          . "writing under the standing layers' own .accounts.lock instead\n";
    }
    return ( \@locks, \@copies, \@inside, $new_file );
}

# _account_path_identity($path)
# Resolves the parent directory through its deepest existing ancestor, then
# appends the literal account filename so symlinked parents collapse while a
# final symlink remains its own entry for account removal and locking.
# Input: absolute or relative filesystem path.
# Output: canonical identity string with missing path components appended.
sub _account_path_identity {
    my ($path) = @_;
    my @tail;
    my $entry = basename($path);
    my $ancestor = dirname($path);
    while ( !-e $ancestor && !-l $ancestor ) {
        my $part = basename($ancestor);
        unshift @tail, $part;
        my $parent = dirname($ancestor);
        last if $parent eq $ancestor;
        $ancestor = $parent;
    }
    my $identity = _path_identity( $ancestor, empty_fallback => 1 );
    return File::Spec->canonpath( File::Spec->catfile( $identity, @tail, $entry ) );
}

# _account_lock_identity($users_root)
# Resolves the lock-file path identity so symlinked users roots deduplicate to
# the same physical `.accounts.lock` before locks are acquired.
# Input: users-root path string.
# Output: canonical identity string for the root's account lock file.
sub _account_lock_identity {
    my ($users_root) = @_;
    return _account_path_identity(
        File::Spec->catfile( $users_root, '.accounts.lock' )
    );
}

# _record_named_by_file($record, $file)
# Issue 573, cell 81: the name an account record was read from is
# its identity, the exact mirror of the session record's own word
# (cell 80). The username written inside it carries none: a record
# for A naming B inside minted, on A's own correct password, a
# session for B carrying A's epoch - born dead on its first
# request - and a missing or empty inner name died unhandled in
# session creation, while the listing showed B twice or no name at
# all. Every read therefore canonicalises the name in memory to
# the file stem - never the presented string, whose sanitised
# aliases all resolve to the one file - and no read rewrites the
# file: it stands as edited until a write already authorised to
# replace the record (a legacy rehash, an epoch backfill, a
# rotation) writes the stem; revocation preserves the record but
# for its epoch and its updated_at stamp. A non-hash record passes
# through unchanged, so the existing shape checks judge it as they stood. This is an
# operator hand-edit case: writing the users directory already
# means writing the hash, epoch and role, and the password is
# still verified against that record's own hash.
# Input: decoded record or anything else, record file path.
# Output: the same record, a hash named by its file.
sub _record_named_by_file {
    my ( $record, $file ) = @_;
    return $record if ref $record ne 'HASH';
    my $name = basename($file);
    $name =~ s/\.json\z//;
    $record->{username} = $name;
    return $record;
}

# _record_still_stands($user, $file)
# Re-reads one account record just before a login write built from an
# earlier read (issue 573, Hugo L1): the derivation between the read
# and the rename is about 0.6 seconds, and a rotation, revocation or
# removal landing in that window must never be overwritten or
# recreated by the stale record - the old password standing again, a
# removed account returning, a revoked epoch resurrecting. Only the
# exact record that was verified, still present as a regular file and
# decoding to the same canonical record - the inner username
# canonicalised to the filename on both sides, cell 81, so a
# mismatched or missing inner name is never permanently stale - may
# be written over; changed,
# vanished, corrupt or unjudgeable all refuse the stale write, and the
# login then holds no live session against the record as it stands.
# The re-read stands inside the home-end account lock (issue
# 573), so no home-lock writer in the same chain can land between
# the re-read and the rename; the bulk per-copy fallback, a
# degraded layer-lock writer and a chain whose last root differs
# are not serialised against it.
# Input: verified user hash reference, record file path.
# Output: boolean.
sub _record_still_stands {
    my ( $user, $file ) = @_;
    my ($state) = _path_judgement($file);
    return 0 if $state ne 'present';
    my $standing = eval {
        open my $fh, '<:raw', $file or die "Unable to read $file: $!";
        my $content = do { local $/; scalar <$fh> };
        close $fh;
        _record_named_by_file( json_decode($content), $file );
    };
    return 0 if !$standing || ref $standing ne 'HASH';
    return json_encode($standing) eq json_encode($user) ? 1 : 0;
}

# _upgrade_legacy_record($user, $password, $file)
# Rehashes a legacy single-round SHA-256 record to the PBKDF2 scheme at the
# moment its owner has just proven the password, and stores the upgraded
# record through the same secure write route add_user uses (a per-writer
# staging file secured before the atomic rename, DD-599), in the very file
# the account was read from (issue 573): writing the write root instead
# turned an inherited home account first logged in under a project layer
# into an independent project grant a home-only revoke or removal could
# not reach. The construction
# mirrors add_user's record fields but never calls add_user: its username
# and password validations belong to account creation, and a legacy password
# that predates them must not fail a login that has already succeeded.
# Best-effort by ruling where storage alone refuses: a storage failure
# beside the record still standing never refuses a proven login - the
# failure is warned, the original record is returned unchanged, and the
# record upgrades on a later successful login instead. A stale record
# is no storage failure (issue 573): a rotation, revocation or removal
# landing in the derivation window means the password was proven
# against a record that no longer stands, so nothing is returned and
# the caller refuses the login - never a success whose session is
# bound to the old epoch and born dead.
# Input: verified legacy user hash reference, proven plaintext password,
# and the record file the account was read from.
# Output: the upgraded user hash reference, the original on a storage
# failure, or undef where the record no longer stands as verified.
sub _upgrade_legacy_record {
    my ( $self, $user, $password, $file ) = @_;
    my $username = $user->{username};
    my $stale    = 0;
    local $@;
    my $upgraded = eval {
        my $salt       = unpack 'H*', _csprng_bytes(32);
        my $iterations = $PBKDF2_ITERATIONS;
        my $record     = {
            username        => $username,
            role            => $user->{role} || 'helper',
            salt            => $salt,
            password_scheme => $PBKDF2_SCHEME,
            iterations      => $iterations,
            password_hash   => _pbkdf2_hmac_sha256_hex( $password, $salt, $iterations ),
            session_epoch   => _valid_session_epoch( $user->{session_epoch} )
              ? $user->{session_epoch} : _mint_session_epoch(),
            updated_at      => _now_iso8601( tz => "utc" ),
        };
        my $account_lock = $self->_account_lock;
        if ( !_record_still_stands( $user, $file ) ) {
            $stale = 1;
            return undef;
        }
        my $tmp = $self->_pending_user_file($file);
        $self->{paths}->atomic_write_secure( $tmp, $file, json_encode($record) );
        $record;
    };
    return if $stale;
    if ($@) {
        my $error = $@ || 'unknown error';
        chomp $error;
        warn "Auth: unable to upgrade legacy password record for $username ($error); record left unchanged";
        return $user;
    }
    return $upgraded;
}

# _expected_password_hash($user, $username, $password)
# Recomputes the stored password hash for a record using that record's own
# scheme so legacy and stretched records both verify against the right
# derivation.
# Input: stored user hash reference, username string, candidate password string.
# Output: expected password-hash hex string for the record's declared scheme.
sub _expected_password_hash {
    my ( $self, $user, $username, $password ) = @_;
    if ( ( $user->{password_scheme} || '' ) eq $PBKDF2_SCHEME ) {
        my $iterations = $user->{iterations};
        $iterations = $PBKDF2_ITERATIONS if !$iterations;
        return _pbkdf2_hmac_sha256_hex( $password, $user->{salt}, $iterations );
    }
    return $self->_password_hash( $username, $password, $user->{salt} );
}

# get_user($username)
# Loads a single stored user record by username.
# Input: username string.
# Output: user hash reference or undef when missing.
sub get_user {
    my ( $self, $username ) = @_;
    my ($user) = $self->_load_user($username);
    return $user;
}

# _load_user($username)
# Loads a single stored user record with the file it was read from, so a
# write that follows a login (the legacy password upgrade, the session
# epoch backfill) lands in the account's own layer rather than the write
# root (issue 573). The read handle is closed before the record is even
# decoded: on Windows a file this process still holds open cannot be
# renamed over, so no caller can inherit a held handle.
# Input: username string.
# Output: user hash reference and record file path, or nothing when missing.
sub _load_user {
    my ( $self, $username ) = @_;
    for my $file ( $self->_user_file_candidates($username) ) {
        my ( $state, $error ) = _path_judgement($file);
        next if $state eq 'absent';
        # Issue 573: cannot-tell is never absent. A nearer copy storage
        # cannot judge governs: falling through to a deeper record would
        # resurrect the password and the sessions a rotation cut, for as
        # long as the nearer copy stayed unjudgeable. Dying here fails the
        # shared session check closed and refuses the login in words.
        die "Unable to judge the account record in $file ($error)\n"
          if $state eq 'indeterminate';
        open my $fh, '<:raw', $file or die "Unable to read $file: $!";
        local $/;
        my $content = scalar <$fh>;
        close $fh;
        return ( _record_named_by_file( json_decode($content), $file ), $file );
    }
    return;
}

# _path_judgement($path)
# Judges one record path three ways (issue 573): present as a regular
# file, absent, or indeterminate. A file test answers false both for a
# path that is not there and for a path storage cannot judge - an
# ancestor without search permission, a dead mount, a symlink loop - so
# every seat that skipped on -f or -e read cannot-tell as absent.
# ENOENT with no name standing alone is absent; any other stat failure, and a standing name that is
# not a regular file, is indeterminate, to fail closed at check time and
# loud at command time.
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

# _valid_session_epoch($epoch)
# Reports whether one stored epoch can bind a session at all (issue 573):
# a defined, non-empty plain value - a number a hand edit left
# stands as an epoch like a string. A reference a hand edit or a torn
# write left
# in the record is no epoch, so a login over it repairs the record rather
# than minting a session born dead, and the shared check refuses it.
# Input: stored epoch value or anything else.
# Output: boolean.
sub _valid_session_epoch {
    my ($epoch) = @_;
    return defined $epoch && !ref $epoch && $epoch ne '' ? 1 : 0;
}

# list_users()
# Lists all valid stored user records.
# Input: none.
# Output: sorted list of user hash references.
sub list_users {
    my ($self) = @_;
    return $self->_list_users( strict => 1 );
}

# _list_users(%args)
# The listing behind list_users and helper_users_enabled (issue 573). The
# operator listing is strict: a users root it cannot open or read, a copy
# storage cannot judge and a corrupt or unreadable record each die loud in
# generic words - the account by name, never a decode error quoting the
# record - rather than a clean list that is not the list. A standing name
# that can be judged and is not a regular file is not a record and is
# skipped. The request-time enabled check is tolerant instead: a neighbour
# corrupt record must not crash every request or hide the healthy helpers.
# Input: optional strict boolean.
# Output: sorted list of user hash references.
sub _list_users {
    my ( $self, %args ) = @_;
    my %seen;
    my @names;
    for my $root ( $self->{paths}->users_roots( read_only => 1 ) ) {
        my $dh;
        if ( !opendir $dh, $root ) {
            my $errno = $! + 0;
            my $error = "$!";
            die "Unable to open the users root $root ($error): the user listing would be incomplete\n"
              if $args{strict} && ( $errno != ENOENT || ( _missing_judgement($root) )[0] eq 'indeterminate' );
            next;
        }
        while (1) {
            $! = 0;
            my $entry = readdir $dh;
            if ( !defined $entry ) {
                my $error = "$!";
                die "Unable to read the users root $root ($error): the user listing would be incomplete\n"
                  if $args{strict} && $!;
                last;
            }
            next if $entry !~ /\A(.+)\.json\z/;
            push @names, $1 if !$seen{$1}++;
        }
        closedir $dh;
    }
    my @users;
    for my $name (@names) {
        my ( $state, $error );
        for my $file ( $self->_user_file_candidates($name) ) {
            ( $state, $error ) = _path_judgement($file);
            last if $state ne 'absent';
        }
        next if !$state || $state eq 'absent';
        if ( $state eq 'indeterminate' ) {
            next if $error eq 'not a regular file';
            die "Unable to judge the account record for $name ($error): the user listing would be incomplete\n"
              if $args{strict};
            next;
        }
        my $user = eval { $self->get_user($name) };
        if ( $@ || ref($user) ne 'HASH' ) {
            die "The account record for $name is corrupt or unreadable: the user listing would be incomplete\n"
              if $args{strict};
            next;
        }
        push @users, $user;
    }
    return sort { $a->{username} cmp $b->{username} } @users;
}

# remove_user($username)
# Removes a stored user record by username, every layered copy, deepest
# first and stopping at the first refusal (issue 573). The order is the
# security property: deleting the effective record first and then meeting
# an inherited copy storage refuses to unlink would resurrect that copy
# behind the error - the old password, and every session a rotation had
# cut, live again. Deepest first, a refused unlink leaves the effective
# record standing exactly as it stood, so nothing cut comes back; a
# refusal on a nearer copy after the deeper ones went likewise leaves a
# record no older than the one that governed.
# Input: username string.
# Output: true value; dies in words when a standing copy will not unlink.
sub remove_user {
    my ( $self, $username ) = @_;
    die 'Username contains unsupported characters'
      if !defined $username || ref $username || $username !~ /\A[A-Za-z0-9_.-]{1,64}\z/;
    # The full candidate set is resolved before anything is unlinked
    # (issue 573): a copy storage cannot judge stops the removal loud,
    # with every record standing, rather than being dropped by a file
    # test while the copy that suppresses it is deleted and success is
    # certified over a record live again the moment it can be judged.
    my @candidates = $self->_user_file_candidates($username);
    my ( $account_locks, $copies, $judgements ) = $self->_account_write_locks( \@candidates );
    my @files;
    for my $index ( 0 .. $#{$copies} ) {
        my $file = $copies->[$index];
        my ( $state, $error ) = @{ $judgements->[$index] };
        die "Unable to remove user $username: the account record in $file could not be judged ($error), so nothing was removed\n"
          if $state eq 'indeterminate';
        push @files, $file if $state eq 'present';
    }
    # An unknown username is an error, never a removal certified (issue
    # 573): a mistyped name in an incident must not read as done.
    die "Unknown user $username: no helper account stands to remove\n" if !@files;
    for my $file ( reverse @files ) {
        require Developer::Dashboard::PathRegistry;
        next if Developer::Dashboard::PathRegistry::_windows_hold_retry( sub { unlink $file } );
        my $errno = $! + 0;
        my $error = "$!";
        # A copy another process removed between the judgement and
        # the unlink - or between a Windows hold and its retry -
        # is the goal achieved, never a loud failure over it
        # (issue 573). ENOENT alone is not taken for it: the path
        # is judged again, and only genuine absence passes, so a
        # standing or unjudgeable name still dies loud.
        next if $errno == ENOENT && ( _path_judgement($file) )[0] eq 'absent';
        die "Unable to remove user $username: $error\n";
    }
    return 1;
}

# _csprng_bytes($length)
# Draws bytes from the operating system CSPRNG with the input record
# separator standing at its default (issue 573, proof 1166). The first
# urandom call in a process loads its platform backend lazily, and on
# Windows that backend is Win32::API, whose type database is read line
# by line from a __DATA__ section at load. A caller slurping a record
# under local $/ therefore handed that load an undefined separator: the
# whole database read as one line, PVOID, ULONG and INT stood unknown,
# the random buffer was passed as the number zero, and the process died
# in the system call before any epoch was stored - which the switchboard
# could only report as a failed spawn, a crashed child exit code reading
# negative on Windows. Every draw goes through here, so no caller scope
# can do that again. There is still no fallback: a silent fallback to
# weak material is the vulnerability itself.
# Input: byte count.
# Output: that many CSPRNG bytes.
sub _csprng_bytes {
    my ($length) = @_;
    local $/ = "\n";
    return urandom($length);
}

# _mint_session_epoch()
# Mints one unpredictable session epoch (issue 573): 256 bits from the
# operating system CSPRNG, the standing construction for salts and session
# ids. A fresh value on every account creation, rotation and revocation is
# what cuts sessions issued against the previous record, with no counter to
# remember across a removal and no one-second timestamp to collide.
# Input: none.
# Output: hex string. Credential material: never printed by any command.
sub _mint_session_epoch {
    return unpack 'H*', _csprng_bytes(32);
}

# _store_user_record($record, $file)
# Stores one account record through the secure write route add_user uses (a
# per-writer staging file secured before the atomic rename), rewriting the
# exact copy named in place. There is deliberately no write-root default:
# every caller names the file the account was read from, which is how a
# revoke and a login backfill reach an inherited record without shadowing
# it into a nearer layer (issue 573).
# Input: user hash reference, record file path.
# Output: the stored record; dies when storage refuses the write.
sub _store_user_record {
    my ( $self, $record, $file ) = @_;
    my $tmp = $self->_pending_user_file($file);
    $self->{paths}->atomic_write_secure( $tmp, $file, json_encode($record) );
    return $record;
}

# _ensure_session_epoch($user, $file)
# Gives a verified epoch-less (legacy) account a session epoch at login, so
# the session about to be issued can stand (issue 573). The backfill lands
# in the very file the account was read from, never the write root: an
# epoch-less home account first logged in under a project layer keeps its
# own layer, so a home-only revoke or removal afterwards still cuts the
# session that login minted and leaves no project password standing. The
# write is best-effort here, as the legacy password upgrade is: a storage
# failure is warned and the original record returned without an epoch, and
# the login route then refuses to issue a session that could never
# validate, rather than minting a born-invalid one. A stale record is
# no storage failure (issue 573, cell 84), exactly as in the legacy
# upgrade: a removal, rotation or revocation landing in the derivation
# window means the password was proven against a record that no longer
# stands, so nothing is returned and the caller authenticates nobody -
# the invalid epoch never carries the stale record past the final
# whole-record judgement the modern path always took.
# Input: verified user hash reference, the record file it was read from.
# Output: user hash reference, carrying an epoch when the write landed,
#         the original on a storage failure, or undef where the record
#         no longer stands as verified.
sub _ensure_session_epoch {
    my ( $self, $user, $file ) = @_;
    return $user if _valid_session_epoch( $user->{session_epoch} );
    my $record = { %{$user}, session_epoch => _mint_session_epoch(),
        updated_at => _now_iso8601( tz => "utc" ) };
    my $stale = 0;
    my $stored = eval {
        my @roots = $self->{paths}->users_roots( read_only => 1 );
        my @lock_roots = ( dirname($file) );
        push @lock_roots, $roots[-1] if @roots;
        my $account_locks = $self->_account_locks_for_roots( \@lock_roots );
        _record_still_stands( $user, $file )
          ? $self->_store_user_record( $record, $file )
          : do { $stale = 1; undef };
    };
    return if $stale;
    if ( !$stored ) {
        my $error = $@ || 'unknown error';
        chomp $error;
        warn "Auth: unable to store a session epoch for $user->{username} ($error); record left unchanged";
        return $user;
    }
    return $stored;
}

# session_stands($session)
# The one shared judgement of a session against the account as it stands now
# (issue 573), called by every surface that admits a session: the account
# must exist in the effective lookup order (layered roots included) and the
# epoch copied into the session at issue must match the account epoch in
# constant time. A missing account or epoch, or a corrupt or malformed
# record, fails closed - the username written inside the record is no
# part of it, the filename governs, cell 81 - a
# legacy session without an epoch, a removed account, a rotated or reissued
# username, a revoked user and an unreadable record all read the same: the
# session does not stand. It never dies on request checks; strict operator
# listings expose an unreadable account instead of silently omitting a row.
# Input: session hash reference or anything else, optional strict boolean.
# Output: boolean.
sub session_stands {
    my ( $self, $session, %args ) = @_;
    return 0 if ref($session) ne 'HASH';
    my $username = $session->{username};
    my $epoch    = $session->{session_epoch};
    return 0 if !defined $username || ref $username || $username eq '';
    return 0 if !defined $epoch    || ref $epoch    || $epoch eq '';
    my $user = eval { $self->get_user($username) };
    if ( $@ ) {
        my $error = $@;
        die "Unable to check whether the session account stands: $error" if $args{strict};
        return 0;
    }
    return 0 if ref($user) ne 'HASH';
    my $standing = $user->{session_epoch};
    return 0 if !_valid_session_epoch($standing);
    return _secure_compare( $epoch, $standing );
}

# revoke_sessions($username)
# Revokes every session of one user by epoch bump (issue 573): EVERY visible
# copy of the account is rewritten in place with its own fresh epoch and its
# password fields untouched, so every issued session fails session_stands
# on its next request in every context that can see a copy - a revoke run in
# a project layer cuts the inherited session in a home-rooted context too,
# where bumping only the write root left the home record, and its sessions,
# standing. No copy is created where none stood, so an inherited account is
# not shadowed into the project, and each copy mints separately, so a login
# against one layer never carries an epoch another layer accepts. Best
# effort across the copies, then loud: one corrupt or unwritable copy
# neither leaves the others live nor is swallowed. The account and its
# passwords stand; the user simply logs in again.
# Input: username string.
# Output: true value; dies in words for an unknown user, or naming every
# copy that could not be cut - never silent success.
sub revoke_sessions {
    my ( $self, $username, %args ) = @_;
    die 'Username contains unsupported characters'
      if !defined $username || ref $username || $username !~ /\A[A-Za-z0-9_.-]{1,64}\z/;
    my @files;
    my @failures;
    # Issue 573: the bulk seat may hand in the reachable roots it
    # discovered best effort; a named revoke discovers strict, as always.
    my @user_roots = ref( $args{roots} ) eq 'ARRAY'
      ? @{ $args{roots} }
      : $self->{paths}->users_roots( read_only => 1 );
    my $home_lock_root = @user_roots ? $user_roots[-1] : undef;
    my @candidate_paths = $self->_user_file_candidates( $username, \@user_roots );
    my ( @candidates, %seen_candidate );
    for my $candidate (@candidate_paths) {
        next if $seen_candidate{ _account_path_identity($candidate) }++;
        push @candidates, $candidate;
    }
    # Issue 573: every existing copy is guarded by its owning-layer
    # lock, together with the home-end lock, in canonical order. A
    # named revoke is strict if any required lock cannot be taken.
    # Bulk revoke records a lock-set failure, then attempts each
    # reachable copy under its own layer lock so one refused layer
    # cannot silently certify the rest as a complete cut.
    my $lock_fallback = 0;
    my $account_locks;
    my @initial_judgements = map { [ _path_judgement($_) ] } @candidates;
    for my $index ( 0 .. $#candidates ) {
        my ( $state, $error ) = @{ $initial_judgements[$index] };
        push @failures, "the account record in $candidates[$index] could not be judged ($error), so that copy was not cut"
          if $state eq 'indeterminate';
        push @files, $candidates[$index] if $state eq 'present';
    }
    my @lock_roots = ( defined $home_lock_root ? ($home_lock_root) : (), map { dirname($_) } @files );
    if (@candidates) {
        $account_locks = eval { $self->_account_locks_for_roots( \@lock_roots ) };
        if ( !$account_locks ) {
            my $error = $@ || 'unknown lock failure';
            chomp $error;
            if ( $args{roots} ) {
                $lock_fallback = 1;
                push @failures,
                  "the account lock set could not be taken ($error), so reachable copies were attempted per copy and nothing behind the refused layer is certified cut";
            }
            else {
                die "$error\n";
            }
        }
    }
    if ( !$lock_fallback ) {
        my @inside_judgements = map { [ _path_judgement($_) ] } @candidates;
        my @inside_files;
        for my $index ( 0 .. $#candidates ) {
            my ( $before_state ) = @{ $initial_judgements[$index] };
            my ( $inside_state, $inside_error ) = @{ $inside_judgements[$index] };
            if ( $inside_state ne $before_state ) {
                push @failures,
                  "the account record in $candidates[$index] changed while its locks were taken, so that copy was not cut";
                next;
            }
            if ( $inside_state eq 'indeterminate' ) {
                push @failures,
                  "the account record in $candidates[$index] could not be judged ($inside_error), so that copy was not cut"
                  if $before_state ne 'indeterminate';
                next;
            }
            push @inside_files, $candidates[$index] if $inside_state eq 'present';
        }
        @files = @inside_files;
    }
    die "Unknown user $username: no helper account stands to revoke sessions for\n"
      if !@files && !@failures;
    for my $file (@files) {
        my $copy_lock;
        if ($lock_fallback) {
            $copy_lock = eval { $self->_account_lock( dirname($file) ) };
            if ( !$copy_lock ) {
                my $error = $@ || 'unknown lock failure';
                chomp $error;
                push @failures,
                  "the account record in $file was not cut: its own layer lock could not be taken ($error)";
                next;
            }
        }
        my ( $copy_state, $copy_error ) = _path_judgement($file);
        if ( $copy_state ne 'present' ) {
            push @failures,
              "the account record in $file changed before it could be cut ($copy_error)";
            next;
        }
        my $ok = eval {
            open my $fh, '<:raw', $file or die "Unable to read $file: $!\n";
            my $content = do { local $/; scalar <$fh> };
            # Closed before the store below renames a staging file over
            # this record: on Windows a file this process still holds
            # open cannot be renamed over, so a held handle refused the
            # revoke there and only there (issue 573).
            close $fh;
            # Generic words only: a decode error can quote the record it
            # choked on, and credential material appears in no output.
            my $user = eval { json_decode($content) };
            die "the account record in $file is corrupt\n" if $@ || ref($user) ne 'HASH';
            $self->_store_user_record(
                { %{$user}, session_epoch => _mint_session_epoch(),
                    updated_at => _now_iso8601( tz => "utc" ) },
                $file );
            1;
        };
        if ( !$ok ) {
            my $error = $@ || 'unknown error';
            chomp $error;
            push @failures, $error;
        }
    }
    die "Unable to revoke sessions for $username: " . join( '; ', @failures ) . "\n"
      if @failures;
    return 1;
}

# revoke_all_sessions()
# Revokes every helper session standing, best effort then loud (issue 573):
# revoking everyone is an incident response, so one corrupt or unwritable
# account neither leaves every other session live nor is swallowed. Every
# account name in every users root is attempted - a corrupt record is a name
# list_users would skip, so the roots are read directly - the failures are
# collected, and the caller reports them non-zero. A standing root storage
# will not open is a failure of the same kind, never a skipped directory
# beside a success certified from the accounts that happened to be seen:
# its records still work by name, so sessions behind it stand uncut. An
# absent root is different - no account can stand in it - and stays quiet.
# Input: none.
# Output: list of failure strings, empty when everyone was cut.
sub revoke_all_sessions {
    my ($self) = @_;
    my %seen;
    my @names;
    my @failures;
    # Issue 573: discovery itself is best effort here and nowhere else.
    # Strict discovery dying over an unjudgeable layer used to abandon
    # every reachable account uncut; now that failure is collected loud
    # and the reachable roots are still cut.
    my ( $roots, $discovery_failure ) = $self->{paths}->users_roots_best_effort;
    push @failures, $discovery_failure if defined $discovery_failure;
    for my $root ( @{$roots} ) {
        my $dh;
        if ( !opendir $dh, $root ) {
            my $errno = $! + 0;
            my $error = "$!";
            # ENOENT alone is an absent root (issue 573): a root that can
            # be neither opened nor judged answers false to -e beside the
            # failed open, so the existence test that used to guard this
            # failure recorded nothing for exactly the root that needed it.
            push @failures, "the users root $root could not be opened ($error), so any account in it was not cut"
              if $errno != ENOENT || ( _missing_judgement($root) )[0] eq 'indeterminate';
            next;
        }
        while (1) {
            $! = 0;
            my $entry = readdir $dh;
            if ( !defined $entry ) {
                # Undef with errno standing is a failed enumeration, never
                # the end of an empty directory (issue 573).
                my $error = "$!";
                push @failures, "the users root $root could not be read ($error), so its accounts may not all have been cut"
                  if $!;
                last;
            }
            next if $entry !~ /\A(.+)\.json\z/;
            push @names, $1 if !$seen{$1}++;
        }
        closedir $dh;
    }
    for my $name ( sort @names ) {
        my $ok = eval { $self->revoke_sessions( $name, roots => $roots ); 1 };
        if ( !$ok ) {
            my $error = $@ || 'unknown error';
            chomp $error;
            push @failures, "$name: $error";
        }
    }
    return @failures;
}

# login_page(%args)
# Builds the helper login page HTML in the approved design (issue
# 739). A failed attempt is a structured fact the caller states with
# the failed flag, never a message string matched here: the failure
# words handed over as an ordinary message stay an ordinary message.
# The submitted username may be handed back to keep in the field,
# escaped for the attribute exactly; a password is never taken or
# shown in any state. Focus: the password on failure with a kept
# username, the username otherwise, exactly one autofocus always.
# The page stands alone: no script, no external asset, one form.
# Input: optional message text, optional failed boolean, optional
#        username to retain, optional redirect_to path/query string.
# Output: HTML string.
sub login_page {
    my ( $self, %args ) = @_;
    my $failed   = $args{failed} ? 1 : 0;
    my $username = defined $args{username} ? $args{username} : '';
    my $message  = $args{message}
      || ( $failed ? 'Invalid username or password.' : 'Helper access requires login.' );
    my $redirect_to = defined $args{redirect_to} ? $args{redirect_to} : '';
    for my $text ( $message, $username, $redirect_to ) {
        $text =~ s/&/&amp;/g;
        $text =~ s/</&lt;/g;
        $text =~ s/>/&gt;/g;
        $text =~ s/"/&quot;/g;
    }
    my $notice = $failed
      ? qq{<p class="alert" role="alert">$message</p>}
      : "<p>$message</p>";
    my $password_focus = $failed && length $username;
    my $username_autofocus = $password_focus ? '' : ' autofocus';
    my $password_autofocus = $password_focus ? ' autofocus' : '';
    return <<"HTML";
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Developer Dashboard Login</title>
  <style>
    body { margin: 0; font-family: -apple-system, Segoe UI, Roboto, sans-serif; background: #f7f9fb; color: #1c2733; }
    header { background: #16212e; color: #ffffff; padding: 16px 20px; font-weight: 700; }
    main { max-width: 380px; margin: 60px auto; background: #ffffff; border: 1px solid #d5dde5; border-radius: 12px; padding: 24px; }
    .alert { background: #fdecec; border: 1px solid #e5a3a3; color: #7a1f1f; padding: 10px 12px; border-radius: 8px; }
    label { display: block; margin: 14px 0 6px; font-size: 13px; }
    input { width: 100%; box-sizing: border-box; padding: 10px; border: 1px solid #b9c7d6; border-radius: 8px; }
    input:focus { outline: 2px solid #2273c2; }
    button { margin: 18px 0 0; background: #2273c2; color: #ffffff; border: 0; border-radius: 8px; padding: 11px 18px; font-weight: 600; }
  </style>
</head>
<body>
<header>Developer Dashboard</header>
<main>
  <h1>Login</h1>
  $notice
  <form method="post" action="/login">
    <input name="redirect_to" type="hidden" value="$redirect_to">
    <label for="username">Username</label>
    <input id="username" name="username" type="text" autocomplete="username" value="$username" required$username_autofocus>
    <label for="password">Password</label>
    <input id="password" name="password" type="password" autocomplete="current-password" required$password_autofocus>
    <button type="submit">Login</button>
  </form>
</main>
</body>
</html>
HTML
}

# helper_users_enabled()
# Reports whether at least one helper user exists for outsider logins.
# Input: none.
# Output: boolean true when helper login access is configured.
sub helper_users_enabled {
    my ($self) = @_;
    my @users = eval { $self->_list_users };
    return 0 if $@;
    return @users ? 1 : 0;
}

# _user_file($username)
# Resolves the on-disk file path for a username.
# Input: username string.
# Output: user record file path string.
sub _user_file {
    my ( $self, $username ) = @_;
    my $safe = $username;
    $safe =~ s/[^A-Za-z0-9_.-]+/_/g;
    return File::Spec->catfile( $self->{paths}->users_root, "$safe.json" );
}

# _user_file_candidates($username)
# Returns all candidate user-record file paths in effective lookup order.
# Input: username string.
# Output: ordered list of user record file path strings.
sub _user_file_candidates {
    my ( $self, $username, $roots ) = @_;
    my $safe = $username;
    $safe =~ s/[^A-Za-z0-9_.-]+/_/g;
    my @roots = ref($roots) eq 'ARRAY' ? @{$roots} : $self->{paths}->users_roots( read_only => 1 );
    my ( @candidates, %seen );
    for my $root (@roots) {
        my $candidate = File::Spec->catfile( $root, "$safe.json" );
        next if $seen{ _account_path_identity($candidate) }++;
        push @candidates, $candidate;
    }
    return @candidates;
}

# _canonical_host($host)
# Normalizes a host header for trust checks.
# Input: host header string, optionally with port.
# Output: normalized lowercase host string or undef.
sub _canonical_host {
    my ( $self, $host ) = @_;
    return if !defined $host;
    $host =~ s/^\s+//;
    $host =~ s/\s+$//;
    return if $host eq '';
    if ( $host =~ /^\[([0-9A-Fa-f:.]+)\](?::\d+)?$/ ) {
        $host = $1;
    }
    elsif ( $host =~ /^([^:]+):\d+$/ ) {
        $host = $1;
    }
    return lc $host;
}

# _request_is_loopback_admin(%args)
# Reports whether one request should be treated as trusted local-admin traffic.
# Hostnames that are well-known local-machine aliases ('localhost',
# 'localhost.localdomain') are always accepted.  Hostnames that merely resolve
# to loopback via DNS are NOT trusted — that prevents DNS-rebinding attacks
# where an attacker hostname resolves to 127.0.0.1.
# Input: canonical remote_addr IP string and canonical host string.
# Output: boolean true when the request comes from loopback and the host
# belongs to an explicitly trusted local-only set.
sub _request_is_loopback_admin {
    my ( $self, %args ) = @_;
    my $remote_addr = $args{remote_addr} || '';
    my $host = $args{host};
    return 0 if !$self->_ip_is_loopback($remote_addr);
    return 1 if !defined $host || $host eq '';
    return $self->host_is_local_alias(
        host                 => $host,
        extra_loopback_hosts => $args{extra_loopback_hosts},
    );
}

# host_is_local_alias(%args)
# Reports whether one host value is an explicitly trusted name for this
# machine: a numeric loopback literal, a configured local-only alias from
# web.ssl_subject_alt_names, or a well-known localhost hostname. IPv6 brackets
# and any :port suffix are stripped before comparison, so the loopback-admin
# trust check and the web layer's cross-site Origin/Referer check apply one
# shared alias semantics. Hostnames that merely resolve to loopback via DNS
# are NOT accepted — that is the DNS-rebinding protection.
# Input: host string (optionally host:port or [v6]:port) plus optional
# extra_loopback_hosts array reference of configured local-only alias hosts.
# Output: boolean true when the host names this machine itself.
sub host_is_local_alias {
    my ( $self, %args ) = @_;
    my $host = $self->_canonical_host( $args{host} );
    # _canonical_host returns undef or a non-empty lowercased host, never an
    # empty string, so undef is the only not-a-host outcome to reject here.
    return 0 if !defined $host;
    my @extra_loopback_hosts = map { $self->_canonical_host($_) }
      grep { defined $_ && $_ ne '' }
      @{ ref( $args{extra_loopback_hosts} ) eq 'ARRAY' ? $args{extra_loopback_hosts} : [] };
    return 1 if $self->_ip_is_loopback( $self->_canonical_ip($host) );
    return 1 if grep { $_ eq $host } @extra_loopback_hosts;
    # Well-known system-local hostnames are implicitly trusted without
    # DNS resolution.  This list is intentionally small — arbitrary
    # hostnames that happen to resolve to loopback are NOT trusted,
    # preventing DNS-rebinding admin elevation.
    return 1 if $host eq 'localhost';
    return 1 if $host eq 'localhost.localdomain';
    return 1 if $host eq 'localhost6' || $host eq 'localhost6.localdomain6';
    return 0;    # Any other hostname is not local even when it resolves to loopback
}

# _host_resolves_only_to_loopback($host)
# Resolves one hostname and checks whether every resolved address is loopback-safe.
# Input: canonical host string.
# Output: boolean true when all resolved IPs are loopback addresses.
sub _host_resolves_only_to_loopback {
    my ( $self, $host ) = @_;
    return 0 if !defined $host || $host eq '';
    my @ips = $self->_resolve_host_ips($host);
    return 0 if !@ips;
    return !grep { !$self->_ip_is_loopback($_) } @ips;
}

# _resolve_host_ips($host)
# Resolves one hostname into canonical IPv4/IPv6 literal strings.
# Input: canonical host string.
# Output: list of canonical IP strings, possibly empty when resolution fails.
sub _resolve_host_ips {
    my ( $self, $host ) = @_;
    return () if !defined $host || $host eq '';
    my ( $err, @results ) = getaddrinfo( $host, undef, { socktype => SOCK_STREAM } );
    return () if $err;
    my @ips;
    my %seen;
    for my $result (@results) {
        next if ref($result) ne 'HASH';
        my $family = $result->{family};
        my $addr = $result->{addr};
        my $ip;
        if ( defined $family && $family == AF_INET ) {
            my ( undef, $packed_addr ) = unpack_sockaddr_in($addr);
            $ip = inet_ntoa($packed_addr);
        }
        elsif ( defined $family && $family == AF_INET6 ) {
            my ( undef, $packed_addr ) = unpack_sockaddr_in6($addr);
            $ip = inet_ntop( AF_INET6, $packed_addr );
        }
        $ip = $self->_canonical_ip($ip);
        next if $ip eq '';
        next if $seen{$ip}++;
        push @ips, $ip;
    }
    return @ips;
}

# _canonical_ip($value)
# Normalizes one IPv4/IPv6 literal into a comparable canonical string.
# An IPv4-mapped IPv6 address (::ffff:127.0.0.1, in whatever spelling
# the operating system hands a dual-stack peer back) is that IPv4
# address, judged from the packed bytes - ten zero bytes, two 0xff
# bytes, then the address - never from a spelling one platform's
# inet_ntop chooses and another does not (issue 573, cell 85: the
# peer judgement must read a mapped loopback peer as loopback and a
# mapped LAN peer as the LAN address it is, on every leg). The
# deprecated IPv4-compatible form is not mapped and is left as the
# IPv6 address it spells, so nothing but the one mapped prefix is
# widened. ::1 in any spelling canonicalises through inet_pton and
# inet_ntop alike.
# Input: raw IP string.
# Output: canonical IP string or the original value when it is not an IP literal.
sub _canonical_ip {
    my ( $self, $value ) = @_;
    return '' if !defined $value;
    $value =~ s/^\s+//;
    $value =~ s/\s+$//;
    return '' if $value eq '';
    if ( $value =~ /\A(?:\d{1,3}\.){3}\d{1,3}\z/ ) {
        return $value;
    }
    if ( $value =~ /:/ ) {
        my $packed = Socket::inet_pton( AF_INET6, $value );
        return lc $value if !defined $packed;
        return inet_ntoa( substr( $packed, 12 ) )
          if length($packed) == 16
          && substr( $packed, 0, 12 ) eq ( "\0" x 10 ) . "\xff\xff";
        return lc( inet_ntop( AF_INET6, $packed ) );
    }
    return lc $value;
}

# _ip_is_loopback($ip)
# Reports whether one canonical IP literal is loopback-only.
# Input: canonical IPv4/IPv6 literal string.
# Output: boolean true for 127.0.0.0/8 with valid 0-255 octets or ::1; strings
# with out-of-range octets such as 127.0.0.999 are not treated as loopback.
sub _ip_is_loopback {
    my ( $self, $ip ) = @_;
    return 0 if !defined $ip || $ip eq '';
    return 1 if $ip =~ /\A127(?:\.(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}\z/;
    return 1 if $ip eq '::1' || $ip eq '0:0:0:0:0:0:0:1';
    return 0;
}

# ip_is_loopback($ip)
# Reports whether one remote address is a loopback address under the
# house IP semantics: the address is canonicalized first, then judged
# by _ip_is_loopback (the whole 127.0.0.0/8 range with strict octets,
# plus ::1 in both spellings). An undefined or empty address is not
# loopback, so a caller holding an address it failed to obtain fails
# closed. This is the IP counterpart to host_is_local_alias: a peer
# address is a kernel-supplied IP literal, never a name, so the alias
# and SAN semantics of the name check have no part in deciding it.
# Input: remote address string or undef.
# Output: boolean true when the address is loopback.
sub ip_is_loopback {
    my ( $self, $ip ) = @_;
    return $self->_ip_is_loopback( $self->_canonical_ip($ip) );
}

# _password_hash($username, $password, $salt)
# Derives the legacy single-round SHA-256 password hash for a user. Retained
# only so pre-existing helper records created before password stretching keep
# verifying; new records use the PBKDF2 scheme instead.
# Input: username string, password string, salt string.
# Output: hash string.
sub _password_hash {
    my ( $self, $username, $password, $salt ) = @_;
    return sha256_hex( join ':', map { _credential_bytes($_) } $salt, $username, $password );
}

# _credential_bytes($value)
# A hash takes bytes. A password stored from the CLI is UTF-8
# bytes; the same password at the login form is characters the
# request boundary decoded, which locked a cafe helper out and
# died wide on a Chinese one, unknown user included. Flagged
# text is UTF-8 bytes exactly once; bytes stand untouched, so
# every standing record verifies as it was written.
sub _credential_bytes {
    my ($value) = @_;
    return $value if !defined $value;
    return utf8::is_utf8($value) ? encode( 'UTF-8', $value ) : $value;
}

# _pbkdf2_hmac_sha256_hex($password, $salt, $iterations)
# Stretches a password with PBKDF2-HMAC-SHA256 (RFC 2898). The 32-byte SHA-256
# output equals the derived-key length, so exactly one output block is needed.
# Uses the optional OpenSSL-backed XS adapter when compatible; otherwise preserves
# the established Digest::SHA implementation.
# Input: password string, salt string, positive iteration count.
# Output: 64-character lowercase hex string of the derived key.
sub _pbkdf2_hmac_sha256_hex {
    my ( $password, $salt, $iterations ) = @_;
    $password = _credential_bytes($password);
    $salt     = _credential_bytes($salt);
    my $native = Developer::Dashboard::Crypto::PBKDF2->derive_sha256(
        password   => $password,
        salt       => $salt,
        iterations => $iterations,
    );
    return $native if defined $native;

    my $u      = hmac_sha256( $salt . pack( 'N', 1 ), $password );
    my $result = $u;
    for ( 2 .. $iterations ) {
        $u = hmac_sha256( $u, $password );
        $result ^= $u;
    }
    return unpack( 'H*', $result );
}

# _secure_compare($left, $right)
# Compares two strings in length-constant time so password-hash verification
# does not leak how many leading characters matched through timing. Delegates
# to the CPAN-audited String::Compare::ConstantTime rather than hand-rolling
# the XOR loop (DD-614), reducing the custom security-sensitive surface this
# project has to maintain and re-verify itself.
# Input: two strings (either may be undef).
# Output: boolean true only when both are defined, equal length, and identical.
sub _secure_compare {
    my ( $left, $right ) = @_;
    return 0 if !defined $left || !defined $right;
    return String::Compare::ConstantTime::equals( $left, $right ) ? 1 : 0;
}

1;

__END__

=head1 NAME

Developer::Dashboard::Auth - local auth and trust-tier handling

=head1 SYNOPSIS

  my $auth = Developer::Dashboard::Auth->new(files => $files, paths => $paths);
  my $user = $auth->verify_user(username => 'mvu', password => 'example-pass-123');

=head1 DESCRIPTION

This module implements the local-first trust model for Developer Dashboard.
Loopback requests using loopback-local IPs such as C<127.0.0.1> or C<::1>,
explicitly configured local alias names, or the well-known hostnames
C<localhost>, C<localhost.localdomain>, C<localhost6>, and
C<localhost6.localdomain6> can be treated as trusted admin access, while
all other requests authenticate through file-backed helper user records.

DNS-rebinding protection: hostnames that merely resolve to loopback addresses
via DNS are NOT granted admin trust.  Only the well-known local-machine
aliases listed above, configured C<extra_loopback_hosts>, and literal loopback
IPs are accepted.  This prevents an attacker-controlled hostname that resolves
to C<127.0.0.1> from gaining admin access over a loopback connection.

Helper passwords are stored stretched with PBKDF2-HMAC-SHA256 and each record
carries its own scheme label and iteration work factor. Helper records written
before stretching was introduced used a single-round salted SHA-256 hash and
are still accepted, so tightening the scheme never locks out an established
helper user; when the owner of such a record next logs in successfully, the stretched rehash is attempted under the account lock after a re-read; that upgrade is best effort where storage alone refuses, a storage failure leaving the original standing, warned, to upgrade on a later login; a record changed or vanished in the derivation window refuses that login whole, never a success carrying a session bound to the old epoch, and a fresh login judges the record as it stands. The record is re-read just
before that write, and before an epoch backfill alike: a rotation,
revocation or removal landing during the derivation refuses the stale
write and the login whole, no user authenticated, a missing or
invalid epoch carrying nothing past it. A modern record already
carrying its epoch takes no login
write, so every login - one that would mint a session and a backfill
storage refused alike - is judged once more
at the end, whole and exact apart from the username written inside
it, against the effective record as it stands then: changed,
vanished, a nearer copy appearing, or storage that can no longer
judge it all refuse the login, never a born-dead success. That final
re-read is lockless, as every reader is, and it is the judgement
point - an incident landing after it cuts the new session on its
first request, exactly as one landing just after the redirect would. One account lock in the auth directory of the last visible
root normally serialises the account writers that take it - add, rotation, removal,
named revoke and the login writes - with derivations outside it, so
successful rotations fully under that lock do not interleave their
per-copy renames. Where that lock open is refused, or the home auth directory never stood and cannot be made, a read-only
home, and every copy can be judged with none standing in the refused
layer, an add, rotation or removal degrades to each standing layer's
own lock held together; a layered or unjudgeable account still fails
loud whole, and a named revoke and the login writes stay strict.
A layered account can still split: the bulk
per-copy fallback or a degraded writer can land beside a home-lock
writer - degraded writers serialise against each other and the bulk
fallback, not against a holder of the home lock itself - and a partial
failure or a crash between renames can leave copies split. Readers never take it:
a check mid-rotation can see the effective copy new and a deeper
one old transiently. Chains whose last root differs are not
serialised against each other.

New and existing PBKDF2 helper-password hashes use 210,000 HMAC-SHA256 rounds.
When the compiled Dashboard XS extension and a compatible system
C<libcrypto> are available, the derivation is performed by OpenSSL's one-shot
PBKDF2 routine. This does not change stored hashes, salts, iteration counts,
or comparisons. Unsupported wide-character inputs and unavailable native
crypto use the existing Digest::SHA loop, so authentication behaviour remains
compatible across platforms.

=head1 METHODS

=head2 new

Construct an auth manager.

=head2 trust_tier, add_user, verify_user, get_user, list_users, remove_user, login_page, helper_users_enabled

Manage trust decisions, helper users, and login UI.

=head2 session_stands, revoke_sessions, revoke_all_sessions

Issue 573 session revocation. Every account record written since issue 573
carries an unpredictable session epoch, minted fresh on every C<add_user>
and backfilled into a legacy record at its next successful login, the login
refused if that write fails, and copied into each session at issue; C<session_stands> judges a session against the account as it
stands now and fails closed on a missing account or epoch or a corrupt record - the name the record was read from is its identity, the username written inside it ignored on every read and repaired by none, so a hand-edited record naming another helper, or none, logs in as its own name on its own password and never mints a session born dead - so rotation,
removal and username reuse cut issued sessions on their next request.
C<session_stands> fails closed for request checks; its optional C<strict>
argument makes an unreadable account error visible to the session-listing
command instead of silently omitting a row.
C<revoke_sessions> cuts one user by bumping every visible layered copy of
the account in place, each with its own fresh epoch and the password
unchanged, so a project-context revoke cuts the inherited session at home
too and no copy is created where none stood. Revocation, password rotation and removal act over every copy in the
visible chain only - the layers this process discovered; another chain,
under a different home, layer set or installation this process cannot
see, keeps its old password and its old sessions standing until the
command is run in that chain itself. It dies in words for an
unknown user or any copy it could not cut. C<remove_user> unlinks the lowest-precedence
copy first, in reverse lookup order, and stops at the first refusal, so a failed removal never
resurrects an older record, its password or its sessions; C<revoke_all_sessions>
attempts every account name the reachable roots enumerate, best effort, discovery included: a faulty config overlay is excluded, never followed, and named in the loud non-zero failure while the healthy base accounts are still cut, and an unjudgeable C<.git> outside the home ends the tolerant climb - no project, the home layer alone, never an outer project, the dropped accounts unnamed - nothing in the failures certified cut, and
returns the failures for the caller to report non-zero - a layer
discovery cannot judge and a standing users root it could not open
among them, the accounts behind either remain uncut when storage
recovers, so the operator must restore storage and rerun the revoke
in that same layer context (an absent root stays quiet); where the
home-end account lock itself cannot be taken, that failure is
collected likewise and each reachable copy is attempted under a
lock in its own layer, a copy whose own lock will not stand skipped
and named, never a false cut. Named
revoke, login and the session check stay strict. Cannot-tell is never absent in any of these seats: ENOENT
with no name standing alone is absence, a dangling name included in
cannot-tell at the final name and at any ancestor above it - absence is
judged up the chain to the first name that stands - so an account copy
or a users root storage cannot judge
fails the shared check closed, never lets a login fall through to a deeper
old password, and makes a revoke, a removal and C<--all> loud rather than
certifying a copy a file test skipped; a failed directory enumeration is
never an empty root, and an epoch that is no epoch at all - missing,
empty, or a reference a hand edit or a torn write left - is backfilled
at login: storage alone refusing that write beside the record
standing exact is the login route's named 500, a record changed,
vanished or unjudgeable in the window is no user and the generic
refused login, rather than minting
a session born dead or authenticating the stale record; a plain number is a standing epoch like any
other defined non-empty plain value, left as it stands and judged
like one. Layer discovery for the account and
session roots is no bypass and bricks nothing else: a layer or project
C<.git> marker storage cannot judge, or standing dangling, dies loud at
those roots alone, so an unrelated command still runs beside it, a
looped or dangling home included.
Rotation is in place only, never a shadow: every copy that stands is
rewritten best effort across the copies then loud, a copy that cannot be
judged or rewritten named and left as it stood, none created, a new account alone landing in the write root,
so a project rotation cuts the home session and old password at home and
a home-only removal afterwards reaches everything in the visible
chain; neither listing drops
a corrupt record or a root it cannot open in silence, an unknown removal
and an extra argument on any auth action are loud, and the session
recheck path resolves its roots read-only, ensuring no directory. A login that upgrades a legacy record or backfills an epoch
writes the file the account was read from, so the first login after upgrade
keeps the account in its own layer, and no account read handle is held open
at the rename a record is stored through. The epoch is credential material
and is never printed.

=head2 host_is_local_alias

Report whether one host value is an explicitly trusted local name for this
machine: a numeric loopback literal, a configured local-only alias, or a
well-known localhost hostname. The loopback-admin trust check and the web
layer's cross-site Origin/Referer defense share this method so both apply
identical alias name semantics. This method judges the name only, a numeric
port stripped before comparison: the web layer's cross-site check adds its own
port judgement on top, so a trusted name on another port is not this
dashboard there, while the trust tier pairs the name with the remote
address instead.

=head2 ip_is_loopback

Report whether one remote address is a loopback address under the house IP
semantics (127.0.0.0/8 with strict octets, plus ::1 in both spellings), after
canonicalization; an undefined or empty address is not loopback. This is the
IP counterpart to host_is_local_alias, for callers holding a kernel-supplied
peer address rather than a name.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module owns helper-user authentication. It stores helper users in the runtime, verifies passwords, renders login-page state, and applies the access rules that distinguish local admin access from helper-user access for non-loopback clients.

=head1 WHY IT EXISTS

It exists because authentication policy should not be scattered across route code. Centralizing helper-user verification and login-page behavior keeps the auth boundary explicit and makes it possible to test the outsider-versus-helper rules directly.

=head1 WHEN TO USE

Use this file when changing helper password requirements, login-page messaging, user storage, or the verification logic that decides whether a submitted helper login is valid.

=head1 HOW TO USE

Construct it with the runtime file and path registries, then use methods such as C<add_user>, C<verify_user>, C<list_users>, and C<login_page>. Route handlers should call into this module instead of parsing auth data themselves.

=head1 WHAT USES IT

It is used by the web app login flow, by CLI helper-user administration commands, by session/bootstrap logic that decides whether outsider access should be challenged, and by focused auth regression tests.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Auth -e 1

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
