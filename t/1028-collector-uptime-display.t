use strict;
use warnings;

use FindBin qw($Bin);
use lib "$Bin/..";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/lib";

use Test::More;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use POSIX qw(strftime);
use Text::ParseWords qw(parse_line);
use Time::HiRes qw(sleep);
use Time::Local qw(timegm);

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::JSON qw(json_encode);
use Developer::Dashboard::PathRegistry;
use Local::NativeCommand qw(run_shell_command);

# _find_command($name)
# Resolves an external command to an absolute path, child process
# first, then the parent's PATH.
# Input: command name string.
# Output: absolute path string or undef.
sub _find_command {
    my ($name) = @_;
    if ( $name eq 'timeout' ) {
        my $coreutils = File::Spec->catfile( $ENV{SystemRoot} || 'C:\\Windows', 'System32', 'timeout.exe' );
        return $coreutils if -f $coreutils;
    }
    if ( $^O eq 'MSWin32' ) {
        my ($out) = Capture::Tiny::capture(
            sub {
                system( 'where', $name );
            }
        );
        for my $line ( split /\r?\n/, $out || '' ) {
            $line =~ s/^\s+|\s+$//g;
            return $line if $line ne '' && -f $line;
        }
        return undef;
    }
    my $path = `command -v $name 2>/dev/null`;
    chomp $path if defined $path;
    return $path if defined $path && $path ne '' && -f $path;
    for my $dir ( File::Spec->path ) {
        my $candidate = File::Spec->catfile( $dir, $name );
        return $candidate if -f $candidate;
    }
    return undef;
}

# _dashboard_script()
# Resolves the repository's own d2 entrypoint, the same shape the
# t/1026 harness uses.
# Input: none.
# Output: absolute path string.
sub _dashboard_script {
    my $script = File::Spec->catfile( $Bin, '..', 'bin', 'd2' );
    return $script if -f $script;
    my $from_path = `command -v d2 2>/dev/null`;
    chomp $from_path if defined $from_path;
    return $from_path if defined $from_path && $from_path ne '' && -f $from_path;
    die "Unable to locate the dashboard command for the collector uptime pins\n";
}

my $dashboard = _dashboard_script();
my $perl      = $^X;
my $lib       = File::Spec->catdir( $Bin, '..', 'lib' );

# One home for the whole file: the runner starts real loops against
# it in-process and the list subprocess reads the same home.
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;

my $timeout = _find_command('timeout');
my ( $init_stdout, $init_stderr, $init_exit ) = run_shell_command(
    ( $timeout ? "$timeout 120 " : '' ) . "\"$perl\" -I'$lib' '$dashboard' init",
    { timeout => 150 },
);
is( $init_exit, 0, 'the uptime home initialises' ) or diag $init_stderr;

my $paths      = Developer::Dashboard::PathRegistry->new_from_all_folders;
my $store      = Developer::Dashboard::Collector->new( paths => $paths );
my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner     = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => $indicators,
    paths      => $paths,
);

# _iso_local($epoch)
# Mints a timestamp in the exact shape the loop state writer emits:
# local wall components plus a numeric offset.
# Input: epoch seconds.
# Output: ISO-8601 local timestamp string.
sub _iso_local {
    my ($epoch) = @_;
    my @local          = localtime($epoch);
    my $offset_seconds = timegm(@local) - $epoch;
    my $sign           = $offset_seconds < 0 ? '-' : '+';
    my $absolute       = abs($offset_seconds);
    my $offset         = sprintf '%s%02d%02d', $sign, int( $absolute / 3600 ), int( ( $absolute % 3600 ) / 60 );
    return strftime( '%Y-%m-%dT%H:%M:%S', @local ) . $offset;
}

# _list_row($name)
# Runs one collector list in CSV form against the home and returns
# the named collector's row as a hash reference keyed by column, or
# undef when the collector has no row.
# Input: collector name string.
# Output: hash reference or undef.
sub _list_row {
    my ($name) = @_;
    my ( $stdout, $stderr, $exit ) = run_shell_command(
        ( $timeout ? "$timeout 120 " : '' ) . "\"$perl\" -I'$lib' '$dashboard' collector list --output csv",
        { timeout => 150 },
    );
    die "collector list failed: $stderr" if $exit != 0;
    my ( $header_line, @lines ) = split /\r?\n/, $stdout;
    my @columns = parse_line( ',', 0, $header_line );
    for my $line (@lines) {
        next if !defined $line || $line eq '';
        my @cells = parse_line( ',', 0, $line );
        my %row;
        @row{@columns} = @cells;
        return \%row if ( $row{Name} || '' ) eq $name;
    }
    return undef;
}

