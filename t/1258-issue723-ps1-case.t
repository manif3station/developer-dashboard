use strict;
use warnings;
use utf8;

# Issue 723 real pins (not staging). AC1 reproduced on build 1455
# (both arms lost the miscased ancestor layer); Ryan ruled
# drive-letter canonpath parity IN 723 (not 722) and ASCII-only
# folding. Cells assert the WANTED behaviour: defect cells red on
# master, controls green. Hash spelling is asserted exactly
# (drive letter only converges; miscased spellings keep their own
# Perl key; orphan trees untouched). Junction identity is 722.
#
# A broken layer is judged by malformed config.json (t/1186): found
# dies naming the file and decode, lost renders clean. A valid
# ancestor layer carries its own collector, rendered exactly once
# beside home. Git arm layer stands between home and project root.

use Config ();
use Cwd ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp ();
use IPC::Open3 ();
use Test::More;
use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";


# Exact fixed plan (777 AC3), arithmetic every leg. Skips emit
# their exact named counts, so stageable or not never moves it:
# POSIX 10 = 1 canonpath premise + 9 seam cells (build-fail skip 9).
# Windows 201 = S1 52 (26/arm) + S2 18 + S2b 22 + drive-root 3
# + S3 15 + S4 3 + S5 6 + S6 2 + S7 8 + S8 8 + S9 3 + S10 10
# (=150, proven on the leg by proof 1501, plan 1..150)
# + S11 6 + S11b 6 + S12 2 + S13 37 (premise 1, tolerant probe 1
# + 13 + drive-relative tolerant 3 + bare unused drive 3, rooted
# missing premise 1, sensitive premise 1 + 14; the sensitive
# premise HARD both Windows legs, premise-red skip 14; rooted
# sensitive/unqueryable skip 3, bare-drive skip 3; every S13
# helper run asserts exit 0, CodeRabbit 4994961022). A dropped cell
# reds the plan.
plan tests => $^O eq 'MSWin32' ? 201 : 10;

# POSIX // parity (hostile fault 3): judged at the compiled C seam,
# because staging a real / layer through the helper would chmod the
# leg's root. same_or_descendant_path, so either fix road passes
# (Windows-only class split, or POSIX // collapsed in identity).
if ( $^O ne 'MSWin32' ) {
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $tmp = File::Temp->newdir;
    open my $cfh, '>', "$tmp/p723.c" or die $!;
    # Whole class, not root only (Priya attack4): a root-"/"-only
    # special case must red the mixed-spelling shapes below. Both
    # honest roads green them (Windows-only class split, or POSIX
    # leading separators collapsed as Perl canonpath does).
    is( File::Spec->canonpath('//nonexist723/x'), '/nonexist723/x',
        'POSIX // premise: Perl canonpath collapses leading separators' );
    print {$cfh} "#define PERL_NO_GET_CONTEXT\n#include \"EXTERN.h\"\n#include \"perl.h\"\n#include \"XSUB.h\"\n#include \"Ps1Engine.h\"\n",
      'int main(int argc,char**argv){ printf("%d %d %d %d %d %d %d %d %d\n",',
      ' same_or_descendant_path("//nonexist723/x","/"),',
      ' same_or_descendant_path("/nonexist723/x","/"),',
      ' same_or_descendant_path(argv[1],argv[2]),',
      ' same_or_descendant_path("/nonexist723evil/x","/nonexist723"),',
      ' same_or_descendant_path("//nonexist723/x","/nonexist723"),',
      ' same_or_descendant_path("///nonexist723/x","/"),',
      ' same_or_descendant_path("//nonexist723/x","//"),',
      ' same_or_descendant_path("/nonexist723/x","//nonexist723"),',
      ' same_or_descendant_path("//nonexist723evil/x","/nonexist723")); return 0; }' . "\n";
    close $cfh;
    my $core = $Config::Config{archlibexp} . '/CORE';
    my $link = $^O eq 'darwin' ? '-Wl,-undefined,dynamic_lookup' : '-Wl,--unresolved-symbols=ignore-all';
    my $cc = ( split / /, $Config::Config{cc} )[0];
    my $build = qx{$cc -I$core -I$repo/xlib $tmp/p723.c -o $tmp/p723 $link -lm 2>&1};
  SKIP: {
        skip "C seam harness did not build on this leg ($build), named unrun never a pass", 9 if !-x "$tmp/p723";
        my $exist = File::Temp->newdir;
        my $out = qx{$tmp/p723 //${\substr("$exist",1)} $exist};
        chomp $out; my @r = split / /, $out;
        is( $r[0], 1, 'POSIX //: nonexistent // spelling descends from root exactly as before 723' );
        is( $r[1], 1, 'POSIX control: plain nonexistent descends from root' );
        is( $r[2], 1, 'POSIX control: existing // path resolves onto itself' );
        is( $r[3], 0, 'POSIX control: sibling prefix still refused' );
        is( $r[4], 1, 'POSIX // class: //nonexist723/x descends from plain /nonexist723' );
        is( $r[5], 1, 'POSIX // class: ///nonexist723/x descends from root' );
        is( $r[6], 1, 'POSIX // class: //nonexist723/x descends from //' );
        is( $r[7], 1, 'POSIX // class: plain /nonexist723/x descends from //nonexist723' );
        is( $r[8], 0, 'POSIX // class: // sibling prefix still refused, collapse never widens' );
    }
    exit 0;
}

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $HELPER = File::Spec->catfile( $REPO, 'share', 'private-cli', 'ps1' );
delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
require Developer::Dashboard::PathIdentity;
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;
require Developer::Dashboard::Collector;
require Developer::Dashboard::IndicatorStore;
require Digest::MD5;

# Diagnostics must never kill the staging (build 1453 died in a
# diag before any deciding cell): every diag computation runs
# guarded and reports its death by name instead. Assertions are
# untouched.
sub _diag {
    my ( $label, $code ) = @_;
    my $value = eval { $code->() };
    my $err = $@;
    diag $err ? "$label DIAG DIED: $err" : "$label=" . ( defined $value ? $value : 'undef' );
    return;
}

sub _run_ps1 {
    my ( $home, $cwd, $state, $extra_env, $proc_dir ) = @_;
    $extra_env ||= {};
    local %ENV = %ENV;
    delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
    $ENV{HOME} = $home;
    $ENV{$_} = $extra_env->{$_} for keys %$extra_env;
    $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
    $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    $ENV{PERL5LIB} = join $Config::Config{path_sep},
      File::Spec->catdir( $REPO, 'blib', 'lib' ),
      File::Spec->catdir( $REPO, 'blib', 'arch' ),
      File::Spec->catdir( $REPO, 'lib' ),
      grep { defined && length } ( $ENV{PERL5LIB} );
    my ( $err_fh, $err_name ) = File::Temp::tempfile( UNLINK => 1 );
    binmode $err_fh, ':raw';
    my ( $out_fh, $out_name ) = File::Temp::tempfile( UNLINK => 1 );
    binmode $out_fh, ':raw';
    # 777: relative layers are governed by the PROCESS directory,
    # so the child must really start there, not only take --cwd.
    my $back;
    if ($proc_dir) { require Cwd; $back = Cwd::getcwd(); chdir $proc_dir or die "chdir $proc_dir: $!"; }
    my $pid = eval { IPC::Open3::open3( undef, '>&' . fileno($out_fh), '>&' . fileno($err_fh),
        $^X, $HELPER, '--cwd', $cwd, '--mode', 'compact' ) };
    my $spawn_err = $@;
    if ($back) { chdir $back or die "chdir back $back: $!"; }
    die $spawn_err if $spawn_err;
    die "cannot run ps1 helper: $!" if !$pid;
    # Bounded: a hung helper reds by name, never eats the leg.
    require POSIX;
    my $status; my $deadline = time + 60;
    while (1) {
        my $r = waitpid( $pid, POSIX::WNOHANG() );
        if ( $r == $pid ) { $status = $?; last }
        if ( time >= $deadline ) {
            kill 'KILL', $pid; waitpid $pid, 0;
            return ( 124, '', '723 TIMEOUT: ps1 helper hung past 60 seconds' );
        }
        select undef, undef, undef, 0.1;
    }
    seek $out_fh, 0, 0; my $out; { local $/; $out = <$out_fh>; }
    seek $err_fh, 0, 0; my $err; { local $/; $err = <$err_fh>; }
    $out //= ''; $err //= '';
    utf8::decode($out) if !utf8::is_utf8($out);
    utf8::decode($err) if !utf8::is_utf8($err);
    return ( $status >> 8, $out, $err );
}

sub _broken_layer {
    my ($parent) = @_;
    my $dir = File::Spec->catdir( $parent, '.developer-dashboard', 'config' );
    make_path($dir);
    my $file = File::Spec->catfile( $dir, 'config.json' );
    open my $fh, '>', $file or die $!;
    print {$fh} '{broken723'; close $fh;
    return $file;
}

sub _tree {
    my ($git) = @_;
    my $base = File::Temp->newdir;
    my $home = File::Spec->catdir( $base, 'MixedCase723' );
    my $mid  = File::Spec->catdir( $home, 'MidLayer723' );
    my $proj = File::Spec->catdir( $mid, 'Proj723' );
    my $cwd  = File::Spec->catdir( $proj, 'Sub', 'Deep' );
    make_path($cwd);
    if ($git) {
        make_path( File::Spec->catdir( $proj, '.git' ) );
        open my $fh, '>', File::Spec->catfile( $proj, '.git', 'HEAD' ) or die $!;
        print {$fh} "ref: refs/heads/case723\n"; close $fh;
    }
    _broken_layer($mid);
    return ( $base, $home, $cwd, File::Spec->catdir( $base, 'state723' ) );
}


sub _roots {
    my ($state) = @_;
    return [] if !-d $state;
    opendir my ($dh), $state or die $!;
    my @d = sort grep { /\A[0-9a-f]{32}\z/ } readdir $dh; closedir $dh;
    return \@d;
}

# Perl-built ok + stopped home collectors, t/1186's proven shape.
sub _collectors_impl {
    my ( $home, $cwd, $state, %opt ) = @_;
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
            [ 'okprobe723', 'K' ], [ 'stopprobe723', 'X' ] ];
        if ( $opt{extra} ) {
            # 1495: save_global writes the DEEPEST runtime layer
            # (config_root), so it overwrote the ancestor config
            # this fixture stages and M could never render. Home
            # collectors go in the home layer file itself.
            require Developer::Dashboard::JSON;
            my $hdir = File::Spec->catdir( $home, '.developer-dashboard', 'config' );
            make_path($hdir);
            open my $hfh, '>', File::Spec->catfile( $hdir, 'config.json' ) or die $!;
            print {$hfh} Developer::Dashboard::JSON::json_encode($global); close $hfh;
        } else { $config->save_global($global) }
        my $collector = Developer::Dashboard::Collector->new( paths => $paths );
        for my $n ( qw(okprobe723 stopprobe723), @{ $opt{extra} || [] } ) {
            $collector->mark_run_started( $n, { last_started_at => '2026-01-01T00:00:00' } );
            $collector->mark_run_finished( $n, exit_code => 0 );
        }
        $collector->record_stopped('stopprobe723') if !$opt{unstopped};
        require Developer::Dashboard::JSON;
        my $f = File::Spec->catfile( $paths->collector_dir('stopprobe723'), 'status.json' );
        open my $rfh, '<', $f or die $!; local $/;
        my $rec = Developer::Dashboard::JSON::json_decode(<$rfh>); close $rfh;
        $rec->{$_} = '2026-01-01T00:00:01' for qw(last_completed_at last_run last_success_at);
        open my $wfh, '>', $f or die $!;
        print {$wfh} Developer::Dashboard::JSON::json_encode($rec); close $wfh;
        my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
        $store->sync_collectors( $config->collectors );
        for my $n ( qw(okprobe723 stopprobe723), @{ $opt{extra} || [] } ) {
            my $r = $store->get_indicator($n);
            $store->set_indicator( $n, %{ $r || {} }, status => 'ok' );
        }
        $key = $paths->state_root_key;
    }
    return $key;
}

