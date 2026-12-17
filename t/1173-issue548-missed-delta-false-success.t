use strict;
use warnings;

use Capture::Tiny qw(capture);
use Config       ();
use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Select ();
use JSON::PP   ();
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::Web::App;

# Issue 548 pins: a missed collectors delta, an empty payload
# wipe, and a failing command reporting success. Ryan's rulings,
# 17 Dec 2026: the empty payload arm is in; the closing envelope
# gains structural fields; signal death is POSIX-only.
#
# The protocol pinned here, exactly. A command closing envelope
# always carries both fields, numeric or null, never strings:
# exit_code (the code, or null on signal death) and signal (the
# signal number, or null on a normal exit). The closing texts:
#   exit 0:  Command 'X' finished - stream ended
#            (unchanged word for word)
#   exit N:  Command 'X' failed with exit code N - stream ended
#   signal:  Command 'X' killed by signal N - stream ended
# D2WS.runCommand resolves only an exit_code 0 closing; a
# non-zero code or a signal rejects with kind 'failed', carrying
# exitCode or signal (the other null) and the output collected
# before the closing. 'error' stays the output-could-not-be-read
# closing, 'timeout' stays the client timer. A closing with no
# fields at all is deliberately not pinned here: the server half
# below proves the real server always sends them, and the legacy
# fieldless reading is Ryan's to rule if it is ever wanted.
#
# Missed delta: one shared collectors producer, and a new
# subscription overwrites its last_rows baseline with the
# snapshot sent to the new client alone, so a row that moved
# inside the same tick second is never broadcast to tabs already
# open. The race is staged live, not hoped for: the tick runs
# once per integer second, so each attempt aligns just past a
# boundary, moves the row through the indicator store (the same
# record a run writes), proves tab A holds no frame for the new
# row, and only then subscribes the pre-handshaked tab B, whose
# snapshot must carry the new row. An attempt whose premises do
# not stand (a tick intervened, the window ran out) is discarded
# and retried with the status flipped again, bounded; the
# premises asserted are the attempt that stood. Convergence is
# behaviour only: a delta, a full snapshot, or per-subscription
# state all pass.
#
# Empty payload: a builder throw already warns and sends nothing
# (t/1057). The wipe shape is a builder returning an empty
# payload, which reads as a set change and broadcasts a full
# empty snapshot over tabs holding real rows. No live fixture
# makes the real builder return empty (corruption throws,
# removing collectors is a legitimate set change, and a partial
# payload is that same legitimate shape, so partial is not
# pinned), so the builder is wrapped before the server starts
# with a flag file: flagged, it returns the empty shape the
# product itself returns with no indicator store; unflagged, the
# real builder answers. Everything else is the real server.

plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
plan skip_all => 'the WebSocket module does not load' if !$LOADED;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );

my @jobs = map {
    {
        name      => $_,
        command   => q{perl -e "print 1"},
        cwd       => 'home',
        interval  => 60,
        indicator => { name => $_, icon => 'R', priority => 1 },
    }
} qw(alpha beta);
$config->save_global( { %{ $config->load_global }, collectors => \@jobs } );
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
Developer::Dashboard::Collector->new( paths => $paths )->write_job($_) for @jobs;

# The empty-payload flag, installed before the serving routine
# starts so its interpreter carries the wrapper.
my $empty_flag = File::Spec->catfile( $home, 'issue548-empty-payload' );
my $real_builder = \&Developer::Dashboard::Web::App::_page_status_payload;
{
    no warnings 'redefine';
    *Developer::Dashboard::Web::App::_page_status_payload = sub {
        return { array => [], hash => {}, status => {} } if -e $empty_flag;
        return $real_builder->(@_);
    };
}

# Real commands, one per outcome: extensionless Perl scripts in a
# fixture skill, the t/1097 shape. Each prints its line first, so
# output preservation is judged in every arm.
my $skill_dir = $paths->skill_root('ws548');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
sub write_file {
    my ( $file, $raw ) = @_;
    open my $fh, '>', $file or die "cannot write $file: $!";
    print $fh $raw;
    close $fh;
}
write_file( File::Spec->catfile( $skill_dir, 'SKILL.md' ), "# ws548\n" );
my %body = (
    exit0   => q{print "line exit0\n"; exit 0;},
    exit1   => q{print "line exit1\n"; exit 1;},
    exit255 => q{print "line exit255\n"; exit 255;},
    signal  => q{print "line signal\n"; $SIG{TERM} = 'DEFAULT'; }
      . q{kill 'TERM', $$; select(undef, undef, undef, 5); exit 99;},
);
for my $name ( keys %body ) {
    my $file = File::Spec->catfile( $skill_dir, 'cli', $name );
    write_file( $file, "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n$body{$name}\n" );
    chmod 0755, $file;
}