# _list_row_wait($name)
# Polls the list until the named collector's row shows Working
# yes: a just-started loop's row settles a beat after the spawn,
# once the child has written its first state.
# Input: collector name string.
# Output: the row hash reference, or undef at the bound.
sub _list_row_wait {
    my ($name) = @_;
    for ( 1 .. 40 ) {
        my $row = _list_row($name);
        return $row if $row && ( $row->{Working} || '' ) eq 'yes';
        sleep 0.5;
    }
    return _list_row($name);
}

# _uptime_seconds($cell)
# Parses one rendered Uptime cell back into seconds.
# Input: cell string.
# Output: seconds, or undef for '-' or an unrecognised shape.
sub _uptime_seconds {
    my ($cell) = @_;
    return undef if !defined $cell || $cell eq '-' || $cell eq '';
    return $1 * 86400 + $2 * 3600 if $cell =~ /\A(\d+)d (\d+)h\z/;
    return $1 * 3600 + $2 * 60    if $cell =~ /\A(\d+)h (\d+)m\z/;
    return $1 * 60 + $2           if $cell =~ /\A(\d+)m (\d+)s\z/;
    return $1                     if $cell =~ /\A(\d+)s\z/;
    return undef;
}

# _start_loop($job)
# Starts one loop through the runner with the t/07 sleep guard: the
# loop child's first action is a status write, and on a loaded
# machine that write can land after stop_loop has already read the
# status back.
# Input: job hash reference.
# Output: the start_loop result hash reference.
sub _start_loop {
    my ($job) = @_;
    my $real_sleep = \&CORE::sleep;
    my $loop_result;
    {
        no warnings qw(redefine once);
        local *CORE::GLOBAL::sleep = sub {
            my ($seconds) = @_;
            return $real_sleep->($seconds) if !defined $seconds;
            return $real_sleep->( $seconds < 1 ? $seconds : 1 );
        };
        $loop_result = $runner->start_loop($job);
    }
    return $loop_result;
}

sub _write_job_and_status {
    my ($name) = @_;
    $store->write_job(
        {
            name    => $name,
            command => q{perl -e "print qq(ok)"},
            cwd     => 'home',
        }
    );
    $store->mark_run_started($name);
    $store->mark_run_finished( $name, exit_code => 0, stdout => "ok\n", stderr => '' );
    return;
}

