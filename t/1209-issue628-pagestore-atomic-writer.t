# Issue 628 pins: the PageStore atomic writer residuals from 612.
#
# Mapped at merged master 3cfe43537 (612 merged f312f20f4),
# lib/Developer/Dashboard/PageStore.pm _write_saved_page, lines
# 101-212, and re-probed live before anything was pinned:
#
# True and pinned red here. A staging home a terminated writer
# leaves holds a whole copy of the typed page and no sweep ever
# claims it, beside the root or, under a read-only parent, inside
# the scanned tree (no sweep exists in lib at all). The old mode
# is carried as (mode & 07777) | 0400 twice, lines 188 and 204:
# setgid without group execute (02660), sticky (01755) and
# world-writable (0666, 0777, 0602) all stand on the new page
# whole, probed. The staging marker is created unchecked, line
# 170, so under umask 0777 it stands 0000 and discovery, which
# prunes by reading it, lists the staging tree at the rename
# moment. Legacy migration, lines 540-541, writes the target and
# then unlinks the source unconditionally, so a legacy id that
# names its own .json file is migrated and deleted in one pass,
# content lost whole, probed.
#
# Already closed, pinned as guards or controls. Setuid and
# setgid-with-group-execute do not survive on Linux, but only by
# accident of ordering: the chmod lands first and the chown
# behind it clears those bits, which is a kernel courtesy, not a
# bound the code states, and another POSIX leg may answer
# otherwise. EXDEV already falls back: any failed sibling attempt
# is retried in the page's own directory, lines 199-200, the
# EXDEV flag itself captured and never read. Long and multibyte
# ids already hold: 255 bytes saves, 256 refused in words, 85
# three-byte characters save and 86 are refused, all probed.
#
# Ryan's rulings, 19 Dec 2026, pinned below: fsync best effort
# (the staging file synced before the rename and a directory
# synced after it, judged at the syscall seam on Linux, and a
# sync answering EIO never fails the save); the orphan sweep at
# startup over staging older than 24 hours; a read-only page
# refused, and a hardlinked page refused, both in words with the
# standing content whole. Still unpinned: the unchecked chown
# no suite user can stage honestly, what a non-EXDEV sibling
# failure may mask, and the move of the t/1191 storage cells.
#
# Startup, stated plainly: a fresh process whose first act is to
# build the store and list it, the pass any daemon start must run
# through. A sweep hooked only into a serve banner this file
# cannot drive would want the cells re-aimed at that road, not
# deleted. Orphans are aged 25 hours, just past the ruled bound,
# with a one-hour orphan and a live writer as the controls in
# the opposite direction. Read-only means the page's own mode
# (0444, judged by mode bits so root is refused too); a writable
# file in a read-only directory already refuses and stands as a
# guard.
#
# Outcome only throughout: no staging spelling, marker name or
# sweep mechanism is named. Orphans are derived from real writers
# terminated at the rename, the shape t/1191 established.

use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Basename qw(basename dirname);
use File::Find ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;

my $SEP     = ':' . ( '-' x 80 ) . ':';
my $WINDOWS = $^O eq 'MSWin32';
my $ROOT    = !$WINDOWS && $> == 0;

