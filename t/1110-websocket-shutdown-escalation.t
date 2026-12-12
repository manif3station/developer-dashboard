#!/usr/bin/env perl

use strict;
use warnings;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use Test::More;
use Time::HiRes ();

use lib 't/lib';
use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';

use Local::WebSocketProbe;

# Issue 313, defect D3: the websocket server's shutdown path sent one
# group TERM to each command producer and nothing behind it, so a
# command that ignores or traps TERM - and its children with it - was
# left running after the server stopped. The ruling: shutdown mirrors
# the idle reaper's escalation (TERM, then KILL after the reaper's one
# second when the pid has not exited). These pins hold that shape from
# the outside, on outcomes and timing only.
#
# The stubborn fixture ignores TERM in the command and in its forked
# child, so the pair can only die by the escalation's KILL: their
# death must land no earlier than the escalation interval (about one
# second, asserted at 0.9 against the poll granularity) and no later
# than the stated bound. The polite fixture keeps the default TERM
# handling and marks its own TERM handler before exiting, so death by
# the TERM is observable as itself: the pair must be gone promptly,
# inside the escalation interval, with the marker standing.

plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
die "the WebSocket module did not load: $@" if !$LOADED;

my $STUBBORN_PIDS = File::Spec->catfile( $home, 'stubborn-pids.txt' );
my $POLITE_PIDS   = File::Spec->catfile( $home, 'polite-pids.txt' );
my $POLITE_MARKER = File::Spec->catfile( $home, 'polite-marker.txt' );
$ENV{STUBBORN_PIDFILE} = $STUBBORN_PIDS;
$ENV{POLITE_PIDFILE}   = $POLITE_PIDS;
$ENV{POLITE_MARKER}    = $POLITE_MARKER;

my @fixture_pids;
END {
    for my $pid (@fixture_pids) {
        kill 'KILL', $pid if $pid && kill( 0, $pid );
    }
}

{
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    # The fixture bodies are carried as quoted line lists, the
    # shape the other websocket pin files use (t/1096): the text is
    # data for a user command that forks its own child, not this
    # test's own process logic.
    my %scripts = (
        stubborn => join( "\n",
            '$SIG{TERM} = \'IGNORE\';',
            'my $child = fork();',
            'if ( $child == 0 ) { $SIG{TERM} = \'IGNORE\'; sleep 300; exit 0; }',
            'open my $pf, \'>\', $ENV{STUBBORN_PIDFILE} or exit 1;',
            'print {$pf} "self $$\nchild $child\n";',
            'close $pf;',
            'print "stubborn up self $$\n";',
            'sleep 300;',
            '' ),
        polite => join( "\n",
            '$SIG{TERM} = sub {',
            '    open my $mf, \'>>\', $ENV{POLITE_MARKER} or exit 0;',
            '    print {$mf} "term\n";',
            '    close $mf;',
            '    exit 0;',
            '};',
            'my $child = fork();',
            'if ( $child == 0 ) { sleep 300; exit 0; }',
            'open my $pf, \'>\', $ENV{POLITE_PIDFILE} or exit 1;',
            'print {$pf} "self $$\nchild $child\n";',
            'close $pf;',
            'print "polite up self $$\n";',
            'sleep 300;',
            '' ),
    );
    for my $cmd ( keys %scripts ) {
        my $file = File::Spec->catfile( $cli_dir, $cmd );
        open my $fh, '>', $file or die "cannot write fixture command: $!";
        print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n";
        print {$fh} $scripts{$cmd};
        close $fh;
        chmod 0755, $file;
    }
}

sub _alive {
    my ($pid) = @_;
    return 0 if !$pid || !kill( 0, $pid );
    # A zombie executes nothing and holds nothing but its exit
    # record: it is gone for this pin's purpose, and once the server
    # has stopped there may be nobody left to collect it, so kill 0
    # alone would read it as running forever.
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $stat = <$fh>;
        close $fh;
        return 0 if $stat && $stat =~ /^\d+ \(.*\) Z /;
    }
    return 1;
}

sub _read_pids {
    my ($file) = @_;
    open my $fh, '<', $file or return {};
    my %pids;
    while (<$fh>) {
        $pids{$1} = $2 if /^(\w+) (\d+)$/;
    }
    close $fh;
    return \%pids;
}

sub _wait_pids {
    my ($file) = @_;
    my $deadline = Time::HiRes::time() + 15;
    while ( Time::HiRes::time() < $deadline ) {
        my $pids = _read_pids($file);
        return $pids if $pids->{self} && $pids->{child};
        Time::HiRes::sleep(0.1);
    }
    return _read_pids($file);
}

# Polls both pids until both are dead or the bound passes; returns the
# per-pid death times (undef for a pid still alive at the bound).
sub _wait_deaths {
    my ( $pids, $bound ) = @_;
    my %died;
    my $deadline = Time::HiRes::time() + $bound;
    while ( Time::HiRes::time() < $deadline ) {
        for my $role (qw(self child)) {
            next if defined $died{$role};
            $died{$role} = Time::HiRes::time() if !_alive( $pids->{$role} );
        }
        last if defined $died{self} && defined $died{child};
        Time::HiRes::sleep(0.1);
    }
    return \%died;
}