# The fresh loop: the start-only state. The parent seeds started_at
# at spawn and the list must already render an uptime from it.
my $fresh_job = {
    name     => 'fresh.loop',
    command  => q{perl -e "print qq(ok)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($fresh_job);
my $fresh_started = _start_loop($fresh_job);
ok( $fresh_started, 'the fresh loop starts' );
my $fresh_row = _list_row_wait('fresh.loop');
is( $fresh_row->{Working}, 'yes', 'the fresh loop row shows Working yes' );
my $fresh_seconds = _uptime_seconds( $fresh_row->{Uptime} );
ok( defined $fresh_seconds, 'the fresh loop renders an uptime from its start-only state' )
    or diag "Uptime cell: $fresh_row->{Uptime}";
ok( defined $fresh_seconds && $fresh_seconds < 120, 'the fresh loop uptime is its real, young age' )
    or diag "Uptime cell: $fresh_row->{Uptime}";

# The healthy post-tick state: the seed backdated by 390 seconds and
# carried forward by the loop's own tick writes (the merge base
# intact) still renders, in the 6m 30s shape.
$runner->_write_loop_state( 'fresh.loop', { started_at => _iso_local( time() - 390 ) } );
sleep 2.5;
my $ticked_row     = _list_row('fresh.loop');
my $ticked_seconds = _uptime_seconds( $ticked_row->{Uptime} );
ok( defined $ticked_seconds && $ticked_seconds >= 386 && $ticked_seconds <= 405,
    'the post-tick loop renders its backdated uptime in the 6m 30s shape' )
    or diag "Uptime cell: $ticked_row->{Uptime}";
$runner->stop_loop('fresh.loop');

# The recreated-after-loss state: the demanding pin. The loop is
# running with its seed in place; loop.json is then removed while
# the loop lives, so the child's next state write recreates the
# file from its own tick data alone. The list must still render the
# loop's real uptime - under the fix the loop's own writes carry a
# started_at the loop itself seeded, so the recreated state holds
# one; on the code as written it holds none and the cell falls back
# to '-'.
my $loss_job = {
    name     => 'loss.loop',
    command  => q{perl -e "print qq(ok)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($loss_job);
my $loss_started = _start_loop($loss_job);
ok( $loss_started, 'the loss-route loop starts' );
$runner->_write_loop_state( 'loss.loop', { started_at => _iso_local( time() - 390 ) } );
sleep 1.5;
my $pre_loss_row     = _list_row_wait('loss.loop');
my $pre_loss_seconds = _uptime_seconds( $pre_loss_row->{Uptime} );
ok( defined $pre_loss_seconds && $pre_loss_seconds >= 386, 'the loss-route loop shows its uptime before the loss' )
    or diag "Uptime cell: $pre_loss_row->{Uptime}";
my $loop_file = File::Spec->catfile( $paths->collector_dir('loss.loop'), 'loop.json' );
unlink $loop_file or die "unable to remove $loop_file: $!";
my $recreated = 0;
for ( 1 .. 60 ) {
    if ( -f $loop_file ) { $recreated = 1; last; }
    sleep 0.5;
}
ok( $recreated, 'the living loop recreates its state file after the loss' );
my $loss_row = _list_row_wait('loss.loop');
is( $loss_row->{Working}, 'yes', 'the loss-route loop still shows Working yes after the loss' );
my $loss_seconds = _uptime_seconds( $loss_row->{Uptime} );
ok( defined $loss_seconds, 'the recreated state still renders an uptime, not the dash' )
    or diag "Uptime cell: $loss_row->{Uptime}";
ok( defined $loss_seconds && $loss_seconds < 120, 'the recreated uptime is the loop real age, not a fabricated figure' )
    or diag "Uptime cell: $loss_row->{Uptime}";
$runner->stop_loop('loss.loop');

# The fences: no loop, no uptime - and no uptime fabricated from a
# dead loop's leftover state.
_write_job_and_status('never.loop');
_write_job_and_status('stopped.loop');
my $stopped_job = {
    name     => 'stopped.loop',
    command  => q{perl -e "print qq(ok)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($stopped_job);
my $stopped_started = _start_loop($stopped_job);
ok( $stopped_started, 'the fence loop starts' );
$runner->stop_loop('stopped.loop');
_write_job_and_status('stale.loop');
my $stale_dir = $paths->collector_dir('stale.loop');
make_path($stale_dir);
my $stale_state = File::Spec->catfile( $stale_dir, 'loop.json' );
open my $stale_fh, '>', $stale_state or die "Unable to write $stale_state: $!";
print {$stale_fh} json_encode(
    {
        name       => 'stale.loop',
        pid        => 999999,
        status     => 'running',
        started_at => _iso_local( time() - 390 ),
    }
);
close $stale_fh;
my $stale_pidfile = File::Spec->catfile( $paths->collectors_root, 'stale.loop.pid' );
open my $pid_fh, '>', $stale_pidfile or die "Unable to write $stale_pidfile: $!";
print {$pid_fh} '999999';
close $pid_fh;

my $never_row = _list_row('never.loop');
is( $never_row->{Working}, 'no',  'a collector with no loop shows Working no' );
is( $never_row->{Uptime},  '-',   'a collector with no loop keeps the dash' );
my $stopped_row = _list_row('stopped.loop');
is( $stopped_row->{Uptime}, '-', 'a stopped loop keeps the dash' );
my $stale_row = _list_row('stale.loop');
is( $stale_row->{Working}, 'no', 'a dead loop leftover state shows Working no' );
is( $stale_row->{Uptime},  '-',   'a dead loop leftover state keeps the dash, no uptime fabricated from it' );

done_testing();

__END__

=head1 NAME

t/1028-collector-uptime-display.t - pins for the collector list Uptime column against loop states that lost their seeded started_at

=head1 PURPOSE

Pins the item 66 part 2 acceptance: a collector whose loop is
running shows its real uptime in the collector list, for a loop
that has ticked as well as one that has just started, and a
collector with no loop running keeps showing '-'. The demanding
pin drives the convicted loss route: started_at is seeded once by
the spawning parent and carried only by the merge in
_write_loop_state, so when loop.json is removed (or torn) while
the loop lives, the child's next write recreates the state
without it and the Uptime cell falls back to '-' while Working
stays yes.

=head1 WHY IT EXISTS

Michael's collector list showed the Uptime column blank for
running collectors. Robin's reading of the code at master
fb48ede4 convicted the loss routes above; the healthy states
render correctly (his 11:19 sighting of "6m 30s"), so this file
pins the healthy shapes as controls and the recreated-after-loss
shape as the demanding pin, with fences that no uptime is ever
fabricated from missing or dead state.

=head1 WHEN TO USE

Run when changing CollectorRunner loop state writes, the seed in
_start_windows_loop_process, running_loops, or the collector list
Uptime rendering in share/private-cli/_dashboard-core.

=head1 HOW TO USE

Run with prove -Ilib -Iblib/lib -Iblib/arch t/1028-collector-uptime-display.t.
The file starts real loops through the runner in one temporary
home and reads them back through the real collector list, so it
takes some seconds.

=head1 WHAT USES IT

The item 66 proof set for the collector display fixes (schedule
text in t/1026 and uptime here), run before the item 66 pull
request merges.

=head1 EXAMPLES

A running loop whose state file was removed mid-life still lists
Uptime "12s" (its real age from its own seeded started_at)
instead of "-".

=head1 EXPECTED STATE

On the code before the fix, the recreated-after-loss assertions
fail with the Uptime cell showing '-' while every control and
fence passes. After the fix (the loop's own state writes carry a
started_at the loop itself seeded), the whole file passes.

=cut
