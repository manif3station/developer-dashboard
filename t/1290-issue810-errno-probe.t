#!/usr/bin/env perl
use strict;
use warnings;
use Test::More tests => 21;
use File::Spec;
use File::Temp qw(tempdir);
use File::Basename qw(dirname);
use File::Copy qw(copy);

# Issue 810: a permission probe that treats ANY failure as denial, or
# one operation as a proxy for another, runs cells whose premise is
# not standing (build 1602, t/73 cell 226). Denial is EACCES/EPERM
# by errno only; any other failure is loud. These pins judge the
# three named files and run t/168 for real against mutant trees.

my $t = dirname( File::Spec->rel2abs(__FILE__) );
sub src {
    my ($f) = @_;
    open my $fh, '<', File::Spec->catfile( $t, $f ) or die "$f: $!";
    my $s = do { local $/; <$fh> };
    close $fh;
    $s =~ s/\n__END__\n.*\z//s;
    $s =~ s/^\s*#.*$//mg;    # prose neither satisfies nor trips
    return $s;
}
my $s73  = src('73-pagestore-coverage.t');
my $s94  = src('94-dockercompose-coverage.t');
my $s102 = src('102-skillmanager-coverage.t');

# The errno-blind proxy form, in either spelling found on master.
my $blind = qr/opendir\s*\(\s*\$probe_dh[^)]*\)\s*\?\s*do\s*\{[^}]*\}\s*:\s*1/;
unlike( $s73, $blind, 't/73: no errno-blind opendir proxy probe' );
unlike( $s94, $blind, 't/94: no errno-blind opendir proxy probe' );
unlike( $s102, qr/return\s+\$readable\s*\?\s*0\s*:\s*1/,
    't/102: probe failure is not returned as denial sight unseen' );

for my $pair ( [ 't/73', $s73 ], [ 't/94', $s94 ], [ 't/102', $s102 ] ) {
    my ( $name, $s ) = @$pair;
    ok( $s =~ /EACCES/ && $s =~ /EPERM/,
        "$name: denial is judged by EACCES/EPERM errno" );
    like( $s, qr/skip\b[^\n]*EACCES\/EPERM/,
        "$name: skip names the EACCES/EPERM denial condition" );
}

# No proxy: t/73 gates directory read, file read and unlink, so its
# probe code must attempt all three operations, not opendir alone.
# Probe attempts are the ones whose errno is captured or which stand
# in a probe-named sub/block; at minimum the file must contain an
# errno-judged section naming each operation.
my $end73 = index( $s73, 'migrate dies when the source file cannot be unlinked' );
die 't/73 227 cell not found' if $end73 < 0;
my $block73 = substr( $s73, $end73 > 6000 ? $end73 - 6000 : 0, 6000 );
ok( $block73 =~ /opendir/ && $block73 =~ /open\s+my\s+\$\w+,\s*'<',/,
    't/73: directory read and file read are each probed' );
ok( $block73 =~ /unlink\s+\$\w+/,
    't/73: unlink is probed by unlinking, not by proxy' );