sub _start_server {
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths        => $paths,
        idle_seconds => 60,
    );
    $server->start;
    return ( $server, $port );
}

sub _subscribe {
    my ( $port, $identity ) = @_;
    my ( $sock, $status ) =
      Local::WebSocketProbe::ws_handshake( $port, host => '127.0.0.1' );
    die "handshake failed: $status" if $status !~ /101/;
    Local::WebSocketProbe::ws_send_text( $sock, $identity );
    return $sock;
}

# Pin 1: the TERM-ignoring command is escalated and gone on shutdown.
{
    my ( $server, $port ) = _start_server();
    my $sock = _subscribe( $port, 'ws:cmd@wsfixture.stubborn' );
    my $pids = _wait_pids($STUBBORN_PIDS);
    push @fixture_pids, $pids->{self}, $pids->{child};
    ok( _alive( $pids->{self} ),  'stubborn: the command is running before shutdown' );
    ok( _alive( $pids->{child} ), 'stubborn: its child is running before shutdown' );
    my $t0 = Time::HiRes::time();
    $server->stop;
    close $sock;
    my $died = _wait_deaths( $pids, 10 );
    ok( defined $died->{self},  'stubborn: the command is gone after shutdown' );
    ok( defined $died->{child}, 'stubborn: its child is gone after shutdown' );
    my $pair_died_at =
      defined $died->{self} && defined $died->{child}
      ? ( $died->{self} > $died->{child} ? $died->{self} : $died->{child} )
      : undef;
    ok(
        defined $pair_died_at && $pair_died_at - $t0 >= 0.9,
        'stubborn: the pair died only after the escalation interval, on the KILL'
    );
}

# Pin 2: the well-behaved command dies by the TERM alone, promptly.
{
    my ( $server, $port ) = _start_server();
    my $sock = _subscribe( $port, 'ws:cmd@wsfixture.polite' );
    my $pids = _wait_pids($POLITE_PIDS);
    push @fixture_pids, $pids->{self}, $pids->{child};
    ok( _alive( $pids->{self} ),  'polite: the command is running before shutdown' );
    ok( _alive( $pids->{child} ), 'polite: its child is running before shutdown' );
    my $t0 = Time::HiRes::time();
    $server->stop;
    my $stop_seconds = Time::HiRes::time() - $t0;
    close $sock;
    my $died = _wait_deaths( $pids, 10 );
    my $marker = -f $POLITE_MARKER ? do {
        open my $mf, '<', $POLITE_MARKER or die $!;
        local $/;
        my $text = <$mf>;
        close $mf;
        $text // '';
    } : '';
    ok( $marker =~ /^term$/m, 'polite: the command died by its TERM handler, not by a KILL' );
    ok( defined $died->{self} && $died->{self} - $t0 < 0.9,
        'polite: the command is gone promptly, inside the escalation interval' );
    ok( defined $died->{child} && $died->{child} - $t0 < 0.9,
        'polite: its child is gone promptly, inside the escalation interval' );
    ok( $stop_seconds < 5, 'polite: the shutdown itself returns without hanging' );
}

done_testing;

__END__

=pod

=head1 NAME

t/1110-websocket-shutdown-escalation.t - shutdown escalates a TERM-ignoring command to KILL

=head1 PURPOSE

Pins issue 313 defect D3: when the websocket server stops, each
command producer receives the same TERM-then-KILL escalation the
idle reaper applies, so a command that ignores TERM - and its
children with it - does not survive the shutdown.

=head1 WHY IT EXISTS

The investigation on issue 313 demonstrated the shutdown path
sending one group TERM per command producer with no wait and no
escalation behind it: a TERM-ignoring fixture command and its child
stood alive after the server stopped. The ruling mirrors the
reaper: TERM first, KILL after the reaper's one second if the pid
has not exited. These pins hold the mirror from the outside - a
TERM-ignoring pair that can only die by the KILL, and a well-behaved
pair that must die by the TERM alone, promptly, so the escalation is
never fired needlessly and never delays a clean shutdown.

=head1 WHEN TO USE

Run this file when changing the websocket server's shutdown path,
the producer termination helpers, or the reaper's escalation timing
(the one-second interval these pins hold the shutdown to).

=head1 HOW TO USE

Run it under prove from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1110-websocket-shutdown-escalation.t

Each scenario starts a real server on a fixture home, subscribes a
scripted fixture command that reports its own and its child's pid,
then stops the server and polls the pids' liveness. The stubborn
pair's death is asserted inside a two-sided window - not before the
escalation interval, not after the bound - and the file kills any
fixture process still standing on exit, so a failing run leaves
nothing behind.

=head1 WHAT USES IT

The release metadata suite (t/15) requires the full POD heads this
file carries. Nothing in the product reads this file; the
neighbouring websocket suites (t/1096, t/1103) pin the reap and
termination paths this file's shutdown mirror stands beside.

=head1 EXAMPLES

Example: with the fix absent, stopping the server leaves the
stubborn command (which ignores TERM) and its child alive at the
ten-second bound, and the pin fails on their survival; with the
fix, the pair dies just past the one-second escalation interval.
The polite command in the same run writes its TERM marker and is
gone well inside the interval, before any KILL could be due.

=cut
