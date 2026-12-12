use strict;
use warnings;
use Config ();
use File::Path qw(make_path);
use File::Spec;
use JSON::PP ();
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Local::WebSocketProbe;

# Issue 317: re-subscribing a command id with different arguments
# replaces the running command for every subscriber. The name
# segment of a command subscription is the id; the run under it is
# defined by the latest subscription's parameters. A subscription
# whose command and arguments match the id's current run joins it
# (including the rejoin inside the idle grace); one whose arguments
# differ, same command, replaces it: the old run is terminated at
# once through the standard path, the new run starts under the
# same id, and every subscriber of the id - including those who
# joined before the replacement - is moved to the new run and
# receives its output from its startup line onward. A moved
# subscriber's held subscription is its address: input it sends
# reaches the id's current run. The moved browser's stream carries
# over through the id: it must not suddenly die at the replacement
# - no close, no error, no hang - the new run's output arriving on
# a stream that never broke. A different command under the same
# name is outside the ruling and keeps the separate-identity
# behaviour. Last writer wins: a later subscription carrying the
# older arguments replaces back, with a fresh startup line shown
# to every subscriber. Replacement keys on the form as subscribed,
# never on a bare command match (the issue 319 catch, recorded on
# this ticket): the @ form keeps its own semantics - side-by-side
# runs, identical subscriptions joining one run - and no colon-form
# replacement may reach an @ run, including through the longhand
# spelling, which is the @ form itself.

plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

my $JSON = JSON::PP->new;

my @FIXTURE_PIDS;
END {
    for my $pid (@FIXTURE_PIDS) {
        next if !$pid;
        kill 'KILL', $pid if kill( 0, $pid );
    }
}

sub _alive {
    my ($pid) = @_;
    return 0 if !$pid || !kill( 0, $pid );
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $stat = <$fh>;
        close $fh;
        return 0 if $stat && $stat =~ /^\d+ \(.*\) Z /;
    }
    return 1;
}

sub _wait_dead {
    my ( $pid, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        return time() if !_alive($pid);
        select( undef, undef, undef, 0.1 );
    }
    return _alive($pid) ? undef : time();
}

sub _write_command {
    my ( $paths, $name, $banner ) = @_;
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my $body      = <<'PERL';
use IO::Select ();
my $args = join( ',', @ARGV );
print "BANNER pid $$ args=[$args]\n";
my $sel = IO::Select->new( \*STDIN );
my $n   = 0;
my $next_tick = time() + 1;
while ( $n < 60 ) {
    if ( $sel->can_read(0.2) ) {
        my $line = <STDIN>;
        if ( defined $line ) {
            chomp $line;
            print "got [$line] args=[$args]\n" if $line ne '';
        }
    }
    if ( time() >= $next_tick ) {
        $n++;
        print "tick $n args=[$args]\n";
        $next_tick = time() + 1;
    }
}
PERL
    $body =~ s/BANNER/$banner/;
    my $file = File::Spec->catfile( $cli_dir, $name );
    open my $fh, '>', $file or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n$body";
    close $fh;
    chmod 0755, $file;
    return;
}

sub _browser {
    my ( $port, $identity ) = @_;
    my ( $sock, $status ) =
      Local::WebSocketProbe::ws_handshake( $port, host => '127.0.0.1' );
    die "handshake failed: $status" if $status !~ /101/;
    Local::WebSocketProbe::ws_send_text( $sock, $identity ) if $identity;
    return $sock;
}

sub _collect {
    my ( $sock, $seconds ) = @_;
    my @texts = Local::WebSocketProbe::ws_collect_text( $sock, $seconds );
    my @lines;
    for my $text (@texts) {
        my $env = eval { $JSON->decode($text) };
        next if !$env || ref $env ne 'HASH';
        next if !defined $env->{payload} || ref $env->{payload};
        push @lines, $env->{payload};
    }
    return @lines;
}

