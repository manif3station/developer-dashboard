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

use Developer::Dashboard::CommandRunner ();
use Developer::Dashboard::GoRoutine ();

# Issue 552 pins: collector commands leave no descendant, cap
# their output, and keep their timeout to the millisecond.
#
# From the issue 539 hostile round, live at master f664bcc62: a
# collector command that exits cleanly beside a background
# descendant orphans it, and a collector runs on a cadence, so
# the orphans accumulate tick by tick; 20 MB of stdout was held
# whole in memory and persisted into the status JSON; and the
# timeout alarm rounds up to whole seconds, 100 ms taking 1.01
# seconds and 1500 ms taking 2.01.
#
# Rulings (Ryan, 17 Dec 2026): the command group is torn down on
# every ending, normal included, a setsid escapee the named
# limit as in issues 520 and 525; output keeps 1 MB per stream,
# head and tail with the middle elided behind a named marker
# carrying the true byte count, exit and status unchanged;
# secrets are a separate ticket; a sub-second timeout means what
# it says.
#
# SKIP on real Windows: the staged commands are POSIX shell, and
# the Windows routes carry their own tree kill and poll.

if ( $^O eq 'MSWin32' ) {
    # The one Windows promise (CodeRabbit major on PR 560):
    # Time::HiRes::alarm is unimplemented there, and a code-mode
    # collector must still run its code, not croak before it.
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::PathRegistry;
    my $w_home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $w_home;
    my $paths = Developer::Dashboard::PathRegistry->new;
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => Developer::Dashboard::Collector->new( paths => $paths ),
        files      => Developer::Dashboard::FileRegistry->new( paths => $paths ),
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
        paths      => $paths,
    );
    my $result = $runner->run_once(
        {
            name       => 'code.windows.collector',
            code       => 'print "code ran\n"; 0',
            cwd        => $w_home,
            timeout_ms => 200,
        }
    );
    is( $result->{exit_code}, 0, 'windows code mode: exit 0, no unimplemented alarm 255' );
    like( $result->{stdout} || '', qr/code ran/, 'windows code mode: the code actually ran' );
    done_testing();
    exit 0;
}

my $home = tempdir( CLEANUP => 1 );
my @tracked;
END { kill 'KILL', $_ for grep { $_ } @tracked; }

# _run($command, $timeout_ms)
# One collector command through the real runner, timed.
# Input: command string and timeout in milliseconds.
# Output: stdout, stderr, exit, timed_out and elapsed seconds.
sub _run {
    my ( $command, $timeout_ms ) = @_;
    my $t0 = Time::HiRes::time();
    my @r  = Developer::Dashboard::CommandRunner::run_command(
        source     => $command,
        cwd        => $home,
        timeout_ms => $timeout_ms || 10_000,
    );
    return ( @r, Time::HiRes::time() - $t0 );
}

# _published($file)
# Input: pidfile path. Output: pid or undef.
sub _published {
    my ($file) = @_;
    return undef if !open my $fh, '<', $file;
    my $pid = <$fh>;
    close $fh;
    return undef if !defined $pid || $pid !~ /\A(\d+)/;
    push @tracked, $1;
    return $1;
}

# _gone_within($pid)
# Input: pid. Output: true when gone inside five seconds.
sub _gone_within {
    my ($pid) = @_;
    return 0 if !$pid;
    for ( 1 .. 100 ) {
        return 1 if !kill( 0, $pid );
        select undef, undef, undef, 0.05;
    }
    return kill( 0, $pid ) ? 0 : 1;
}

my $bystander = Developer::Dashboard::GoRoutine::spawn(
    [ $^X, '-e', 'sleep 120' ],
    { cwd => $home, stdin => File::Spec->devnull() },
);
push @tracked, $bystander;

