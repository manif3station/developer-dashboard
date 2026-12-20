use strict;
use warnings;
use utf8;

# Issue 723 full pins. AC1 staging reproduced on build 1455 (16/16, both arms lost the layer); Ryan ruled drive-letter parity IN and ASCII-only folding. Before that: Windows C ps1
# descendant checks are case-sensitive (strcmp/strncmp in
# same_or_descendant_identity) while Perl folds case on a
# case-tolerant volume, so a miscased cwd may lose ancestor
# layers. This file stages that on the Windows leg and records
# resolver spellings; it is not the fix pin set. The miscased
# cells assert today's PREDICTED broken actuals, so green here
# means reproduced and red means stop and report to Ryan, never
# pin a fix for an unreproduced defect. Once AC1 is judged this
# file is replaced by the real pins.
#
# A layer is judged by a malformed config.json, as t/1186 does:
# a layer found dies loudly naming the file, a layer lost
# renders clean. Same-case twins prove each tree really stages.
# Git arm: the layer stands between home and the project root,
# because the project root is derived from the cwd spelling
# itself and layers under it share its case. No-git arm: the
# layer stands between home and cwd, where the predicted C
# road returns no ancestor layers whole.
#
# Hash untouched: resolver spellings and hashed roots are
# recorded by diag, never asserted into a design here. If
# abs_path and the C identity disagree on the SAME spelling,
# that belongs with 722, not this ticket.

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

plan skip_all => 'issue 723 Windows case identity is Windows-only; POSIX/macOS named unrun here, never a pass'
  if $^O ne 'MSWin32';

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
    my ( $home, $cwd, $state ) = @_;
    local %ENV = %ENV;
    delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
    $ENV{HOME} = $home;
    $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
    $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    $ENV{PERL5LIB} = join $Config::Config{path_sep},
      File::Spec->catdir( $REPO, 'blib', 'lib' ),
      File::Spec->catdir( $REPO, 'blib', 'arch' ),
      File::Spec->catdir( $REPO, 'lib' ), ( $ENV{PERL5LIB} || '' );
    my ( $err_fh, $err_name ) = File::Temp::tempfile( UNLINK => 1 );
    binmode $err_fh, ':raw';
    my $pid = IPC::Open3::open3( undef, my $out_fh, '>&' . fileno($err_fh),
        $^X, $HELPER, '--cwd', $cwd, '--mode', 'compact' );
    die "cannot run ps1 helper: $!" if !$pid;
    binmode $out_fh, ':raw';
    my $out; { local $/; $out = <$out_fh>; }
    waitpid $pid, 0; my $status = $?;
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
sub _collectors {
    my ( $home, $cwd, $state ) = @_;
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
        $config->save_global($global);
        my $collector = Developer::Dashboard::Collector->new( paths => $paths );
        for my $n (qw(okprobe723 stopprobe723)) {
            $collector->mark_run_started( $n, { last_started_at => '2026-01-01T00:00:00' } );
            $collector->mark_run_finished( $n, exit_code => 0 );
        }
        $collector->record_stopped('stopprobe723');
        require Developer::Dashboard::JSON;
        my $f = File::Spec->catfile( $paths->collector_dir('stopprobe723'), 'status.json' );
        open my $rfh, '<', $f or die $!; local $/;
        my $rec = Developer::Dashboard::JSON::json_decode(<$rfh>); close $rfh;
        $rec->{$_} = '2026-01-01T00:00:01' for qw(last_completed_at last_run last_success_at);
        open my $wfh, '>', $f or die $!;
        print {$wfh} Developer::Dashboard::JSON::json_encode($rec); close $wfh;
        my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
        $store->sync_collectors( $config->collectors );
        for my $n (qw(okprobe723 stopprobe723)) {
            my $r = $store->get_indicator($n);
            $store->set_indicator( $n, %{ $r || {} }, status => 'ok' );
        }
        $key = $paths->state_root_key;
    }
    return $key;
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
    isnt( $rc0, 0, "$label same-case control: layer read loudly" );
    like( $err0, qr/MidLayer723/i, "$label same-case control: layer named" );
    my ( $rc, $out, $err ) = _run_ps1( $home_lc, $cwd_uc, $state );
    isnt( $rc, 0, "$label miscased: ancestor layer found, not lost" );
    like( $err, qr/MidLayer723/i, "$label miscased: stderr names the layer" );
    like( $err, qr/decode/i, "$label miscased: decode failure named" );
    # Trailing separators and forward slashes, same tree.
    my ( $rc2, undef, $err2 ) = _run_ps1( $home_lc . '\\', $cwd_uc . '\\', $state . '-trail' );
    isnt( $rc2, 0, "$label miscased trailing separators: layer still found" );
    ( my $fwd_h = $home_lc ) =~ tr{\\}{/};
    ( my $fwd_c = $cwd_uc ) =~ tr{\\}{/};
    my ( $rc3, undef, $err3 ) = _run_ps1( $fwd_h, $fwd_c, $state . '-fwd' );
    isnt( $rc3, 0, "$label miscased forward slashes: layer still found" );
    # Drive case alone: rest exact, drive letters opposite.
    ( my $h_drive = $home ) =~ s/\A([A-Za-z])/$1 =~ tr|A-Z|a-z|r/e;
    my ( $rc4, undef, $err4 ) = _run_ps1( $h_drive, $cwd, $state . '-drive' );
    isnt( $rc4, 0, "$label drive-case alone: layer found" );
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
    # No mid layer here: home is the only layer, so roots judge exactly.
    _broken_layer("$base");    # above home: overrun bait
    my $state = File::Spec->catdir( $base, 'state723' );
    my $key = _collectors( $home, $cwd, $state . '-same' );
    my ( $rc0, $out0, $err0 ) = _run_ps1( $home, $cwd, $state . '-same' );
    is( $rc0, 0, "$label stop control: same-case clean, above-home layer unread" );
    like( $out0, qr/\x{2705}K/, "$label stop control: ok collector renders" );
    my $same_roots = scalar @{ _roots( $state . '-same' ) };
    ok( $same_roots >= 1, "$label stop control: hashed roots stand ($same_roots)" );
    # Miscased: HOME lowercase whole (drive included), cwd upper.
    # Perl state for the supplied spelling is built by Perl itself
    # in its own state dir, so one-root is judged against Perl.
    my $home_lc = lc $home; my $cwd_uc = uc $cwd;
    my $pkey = _collectors( $home_lc, $cwd_uc, $state );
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