sub _collect_all {
    my ( $sock, $seconds ) = @_;
    my @texts = Local::WebSocketProbe::ws_collect_text( $sock, $seconds );
    my ( @lines, @other );
    for my $text (@texts) {
        my $env = eval { $JSON->decode($text) };
        if ( $env && ref $env eq 'HASH' && defined $env->{payload}
            && !ref $env->{payload} )
        {
            push @lines, $env->{payload};
        }
        else {
            push @other, $text;
        }
    }
    return ( \@lines, \@other );
}

sub _collect_frames {
    my ( $sock, $seconds ) = @_;
    my ( @lines, @events );
    my $end = time() + $seconds;
    while ( time() < $end ) {
        my ( $opcode, $payload ) =
          Local::WebSocketProbe::ws_recv_frame( $sock, $end - time() );
        last if !defined $opcode;
        if ( $opcode == 8 ) { push @events, 'close'; last; }
        next if $opcode != 1;
        my $env = eval { $JSON->decode($payload) };
        if (    $env
            && ref $env eq 'HASH'
            && defined $env->{payload}
            && !ref $env->{payload} )
        {
            push @lines, $env->{payload};
        }
        else {
            push @events, $payload;
        }
    }
    return ( \@lines, \@events );
}

sub _startup_pid {
    my ( $lines, $banner ) = @_;
    for my $line (@$lines) {
        return $1 + 0 if $line =~ /^\Q$banner\E pid (\d+) /;
    }
    return undef;
}

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
die "the WebSocket module did not load: $@" if !$LOADED;

# ------------------------------------------------------------------
# Server one: a long idle grace, so nothing here can be explained
# by the listener-less reaper. Pins 1, 5, 2.
# ------------------------------------------------------------------
my ( $server1, $port1 ) = do {
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    _write_command( $paths, 'echoargs',  'run' );
    _write_command( $paths, 'otherargs', 'other-run' );
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths        => $paths,
        idle_seconds => 60,
    );
    $server->start;
    ( $server, $port );
};

my $ID_ABC = 'ws:cmd:abc:wsfixture.echoargs';
my $ID_DEF = 'ws:cmd:def:wsfixture.echoargs';

# Pin 1: the replacement cell.
my $b1 = _browser( $port1, $ID_ABC );
my @b1_open = _collect( $b1, 2.5 );
my $pid_a = _startup_pid( \@b1_open, 'run' );
push @FIXTURE_PIDS, $pid_a;
ok( $pid_a && ( grep { /args=\[\]/ } @b1_open ),
    'replacement: browser 1 opens the no-arguments run under the id' );
ok( ( grep { /^tick / } @b1_open ),
    'replacement: browser 1 receives the first run ticks' );

my $b2 = _browser( $port1, "$ID_ABC?something" );
my @b2_open = _collect( $b2, 2.5 );
my $pid_b = _startup_pid( \@b2_open, 'run' );
push @FIXTURE_PIDS, $pid_b;
ok( $pid_b && $pid_b != ( $pid_a || 0 )
      && ( grep { /args=\[something\]/ } @b2_open ),
    'replacement: browser 2 opens the new run with the new arguments' );

my ( $moved_lines, $moved_events ) = _collect_frames( $b1, 2.5 );
my @b1_moved = @$moved_lines;
ok( ( grep { /^run pid $pid_b / } @b1_moved ),
    'replacement: browser 1 is moved and receives the new run startup line' );
ok( ( grep { /^tick .* args=\[something\]/ } @b1_moved ),
    'replacement: browser 1 receives the new run ticks after the move' );
ok( !( grep { /args=\[\]/ } @b1_moved ),
    'replacement: browser 1 receives nothing more from the old run' );
ok( !@$moved_events,
    'replacement: across the switch the moved connection shows no close and no error' );
ok( defined _wait_dead( $pid_a, 5 ),
    'replacement: the old run is terminated at once, not at the grace' );

