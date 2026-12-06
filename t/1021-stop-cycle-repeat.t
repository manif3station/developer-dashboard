use strict;
use warnings;

use FindBin;
use File::Spec;
use File::Temp qw(tempdir);
use IO::Socket::INET;
use Test::More;

# The item 60 stop pin (R653). testing-v1 647 failed on exactly
# one assertion: d2 stop -o json from a serve-started, restarted
# home exited 1 with no output at all. The R642 box reproduction
# (C:\r642 on the x64 box, forensic record there) showed the
# defect is INTERMITTENT - about one failure in six to eight
# stops on Windows - and that a failing stop completes its
# teardown and cleans its state, then exits 1 silently in the
# collector phase before the summary prints. A single lifecycle
# assertion (the t/05 shape) therefore passes most of the time
# on the defective code. This file runs the cycle six times in
# one home and asserts every stop: red with probability about
# two-thirds per run on the defective code, green when the stop
# is sound. Each d2 call runs as a subprocess under a timeout
# bound (the t/1002 pattern), so a hung stop fails its cycle
# instead of hanging the suite.
#
# The run carries two bounds. The driver runs under the timeout
# binary at 2400 seconds, which terminates the driver itself
# (its direct child) - that catches a hang in the driver. It
# cannot reach a tree wedged underneath the driver, so the
# outer test supervises the run on its own deadline (2400 plus
# 180 seconds) and, if that passes, kills the whole process
# tree from the root pid (taskkill /T on Windows, the process
# group on Unix) and fails the run as wedged. A spawn that
# never starts is a harness event, not product evidence: the
# driver retries it a bounded number of times and dies naming
# the harness if it still cannot spawn.

my $timeout_bin = _find_command( qw(timeout gtimeout) );
plan skip_all => 'stop cycle test requires a timeout binary (timeout or gtimeout) on PATH'
  if !$timeout_bin;

my $root      = File::Spec->catdir( $FindBin::Bin, '..' );
my $blib_lib  = File::Spec->catdir( $root, 'blib', 'lib' );
my $blib_arch = File::Spec->catdir( $root, 'blib', 'arch' );
my $dash      = File::Spec->catfile( $root, 'bin', 'd2' );
my $work      = tempdir( CLEANUP => 1 );
my $driver    = File::Spec->catfile( $work, 'stop-cycle-driver.pl' );

open my $dfh, '>', $driver or die "write $driver: $!";
print $dfh _driver_source();
close $dfh or die "close $driver: $!";

my $results = File::Spec->catfile( $work, 'results.txt' );
my ( $driver_exit, $wedged ) = _run_driver_bounded( $timeout_bin, $driver,
    $work, $results, $root, $blib_lib, $blib_arch );
is( $driver_exit, 0, 'the six-cycle driver completed inside its bound' );
diag('the run bound fired: the driver tree wedged underneath the '
    . 'timeout bound and was killed from the root pid')
  if $wedged;

my %cycle;
if ( open my $rfh, '<', $results ) {
    while ( my $line = <$rfh> ) {
        $cycle{$1} = { exit => $2, json => $3 }
          if $line =~ /^CYCLE (\d+) STOP exit=(-?\d+) json=(ok|bad)/;
    }
    close $rfh;
}
for my $n ( 1 .. 6 ) {
    my $c = $cycle{$n} || {};
    is( $c->{exit}, 0, "cycle $n: d2 stop exits 0" );
    is( $c->{json}, 'ok', "cycle $n: d2 stop prints parseable JSON" );
}

done_testing();

sub _find_command {
    my (@names) = @_;
    my @dirs = File::Spec->path();
    if ( $^O eq 'MSWin32' ) {
        push @names, map { "$_.exe" } @names;
        push @dirs, 'C:\Program Files\Git\usr\bin', 'C:\Git\usr\bin';
    }
    for my $dir (@dirs) {
        for my $name (@names) {
            my $path = File::Spec->catfile( $dir, $name );
            next if $name =~ /\.exe\z/i && !_is_gnu_timeout($path);
            return $path if -f $path && -x $path;
        }
    }
    return;
}

sub _is_gnu_timeout {
    my ($path) = @_;
    return 0 if !-f $path;
    my $out = `$path --version 2>nul`;
    return $out =~ /GNU coreutils/ ? 1 : 0;
}

