use strict;
use warnings;
use utf8;

# Issue 722: a Windows directory junction home splits the C and
# Perl ps1 state trees. Perl identity resolves symlinks and
# junctions component-wise (-l/readlink in PathIdentity), the C
# engine uses lexical _fullpath on Windows, and the state key is
# md5 of that identity string in both engines - so the same home
# hashes to two trees, collectors missing and the stopped record
# ignored, silently.
#
# AC1 REPRODUCED, build 1452, Windows, 20 Dec 2026, at the
# staging head: premises green (-l=1, readlink the real home,
# spellings differ, Perl key through the junction the real key,
# exactly one hashed root before), then the junction render lost
# the ok indicator, brought the stopped collector back and made
# a second hashed root beside the Perl one. runtime.json bytes
# were green there only because the C render wrote its NEW tree
# and left Perl's file alone; a one-tree fix that still spells
# the runtime root through the link rewrites that file (probed
# on POSIX, where one tree already stands and the spelling
# rewrite is pre-existing behaviour, requirement 5, recorded
# exact in the diags and never silently waived). AC2 on Windows
# is bytes unchanged, strict, in every linked cell below.
#
# The full pins: junction home, junctioned ancestor, physical
# cwd against linked home and the reverse (ancestor layers
# judged by a broken layer config that must be read, the
# t/1186 12b shape), chained links, a relative target, a
# self-referential link spelled repeatedly, loop and dangling
# loud with no tree and no hang, forward-slash junction
# spelling (585 separator parity beside the link), spaces and
# non-ASCII, and same-spelling case and 8.3 controls. Case and
# 8.3 are judged as Perl and C agreeing on the SAME supplied
# spelling, never as a folded hash: miscased descendant layers
# are issue 723, and a same-spelling disagreement red here is
# reported to Ryan, not absorbed into this ticket.
# GetFinalPathNameByHandle alone is not accepted by the ticket
# (on-disk case, expanded 8.3, prefix): the case and 8.3
# same-spelling cells are where that road reds, because Perl
# hashes the supplied spelling and the final path does not.
#
# Named unrun, never passes: unreadable reparse data (cannot be
# staged without corrupting NTFS), a home at a drive root, UNC
# where the leg offers no share, 8.3 where the volume makes no
# short name, a true unresolvable junction loop where mklink
# refuses to build one, and a Windows relative symlink target
# (junctions store an absolute target; a directory symlink
# needs rights the leg is not assumed to have - the relative
# junction argument is pinned, the relative symlink target is
# pinned on POSIX). Skips below name the class; no skip is a
# pass claim.

use Config ();
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp ();
use IPC::Open3 ();
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

my $REPO     = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $HELPER   = File::Spec->catfile( $REPO, 'share', 'private-cli', 'ps1' );
my $PATH_SEP = $Config::Config{path_sep};
my $WIN      = $^O eq 'MSWin32';
delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
my $STAMP = qr/\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/;

require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;
require Developer::Dashboard::Collector;
require Developer::Dashboard::IndicatorStore;

sub _run {
    my (@cmd) = @_;
    my ( $err_fh, $err_name ) = File::Temp::tempfile( UNLINK => 1 );
    binmode $err_fh, ':raw';
    my $pid = IPC::Open3::open3( undef, my $out_fh, '>&' . fileno($err_fh), @cmd );
    die "cannot run @cmd: $!" if !$pid;
    binmode $out_fh, ':raw';
    my ( $out, $err );
    # No hang is part of the loop cells: a render that walks a
    # loop for ever dies here by name instead of eating the leg.
    my $timed_out = 0;
    {
        local $SIG{ALRM} = sub { $timed_out = 1; kill 9, $pid };
        alarm 60;
        { local $/; $out = <$out_fh>; }
        alarm 0;
    }
    waitpid $pid, 0;
    my $status = $?;
    seek $err_fh, 0, 0;
    { local $/; $err = <$err_fh>; }
    $out = '' if !defined $out;
    $err = '' if !defined $err;
    $err .= "\nTIMED OUT after 60 seconds\n" if $timed_out;
    utf8::decode($out) if !utf8::is_utf8($out);
    utf8::decode($err) if !utf8::is_utf8($err);
    return ( $status >> 8, $status & 127, $out, $err );
}