# Pin 1, the address ruling: the moved browser's held subscription
# resolves to the id's current run, so its input reaches the new
# run.
Local::WebSocketProbe::ws_send_text( $b1, "send $ID_ABC moved-input" );
my @b1_input = _collect( $b1, 2.5 );
ok( ( grep { /^got \[moved-input\] args=\[something\]/ } @b1_input ),
    'replacement: the moved browser input reaches the new run' );

# The carry-over clarification: the moved browser's stream must
# not suddenly die at the replacement - no close, no error, and
# no hang; the new run's output arrives on a stream that never
# broke.
my ( $stream_lines, $stream_other ) = _collect_all( $b1, 1.5 );
ok( !@$stream_other && !( grep { /refused|error/i } @$stream_lines ),
    'replacement: the moved browser stream carries no close and no error' );
ok( ( grep { /^tick / } @$stream_lines ),
    'replacement: the moved browser stream does not hang' );

# Pin 5: last writer wins - a later subscription carrying the older
# arguments replaces back.
my $b3 = _browser( $port1, $ID_ABC );
my @b3_open = _collect( $b3, 2.5 );
my $pid_c = _startup_pid( \@b3_open, 'run' );
push @FIXTURE_PIDS, $pid_c;
ok( $pid_c && $pid_c != ( $pid_b || 0 )
      && ( grep { /args=\[\]/ } @b3_open ),
    'replace-back: the older arguments start a fresh run under the id' );
my @b1_back = _collect( $b1, 1.5 );
ok( ( grep { /^run pid $pid_c / } @b1_back ),
    'replace-back: browser 1 receives the fresh run startup line' );
my @b2_back = _collect( $b2, 1.5 );
ok( ( grep { /^run pid $pid_c / } @b2_back ),
    'replace-back: browser 2 receives the fresh run startup line' );
ok( defined _wait_dead( $pid_b, 5 ),
    'replace-back: the replaced run is terminated at once' );

# Pin 2: the match-joins guard.
my $b4 = _browser( $port1, "$ID_DEF?x" );
my @b4_open = _collect( $b4, 2.5 );
my $pid_d = _startup_pid( \@b4_open, 'run' );
push @FIXTURE_PIDS, $pid_d;
my $b5 = _browser( $port1, "$ID_DEF?x" );
my @b5_open = _collect( $b5, 2.5 );
ok( ( grep { /^tick .* args=\[x\]/ } @b5_open ),
    'match-joins: the matching subscriber receives the standing run ticks' );
ok( !_startup_pid( \@b5_open, 'run' ),
    'match-joins: the matching subscriber gets no new startup line' );
ok( _alive($pid_d),
    'match-joins: the standing run is untouched and alive' );
my @b4_more = _collect( $b4, 1.5 );
ok( ( grep { /^tick .* args=\[x\]/ } @b4_more ),
    'match-joins: the first subscriber stream is undisturbed' );

$server1->stop;

# ------------------------------------------------------------------
# Server two: a short idle grace. Pins 3 and 4.
# ------------------------------------------------------------------
my ( $server2, $port2 ) = do {
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    _write_command( $paths, 'echoargs',  'run' );
    _write_command( $paths, 'otherargs', 'other-run' );
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths        => $paths,
        idle_seconds => 3,
    );
    $server->start;
    ( $server, $port );
};

# Pin 3: the rejoin-inside-grace guard.
my $b6 = _browser( $port2, $ID_ABC );
my @b6_open = _collect( $b6, 2.5 );
my $pid_e = _startup_pid( \@b6_open, 'run' );
push @FIXTURE_PIDS, $pid_e;
Local::WebSocketProbe::ws_send_text( $b6, "unsubscribe $ID_ABC" );
my $b7 = _browser( $port2, $ID_ABC );
my @b7_open = _collect( $b7, 2.5 );
ok( ( grep { /^tick .* args=\[\]/ } @b7_open ),
    'rejoin: the rejoining subscriber receives the standing run ticks' );