# A fixture death must fail cells, never kill the file (1487).
sub _collectors {
    my $key = eval { _collectors_impl(@_) };
    if ($@) { diag "723 collectors fixture died: $@"; return undef; }
    return $key;
}

# Proof 1476 lesson: a substitution whose /e code runs a second
# match can lose $1 (a captureless successful match clears it), so
# the drive flip silently DELETED the drive letter and staged
# HOME ":\..." - a test fault, not product. Drive spellings are
# built by substr here, and every premise judges the exact shape:
# same length, same tail, same letter in the wanted case, real dir.
sub _drive_case {
    my ( $path, $want ) = @_;
    die "723 staging: no plain drive in $path" if $path !~ /\A[A-Za-z]:/;
    my $d = substr $path, 0, 1;
    return ( $want eq 'lc' ? lc $d : uc $d ) . substr $path, 1;
}
sub _drive_shape_ok {
    my ( $new, $orig, $want ) = @_;
    return length($new) == length($orig)
      && substr( $new, 1 ) eq substr( $orig, 1 )
      && substr( $new, 0, 1 ) eq ( $want eq 'lc' ? lc substr( $orig, 0, 1 ) : uc substr( $orig, 0, 1 ) )
      && -d $new;
}
# Found is compound: nonzero alone greened the 1476 crash. A layer
# is found only when the run fails AND names that layer AND decode.
sub _layer_found {
    my ( $rc, $err, $layer ) = @_;
    return $rc != 0 && $err =~ $layer && $err =~ /decode/i;
}

# 1. The defect itself, both arms: miscased HOME/cwd must find the
# ancestor layer (red on master, build 1455 proved it lost), with
# same-case twins and the Perl control as premises.
for my $arm ( [ 'no-git', 0 ], [ 'git', 1 ] ) {
    my ( $label, $git ) = @$arm;
    my ( $base, $home, $cwd, $state ) = _tree($git);
    my $home_lc = lc $home;
    my $cwd_uc  = uc $cwd;
    ok( -d $home_lc && -d $cwd_uc, "$label: premise, volume answers both miscased spellings" );
    isnt( $home_lc, $home, "$label: premise, HOME differs in case" );
    ok( Developer::Dashboard::PathIdentity::_same_or_descendant_path(
            $cwd_uc, $home_lc, empty_fallback => 0 ),
        "$label: Perl control, miscased cwd descends from miscased home" );
    my ( $rc0, $out0, $err0 ) = _run_ps1( $home, $cwd, $state . '-same' );
    ok( _layer_found( $rc0, $err0, qr/MidLayer723/i ), "$label same-case control: layer read loudly, not any crash" ) or diag "rc=$rc0 err=$err0";
    like( $err0, qr/MidLayer723/i, "$label same-case control: layer named" );
    my ( $rc, $out, $err ) = _run_ps1( $home_lc, $cwd_uc, $state );
    ok( _layer_found( $rc, $err, qr/MidLayer723/i ), "$label miscased: ancestor layer found, not lost, not any crash" ) or diag "rc=$rc err=$err";
    like( $err, qr/MidLayer723/i, "$label miscased: stderr names the layer" );
    like( $err, qr/decode/i, "$label miscased: decode failure named" );
    # Trailing separators and forward slashes, same tree.
    my ( $rc2, undef, $err2 ) = _run_ps1( $home_lc . '\\', $cwd_uc . '\\', $state . '-trail' );
    ok( _layer_found( $rc2, $err2, qr/MidLayer723/i ), "$label miscased trailing separators: layer still found, not any crash" ) or diag "rc=$rc2 err=$err2";
    like( $err2, qr/MidLayer723/i, "$label trailing: layer named, not any crash" );
    like( $err2, qr/decode/i, "$label trailing: decode named" );
    # Redundant and mixed separators.
    ( my $red_h = $home_lc ) =~ s/\\/\\\\\\\\/g;
    ( my $red_c = $cwd_uc ) =~ s/\\(\w)/\/$1/;
    my ( $rcr, undef, $errr ) = _run_ps1( $red_h, $red_c, $state . '-red' );
    ok( _layer_found( $rcr, $errr, qr/MidLayer723/i ), "$label redundant/mixed separators: layer found, not any crash" ) or diag "rc=$rcr err=$errr";
    like( $errr, qr/MidLayer723/i, "$label redundant: layer named" );
    like( $errr, qr/decode/i, "$label redundant: decode named" );
    ( my $fwd_h = $home_lc ) =~ tr{\\}{/};
    ( my $fwd_c = $cwd_uc ) =~ tr{\\}{/};
    my ( $rc3, undef, $err3 ) = _run_ps1( $fwd_h, $fwd_c, $state . '-fwd' );
    ok( _layer_found( $rc3, $err3, qr/MidLayer723/i ), "$label miscased forward slashes: layer still found, not any crash" ) or diag "rc=$rc3 err=$err3";
    like( $err3, qr/MidLayer723/i, "$label forward: layer named" );
    like( $err3, qr/decode/i, "$label forward: decode named" );
    # Drive case alone, whole class: rest of each spelling exact.
    # Both directions, both lowercase, and drive-case joined with
    # forward slashes and trailing separators (the miscased cells
    # above join drive case with component case; these isolate it).
    my @drive_shapes = (
        [ 'HOME lc drive, cwd uc',  _drive_case( $home, 'lc' ), 'lc', _drive_case( $cwd, 'uc' ), 'uc' ],
        [ 'HOME uc drive, cwd lc',  _drive_case( $home, 'uc' ), 'uc', _drive_case( $cwd, 'lc' ), 'lc' ],
        [ 'both lc drive',          _drive_case( $home, 'lc' ), 'lc', _drive_case( $cwd, 'lc' ), 'lc' ],
    );
    ( my $df_h = _drive_case( $home, 'lc' ) ) =~ tr{\\}{/};
    ( my $df_c = _drive_case( $cwd,  'uc' ) ) =~ tr{\\}{/};
    my $shape_n = 0;
    for my $shape (@drive_shapes) {
        my ( $name, $h, $hw, $c, $cw ) = @$shape; $shape_n++;
        ok( _drive_shape_ok( $h, $home, $hw ) && _drive_shape_ok( $c, $cwd, $cw ),
            "$label drive-case $name premise: exact length, tail, letter and case, real dirs" )
          or diag "home=[$h] cwd=[$c]";
        my ( $rc4, undef, $err4 ) = _run_ps1( $h, $c, $state . "-drive$shape_n" );
        ok( _layer_found( $rc4, $err4, qr/MidLayer723/i ),
            "$label drive-case $name: layer found and decode named, not any crash" )
          or diag "rc=$rc4 err=$err4";
    }
    ok( $df_h =~ /\A[a-z]:\// && $df_c =~ /\A[A-Z]:\// && -d $df_h && -d $df_c,
        "$label drive-case forward premise: lc/uc drive, forward slashes, real dirs" )
      or diag "home=[$df_h] cwd=[$df_c]";
    my ( $rc5, undef, $err5 ) = _run_ps1( $df_h, $df_c, $state . '-drivefwd' );
    ok( _layer_found( $rc5, $err5, qr/MidLayer723/i ),
        "$label drive-case forward slashes: layer found, not any crash" )
      or diag "rc=$rc5 err=$err5";
    my ( $rc6, undef, $err6 ) = _run_ps1( _drive_case( $home, 'lc' ) . '\\',
        _drive_case( $cwd, 'uc' ) . '\\', $state . '-drivetrail' );
    ok( _layer_found( $rc6, $err6, qr/MidLayer723/i ),
        "$label drive-case trailing separators: layer found, not any crash" )
      or diag "rc=$rc6 err=$err6";
}

