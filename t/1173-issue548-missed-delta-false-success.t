use strict;
use warnings;

use Capture::Tiny qw(capture);
use Config       ();
use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Select ();
use JSON::XS    ();
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::Config;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;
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
# a GNU timeout binary (exactly 17 skips without node, named in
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
# The cell stages the same order synchronously through the
# production route and tick handlers: the real set proven
# standing, two flagged ticks, the new tab's subscription while
# the flag stands, then the flag lifted with no row moving. The
# new tab must converge to the full real set on its standing
# subscription, without reload or resubscribe, and the tab
# already open must never be wiped. Convergence is judged on
# each tab's cumulative picture - a cached real snapshot at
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
# tick second, and the flip-back is made before the tick. The
# subscription's intermediate snapshot is not asserted: a
# baseline snapshot and a fresh flipped snapshot are both valid
# if both tabs converge to the reverted truth on the next
# production tick. Judgement is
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

# Status writes below exercise the production IndicatorStore and
# collector/WebSocket flow. This test does not cover Windows ACL policy;
# use Platform's documented test-mode seam so a platform ACL subprocess
# cannot affect the protocol assertions.
local $ENV{DD_TEST_MODE} = 1;
ok( $ENV{DD_TEST_MODE}, 'fixture uses the documented ACL test-mode seam' );

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
BAIL_OUT("the WebSocket module does not load: $@") if !$LOADED;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
# Keep the fixture home, working directory, and mutable state root together
# so concurrent tests cannot write through the shared repository project layer.
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $home, 'state' );
my $test_tmp_dir = File::Spec->catdir( $home, 'tmp' );
mkdir $test_tmp_dir or die "cannot create fixture temporary directory $test_tmp_dir: $!";
local $ENV{TMPDIR} = $test_tmp_dir;
local $ENV{TMP}    = $test_tmp_dir;
local $ENV{TEMP}   = $test_tmp_dir;
my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    cwd             => $home,
    workspace_roots => [],
    project_roots   => [],
);
my $config = Developer::Dashboard::Config->for_paths($paths);
my $port = 0;
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $direct_status_host = bless {
    config => $config,
    prompt => { indicators => $indicators },
}, 'Developer::Dashboard::Web::App';
my $route_registry_channel = 'issue548-test-registry-' . $$;
Developer::Dashboard::GoRoutine::channel( slot => $route_registry_channel, 64 );
my $route_cfg = { chan_registry => $route_registry_channel };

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
my $collector_store = Developer::Dashboard::Collector->new( paths => $paths );
$collector_store->write_job( $_->{name}, $_ ) for @jobs;
my $stored_alpha = $collector_store->read_job('alpha');
is_deeply(
    $stored_alpha ? [ $stored_alpha->{name}, $stored_alpha->{indicator}{name} ] : [],
    [ 'alpha', 'alpha' ],
    'collector jobs are persisted under their names before the WebSocket proof',
);

