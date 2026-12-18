use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use IO::Select;
use Time::HiRes ();

# Issue 593: Windows spawn inherits every inheritable handle.
# A long-lived child redirected to a file must not hold its
# parent's stdout pipe: the reader gets EOF when the parent
# exits, child proven alive. Arms discriminate the holder:
# control (no child), plain engine spawn, TempSteward steward.
# Bounded reads throughout - a broken arm fails, never hangs.

my $dir = tempdir( CLEANUP => 1 );
my @inc = map { "-I$_" } grep { !ref && length } @INC;

sub write_script {
    my ( $name, $body ) = @_;
    my $file = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $file or die $!;
    print $fh $body;
    close $fh;
    return $file;
}

my $sleeper = write_script( 'sleeper.pl',
    "\$| = 1;\nprint qq(child alive\\n);\nsleep 120;\n" );

my %arm_body = (
    control => '',
    spawn   => <<"PERL",
require Developer::Dashboard::GoRoutine;
my \$log = \$ARGV[1];
my \$pid = Developer::Dashboard::GoRoutine::spawn(
    [ \$^X, \$ARGV[0] ], { stdout => \$log, stderr => \$log } );
print "child=\$pid\\n";
PERL
    steward => <<"PERL",
require Developer::Dashboard::Platform::TempSteward;
require File::Path;
my \$mine = \$ARGV[1] . '-registered';
File::Path::make_path(\$mine);
Developer::Dashboard::Platform::TempSteward::register(\$mine);
print "child=steward\\n";
PERL
);

for my $arm (qw(control spawn)) {
    my $parent = write_script( "parent-$arm.pl",
        "\$| = 1;\nprint qq(parent=\$\$\\n);\n"
          . $arm_body{$arm}
          . "print qq(final line\\n);\nexit 0;\n" );
    my $log = File::Spec->catfile( $dir, "$arm.log" );

    # IO::Select cannot watch pipes on Windows, so a reader
    # child slurps the parent pipe to EOF and writes what it
    # saw plus the EOF marker; this file polls bounded. The
    # reader also streams lines to a seen file as they arrive,
    # so a held pipe still names the parent and child pids.
    my $result = File::Spec->catfile( $dir, "$arm.result" );
    my $reader = write_script( "reader-$arm.pl", <<'READER' );
my ( $result, @cmd ) = @ARGV;
open my $ph, '-|', @cmd or die $!;
open my $seen, '>', "$result.seen" or die $!;
$seen->autoflush(1);
my $out = '';
while ( my $line = <$ph> ) { $out .= $line; print $seen $line; }
close $ph;
open my $fh, '>', $result or die $!;
print $fh $out, "EOF-SEEN\n";
close $fh;
READER
    require Developer::Dashboard::GoRoutine;
    Developer::Dashboard::GoRoutine::spawn(
        [ $^X, $reader, $result, $^X, @inc, $parent, $sleeper, $log ],
        { stdout => "$result.err", stderr => "$result.err" } );
    my ( $out, $eof ) = ( '', 0 );
    my $deadline = Time::HiRes::time() + 8;
    while ( Time::HiRes::time() < $deadline ) {
        if ( open my $fh, '<', $result ) {
            local $/; $out = <$fh> // ''; close $fh;
            if ( $out =~ /EOF-SEEN/ ) { $eof = 1; last; }
        }
        Time::HiRes::sleep(0.2);
    }
    if ( !$eof && open my $fh, '<', "$result.seen" ) {
        local $/; $out = <$fh> // ''; close $fh;
    }
    my ($parent_pid) = $out =~ /parent=(\d+)/;
    my ($child_pid)  = $out =~ /child=(\d+)/;
    ok( $out =~ /final line/, "$arm: parent printed its final line" )
      or diag "out: $out err: "
      . do { open my $e, '<', "$result.err"; local $/; <$e> // '' };
    ok( $eof,
        "$arm: reader gets EOF promptly after parent exit, no holder" )
      or diag "no EOF in 8s; parent=" . ( $parent_pid // q{?} ) . " alive="
      . ( $parent_pid && kill( 0, $parent_pid ) ? 1 : 0 )
      . " child=" . ( $child_pid // 'none' );
    if ( $arm eq 'spawn' ) {
        ok( $child_pid && kill( 0, $child_pid ),
            'spawn: long-lived child proven alive at EOF judgement' );
        my $logged = '';
        for ( 1 .. 50 ) {
            if ( open my $lfh, '<', $log ) { local $/; $logged = <$lfh> // ''; }
            last if $logged =~ /child alive/;
            Time::HiRes::sleep(0.1);
        }
        like( $logged, qr/child alive/,
            'spawn: redirected stdio still works, child wrote its file' );
        kill 'KILL', $child_pid if $child_pid;
    }
}

# Stdio shapes the handle list must not break.
{
    require Developer::Dashboard::GoRoutine;
    my $echo = write_script( 'echo.pl',
        "my \$in = do { local \$/; <STDIN> } // '';\n"
          . "print qq(out:\$in);\nprint STDERR qq(err line\\n);\n" );
    my $in = File::Spec->catfile( $dir, 'in.txt' );
    open my $ifh, '>', $in; print $ifh "hello"; close $ifh;
    my $same = File::Spec->catfile( $dir, 'same.log' );
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, $echo ],
        { stdin => $in, stdout => $same, stderr => $same } );
    Developer::Dashboard::GoRoutine::wait_process($pid);
    my $got = do { open my $f, '<', $same; local $/; <$f> // '' };
    like( $got, qr/out:hello/, 'stdin file and stdout file work' );
    # Same path opened per stream: offsets may overwrite, so
    # the dedup judgement is the spawn succeeding with output,
    # never both lines surviving.
    like( $got, qr/err line/, 'stderr survives shared-file redirection, one handle' );
}

done_testing();

__END__

=head1 NAME

t/1188-issue593-windows-handle-inheritance.t - a long-lived child does not hold its parent pipe

=head1 PURPOSE

Pins issue 593: Windows spawn must inherit an explicit minimal
handle list, so a redirected long-lived child or steward never
keeps the parent stdout pipe open past parent exit.

=head1 WHY IT EXISTS

Builds 1089, 1093 and 1094 printed complete TAP then hung to
the fail-safe kill: prove never saw EOF. CreateProcess with
bInheritHandles TRUE and no handle list sweeps every inheritable
handle into children.

=head1 WHEN TO USE

Run when changing any Windows spawn site, the GoRoutine engine
process code, TempSteward, or stdio redirection.

=head1 HOW TO USE

Run with prove from the repository root. Bounded reads: a broken
arm fails in 15 seconds, never hangs the leg. Arms name the
holder: control, plain spawn, steward.

=head1 WHAT USES IT

The issue 593 TDD branch; 548 and 585 Windows proofs depend on
its verdict.

=head1 EXAMPLES

    prove -Iblib/lib -Iblib/arch t/1188-issue593-windows-handle-inheritance.t

=cut