# Runs the driver under the timeout binary (the 2400 second
# driver bound, unchanged) while the outer test supervises on
# its own deadline of 2400 plus 180 seconds. In the passing
# case - and in the case where the timeout binary kills a hung
# driver - the returned exit is exactly what a bare system()
# of the same command would give. Only when the tree wedges
# underneath the driver does the deadline pass: the whole tree
# is then killed from the root pid and the second return value
# is true, so the run fails as wedged instead of hanging.
sub _run_driver_bounded {
    my ( $timeout_bin, $driver, $work, $results, $root, $blib_lib,
        $blib_arch ) = @_;
    my @cmd = ( $timeout_bin, '2400s', $^X, "-I$blib_lib",
        "-I$blib_arch", $driver, $work, $results, $root );
    my $deadline = time() + 2400 + 180;
    require POSIX;
    my $WNOHANG = POSIX::WNOHANG();

    if ( $^O eq 'MSWin32' ) {
        my $pid = system( 1, @cmd );
        return ( -1, 0 ) if !$pid || $pid < 0;
        while (1) {
            my $reaped = waitpid( $pid, $WNOHANG );
            if ( $reaped == $pid ) {
                my $status = $?;
                return ( $status == -1 ? -1 : ( $status >> 8 ), 0 );
            }
            if ( time() >= $deadline ) {
                system( 'taskkill', '/PID', $pid, '/T', '/F' );
                waitpid( $pid, 0 );
                return ( -1, 1 );
            }
            sleep 1;
        }
    }

    my $pid = fork();
    die "fork for the stop cycle driver: $!" if !defined $pid;
    if ( $pid == 0 ) {
        POSIX::setsid();
        exec @cmd;
        exit 127;
    }
    while (1) {
        my $reaped = waitpid( $pid, $WNOHANG );
        if ( $reaped == $pid ) {
            my $status = $?;
            return ( $status == -1 ? -1 : ( $status >> 8 ), 0 );
        }
        if ( time() >= $deadline ) {
            kill 'TERM', -$pid;
            sleep 5;
            kill 'KILL', -$pid;
            waitpid( $pid, 0 );
            return ( -1, 1 );
        }
        sleep 1;
    }
}

sub _driver_source {
    return <<'PERL';
use strict;
use warnings;
use Time::HiRes qw(time sleep);
use File::Path qw(make_path);
use File::Spec;
use IO::Socket::INET;
use JSON::XS ();

my ( $work, $results_file, $root ) = @ARGV;
my $home = File::Spec->catdir( $work, 'home' );
my $blib_lib  = File::Spec->catdir( $root, 'blib', 'lib' );
my $blib_arch = File::Spec->catdir( $root, 'blib', 'arch' );
my $dash      = File::Spec->catfile( $root, 'bin', 'd2' );

$ENV{HOME} = $home;
$ENV{PERL5LIB} = join( $^O eq 'MSWin32' ? ';' : ':',
    $blib_lib, $blib_arch, ( $ENV{PERL5LIB} || () ) );
make_path($home);

open my $rfh, '>', $results_file or die "write $results_file: $!";
$rfh->autoflush(1);

# Progress is spoken as the run goes: the outer test emits
# no TAP of its own until this driver returns, so without
# these lines a healthy run is silent for its whole length
# (967 seconds on the Windows x64 box) and a harness that
# kills on silence cannot tell it from a wedge - build 377
# died exactly that way on both Windows legs. The lines are
# TAP comments: they change no assertion and no count. A
# phase line precedes and follows each command, and the
# wait loops heartbeat every 30 seconds, so the longest
# silence on any box speed is one slow command or 30
# seconds, whichever is shorter.
$| = 1;
sub progress {
    my ($msg) = @_;
    print "# stop-cycle: $msg\n";
}

sub run_cap {
    my ( $label, @args ) = @_;
    my $out = File::Spec->catfile( $work, "cap-$label.out" );
    my $err = File::Spec->catfile( $work, "cap-$label.err" );
    my $cmd = join ' ',
      map { /\s/ ? "\"$_\"" : $_ }
      ( $^X, "-I$blib_lib", "-I$blib_arch", $dash, @args );
    my $full = $^O eq 'MSWin32'
      ? "set \"HOME=$home\" && $cmd > \"$out\" 2> \"$err\""
      : "HOME=\"$home\" $cmd > \"$out\" 2> \"$err\"";
    # A spawn that never starts (system returns -1) ran no
    # product code, so it is a harness event, not evidence:
    # retry it a bounded number of times, then die naming the
    # harness. A spawn that starts is never retried - its exit
    # is the product's own result.
    my $rc;
    for my $attempt ( 1 .. 3 ) {
        $rc = $^O eq 'MSWin32' ? system("cmd /c \"$full\"") : system($full);
        last if $rc != -1;
        sleep 5 if $attempt < 3;
    }
    die "harness: cannot spawn the $label command after 3 attempts\n"
      if $rc == -1;
    my $exit = $rc >> 8;
    my $stdout = -f $out ? do { open my $f, '<', $out or die $!; local $/; <$f> } // '' : '';
    my $stderr = -f $err ? do { open my $f, '<', $err or die $!; local $/; <$f> } // '' : '';
    return ( $exit, $stdout, $stderr );
}

sub free_port {
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1,
    ) or die "no free port: $!";
    my $port = $sock->sockport;
    close $sock;
    return $port;
}

