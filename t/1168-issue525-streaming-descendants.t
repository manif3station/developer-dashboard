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

# Issue 525: a streaming command is judged by its direct
# exit, after a bounded 5 second grace, with the whole tree
# torn down. Never a hang on inherited pipes, never a timeout
# over a finished command, never a descendant left standing.
# A descendant that setsids itself is the named honesty
# limit: the call still returns the true exit inside the
# bound, and the escapee is cleaned up by the test, not
# claimed as caught. POSIX cells; the Windows spawn and drain
# carry the same policy or the difference stands on the
# ticket, never a silent skip of the policy itself.

if ( $^O eq 'MSWin32' ) {
    plan skip_all => 'POSIX manufactured trees; Windows policy named on issue 525';
}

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

# The manufactured command: mode decides the descendant and
# the direct child's ending. The descendant publishes its pid.
my $command = _write( File::Spec->catfile( $home, 'command.pl' ), <<'COMMAND' );
use strict;
use warnings;
use POSIX ();
$| = 1;
my ( $mode, $pidfile ) = @ARGV;
if ( $mode eq 'ordinary' ) {
    print "out-line\n";
    print STDERR "err-line\n";
    exit 3;
}
if ( $mode =~ /\Adescendant-(.+)\z/ ) {
    my $kind = $1;
    POSIX::setsid() if $kind eq 'setsid';
    $SIG{TERM} = 'IGNORE' if $kind eq 'resistant';
    if ( $kind eq 'early' ) { close STDOUT; close STDERR; }
    open my $fh, '>', $pidfile or POSIX::_exit(1);
    print {$fh} "$$\n";
    close $fh;
    if ( $kind eq 'hold' ) {
        select undef, undef, undef, 1;
        print "grace-line\n";
    }
    if ( $kind eq 'writing' ) {
        $SIG{PIPE} = 'IGNORE';
        while (1) { print "tick\n"; select undef, undef, undef, 0.05; }
    }
    sleep 180;
    POSIX::_exit(0);
}
require Developer::Dashboard::GoRoutine;
Developer::Dashboard::GoRoutine::spawn( [ $^X, $0, "descendant-$mode", $pidfile ], {} );
for ( 1 .. 200 ) { last if -e $pidfile; select undef, undef, undef, 0.05; }
print "direct-line\n";
require Time::HiRes;
if ( open my $efh, '>', "$pidfile.exit" ) { print {$efh} Time::HiRes::time(), "\n"; close $efh; }
if ( $mode eq 'signal' ) { kill 'TERM', $$; sleep 60; }
exit 0 if $mode ne 'stall';
sleep 60;
exit 0;
COMMAND

# The driver runs one streaming call in its own process, so a
# hang fails its cell inside the test's bound, never the file.
my $driver = _write( File::Spec->catfile( $home, 'driver.pl' ), <<'DRIVER' );
use strict;
use warnings;
use Developer::Dashboard::SkillManager;
my ( $command, $mode, $pidfile, $timeout_ms, $result ) = @ARGV;
$SIG{CHLD} = 'IGNORE' if $ENV{DD_525_SIGCHLD_IGNORE};
my $sm = Developer::Dashboard::SkillManager->new;
use Time::HiRes ();
my $t0 = Time::HiRes::time();
my $run = $sm->_run_streaming_command(
    command    => [ $^X, $command, $mode, $pidfile ],
    timeout_ms => $timeout_ms,
);
my $tmp = "$result.tmp-$$";
open my $fh, '>', $tmp or die "result: $!";
print {$fh} "exit=$run->{exit}\ntimed_out=$run->{timed_out}\n";
print {$fh} "return_time=", Time::HiRes::time(), "\n";
print {$fh} "call_elapsed=", ( Time::HiRes::time() - $t0 ), "\n";
print {$fh} "stdout_has_grace=", ( $run->{stdout} =~ /grace-line/ ? 1 : 0 ), "\n";
print {$fh} "stdout_has_direct=", ( $run->{stdout} =~ /direct-line/ ? 1 : 0 ), "\n";
print {$fh} "stdout_has_out=",    ( $run->{stdout} =~ /out-line/    ? 1 : 0 ), "\n";
print {$fh} "stderr_has_err=",    ( $run->{stderr} =~ /err-line/    ? 1 : 0 ), "\n";
close $fh or die "result close: $!";
rename $tmp, $result or die "result rename: $!";
DRIVER