my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 60 );
my $started = eval { $server->start; 1 };
ok( $started, 'the WebSocket server starts' ) or diag $@;

my $JSON = JSON::PP->new->allow_nonref;

# Frame collection under a HiRes deadline. The probe's own
# collectors read integer time(), which cannot express the
# sub-second windows the race staging needs, so readiness is
# judged here and whole frames are read through the probe.
sub recv_frames {
    my ( $sock, $seconds ) = @_;
    my @frames;
    my $end = Time::HiRes::time() + $seconds;
    my $sel = IO::Select->new($sock);
    while ( Time::HiRes::time() < $end ) {
        last if !$sel->can_read( $end - Time::HiRes::time() );
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 2 );
        last if !defined $opcode || $opcode == 8;
        push @frames, $payload if $opcode == 1;
    }
    return @frames;
}
sub envelopes {
    my (@raw) = @_;
    return grep { $_ && ref $_ eq 'HASH' && defined $_->{identity} }
      map { eval { $JSON->decode($_) } } @raw;
}
sub wait_frames {
    my ( $sock, $seconds, $want ) = @_;
    my @seen;
    my $end = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $end ) {
        push @seen, recv_frames( $sock, 0.25 );
        return @seen if $want->(@seen);
    }
    return @seen;
}

# Whether any frame carries alpha at the given row status, as a
# snapshot row or as a pushed row.
sub carries_alpha {
    my ( $status, @raw ) = @_;
    for my $env ( envelopes(@raw) ) {
        my $p = $env->{payload};
        next if ref $p ne 'HASH';
        return 1
          if $p->{hash} && $p->{hash}{alpha}
          && ( $p->{hash}{alpha}{status} // '' ) eq $status;
        return 1 if ( $p->{prog} // '' ) eq 'alpha' && ( $p->{status} // '' ) eq $status;
    }
    return 0;
}
my %ICON = ( ok => '&#x1F7E2;', error => '&#x1F534;' );
sub flip_alpha {
    my ($status) = @_;
    my $rec = $indicators->get_indicator('alpha');
    $indicators->set_indicator( 'alpha', %{$rec}, status => $status );
    return;
}

SKIP: {
    skip 'server did not start', 20 if !$started;

    my ($a) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $a, 'ws:collectors' );
    my @snap = wait_frames( $a, 8, sub {
        grep { ref $_->{payload} eq 'HASH' && $_->{payload}{hash}
              && $_->{payload}{hash}{alpha} && $_->{payload}{hash}{beta} }
          envelopes(@_);
    } );
    ok( scalar @snap, 'tab A receives the initial snapshot, alpha and beta standing' );

    # A. The missed delta race, staged until its premises stand.
    my ( $staged, $target, $b_snapshot_new, $a_clean );
    my @targets = qw(ok error ok error ok error);
    for my $attempt ( 1 .. 6 ) {
        $target = $targets[ $attempt - 1 ];
        my ($b) = Local::WebSocketProbe::ws_handshake($port);
        # Align just past the next integer boundary: the tick for
        # this second has run (50ms slices), the next is most of a
        # second away.
        my $now = Time::HiRes::time();
        Time::HiRes::sleep( int($now) + 1.15 - $now );
        recv_frames( $a, 0.05 );    # drain anything standing
        flip_alpha($target);
        my $sel = IO::Select->new($a);
        my $a_readable = $sel->can_read(0.08) ? 1 : 0;
        my @pre = $a_readable ? recv_frames( $a, 0.1 ) : ();
        $a_clean = !carries_alpha( $ICON{$target}, @pre );
        my $frac = Time::HiRes::time() - int( Time::HiRes::time() );
        if ( !$a_clean || $frac > 0.75 ) {
            close $b;
            recv_frames( $a, 1.2 );    # let the tick settle A
            next;
        }
        Local::WebSocketProbe::ws_send_text( $b, 'ws:collectors' );
        my @b_frames = wait_frames( $b, 3,
            sub { carries_alpha( $ICON{$target}, @_ ) } );
        $b_snapshot_new = carries_alpha( $ICON{$target}, @b_frames );
        if ( !$b_snapshot_new ) {
            close $b;
            recv_frames( $a, 1.2 );
            next;
        }
        $staged = $b;
        last;
    }
    ok( $staged, 'premise: the race staged inside one tick second' );
    ok( $b_snapshot_new, 'premise: tab B snapshot carries the moved row' );
    ok( $a_clean, 'premise: tab A held no frame for the moved row before B subscribed' );
    my @converged = $staged
      ? wait_frames( $a, 6, sub { carries_alpha( $ICON{$target}, @_ ) } )
      : ();
    ok( carries_alpha( $ICON{$target}, @converged ),
        'tab A converges to the moved row without reload' )
      or diag 'frames A saw: ' . join( ' | ', @converged );
    close $staged if $staged;

    # B. The empty payload arm. Tabs hold real rows; the builder
    # returns empty across several ticks; nothing may wipe them,
    # and recovery must converge on the next real move.
    recv_frames( $a, 0.3 );
    write_file( $empty_flag, "empty\n" );
    my $flagged = Developer::Dashboard::Web::App::_page_status_payload( {}, \my $u, 0 );
    ok( $flagged && ref $flagged->{hash} eq 'HASH' && !keys %{ $flagged->{hash} },
        'premise: the flagged builder returns the empty payload shape' );
    my @empty_window = recv_frames( $a, 2.6 );
    my @wipes = grep {
        ref $_->{payload} eq 'HASH' && $_->{payload}{hash}
          && !$_->{payload}{hash}{alpha}
    } envelopes(@empty_window);
    is( scalar @wipes, 0, 'no empty snapshot wipes a tab holding real rows' )
      or diag 'wipe frames: ' . join( ' | ', @empty_window );
    unlink $empty_flag;
    my $recovery = $target eq 'ok' ? 'error' : 'ok';
    flip_alpha($recovery);
    my @recovered = wait_frames( $a, 6,
        sub { carries_alpha( $ICON{$recovery}, @_ ) } );
    ok( carries_alpha( $ICON{$recovery}, @recovered ),
        'after the empty window, the next real move converges' );
    close $a;

    # C. Exit shapes on the real wire.
    sub run_case {
        my ($name) = @_;
        my $id = "ws:cmd\@ws548.$name";
        my ($c) = Local::WebSocketProbe::ws_handshake($port);
        Local::WebSocketProbe::ws_send_text( $c, $id );
        my @raw;
        my $deadline = Time::HiRes::time() + 20;
        while ( Time::HiRes::time() < $deadline ) {
            push @raw, recv_frames( $c, 0.5 );
            last if grep { ( $_->{kind} // '' ) eq 'closing' } envelopes(@raw);
        }
        close $c;
        my @env = grep { $_->{identity} eq $id } envelopes(@raw);
        my ($closing) = grep { ( $_->{kind} // '' ) eq 'closing' } @env;
        my ($closing_raw) = grep {
            my $e = eval { $JSON->decode($_) };
            $e && ( $e->{kind} // '' ) eq 'closing';
        } @raw;
        return ( \@env, $closing, $closing_raw // '' );
    }
    my @cases = (
        [ 'exit0',   0,   "Command 'ws548.exit0' finished - stream ended" ],
        [ 'exit1',   1,   "Command 'ws548.exit1' failed with exit code 1 - stream ended" ],
        [ 'exit255', 255, "Command 'ws548.exit255' failed with exit code 255 - stream ended" ],
    );
    for my $case (@cases) {
        my ( $name, $code, $text ) = @{$case};
        my ( $env, $closing, $raw ) = run_case($name);
        ok( grep( { ( $_->{kind} // '' ) eq 'output'
                  && ( $_->{payload} // '' ) eq "line $name" } @{$env} ),
            "$name: output before the exit is preserved" );
        is( $closing && $closing->{payload}, $text,
            "$name: the closing text stands exact" );
        ok( $closing
              && exists $closing->{exit_code} && $closing->{exit_code} == $code
              && exists $closing->{signal} && !defined $closing->{signal}
              && $raw =~ /"exit_code"\s*:\s*$code(?![0-9])/,
            "$name: closing carries numeric exit_code $code and null signal" )
          or diag "closing frame: $raw";
    }
    SKIP: {
        skip 'signal death is POSIX-only', 3 if $^O eq 'MSWin32';
        my %sig;
        @sig{ split ' ', $Config::Config{sig_name} } = split ' ', $Config::Config{sig_num};
        my $term = $sig{TERM};
        my ( $env, $closing, $raw ) = run_case('signal');
        ok( grep( { ( $_->{kind} // '' ) eq 'output'
                  && ( $_->{payload} // '' ) eq 'line signal' } @{$env} ),
            'signal: output before the death is preserved' );
        is( $closing && $closing->{payload},
            "Command 'ws548.signal' killed by signal $term - stream ended",
            'signal: the closing text names the signal' );
        ok( $closing
              && exists $closing->{signal} && $closing->{signal} == $term
              && exists $closing->{exit_code} && !defined $closing->{exit_code}
              && $raw =~ /"signal"\s*:\s*$term(?![0-9])/,
            "signal: closing carries numeric signal $term and null exit_code" )
          or diag "closing frame: $raw";
    }
}

# D. The JS half, fake transport, fields alone deciding.
SKIP: {
    skip 'node is not available on this machine', 6 if !command_in_path('node');
    skip 'timeout is not available on this machine', 6 if !command_in_path('timeout');
    my $driver  = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-run-command-exit-driver.js' );
    my $libfile = File::Spec->catfile( $Bin, '..', 'share', 'public', 'js', 'websocket.js' );
    my ( $out, $err ) = capture { system( 'timeout', '60', 'node', $driver, $libfile ) };
    my %obs;
    for my $line ( split /\n/, $out // '' ) {
        next if $line !~ /^OBS (\S+) (\{.*\})$/;
        my $obj = eval { $JSON->decode($2) };
        $obs{$1} = $obj if $obj;
    }
    ok( $obs{done} && $obs{done}{ok}, 'the JS driver ran clean' )
      or diag "stderr: $err";
    my $output = "alpha one\nalpha two";
    my $c = $obs{exit0} || {};
    ok( $c->{settles} == 1 && ( $c->{resolved} // '' ) eq $output && !$c->{rejected},
        'JS: exit_code 0 resolves with the output, closing excluded' );
    $c = $obs{exit3} || {};
    my $r = $c->{rejected} || {};
    ok( $c->{settles} == 1 && !defined $c->{resolved}
          && ( $r->{kind} // '' ) eq 'failed' && ( $r->{exitCode} // -1 ) == 3
          && $r->{hasSignal} && !defined $r->{signal}
          && ( $r->{output} // '' ) eq $output
          && @{ $c->{sent} || [] } == 1,
        'JS: non-zero exit rejects failed with exitCode, null signal, output, no unsubscribe' )
      or diag $JSON->encode($c);
    $c = $obs{signalled} || {};
    $r = $c->{rejected} || {};
    ok( $c->{settles} == 1 && !defined $c->{resolved}
          && ( $r->{kind} // '' ) eq 'failed' && ( $r->{signal} // -1 ) == 9
          && $r->{hasExitCode} && !defined $r->{exitCode}
          && ( $r->{output} // '' ) eq $output,
        'JS: signal death rejects failed with signal, null exitCode, output' )
      or diag $JSON->encode($c);
    $c = $obs{unreadable0} || {};
    $r = $c->{rejected} || {};
    ok( ( $r->{kind} // '' ) eq 'error',
        'JS: output-could-not-be-read stays error even at exit_code 0' );
    $c = $obs{timeout} || {};
    $r = $c->{rejected} || {};
    ok( ( $r->{kind} // '' ) eq 'timeout' && ( $r->{output} // '' ) eq $output,
        'JS: no closing still times out as timeout, output preserved' );
}

$server->stop if $started;

done_testing();

__END__

=head1 NAME

t/1173-issue548-missed-delta-false-success.t - open tabs converge, empty payloads do not wipe, failing commands report failure

=head1 PURPOSE

Pins issue 548 under Ryan's rulings of 17 Dec 2026. A collector
row that moves inside a tick second must reach tabs already open
even when a new tab subscribes before the tick diffs. A status
builder returning an empty payload must not broadcast a wipe
over tabs holding real rows, and the next real move after the
window must converge. A command closing envelope always carries
numeric-or-null exit_code and signal fields, the closing text
names a non-zero code or a signal, exit 0 stands word for word,
and D2WS.runCommand resolves only exit_code 0, rejecting kind
failed with exitCode or signal and the output preserved.

=head1 WHY IT EXISTS

Investigation 537 found both roots on the bridge: the shared
collectors baseline overwritten by any new subscription, leaving
open tabs stale indefinitely, and the command exit status never
read, so exit 1, 255 and signal death all resolved as success.
Text-only or timing-hoped pins would pass vacuously, so the race
asserts its staging premises, the wire pins check field types in
the raw frame, and the JS driver lets the fields alone decide.

=head1 WHEN TO USE

Run when changing the all-collectors producer, its baseline or
payload handling, command collection and closing frames, or
runCommand settlement in the browser library.

=head1 HOW TO USE

Run with prove from the repository root. The file builds its own
fixture home and real server, stages the race live against the
one-second tick, flags the builder empty for a bounded window,
runs real commands per outcome, and drives the browser library
through t/lib/Local/ws-run-command-exit-driver.js when node and
timeout stand on the machine.

=head1 WHAT USES IT

The issue 548 TDD branch; Stefan's implementation is verified
against it, and the second tester's pin attack judges the
staging premises in the header.

=head1 EXAMPLES

A command printing one line and exiting 255 delivers that line,
then a closing frame carrying exit_code 255, signal null, and
the text naming the failed code; runCommand rejects it as
failed with the line on the error's output.

=head1 EXPECTED STATE

At the 548 base the convergence, no-wipe, failure text, field
and JS failed assertions fail; premises, output preservation,
exit 0, error and timeout guards stand green.

=cut