sub collector_output {
    my ( $exit, $out ) = run_cap( 'output', 'collector', 'output', 'tick.collector' );
    my $stdout = '';
    if ( $out =~ /\{.*\}/s ) {
        my $json = eval { JSON::XS->new->decode($out) };
        $stdout = $json->{stdout} // '' if $json;
    }
    return $stdout;
}

run_cap( 'init', 'init' );
my $cfg_dir = File::Spec->catdir( $home, '.developer-dashboard', 'config' );
make_path($cfg_dir);
open my $cfh, '>', File::Spec->catfile( $cfg_dir, 'config.json' ) or die $!;
print $cfh JSON::XS->new->encode(
    {   collectors => [
            {   name     => 'tick.collector',
                command  => q{perl -MTime::HiRes=time -e 'printf qq{%.6f\n}, time'},
                cwd      => 'home',
                interval => 1,
            }
        ]
    }
);
close $cfh;

for my $cycle ( 1 .. 6 ) {
    my $port = free_port();
    progress("cycle $cycle serve starting on port $port");
    run_cap( "serve$cycle", 'serve', '--host', '127.0.0.1', '--port', $port );
    progress("cycle $cycle serve up");
    my $first = '';
    for my $poll ( 1 .. 60 ) {
        $first = collector_output();
        last if $first =~ /^\d+\.\d+\n$/;
        progress("cycle $cycle waiting for the first tick")
          if $poll % 15 == 0;
        sleep 2;
    }
    die "cycle $cycle: collector never ticked\n" if $first !~ /^\d+\.\d+\n$/;
    progress("cycle $cycle first tick seen");
    progress("cycle $cycle restart starting");
    run_cap( "restart$cycle", 'restart', '-o', 'json',
        '--host', '127.0.0.1', '--port', $port );
    progress("cycle $cycle restart done");
    my $second = '';
    for my $poll ( 1 .. 60 ) {
        $second = collector_output();
        last if $second =~ /^\d+\.\d+\n$/ && $second ne $first;
        progress("cycle $cycle waiting for refreshed output")
          if $poll % 15 == 0;
        sleep 2;
    }
    die "cycle $cycle: collector output never refreshed\n"
      if $second !~ /^\d+\.\d+\n$/ || $second eq $first;
    progress("cycle $cycle collector refreshed");
    progress("cycle $cycle stop starting");
    my ( $stop_exit, $stop_out ) = run_cap( "stop$cycle", 'stop', '-o', 'json' );
    my $json_ok = eval { JSON::XS->new->decode($stop_out); 1 } ? 'ok' : 'bad';
    print $rfh "CYCLE $cycle STOP exit=$stop_exit json=$json_ok\n";
    progress("cycle $cycle stop exit=$stop_exit json=$json_ok");
}
close $rfh;
PERL
}

__END__

=head1 NAME

t/1021-stop-cycle-repeat.t - the stop must succeed on every cycle

=head1 PURPOSE

Runs the serve, restart, stop lifecycle six times in one home
and asserts that every d2 stop exits 0 and prints parseable
JSON.

=head1 WHY IT EXISTS

Item 60 / R641: testing-v1 647 failed on a single stop that
exited 1 with no output. The R642 reproduction showed the
failure is intermittent (about one in six to eight stops on
Windows), so one lifecycle assertion cannot pin it; six cycles
are red with probability about two-thirds per run on the
defective code and green when the stop is sound.

=head1 WHEN TO USE

Run whenever the stop path (RuntimeManager stop_all,
stop_collectors, the collector supervisor shutdown) changes.

=head1 HOW TO USE

    prove -v t/1021-stop-cycle-repeat.t

The driver is bounded at 2400 seconds by the timeout binary,
and the outer test bounds the whole run at 2400 plus 180
seconds with a process-tree kill, so a tree wedged underneath
the driver fails the run as wedged instead of hanging it. A
single cycle takes up to about four minutes on the slow
Windows legs. The driver prints TAP comment progress lines
as it runs (a phase line around each command, a heartbeat
every 30 seconds inside its waits), because the test itself
emits no TAP until the driver returns and a harness that
kills on silence must be able to tell a live run from a
stuck one.

=head1 WHAT USES IT

Nothing calls this file directly. It guards the lifecycle stop
behaviour proven by the t/05 collector lifecycle block.

=head1 EXAMPLES

A failing cycle reports as: not ok - cycle 3: d2 stop exits 0,
with the captured streams kept in the test's temp directory.

=head1 EXPECTED STATE

All six stops exit 0 with parseable JSON summaries.

=cut
