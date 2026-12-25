package Developer::Dashboard::PageStore;

use strict;
use warnings;

our $VERSION = '6.59';
use utf8;

use Config ();
use Encode qw(decode encode FB_CROAK FB_DEFAULT LEAVE_SRC);
use Cwd qw(abs_path);
use Digest::SHA qw(sha256_hex);
use Fcntl qw(:DEFAULT :mode :flock);
use File::Find ();
use File::Spec;
use File::Basename qw(basename dirname);
use Unicode::Normalize qw(NFC);
use URI::Escape qw(uri_escape uri_unescape);
use Time::HiRes ();
use IO::Handle ();
use bytes ();

use Developer::Dashboard::Codec qw(encode_payload decode_payload);
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PathIdentity qw(_resolve_symlinks);
use Developer::Dashboard::Platform qw(is_windows);
use Developer::Dashboard::PathsRegistryArg qw(require_paths_arg);

# _nofollow_flag()
# Resolves the no-follow open flag: O_NOFOLLOW where the platform provides the
# macro, otherwise 0 so path-based fallback opens still work on such runtimes.
# Looked up at call time so a platform without the macro can be modelled.
# Input: none.
# Output: integer open flag.
sub _nofollow_flag {
    my $flag = eval { Fcntl->can('O_NOFOLLOW')->() };
    return $flag ? $flag : 0;
}

my $NOFOLLOW = _nofollow_flag();

# new(%args)
# Constructs the page persistence and token transport store.
# Input: paths object.
# Output: Developer::Dashboard::PageStore object.
sub new {
    my ( $class, %args ) = @_;
    my $paths = require_paths_arg(%args);
    return bless { paths => $paths }, $class;
}

# page_file($id)
# Resolves the on-disk file path for a saved page id.
# Input: page id string.
# Output: page file path string.
sub page_file {
    my ( $self, $id ) = @_;
    die 'Missing page id' if !defined $id || $id eq '';
    return File::Spec->catfile( $self->{paths}->dashboards_root, $self->_validated_page_id($id) );
}

# canonical_page_id($id)
# Names one saved page as it stands on disk: the validated relative
# id, NFC UTF-8 bytes, whatever spelling arrived. Callers that
# answer for a stored page - the autosave acknowledgement above
# all - name this, never the spelling typed, so the id and the
# href beside it open the file that was written.
# Input: page id string, optionally already prefixed with /app/.
# Output: relative bookmark id bytes, or dies with Invalid page id.
sub canonical_page_id {
    my ( $self, $id ) = @_;
    return $self->_validated_page_id($id);
}

# save_page($page)
# Persists a page document as canonical instruction text.
# Input: page hash reference or Developer::Dashboard::PageDocument object.
# Output: written page file path.
sub save_page {
    my ( $self, $page ) = @_;
    if ( ref($page) ne 'Developer::Dashboard::PageDocument' ) {
        $page = Developer::Dashboard::PageDocument->from_hash($page);
    }

    my $id = $page->as_hash->{id};
    die 'Saved pages require an id' if !defined $id || $id eq '';
    my $validated = $self->_validated_page_id($id);
    # Issue 661: NFC inside the file as well as in its name, so a
    # loaded document never answers with the NFD spelling typed.
    # Only the composition changes - a prefix or any other part
    # of the spelling stands as the author wrote it.
    $page->{id} = _nfc_id_spelling($id);
    return $self->_write_saved_page(
        $self->{paths}->dashboards_root,
        $validated,
        $page->canonical_instruction,
    );
}

# _bounded_page_mode($old_mode)
# The mode a saved page may carry across the atomic rename: no
# special bit and no world write ever ride onto the new file,
# whatever the standing page held, and the owner can always read
# and write it back. Other sharing bits stand as they were.
# Input: standing stat mode. Output: bounded mode.
sub _bounded_page_mode {
    my ($mode) = @_;
    return ( $mode & 0777 & ~0002 ) | 0600;
}

# _sync_best_effort($fh)
# Flushes one handle to disk where the platform can, never failing
# the save: a sync answering EIO, or no sync at all, leaves the
# rename exactly as durable as it was before issue 628.
# Input: filehandle. Output: none.
sub _sync_best_effort {
    my ($fh) = @_;
    return if !$fh;
    eval { $fh->sync; 1 };
    return;
}

my %WINDOWS_UNREAD_NAMED;

# _name_windows_unread($check, $reason)
# Issue 628, Hugo L1: a Windows safety check whose answer is
# unread is named, never passed in silence. Once per check per
# process, so a missing module does not warn on every save.
# This warning road is the link count alone, where the rename
# never writes through a hardlink; reparse unread fails closed
# in _windows_reparse.
# Input: check name, failure text. Output: none.
sub _name_windows_unread {
    my ( $check, $reason ) = @_;
    return if $WINDOWS_UNREAD_NAMED{$check}++;
    $reason = defined $reason ? "$reason" : '';
    $reason =~ s/\s+/ /g;
    $reason =~ s/\A\s+|\s+\z//g;
    warn "Windows $check check unread and unavailable: could not read it"
      . ( length $reason ? " ($reason)" : '' ) . "\n";
    return;
}

# _windows_link_count($file)
# Number of names a Windows file holds, from the handle itself:
# Perl's stat nlink is not that answer on every Windows build.
# The HANDLE is pointer sized, so the prototype follows ptrsize:
# Q on 64-bit, N on 32-bit. A hard-coded Q fails the import on
# 32-bit Windows and the hardlink refusal goes silent; a
# hard-coded N truncates a 64-bit handle.
# Input: file path. Output: link count, or undef where unread.
sub _windows_link_count {
    my ($file) = @_;
    my $count = eval {
        require Win32::API;
        require Win32API::File;
        open my $fh, '<:raw', $file or die;
        my $handle = Win32API::File::GetOsFHandle($fh);
        my $prototype = ( $Config::Config{ptrsize} || 8 ) == 4 ? 'NP' : 'QP';
        my $api = Win32::API->new( 'kernel32', 'GetFileInformationByHandle', $prototype, 'I' ) or die;
        my $info = "\0" x 52;
        my $ok = $api->Call( $handle, $info );
        close $fh;
        die if !$ok;
        unpack( 'V', substr( $info, 40, 4 ) );
    };
    my $reason = $@;
    if ( !defined $count || $count < 1 ) {
        _name_windows_unread( 'link count', $reason );
        return undef;
    }
    return $count;
}

# _windows_reparse($path)
# True where a Windows path is a reparse point (a junction or a
# symbolic link), judged by its attributes, never its spelling.
# Issue 628, Hugo re-scan L1: fail closed. An unread answer for
# a path the caller has seen standing refuses the save in words,
# every occurrence - a warning once per process left later saves
# proceeding silent past a possible junction. The caller judges
# only existing ancestors, so a folder not yet created is never
# bricked here. A long absolute Windows path carries the extended
# prefix, without which the plain call can answer unread past 260
# characters; anything still unread refuses rather than guesses.
# Input: path. Output: boolean, or death where unread.
sub _windows_reparse {
    my ($path) = @_;
    my $attrs = eval {
        require Win32::API;
        my $acp_api = Win32::API->new( 'kernel32', 'GetACP', '', 'N' ) or die;
        my $acp = $acp_api->Call();
        die "Windows ANSI code page is unreadable\n"
          if !defined $acp || $acp !~ /\A\d+\z/ || $acp < 1;
        my $api = Win32::API->new( 'kernel32', 'GetFileAttributesW', 'P', 'I' ) or die;
        my $encoding = $acp == 65001 ? 'UTF-8' : "cp$acp";
        my $path_bytes = utf8::is_utf8($path)
          ? encode( $encoding, $path, FB_CROAK | LEAVE_SRC )
          : $path;
        my $text = decode( $encoding, $path_bytes, FB_CROAK | LEAVE_SRC );
        if ( length($text) >= 260 && $text !~ m{\A\\\\\?\\} ) {
            my $win = $text;
            $win =~ s{/}{\\}g;
            $text = '\\\\?\\UNC\\' . substr( $win, 2 ) if $win =~ m{\A\\\\[^\\]};
            $text = '\\\\?\\' . $win if $win =~ m{\A[A-Za-z]:\\};
        }
        $api->Call( encode( 'UTF-16LE', $text ) . "\0\0" );
    };
    if ( !defined $attrs || $attrs == 0xFFFFFFFF ) {
        die "Windows reparse attributes unread: could not read the attributes of a standing folder, so the save was refused rather than risk a junction\n";
    }
    return ( $attrs & 0x400 ) ? 1 : 0;
}

