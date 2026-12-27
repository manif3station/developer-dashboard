use strict;
use warnings;

use Capture::Tiny qw(capture);
use Config       ();
use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Select ();
use JSON::XS   ();
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::JSON qw(json_encode);
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::SkillDispatcher;
use Developer::Dashboard::SkillManager;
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
# Unreadable precedence, reconciled with that contract: when the
# output file is lost and the command also fails, the standing
# output-could-not-be-read text wins, the envelope still carries
# both fields (the known exit_code, null signal), and
# runCommand still rejects 'error', never 'failed'. The wrapper
# merges stderr into stdout (WebSocket.pm command wrapper), so a
# failing command's stderr lines are stream output and are
# preserved like any other line.
#
# Judging legs, a skip is not a pass: the wire cells judge on
# every leg with threads; signal death judges POSIX legs only
# (exactly 3 skips on Windows, where exit cells red until a
# native exit-code read exists); the JS cells judge wherever
# node stands, bounded by the driver's own watchdog rather than
# a GNU timeout binary (exactly 13 skips without node, named in
# the skip line). A leg that skips a cell has not judged it.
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
# premises asserted are the attempt that stood: alpha was not
# already at the target row in tab A's own last frame, A was
# clean of the moved row before B subscribed and still clean
# when B's snapshot landed, and flip, subscription and snapshot
# all stood inside the one integer tick second. The same
# staging judges a set change with a third tab. Convergence is
# a delta, a full snapshot, or per-subscription state; a fix
# that broadcasts to A at subscription time would need this
# premise revisited, since A would not be clean at the snapshot.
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
# real builder answers. Everything else is the real server. The
# wrapper counts its flagged calls, so no-wipe is judged only
# over ticks proven to have run. The guard must not block real
# deletion: one collector deleted through config, and then all
# collectors deleted, must both converge - all-deleted is red
# at the base, where an empty job list returns the standing
# indicators instead of deleting them.
#
# Subscribe during empty, the hostile read's owed cell at
# 04fe8d6a: the empty guard stood in the tick alone, so a tab
# subscribing inside the empty window was queued the empty
# snapshot unguarded, the baseline rightly unmoved, and when
# the builder recovered with the same rows the tick diffed
# identical rows and broadcast nothing for ever - that tab
# stranded empty, a later row move delivering only that row.
# The cell stages it with rows unchanged end to end: the real
# set proven standing, flagged ticks proven to have run before
# the new tab subscribes, the subscription made while the flag
# stands, then the flag lifted with no row moving. The new tab
# must converge to the full real set on its standing
# subscription, without reload or resubscribe, and the tab
# already open must never be wiped. Convergence is judged on
# the new tab's cumulative picture - a cached real snapshot at
# subscription, a held snapshot owed on recovery, a full
# broadcast, or per-subscription rows all pass; the premises
# therefore never require the new tab to have been sent empty.
#
# Transient revert, the second hostile read's owed cell at
# 3beea6b3: a non-lone new tab is sent a fresh snapshot while
# the shared baseline stays old, and rows carry prog, alias and
# status alone, so a row that moves and moves back inside one
# tick second is byte-identical to the baseline at the tick.
# Alpha flips, a new tab subscribes and holds the flipped row,
# alpha flips back before the tick, the tick diffs identical
# rows and broadcasts nothing for ever - the new tab stranded
# on the flipped row, a fast collector's ordinary shape. The
# cell is behaviour only, and that decides its premises: a fix
# that sends the baseline snapshot to a non-lone new tab never
# shows it the flipped row at all, so no premise may require
# the snapshot to carry the flip. An attempt is accepted on
# timing alone - alpha not already at the target in tab A's own
# picture, A clean of the flipped row before the subscription
# (the tick had not intervened), and flip, subscription,
# snapshot landing and flip-back all inside the one integer
# tick second, the snapshot received before the flip-back is
# made. The snapshot's content is recorded in diag, never
# asserted: at 3beea6b3 it is the fresh flipped row, which is
# why the cell reds there, and under a baseline-snapshot fix
# it is the standing row, which is why it passes. Judgement is
# final truth alone: the new tab's cumulative picture and tab
# A's picture both stand at the reverted row, full set intact,
# without reload. A fix owing a full broadcast when a snapshot
# differed from the baseline, or per-subscription rows, passes
# the same way.
#
# Pin debt closed at bac81a0f, the third hostile read's naming.
# Throw on subscribe: a builder that yields nothing when a tab
# subscribes sends that tab no snapshot, so recovery with the
# rows unchanged must still deliver the whole truth on the
# standing subscription - correct by read at bac81a0f (the owed
# snapshot), unpinned until this cell, t/1057 staging the tick
# throw alone. The wrapper gains a throw flag beside the empty
# one, counted the same way, so ticks and the subscription are
# proven to have met the throw; what the new tab was sent inside
# the window is never judged, so a cached-snapshot shape passes
# too. JS unknown breadth: a string exit_code "0", the unknown
# line with no fields at all, and exit_code 0 under the unknown
# line all reject 'error' with the output kept - disabling only
# that breadth left this file 54/54 green in the hostile read,
# which is why the cases exist.

plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
plan skip_all => 'the WebSocket module does not load' if !$LOADED;

my $makefile_path = File::Spec->catfile( $Bin, File::Spec->updir(), 'Makefile.PL' );
open my $makefile_fh, '<', $makefile_path
  or die "Cannot open Makefile.PL '$makefile_path': $!";
my $makefile_source;
{
    local $/;
    $makefile_source = <$makefile_fh>;
}
close $makefile_fh or die "Cannot close Makefile.PL '$makefile_path': $!";
like( $makefile_source,
    qr/\$\^O\s+eq\s+'MSWin32'\s*\?\s*\([^)]*'Win32::Process'\s*=>\s*0/s,
    'Windows runtime prerequisites declare Win32::Process for handle retention' );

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
my %test_collector_names = map { $_ => 1 } qw(alpha beta);
$config->save_global( { %{ $config->load_global }, collectors => \@jobs } );
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
Developer::Dashboard::Collector->new( paths => $paths )->write_job($_) for @jobs;