# --- No descendant survives any ending ------------------------
{
    my $pidfile = File::Spec->catfile( $home, 'normal.pid' );
    my ( $out, $err, $exit, $tout ) = _run("sleep 60 & echo \$! > $pidfile; echo done");
    my $desc = _published($pidfile);
    ok( $desc, 'normal premise: the descendant published its pid' );
    is( $exit, 0, 'normal: the command exit stands' );
    like( $out, qr/done/, 'normal: the transcript stands' );
    ok( _gone_within($desc), 'normal: no descendant is orphaned tick by tick' );
}
{
    my $pidfile = File::Spec->catfile( $home, 'nonzero.pid' );
    my ( $out, $err, $exit, $tout ) = _run("sleep 60 & echo \$! > $pidfile; exit 7");
    my $desc = _published($pidfile);
    ok( $desc, 'nonzero premise: the descendant published its pid' );
    is( $exit, 7, 'nonzero: the command exit stands exact' );
    ok( _gone_within($desc), 'nonzero: no descendant survives' );
}
{
    # The descendant ignores TERM, so teardown must escalate.
    my $fixture = File::Spec->catfile( $home, 'resistant.pl' );
    open my $fh, '>', $fixture or die "write $fixture: $!";
    print {$fh} <<'FIXTURE';
use strict;
use warnings;
$SIG{TERM} = 'IGNORE';
open my $out, '>', $ARGV[0] or die $!;
print {$out} "$$\n";
close $out;
sleep 60;
FIXTURE
    close $fh;
    my $pidfile = File::Spec->catfile( $home, 'resistant.pid' );
    my ( $out, $err, $exit, $tout )
      = _run(qq{"$^X" "$fixture" "$pidfile" & for i in \$(seq 1 10); do [ -e $pidfile ] && break; sleep 1; done; echo done});
    my $desc = _published($pidfile);
    ok( $desc, 'resistant premise: the descendant published its own pid' );
    is( $exit, 0, 'resistant: the command exit stands' );
    ok( _gone_within($desc), 'resistant: the teardown escalates and the descendant is gone' );
}
{
    my $pidfile = File::Spec->catfile( $home, 'timeout.pid' );
    my ( $out, $err, $exit, $tout ) = _run( "sleep 60 & echo \$! > $pidfile; sleep 30", 500 );
    my $desc = _published($pidfile);
    ok( $desc, 'timeout premise: the descendant published its pid' );
    ok( $tout, 'timeout: reported as a timeout' );
    is( $exit, 124, 'timeout: the timeout exit stands' );
    ok( _gone_within($desc), 'timeout: no descendant survives the teardown either' );
}
ok( kill( 0, $bystander ), 'a foreign process stands through every teardown' );

# --- Output capped, head and tail, true count named -----------
{
    my $total = 5 + 3_000_000 + 5;
    my ( $out, $err, $exit, $tout )
      = _run( q{perl -e 'print "HEAD\n", "x" x 3000000, "TAIL\n"'}, 30_000 );
    is( $exit, 0, 'huge stdout: the exit stands' );
    cmp_ok( length($out), '<=', 1_100_000, 'huge stdout: kept to the 1 MB order, not whole' );
    cmp_ok( length($out), '>=', 900_000, 'huge stdout: and kept near it, never a token slice' );
    like( $out, qr/\AHEAD\n/, 'huge stdout: the head stands' );
    like( $out, qr/TAIL\n\z/, 'huge stdout: the tail stands, where the error usually is' );
    like( $out, qr/elided|truncated/i, 'huge stdout: the elision is named, never silent' );
    like( $out, qr/$total/, 'huge stdout: the marker carries the true byte count' );
}
{
    my ( $out, $err, $exit, $tout )
      = _run( q{perl -e 'print STDERR "EHEAD\n", "y" x 3000000, "ETAIL\n"; exit 3'}, 30_000 );
    is( $exit, 3, 'huge stderr: the exit stands exact' );
    cmp_ok( length($err), '<=', 1_100_000, 'huge stderr: capped per stream' );
    cmp_ok( length($err), '>=', 900_000, 'huge stderr: and kept near the cap' );
    like( $err, qr/ETAIL\n\z/, 'huge stderr: the tail stands' );
}
{
    my ( $out, $err, $exit, $tout ) = _run(q{perl -e 'print "z" x 500000'});
    is( length($out), 500_000, 'under the cap: output is byte exact, no marker' );
    unlike( $out, qr/elided|truncated/i, 'under the cap: nothing invented' );
}
{
    # The boundary exact: a million stands whole, a million and
    # one comes back at exactly a million, marker inside it.
    my ($whole) = _run(q{perl -e 'print "a" x 1000000'});
    is( length($whole), 1_000_000, 'boundary: exactly the cap stands whole' );
    unlike( $whole, qr/elided/i, 'boundary: no marker at exactly the cap' );
    my ($capped) = _run(q{perl -e 'print "b" x 1000001'});
    is( length($capped), 1_000_000, 'boundary: one over comes back at exactly the cap' );
    like( $capped, qr/elided: 1000001 bytes/, 'boundary: the marker names the true count exact' );
    my ($huge) = _run( q{perl -e 'print "c" x 3000000'}, 30_000 );
    is( length($huge), 1_000_000, 'huge: kept length is the cap exact, not the order' );
}

