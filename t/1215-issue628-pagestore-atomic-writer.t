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
# standing content whole. Still unpinned, named residuals for the ticket: the unchecked
# chown no suite user can stage honestly (a foreign group wants a
# second account; as root it simply lands); what a non-EXDEV
# sibling failure may mask, unruled; the move of the t/1191
# storage cells, its own split pass; sweep ownership, unstageable
# as one user; an aged live writer (a staging held past 24 hours
# or backdated while its writer stands at the rename - if the
# sweep is purely age, that staging goes, so this wants a ruling
# before a pin, never an unsatisfiable one here); and Windows
# fsync, FlushFileBuffers untraceable at any seam this suite
# holds, never faked. The sweep is marker-bound by the product's
# own stated contract (the marker names a staging home, never its
# spelling; a page resembling the name carries no marker), so an
# unmarked or spoofed-marker aged staging shape must stand.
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
use Cwd qw(abs_path);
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

# Every regular file under a tree whose bytes carry a marker. A
# file nobody can read (no owner read bit, or the open itself
# refusing) counts as a carrier by existence: its bytes cannot
# be proven free of the typed page, and root reading through a
# 0000 mode must not make the count leg-dependent.
sub _carrier_count {
    my ( $tree, $marker ) = @_;
    my $count = 0;
    File::Find::find(
        {   no_chdir => 1,
            wanted   => sub {
                return if !-f $File::Find::name;
                my $mode = _mode($File::Find::name);
                if ( !$WINDOWS && defined $mode && !( $mode & 0400 ) ) { $count++; return }
                open my $fh, '<:raw', $File::Find::name or do { $count++; return };
                local $/;
                my $text = <$fh> // '';
                close $fh;
                $count++ if index( $text, $marker ) >= 0;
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
    open my $fh, '>:raw', $report or die "report $report: $!";
    print {$fh} $text;
    close $fh or die "close $report: $!";
    chmod 0644, $report;
};
my $renames = 0;
my @froms;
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
    if ( $mode eq 'exdev' ) {
        push @froms, $from;
        $tell->( join "\n", @froms );
        if ( $renames == 1 ) { $! = Errno::EXDEV(); return 0 }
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
    skip 'the POSIX writer cells run on POSIX; Windows stands below, judged on its real leg', 41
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

    # Sweep safety, load-bearing: one startup over a genuine aged
    # orphan beside three aged shapes it must never claim whole.
    # The marker is whatever file the real writer left beside its
    # staging, never a spelling this file knows. A symlink staging
    # points at a victim outside; the link may go or stay, the
    # target must stand whole. An unmarked staging shape and one
    # whose marker bytes are somebody else's notes are not ours:
    # the product contract is marker-bound, never name-bound.
    {
        my ( $base, $root ) = _layout();
        my %staged;
        for my $kind (qw(genuine symlink unmarked spoofed)) {
            my $report = File::Spec->catfile( $child_dir, "safety628-$kind" );
            _run_child( $root, 'orphan', $report, "lost-$kind-628", "typed-$kind-628", '' );
            $staged{$kind} = _slurp($report);
        }
        my $victim = File::Spec->catfile( $base, 'victim628-outside' );
        open my $vfh, '>', $victim or die $!;
        print {$vfh} 'victim-628-whole';
        close $vfh;
        my $markers = sub {
            my ($staging) = @_;
            my $dir = dirname($staging);
            opendir my $dh, $dir or return;
            my @files = grep { $_ ne '.' && $_ ne '..' && $_ ne basename($staging) } readdir $dh;
            closedir $dh;
            return map { File::Spec->catfile( $dir, $_ ) } @files;
        };
        my $premise = 1;
        $premise = 0 if grep { $_ eq '' || !-f $_ } values %staged;
        unlink $_ for $markers->( $staged{unmarked} );
        for my $marker ( $markers->( $staged{spoofed} ) ) {
            open my $mfh, '>', $marker or die $!;
            print {$mfh} "somebody elses notes, no staging here\n";
            close $mfh;
        }
        unlink $staged{symlink};
        $premise = 0 if !symlink $victim, $staged{symlink};
        $staged{$_} = _age_staging( $staged{$_} ) for qw(genuine unmarked spoofed);
        # Age the symlink shape by its directory, marker and any
        # epoch its name carries, never by following the link.
        {
            my $old = time - 25 * 60 * 60;
            my $dir = dirname( $staged{symlink} );
            my $base_name = basename($dir);
            if ( $base_name =~ s/\d{9,11}/$old/ ) {
                my $aged = File::Spec->catdir( dirname($dir), $base_name );
                if ( rename $dir, $aged ) {
                    $staged{symlink} = File::Spec->catfile( $aged, basename( $staged{symlink} ) );
                    $dir = $aged;
                }
            }
            utime $old, $old, $_ for $markers->( $staged{symlink} );
            system( 'touch', '-h', '-d', "\@$old", $staged{symlink} );
            utime $old, $old, $dir;
        }
        ok( $premise && -l $staged{symlink}
              && index( _slurp( $staged{genuine} ),  'typed-genuine-628' ) >= 0
              && index( _slurp( $staged{unmarked} ), 'typed-unmarked-628' ) >= 0
              && index( _slurp( $staged{spoofed} ),  'typed-spoofed-628' ) >= 0,
            'setup: one genuine, one symlink, one unmarked and one spoofed-marker staging, all aged 25 hours' )
          or diag join ' ', map { "$_=$staged{$_}" } sort keys %staged;
        my ( $sout, $sexit ) = _run_child( $root, 'startup',
            File::Spec->catfile( $child_dir, 'safety628-startup' ), 'unused628', 'unused-628', '' );
        ok( $sexit == 0 && !-e $staged{genuine},
            '628 sweep safety: that same startup does sweep the genuine aged orphan, the spares below are not vacuous' )
          or diag "exit=$sexit $sout";
        is( _slurp($victim), 'victim-628-whole',
            '628 sweep safety: an aged symlink staging is never followed into deleting its outside target' );
        ok( -f $staged{unmarked} && index( _slurp( $staged{unmarked} ), 'typed-unmarked-628' ) >= 0,
            '628 sweep safety: an aged staging shape carrying no marker stands whole, the sweep is marker-bound' );
        ok( -f $staged{spoofed} && index( _slurp( $staged{spoofed} ), 'typed-spoofed-628' ) >= 0,
            '628 sweep safety: an aged staging shape whose marker bytes are not the writers stands whole' );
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
        ok( !$ok && $err =~ /read.?only|not writable/i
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
            ok( !$ok && $err =~ /hard.?link|multiple (?:links|names)|another name|linked/i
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
            system( $strace, '-e',
                'trace=fsync,fdatasync,sync,syncfs,rename,renameat,renameat2,open,openat,close',
                '-o', $trace, $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib",
                "-I$Bin/../blib/arch", $child_path, $root, 'plain', $report,
                'sync628', 'typed-sync-628', '' );
        };
        # Fds tied to paths as the trace runs, so a sync of stdout
        # or any unrelated file proves nothing: before the rename
        # the staging file itself, after it the page directory
        # itself. A global sync() or syncfs in the right order
        # satisfies best effort either side, stated plainly.
        my @lines = split /\r?\n/, _slurp($trace);
        my ( %fd_path, @events );
        for my $line (@lines) {
            if ( $line =~ /\bopen(?:at)?\((?:AT_FDCWD, )?"([^"]+)".*\) = (\d+)\s*\z/ ) { $fd_path{$2} = $1 }
            elsif ( $line =~ /\bclose\((\d+)\)/ ) { delete $fd_path{$1} }
            elsif ( $line =~ /\brename\w*\((?:AT_FDCWD, )?"([^"]+)", (?:AT_FDCWD, )?"([^"]+)"/ ) {
                push @events, [ rename => $1, $2 ];
            }
            elsif ( $line =~ /\bf(?:data)?sync\((\d+)\)/ ) { push @events, [ sync => $fd_path{$1} // '' ] }
            elsif ( $line =~ /\bsync(?:fs\(\d+\))?\(\)/ || $line =~ /\bsyncfs\(/ ) { push @events, [ sync => '*' ] }
        }
        my ($rename_at) = grep { $events[$_][0] eq 'rename' && $events[$_][2] =~ m{/sync628\z} } 0 .. $#events;
        ok( $exit == 0 && defined $rename_at
              && index( _slurp( File::Spec->catfile( $root, 'sync628' ) ), 'typed-sync-628' ) >= 0,
            'setup: the traced save landed whole through its rename' )
          or diag "exit=$exit $out $err events=" . join( '; ', map { join ' ', @$_ } @events );
        my ( $before, $after ) = ( 0, 0 );
        if ( defined $rename_at ) {
            my ( undef, $from, $to ) = @{ $events[$rename_at] };
            my %page_dir = map { $_ => 1 } grep { defined }
              ( dirname($to), $root, abs_path($root) );
            $before = grep { $_->[0] eq 'sync' && ( $_->[1] eq $from || $_->[1] eq '*' ) }
              @events[ 0 .. $rename_at - 1 ];
            $after = $rename_at < $#events && grep {
                $_->[0] eq 'sync' && ( $page_dir{ $_->[1] } || $_->[1] eq '*' )
            } @events[ $rename_at + 1 .. $#events ];
        }
        ok( $before && $after,
            '628 fsync: the staging file itself is synced before the rename and the page directory itself after it, fds tied to paths' )
          or diag "before=" . ( $before // 0 ) . " after=" . ( $after // 0 )
          . " events=" . join( '; ', map { join ' ', @$_ } @events );
        my ( $iout, $ierr, $iexit ) = capture {
            system( $strace, '-e', 'trace=fsync,fdatasync,sync,syncfs',
                '--inject=fsync:error=EIO', '--inject=fdatasync:error=EIO',
                '--inject=syncfs:error=EIO',
                '-o', "$trace.injected", $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib",
                "-I$Bin/../blib/arch", $child_path, $root, 'plain', $report,
                'sync628', 'typed-sync-eio-628', '' );
        };
        my $injected = _slurp("$trace.injected");
        # Best effort, either spelling the cell above accepts: an
        # error-capable sync attempted and answered EIO, or a bare
        # sync() attempted, which answers no error by definition
        # and so can never fail the save. No sync at all reds.
        my $attempted = $injected =~ /\b(?:f(?:data)?sync|syncfs)\b[^\n]*EIO/
          || $injected =~ /^\s*sync\(\)/m;
        ok( $iexit == 0 && $attempted
              && index( _slurp( File::Spec->catfile( $root, 'sync628' ) ), 'typed-sync-eio-628' ) >= 0,
            '628 fsync control: best effort - a sync was attempted in the trace (EIO where it can error, bare sync() where it cannot) and the save still lands whole' )
          or diag "exit=$iexit $iout $ierr trace=$injected";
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
        [ 0602,  'world-writable without world read' ],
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
                  && ( $after & 0600 ) == 0600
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
        my $plain = _mode($file);
        ok( $ok && defined $plain && !( $plain & 07000 ) && !( $plain & 0002 )
              && ( $plain & 0600 ) == 0600
              && index( _slurp($file), 'new-plain-628' ) >= 0,
            '628 modes control: an ordinary shared mode, 0644, lands owner read-write with no special bit and no world write, no exact spelling ruled' )
          or diag $err;
        my ( $new_ok, $new_err ) = _save( $root, 'fresh628', 'fresh-628' );
        my $fresh = _mode( File::Spec->catfile( $root, 'fresh628' ) );
        ok( $new_ok && defined $fresh && ( $fresh & 0600 ) == 0600 && !( $fresh & 07077 ),
            '628 modes control: a new page stands owner read-write and owner-only, never 0000, no special, group or world bit' )
          or diag $new_err;
    }

    # The unchecked marker, at the one meeting a suite can stand:
    # umask 0777 in the fallback home, discovery at the rename.
    SKIP: {
        skip 'root reads a 0000 marker and writes through a read-only parent', 2 if $ROOT;
        my ( $base, $root ) = _layout();
        _save( $root, 'umask628', 'standingpage628' );
        chmod 0555, $base;
        my $report = File::Spec->catfile( $child_dir, 'discover628' );
        unlink $report;
        my ( $out, $exit ) = _run_child( $root, 'discover', $report, 'umask628', 'typedpage628', '' );
        my $during = -e $report ? _slurp($report) : undef;
        my $standing = _slurp( File::Spec->catfile( $root, 'umask628' ) );
        chmod 0755, $base;
        ok( index( $standing, 'standingpage628' ) >= 0 || index( $standing, 'typedpage628' ) >= 0,
            'setup: the umask 0777 writer ran over a standing page, landed or refused, the page never half a page' )
          or diag "exit=$exit $out";
        my $landed = $exit == 0 && index( $standing, 'typedpage628' ) >= 0
          && defined $during && $during eq 'umask628';
        my $refused = $exit != 0 && $out =~ /\S/
          && index( $standing, 'standingpage628' ) >= 0
          && _carrier_count( $base, 'typedpage628' ) == 0;
        ok( $landed || $refused,
            '628 marker: under umask 0777 either the save lands with discovery at the rename listing the standing page alone, no staging leak, or it refuses in words with the standing page whole and no typed copy' )
          or diag "exit=$exit during=" . ( $during // 'none' ) . " $out";
    }

    # EXDEV, the labelled injection: already closed by the
    # any-failure fallback, held here so a narrowing of that
    # fallback cannot lose the crossed device.
    {
        my ( $base, $root ) = _layout();
        my $report = File::Spec->catfile( $child_dir, 'exdev628' );
        my ( $out, $exit ) = _run_child( $root, 'exdev', $report, 'folder628/exdev628', 'exdev-628', '' );
        my @froms = grep { /\S/ } split /\r?\n/, _slurp($report);
        my $page_dir = File::Spec->catdir( $root, 'folder628' );
        my $retry_home = @froms >= 2 ? dirname( dirname( $froms[1] ) ) : '';
        ok( $exit == 0 && @froms >= 2
              && ( abs_path($retry_home) // $retry_home ) eq ( abs_path($page_dir) // $page_dir )
              && index( _slurp( File::Spec->catfile( $page_dir, 'exdev628' ) ), 'exdev-628' ) >= 0,
            '628 EXDEV: a sibling rename answering EXDEV retries staged in the page directory itself, recorded at the seam, and lands whole' )
          or diag "exit=$exit froms=@froms $out";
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
        my $loaded = eval { _store_at($root)->load_saved_page('legacy628.json')->canonical_instruction } // '';
        ok( index( $loaded, 'legacy-self-628' ) >= 0,
            '628 legacy: a legacy id naming its own .json file migrates to a page the store loads back whole, never deleted and never left unmigrated JSON' )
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
    skip 'Windows sweep, refusals, rename, reserved names, trailing dot, ADS and junction are judged on the real Windows leg', 9
      if !$WINDOWS;

    # The ruled sweep and refusals on this leg too, never a typed
    # copy kept for ever behind a POSIX skip. Windows fsync stays
    # a named residual in the header: FlushFileBuffers has no seam
    # this suite can trace, and no cell fakes one.
    {
        my ( $base, $root ) = _layout();
        my $report = File::Spec->catfile( $child_dir, 'win-orphan628' );
        my ( $out, $exit ) = _run_child( $root, 'orphan', $report, 'lost628', 'typed-win-orphan-628', '' );
        my $staging = _slurp($report);
        $staging = _age_staging($staging) if $staging ne '' && -f $staging;
        ok( $exit == 0 && $staging ne '' && -f $staging,
            'setup: a terminated Windows writer left its typed page staged, aged 25 hours' )
          or diag "exit=$exit staging=$staging $out";
        my ( $sout, $sexit ) = _run_child( $root, 'startup', $report, 'unused628', 'unused-628', '' );
        ok( $sexit == 0 && !-e $staging && _carrier_count( $base, 'typed-win-orphan-628' ) == 0,
            '628 Windows orphans: a 25-hour-old staging does not survive startup, typed content retained nowhere' )
          or diag "staging=$staging exit=$sexit $sout";
    }
    {
        my ( $base, $root ) = _layout();
        _save( $root, 'ro628', 'standing-win-ro-628' );
        my $file = File::Spec->catfile( $root, 'ro628' );
        chmod 0444, $file;
        my ( $ok, $err ) = _save( $root, 'ro628', 'typed-win-ro-628' );
        chmod 0666, $file;
        ok( !$ok && $err =~ /read.?only|not writable|permission|access/i
              && index( _slurp($file), 'standing-win-ro-628' ) >= 0
              && _carrier_count( $base, 'typed-win-ro-628' ) == 0,
            '628 Windows read-only: a read-only page is refused naming the reason, standing whole, typed copy nowhere' )
          or diag "ok=" . ( $ok // 'undef' ) . " $err";
    }
    {
        my ( $base, $root ) = _layout();
        _save( $root, 'hard628', 'standing-win-hard-628' );
        my $file  = File::Spec->catfile( $root, 'hard628' );
        my $other = File::Spec->catfile( $base, 'hard628-other-name' );
        my ( $mout, $merr, $mexit ) = capture { system( 'cmd', '/c', 'mklink', '/H', $other, $file ) };
        SKIP: {
            skip 'mklink /H would not hardlink on this Windows leg, named here', 1
              if $mexit != 0 || !-f $other;
            my ( $ok, $err ) = _save( $root, 'hard628', 'typed-win-hard-628' );
            ok( !$ok && $err =~ /hard.?link|multiple (?:links|names)|another name|linked/i
                  && index( _slurp($file),  'standing-win-hard-628' ) >= 0
                  && index( _slurp($other), 'standing-win-hard-628' ) >= 0
                  && _carrier_count( $base, 'typed-win-hard-628' ) == 0,
                '628 Windows hardlink: a page with another name is refused naming the reason, both names whole' )
              or diag "ok=" . ( $ok // 'undef' ) . " $err $mout $merr";
        }
    }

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
    {
        # A junction standing where a page folder would: attempted
        # for real, skipped by name only if mklink /J itself fails.
        my ( $base, $root ) = _layout();
        my $outside = File::Spec->catdir( $base, 'outside628' );
        make_path($outside);
        my $junction = File::Spec->catdir( $root, 'link628' );
        my ( $mout, $merr, $mexit ) = capture { system( 'cmd', '/c', 'mklink', '/J', $junction, $outside ) };
        SKIP: {
            skip 'mklink /J would not make a junction on this Windows leg, named here', 1
              if $mexit != 0 || !-d $junction;
            my ( $ok, $err ) = _save( $root, 'link628/page628', 'typed-junction-628' );
            ok( !$ok && $err =~ /\S/ && _carrier_count( $outside, 'typed-junction-628' ) == 0,
                '628 Windows junction: a page through a junction out of the tree is refused in words, nothing written outside' )
              or diag "ok=" . ( $ok // 'undef' ) . " $err $mout $merr";
        }
    }
}

# Real case-tolerance, captured in this parent before any fake
# Win32 module exists, for the shims below (proof 1389).
$ENV{PIN628_CASE_TOLERANT} = $^O eq 'MSWin32' ? ( File::Spec->case_tolerant ? 1 : 0 ) : 1;

# The HANDLE prototype, both pointer sizes on any leg (Q finding,
# Ryan adjudication 19 Dec 2026). GetFileInformationByHandle takes
# a HANDLE, which is pointer sized: Q on 64-bit, N on 32-bit. A
# hard-coded Q makes Win32::API refuse or misread the import on
# 32-bit Windows, the eval in _windows_link_count swallows it, and
# the hardlink refusal is silently skipped; a hard-coded N would
# truncate a 64-bit HANDLE to 32 bits. No 32-bit leg exists, so
# the seam is driven for real in a child per size: Config ptrsize
# is stood at the size under judgement before the product loads
# (the $Config::Config{ptrsize} road SkillDispatcher already
# takes), and fake Win32 modules first in @INC record exactly what
# the product imports and calls. The fake answers a link count of
# two through the buffer, so a road that never calls, or calls
# with another handle, reds the premise instead of passing empty.
{
    my $fake = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $fake, 'Win32' ), File::Spec->catdir( $fake, 'Win32API' ) );
    my $api_path = File::Spec->catfile( $fake, 'Win32', 'API.pm' );
    open my $afh, '>', $api_path or die "write $api_path: $!";
    print {$afh} <<'FAKEAPI';
package Win32::API;
use strict;
use warnings;
sub _record {
    open my $fh, '>>:raw', $ENV{PIN628_API_REPORT} or die "report: $!";
    print {$fh} join( "\t", @_ ), "\n";
    close $fh or die "close report: $!";
}
sub new {
    my ( $class, @args ) = @_;
    _record( 'new', @args );
    return bless { args => \@args }, $class;
}
sub Call {
    _record( 'call', $_[1], length $_[2] );
    substr( $_[2], 40, 4 ) = pack( 'V', 2 );
    return 1;
}
1;
FAKEAPI
    close $afh or die "close $api_path: $!";
    my $file_path = File::Spec->catfile( $fake, 'Win32API', 'File.pm' );
    open my $ffh, '>', $file_path or die "write $file_path: $!";
    print {$ffh} <<'FAKEFILE';
package Win32API::File;
use strict;
use warnings;
sub GetOsFHandle { return 4660 }
# Proof 1389: this fake stands first in @INC, so on real
# MSWin32 it also answers core File::Spec::Win32, whose
# case_tolerant (reached by PathIdentity and abs2rel on the
# save road) requires Win32API::File and then calls
# GetVolumeInformation outside its eval. A fake carrying only
# GetOsFHandle killed every save cell with an undefined
# subroutine before the product check ran. Answer that one
# core call with the parent process's real case-tolerance
# (captured before any fake exists), never a guessed volume:
# flags carry FS_CASE_SENSITIVE exactly where the real seat
# is not case tolerant.
sub FS_CASE_SENSITIVE { 1 }
sub GetVolumeInformation {
    $_[5] = ( $ENV{PIN628_CASE_TOLERANT} // 1 ) ? 0 : 1;
    return 1;
}
1;
FAKEFILE
    close $ffh or die "close $file_path: $!";

    my $probe = File::Spec->catfile( $fake, 'handle628.pl' );
    open my $pfh, '>', $probe or die "write $probe: $!";
    print {$pfh} <<'PROBE';
use strict;
use warnings;
my ( $ptrsize, $file ) = @ARGV;
require Config;
my %config = %Config::Config;
untie %Config::Config;
%Config::Config = %config;
$Config::Config{ptrsize} = $ptrsize;
require Developer::Dashboard::PageStore;
my $count = Developer::Dashboard::PageStore::_windows_link_count($file);
print 'ptrsize=', $Config::Config{ptrsize}, ' count=', ( $count // 'undef' ), "\n";
PROBE
    close $pfh or die "close $probe: $!";

    my $page = File::Spec->catfile( $fake, 'page628' );
    open my $page_fh, '>', $page or die "write $page: $!";
    print {$page_fh} 'standing-628';
    close $page_fh or die "close $page: $!";

    for my $case ( [ 8, 'QP' ], [ 4, 'NP' ] ) {
        my ( $ptrsize, $wanted ) = @$case;
        my $report = File::Spec->catfile( $fake, "api628-$ptrsize" );
        local $ENV{PIN628_API_REPORT} = $report;
        my ( $out, $err, $exit ) = capture {
            system( $^X, "-I$fake", "-I$Bin/../lib", "-I$Bin/../blib/lib",
                "-I$Bin/../blib/arch", $probe, $ptrsize, $page );
        };
        # Line endings only: a Windows text-mode report carries
        # CRLF and _slurp reads raw, so the CR would ride on the
        # last field (proof 1338). Fields below stay exact.
        my @lines = grep { length } split /\r?\n/, _slurp($report);
        my @new   = grep { /\Anew\t/ } @lines;
        my @call  = grep { /\Acall\t/ } @lines;
        ok( $exit == 0 && $out =~ /ptrsize=$ptrsize count=2\b/
              && @new == 1 && @call == 1
              && $new[0] =~ /\Anew\tkernel32\tGetFileInformationByHandle\t/
              && $call[0] eq "call\t4660\t52",
            "628 HANDLE premise: at ptrsize $ptrsize the real link-count road imports GetFileInformationByHandle once, calls it with the whole handle and a 52 byte buffer, and reads two links back" )
          or diag "exit=$exit out=$out err=$err report=[@lines]";
        my ( undef, undef, undef, $prototype, $returns ) = split /\t/, ( $new[0] // '' );
        is( "$prototype/$returns", "$wanted/I",
            "628 HANDLE: at ptrsize $ptrsize the prototype is $wanted returning I, never the other size (Q refuses on 32-bit and the refusal goes silent, N truncates a 64-bit handle)" );
    }
}

# Hugo PR676 low (19 Dec 2026): the Windows link-count and
# reparse checks fail open on an undeclared runtime dependency.
# Win32::API stands test-only and Win32API::File nowhere, so a
# production Windows install without them silently has neither
# check, and the proof legs carry the test dependency so they
# cannot see it. Two seats. (1) Declaration, judged by running
# the carriers, never by module presence: cpanfile through its
# own DSL and Makefile.PL through a stubbed WriteMakefile, each
# with $^O stood at MSWin32 and at linux, so runtime-on-Windows
# and absent-off-Windows are both forced and an unconditional
# declaration that would break a Linux install reds. dist.ini
# cannot run here, so its sections are parsed for what this
# dist can honour (Ryan ruling B, 19 Dec 2026, Peter evidence):
# the hand Makefile.PL has no [MakeMaker], so [OSPrereqs] and
# [DynamicPrereqs] are fatal or no-op at release time and must
# not stand; [AutoPrereqs] must skip both modules, else the lib
# require lands unconditional in META and Linux is asked for
# them; neither module in any [Prereqs] section. dynamic_config
# is deliberately NOT pinned in dist.ini: core Dist::Zilla
# hard-codes dynamic_config 0 in _build_distmeta, the root has
# no such attribute and [MetaConfig] only dumps x_Dist_Zilla, so
# a root or MetaConfig line would be a vacuous green while META
# still said 0. Setting it honestly needs a MetaProvider plugin
# (for example non-core [Metadata]) or a local inc plugin, which
# is Ryan and Peter's call, with the dzil build smoke reading
# the shipped META back either way. (2) Unread is
# named, never silent: module absent and API failure, both
# checks, in a fresh child per case (so a warn-once road is
# honest), judged as a warning or a refusal naming the check
# and the failure. Fail-closed and named-warning both pass;
# silence and a bare module error do not. Successful reads are
# the controls: a road warning on every call reds there.
{
    my $stage = tempdir( CLEANUP => 1 );
    my $write = sub {
        my ( $path, $text ) = @_;
        make_path( dirname($path) );
        open my $fh, '>', $path or die "write $path: $!";
        print {$fh} $text;
        close $fh or die "close $path: $!";
        return $path;
    };

    my $cpan_probe = $write->( File::Spec->catfile( $stage, 'cpan628.pl' ), <<'CPAN' );
use strict;
use warnings;
my ( $os, $file ) = @ARGV;
our $phase = 'runtime';
sub requires   { print join( "\t", $phase, 'requires',   $_[0] ), "\n" }
sub recommends { print join( "\t", $phase, 'recommends', $_[0] ), "\n" }
sub on { my ( $name, $code ) = @_; local $phase = $name; $code->() }
local $^O = $os;
my $ok = do $file;
die "cpanfile: $@" if $@;
die "cpanfile: $!" if !defined $ok;
CPAN

    my $stub = File::Spec->catdir( $stage, 'stub' );
    $write->( File::Spec->catfile( $stub, 'ExtUtils', 'MakeMaker.pm' ), <<'MM' );
package ExtUtils::MakeMaker;
use strict;
use warnings;
use Exporter qw(import);
our @EXPORT = qw(WriteMakefile);
sub WriteMakefile {
    my %args = @_;
    for my $seat ( [ runtime => $args{PREREQ_PM} ], [ test => $args{TEST_REQUIRES} ] ) {
        my ( $phase, $reqs ) = @$seat;
        print join( "\t", $phase, 'requires', $_ ), "\n" for sort keys %{ $reqs || {} };
    }
    return 1;
}
1;
MM
    $write->( File::Spec->catfile( $stub, 'File', 'ShareDir', 'Install.pm' ), <<'SD' );
package File::ShareDir::Install;
use strict;
use warnings;
use Exporter qw(import);
our @EXPORT_OK = qw(install_share);
sub install_share { return }
sub postamble { return '' }
1;
SD
    my $make_probe = $write->( File::Spec->catfile( $stage, 'make628.pl' ), <<'MAKE' );
use strict;
use warnings;
my ( $os, $file ) = @ARGV;
local $^O = $os;
my $ok = do $file;
die "Makefile.PL: $@" if $@;
die "Makefile.PL: $!" if !defined $ok;
MAKE

    my $carrier = sub {
        my ( $probe, $os, $rel, @inc ) = @_;
        my ( $out, $err, $exit ) = capture {
            system( $^X, ( map { "-I$_" } @inc ), $probe, $os,
                File::Spec->catfile( $Bin, '..', $rel ) );
        };
        my %seen;
        for my $line ( split /\r?\n/, $out ) {
            my ( $phase, $kind, $module ) = split /\t/, $line;
            $seen{$phase}{$module} = $kind if defined $module;
        }
        return ( \%seen, $exit, $err );
    };

    for my $seat (
        [ 'cpanfile',    $cpan_probe, 'cpanfile' ],
        [ 'Makefile.PL', $make_probe, 'Makefile.PL', $stub ],
      )
    {
        my ( $name, $probe, $rel, @inc ) = @$seat;
        my ( $win, $wexit, $werr ) = $carrier->( $probe, 'MSWin32', $rel, @inc );
        my ( $lin, $lexit, $lerr ) = $carrier->( $probe, 'linux',   $rel, @inc );
        ok( $wexit == 0 && $lexit == 0
              && ( $win->{runtime}{'Dancer2'} // '' ) eq 'requires'
              && ( $lin->{runtime}{'Dancer2'} // '' ) eq 'requires',
            "628 declaration premise: $name runs whole at both operating systems and its standing runtime set is read back" )
          or diag "win exit=$wexit err=$werr linux exit=$lexit err=$lerr";
        ok( ( $win->{runtime}{'Win32::API'} // '' ) eq 'requires'
              && ( $win->{runtime}{'Win32API::File'} // '' ) eq 'requires',
            "628 declaration: $name requires Win32::API and Win32API::File at runtime on MSWin32, module form, never test-only or nowhere" )
          or diag "runtime=[@{[ sort keys %{ $win->{runtime} || {} } ]}] test=[@{[ sort keys %{ $win->{test} || {} } ]}]";
        ok( !exists $lin->{runtime}{'Win32::API'} && !exists $lin->{runtime}{'Win32API::File'},
            "628 declaration control: $name carries neither Windows module at runtime off MSWin32, so a Linux install is never asked for them" );
    }

    my $dist = _slurp( File::Spec->catfile( $Bin, '..', 'dist.ini' ) );
    my %section;
    my $current = '';
    for my $line ( split /\r?\n/, $dist ) {
        if ( $line =~ /\A\[([^\]]+)\]/ ) { $current = $1; next }
        $section{$current} .= "$line\n";
    }
    ok( exists $section{'AutoPrereqs'} && exists $section{'Prereqs'}
          && ( $section{'Prereqs'} // '' ) =~ /^Dancer2\s*=/m,
        '628 declaration premise: dist.ini sections are parsed whole, AutoPrereqs and Prereqs standing with the standing runtime set read back' )
      or diag "sections=[@{[ sort keys %section ]}]";
    my @skips = ( $section{'AutoPrereqs'} // '' ) =~ /^skip\s*=\s*(.+?)\s*$/mg;
    my $skipped = sub {
        my ($module) = @_;
        return grep { $module =~ /$_/ } @skips;
    };
    # The standing set is every module [Prereqs] names, read from
    # its declaration lines, never one example: a skip of :: would
    # match both Windows modules and miss Dancer2 while swallowing
    # JSON::XS and nearly all of the :: runtime (Ruth, 19 Dec).
    my @standing = ( $section{'Prereqs'} // '' ) =~ /^([A-Za-z][\w:]*)\s*=/mg;
    my @swallowed = grep { $skipped->($_) } @standing;
    ok( $skipped->('Win32::API') && $skipped->('Win32API::File')
          && @standing >= 5
          && ( grep { $_ eq 'Dancer2' } @standing )
          && !@swallowed,
        '628 declaration: dist.ini AutoPrereqs skips both Windows modules by patterns that really match them, so the lib require never lands unconditional in META, and no skip matches any module named in Prereqs' )
      or diag "skips=[@skips] standing=[@standing] swallowed=[@swallowed]";
    # A section names its plugin short, or full class behind an
    # equals sign ([=Dist::Zilla::Plugin::OSPrereqs] is a real
    # Dist::Zilla form), with an optional instance name after a
    # slash. Judge the plugin's own last name, so neither spelling
    # escapes and MetaProvides::Package is never read as a hit.
    my $plugin = sub {
        my ($name) = @_;
        $name =~ s{\s*/.*\z}{};
        $name =~ s/\A\s*=?\s*//;
        $name =~ s/\s+\z//;
        $name =~ s/.*:://;
        return $name;
    };
    ok( !( grep { $plugin->($_) =~ /\A(?:OSPrereqs|DynamicPrereqs)\z/ } keys %section ),
        '628 declaration: dist.ini carries no OSPrereqs or DynamicPrereqs section in short or full-class form, which need a MakeMaker-generated Makefile.PL this hand dist does not have and would be fatal or no-op at release time' )
      or diag "sections=[@{[ sort keys %section ]}]";
    ok( !( grep { $plugin->($_) eq 'Prereqs'
            && $section{$_} =~ /^Win32(?:::API|API::File)\s*=/m }
          keys %section ),
        '628 declaration control: dist.ini declares neither Windows module unconditional in any Prereqs section' );

    my $fake = File::Spec->catdir( $stage, 'fake' );
    $write->( File::Spec->catfile( $fake, 'Win32', 'API.pm' ), <<'API' );
package Win32::API;
use strict;
use warnings;
die "Win32::API is not installed on this seat\n" if ( $ENV{PIN628_MODE} // '' ) eq 'absent';
sub new { my ( $class, @args ) = @_; return bless { fn => $args[1] }, $class }
sub Call {
    my ( $self, @args ) = @_;
    my $mode = $ENV{PIN628_MODE} // 'ok';
    if ( $self->{fn} eq 'GetFileInformationByHandle' ) {
        return 0 if $mode eq 'callfail' || $mode eq 'linkfail';
        substr( $_[2], 40, 4 ) = pack( 'V', $ENV{PIN628_LINKS} // 2 );
        return 1;
    }
    return 1252 if $self->{fn} eq 'GetACP';
    return 0xFFFFFFFF if $mode eq 'callfail';
    if ( $mode eq 'longfail' ) {
        require Encode;
        my $text = Encode::decode( 'UTF-16LE', $args[0] );
        $text =~ s/\0+\z//;
        my $extended = $text =~ m{\A\\\\\?\\} ? 1 : 0;
        ( my $bare = $text ) =~ s{\A\\\\\?\\}{};
        my $len = length $bare;
        if ( my $log = $ENV{PIN628_LOG} ) {
            open my $fh, '>>:raw', $log or die $!;
            print {$fh} "extended=$extended len=$len\n";
            close $fh;
        }
        # Length-true: only a plain path past 260 answers unread,
        # so a selective-prefix road (plain short, extended long)
        # is judged as the real call would judge it.
        return $len > 260 && !$extended ? 0xFFFFFFFF : 0x10;
    }
    return $ENV{PIN628_ATTRS} // 0x10;
}
1;
API
    $write->( File::Spec->catfile( $fake, 'Win32API', 'File.pm' ), <<'WF' );
package Win32API::File;
use strict;
use warnings;
sub GetOsFHandle { return 4660 }
# Proof 1389: this fake stands first in @INC, so on real
# MSWin32 it also answers core File::Spec::Win32, whose
# case_tolerant (reached by PathIdentity and abs2rel on the
# save road) requires Win32API::File and then calls
# GetVolumeInformation outside its eval. A fake carrying only
# GetOsFHandle killed every save cell with an undefined
# subroutine before the product check ran. Answer that one
# core call with the parent process's real case-tolerance
# (captured before any fake exists), never a guessed volume:
# flags carry FS_CASE_SENSITIVE exactly where the real seat
# is not case tolerant.
sub FS_CASE_SENSITIVE { 1 }
sub GetVolumeInformation {
    $_[5] = ( $ENV{PIN628_CASE_TOLERANT} // 1 ) ? 0 : 1;
    return 1;
}
1;
WF
    my $unread_probe = $write->( File::Spec->catfile( $stage, 'unread628.pl' ), <<'UNREAD' );
use strict;
use warnings;
my ( $check, $path ) = @ARGV;
require Developer::Dashboard::PageStore;
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };
my $result = eval {
    $check eq 'link'
      ? Developer::Dashboard::PageStore::_windows_link_count($path)
      : Developer::Dashboard::PageStore::_windows_reparse($path);
};
my $error = $@ // '';
s/\s+/ /g for $error, @warnings;
print 'result=', ( defined $result ? $result : 'undef' ), "\n";
print "error=$error\n";
print 'warnings=', join( ' | ', @warnings ), "\n";
UNREAD
    my $page = $write->( File::Spec->catfile( $stage, 'page628' ), 'standing-628' );
    my $drive = sub {
        my ( $check, $mode, $attrs ) = @_;
        local $ENV{PIN628_MODE}  = $mode;
        local $ENV{PIN628_ATTRS} = $attrs // 0x10;
        my ( $out, $err, $exit ) = capture {
            system( $^X, "-I$fake", "-I$Bin/../lib", "-I$Bin/../blib/lib",
                "-I$Bin/../blib/arch", $unread_probe, $check, $page );
        };
        my %got = $out =~ /^(\w+)=(.*)$/gm;
        $got{exit} = $exit;
        $got{err}  = $err;
        return \%got;
    };
    my $failure = qr/unread|unable|could not|cannot|failed|refus|unavailable|missing|not\s+(?:read|available|installed)/i;
    for my $case (
        [ 'link',    'absent',   qr/link/i,                  'the modules absent' ],
        [ 'link',    'callfail', qr/link/i,                  'GetFileInformationByHandle answering failure' ],
        [ 'reparse', 'absent',   qr/reparse|junction|attributes/i, 'the modules absent' ],
        [ 'reparse', 'callfail', qr/reparse|junction|attributes/i, 'GetFileAttributesW answering 0xFFFFFFFF on a standing path' ],
      )
    {
        my ( $check, $mode, $named, $shape ) = @$case;
        my $got  = $drive->( $check, $mode );
        my $said = join ' ', grep { length } ( $got->{error} // '' ), ( $got->{warnings} // '' );
        ok( $got->{exit} == 0 && $said =~ $named && $said =~ $failure,
            "628 unread named: the Windows $check check with $shape warns or refuses naming the check and the failure, never passing in silence" )
          or diag "exit=$got->{exit} result=$got->{result} said=[$said] err=$got->{err}";
    }
    my $link_ok = $drive->( 'link', 'ok' );
    ok( $link_ok->{exit} == 0 && ( $link_ok->{result} // '' ) eq '2'
          && !( $link_ok->{error} // '' ) && !( $link_ok->{warnings} // '' ),
        '628 unread control: a link count read whole answers two and says nothing' )
      or diag "result=$link_ok->{result} error=$link_ok->{error} warnings=$link_ok->{warnings}";
    my $junction = $drive->( 'reparse', 'ok', 0x400 );
    my $plain    = $drive->( 'reparse', 'ok', 0x10 );
    ok( ( $junction->{result} // '' ) eq '1' && ( $plain->{result} // '' ) eq '0'
          && !( $junction->{warnings} // '' ) && !( $plain->{warnings} // '' )
          && !( $junction->{error} // '' ) && !( $plain->{error} // '' ),
        '628 unread control: attributes read whole judge junction and plain apart and say nothing' )
      or diag "junction=$junction->{result}/$junction->{warnings} plain=$plain->{result}/$plain->{warnings}";
    # Hugo re-scan L1 (19 Dec 2026): warning-only is not enough
    # for reparse. An existing ancestor whose attributes are
    # unread must refuse the save in words, every occurrence
    # (warn-once per process left later junction saves silent),
    # while link-count unread may stay a warning (rename never
    # writes through a hardlink) and a not-yet-existing ancestor
    # is not judged at all. Driven through real save_page in a
    # child with Windows simulated at the product's own seam and
    # the fake Win32 modules above; on real Windows the same road.
    # Long path: plain UTF-16LE without the extended prefix can
    # answer unread past 260; the cell stages exactly that and
    # accepts either honest road - refused in words, or saved
    # because the attributes call really carried the prefix -
    # never a silent save on an unread answer.
    my $save_probe = $write->( File::Spec->catfile( $stage, 'save628.pl' ), <<'SAVE' );
use strict;
use warnings;
my ( $root, $id, $marker, $times ) = @ARGV;
require Developer::Dashboard::Platform;
$Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
require Developer::Dashboard::PageStore;
require Developer::Dashboard::PageDocument;
require Developer::Dashboard::PathRegistry;
require File::Temp;
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
my $store = Developer::Dashboard::PageStore->new( paths =>
    Developer::Dashboard::PathRegistry->new( home => File::Temp::tempdir( CLEANUP => 1 ) ) );
my $sep = ':' . ( '-' x 80 ) . ':';
for my $n ( 1 .. $times ) {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    my $ok = eval {
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: Pin628\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n" ) );
        1;
    };
    my $error = $@ // '';
    s/\s+/ /g for $error, @warnings;
    print "attempt$n=", ( $ok ? 'saved' : 'refused' ), "\n";
    print "error$n=$error\n";
    print "warnings$n=", join( ' | ', @warnings ), "\n";
}
SAVE
    my $drive_save = sub {
        my ( $mode, $root, $id, $times, $attrs, $links ) = @_;
        local $ENV{PIN628_MODE}  = $mode;
        local $ENV{PIN628_ATTRS} = $attrs // 0x10;
        local $ENV{PIN628_LINKS} = $links // 1;
        my $log = File::Spec->catfile( $stage, "log628-$$.txt" );
        unlink $log;
        local $ENV{PIN628_LOG} = $log;
        my ( $out, $err, $exit ) = capture {
            system( $^X, "-I$fake", "-I$Bin/../lib", "-I$Bin/../blib/lib",
                "-I$Bin/../blib/arch", $save_probe, $root, $id, 'typed-628', $times // 1 );
        };
        my %got = $out =~ /^(\w+)=(.*)$/gm;
        $got{exit} = $exit;
        $got{err}  = $err;
        $got{log}  = _slurp($log);
        return \%got;
    };
    my $fresh_root = sub {
        my $root = File::Spec->catdir( tempdir( CLEANUP => 1 ), 'root' );
        make_path( File::Spec->catdir( $root, 'sub628' ) );
        return $root;
    };
    my $refusal = qr/reparse|junction|attributes/i;
    {
        # Premise, proof 1389: the fake must not break core.
        my ( $out, $err, $exit ) = capture {
            system( $^X, "-I$fake", '-MFile::Spec::Win32', '-e',
                'print File::Spec::Win32->case_tolerant(q{C:}), q{ }, File::Spec::Win32->abs2rel(q{C:\\a\\b}, q{C:\\a})' );
        };
        ok( $exit == 0 && $out eq "$ENV{PIN628_CASE_TOLERANT} b",
            '628 shim premise: with the fake Win32 modules first in @INC, core File::Spec::Win32 case_tolerant answers the real seat value and abs2rel works, so no save cell can die on an undefined GetVolumeInformation' )
          or diag "exit=$exit out=[$out] err=$err";
    }
    for my $mode (qw(callfail absent)) {
        my $root = $fresh_root->();
        my $got  = $drive_save->( $mode, $root, 'sub628/page628', 2 );
        ok( $got->{exit} == 0
              && ( $got->{attempt1} // '' ) eq 'refused'
              && ( $got->{attempt2} // '' ) eq 'refused'
              && ( $got->{error1} // '' ) =~ $refusal
              && ( $got->{error2} // '' ) =~ $refusal
              && !-e File::Spec->catfile( $root, 'sub628', 'page628' ),
            "628 fail closed: reparse unread ($mode) for an existing ancestor refuses the save in words every occurrence in one process, never warn-once then silent, and nothing lands" )
          or diag "exit=$got->{exit} a1=$got->{attempt1} e1=[$got->{error1}] a2=$got->{attempt2} e2=[$got->{error2}] w2=[$got->{warnings2}] err=$got->{err}";
    }
    {
        my $root = $fresh_root->();
        my $got  = $drive_save->( 'ok', $root, 'sub628/page628', 1, 0x10 );
        ok( ( $got->{attempt1} // '' ) eq 'saved'
              && _slurp( File::Spec->catfile( $root, 'sub628', 'page628' ) ) =~ /typed-628/,
            '628 fail closed control: attributes read plain save whole' )
          or diag "a=$got->{attempt1} e=[$got->{error1}] err=$got->{err}";
        my $jroot = $fresh_root->();
        my $j = $drive_save->( 'ok', $jroot, 'sub628/page628', 1, 0x400 );
        ok( ( $j->{attempt1} // '' ) eq 'refused'
              && !-e File::Spec->catfile( $jroot, 'sub628', 'page628' ),
            '628 fail closed control: a junction ancestor read whole is still refused' )
          or diag "a=$j->{attempt1} e=[$j->{error1}]";
        my $nroot = File::Spec->catdir( tempdir( CLEANUP => 1 ), 'root' );
        make_path($nroot);
        my $n = $drive_save->( 'callfail', $nroot, 'new628/page628', 1 );
        ok( ( $n->{attempt1} // '' ) eq 'saved',
            '628 fail closed control: a not-yet-existing ancestor is not judged, unread never bricks a new folder' )
          or diag "a=$n->{attempt1} e=[$n->{error1}] err=$n->{err}";
    }
    {
        my $root = $fresh_root->();
        $write->( File::Spec->catfile( $root, 'sub628', 'page628' ), 'standing-628' );
        my $got = $drive_save->( 'linkfail', $root, 'sub628/page628', 1 );
        ok( ( $got->{attempt1} // '' ) eq 'saved'
              && ( $got->{warnings1} // '' ) =~ /link/i,
            '628 fail closed boundary: link-count unread stays a named warning and the save lands, rename never writes through a hardlink' )
          or diag "a=$got->{attempt1} e=[$got->{error1}] w=[$got->{warnings1}]";
    }
    SKIP: {
        # Staging itself can be impossible: a real Windows leg
        # without long paths will not hold a 325-char ancestor,
        # and an unguarded make_path (or tempdir cleanup) would
        # kill the file instead of judging the cell. Guard both,
        # skip by name there; simulated legs still judge it, and
        # the skip never counts as a pass.
        my $base = tempdir( CLEANUP => 0 );
        my $clear = sub {
            eval { File::Path::remove_tree( $base, { error => \my $ignored } ) };
        };
        my $root = File::Spec->catdir( $base, 'root' );
        my @parts = ('d' x 60) x 5;
        my $ancestor = File::Spec->catdir( $root, @parts );
        my $staged = eval { make_path($ancestor); -d $ancestor };
        if ( !$staged ) {
            $clear->();
            skip 'this filesystem will not hold an ancestor past 260 characters, so the long-path cell is judged on the simulated legs, never passed here', 1;
        }
        my $got = $drive_save->( 'longfail', $root, join( '/', @parts, 'page628' ), 1 );
        my $landed = -e File::Spec->catfile( $ancestor, 'page628' );
        my @calls = ( $got->{log} // '' ) =~ /extended=([01]) len=(\d+)/g;
        my @long;
        while (@calls) {
            my ( $extended, $len ) = splice @calls, 0, 2;
            push @long, $extended if $len > 260;
        }
        ok( length($ancestor) > 260 && @long
              && ( ( ( $got->{attempt1} // '' ) eq 'refused'
                     && ( $got->{error1} // '' ) =~ $refusal && !$landed )
                || ( ( $got->{attempt1} // '' ) eq 'saved' && $landed
                     && !( grep { !$_ } @long ) ) ),
            '628 fail closed long path: past 260 a plain-path unread answer refuses in words, or the save lands only because every attributes call past 260 carried the extended prefix, never silent on unread' )
          or diag "len=" . length($ancestor) . " a=$got->{attempt1} e=[$got->{error1}] w=[$got->{warnings1}] log=[$got->{log}] landed=$landed err=$got->{err}";
        $clear->();
    }
}


done_testing();

__END__

=head1 NAME

t/1215-issue628-pagestore-atomic-writer.t - issue 628, the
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

Fsync is judged at the Linux syscall seam with fds tied to paths:
the staging file itself before the rename, the page directory
itself after it, a global sync() or syncfs in the right order
satisfying best effort, and the EIO cell first proving a sync was
attempted in its trace: EIO where the spelling can error, a bare
sync() accepted as attempted where it cannot. No power
loss is claimed, and legs without strace skip by name. Windows
judges the sweep, both refusals and a real junction attempt on
its own leg; FlushFileBuffers has no traceable seam here and
stays a named residual, never faked. A 0444 page and
a hardlinked page are refused in words; a writable file in a
read-only directory already refused and stands as a guard.

Residuals, deliberately unpinned and for the ticket to name: the
unchecked chown behind a group mode, which no suite user can stage
honestly - a file owned by the writer under a foreign group wants
a second account, and as root the chown simply lands; what a
non-EXDEV sibling failure may mask, unruled, the fallback today
retrying any failure; sweep ownership, unstageable as one user;
an aged live writer, a staging held or backdated past 24 hours
while its writer stands at the rename, which wants a ruling first
if the sweep is purely age; Windows fsync as above; and the t/1191
storage cells move, an acceptance criterion unmet here by design,
its own split pass to rule and do, never a deletion here. Sweep
safety that is pinned: a genuine aged orphan swept in the same
startup that spares a symlink target, an unmarked shape and a
spoofed-marker shape, the contract being marker-bound. The ticket's standing coverage line is stale:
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

    prove -lv t/1215-issue628-pagestore-atomic-writer.t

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
master world-writable stands on the new page; bounded, with an ordinary
0644 landing owner read-write beside it, it greens.

=cut