sub _run_ps1 {
    my ( $state, $home, $cwd ) = @_;
    local %ENV = %ENV;
    delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
    $ENV{HOME} = $home;
    $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
    $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    $ENV{PERL5LIB} = join $PATH_SEP,
      File::Spec->catdir( $REPO, 'blib', 'lib' ),
      File::Spec->catdir( $REPO, 'blib', 'arch' ),
      File::Spec->catdir( $REPO, 'lib' ),
      ( $ENV{PERL5LIB} || '' );
    return _run( $^X, $HELPER, '--cwd', $cwd, '--mode', 'compact' );
}

sub _slurp {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "$file: $!";
    local $/; my $bytes = <$fh>; close $fh;
    return defined $bytes ? $bytes : '';
}

# One isolated fixture per cell: a Perl-built home holding an ok
# collector and a stopped collector, exactly as t/1186 12b
# builds it, so a second tree in one cell can never poison or
# green the next.
sub _fixture {
    my (%a) = @_;
    my ( $home, $cwd, $state ) = @a{qw(home cwd state)};
    make_path($cwd);
    my $key;
    {
        local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
        my $paths = Developer::Dashboard::PathRegistry->new(
            home => $home, cwd => $cwd,
            workspace_roots => [$cwd], project_roots => [$cwd] );
        my $config = Developer::Dashboard::Config->for_path_config($paths);
        my $global = $config->load_global;
        $global->{collectors} = [
            map { +{ name => $_->[0], command => 'true', cwd => 'home', interval => 60,
                     indicator => { name => $_->[0], icon => $_->[1], priority => 1 } } }
            [ 'okprobe722', 'K' ], [ 'stopprobe722', 'X' ] ];
        $config->save_global($global);
        my $collector = Developer::Dashboard::Collector->new( paths => $paths );
        for my $n (qw(okprobe722 stopprobe722)) {
            $collector->mark_run_started( $n, { last_started_at => '2026-01-01T00:00:00' } );
            $collector->mark_run_finished( $n, exit_code => 0 );
        }
        $collector->record_stopped('stopprobe722');
        require Developer::Dashboard::JSON;
        my $rec_file = File::Spec->catfile( $paths->collector_dir('stopprobe722'), 'status.json' );
        my $rec = Developer::Dashboard::JSON::json_decode( _slurp($rec_file) );
        $rec->{$_} = '2026-01-01T00:00:01' for qw(last_completed_at last_run last_success_at);
        open my $wfh, '>', $rec_file or die $!;
        print {$wfh} Developer::Dashboard::JSON::json_encode($rec); close $wfh;
        my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
        $store->sync_collectors( $config->collectors );
        for my $n (qw(okprobe722 stopprobe722)) {
            my $r = $store->get_indicator($n);
            $store->set_indicator( $n, %{ $r || {} }, status => 'ok' );
        }
        $key = $paths->state_root_key;
    }
    my $fx = { home => $home, cwd => $cwd, state => $state, key => $key,
               meta_file => File::Spec->catfile( $state, $key, 'runtime.json' ) };
    is_deeply( _roots($fx), [$key], "premise $a{label}: Perl built exactly its one hashed root" );
    $fx->{meta} = _slurp( $fx->{meta_file} );
    ok( length $fx->{meta}, "premise $a{label}: runtime metadata stands" );
    return $fx;
}

sub _roots {
    my ($fx) = @_;
    return [] if !-d $fx->{state};
    opendir my $dh, $fx->{state} or die "$fx->{state}: $!";
    my @d = sort grep { /\A[0-9a-f]{32}\z/ } readdir $dh;
    closedir $dh; return \@d;
}