ok( !_startup_pid( \@b7_open, 'run' ),
    'rejoin: the rejoin inside the grace starts no new run' );
ok( _alive($pid_e), 'rejoin: the standing run is the same process' );

# Pin 4: the different-command boundary guard.
my $ID_XYZ = 'ws:cmd:xyz:wsfixture.echoargs';
my $b8 = _browser( $port2, $ID_XYZ );
my @b8_open = _collect( $b8, 2.5 );
my $pid_f = _startup_pid( \@b8_open, 'run' );
push @FIXTURE_PIDS, $pid_f;
my $b9 = _browser( $port2, 'ws:cmd:xyz:wsfixture.otherargs' );
my @b9_open = _collect( $b9, 2.5 );
my $pid_g = _startup_pid( \@b9_open, 'other-run' );
push @FIXTURE_PIDS, $pid_g;
ok( $pid_g, 'boundary: the different command starts its own run' );
ok( _alive($pid_f),
    'boundary: the first command run is not terminated' );
my @b8_more = _collect( $b8, 1.5 );
ok( ( grep { /^tick .* args=\[\]/ } @b8_more )
      && !( grep { /other-run/ } @b8_more ),
    'boundary: the first subscriber receives only its own run' );
my @b9_more = _collect( $b9, 1.5 );
ok( !( grep { /^run pid $pid_f / } @b9_more ),
    'boundary: the second subscriber receives nothing of the first run' );

$server2->stop;

# ------------------------------------------------------------------
# Server three: the @ guarantee. Replacement keys on the form as
# subscribed, never on a bare command match, so it cannot reach an
# @-form run - including through the longhand spelling, which is
# the @ form itself. Green today; a wrongly keyed fix fails here.
# ------------------------------------------------------------------
my ( $server3, $port3 ) = do {
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    _write_command( $paths, 'echoargs',  'run' );
    _write_command( $paths, 'otherargs', 'other-run' );
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths        => $paths,
        idle_seconds => 60,
    );
    $server->start;
    ( $server, $port );
};

my $AT = 'ws:cmd@wsfixture.echoargs';
my $a1 = _browser( $port3, $AT );
my @a1_open = _collect( $a1, 2.5 );
my $pid_at_a = _startup_pid( \@a1_open, 'run' );
push @FIXTURE_PIDS, $pid_at_a;
ok( $pid_at_a, 'at-guarantee: the first @ run opens' );
my $a2 = _browser( $port3, "$AT?something" );
my @a2_open = _collect( $a2, 2.5 );
my $pid_at_b = _startup_pid( \@a2_open, 'run' );
push @FIXTURE_PIDS, $pid_at_b;
ok( $pid_at_b && $pid_at_b != ( $pid_at_a || 0 )
      && ( grep { /args=\[something\]/ } @a2_open ),
    'at-guarantee: the second @ subscription opens its own run alongside' );
my @a1_side = _collect( $a1, 1.5 );
ok( ( grep { /^tick .* args=\[\]/ } @a1_side )
      && !_startup_pid( \@a1_side, 'run' ),
    'at-guarantee: the first @ browser keeps its own run, undisturbed' );
ok( _alive($pid_at_a) && _alive($pid_at_b),
    'at-guarantee: both @ runs stand alive side by side' );

# The longhand spelling of the @ form, with different arguments:
# the same side-by-side behaviour, and no reach into the @ runs.
my $a3 = _browser( $port3,
    'ws:cmd:wsfixture.echoargs:wsfixture.echoargs?more' );
my @a3_open = _collect( $a3, 2.5 );
my $pid_at_c = _startup_pid( \@a3_open, 'run' );
push @FIXTURE_PIDS, $pid_at_c;
ok( $pid_at_c && ( grep { /args=\[more\]/ } @a3_open ),
    'at-guarantee: the longhand @ spelling opens its own run alongside' );