# _sweep_staging_orphans($root)
# Issue 628, Ryan's ruling: at startup, a staging home older than
# 24 hours is swept, so typed content a terminated writer left is
# never retained for ever. Marker-bound by the product's own
# contract: only a directory whose marker carries the writer's
# exact bytes, holding nothing but the marker and the pending
# page, owned by this user and aged past the bound on every clock
# it carries, is claimed. An unmarked or spoofed shape, a young
# staging and a live writer all stand; a symlinked pending page is
# unlinked as a link, never followed. Both homes are read: beside
# the root, and the fallback inside the tree.
# Input: dashboards root. Output: none.
sub _sweep_staging_orphans {
    my ( $self, $root ) = @_;
    return if !defined $root || !-d $root;
    my $bound = time - 24 * 60 * 60;
    my @candidates;
    my $real_root = abs_path($root) || $root;
    if ( opendir my $dh, dirname($real_root) ) {
        push @candidates,
          map { File::Spec->catdir( dirname($real_root), $_ ) }
          grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh;
    }
    File::Find::find(
        {   no_chdir => 1,
            wanted   => sub {
                return if !-d $File::Find::name || -l $File::Find::name;
                push @candidates, $File::Find::name if $File::Find::name ne $root;
            },
        },
        $root );
    my %seen;
    for my $dir (@candidates) {
        next if $seen{$dir}++ || -l $dir || !-d $dir;
        my $marker  = File::Spec->catfile( $dir, '.dd-staging-home' );
        my $pending = File::Spec->catfile( $dir, 'pending' );
        next if -l $marker || !-f $marker;
        open my $mfh, '<:raw', $marker or next;
        local $/;
        my $content = <$mfh> // '';
        close $mfh;
        next if $content ne "staging\n";
        opendir my $dh, $dir or next;
        my @entries = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh;
        next if grep { $_ ne '.dd-staging-home' && $_ ne 'pending' } @entries;
        my @dir_stat = lstat $dir;
        next if !@dir_stat;
        next if !is_windows() && $dir_stat[4] != $>;
        my $newest = $dir_stat[9];
        for my $path ( $marker, $pending ) {
            my @stat = lstat $path;
            $newest = $stat[9] if @stat && $stat[9] > $newest;
        }
        next if $newest >= $bound;
        unlink $pending;
        unlink $marker;
        rmdir $dir;
    }
    return;
}

# page_revision($text)
# Issue 627: the revision an editor carrier is judged against is
# the hash of the page bytes standing on disk, so it needs no
# counter to keep true - a legacy post, an external edit and a
# restart all move it by moving the page itself, and a tab loaded
# before any of them is stale in fact. Text in, hex out; the
# absent page is named by the caller, never a hash of nothing.
# Input: page text string. Output: 64 hex characters.
sub page_revision {
    my ( $self, $text ) = @_;
    $text = '' if !defined $text;
    return sha256_hex( utf8::is_utf8($text) ? encode( 'UTF-8', $text ) : $text );
}

# saved_page_revision($id)
# The revision standing for one saved page, or undef where no
# page stands. A page that stands but cannot be read dies, as
# loading it would: unreadable is never absent, or an editor
# served over it could overwrite what nobody could show it.
# Input: page id string. Output: revision hex, or undef.
sub saved_page_revision {
    my ( $self, $id ) = @_;
    return if !defined $id || $id eq '';
    return if !$self->_existing_page_file($id);
    return $self->page_revision( $self->read_saved_entry($id) );
}

# _ordering_state_file($validated_id)
# One small state file per page, beside the dashboards root and
# never inside it, so no state file can list as a saved page and
# no valid bookmark id is invalidated or hidden by the spelling.
# The file is named by the hash of the validated id: ids carry
# slashes, dots and any length the page tree holds, and none of
# that may shape a path here. The same file is the per-page lock.
# Input: validated page id. Output: state file path, or undef
# where the ordering home cannot be made at all.
sub _ordering_state_file {
    my ( $self, $id ) = @_;
    my $dir = File::Spec->catdir( dirname( $self->{paths}->dashboards_root ), 'page-ordering' );
    my $made = eval { $self->{paths}->ensure_dir($dir); 1 };
    return if !$made || !-d $dir;
    return File::Spec->catfile( $dir,
        sha256_hex( utf8::is_utf8($id) ? encode( 'UTF-8', $id ) : $id ) . '.state' );
}

# save_page_with_ordering($page, $ordering)
# Issue 627: one editor save, judged and written under the
# per-page lock, so two processes off one base cannot both pass
# the check before either writes - exactly one is sequenced and
# the other is refused, never both acked and never a torn page.
# The lock covers the check and the write alone, never any page
# CODE, which runs after the answer is settled.
#
# $ordering is undef for the legacy road - a direct post carrying
# no ordering saves whole as it always did, under the same lock,
# and advances what editors are judged against by moving the
# page bytes themselves - or a hash of base (the revision the
# editor was served or last acked, or 'absent'), editor (one
# token per served editor), started and carrier (that editor's
# own sequence: when its script started, then a counter every
# carrier it makes advances, so its carriers order among
# themselves however the network delivers them).
#
# An ordered carrier lands where the page is absent (a create,
# or a rename to an absent name), where its base is the revision
# standing (the ordinary road), where its own text already
# stands byte for byte (a duplicate delivery, idempotent, the
# disk and the sequence left exactly as they stood), or where
# the standing bytes are this same editor's own earlier carrier
# and this carrier is sequenced after it - an ack lost on the
# wire, a submit nobody answered, never turns the user's next
# edit into a false conflict against their own text, while the
# same editor's older carrier delivered late is refused. The
# state file names that last editor carrier and the revision it
# left, and it is believed only while that revision still
# stands, so a legacy or external move voids it whole. A forged
# future sequence can wedge only the editor token it names; a
# fresh editor judges by base alone.
# Input: page document, ordering hash or undef.
# Output: (1, revision left standing) or (0, undef) on conflict.
sub save_page_with_ordering {
    my ( $self, $page, $ordering ) = @_;
    if ( ref($page) ne 'Developer::Dashboard::PageDocument' ) {
        $page = Developer::Dashboard::PageDocument->from_hash($page);
    }
    my $id = $page->as_hash->{id};
    die 'Saved pages require an id' if !defined $id || $id eq '';
    my $validated = $self->_validated_page_id($id);

    # Issue 627 with 661: settle the NFC id before the content
    # is made, exactly as save_page settles it before writing.
    # Judged the other way round, the duplicate check and the
    # acked revision hashed an NFD BOOKMARK line the disk never
    # held - the editor's next carrier, its duplicate and a
    # lost ack all met a false conflict against its own text.
    # Validation stands first, so a reserved name mints no
    # ordering state at all.
    $page->{id} = _nfc_id_spelling($id);
    my $content = $page->canonical_instruction;

    my $state_file = $self->_ordering_state_file($validated);
    my $lock;
    if ( $state_file && open my $fh, '+>>', $state_file ) {
        if ( flock $fh, LOCK_EX ) {
            $lock = $fh;
        }
        else {
            close $fh;
        }
    }
    if ( $ordering && !$lock ) {

        # No lock, no ordered save. Where the ordering home
        # cannot be made, its state file cannot be opened, or
        # the lock itself is refused, checking the base unlocked
        # would let two same-base processes both pass and both
        # be acked - the exact guarantee this road claims, lost
        # in silence. Fail loud before anything is written, so
        # the standing disk is unchanged and no carrier is ever
        # acked without the lock. There is no degradation path.
        # The legacy road, which checks nothing, stands as it
        # always did.
        die 'Unable to lock page ordering for an ordered save; '
          . "nothing was written\n";
    }
    my $done = eval {
        my $current = $self->_existing_page_file($id)
          ? $self->read_saved_entry($id) : undef;
        if ($ordering) {
            return [ 1, $self->page_revision($current) ]
              if defined $current && $current eq $content;
            if ( defined $current ) {
                my $standing = $self->page_revision($current);
                my $own      = 0;
                if ( $lock && seek $lock, 0, 0 ) {
                    local $/;
                    my $state = <$lock> // '';
                    if ( $state =~ /\A([0-9a-f]{16,64}) ([0-9]{1,15}) ([0-9]{1,9}) ([0-9a-f]{64})\n?\z/ ) {
                        my ( $editor, $started, $carrier, $left ) = ( $1, $2, $3, $4 );
                        $own = 1
                          if $left eq $standing
                          && $editor eq $ordering->{editor}
                          && ( $ordering->{started} > $started
                            || ( $ordering->{started} == $started
                                && $ordering->{carrier} > $carrier ) );
                    }
                }
                return [ 0, undef ] if $ordering->{base} ne $standing && !$own;
            }
        }
        $self->save_page($page);
        my $revision = $self->page_revision($content);
        if ($lock) {

            # The sequence stands in the file before the lock
            # goes, so the next process judges by what this save
            # left. A legacy save clears it: the standing bytes
            # are no editor's carrier. A state write that fails
            # costs only the own-carrier road - the base revision
            # still guards every editor - so it never fails a
            # save the disk already holds.
            eval {
                seek $lock, 0, 0;
                truncate $lock, 0;
                print {$lock} join( ' ', $ordering->{editor}, $ordering->{started},
                    $ordering->{carrier}, $revision ) . "\n"
                  if $ordering;
                $lock->flush if $lock->can('flush');
                1;
            };
        }
        return [ 1, $revision ];
    };
    my $error = $@;
    close $lock if $lock;
    die $error if !$done;
    return @$done;
}

