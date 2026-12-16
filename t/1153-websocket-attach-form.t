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

# Issue 437: the attach form. On reconnect the client must be
# able to re-attach to the standing run under a command id
# without the replay itself replacing that run: the replay
# sends ws:attach:<name>:<command>, a grammar form naming the
# id with no argument claim. Standing, the client joins the
# run under the run's own identity - no new producer, no
# termination, the existing subscribers undisturbed. Nothing
# standing, the attach is refused by name through the typed
# refusal channel, and an attach never creates a run. A
# replacement still travels as its own explicit subscribe and
# replaces in the open under issue 317; the attach is not a
# lock on the id. These pins are the server half; the client
# half rides in t/1134.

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

# A command that lingers after TERM: it records the signal in
# a marker file, keeps ticking for two seconds, then exits.
# The lingering window is what lets a pin stage an attach
# against a run that is already terminating.
sub _write_slowdie_command {
    my ( $paths, $name, $banner, $marker_dir ) = @_;
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my $body      = <<'PERL';
use IO::Select ();
my $args = join( ',', @ARGV );
print "BANNER pid $$ args=[$args]\n";
my $termed = 0;
$SIG{TERM} = sub {
    $termed = time();
    my $marker = File::Spec->catfile( 'MARKERDIR', "termed-$$" );
    if ( open my $mfh, '>', $marker ) { print {$mfh} "termed\n"; close $mfh; }
};
my $sel = IO::Select->new( \*STDIN );
my $n   = 0;
my $next_tick = time() + 1;
while ( $n < 60 ) {
    last if $termed && time() >= $termed + 2;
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
    $body =~ s/MARKERDIR/$marker_dir/;
    my $file = File::Spec->catfile( $cli_dir, $name );
    open my $fh, '>', $file or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\nuse File::Spec ();\n$body";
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

# Every envelope on the socket in the window, decoded -
# payloads and control frames alike, so a refusal can be
# judged on its typed fields, not on payload text alone.
sub _collect_envelopes {
    my ( $sock, $seconds ) = @_;
    my @texts = Local::WebSocketProbe::ws_collect_text( $sock, $seconds );
    my @envelopes;
    for my $text (@texts) {
        my $env = eval { $JSON->decode($text) };
        push @envelopes, $env if $env && ref $env eq 'HASH';
    }
    return @envelopes;
}

sub _refusal_in {
    my (@envelopes) = @_;
    for my $env (@envelopes) {
        return $env if defined $env->{kind} && $env->{kind} eq 'refusal';
    }
    return undef;
}

sub _payloads_in {
    my (@envelopes) = @_;
    return grep {
        defined $_->{payload} && !ref $_->{payload}
          && !( defined $_->{kind} && $_->{kind} eq 'refusal' )
    } @envelopes;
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

sub _start_server {
    my ( $idle, $slowdie_home ) = @_;
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    _write_command( $paths, 'echoargs', 'run' );
    _write_slowdie_command( $paths, 'slowdie', 'slow-run', $home )
      if $slowdie_home;
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths        => $paths,
        idle_seconds => $idle,
    );
    $server->start;
    return ( $server, $port, $home );
}

# ------------------------------------------------------------------
# Server one: a long idle grace. Cells 1, 2, 6 and 7.
# ------------------------------------------------------------------
my ( $server1, $port1 ) = _start_server(60);

my $ID_ABC = 'ws:cmd:abc:wsfixture.echoargs';
my $ID_DEF = 'ws:cmd:def:wsfixture.echoargs';
my $ID_GHI = 'ws:cmd:ghi:wsfixture.echoargs';

# Cell 1: the attach joins the standing run.
my $b1 = _browser( $port1, "$ID_ABC?alpha" );
my @b1_open = _collect( $b1, 2.5 );
my $pid_a = _startup_pid( \@b1_open, 'run' );
push @FIXTURE_PIDS, $pid_a;
ok( $pid_a && ( grep { /args=\[alpha\]/ } @b1_open ),
    'attach-join: the first browser opens the run under the id' );

my $b2 = _browser( $port1, 'ws:attach:abc:wsfixture.echoargs' );
my @b2_env = _collect_envelopes( $b2, 2.5 );
my @b2_lines = map { $_->{payload} } _payloads_in(@b2_env);
ok( ( grep { /^tick .* args=\[alpha\]/ } @b2_lines ),
    'attach-join: the attaching browser receives the standing run ticks' );
ok( !_startup_pid( \@b2_lines, 'run' ),
    'attach-join: the attaching browser gets no new startup line' );
ok( !_refusal_in(@b2_env),
    'attach-join: the attach is not refused while a run stands' );
ok( _alive($pid_a), 'attach-join: the standing run is untouched and alive' );
my @b1_more = _collect( $b1, 1.5 );
ok( ( grep { /^tick .* args=\[alpha\]/ } @b1_more )
      && !_startup_pid( \@b1_more, 'run' ),
    'attach-join: the first browser stream is undisturbed' );

# Cell 2: the replay shape - the run was replaced by another
# actor inside the window, and the attach joins the run that
# stands now, under its current arguments, replacing nothing.
my $b4 = _browser( $port1, "$ID_DEF?one" );
my @b4_open = _collect( $b4, 2.5 );
my $pid_b = _startup_pid( \@b4_open, 'run' );
push @FIXTURE_PIDS, $pid_b;
my $b5 = _browser( $port1, "$ID_DEF?two" );
my @b5_open = _collect( $b5, 2.5 );
my $pid_c = _startup_pid( \@b5_open, 'run' );
push @FIXTURE_PIDS, $pid_c;
ok( $pid_c && $pid_c != ( $pid_b || 0 ),
    'attach-replay: another actor replaced the run inside the window' );
ok( defined _wait_dead( $pid_b, 5 ),
    'attach-replay: the replaced run is terminated at once' );

my $b6 = _browser( $port1, 'ws:attach:def:wsfixture.echoargs' );
my @b6_env = _collect_envelopes( $b6, 2.5 );
my @b6_lines = map { $_->{payload} } _payloads_in(@b6_env);
ok( ( grep { /^tick .* args=\[two\]/ } @b6_lines ),
    'attach-replay: the attach joins the run that stands, under its current arguments' );
ok( !_startup_pid( \@b6_lines, 'run' ),
    'attach-replay: the attach starts no run of its own' );
ok( _alive($pid_c),
    'attach-replay: the standing run survives the attach - the replay replaced nothing' );
my @b4_more = _collect( $b4, 1.5 );
ok( ( grep { /^tick .* args=\[two\]/ } @b4_more ),
    'attach-replay: the moved subscriber stream is undisturbed by the attach' );

# Cell 6: the attach is not a lock - an explicit subscribe
# with different arguments still replaces in the open.
my $b7 = _browser( $port1, "$ID_GHI?one" );
my @b7_open = _collect( $b7, 2.5 );
my $pid_d = _startup_pid( \@b7_open, 'run' );
push @FIXTURE_PIDS, $pid_d;
my $b8 = _browser( $port1, 'ws:attach:ghi:wsfixture.echoargs' );
my @b8_open = _collect( $b8, 2.5 );
ok( ( grep { /^tick .* args=\[one\]/ } @b8_open ),
    'attach-nolock: the attaching browser joins the standing run' );
Local::WebSocketProbe::ws_send_text( $b8, "$ID_GHI?two" );
my @b8_env = _collect_envelopes( $b8, 2.5 );
my @b8_lines = map { $_->{payload} } _payloads_in(@b8_env);
my $pid_e = _startup_pid( \@b8_lines, 'run' );
push @FIXTURE_PIDS, $pid_e;
ok( $pid_e && $pid_e != ( $pid_d || 0 )
      && ( grep { /args=\[two\]/ } @b8_lines ),
    'attach-nolock: the explicit subscribe after the attach replaces in the open' );
ok( defined _wait_dead( $pid_d, 5 ),
    'attach-nolock: the replaced run is terminated at once' );
my @b7_moved = _collect( $b7, 1.5 );
ok( ( grep { /^run pid $pid_e / } @b7_moved ),
    'attach-nolock: the original subscriber is moved to the replacement run' );

# Cell 7: the grammar guards.
my $g1 = _browser( $port1, 'ws:attach:abc:wsfixture.echoargs?x' );
my @g1_env = _collect_envelopes( $g1, 2.0 );
my $g1_refusal = _refusal_in(@g1_env);
ok( $g1_refusal, 'grammar: an attach carrying arguments is refused' );

my $g2 = _browser( $port1, 'ws:attach:abc' );
my @g2_env = _collect_envelopes( $g2, 2.0 );
ok( _refusal_in(@g2_env),
    'grammar: an attach with no command is refused' );

my $g3 = _browser( $port1, 'ws:cmd@d2.ws.status' );
my @g3_open = _collect_envelopes( $g3, 2.5 );
ok( @g3_open, 'grammar: the built-in status subscription answers' );
my $g4 = _browser( $port1, 'ws:attach:abc:d2.ws.status' );
my @g4_env = _collect_envelopes( $g4, 2.0 );
ok( _refusal_in(@g4_env),
    'grammar: an attach naming the status command does not reach the @-keyed run' );
ok( !_payloads_in(@g4_env),
    'grammar: the status attach receives no status payload' );

$server1->stop;

# ------------------------------------------------------------------
# Server two: a short idle grace. Cells 3, 4 and 5.
# ------------------------------------------------------------------
my ( $server2, $port2, $home2 ) = _start_server( 3, 1 );

# Cell 3: nothing standing - the refusal by name, and no run
# is created.
my $n1 = _browser( $port2, 'ws:attach:never:wsfixture.echoargs' );
my @n1_env = _collect_envelopes( $n1, 2.5 );
my $n1_refusal = _refusal_in(@n1_env);
ok( $n1_refusal, 'no-standing: the attach with nothing standing is refused' );
is( $n1_refusal ? $n1_refusal->{refusal_kind} : undef, 'subscription',
    'no-standing: the refusal travels the typed subscription channel' );
ok( $n1_refusal
      && $n1_refusal->{payload} =~ /attach/i
      && $n1_refusal->{payload} =~ /no standing run/i,
    'no-standing: the refusal names the attach and the missing standing run' );
ok( !_startup_pid( [ map { $_->{payload} } _payloads_in(@n1_env) ], 'run' ),
    'no-standing: the attach starts no run' );
my $n2 = _browser( $port2, 'ws:cmd:never:wsfixture.echoargs' );
my @n2_open = _collect( $n2, 2.5 );
my $pid_n = _startup_pid( \@n2_open, 'run' );
push @FIXTURE_PIDS, $pid_n;
ok( $pid_n,
    'no-standing: a later real subscribe starts a fresh run - the attach created nothing and left nothing' );

# Cell 4: the grace boundary, both sides.
my $c1 = _browser( $port2, $ID_ABC );
my @c1_open = _collect( $c1, 2.5 );
my $pid_g = _startup_pid( \@c1_open, 'run' );
push @FIXTURE_PIDS, $pid_g;
Local::WebSocketProbe::ws_send_text( $c1, "unsubscribe $ID_ABC" );
my $c2 = _browser( $port2, 'ws:attach:abc:wsfixture.echoargs' );
my @c2_env = _collect_envelopes( $c2, 2.5 );
my @c2_lines = map { $_->{payload} } _payloads_in(@c2_env);
ok( ( grep { /^tick .* args=\[\]/ } @c2_lines ),
    'grace-join: the attach inside the idle grace receives the standing run ticks' );
ok( !_startup_pid( \@c2_lines, 'run' ),
    'grace-join: the attach inside the grace starts no new run' );
ok( _alive($pid_g),
    'grace-join: the attach revives the same run - its pid stands' );
Local::WebSocketProbe::ws_send_text( $c2, 'unsubscribe ws:cmd:abc:wsfixture.echoargs' );
ok( defined _wait_dead( $pid_g, 25 ),
    'grace-expiry: the run is swept once the grace expires with no subscribers' );
my $c3 = _browser( $port2, 'ws:attach:abc:wsfixture.echoargs' );
my @c3_env = _collect_envelopes( $c3, 2.5 );
my $c3_refusal = _refusal_in(@c3_env);
ok( $c3_refusal
      && $c3_refusal->{payload} =~ /attach/i
      && $c3_refusal->{payload} =~ /no standing run/i,
    'grace-expiry: the attach after the sweep is refused by name' );
ok( !_startup_pid( [ map { $_->{payload} } _payloads_in(@c3_env) ], 'run' ),
    'grace-expiry: the refused attach starts no run' );

# Cell 5: a terminating run is not attachable.
my $ID_SLOW = 'ws:cmd:slow:wsfixture.slowdie';
my $s1 = _browser( $port2, $ID_SLOW );
my @s1_open = _collect( $s1, 2.5 );
my $pid_s = _startup_pid( \@s1_open, 'slow-run' );
push @FIXTURE_PIDS, $pid_s;
ok( $pid_s, 'terminating: the slow-dying run opens' );
Local::WebSocketProbe::ws_send_text( $s1, "unsubscribe $ID_SLOW" );
my $marker = File::Spec->catfile( $home2, "termed-$pid_s" );
my $marker_seen = 0;
for ( 1 .. 200 ) {
    if ( -e $marker ) { $marker_seen = 1; last; }
    select( undef, undef, undef, 0.1 );
}
ok( $marker_seen,
    'terminating: the run is inside its termination window (fixture)' );
my $s2 = _browser( $port2, 'ws:attach:slow:wsfixture.slowdie' );
my @s2_env = _collect_envelopes( $s2, 2.0 );
my $s2_refusal = _refusal_in(@s2_env);
ok( $s2_refusal
      && $s2_refusal->{payload} =~ /attach/i
      && $s2_refusal->{payload} =~ /no standing run/i,
    'terminating: the attach against a terminating run is refused by name' );
ok( !_payloads_in(@s2_env),
    'terminating: the attaching browser receives none of the dying run output' );
ok( defined _wait_dead( $pid_s, 10 ),
    'terminating: the dying run finishes and is not revived by the attach' );

$server2->stop;

done_testing();

__END__

=head1 NAME

t/1153-websocket-attach-form.t - issue 437 pins: the attach form joins the standing run and never replaces or creates

=head1 PURPOSE

Pins the issue 437 ruling on the server side: a reconnecting client re-attaches to the standing run under a command id by sending ws:attach:<name>:<command>; standing, it joins that run under the run's own identity with no new producer and no termination; nothing standing - never run, swept after its grace, or already terminating - the attach is refused by name through the typed refusal channel and creates nothing; and an attach does not lock the id, so a replacement still travels as its own explicit subscribe under issue 317.

=head1 WHY IT EXISTS

Amara's residual mapping of issue 389 showed the one harm the client-side fix could not cover: inside the disconnect window a run can be replaced by another actor, and a replay carrying the client's held spelling then replaces the run that stands - the user loses the run they were watching to an arguments mismatch arising from the replay itself. The attach form is the server-side answer: the replay names the id and claims no arguments, so it can join and can never replace. These pins hold the join, the replay shape, the named refusal, both sides of the grace boundary, the terminating exclusion and the no-lock rule together, in t/1111's staging idiom.

=head1 WHEN TO USE

Run it when the subscription grammar, the routing of command subscriptions, the id-run lookup, the refusal channel or the producer lifecycle changes. It is part of the websocket suite beside t/1111 and t/1134.

=head1 HOW TO USE

Run it with prove from the repository root: prove -Ilib -Iblib/lib -Iblib/arch t/1153-websocket-attach-form.t. It builds fixture homes with a wsfixture skill whose commands print a startup line naming their pid and arguments and tick once a second, starts a real server per scenario (a long idle grace where immediacy must be proven, a short one where the grace is the subject, and a slow-dying fixture command whose termination window is staged through a marker file), and drives real handshakes, subscriptions and attaches. A red run leaves no processes behind: the servers are stopped and the fixture pids are killed on exit.

=head1 WHAT USES IT

The issue 437 fix and its pull request verification; the websocket regression suite around t/1111 and t/1134; and the release metadata test t/15, which checks this file's documentation sections like every other test file.

=head1 EXAMPLES

The join cell: browser 1 subscribes ws:cmd:abc:wsfixture.echoargs?alpha and receives 'run pid 100 args=[alpha]' with ticks; browser 2 sends ws:attach:abc:wsfixture.echoargs and receives the same run's ticks with no startup line, pid 100 alive and browser 1 undisturbed. The refusal cell: an attach for an id that never ran is refused by name through the typed channel, and a later real subscribe to that id starts a fresh run, proving the attach created nothing.

=cut
