use strict;
use warnings;

$SIG{PIPE} = 'IGNORE';

use Test::More;
use Encode qw(encode);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Select ();
use IO::Socket::INET ();
use JSON::PP ();
use MIME::Base64 qw(decode_base64);
use POSIX qw(WNOHANG);
use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Time::HiRes qw(sleep time);

use Local::WebSocketProbe ();
use Developer::Dashboard::GoRoutine
  qw(spawn process_exited wait_process write_stdin close_stdin read_stdout close_stdout);

require Developer::Dashboard::WebSocket;

# ----------------------------------------------------------------
# Issue 595 Phase 1, seat (b): the pipe frame driver, the wedge,
# and the Windows deciding cells. Ground: Ryan's ruling of 19 Dec
# 2026 and round 2 (length-prefixed frames under a hard maximum,
# closed types, generation on every frame, malformed, oversized,
# unknown, stale or truncated refused loud with the channel
# closed, never ignored; outcomes and bounds judged, private
# frame bytes are not a public API), and the 20 Dec adjudication
# of the a7c8ea7 hostile read, item 7 and the frame residuals of
# t/1233: a driver spawns the companion entry over pipes and
# feeds malformed, oversized, stale-generation, unknown and
# truncated frames - loud refusal, channel closed - and if the
# entry cannot be driven that is a developer test-seam fault, not
# a residual. Windows: held handle and job object kill-on-close,
# the hello and a frame past 64 KiB whole in both directions
# (PIPE_NOWAIT may not refuse or cut one), Unicode (W) roads for
# the home with real non-ANSI characters, SO_EXCLUSIVEADDRUSE so
# no second socket hijacks the listener, a command line past the
# Windows bound refused loud and never silently truncated, and
# the named-pipe DACL where it is observable.
#
# THE SEAM, NAMED. The companion entry the product itself spawns
# (_run_companion, the one thing its argv names), the product's
# own frame encoder and decoder (_control_frame_bytes,
# _control_frames_from) and its hard maximum (CONTROL_FRAME_MAX)
# are the test seam this file drives. No byte layout is pinned:
# every valid frame is built by the product encoder and every
# answer read by the product decoder, so a layout change that
# keeps the outcomes keeps these cells. Deliberate corruption
# touches bytes only to stage what no encoder will produce - a
# payload that is not a frame, a length past the hard maximum, a
# length that lies short, a frame cut off at end of file - and
# the judgement is always the outcome: a loud word on the
# companion's stderr naming the fault, the companion gone inside
# a bound, its listener gone, and no answer to the faulted frame
# (nothing partially applied). If the seam is renamed or the
# entry stops being drivable over pipes, the premise cell reds
# by name as a developer test-seam fault and the driver cells
# skip behind it; they are never dropped and never vacuous.
#
# What is staged, cell family by family:
#
# 1. The valid twin every fault family is judged against: hello
#    over the pipes the product spawn makes, ready with the real
#    ephemeral port, the wire serving whole, a registry request
#    answered, a second bind with address reuse refused while
#    the holder serves on (the SO_EXCLUSIVEADDRUSE outcome: on
#    Windows a listener that is not exclusive can be hijacked by
#    exactly this second socket), stop answered and the process
#    gone. This subtest runs on every platform, so the Windows
#    hello is judged on the Windows leg by the same cells.
# 2. Post-ready faults, a fresh companion each: malformed
#    payload, a length past the hard maximum, an unknown type, a
#    stale generation, a wrong token, a length that lies short.
#    Each: loud, gone with its listener, no registry answer to
#    the faulted request.
# 3. Truncation and the hello itself: a frame cut off at end of
#    file after ready, a hello cut off, a malformed hello, a
#    hello with no token, a first frame that is not a hello. A
#    silent exit is not a loud refusal; the word must stand.
# 4. Past 64 KiB whole, both directions, with a slow reader: a
#    registry request carrying a quarter megabyte is answered
#    under its own request id, and a registry snapshot past
#    64 KiB by construction (long producer identities, the
#    parent not reading the channel while they join, so the pipe
#    stands full) arrives whole, every identity exact. Judged by
#    identity equality, never by bytes sent.
# 5. The wedge: a companion sleeping inside its setup
#    (ws-setup-block, a minute) whose parent is killed outright
#    must be gone inside 10 seconds - POSIX by an end-of-file
#    check that runs in the blocked state, Windows by the job
#    object kill-on-close. A SIGSTOP-suspended process is the
#    adjudication's documented operating-system exception (no
#    code can run in it) and is deliberately not pinned to the
#    bound here. Held-handle termination itself and true pid
#    reuse are not observable from outside without forcing a
#    reuse, which no portable staging can do; the job outcome
#    above is the deciding observable, and the handle road is
#    Hugo's by name at the security scan.
# 6. Windows only, named skips elsewhere, never passes: a home
#    whose directory name carries real non-ANSI characters,
#    created and read back through the operating system's own
#    Unicode road (PowerShell), not UTF-8 bytes an ANSI road
#    mangles consistently into a mojibake name that then agrees
#    with itself - init, serve, status and stop must all work
#    in that home and no sibling may appear; a library road list
#    past the 32767 command-line bound refused loud, naming the
#    length, nothing started; and the named-pipe DACL plus
#    PIPE_REJECT_REMOTE_CLIENTS, judged NOW through the named
#    observable seam below, never deferred to Hugo and never a
#    skip on Windows.
#
#    THE PIPE-SECURITY SEAM, NAMED (a Felix test-seam fault if
#    absent, red by name on Windows, not a skip):
#    Developer::Dashboard::GoRoutine::pipe_security_report($pid)
#    answers, for the live stdin and stdout pipes this process
#    spawned for $pid, { stdin => {...}, stdout => {...} } where
#    each end carries name (the real random pipe name), sddl
#    (the security descriptor READ BACK from the operating
#    system for the held handle, e.g. GetSecurityInfo plus
#    ConvertSecurityDescriptorToStringSecurityDescriptor, never
#    a constant the code intended to set) and
#    reject_remote_clients (1 only where the pipe was created
#    with PIPE_REJECT_REMOTE_CLIENTS; no Windows call reads that
#    mode back, so this one field is the creation record and the
#    hostile read checks it against the CreateNamedPipe call).
#    TRUST, NAMED EXACTLY (Iris re-attack, 20 Dec 2026): the
#    names tie the report to real live pipes (exact enumeration
#    lines, four distinct names across two spawns), but they do
#    NOT tie the descriptor to those pipes. An independent
#    test-side read is not safely available: GetSecurityInfo
#    needs a handle, and opening a named pipe from the test
#    (CreateFile) connects as a client and consumes the pipe
#    instance the companion is serving on, so the test would
#    break the channel it judges. SDDL ORIGIN IS THEREFORE
#    HOSTILE-CHECKED, exactly like reject_remote_clients: the
#    hostile read must verify the report calls GetSecurityInfo
#    on the HELD handle and converts that descriptor, never a
#    constructed or intended string, and that CreateNamedPipe
#    carries PIPE_REJECT_REMOTE_CLIENTS. What the cells judge
#    here is the descriptor's content, parsed in the test:
#    owner is the current user SID (asked of the OS), a DACL
#    stands, every ACE is well-formed A or D (OA/XA or any
#    other type, or a malformed ACE, reds), at least one allow
#    for the current user, and no allow for anyone else.
#    Same-user access alone proves nothing.
#
# One fixture home, isolated ports (ephemeral where the driver
# speaks, free ports elsewhere), every wait bounded, every
# process this file starts cleaned up on every path, and no
# thread guard anywhere: realtime must not need threads.
# ----------------------------------------------------------------