# _write_saved_page($root, $id, $content)
# Replaces one saved page only with content already written whole
# beside it. Issue 612: opening the bookmark itself with O_TRUNC
# and checking neither print nor close meant a write that failed
# part way - a full disk, a file size limit - returned the pathname
# as success over a truncated file, and Play rendered the in-memory
# page as if it stood saved. The staging file takes the same
# containment and no-follow open as the page, in the page's own
# directory; a failed write or close dies with the staging file
# removed and the previous bookmark untouched, and only a whole
# staging file is renamed into place. A symlinked leaf is refused
# outright, as the no-follow open refused it before. The staging
# basename is short and carries none of the bookmark id, so a
# valid long id that saved directly still saves under a component
# length limit. It stands in a staging directory beside the
# dashboards root, outside every scanned tree: a staging file,
# whole at the rename moment or left by a terminated writer,
# never surfaces as a saved page, and no id master accepted is
# invalidated or hidden either, because the staging home is not
# a spelling inside the tree at all. Beside the root keeps the
# rename on the one filesystem in any ordinary layout.
# Input: dashboards root, validated relative page id, content string.
# Output: written page file path.
my $_saved_page_staging_seq = 0;

sub _write_saved_page {
    my ( $self, $root, $id, $content ) = @_;
    $content = encode( 'UTF-8', $content ) if defined $content && utf8::is_utf8($content);
    my $file = File::Spec->catfile( $root, $id );
    # The whole path, not only its components: legal components
    # can still stand past what the filesystem holds, and the
    # mkdir that met that died carrying the absolute path whole
    # to the browser. The platform limit where it names one
    # (4096 on Linux, 1024 on macOS), a plain bound where it
    # does not, judged before anything is stat-ed or created.
    # Windows names 260 there while long paths stand enabled on
    # the machines here, so it takes the plain bound instead.
    my $path_limit = is_windows() ? 1024
      : ( eval { require POSIX; POSIX::PATH_MAX() } || 1024 );
    die 'Invalid page path'
      if ( is_windows() ? length($file) : bytes::length($file) ) >= $path_limit;
    $self->_assert_page_path_contained( $file, root => $root, for_write => 1 );
    die 'Invalid page path' if -l $file || -d $file;

    # A path the tree cannot hold is a refusal in words, never a
    # death carrying a filesystem path: a component past the 255
    # the filesystems here allow (bytes on POSIX, characters on
    # Windows), or a standing page file where a folder would have
    # to stand. Judged before anything is created, so the previous
    # bookmark and the tree stand whole.
    my @components = split m{[/\\]}, $id;
    die 'Invalid page path'
      if grep { ( is_windows() ? length($_) : bytes::length($_) ) > 255 } @components;
    if ( is_windows() ) {
        # A spelling Windows would alias or swallow is refused in
        # words, never renamed over a standing page in silence: a
        # trailing dot or space, a stream or device colon, the
        # other reserved characters, and a reserved device name.
        die 'Invalid page path'
          if grep { /[:*?"<>|]/ || /[. ]\z/ || /\A(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|\z)/i }
          @components;
    }
    my $ancestor = $root;
    for my $component ( @components[ 0 .. $#components - 1 ] ) {
        $ancestor = File::Spec->catdir( $ancestor, $component );
        die 'Invalid page path' if ( -e $ancestor || -l $ancestor ) && !-d $ancestor;
        die 'Invalid page path'
          if is_windows() && -e $ancestor && _windows_reparse($ancestor);
    }
    # Read-only and hardlinked pages are refused in words before
    # anything is staged (Ryan, 19 Dec 2026): mode bits, not -w,
    # so root is refused too, and a page with another name is
    # never replaced under one name and left stale under the other.
    if ( my @standing = stat $file ) {
        die "Saved page is read-only and was not overwritten\n"
          if !( $standing[2] & 0200 );
        my $links = is_windows() ? _windows_link_count($file) : $standing[3];
        die "Saved page is hardlinked under another name and was not overwritten\n"
          if defined $links && $links > 1;
    }

    $self->{paths}->ensure_dir( dirname($file) );

    # The staging home is derived from the root as it stands on
    # disk, never from its spelling: a root written with a
    # trailing dot or slash is the same directory, and a name
    # built from the root basename would overflow beside a long
    # root and die beside a file already standing at that one
    # fixed name. Each write takes its own short sibling
    # directory, claimed by mkdir alone, outside every scanned
    # tree, and removed once the rename lands.
    my $real_root = abs_path($root) || $root;
    my @old = stat $file;
    # Sibling first; a read-only parent or a crossed device
    # (EXDEV) falls back to staging in the page's own directory,
    # the same filesystem by construction, so no layout kills a
    # save the direct write made. Each claim is mkdir alone and
    # chmodded past any umask; any failure removes what it claimed.
    my $attempt = sub {
        my ($home) = @_;
        my $staging_root;
        for ( 1 .. 100 ) {
            $staging_root = File::Spec->catdir( $home,
                sprintf '.dd-staging-%s-%s-%s', $$, time, ++$_saved_page_staging_seq );
            last if mkdir( $staging_root, 0700 );
            $staging_root = undef;
        }
        return ( 0, "Unable to stage saved page: $!\n" ) if !$staging_root;
        chmod 0700, $staging_root;
        # A marker names this a staging home, never its spelling:
        # discovery prunes a marked directory whole (the fallback
        # home stands inside the scanned tree), while a valid page
        # id that merely resembles a staging name carries no
        # marker and lists as it always did.
        my $marker = File::Spec->catfile( $staging_root, '.dd-staging-home' );
        my $marked = eval {
            open my $mfh, '>:raw', $marker or die;
            print {$mfh} "staging\n" or die;
            close $mfh or die;
            chmod 0600, $marker;
            1;
        };
        if ( !$marked ) {
            unlink $marker; rmdir $staging_root;
            return ( 0, "Unable to stage saved page: staging marker could not be written\n" );
        }
        my $staging = File::Spec->catfile( $staging_root, 'pending' );
        my $cleanup = sub { unlink $staging; unlink $marker; rmdir $staging_root; };
        my $done = eval {
            my $fh = $self->_open_saved_page_at(
                root => $staging_root, id => 'pending',
                flags => O_WRONLY | O_CREAT | O_EXCL, mode => 0600,
                create_dirs => 1, staging => 1,
            );
            print {$fh} $content or die "Unable to write saved page: $!\n";
            _sync_best_effort($fh);
            close $fh or die "Unable to write saved page: $!\n";
            1;
        };
        if ( !$done ) { my $e = $@; $cleanup->(); return ( 0, $e ); }
        # Mode settled before the rename, never after: a crash in
        # that window must leave the bookmark readable, whatever
        # umask the writer carried. A shared page keeps its mode
        # and group; a new page stands owner-only.
        if (@old) { chown -1, $old[5], $staging; chmod( _bounded_page_mode( $old[2] ), $staging ); }
        else { chmod 0600, $staging; }
        if ( !rename $staging, $file ) {
            my $e = "$!"; my $exdev = $!{EXDEV} ? 1 : 0;
            $cleanup->();
            return ( 0, "Unable to write saved page: $e\n", $exdev );
        }
        if ( sysopen my $dfh, dirname($file), O_RDONLY ) {
            _sync_best_effort($dfh);
            close $dfh;
        }
        unlink $marker; rmdir $staging_root;
        return (1);
    };
    my ( $ok, $error, $exdev ) = $attempt->( dirname($real_root) );
    ( $ok, $error ) = $attempt->( dirname($file) ) if !$ok;
    die $error if !$ok;
    if (@old) {
        # A shared page keeps its mode and group across the rename.
        # Owner read always: a 0000 or 0200 page never saves unreadable.
        chown -1, $old[5], $file;
        chmod( _bounded_page_mode( $old[2] ), $file );
    }
    else { $self->{paths}->secure_file_permissions($file); }
    return $file;
}

# load_saved_page($id)
# Loads a saved page definition from disk.
# Input: page id string.
# Output: Developer::Dashboard::PageDocument object.
sub load_saved_page {
    my ( $self, $id ) = @_;
    my $validated = $self->_validated_page_id($id);
    my ( $file, $root ) = $self->_existing_page_file($validated);
    die "Page '$id' not found" if !$file;
    my $instruction = $self->_read_saved_instruction( $file, root => $root, id => $validated );
    my $page = $self->_load_page_instruction( $instruction, id => $validated );
    $page->{id} = $validated if !defined $page->{id} || $page->{id} eq '';
    $page->{meta}{source_kind} = 'saved';
    $page->{meta}{raw_instruction} = $instruction;
    return $page;
}

# _page_is_symlink($file, $mode)
# Checks a saved-page path for a symbolic link on each supported platform.
# Windows Perl does not consistently expose the POSIX Fcntl S_ISLNK macro;
# use its native -l file test there rather than invoking an absent constant.
# SECURITY: On Windows, -l rechecks the live path after lstat, so this result may
# describe a different inode than the supplied $mode snapshot. This is a
# preliminary classification check, NOT an access-control decision: callers
# must rely on later containment checks and the guarded no-follow read.
# Never use this helper alone to authorize access to a pathname.
# Input: existing path and the lstat mode recorded for that path.
# Output: true when the path is a symbolic link.
sub _page_is_symlink {
    my ( $self, $file, $mode ) = @_;
    return is_windows() ? -l $file : S_ISLNK($mode);
}

# _page_is_regular($file, $mode)
# Checks file type without relying on unsupported Windows Fcntl mode macros.
# SECURITY: The Windows -f fallback rechecks the live path after lstat. Its result
# can describe a different inode than the supplied $mode snapshot, just as
# _page_is_symlink can. Neither helper is an independent security gate;
# callers must enforce containment and the guarded read boundary afterwards.
# Input: path and its lstat mode.
# Output: true when the path names a regular file.
sub _page_is_regular {
    my ( $self, $file, $mode ) = @_;
    return is_windows() ? -f $file : S_ISREG($mode);
}

# _nav_fragment_disk_body($file)
# Reads one nav fragment from disk for a cache comparison only. The bytes are
# never returned to a caller: a caller compares them with a body it already
# holds and falls back to the secure read path on any difference, so a swap
# of the file between the open and the read cannot leak outside content. The
# open refuses symlinks where the platform provides O_NOFOLLOW; on any open,
# read or decode failure it returns undef and the caller treats that as a
# miss. The read is bounded to just over the cache's body limit, so a file
# that grew past the limit is a mismatch rather than a large allocation.
# Input: nav fragment file path.
# Output: decoded normalized body string, or undef on any failure.
sub _nav_fragment_disk_body {
    my ( $self, $file ) = @_;
    return if !defined $file || $file eq '';
    my $fh;
    my $opened = eval { sysopen $fh, $file, O_RDONLY | $NOFOLLOW; 1 };
    return if !$opened || !defined $fh;
    my $raw = '';
    my $read = eval { read $fh, $raw, 262145; 1 };
    close $fh;
    return if !$read || !defined $raw;
    return if bytes::length($raw) > 262144;
    my $text = eval { decode( 'UTF-8', $raw, FB_CROAK | LEAVE_SRC ) } || decode( 'UTF-8', $raw, FB_DEFAULT );
    return $self->_normalize_legacy_icon_markup($text);
}

# load_nav_fragment($id)
# Loads a discovered saved nav fragment. Literal HTML returns directly without
# allocating a page document; TT and structured instructions retain the normal
# parsing path and saved-page metadata. Reads still use the no-follow secure
# open boundary, and every call observes current file contents.
# Input: nav/<name>.tt id discovered from a dashboards layer and optional root
# from the scanned configured layers.
# Output: { kind => 'literal', body => $text }, { kind => 'page', page => the
# document }, or undef if the fragment disappeared before opening.
sub load_nav_fragment {
    my ( $self, $id, %args ) = @_;
    my $normalized_id = $self->_validated_page_id($id);
    die 'Invalid nav fragment id' if $normalized_id !~ m{\Anav/.+\.tt\z};

    my ( $file, $root );
    my @initial_stat;
    if ( defined $args{root} ) {
        my $validated_roots = $self->{_validated_nav_roots};
        if ( ref($validated_roots) ne 'HASH' || !$validated_roots->{ $args{root} } ) {
            my @roots = ref( $self->{_page_roots_snapshot} ) eq 'ARRAY'
              ? @{ $self->{_page_roots_snapshot} }
              : $self->{paths}->dashboards_roots;
            die 'Invalid nav fragment root' if !grep { defined $_ && $_ eq $args{root} } @roots;
            $self->{_validated_nav_roots}{ $args{root} } = 1
              if ref($validated_roots) eq 'HASH';
        }
        $root = $args{root};
        $file = File::Spec->catfile( $root, $normalized_id );
        @initial_stat = Time::HiRes::lstat($file);
        return if !@initial_stat;
        die 'Invalid page path' if $self->_page_is_symlink( $file, $initial_stat[2] );
        return if !$self->_page_is_regular( $file, $initial_stat[2] );
    }
    else {
        ( $file, $root ) = $self->_existing_page_file($normalized_id);
        return if !$file;
        @initial_stat = Time::HiRes::lstat($file);
        die 'Invalid page path' if @initial_stat && $self->_page_is_symlink( $file, $initial_stat[2] );
        die 'Invalid page path' if @initial_stat && !$self->_page_is_regular( $file, $initial_stat[2] );
    }

    my $initial_fingerprint = @initial_stat
      ? join( "\0", @initial_stat[ 0, 1, 2, 7, 9, 10 ] )
      : undef;
    my $cache = $self->{_nav_fragment_cache};
    if ( defined $initial_fingerprint && ref($cache) eq 'HASH'
        && ref( $cache->{entries} ) eq 'HASH'
        && exists $cache->{entries}{$file} )
    {
        my $cached = $cache->{entries}{$file};
        if ( ref($cached) eq 'HASH'
          && defined $cached->{fingerprint}
          && $cached->{fingerprint} eq $initial_fingerprint )
        {
            # The stat fingerprint cannot prove the bytes are unchanged: on
            # Windows a same-tick same-size rewrite leaves every fingerprinted
            # field identical, so a stat-only hit serves a stale body. The
            # disk bytes are only compared, never returned, so a file swapped
            # between the open and the read cannot leak content; a mismatch
            # falls through to the secure read path below.
            my $disk_body = $self->_nav_fragment_disk_body($file);
            if ( defined $disk_body && $disk_body eq $cached->{body} ) {
                $self->_assert_page_path_contained( $file, root => $root );
                return { kind => 'literal', body => $cached->{body} };
            }
        }
    }

    my $instruction = $self->_read_saved_instruction( $file, root => $root, id => $normalized_id );
    my $looks_like_nav = $self->_looks_like_raw_nav_fragment($instruction);
    my $has_instruction_header = $instruction =~ /^===\s*[A-Z][A-Z0-9.]*\s*===\s*$/m
      || $instruction =~ /^(?:TITLE|ICON|BOOKMARK|STASH|NOTE|HEAD|HTML|CODE\d+)\s*:/m;

    if ( $looks_like_nav && !$has_instruction_header ) {
        if ( index( $instruction, '[%' ) < 0 ) {
            my @final_stat = Time::HiRes::lstat($file);
            my $final_fingerprint = @final_stat && $self->_page_is_regular( $file, $final_stat[2] )
              ? join( "\0", @final_stat[ 0, 1, 2, 7, 9, 10 ] )
              : undef;
            # A matching final fingerprint is not proof the file is unchanged
            # either: on Windows the file can be rewritten in the same tick
            # between the secure read and this stat. Only cache when the
            # bytes now on disk are the bytes just read.
            my $disk_body = $self->_nav_fragment_disk_body($file);
            $self->_cache_literal_nav_fragment( $file, $final_fingerprint, $instruction )
              if defined $initial_fingerprint && defined $final_fingerprint
              && $initial_fingerprint eq $final_fingerprint
              && bytes::length($instruction) <= 262144
              && defined $disk_body && $disk_body eq $instruction;
            return { kind => 'literal', body => $instruction };
        }
        my $page = $self->_raw_nav_fragment_page( id => $normalized_id, instruction => $instruction );
        $page->{meta}{source_kind} = 'saved';
        $page->{meta}{raw_instruction} = $instruction;
        return { kind => 'page', page => $page };
    }

    my $page = $self->_load_page_instruction( $instruction, id => $normalized_id );
    $page->{id} = $normalized_id if !$page->{id};
    $page->{meta}{source_kind} = 'saved';
    $page->{meta}{raw_instruction} = $instruction;
    return { kind => 'page', page => $page };
}

# _cache_literal_nav_fragment($file, $fingerprint, $body)
# Stores a small verified literal nav body in a bounded per-PageStore cache.
# Input: file path, matching high-resolution lstat fingerprint, and decoded HTML.
# Output: true after insertion or an explicit false for an unusable cache.
sub _cache_literal_nav_fragment {
    my ( $self, $file, $fingerprint, $body ) = @_;
    return 0 if !defined $file || !defined $fingerprint || !defined $body;

    my $cache = $self->{_nav_fragment_cache};
    if ( ref($cache) ne 'HASH' ) {
        $cache = $self->{_nav_fragment_cache} = { bytes => 0, entries => {}, order => [] };
    }
    return 0
      if ref( $cache->{entries} ) ne 'HASH'
      || ref( $cache->{order} ) ne 'ARRAY'
      || !defined $cache->{bytes}
      || $cache->{bytes} !~ /\A\d+\z/;
    if ( exists $cache->{entries}{$file} ) {
        my $old_entry = $cache->{entries}{$file};
        my $old_body = ref($old_entry) eq 'HASH' ? ( $old_entry->{body} || '' ) : '';
        $cache->{bytes} -= bytes::length($old_body);
        @{ $cache->{order} } = grep { $_ ne $file } @{ $cache->{order} };
    }
    $cache->{entries}{$file} = { fingerprint => $fingerprint, body => $body };
    $cache->{bytes} += bytes::length($body);
    push @{ $cache->{order} }, $file;

    while ( @{ $cache->{order} } > 128 || $cache->{bytes} > 4_194_304 ) {
        my $evict = shift @{ $cache->{order} };
        next if !exists $cache->{entries}{$evict};
        my $old_entry = $cache->{entries}{$evict};
        my $old_body = ref($old_entry) eq 'HASH' ? ( $old_entry->{body} || '' ) : '';
        $cache->{bytes} -= bytes::length($old_body);
        delete $cache->{entries}{$evict};
    }
    return 1;
}

# read_saved_entry($id)
# Reads a raw saved bookmark entry from disk without parsing it.
# Input: page id string.
# Output: raw file content string.
sub read_saved_entry {
    my ( $self, $id ) = @_;
    my ( $file, $root ) = $self->_existing_page_file($id);
    die "Page '$id' not found" if !$file;
    return $self->_read_saved_instruction( $file, root => $root, id => $id );
}

# load_transient_page($token)
# Loads a transient page from an encoded token.
# Input: encoded transient page token.
# Output: Developer::Dashboard::PageDocument object.
sub load_transient_page {
    my ( $self, $token ) = @_;
    my $instruction = decode_payload($token);
    my $page = Developer::Dashboard::PageDocument->from_instruction($instruction);
    $page->{meta}{source_kind} = 'transient';
    return $page;
}

# encode_page($page)
# Serializes and encodes a page definition for transient transport.
# Input: page hash reference or Developer::Dashboard::PageDocument object.
# Output: encoded token string.
sub encode_page {
    my ( $self, $page ) = @_;
    if ( ref($page) ne 'Developer::Dashboard::PageDocument' ) {
        $page = Developer::Dashboard::PageDocument->from_hash($page);
    }
    my $raw_instruction = $page->{meta}{raw_instruction};
    return encode_payload($raw_instruction)
      if defined $raw_instruction && $raw_instruction ne '';
    return encode_payload( $page->canonical_instruction );
}

# editable_url($page)
# Builds the transient edit URL for a page.
# Input: page hash reference or document object.
# Output: relative URL string.
sub editable_url {
    my ( $self, $page ) = @_;
    return '/?token=' . uri_escape( $self->encode_page($page) );
}

# render_url($page)
# Builds the transient render URL for a page.
# Input: page hash reference or document object.
# Output: relative URL string.
sub render_url {
    my ( $self, $page ) = @_;
    return '/?mode=render&token=' . uri_escape( $self->encode_page($page) );
}

# source_url($page)
# Builds the transient source URL for a page.
# Input: page hash reference or document object.
# Output: relative URL string.
sub source_url {
    my ( $self, $page ) = @_;
    return '/?mode=source&token=' . uri_escape( $self->encode_page($page) );
}

# list_saved_pages()
# Lists valid saved page ids from disk.
# Input: none.
# Output: sorted list of page id strings.
sub list_saved_pages {
    my ($self) = @_;
    my %ids;
    for my $root ( reverse $self->{paths}->dashboards_roots ) {
        $self->_sweep_staging_orphans($root)
          if !$self->{_staging_swept}{$root}++;
        for my $entry ( $self->_saved_page_entries_for_root($root) ) {
            my $id = $entry->{id};
            next if !defined $id || $id eq '';

            # A standing non-NFC name is no page this store offers:
            # it validates onto the NFC file, so listing it beside
            # its twin offered one page twice under two spellings,
            # root and nested alike. Skipped whole, never renamed,
            # migrated or deleted (issue 661).
            next if _nfc_id_spelling($id) ne $id;
            my $ok = eval {
                my $instruction = $self->_read_saved_instruction( $entry->{file}, root => $root, id => $id );
                $self->_load_page_instruction( $instruction, id => $id );
                1;
            };
            next if !$ok;
            $ids{$id} = 1;
        }
    }

    return sort keys %ids;
}

# migrate_legacy_json_pages()
# Converts old JSON page files into canonical bookmark instruction files.
# Input: none.
# Output: array reference of migrated id/file hashes.
sub migrate_legacy_json_pages {
    my ($self) = @_;
    my $root = $self->{paths}->dashboards_root;
    opendir my $dh, $root or return [];

    my @migrated;
    while ( my $entry = readdir $dh ) {
        next if $entry eq '.' || $entry eq '..';
        next if $entry !~ /\.json\z/;
        my $file = File::Spec->catfile( $root, $entry );
        next if -d $file;
        next if -l $file;
        next if !eval { $self->_assert_page_path_contained( $file, root => $root ); 1 };
        my $fh = eval { $self->_open_saved_page_for_read( $root, $entry ) } or next;
        local $/;
        my $raw = <$fh>;
        close $fh;
        my $page = eval { Developer::Dashboard::PageDocument->from_json($raw) } or next;
        my $id = $page->as_hash->{id} || basename( $entry, '.json' );
        $page->{id} = $id;
        my $normalized_id = eval { $self->_validated_page_id($id) };
        next if !defined $normalized_id;
        my $target = $self->_write_saved_page( $root, $normalized_id, $page->canonical_instruction );
        # A legacy id naming its own .json file migrated in place:
        # the target is the source, and unlinking it would delete
        # the page just written whole.
        my ( $from, $to ) = map { abs_path($_) || $_ } ( $file, $target );
        ( $from, $to ) = map { lc } ( $from, $to ) if is_windows();
        unlink $file or die "Unable to remove $file: $!" if $from ne $to;
        push @migrated, { from => $entry, id => $id, file => $target };
    }
    closedir $dh;
    return \@migrated;
}

# _page_file_candidates($id)
# Returns candidate bookmark files for a page id in lookup order.
# Within a web request, all saved-page lookups share that request's fresh
# ordered root snapshot; direct calls continue to resolve roots on every call.
# Input: page id string.
# Output: ordered list of hash references with root and file keys.
sub _page_file_candidates {
    my ( $self, $id ) = @_;
    my $normalized = $self->_validated_page_id($id);
    my @roots;
    if ( exists $self->{_page_roots_snapshot} ) {
        if ( ref( $self->{_page_roots_snapshot} ) eq 'ARRAY' ) {
            @roots = @{ $self->{_page_roots_snapshot} };
        }
        else {
            @roots = $self->{paths}->dashboards_roots;
            $self->{_page_roots_snapshot} = [@roots];
        }
    }
    else {
        @roots = $self->{paths}->dashboards_roots;
    }
    return map {
        my $root = $_;
        { root => $root, file => File::Spec->catfile( $root, $normalized ) }
    } @roots;
}

# _nfc_id_spelling($id)
# Composes one page id to NFC in the form it arrived in: flagged
# text stays text, UTF-8 bytes stay bytes, and anything else -
# ASCII, or bytes that are no UTF-8 at all - stands untouched for
# the validation below to judge. Issue 661, Michael's ruling of
# 19 Dec 2026: NFC everywhere, so one page however the id was
# spelled, typed or carried across a boundary.
# Input: page id string or undef.
# Output: the same id composed to NFC where it can be.
sub _nfc_id_spelling {
    my ($id) = @_;
    return $id if !defined $id || ref($id);
    return NFC($id) if utf8::is_utf8($id);
    return $id if $id !~ /[^\x00-\x7f]/;
    my $text = eval { decode( 'UTF-8', $id, FB_CROAK | LEAVE_SRC ) };
    return defined $text ? encode( 'UTF-8', NFC($text) ) : $id;
}

# _refuse_unholdable_page_id($id)
# The one filename judgement every road takes, fast paths included.
# Issue 661: reserved names refused everywhere, not on Windows
# alone, so a page written on one leg can stand on every leg and
# no leg dies at the operating system or is stripped by Win32 into
# a standing page. Refused in any component, slash or backslash
# separated: CON, PRN, AUX, NUL, COM0 to COM9, LPT0 to LPT9,
# COM and LPT with superscript one to three (U+00B9, U+00B2,
# U+00B3, which Win32 reserves beside the ASCII digits), CONIN$
# and CONOUT$, any case, bare or under any extension, spaces between stem and
# first dot included (Win32 judges that stem and ignores them, so
# CON .txt is CON, while CON x.txt and console .txt stand); a
# component closing in a dot or a space, which Win32 strips; and
# the characters no Windows name can hold, the alternate data
# stream colon among them. Judged on the literal id only, never a
# percent-decoded spelling: %43ON and a%2F are legal literal names
# stored whole under the t/1191 contract, and legal punctuation
# past this list stands as it always did. A superscript past three,
# or one with more name behind it, is no reserved name and stands.
# Input: relative page id bytes.
# Output: true, or dies with Invalid page id.
sub _refuse_unholdable_page_id {
    my ($id) = @_;

    # The id stands as UTF-8 bytes here, so an ASCII pattern alone
    # never sees a superscript. Judge a decoded copy where the
    # bytes are UTF-8 at all; ASCII takes no decode, and bytes
    # that are no UTF-8 stand for the validation around this call
    # to refuse in its own words.
    my $judged = $id;
    if ( !utf8::is_utf8($judged) && $judged =~ /[^\x00-\x7f]/ ) {
        my $text = eval { decode( 'UTF-8', $judged, FB_CROAK | LEAVE_SRC ) };
        $judged = $text if defined $text;
    }
    die 'Invalid page id' if $judged =~ /[<>:\"|?*]/;
    die 'Invalid page id'
      if $judged =~ m{(?:\A|[\\/])(?:CON|PRN|AUX|NUL|(?:COM|LPT)(?:[0-9]|[\x{00B9}\x{00B2}\x{00B3}])|CONIN\$|CONOUT\$)(?: *\.|[\\/]|\z)}i;
    die 'Invalid page id' if $judged =~ m{[. ](?:[\\/]|\z)};
    return 1;
}

# _white_space_edge($id, $end)
# Whether one edge of an id is Unicode White_Space. Byte-level
# \s never sees U+2003 or U+3000, but flagged text is trimmed
# Unicode-aware when a saved-page href is built, so an accepted
# edge name was offered a URL naming a different page. Judged on
# a decoded copy, so flagged text and UTF-8 bytes (the form
# road) meet the one rule; the whole White_Space property, never
# a copied list. Interior Unicode space is trimmed nowhere and
# stands.
# Input: page id bytes, and 'leading' or 'trailing'.
# Output: true where that edge is White_Space.
sub _white_space_edge {
    my ( $id, $end ) = @_;
    return 0 if !defined $id || $id eq '';
    my $judged = $id;
    if ( !utf8::is_utf8($judged) && $judged =~ /[^\x00-\x7f]/ ) {
        my $text = eval { decode( 'UTF-8', $judged, FB_CROAK | LEAVE_SRC ) };
        $judged = $text if defined $text;
    }
    return $end eq 'leading'
      ? ( $judged =~ /\A\p{White_Space}/ ? 1 : 0 )
      : ( $judged =~ /\p{White_Space}\z/ ? 1 : 0 );
}

# _validated_page_id($id)
# Validates one bookmark id before it is joined to a dashboards root. Canonical
# flat ASCII names bypass the general prefix and path-component normalization,
# but no road bypasses the filename judgement: CON, nav/CON.tt and a trailing
# dot all spell canonical ASCII, and each is refused where it stands.
# Input: page id string, optionally already prefixed with /app/.
# Output: relative bookmark id, NFC bytes, with no current/parent-directory
# components.
sub _validated_page_id {
    my ( $self, $id ) = @_;
    if ( defined $id && !ref($id)
        && ( ( $id =~ m{\Anav/[A-Za-z0-9_-][A-Za-z0-9_.-]*\.tt\z} && index( $id, '..' ) < 0 )
            || $id =~ m{\A[A-Za-z0-9_-][A-Za-z0-9_.-]*\z} ) )
    {
        _refuse_unholdable_page_id($id);
        return $id;
    }

    # One on-disk spelling, whatever boundary the id crossed:
    # a form carries UTF-8 bytes, PATH_INFO and a decoded file
    # carry text, and the two must name the one file. Text leaves
    # as its UTF-8 bytes; bytes past ASCII that are no UTF-8 at
    # all - a lone Latin-1 byte - name no page any browser path
    # can spell, and are refused in words. LEAVE_SRC stands on
    # every probe: a bare FB_CROAK decode consumes its source in
    # place, so the id that just proved itself valid UTF-8 stood
    # empty and every non-ASCII page, standing files included,
    # was refused as no id at all. Composition comes first, so
    # the NFC and NFD spellings are the one file, and a name
    # legal in NFC is never refused for its decomposed bytes.
    $id = "$id" if ref($id);
    $id = _nfc_id_spelling($id) if defined $id;
    $id = encode( 'UTF-8', $id ) if defined $id && utf8::is_utf8($id);
    die 'Invalid page id'
      if defined $id && $id =~ /[^\x00-\x7f]/
      && !defined eval { decode( 'UTF-8', $id, FB_CROAK | LEAVE_SRC ) };
    # Whitespace at either edge of the whole id is a refusal,
    # never a trim: the trim below used to hide it, so a trailing
    # space overwrote the standing page under a lying name, and
    # Win32 strips the same edge at the filesystem. A space
    # inside the id, opening an interior component included, is
    # a name every leg can hold and stands.
    die 'Invalid page id'
      if defined $id
      && ( _white_space_edge( $id, 'leading' ) || _white_space_edge( $id, 'trailing' ) );
    my $normalized = $self->_normalized_page_id($id);
    # The same edge behind a stripped prefix - slash then space -
    # is the same refusal, not a page stored under the space.
    die 'Invalid page id' if _white_space_edge( $normalized, 'leading' );
    # An id is valid only if the filesystem can hold it whole and
    # the page it names can be opened again. A control character
    # does neither: a NUL truncates the path at the filesystem,
    # so the write lands on a standing page under a lying name,
    # and a newline meets no route line at the destination. The
    # dispatcher also judges the id decoded once more than
    # PATH_INFO, so a spelling that decode rejects - %2F alone,
    # %2e%2e - is refused here in words, never acknowledged and
    # then dead; a literal percent that decode leaves valid,
    # a%20b, stands as it always did.
    die 'Invalid page id' if $normalized eq '';
    die 'Invalid page id' if $normalized =~ /[\x00-\x1f\x7f]/;
    _refuse_unholdable_page_id($normalized);
    # The decoded spelling is judged for path structure only -
    # traversal, empty components, a drive - never for controls:
    # a standing file spelled a%0A or a%7F, percent literal in
    # the name, holds no control on disk and no route line meets
    # one, so refusing it vanished a page that stands whole.
    for my $spelling ( $normalized, uri_unescape($normalized) ) {
        die 'Invalid page id' if $spelling eq '';
        die 'Invalid page id' if $spelling =~ /\A[A-Za-z]:/;
        die 'Invalid page id'
          if grep { $_ eq '' || $_ eq '.' || $_ eq '..' } split m{[\\/]}, $spelling, -1;
    }
    return $normalized;
}

# _containment_realpath($path)
# Resolves one path for containment comparison. Cwd::abs_path does not resolve
# symlink components on Windows, so a save through a symlinked directory would
# otherwise look contained and write outside its root; _resolve_symlinks
# follows each component explicitly first, and abs_path then only normalises
# the resolved spelling. Returns undef when the path cannot be resolved (a
# missing target, or a link loop), matching the caller's existing undef checks.
# Input: path string.
# Output: resolved absolute path or undef.
sub _containment_realpath {
    my ($path) = @_;
    return if !defined $path || $path eq '';
    my $resolved = _resolve_symlinks($path);
    return if !defined $resolved;
    return abs_path($resolved);
}

# _assert_page_path_contained($file, %args)
# Ensures a page path's resolved target or nearest existing ancestor remains
# beneath one configured dashboards root before a read or write follows it.
# Windows-only case and separator normalization preserves POSIX backslash names.
# Dashboard requests share only a stable root realpath within one request;
# every candidate path is still resolved and checked on every access.
# Input: candidate file path plus optional for_write boolean.
# Output: true, or dies with Invalid page path when containment is violated.
sub _assert_page_path_contained {
    my ( $self, $file, %args ) = @_;
    die 'Invalid page path' if !defined $file || $file eq '';

    my @roots = exists $args{root} ? ( $args{root} ) : $self->{paths}->dashboards_roots;
    for my $root (@roots) {
        next if !defined $root || $root eq '';
        my $scope = $self->{_page_containment_root_realpaths};
        my $root_real;
        if ( ref($scope) eq 'HASH' ) {
            $root_real = exists $scope->{$root} ? $scope->{$root} : ( $scope->{$root} = _containment_realpath($root) );
        }
        else {
            $root_real = _containment_realpath($root);
        }
        next if !defined $root_real;

        my $probe = $file;
        if ( $args{for_write} && !-e $probe && !-l $probe ) {
            while ( !-e $probe && !-l $probe ) {
                # Win32 dirname can answer its own argument for ever
                # (a space-colon component settles on ' C:.', which
                # does not exist); a fixpoint has no existing
                # ancestor, so the walk stops there and the path
                # is judged below, never a spin.
                last if dirname($probe) eq $probe;
                $probe = dirname($probe);
            }
        }
        my $probe_real = _containment_realpath($probe);
        next if !defined $probe_real;
        my ( $probe_cmp, $root_cmp ) = ( $probe_real, $root_real );
        if ( is_windows() ) {
            $probe_cmp = lc $probe_cmp;
            $root_cmp  = lc $root_cmp;
            $probe_cmp =~ s{\\}{/}g;
            $root_cmp  =~ s{\\}{/}g;
        }
        return 1 if $probe_cmp eq $root_cmp;
        return 1 if index( $probe_cmp, $root_cmp . '/' ) == 0;
    }

    die 'Invalid page path';
}

# _open_saved_page_for_read($root, $id)
# Opens one saved page through no-follow directory descriptors where openat is
# available, preventing a validated pathname from being swapped to a symlink.
# Input: dashboards root and validated relative page id.
# Output: readable filehandle.
sub _open_saved_page_for_read {
    my ( $self, $root, $id ) = @_;
    return $self->_open_saved_page_at( root => $root, id => $id, flags => O_RDONLY );
}

# _open_saved_page_for_write($root, $id)
# Opens one saved page for replacement without following symlinks in any path
# component when openat is available.
# Input: dashboards root and validated relative page id.
# Output: writable filehandle.
sub _open_saved_page_for_write {
    my ( $self, $root, $id, %args ) = @_;
    return $self->_open_saved_page_at(
        root  => $root,
        id    => $id,
        flags => O_WRONLY | O_CREAT | O_TRUNC,
        mode  => 0600,
        create_dirs => $args{create_dirs} ? 1 : 0,
    );
}

# _open_saved_page_at(%args)
# Opens a validated page id beneath a dashboards root, asserting the resolved
# path stays contained in that root and refusing to follow a symlinked leaf.
# One path on every platform: a capability-dependent variant would mean two
# installs of the same release protecting their users differently.
# Input: root, id, open flags, and optional creation mode.
# Output: Perl filehandle bound to the opened file.
sub _open_saved_page_at {
    my ( $self, %args ) = @_;
    my $root = $args{root} || die 'Invalid page path';
    # A staging id is built here, never handed in: a generated
    # basename in the staging directory beside the root.
    # Containment below still judges it whole.
    my $id = $args{staging} ? $args{id} : $self->_validated_page_id( $args{id} );

    my $file = File::Spec->catfile( $root, $id );
    $self->_assert_page_path_contained( $file, root => $root, for_write => ( $args{flags} & O_WRONLY ? 1 : 0 ) );
    $self->{paths}->ensure_dir( dirname($file) ) if $args{create_dirs} && !-d dirname($file);
    my $fh;
    if ( $args{flags} & O_WRONLY ) {
        sysopen $fh, $file, $args{flags} | $NOFOLLOW, $args{mode} || 0600 or die 'Invalid page path';
    }
    else {
        sysopen $fh, $file, $args{flags} | $NOFOLLOW or die 'Invalid page path';
    }
    # The reader is raw, so the writer must also be raw. Windows text mode
    # otherwise converts canonical LF instructions into CRLF on disk.
    binmode $fh, ':raw';
    return $fh;
}

# _normalized_page_id($id)
# Normalizes one saved bookmark id for on-disk lookup and persistence.
# Input: page id string, optionally already prefixed with /app/.
# Output: relative bookmark id string without a leading /app/ or slash.
sub _normalized_page_id {
    my ( $self, $id ) = @_;
    $id = '' if !defined $id;
    $id =~ s/^\s+//;
    $id =~ s/\s+$//;
    $id =~ s{\A/+app/+}{};
    $id =~ s{\A/+}{};
    return $id;
}

# _existing_page_file($id)
# Resolves the first existing bookmark file path for a page id. Containment is
# enforced once at the secure open boundary, not repeated during this lookup.
# Input: page id string.
# Output: file path plus its owning root in list context, the file path alone
# in scalar context, or nothing when the page is missing.
sub _existing_page_file {
    my ( $self, $id ) = @_;
    for my $candidate ( $self->_page_file_candidates($id) ) {
        my $file = $candidate->{file};
        next if !-f $file;
        return wantarray ? ( $file, $candidate->{root} ) : $file;
    }
    return;
}

# _load_page_file($file, %args)
# Loads and parses one bookmark file from disk, with raw nav/*.tt fragment fallback.
# Input: bookmark file path string plus optional saved-page id.
# Output: Developer::Dashboard::PageDocument object.
sub _load_page_file {
    my ( $self, $file, %args ) = @_;
    my $instruction = $self->_read_saved_instruction($file);
    return $self->_load_page_instruction( $instruction, %args );
}

# _load_page_instruction($instruction, %args)
# Parses saved instruction text into a page document, wrapping raw nav/*.tt
# fragments directly when they contain no bookmark-section header. The direct
# path avoids invoking the full legacy parser for ordinary HTML/TT fragments.
# Input: decoded instruction text string plus optional saved-page id.
# Output: Developer::Dashboard::PageDocument object.
sub _load_page_instruction {
    my ( $self, $instruction, %args ) = @_;
    my $id = $args{id} // '';
    my $is_nav_fragment = $id =~ m{\Anav/.+\.tt\z};
    my $looks_like_nav_fragment = $is_nav_fragment && $self->_looks_like_raw_nav_fragment($instruction);
    if ($looks_like_nav_fragment) {
        my $has_instruction_header = $instruction =~ /^===\s*[A-Z][A-Z0-9.]*\s*===\s*$/m
          || $instruction =~ /^(?:TITLE|ICON|BOOKMARK|STASH|NOTE|HEAD|HTML|CODE\d+)\s*:/m;
        return $self->_raw_nav_fragment_page( id => $id, instruction => $instruction )
          if !$has_instruction_header;
    }

    my $page = eval { Developer::Dashboard::PageDocument->from_instruction($instruction) };
    if ($page) {
        # Issue 661: a standing file written before NFC, or by
        # hand, can carry the decomposed spelling inside; the
        # document handed back names its page NFC either way.
        $page->{id} = _nfc_id_spelling( $page->{id} )
          if defined $page->{id} && $page->{id} ne '';
        return $page;
    }

    if ($looks_like_nav_fragment) {
        return $self->_raw_nav_fragment_page(
            id          => $id,
            instruction => $instruction,
        );
    }

    die $@;
}

# _raw_nav_fragment_page(%args)
# Wraps a raw nav/*.tt Template Toolkit fragment file as a renderable page document.
# Input: saved nav id and raw instruction text string.
# Output: Developer::Dashboard::PageDocument object.
sub _raw_nav_fragment_page {
    my ( $self, %args ) = @_;
    my $id = $args{id} || die 'Missing raw nav fragment id';
    my $instruction = defined $args{instruction} ? $args{instruction} : '';
    return Developer::Dashboard::PageDocument->new(
        id     => $id,
        title  => basename($id),
        layout => { body => $instruction },
        meta   => { source_format => 'raw-nav-tt' },
    );
}

# _looks_like_raw_nav_fragment($instruction)
# Decides whether one nav/*.tt file is a real raw TT/HTML fragment instead of junk text.
# Input: raw saved file text string.
# Output: boolean true when the file looks like raw TT/HTML nav content.
sub _looks_like_raw_nav_fragment {
    my ( $self, $instruction ) = @_;
    return 0 if !defined $instruction || $instruction eq '';
    return 1 if $instruction =~ /\[%/;
    return 1 if $instruction =~ /<\s*[A-Za-z!\/][^>]*>/;
    return 0;
}

# _read_saved_instruction($file, %args)
# Reads one saved bookmark file and normalizes older-invalid UTF-8 bytes; with
# a root and id it opens through the symlink-refusing descriptor path.
# Input: bookmark file path string plus optional owning root and page id.
# Output: decoded instruction text string that is safe to emit as UTF-8 HTML/text.
sub _read_saved_instruction {
    my ( $self, $file, %args ) = @_;
    my $fh = exists $args{root}
      ? $self->_open_saved_page_for_read( $args{root}, $args{id} )
      : do {
          open my $direct_fh, '<:raw', $file or die "Unable to read $file: $!";
          $direct_fh;
      };
    local $/;
    my $raw = <$fh>;
    close $fh or die "Unable to close $file: $!";
    my $text = eval { decode( 'UTF-8', $raw, FB_CROAK | LEAVE_SRC ) } || decode( 'UTF-8', $raw, FB_DEFAULT );
    return $self->_normalize_legacy_icon_markup($text);
}

# _normalize_legacy_icon_markup($text)
# Repairs browser-visible icon placeholders left behind by malformed older bookmark bytes.
# A U+FFFD precheck bypasses all repair expressions for the common case.
# Input: decoded bookmark instruction text string.
# Output: normalized instruction text string with stable fallback glyphs in icon HTML contexts.
sub _normalize_legacy_icon_markup {
    my ( $self, $text ) = @_;
    return '' if !defined $text;
    return $text if index( $text, "\x{FFFD}" ) < 0;
    $text =~ s/\x{1F9D1}\x{FFFD}\x{1F4BB}/\x{1F9D1}\x{200D}\x{1F4BB}/g;
    $text =~ s{(<h2>)\x{FFFD}(\s+)}{$1◈$2}g;
    $text =~ s{(<span\s+class="icon">)[^<]*\x{FFFD}[^<]*(</span>)}{$1🏷️$2}g;
    return $text;
}

# _saved_page_entries_for_root($root)
# Recursively lists bookmark file entries under one saved-page root.
# Input: bookmark root directory path string.
# Output: list of hash references with id and file keys.
sub _saved_page_entries_for_root {
    my ( $self, $root ) = @_;
    return if !defined $root || !-d $root;

    my @entries;
    File::Find::find(
        {
            no_chdir => 1,
            wanted   => sub {
                if ( -d $_ && $File::Find::name ne $root ) {
                    # A staging home by its marker content, never
                    # the name alone: a real bookmark named as the
                    # marker carries an instruction, lists whole,
                    # and hides no tree.
                    my $marker = File::Spec->catfile( $File::Find::name, '.dd-staging-home' );
                    if ( -f $marker && open my $mfh, '<', $marker ) {
                        local $/;
                        my $content = <$mfh> // '';
                        close $mfh;
                        if ( $content eq "staging\n" ) {
                            $File::Find::prune = 1;
                            return;
                        }
                    }
                }
                return if !-f $_;
                return if -l $File::Find::name;
                return if !eval { $self->_assert_page_path_contained( $File::Find::name, root => $root ); 1 };
                my $rel = File::Spec->abs2rel( $File::Find::name, $root );
                $rel =~ s{\\}{/}g;
                push @entries, {
                    id   => $rel,
                    file => $File::Find::name,
                };
            },
        },
        $root,
    );

    return @entries;
}

1;

__END__

=head1 NAME

Developer::Dashboard::PageStore - page persistence and token transport

=head1 SYNOPSIS

  my $store = Developer::Dashboard::PageStore->new(paths => $paths);
  my $page  = $store->load_saved_page('welcome');

=head1 DESCRIPTION

This module persists saved page instruction documents and handles transient
encoded page transport. Its nav-fragment loader can return unchanged literal
HTML without constructing a page object, while dynamic or structured nav files
still use the canonical parser and renderer. The bounded in-memory cache uses
high-resolution file identity and timestamps; it does not cache dynamic
Template Toolkit output and each cache lookup checks that the file is still a
regular file under a configured dashboards layer.

=head1 METHODS

=head2 new, page_file, save_page, load_saved_page, load_nav_fragment, load_transient_page, encode_page, editable_url, render_url, source_url, list_saved_pages, migrate_legacy_json_pages

Manage saved and transient pages.

=for comment FULL-POD-DOC START

=head2 read_saved_entry

Takes a page id and returns the raw saved bookmark entry from disk, unparsed,
from the root that holds it. Dies when no root holds that id.

=head2 canonical_page_id

Takes a page id in any spelling a boundary carried - text or UTF-8 bytes,
NFC or NFD, optionally prefixed with F</app/> - and returns the validated
relative id as it stands on disk, NFC bytes. Dies with C<Invalid page id>
for a name no leg can hold whole: a reserved name in any component, a
component closing in a dot or a space, an illegal character, a control, or
whitespace at either edge of the whole id. Percent spellings are literal
names and are never decoded into the name they spell.

=head2 page_revision

Takes page text and gives its SHA-256 revision as 64 hex
characters, flagged text encoded as UTF-8 first. Editor ordering
uses it to name the base an editor started from, so a save can be
judged against the work it actually started from rather than
against a clock. The same text gives the same revision; changed
text gives a different one.

=head2 saved_page_revision

Takes a page id and gives the revision, as page_revision gives
it, of the page as saved, or undef where no page stands under
that id. This is the standing revision an ordered editor save is
judged against. A page that stands but cannot be read dies, as
loading it would: unreadable is never absent.

=head2 save_page_with_ordering

Takes a page document and an ordering hash, or undef for the
ordinary unmarked save, which the sole caller passes where the
ordering field is absent. With ordering, the
save is judged on the server under a per-page lock by three
things together: the SHA-256 revision of the base the editor
started from, an editor token, and a sequence. A page not yet
standing, a duplicate whose text already stands, a save whose
base still matches, and a later sequence from the same editor
over that editor's own standing carrier are accepted. Anything
else over a standing page is refused as a return of false and
undef, never a silent win over work it did not start from; an
accepted save returns true and the revision left standing. No
409 is made here: that answer belongs to the web layer. Without
the per-page lock no ordered save is made - the method dies
before writing, and the page on disk is unchanged. With undef,
no base is judged and the page saves whole, a missing per-page
lock does not make the save die, a held lock has its editor
sequence cleared because the standing bytes are no editor's
carrier, and the method returns true and the revision left
standing.

A deleted page can be recreated by a later save, and a forged
sequence wedges only its own editor token, a fresh editor being
judged by base alone. Exotic NFS locking behaviour is outside
what this promises.

=head1 PURPOSE

This module persists and lists saved dashboard pages under the runtime dashboards tree. It turns page IDs into concrete bookmark files, writes edited pages back to disk, and provides the saved-page inventory used by the browser and CLI page commands.

Canonical single-segment ASCII ids use a narrow validation fast path that
avoids general prefix normalization and path splitting. Prefixed, nested,
Unicode, whitespace-bearing, and reference ids still follow the full
normalization and validation path; traversal checks and secure path containment
remain in force for every file operation. No road bypasses the filename
judgement of issue 661: ids stand on disk NFC, and reserved names, illegal
characters and stripped shapes are refused in words on every platform, so a
page written on one leg can stand on every leg. A standing file that judgement
now refuses, or one still spelled NFD, is never deleted or rewritten by a
listing, a load or a refused save.

=head1 WHY IT EXISTS

It exists because saved bookmark storage needs one owner for file layout, ID validation, overwrite behavior, and page listing. That keeps the editor, CLI page helpers, and seeded-page bootstrap all talking to the same store semantics.

=head1 WHEN TO USE

Use this file when changing saved page file layout, bookmark ID handling, list ordering, or any feature that loads or saves pages under F<dashboards/>.

=head1 HOW TO USE

Construct it with the active paths object, then use the page load/save/list methods instead of reading the dashboards directory directly. Let this module enforce the saved-page storage contract.

The web application uses C<load_nav_fragment> for discovered C<nav/*.tt>
files. It supplies the scanned root so the store can avoid searching every
layer, while the store still validates the root, checks the current file
identity, and uses the secure no-follow open when content is not cached. A
literal HTML fragment is returned as a body string; fragments with Template
Toolkit directives and structured bookmark files are returned as page
documents for normal request-time rendering.

=head1 WHAT USES IT

It is used by CLI page commands, web edit/source/render routes, seed bootstrap flows, and tests that verify saved bookmark persistence.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::PageStore -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/07-core-units.t t/21-refactor-coverage.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.

Example 5:

  my $fragment = $store->load_nav_fragment('nav/status.tt', root => $dashboard_root);

Use this for a discovered layered nav file. A literal fragment returns
C<{ kind =E<gt> 'literal', body =E<gt> ... }>; a dynamic or structured file
returns C<{ kind =E<gt> 'page', page =E<gt> $document }>, and a file removed
between inventory and load returns C<undef>.


=for comment FULL-POD-DOC END

=cut