# 2. Stop and home-exclusion seats (a descendant-only fix reds
# here): a broken layer ABOVE home must never be read miscased,
# and the home collector renders exactly once with no extra
# hashed root beyond the same-case count.
for my $arm ( [ 'no-git', 0 ], [ 'git', 1 ] ) {
    my ( $label, $git ) = @$arm;
    my $base = File::Temp->newdir;
    my $home = File::Spec->catdir( $base, 'MixedCase723' );
    my $mid  = File::Spec->catdir( $home, 'MidLayer723' );
    my $proj = File::Spec->catdir( $mid, 'Proj723' );
    my $cwd  = File::Spec->catdir( $proj, 'Sub', 'Deep' );
    make_path($cwd);
    if ($git) {
        make_path( File::Spec->catdir( $proj, '.git' ) );
        open my $fh, '>', File::Spec->catfile( $proj, '.git', 'HEAD' ) or die $!;
        print {$fh} "ref: refs/heads/case723\n"; close $fh;
    }
    # No mid layer here. Broken above-home bait planted AFTER Perl
    # fixture building (1487: Perl's own miscased stop walk read it
    # and killed the file; that Perl defect is pinned below).
    my $state = File::Spec->catdir( $base, 'state723' );
    my $key = _collectors( $home, $cwd, $state . '-same' );
    # Miscased: HOME lowercase whole (drive included), cwd upper.
    # Perl state for the supplied spelling is built by Perl itself
    # in its own state dir, so one-root is judged against Perl.
    # Both fixtures first, then the bait, then every C run - a
    # control before the bait exists judges nothing (Priya 7).
    my $home_lc = lc $home; my $cwd_uc = uc $cwd;
    my $pkey = _collectors( $home_lc, $cwd_uc, $state );
    _broken_layer("$base");
    my ( $rc0, $out0, $err0 ) = _run_ps1( $home, $cwd, $state . '-same' );
    is( $rc0, 0, "$label stop control: same-case clean, above-home layer unread" );
    like( $out0, qr/\x{2705}K/, "$label stop control: ok collector renders" );
    my $same_roots = scalar @{ _roots( $state . '-same' ) };
    ok( $same_roots >= 1, "$label stop control: hashed roots stand ($same_roots)" );
    # Perl product pin (1487): _ancestor_runtime_layers stop compares
    # _path_identity strings exactly, so UC cwd ancestors never equal
    # lc home and Perl walks above home. Designed red until fixed.
    my @perl_layers = eval { Developer::Dashboard::PathRegistry->new(
        home => $home_lc, cwd => $cwd_uc,
        workspace_roots => [$cwd_uc], project_roots => [$cwd_uc] )->runtime_layers };
    diag "723 perl layers died: $@" if $@;
    # Exact set, not absence: a stop-only fix that still collects
    # the UC home candidate (case-exact exclusion) must red here.
    is_deeply( [ map { lc $_ } @perl_layers ],
        [ lc File::Spec->catdir( $home, '.developer-dashboard' ) ],
        "$label Perl stop+exclusion: exactly the one home layer, no overrun, no duplicate-case home" )
      or diag "layers=@perl_layers";
    my ( $rc, $out, $err ) = _run_ps1( $home_lc, $cwd_uc, $state );
    is( $rc, 0, "$label miscased stop: clean, never overruns to the broken layer above home" )
      or diag "err=$err";
    is( $err, '', "$label miscased stop: stderr empty" );
    is( scalar( () = $out =~ /\x{2705}K/g ), 1,
        "$label miscased: ok collector exactly once, home layer not double-counted" );
    unlike( $out, qr/[\x{2705}\x{1F6A8}]X/, "$label miscased: stopped collector stays off" );
    is_deeply( _roots($state), [$pkey],
        "$label miscased: exactly Perl's one hashed root, no duplicate-case home root" );
}