plan tests => 6;

my $WINDOWS = $^O eq 'MSWin32' ? 1 : 0;
my $SCRATCH = tempdir( CLEANUP => 1 );
my $JSON    = JSON::PP->new->allow_nonref;
my $ROOT    = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

my $WS = 'Developer::Dashboard::WebSocket';
my $SEAM =
  ( $WS->can('_run_companion')
      && $WS->can('_control_frame_bytes')
      && $WS->can('_control_frames_from')
      && $WS->can('_frozen_web_settings')
      && $WS->can('CONTROL_FRAME_MAX') ) ? 1 : 0;

my @SERVERS;
my %CHILDREN;
my %REAPED;
my @DRIVEN;

END {
    for my $server (@SERVERS) { eval { $server->stop }; }
    for my $c (@DRIVEN) {
        next if $c->{done};
        eval { close_stdin( $c->{pid} ) };
        kill 9, $c->{pid} if kill( 0, $c->{pid} );
        eval { wait_process( $c->{pid} ) };
    }
    for my $pid ( keys %CHILDREN ) {
        next if $REAPED{$pid} || $pid == $$;
        kill 9, $pid if kill( 0, $pid );
    }
}

sub _skip_cells {
    my ( $reason, $count ) = @_;
    Test::More->builder->skip($reason) for 1 .. $count;
    return;
}

sub _alive {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 0;
    return 1 if kill( 0, $pid );
    return $!{EPERM} ? 1 : 0;
}

sub _within {
    my ( $seconds, $check ) = @_;
    my $deadline = time() + $seconds;
    while (1) {
        return 1 if $check->();
        return 0 if time() >= $deadline;
        sleep 0.1;
    }
}

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or return '';
    binmode $fh;
    my $content = do { local $/; <$fh> };
    close $fh;
    return $content // '';
}

sub _connectable {
    my ($port) = @_;
    return 0 if !$port;
    my $sock = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port,
        Proto => 'tcp', Timeout => 1,
    );
    return 0 if !$sock;
    close $sock;
    return 1;
}

# ----------------------------------------------------------------
# Fixture home: the t/1233 shape, a quiet command (one marker
# line, then it stands) so long identities do not flood a client.
# ----------------------------------------------------------------

my %FIXTURE;

sub _fixture {
    return \%FIXTURE if $FIXTURE{paths};
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    my $cli_dir = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, 'quiet' );
    open my $fh, '>', $script or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n";
    print {$fh} "print 'quiet-marker' . chr(10);\n";
    print {$fh} "select( undef, undef, undef, 300 );\n";
    close $fh;
    chmod 0755, $script;
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::SessionStore;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $store   = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session = $store->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    %FIXTURE = (
        home   => $home,
        paths  => $paths,
        config => $config,
        cookie => 'dashboard_session=' . $session->{session_id},
    );
    return \%FIXTURE;
}

sub _envelope {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( undef, undef ) if !$env || ref $env ne 'HASH';
    return ( $env->{identity}, $env->{payload} );
}