# 3. Drive parity and hash controls (ruling: lowercase drive
# converges onto Perl's tree; uppercase/normal byte-identical;
# orphan left alone).
{
    my $base = File::Temp->newdir;
    my $home = File::Spec->catdir( $base, 'DriveHome723' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    make_path($cwd);
    ( my $home_lc_drive = $home ) =~ s/\A([A-Z])/$1 =~ tr|A-Z|a-z|r/e;
    isnt( $home_lc_drive, $home, 'drive: premise, drive letter really lowercase supplied' );
    my $state = File::Spec->catdir( $base, 'state723' );
    my $key = _collectors( $home_lc_drive, $cwd, $state );
    is_deeply( _roots($state), [$key], 'drive: premise, Perl built its one root' );
    # Orphan bait: the old lowercase-drive C tree, marked.
    my $layer = File::Spec->catdir( $home_lc_drive, '.developer-dashboard' );
    my $orphan = Digest::MD5::md5_hex($layer);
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
    isnt( $rc, 0, 'non-ASCII same spelling: layer read exactly' );
  SKIP: {
        skip 'miscased non-ASCII case pairs NOT claimed fixed or proven (Ryan ASCII bound)', 1;
    }
}

# 6. Case-sensitive directory: staged only if the leg allows it.
{
    my $base = File::Temp->newdir;
    my $dir = File::Spec->catdir( $base, 'Sensitive723' );
    make_path($dir);
    my $set = system( 'fsutil.exe', 'file', 'setCaseSensitiveInfo', $dir, 'enable' );
    make_path( File::Spec->catdir( $dir, 'CaseHome' ) );
    my $distinct = eval { make_path( File::Spec->catdir( $dir, 'casehome' ) );
        opendir my ($dh), $dir or die; my @d = grep { /casehome/i } readdir $dh; closedir $dh; @d == 2 };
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
    my ( $rc, $out, $err ) = _run_ps1( '\\\\?\\' . $home, $cwd, File::Spec->catdir( $base, 'st' ) );
    ok( ( $rc == 0 && $out =~ /\d{4}-\d{2}-\d{2}/ ) || ( $rc != 0 && length $err ),
        'extended-length HOME: correct render or loud error, never crash/empty' )
      or diag "rc=$rc out=$out err=$err";
    diag '723 extended roots: ' . join( ' ', @{ _roots( File::Spec->catdir( $base, 'st' ) ) } );
  SKIP: {
        skip 'UNC cwd needs a share and drive-relative cwd is not a helper spelling, named unrun never passes', 2;
    }
}

done_testing();


__END__

=head1 NAME

t/1258-issue723-ps1-case-staging.t - issue 723 Windows C ps1 case identity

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
canonpath or state-root change. POSIX skips whole by name.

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