# 2b. Valid ancestor layer exactly once (Priya fault 1), both arms:
# mid layer carries its own collector M beside home K; stopped X
# separated by an unstopped twin that really shows it.
for my $arm ( [ 'no-git', 0 ], [ 'git', 1 ] ) {
    my ( $label, $git ) = @$arm;
    my $base = File::Temp->newdir;
    my $home = File::Spec->catdir( $base, 'MixedCase723' );
    my $mid  = File::Spec->catdir( $home, 'MidLayer723' );
    my $proj = File::Spec->catdir( $mid, 'Proj723' );
    my $cwd  = File::Spec->catdir( $proj, 'Sub', 'Deep' );
    make_path($cwd);
    if ($git) { make_path( File::Spec->catdir( $proj, '.git' ) );
        open my $fh, '>', File::Spec->catfile( $proj, '.git', 'HEAD' ) or die $!;
        print {$fh} "ref: refs/heads/case723\n"; close $fh; }
    my $mdir = File::Spec->catdir( $mid, '.developer-dashboard', 'config' );
    make_path($mdir);
    open my $mfh, '>', File::Spec->catfile( $mdir, 'config.json' ) or die $!;
    print {$mfh} '{"collectors":[{"name":"midprobe723","command":"true","cwd":"home","interval":60,"indicator":{"name":"midprobe723","icon":"M","priority":1}}]}';
    close $mfh;
    my $state = File::Spec->catdir( $base, 'state723' );
    # Unstopped same-case twin: X and M really render.
    _collectors( $home, $cwd, $state . '-twin', extra => ['midprobe723'], unstopped => 1 );
    my ( $rc0, $out0, $err0 ) = _run_ps1( $home, $cwd, $state . '-twin' );
    is( $rc0, 0, "$label valid twin: renders" ) or diag $err0;
    like( $out0, qr/\x{2705}M/, "$label valid twin: ancestor collector renders same-case" );
    like( $out0, qr/\x{2705}X/, "$label valid twin: unstopped X renders, so stopped absence is read not dropped" );
    my $pkey = _collectors( lc $home, uc $cwd, $state, extra => ['midprobe723'] );
    # Exact Perl key SET: a hashed root per runtime layer (hostile
    # fault 1, my one-root cell red a correct fix). Perl derives
    # both supplied layer spellings itself.
    my $perl_paths = Developer::Dashboard::PathRegistry->new(
        home => lc $home, cwd => uc $cwd,
        workspace_roots => [ uc $cwd ], project_roots => [ uc $cwd ] );
    my @layer_keys = sort map { $perl_paths->_state_root_key($_) } $perl_paths->runtime_roots;
    is( scalar @layer_keys, 2, "$label valid designed: Perl stop+exclusion gives exactly two layer keys" );
    isnt( $layer_keys[0], $layer_keys[1], "$label valid premise: layer keys distinct" );
    ok( ( grep { defined $pkey && $_ eq $pkey } @layer_keys ), "$label valid premise: runtime key in the set" );
    my ( $rc, $out, $err ) = _run_ps1( lc $home, uc $cwd, $state );
    is( $rc, 0, "$label valid miscased: renders" ) or diag $err;
    is( scalar( () = $out =~ /\x{2705}M/g ), 1, "$label valid miscased: ancestor layer exactly once" );
    is( scalar( () = $out =~ /\x{2705}K/g ), 1, "$label valid miscased: home exactly once beside it" );
    unlike( $out, qr/[\x{2705}\x{1F6A8}]X/, "$label valid miscased: stopped read and off" );
    is_deeply( _roots($state), \@layer_keys,
        "$label valid miscased: exactly Perl's layer key set, none dropped, no duplicate-case extra" );
}

# Drive-root boundary: the two cells below are PERL CONTROLS only
# (PathIdentity, already correct on master); they judge nothing in
# Ps1Engine. The bounded named skip is the WHOLE C drive-root
# statement: C at a real drive root is unrun, never claimed.
{
    ok( Developer::Dashboard::PathIdentity::_same_or_descendant_identity(
            'C:\Work723\Sub', 'c:\\', separator => '\\', case_tolerant => 1 ),
        'drive-root PERL control: miscased drive root is an ancestor, root kept (not C coverage)' );
    ok( !Developer::Dashboard::PathIdentity::_same_or_descendant_identity(
            'D:\Work723', 'c:\\', separator => '\\', case_tolerant => 1 ),
        'drive-root PERL control: other drive never a descendant (not C coverage)' );
  SKIP: { skip 'C drive-root whole: helper staging would write the real drive root on the leg, bounded named unrun never a pass', 1; }
}

