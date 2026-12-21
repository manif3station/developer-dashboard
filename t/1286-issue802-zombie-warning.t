use strict;
use warnings;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use Developer::Dashboard::GoRoutine ();

# Issue 802: on macOS the streaming teardown reported its own
# exited leader zombie as a descendant left standing that
# cannot be signalled (EPERM). Darwin kill skips zombies
# walking a group and answers EPERM, not ESRCH, for a
# zombie-only group, so every clean streaming command warned
# falsely (Mac proof 1587, 82 warnings, t/21 735/739 red).
# Pins: clean exit silence with the exit code preserved (a
# reap that discards the leader status must red), a live
# descendant and a TERM-resistant descendant torn down with
# no warning, a timeout teardown with no warning, and the
# genuine unsignalable case loud. The genuine case cannot be
# staged with a real uid change in a test, so it is staged at
# the one seam the product reads: group kill answering EPERM
# while a real descendant stands live in the group, through
# CORE::GLOBAL::kill in the driver process only. A fix that
# deletes the warning, or treats every EPERM as clean, reds
# that cell; a fix that reaps its own leader and re-probes
# still reads EPERM there and warns. The named limit: no real
# foreign-uid descendant is staged, and a fix that censused
# group members by another road than kill would need this
# cell re-judged, never silently dropped. An empty group is
# never signalled on trust: the clean cells prove no warning
# and the true exit, and identity is the proven-group gate
# already pinned on issue 525. POSIX cells; Windows spawn and
# teardown are a different road, named, never a pass.
# Expected at master: Linux all green (the zombie is
# signalable there); macOS the no-warning cells red, which is
# the deciding red, shown by proof 1587 for the same road.

if ( $^O eq 'MSWin32' ) {
    plan skip_all => 'POSIX process groups; Windows teardown is a different road, named on issue 802';
}
plan tests => 13;

my $home = tempdir( CLEANUP => 1 );
my @tracked;
END { kill 'KILL', $_ for grep { $_ } @tracked; }

sub _write {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text or die "write $path: $!";
    close $fh or die "close $path: $!";
    return $path;
}

my $command = _write( File::Spec->catfile( $home, 'command.pl' ), <<'COMMAND' );
use strict;
use warnings;
use POSIX ();
$| = 1;
my ( $mode, $pidfile ) = @ARGV;
if ( $mode eq 'clean0' ) { print "out-line\n"; exit 0; }
if ( $mode eq 'clean3' ) { print "out-line\n"; print STDERR "err-line\n"; exit 3; }
if ( $mode =~ /\Adescendant-(.+)\z/ ) {
    my $kind = $1;
    $SIG{TERM} = 'IGNORE' if $kind eq 'resistant';
    if ( $kind ne 'resistant' ) { close STDOUT; close STDERR; }
    open my $fh, '>', $pidfile or POSIX::_exit(1);
    print {$fh} "$$\n";
    close $fh;
    sleep 180;
    POSIX::_exit(0);
}
require Developer::Dashboard::GoRoutine;
Developer::Dashboard::GoRoutine::spawn( [ $^X, $0, "descendant-$mode", $pidfile ], {} );
for ( 1 .. 200 ) { last if -e $pidfile; select undef, undef, undef, 0.05; }
print "direct-line\n";
exit 0 if $mode ne 'stall';
sleep 60;
exit 0;
COMMAND

my $driver = _write( File::Spec->catfile( $home, 'driver.pl' ), <<'DRIVER' );
use strict;
use warnings;
BEGIN { no warnings 'once';
    if ( $ENV{DD_802_GROUP_EPERM} ) {
        require Errno;
        *CORE::GLOBAL::kill = sub (@) {
            my ( $signal, @targets ) = @_;
            if ( grep { $_ < 0 } @targets ) { $! = Errno::EPERM(); return 0; }
            return CORE::kill( $signal, @targets );
        };
    }
}
use Developer::Dashboard::SkillManager;
my ( $command, $mode, $pidfile, $timeout_ms, $result ) = @ARGV;
my $sm  = Developer::Dashboard::SkillManager->new;
my $run = $sm->_run_streaming_command(
    command    => [ $^X, $command, $mode, $pidfile ],
    timeout_ms => $timeout_ms,
);
open my $fh, '>', $result or die "result: $!";
print {$fh} "exit=$run->{exit}\ntimed_out=$run->{timed_out}\n";
print {$fh} "stdout_has_out=",    ( $run->{stdout} =~ /out-line/    ? 1 : 0 ), "\n";
print {$fh} "stdout_has_direct=", ( $run->{stdout} =~ /direct-line/ ? 1 : 0 ), "\n";
print {$fh} "stderr_has_err=",    ( $run->{stderr} =~ /err-line/    ? 1 : 0 ), "\n";
close $fh or die "result close: $!";
DRIVER

