use strict;
use warnings;
use utf8;

# Issue 723 AC1 STAGING ONLY, before any fix: Windows C ps1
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

plan skip_all => 'issue 723 AC1 staging is Windows-only; POSIX/macOS named unrun here, never a pass'
  if $^O ne 'MSWin32';

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $HELPER = File::Spec->catfile( $REPO, 'share', 'private-cli', 'ps1' );
delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
require Developer::Dashboard::PathIdentity;
require Developer::Dashboard::PathRegistry;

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
    return ( $status >> 8, $out // '', $err // '' );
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

for my $arm ( [ 'no-git', 0 ], [ 'git', 1 ] ) {
    my ( $label, $git ) = @$arm;
    my ( $base, $home, $cwd, $state ) = _tree($git);
    my $home_lc = lc $home;
    my $cwd_uc  = uc $cwd;
    ok( -d $home_lc && -d $cwd_uc,
        "$label: premise, the volume really answers both miscased spellings" );
    isnt( $home_lc, $home, "$label: premise, HOME spelling really differs in case" );
    ok( Developer::Dashboard::PathIdentity::_same_or_descendant_path(
            $cwd_uc, $home_lc, empty_fallback => 0 ),
        "$label: Perl control, miscased cwd is a descendant of miscased home" );
    diag "723 $label disk home=$home";
    diag "723 $label HOME supplied=$home_lc cwd supplied=$cwd_uc";
    _diag( "723 $label Perl abs_path(HOME)", sub { Cwd::abs_path($home_lc) } );
    _diag( "723 $label Perl abs_path(cwd)",  sub { Cwd::abs_path($cwd_uc) } );
    # empty_fallback => 0: the staged road is EnvLoader ancestor
    # layers, whose _path_identity wrapper passes exactly 0.
    _diag( "723 $label Perl identity(HOME)",
        sub { Developer::Dashboard::PathIdentity::_path_identity( $home_lc, empty_fallback => 0 ) } );
    _diag( "723 $label Perl identity(cwd)",
        sub { Developer::Dashboard::PathIdentity::_path_identity( $cwd_uc, empty_fallback => 0 ) } );
    _diag( "723 $label Perl getcwd after chdir(HOME)", sub {
        my $here = Cwd::getcwd();
        chdir $home_lc or die $!;
        my $there = Cwd::getcwd();
        chdir $here or die $!;
        return $there;
    } );
    # Same-case twin: the broken layer is really read.
    my ( $rc0, $out0, $err0 ) = _run_ps1( $home, $cwd, $state . '-same' );
    isnt( $rc0, 0, "$label same-case control: the ancestor layer is read, loudly" );
    like( $err0, qr/MidLayer723/i, "$label same-case control: stderr names the layer" );
    # Miscased: predicted broken today - layer lost, clean render.
    my ( $rc, $out, $err ) = _run_ps1( $home_lc, $cwd_uc, $state );
    diag "723 $label miscased rc=$rc out=$out err=$err";
    _diag( "723 $label C hashed roots for supplied HOME", sub {
        return 'no state dir' if !-d $state;
        opendir my ($dh), $state or die $!;
        my @d = sort grep { /\A[0-9a-f]{32}\z/ } readdir $dh; closedir $dh;
        return @d ? join( ' ', @d ) : 'none';
    } );
    _diag( "723 $label Perl state_root_key same spelling", sub {
        local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
        return Developer::Dashboard::PathRegistry->new(
            home => $home_lc, cwd => $cwd_uc,
            workspace_roots => [$cwd_uc], project_roots => [$cwd_uc] )->state_root_key;
    } );
    is( $rc, 0, "$label miscased AC1 predicted: C loses the layer and renders clean (red = not reproduced, stop)" );
    like( $out, qr/\d{4}-\d{2}-\d{2}/, "$label miscased AC1: a real render, not an empty death" );
    unlike( $err, qr/MidLayer723/i, "$label miscased AC1 predicted: the layer file is never read" );
}

done_testing();

__END__

=head1 NAME

t/1258-issue723-ps1-case-staging.t - issue 723 AC1 Windows staging

=head1 PURPOSE

Stages the miscased Windows cwd on a real Windows leg before any
fix is designed: a MixedCase home, an ancestor layer carrying a
malformed config, HOME supplied lowercase and the cwd uppercase,
in git and no-git arms, with same-case twins and the Perl
descendant control. Resolver spellings and hashed state roots
are recorded by diag so the hash question is judged on evidence,
never assumed. The miscased cells assert the predicted broken
actuals of today, so a red run means the defect did not
reproduce and work stops for Ryan rather than pinning a fix for
a defect nobody saw. This staging file is replaced by the real
pin set once AC1 is judged.

=head1 WHY IT EXISTS

The C prompt engine compares path identities case-sensitively
while Perl folds case on a case-tolerant volume, so ordinary
Windows use can silently lose ancestor layers from the prompt
while the dashboard shows them. Windows was unrun in the
investigation, code and documented API only, and the ticket
requires the leg to speak first.

=head1 WHEN TO USE

Run it on the Windows proof leg before any issue 723 fix, and
read the diag lines in the console: they are the AC1 record.

=head1 HOW TO USE

Through the normal proof route on a Windows node, or prove
directly there. On POSIX it skips whole by name.

=head1 WHAT USES IT

The issue 723 AC1 judgement only; the fix pin set replaces it.

=head1 EXAMPLES

A green Windows run means the layer loss reproduced in both
arms; a red miscased cell means stop and report to Ryan.

=cut