sub _judge {
    my ( $fx, $label, $h, $c, %o ) = @_;
    my ( $rc, $sig, $out, $err ) = _run_ps1( $fx->{state}, $h, $c );
    { my $d = $out; utf8::encode($d); diag "$label stdout: $d"; }
    diag "$label stderr: $err" if $err ne '';
    is( $rc, 0, "$label: exit code 0" );
    is( $sig, 0, "$label: no signal" );
    like( $out, $STAMP, "$label: timestamp, never empty success" );
    is( $err, '', "$label: stderr empty" );
    like( $out, qr/\x{2705}K/, "$label: the Perl ok indicator is read, not a fresh missing one" );
    unlike( $out, qr/[\x{2705}\x{1F6A8}]X/, "$label: the Perl stopped record keeps its collector off the line" );
    is_deeply( _roots($fx), [ $fx->{key} ], "$label: no second hashed root - one tree both engines" );
    my $after = _slurp( $fx->{meta_file} );
    if ( ( $WIN || $o{meta_strict} ) && !$o{meta_record} ) {
        # AC2 strict on Windows, every linked cell: one tree is
        # not enough if the render still spells the runtime root
        # through the link and rewrites Perl's metadata.
        is( $after, $fx->{meta}, "$label: runtime.json bytes unchanged" );
    }
    else {
        # POSIX pre-existing, requirement 5: one tree stands and
        # the C render may rewrite only the runtime_root spelling.
        # Recorded exact, judged that nothing else moves, never a
        # green-by-skip and not a 722 fix.
        my ($before_root) = $fx->{meta} =~ /"runtime_root"\s*:\s*"([^"]*)"/;
        my ($after_root)  = $after =~ /"runtime_root"\s*:\s*"([^"]*)"/;
        diag "$label runtime_root before=[$before_root] after=[$after_root]";
        my $strip = sub { my $s = shift; $s =~ s/"runtime_root"\s*:\s*"[^"]*"/"runtime_root":"X"/; $s };
        is( $strip->($after), $strip->( $fx->{meta} ),
            "$label: metadata moves in the runtime_root spelling at most, recorded above" );
        ok( defined $after_root && length $after_root, "$label: runtime_root still named whole" );
    }
    return $out;
}

# A layer is judged by its config, t/1186 12b: a malformed
# config.json in a layer above the cwd must die loudly naming
# that file. The clean render of the same tree ran first, so a
# layer never found reds here and nothing else can answer.
sub _broken_layer_read {
    my ( $fx, $label, $layer_parent, $marker, $h, $c ) = @_;
    my $dir = File::Spec->catdir( $layer_parent, '.developer-dashboard', 'config' );
    make_path($dir);
    my $file = File::Spec->catfile( $dir, 'config.json' );
    open my $fh, '>', $file or die $!;
    print {$fh} '{broken722';
    close $fh;
    my ( $rc, $sig, $out, $err ) = _run_ps1( $fx->{state}, $h, $c );
    isnt( $rc, 0, "$label: a broken ancestor layer above the cwd is read, not lost" );
    is( $sig, 0, "$label: no signal" );
    like( $err, qr/decode/i, "$label: stderr names the decode failure" );
    like( $err, qr/\Q$marker\E/, "$label: stderr names the ancestor layer file" );
}

sub _link {
    my ( $link, $target, $label ) = @_;
    if ($WIN) {
        my ( $rc, $sig, $out, $err ) = _run( 'cmd', '/c', 'mklink', '/J', $link, $target );
        diag "mklink /J $label rc=$rc out=$out err=$err";
        is( $rc, 0, "premise $label: mklink /J made the junction, no admin assumed" );
    }
    else {
        ok( symlink( $target, $link ), "premise $label: symlink made" ) or diag "symlink: $!";
    }
    ok( -d $link, "premise $label: the link is a directory" );
    my $is_l = -l $link ? 1 : 0;
    my $read = readlink $link;
    diag "premise $label: -l=$is_l readlink=" . ( defined $read ? $read : '<undef>' )
      . " link=$link target=$target";
    ok( $is_l, "premise $label: -l sees the link, as PathIdentity walks it" );
    return $link;
}

sub _perl_key {
    my ( $fx, $h, $c ) = @_;
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $fx->{state};
    return Developer::Dashboard::PathRegistry->new(
        home => $h, cwd => $c,
        workspace_roots => [$c], project_roots => [$c] )->state_root_key;
}