sub _run_case {
    my ( $name, $mode, $timeout_ms, %extra ) = @_;
    my $pidfile = File::Spec->catfile( $home, "$name.pid" );
    my $result  = File::Spec->catfile( $home, "$name.result" );
    my $log     = File::Spec->catfile( $home, "$name.log" );
    my $pid     = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
          $driver, $command, $mode, $pidfile, $timeout_ms, $result ],
        { cwd => $home, stdin => File::Spec->devnull(),
          stdout => $log, stderr => $log,
          env => { %ENV, HOME => $home, %extra,
                   PERL5LIB => join( ':', "$Bin/../lib", "$Bin/../blib/lib", "$Bin/../blib/arch", ( $ENV{PERL5LIB} // () ) ) } } );
    push @tracked, $pid;
    my $descendant;
    my $until = Time::HiRes::time() + 60;
    while ( Time::HiRes::time() < $until ) {
        if ( !$descendant && open my $fh, '<', $pidfile ) {
            my $line = <$fh>;
            close $fh;
            if ( defined $line && $line =~ /\A(\d+)/ ) { $descendant = $1; push @tracked, $descendant; }
        }
        last if Developer::Dashboard::GoRoutine::process_exited($pid);
        select undef, undef, undef, 0.05;
    }
    my $returned = Developer::Dashboard::GoRoutine::process_exited($pid) ? 1 : 0;
    kill 'KILL', $pid if !$returned;
    eval { Developer::Dashboard::GoRoutine::wait_process($pid) };
    my %out;
    if ( open my $fh, '<', $result ) {
        while ( my $line = <$fh> ) { $out{$1} = $2 if $line =~ /\A([a-z_]+)=(.*)\n?\z/; }
        close $fh;
    }
    my $stderr = '';
    if ( open my $fh, '<', $log ) { local $/; $stderr = <$fh> // ''; close $fh; }
    return { returned => $returned, descendant => $descendant, log => $stderr, %out };
}

sub _gone {
    my ($pid) = @_;
    return 0 if !$pid;
    for ( 1 .. 100 ) {
        return 1 if !kill( 0, $pid );
        select undef, undef, undef, 0.05;
    }
    return kill( 0, $pid ) ? 0 : 1;
}

{
    my $r = _run_case( 'clean0', 'clean0', 0 );
    ok( $r->{returned} && $r->{exit} == 0 && !$r->{timed_out} && $r->{stdout_has_out},
        'clean exit premise: true exit and transcript' ) or diag $r->{log};
    is( $r->{log}, '', 'clean exit: no false descendant warning, stderr empty' );
}
{
    my $r = _run_case( 'clean3', 'clean3', 0 );
    ok( $r->{returned} && $r->{exit} == 3 && $r->{stderr_has_err},
        'nonzero exit preserved whole, never discarded by a reap' ) or diag $r->{log};
    is( $r->{log}, '', 'nonzero clean exit: no false warning' );
}
{
    my $r = _run_case( 'early', 'early', 0 );
    ok( $r->{descendant}, 'live descendant premise: published' );
    ok( $r->{returned} && $r->{exit} == 0 && _gone( $r->{descendant} ),
        'live descendant torn down, true exit' ) or diag $r->{log};
    is( $r->{log}, '', 'live descendant teardown: no false warning after it ends' );
}
{
    my $r = _run_case( 'resistant', 'resistant', 0 );
    ok( $r->{returned} && $r->{descendant} && _gone( $r->{descendant} ),
        'TERM-resistant descendant escalates to KILL and is gone' ) or diag $r->{log};
    is( $r->{log}, '', 'resistant teardown: no false warning' );
}
{
    my $r = _run_case( 'stall', 'stall', 2000 );
    ok( $r->{returned} && $r->{timed_out} && _gone( $r->{descendant} ),
        'timeout: reported, tree torn down' ) or diag $r->{log};
    is( $r->{log}, '', 'timeout teardown: no false warning' );
}
{
    my $r = _run_case( 'eperm', 'early', 0, DD_802_GROUP_EPERM => 1 );
    my $alive = $r->{descendant} && kill( 0, $r->{descendant} ) ? 1 : 0;
    ok( $r->{returned} && $alive,
        'genuine unsignalable premise: descendant really stands live' ) or diag $r->{log};
    like( $r->{log},
        qr/Warning: streaming command process group \d+ still has a descendant standing that cannot be signalled \(EPERM\); teardown left it standing\n\z/,
        'genuine EPERM after own leader: loud warning kept, never read clean' );
    kill 'KILL', $r->{descendant} if $r->{descendant};
}
__END__

=head1 NAME

t/1286-issue802-zombie-warning.t - issue 802 pins

=head1 PURPOSE

Pins streaming teardown warnings: no false EPERM descendant
warning for the call's own exited leader zombie, live and
resistant descendants torn down silently, timeout silent, and
the genuine unsignalable case loud.

=head1 WHY IT EXISTS

Darwin kill answers EPERM for a zombie-only group, so every
clean macOS streaming command warned that a descendant was
left standing (proof 1587).

=head1 WHEN TO USE

Run when changing SkillManager streaming spawn, drain or
teardown.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1286-issue802-zombie-warning.t

=head1 WHAT USES IT

The issue 802 TDD cycle and its branch proof; macOS decides.

=head1 EXAMPLES

A command exits 0 with no descendant: stderr is empty. A
group kill answering EPERM over a live descendant: the
warning stands. Expected at master: Linux green, macOS the
no-warning cells red.

=cut