# A colon-form replacement of the same command beside the @ runs.
my $c1 = _browser( $port3, $ID_ABC );
my @c1_open = _collect( $c1, 2.5 );
my $pid_colon = _startup_pid( \@c1_open, 'run' );
push @FIXTURE_PIDS, $pid_colon;
ok( $pid_colon, 'at-guarantee: the colon run opens beside the @ runs' );
my $c2 = _browser( $port3, "$ID_ABC?other" );
_collect( $c2, 2.5 );
my @a1_after = _collect( $a1, 2.0 );
ok( ( grep { /^tick .* args=\[\]/ } @a1_after )
      && !_startup_pid( \@a1_after, 'run' ),
    'at-guarantee: the first @ run is untouched by the colon replacement' );
ok( _alive($pid_at_a),
    'at-guarantee: the first @ run pid stands after the colon replacement' );
my @a2_after = _collect( $a2, 1.5 );
ok( ( grep { /^tick .* args=\[something\]/ } @a2_after )
      && _alive($pid_at_b),
    'at-guarantee: the second @ run is untouched and alive' );

$server3->stop;

done_testing();

__END__

=head1 NAME

t/1111-websocket-command-replacement.t - issue 317 pins: re-subscribing a command id with different arguments replaces the run for every subscriber

=head1 PURPOSE

Pins the issue 317 ruling end to end: the name segment of a command subscription is the id, the latest subscription's parameters define the run under it, a differing-arguments subscription terminates the old run at once and moves every subscriber to the new run from its startup line, a moved subscriber's input reaches the new run through the subscription it holds, a matching subscription joins (including the rejoin inside the idle grace), a different command under the same name keeps the separate-identity behaviour, and a later subscription carrying the older arguments replaces back.

=head1 WHY IT EXISTS

Before this ruling the arguments were part of the producer key, so a second subscription with different arguments started a separate concurrent run and the first browser never saw the new output - the behaviour issue 317's investigation demonstrated live and the ruling replaced. These pins hold the replacement shape, the two join guards and the command boundary together, so a fix that overreaches (replacing on a match, or across commands) or underreaches (leaving a subscriber behind, or a moved browser's input pointing at a dead run) fails here. The @ guarantee pins ride in the same file on the issue 319 catch: replacement must key on the form as subscribed, so an @-form run - reached directly or through its longhand spelling - is never replaced, moved or terminated by a colon-form replacement of the same command.

=head1 WHEN TO USE

Run it when the subscription routing, the producer keying, the send verb's held-subscription resolution or the termination path changes. It is part of the websocket suite on the Linux AMD64 leg.

=head1 HOW TO USE

Run it with prove from the repository root: prove -Ilib -Iblib/lib -Iblib/arch t/1111-websocket-command-replacement.t. It builds two fixture homes with a wsfixture skill whose commands print a startup line naming their pid and arguments, tick once a second and echo their input, starts a real server per scenario (a long idle grace where immediacy must be proven, a short one where the grace is the subject), and drives real handshakes and subscriptions. A red run leaves no processes behind: the servers are stopped and the fixture pids are killed on exit.

=head1 WHAT USES IT

The issue 317 fix and its pull request verification; the websocket regression suite around t/1096, t/1103 and t/1110; and the release metadata test t/15, which checks this file's documentation sections like every other test file.

=head1 EXAMPLES

The replacement cell: browser 1 subscribes ws:cmd:abc:wsfixture.echoargs and receives 'run pid 100 args=[]' with ticks; browser 2 subscribes the same id with '?something' and both browsers receive 'run pid 101 args=[something]' from its startup line, pid 100 dies at once against a 60-second grace, and input browser 1 sends through its original subscription is echoed by run 101. The boundary guard: the same name with wsfixture.otherargs starts a separate run and disturbs nothing.

=cut