my $base = '' . File::Temp->newdir( CLEANUP => 0 );
my $seq  = 0;
sub _cell_base { my $d = File::Spec->catdir( $base, 'c' . ++$seq ); make_path($d); $d }

# 1. AC1/AC2, the reproduced cell: junction home, control first.
{
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'home', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    _judge( $fx, 'real home control', $home, $cwd, meta_strict => 1 );
    my $link = _link( File::Spec->catdir( $b, 'linkhome722' ), $home, 'home' );
    isnt( $link, $home, 'premise home: link and real spellings differ, so one tree is a real judgement' );
    my $lcwd = File::Spec->catdir( $link, 'work' );
    is( _perl_key( $fx, $link, $lcwd ), $fx->{key},
        'premise home: Perl state key through the link is the real key' );
    is_deeply( _roots($fx), [ $fx->{key} ], 'premise home: exactly one hashed root before the C linked render' );
    _judge( $fx, $WIN ? 'junction home' : 'symlink home control', $link, $lcwd );
}

# 2. A junctioned ancestor of home and project, with the layer
#    between home and cwd read through the link.
{
    my $b = _cell_base();
    my $anc  = File::Spec->catdir( $b, 'anc722' );
    my $home = File::Spec->catdir( $anc, 'home722' );
    my $proj = File::Spec->catdir( $home, 'proj722' );
    my $cwd  = File::Spec->catdir( $proj, 'sub', 'deep' );
    my $fx = _fixture( label => 'ancestor', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    my $lanc = _link( File::Spec->catdir( $b, 'linkanc722' ), $anc, 'ancestor' );
    my $lhome = File::Spec->catdir( $lanc, 'home722' );
    my $lcwd  = File::Spec->catdir( $lhome, 'proj722', 'sub', 'deep' );
    is( _perl_key( $fx, $lhome, $lcwd ), $fx->{key}, 'premise ancestor: Perl key through the linked ancestor' );
    _judge( $fx, 'junctioned ancestor', $lhome, $lcwd );
    _broken_layer_read( $fx, 'junctioned ancestor layer', $proj, 'proj722', $lhome, $lcwd );
}

# 3/4. Physical cwd against linked home, and the reverse. The
# descendant check is the seam: lexical identity makes home stop
# being the stop directory, the layer vanishes, and the broken
# config cell reds even where the hash cell alone might be read
# as the whole story.
for my $arm ( [ 'physical cwd, linked home', 1 ], [ 'linked cwd, physical home', 0 ] ) {
    my ( $label, $linked_home ) = @{$arm};
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $proj = File::Spec->catdir( $home, 'proj722' );
    my $cwd  = File::Spec->catdir( $proj, 'sub', 'deep' );
    my $fx = _fixture( label => $label, home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    my $link = _link( File::Spec->catdir( $b, 'linkhome722' ), $home, $label );
    my $lcwd = File::Spec->catdir( $link, 'proj722', 'sub', 'deep' );
    my ( $h, $c ) = $linked_home ? ( $link, $cwd ) : ( $home, $lcwd );
    is( _perl_key( $fx, $h, $c ), $fx->{key}, "premise $label: Perl key is the real key" );
    _judge( $fx, $label, $h, $c );
    _broken_layer_read( $fx, "$label layer", $proj, 'proj722', $h, $c );
}

# 5. Chained links within the bound: four links deep, each
#    premise recorded. A fix that resolves one hop, or only the
#    leaf component, reds here.
{
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'chain', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    my $target = $home;
    my $link;
    for my $n ( 1 .. 4 ) {
        $link = _link( File::Spec->catdir( $b, "chain722-$n" ), $target, "chain $n" );
        $target = $link;
    }
    my $lcwd = File::Spec->catdir( $link, 'work' );
    is( _perl_key( $fx, $link, $lcwd ), $fx->{key}, 'premise chain: Perl key through four links' );
    _judge( $fx, 'chained links', $link, $lcwd );
}

# 6. Relative target. POSIX: the symlink target itself is
#    relative. Windows: junctions store an absolute target, so
#    the junction is made with relative arguments from its own
#    directory and the stored spelling is recorded; a relative
#    directory symlink needs rights not assumed here, named in
#    the head comment, never claimed.
{
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'relative', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    my $link = File::Spec->catdir( $b, 'rellink722' );
    require Cwd;
    my $here = Cwd::getcwd();
    chdir $b or die "chdir $b: $!";
    if ($WIN) {
        my ( $rc, $sig, $out, $err ) = _run( 'cmd', '/c', 'mklink', '/J', 'rellink722', 'realhome722' );
        diag "mklink /J relative rc=$rc out=$out err=$err";
        is( $rc, 0, 'premise relative: junction made from relative arguments' );
    }
    else {
        ok( symlink( 'realhome722', 'rellink722' ), 'premise relative: relative symlink target made' );
        is( readlink($link), 'realhome722', 'premise relative: the stored target is relative whole' );
    }
    chdir $here or die "chdir back: $!";
    ok( -l $link && -d $link, 'premise relative: the link stands as a directory' );
    diag 'premise relative: readlink=' . ( readlink($link) // '<undef>' );
    my $lcwd = File::Spec->catdir( $link, 'work' );
    is( _perl_key( $fx, $link, $lcwd ), $fx->{key}, 'premise relative: Perl key is the real key' );
    _judge( $fx, 'relative target', $link, $lcwd );
}

# 7. Self-referential link spelled repeatedly: home/j is home,
#    HOME is home/j/j/j. Finite, correct, and a hop counter that
#    refuses a repeated component instead of a true loop reds.
{
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'selfref', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    _link( File::Spec->catdir( $home, 'j722' ), $home, 'selfref' );
    my $h = File::Spec->catdir( $home, 'j722', 'j722', 'j722' );
    my $c = File::Spec->catdir( $h, 'work' );
    ok( -d $c, 'premise selfref: the repeated spelling is a real directory' );
    is( _perl_key( $fx, $h, $c ), $fx->{key}, 'premise selfref: Perl key is the real key' );
    _judge( $fx, 'self-referential repeated', $h, $c );
}

# 8. Loop and dangling: loud named failure, no tree, no hang
#    (the 60 second alarm in _run names a hang in stderr).
sub _loud_no_tree {
    my ( $label, $b, $h ) = @_;
    my $state = File::Spec->catdir( $b, 'state-loud' );
    my $cwd = File::Spec->catdir( $b, 'work' );
    make_path($cwd);
    my ( $rc, $sig, $out, $err ) = _run_ps1( $state, $h, $cwd );
    diag "$label rc=$rc err=$err";
    isnt( $rc, 0, "$label: loud failure, never a silent render" );
    ok( length $err, "$label: stderr names the failure" );
    unlike( $err, qr/TIMED OUT/, "$label: no hang" );
    is_deeply( _roots( { state => $state } ), [], "$label: no hashed state tree minted" );
}
{
    my $b = _cell_base();
    my $target = File::Spec->catdir( $b, 'gonetarget722' );
    make_path($target);
    my $link = _link( File::Spec->catdir( $b, 'dangle722' ), $target, 'dangling' );
    remove_tree($target);
    ok( -l $link && !-d $link, 'premise dangling: the link stands, its target is gone' );
    _loud_no_tree( 'dangling link home', $b, $link );
}
{
    my $b = _cell_base();
    if ($WIN) {
        # Try to build a true loop for real: L to T, T removed,
        # T as a junction back to L. If mklink refuses, the class
        # is unstageable on this leg and named, never a pass.
        my $t = File::Spec->catdir( $b, 'loopt722' );
        make_path($t);
        my $l = _link( File::Spec->catdir( $b, 'loopl722' ), $t, 'loop first' );
        remove_tree($t);
        my ( $rc, $sig, $out, $err ) = _run( 'cmd', '/c', 'mklink', '/J', $t, $l );
        diag "mklink /J loop second rc=$rc out=$out err=$err";
        if ( $rc == 0 && -l $t ) {
            ok( !-d $l, 'premise loop: the junction loop resolves to no directory' );
            _loud_no_tree( 'junction loop home', $b, $l );
        }
        else {
            skip 'true unresolvable junction loop unstageable: mklink refused the second junction, named unrun', 5;
        }
    }
    else {
        my $l1 = File::Spec->catdir( $b, 'loop1' );
        my $l2 = File::Spec->catdir( $b, 'loop2' );
        symlink( $l2, $l1 ) or die $!;
        symlink( $l1, $l2 ) or die $!;
        ok( -l $l1 && !-d $l1, 'premise loop: the symlink loop resolves to no directory' );
        _loud_no_tree( 'symlink loop home', $b, $l1 );
    }
}

# 9. Forward-slash linked spelling: 585 separator parity beside
#    the link, so a reparse walk that only splits on backslash
#    reds. POSIX this is the native spelling and a control.
{
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'separators', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    my $link = _link( File::Spec->catdir( $b, 'linkhome722' ), $home, 'separators' );
    my $h = $link; $h =~ tr{\\}{/};
    my $c = "$h/work";
    diag "premise separators: HOME=$h";
    _judge( $fx, 'forward-slash linked home', $h, $c );
}

# 10. Spaces and non-ASCII in the real and linked names.
{
    my $b = _cell_base();
    # Bytes whole: a flagged string downgrades in %ENV and the
    # engines would judge different names, a fixture fault.
    my $e = "\x{e9}"; utf8::encode($e);
    my $home = File::Spec->catdir( $b, "ho me caf${e}722" );
    my $cwd  = File::Spec->catdir( $home, 'wo rk' );
    my $fx = _fixture( label => 'spaces non-ASCII', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    # Metadata bytes are recorded, not gated, in this cell only:
    # the real-home control itself proved Perl JSON and C spell a
    # non-ASCII runtime_root in different encodings before any
    # link exists (20 Dec 2026, Linux). That pre-existing
    # encoding disagreement is named to Ryan in the record; the
    # link is judged by tree, ok and stopped, and every ASCII
    # linked cell keeps AC2 bytes strict.
    _judge( $fx, 'spaces non-ASCII control', $home, $cwd, meta_record => 1 );
    my $link = _link( File::Spec->catdir( $b, "li nk caf${e}722" ), $home, 'spaces non-ASCII' );
    my $lcwd = File::Spec->catdir( $link, 'wo rk' );
    is( _perl_key( $fx, $link, $lcwd ), $fx->{key}, 'premise spaces non-ASCII: Perl key is the real key' );
    _judge( $fx, 'spaces non-ASCII linked', $link, $lcwd, meta_record => 1 );
}

# 11. Case, same supplied spelling both engines. Perl builds
#     with the miscased HOME on Windows and C renders the same
#     spelling: one tree or a same-spelling disagreement for
#     Ryan (723), never a folded hash demanded here. A
#     final-path-only fix reds: it answers on-disk case.
{
    my $b = _cell_base();
    my $ondisk = File::Spec->catdir( $b, 'MixedCaseHome722' );
    make_path( File::Spec->catdir( $ondisk, 'Work' ) );
    my $supplied = $WIN ? uc($ondisk) : $ondisk;
    diag "premise case: on disk=$ondisk supplied=$supplied";
    ok( -d $supplied, 'premise case: the supplied spelling is a directory on this leg' );
    my $cwd = File::Spec->catdir( $supplied, $WIN ? 'WORK' : 'Work' );
    my $fx = _fixture( label => 'case', home => $supplied, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    _judge( $fx, 'case same spelling', $supplied, $cwd, meta_strict => 1 );
}

# 12. 8.3 short name, same supplied spelling both engines, and
#     a junction to the long home rendered through the link
#     beside it. No short name on the volume is named unrun.
SKIP: {
    skip '8.3 short names are a Windows class, unrun on this leg', 10 if !$WIN;
    my $b = _cell_base();
    my $ondisk = File::Spec->catdir( $b, 'longhome722directory' );
    make_path( File::Spec->catdir( $ondisk, 'work' ) );
    my ( $rc, $sig, $out, $err ) = _run( 'cmd', '/c', "for %I in (\"$ondisk\") do \@echo %~sI" );
    my ($short) = $out =~ /(\S+~\d+\S*)/;
    diag "premise 8.3: long=$ondisk short=" . ( $short // '<none>' ) . " raw=$out $err";
    skip '8.3 unstageable: this volume made no short name, named unrun', 10
      if !defined $short || $short eq $ondisk || !-d $short;
    my $cwd = File::Spec->catdir( $short, 'work' );
    my $fx = _fixture( label => '8.3', home => $short, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    _judge( $fx, '8.3 same spelling', $short, $cwd, meta_strict => 1 );
}

# 13. UNC where the leg offers one, drive root and unreadable
#     reparse named. The UNC cell is same-spelling agreement
#     through the share spelling of a real home.
SKIP: {
    skip 'UNC is a Windows class, unrun on this leg', 10 if !$WIN;
    my $b = _cell_base();
    my ( $volume, $dirs ) = File::Spec->splitpath( $b, 1 );
    my ($drive) = $volume =~ /\A([A-Za-z]):/;
    my $unc_base = defined $drive ? "\\\\localhost\\$drive\$" . $dirs : undef;
    diag 'premise UNC: ' . ( $unc_base // '<no drive>' );
    skip 'UNC unstageable: no localhost administrative share on this leg, named unrun', 10
      if !defined $unc_base || !-d $unc_base;
    my $home = File::Spec->catdir( $unc_base, 'unchome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'UNC', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    _judge( $fx, 'UNC same spelling', $home, $cwd, meta_strict => 1 );
}
SKIP: {
    skip 'drive-root home unstageable in an isolated leg tree, named unrun', 1;
}
SKIP: {
    skip 'unreadable reparse data unstageable without corrupting NTFS, named unrun', 1;
}

done_testing();

__END__

=pod

=head1 NAME

t/1256-issue722-junction-state.t - a junction or symlink home keeps one C and Perl ps1 state tree

=head1 PURPOSE

Issue 722 whole: junction home, junctioned ancestor, physical
cwd against linked home and the reverse with ancestor layers
judged by a broken layer config, chained links, a relative
target, a self-referential link spelled repeatedly, loop and
dangling loud with no tree and no hang, forward-slash linked
spelling, spaces and non-ASCII, and same-spelling case, 8.3
and UNC controls. AC2 runtime.json bytes are strict on Windows
in every linked cell. Unstageable classes - unreadable reparse
data, drive-root home, UNC without a share, 8.3 without a short
name, a true junction loop mklink refuses, a Windows relative
symlink target - are named unrun, never passes.

=head1 WHY IT EXISTS

Perl identity resolves symlinks and junctions component-wise
while the C engine used lexical _fullpath on Windows, and the
state key is md5 of the identity string in both engines, so one
home hashed to two trees: collectors missing, stopped records
ignored, runtime.json duplicated, ancestor layers lost, all
silent. AC1 reproduced on Windows build 1452 on 20 Dec 2026:
premises green, then the junction render lost the ok indicator,
brought the stopped collector back and made a second hashed
root. Its runtime.json cell was green only because the new tree
was written and Perl's file left alone, so the bytes cell stays
strict against a one-tree fix that still spells the runtime
root through the link.

=head1 WHEN TO USE

Run when changing PathIdentity, the C ps1 realpath or identity
seats in xlib/Ps1Engine.h, or the state root key. The Windows
leg judges the junctions; a POSIX green is the control and
proves nothing about reparse points. Miscased descendant layers
are issue 723; the case cell here is same-spelling agreement
only.

=head1 HOW TO USE

Run it under prove from the repository root, in a built tree:

  prove -Ilib -Iblib/lib -Iblib/arch t/1256-issue722-junction-state.t

=head1 WHAT USES IT

t/15 requires the POD heads this file carries. t/1186 section
12b is the separator one-tree and broken-layer shape this file
mirrors; the 585 separator parity must stay intact beside it.

=head1 EXAMPLES

Example: before the fix on Windows, the junction render created
a second hashed root beside the Perl one, lost the ok fragment
and brought the stopped collector back; after it, every linked
spelling reads the Perl tree whole, the ancestor layer is read
in both cwd directions, and runtime.json bytes do not move.

=cut