# 225 cannot green on an empty root: a json file is staged inside
# the root before the empty-migrate assertion.
my ($before225) = $s73 =~ /\A(.*?)migrate returns empty when the root cannot be read/s;
my $tail225 = substr( $before225 // '', -1500 );
$tail225 =~ s/.*chmod 0300//s if $tail225 !~ /\.json.*chmod 0300/s;
like( $tail225, qr/\.json.*chmod 0[0-3]00/s,
    't/73 225: a json file stands inside the unreadable root' );

# 227: the death must name the unlink, not any death.
my ($cell227) = $s73 =~ /migrate dies when the source file cannot be unlinked(.{0,500})/s;
like( $cell227 // '', qr/qr\/Unable to remove/,
    't/73 227: death is asserted to name the unlink' );

# t/94 gates opendir cells and an unlink cell.
my $end94 = index( $s94, 'enable_service dies when the marker cannot be unlinked' );
die 't/94 unlink cell not found' if $end94 < 0;
my $block94 = substr( $s94, $end94 > 5000 ? $end94 - 5000 : 0, 5000 );
ok( $block94 =~ /unlink\s+\$\w+/,
    't/94: unlink cell is probed by unlinking, not by opendir proxy' );

# t/102: a no-argument read probe cannot gate write cells. Every
# denial probe call names its operation, or the read-only helper is
# gone entirely.
unlike( $s102, qr/denial_observable\s*\(\s*\)/,
    't/102: no no-argument read probe gating write cells' );
ok( $s102 =~ /write/i && $s102 =~ /EACCES/,
    't/102: write denial is probed and errno-judged' );

# ---- t/168 must bite the errno-blind form, run for real -------------
# Copy t/168 into a scratch tree with enough inert files to pass its
# non-empty-subject guard, plus one subject file.
sub run_168 {
    my ($subject) = @_;
    my $dir = tempdir( CLEANUP => 1 );
    copy( File::Spec->catfile( $t, '168-permission-assertion-guards.t' ),
        File::Spec->catfile( $dir, '168-permission-assertion-guards.t' ) )
      or die "copy t/168: $!";
    for my $n ( 1 .. 105 ) {
        my $p = File::Spec->catfile( $dir, "inert-$n.t" );
        open my $fh, '>', $p or die "$p: $!";
        print {$fh} "use Test::More; ok(1); done_testing();\n";
        close $fh;
    }
    my $sp = File::Spec->catfile( $dir, 'subject.t' );
    open my $sfh, '>', $sp or die "$sp: $!";
    print {$sfh} $subject;
    close $sfh;
    my $out = File::Spec->catfile( $dir, 'out.txt' );
    my $script = File::Spec->catfile( $dir, '168-permission-assertion-guards.t' );
    my $rc = system( qq{"$^X" "$script" > "$out" 2>&1} );
    open my $ofh, '<', $out or die "$out: $!";
    my $text = do { local $/; <$ofh> };
    close $ofh;
    return ( $rc, $text );
}

my $blind_subject = <<'PERL';
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
my $root = tempdir( CLEANUP => 1 );
SKIP: {
    my $target = File::Spec->catfile( $root, 'unreadable' );
    open my $out, '>', $target or die "Unable to write $target: $!";
    close $out or die "Unable to close $target: $!";
    TARGET_MODE or skip 'chmod not honored on this filesystem', 1;
    my $probe_root = tempdir( CLEANUP => 1 );
    my $probe_dh;
    skip 'denial not observable', 1 if opendir( $probe_dh, $probe_root );
    ok( !-r $target, 'mode bits claim file read is denied' );
    chmod 0600, $target;
}
done_testing();
PERL
$blind_subject =~ s/TARGET_MODE/chmod 0000, \$target/;

my $clean_subject = <<'PERL';
use Test::More;
use Errno qw(EACCES EPERM);
use File::Temp qw(tempdir);
my $root = tempdir( CLEANUP => 1 );
SKIP: {
    chmod 0000, $root or skip 'chmod not honored on this filesystem', 1;
    my $probe_dh;
    my $errno;
    if ( opendir( $probe_dh, $root ) ) { closedir $probe_dh; chmod 0700, $root; skip 'this process can open a mode-0000 directory, so the denial cannot occur', 1; }
    else { $errno = $! + 0; }
    die "denial probe failed for a non-denial reason, errno $errno"
      unless $errno == EACCES || $errno == EPERM;
    ok( !opendir( my $dh, $root ), 'root cannot be read' );
    chmod 0700, $root;
}
done_testing();
PERL

my ( $rc_clean, $out_clean ) = run_168($clean_subject);
is( $rc_clean, 0, 't/168 control: errno-judged probe is accepted' )
  or diag $out_clean;

my ( $rc_blind, $out_blind ) = run_168($blind_subject);
isnt( $rc_blind, 0, 't/168 mutant: errno-blind proxy probe reds the sweep' );
like( $out_blind, qr/subject\.t/,
    't/168 mutant: the offending file is named' );

# ENOENT is not denial: the clean form above dies loud on it. Shown
# directly so the contract is behavioural, not only textual.
{
    require Errno;
    my $missing = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'gone' );
    my $dh;
    my $opened = opendir( $dh, $missing );
    my $errno  = $! + 0;
    ok( !$opened && $errno != Errno::EACCES() && $errno != Errno::EPERM(),
        'premise: ENOENT failure is neither EACCES nor EPERM' );
    is( $errno, Errno::ENOENT() + 0, 'premise: the errno is ENOENT by number' );
}

__END__

=head1 NAME

t/1290-issue810-errno-probe.t - permission probes judge errno, no proxy

=head1 PURPOSE

Pin issue 810: denial means EACCES/EPERM by errno, each gated
operation is probed by itself, and t/168 bites the errno-blind form.

=head1 WHY IT EXISTS

Build 1602: t/73 probe opendir failed unrecorded in a uid 0 process,
was read as denial observable, and cell 226 red on a premise that
was not standing.

=head1 WHEN TO USE

Every proof run; whenever t/73, t/94, t/102 or t/168 guards change.

=head1 HOW TO USE

prove -Ilib t/1290-issue810-errno-probe.t

=head1 WHAT USES IT

Nothing calls it; the harness runs it. It reads t/73, t/94 and t/102
and runs t/168 against scratch mutant and control trees.

=head1 EXAMPLES

A probe returning denial on ENOENT reds; an errno-judged probe
passes the sweep.

=cut