# 3. Drive parity and hash controls (ruling: lowercase drive
# converges onto Perl's tree; uppercase/normal byte-identical;
# orphan left alone).
{
    my $base = File::Temp->newdir;
    my $home = File::Spec->catdir( $base, 'DriveHome723' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    make_path($cwd);
    $home = _drive_case( $home, 'uc' ); $cwd = _drive_case( $cwd, 'uc' );
    my $home_lc_drive = _drive_case( $home, 'lc' );
    ok( _drive_shape_ok( $home_lc_drive, $home, 'lc' ) && $home_lc_drive ne $home,
        'drive: premise, exact lowercase drive supplied, same length and tail' )
      or diag "home=[$home_lc_drive]";
    my $state = File::Spec->catdir( $base, 'state723' );
    my $key = _collectors( $home_lc_drive, $cwd, $state );
    is_deeply( _roots($state), [$key], 'drive: premise, Perl built its one root' );
    # Orphan bait: the old lowercase-drive C tree, marked.
    my $layer = File::Spec->catdir( $home_lc_drive, '.developer-dashboard' );
    # 1495: catdir canonpaths and UPPERCASES the drive, so the
    # orphan bait was Perl's own key. Lower it by substr after.
    $layer = _drive_case( $layer, 'lc' );
    my $orphan = Digest::MD5::md5_hex($layer);
    isnt( $orphan, $key, 'drive: premise, orphan bait is not Perl key' );
    make_path( File::Spec->catdir( $state, $orphan ) );
    open my $ofh, '>', File::Spec->catfile( $state, $orphan, 'keep723' ) or die $!;
    print {$ofh} 'orphan'; close $ofh;
    my ( $rc, $out, $err ) = _run_ps1( $home_lc_drive, $cwd, $state );
    is( $rc, 0, 'drive lowercase: renders' );
    like( $out, qr/\x{2705}K/, 'drive lowercase: Perl ok indicator read, one tree' );
    unlike( $out, qr/[\x{2705}\x{1F6A8}]X/, 'drive lowercase: stopped record read' );
    is_deeply( _roots($state), [ sort( $key, $orphan ) ],
        'drive lowercase: no new root created, orphan untouched beside Perl root' );
    ok( -f File::Spec->catfile( $state, $orphan, 'keep723' ), 'drive: orphan never deleted or migrated' );
    # Uppercase normal control: byte-identical key.
    my $state2 = File::Spec->catdir( $base, 'state723b' );
    my $key2 = _collectors( $home, $cwd, $state2 );
    my ( $rc2, $out2 ) = _run_ps1( $home, $cwd, $state2 );
    is( $rc2, 0, 'drive uppercase control: renders' );
    is_deeply( _roots($state2), [$key2], 'drive uppercase control: key byte-identical, no churn' );
    is( $key2, $key, 'drive: lowercase and uppercase supplied converge on the Perl key' );
    # Hash is NOT folded: miscased home spelling is a different
    # supplied spelling and keeps its own Perl key (blanket-fold
    # mutant reds: it would read/create the folded tree instead).
    my $state3 = File::Spec->catdir( $base, 'state723c' );
    my $key3 = _collectors( lc $home, uc $cwd, $state3 );
    isnt( $key3, $key, 'hash: premise, miscased spelling has its own Perl key' );
    my ( $rc3, $out3 ) = _run_ps1( lc $home, uc $cwd, $state3 );
    is( $rc3, 0, 'hash miscased: renders' );
    like( $out3, qr/\x{2705}K/, 'hash miscased: its own Perl tree read' );
    is_deeply( _roots($state3), [$key3], 'hash miscased: exactly the supplied-spelling root, never folded' );
}

# 4. Prefix traps: sibling sharing the home prefix, miscased.
{
    my $base = File::Temp->newdir;
    my $home = File::Spec->catdir( $base, 'Mixed723' );
    my $evil = File::Spec->catdir( $base, 'Mixed723Evil' );
    my $cwd  = File::Spec->catdir( $evil, 'Sub' );
    make_path( $home, $cwd );
    _broken_layer($evil);
    ok( !Developer::Dashboard::PathIdentity::_same_or_descendant_path(
            uc $cwd, lc $home, empty_fallback => 0 ),
        'prefix: Perl control, sibling is not a descendant' );
    my ( $rc, $out, $err ) = _run_ps1( lc $home, uc $cwd, File::Spec->catdir( $base, 'st' ) );
    is( $rc, 0, 'prefix sibling miscased: broken sibling layer never read' ) or diag $err;
    like( $out, qr/\d{4}-\d{2}-\d{2}/, 'prefix sibling: real render' );
}

# 5. Non-ASCII: same spelling exact; ASCII bound named. Perl's
# byte-road lc is ASCII-only, proven here, so C ASCII folding
# agrees with Perl rather than falling short of it.
{
    ok( !Developer::Dashboard::PathIdentity::_same_or_descendant_identity(
            "C:\\CAF\xc3\x89\\WORK", "c:\\caf\xc3\xa9",
            separator => '\\', case_tolerant => 1 ),
        'non-ASCII bound: Perl byte lc does not fold E-acute, ASCII-only is parity' );
    my $base = File::Temp->newdir;
    my $leaf = "caf\x{e9}723"; utf8::encode($leaf);
    my $home = File::Spec->catdir( $base, $leaf );
    my $mid  = File::Spec->catdir( $home, 'Mid723' );
    my $cwd  = File::Spec->catdir( $mid, 'Sub' );
    make_path($cwd);
    _broken_layer($mid);
    my ( $rc, $out, $err ) = _run_ps1( $home, $cwd, File::Spec->catdir( $base, 'st' ) );
    ok( _layer_found( $rc, $err, qr/Mid723/ ), 'non-ASCII same spelling: layer read exactly, not any crash' ) or diag "rc=$rc err=$err";
    like( $err, qr/Mid723/, 'non-ASCII: layer named, not any crash' );
    like( $err, qr/decode/i, 'non-ASCII: decode named' );
    ok( !utf8::is_utf8($leaf), 'non-ASCII premise: literal is bytes, utf8 flag off' );
  SKIP: {
        skip 'miscased non-ASCII case pairs NOT claimed fixed or proven (Ryan ASCII bound)', 1;
    }
}

# 6. Case-sensitive directory: staged only if the leg allows it.
# Perl folds volume-only, so NO Perl parity control here by design
# (Ryan: req3 per-directory stands; Yusuf queries per-directory
# or stops to Ryan before implementation).
{
    my $base = File::Temp->newdir;
    my $dir = File::Spec->catdir( $base, 'Sensitive723' );
    make_path($dir);
    my $set_out = qx{fsutil.exe file setCaseSensitiveInfo "$dir" enable 2>&1};
    my $set = $?; diag "723 fsutil rc=$set $set_out";
    make_path( File::Spec->catdir( $dir, 'CaseHome' ) );
    my $distinct = eval { make_path( File::Spec->catdir( $dir, 'casehome' ) );
        opendir my ($dh), $dir or die; my @d = grep { /\Acasehome\z/i } readdir $dh; closedir $dh; @d == 2 };
  SKIP: {
        skip 'case-sensitive directory not stageable on this leg (fsutil/admin), named unrun never a pass', 2
          if !$distinct;
        my $home = File::Spec->catdir( $dir, 'CaseHome' );
        my $cwd  = File::Spec->catdir( $dir, 'casehome', 'Sub' );
        make_path($cwd);
        _broken_layer( File::Spec->catdir( $dir, 'casehome' ) );
        my ( $rc, $out, $err ) = _run_ps1( $home, $cwd, File::Spec->catdir( $base, 'st' ) );
        is( $rc, 0, 'case-sensitive: distinct directory never folded into home' ) or diag $err;
        like( $out, qr/\d{4}-\d{2}-\d{2}/, 'case-sensitive: real render' );
    }
}

# 7. Shapes with no plain drive: extended-length HOME must never
# crash or empty-succeed; UNC and drive-relative named.
{
    my $base = File::Temp->newdir;
    my $home = File::Spec->catdir( $base, 'ExtHome723' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    make_path($cwd);
    # One lawful outcome, Perl parity derived in-cell: Perl builds
    # state for the extended spelling itself; C must render its
    # collector from exactly that root, no silent extra root.
    my $ext = '\\\\?\\' . $home;
    my $plain_key = _collectors( $home, $cwd, File::Spec->catdir( $base, 'st-plain' ) );
    unlink "$home\\.developer-dashboard\\config\\config.json";
    my $pkey = eval { _collectors( $ext, $cwd, File::Spec->catdir( $base, 'st' ) ) };
    my $ext_err = $@;
    ok( !$ext_err && defined $pkey, 'extended-length premise: Perl builds extended state' )
      or diag "extended Perl road died: $ext_err";
  SKIP: {
        skip 'Perl extended road died above, C parity unjudged never a pass', 5 if $ext_err || !defined $pkey;
        isnt( $pkey, $plain_key,
            'extended-length premise: Perl ext key differs from plain, folding is observable' );
        ok( -f "$ext\\.developer-dashboard\\config\\config.json",
            'extended-length premise: config actually under the extended spelling' );
        my ( $rc, $out, $err ) = _run_ps1( $ext, $cwd, File::Spec->catdir( $base, 'st' ) );
        is( $rc, 0, 'extended-length HOME: renders exactly as Perl' ) or diag "err=$err";
        like( $out, qr/\x{2705}K/, 'extended-length: home collector read, not lost' );
        is_deeply( _roots( File::Spec->catdir( $base, 'st' ) ), [$pkey],
            'extended-length: exactly Perl root, no silent folded root' );
    }
  SKIP: {
        skip 'UNC cwd needs a share and drive-relative cwd is not a helper spelling, named unrun never passes', 2;
    }
}

# 8. secure_dir_permissions missed seat (hostile fault 2): a
# miscased CONFIGS subdir inside the home layer now matches the
# layer by identity, so abs2rel must agree with Perl Win32 ("sub"),
# never die not-a-lexical-descendant. Git branch abs2rel stays
# exact: its path is built from origin_dir itself, and the branch
# case below must survive verbatim.
{
    my $base = File::Temp->newdir;
    my $home = File::Spec->catdir( $base, 'MixedCase723' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    make_path( $cwd, File::Spec->catdir( $home, '.developer-dashboard' ) );
    my $layer = File::Spec->catdir( $home, '.developer-dashboard' );
    my $sub = File::Spec->catdir( $layer, 'Sub723' );
    require File::Spec::Win32;
    is( File::Spec::Win32->abs2rel( uc $sub, $layer ), 'SUB723',
        'configs premise: Perl Win32 abs2rel miscased is the plain suffix' );
    my ( $rc0, $out0, $err0 ) = _run_ps1( $home, $cwd, File::Spec->catdir( $base, 'st0' ),
        { DEVELOPER_DASHBOARD_CONFIGS => $sub } );
    is( $rc0, 0, 'configs control: same-case subdir renders' ) or diag $err0;
    my ( $rc, $out, $err ) = _run_ps1( $home, $cwd, File::Spec->catdir( $base, 'st' ),
        { DEVELOPER_DASHBOARD_CONFIGS => uc $sub } );
    is( $rc, 0, 'configs miscased: no lexical-descendant die' ) or diag $err;
    unlike( $err, qr/lexical descendant/, 'configs miscased: seat named clean' );
    like( $out, qr/\d{4}-\d{2}-\d{2}/, 'configs miscased: real render' );
    ok( -d $sub, 'configs miscased: the one real subdir stands' );
    # Git branch exactness control.
    my $repo = File::Spec->catdir( $home, 'repo723' );
    make_path( File::Spec->catdir( $repo, '.git', 'refs', 'remotes', 'origin' ) );
    for my $f ( File::Spec->catfile( $repo, '.git', 'HEAD' ),
                File::Spec->catfile( $repo, '.git', 'refs', 'remotes', 'origin', 'Case723Mixed' ) ) {
        open my $fh, '>', $f or die $!;
        print {$fh} "0123456789abcdef0123456789abcdef01234567\n"; close $fh;
    }
    my ( $rcg, $outg, $errg ) = _run_ps1( $home, $repo, File::Spec->catdir( $base, 'stg' ) );
    is( $rcg, 0, 'git branch control: renders' ) or diag $errg;
    like( $outg, qr{origin/Case723Mixed}, 'git branch: case exact verbatim, abs2rel not folded there' );
}

# 9. Req3 non-ASCII governing parent: an ASCII component under a
# case-sensitive NON-ASCII parent, distinct entries proven, never
# folded. NOT a wide-API proof and never claimed as one (Priya
# attack4, bound stopped to Ryan with evidence): the helper's
# inputs and every file road are ANSI bytes (Perl env/argv, CRT
# _fullpath/stat/fopen), so a wide-created name outside the ACP
# cannot be read by the product at all - the broken layer is
# invisible whatever the comparison does - and under a UTF-8 ACP
# CreateFileA succeeds on the same bytes. Any path the product can
# read is ANSI-nameable in its own process codepage, so wide
# versus ANSI in the sensitivity query is behaviourally
# unstageable through this helper; it is judged by code read at
# the hostile read, or Ryan widens the product roads himself.
{
    my $base = File::Temp->newdir;
    my $leaf = "caf\x{e9}Sensitive723"; utf8::encode($leaf);
    my $dir = File::Spec->catdir( $base, $leaf );
    make_path($dir);
    my $set_out = qx{fsutil.exe file setCaseSensitiveInfo "$dir" enable 2>&1};
    diag "723 fsutil non-ASCII rc=$? $set_out";
    make_path( File::Spec->catdir( $dir, 'CaseHome' ) );
    my $distinct = eval { make_path( File::Spec->catdir( $dir, 'casehome' ) );
        opendir my ($dh), $dir or die; my @d = grep { /\Acasehome\z/i } readdir $dh; closedir $dh; @d == 2 };
  SKIP: {
        skip 'non-ASCII case-sensitive directory not stageable on this leg, named unrun never a pass', 2
          if !$distinct;
        my $home = File::Spec->catdir( $dir, 'CaseHome' );
        my $cwd  = File::Spec->catdir( $dir, 'casehome', 'Sub' );
        make_path($cwd);
        _broken_layer( File::Spec->catdir( $dir, 'casehome' ) );
        my ( $rc, $out, $err ) = _run_ps1( $home, $cwd, File::Spec->catdir( $base, 'st' ) );
        is( $rc, 0, 'req3 non-ASCII parent: ASCII component under case-sensitive parent never folded' ) or diag $err;
        like( $out, qr/\d{4}-\d{2}-\d{2}/, 'req3 non-ASCII parent: real render' );
    }
  SKIP: { skip 'wide versus ANSI sensitivity query unstageable through the ANSI byte road (bound above, stopped to Ryan), never claimed proven here', 1; }
}

# 10. Vanished governing parent, judged not silent (Priya attack4):
# the query cannot open a nonexistent parent, and the lawful
# outcome is Perl volume parity - tolerant fold. Perl folds by
# volume alone (PathIdentity: File::Spec->case_tolerant($volume),
# no per-directory query), proven in-cell below. Observable seat:
# env runtime layers are deduped by identity and each surviving
# layer creates its own hashed state root, while a nonexistent
# layer chain is never created. Two miscased spellings of one
# vanished layer must leave exactly the one-layer root count; a
# fail-closed query (failed open = sensitive) keeps both and
# reds. Distinct vanished layers prove the count really moves.
{
    my $run = sub {
        my (@layers) = @_;
        my $base = File::Temp->newdir;
        my $home = File::Spec->catdir( $base, 'Home723' );
        my $cwd  = File::Spec->catdir( $home, 'work' );
        make_path($cwd);
        my $gone = File::Spec->catdir( $base, 'Gone723' );
        my $state = File::Spec->catdir( $base, 'st' );
        my @spelled = map { $_->($gone) } @layers;
        my ( $rc, $out, $err ) = _run_ps1( $home, $cwd, $state,
            { DEVELOPER_DASHBOARD_RUNTIME_LAYERS => join( "\n", @spelled ) } );
        return ( $base, $gone, $rc, $out, $err, _roots($state) );
    };
    my $layer = sub { File::Spec->catdir( $_[0], 'Layer723' ) };
    ok( Developer::Dashboard::PathIdentity::_same_or_descendant_path(
            'C:\BASE723\GONE723\LAYER723', 'c:\Base723\Gone723\Layer723',
            empty_fallback => 0 ),
        'vanished premise: Perl volume parity folds a nonexistent miscased chain' );
    my ( $b1, $g1, $rc1, $out1, $err1, $one ) = $run->($layer);
    is( $rc1, 0, 'vanished control: one nonexistent env layer renders' ) or diag $err1;
    ok( !-e $g1, 'vanished control: layer chain never created' );
    my ( $b2, $g2, $rc2, $out2, $err2, $distinct ) =
      $run->( $layer, sub { File::Spec->catdir( $_[0], 'Other723' ) } );
    is( $rc2, 0, 'vanished control: distinct nonexistent layers render' ) or diag $err2;
    is( scalar @$distinct, scalar(@$one) + 1,
        'vanished control: a distinct layer really adds one hashed root, count is load-bearing' );
    my ( $b3, $g3, $rc3, $out3, $err3, $dup ) =
      $run->( $layer, sub { uc $layer->( $_[0] ) } );
    is( $rc3, 0, 'vanished miscased: renders' ) or diag $err3;
    like( $out3, qr/\d{4}-\d{2}-\d{2}/, 'vanished miscased: real render' );
    ok( !-e $g3, 'vanished miscased: governing parent stayed nonexistent throughout' );
    is( scalar @$dup, scalar @$one,
        'vanished miscased: tolerant fold dedups to the one-layer root count, fail-closed reds' );
  SKIP: { skip 'denied access-0 governing parent not stageable as the leg user, bounded named unrun never claimed', 1; }
}


# 11. CodeRabbit PR757 major (4994318728), TRUE by code: env
# layers come first and the folded identity_equal dedup drops
# the HOME spelling when an env layer is the same directory in
# other case, while Perl's exact-identity seen keeps both and
# writes collector status under the case-preserving HOME key.
# A fresh miscased root renders alarm icons (probed), so ok K
# plus stopped X off decides which root C read. The vanished
# pin above still demands folded env-env dedup, so a plain
# exact-revert reds there: HOME spelling must win/stand.
{
    my $base = File::Temp->newdir;
    my $home = File::Spec->catdir( $base, 'Mixed723' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    make_path($cwd);
    my $state = File::Spec->catdir( $base, 'st' );
    my $key = _collectors( $home, $cwd, $state );
    my $layer = File::Spec->catdir( $home, '.developer-dashboard' );
    ok( defined $key, 'CR major premise: Perl HOME state built' );
    my ( $rc0, $out0, $err0 ) = _run_ps1( $home, $cwd, $state,
        { DEVELOPER_DASHBOARD_RUNTIME_LAYERS => $layer } );
    is( $rc0, 0, 'CR major control: exact env layer renders' ) or diag $err0;
    like( $out0, qr/\x{2705}K/, 'CR major control: ok K from HOME root' );
    my ( $rc, $out, $err ) = _run_ps1( $home, $cwd, $state,
        { DEVELOPER_DASHBOARD_RUNTIME_LAYERS => uc $layer } );
    is( $rc, 0, 'CR major miscased env: renders' ) or diag $err;
    like( $out, qr/\x{2705}K/,
        'CR major: HOME state root still read, env spelling never discards it' );
    unlike( $out, qr/[\x{2705}\x{1F6A8}]X/, 'CR major: stopped record in HOME root read and off' );
}

# 11b. Same dedup loop, ancestor spelling: env UC mid layer must
# not discard the discovered mid spelling Perl wrote status
# under. A HOME-only preference reds here.
{
    my $base = File::Temp->newdir;
    my $home = File::Spec->catdir( $base, 'Mixed723' );
    my $mid  = File::Spec->catdir( $home, 'MidLayer723' );
    my $cwd  = File::Spec->catdir( $mid, 'Sub' );
    make_path($cwd);
    my $mdir = File::Spec->catdir( $mid, '.developer-dashboard', 'config' );
    make_path($mdir);
    open my $mfh, '>', File::Spec->catfile( $mdir, 'config.json' ) or die $!;
    print {$mfh} '{"collectors":[{"name":"midprobe723","command":"true","cwd":"home","interval":60,"indicator":{"name":"midprobe723","icon":"M","priority":1}}]}';
    close $mfh;
    my $state = File::Spec->catdir( $base, 'st' );
    my $key = _collectors( $home, $cwd, $state, extra => ['midprobe723'] );
    my $layer = File::Spec->catdir( $mid, '.developer-dashboard' );
    ok( defined $key, 'CR major ancestor premise: Perl state built with midprobe' );
    my ( $rc0, $out0, $err0 ) = _run_ps1( $home, $cwd, $state,
        { DEVELOPER_DASHBOARD_RUNTIME_LAYERS => $layer } );
    is( $rc0, 0, 'CR major ancestor control: exact env mid layer renders' ) or diag $err0;
    like( $out0, qr/\x{2705}M/,
        'CR major ancestor control: ok M, fixture really staged before the miscased arm' );
    my ( $rc, $out, $err ) = _run_ps1( $home, $cwd, $state,
        { DEVELOPER_DASHBOARD_RUNTIME_LAYERS => uc $layer } );
    is( $rc, 0, 'CR major ancestor: renders' ) or diag $err;
    like( $out, qr/\x{2705}M/, 'CR major ancestor: discovered spelling state still read' );
    unlike( $out, qr/[\x{2705}\x{1F6A8}]X/, 'CR major ancestor: stopped off' );
}

# 12. CodeRabbit minor (4994318725), FALSE as a lost lawful
# layer: a distinct casehome sibling on a case-sensitive
# directory is not under CaseHome, so its layer is never a
# lawful ancestor layer; volume-folded descent admitting the
# walk is pre-existing, and the folded exclusion/stop gives
# the correct outcome (sibling not inherited, no overrun
# above). Pinned so an exact-revert that inherits the sibling
# or walks above reds.
{
    my $base = File::Temp->newdir;
    my $dir = File::Spec->catdir( $base, 'Sensitive723' );
    make_path($dir);
    my $set_out = qx{fsutil.exe file setCaseSensitiveInfo "$dir" enable 2>&1};
    diag "723 fsutil sibling rc=$? $set_out";
    make_path( File::Spec->catdir( $dir, 'CaseHome' ) );
    my $distinct = eval { make_path( File::Spec->catdir( $dir, 'casehome' ) );
        opendir my ($dh), $dir or die; my @d = grep { /\Acasehome\z/i } readdir $dh; closedir $dh; @d == 2 };
  SKIP: {
        skip 'case-sensitive sibling not stageable on this leg, named unrun never a pass', 2 if !$distinct;
        my $home = File::Spec->catdir( $dir, 'CaseHome' );
        my $cwd  = File::Spec->catdir( $dir, 'casehome', 'Sub' );
        make_path($cwd);
        _broken_layer( File::Spec->catdir( $dir, 'casehome' ) );
        _broken_layer($dir);
        my $paths = Developer::Dashboard::PathRegistry->new(
            home => $home, cwd => $cwd, workspace_roots => [$cwd], project_roots => [] );
        my @layers = $paths->runtime_layers;
        ok( !grep { /\Qcasehome\E/ } @layers,
            'CR minor: distinct sibling layer never inherited as an ancestor' ) or diag join "\n", @layers;
        ok( !grep { /\A\Q$dir\E[\\\/]\.developer-dashboard\z/ } @layers,
            'CR minor: walk never overruns above the boundary' ) or diag join "\n", @layers;
    }
}

# 13. Issue 777 (723 follow-up): ps1_component_equal folds i==0
# with no governing-directory query. Right for a drive letter or
# UNC server, wrong for an ordinary relative first filename: a
# missing relative layer keeps its spelling (stat fails), so in a
# case-SENSITIVE process directory CaseHome\Gone777 and
# casehome\Gone777 are distinct layers and dedup must keep both
# state lookups. Tolerant directory still dedups to one; exact
# duplicates still dedup; sibling prefix refused; existing
# layers resolve absolute and were already governed (controls).
# Perl needs no fix and is pinned as the premise: no volume means
# exact descent, and runtime_layers seen is exact identity.
# Inherited road, not a direct C call: layers arrive only through
# DEVELOPER_DASHBOARD_RUNTIME_LAYERS and the helper process really
# starts in the governing directory. UNC server missing layers
# are NOT staged (a nonexistent server stat can eat the leg on
# network timeout); the UNC exemption stands on the 723 class
# cells and code read, named here, never claimed run.
# Structural audit (second fault at this gate): every road here
# is loud or proven. Helper is list-form open3 (no shell quoting),
# bounded 60s, chdir/back checked, PERL5LIB has no empty element;
# env layers are newline-joined fixed spellings with no spaces or
# quotes; fsutil enable path is catdir (no trailing separator,
# quoted for spaces) with output diag'd and distinctness proven by
# anchored readdir, never by fsutil's word; root query is the one
# trailing-separator command and is unquoted after plain-drive
# validation; tolerant probe is anchored one-entry; premises red
# by name (Perl exact, tolerant, missing chains, HARD sensitive);
# the only skips are rooted-sensitive/unqueryable (3, outcome
# genuinely leg-dependent), bare-drive no free letter (3) and premise-red (14, loud above). No
# platform discriminator beyond $^O.
{
    ok( !Developer::Dashboard::PathIdentity::_same_or_descendant_path(
            'casehome\Gone777', 'CaseHome\Gone777', empty_fallback => 0 ),
        '777 premise: Perl relative identity is exact (no volume, no fold)' );
    my $n = 0;
    my $rel = sub {
        my ( $proc, $home, @layers ) = @_;
        my $state = File::Spec->catdir( $proc, '..', 'st777-' . ++$n );
        my ( $rc, $out, $err ) = _run_ps1( $home, $proc, $state,
            { DEVELOPER_DASHBOARD_RUNTIME_LAYERS => join( "\n", @layers ) }, $proc );
        return ( $rc, $out, $err, _roots($state) );
    };
    # Case-tolerant governing directory.
    {
        my $base = File::Temp->newdir;
        my $proc = File::Spec->catdir( $base, 'Tolerant777' );
        my $home = File::Spec->catdir( $base, 'Home777' );
        make_path($proc); make_path($home);
        make_path( File::Spec->catdir( $proc, 'Probe777' ) );
        my $tolerant = eval { make_path( File::Spec->catdir( $proc, 'probe777' ) );
            opendir my ($dh), $proc or die; my @d = grep { /\Aprobe777\z/i } readdir $dh; closedir $dh; @d == 1 };
        ok( $tolerant, '777 premise: governing directory really case-tolerant (one probe entry, never assumed)' );
        my ( $rc1, undef, $e1, $one ) = $rel->( $proc, $home, 'CaseHome\Gone777' );
        is( $rc1, 0, '777 tolerant control: one missing relative layer renders' ) or diag $e1;
        ok( !-e File::Spec->catdir( $proc, 'CaseHome' ), '777 tolerant premise: chain really missing, never created' );
        my ( $rc2, undef, $e2, $evil ) = $rel->( $proc, $home, 'CaseHome\Gone777', 'CaseHomeEvil\Gone777' );
        is( $rc2, 0, '777 sibling prefix: renders' ) or diag $e2;
        is( scalar @$evil, scalar(@$one) + 1,
            '777 sibling prefix: CaseHomeEvil is a distinct root, count load-bearing' );
        my ( $rc3, $out3, $e3, $pair ) = $rel->( $proc, $home, 'CaseHome\Gone777', 'casehome\gone777' );
        is( $rc3, 0, '777 tolerant miscased: renders' ) or diag $e3;
        like( $out3, qr/\d{4}-\d{2}-\d{2}/, '777 tolerant miscased: real render' );
        is( scalar @$pair, scalar @$one,
            '777 AC2: tolerant directory dedups the miscased relative pair to exactly one' );
        # Rooted ordinary first component: governing directory is
        # the drive root. Missing asserted; root tolerance judged
        # by a READ-ONLY fsutil query (never writing at the root) -
        # a sensitive or unqueryable root skips the two cells by
        # name rather than pinning a wrong outcome.
        my $drive = substr( $proc, 0, 2 );
        ok( $drive =~ /\A[A-Za-z]:\z/ && !-e "$drive\\CaseHome777" && !-e "$drive\\casehome777",
            '777 rooted premise: plain drive, chain really missing at the drive root, both spellings' );
        # Unquoted on purpose (drive validated plain above): a
        # quoted trailing backslash is an escaped quote to Windows
        # argv parsing, so fsutil would receive C:" and the cells
        # would skip forever.
        my $q = $drive =~ /\A[A-Za-z]:\z/
          ? qx{fsutil.exe file queryCaseSensitiveInfo $drive\\ 2>&1} : '';
        $q //= '';
        diag "777 root query: $q";
      SKIP: {
            skip 'drive root case-sensitive or unqueryable, rooted cells unjudged never a pass', 3
              if $q !~ /disabled/i;
            my ( $rcr, undef, $er, $rone ) = $rel->( $proc, $home, '\CaseHome777\Gone777' );
            is( $rcr, 0, '777 rooted control: renders' ) or diag $er;
            my ( $rc4, undef, $e4, $rpair ) = $rel->( $proc, $home, '\CaseHome777\Gone777', '\casehome777\gone777' );
            is( $rc4, 0, '777 rooted: renders' ) or diag $e4;
            is( scalar @$rpair, scalar @$rone, '777 rooted: tolerant drive root still dedups to one' );
        }
        # Hostile gap: drive-relative arm the fix names. For the
        # CURRENT drive its current directory is the process
        # directory, so it stages here exactly.
        {
            my $drv = substr( $proc, 0, 2 );
            my ( $rcdc, undef, $edc, $done ) = $rel->( $proc, $home, $drv . 'CaseHome\Gone777' );
            is( $rcdc, 0, '777 drive-relative tolerant control: renders' ) or diag $edc;
            my ( $rcd, undef, $ed, $dpair ) = $rel->( $proc, $home, $drv . 'CaseHome\Gone777', $drv . 'casehome\gone777' );
            is( $rcd, 0, '777 drive-relative tolerant: renders' ) or diag $ed;
            is( scalar @$dpair, scalar @$done, '777 drive-relative tolerant: miscased filename dedups to one' );
          SKIP: {
                my ($free) = grep { !-e "$_:\\" } ( 'Q' .. 'Z' );
                skip 'no unused drive letter on this leg, bare-drive arm named unrun', 3 if !$free;
                my ( $rcbc, undef, $ebc, $bone ) = $rel->( $proc, $home, "$free:" );
                is( $rcbc, 0, '777 bare unused drive control: renders' ) or diag $ebc;
                my ( $rcb, undef, $eb, $bpair ) = $rel->( $proc, $home, "$free:", lc($free) . ':' );
                is( $rcb, 0, '777 bare unused drive: renders' ) or diag $eb;
                is( scalar @$bpair, scalar @$bone, '777 bare drive letter carries no case: Q: and q: one layer' );
            }
        }
        # Existing tolerant control.
        make_path( File::Spec->catdir( $proc, 'RelHome777', 'Layer777' ) );
        my ( $rcx, undef, $ex, $xone ) = $rel->( $proc, $home, 'RelHome777\Layer777' );
        is( $rcx, 0, '777 existing tolerant control: renders' ) or diag $ex;
        my ( $rc5, undef, $e5, $xpair ) = $rel->( $proc, $home, 'RelHome777\Layer777', 'relhome777\layer777' );
        is( $rc5, 0, '777 existing tolerant: renders' ) or diag $e5;
        is( scalar @$xpair, scalar @$xone, '777 existing tolerant: one directory, one root' );
    }
    # Case-sensitive governing directory, real per-directory.
    {
        my $base = File::Temp->newdir;
        my $proc = File::Spec->catdir( $base, 'Sensitive777' );
        my $home = File::Spec->catdir( $base, 'Home777' );
        make_path($proc); make_path($home);
        my $set_out = qx{fsutil.exe file setCaseSensitiveInfo "$proc" enable 2>&1};
        $set_out //= '';
        diag "777 fsutil rc=$? $set_out";
        make_path( File::Spec->catdir( $proc, 'CaseHome' ) );
        my $distinct = eval { make_path( File::Spec->catdir( $proc, 'casehome' ) );
            opendir my ($dh), $proc or die; my @d = grep { /\Acasehome\z/i } readdir $dh; closedir $dh; @d == 2 };
        # HARD unconditionally, both Windows legs proven, no
        # arch classifier (an emulated x64 Perl reads AMD64 and
        # PROCESSOR_ARCHITEW6432 is 32-bit WOW64 only, so the env
        # cannot discriminate and a skip keyed on it could go
        # silent on a proven leg). Evidence: build 1533 Windows
        # x64, fsutil rc=0 case-sensitive enabled three times,
        # ok120/121/138 ran not skipped; Peter ARM64 probe
        # case-probe-777.log, native PowerShell in TEMP, enable
        # rc0, query enabled, CaseName/casename distinct contents.
        # Residual named: fsutil from emulated Perl on ARM64 is
        # unrun - the first proof decides, and a staging failure
        # reds this premise loudly, never a silent skip.
        diag '777 arch (diag only, never a discriminator): '
          . ( $ENV{PROCESSOR_ARCHITECTURE} || 'undef' ) . '/'
          . ( $ENV{PROCESSOR_ARCHITEW6432} || 'undef' );
        ok( $distinct,
            '777 premise HARD both Windows legs: real case-sensitive governing directory, both names exist, no skip' );
      SKIP: {
            skip 'premise red above, deciding cells unjudged never a pass', 14 if !$distinct;
            my ( $rc1, undef, $e1, $one ) = $rel->( $proc, $home, 'CaseHome\Gone777' );
            is( $rc1, 0, '777 sensitive control: one missing relative layer renders' ) or diag $e1;
            my ( $rc2, $out2, $e2, $pair ) = $rel->( $proc, $home, 'CaseHome\Gone777', 'casehome\Gone777' );
            is( $rc2, 0, '777 sensitive miscased: renders' ) or diag $e2;
            like( $out2, qr/\d{4}-\d{2}-\d{2}/, '777 sensitive miscased: real render' );
            is( scalar @$pair, scalar(@$one) + 1,
                '777 AC1: distinct relative layers in a case-sensitive directory keep BOTH state lookups' );
            my ( $rcdup, undef, $edup, $dup ) = $rel->( $proc, $home, 'CaseHome\Gone777', 'CaseHome\Gone777' );
            is( $rcdup, 0, '777 sensitive exact duplicate: deciding run renders' ) or diag $edup;
            is( scalar @$dup, scalar @$one, '777 sensitive: exact duplicate still dedups to one' );
            make_path( File::Spec->catdir( $proc, 'CaseHome', 'Layer777' ) );
            make_path( File::Spec->catdir( $proc, 'casehome', 'Layer777' ) );
            my ( $rcx, undef, $ex, $xone ) = $rel->( $proc, $home, 'CaseHome\Layer777' );
            is( $rcx, 0, '777 existing sensitive control: renders' ) or diag $ex;
            my ( $rc3, undef, $e3, $xpair ) = $rel->( $proc, $home, 'CaseHome\Layer777', 'casehome\Layer777' );
            is( $rc3, 0, '777 existing sensitive: renders' ) or diag $e3;
            is( scalar @$xpair, scalar(@$xone) + 1,
                '777 existing sensitive: both real directories retained' );
            # Drive-relative sensitive: filename judged exactly,
            # drive letter never carries case (strcmp a+2 arm).
            my $drv = substr( $proc, 0, 2 );
            my ( $rc4, undef, $e4, $done ) = $rel->( $proc, $home, $drv . 'CaseHome\Gone777' );
            is( $rc4, 0, '777 drive-relative sensitive control: renders' ) or diag $e4;
            my ( $rc5, undef, $e5, $dpair ) = $rel->( $proc, $home, $drv . 'CaseHome\Gone777', $drv . 'casehome\Gone777' );
            is( $rc5, 0, '777 drive-relative sensitive miscased: renders' ) or diag $e5;
            is( scalar @$dpair, scalar(@$done) + 1,
                '777 drive-relative sensitive: distinct filenames keep BOTH lookups' );
            my ( $rcl, undef, $el, $lpair ) = $rel->( $proc, $home, $drv . 'CaseHome\Gone777', ( $drv =~ /\A[A-Z]/ ? lc($drv) : uc($drv) ) . 'CaseHome\Gone777' );
            is( $rcl, 0, '777 drive-relative sensitive letter pair: deciding run renders' ) or diag $el;
            is( scalar @$lpair, scalar @$done,
                '777 drive-relative sensitive: miscased drive letter, exact filename, still one' );
        }
    }
}



__END__

=head1 NAME

t/1258-issue723-ps1-case.t - issue 723 Windows C ps1 case identity

=head1 PURPOSE

Pins case-tolerant descendant, stop, home-exclusion and identity
equality in the C prompt engine on a case-insensitive Windows
volume, git and no-git, with drive-letter canonpath parity so a
lowercase-drive HOME hashes onto the Perl state tree, hash
spelling otherwise untouched, prefix traps refused, non-ASCII
same spelling exact under the ruled ASCII-only folding bound, and
case-sensitive, UNC and drive-relative shapes proven where
stageable or named unrun. AC1 staging reproduced the layer loss
on build 1455 before these pins were written.

=head1 WHY IT EXISTS

The C prompt engine compared path identities case-sensitively
while Perl folds ASCII case on a case-tolerant volume, so
ordinary Windows use silently lost ancestor layers, and a
lowercase drive split the engines into different hashed state
trees for the same home. A descendant-only fix would overrun
home and double-count its layer; a blanket fold would churn
state trees and merge distinct paths. Cells here red each.

=head1 WHEN TO USE

Run on the Windows proof leg for any Ps1Engine identity, layer,
canonpath or state-root change. POSIX judges the // identity
class at the compiled C seam only.

=head1 HOW TO USE

Through the normal proof route on a Windows node, or prove
directly there in a built tree.

=head1 WHAT USES IT

Issue 723 gates; t/1186 keeps crash, tmpdir and separator parity.

=head1 EXAMPLES

Miscased HOME and cwd render the ancestor layer once, ok and
stopped collectors read from Perl's one hashed root, and a
broken layer above home is never read.

=cut