# --- A sub-second timeout means what it says ------------------
{
    my ( $out, $err, $exit, $tout, $elapsed ) = _run( 'sleep 30', 200 );
    ok( $tout, 'sub-second: reported as a timeout' );
    is( $exit, 124, 'sub-second: the timeout exit stands' );
    cmp_ok( $elapsed, '<', 0.85,
        'sub-second: 200 ms is not rounded up to a whole second' )
      or diag "elapsed $elapsed";
    cmp_ok( $elapsed, '>=', 0.15, 'sub-second: and not fired early either' );
}

# --- Complete stdout for templates, cap on what is kept -------
# CodeRabbit major on PR 560: capping inside the runner inserted
# raw newlines inside a large JSON string, so an icon_template
# collector that succeeded before the cap was rejected as invalid
# JSON and marked error 255. Template evaluation sees the whole
# stdout; the cap belongs to retained and persisted output only.
{
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::PathRegistry;
    local $ENV{HOME} = $home;
    my $paths      = Developer::Dashboard::PathRegistry->new;
    my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
    my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $runner     = Developer::Dashboard::CollectorRunner->new(
        collectors => $collectors, files => $files,
        indicators => $indicators, paths => $paths,
    );
    my $script = File::Spec->catfile( $home, 'big-json.pl' );
    open my $fh, '>', $script or die "write $script: $!";
    print {$fh} q{print '{"rate":42,"pad":"', 'p' x 1200000, '"}'}, "\n";
    close $fh;
    my $result = $runner->run_once(
        {
            name      => 'big.json.collector',
            command   => qq{"$^X" "$script"},
            cwd       => $home,
            indicator => { name => 'big-json-ind', icon => '[% data.rate %]%' },
        }
    );
    my $record = eval { $indicators->get_indicator('big-json-ind') } || {};
    is( $record->{status}, 'ok', 'big JSON: the template saw complete stdout, no error 255' );
    like( $record->{icon} || '', qr/42/, 'big JSON: the icon rendered from the whole document' );
    my $output    = eval { $collectors->read_output('big.json.collector') } || {};
    my $persisted = $output->{stdout} // '';
    ok( length($persisted), 'big JSON premise: persisted stdout stands to be judged' );
    cmp_ok( length($persisted), '<=', 1_000_000, 'big JSON: persisted output capped exact' );
    like( $persisted, qr/elided/, 'big JSON: the persisted elision is named' );

    # Code mode carries the same alarm and the same promise
    # (Amazon Q on PR 560).
    my $t0 = Time::HiRes::time();
    $runner->run_once(
        {
            name       => 'code.timeout.collector',
            code       => 'sleep 30',
            cwd        => $home,
            timeout_ms => 200,
        }
    );
    my $elapsed = Time::HiRes::time() - $t0;
    cmp_ok( $elapsed, '<', 0.9, 'code mode: 200 ms is not rounded up to a second' )
      or diag "elapsed $elapsed";
    cmp_ok( $elapsed, '>=', 0.15, 'code mode: and not fired early' );

    # An error appended after the cap cannot push persisted
    # stderr back over it (CodeRabbit on PR 560).
    my $bad = File::Spec->catfile( $home, 'bad-json.pl' );
    open my $bfh, '>', $bad or die "write $bad: $!";
    print {$bfh} q{print "not json"; print STDERR "e" x 1000001}, "\n";
    close $bfh;
    $runner->run_once(
        {
            name      => 'bad.json.collector',
            command   => qq{"$^X" "$bad"},
            cwd       => $home,
            indicator => { name => 'bad-json-ind', icon => '[% data.rate %]%' },
        }
    );
    my $bad_record = eval { $indicators->get_indicator('bad-json-ind') } || {};
    is( $bad_record->{status}, 'error', 're-cap premise: invalid JSON still errors' );
    my $bad_output = eval { $collectors->read_output('bad.json.collector') } || {};
    cmp_ok( length( $bad_output->{stderr} // '' ), '<=', 1_000_000,
        're-cap: appended template error cannot exceed the cap' );
    ok( length( $bad_output->{stderr} // '' ), 're-cap premise: stderr stands' );
}

# Job control puts a background job in its own group inside the
# launcher session; the group alone does not reach it
# (CodeRabbit on PR 560, replicated alive after exit 0).
{
    my $pidfile = File::Spec->catfile( $home, 'jobcontrol.pid' );
    my ( $out, $err, $exit, $tout )
      = _run("set -m; sleep 60 & echo \$! > $pidfile; echo done");
    my $desc = _published($pidfile);
    ok( $desc, 'job control premise: the job published its pid' );
    is( $exit, 0, 'job control: the command exit stands' );
    ok( _gone_within($desc), 'job control: no session survivor after the command' );
    ok( kill( 0, $bystander ), 'job control: the bystander outside the session stands' );
}

# A newline in a descendant's name must not hide it from the
# session census, and a replacement started from a TERM handler
# must not outlive the teardown (CodeRabbit on PR 560).
{
    my $fixture = File::Spec->catfile( $home, 'newline-name.pl' );
    open my $fh, '>', $fixture or die "write $fixture: $!";
    print {$fh} <<'FIXTURE';
use strict;
use warnings;
setpgrp( 0, 0 );
$0 = "a\nb";
open my $out, '>', $ARGV[0] or die $!;
print {$out} "$$\n";
close $out;
sleep 60;
FIXTURE
    close $fh;
    my $pidfile = File::Spec->catfile( $home, 'newline.pid' );
    my ( $out, $err, $exit, $tout )
      = _run(qq{"$^X" "$fixture" "$pidfile" & for i in \$(seq 1 10); do [ -e $pidfile ] && break; sleep 1; done; echo done});
    my $desc = _published($pidfile);
    ok( $desc, 'newline name premise: the descendant published its pid' );
    ok( _gone_within($desc), 'newline name: the census reads the whole record and ends it' );
}
{
    my $fixture = File::Spec->catfile( $home, 'replacement.pl' );
    open my $fh, '>', $fixture or die "write $fixture: $!";
    print {$fh} <<'FIXTURE';
use strict;
use warnings;
setpgrp( 0, 0 );
my $replacement = $ARGV[1];
$SIG{TERM} = sub {
    system("sleep 60 & echo \$! > $replacement");
    exit 0;
};
open my $out, '>', $ARGV[0] or die $!;
print {$out} "$$\n";
close $out;
sleep 60;
FIXTURE
    close $fh;
    my $pidfile = File::Spec->catfile( $home, 'original.pid' );
    my $repl    = File::Spec->catfile( $home, 'replacement.pid' );
    my ( $out, $err, $exit, $tout )
      = _run(qq{"$^X" "$fixture" "$pidfile" "$repl" & for i in \$(seq 1 10); do [ -e $pidfile ] && break; sleep 1; done; echo done});
    ok( _published($pidfile), 'replacement premise: the original published its pid' );
    my $desc;
    for ( 1 .. 40 ) { $desc = _published($repl); last if $desc; select undef, undef, undef, 0.05; }
    ok( $desc, 'replacement premise: the TERM handler started one' );
    ok( _gone_within($desc), 'replacement: the refreshed census ends it too' );
    ok( kill( 0, $bystander ), 'replacement: the bystander stands' );
}

# A stop signal during a run must stay a stop: the run alarm
# still armed through the handler's session teardown unwinds it
# into a timeout 124 where a descendant ignores TERM
# (CodeRabbit on PR 560).
{
    my $fixture = File::Spec->catfile( $home, 'stop-resistant.pl' );
    open my $fh, '>', $fixture or die "write $fixture: $!";
    print {$fh} <<'FIXTURE';
use strict;
use warnings;
setpgrp( 0, 0 );
$SIG{TERM} = 'IGNORE';
use Time::HiRes ();
# The timestamp stands complete before the pid publishes, so a
# parent that can see the pid can always read a valid start.
open my $t, '>', $ARGV[0] . '.started' or die $!;
print {$t} Time::HiRes::time(), "\n";
close $t;
open my $out, '>', $ARGV[0] or die $!;
print {$out} "$$\n";
close $out;
sleep 60;
FIXTURE
    close $fh;
    my $pidfile = File::Spec->catfile( $home, 'stop.pid' );
    my $driver  = File::Spec->catfile( $home, 'stop-driver.pl' );
    open my $dfh, '>', $driver or die "write $driver: $!";
    print {$dfh} <<"DRIVER";
use strict;
use warnings;
use Developer::Dashboard::CommandRunner ();
my \@r = Developer::Dashboard::CommandRunner::run_command(
    source     => q{"$^X" "$fixture" "$pidfile" & sleep 30},
    cwd        => '$home',
    timeout_ms => 4000,
);
open my \$out, '>', '$home/stop-result.txt' or die \$!;
print {\$out} "exit=\$r[2] timed_out=\$r[3]\\n";
close \$out;
DRIVER
    close $dfh;
    my $child = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch", $driver ],
        { cwd => $home, stdin => File::Spec->devnull() },
    );
    push @tracked, $child;
    my $desc;
    for ( 1 .. 100 ) { $desc = _published($pidfile); last if $desc; select undef, undef, undef, 0.05; }
    ok( $desc, 'stop premise: the resistant descendant stands' );
    # Synchronised to the descendant's own start, which stands
    # just after the alarm arms and the shell spawns, so setup
    # time before the alarm cannot move the overlap: TERM lands
    # about 0.3 seconds before the 4 second timeout, and the
    # resistant session poll alone stands 0.5.
    my $started;
    for ( 1 .. 100 ) {
        if ( open my $sfh, '<', "$pidfile.started" ) {
            my $line = <$sfh>;
            close $sfh;
            $started = $1 if defined $line && $line =~ /\A(\d+(?:\.\d+)?)/;
        }
        last if $started;
        select undef, undef, undef, 0.05;
    }
    die 'descendant start never stood valid' if !$started;
    my $wait = $started + 3.7 - Time::HiRes::time();
    select undef, undef, undef, $wait if $wait > 0;
    kill 'TERM', $child;
    my $waited = waitpid( $child, 0 );
    my $status = $?;
    is( $status & 127, 15, 'stop: the driver dies by TERM, the stop is not swallowed' );
    ok( !-e "$home/stop-result.txt", 'stop: no timeout 124 result stands in its place' );
    ok( _gone_within($desc), 'stop: the resistant descendant is ended all the same' );
}

# --- The cap is bytes, decoded text included ------------------
{
    require Encode;
    binmode STDOUT, ':encoding(UTF-8)';
    binmode STDERR, ':encoding(UTF-8)';
    my ($out) = _run( q{perl -e 'print "\xc3\xa9" x 600000'}, 30_000 );
    my ($small) = _run(q{perl -e 'print "\xc3\xa9" x 400000'});
    binmode STDOUT, ':raw';
    binmode STDERR, ':raw';
    cmp_ok( length( Encode::encode_utf8($out) ), '<=', 1_000_000,
        'decoded: 600,000 characters of 1,200,000 bytes cap by bytes' );
    like( $out, qr/elided: 1200000 bytes/, 'decoded: the marker carries the true byte count' );
    is( length($small), 400_000, 'decoded under the byte cap: unchanged characters' );
    unlike( $small, qr/elided/i, 'decoded under the byte cap: no marker' );
}

kill 'KILL', $bystander;
done_testing();

__END__

=head1 NAME

t/1169-issue552-collector-orphans-output.t - issue 552 pins: collector commands leave no descendant, cap output at 1 MB head and tail, and keep sub-second timeouts

=head1 PURPOSE

Pins the collector command runner against the issue 539 hostile
findings: a descendant orphaned on a clean exit and accumulated
tick by tick, uncapped output held in memory and persisted, and
a timeout alarm rounded up to whole seconds.

=head1 WHY IT EXISTS

Live at master f664bcc62: a normal-exit descendant stood alive
after the return, 20 MB of stdout came back whole, and 100 ms of
timeout took 1.01 seconds. Issues 520 and 525 closed the same
orphan shape in the action and streaming runners; the collector
runner never got the discipline.

=head1 WHEN TO USE

Run it when changing CommandRunner spawn, capture, teardown or
timeout, or the collector result persistence.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1169-issue552-collector-orphans-output.t

Each case runs one real collector command through
CommandRunner::run_command in a temporary home. Descendants
publish their own pids and are judged by existence inside a
bounded wait, with a bystander in the test's own group standing
through every teardown. The output cases stage three megabytes
around named head and tail lines and judge the kept length, both
ends, the named elision and the true byte count, beside an
under-cap control that must stay byte exact. The timeout case
times a 200 millisecond bound against a sleeping command.

=head1 WHAT USES IT

The issue 552 TDD cycle: these pins first, then group teardown
on every ending, the per-stream cap and the millisecond alarm,
the neighbour set and the branch proof. Secrets are a separate
ticket by ruling.

=head1 EXAMPLES

A collector command starts a background sleep and exits 0: the
exit and transcript stand and the descendant is gone, where at
master it stood orphaned.

Three megabytes of stdout come back at the 1 MB order with HEAD
first, TAIL last, and a marker naming the elision and the true
3,000,010 bytes.

A 200 millisecond timeout over sleep 30 returns 124 well under
a second, where at master the alarm rounded it up.

A timeout beside a background descendant returns 124 with the
descendant gone. Exactly a million bytes stand whole with no
marker; a million and one, and three million, come back at
exactly a million with the true count named.

Expected state: on the master this file was written against,
the orphan, cap and sub-second cells fail and every premise,
exit and under-cap cell passes. The timeout descendant already
died there, because the timeout teardown always signalled the
group; its pin holds that behaviour against the new endings.

=cut