# The empty-payload flag, installed before the serving routine
# starts so its interpreter carries the wrapper.
my $empty_flag = File::Spec->catfile( $home, 'issue548-empty-payload' );
my $empty_calls = File::Spec->catfile( $home, 'issue548-empty-calls' );
my $empty_subscribe_calls = File::Spec->catfile( $home, 'issue548-empty-subscribe-calls' );
my $throw_flag = File::Spec->catfile( $home, 'issue548-throw-payload' );
my $throw_calls = File::Spec->catfile( $home, 'issue548-throw-calls' );
my $real_builder = \&Developer::Dashboard::Web::App::_page_status_payload;
{
    no warnings qw(redefine once);
    *Developer::Dashboard::Web::App::_page_status_payload = sub {
        if ( -e $throw_flag ) {
            if ( open my $cfh, '>>', $throw_calls ) { print $cfh "x\n"; close $cfh; }
            die "issue548 flagged builder throw\n";
        }
        if ( -e $empty_flag ) {
            if ( open my $cfh, '>>', $empty_calls ) { print $cfh "x\n"; close $cfh; }
            return { array => [], hash => {}, status => {} };
        }
        return $real_builder->(@_);
    };
}
my $real_status_payload = \&Developer::Dashboard::WebSocket::_status_payload;
{
    no warnings 'redefine';
    *Developer::Dashboard::WebSocket::_status_payload = sub {
        my $caller = ( caller(1) )[3] // '';
        my $payload = $real_status_payload->(@_);
        if ( $caller =~ /::_route_subscription\z/ && -e $empty_flag ) {
            if ($empty_subscribe_calls) {
                open my $fh, '>>', $empty_subscribe_calls
                  or die "cannot record subscription builder marker '$empty_subscribe_calls': $!";
                print {$fh} "subscription\n"
                  or die "cannot write subscription builder marker '$empty_subscribe_calls': $!";
                close $fh
                  or die "cannot close subscription builder marker '$empty_subscribe_calls': $!";
            }
        }
        return $payload;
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
my $skill_config_path = File::Spec->catfile( $skill_dir, 'config', 'config.json' );
make_path( File::Spec->catdir( $skill_dir, 'config' ) );
write_file( $skill_config_path, "{ invalid json\n" );
my $skill_config_error;
eval { $config->indicator_collector_config_valid; 1 }
  or $skill_config_error = $@;
like( $skill_config_error, qr/Unable to decode skill config/,
    'collector validation preserves a skill configuration decode failure' );
my ( $skill_alias_config, $skill_alias_stdout, $skill_alias_stderr,
    $skill_alias_result, $skill_alias_error );
eval {
    ( $skill_alias_stdout, $skill_alias_stderr, $skill_alias_result ) = capture {
        $skill_alias_config = $config->_skill_config_hash(
            'ws548', layers => [$skill_dir], only_key => 'path_aliases' );
        return 1;
    };
    1;
} or $skill_alias_error = $@;
ok( !$skill_alias_error,
    'malformed skill config does not abort an unrelated path-alias lookup' );
is_deeply( $skill_alias_config, {},
    'malformed skill config contributes no path aliases' );
is( $skill_alias_stdout // '', '',
    'isolated alias lookup does not write to stdout' );
is( $skill_alias_result, 1,
    'isolated alias lookup completes after the malformed skill is skipped' );
like( $skill_alias_stderr // '', qr/Unable to decode skill config/,
    'malformed skill config remains visible during an isolated alias lookup' );
unlink $skill_config_path or die "cannot remove $skill_config_path: $!";
$config->save_global( {
    %{ $config->load_global },
    collectors => [ $jobs[0], {}, $jobs[1] ],
} );
ok( !$config->indicator_collector_config_valid,
    'a nameless collector is invalid even when its optional indicator is absent' );
$config->save_global( { %{ $config->load_global }, collectors => \@jobs } );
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
my $missing_interpreter = File::Spec->catfile( $skill_dir, 'cli', 'missing-interpreter' );
write_file( $missing_interpreter,
    "#!/ws548-no-such-interpreter\nprint \"must not run\\n\";\n" );
chmod 0755, $missing_interpreter;

my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 60 );
my $started = eval { $server->start; 1 };
$port = $server->port if $started;
ok( $started, 'the WebSocket server starts' ) or diag $@;

my $JSON = JSON::XS->new->allow_nonref;

# Frame collection under a HiRes deadline. Whole frames are read through the
# probe, while timing-sensitive production ordering is exercised synchronously.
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

# collectors_failure_diag($label, $frames)
# Reports the failed wait's frames and current live collectors producer state.
# Input: assertion label and an array reference of received raw frames.
# Output: one diagnostic string with producer count and server state.
sub collectors_failure_diag {
    my ( $label, $frames ) = @_;
    my $producer_count = $server->producer_count('ws:collectors');
    my $running = $server->{running} ? 1 : 0;
    return "$label: frames A saw: " . join( ' | ', @{$frames} )
      . "; ws:collectors producers=$producer_count; server running=$running";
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
my $setter_persistence_pinned = 0;
sub flip_alpha {
    my ($status) = @_;
    my $rec = $indicators->get_indicator('alpha');
    $indicators->set_indicator( 'alpha', %{$rec}, status => $status );
    if ( !$setter_persistence_pinned++ ) {
        my $persisted = $indicators->get_indicator('alpha');
        is( $persisted->{status}, $status,
            'test-mode indicator setter persists status through IndicatorStore' );
    }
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
        return 1 if join( ',', sort keys %{ $p->{hash} } ) eq $want;
    }
    return 0;
}
sub carries_order {
    my ( $names, @raw ) = @_;
    my $want = join ',', @{$names};
    for my $env ( envelopes(@raw) ) {
        my $p = $env->{payload};
        next if ref $p ne 'HASH' || ref $p->{array} ne 'ARRAY';
        my $order = join ',', map { $_->{prog} // '' } @{ $p->{array} };
        return 1 if $order eq $want;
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
        if ( ref $p->{hash} eq 'HASH' ) { %rows = %{ $p->{hash} }; }
        elsif ( defined $p->{prog} )    { $rows{ $p->{prog} } = $p; }
    }
    return \%rows;
}
# decode_queued_frames($client)
# Decodes complete unmasked server text frames held in a test client buffer.
# Input: a WebSocket client record whose out field contains queued bytes.
# Output: an array of decoded protocol envelope hash references.
sub decode_queued_frames {
    my ($client) = @_;
    my $raw = $client->{out} // '';
    my @decoded;
    while ( length($raw) >= 2 ) {
        my ( $opcode_byte, $length_byte ) = unpack 'CC', substr( $raw, 0, 2, '' );
        my $length = $length_byte & 0x7f;
        if ( $length == 126 ) {
            last if length($raw) < 2;
            $length = unpack 'n', substr( $raw, 0, 2, '' );
        }
        elsif ( $length == 127 ) {
            last if length($raw) < 8;
            my ( $high, $low ) = unpack 'NN', substr( $raw, 0, 8, '' );
            $length = $high * 4294967296 + $low;
        }
        last if length($raw) < $length;
        my $payload = substr( $raw, 0, $length, '' );
        next if ( $opcode_byte & 0x0f ) != 1;
        my $envelope = eval { $JSON->decode($payload) };
        push @decoded, $envelope if ref $envelope eq 'HASH';
    }
    return @decoded;
}
sub empty_call_count {
    return 0 if !-e $empty_calls;
    open my $fh, '<', $empty_calls or return 0;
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
# subscription_call_count($file)
# Counts markers written only by the live subscription route.
# Input: marker file path.
# Output: integer count of complete subscription markers, or zero.
sub subscription_call_count {
    my ($file) = @_;
    return 0 if !-e $file;
    open my $fh, '<', $file or die "cannot read subscription builder marker '$file': $!";
    local $/;
    my $text = <$fh>;
    return scalar( () = ( $text // '' ) =~ /^subscription$/mg );
}
my %job_by = map { $_->{name} => $_ } @jobs;
sub save_collectors {
    my (@names) = @_;
    for my $name (@names) {
        $job_by{$name} ||= {
            name => $name, command => q{perl -e "print 1"}, cwd => 'home',
            interval => 60, indicator => { name => $name, icon => 'R', priority => 1 },
        };
    }
    $config->save_global(
        { %{ $config->load_global }, collectors => [ @job_by{@names} ] } );
    return;
}
# save_hidden_collectors(@names)
# Saves the named collectors with their page indicators hidden.
# Input: collector names present in the local fixture map.
# Output: nothing; updates the fixture configuration file.
sub save_hidden_collectors {
    my (@names) = @_;
    my @hidden_jobs;
    for my $name (@names) {
        my %job = %{ $job_by{$name} };
        my %indicator = %{ $job{indicator} || {} };
        $indicator{prompt_visible} = 0;
        $job{indicator} = \%indicator;
        push @hidden_jobs, \%job;
    }
    $config->save_global(
        { %{ $config->load_global }, collectors => \@hidden_jobs } );
    return;
}
# save_visible_collectors(@names)
# Saves the named collectors with their page indicators explicitly visible.
# Input: collector names present in the local fixture map.
# Output: nothing; updates the fixture configuration file.
sub save_visible_collectors {
    my (@names) = @_;
    my @visible_jobs;
    for my $name (@names) {
        my %job = %{ $job_by{$name} };
        my %indicator = %{ $job{indicator} || {} };
        $indicator{prompt_visible} = 1;
        $job{indicator} = \%indicator;
        push @visible_jobs, \%job;
    }
    $config->save_global(
        { %{ $config->load_global }, collectors => \@visible_jobs } );
    return;
}
SKIP: {
    skip 'server did not start', 80 if !$started;

    my ($a) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $a, 'ws:collectors' );
    my @snap = wait_frames( $a, 8, sub {
        grep { ref $_->{payload} eq 'HASH' && $_->{payload}{hash}
              && $_->{payload}{hash}{alpha} && $_->{payload}{hash}{beta} }
          envelopes(@_);
    } );
    ok( scalar @snap, 'tab A receives the initial snapshot, alpha and beta standing' );
    ok( carries_order( [qw(alpha beta)], @snap ),
        'premise: the initial collector display order is alpha then beta' );
    my @reordered_jobs;
    for my $name (qw(alpha beta)) {
        my %job = %{ $job_by{$name} };
        my %indicator = %{ $job{indicator} || {} };
        $indicator{priority} = $name eq 'alpha' ? 2 : 1;
        $job{indicator} = \%indicator;
        push @reordered_jobs, \%job;
    }
    $config->save_global( { %{ $config->load_global }, collectors => \@reordered_jobs } );
    my @reordered = wait_frames( $a, 4,
        sub { carries_order( [qw(beta alpha)], @_ ) } );
    ok( carries_order( [qw(beta alpha)], @reordered ),
        'collector priority reorder converges when row fields stay unchanged' )
      or diag 'frames A saw: ' . join( ' | ', @reordered );
    save_collectors(qw(alpha beta));

    my $alpha_status_file = File::Spec->catfile(
        $paths->indicator_dir('alpha'), 'status.json' );
    my $alpha_original;
    {
        open my $alpha_fh, '<', $alpha_status_file
          or die "cannot read $alpha_status_file: $!";
        local $/;
        $alpha_original = <$alpha_fh>;
        close $alpha_fh;
    }
    write_file( $alpha_status_file, "this is not json\n" );
    my $corrupt_state = {
        cfg => $route_cfg, clients => {}, producers => {}, status_host => $direct_status_host,
    };
    my %corrupt_frames;
    my $corrupt_client = { fd => 82021, out => '', subs => {}, peer_is_loopback => 1 };
    $corrupt_state->{clients}{ $corrupt_client->{fd} } = $corrupt_client;
    my @corrupt_warnings;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_flush_client = sub {
            my ( $state, $client ) = @_;
            push @{ $corrupt_frames{ $client->{fd} } }, decode_queued_frames($client);
            $client->{out} = '';
            return;
        };
        local $SIG{__WARN__} = sub { push @corrupt_warnings, @_ };
        Developer::Dashboard::WebSocket::_route_subscription(
            $route_cfg, $corrupt_state, $corrupt_client, 'ws:collectors', undef, undef, undef );
    }
    ok( !scalar( @{ $corrupt_frames{ $corrupt_client->{fd} } || [] } ),
        'a subscription receives no snapshot when a configured indicator record is corrupt' );
    like( join( '', @corrupt_warnings ), qr/status payload|indicator|websocket/i,
        'corrupt collector state emits a visible WebSocket payload warning' );
    write_file( $alpha_status_file, $alpha_original );
    $corrupt_client->{out} = '';
    my $restored_status_unchanged = 0;
    my $restored_payload = $direct_status_host->_page_status_payload(
        \$restored_status_unchanged, 0 );
    ok( ref $restored_payload eq 'HASH'
          && ref $restored_payload->{hash} eq 'HASH'
          && $restored_payload->{hash}{alpha}
          && $restored_payload->{hash}{beta},
        'restoring the valid indicator record restores the standing status projection' );
    my $restored_baseline_icon = $restored_payload->{hash}{alpha}{status};
    my $restored_baseline_status = $restored_baseline_icon eq $ICON{error} ? 'error' : 'ok';
    my $post_restore_status = $restored_baseline_status eq 'ok' ? 'error' : 'ok';
    recv_frames( $a, 0.3 );
    flip_alpha($post_restore_status);
    my @post_restore_live_frames = wait_frames( $a, 4,
        sub { carries_alpha( $ICON{$post_restore_status}, @_ ) } );
    ok( carries_alpha( $ICON{$post_restore_status}, @post_restore_live_frames ),
        'a later collector change reaches tab A through the live WebSocket after restoration' );
    flip_alpha($restored_baseline_status);

    # A. Force the missed-delta order through the production handlers:
    # A gets the baseline, the row changes, B's subscription receives the
    # changed snapshot, and the next production tick must update both tabs.
    # The explicit call order preserves the pre-tick transient premise on
    # Windows without depending on a one-second scheduler window.
    my $target;
    {
    my $route_state = {
        cfg         => $route_cfg,
        clients     => {},
        producers   => {},
        status_host => $direct_status_host,
    };
    my %direct_frames;
    my $direct_a = { fd => 82011, out => '', subs => {}, peer_is_loopback => 1 };
    my $direct_b = { fd => 82012, out => '', subs => {}, peer_is_loopback => 1 };
    $route_state->{clients}{ $direct_a->{fd} } = $direct_a;
    $route_state->{clients}{ $direct_b->{fd} } = $direct_b;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_flush_client = sub {
            my ( $state, $client ) = @_;
            push @{ $direct_frames{ $client->{fd} } }, decode_queued_frames($client);
            $client->{out} = '';
            return;
        };
        Developer::Dashboard::WebSocket::_route_subscription(
            $route_cfg, $route_state, $direct_a, 'ws:collectors', undef, undef, undef );
        my $baseline = alpha_status_in(
            map { JSON::XS->new->encode($_) } @{ $direct_frames{ $direct_a->{fd} } || [] } );
        ok( defined $baseline, 'premise: tab A receives the standing baseline before the delta' );
        $target = $baseline eq $ICON{ok} ? 'error' : 'ok';
        flip_alpha($target);
        Developer::Dashboard::WebSocket::_route_subscription(
            $route_cfg, $route_state, $direct_b, 'ws:collectors', undef, undef, undef );
        my $b_status = alpha_status_in(
            map { JSON::XS->new->encode($_) } @{ $direct_frames{ $direct_b->{fd} } || [] } );
        is( $b_status, $ICON{$target},
            'premise: tab B subscription snapshot observes the changed row before the tick' );
        ok( !carries_alpha( $ICON{$target},
                map { JSON::XS->new->encode($_) } @{ $direct_frames{ $direct_a->{fd} } || [] } ),
            'premise: tab A has not received the changed row before B subscribes' );
        my $producer = $route_state->{producers}{'ws:collectors'};
        ok( $producer->{owed_snapshot},
            'premise: the production route records snapshot debt before the tick' );
        $producer->{last_check} = time() - 2;
        Developer::Dashboard::WebSocket::_tick_collectors( {}, $route_state, $producer );
        my $a_status = alpha_status_in(
            map { JSON::XS->new->encode($_) } @{ $direct_frames{ $direct_a->{fd} } || [] } );
        $b_status = alpha_status_in(
            map { JSON::XS->new->encode($_) } @{ $direct_frames{ $direct_b->{fd} } || [] } );
        is( $a_status, $ICON{$target},
            'tab A converges to the moved row on the next production tick' );
        is( $b_status, $ICON{$target},
            'tab B remains at the changed row after the production tick' );
        ok( !$producer->{owed_snapshot},
            'the production tick pays the snapshot debt after broadcasting truth' );
    }
    }

    # B. The empty payload arm. Tabs hold real rows; the builder
    # returns empty across several ticks; nothing may wipe them,
    # and recovery must converge on the next real move.
    recv_frames( $a, 0.3 );
    write_file( $empty_flag, "empty\n" );
    my $flagged = Developer::Dashboard::Web::App::_page_status_payload( {}, \my $u, 0 );
    ok( $flagged && ref $flagged->{hash} eq 'HASH' && !keys %{ $flagged->{hash} },
        'premise: the flagged builder returns the empty payload shape' );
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
    # The production route and tick handlers are called in a fixed order:
    # A receives the real set, flagged empty ticks run, B subscribes while
    # the flag still stands, then the flag is lifted and the next production
    # tick must send the full standing set to both tabs. This preserves the
    # empty-window premise without depending on the Windows scheduler.
    my $empty_state = {
        cfg => $route_cfg, clients => {}, producers => {}, status_host => $direct_status_host,
    };
    my %empty_frames;
    my $empty_a = { fd => 82031, out => '', subs => {}, peer_is_loopback => 1 };
    my $empty_b = { fd => 82032, out => '', subs => {}, peer_is_loopback => 1 };
    $empty_state->{clients}{ $empty_a->{fd} } = $empty_a;
    $empty_state->{clients}{ $empty_b->{fd} } = $empty_b;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_flush_client = sub {
            my ( $state, $client ) = @_;
            push @{ $empty_frames{ $client->{fd} } }, decode_queued_frames($client);
            $client->{out} = '';
            return;
        };
        Developer::Dashboard::WebSocket::_route_subscription(
            $route_cfg, $empty_state, $empty_a, 'ws:collectors', undef, undef, undef );
        ok( carries_set( [qw(alpha beta)],
                map { JSON::XS->new->encode($_) } @{ $empty_frames{ $empty_a->{fd} } || [] } )
              && ( alpha_status_in(
                    map { JSON::XS->new->encode($_) } @{ $empty_frames{ $empty_a->{fd} } || [] } ) // '' )
                eq $ICON{$recovery},
            'premise: the real alpha and beta set stands, tab A holding it' );
        my $empty_producer = $empty_state->{producers}{'ws:collectors'};
        my $empty_calls_before = empty_call_count();
        my $empty_subscribe_before = subscription_call_count($empty_subscribe_calls);
        write_file( $empty_flag, "empty\n" );
        for ( 1 .. 2 ) {
            $empty_producer->{last_check} = time() - 1;
            Developer::Dashboard::WebSocket::_tick_collectors( {}, $empty_state, $empty_producer );
        }
        my $empty_calls_ticks = empty_call_count() - $empty_calls_before;
        ok( $empty_calls_ticks >= 2,
            'premise: collectors ticks ran flagged empty before the new tab subscribed' );
        my $flag_at_subscribe = -e $empty_flag;
        Developer::Dashboard::WebSocket::_route_subscription(
            $route_cfg, $empty_state, $empty_b, 'ws:collectors', undef, undef, undef );
        my $subscription_met_empty =
          subscription_call_count($empty_subscribe_calls) > $empty_subscribe_before;
        ok( $flag_at_subscribe && -e $empty_flag && $subscription_met_empty,
            'premise: the new tab subscription reached the flagged-empty builder' );
        my $a_before_recovery = picture_rows(
            map { JSON::XS->new->encode($_) } @{ $empty_frames{ $empty_a->{fd} } || [] } );
        ok( join( ',', sort keys %{$a_before_recovery} ) eq 'alpha,beta',
            'tab A retains its full set during the flagged empty window' );
        unlink $empty_flag;
        $empty_producer->{last_check} = time() - 1;
        Developer::Dashboard::WebSocket::_tick_collectors( {}, $empty_state, $empty_producer );
        my $late_rows = picture_rows(
            map { JSON::XS->new->encode($_) } @{ $empty_frames{ $empty_b->{fd} } || [] } );
        ok( join( ',', sort keys %{$late_rows} ) eq 'alpha,beta'
              && ( $late_rows->{alpha}{status} // '' ) eq $ICON{$recovery}
              && defined $late_rows->{beta}{status},
            'a tab subscribing during the empty window converges to the full real set, rows unchanged' );
        my @a_wipe_frames = grep {
            ref $_->{payload} eq 'HASH'
              && ref $_->{payload}{hash} eq 'HASH'
              && ( !exists $_->{payload}{hash}{alpha} || !exists $_->{payload}{hash}{beta} )
        } @{ $empty_frames{ $empty_a->{fd} } || [] };
        my $a_final = picture_rows(
            map { JSON::XS->new->encode($_) } @{ $empty_frames{ $empty_a->{fd} } || [] } );
        ok( !@a_wipe_frames && join( ',', sort keys %{$a_final} ) eq 'alpha,beta'
              && ( $a_final->{alpha}{status} // '' ) eq $ICON{$recovery},
            'tab A receives no empty or partial snapshot and converges across the subscribe-during-empty window' )
          or diag 'tab A wipe frames: ' . join( ' | ', map { JSON::XS->new->encode($_) } @a_wipe_frames );
    }

    # B1b. A first empty baseline must not let a later empty builder
    # tick wipe the rows a second subscriber received. Also keep a
    # snapshot debt when a subscriber meets an empty payload but the
    # cached full payload is absent.
    {
        my $early_empty_state = {
            cfg => $route_cfg, clients => {}, producers => {}, status_host => $direct_status_host,
        };
        my %early_empty_frames;
        my $early_a = { fd => 82041, out => '', subs => {}, peer_is_loopback => 1 };
        my $early_b = { fd => 82042, out => '', subs => {}, peer_is_loopback => 1 };
        my $early_c = { fd => 82043, out => '', subs => {}, peer_is_loopback => 1 };
        $early_empty_state->{clients}{ $early_a->{fd} } = $early_a;
        $early_empty_state->{clients}{ $early_b->{fd} } = $early_b;
        $early_empty_state->{clients}{ $early_c->{fd} } = $early_c;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::WebSocket::_flush_client = sub {
                my ( $state, $client ) = @_;
                push @{ $early_empty_frames{ $client->{fd} } }, decode_queued_frames($client);
                $client->{out} = '';
                return;
            };
            write_file( $empty_flag, "empty\n" );
            Developer::Dashboard::WebSocket::_route_subscription(
                $route_cfg, $early_empty_state, $early_a, 'ws:collectors', undef, undef, undef );
            my $early_producer = $early_empty_state->{producers}{'ws:collectors'};
            my $early_baseline = picture_rows(
                map { JSON::XS->new->encode($_) } @{ $early_empty_frames{ $early_a->{fd} } || [] } );
            is( scalar keys %{$early_baseline}, 0,
                'premise: first subscriber receives the empty baseline while the builder is flagged empty' );
            my $received_empty_snapshot = grep {
                ref $_->{payload} eq 'HASH'
                  && ref $_->{payload}{hash} eq 'HASH'
                  && !keys %{ $_->{payload}{hash} }
            } @{ $early_empty_frames{ $early_a->{fd} } || [] };
            ok( $received_empty_snapshot,
                'first subscriber receives an actual empty snapshot frame' );

            unlink $empty_flag;
            Developer::Dashboard::WebSocket::_route_subscription(
                $route_cfg, $early_empty_state, $early_b, 'ws:collectors', undef, undef, undef );
            my $b_rows = picture_rows(
                map { JSON::XS->new->encode($_) } @{ $early_empty_frames{ $early_b->{fd} } || [] } );
            is( join( ',', sort keys %{$b_rows} ), 'alpha,beta',
                'premise: second subscriber receives real rows against the empty shared baseline' );

            write_file( $empty_flag, "empty\n" );
            my $b_frames_before_empty_resubscribe = scalar @{ $early_empty_frames{ $early_b->{fd} } || [] };
            Developer::Dashboard::WebSocket::_route_subscription(
                $route_cfg, $early_empty_state, $early_b, 'ws:collectors', undef, undef, undef );
            is( scalar @{ $early_empty_frames{ $early_b->{fd} } || [] }, $b_frames_before_empty_resubscribe,
                'empty resubscribe with visible collectors does not wipe a tab on an empty shared baseline' );
            ok( $early_producer->{owed_snapshot},
                'empty resubscribe on an empty shared baseline keeps the full snapshot owed' );

            my $a_frames_before_empty_tick = scalar @{ $early_empty_frames{ $early_a->{fd} } || [] };
            my $b_frames_before_empty_tick = scalar @{ $early_empty_frames{ $early_b->{fd} } || [] };
            $early_producer->{last_check} = time() - 1;
            Developer::Dashboard::WebSocket::_tick_collectors( {}, $early_empty_state, $early_producer );
            is( scalar @{ $early_empty_frames{ $early_a->{fd} } || [] }, $a_frames_before_empty_tick,
                'empty tick does not broadcast a wipe to the first subscriber' );
            is( scalar @{ $early_empty_frames{ $early_b->{fd} } || [] }, $b_frames_before_empty_tick,
                'empty tick does not wipe rows delivered to the second subscriber' );
            ok( $early_producer->{owed_snapshot},
                'empty tick preserves the full snapshot debt after an empty shared baseline' );
            unlink $empty_flag;
            $early_producer->{last_check} = time() - 1;
            Developer::Dashboard::WebSocket::_tick_collectors( {}, $early_empty_state, $early_producer );
            my $a_recovered = picture_rows(
                map { JSON::XS->new->encode($_) } @{ $early_empty_frames{ $early_a->{fd} } || [] } );
            my $b_recovered = picture_rows(
                map { JSON::XS->new->encode($_) } @{ $early_empty_frames{ $early_b->{fd} } || [] } );
            is( join( ',', sort keys %{$a_recovered} ), 'alpha,beta',
                'first subscriber receives the full set after the empty baseline recovers' );
            is( join( ',', sort keys %{$b_recovered} ), 'alpha,beta',
                'second subscriber retains the full set after the empty baseline recovers' );

            $early_producer->{last_payload} = undef;
            write_file( $empty_flag, "empty\n" );
            Developer::Dashboard::WebSocket::_route_subscription(
                $route_cfg, $early_empty_state, $early_c, 'ws:collectors', undef, undef, undef );
            ok( $early_producer->{owed_snapshot},
                'missing cached payload records a full snapshot debt for the new subscriber' );
            unlink $empty_flag;
            $early_producer->{last_check} = time() - 1;
            Developer::Dashboard::WebSocket::_tick_collectors( {}, $early_empty_state, $early_producer );
            my $c_recovered = picture_rows(
                map { JSON::XS->new->encode($_) } @{ $early_empty_frames{ $early_c->{fd} } || [] } );
            is( join( ',', sort keys %{$c_recovered} ), 'alpha,beta',
                'new subscriber receives full rows after an absent cached payload recovers' );
        }
    }

    # B1a. Exercise the production subscription and tick handlers
    # synchronously: baseline snapshot to A, flip alpha, route B's
    # subscription, flip alpha back, then run the next tick. The
    # transient-before-tick order is pinned, while B's intermediate
    # snapshot is left to the implementation.
    my $flip_target = $recovery eq 'ok' ? 'error' : 'ok';
    flip_alpha($recovery);
    my $route_state = {
        cfg         => $route_cfg,
        clients     => {},
        producers   => {},
        status_host => $direct_status_host,
    };
    my %direct_frames;
    my $direct_a = { fd => 82001, out => '', subs => {}, peer_is_loopback => 1 };
    my $direct_b = { fd => 82002, out => '', subs => {}, peer_is_loopback => 1 };
    $route_state->{clients}{ $direct_a->{fd} } = $direct_a;
    $route_state->{clients}{ $direct_b->{fd} } = $direct_b;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_flush_client = sub {
            my ( $state, $client ) = @_;
            push @{ $direct_frames{ $client->{fd} } }, decode_queued_frames($client);
            $client->{out} = '';
            return;
        };
        Developer::Dashboard::WebSocket::_route_subscription(
            $route_cfg, $route_state, $direct_a, 'ws:collectors', undef, undef, undef );
        my $baseline = alpha_status_in(
            map { JSON::XS->new->encode($_) } @{ $direct_frames{ $direct_a->{fd} } || [] } );
        is( $baseline, $ICON{$recovery},
            'premise: tab A receives the standing baseline before the transient move' );

        flip_alpha($flip_target);
        my $transient_record = $indicators->get_indicator('alpha');
        is( $transient_record && $transient_record->{status}, $flip_target,
            'premise: the indicator store holds the transient row before B subscribes' );
        Developer::Dashboard::WebSocket::_route_subscription(
            $route_cfg, $route_state, $direct_b, 'ws:collectors', undef, undef, undef );
        my $producer = $route_state->{producers}{'ws:collectors'};

        flip_alpha($recovery);
        my $a_frames_before_tick = scalar @{ $direct_frames{ $direct_a->{fd} } || [] };
        my $b_frames_before_tick = scalar @{ $direct_frames{ $direct_b->{fd} } || [] };
        my $tick_second = time();
        $producer->{last_check} = $tick_second - 2;
        Developer::Dashboard::WebSocket::_tick_collectors( {}, $route_state, $producer );
        my @a_all_frames = @{ $direct_frames{ $direct_a->{fd} } || [] };
        my @b_all_frames = @{ $direct_frames{ $direct_b->{fd} } || [] };
        my @a_tick_frames = $a_frames_before_tick < @a_all_frames
          ? @a_all_frames[ $a_frames_before_tick .. $#a_all_frames ]
          : ();
        my @b_tick_frames = $b_frames_before_tick < @b_all_frames
          ? @b_all_frames[ $b_frames_before_tick .. $#b_all_frames ]
          : ();
        is( alpha_status_in( map { JSON::XS->new->encode($_) } @a_tick_frames ), $ICON{$recovery},
            'tab A receives the reverted alpha row from the production tick' );
        is( alpha_status_in( map { JSON::XS->new->encode($_) } @b_tick_frames ), $ICON{$recovery},
            'tab B receives the reverted alpha row from the production tick' );
        my $a_final = picture_rows(
            map { JSON::XS->new->encode($_) } @{ $direct_frames{ $direct_a->{fd} } || [] } );
        my $b_final = picture_rows(
            map { JSON::XS->new->encode($_) } @{ $direct_frames{ $direct_b->{fd} } || [] } );
        ok( join( ',', sort keys %{$a_final} ) eq 'alpha,beta'
              && ( $a_final->{alpha}{status} // '' ) eq $ICON{$recovery}
              && defined $a_final->{beta}{status},
            'tab A keeps the full collector picture with the reverted alpha status' );
        ok( join( ',', sort keys %{$b_final} ) eq 'alpha,beta'
              && ( $b_final->{alpha}{status} // '' ) eq $ICON{$recovery}
              && defined $b_final->{beta}{status},
            'tab B keeps the full collector picture with the reverted alpha status' );
        ok( $producer->{last_check} >= $tick_second,
            'the production tick ran after the transient row reverted' );
    }

    # B1b. Route a subscription while the real payload builder throws,
    # then clear the throw and run the production tick. This keeps the
    # failure-before-tick ordering while removing scheduler timing.
    {
        my $throw_state = {
            cfg => $route_cfg, clients => {}, producers => {}, status_host => $direct_status_host,
        };
        my %throw_frames;
        my $throw_a = { fd => 82101, out => '', subs => {}, peer_is_loopback => 1 };
        my $throw_b = { fd => 82102, out => '', subs => {}, peer_is_loopback => 1 };
        $throw_state->{clients}{ $throw_a->{fd} } = $throw_a;
        $throw_state->{clients}{ $throw_b->{fd} } = $throw_b;
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_flush_client = sub {
            my ( $state, $client ) = @_;
            push @{ $throw_frames{ $client->{fd} } }, decode_queued_frames($client);
            $client->{out} = '';
            return;
        };
        Developer::Dashboard::WebSocket::_route_subscription(
            $route_cfg, $throw_state, $throw_a, 'ws:collectors', undef, undef, undef );
        my $throw_producer = $throw_state->{producers}{'ws:collectors'};
        ok( ref($throw_producer->{last_payload}) eq 'HASH'
              && join( ',', sort keys %{ $throw_producer->{last_rows} } ) eq 'alpha,beta',
            'premise: a valid full collector snapshot is cached before the builder throws' );
        write_file( $throw_flag, "throw\n" );
        my $throw_direct = !eval {
            Developer::Dashboard::Web::App::_page_status_payload( {}, \my $tu, 0 ); 1 };
        ok( $throw_direct && $@ =~ /issue548 flagged builder throw/,
            'premise: the flagged builder throws' );
        my $throw_before = throw_call_count();
        my @throw_warnings;
        {
            local $SIG{__WARN__} = sub { push @throw_warnings, @_ };
            Developer::Dashboard::WebSocket::_route_subscription(
                $route_cfg, $throw_state, $throw_b, 'ws:collectors', undef, undef, undef );
        }
        my $throw_after = throw_call_count();
        my $throw_cached_rows = picture_rows(
            map { JSON::XS->new->encode($_) } @{ $throw_frames{ $throw_b->{fd} } || [] } );
        ok( $throw_after > $throw_before
              && join( ',', sort keys %{$throw_cached_rows} ) eq 'alpha,beta',
            'premise: B subscription receives the valid cached snapshot while the builder throws' );
        like( join( '', @throw_warnings ), qr/issue548 flagged builder throw/,
            'the subscription builder failure remains visible' );
        ok( $throw_producer->{owed_snapshot},
            'the production route records a snapshot debt across the throw' );
        unlink $throw_flag or die "cannot remove $throw_flag: $!";
        $throw_producer->{last_check} = time() - 1;
        Developer::Dashboard::WebSocket::_tick_collectors( {}, $throw_state, $throw_producer );
        my $throw_rows = sub {
            return picture_rows(
                map { JSON::XS->new->encode($_) } @{ $throw_frames{ $throw_b->{fd} } || [] } );
        };
        my $rows = $throw_rows->();
        ok( join( ',', sort keys %{$rows} ) eq 'alpha,beta'
              && ( $rows->{alpha}{status} // '' ) eq $ICON{$recovery}
              && defined $rows->{beta}{status},
            'a tab subscribing during the builder throw converges after the next production tick' );
        ok( !$throw_producer->{owed_snapshot},
            'the production tick pays the snapshot debt after recovery' );
    }

    # B2. Route a new-set snapshot to C before the next production tick,
    # then verify A converges to the same collector set on that tick.
    # The following live tests still cover legitimate hidden and deleted
    # projections through the running server.
    my @standing = qw(alpha beta);
    {
        my $set_state = {
            cfg => $route_cfg, clients => {}, producers => {}, status_host => $direct_status_host,
        };
        my %set_frames;
        my $set_a = { fd => 82201, out => '', subs => {}, peer_is_loopback => 1 };
        my $set_c = { fd => 82203, out => '', subs => {}, peer_is_loopback => 1 };
        $set_state->{clients}{ $set_a->{fd} } = $set_a;
        $set_state->{clients}{ $set_c->{fd} } = $set_c;
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_flush_client = sub {
            my ( $state, $client ) = @_;
            push @{ $set_frames{ $client->{fd} } }, decode_queued_frames($client);
            $client->{out} = '';
            return;
        };
        Developer::Dashboard::WebSocket::_route_subscription(
            $route_cfg, $set_state, $set_a, 'ws:collectors', undef, undef, undef );
        ok( carries_set( [qw(alpha beta)],
                map { JSON::XS->new->encode($_) } @{ $set_frames{ $set_a->{fd} } || [] } ),
            'premise: tab A holds the baseline collector set before configuration changes' );
        push @standing, 'gamma';
        save_collectors(@standing);
        Developer::Dashboard::WebSocket::_route_subscription(
            $route_cfg, $set_state, $set_c, 'ws:collectors', undef, undef, undef );
        my @c_snapshot = map { JSON::XS->new->encode($_) }
          @{ $set_frames{ $set_c->{fd} } || [] };
        ok( carries_set( \@standing, @c_snapshot ),
            'premise: tab C snapshot carries the new set before the production tick' );
        ok( !carries_name( 'gamma',
                map { JSON::XS->new->encode($_) } @{ $set_frames{ $set_a->{fd} } || [] } ),
            'premise: tab A has not received the added collector before C subscribes' );
        my $set_producer = $set_state->{producers}{'ws:collectors'};
        ok( $set_producer->{owed_snapshot},
            'premise: the production route records snapshot debt for the new set' );
        $set_producer->{last_check} = time() - 1;
        Developer::Dashboard::WebSocket::_tick_collectors( {}, $set_state, $set_producer );
        my @a_converged = map { JSON::XS->new->encode($_) }
          @{ $set_frames{ $set_a->{fd} } || [] };
        ok( carries_set( \@standing, @a_converged ),
            'tab A converges to the new collector set on the next production tick' );
        ok( !$set_producer->{owed_snapshot},
            'the production tick pays the new-set snapshot debt' );
    }

    Developer::Dashboard::GoRoutine::channel( close => $route_registry_channel );
    save_hidden_collectors(@standing);
    my @hidden_rows = wait_frames( $a, 8, sub { carries_set( [], @_ ) } );
    ok( carries_set( [], @hidden_rows ),
        'a successful empty projection for hidden collectors reaches existing tabs' )
      or diag collectors_failure_diag( 'hidden projection', \@hidden_rows );
    save_visible_collectors(@standing);
    my @visible_again = wait_frames( $a, 8, sub { carries_set( \@standing, @_ ) } );
    ok( carries_set( \@standing, @visible_again ),
        'restoring visible collectors delivers the full status set' )
      or diag collectors_failure_diag( 'visible projection restored', \@visible_again );

    $config->save_global( { %{ $config->load_global }, collectors => [undef] } );
    ok( Developer::Dashboard::WebSocket::_collectors_visible_configured(
            { status_host => { config => $config } } ),
        'a malformed collector declaration from real config cannot authorise an empty projection' );
    {
        package Local::Issue548MalformedCollectorConfig;
        # indicator_collector_config_valid()
        # Simulates a validated config whose projected collector array has
        # malformed entries, so the visibility guard must inspect job shape.
        # Input: none.
        # Output: true.
        sub indicator_collector_config_valid { return 1 }

        # indicator_collectors()
        # Supplies undefined and nameless entries to the visibility guard.
        # Input: none.
        # Output: array reference of malformed collector jobs.
        sub indicator_collectors {
            return [ undef, { name => '', indicator => { prompt_visible => 1 } } ];
        }
    }
    my $malformed_job_config = bless {}, 'Local::Issue548MalformedCollectorConfig';
    my $malformed_job_visible = eval {
        Developer::Dashboard::WebSocket::_collectors_visible_configured(
            { status_host => { config => $malformed_job_config, prompt => { indicators => $indicators } } } );
    };
    ok( !$@, 'malformed collector job entries are skipped without dereference errors' );
    ok( !$malformed_job_visible,
        'nameless collector jobs do not count as visible configured collectors' );
    my ($bad_config_client) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $bad_config_client, 'ws:collectors' );
    my @bad_config_frames = wait_frames( $bad_config_client, 8, sub {
        carries_set( \@standing, @_ );
    } );
    ok( carries_set( \@standing, @bad_config_frames ),
        'a subscription during malformed config retains the standing managed rows' )
      or diag 'frames for malformed config: ' . join( ' | ', @bad_config_frames );
    close $bad_config_client;
    save_collectors(@standing);

    my @shrunk = grep { $_ ne 'beta' } @standing;
    save_collectors(@shrunk);
    my @deleted = wait_frames( $a, 8, sub { carries_set( \@shrunk, @_ ) } );
    ok( carries_set( \@shrunk, @deleted ),
        'guard: one collector deleted through config, tab A converges to the shrunk set' )
      or diag collectors_failure_diag( 'one collector deleted', \@deleted );
    save_collectors();
    my @all_gone = wait_frames( $a, 8, sub { carries_set( [], @_ ) } );
    ok( carries_set( [], @all_gone ),
        'all collectors deleted through config, tab A converges to truly empty' )
      or diag collectors_failure_diag( 'all collectors deleted', \@all_gone );
    $config->save_global( { %{ $config->load_global }, collectors => [undef] } );
    my ($malformed_empty_client) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $malformed_empty_client, 'ws:collectors' );
    my @malformed_empty_frames = wait_frames( $malformed_empty_client, 4,
        sub { carries_set( [], @_ ) || carries_name( 'alpha', @_ ) } );
    ok( carries_set( [], @malformed_empty_frames ),
        'malformed configuration retains a previously valid empty projection' )
      or diag 'frames for malformed empty projection: ' . join( ' | ', @malformed_empty_frames );
    close $malformed_empty_client;
    my $macmenu_job = {
        name => 'macmenu-test', command => q{perl -e "print 1"}, cwd => 'home',
        interval => 60,
        indicator => { name => 'macmenu-test', icon => 'M', macmenu => 1 },
    };
    $config->save_global( { %{ $config->load_global }, collectors => [$macmenu_job] } );
    $indicators->sync_collectors( $config->indicator_collectors );
    my $visible_on_platform = Developer::Dashboard::WebSocket::_collectors_visible_configured(
        { status_host => { config => $config, prompt => { indicators => $indicators } } } );
    is( $visible_on_platform, $^O eq 'darwin' ? 0 : 1,
        'the empty projection guard uses native platform macmenu visibility' );
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::IndicatorStore::list_indicators = sub { return; };
        ok( Developer::Dashboard::WebSocket::_collectors_visible_configured(
                { status_host => { config => $config, prompt => { indicators => $indicators } } } ),
            'missing managed indicator inventory cannot authorise an empty projection' );
    }
    my $macmenu_status = File::Spec->catfile(
        $paths->indicator_dir('macmenu-test'), 'status.json' );
    my $macmenu_original;
    {
        open my $macmenu_fh, '<', $macmenu_status
          or die "cannot read $macmenu_status: $!";
        local $/;
        $macmenu_original = <$macmenu_fh>;
        close $macmenu_fh;
    }
    my $isolated_status_root = File::Spec->catdir( $home, 'isolated-indicator-root' );
    my $isolated_status_dir = File::Spec->catdir( $isolated_status_root, 'macmenu-test' );
    make_path($isolated_status_dir);
    my $isolated_status = File::Spec->catfile( $isolated_status_dir, 'status.json' );
    write_file( $isolated_status, "this is not json\n" );
    my $isolated_indicator_store = bless {
        paths => bless( { roots => [$isolated_status_root] }, 'Local::Issue548RootPath' ),
    }, 'Developer::Dashboard::IndicatorStore';
    ok( !defined $isolated_indicator_store->_read_indicator_file_uncached($isolated_status),
        'isolated malformed status fixture is invalid JSON' );
    ok( !Developer::Dashboard::WebSocket::_collectors_visible_configured(
            { status_host => { config => $config, prompt => { indicators => $isolated_indicator_store } } } ),
        'a corrupt indicator record does not turn a broken payload into a retained snapshot' );
    my $visible_job = {
        name => 'visible-test', command => q{perl -e "print 1"}, cwd => 'home',
        interval => 60,
        indicator => { name => 'visible-test', icon => 'V' },
    };
    $config->save_global( { %{ $config->load_global }, collectors => [ $macmenu_job, $visible_job ] } );
    $indicators->sync_collectors( $config->indicator_collectors );
    write_file( $macmenu_status, "this is not json\n" );
    ok( Developer::Dashboard::WebSocket::_collectors_visible_configured(
            { status_host => { config => $config, prompt => { indicators => $indicators } } } ),
        'a later visible collector keeps a corrupt earlier collector from authorising an empty projection' );
    write_file( $macmenu_status, $macmenu_original );
    {
        package Local::Issue548RootPath;
        # indicators_roots()
        # Returns the ordered roots used by the isolated status-record proofs.
        # Input: no additional arguments.
        # Output: list of test indicator root paths.
        sub indicators_roots { return @{ $_[0]->{roots} } }
    }
    my @status_roots = map { File::Spec->catdir( $skill_dir, 'roots', $_ ) }
      qw(issue548-near issue548-home);
    make_path(@status_roots);
    my $root_store = bless {
        paths => bless( { roots => \@status_roots }, 'Local::Issue548RootPath' ),
    }, 'Developer::Dashboard::IndicatorStore';

    my $different_indicator_job = {
        name => 'issue548-job-name', command => q{perl -e "print 1"}, cwd => 'home',
        interval => 60,
        indicator => { name => 'issue548-configured-indicator', icon => 'D' },
    };
    $config->save_global( { %{ $config->load_global }, collectors => [$different_indicator_job] } );
    my $different_indicator_status = File::Spec->catfile(
        $status_roots[0], 'issue548-configured-indicator', 'status.json' );
    make_path( File::Spec->catdir( $status_roots[0], 'issue548-configured-indicator' ) );
    write_file( $different_indicator_status, "this is not json\n" );
    ok( -f $different_indicator_status
          && !defined $root_store->_read_indicator_file_uncached($different_indicator_status),
        'configured indicator fixture remains malformed in isolated roots' );
    my $different_indicator_error = Developer::Dashboard::WebSocket::_invalid_collector_status_record(
        { config => $config, prompt => { indicators => $root_store } } );
    like( $different_indicator_error // '', qr/malformed indicator status.*issue548-job-name/,
        'status validation checks the configured indicator name when it differs from the job name' )
      or diag 'configured indicator error: ' . ( $different_indicator_error // 'none' );
    my $different_indicator_visible =
      Developer::Dashboard::WebSocket::_collectors_visible_configured(
        { status_host => { config => $config, prompt => { indicators => $root_store } } } );
    ok( !$different_indicator_visible,
        'visibility guard finds a corrupt status at the configured indicator name' )
      or diag 'invalid record: ' . ( $different_indicator_error // 'none' )
      . '; configured record path exists: ' . ( -e $different_indicator_status ? 'yes' : 'no' )
      . '; indicator roots: ' . join( ', ', $paths->indicators_roots );
    unlink $different_indicator_status
      or die "cannot remove $different_indicator_status: $!";
    my $root_job = {
        name => 'issue548-root-precedence', command => q{perl -e "print 1"}, cwd => 'home',
        interval => 60,
        indicator => { name => 'issue548-root-precedence', icon => 'P' },
    };
    $config->save_global( { %{ $config->load_global }, collectors => [$root_job] } );
    my $near_status = File::Spec->catfile(
        $status_roots[0], 'issue548-root-precedence', 'status.json' );
    my $home_status = File::Spec->catfile(
        $status_roots[1], 'issue548-root-precedence', 'status.json' );
    make_path( File::Spec->catdir( $status_roots[0], 'issue548-root-precedence' ) );
    make_path( File::Spec->catdir( $status_roots[1], 'issue548-root-precedence' ) );
    write_file( $near_status, "{}\n" );
    write_file( $home_status, "this is not json\n" );
    my $shadowed_corruption = Developer::Dashboard::WebSocket::_invalid_collector_status_record(
        { config => $config, prompt => { indicators => $root_store } } );
    ok( !defined $shadowed_corruption,
        'a corrupt lower-priority status copy does not invalidate a nearer valid record' );
    write_file( $near_status, "this is not json\n" );
    write_file( $home_status, "{}\n" );
    my $winning_corruption = Developer::Dashboard::WebSocket::_invalid_collector_status_record(
        { config => $config, prompt => { indicators => $root_store } } );
    like( $winning_corruption // '', qr/malformed indicator status/,
        'a malformed nearer status is rejected before a valid inherited copy' );
    unlink $near_status or die "cannot remove $near_status: $!";
    unlink $home_status or die "cannot remove $home_status: $!";
    $config->save_global( { %{ $config->load_global }, collectors => [$macmenu_job] } );
    my $macmenu_record_name = $macmenu_job->{indicator}{name} // $macmenu_job->{name};
    my $isolated_macmenu_status = File::Spec->catfile(
        $status_roots[0], $macmenu_record_name, 'status.json' );
    make_path( File::Spec->catdir( $status_roots[0], $macmenu_record_name ) );
    write_file( $isolated_macmenu_status, "this is not json\n" );
    ok( -f $isolated_macmenu_status
          && !defined $root_store->_read_indicator_file_uncached($isolated_macmenu_status),
        'macmenu validation fixture remains malformed in isolated roots' );
    my $macmenu_validation_error = Developer::Dashboard::WebSocket::_invalid_collector_status_record(
        { config => $config, prompt => { indicators => $root_store } } );
    if ( $^O eq 'darwin' ) {
        ok( !defined $macmenu_validation_error,
            'a running macmenu collector moved to the macOS menu is not page-status validated' );
    }
    else {
        like( $macmenu_validation_error // '', qr/malformed indicator status/,
            'a macmenu collector visible on this non-macOS platform is status validated' );
    }
    unlink $isolated_macmenu_status
      or die "cannot remove $isolated_macmenu_status: $!";
    write_file( $macmenu_status, $macmenu_original );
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
    {
        my ( $env, $closing, $raw ) = run_case('missing-interpreter');
        ok( grep( { ( $_->{kind} // '' ) eq 'output'
                  && ( $_->{payload} // '' ) =~ /exec|interpreter/i } @{$env} ),
            'a non-Perl exec launch failure is visible in the output stream' );
        ok( $closing
              && $closing->{payload} =~ /failed with exit code 127/
              && ( $closing->{exit_code} // -1 ) == 127
              && exists $closing->{signal} && !defined $closing->{signal},
            'a non-Perl exec launch failure closes with a non-zero status' )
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

# A native exit-status read that throws must stay an unknown status all the
# way through the command tick and the closing envelope. The exact envelope
# is passed to the JavaScript driver below so the client judges this server
# output, not a separately assembled example.
my $native_failure_wire;
{
    my $pid = 987654320;
    my $reads = 0;
    my $warning = '';
    my $client = {};
    my $producer = {
        kind            => 'cmd',
        command         => 'ws548.native-read-failure',
        name            => 'ws548.native-read-failure',
        identity        => 'native-read-failure',
        run_id          => 'issue548-native-read-failure',
        subscribers     => { test => $client },
        pid             => $pid,
        offset          => 0,
        exit_seen_at    => Time::HiRes::time() - 3,
        output_moved_at => Time::HiRes::time() - 3,
        partial         => '',
    };
    no warnings qw(redefine once);
    local $^O = 'MSWin32';
    local *Developer::Dashboard::WebSocket::is_windows = sub { 1 };
    local *Developer::Dashboard::WebSocket::process_exited = sub { 1 };
    local *Developer::Dashboard::WebSocket::_poll_tail = sub { return; };
    local *Developer::Dashboard::WebSocket::_queue_text = sub {
        $native_failure_wire = $_[1];
        return;
    };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return; };
    local *Developer::Dashboard::WebSocket::_collect_ended_producer = sub { return 0; };
    local *Developer::Dashboard::WebSocket::_detach_all = sub { return; };
    local *Developer::Dashboard::WebSocket::_close_producer_files = sub { return; };
    local *Developer::Dashboard::WebSocket::_forget_producer = sub { return; };
    local *Developer::Dashboard::GoRoutine::process_exit_code = sub {
        $reads++;
        die "synthetic native exit-status read failure\n";
    };
    local $SIG{__WARN__} = sub { $warning .= join '', @_ };

    Developer::Dashboard::GoRoutine::_keep_spawn_handle($pid);
    Developer::Dashboard::WebSocket::_tick_command( {}, {}, $producer );

    my $closing = eval { $JSON->decode($native_failure_wire) };
    ok( $reads == 1 && $warning =~ /synthetic native exit-status read failure/,
        'native exit-status exception is logged during the command tick' );
    ok( $closing && ( $closing->{kind} // '' ) eq 'closing'
          && ( $closing->{payload} // '' ) eq
            "Command 'ws548.native-read-failure' finished - exit status could not be read, stream ended"
          && exists $closing->{exit_code} && !defined $closing->{exit_code}
          && exists $closing->{signal} && !defined $closing->{signal},
        'native exit-status exception produces a closing envelope with both fields null' )
      or diag( defined $native_failure_wire ? $native_failure_wire : 'no closing envelope captured' );
    is( Developer::Dashboard::GoRoutine::release_child($pid), 1,
        'the synthetic native child registry entry is released after the pin' );
}

# D. The JS half, fake transport, fields alone deciding.
SKIP: {
    skip 'node is not available on this leg: JS cells NOT judged here', 17 if !command_in_path('node');
    my $driver  = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-run-command-exit-driver.js' );
    my $libfile = File::Spec->catfile( $Bin, '..', 'share', 'public', 'js', 'websocket.js' );
    my $wirefile = File::Spec->catfile( $home, 'native-read-failure-wire.json' );
    write_file( $wirefile, $native_failure_wire // '' );
    my ( $out, $err, $driver_exit ) = capture {
        system( 'node', $driver, $libfile, $wirefile );
    };
    my %obs;
    for my $line ( split /\n/, $out // '' ) {
        next if $line !~ /^OBS (\S+) (\{.*\})$/;
        my $obj = eval { $JSON->decode($2) };
        $obs{$1} = $obj if $obj;
    }
    ok( $driver_exit == 0 && $obs{done} && $obs{done}{ok},
        'the JS driver ran clean' )
      or diag "driver exit: $driver_exit; stdout: $out; stderr: $err";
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
    $c = $obs{nativeReadFailureWire} || {};
    $r = $c->{rejected} || {};
    ok( $c->{settles} == 1 && !defined $c->{resolved}
          && ( $r->{kind} // '' ) eq 'error'
          && ( $r->{message} // '' ) =~ /exit status could not be read/
          && !$r->{hasExitCode} && !$r->{hasSignal}
          && ( $r->{output} // '' ) eq "alpha one\nalpha two",
        'JS: the native-read exception closing rejects error without inventing status fields' )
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

# Q 19 Dec: an unknown Windows read must not be cached as final.
# Normal closing calls this once and forgets the producer, but
# the producer tick is guarded: a die after capture leaves the
# record standing for a later tick, whose retry must read again.
{
    my @answers = ( undef, 7 );
    my $reads = 0;
    no warnings qw(redefine once);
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

SKIP: {
    skip 'the retained native process handle is a Windows behaviour', 2
      if $^O ne 'MSWin32';
    my $fast_pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'exit 23' ], { job_object => 1 } );
    my $fast_exit_code;
    for ( 1 .. 200 ) {
        $fast_exit_code = Developer::Dashboard::GoRoutine::child_exit_code($fast_pid);
        last if defined $fast_exit_code;
        Time::HiRes::sleep(0.01);
    }
    is( $fast_exit_code, 23,
        'a fast Windows child keeps its exit code through spawn registration' );
    is( Developer::Dashboard::GoRoutine::release_child($fast_pid), 1,
        'the fast Windows child releases its retained native handle' );
}

SKIP: {
    skip 'public close_job with no Job Object is a Windows behaviour', 3
      if $^O ne 'MSWin32';
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'exit 23' ], { job_object => 0 } );
    my $closed = Developer::Dashboard::GoRoutine::close_job($pid);
    is( $closed, 0,
        'close_job returns zero when the spawned child has no Job Object' );
    my $fast_exit_code;
    for ( 1 .. 200 ) {
        $fast_exit_code = Developer::Dashboard::GoRoutine::child_exit_code($pid);
        last if defined $fast_exit_code;
        Time::HiRes::sleep(0.01);
    }
    is( $fast_exit_code, 23,
        'close_job without a Job Object preserves the retained process exit code' );
    is( Developer::Dashboard::GoRoutine::wait_process($pid), 23,
        'the ordinary wait path collects the child after close_job returned zero' );
}

# A native Windows exit-status API failure must become an explicit unknown
# status for the WebSocket protocol, without escaping as an exception.
{
    my $pid = 987654321;
    my $reads = 0;
    my $warning = '';
    no warnings qw(redefine once);
    local $^O = 'MSWin32';
    local *Developer::Dashboard::GoRoutine::process_exit_code = sub {
        $reads++;
        die "synthetic native exit-status read failure\n";
    };
    local $SIG{__WARN__} = sub { $warning .= join '', @_ };
    Developer::Dashboard::GoRoutine::_keep_spawn_handle($pid);
    my $code;
    my $exception = '';
    {
        local $@;
        eval { $code = Developer::Dashboard::GoRoutine::child_exit_code($pid) };
        $exception = $@;
    }
    ok( !defined $code && $reads == 1 && !$exception
          && $warning =~ /synthetic native exit-status read failure/,
        'native exit-status failure is logged and returned as unknown, not thrown' );
    is( Developer::Dashboard::GoRoutine::release_child($pid), 1,
        'the direct native-read pin releases its synthetic child registry entry' );
}

# Malformed collector configuration keeps the last valid managed projection,
# while current unmanaged indicators continue to flow through status and chrome.
$config->save_global( { %{ $config->load_global }, collectors => \@jobs } );
my $status_host = bless {
    config => $config,
    prompt => { indicators => $indicators },
}, 'Developer::Dashboard::Web::App';
my @order_jobs;
for my $name (qw(alpha beta)) {
    my %job = %{ $job_by{$name} };
    my %indicator = %{ $job{indicator} || {} };
    $indicator{priority} = $name eq 'alpha' ? 10 : 20;
    $job{indicator} = \%indicator;
    push @order_jobs, \%job;
}
$config->save_global( { %{ $config->load_global }, collectors => \@order_jobs } );
$indicators->set_indicator(
    'issue548-unmanaged-order', icon => 'O', alias => 'order-live-unmanaged', priority => 1 );
my $ordered_valid = $status_host->_page_status_payload( \my $ordered_valid_unchanged, 0 );
my %order_names = map { $_ => 1 } qw(issue548-unmanaged-order alpha beta);
my @ordered_valid_names = map { $_->{prog} }
  grep { ref($_) eq 'HASH' && $order_names{ $_->{prog} // '' } }
  @{ $ordered_valid->{array} || [] };
is_deeply( \@ordered_valid_names, [ 'issue548-unmanaged-order', 'alpha', 'beta' ],
    'valid indicator inventory follows priority before the malformed-config fallback' );
$config->save_global( { %{ $config->load_global }, collectors => [undef] } );
my $ordered_malformed = $status_host->_page_status_payload( \my $ordered_malformed_unchanged, 0 );
my @ordered_malformed_names = map { $_->{prog} }
  grep { ref($_) eq 'HASH' && $order_names{ $_->{prog} // '' } }
  @{ $ordered_malformed->{array} || [] };
is_deeply( \@ordered_malformed_names, [ 'issue548-unmanaged-order', 'alpha', 'beta' ],
    'malformed config preserves the same priority order across managed and unmanaged indicators' );
unlink File::Spec->catfile( $paths->indicator_dir('issue548-unmanaged-order'), 'status.json' )
  or die 'cannot remove the issue548 ordering indicator status file: ' . $!;
$config->save_global( { %{ $config->load_global }, collectors => \@jobs } );
my $initial_status_unchanged = 0;
my $initial_status = $status_host->_page_status_payload( \$initial_status_unchanged, 0 );
ok( $initial_status && $initial_status->{hash}{alpha} && $initial_status->{hash}{beta},
    'premise: valid collector inventory is captured before malformed configuration' );
$indicators->set_indicator(
    'issue548-unmanaged-live', icon => 'U', alias => 'fresh-unmanaged-value' );
$config->save_global( { %{ $config->load_global }, collectors => [undef] } );
my $malformed_status_unchanged = 0;
my $malformed_status = $status_host->_page_status_payload( \$malformed_status_unchanged, 0 );
ok( $malformed_status && $malformed_status->{hash}{alpha} && $malformed_status->{hash}{beta},
    'malformed configuration retains the last valid managed collector rows' );
is( $malformed_status->{hash}{'issue548-unmanaged-live'}{alias} // '',
    'fresh-unmanaged-value',
    'system status merges a freshly read unmanaged indicator during malformed config' )
  or diag $JSON->encode( {
    current => $indicators->get_indicator('issue548-unmanaged-live'),
    inventory => [ $indicators->list_indicators ],
    returned => $malformed_status,
  } );
like( $status_host->_prompt_summary, qr/fresh-unmanaged-value/,
    'prompt summary renders a freshly read unmanaged indicator during malformed config' );
unlink File::Spec->catfile( $paths->indicator_dir('issue548-unmanaged-live'), 'status.json' )
  or die 'cannot remove the issue548 unmanaged indicator status file: ' . $!;
$config->save_global( { %{ $config->load_global }, collectors => [] } );
my $empty_projection_unchanged = 0;
$status_host->_page_status_payload( \$empty_projection_unchanged, 0 );
$indicators->set_indicator(
    'issue548-unmanaged-empty-live', icon => 'E', alias => 'empty-live-unmanaged' );
$indicators->set_indicator(
    'issue548-stale-managed', icon => 'S', alias => 'stale-managed',
    managed_by_collector => 1, collector_name => 'issue548-stale-managed' );
$config->save_global( { %{ $config->load_global }, collectors => [undef] } );
my $empty_fallback_unchanged = 0;
my $empty_fallback = $status_host->_page_status_payload( \$empty_fallback_unchanged, 0 );
ok( $empty_fallback && $empty_fallback->{hash}{'issue548-unmanaged-empty-live'},
    'a valid empty managed projection still merges a fresh unmanaged indicator' );
ok( !$empty_fallback->{hash}{'issue548-stale-managed'},
    'malformed configuration does not resurrect a stale managed record after a valid empty projection' );
for my $name (qw(issue548-unmanaged-empty-live issue548-stale-managed)) {
    unlink File::Spec->catfile( $paths->indicator_dir($name), 'status.json' )
      or die "cannot remove issue548 test indicator '$name': $!";
}
$config->save_global( { %{ $config->load_global }, collectors => \@jobs } );

# A closing frame must land before the producer pid is cleared. If
# broadcasting the close fails, the next command tick must retry it.
{
    my $exit_seen_at = Time::HiRes::time() - 3;
    my $producer = {
        pid             => 424242,
        command         => 'ws548.closing-retry',
        identity        => 'ws:cmd@ws548.closing-retry',
        offset          => 0,
        in_queue        => '',
        partial         => '',
        exit_seen_at    => $exit_seen_at,
        output_moved_at => $exit_seen_at,
    };
    my $state = { dirty => 0 };
    my $broadcasts = 0;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::process_exited = sub { return 1 };
        local *Developer::Dashboard::WebSocket::_poll_tail = sub { return };
        local *Developer::Dashboard::WebSocket::_capture_command_status = sub {
            return { exit_code => 0, signal => undef };
        };
        local *Developer::Dashboard::WebSocket::_broadcast = sub {
            $broadcasts++;
            die "closing broadcast failed\n" if $broadcasts == 1;
            return;
        };
        local *Developer::Dashboard::WebSocket::_collect_ended_producer = sub { return };
        local *Developer::Dashboard::WebSocket::_detach_all = sub { return };
        local *Developer::Dashboard::WebSocket::_close_producer_files = sub { return };
        local *Developer::Dashboard::WebSocket::_forget_producer = sub { return };
        my $first_finished = eval {
            Developer::Dashboard::WebSocket::_tick_command( { idle_seconds => 2 }, $state, $producer );
            1;
        };
        my $first_error = $@;
        ok( !$first_finished && $first_error =~ /closing broadcast failed/,
            'a failed closing broadcast remains visible to the command guard' );
        is( $producer->{pid}, 424242,
            'the producer pid remains available after a failed closing broadcast' );
        my $retry_finished = eval {
            Developer::Dashboard::WebSocket::_tick_command( { idle_seconds => 2 }, $state, $producer );
            1;
        };
        ok( $retry_finished, 'the next command tick retries and completes the closing broadcast' )
          or diag $@;
        is( $broadcasts, 2, 'the closing frame is attempted again on the next tick' );
        ok( !defined $producer->{pid}, 'the producer pid clears after the closing broadcast succeeds' );
    }
}

# Exercise status capture against a real exited POSIX child. A failed
# closing broadcast must leave the producer retryable after waitpid has
# captured the status.
SKIP: {
    skip 'the POSIX waitpid status path is not used on Windows', 5
      if $^O eq 'MSWin32';
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'exit 7' ], {} );
    my $exited = 0;
    for ( 1 .. 200 ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) {
            $exited = 1;
            last;
        }
        Time::HiRes::sleep(0.01);
    }
    ok( $exited, 'premise: the real child process has exited before status capture' );
    my $seen_at = Time::HiRes::time() - 3;
    my $producer = {
        pid             => $pid,
        command         => 'ws548.real-status-retry',
        identity        => 'ws:cmd@ws548.real-status-retry',
        offset          => 0,
        in_queue        => '',
        partial         => '',
        exit_seen_at    => $seen_at,
        output_moved_at => $seen_at,
    };
    my $state = { dirty => 0 };
    my $broadcasts = 0;
    my $closing_frames = 0;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::process_exited = sub { return 1 };
        local *Developer::Dashboard::WebSocket::_poll_tail = sub { return };
        local *Developer::Dashboard::WebSocket::_broadcast = sub {
            my ( undef, undef, undef, undef, $kind ) = @_;
            $broadcasts++;
            $closing_frames++ if defined $kind && $kind eq 'closing';
            die "real closing broadcast failed\n" if $broadcasts == 1;
            return;
        };
        local *Developer::Dashboard::WebSocket::_collect_ended_producer = sub { return };
        local *Developer::Dashboard::WebSocket::_detach_all = sub { return };
        local *Developer::Dashboard::WebSocket::_close_producer_files = sub { return };
        local *Developer::Dashboard::WebSocket::_forget_producer = sub { return };
        my $first_finished = eval {
            Developer::Dashboard::WebSocket::_tick_command( { idle_seconds => 2 }, $state, $producer );
            1;
        };
        ok( !$first_finished && $@ =~ /real closing broadcast failed/,
            'the first production closing broadcast failure is visible' );
        is( $producer->{pid}, $pid,
            'the producer pid remains after real status capture and failed broadcast' );
        is( $producer->{exit_status}{exit_code}, 7,
            'the production status capture records the real child exit code' );
        my $retry_finished = eval {
            Developer::Dashboard::WebSocket::_tick_command( { idle_seconds => 2 }, $state, $producer );
            1;
        };
        ok( $retry_finished && $closing_frames == 2,
            'the next production tick retries the closing frame with the captured status' )
          or diag $@;
    }
    Developer::Dashboard::GoRoutine::release_child($pid);
}

# An empty builder result is not authoritative while a visible collector
# remains configured, even when no baseline rows have reached the producer.
{
    my @empty_broadcasts;
    my $empty_state = {};
    my $empty_producer = {
        kind          => 'collectors',
        last_check    => Time::HiRes::time() - 2,
        last_rows     => {},
        last_order    => [],
        last_payload  => undef,
        owed_snapshot => 1,
        subscribers   => { test => {} },
    };
    {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::_status_payload = sub {
            return { hash => {}, array => [] };
        };
        local *Developer::Dashboard::WebSocket::_collectors_visible_configured = sub { return 1 };
        local *Developer::Dashboard::WebSocket::_broadcast = sub {
            push @empty_broadcasts, [@_];
            return;
        };
        Developer::Dashboard::WebSocket::_tick_collectors( {}, $empty_state, $empty_producer );
    }
    is( scalar @empty_broadcasts, 0,
        'an empty payload with an empty baseline does not broadcast while a collector is visible' );
    ok( $empty_producer->{owed_snapshot},
        'an empty payload with an empty baseline leaves the full snapshot owed' );
}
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
window must converge. A tab subscribing inside the empty window
must converge to the full real set on its standing subscription
even when the builder recovers with the rows unchanged. Successful
empty projections when every configured collector is hidden must
reach existing tabs and converge back when visibility returns. The
malformed real-config declaration and missing managed inventory must
not authorise an empty projection; malformed skill JSON remains visible as
a configuration error but is skipped during isolated alias lookup; malformed
indicator records remain visible payload
failures without suppressing later recovery. Malformed config after a valid
delete-all retains that empty managed projection while fresh unmanaged
indicators remain available to both the status response and prompt summary.
Native macmenu visibility follows the platform-specific page payload.
Configured indicator names and layered status-root precedence are pinned.
Collector priority-only reordering must converge. A non-Perl command whose
interpreter cannot launch reports visible failure with exit code 127.
The subscription-path markers prove
that an empty or throwing builder
was reached by the subscription itself, and the transient-row race
rejects attempts where tab A saw an intervening tick. A command closing envelope always carries
numeric-or-null exit_code and signal fields, the closing text
names a non-zero code or a signal, exit 0 stands word for word,
and D2WS.runCommand resolves only exit_code 0, rejecting kind
failed with exitCode or signal and the output preserved. The Windows-only
fast-child pin checks that native spawn retains its process handle before
resume. A throwing native exit-status read is driven through the command tick;
its exact closing envelope is passed to the JavaScript driver, which must
reject it as an unread-status error without inventing a code or signal. The
malformed-config status pin keeps canonical priority order. A failed
closing-frame broadcast retains the producer pid so a later tick can retry;
the pid clears only after the retry succeeds. A configured collector's
empty builder payload is rejected even before the producer has a baseline,
leaving a full snapshot owed; fixture jobs are also read back under their
own names before the WebSocket proof begins.

=head1 WHY IT EXISTS

Investigation 537 found both roots on the bridge: the shared
collectors baseline overwritten by any new subscription, leaving
open tabs stale indefinitely, and the command exit status never
read, so exit 1, 255 and signal death all resolved as success.
Text-only or timing-hoped pins would pass vacuously, so the race
asserts its staging premises, including a clean tab through the
snapshot; route-specific markers separate subscription calls from
tick calls; the wire pins check field types in the raw frame; and
the JS driver lets the fields alone decide. Hidden collector
visibility is tested as a legitimate empty projection, distinct
from a temporarily unavailable builder. A malformed collector
entry keeps the empty-payload guard conservative because the
server cannot prove that the projection is empty. The native API exception
pin joins the wrapper, command tick, wire envelope and JavaScript settlement
in one assertion chain, so a local undef cannot stand in for protocol proof.

=head1 WHEN TO USE

Run when changing the all-collectors producer, its baseline or
payload handling, command collection and closing frames, or
runCommand settlement in the browser library.

=head1 HOW TO USE

Run with prove from the repository root. The file builds its own
fixture home and real server, exercises subscription and tick
ordering through the production handlers for transient collector
changes and the subscribe-during-empty case, flags the builder
empty for a bounded window, runs real
commands per outcome, hides and restores configured collectors,
and drives the browser library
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
alone had left the file green before they existed.

=cut