sub _run_case {
    my ( $name, $mode, $timeout_ms, $bound ) = @_;
    my $pidfile = File::Spec->catfile( $home, "$name.pid" );
    my $result  = File::Spec->catfile( $home, "$name.result" );
    my $log     = File::Spec->catfile( $home, "$name.log" );
    my $t0      = Time::HiRes::time();
    my $pid     = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
          $driver, $command, $mode, $pidfile, $timeout_ms, $result ],
        { cwd => $home, stdin => File::Spec->devnull(),
          stdout => $log, stderr => $log,
          env => { %ENV, HOME => $home, ( $name eq 'sigchld' ? ( DD_525_SIGCHLD_IGNORE => 1 ) : () ), PERL5LIB => join( ':', "$Bin/../lib", "$Bin/../blib/lib", "$Bin/../blib/arch", ( $ENV{PERL5LIB} // () ) ) } } );
    push @tracked, $pid;
    my $descendant;
    my $alive_at_publish = 0;
    my $until = Time::HiRes::time() + $bound;
    while ( Time::HiRes::time() < $until ) {
        if ( !$descendant && open my $fh, '<', $pidfile ) {
            my $line = <$fh>;
            close $fh;
            if ( defined $line && $line =~ /\A(\d+)/ ) {
                $descendant = $1;
                push @tracked, $descendant;
                $alive_at_publish = kill( 0, $descendant ) ? 1 : 0;
            }
        }
        last if Developer::Dashboard::GoRoutine::process_exited($pid);
        select undef, undef, undef, 0.05;
    }
    my $returned = Developer::Dashboard::GoRoutine::process_exited($pid) ? 1 : 0;
    if ( !$returned ) { kill 'KILL', $pid; }
    eval { Developer::Dashboard::GoRoutine::wait_process($pid) };
    my %out;
    if ( open my $fh, '<', $result ) {
        while ( my $line = <$fh> ) { $out{$1} = $2 if $line =~ /\A([a-z_]+)=(.*)\n?\z/; }
        close $fh;
    }
    my $exit_instant;
    if ( open my $efh, '<', "$pidfile.exit" ) { $exit_instant = <$efh>; close $efh; chomp $exit_instant if defined $exit_instant; }
    my $after_exit = ( defined $exit_instant && $out{return_time} ) ? $out{return_time} - $exit_instant : undef;
    return {
        after_exit => $after_exit,        returned => $returned, elapsed => Time::HiRes::time() - $t0,
        descendant => $descendant, alive_at_publish => $alive_at_publish, %out,
    };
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
    my $r = _run_case( 'ordinary', 'ordinary', 0,  60 );
    ok( $r->{returned} && $r->{exit} == 3 && !$r->{timed_out}
          && $r->{stdout_has_out} && $r->{stderr_has_err},
        'ordinary control: output, exit code and transcript unchanged' );
}
{
    my $r = _run_case( 'early', 'early', 0,  60 );
    # The early descendant can be torn down before the test reads
    # its pid, so its premise is publication alone; every case
    # whose descendant stands a grace or a timeout reads it alive.
    ok( $r->{descendant}, 'early-close premise: descendant published' );
    ok( $r->{returned} && $r->{exit} == 0 && defined $r->{after_exit} && $r->{after_exit} < 4,
        'early-close control: no grace waited out for nothing' );
    ok( _gone( $r->{descendant} ), 'early-close: no descendant survives' );
}
{
    my $r = _run_case( 'timeout', 'stall', 2000,  60 );
    ok( $r->{descendant} && $r->{alive_at_publish}, 'timeout premise: descendant published' );
    ok( $r->{returned} && $r->{timed_out}, 'timeout: reported as a timeout' );
    ok( _gone( $r->{descendant} ), 'timeout: no descendant survives' );
}
{
    my $r = _run_case( 'hang', 'hold', 0,  60 );
    ok( $r->{descendant} && $r->{alive_at_publish}, 'hang premise: descendant published' );
    ok( $r->{returned} && $r->{exit} == 0 && !$r->{timed_out} && $r->{stdout_has_direct} && $r->{stdout_has_grace} && defined $r->{after_exit} && $r->{after_exit} >= 0.9 && $r->{after_exit} < 10,
        'unbounded: true exit inside the grace bound, grace output kept' );
    ok( _gone( $r->{descendant} ), 'unbounded: no descendant survives' );
}
{
    my $r = _run_case( 'misreport', 'hold', 9000,  60 );
    ok( $r->{descendant} && $r->{alive_at_publish}, 'misreport premise: descendant published' );
    ok( $r->{returned} && $r->{exit} == 0 && !$r->{timed_out},
        'finished command is never reported timed out' );
    ok( _gone( $r->{descendant} ), 'misreport: no descendant survives' );
}
{
    my $r = _run_case( 'writing', 'writing', 0,  60 );
    ok( $r->{descendant} && $r->{alive_at_publish}, 'writing premise: descendant published' );
    ok( $r->{returned} && $r->{exit} == 0 && defined $r->{after_exit} && $r->{after_exit} < 10,
        'writing forever: closed at the grace, true exit' );
    ok( _gone( $r->{descendant} ), 'writing: no descendant survives' );
}
{
    my $r = _run_case( 'resistant', 'resistant', 0,  60 );
    ok( $r->{descendant} && $r->{alive_at_publish}, 'resistant premise: descendant published alive' );
    ok( $r->{returned} && $r->{exit} == 0,
        'TERM-resistant descendant: true exit still returned' );
    ok( _gone( $r->{descendant} ), 'TERM-resistant descendant escalates and is gone' );
}
{
    my $r = _run_case( 'signal', 'signal', 0,  60 );
    ok( $r->{descendant} && $r->{alive_at_publish}, 'signal premise: descendant published alive' );
    ok( $r->{returned} && !$r->{timed_out} && $r->{exit} == 143 && $r->{stdout_has_direct},
        'signal death: TERM reads 128 plus signal, never success, transcript kept' );
    ok( _gone( $r->{descendant} ), 'signal death: no descendant survives' );
}
{
    my $r = _run_case( 'sigchld', 'hold', 0,  60 );
    ok( $r->{descendant} && $r->{alive_at_publish}, 'sigchld premise: descendant published alive' );
    ok( $r->{returned} && !$r->{timed_out} && $r->{exit} == 255,
        'SIGCHLD ignored: ECHILD ends the call, never a hang, exit named 255' );
    ok( _gone( $r->{descendant} ), 'SIGCHLD ignored: no descendant survives' );
}
{
    my $r = _run_case( 'setsid', 'setsid', 0,  60 );
    ok( $r->{descendant} && $r->{alive_at_publish}, 'setsid premise: escapee published' );
    ok( $r->{returned} && $r->{exit} == 0 && !$r->{timed_out},
        'setsid named limit: the call still returns the true exit inside the bound' );
    kill 'KILL', $r->{descendant} if $r->{descendant};
}

{
    # An executable shim with no shebang ran through open3's shell
    # fallback; the spawn road must keep that caller shape, not
    # die Exec format error (CodeRabbit, PR 531, verified live).
    my $shim = _write( File::Spec->catfile( $home, 'git' ), "echo shim-ran\nexit 7\n" );
    chmod 0755, $shim;
    require Developer::Dashboard::SkillManager;
    my $run = eval {
        Developer::Dashboard::SkillManager->new->_run_streaming_command(
            command => [$shim], timeout_ms => 10000 );
    };
    ok( $run && $run->{exit} == 7 && $run->{stdout} =~ /shim-ran/,
        'shebang-less executable shim still runs, true exit' )
      or diag $@ // 'no result';
}

{
    # Issue 535: every signal death reads 128 plus the signal,
    # so the nineteen exit-zero callers fail an OOM-killed clone
    # instead of installing its partial tree.
    require Developer::Dashboard::SkillManager;
    my $sm = Developer::Dashboard::SkillManager->new;
    for my $case ( [ KILL => 137 ], [ SEGV => 139 ] ) {
        my ( $signal, $want ) = @{$case};
        my $run = $sm->_run_streaming_command(
            command    => [ $^X, '-e', "kill '$signal', \$\$; sleep 5" ],
            timeout_ms => 10000 );
        is( $run->{exit}, $want, "$signal death reads $want, never success" );
        ok( !$run->{timed_out}, "$signal death is not a timeout" );
    }
    my $plain = $sm->_run_streaming_command(
        command => [ $^X, '-e', 'exit 3' ], timeout_ms => 10000 );
    is( $plain->{exit}, 3, 'ordinary exit unchanged beside signal deaths' );
}

done_testing();

__END__

=head1 NAME

t/1168-issue525-streaming-descendants.t - issue 525 pins

=head1 PURPOSE

Pins the streaming command policy: the direct exit after a
bounded 5 second grace, the whole tree torn down, no hang on
inherited pipes, no timeout over a finished command. A
setsid escapee is the named honesty limit.

=head1 WHY IT EXISTS

Teardown signalled the direct pid alone and the read loop
waited for pipe end of file, so descendants survived, hung
unbounded callers, and finished commands read as timeouts.

=head1 WHEN TO USE

Run when changing SkillManager streaming spawn, read loop or
teardown.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1168-issue525-streaming-descendants.t

=head1 WHAT USES IT

The issue 525 TDD cycle and its branch proof.

=head1 EXAMPLES

A command exits 0 while its descendant holds stdout: the call
returns exit 0 inside the grace bound and the descendant is
gone. Expected state at master: the descendant, hang,
misreport and writing cells fail; controls pass.

=cut