sub _serving {
    my ($port) = @_;
    return 0 if !$port;
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($port);
    return 0 if !$sock || ( $status // '' ) !~ m{^HTTP/1\.1 101};
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:no-such-collector' );
    my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 5 );
    close $sock;
    my ( $identity, $cause ) = _envelope($payload);
    return ( ( $opcode // 0 ) == 1
          && ( $identity // '' ) eq 'ws:collector:no-such-collector'
          && ( $cause // '' ) =~ /no-such-collector/ ) ? 1 : 0;
}

# ----------------------------------------------------------------
# The driver: the companion entry over the product spawn's pipes
# ----------------------------------------------------------------

my $driver_seq = 0;
my $GENERATION = 7;
my $TOKEN      = '0123456789abcdef0123456789abcdef';

sub _frame {
    my (%fields) = @_;
    $fields{generation} = $GENERATION if !exists $fields{generation};
    $fields{token}      = $TOKEN      if !exists $fields{token};
    return \%fields;
}

sub _encoded {
    my ($frame) = @_;
    return $WS->can('_control_frame_bytes')->($frame);
}

sub _spawn_companion {
    my $n      = ++$driver_seq;
    my $stderr = File::Spec->catfile( $SCRATCH, "companion-$n.stderr" );
    my @roads;
    my %seen;
    for my $road (@INC) {
        next if !defined $road || ref $road || $road eq '';
        my $absolute = File::Spec->rel2abs($road);
        push @roads, $absolute if !$seen{$absolute}++;
    }
    my $pid = spawn(
        [   $^X,
            ( map { "-I$_" } @roads ),
            '-MDeveloper::Dashboard::WebSocket',
            '-e', 'Developer::Dashboard::WebSocket::_run_companion()',
        ],
        { stdin_pipe => 1, stdout_pipe => 1, stderr => $stderr, process_group => 1 }
    );
    my $c = { pid => $pid, stderr => $stderr, in => '', frames => [], eof => 0, done => 0 };
    push @DRIVEN, $c;
    return $c;
}

# Write every byte, bounded: a full pipe is a wait with a bound,
# never a silent short write by the driver itself - the cells
# judge the companion, so the driver must not be the fault.
sub _write_all {
    my ( $c, $bytes, $seconds ) = @_;
    my $deadline = time() + ( $seconds // 20 );
    while ( length $bytes ) {
        my $written = write_stdin( $c->{pid}, $bytes );
        if ( !defined $written ) {
            return 0 if !$!{EAGAIN} && !$!{EWOULDBLOCK};
            return 0 if time() >= $deadline;
            sleep 0.02;
            next;
        }
        if ( $written == 0 ) {
            return 0 if time() >= $deadline;
            sleep 0.02;
            next;
        }
        substr( $bytes, 0, $written ) = '';
    }
    return 1;
}

sub _pump {
    my ($c) = @_;
    return if $c->{eof};
    while (1) {
        my $bytes = read_stdout( $c->{pid} );
        if ( !defined $bytes ) {
            $c->{eof} = 1 if !$!{EAGAIN} && !$!{EWOULDBLOCK};
            last;
        }
        if ( $bytes eq '' ) { $c->{eof} = 1; last; }
        $c->{in} .= $bytes;
    }
    my @frames = eval { $WS->can('_control_frames_from')->( \$c->{in} ) };
    $c->{decode_error} = $@ if $@;
    push @{ $c->{frames} }, @frames;
    return;
}

sub _await_frame {
    my ( $c, $seconds, $wanted ) = @_;
    my $deadline = time() + $seconds;
    while (1) {
        _pump($c);
        for my $frame ( @{ $c->{frames} } ) {
            return $frame if $wanted->($frame);
        }
        return undef if $c->{eof} || time() >= $deadline;
        sleep 0.05;
    }
}

sub _hello_frame {
    my (%override) = @_;
    my $f = _fixture();
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', websocket_port => 0 } );
    my $frame = _frame(
        type              => 'hello',
        web_pid           => $$ + 0,
        idle_seconds      => 300,
        handshake_seconds => 30,
        setup_seconds     => 30,
        liveness_seconds  => 0,
        web_settings      => $WS->can('_frozen_web_settings')->( $f->{config}->web_settings ),
        paths             => $f->{paths}->_companion_snapshot,
    );
    for my $key ( keys %override ) {
        if ( defined $override{$key} ) { $frame->{$key} = $override{$key} }
        else                           { delete $frame->{$key} }
    }
    return $frame;
}

# A companion proven up: hello answered with ready and a real
# port. Output: ($companion, $ready) or ($companion, undef).
sub _driven_up {
    my $c = _spawn_companion();
    _write_all( $c, _encoded( _hello_frame() ) );
    my $ready = _await_frame( $c, 40, sub { $_[0]{type} eq 'ready' } );
    $c->{port} = $ready ? $ready->{port} : undef;
    return ( $c, $ready );
}

sub _companion_gone {
    my ( $c, $seconds ) = @_;
    my $gone = _within( $seconds, sub { _pump($c); eval { process_exited( $c->{pid} ) } ? 1 : 0 } );
    if ($gone) {
        eval { wait_process( $c->{pid} ) };
        $c->{done} = 1;
    }
    return $gone;
}

sub _retire {
    my ($c) = @_;
    return if $c->{done};
    eval { close_stdin( $c->{pid} ) };
    kill 9, $c->{pid} if _alive( $c->{pid} );
    eval { wait_process( $c->{pid} ) };
    $c->{done} = 1;
    return;
}

# The loud word: the companion's own stderr must name the fault
# family. An empty log beside a dead process is the silent exit
# the ruling refuses.
sub _loud {
    my ( $c, $pattern ) = @_;
    sleep 0.3;
    my $log = _slurp( $c->{stderr} );
    return ( $log =~ $pattern ? 1 : 0, $log );
}

# ----------------------------------------------------------------
# 1. The valid twin, and no hijack of the listener
# ----------------------------------------------------------------

subtest 'driver: hello, ready, serving, registry, exclusive listener, stop' => sub {
    plan tests => 9;
    ok( $SEAM,
        'seam premise: the companion entry is drivable over pipes and the product frame encoder, decoder and hard maximum stand (absent is a developer test-seam fault, adjudication 20 Dec)' );
  SKIP: {
        skip 'no drivable companion seam stands; the premise cell above is the red', 8 if !$SEAM;
        my $f = _fixture();
        local $ENV{HOME} = $f->{home};
        my ( $c, $ready ) = _driven_up();
        ok( $ready && $c->{port} && ( $ready->{pid} // 0 ) == $c->{pid},
            'valid: the hello is answered with ready naming the spawned companion and its real ephemeral port' )
          or diag 'stderr: ' . _slurp( $c->{stderr} );
        ok( $ready && _serving( $c->{port} ),
            'valid: the driven companion serves the wire whole, handshake and named refusal' );
        _write_all( $c, _encoded( _frame( type => 'registry_request', request_id => 11 ) ) );
        my $registry = _await_frame( $c, 10,
            sub { $_[0]{type} eq 'registry' && ( $_[0]{request_id} // 0 ) == 11 } );
        ok( $registry && ref $registry->{identities} eq 'ARRAY',
            'valid: a registry request is answered under its own request id' );

        # The hijack shape: a second socket asking for address
        # reuse on the standing listener. SO_EXCLUSIVEADDRUSE on
        # Windows refuses it; without the exclusive flag Windows
        # can hand the port to exactly this socket.
        my $hijack = $c->{port} ? IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => $c->{port},
            Listen => 1, Proto => 'tcp', ReuseAddr => 1,
        ) : undef;
        my $refused = $ready && !$hijack ? 1 : 0;
        close $hijack if $hijack;
        ok( $refused,
            'exclusive: a second bind with address reuse on the companion port is refused, no hijack road' );
        ok( $ready && _serving( $c->{port} ),
            'exclusive: the holder stands untouched and still serves after the refused bind' );

        _write_all( $c, _encoded( _frame( type => 'stop' ) ) );
        my $stopped = _await_frame( $c, 10, sub { $_[0]{type} eq 'stopped' } );
        ok( $stopped, 'valid: the stop frame is answered with its verdict' );
        ok( _companion_gone( $c, 10 ), 'valid: the companion process is gone inside 10 seconds' );
        ok( $c->{port} && _within( 5, sub { !_connectable( $c->{port} ) } ),
            'valid: nothing answers on the companion port afterwards' );
        _retire($c);
    }
};

# ----------------------------------------------------------------
# 2. Post-ready frame faults, a fresh companion each
# ----------------------------------------------------------------

subtest 'frames: malformed, oversized, unknown, stale, wrong token, lying length' => sub {
    plan tests => 18;
  SKIP: {
        skip 'no drivable companion seam stands; subtest 1 premise is the red', 18 if !$SEAM;
        my $f = _fixture();
        local $ENV{HOME} = $f->{home};
        my $max = $WS->can('CONTROL_FRAME_MAX')->();

        my $valid_request = _encoded( _frame( type => 'registry_request', request_id => 21 ) );
        my @cases = (
            [   'malformed payload',
                sub {
                    # Same length, a payload that is no frame at all.
                    my $bytes = $valid_request;
                    substr( $bytes, 4 ) = '!' x ( length($bytes) - 4 );
                    return $bytes;
                },
                qr/malformed|fault/i,
            ],
            [   'length past the hard maximum',
                sub { return pack( 'N', $max + 1 ) . 'x' },
                qr/bound|maximum|oversized|fault/i,
            ],
            [   'unknown type',
                sub { _encoded( _frame( type => 'no-such-frame-595', request_id => 21 ) ) },
                qr/unknown|fault/i,
            ],
            [   'stale generation',
                sub {
                    _encoded( _frame(
                        type => 'registry_request', request_id => 21,
                        generation => $GENERATION - 1 ) );
                },
                qr/generation|token|fault/i,
            ],
            [   'wrong token',
                sub {
                    _encoded( _frame(
                        type => 'registry_request', request_id => 21,
                        token => 'f' x 32 ) );
                },
                qr/generation|token|fault/i,
            ],
            [   'length that lies short',
                sub {
                    my $bytes  = $valid_request;
                    my $length = unpack 'N', substr( $bytes, 0, 4 );
                    return pack( 'N', $length - 8 ) . substr( $bytes, 4 );
                },
                qr/malformed|fault/i,
            ],
        );

        for my $case (@cases) {
            my ( $name, $build, $pattern ) = @{$case};
            my ( $c, $ready ) = _driven_up();
            if ( !$ready ) {
                ok( 0, "$name: premise failed, the companion never stood ready to be faulted" )
                  for 1 .. 3;
                _retire($c);
                next;
            }
            my $before = scalar @{ $c->{frames} };
            _write_all( $c, $build->() );
            my $gone = _companion_gone( $c, 10 );
            my ( $loud, $log ) = _loud( $c, $pattern );
            ok( $loud, "$name: refused loud, the companion stderr names the fault" )
              or diag "stderr was: $log";
            ok( $gone && _within( 5, sub { !_connectable( $c->{port} ) } ),
                "$name: the channel is closed for the generation - companion and listener gone inside the bound, never ignored" );
            _pump($c);
            my @answers = grep {
                $_->{type} eq 'registry' && ( $_->{request_id} // 0 ) == 21
            } @{ $c->{frames} }[ $before .. $#{ $c->{frames} } ];
            ok( !@answers,
                "$name: nothing was applied - the faulted request drew no registry answer" );
            _retire($c);
        }
    }
};

# ----------------------------------------------------------------
# 3. Truncation and the hello itself
# ----------------------------------------------------------------

subtest 'frames: truncated at end of file and a faulted hello are loud' => sub {
    plan tests => 10;
  SKIP: {
        skip 'no drivable companion seam stands; subtest 1 premise is the red', 10 if !$SEAM;
        my $f = _fixture();
        local $ENV{HOME} = $f->{home};

        # A frame cut off after ready: half a registry request,
        # then the channel closes. End of file alone is a clean
        # parent death; end of file mid-frame is a fault and must
        # be named, not swallowed as the same clean ending.
        {
            my ( $c, $ready ) = _driven_up();
            my $whole = _encoded( _frame( type => 'registry_request', request_id => 31 ) );
            _write_all( $c, substr( $whole, 0, int( length($whole) / 2 ) ) ) if $ready;
            close_stdin( $c->{pid} );
            my $gone = _companion_gone( $c, 10 );
            my ( $loud, $log ) = _loud( $c, qr/truncat|partial|incomplete|malformed|fault/i );
            ok( $ready && $loud,
                'truncated after ready: a frame cut off at end of file is named loud, never a clean ending' )
              or diag "stderr was: $log";
            ok( $ready && $gone && _within( 5, sub { !_connectable( $c->{port} ) } ),
                'truncated after ready: companion and listener gone inside the bound' );
            _retire($c);
        }

        my @hello_cases = (
            [   'truncated hello',
                sub {
                    my $whole = _encoded( _hello_frame() );
                    return ( substr( $whole, 0, int( length($whole) / 2 ) ), 1 );
                },
                qr/truncat|partial|incomplete|hello|fault|malformed/i,
            ],
            [   'malformed hello',
                sub {
                    my $bytes = _encoded( _hello_frame() );
                    substr( $bytes, 4 ) = '?' x ( length($bytes) - 4 );
                    return ( $bytes, 0 );
                },
                qr/malformed|hello|fault/i,
            ],
            [   'hello with no token',
                sub { return ( _encoded( _hello_frame( token => undef ) ), 0 ) },
                qr/token|hello|fault/i,
            ],
            [   'first frame is not a hello',
                sub { return ( _encoded( _frame( type => 'stop' ) ), 0 ) },
                qr/hello|fault/i,
            ],
        );
        for my $case (@hello_cases) {
            my ( $name, $build, $pattern ) = @{$case};
            my $c = _spawn_companion();
            my ( $bytes, $close ) = $build->();
            _write_all( $c, $bytes );
            close_stdin( $c->{pid} ) if $close;
            my $gone = _companion_gone( $c, 15 );
            my ( $loud, $log ) = _loud( $c, $pattern );
            ok( $loud, "$name: refused loud, the stderr names it - a silent exit is not a refusal" )
              or diag "stderr was: $log";
            _pump($c);
            my @ready = grep { $_->{type} eq 'ready' } @{ $c->{frames} };
            ok( $gone && !@ready,
                "$name: the companion exits inside the bound and never claims ready" );
            _retire($c);
        }
    }
};

# ----------------------------------------------------------------
# 4. Past 64 KiB whole, both directions, a slow reader
# ----------------------------------------------------------------

subtest 'big frames: past 64 KiB whole in both directions' => sub {
    plan tests => 7;
  SKIP: {
        skip 'no drivable companion seam stands; subtest 1 premise is the red', 7 if !$SEAM;
        my $f = _fixture();
        local $ENV{HOME} = $f->{home};
        my ( $c, $ready ) = _driven_up();
        ok( $ready, 'big premise: the companion stands ready' )
          or diag 'stderr: ' . _slurp( $c->{stderr} );

        # Parent to companion: a quarter-megabyte request. A
        # write road that stops at the pipe buffer, or a read road
        # that takes one NOWAIT chunk as a frame, never answers
        # this under its own id.
        my $big_request = _encoded( _frame(
            type => 'registry_request', request_id => 41,
            padding => 'p' x 262_144 ) );
        ok( length($big_request) > 65_536,
            'big premise: the request frame really stands past 64 KiB' );
        my $written = $ready && _write_all( $c, $big_request, 30 );
        my $answer  = $written
          ? _await_frame( $c, 20,
            sub { $_[0]{type} eq 'registry' && ( $_[0]{request_id} // 0 ) == 41 } )
          : undef;
        ok( $answer,
            'big in: the quarter-megabyte request crossed whole and was answered under its own id' );

        # Companion to parent: long producer identities, the
        # channel deliberately unread while they join so the pipe
        # stands full and the companion must hold its remainder
        # across slices, then one snapshot past 64 KiB whole.
        my @subs = map {
            'ws:cmd:big' . sprintf( '%02d', $_ ) . '-' . ( 'n' x 6000 ) . ':wsfixture.quiet'
        } 1 .. 16;
        my ( $sock, $status ) = $ready
          ? Local::WebSocketProbe::ws_handshake( $c->{port}, cookie => $f->{cookie} )
          : ( undef, undef );
        my $proven = 0;
        if ( $sock && ( $status // '' ) =~ m{^HTTP/1\.1 101} ) {
            for my $sub (@subs) {
                Local::WebSocketProbe::ws_send_text( $sock, $sub );
                my $deadline = time() + 20;
                while ( time() < $deadline ) {
                    my ( $opcode, $frame ) = Local::WebSocketProbe::ws_recv_frame(
                        $sock, $deadline - time() );
                    last if !defined $opcode || $opcode == 8;
                    next if $opcode != 1;
                    my ( $identity, $payload ) = _envelope($frame);
                    if ( ( $identity // '' ) eq $sub && ( $payload // '' ) eq 'quiet-marker' ) {
                        $proven++;
                        last;
                    }
                }
            }
        }
        is( $proven, scalar @subs,
            'big out premise: every long-identity producer joined and was proven on the wire, channel unread' );
        ok( $ready && _serving( $c->{port} ),
            'big out: a fresh client is served while the full channel stands unread - fan-out never blocked' );

        _write_all( $c, _encoded( _frame( type => 'registry_request', request_id => 42 ) ) );
        my $snapshot = _await_frame( $c, 30,
            sub { $_[0]{type} eq 'registry' && ( $_[0]{request_id} // 0 ) == 42 } );
        my @identities = $snapshot
          ? sort map { decode_base64($_) } @{ $snapshot->{identities} || [] }
          : ();
        my $whole = $snapshot && length( _encoded($snapshot) ) > 65_536 ? 1 : 0;
        ok( $whole,
            'big out premise: the snapshot frame really stands past 64 KiB, so whole means past the pipe buffer' )
          or diag 'snapshot: ' . ( $snapshot ? length( _encoded($snapshot) ) . ' bytes' : 'none' );
        is_deeply( \@identities, [ sort @subs ],
            'big out: the snapshot arrived whole under a slow reader, every long identity exact, none cut or lost' );

        close $sock if $sock;
        _write_all( $c, _encoded( _frame( type => 'stop' ) ) ) if $ready;
        _companion_gone( $c, 10 );
        _retire($c);
    }
};

# ----------------------------------------------------------------
# 5. The wedge: parent killed, a sleeping companion still dies
# ----------------------------------------------------------------

sub _children_of {
    my ($pid) = @_;
    if ($WINDOWS) {
        my $out = qx{powershell -NoProfile -Command "Get-CimInstance Win32_Process -Filter 'ParentProcessId=$pid' | ForEach-Object { \$_.ProcessId }"};
        return grep { /\A\d+\z/ } map { s/\s+//gr } split /\n/, $out // '';
    }
    if ( -d '/proc' ) {
        my @children;
        for my $dir ( glob('/proc/[0-9]*') ) {
            my ($child) = $dir =~ m{/proc/(\d+)\z} or next;
            my $stat = _slurp("$dir/stat");
            # comm may carry spaces and parentheses; the fields
            # after the last close paren are state, then ppid.
            my ($rest) = $stat =~ /\)\s+(.*)\z/s or next;
            my @fields = split ' ', $rest;
            push @children, $child + 0 if @fields > 1 && $fields[1] == $pid;
        }
        return @children;
    }
    my $out = qx{ps -ax -o pid=,ppid= 2>/dev/null};
    my @children;
    for my $line ( split /\n/, $out // '' ) {
        my ( $child, $ppid ) = $line =~ /\A\s*(\d+)\s+(\d+)/ or next;
        push @children, $child + 0 if $ppid == $pid;
    }
    return @children;
}

sub _spawn_perl {
    my ( $script, $log, @args ) = @_;
    my @inc = map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC;
    my @cmd = ( $^X, @inc, $script, @args );
    local $ENV{D2_595_LOG} = $log;
    my $pid;
    if ($WINDOWS) {
        $pid = system( 1, @cmd );
        die "spawn $script failed: $!" if !$pid || $pid < 0;
    }
    else {
        $pid = fork();
        die "fork for $script failed: $!" if !defined $pid;
        if ( $pid == 0 ) {
            open STDIN,  '<', '/dev/null';
            open STDOUT, '>>', $log;
            open STDERR, '>>', $log;
            { exec @cmd }
            POSIX::_exit(127);
        }
    }
    $CHILDREN{$pid} = 1;
    return $pid;
}

subtest 'wedge: a companion sleeping in setup dies with its killed parent' => sub {
    plan tests => 5;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', websocket_port => $port } );
    my $seam_file = File::Spec->catfile( $f->{paths}->sessions_root, 'ws-setup-block' );
    make_path( $f->{paths}->sessions_root );
    open my $sf, '>', $seam_file or die "setup-block seam: $!";
    print {$sf} "60\n";
    close $sf;

    my $script = File::Spec->catfile( $SCRATCH, 'wedged-parent.pl' );
    open my $ph, '>', $script or die "parent script: $!";
    print {$ph} <<'PERL';
use strict;
use warnings;
if ( $ENV{D2_595_LOG} ) {
    open STDOUT, '>>', $ENV{D2_595_LOG};
    open STDERR, '>>', $ENV{D2_595_LOG};
}
my ($home) = @ARGV;
$ENV{HOME} = $home;
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::WebSocket;
my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $server = Developer::Dashboard::WebSocket->new(
    paths => $paths, idle_seconds => 300, setup_seconds => 120 );
print "parent standing $$\n";
$| = 1;
eval { $server->start };
print "start answered: $@\n";
select( undef, undef, undef, 300 );
PERL
    close $ph;
    my $log    = File::Spec->catfile( $SCRATCH, 'wedged-parent.log' );
    my $parent = _spawn_perl( $script, $log, $f->{home} );

    my @children;
    my $spawned = _within( 40, sub { @children = _children_of($parent); @children ? 1 : 0 } );
    my $companion = @children ? $children[0] : undef;
    ok( $spawned && $companion && $companion != $parent,
        'wedge premise: the parent spawned a companion process of its own' )
      or diag "parent log: " . _slurp($log);

    # Let it reach the sleep, then prove the wedge: still
    # standing, no listener, the parent still inside start.
    sleep 5;
    ok( $companion && _alive($companion) && _alive($parent) && !_connectable($port),
        'wedge premise: the companion stands sleeping inside its setup, no listener, parent still waiting' );

    kill 9, $parent;
    my $parent_gone = _within( 10, sub {
        if ( !$WINDOWS ) {
            my $done = waitpid( $parent, WNOHANG );
            $REAPED{$parent} = 1 if $done == $parent;
            return $REAPED{$parent} ? 1 : 0;
        }
        return _alive($parent) ? 0 : 1;
    } );
    ok( $parent_gone, 'wedge: the parent was killed outright' );
    my $began = time();
    my $died  = $companion && _within( 10, sub { !_alive($companion) } );
    ok( $died,
        'wedge: the sleeping companion is gone inside 10 seconds of the parent kill - job kill-on-close on Windows, an end-of-file check that runs blocked on POSIX' )
      or diag 'companion ' . ( $companion // 'none' ) . ' still standing after '
      . sprintf( '%.1f', time() - $began ) . ' seconds';
    ok( _within( 5, sub { !_connectable($port) } ),
        'wedge: nothing holds or answers on the websocket port afterwards' );

    unlink $seam_file;
    kill 9, $companion if $companion && _alive($companion);    # hygiene, after the judgements
};

# ----------------------------------------------------------------
# 6. Windows only: real Unicode home, the long command line, DACL
# ----------------------------------------------------------------

sub _powershell {
    my ($body) = @_;
    my $script = File::Spec->catfile( $SCRATCH, 'probe-595.ps1' );
    open my $fh, '>', $script or die "powershell script: $!";
    print {$fh} "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8\n$body\n";
    close $fh;
    my $out = qx{powershell -NoProfile -ExecutionPolicy Bypass -File "$script"};
    return $out // '';
}

sub _ps_quote {
    my ($value) = @_;
    $value =~ s/'/''/g;
    return "'$value'";
}


# SDDL judgement, here and not in the product: a DACL stands,
# at least one allow ACE grants the current user, and no allow
# ACE grants anyone else. Deny ACEs for others are fine. A
# missing, empty or NULL DACL, Everyone (WD), Authenticated
# Users (AU), Builtin Users (BU) or any other SID allowed reds.
sub _sddl_current_user_only {
    my ( $sddl, $sid ) = @_;
    return 0 if !defined $sddl || !defined $sid || $sid eq '';
    return 0 if $sddl !~ /(?:\A|[^A-Z])O:\Q$sid\E(?![\d-])/;
    return 0 if $sddl !~ /(?:\A|[^A-Z])D:([A-Z]*)((?:\([^)]*\))+)/;
    my $aces = $2;
    my $current_allowed = 0;
    while ( $aces =~ /\(([^)]*)\)/g ) {
        my @field = split /;/, $1, -1;
        return 0 if @field != 6;
        my ( $type, $rights, $ace_sid ) = @field[ 0, 2, 5 ];
        return 0 if $type ne 'A' && $type ne 'D';
        return 0 if $rights eq '' || $ace_sid eq '';
        next if $type eq 'D';
        return 0 if $ace_sid ne $sid;
        $current_allowed = 1;
    }
    return $current_allowed;
}

subtest 'windows: real non-ANSI home, long command line loud, pipe DACL current user only' => sub {
    plan tests => 15;

    {
        my $me = 'S-1-5-21-111-222-333-1001';
        my @table = (
            [ "O:${me}D:P(A;;GA;;;$me)",            1, 'current alone' ],
            [ "O:${me}D:(D;;GA;;;WD)(A;;GA;;;$me)", 1, 'deny others, allow current' ],
            [ "D:(A;;GA;;;WD)",                    0, 'Everyone' ],
            [ "D:(A;;GA;;;$me)(A;;GR;;;AU)",       0, 'current plus Authenticated Users' ],
            [ "D:(A;;GA;;;$me)(A;;GR;;;BU)",       0, 'current plus Builtin Users' ],
            [ "D:(A;;GA;;;S-1-5-21-9-9-9-1002)",  0, 'another user' ],
            [ "O:$me",                             0, 'no DACL (NULL)' ],
            [ 'D:',                                0, 'empty DACL' ],
            [ 'D:NO_ACCESS_CONTROL',               0, 'no access control' ],
            [ '',                                  0, 'no report' ],
            [ "O:${me}D:(A;;GA;;;$me)(OA;;GA;;;WD)", 0, 'object allow Everyone' ],
            [ "O:${me}D:(A;;GA;;;$me)(XA;;GA;;;WD)", 0, 'callback allow Everyone' ],
            [ "O:${me}D:(A;;GA;;;$me)(A;;GA)",       0, 'malformed ACE under 6 fields' ],
            [ "O:${me}D:(A;;GA;;;$me;extra)",        0, 'ACE over 6 fields' ],
            [ "O:S-1-5-21-9-9-9-1002D:(A;;GA;;;$me)", 0, 'other owner' ],
            [ "D:(A;;GA;;;$me)",                     0, 'no owner' ],
            [ "O:${me}0D:(A;;GA;;;$me)",             0, 'owner SID prefix of another' ],
        );
        my @wrong = grep { _sddl_current_user_only( $_->[0], $me ) != $_->[1] } @table;
        is_deeply( [ map { $_->[2] } @wrong ], [],
            'dacl parser table: current alone passes; Everyone, AU, BU, another SID, NULL and empty DACLs all red' );
    }
  SKIP: {
        skip 'Windows deciding cells; this leg is ' . $^O . ', they judge on the Windows leg and are never passes here', 14
          if !$WINDOWS;

        # The home name by code point, so no file encoding can
        # mangle it on the way: two CJK characters and an astral
        # character, none of them in any ANSI codepage.
        my $name_chars = "home-\x{4e2d}\x{6587}-\x{1f39b}-595";
        my $name_bytes = encode( 'UTF-8', $name_chars );
        my $base       = tempdir( CLEANUP => 1 );
        _powershell(
            '$name = "home-" + [char]0x4E2D + [char]0x6587 + "-"'
              . ' + [char]::ConvertFromUtf32(0x1F39B) + "-595"' . "\n"
              . 'New-Item -ItemType Directory -Path (Join-Path '
              . _ps_quote($base) . ' $name) | Out-Null' );
        my $listed = _powershell(
            'Get-ChildItem -LiteralPath ' . _ps_quote($base)
              . ' | ForEach-Object { $_.Name }' );
        $listed =~ s/\r?\n\z//;
        ok( $listed eq $name_bytes,
            'unicode premise: the operating system itself shows the real non-ANSI directory name, no mojibake' )
          or diag 'listed bytes: ' . unpack( 'H*', $listed );

        my $home = File::Spec->catdir( $base, $name_bytes );
        local $ENV{HOME} = $home;
        my $init_log = File::Spec->catfile( $SCRATCH, 'unicode-init.log' );
        my $rc;
        {
            open my $saved_out, '>&', \*STDOUT or die "dup stdout: $!";
            open my $saved_err, '>&', \*STDERR or die "dup stderr: $!";
            open STDOUT, '>', $init_log or die "redirect stdout: $!";
            open STDERR, '>&', \*STDOUT or die "redirect stderr: $!";
            $rc = system( $^X, '-I' . File::Spec->catdir( $ROOT, 'lib' ),
                File::Spec->catfile( $ROOT, 'bin', 'd2' ), 'init' );
            open STDOUT, '>&', $saved_out;
            open STDERR, '>&', $saved_err;
        }
        ok( $rc == 0, 'unicode: the product init works in the real non-ANSI home' )
          or diag 'init log: ' . _slurp($init_log);

        my ( $started, $serves, $status_ok, $stopped, $port, $error ) = ( 0, 0, 0, 0, undef, '' );
        my $built = eval {
            my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
            my $config = Developer::Dashboard::Config->for_paths($paths);
            $port = Local::WebSocketProbe::free_port();
            Local::WebSocketProbe::set_web_config( $config,
                { host => '127.0.0.1', websocket_port => $port } );
            my $server = Developer::Dashboard::WebSocket->new(
                paths => $paths, idle_seconds => 300, setup_seconds => 30 );
            push @SERVERS, $server;
            $started = eval { $server->start; 1 } ? 1 : 0;
            $error = $@ // '' if !$started;
            if ($started) {
                $serves    = _serving($port);
                my $count  = eval { $server->producer_count };
                $status_ok = defined $count && $count =~ /\A\d+\z/ ? 1 : 0;
                my $at     = time();
                $stopped   = eval { $server->stop; 1 } && time() - $at <= 10 ? 1 : 0;
            }
            1;
        };
        $error = $@ // '' if !$built;
        ok( $started && $serves,
            'unicode: the companion starts and serves whole from the non-ANSI home - W roads, not a loud failure' )
          or diag "start error: $error";
        ok( $status_ok, 'unicode: the status road answers from the non-ANSI home' );
        ok( $stopped && $port && _within( 5, sub { !_connectable($port) } ),
            'unicode: stop is clean inside the bound and the port refuses' );
        my $after = _powershell(
            'Get-ChildItem -LiteralPath ' . _ps_quote($base)
              . ' | ForEach-Object { $_.Name }' );
        $after =~ s/\r?\n\z//;
        ok( $after eq $name_bytes,
            'unicode: no mojibake sibling was created - the one real name stands alone afterwards' )
          or diag 'entries bytes: ' . unpack( 'H*', $after );

        # The long command line: library roads past the Windows
        # 32767 bound. Loud, naming the length, is the ruling;
        # silent truncation that starts a companion on dropped
        # roads, or a bare spawn failure with no word, reds.
        my $f = _fixture();
        local $ENV{HOME} = $f->{home};
        my $long_port = Local::WebSocketProbe::free_port();
        Local::WebSocketProbe::set_web_config( $f->{config},
            { host => '127.0.0.1', websocket_port => $long_port } );
        my $server = Developer::Dashboard::WebSocket->new(
            paths => $f->{paths}, idle_seconds => 300, setup_seconds => 30 );
        push @SERVERS, $server;
        my ( $long_started, $long_error );
        {
            local @INC = ( @INC,
                map { "C:\\d2-595-long-road-$_-" . ( 'r' x 180 ) } 1 .. 220 );
            $long_started = eval { $server->start; 1 } ? 1 : 0;
            $long_error   = $@ // '';
        }
        ok( !$long_started,
            'long -I: a command line past the Windows bound never starts a companion on truncated roads' );
        like( $long_error, qr/command line|length|32767|too long|argv/i,
            'long -I: the refusal is loud and names the length bound' );
        eval { $server->stop } if $long_started;
        ok( _within( 5, sub { !_connectable($long_port) } ),
            'long -I: nothing stands on the port afterwards' );

        # The DACL and remote-client refusal, on the live
        # companion control pipes, through the named seam in
        # the header. Absent seam reds by name; no skip.
        my ( $driven, $ready ) = $SEAM ? _driven_up() : ( undef, undef );
        my $report_sub =
          Developer::Dashboard::GoRoutine->can('pipe_security_report');
        my $report = $report_sub && $driven
          ? eval { $report_sub->( $driven->{pid} ) } : undef;
        my $report_error = $@ // '';
        ok( $ready && $report_sub && ref $report eq 'HASH'
              && ref $report->{stdin} eq 'HASH'
              && ref $report->{stdout} eq 'HASH',
            'dacl premise: companion up and GoRoutine::pipe_security_report(pid) answers both live control pipes - an absent seam is a Felix test-seam fault, never a Hugo skip' )
          or diag "ready: " . ( $ready ? 1 : 0 ) . ", seam: "
          . ( $report_sub ? 1 : 0 ) . ", error: $report_error";
        $report ||= {};
        my $sid = _powershell(
            '[System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value' );
        $sid =~ s/\s+//g;
        ok( $sid =~ /\AS-1-[\d-]+\z/
              && _sddl_current_user_only( $report->{stdin}{sddl},  $sid )
              && _sddl_current_user_only( $report->{stdout}{sddl}, $sid ),
            'dacl: both control pipes read back from the OS with a DACL allowing the current user alone - no Everyone, AU, BU, other SID or NULL DACL' )
          or diag "sid $sid, stdin: " . ( $report->{stdin}{sddl} // 'none' )
          . ", stdout: " . ( $report->{stdout}{sddl} // 'none' );
        ok( $report->{stdin}{reject_remote_clients}
              && $report->{stdout}{reject_remote_clients},
            'dacl: both control pipes were created PIPE_REJECT_REMOTE_CLIENTS - a remote client can never reach the control channel' );
        my $pipe_lines = sub {
            my $out = _powershell(
                "[System.IO.Directory]::GetFiles('\\\\.\\pipe\\') | ForEach-Object { [System.IO.Path]::GetFileName(\$_) }" );
            my %line = map { s/\r\z//r => 1 } grep { $_ ne '' } split /\n/, $out;
            return \%line;
        };
        my $names_of = sub {
            my ($r) = @_;
            return map { my $n = $r->{$_}{name} // ''; $n =~ s{.*[\\/]}{}; $n } qw(stdin stdout);
        };
        my @names = $names_of->($report);
        my $lines = $pipe_lines->();
        ok( @names == 2 && $names[0] ne '' && $names[0] ne $names[1]
              && $lines->{ $names[0] } && $lines->{ $names[1] },
            'dacl: the reported pipe names stand as EXACT lines in the OS pipe enumeration, distinct per end - no substring, tied to real pipes' )
          or diag "names: @names";
        my ( $driven2, $ready2 ) = $SEAM ? _driven_up() : ( undef, undef );
        my $report2 = $report_sub && $driven2
          ? eval { $report_sub->( $driven2->{pid} ) } : undef;
        $report2 = {} if ref $report2 ne 'HASH';
        my @four = ( @names, $names_of->($report2) );
        my %distinct = map { $_ => 1 } grep { $_ ne '' } @four;
        my $lines2 = $pipe_lines->();
        ok( $ready2 && @four == 4 && keys %distinct == 4
              && !grep { !$lines2->{$_} } @four,
            'dacl randomness: a second spawn gives four distinct pipe names in all, every one an exact live enumeration line - fixed names red' )
          or diag "names: @four";
        _retire($driven2) if $driven2;
        _retire($driven) if $driven;
    }
};

__END__

=pod

=head1 NAME

t/1239-issue595-frame-driver-windows.t - issue 595 Phase 1 seat (b): the pipe frame driver, the wedged companion, and the Windows deciding cells

=head1 PURPOSE

Drives the companion entry the product itself spawns, over the pipes the
product spawn makes, and judges outcomes only. The valid twin: hello answered
with ready and the real ephemeral port, the wire serving whole, a registry
request answered under its own id, a second bind with address reuse refused
while the holder serves on (the SO_EXCLUSIVEADDRUSE outcome), stop answered
and the process gone. Frame faults on a fresh companion each: malformed
payload, a length past the hard maximum, an unknown type, a stale generation,
a wrong token and a length that lies short are each refused loud with the
channel closed for the generation and nothing applied; a frame truncated at
end of file, a truncated or malformed hello, a hello with no token and a first
frame that is not a hello are loud, never a silent exit. Frames past 64 KiB
cross whole in both directions, the snapshot under a slow reader with the pipe
standing full, judged by exact producer identities. A companion sleeping
inside its setup dies inside ten seconds of its parent being killed outright -
the Windows job kill-on-close and a POSIX end-of-file check that runs in the
blocked state; SIGSTOP is the documented operating-system exception and is not
pinned to the bound. On Windows, a home with real non-ANSI characters, created
and read back through the operating system's Unicode road, must init, serve,
answer status and stop with no mojibake sibling, and a command line past the
32767 bound is refused loud, never silently truncated. The named-pipe DACL
and PIPE_REJECT_REMOTE_CLIENTS are judged on Windows through the named
GoRoutine::pipe_security_report seam (OS read-back SDDL per live control pipe,
current user alone, random names cross-checked against the OS pipe
enumeration); an absent seam reds by name, never a skip and never deferred.

=head1 WHY IT EXISTS

The a7c8ea7 hostile read found the control channel's frame refusals unpinned
(the t/1233 residuals), a truncated frame at end of file unnamed, and Windows
unproven at the deciding seam: PIPE_NOWAIT may refuse a hello or cut a frame
past the pipe buffer, no job object or held handle stood, ANSI roads faced a
Unicode home, the listener was not exclusive, and a long library road list
could truncate silently. The 20 Dec adjudication ordered a driver over pipes
and real Windows cells, no residual and no vacuous bytes. Private frame bytes
are not pinned: valid frames are built by the product encoder and answers read
by the product decoder, so only outcomes and bounds are judged.

=head1 WHEN TO USE

Run it when the control channel, the companion entry, the spawn pipes, the
Windows process machinery or the listener bind changes. The Windows subtest
judges on the Windows leg; the driver, big-frame and wedge subtests run on
every platform, so the Windows hello and pipe behaviour are judged by the same
cells there.

=head1 HOW TO USE

Run with prove in the usual way. One fixture home, ephemeral or free loopback
ports, a fresh driven companion per fault, one wedged parent process, and on
Windows a real non-ANSI home staged through PowerShell. Every wait is bounded
and every process is cleaned up on every path.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test, part of the issue 595
Phase 1 pins beside t/1230 to t/1237, t/1240 and t/1241.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1239-issue595-frame-driver-windows.t

=head1 EXPECTED STATE

At the issue 595 implementation after the Phase 3 product round: all cells
pass on threaded and threadless perls alike, with only the named skips (the
Windows cells off Windows; the SDDL parser table runs everywhere). On
the composed head cf4e6cab the opening run's exact reds stand in the record the
parent keeps; the expected faults are the silent truncated and hello refusals
and the sleeping companion outliving its killed parent, with the Windows cells
deciding on their own leg.

=cut