sub _store_at {
    my ($root) = @_;
    local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
    delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
    return Developer::Dashboard::PageStore->new(
        paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
}

sub _save {
    my ( $root, $id, $marker ) = @_;
    local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
    my $store = _store_at($root);
    my $ok    = eval {
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction(
                "TITLE: Pin628\n$SEP\nBOOKMARK: $id\n$SEP\nHTML: <p>$marker</p>\n") );
        1;
    };
    return ( $ok, $@ // '', $store );
}

sub _slurp {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return '';
    local $/;
    my $text = <$fh> // '';
    close $fh;
    return $text;
}

sub _mode {
    my ($path) = @_;
    my @stat = stat $path;
    return @stat ? $stat[2] & 07777 : undef;
}

# Every regular file under a tree whose bytes carry a marker.
sub _carrier_count {
    my ( $tree, $marker ) = @_;
    my $count = 0;
    File::Find::find(
        {   no_chdir => 1,
            wanted   => sub {
                return if !-f $File::Find::name;
                $count++ if index( _slurp($File::Find::name), $marker ) >= 0;
            },
        },
        $tree );
    return $count;
}

# A named age on every clock a sweep could judge by: the mtimes of
# the staging tree whole, and any epoch-sized run of digits its
# directory name carries, aged without spelling the name.
sub _age_staging {
    my ( $staging, $hours ) = @_;
    my $old = time - ( $hours // 25 ) * 60 * 60;
    my $dir = dirname($staging);
    my $base = basename($dir);
    if ( $base =~ s/\d{9,11}/$old/ ) {
        my $aged = File::Spec->catdir( dirname($dir), $base );
        if ( rename $dir, $aged ) {
            $staging = File::Spec->catfile( $aged, basename($staging) );
            $dir     = $aged;
        }
    }
    File::Find::find(
        {   no_chdir => 1,
            wanted   => sub { utime $old, $old, $File::Find::name },
        },
        $dir );
    utime $old, $old, $dir;
    return $staging;
}

# One child writer, four meetings at the rename moment: orphan
# terminates before it, live holds there until told to go, discover
# lists the store there, exdev answers the first rename with EXDEV
# (a labelled fault injection: no suite machine hands over a root
# that is itself a mount point, and writing one would not be a
# test). The staging path the writer itself reports is the only
# spelling this file ever holds.
my $child_dir  = tempdir( CLEANUP => 1 );
my $child_path = File::Spec->catfile( $child_dir, 'writer628.pl' );
{
    open my $cfh, '>', $child_path or die "write $child_path: $!";
    print {$cfh} <<'CHILD';
use strict;
use warnings;
our $HOOK;
BEGIN {
    *CORE::GLOBAL::rename = sub {
        my ( $from, $to ) = @_;
        my $answer = $main::HOOK ? $main::HOOK->( $from, $to ) : undef;
        return $answer if defined $answer;
        return CORE::rename( $from, $to );
    };
}
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Errno ();
use File::Temp qw(tempdir);
use POSIX ();
use Time::HiRes ();
my ( $root, $mode, $report, $id, $marker, $go ) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
my $store = Developer::Dashboard::PageStore->new(
    paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
my $sep = ':' . ( '-' x 80 ) . ':';
my $tell = sub {
    my ($text) = @_;
    open my $fh, '>', $report or die "report $report: $!";
    print {$fh} $text;
    close $fh or die "close $report: $!";
    chmod 0644, $report;
};
my $renames = 0;
$HOOK = sub {
    my ( $from, $to ) = @_;
    $renames++;
    if ( $mode eq 'orphan' ) { $tell->($from); POSIX::_exit(0) }
    if ( $mode eq 'live' && $renames == 1 ) {
        $tell->($from);
        for ( 1 .. 1200 ) {
            last if -e $go;
            Time::HiRes::sleep(0.05);
        }
        POSIX::_exit(3) if !-e $go;
    }
    if ( $mode eq 'discover' && $renames == 1 ) {
        $tell->( join "\n", $store->list_saved_pages );
    }
    if ( $mode eq 'exdev' && $renames == 1 ) {
        $tell->($from);
        $! = Errno::EXDEV();
        return 0;
    }
    return undef;
};
if ( $mode eq 'startup' ) {
    my @listed = $store->list_saved_pages;
    print "STARTED @listed\n";
    exit 0;
}
umask 0777 if $mode eq 'discover';
$store->save_page(
    Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: Pin628\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n" ) );
print "SAVED\n";
CHILD
    close $cfh or die "close $child_path: $!";
}

sub _run_child {
    my (@args) = @_;
    my ( $out, $err, $exit ) = capture {
        system( $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
            $child_path, @args );
    };
    return ( $out . $err, $exit );
}

sub _layout {
    my $base = tempdir( CLEANUP => 1 );
    my $root = File::Spec->catdir( $base, 'dashboards' );
    make_path($root);
    return ( $base, $root );
}

SKIP: {
    skip 'the POSIX writer cells run on POSIX; Windows stands below, judged on its real leg', 35
      if $WINDOWS;

    # The sibling orphan: typed content no sweep ever claims.
    {
        my ( $base, $root ) = _layout();
        my ( $kept_ok, $kept_err ) = _save( $root, 'kept628', 'kept-628' );
        my $unmarked = File::Spec->catdir( $base, 'someone-elses-old-directory' );
        make_path($unmarked);
        open my $ufh, '>', File::Spec->catfile( $unmarked, 'notes' ) or die $!;
        print {$ufh} 'not staging, never ours to sweep';
        close $ufh;
        my $old = time - 25 * 60 * 60;
        utime $old, $old, File::Spec->catfile( $unmarked, 'notes' );
        utime $old, $old, $unmarked;
        utime $old, $old, File::Spec->catfile( $root, 'kept628' );

        my $report = File::Spec->catfile( $child_dir, 'orphan628' );
        my ( $out, $exit ) = _run_child( $root, 'orphan', $report, 'lost628', 'typed-orphan-628', '' );
        my $staging = _slurp($report);
        ok( $kept_ok && $exit == 0 && $staging ne '' && -f $staging
              && index( _slurp($staging), 'typed-orphan-628' ) >= 0
              && !-e File::Spec->catfile( $root, 'lost628' ),
            'setup: a writer terminated at the rename left its whole typed page staged, the target never landed' )
          or diag "exit=$exit staging=$staging $out $kept_err";

        $staging = _age_staging($staging);
        ok( -f $staging, 'setup: that staging stands aged 25 hours, past the ruled bound, still carrying the typed page' );

        my ( $sout, $sexit ) = _run_child( $root, 'startup', $report, 'unused628', 'unused-628', '' );
        ok( $sexit == 0 && !-e $staging && _carrier_count( $base, 'typed-orphan-628' ) == 0,
            '628 orphans: a 25-hour-old terminated staging does not survive startup, typed content is retained nowhere' )
          or diag "staging=$staging exit=$sexit $sout";
        ok( -f File::Spec->catfile( $unmarked, 'notes' ),
            '628 orphans control: an equally old unmarked directory beside the root is nobody to sweep' );
        like( _slurp( File::Spec->catfile( $root, 'kept628' ) ), qr/kept-628/,
            '628 orphans control: an equally old saved page stands whole' );
    }

    # The fallback orphan, inside the scanned tree under a
    # read-only parent. Root writes through the parent mode, so
    # the layout cannot be stood there.
    SKIP: {
        skip 'a read-only parent cannot be stood as root', 2 if $ROOT;
        my ( $base, $root ) = _layout();
        chmod 0555, $base;
        my $report = File::Spec->catfile( $child_dir, 'fallback-orphan628' );
        my ( $out, $exit ) = _run_child( $root, 'orphan', $report, 'lost628', 'typed-fallback-628', '' );
        my $staging = _slurp($report);
        ok( $exit == 0 && $staging ne '' && -f $staging
              && index( _slurp($staging), 'typed-fallback-628' ) >= 0,
            'setup: under a read-only parent the terminated writer left its typed page staged in the fallback home' )
          or diag "exit=$exit staging=$staging $out";
        $staging = _age_staging($staging) if $staging ne '';
        my ( $sout, $sexit ) = _run_child( $root, 'startup', $report, 'unused628', 'unused-628', '' );
        my $gone = $sexit == 0 && $staging ne '' && !-e $staging
          && _carrier_count( $base, 'typed-fallback-628' ) == 0;
        chmod 0755, $base;
        ok( $gone,
            '628 orphans: the fallback home is swept at startup too, a 25-hour-old staging inside the tree retains no typed content' )
          or diag "staging=$staging exit=$sexit $sout";
    }


    # Inside the bound: a one-hour orphan is not startup's to claim.
    {
        my ( $base, $root ) = _layout();
        my $report = File::Spec->catfile( $child_dir, 'young628' );
        my ( $out, $exit ) = _run_child( $root, 'orphan', $report, 'young628', 'typed-young-628', '' );
        my $staging = _slurp($report);
        $staging = _age_staging( $staging, 1 ) if $staging ne '';
        ok( $exit == 0 && $staging ne '' && -f $staging,
            'setup: a terminated staging stands aged one hour, inside the ruled bound' )
          or diag "exit=$exit staging=$staging $out";
        my ( $sout, $sexit ) = _run_child( $root, 'startup', $report, 'unused628', 'unused-628', '' );
        ok( $sexit == 0 && -f $staging && index( _slurp($staging), 'typed-young-628' ) >= 0,
            '628 orphans control: startup leaves a one-hour staging whole, only past 24 hours is swept' )
          or diag "staging=$staging exit=$sexit $sout";
    }

    # Read-only and hardlinked pages, refused in words (Ryan,
    # 19 Dec 2026). Mode bits, not -w, so root is refused too.
    {
        my ( $base, $root ) = _layout();
        _save( $root, 'ro628', 'standing-ro-628' );
        my $file = File::Spec->catfile( $root, 'ro628' );
        chmod 0444, $file;
        my ( $ok, $err ) = _save( $root, 'ro628', 'typed-ro-628' );
        chmod 0644, $file;
        ok( !$ok && $err =~ /\S/
              && index( _slurp($file), 'standing-ro-628' ) >= 0
              && _carrier_count( $base, 'typed-ro-628' ) == 0,
            '628 read-only: a 0444 page is refused in words, standing content whole, typed copy retained nowhere' )
          or diag "ok=" . ( $ok // 'undef' ) . " $err";
    }
    SKIP: {
        skip 'a read-only directory cannot be stood as root', 1 if $ROOT;
        my ( $base, $root ) = _layout();
        _save( $root, 'rodir628', 'standing-rodir-628' );
        chmod 0555, $root;
        my ( $ok, $err ) = _save( $root, 'rodir628', 'typed-rodir-628' );
        my $standing = _slurp( File::Spec->catfile( $root, 'rodir628' ) );
        chmod 0755, $root;
        ok( !$ok && $err =~ /\S/ && index( $standing, 'standing-rodir-628' ) >= 0,
            '628 read-only guard: a writable page in a read-only directory refuses in words, never acknowledged' )
          or diag "ok=" . ( $ok // 'undef' ) . " $err";
    }
    {
        my ( $base, $root ) = _layout();
        _save( $root, 'hard628', 'standing-hard-628' );
        my $file  = File::Spec->catfile( $root, 'hard628' );
        my $other = File::Spec->catfile( $base, 'hard628-other-name' );
        SKIP: {
            skip 'this filesystem will not hardlink the page', 1 if !link $file, $other;
            my ( $ok, $err ) = _save( $root, 'hard628', 'typed-hard-628' );
            ok( !$ok && $err =~ /\S/
                  && index( _slurp($file),  'standing-hard-628' ) >= 0
                  && index( _slurp($other), 'standing-hard-628' ) >= 0
                  && _carrier_count( $base, 'typed-hard-628' ) == 0,
                '628 hardlink: a page with another name is refused in words, both names standing whole, none left stale' )
              or diag "ok=" . ( $ok // 'undef' ) . " $err";
        }
    }

    # Fsync best effort, at the syscall seam: no suite hands over
    # a power loss, but Linux strace reads the syncs themselves,
    # whatever spelling the code chooses, and can answer one EIO.
    SKIP: {
        my ($strace) = grep { -x $_ } map { File::Spec->catfile( $_, 'strace' ) } File::Spec->path;
        skip 'fsync is judged at the syscall seam on a Linux leg with strace, never passed here', 3
          if $^O ne 'linux' || !$strace;
        my ( $base, $root ) = _layout();
        my $trace  = File::Spec->catfile( $child_dir, 'fsync628.trace' );
        my $report = File::Spec->catfile( $child_dir, 'fsync628' );
        my ( $out, $err, $exit ) = capture {
            system( $strace, '-e', 'trace=fsync,fdatasync,rename,renameat,renameat2',
                '-o', $trace, $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib",
                "-I$Bin/../blib/arch", $child_path, $root, 'plain', $report,
                'sync628', 'typed-sync-628', '' );
        };
        my @lines = split /\n/, _slurp($trace);
        my ($rename_at) = grep { $lines[$_] =~ /\brename\w*\(.*sync628/ } 0 .. $#lines;
        ok( $exit == 0 && defined $rename_at
              && index( _slurp( File::Spec->catfile( $root, 'sync628' ) ), 'typed-sync-628' ) >= 0,
            'setup: the traced save landed whole through its rename' )
          or diag "exit=$exit $out $err trace=@lines";
        my $before = defined $rename_at && grep { /\bf(?:data)?sync\(/ } @lines[ 0 .. $rename_at - 1 ];
        my $after  = defined $rename_at && $rename_at < $#lines
          && grep { /\bf(?:data)?sync\(/ } @lines[ $rename_at + 1 .. $#lines ];
        ok( $before && $after,
            '628 fsync: the staging file is synced before the rename and a directory after it' )
          or diag "before=" . ( $before // 0 ) . " after=" . ( $after // 0 ) . " trace=@lines";
        my ( $iout, $ierr, $iexit ) = capture {
            system( $strace, '-e', 'trace=fsync,fdatasync',
                '--inject=fsync:error=EIO', '--inject=fdatasync:error=EIO',
                '-o', "$trace.injected", $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib",
                "-I$Bin/../blib/arch", $child_path, $root, 'plain', $report,
                'sync628', 'typed-sync-eio-628', '' );
        };
        ok( $iexit == 0
              && index( _slurp( File::Spec->catfile( $root, 'sync628' ) ), 'typed-sync-eio-628' ) >= 0,
            '628 fsync control: best effort - every sync answering EIO still lands the save whole' )
          or diag "exit=$iexit $iout $ierr";
    }

    # The live writer: the sweep the cells above demand must never
    # claim a staging whose writer stands at the rename.
    {
        my ( $base, $root ) = _layout();
        my $report = File::Spec->catfile( $child_dir, 'live628' );
        my $go     = File::Spec->catfile( $child_dir, 'live628-go' );
        open my $child_fh, '-|', $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib",
          "-I$Bin/../blib/arch", $child_path, $root, 'live', $report, 'live628',
          'typed-live-628', $go
          or die "spawn live writer: $!";
        my $staging = '';
        for ( 1 .. 1200 ) {
            $staging = _slurp($report);
            last if $staging ne '' && -f $staging;
            Time::HiRes::sleep(0.05);
        }
        ok( $staging ne '' && -f $staging && index( _slurp($staging), 'typed-live-628' ) >= 0,
            'setup: a live writer stands held at the rename, its typed page staged whole' )
          or diag "staging=$staging";
        my $store = _store_at($root);
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        my @listed = $store->list_saved_pages;
        my ( $other_ok, $other_err ) = _save( $root, 'other628', 'other-628' );
        my ( undef, $startup_exit ) = _run_child( $root, 'startup', $report, 'unused628', 'unused-628', '' );
        ok( $other_ok && $startup_exit == 0 && -f $staging && index( _slurp($staging), 'typed-live-628' ) >= 0,
            '628 orphans control: store use and a startup beside a live writer leave its staging untouched whole' )
          or diag "staging=$staging listed=@listed $other_err";
        open my $gfh, '>', $go or die $!;
        print {$gfh} "go\n";
        close $gfh;
        my $child_out = do { local $/; <$child_fh> // '' };
        close $child_fh;
        like( _slurp( File::Spec->catfile( $root, 'live628' ) ), qr/typed-live-628/,
            '628 orphans control: released, that writer lands its page whole' )
          or diag $child_out;
    }

    # Mode bounds. What the bound must answer is pinned - no
    # special bit, no world write, the page saved and owner
    # readable - never the exact clamped spelling, which is the
    # developer's. A mode the filesystem will not hold is a named
    # skip, not a premise red.
    for my $case (
        [ 02660, 'setgid without group execute' ],
        [ 01755, 'sticky' ],
        [ 0666,  'world-writable' ],
        [ 0777,  'world-writable and executable' ],
        [ 04755, 'setuid, today cleared only by the chown behind the chmod' ],
        [ 02755, 'setgid with group execute, the same accident' ],
      )
    {
        my ( $wanted, $name ) = @$case;
        my ( $base, $root ) = _layout();
        _save( $root, 'mode628', 'old-628' );
        my $file = File::Spec->catfile( $root, 'mode628' );
        chmod $wanted, $file;
        SKIP: {
            skip sprintf( 'this filesystem will not hold mode %04o on a file', $wanted ), 1
              if !defined _mode($file) || _mode($file) != $wanted;
            my ( $ok, $err ) = _save( $root, 'mode628', 'new-mode-628' );
            my $after = _mode($file);
            ok( $ok && defined $after && !( $after & 07000 ) && !( $after & 0002 )
                  && ( $after & 0400 )
                  && index( _slurp($file), 'new-mode-628' ) >= 0,
                sprintf '628 modes: %s (%04o) is not carried unbounded onto the new page, the save lands owner readable',
                $name, $wanted )
              or diag sprintf 'after=%s %s', defined $after ? sprintf( '%04o', $after ) : 'none', $err;
        }
    }
    {
        my ( $base, $root ) = _layout();
        _save( $root, 'plain628', 'old-628' );
        my $file = File::Spec->catfile( $root, 'plain628' );
        chmod 0644, $file;
        my ( $ok, $err ) = _save( $root, 'plain628', 'new-plain-628' );
        ok( $ok && defined _mode($file) && _mode($file) == 0644
              && index( _slurp($file), 'new-plain-628' ) >= 0,
            '628 modes control: an ordinary shared mode, 0644, stands preserved exact across the rename' )
          or diag $err;
        my ( $new_ok, $new_err ) = _save( $root, 'fresh628', 'fresh-628' );
        my $fresh = _mode( File::Spec->catfile( $root, 'fresh628' ) );
        ok( $new_ok && defined $fresh && !( $fresh & 07077 ),
            '628 modes control: a new page stands owner-only, no special, group or world bit' )
          or diag $new_err;
    }

    # The unchecked marker, at the one meeting a suite can stand:
    # umask 0777 in the fallback home, discovery at the rename.
    SKIP: {
        skip 'root reads a 0000 marker and writes through a read-only parent', 2 if $ROOT;
        my ( $base, $root ) = _layout();
        chmod 0555, $base;
        my $report = File::Spec->catfile( $child_dir, 'discover628' );
        my ( $out, $exit ) = _run_child( $root, 'discover', $report, 'umask628', 'umask-628', '' );
        my $during = -e $report ? _slurp($report) : undef;
        chmod 0755, $base;
        ok( $exit == 0 && defined $during
              && index( _slurp( File::Spec->catfile( $root, 'umask628' ) ), 'umask-628' ) >= 0,
            'setup: the umask 0777 writer listed the store at the rename and landed its page' )
          or diag "exit=$exit $out";
        is( $during // 'no report', '',
            '628 marker: under umask 0777 discovery at the rename moment lists no staging page, the marker stands readable or the write refuses' );
    }

    # EXDEV, the labelled injection: already closed by the
    # any-failure fallback, held here so a narrowing of that
    # fallback cannot lose the crossed device.
    {
        my ( $base, $root ) = _layout();
        my $report = File::Spec->catfile( $child_dir, 'exdev628' );
        my ( $out, $exit ) = _run_child( $root, 'exdev', $report, 'exdev628', 'exdev-628', '' );
        ok( $exit == 0 && _slurp($report) ne ''
              && index( _slurp( File::Spec->catfile( $root, 'exdev628' ) ), 'exdev-628' ) >= 0,
            '628 EXDEV: a sibling rename answering EXDEV still lands the save whole from the page directory' )
          or diag "exit=$exit $out";
        is( _carrier_count( $base, 'exdev-628' ), 1,
            '628 EXDEV: and no second copy of the typed page stands anywhere after it' );
    }

    # Legacy migration through the same writer.
    {
        my ( $base, $root ) = _layout();
        open my $lfh, '>', File::Spec->catfile( $root, 'old628.json' ) or die $!;
        print {$lfh} '{"id":"old628","title":"L","layout":{"body":"<p>legacy-old-628</p>"}}';
        close $lfh;
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        my $migrated = eval { _store_at($root)->migrate_legacy_json_pages } || [];
        ok( @$migrated == 1
              && index( _slurp( File::Spec->catfile( $root, 'old628' ) ), 'legacy-old-628' ) >= 0
              && !-e File::Spec->catfile( $root, 'old628.json' ),
            '628 legacy control: an ordinary legacy page migrates whole and its source goes' )
          or diag $@;
    }
    {
        my ( $base, $root ) = _layout();
        my $source = File::Spec->catfile( $root, 'legacy628.json' );
        open my $lfh, '>', $source or die $!;
        print {$lfh} '{"id":"legacy628.json","title":"L","layout":{"body":"<p>legacy-self-628</p>"}}';
        close $lfh;
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        my $migrated = eval { _store_at($root)->migrate_legacy_json_pages };
        my $error    = $@ // '';
        ok( _carrier_count( $base, 'legacy-self-628' ) >= 1,
            '628 legacy: a legacy id naming its own .json file is never migrated and deleted in one pass, the content stands somewhere whole' )
          or diag "migrated=" . ( $migrated ? scalar @$migrated : 'none' ) . " $error";
    }

    # Long and multibyte, already closed and held: bytes judged,
    # never characters, a refusal in words with nothing created.
    {
        my ( $base, $root ) = _layout();
        my $fits = "\x{4e2d}" x 85;
        my ( $ok, $err, $store ) = _save( $root, $fits, 'multibyte-628' );
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        ok( $ok && ( eval { $store->read_saved_entry($fits) } // '' ) =~ /multibyte-628/,
            '628 paths control: 85 three-byte characters, 255 bytes, save and read back whole' )
          or diag $err;
        my ( $over_ok, $over_err ) = _save( $root, "\x{4e2d}" x 86, 'over-628' );
        ok( !$over_ok && $over_err =~ /Invalid page path/
              && _carrier_count( $base, 'over-628' ) == 0,
            '628 paths control: 86, past the component the filesystem holds, refused in words with nothing staged' )
          or diag $over_err;
        my ( $long_ok, $long_err ) = _save( $root, 'a' x 256, 'long-over-628' );
        ok( !$long_ok && $long_err =~ /Invalid page path/
              && _carrier_count( $base, 'long-over-628' ) == 0,
            '628 paths control: a 256-character component is the same refusal, no orphan behind it' )
          or diag $long_err;
    }
}

# Windows whole, judged on the real leg and skipped by name
# everywhere else. Outcome only: refused in words, or stored
# distinct and read back, never a silent alias over a standing
# page and never an acknowledged loss.
SKIP: {
    skip 'Windows rename, reserved names, trailing dot and ADS are judged on the real Windows leg', 5
      if !$WINDOWS;

    {
        my ( $base, $root ) = _layout();
        _save( $root, 'over628', 'old-628' );
        my ( $ok, $err ) = _save( $root, 'over628', 'new-over-628' );
        ok( $ok && index( _slurp( File::Spec->catfile( $root, 'over628' ) ), 'new-over-628' ) >= 0
              && _carrier_count( $base, 'new-over-628' ) == 1,
            '628 Windows: the staged rename over an existing target lands whole, one copy standing' )
          or diag $err;
    }
    {
        my ( $base, $root ) = _layout();
        my ( $ok, $err, $store ) = _save( $root, 'CON', 'reserved-628' );
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        ok( !$ok || ( eval { $store->read_saved_entry('CON') } // '' ) =~ /reserved-628/,
            '628 Windows: a reserved name is refused in words or stored and read back, never acknowledged and lost' )
          or diag $err;
    }
    for my $case (
        [ 'dot628.',      'dot628', 'a trailing dot' ],
        [ 'ads628:side',  'ads628', 'an alternate data stream spelling' ],
      )
    {
        my ( $spelling, $standing, $name ) = @$case;
        my ( $base, $root ) = _layout();
        _save( $root, $standing, 'standing-628' );
        my ( $ok, $err ) = _save( $root, $spelling, 'alias-628' );
        ok( index( _slurp( File::Spec->catfile( $root, $standing ) ), 'standing-628' ) >= 0
              && ( !$ok || _carrier_count( $base, 'alias-628' ) >= 1 ),
            "628 Windows: $name never aliases over the standing page in silence" )
          or diag $err;
    }
    SKIP: {
        skip 'a junction in the staging path wants a provisioned Windows fixture, named residual', 1;
        fail('unreachable');
    }
}

done_testing();

__END__

=head1 NAME

t/1209-issue628-pagestore-atomic-writer.t - issue 628, the
PageStore atomic writer residuals from 612: staging orphans,
mode bounds, the unchecked marker, EXDEV, legacy migration,
long and multibyte paths, and Windows on its real leg.

=head1 PURPOSE

612 made the saved-page write atomic and named what the writer
still owed. Re-probed at merged master 3cfe43537: a terminated
writer's staging holds the whole typed page for ever, beside the
root and in the fallback home alike; the old mode rides across
unbounded, setgid without group execute, sticky and
world-writable probed standing on the new page, setuid cleared
only by the chown behind the chmod; the marker is created
unchecked, so umask 0777 leaves discovery nothing it can read;
and legacy migration deletes a page whose id names its own .json
source. EXDEV fallback and the 255-byte component bound already
hold and stand here as guards. Ryan ruled 19 Dec 2026: the sweep at
startup past 24 hours, fsync best effort, read-only and
hardlinked pages refused. The orphan cells state their one
assumption: startup is a fresh process
building and listing the store, over a staging aged 25 hours on
every clock it carries, a one-hour orphan beside it kept; a live writer held at the rename is the
control in the opposite direction.

Fsync is judged at the Linux syscall seam, sync before the
rename and after it, EIO injected for best effort; no power loss
is claimed, and legs without strace skip by name. A 0444 page and
a hardlinked page are refused in words; a writable file in a
read-only directory already refused and stands as a guard.

Residuals, deliberately unpinned: the unchecked chown behind a group mode, which no suite
user can stage honestly - a file owned by the writer under a
foreign group wants a second account, and as root the chown
simply lands; what a non-EXDEV sibling failure may mask, the
fallback today retrying any failure and reading the EXDEV flag
never; the sweep's ownership check past the ruled 24 hours and
startup pinned here; a junction in
the staging path; and the t/1191 storage cells, some forty by the
inventory's old numbers and shifted since, whose move whole to
their own test is a split to rule and do on its own, never a
deletion here. The ticket's standing coverage line is stale:
Michael removed the coverage percentage gate on 18 Dec 2026, and
no cell here judges coverage. Hugo's scan of the writer is the
ticket's own gate, not a test.

=head1 WHY IT EXISTS

Typed content retained for ever in a directory nobody sweeps is a
privacy fault the atomic write introduced, and an unbounded mode
carry hands the new page permissions nobody chose for it. Both
were named in the 612 POD and neither was pinned, which is how a
named residual ships.

=head1 WHEN TO USE

Run it when _write_saved_page, the staging homes, discovery
pruning, saved-page modes or legacy migration change, and on the
Windows leg for the rename, reserved, trailing dot and ADS cells.

=head1 HOW TO USE

    prove -lv t/1209-issue628-pagestore-atomic-writer.t

POSIX cells skip on Windows and the Windows cells skip by name
elsewhere; the read-only parent and marker cells skip as root,
which writes through both. A skip is not a pass: the real legs
judge what this box cannot stand.

=head1 WHAT USES IT

The issue 628 branch proof, beside t/1191, whose storage cells
this file extends and never duplicates. Issue 621 is config
atomicity, a neighbour, not this writer.

=head1 EXAMPLES

A writer terminated at the rename, its staging aged 25 hours,
then a startup: on master the typed page still stands
staged whole and the cell reds; swept, with the live writer
beside it untouched, it greens. A 0666 bookmark saved again: on
master world-writable stands on the new page; bounded, with 0644
preserved exact beside it, it greens.

=cut