# The empty-payload flag, installed before the serving routine
# starts so its interpreter carries the wrapper.
my $empty_flag = File::Spec->catfile( $home, 'issue548-empty-payload' );
my $empty_calls = File::Spec->catfile( $home, 'issue548-empty-calls' );
my $throw_flag = File::Spec->catfile( $home, 'issue548-throw-payload' );
my $throw_calls = File::Spec->catfile( $home, 'issue548-throw-calls' );
my $all_calls = File::Spec->catfile( $home, 'issue548-all-builder-calls' );
my $collector_subscriptions = File::Spec->catfile( $home, 'issue548-collector-subscriptions' );
my $collector_subscription_throw_calls = File::Spec->catfile( $home, 'issue548-subscription-throw-calls' );
my $collector_tick_starts = File::Spec->catfile( $home, 'issue548-collector-tick-starts' );
my $collector_tick_completions = File::Spec->catfile( $home, 'issue548-collector-tick-completions' );
my $collector_tick_failures = File::Spec->catfile( $home, 'issue548-collector-tick-failures' );
my $real_builder = \&Developer::Dashboard::Web::App::_page_status_payload;
my $real_route_subscription = \&Developer::Dashboard::WebSocket::_route_subscription;
my $real_tick_collectors = \&Developer::Dashboard::WebSocket::_tick_collectors;
my $collector_tick_sequence = 0;
{
    no warnings 'redefine';
    *Developer::Dashboard::Web::App::_page_status_payload = sub {
        if ( open my $afh, '>>', $all_calls ) { print $afh "x\n"; close $afh; }
        if ( -e $throw_flag ) {
            if ( open my $cfh, '>>', $throw_calls ) { print $cfh "x\n"; close $cfh; }
            die "issue548 flagged builder throw\n";
        }
        if ( -e $empty_flag ) {
            if ( open my $cfh, '>>', $empty_calls ) { print $cfh "x\n"; close $cfh; }
            return undef;
        }
        return $real_builder->(@_);
    };
    *Developer::Dashboard::WebSocket::_route_subscription = sub {
        my ( $cfg, $state, $client, $raw, @rest ) = @_;
        my $throw_calls_before_route = marker_count($throw_calls);
        my $result = $real_route_subscription->(@_);
        my $throw_calls_after_route = marker_count($throw_calls);
        if ( defined $raw && $raw eq 'ws:collectors'
            && ref( $client->{subs} ) eq 'HASH'
            && $client->{subs}{'ws:collectors'} )
        {
            open my $fh, '>>', $collector_subscriptions
              or die "cannot mark issue548 collectors subscription: $!";
            print {$fh} "x\n";
            close $fh or die "cannot close issue548 subscription marker: $!";
            if ( $throw_calls_after_route > $throw_calls_before_route ) {
                open my $tfh, '>>', $collector_subscription_throw_calls
                  or die "cannot mark issue548 subscription throw call: $!";
                print {$tfh} "x\n";
                close $tfh
                  or die "cannot close issue548 subscription throw marker: $!";
            }
        }
        return $result;
    };
    *Developer::Dashboard::WebSocket::_tick_collectors = sub {
        my ( $cfg, $state, $producer ) = @_;
        my $previous_last_check = $producer->{last_check};
        my $tick_started_at = Time::HiRes::time();
        my ( $result, $tick_error );
        {
            local $@;
            eval {
                $result = $real_tick_collectors->(@_);
                1;
            } or $tick_error = $@ || 'unknown collector tick failure';
        }
        my $tick_ran = defined $producer->{last_check}
          && ( !defined $previous_last_check
            || $producer->{last_check} != $previous_last_check );
        my $tick_id;
        if ($tick_ran) {
            $tick_id = ++$collector_tick_sequence;
            open my $fh, '>>', $collector_tick_starts
              or die "cannot mark issue548 collectors tick start: $!";
            printf {$fh} "%d %.6f\n", $tick_id, $tick_started_at;
            close $fh or die "cannot close issue548 tick start marker: $!";
        }
        if ( defined $tick_error ) {
            if ($tick_ran) {
                open my $fh, '>>', $collector_tick_failures
                  or die "cannot mark issue548 collectors tick failure: $!";
                printf {$fh} "%d %.6f\n", $tick_id, Time::HiRes::time();
                close $fh or die "cannot close issue548 tick failure marker: $!";
            }
            die $tick_error;
        }
        if ($tick_ran) {
            open my $fh, '>>', $collector_tick_completions
              or die "cannot mark issue548 collectors tick completion: $!";
            printf {$fh} "%d %.6f\n", $tick_id, Time::HiRes::time();
            close $fh or die "cannot close issue548 tick completion marker: $!";
        }
        return $result;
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
    stderr7 => q{print "out stderr7\n"; print STDERR "err stderr7\n"; exit 7;},
    unreadable7 => q{print "U548-1\n"; print "U548-2\n"; }
      . q{select(undef, undef, undef, 5); exit 7;},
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

my $JSON = JSON::XS->new->allow_nonref;

# Frame collection under a HiRes deadline. The probe's own
# collectors read integer time(), which cannot express the
# sub-second windows the race staging needs, so readiness is
# judged here and whole frames are read through the probe.
my %socket_ended;
sub recv_frames {
    my ( $sock, $seconds ) = @_;
    my @frames;
    my $end = Time::HiRes::time() + $seconds;
    my $sel = IO::Select->new($sock);
    while ( Time::HiRes::time() < $end ) {
        last if !$sel->can_read( $end - Time::HiRes::time() );
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 2 );
        if ( !defined $opcode || $opcode == 8 ) {
            $socket_ended{ fileno($sock) // '?' } =
              defined $opcode ? 'close opcode 8' : 'readable but no whole frame (EOF or partial)';
            last;
        }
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

sub alpha_status_in {
    my $status;
    for my $env ( envelopes(@_) ) {
        my $p = $env->{payload};
        next if ref $p ne 'HASH';
        $status = $p->{hash}{alpha}{status}
          if $p->{hash} && $p->{hash}{alpha};
        $status = $p->{status} if ( $p->{prog} // '' ) eq 'alpha';
    }
    return $status;
}
sub carries_name {
    my ( $name, @raw ) = @_;
    for my $env ( envelopes(@raw) ) {
        my $p = $env->{payload};
        next if ref $p ne 'HASH';
        return 1 if $p->{hash} && $p->{hash}{$name};
        return 1 if ( $p->{prog} // '' ) eq $name;
    }
    return 0;
}
sub carries_set {
    my ( $names, @raw ) = @_;
    my $want = join ',', sort @{$names};
    for my $env ( envelopes(@raw) ) {
        my $p = $env->{payload};
        next if ref $p ne 'HASH' || ref $p->{hash} ne 'HASH';
        my @observed = grep { $test_collector_names{$_} } keys %{ $p->{hash} };
        return 1 if join( ',', sort @observed ) eq $want;
    }
    return 0;
}
# A tab's cumulative picture from every frame it saw: a snapshot
# replaces the picture whole, a pushed row updates its own
# collector. Convergence is judged on this, so any honest
# delivery shape - snapshot, broadcast or rows - can satisfy it.
sub picture_rows {
    my %rows;
    for my $env ( envelopes(@_) ) {
        my $p = $env->{payload};
        next if ref $p ne 'HASH';
        if ( ref $p->{hash} eq 'HASH' ) {
            %rows = map { $_ => $p->{hash}{$_} }
              grep { $test_collector_names{$_} } keys %{ $p->{hash} };
        }
        elsif ( defined $p->{prog} && $test_collector_names{ $p->{prog} } ) {
            $rows{ $p->{prog} } = $p;
        }
    }
    return \%rows;
}
sub empty_call_count {
    return 0 if !-e $empty_calls;
    open my $fh, '<', $empty_calls or return 0;
    local $/;
    my $text = <$fh>;
    return scalar( () = ( $text // '' ) =~ /x/g );
}
sub marker_count {
    my ($file) = @_;
    return 0 if !-e $file;
    open my $fh, '<', $file or die "cannot read issue548 marker $file: $!";
    local $/;
    my $text = <$fh>;
    close $fh or die "cannot close issue548 marker $file: $!";
    return scalar( () = ( $text // '' ) =~ /x/g );
}
sub collector_subscription_count {
    return marker_count($collector_subscriptions);
}
sub collector_subscription_throw_count {
    return marker_count($collector_subscription_throw_calls);
}
sub event_records {
    my ($file) = @_;
    return () if !-e $file;
    open my $fh, '<', $file or die "cannot read issue548 tick events $file: $!";
    my @times = <$fh>;
    close $fh or die "cannot close issue548 tick events $file: $!";
    chomp @times;
    return map {
        defined $_ && /^(\d+) (\d+(?:\.\d+)?)$/
          ? [ 0 + $1, 0 + $2 ]
          : ()
    } @times;
}
sub collector_tick_starts {
    return event_records($collector_tick_starts);
}
sub collector_tick_completions {
    return event_records($collector_tick_completions);
}
sub collector_tick_failures {
    return event_records($collector_tick_failures);
}
# Return actual collector tick IDs whose start/completion interval intersects
# the transient window, including failed ticks. Inputs are start/end epochs and
# parsed event records; output is a numerically sorted list of tick IDs.
sub collector_tick_ids_overlapping {
    my ( $window_start, $window_end, $starts, $completions, $failures ) = @_;
    my %started_at = map { $_->[0] => $_->[1] } @{$starts};
    my %finished_at = map { $_->[0] => $_->[1] } ( @{$completions}, @{$failures} );
    return sort { $a <=> $b } grep {
        $started_at{$_} <= $window_end
          && ( !exists $finished_at{$_} || $finished_at{$_} >= $window_start )
    } keys %started_at;
}
sub post_revert_tick_completed {
    my ($reverted_at) = @_;
    my %starts = map { $_->[0] => $_->[1] } collector_tick_starts();
    return scalar grep {
        exists $starts{ $_->[0] }
          && $starts{ $_->[0] } > $reverted_at
          && $_->[1] > $reverted_at
    } collector_tick_completions();
}
is_deeply(
    [ collector_tick_ids_overlapping(
        10, 20,
        [ [ 1, 9 ], [ 2, 12 ], [ 3, 8 ], [ 4, 21 ], [ 5, 9 ], [ 6, 9 ] ],
        [ [ 1, 11 ], [ 2, 22 ], [ 3, 9 ], [ 4, 22 ] ],
        [ [ 5, 11 ] ],
    ) ],
    [ 1, 2, 5, 6 ],
    'the transient barrier detects boundary-spanning, failed and in-flight ticks',
);
{
    my @starts = collector_tick_starts();
    my @completions = collector_tick_completions();
    my @failures = collector_tick_failures();
    my $starts_before = scalar @starts;
    my $completions_before = scalar @completions;
    my $failures_before = scalar @failures;
    my $saved_failed_tick = $real_tick_collectors;
    $real_tick_collectors = sub {
        my ( $cfg, $state, $producer ) = @_;
        $producer->{last_check} = time();
        die "issue548 deliberate tick failure\n";
    };
    my $failure = eval {
        Developer::Dashboard::WebSocket::_tick_collectors(
            {}, {}, { last_check => undef }
        );
        1;
    };
    my $failure_text = $@;
    $real_tick_collectors = $saved_failed_tick;
    ok( !$failure && $failure_text =~ /issue548 deliberate tick failure/,
        'a failed real collector tick remains visible to the test harness' );
    my @starts_after_failure = collector_tick_starts();
    is( scalar @starts_after_failure, $starts_before + 1,
        'a failed collector tick records its start' );
    my @completions_after = collector_tick_completions();
    is( scalar @completions_after, $completions_before,
        'a failed collector tick is not marked complete' );
    my @failures_after_failure = collector_tick_failures();
    is( scalar @failures_after_failure, $failures_before + 1,
        'a failed collector tick records its failure for the transient barrier' );

    my @starts_before_boundary = collector_tick_starts();
    my @failures_before_boundary = collector_tick_failures();
    my @completions_before_boundary = collector_tick_completions();
    my $saved_boundary_tick = $real_tick_collectors;
    $real_tick_collectors = sub {
        my ( $cfg, $state, $producer ) = @_;
        $producer->{last_check}++;
        die "issue548 boundary tick failure\n";
    };
    my $boundary_result = eval {
        Developer::Dashboard::WebSocket::_tick_collectors(
            {}, {}, { last_check => time() }
        );
        1;
    };
    my $boundary_text = $@;
    $real_tick_collectors = $saved_boundary_tick;
    ok( !$boundary_result && $boundary_text =~ /issue548 boundary tick failure/,
        'a tick that advances the second marker rethrows its failure' );
    my @starts_after_boundary = collector_tick_starts();
    is( scalar @starts_after_boundary, scalar(@starts_before_boundary) + 1,
        'a tick that advances the second marker records its actual start' );
    my @failures_after_boundary = collector_tick_failures();
    is( scalar @failures_after_boundary, scalar(@failures_before_boundary) + 1,
        'a tick that advances the second marker records its failure' );
    my @completions_after_boundary = collector_tick_completions();
    is( scalar @completions_after_boundary, scalar(@completions_before_boundary),
        'a failed boundary tick is not marked complete' );
}
sub all_call_count {
    return 0 if !-e $all_calls;
    open my $fh, '<', $all_calls or return 0;
    local $/;
    my $text = <$fh>;
    return scalar( () = ( $text // '' ) =~ /x/g );
}
sub throw_call_count {
    return 0 if !-e $throw_calls;
    open my $fh, '<', $throw_calls or return 0;
    local $/;
    my $text = <$fh>;
    return scalar( () = ( $text // '' ) =~ /x/g );
}
my %job_by = map { $_->{name} => $_ } @jobs;
sub save_collectors {
    my (@names) = @_;
    for my $name (@names) {
        $test_collector_names{$name} = 1;
        $job_by{$name} ||= {
            name => $name, command => q{perl -e "print 1"}, cwd => 'home',
            interval => 60, indicator => { name => $name, icon => 'R', priority => 1 },
        };
    }
    $config->save_global(
        { %{ $config->load_global }, collectors => [ @job_by{@names} ] } );
    return;
}
sub align_tick {

    # Bounded: a sleep that overshoots past the wanted edge
    # by more than a tenth is not an alignment - the arm's
    # measured budget would already be spent - so wait for
    # the next tick second instead of staging doomed.
    my $want = $_[0] // 1.15;
    for ( 1 .. 10 ) {
        my $now = Time::HiRes::time();
        Time::HiRes::sleep( int($now) + $want - $now );
        my $frac = Time::HiRes::time() - int( Time::HiRes::time() );
        return if $frac <= ( $want - 1 ) + 0.10;
    }
    return;
}

SKIP: {
    skip 'server did not start', 48 if !$started;

    my ($a) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $a, 'ws:collectors' );
    my @snap = wait_frames( $a, 8, sub {
        grep { ref $_->{payload} eq 'HASH' && $_->{payload}{hash}
              && $_->{payload}{hash}{alpha} && $_->{payload}{hash}{beta} }
          envelopes(@_);
    } );
    ok( scalar @snap, 'tab A receives the initial snapshot, alpha and beta standing' );

    # A. The missed delta race, staged until its premises stand.
    my ( $staged, $target, $b_snapshot_new, $a_clean, $not_target,
        $clean_at_snapshot, $same_second );
    my $a_alpha = alpha_status_in(@snap);
    my @race_attempt_log;
    for my $attempt ( 1 .. 12 ) {
        my ($b) = Local::WebSocketProbe::ws_handshake($port);
        align_tick(1.04);
        my @drained = recv_frames( $a, 0.02 );
        $a_alpha = alpha_status_in(@drained) // $a_alpha;
        $target = ( $a_alpha // '' ) eq $ICON{ok} ? 'error' : 'ok';
        $not_target = defined $a_alpha && $a_alpha ne $ICON{$target};
        my $flip_at = Time::HiRes::time();
        flip_alpha($target);
        my @pre = recv_frames( $a, 0.02 );
        $a_alpha = alpha_status_in(@pre) // $a_alpha;
        $a_clean = !carries_alpha( $ICON{$target}, @pre );
        my $frac = Time::HiRes::time() - int( Time::HiRes::time() );
        if ( !$not_target || !$a_clean || $frac > 0.70
            || int( Time::HiRes::time() ) != int($flip_at) )
        {
            close $b;
            $a_alpha = alpha_status_in( @pre, recv_frames( $a, 1.2 ) ) // $a_alpha;
            next;
        }
        my $subscribed_at = Time::HiRes::time();
        Local::WebSocketProbe::ws_send_text( $b, 'ws:collectors' );
        my @b_frames = wait_frames( $b, 3,
            sub { carries_alpha( $ICON{$target}, @_ ) } );
        my $snapshot_at = Time::HiRes::time();
        $b_snapshot_new = carries_alpha( $ICON{$target}, @b_frames );
        my @a_after = recv_frames( $a, 0.03 );
        $a_alpha = alpha_status_in(@a_after) // $a_alpha;
        $clean_at_snapshot = !carries_alpha( $ICON{$target}, @a_after );
        $same_second = int($flip_at) == int($subscribed_at)
          && int($flip_at) == int($snapshot_at)
          && int($flip_at) == int( Time::HiRes::time() );
        push @race_attempt_log,
          sprintf 'attempt %d flip %.3f sub %.3f snap %.3f clean %d new %d',
          $attempt, $flip_at - int($flip_at),
          $subscribed_at - int($flip_at), $snapshot_at - int($flip_at),
          $clean_at_snapshot ? 1 : 0, $b_snapshot_new ? 1 : 0;
        if ( !$b_snapshot_new || !$clean_at_snapshot || !$same_second ) {
            close $b;
            $a_alpha = alpha_status_in( @a_after, recv_frames( $a, 1.2 ) ) // $a_alpha;
            next;
        }
        $staged = $b;
        last;
    }
    ok( $staged, 'premise: the race staged inside one tick second' )
      or diag join( ' | ', @race_attempt_log );
    ok( $not_target, 'premise: alpha was not already at the target row in tab A' );
    ok( $b_snapshot_new, 'premise: tab B snapshot carries the moved row' );
    ok( $a_clean, 'premise: tab A held no frame for the moved row before B subscribed' );
    ok( $clean_at_snapshot && $same_second,
        'premise: tab A still clean when B snapshot landed, flip and snapshot in one tick second' );
    # Diagnostic for proof 1339 (Windows, zero frames in 6s):
    # builder-call delta separates a stalled or empty-guarded
    # tick from a broadcast A never got, the ended mark names a
    # dropped client, and B frames over the same wait say
    # whether anything was broadcast at all. Judgement and the
    # 6 second patience are unchanged; only the diag grows.
    my $builder_before = all_call_count();
    my @converged = $staged
      ? wait_frames( $a, 6, sub { carries_alpha( $ICON{$target}, @_ ) } )
      : ();
    my $builder_delta = all_call_count() - $builder_before;
    ok( carries_alpha( $ICON{$target}, @converged ),
        'tab A converges to the moved row without reload' )
      or diag join( ' | ',
        'frames A saw: ' . join( ' | ', @converged ),
        "builder calls over wait: $builder_delta",
        'A socket: ' . ( $socket_ended{ fileno($a) // '?' } // 'silence, still open as far as read' ),
        'attempts: ' . join( ' | ', @race_attempt_log ),
        'frames B queued over wait: '
          . join( ' | ', $staged ? recv_frames( $staged, 0.5 ) : () ) );
    close $staged if $staged;

    # B. The unavailable-payload arm. Tabs hold real rows; the
    # builder is unavailable across several ticks; nothing may wipe them,
    # and recovery must converge on the next real move.
    recv_frames( $a, 0.3 );
    write_file( $empty_flag, "empty\n" );
    my $flagged = Developer::Dashboard::Web::App::_page_status_payload( {}, \my $u, 0 );
    ok( !defined $flagged,
        'premise: the flagged builder reports its payload unavailable' );
    my $calls_before = -e $empty_calls ? scalar( () = do {
        open my $fh, '<', $empty_calls; local $/; my $t = <$fh>; $t // '' } =~ /x/g ) : 0;
    my @empty_window = recv_frames( $a, 2.6 );
    my $calls_after = scalar( () = do {
        open my $fh, '<', $empty_calls; local $/; my $t = <$fh>; $t // '' } =~ /x/g );
    ok( $calls_after - $calls_before >= 2,
        'premise: collectors ticks ran while the builder was flagged empty' )
      or diag "flagged builder calls in window: " . ( $calls_after - $calls_before );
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

    # B1. Subscribe during empty, rows unchanged end to end.
    # Tab A holds the real set; the builder is flagged empty
    # across proven ticks; a new tab subscribes inside that
    # window; the flag lifts with no row moving. The new tab
    # must still converge to the full real set - at 04fe8d6a it
    # was queued the empty snapshot and the recovered tick,
    # diffing identical rows, sent it nothing for ever.
    recv_frames( $a, 0.3 );
    my ($control) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $control, 'ws:collectors' );
    my @control_frames = wait_frames( $control, 6,
        sub { carries_set( [qw(alpha beta)], @_ ) } );
    close $control;
    ok( carries_set( [qw(alpha beta)], @control_frames )
          && ( alpha_status_in(@control_frames) // '' ) eq $ICON{$recovery}
          && carries_alpha( $ICON{$recovery}, @recovered ),
        'premise: the real alpha and beta set stands, tab A holding it' );
    my ($late) = Local::WebSocketProbe::ws_handshake($port);
    recv_frames( $a, 0.2 );
    write_file( $empty_flag, "empty\n" );
    my $late_calls_before = empty_call_count();
    my @a_late_window = recv_frames( $a, 2.6 );
    my $late_calls_ticks = empty_call_count();
    ok( $late_calls_ticks - $late_calls_before >= 2,
        'premise: collectors ticks ran flagged empty before the new tab subscribed' )
      or diag 'flagged builder calls in window: '
      . ( $late_calls_ticks - $late_calls_before );
    my $flag_at_subscribe = -e $empty_flag;
    my $subscriptions_before = collector_subscription_count();
    Local::WebSocketProbe::ws_send_text( $late, 'ws:collectors' );
    my $subscription_deadline = Time::HiRes::time() + 1.4;
    while ( collector_subscription_count() <= $subscriptions_before
        && Time::HiRes::time() < $subscription_deadline )
    {
        Time::HiRes::sleep(0.01);
    }
    my @late_window = recv_frames( $late, 1.4 );
    push @a_late_window, recv_frames( $a, 0.2 );
    ok( $flag_at_subscribe && -e $empty_flag
          && collector_subscription_count() > $subscriptions_before,
        'premise: the server handled the new subscription while the builder stood flagged empty' );
    unlink $empty_flag;
    my $late_converged = sub {
        my $rows = picture_rows( @late_window, @_ );
        return join( ',', sort keys %{$rows} ) eq 'alpha,beta'
          && ( $rows->{alpha}{status} // '' ) eq $ICON{$recovery}
          && defined $rows->{beta}{status};
    };
    my @late_after = $late_converged->()
      ? ()
      : wait_frames( $late, 6, $late_converged );
    ok( $late_converged->(@late_after),
        'a tab subscribing during the empty window converges to the full real set, rows unchanged' )
      or diag 'frames the late tab saw: '
      . join( ' | ', @late_window, @late_after );
    push @a_late_window, recv_frames( $a, 0.3 );
    my @late_wipes = grep {
        ref $_->{payload} eq 'HASH' && $_->{payload}{hash}
          && !$_->{payload}{hash}{alpha}
    } envelopes(@a_late_window);
    is( scalar @late_wipes, 0,
        'tab A is never wiped across the subscribe-during-empty window' )
      or diag 'wipe frames: ' . join( ' | ', @a_late_window );
    close $late;

    # B1a. The transient revert inside one tick second. Alpha
    # stands at $recovery on the baseline; it flips, a new tab
    # subscribes and its snapshot lands, alpha flips back, all
    # before the tick diffs. Acceptance is timing alone, never
    # snapshot content (see the header): a baseline-snapshot
    # fix never shows the new tab the flipped row.
    my $flip_target = $recovery eq 'ok' ? 'error' : 'ok';
    my $a_standing  = $ICON{$recovery};
    my ( $revert_tab, @revert_snapshot, $revert_timing,
        $revert_not_target, $revert_a_clean, @a_revert_window );
    my @revert_attempt_log;
    for my $attempt ( 1 .. 12 ) {
        my ($r) = Local::WebSocketProbe::ws_handshake($port);
        align_tick(1.04);
        my @drained = recv_frames( $a, 0.02 );
        $a_standing = alpha_status_in(@drained) // $a_standing;
        $revert_not_target = $a_standing eq $ICON{$recovery}
          && $a_standing ne $ICON{$flip_target};
        my $flip_at = Time::HiRes::time();
        flip_alpha($flip_target);
        my @pre = recv_frames( $a, 0.02 );
        $revert_a_clean = !carries_alpha( $ICON{$flip_target}, @pre );
        if ( !$revert_not_target || !$revert_a_clean
            || Time::HiRes::time() - int( Time::HiRes::time() ) > 0.60
            || int( Time::HiRes::time() ) != int($flip_at) )
        {
            flip_alpha($recovery);
            close $r; recv_frames( $a, 1.2 ); next;
        }
        my $subscribed_at = Time::HiRes::time();
        Local::WebSocketProbe::ws_send_text( $r, 'ws:collectors' );
        my @snapshot = wait_frames( $r, 3, sub {
            grep { ref $_->{payload} eq 'HASH'
                  && ref $_->{payload}{hash} eq 'HASH' } envelopes(@_);
        } );
        my $snapshot_at = Time::HiRes::time();
        flip_alpha($recovery);
        my $reverted_at = Time::HiRes::time();
        my $post_revert_deadline = Time::HiRes::time() + 1.4;
        while ( !post_revert_tick_completed($reverted_at) ) {
            my @failed_ticks = grep { $_->[1] > $flip_at }
              collector_tick_failures();
            die sprintf "issue548 collector tick %d failed during transient check\n",
              $failed_ticks[0]->[0]
              if @failed_ticks;
            last if Time::HiRes::time() >= $post_revert_deadline;
            Time::HiRes::sleep(0.01);
        }
        my @ticks_overlapping_transient = collector_tick_ids_overlapping(
            $flip_at, $reverted_at,
            [ collector_tick_starts() ],
            [ collector_tick_completions() ],
            [ collector_tick_failures() ],
        );
        my $post_revert_tick = post_revert_tick_completed($reverted_at);
        $revert_timing = scalar(@snapshot)
          && int($flip_at) == int($subscribed_at)
          && int($flip_at) == int($snapshot_at)
          && int($flip_at) == int($reverted_at)
          && $snapshot_at <= $reverted_at
          && !@ticks_overlapping_transient
          && $post_revert_tick;
        push @revert_attempt_log,
          sprintf 'attempt %d flip %.3f sub %.3f snap %.3f (%d frames) revert %.3f overlapping-ticks [%s] post-revert %d',
          $attempt, $flip_at - int($flip_at),
          $subscribed_at - int($flip_at), $snapshot_at - int($flip_at),
          scalar(@snapshot), $reverted_at - int($flip_at),
          join( ',', @ticks_overlapping_transient ),
          $post_revert_tick;
        if ( !$revert_timing ) {
            close $r;
            $a_standing = alpha_status_in( recv_frames( $a, 1.2 ) ) // $a_standing;
            next;
        }
        $revert_tab       = $r;
        @revert_snapshot  = @snapshot;
        @a_revert_window  = @pre;
        last;
    }
    ok( $revert_tab && $revert_timing,
        'premise: flip, subscription, snapshot and revert finish without an overlapping tick, then a post-revert tick completes' )
      or diag join( ' | ', @revert_attempt_log );
    ok( $revert_not_target,
        'premise: alpha was not already at the flipped row in tab A' );
    ok( $revert_a_clean,
        'premise: tab A clean of the flipped row before the new tab subscribed' );
    my $revert_converged = sub {
        my $rows = picture_rows( @revert_snapshot, @_ );
        return join( ',', sort keys %{$rows} ) eq 'alpha,beta'
          && ( $rows->{alpha}{status} // '' ) eq $ICON{$recovery}
          && defined $rows->{beta}{status};
    };
    my @revert_after = !$revert_tab || $revert_converged->()
      ? ()
      : wait_frames( $revert_tab, 6, $revert_converged );
    ok( $revert_tab && $revert_converged->(@revert_after),
        'a tab subscribing on a transient row converges when it reverts inside the tick second' )
      or diag 'snapshot the new tab was sent: '
      . join( ' | ', @revert_snapshot )
      . ' ; frames after the revert: ' . join( ' | ', @revert_after );
    push @a_revert_window, recv_frames( $a, 0.4 ) if $revert_tab;
    $a_standing = alpha_status_in(@a_revert_window) // $a_standing;
    is( $a_standing, $ICON{$recovery},
        'tab A picture stands at the reverted row' );
    close $revert_tab if $revert_tab;

    # B1b. Throw on subscribe, rows unchanged end to end. Tab A
    # holds the real set; the builder throws across proven
    # ticks; a new tab subscribes inside that window and is sent
    # no snapshot by the standing code; the flag lifts with no
    # row moving. Recovery must still deliver the whole truth
    # on the standing subscription.
    recv_frames( $a, 0.3 );
    my ($thrown_tab) = Local::WebSocketProbe::ws_handshake($port);
    write_file( $throw_flag, "throw\n" );
    my $throw_direct = !eval {
        Developer::Dashboard::Web::App::_page_status_payload( {}, \my $tu, 0 ); 1 };
    ok( $throw_direct && $@ =~ /issue548 flagged builder throw/,
        'premise: the flagged builder throws' );
    my $throw_calls_before = throw_call_count();
    my @a_throw_window = recv_frames( $a, 2.6 );
    my $throw_calls_ticks = throw_call_count();
    ok( $throw_calls_ticks - $throw_calls_before >= 2,
        'premise: collectors ticks met the throw before the new tab subscribed' )
      or diag 'throwing builder calls in window: '
      . ( $throw_calls_ticks - $throw_calls_before );
    align_tick(1.04);
    my $throw_calls_aligned = throw_call_count();
    my $throw_at_subscribe  = -e $throw_flag;
    my $throw_subscriptions_before = collector_subscription_count();
    my $throw_route_calls_before = collector_subscription_throw_count();
    Local::WebSocketProbe::ws_send_text( $thrown_tab, 'ws:collectors' );

    # Wait for the subscription-specific marker, written after
    # the route records this client's collector subscription.
    # A builder call by itself could be an unrelated later tick.
    my $poll_until      = int( Time::HiRes::time() ) + 0.90;
    while ( collector_subscription_count() <= $throw_subscriptions_before
        && Time::HiRes::time() < $poll_until )
    {
        Time::HiRes::sleep(0.01);
    }
    my $throw_subscription_seen
      = collector_subscription_count() > $throw_subscriptions_before;
    my $subscribe_threw = collector_subscription_throw_count() > $throw_route_calls_before;
    my @thrown_window = recv_frames( $thrown_tab, 1.4 );
    push @a_throw_window, recv_frames( $a, 0.2 );
    ok( $throw_subscription_seen,
        'premise: the new collector subscription reached its route' );
    ok( $throw_at_subscribe && -e $throw_flag && $subscribe_threw,
        'premise: the route itself called the throwing builder while the flag stood' )
      or diag sprintf 'route calls %d, marker calls %d, aligned calls %d, total calls %d',
      collector_subscription_throw_count() - $throw_route_calls_before,
      collector_subscription_throw_count(), $throw_calls_aligned, throw_call_count();
    unlink $throw_flag;
    my $thrown_converged = sub {
        my $rows = picture_rows( @thrown_window, @_ );
        return join( ',', sort keys %{$rows} ) eq 'alpha,beta'
          && ( $rows->{alpha}{status} // '' ) eq $ICON{$recovery}
          && defined $rows->{beta}{status};
    };
    my @thrown_after = $thrown_converged->()
      ? ()
      : wait_frames( $thrown_tab, 6, $thrown_converged );
    ok( $thrown_converged->(@thrown_after),
        'a tab subscribing while the builder throws converges to the full real set, rows unchanged' )
      or diag 'frames the new tab saw: '
      . join( ' | ', @thrown_window, @thrown_after );
    push @a_throw_window, recv_frames( $a, 0.3 );
    my @throw_wipes = grep {
        ref $_->{payload} eq 'HASH' && $_->{payload}{hash}
          && !$_->{payload}{hash}{alpha}
    } envelopes(@a_throw_window);
    is( scalar @throw_wipes, 0,
        'tab A is never wiped across the throw-on-subscribe window' )
      or diag 'wipe frames: ' . join( ' | ', @a_throw_window );
    close $thrown_tab;

    # B2. A set change with a third tab inside the tick window,
    # then legitimate deletion: the empty guard must not block
    # a collector deleted, or all collectors deleted.
    my @standing = qw(alpha beta);
    my ( $set_staged, $added, $c_snapshot, $set_clean );
    my @set_attempt_log;
    for my $name (qw(gamma delta epsilon zeta eta theta iota kappa)) {
        $added = $name;
        my ($c) = Local::WebSocketProbe::ws_handshake($port);
        align_tick(1.04);
        recv_frames( $a, 0.02 );
        my $changed_at = Time::HiRes::time();
        save_collectors( @standing, $name );
        my @pre = recv_frames( $a, 0.02 );
        my $clean_before = !carries_name( $name, @pre );
        if ( !$clean_before
            || Time::HiRes::time() - int( Time::HiRes::time() ) > 0.70
            || int( Time::HiRes::time() ) != int($changed_at) )
        {
            push @standing, $name; close $c; recv_frames( $a, 1.2 ); next;
        }
        my $subscribed_at = Time::HiRes::time();
        Local::WebSocketProbe::ws_send_text( $c, 'ws:collectors' );
        my @c_frames = wait_frames( $c, 3,
            sub { carries_set( [ @standing, $name ], @_ ) } );
        my $snapshot_at = Time::HiRes::time();
        $c_snapshot = carries_set( [ @standing, $name ], @c_frames );
        my @a_after = recv_frames( $a, 0.03 );
        $set_clean = !carries_name( $name, @a_after )
          && int($changed_at) == int($subscribed_at)
          && int($changed_at) == int($snapshot_at)
          && int($changed_at) == int( Time::HiRes::time() );
        push @set_attempt_log,
          sprintf '%s change %.3f sub %.3f snap %.3f clean %d carried %d',
          $name, $changed_at - int($changed_at),
          $subscribed_at - int($changed_at), $snapshot_at - int($changed_at),
          $set_clean ? 1 : 0, $c_snapshot ? 1 : 0;
        push @standing, $name;
        if ( !$c_snapshot || !$set_clean ) {
            close $c; recv_frames( $a, 1.2 ); next;
        }
        $set_staged = $c;
        last;
    }
    ok( $set_staged && $c_snapshot,
        'premise: third tab snapshot carries the new set inside the tick second' )
      or diag join( ' | ', @set_attempt_log );
    ok( $set_clean,
        'premise: tab A clean of the added collector when that snapshot landed' );
    my @set_converged = $set_staged
      ? wait_frames( $a, 6, sub { carries_set( \@standing, @_ ) } ) : ();
    ok( carries_set( \@standing, @set_converged ),
        'tab A converges to the new collector set without reload' );
    close $set_staged if $set_staged;

    my @shrunk = grep { $_ ne 'beta' } @standing;
    save_collectors(@shrunk);
    my @deleted = wait_frames( $a, 8, sub { carries_set( \@shrunk, @_ ) } );
    ok( carries_set( \@shrunk, @deleted ),
        'guard: one collector deleted through config, tab A converges to the shrunk set' );
    save_collectors();
    my @all_gone = wait_frames( $a, 8, sub { carries_set( [], @_ ) } );
    ok( carries_set( [], @all_gone ),
        'all collectors deleted through config, tab A converges to truly empty' )
      or diag 'frames A saw: ' . join( ' | ', @all_gone );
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
        skip 'signal death is POSIX-only, NOT judged on Windows', 3 if $^O eq 'MSWin32';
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
    # Stderr is merged into the stream by the wrapper, so a
    # failing command keeps both lines with its failure closing.
    {
        my ( $env, $closing, $raw ) = run_case('stderr7');
        my @lines = map { $_->{payload} }
          grep { ( $_->{kind} // '' ) eq 'output' } @{$env};
        ok( ( grep { $_ eq 'out stderr7' } @lines )
              && ( grep { $_ eq 'err stderr7' } @lines ),
            'stderr7: stdout and stderr lines both preserved' );
        ok( $closing
              && $closing->{payload} eq "Command 'ws548.stderr7' failed with exit code 7 - stream ended"
              && ( $closing->{exit_code} // -1 ) == 7
              && exists $closing->{signal} && !defined $closing->{signal},
            'stderr7: failure closing names exit code 7 in text and fields' )
          or diag "closing frame: $raw";
    }
    # Unreadable precedence, live: the t/1097 staging, the output
    # file unlinked after reading began, on a command that then
    # exits 7. Error text wins; known fields still ride.
    {
        my $id = 'ws:cmd@ws548.unreadable7';
        my %before = map { $_ => 1 }
          glob( File::Spec->catfile( File::Spec->tmpdir, '*.wslog' ) );
        my ($c) = Local::WebSocketProbe::ws_handshake($port);
        Local::WebSocketProbe::ws_send_text( $c, $id );
        my @raw = wait_frames( $c, 8, sub {
            grep { ( $_->{payload} // '' ) eq 'U548-2' } envelopes(@_) } );
        my ($file) = grep {
            !$before{$_} && -f $_ && do {
                open my $fh, '<', $_; local $/; my $t = <$fh>;
                defined $t && $t =~ /U548-1/ }
        } glob( File::Spec->catfile( File::Spec->tmpdir, '*.wslog' ) );
        ok( $file, 'premise: unreadable7 output file found by its own lines' );
        unlink $file if $file;
        my $deadline = Time::HiRes::time() + 20;
        while ( Time::HiRes::time() < $deadline ) {
            push @raw, recv_frames( $c, 0.5 );
            last if grep { ( $_->{kind} // '' ) eq 'closing' } envelopes(@raw);
        }
        close $c;
        my ($closing) = grep { ( $_->{kind} // '' ) eq 'closing' }
          grep { $_->{identity} eq $id } envelopes(@raw);
        is( $closing && $closing->{payload},
            "Command 'ws548.unreadable7' finished - output could not be read, stream ended",
            'unreadable7: output-could-not-be-read text takes precedence over failure' );
        ok( $closing && ( $closing->{exit_code} // -1 ) == 7
              && exists $closing->{signal} && !defined $closing->{signal},
            'unreadable7: closing still carries known exit_code 7 and null signal' )
          or diag 'closing: ' . ( $closing ? $JSON->encode($closing) : 'none' );
    }
}

# D. The JS half, fake transport, fields alone deciding.
SKIP: {
    skip 'node is not available on this leg: JS cells NOT judged here', 16 if !command_in_path('node');
    my $driver  = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-run-command-exit-driver.js' );
    my $libfile = File::Spec->catfile( $Bin, '..', 'share', 'public', 'js', 'websocket.js' );
    my ( $out, $err ) = capture { system( 'node', $driver, $libfile ) };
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
    $c = $obs{unreadable1} || {};
    $r = $c->{rejected} || {};
    ok( ( $r->{kind} // '' ) eq 'error',
        'JS: unreadable text with exit_code 1 still rejects error, precedence held' );
    $c = $obs{unknownFields} || {};
    $r = $c->{rejected} || {};
    ok( $c->{settles} == 1 && !defined $c->{resolved}
          && ( $r->{kind} // '' ) eq 'error'
          && ( $r->{output} // '' ) eq $output
          && !$r->{hasExitCode} && !$r->{hasSignal},
        'JS: both fields present and null rejects error under the success text, output kept, no code invented' )
      or diag $JSON->encode($c);
    $c = $obs{unknownWire} || {};
    $r = $c->{rejected} || {};
    ok( ( $r->{kind} // '' ) eq 'error'
          && ( $r->{message} // '' ) =~ /exit status could not be read/,
        'JS: the real unknown-status closing rejects error naming the unread status' )
      or diag $JSON->encode($c);
    $c = $obs{fieldless} || {};
    ok( $c->{settles} == 1 && ( $c->{resolved} // '' ) eq $output && !$c->{rejected},
        'JS: a fieldless legacy closing still resolves as before' )
      or diag $JSON->encode($c);
    $c = $obs{stringCode0} || {};
    $r = $c->{rejected} || {};
    ok( $c->{settles} == 1 && !defined $c->{resolved}
          && ( $r->{kind} // '' ) eq 'error'
          && ( $r->{output} // '' ) eq $output,
        'JS: a string exit_code "0" is malformed and rejects error, output kept' )
      or diag $JSON->encode($c);
    $c = $obs{unknownFieldless} || {};
    $r = $c->{rejected} || {};
    ok( $c->{settles} == 1 && !defined $c->{resolved}
          && ( $r->{kind} // '' ) eq 'error'
          && ( $r->{output} // '' ) eq $output,
        'JS: the unknown line with no fields at all rejects error, output kept' )
      or diag $JSON->encode($c);
    $c = $obs{unknownExit0} || {};
    $r = $c->{rejected} || {};
    ok( $c->{settles} == 1 && !defined $c->{resolved}
          && ( $r->{kind} // '' ) eq 'error'
          && ( $r->{output} // '' ) eq $output,
        'JS: exit_code 0 under the unknown line rejects error, never success' )
      or diag $JSON->encode($c);
    $c = $obs{malformedExit3} || {};
    $r = $c->{rejected} || {};
    ok( $c->{settles} == 1 && !defined $c->{resolved}
          && ( $r->{kind} // '' ) eq 'error'
          && ( $r->{output} // '' ) eq $output,
        'JS: a malformed signal beside exit_code 3 rejects error, never failed' )
      or diag $JSON->encode($c);
    $c = $obs{unknownExit3} || {};
    $r = $c->{rejected} || {};
    ok( $c->{settles} == 1 && !defined $c->{resolved}
          && ( $r->{kind} // '' ) eq 'error'
          && ( $r->{output} // '' ) eq $output,
        'JS: exit_code 3 under the unknown line rejects error, never failed' )
      or diag $JSON->encode($c);
    $c = $obs{failedTextFieldless} || {};
    $r = $c->{rejected} || {};
    ok( $c->{settles} == 1 && !defined $c->{resolved}
          && ( $r->{kind} // '' ) eq 'error'
          && ( $r->{output} // '' ) eq $output,
        'JS: a fieldless failure line is not the ordinary finished line and rejects error' )
      or diag $JSON->encode($c);
    $c = $obs{timeout} || {};
    $r = $c->{rejected} || {};
    ok( ( $r->{kind} // '' ) eq 'timeout' && ( $r->{output} // '' ) eq $output,
        'JS: no closing still times out as timeout, output preserved' );
}

$server->stop if $started;

# Removing and restoring the same collector projection must not let either
# response cache retain the filtered empty view after sync says unchanged.
save_collectors(qw(alpha beta));
my $cache_app = Developer::Dashboard::Web::App->new(
    auth => {}, pages => {}, sessions => {}, config => $config,
    prompt => { indicators => $indicators }, runtime => {},
);
my $configured_response = $cache_app->status_response;
my $configured_payload = $JSON->decode( $configured_response->[2] );
ok( $configured_payload->{hash}{alpha} && $configured_payload->{hash}{beta},
    'cache premise: the initial status response carries both managed indicators' );
my $configured_summary = $cache_app->_prompt_summary;
save_collectors();
my $empty_response = $cache_app->status_response;
my $empty_payload = $JSON->decode( $empty_response->[2] );
ok( !$empty_payload->{hash}{alpha} && !$empty_payload->{hash}{beta},
    'cache premise: removing all collectors produces an empty managed projection' );
my $empty_summary = $cache_app->_prompt_summary;
unlike( $empty_summary, qr/alpha|beta/,
    'cache premise: prompt summary drops the removed managed indicators' );
save_collectors(qw(alpha beta));
my $restored_response = $cache_app->status_response;
my $restored_payload = $JSON->decode( $restored_response->[2] );
ok( $restored_payload->{hash}{alpha} && $restored_payload->{hash}{beta},
    'restoring the same collector projection returns managed indicators to the status response' );
my $restored_summary = $cache_app->_prompt_summary;
ok( length $configured_summary,
    'cache premise: configured managed indicators produce a prompt summary' );
is( $restored_summary, $configured_summary,
    'restoring the same collector projection restores its status and alias text to the prompt summary' );

# A failed sync must not mark its new collector projection as cached. The
# retry has to invalidate the old serialized response after sync succeeds.
save_collectors();
my $sync_attempts = 0;
{
    no warnings 'redefine';
    local *Developer::Dashboard::IndicatorStore::sync_collectors = sub {
        $sync_attempts++;
        die "issue548 deliberate sync failure\n" if $sync_attempts == 1;
        return { unchanged => 1, indicators => [] };
    };
    my $failed = eval { $cache_app->status_response; 1 };
    ok( !$failed && $@ =~ /issue548 deliberate sync failure/,
        'cache premise: collector sync failure remains visible to the caller' );
    my $retry_response = $cache_app->status_response;
    my $retry_payload = $JSON->decode( $retry_response->[2] );
    ok( !$retry_payload->{hash}{alpha} && !$retry_payload->{hash}{beta},
        'a successful retry after sync failure does not reuse the stale status response' );
}

# Q 19 Dec: an unknown Windows read must not be cached as final.
# Normal closing calls this once and forgets the producer, but
# the producer tick is guarded: a die after capture leaves the
# record standing for a later tick, whose retry must read again.
{
    my @answers = ( undef, 7 );
    my $reads = 0;
    my $original_is_windows = \&Developer::Dashboard::WebSocket::is_windows;
    my $original_child_exit_code = \&Developer::Dashboard::GoRoutine::child_exit_code;
    no warnings 'redefine';
    local *Developer::Dashboard::WebSocket::is_windows = sub { 1 };
    local *Developer::Dashboard::GoRoutine::child_exit_code = sub { $reads++; shift @answers };
    my $producer = { pid => 424242 };
    my $first = Developer::Dashboard::WebSocket::_capture_command_status($producer);
    ok( !defined $first->{exit_code} && !defined $first->{signal},
        'unknown Windows exit read stands unknown, no code invented' );
    my $second = Developer::Dashboard::WebSocket::_capture_command_status($producer);
    is( $second->{exit_code}, 7,
        'a later retry reads the Windows exit code again, unknown was not cached final' );
    cmp_ok( $reads, '>=', 2, 'the native exit read really ran on the retry' );
}

{
    my $producer = {
        kind          => 'collectors',
        identity      => 'ws:collectors',
        subscribers   => {},
        last_rows     => { alpha => '{"status":"ok"}' },
        last_payload  => { hash => { alpha => { status => 'ok' } } },
        owed_snapshot => 0,
        run_id        => 'issue548-empty-fallback',
        subscribers   => { 1 => {} },
    };
    my $state = { producers => { 'ws:collectors' => $producer } };
    my $client = {
        fd               => 4242,
        peer_is_loopback => 1,
        subs             => {},
        ended_subs       => {},
    };
    my @sent;
    no warnings 'redefine';
    local *Developer::Dashboard::WebSocket::_status_payload = sub {
        return { hash => {} };
    };
    local *Developer::Dashboard::WebSocket::_stamp_output = sub { return };
    local *Developer::Dashboard::WebSocket::_queue_envelope = sub {
        push @sent, [@_];
        return;
    };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_route_subscription(
        { wide_open => 0 }, $state, $client, 'ws:collectors', undef, undef, undef
    );
    is( scalar @sent, 1,
        'a new subscriber receives a successful empty visibility projection' );
    ok( ref( $sent[0][2] ) eq 'HASH' && !keys %{ $sent[0][2]{hash} },
        'the new subscriber does not receive the stale last payload' );
    ok( $producer->{owed_snapshot},
        'a changed empty projection owes the next full broadcast to existing tabs' );
}

{
    my $alpha = { prog => 'alpha', alias => 'A', status => 'ok', state => 'running' };
    my $beta  = { prog => 'beta',  alias => 'B', status => 'ok', state => 'running' };
    is_deeply(
        Developer::Dashboard::WebSocket::_producer_order(
            {
                last_order   => [],
                last_payload => { array => [ $beta, $alpha ] },
                last_rows    => { alpha => json_encode($alpha), beta => json_encode($beta) },
            }
        ),
        [ 'beta', 'alpha' ],
        'an empty order field derives the established order from the last payload'
    );
    my $producer = {
        kind          => 'collectors',
        identity      => 'ws:collectors',
        subscribers   => { 10 => {} },
        last_rows     => {
            alpha => json_encode($alpha),
            beta  => json_encode($beta),
        },
        last_order    => [ 'alpha', 'beta' ],
        last_payload  => {
            array => [ $alpha, $beta ],
            hash  => { alpha => $alpha, beta => $beta },
        },
        owed_snapshot => 0,
        last_check    => 0,
        run_id        => 'issue548-order-only',
    };
    my $state = { producers => { 'ws:collectors' => $producer } };
    my $client = {
        fd               => 4243,
        peer_is_loopback => 1,
        subs             => {},
        ended_subs       => {},
    };
    my @sent;
    my @broadcasts;
    my $ordered_payload = {
        array  => [ $beta, $alpha ],
        hash   => { alpha => $alpha, beta => $beta },
        status => {},
    };
    no warnings 'redefine';
    local *Developer::Dashboard::WebSocket::_status_payload = sub {
        return $ordered_payload;
    };
    local *Developer::Dashboard::WebSocket::_stamp_output = sub { return };
    local *Developer::Dashboard::WebSocket::_queue_envelope = sub {
        push @sent, [@_];
        return;
    };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    local *Developer::Dashboard::WebSocket::_broadcast = sub {
        push @broadcasts, [@_];
        return;
    };
    Developer::Dashboard::WebSocket::_route_subscription(
        { wide_open => 0 }, $state, $client, 'ws:collectors', undef, undef, undef
    );
    is_deeply( [ map { $_->{prog} } @{ $sent[0][2]{array} } ], [ 'beta', 'alpha' ],
        'the joining tab receives the changed collector order' );
    ok( $producer->{owed_snapshot},
        'an order-only joining snapshot owes a full broadcast to existing tabs' );
    $real_tick_collectors->( {}, $state, $producer );
    is( scalar @broadcasts, 1,
        'the next collector tick broadcasts an order-only projection change' );
    is_deeply( [ map { $_->{prog} } @{ $broadcasts[0][2]{array} } ],
        [ 'beta', 'alpha' ],
        'the broadcast payload carries the changed collector order' );
    is_deeply( [ sort keys %{ $broadcasts[0][2]{hash} } ], [ 'alpha', 'beta' ],
        'the broadcast payload carries both collectors' );
    is_deeply( [ map { $_->{prog} } @{ $producer->{last_payload}{array} } ],
        [ 'beta', 'alpha' ],
        'the shared collector baseline records the new order after broadcast' );
}

{
    my @broadcasts;
    my $alpha = { prog => 'alpha', alias => 'A', status => 'ok', state => 'running' };
    my $beta  = { prog => 'beta', alias => 'B', status => 'ok', state => 'running' };
    my $producer = {
        last_check    => 0,
        last_rows     => { alpha => json_encode($alpha), beta => json_encode($beta) },
        last_payload  => { array => [ $alpha, $beta ], hash => { alpha => $alpha, beta => $beta } },
        last_order    => [ 'alpha', 'beta' ],
        owed_snapshot => 0,
        subscribers   => { 10 => {}, 11 => {} },
    };
    my $state = {};
    no warnings 'redefine';
    local *Developer::Dashboard::WebSocket::_status_payload = sub {
        return {
            array => [ $beta, $alpha ],
            hash  => { alpha => $alpha, beta => $beta },
            status => {},
        };
    };
    local *Developer::Dashboard::WebSocket::_broadcast = sub {
        push @broadcasts, [@_];
        return;
    };
    Developer::Dashboard::WebSocket::_tick_collectors( {}, $state, $producer );
    is( scalar @broadcasts, 1,
        'an order-only change broadcasts without an owed joining snapshot' );
    is_deeply( [ map { $_->{prog} } @{ $broadcasts[0][2]{array} } ],
        [ 'beta', 'alpha' ],
        'the independent order-change branch sends the changed order' );
}

{
    my @broadcasts;
    my $producer = {
        last_check      => 0,
        last_rows       => { alpha => '{"status":"ok"}' },
        last_payload    => { hash => { alpha => { status => 'ok' } } },
        owed_snapshot   => 0,
        subscribers     => { 10 => {} },
    };
    my $state = {};
    no warnings 'redefine';
    local *Developer::Dashboard::WebSocket::_status_payload = sub {
        return { array => [], hash => {}, status => {} };
    };
    local *Developer::Dashboard::WebSocket::_broadcast = sub {
        push @broadcasts, [@_];
        return;
    };
    $real_tick_collectors->( {}, $state, $producer );
    is( scalar @broadcasts, 1,
        'a successful empty visibility projection reaches existing subscribers' );
    is( scalar keys %{ $producer->{last_rows} }, 0,
        'the shared baseline advances to the successful empty projection' );
}

{
    my @answers = ( undef, 7 );
    my $reads = 0;
    my @closing;
    no warnings qw(redefine once);
    local *Developer::Dashboard::WebSocket::is_windows = sub { 1 };
    local *Developer::Dashboard::GoRoutine::child_exit_code = sub {
        $reads++;
        return shift @answers;
    };
    local *Developer::Dashboard::WebSocket::process_exited = sub { 1 };
    local *Developer::Dashboard::WebSocket::_poll_tail = sub { return () };
    local *Developer::Dashboard::WebSocket::_broadcast = sub {
        push @closing, [@_] if defined $_[4] && $_[4] eq 'closing';
        return;
    };
    local *Developer::Dashboard::WebSocket::_collect_ended_producer = sub { return };
    local *Developer::Dashboard::WebSocket::_detach_all = sub { return };
    local *Developer::Dashboard::WebSocket::_close_producer_files = sub { return };
    local *Developer::Dashboard::WebSocket::_forget_producer = sub { return };
    my $producer = {
        pid         => 424243,
        identity    => 'ws:cmd@test.exit',
        command     => 'test.exit',
        offset      => 0,
        partial     => '',
        subscribers => {},
    };
    my $state = {};
    Developer::Dashboard::WebSocket::_tick_command(
        { idle_seconds => 1 }, $state, $producer
    );
    ok( defined $producer->{exit_seen_at},
        'the first exit observation begins the output confirmation window' );
    is( $reads, 1,
        'the status read starts as soon as process exit is observed' );
    $producer->{exit_seen_at} = Time::HiRes::time() - 3;
    $producer->{output_moved_at} = $producer->{exit_seen_at} - 1;
    Developer::Dashboard::WebSocket::_tick_command(
        { idle_seconds => 1 }, $state, $producer
    );
    cmp_ok( $reads, '>=', 2,
        'an unknown status is retried during the exit confirmation window' );
    is( $closing[-1][5]{exit_code}, 7,
        'the closing envelope uses the status captured by a later retry' );
}

{
    my $caller_status;
    no warnings qw(redefine once);
    local *Developer::Dashboard::WebSocket::is_windows = sub { 1 };
    local *Developer::Dashboard::GoRoutine::child_exit_code = sub {
        $? = 5 << 8;
        return 5;
    };
    local *Developer::Dashboard::WebSocket::process_exited = sub { 1 };
    local *Developer::Dashboard::WebSocket::_poll_tail = sub { return () };
    local *Developer::Dashboard::WebSocket::_broadcast = sub { return };
    local *Developer::Dashboard::WebSocket::_collect_ended_producer = sub { return };
    local *Developer::Dashboard::WebSocket::_detach_all = sub { return };
    local *Developer::Dashboard::WebSocket::_close_producer_files = sub { return };
    local *Developer::Dashboard::WebSocket::_forget_producer = sub { return };
    {
        local $? = 0;
        my $producer = {
            pid         => 424244,
            identity    => 'ws:cmd@test.caller-status',
            command     => 'test.caller-status',
            offset      => 0,
            partial     => '',
            subscribers => {},
        };
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, {}, $producer
        );
        $caller_status = $?;
    }
    is( $caller_status, 0,
        'Windows exit-status capture leaves the caller process status unchanged' );
}

{
    my $caller_status;
    no warnings qw(redefine once);
    local *Developer::Dashboard::WebSocket::is_windows = sub { 1 };
    local *Developer::Dashboard::GoRoutine::is_spawn_child = sub { 1 };
    local *Developer::Dashboard::GoRoutine::process_exited = sub {
        $? = 5 << 8;
        return 1;
    };
    local *Developer::Dashboard::GoRoutine::release_child = sub {
        $? = 5 << 8;
        return 1;
    };
    {
        local $? = 0;
        Developer::Dashboard::WebSocket::_collect_ended_producer(
            { pid => 424245 }
        );
        $caller_status = $?;
    }
    is( $caller_status, 0,
        'Windows terminal collection leaves the caller process status unchanged' );
}

SKIP: {
    skip 'short-lived process handle capture is Windows-only', 18 if $^O ne 'MSWin32';
    for my $attempt ( 1 .. 6 ) {
        my $expected = $attempt % 2 ? 0 : 7;
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', "exit $expected" ], {}
        );
        my $deadline = Time::HiRes::time() + 5;
        while ( !Developer::Dashboard::GoRoutine::process_exited($pid)
            && Time::HiRes::time() < $deadline )
        {
            select undef, undef, undef, 0.01;
        }
        ok( Developer::Dashboard::GoRoutine::process_exited($pid),
            "short-lived child $attempt exits while its spawn handle is retained" );
        is( Developer::Dashboard::GoRoutine::child_exit_code($pid), $expected,
            "short-lived child $attempt keeps exit code $expected available" );
        is( Developer::Dashboard::GoRoutine::wait_process($pid), $expected,
            "short-lived child $attempt is collected with exit code $expected" );
    }
}

{
    local $INC{'Win32/Process.pm'} = __FILE__;
    no warnings qw(redefine once);
    local *Win32::Process::Open = sub { return 0 };
    local $^O = 'MSWin32';
    my $error = eval {
        Developer::Dashboard::GoRoutine::_keep_spawn_handle(424246);
        1;
    } ? '' : $@;
    like( $error,
        qr/unable to retain GoRoutine child process 424246 handle: Win32::Process::Open returned no process object/,
        'Windows spawn handle capture failure names the missing process object' );
    ok( !Developer::Dashboard::GoRoutine::is_spawn_child(424246),
        'Windows spawn handle capture failure leaves no registry entry' );
}

SKIP: {
    skip 'spawn handle failure cleanup is Windows-only', 2 if $^O ne 'MSWin32';
    no warnings qw(redefine once);
    my $marker = File::Spec->catfile( $home, 'issue548-unretained-child-ran' );
    local *Win32::Process::Open = sub { return 0 };
    my $error = eval {
        Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'open my $fh, ">", $ARGV[0] or die $!; close $fh or die $!', $marker ],
            {}
        );
        1;
    } ? '' : $@;
    like( $error, qr/unable to retain GoRoutine child process \d+ handle/,
        'Windows spawn reports a handle retention failure' );
    ok( !-e $marker,
        'Windows child stays suspended and makes no side effect after handle retention fails' );
}

{
    local $^O = 'MSWin32';
    my $error = eval {
        Developer::Dashboard::GoRoutine::_spawn_wrapper(
            [ $^X, '-e', 'exit 0' ], undef
        );
        1;
    } ? '' : $@;
    like( $error, qr/not a HASH reference/,
        'Windows spawn wrapper preserves native validation for non-hash options' );
}

for my $class (qw(Developer::Dashboard::SkillManager Developer::Dashboard::SkillDispatcher)) {
    my $failed = _issue548_stream_spawn_probe( $class, 0 );
    like( $failed->{error}, qr/unable to retain GoRoutine child process 424247 handle/,
        "$class reports the handle retention failure" );
    is_deeply( $failed->{terminated}, [ [ 501, 1 ] ],
        "$class terminates the child after handle retention fails" );
    is_deeply( $failed->{closed}, [501, 502],
        "$class closes both process handles after handle retention fails" );
    is( $failed->{attribute_releases}, 1,
        "$class releases its bounded standard handles after handle retention fails" );

    my $cleanup_failed = _issue548_stream_spawn_probe( $class, 0, 1 );
    like( $cleanup_failed->{error}, qr/\nStreaming child cleanup failed:/,
        "$class separates cleanup diagnostics from the retention error" );
    like( $cleanup_failed->{error}, qr/TerminateProcess cleanup:.*CloseHandle cleanup failed/s,
        "$class reports termination and native handle cleanup failures" );

    my $successful = _issue548_stream_spawn_probe( $class, 1 );
    is( $successful->{pid}, 424247,
        "$class returns the child pid after successful handle retention" );
    is_deeply( $successful->{terminated}, [],
        "$class does not terminate a child after successful handle retention" );
    is_deeply( $successful->{closed}, [501, 502],
        "$class closes both process handles after successful handle retention" );
    is( $successful->{attribute_releases}, 1,
        "$class releases its bounded standard handles after successful spawn" );
    Developer::Dashboard::GoRoutine::release_child( $successful->{pid} );
}

done_testing();

# _issue548_stream_spawn_probe($class, $open_success, $cleanup_failure)
# Calls one Windows streaming spawner with fake native APIs and a controllable
# process-handle open result. Input: SkillManager or SkillDispatcher class name
# and booleans indicating whether Win32::Process::Open succeeds and native
# cleanup calls fail. Output: a
# hashref containing the returned pid or error, terminated process handles,
# closed process/thread handles, and standard-handle release count.
sub _issue548_stream_spawn_probe {
    my ( $class, $open_success, $cleanup_failure ) = @_;
    my ( @closed, @terminated, $attribute_releases, $pid, $error );
    local $^O = 'MSWin32';
    local $INC{'Win32/API.pm'} = __FILE__;
    local $INC{'Win32API/File.pm'} = __FILE__;
    local $INC{'Win32/Process.pm'} = __FILE__;
    no warnings qw(redefine once);
    local *Win32::API::new = sub {
        return bless { name => $_[2] }, 'Win32::API';
    };
    local *Win32::API::Call = sub {
        my $name = $_[0]{name};
        if ( $name eq 'CreateProcessA' ) {
            $_[10] = $Config::Config{ptrsize} == 8
              ? pack( 'Q Q L L', 501, 502, 424247, 0 )
              : pack( 'L L L L', 501, 502, 424247, 0 );
            return 1;
        }
        if ( $name eq 'TerminateProcess' ) {
            push @terminated, [ $_[1], $_[2] ];
            return $cleanup_failure ? 0 : 1;
        }
        if ( $name eq 'CloseHandle' ) {
            push @closed, $_[1];
            return $cleanup_failure ? 0 : 1;
        }
        return 0 if $name eq 'GetLastError';
        die "Unexpected fake Win32 API call '$name'\n";
    };
    local *Win32API::File::GetOsFHandle = sub { return 401 };
    local *Win32::Process::Open = sub {
        return 0 if !$open_success;
        $_[0] = bless {}, 'Win32::Process';
        return 1;
    };
    no strict 'refs';
    local *{"${class}::_windows_command_line"} = sub { return 'fake-command'; };
    local *{"${class}::_bounded_handle_list"} = sub {
        $attribute_releases = 0;
        return ( [ 411, 412, 413 ], 499, sub { ++$attribute_releases; return 1 } );
    };

    my $object = bless {}, $class;
    my $called = eval {
        if ( $class eq 'Developer::Dashboard::SkillManager' ) {
            $pid = $object->_spawn_streaming_child(
                'stdin-read', 'stdin-write', 'stdout-read', 'stdout-write',
                'stderr-read', 'stderr-write', ['fake-command']
            );
        }
        else {
            $pid = $object->_spawn_streaming_child(
                'stdin-read', 'stdout-write', 'stderr-write', ['fake-command']
            );
        }
        1;
    };
    $error = $@ if !$called;
    return {
        pid                => $pid,
        error              => $error,
        closed             => \@closed,
        terminated         => \@terminated,
        attribute_releases => $attribute_releases,
    };
}

__END__

=head1 NAME

t/1173-issue548-missed-delta-false-success.t - collector tabs converge across empty windows and command failures remain visible

=head1 PURPOSE

Pins issue 548 under Ryan's rulings of 17 Dec 2026. A collector
row that moves inside a tick second must reach tabs already open
even when a new tab subscribes before the tick diffs. An unavailable
or failed builder result must not wipe tabs holding real rows. A
successful empty projection clears them, including when visibility
rules hide the last row. The next real move after an unavailable
window must converge. A tab subscribing inside that window must
converge to the full real set on its standing subscription
even when the builder recovers with the rows unchanged. A command closing envelope always carries
numeric-or-null exit_code and signal fields, the closing text
names a non-zero code or a signal, exit 0 stands word for word,
and D2WS.runCommand resolves only exit_code 0, rejecting kind
failed with exitCode or signal and the output preserved. Tick
failure pins also prove that marker accounting follows the
producer's second change, and Windows terminal collection must
leave the serving process exit status untouched.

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
through t/lib/Local/ws-run-command-exit-driver.js when node
stands on the machine, bounded by the driver's watchdog.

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

At the 548 base the convergence (row, set and all-deleted),
no-wipe, failure text, field and JS failed assertions fail;
premises, one-deleted, output and stderr preservation, exit 0
text, unreadable precedence text, error and timeout guards
stand green. At implementation head 04fe8d6a the
subscribe-during-empty convergence assertion fails alone: the
empty guard stood in the tick, so the new tab was queued the
empty snapshot and the recovered tick sent it nothing. The
unknown-status JS cells red against the 04fe8d6a library, which
resolved a both-null closing as success. At 3beea6b3 the
transient-revert convergence assertion fails alone: the new tab
was sent the fresh flipped row, the row reverted inside the tick
second byte-identical to the baseline, and the tick sent it
nothing. At bac81a0f every cell stands green, the
throw-on-subscribe and JS unknown-breadth cells included: both
were correct by read and unpinned, and disabling the JS breadth
alone had left the file green before they existed. On Windows, a new spawn
handle failure must raise before the child runs its command; the test pins
both the explicit error and the absent side-effect file.
The test also drives both SkillManager and SkillDispatcher streaming
spawners through fake Win32 APIs, proving a failed handle retention
terminates the child, closes its process and thread handles, releases
bounded standard handles, and reports the original error. Their successful
retention paths must return the pid without termination and close both
native handles. Failed termination and close calls must appear after the
retention error on a separate line.

=cut
