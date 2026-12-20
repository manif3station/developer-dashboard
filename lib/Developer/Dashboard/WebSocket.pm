package Developer::Dashboard::WebSocket;

use strict;
use warnings;
our $VERSION = '6.59';

use Digest::SHA qw(sha1);
use Encode ();
use Errno ();
use Fcntl qw(O_NONBLOCK O_RDWR O_WRONLY);
use File::Spec;
use IO::Select;
use IO::Socket::INET;
use MIME::Base64 qw(encode_base64);
use Scalar::Util qw(refaddr);
use Time::HiRes ();

use Developer::Dashboard::Config;
use Developer::Dashboard::EnvLoader;
use Developer::Dashboard::GoRoutine qw(spawn process_exited terminate_process wait_process write_stdin close_stdin read_stdout close_stdout read_own_stdin write_own_stdout);
use Developer::Dashboard::JSON qw(json_encode json_encode_with_options json_decode);
use Developer::Dashboard::Platform qw(is_windows);
use POSIX ();

# The per-producer input queue bound for the send verb (item 85):
# 64 KiB of buffered payload bytes. A single payload over the
# bound is refused whole, and a send that would carry the queue
# past it draws the queue-full refusal.
use constant INPUT_QUEUE_MAX => 65536;

# Item 80: a WebSocket server built from the ground up. Transport is
# Perl core sockets only (IO::Socket::INET), with the RFC 6455
# handshake and framing implemented in this module. Concurrency is the
# GoRoutine family only: the serving loop runs in a companion
# process started with spawn() (issue 595, so realtime needs no
# interpreter threads), command producers are started with spawn()
# beside it, fan-out state crosses between the companion and the
# caller over the inherited pipe pair, shutdown is a stop frame
# judged by its verdict, and no other process or thread machinery is
# touched anywhere in the module.

use constant WS_GUID   => '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
use constant RECENT_LINES     => 50;
use constant MAX_FRAME_PAYLOAD => 4_194_304;
use constant MAX_HANDSHAKE_BYTES => 16_384;
use constant MAX_CLIENTS => 64;
use constant SELECT_SET_BOUND => 60;
use constant MAX_OUT_BUFFER    => 1_048_576;

my $NEXT_SERVER_ID = 0;

# Issue 595 lifecycle: the one companion this process's serve loop
# ticks (a web process serves one web service), and, in the
# companion itself, the control pipe moved off STDOUT. Both are
# process state by nature: the tick is called from server loops
# that hold no server object, and the pipe is this process's own.
my $STANDING;
my $CONTROL_OUT_FH;
my $CHLD_HOOKED;

# new(%args)
# Builds a WebSocket server object. The server does not listen until
# start() is called.
# Input: paths (a PathRegistry for the dashboard home) and optional
#        idle_seconds (how long an identity may sit with no listener
#        before its producer is terminated; 30 when omitted, which is
#        the production window - the constructor argument is the
#        configuration seam the tests use) and optional
#        handshake_seconds (how long a connection may take to
#        complete its handshake before the server closes it; 30
#        when omitted, the same production window) and optional
#        setup_seconds (how long start() waits for the companion's
#        first setup outcome before reporting the start
#        as failed; 5 when omitted) and optional
#        liveness_seconds (issue 549: how long an open connection
#        may receive nothing before it is dropped and its slot
#        and producers reclaimed; 45 when omitted, the production
#        bound, with the ping and heartbeat beat at a third).
# Output: server object.
sub new {
    my ( $class, %args ) = @_;
    my $paths = $args{paths} or die "WebSocket server needs a paths registry\n";
    my $idle  = defined $args{idle_seconds} ? $args{idle_seconds} : 30;
    die "idle_seconds must be a non-negative number\n"
      if $idle !~ /\A\d+(?:\.\d+)?\z/;
    my $handshake = defined $args{handshake_seconds} ? $args{handshake_seconds} : 30;
    die "handshake_seconds must be a non-negative number\n"
      if $handshake !~ /\A\d+(?:\.\d+)?\z/;
    my $setup = defined $args{setup_seconds} ? $args{setup_seconds} : 5;
    die "setup_seconds must be a non-negative number\n"
      if $setup !~ /\A\d+(?:\.\d+)?\z/;
    my $liveness = defined $args{liveness_seconds} ? $args{liveness_seconds} : 45;
    die "liveness_seconds must be a non-negative number\n"
      if $liveness !~ /\A\d+(?:\.\d+)?\z/;
    my $id = join( ':', ++$NEXT_SERVER_ID, $$, refaddr( \$paths ) );
    my $self = bless {
        id           => $id,
        paths        => $paths,
        idle_seconds => $idle + 0,
        handshake_seconds => $handshake + 0,
        setup_seconds => $setup + 0,
        liveness_seconds => $liveness + 0,
        running      => 0,
        port         => undef,
        host         => undef,
        producer_map => {},
        generation   => 0,
        on_down      => ( ref $args{on_down} eq 'CODE' ? $args{on_down} : undef ),
    }, $class;
    return $self;
}

# ---------------------------------------------------------------------
# Issue 595: the companion process and its control channel.
#
# The serving loop runs in a companion process of its own, the same
# perl ($^X) on the same library roads, never on a plain go() engine
# thread: a plain go() callback needs a perl built with interpreter
# threads, and realtime must not. The companion binds its own
# listener and reports the real host and port back; the parent holds
# no copy of the socket. The one road between them is the inherited
# pipe pair the spawn itself made - the companion's stdin and stdout,
# its stderr on the dashboard log's stderr file - so no control
# listener exists for any local caller to connect to, and no token
# ever stands in argv or the environment. Frames are length-prefixed
# JSON under a hard bound, every frame carrying the generation and
# the random spawn token the hello issued; text that may be bytes
# (paths, identities, errors) travels base64, so a name crosses
# whole, byte for byte. The message set is small and closed: hello,
# starting, ready, failed, registry, registry_request, stop and
# stopped. Registry snapshots coalesce latest-wins and neither side
# ever blocks on the other; verdicts never coalesce. Config is read
# once, by the parent, and frozen into the hello: the companion
# never re-reads web settings for that generation, so two reads
# cannot disagree mid-edit. There is no automatic restart of a dead
# companion: its death is loud, realtime is down, and recovery is a
# stop and a start.
# ---------------------------------------------------------------------

# The hard control-frame maximum, 16 MiB (issue 595). The largest
# legitimate frames are the hello (paths and frozen settings), a
# registry snapshot (every standing identity, base64 - a home with
# tens of thousands of long collector names still fits), and a
# stopped verdict carrying every teardown failure whole. 16 MiB
# clears those by orders of magnitude while staying a hard ceiling,
# and it is a ceiling rather than an allocation: a receiver refuses
# a length past it before believing a single body byte, its buffer
# grows only by bytes that really arrive, one capped drain at a
# time, and a sender refuses a frame past it outright.
# Hugo reads this bound by name at the security scan.
use constant CONTROL_FRAME_MAX => 16_777_216;

# The control queues, bounded in count and in bytes in both
# directions (issue 595, ruling 2). The companion's verdict queue
# holds at most 512 frames and 32 MiB - two whole maximum frames,
# far past the handful of lifecycle frames and registry replies a
# reading parent ever leaves standing - and a frame that would pass
# either bound is a loud channel fault, because verdicts never
# coalesce and never drop silently; what already stands queued
# stands. The registry snapshot beside it is one latest-wins slot,
# never a queue. The parent's side holds at most 512 lifecycle
# frames and 1 MiB of them (one lone frame up to the frame maximum
# excepted, so a hello can never be refused for its own size), and
# registry requests coalesce into one latest-wins slot, so a wedged
# companion can grow neither side and a stop frame is never lost
# behind a request flood. One drain either way stops once
# CONTROL_DRAIN_MAX bytes have moved, so no single tick can starve
# the web or the serving loop behind a flood; the rest stands for
# the next.
use constant CONTROL_QUEUE_MAX_FRAMES => 512;
use constant CONTROL_QUEUE_MAX_BYTES  => 33_554_432;
use constant CONTROL_PARENT_MAX_BYTES => 1_048_576;
use constant CONTROL_DRAIN_MAX        => 1_048_576;

# _bytes_b64($value) and _b64_bytes($value)
# One byte string to and from the control channel's base64. A value
# standing as decoded text is encoded UTF-8 first, the bytes the
# filesystem and the wire would have carried; bytes stand as they
# arrived. Undef stays undef.
# Input: a string or undef.
# Output: base64 text, bytes, or undef.
sub _bytes_b64 {
    my ($value) = @_;
    return undef if !defined $value;
    $value = Encode::encode( 'UTF-8', $value ) if utf8::is_utf8($value);
    return encode_base64( $value, '' );
}

sub _b64_bytes {
    my ($value) = @_;
    return undef if !defined $value;
    return MIME::Base64::decode_base64($value);
}

# _control_frame_bytes($frame)
# One control frame on the wire: a four-byte big-endian length, then
# the frame as JSON. Every string in a frame is ASCII by construction
# (base64 where bytes may stand), so the JSON is bytes whole.
# Input: frame hash reference.
# Output: byte string.
sub _control_frame_bytes {
    my ($frame) = @_;
    my $json = json_encode($frame);
    die "websocket control frame is past the bound\n"
      if length $json > CONTROL_FRAME_MAX;
    return pack( 'N', length $json ) . $json;
}

# _control_frames_from($buffer_ref)
# Takes every whole frame standing at the head of a control buffer,
# leaving any partial frame in it. A length past the bound, or bytes
# that are not a frame object, die: the channel is the spawn's own
# pipe pair, so anything else on it is a fault, never something to
# skip over and resynchronise past.
# Input: buffer scalar reference.
# Output: the frames, hash references.
sub _control_frames_from {
    my ($buffer) = @_;
    my @frames;
    while ( length ${$buffer} >= 4 ) {
        my $length = unpack 'N', substr( ${$buffer}, 0, 4 );
        die "websocket control frame length $length is past the bound\n"
          if $length > CONTROL_FRAME_MAX;
        last if length ${$buffer} < 4 + $length;
        my $json = substr( ${$buffer}, 4, $length );
        substr( ${$buffer}, 0, 4 + $length ) = '';
        my $frame = eval { json_decode($json) };
        die "websocket control channel carried a malformed frame\n"
          if ref $frame ne 'HASH' || !defined $frame->{type};
        push @frames, $frame;
    }
    return @frames;
}

# _spawn_token()
# The generation's random spawn token, 128 bits of operating-system
# randomness as hex. It travels only in control frames: never in
# argv, where ps reads it, and never in the environment.
# Input: none.
# Output: token string.
sub _spawn_token {
    require Crypt::URandom;
    return unpack 'H*', Crypt::URandom::urandom(16);
}

# _frozen_web_settings($settings)
# The web settings as the parent read them, in the hello's shape:
# every scalar by name, the host and the SSL names base64. The
# companion serves this generation from exactly this and reads no
# web settings of its own.
# Input: web settings hash reference.
# Output: frozen hash reference.
sub _frozen_web_settings {
    my ($settings) = @_;
    return {
        host_b64              => _bytes_b64( $settings->{host} ),
        port                  => $settings->{port} + 0,
        websocket_port        => $settings->{websocket_port} + 0,
        workers               => $settings->{workers} + 0,
        ssl                   => $settings->{ssl} ? 1 : 0,
        no_editor             => $settings->{no_editor} ? 1 : 0,
        no_indicators         => $settings->{no_indicators} ? 1 : 0,
        ssl_validity_days     => $settings->{ssl_validity_days} + 0,
        ssl_subject_alt_names => [
            map { _bytes_b64($_) } @{ $settings->{ssl_subject_alt_names} || [] }
        ],
    };
}

# _thawed_web_settings($frozen)
# The hello's frozen web settings back in web_settings' own shape.
# Input: frozen hash reference.
# Output: web settings hash reference.
sub _thawed_web_settings {
    my ($frozen) = @_;
    return {
        host                  => _b64_bytes( $frozen->{host_b64} ),
        port                  => $frozen->{port} + 0,
        websocket_port        => $frozen->{websocket_port} + 0,
        workers               => $frozen->{workers} + 0,
        ssl                   => $frozen->{ssl} ? 1 : 0,
        no_editor             => $frozen->{no_editor} ? 1 : 0,
        no_indicators         => $frozen->{no_indicators} ? 1 : 0,
        ssl_validity_days     => $frozen->{ssl_validity_days} + 0,
        ssl_subject_alt_names => [
            map { _b64_bytes($_) } @{ $frozen->{ssl_subject_alt_names} || [] }
        ],
    };
}

# start()
# Reads the web settings through Config once, freezes them with the
# paths and the timing knobs into the hello, spawns the companion
# process, and blocks to proven readiness: the companion binds the
# listener itself and reports the real host and port, so readiness
# is claimed only when the owned companion answers - a foreign
# holder, a wrong server or a merely bound socket can never green
# it. Port 0 is allowed and the real port is known from readiness.
# One lifecycle rule: start() returns with the companion serving,
# or it dies with the companion ended and reaped and nothing held,
# so a not-running server never leaves a bound port or an orphaned
# process behind. A held port dies with the companion's own bind
# error whole, naming host:port, the holder untouched: never
# killed, never port-walking, never a silent second server.
# setup_seconds bounds the hello and the serving setup together,
# from the companion's boot frame; the interpreter and module
# load carry the boot bound alone, because a slow box loading
# the module is not a setup that blocked.
# Input: none.
# Output: true value.
sub start {
    my ($self) = @_;
    if ( $self->{running} ) {

        # Never up-forever (issue 595): a generation whose
        # companion has died is not a running server to answer
        # success for. The tick judges it now; recovery is the
        # ruled stop and a start, never a silent second companion
        # beside the dead generation's record.
        $self->tick;
        die "websocket realtime is down: the companion for this "
          . "generation has exited or its control channel closed; "
          . "recovery is a stop and a start\n"
          if $self->{down_warned};
        return 1;
    }
    if ( $self->{companion_pid} ) {
        die "websocket companion $self->{companion_pid} is still "
          . "standing and was not proven stopped; no second "
          . "companion is started beside it\n"
          if !$self->_companion_exited;
        $self->_reap_companion;
    }
    my $config   = Developer::Dashboard::Config->for_paths( $self->{paths} );
    my $settings = $config->web_settings;
    $self->{generation}++;
    $self->{producer_map}   = {};
    $self->{stop_error}     = undef;
    $self->{control_in}     = '';
    $self->{control_out}    = '';
    $self->{control_frames} = 0;
    $self->{control_request} = undef;
    $self->{control_eof}    = 0;
    $self->{control_fault}  = undef;
    $self->{down_warned}    = 0;
    $self->{stopping}       = 0;
    $self->{registry_reply} = 0;
    $self->{events}         = {};
    $self->{spawn_token}    = _spawn_token();
    $self->{companion_reaped} = 0;
    _hook_child_reap();

    # The companion's stderr is the dashboard log's own stderr
    # file, where the web process's warnings already stand: its
    # stdout is the control channel and carries frames only.
    my $stderr = File::Spec->rel2abs(
        File::Spec->catfile( $self->{paths}->logs_root, 'dashboard.log.stderr' ) );
    $self->{companion_stderr} = $stderr;

    # The same perl on the same library roads: every string road
    # of this process's @INC, absolutised so the companion reads
    # the same tree whatever directory it stands in, in order.
    # No environment is added or changed, and argv carries no
    # secret, no home and no configuration - all of that rides
    # the hello frame on the pipe.
    my @roads;
    my %seen;
    for my $road (@INC) {
        next if !defined $road || ref $road || $road eq '';
        my $absolute = File::Spec->rel2abs($road);
        push @roads, $absolute if !$seen{$absolute}++;
    }
    my %descriptors_before = map { $_ => 1 } _open_descriptors();
    my $pid = spawn(
        [   $^X,
            ( map { "-I$_" } @roads ),
            '-MDeveloper::Dashboard::WebSocket',
            '-e', 'Developer::Dashboard::WebSocket::_run_companion()',
        ],
        {   stdin_pipe    => 1,
            stdout_pipe   => 1,
            stderr        => $stderr,
            process_group => 1,

            # Windows containment (issue 595): the companion
            # runs in a Job Object created for it, kill on
            # close, assigned before it runs free, and the
            # spawn holds its process handle. A parent killed
            # outright closes the job handle by the operating
            # system's own hand, so a companion wedged in its
            # setup - and every producer under it - dies with
            # the parent inside the bound, and termination
            # acts on the held job, never a reopened pid.
            ( is_windows() ? ( job_object => 1 ) : () ),
        }
    );
    $self->{companion_pid} = $pid;

    # The control pipe ends this spawn opened, by descriptor
    # (issue 595): the native registry holds them, so they are
    # known here only as the descriptors the spawn added. A web
    # worker forked after this start closes exactly these in
    # close_control_in_child, so no worker holds a control end
    # open past the master's death or reads the channel.
    $self->{control_descriptors} =
      [ grep { !$descriptors_before{$_} } _open_descriptors() ];

    # The owned identity, recorded at the spawn: the pid this
    # process spawned, its start token where the table shows it,
    # the generation and the spawn token. Pid alone is never
    # trusted at a signal (see _signal_companion).
    $self->{companion_root_token} = _capture_root_token($pid);

    my $started = eval {
        $self->_send_control(
            {   type              => 'hello',
                web_pid           => $$ + 0,
                idle_seconds      => $self->{idle_seconds} + 0,
                handshake_seconds => $self->{handshake_seconds} + 0,
                setup_seconds     => $self->{setup_seconds} + 0,
                liveness_seconds  => $self->{liveness_seconds} + 0,
                web_settings      => _frozen_web_settings($settings),
                paths             => $self->{paths}->_companion_snapshot,
            }
        );
        $self->_await_setup($settings);
        1;
    };
    if ( !$started ) {
        my $error = $@ || 'unknown error';
        # The cleanup half of the lifecycle rule: a companion
        # still standing - blocked in its setup past the bound,
        # say - is ended on its proven identity and reaped here,
        # so the cancelled generation can never finish setup
        # late and serve, and nothing is held.
        $self->_end_companion;
        $self->{running}      = 0;
        $self->{port}         = undef;
        $self->{host}         = undef;
        $self->{producer_map} = {};
        die $error;
    }
    $self->{running} = 1;
    $STANDING        = $self;
    return 1;
}

# _hook_child_reap()
# A companion that exits while nobody is looking must not stand
# a zombie for kill 0 to call up (issue 595). The serve loops
# tick, but a direct caller's process has no loop, so the child
# signal collects the standing companion and nothing else: one
# nonblocking wait on the owned pid, a flag for the judgements,
# and the previous handler chained whole. No channel is read and
# no verdict is built in the handler - the tick and the stop judge
# the death where they stand. Starman's master installs its own
# reaper over this one, which collects the companion the same way.
# Input: none.
# Output: nothing.
sub _hook_child_reap {
    return if is_windows() || $CHLD_HOOKED++;
    my $previous = $SIG{CHLD};
    $SIG{CHLD} = sub {
        my $server = $STANDING;
        if ( $server && $server->{companion_pid} ) {
            local $?;
            my $collected = waitpid( $server->{companion_pid}, POSIX::WNOHANG() );
            $server->{companion_reaped} = 1
              if $collected == $server->{companion_pid};
        }
        $previous->() if ref $previous eq 'CODE';
        return;
    };
    return;
}

# _open_descriptors()
# This process's open descriptor numbers, POSIX, from the
# descriptor directory the platform shows; the directory handle
# reading it is not counted. Empty on Windows, where workers are
# not forked from the serve and handles are the native layer's.
# Input: none.
# Output: descriptor numbers.
sub _open_descriptors {
    return () if is_windows();
    for my $dir ( '/proc/self/fd', '/dev/fd' ) {
        next if !opendir( my $dh, $dir );
        my $own = fileno $dh;
        my @fds = grep { /\A\d+\z/ && ( !defined $own || $_ != $own ) } readdir $dh;
        closedir $dh;
        return @fds;
    }
    return ();
}

# _note_down($why?)
# The companion's death, named once (issue 595, Michael's option
# 2): the registry of a dead companion is no registry, so the map
# clears; one realtime-down line stands in the log for the one
# death, never a line a tick; and the serve's on_down records the
# state for /system/status in the same moment. Nothing restarts.
# Input: optional cause text.
# Output: nothing.
sub _note_down {
    my ( $self, $why ) = @_;
    $self->{producer_map} = {};
    return if $self->{down_warned};
    $self->{down_warned} = 1;
    $why ||= $self->{control_fault}
      || "the websocket companion exited and its control channel closed\n";
    chomp $why;
    warn "websocket realtime is down: $why; "
      . "nothing restarts it, recovery is a stop and a start "
      . "(companion stderr: $self->{companion_stderr})\n";
    if ( my $on_down = $self->{on_down} ) {
        my $recorded = eval { $on_down->(); 1 };
        warn "websocket realtime state could not be recorded: $@"
          if !$recorded;
    }
    return;
}

# tick()
# The standing serve's pump and reap (issue 595): reads whatever
# the companion has said without waiting, and where the channel
# has ended or the companion has exited, names the death loud
# once and reaps what has exited, so no zombie reads up and the
# log never waits on an HTTP request or a producer_count to learn
# of a mid-serve death. A channel ended over a process still
# standing is down all the same; ending that process is stop()'s
# escalation, never a tick's guess. Called by the serve loops
# (Starman's parent idle hook, the SSL frontend) through
# tick_standing.
# Input: none.
# Output: true where realtime is down.
sub tick {
    my ($self) = @_;
    return 0 if !$self->{running} || $self->{stopping};
    $self->_pump_control;
    if ( $self->{companion_pid} && $self->_companion_exited ) {
        $self->_pump_control;
        $self->_note_down;
        $self->_reap_companion;
    }
    return $self->{down_warned} ? 1 : 0;
}

# standing_companion()
# Whether this process holds the standing companion a serve
# loop would tick (issue 595). The Windows standalone serve
# asks before it binds: with a companion held its listener
# ticks between accept slices, with none the stock blocking
# road stands byte for byte.
# Input: none.
# Output: boolean.
sub standing_companion {
    return $STANDING ? 1 : 0;
}

# tick_standing()
# Ticks this process's standing companion, at most four times a
# second however short the calling loop's slice is, and does
# nothing where this process holds none.
# Input: none.
# Output: nothing.
sub tick_standing {
    my $server = $STANDING or return;
    my $now = Time::HiRes::time();
    return if $server->{ticked_at} && $now - $server->{ticked_at} < 0.25;
    $server->{ticked_at} = $now;
    my $ticked = eval { $server->tick; 1 };
    warn "websocket companion tick failed: $@" if !$ticked;
    return;
}

# close_control_in_child()
# In a web worker forked from the serve: closes the control pipe
# ends the companion's spawn opened in the master, and drops the
# copied companion record whole, so the worker holds no control
# descriptor, keeps no end of file from arriving, and can never
# tick, signal or reap a companion that is the master's child.
# Only over a companion still held: where the master has reaped
# it the numbers may have been reissued, and nothing is closed.
# Input: none.
# Output: nothing.
sub close_control_in_child {
    my $server = $STANDING or return;
    $STANDING = undef;
    return if !$server->{companion_pid};
    POSIX::close($_) for @{ $server->{control_descriptors} || [] };
    $server->{companion_pid}        = undef;
    $server->{companion_root_token} = undef;
    $server->{control_descriptors}  = [];
    $server->{running}              = 0;
    return;
}

# _send_control($frame)
# Queues one frame for the companion, stamped with this generation
# and its spawn token, and tries the pipe at once without ever
# waiting on it: what a full pipe will not take stands queued for
# the next pump.
# Input: frame hash reference.
# Output: nothing.
sub _send_control {
    my ( $self, $frame ) = @_;
    $frame->{generation} = $self->{generation} + 0;
    $frame->{token}      = $self->{spawn_token};
    my $bytes = _control_frame_bytes($frame);

    # A stop ends the generation, so a registry request still in
    # its slot is spent: it must never ride out behind the stop.
    $self->{control_request} = undef if $frame->{type} eq 'stop';
    my $standing = length( $self->{control_out} // '' );
    if (   ( $self->{control_frames} || 0 ) >= CONTROL_QUEUE_MAX_FRAMES
        || ( $standing && $standing + length $bytes > CONTROL_PARENT_MAX_BYTES ) )
    {
        die "websocket parent control queue full, queue bound of "
          . CONTROL_QUEUE_MAX_FRAMES . " frames and "
          . CONTROL_PARENT_MAX_BYTES . " bytes reached\n";
    }
    $self->{control_out} .= $bytes;
    $self->{control_frames} = ( $self->{control_frames} || 0 ) + 1;
    $self->_flush_control;
    return;
}

# _flush_control()
# Writes what the companion's stdin pipe will take right now. A
# full pipe is not a wait and a dead reader is not a signal: the
# death itself is judged where the channel is read.
# Input: none.
# Output: nothing.
sub _flush_control {
    my ($self) = @_;
    my $pid = $self->{companion_pid} or return;
    my $moved = 0;
    while (1) {
        if ( !length( $self->{control_out} // '' ) ) {
            $self->{control_frames} = 0;
            last if !defined $self->{control_request};
            $self->{control_out}     = delete $self->{control_request};
            $self->{control_frames}  = 1;
        }
        last if $moved >= CONTROL_DRAIN_MAX;
        my $written = write_stdin( $pid, $self->{control_out} );
        if ( !defined $written ) {
            if ( !$!{EAGAIN} && !$!{EWOULDBLOCK} ) {
                $self->{control_out}     = '';
                $self->{control_frames}  = 0;
                $self->{control_request} = undef;
            }
            return;
        }
        last if $written == 0;
        $moved += $written;
        substr( $self->{control_out}, 0, $written ) = '';
    }
    return;
}

# _pump_control()
# Reads whatever the companion has said, whole frames only, and
# judges each against this generation and its token before it
# counts for anything: a stale generation, a wrong token, a
# malformed or unknown frame is a channel fault, loud and final
# for the generation, never skipped. Registry snapshots land as
# the newest producer map; the lifecycle frames stand by name for
# the wait that wants them. End of file while the server runs and
# nobody is stopping it is the companion's death, named at once:
# realtime is down and nothing restarts it silently.
# Input: none.
# Output: nothing.
sub _pump_control {
    my ($self) = @_;
    my $pid = $self->{companion_pid} or return;
    $self->_flush_control;
    return if $self->{control_eof};
    my $drained = 0;
    my $empty   = 0;
    while ( $drained < CONTROL_DRAIN_MAX ) {
        my $bytes = read_stdout($pid);
        if ( !defined $bytes ) {
            if ( $!{EAGAIN} || $!{EWOULDBLOCK} ) { $empty = 1; last }
            $self->{control_eof} = 1;
            last;
        }
        if ( $bytes eq '' ) {
            $self->{control_eof} = 1;
            last;
        }
        $drained += length $bytes;
        $self->{control_in} .= $bytes;
    }

    # A companion proven exited behind a pipe read empty is down
    # even where some other holder of a pipe end keeps end of file
    # from arriving; bytes still standing are read first, so a
    # verdict queued behind a flood is never cut off by the exit.
    $self->{control_eof} = 1
      if !$self->{control_eof} && $empty && $self->_companion_exited;
    my @frames = eval { _control_frames_from( \$self->{control_in} ) };
    if ($@) {
        $self->{control_fault} = $@;
        $self->{control_eof}   = 1;
        @frames                = ();
    }
    for my $frame (@frames) {
        if ( $frame->{type} eq 'booted' ) {

            # The one frame before the hello (see _run_companion):
            # the pipe pair itself is its credential, the token
            # is not known to the companion yet, and it must name
            # the owned pid. It carries no state and answers no
            # wait but the boot bound.
            if ( ( $frame->{pid} // 0 ) != $self->{companion_pid} ) {
                $self->{control_fault} =
                  "websocket control channel carried a boot frame for another process\n";
                $self->{control_eof} = 1;
                last;
            }
            $self->{events}{booted} = $frame;
            next;
        }
        if (   ( $frame->{generation} // -1 ) != $self->{generation}
            || ( $frame->{token} // '' ) ne $self->{spawn_token} )
        {
            $self->{control_fault} =
              "websocket control channel carried a frame for another generation or token\n";
            $self->{control_eof} = 1;
            last;
        }
        my $type = $frame->{type};
        if ( $type eq 'registry' ) {
            # Identities cross as UTF-8 bytes (issue 549) and are
            # character strings here: decode once, so producer_count
            # finds a non-ASCII collector under its subscriber identity.
            $self->{producer_map} = {
                map {
                    Encode::decode( 'UTF-8', _b64_bytes($_), Encode::FB_DEFAULT() ) => 1
                } @{ $frame->{identities} || [] }
            };
            $self->{registry_reply} = $frame->{request_id}
              if defined $frame->{request_id}
              && $frame->{request_id} > $self->{registry_reply};
        }
        elsif ( $type =~ /\A(?:starting|ready|failed|stopped)\z/ ) {
            $self->{events}{$type} = $frame;
        }
        else {
            $self->{control_fault} =
              "websocket control channel carried an unknown frame type '$type'\n";
            $self->{control_eof} = 1;
            last;
        }
    }
    # A dead companion's last snapshot is no registry (issue 595):
    # the count reads zero from the close, whatever stood before,
    # stopping or not; a running serve also names the death loud
    # once and records it (see _note_down).
    $self->{producer_map} = {} if $self->{control_eof};
    $self->_note_down
      if $self->{control_eof} && $self->{running} && !$self->{stopping};
    return;
}

# _companion_exited()
# Whether the companion has exited, without collecting it: the
# exit status and the reap belong to the ending that judges them.
# Input: none.
# Output: boolean.
sub _companion_exited {
    my ($self) = @_;
    my $pid = $self->{companion_pid} or return 1;
    return 1 if $self->{companion_reaped};
    my $exited = eval { process_exited($pid) };
    # An exception is never an exit (issue 595): a process that
    # could not be inspected stands unproven, and no success,
    # reap or record drop is built on it.
    return defined $exited ? ( $exited ? 1 : 0 ) : 0;
}

# _wait_control($seconds, $done)
# Pumps the channel in short slices until the caller's judgement
# stands or the bound runs out. Every wait on the companion is
# this shape: bounded, and reading while it waits, so a companion
# owing frames never wedges against a parent that stopped reading.
# Input: bound in seconds and a code reference.
# Output: true where the judgement stood inside the bound.
sub _wait_control {
    my ( $self, $seconds, $done ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while (1) {
        $self->_pump_control;
        return 1 if $done->();
        return 0 if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep(0.005);
    }
}

# _await_setup($settings)
# Waits for the companion to boot, then for its hello and first
# setup outcome inside setup_seconds together (issue 595): the
# interpreter and module load carry the boot bound alone, named
# by the booted frame, and everything after it - reading the
# hello, the seams, the bind, the state - stands inside the one
# setup bound, so a hello that blocks can never hide inside a
# minute of boot allowance. Ready is judged before it counts:
# the owned pid, the snapshot host, a real port, the configured
# port itself where one was configured, and then the companion
# proven serving by its own registry answer, so end of file or
# an exit just after ready is a failed start, never up for a
# dead companion. A failure dies carrying the companion's error
# whole, the bind error included.
# Input: the frozen web settings.
# Output: true value.
sub _await_setup {
    my ( $self, $settings ) = @_;
    my $booted = $self->_wait_control(
        60,
        sub { $self->{events}{booted} || $self->{control_eof} }
    );
    die "websocket companion did not boot within 60 seconds "
      . "(companion stderr: $self->{companion_stderr})\n"
      if !$booted;
    my $deadline = Time::HiRes::time() + $self->{setup_seconds};
    my $left = sub {
        my $remaining = $deadline - Time::HiRes::time();
        return $remaining > 0 ? $remaining : 0;
    };
    my $answered = $self->{control_eof}
      ? 1
      : $self->_wait_control(
        $left->(),
        sub {
            $self->{events}{ready}
              || $self->{events}{failed}
              || $self->{control_eof};
        }
      );
    die "websocket serving setup did not complete within $self->{setup_seconds} seconds"
      . " (the hello and the setup together)\n"
      if !$answered;
    if ( my $failed = $self->{events}{failed} ) {
        my $error = _b64_bytes( $failed->{error_b64} ) // 'unknown error';
        $error .= "\n" if $error !~ /\n\z/;
        die $error;
    }
    my $ready = $self->{events}{ready};
    if ( !$ready || $self->{control_eof} ) {
        my $why = $self->{control_fault}
          || ( $ready
            ? "the websocket companion exited just after ready and its control channel closed\n"
            : "the websocket companion exited before it was ready\n" );
        chomp $why;
        die "$why (companion stderr: $self->{companion_stderr})\n";
    }
    my $host = _b64_bytes( $ready->{host_b64} ) // '';
    my $port = $ready->{port};
    die "websocket companion readiness named another process or address, so it was refused\n"
      if ( $ready->{pid} // 0 ) != $self->{companion_pid}
      || $host ne $settings->{host}
      || !defined $port
      || $port !~ /\A\d+\z/
      || $port < 1
      || $port > 65535
      || ( $settings->{websocket_port} && $port != $settings->{websocket_port} );

    # Ready is a claim; the registry answer is the companion in
    # its serving loop, standing. A crash between the two frames
    # lands here as end of file or a proven exit and fails the
    # start whole.
    my $id = ++$self->{registry_request};
    $self->_send_control( { type => 'registry_request', request_id => $id + 0 } );
    $self->_wait_control(
        $left->(),
        sub {
            $self->{registry_reply} >= $id
              || $self->{control_eof}
              || $self->_companion_exited;
        }
    );
    if ( $self->{registry_reply} < $id ) {
        die "the websocket companion exited just after ready and its "
          . "control channel closed (companion stderr: $self->{companion_stderr})\n"
          if $self->{control_eof} || $self->_companion_exited;
        die "websocket serving setup did not complete within $self->{setup_seconds} seconds"
          . " (the hello and the setup together)\n";
    }
    $self->{host} = $host;
    $self->{port} = $port + 0;
    return 1;
}

# _signal_companion($signal)
# Signals the companion by its exact pid, only where its identity
# is proven at the send, the producer discipline whole (see
# _signal_producer): the start token captured at the spawn judged
# by the native validate-and-signal step, or, tokenless, the
# kernel still holding it as this process's own unreaped child in
# the same moment. A number reissued to a stranger is never
# signalled, and no port lookup stands anywhere in this file.
# Input: signal name.
# Output: true where the signal was sent.
sub _signal_companion {
    my ( $self, $signal ) = @_;
    return _signal_producer(
        {   pid        => $self->{companion_pid},
            root_token => $self->{companion_root_token},
        },
        $signal
    );
}

# _wait_slices($seconds, $done)
# _wait_control's shape at a slice a process table read can
# stand: the escalation judges standing families from the table,
# and reading it every five milliseconds would be the wait.
# Input: bound in seconds and a code reference.
# Output: true where the judgement stood inside the bound.
sub _wait_slices {
    my ( $self, $seconds, $done ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while (1) {
        $self->_pump_control;
        return 1 if $done->();
        return 0 if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep(0.05);
    }
}

# _escalate_companion($deadline)
# Ends a companion that would not end on its stop frame, its
# family with it and never orphaned (issue 595): the proven
# descendants are censused by token before the first signal -
# the producers stand in groups of their own, so no group signal
# reaches them, and a companion killed first breaks every chain
# the census walks - then TERM to the companion and each
# censused pid exact, a bounded interval, and KILL for whatever
# stands, all inside the caller's deadline. On Windows the
# native terminate carries the job; there is no table to census.
# Every signal's return is checked: a signal that could not be
# sent over a process still standing is a failure by name, never
# an exit. The caller judges the exit itself.
# Input: absolute deadline.
# Output: failure texts.
sub _escalate_companion {
    my ( $self, $deadline ) = @_;
    my @failures;
    my $targets = {};
    if ( !is_windows() && $self->{companion_pid} ) {
        my ( $table, $rows, $absent ) = _table_snapshot();
        if ($absent) {
            _warn_table_absent();
        }
        else {
            my $record = {
                pid        => $self->{companion_pid},
                root_token => $self->{companion_root_token},
            };
            $targets = _proven_descendants( $record, $table, $rows ) || {};
            $self->{companion_root_token} = $record->{root_token};
        }
    }
    my $standing = sub {
        return 1 if $self->{companion_pid} && !$self->_companion_exited;
        return _termination_standing( [], [$targets] );
    };
    my $left = sub {
        my $remaining = $deadline - Time::HiRes::time();
        return $remaining > 0 ? $remaining : 0;
    };
    for my $step ( [ TERM => 1 ], [ KILL => undef ] ) {
        my ( $signal, $interval ) = @{$step};
        last if !$standing->();
        my $sent = $self->{companion_pid} && !$self->_companion_exited
          ? $self->_signal_companion($signal)
          : 1;
        _signal_targets( $targets, $signal );
        push @failures,
          "the $signal could not be sent to the websocket companion "
          . 'on a proven identity, so its exit was not proven'
          if !$sent && $self->{companion_pid} && !$self->_companion_exited;
        my $wait = defined $interval && $interval < $left->() ? $interval : $left->();
        $self->_wait_slices( $wait, sub { !$standing->() } );
    }
    push @failures,
      'the websocket companion or its censused producers were still '
      . 'standing after TERM and KILL, so nothing was proven stopped'
      if $standing->();
    return @failures;
}

# _end_companion()
# Ends a companion that must not stand - a failed or blocked
# start's - by the same family escalation a stop runs, inside
# four seconds, and reaps it only over a proven exit. A
# companion still standing past it keeps its record whole, so a
# later start refuses beside it instead of spawning a second.
# Input: none.
# Output: nothing.
sub _end_companion {
    my ($self) = @_;
    return if !$self->{companion_pid};
    $self->_escalate_companion( Time::HiRes::time() + 4 )
      if !$self->_companion_exited;
    $self->_reap_companion;
    return;
}

# _reap_companion()
# Collects an exited companion and closes this side's pipe ends,
# so no zombie and no descriptor stands past the generation.
# Only over a proven exit (issue 595): a companion not proven
# exited keeps its pid, its token and its pipes, because dropping
# the record is how a standing process becomes a silent second
# server. The wait runs only over the proven exit, so it can
# never hang the caller.
# Input: none.
# Output: true where the companion was collected or none stood.
sub _reap_companion {
    my ($self) = @_;
    my $pid = $self->{companion_pid} or return 1;
    $self->_pump_control;
    return 0 if !$self->_companion_exited;
    eval { wait_process($pid) };
    eval { close_stdin($pid) };
    eval { close_stdout($pid) };
    $self->{companion_pid}        = undef;
    $self->{companion_root_token} = undef;
    $self->{control_descriptors}  = [];
    return 1;
}

# stop()
# Asks the companion to stop over the control channel and judges
# its verdict: the companion is the only witness to whether its
# producers stopped (issue 479), so its stopped frame carries the
# teardown failures whole, and an exit without that frame - a
# crash, a kill, a faulted channel - is a failure by name, never
# success by silence. Success stands only over a proven, reaped
# exit (issue 595): a stopped frame over a process still standing
# is escalated and loud, a companion that will not answer its
# stop frame is TERMed and then KILLed with its censused family
# on proven identities alone, and an exit never proven keeps the
# record whole - running, pid and verdict - so a second stop
# repeats the verdict and no start spawns a second companion
# beside it. The whole stop, escalation included, is bounded
# inside ten seconds from its first moment.
# Input: none.
# Output: true value, or dies naming what was not proven stopped.
sub stop {
    my ($self) = @_;
    if ( $self->{stop_error} ) {

        # The retained verdict, whole: where the standing process
        # has since exited it is collected, and the verdict is
        # still the verdict, never a late success.
        if ( $self->{companion_pid} && $self->_companion_exited ) {
            $self->_reap_companion;
            $self->{running} = 0;
        }
        die $self->{stop_error};
    }
    return 1 if !$self->{running};
    my $deadline = Time::HiRes::time() + 9;
    my $left     = sub {
        my $remaining = $deadline - Time::HiRes::time();
        return $remaining > 0 ? $remaining : 0;
    };
    $self->{stopping} = 1;
    $self->_pump_control;
    my @failures;
    if ( $self->{control_fault} ) {
        my $fault = $self->{control_fault};
        chomp $fault;
        push @failures, "the websocket control channel faulted: $fault";
    }
    if ( $self->{companion_pid} && !$self->_companion_exited ) {
        if ( !$self->{events}{stopped} && !$self->{control_eof} ) {
            $self->_send_control( { type => 'stop' } );

            # Five seconds for the verdict: the companion's own
            # teardown escalation stands inside it, and the rest
            # of the bound is kept for this side's escalation, so
            # the whole stop never answers past ten seconds.
            $self->_wait_control(
                $left->() > 5 ? 5 : $left->(),
                sub { $self->{events}{stopped} || $self->_companion_exited }
            );
        }
        if ( $self->{events}{stopped} && !$self->_companion_exited ) {

            # A clean verdict's exit lands in moments; give it
            # its moment, and no more, before the standing
            # process is judged what it is.
            $self->_wait_control( 1.5, sub { $self->_companion_exited } );
        }
        if ( !$self->_companion_exited ) {
            push @failures,
              $self->{events}{stopped}
              ? 'the websocket companion sent a stopped frame and was '
              . 'still standing, so it was ended by escalation and its '
              . 'producers were not proven stopped'
              : 'the websocket companion did not answer its stop frame '
              . 'and was ended by escalation, so its producers were '
              . 'not proven stopped';
            push @failures, $self->_escalate_companion($deadline);
        }
    }
    my $proven = $self->_reap_companion;
    $self->{stopping} = 0;
    if ( my $stopped = $self->{events}{stopped} ) {
        push @failures,
          map { _b64_bytes($_) } @{ $stopped->{failures} || [] };
    }
    elsif ( !@failures ) {
        push @failures,
          'the websocket companion exited without a stop verdict, '
          . 'so realtime is down and its producers were not proven stopped';
    }
    push @failures, 'the websocket companion exit was not proven and its record is kept'
      if !$proven && !grep { /not proven/ } @failures;
    $STANDING = undef if $STANDING && $STANDING == $self && $proven;
    if (@failures) {
        $self->{running} = 0 if $proven;
        $self->{stop_error} =
          "websocket server did not stop cleanly; record retained: "
          . join( '; ', @failures ) . "\n";
        die $self->{stop_error};
    }
    $self->{running}      = 0;
    $self->{producer_map} = {};
    return 1;
}

# _report_stop_failure($cfg, $failure)
# Issue 479, in the companion: one teardown or serving failure,
# kept for the stopped frame stop() must judge. Verdicts never
# coalesce and never drop to a full pipe - they stand in the
# configuration whole and ride the one frame that ends the
# generation, so a loop failure under a server nobody has stopped
# yet is still the verdict of the stop that comes.
# Input: configuration and failure text.
# Output: nothing.
sub _report_stop_failure {
    my ( $cfg, $failure ) = @_;
    chomp $failure;
    push @{ $cfg->{stop_failures} }, $failure;
    return;
}

# port()
# Input: none.
# Output: the port the companion reported bound, or undef before
# a successful start() and after a failed one.
sub port {
    my ($self) = @_;
    return $self->{port};
}

# _request_registry($seconds)
# Asks the companion for the registry as it stands now and waits,
# bounded, for that request's own reply. The pull is what makes a
# count current: a pushed snapshot can stand a slice behind the
# frames a client already holds, while the companion answers a
# request from the producers standing when it reads it. Each
# request carries its own id, so a reply that lands late - past an
# earlier wait's bound, a wedged companion come back - is read for
# what it is and can never answer a later request by mistake. A
# companion that does not answer inside the bound leaves the newest
# snapshot already held standing: the parent never blocks on a
# wedged companion, and a dead one was named loud where its channel
# closed.
# Input: bound in seconds.
# Output: nothing.
sub _request_registry {
    my ( $self, $seconds ) = @_;
    $self->_pump_control;
    return if $self->{control_eof};
    my $id = ++$self->{registry_request};

    # One latest-wins slot, never a queue (issue 595): a request
    # still unsent behind a wedged companion is replaced whole by
    # the newer one, whose reply is the only one any waiter wants,
    # so a request flood grows nothing and a stop frame after it
    # stands at once. The slot rides out when the frames ahead of
    # it have gone (see _flush_control).
    $self->{control_request} = _control_frame_bytes(
        {   type       => 'registry_request',
            request_id => $id + 0,
            generation => $self->{generation} + 0,
            token      => $self->{spawn_token},
        }
    );
    $self->_flush_control;
    $self->_wait_control(
        $seconds,
        sub { $self->{registry_reply} >= $id || $self->{control_eof} }
    );
    return;
}

# producer_count($identity?)
# Observability seam: with no argument, the number of live producers;
# with a subscription string, 1 when a producer runs for that
# subscription's identity and 0 otherwise. The count is the newest
# registry the companion stands behind: a bounded pull for the
# registry as it is now, over the snapshots it pushes on every
# change (see _request_registry).
# Input: optional subscription string.
# Output: integer count.
sub producer_count {
    my ( $self, $identity ) = @_;
    if ( defined $identity ) {
        my ( $parsed, undef ) = _parse_subscription($identity);
        return 0 if !$parsed;
        if ( $self->{running} ) {

            # A subscription routed a moment ago may stand a slice
            # from the companion's registry still; give it a brief
            # settle window of pulls, so it is counted rather than
            # reported as no producer while its routing is in
            # flight. The window is the whole bound, wedged
            # companion included.
            my $deadline = Time::HiRes::time() + 1;
            while (1) {
                my $left = $deadline - Time::HiRes::time();
                $self->_request_registry( $left > 0 ? $left : 0 );
                return 1 if $self->{producer_map}{ $parsed->{identity} };
                return 0 if Time::HiRes::time() >= $deadline;
                Time::HiRes::sleep(0.02);
            }
        }
        return $self->{producer_map}{ $parsed->{identity} } ? 1 : 0;
    }
    $self->_request_registry(3) if $self->{running};
    return scalar keys %{ $self->{producer_map} };
}


# _subscription_form($producer)
# The subscription string a client used for a producer's
# identity, rebuilt from the producer record: the send verb
# resolves its frame against these forms, because identities
# themselves are the registry shape (a command's held identity
# is ws:cmd:<skill>:<name>, never the ws:cmd@<dotted> string the
# client sends).
# Input: producer record.
# Output: the subscription string.
sub _subscription_form {
    my ($producer) = @_;
    return 'ws:collectors' if $producer->{kind} eq 'collectors';
    return "ws:collector:$producer->{name}" if $producer->{kind} eq 'collector';
    return 'ws:cmd@d2.ws.status' if $producer->{internal_status};
    my $form = "ws:cmd\@$producer->{command}";
    $form .= "?$producer->{args}"
      if defined $producer->{args} && $producer->{args} ne '';
    return $form;
}

# _envelope_form($producer)
# The identity a producer's frames travel under (item 87): the
# canonical subscription spelling of the producer's identity.
# Where the subscription's name is the command itself, that is
# the short form (ws:cmd@<dotted>) - the two spellings of that
# identity are one subscription, and the short form is its
# canonical name. Every other identity travels under its
# registry string, which is the explicit spelling its
# subscribers used.
# Input: producer record.
# Output: the identity string for the envelope.
sub _envelope_form {
    my ($producer) = @_;
    return _subscription_form($producer) if $producer->{kind} ne 'cmd';
    return _subscription_form($producer) if $producer->{internal_status};
    return _subscription_form($producer)
      if defined $producer->{name}
      && defined $producer->{command}
      && $producer->{name} eq $producer->{command};
    return $producer->{identity};
}

# _send_refusal($state, $client, $identity, $message)
# Queues one named send refusal to the sending connection and
# flushes it, enveloped under the identity it answers (item 87)
# so the client delivers it to that subscription alone; the
# connection always stays open.
# Input: serving state, client record, subscription string form,
#        refusal text.
# Output: nothing.
sub _send_refusal {
    my ( $state, $client, $identity, $message ) = @_;
    _queue_bounded_refusal( $client, $identity, $message,
        kind => 'refusal', refusal_kind => 'send' );
    _flush_client( $state, $client );
    return;
}

# _handle_send($cfg, $state, $client, $rest)
# The send verb (item 85). $rest is the frame after "send ":
# the identity in the subscription grammar the client used, one
# space, and the payload. Identities can contain spaces (a
# command's args), so the frame is resolved against the
# identities THIS connection holds, longest subscription-form
# match wins, and the remainder after the form and one space is
# the payload. A connection sends only to identities it holds,
# which inherits the every-bind session gate by construction.
# Only command subscriptions take input; collector streams, the
# collectors stream and internal producers draw the no-input
# refusal. A send to a command that has ended draws the ended
# refusal, kept distinct from not-held by the per-connection
# tombstone _detach_all leaves behind. An accepted payload is
# queued on the producer (payload plus a newline: the channel is
# line-oriented, as a terminal is), bounded at INPUT_QUEUE_MAX
# buffered bytes - a single payload over the bound is refused
# whole, and a send that would carry the queue past it draws
# the queue-full refusal. _drain_input moves the queue into the
# command's input channel without ever blocking the serving
# loop.
# Input: configuration, serving state, client record, frame rest.
# Output: nothing.
sub _handle_send {
    my ( $cfg, $state, $client, $rest ) = @_;
    if ( $rest !~ /\S/ ) {
        # A send frame with no identity token at all cannot be
        # parsed as a send: there is no identity to answer for,
        # so it belongs to the protocol-error class - one bare
        # connection-level frame, never an enveloped refusal
        # (an envelope needs an identity to name).
        _queue_text( $client,
            "Protocol error: invalid frame - a send frame must name an identity" );
        _flush_client( $state, $client );
        return;
    }
    my ( $identity, $form, $payload );
    my $resolved;
    for my $held ( keys %{ $client->{subs} } ) {
        # Issue 342: the subscription may stand on a displaced
        # dying record under this identity rather than the record
        # in the slot; both are candidates, the slot record first,
        # so a send resolves to the record that holds this client.
        my @records;
        my $slot = $state->{producers}{$held};
        push @records, $slot if $slot;
        my $dying = _dying_holding( $state, $held, $client );
        push @records, $dying if $dying && ( !$slot || $dying != $slot );
        next if !@records;
        for my $producer (@records) {
            # The send names the identity in the grammar the client
            # used: either canonical spelling of the identity - the
            # short subscription form or the registry string (the
            # explicit spelling) - names the same subscription.
            my @candidates = ( _subscription_form($producer) );
            push @candidates, $producer->{identity}
              if defined $producer->{identity} && $producer->{identity} ne $candidates[0];
            # Issue 317: a colon-form id's held subscription resolves to
            # the id's current run, so the bare id spelling - the form a
            # subscriber taken over by a replacement still holds -
            # names this run as well.
            push @candidates, _cmd_identity( $producer->{name}, $producer->{command}, undef )
              if ( $producer->{form} // '' ) eq 'colon';
            for my $candidate (@candidates) {
                my $rest_payload;
                if ( $rest eq $candidate ) {
                    $rest_payload = '';
                }
                elsif ( substr( $rest, 0, length($candidate) + 1 ) eq "$candidate " ) {
                    $rest_payload = substr( $rest, length($candidate) + 1 );
                }
                else {
                    next;
                }
                next if defined $form && length($candidate) <= length($form);
                ( $identity, $form, $payload ) = ( $held, $candidate, $rest_payload );
                $resolved = $producer;
            }
        }
    }
    if ( !defined $identity ) {
        my ($token) = $rest =~ /\A([^ \t\n\f\r\x0B]*)/;
        my ($parsed) = _parse_subscription( defined $token ? $token : '' );
        if ( $parsed && $client->{ended_subs}{ $parsed->{identity} } ) {
            _send_refusal( $state, $client, $token,
                "Send refused: the command for '$token' has ended" );
            return;
        }
        _send_refusal( $state, $client, $token,
            "Send refused: this connection does not hold a subscription to '$token'" );
        return;
    }
    my $producer = $resolved;
    if ( $producer->{kind} ne 'cmd' || $producer->{internal_status} ) {
        _send_refusal( $state, $client, $form, "Send refused: '$form' takes no input" );
        return;
    }
    if ( !$producer->{pid} || $producer->{terminating_at} ) {
        _send_refusal( $state, $client, $form,
            "Send refused: the command for '$form' has ended" );
        return;
    }
    # Issue 549: the send verb is a text frame, decoded once at
    # the frame boundary; the command receives its UTF-8 bytes,
    # and the queue bound counts those bytes.
    my $bytes = Encode::encode_utf8($payload) . "\n";
    if ( length($bytes) > INPUT_QUEUE_MAX
        || length( $producer->{in_queue} // '' ) + length($bytes) > INPUT_QUEUE_MAX )
    {
        _send_refusal( $state, $client, $form,
            "Send refused: the input queue for '$form' is full" );
        return;
    }
    $producer->{in_queue} .= $bytes;
    return;
}

# _drain_input($producer)
# Moves a command producer's queued input into its input
# channel: on the FIFO path it opens the write end nonblocking
# when it is not open (the open is retried on a later pass when
# the reader is not there yet), syswrites what fits, and keeps
# the remainder queued - a full channel costs a later pass,
# never a stalled loop. The write end closes again once the
# queue empties; the keeper handle opened at creation (see
# _new_command_producer) holds the read side open throughout,
# so the command never sees an end of input between sends. On
# the pipe path (Windows) the same contract runs through
# write_stdin against the producer's spawn pid: the write end
# is held for the producer's whole life, which is what keeps
# end of input away between sends there. A write to a dead
# reader drops the queue: the exit path frees the producer
# itself, and on the pipe path a fatal write error also closes
# the pipe and clears the producer's pipe pid, as the FIFO path
# closes its handle on the same condition, so a later drain
# never retries the dead pipe.
# Input: producer record.
# Output: nothing.
sub _drain_input {
    my ($producer) = @_;
    if ( $producer->{in_pipe_pid} ) {
        while ( length $producer->{in_queue} ) {
            my $written = write_stdin( $producer->{in_pipe_pid}, $producer->{in_queue} );
            if ( !defined $written ) {
                return if $!{EAGAIN} || $!{EWOULDBLOCK};
                close_stdin( $producer->{in_pipe_pid} );
                $producer->{in_pipe_pid} = undef;
                $producer->{in_queue}    = '';
                return;
            }
            last if $written == 0;
            substr( $producer->{in_queue}, 0, $written ) = '';
        }
        return;
    }
    return if !$producer->{in_fifo};
    if ( !$producer->{in_fh} ) {
        my $fh;
        return if !sysopen( $fh, $producer->{in_fifo}, O_WRONLY | O_NONBLOCK );
        $producer->{in_fh} = $fh;
    }
    my $fh = $producer->{in_fh};
    while ( length $producer->{in_queue} ) {
        my $written = syswrite( $fh, $producer->{in_queue} );
        if ( !defined $written ) {
            return if $!{EAGAIN} || $!{EWOULDBLOCK};
            close $fh;
            $producer->{in_fh}    = undef;
            $producer->{in_queue} = '';
            return;
        }
        last if $written == 0;
        substr( $producer->{in_queue}, 0, $written ) = '';
    }
    if ( !length $producer->{in_queue} && $producer->{in_fh} ) {
        close $producer->{in_fh};
        $producer->{in_fh} = undef;
    }
    return;
}

# _parse_subscription($raw)
# Parses one subscription string into its identity and parts, or
# returns the named refusal for it. Pure: used by the companion
# to route subscriptions and by producer_count() to canonicalise the
# identity a caller asks about (the cmd short form and the explicit
# form with the name equal to the command canonicalise identically).
# Input: raw subscription string.
# Output: (hash reference, undef) or (undef, refusal string).
sub _parse_subscription {
    my ($raw) = @_;
    return ( undef, 'Subscription refused: malformed subscription (expected a ws: subscription)' )
      if !defined $raw || $raw !~ /\Aws:/;
    if ( $raw =~ /\Aws:collectors(.*)\z/s ) {
        my $rest = $1;
        return ( undef, 'Subscription refused: the all-collectors status subscription takes no arguments' )
          if $rest ne '';
        return ( { kind => 'collectors', name => 'collectors', identity => 'ws:collectors' }, undef );
    }
    if ( $raw =~ /\Aws:collector:(.*)\z/s ) {
        my $rest = $1;
        return ( undef, 'Subscription refused: collector subscriptions take no arguments' )
          if $rest =~ /\?/;
        return ( undef, 'Subscription refused: malformed subscription (a collector subscription needs a collector name)' )
          if $rest eq '';
        return ( { kind => 'collector', name => $rest, identity => "ws:collector:$rest" }, undef );
    }
    if ( $raw =~ /\Aws:attach:(.*)\z/s ) {
        # Issue 437: the attach form names a colon-form command
        # id - a name and a command, and no arguments: the form
        # claims nothing about the run it joins, so it can join
        # the standing run and can never replace it. An attach
        # carrying an arguments part is refused, as is one with
        # no command.
        my ( $name, $rest ) = split /:/, $1, 2;
        return ( undef, 'Subscription refused: malformed subscription (an attach needs a name and a command)' )
          if !defined $rest;
        my ( $command, $args ) = split /\?/, $rest, 2;
        return ( undef, 'Subscription refused: an attach takes no arguments - it names the id and claims none' )
          if defined $args;
        return ( undef, 'Subscription refused: malformed subscription (an attach needs a command)' )
          if $command eq '';
        return (
            {
                kind     => 'attach',
                form     => 'attach',
                name     => $name,
                command  => $command,
                args     => undef,
                identity => _cmd_identity( $name, $command, undef ),
            },
            undef
        );
    }
    if ( $raw =~ /\Aws:cmd\@(.*)\z/s ) {
        my ( $command, $args ) = split /\?/, $1, 2;
        return ( undef, 'Subscription refused: malformed subscription (a cmd subscription needs a command)' )
          if $command eq '';
        return (
            {
                kind     => 'cmd',
                form     => 'at',
                name     => $command,
                command  => $command,
                args     => $args,
                identity => _cmd_identity( $command, $command, $args ),
            },
            undef
        );
    }
    if ( $raw =~ /\Aws:cmd:([^:]+):(.*)\z/s ) {
        my ( $name, $rest ) = ( $1, $2 );
        my ( $command, $args ) = split /\?/, $rest, 2;
        return ( undef, 'Subscription refused: malformed subscription (a cmd subscription needs a command)' )
          if $command eq '';
        return (
            {
                kind     => 'cmd',
                form     => 'colon',
                name     => $name,
                command  => $command,
                args     => $args,
                identity => _cmd_identity( $name, $command, $args ),
            },
            undef
        );
    }
    return ( undef, 'Subscription refused: malformed subscription (a cmd subscription needs a name and a command)' )
      if $raw =~ /\Aws:cmd:/;
    if ( $raw =~ /\Aws:([a-z][a-z0-9]*):/ ) {
        return ( undef, "Subscription refused: unknown subscription kind '$1'" );
    }
    return ( undef, 'Subscription refused: malformed subscription' );
}

# _cmd_identity($name, $command, $args)
# The canonical identity string for a command subscription.
# Input: name, dotted command, and the arguments string or undef.
# Output: identity string.
sub _cmd_identity {
    my ( $name, $command, $args ) = @_;
    # The built-in status command (item 84) is keyed by its
    # subscription string itself, so the registry, the status rows
    # and producer_count all name it the way its subscribers do.
    return 'ws:cmd@d2.ws.status' if $command eq 'd2.ws.status';
    my $identity = "ws:cmd:$name:$command";
    $identity .= "?$args" if defined $args;
    return $identity;
}

# _id_run_for($state, $parsed)
# The standing run of a colon-form command id (issue 317): the name
# segment is the subscription's unique id, and at most one run
# stands under an id for a given command. The match keys on the
# form as subscribed - a producer created by the @ form is never an
# id's run, even where its name equals its command, so a colon-form
# replacement can never reach an @ run, including through the
# longhand spelling (which parses as the colon form with the name
# equal to the command, a different id from any @ run). A run that
# is already terminating is not the id's run: it is on its way out
# under its own path.
# Input: serving state and a parsed colon-form cmd subscription.
# Output: the standing producer record, or undef.
sub _id_run_for {
    my ( $state, $parsed ) = @_;
    for my $candidate ( values %{ $state->{producers} } ) {
        next if $candidate->{kind} ne 'cmd' || $candidate->{internal_status};
        next if ( $candidate->{form} // '' ) ne 'colon';
        next if $candidate->{terminating_at};
        next if $candidate->{name} ne $parsed->{name};
        next if $candidate->{command} ne $parsed->{command};
        return $candidate;
    }
    return undef;
}

# _replace_id_run($state, $old, $new)
# The replacement itself (issue 317): every subscriber of the id is
# moved to the new run - their held subscription is rewritten to
# the new run's identity, so it resolves to the id's current run
# for input and unsubscribe alike, and their connections are never
# closed, errored or detached - and the old run is terminated at
# once through the standard termination path (the escalation's
# TERM step now - the proven leader and its censused descendants,
# issue 479, where this road once sent a bare group TERM and
# settled no census at all - the reaper's KILL escalation and
# record freeing as they fall due), never at the idle grace. The
# new run is already
# created and registered when this runs, so a creation failure
# leaves the old run standing untouched.
# Input: serving state, the old and new producer records.
# Output: nothing.
sub _replace_id_run {
    my ( $state, $old, $new ) = @_;
    for my $client ( values %{ $old->{subscribers} } ) {
        delete $client->{subs}{ $old->{identity} };
        $client->{subs}{ $new->{identity} } = 1;
        delete $client->{ended_subs}{ $new->{identity} };
        $new->{subscribers}{ $client->{fd} } = $client;
    }
    $old->{subscribers} = {};
    my ( $table, $rows, $absent ) = _table_snapshot();
    _warn_table_absent() if $absent;
    _termination_term_step( $table, $rows, $old );
    $old->{terminating_at} = time();
    if ( !$old->{pid} && !$old->{escape_warned}
        && !keys %{ $old->{termination_targets} || {} } )
    {
        _close_producer_files($old);
        delete $state->{producers}{ $old->{identity} };
        $state->{dirty} = 1;
    }
    return;
}

# _all_producers($state)
# Every producer record the serving loop still owes work to:
# the records standing in the identity slots, and the displaced
# records (see _displace_terminating) whose teardown is still
# running beside the fresh record that took their slot.
# Input: serving state.
# Output: list of producer records.
sub _all_producers {
    my ($state) = @_;
    return ( values %{ $state->{producers} }, @{ $state->{dying} || [] } );
}

# _displace_terminating($state, $producer)
# Moves a record in its terminating window out of its identity
# slot (issue 342): a subscribe landing in the window starts a
# fresh producer under the identity instead of joining the
# dying run, so the slot must be free for the fresh record -
# while the dying record's teardown (its completion step, its
# free, its own subscribers' ending) runs exactly as it does
# today, driven from the displaced list by the reaper and the
# tick until the record is forgotten.
# Input: serving state and the terminating producer record.
# Output: nothing.
sub _displace_terminating {
    my ( $state, $producer ) = @_;
    if ( $state->{producers}{ $producer->{identity} }
        && $state->{producers}{ $producer->{identity} } == $producer )
    {
        delete $state->{producers}{ $producer->{identity} };
    }
    push @{ $state->{dying} }, $producer
      if !grep { $_ == $producer } @{ $state->{dying} || [] };
    $state->{dirty} = 1;
    return;
}

# _forget_producer($state, $producer)
# Removes a producer record from wherever it stands - its
# identity slot when the slot still holds this record, and the
# displaced list - so a record's free can never evict a
# different record that has taken its slot (issue 342).
# Input: serving state and the producer record.
# Output: nothing.
sub _forget_producer {
    my ( $state, $producer ) = @_;
    if ( $state->{producers}{ $producer->{identity} }
        && $state->{producers}{ $producer->{identity} } == $producer )
    {
        delete $state->{producers}{ $producer->{identity} };
    }
    if ( $state->{dying} ) {
        $state->{dying} = [ grep { $_ != $producer } @{ $state->{dying} } ];
    }
    return;
}

# _dying_holding($state, $identity, $client)
# The displaced record under an identity that still holds one
# client, or undef: a client subscribed to a dying record keeps
# addressing that record - for unsubscribe, send and drop -
# even after a fresh record has taken the identity's slot
# (issue 342).
# Input: serving state, identity string, client record.
# Output: the displaced producer record, or undef.
sub _dying_holding {
    my ( $state, $identity, $client ) = @_;
    for my $producer ( @{ $state->{dying} || [] } ) {
        next if $producer->{identity} ne $identity;
        return $producer if $producer->{subscribers}{ $client->{fd} };
    }
    return undef;
}

# ---------------------------------------------------------------------
# The serving side. Everything below runs in the companion process
# start() spawns: it builds its own Collector, SessionStore and
# SkillDispatcher against the paths the hello handed it, and it owns
# the listener, every client socket and every producer. The only
# traffic back to the caller is the control channel.
# ---------------------------------------------------------------------

# ---------------------------------------------------------------------
# The companion's half (issue 595). _run_companion is the whole of
# what the spawned perl runs: close whatever descriptors crossed
# beyond the pipe pair and stderr, read the hello, serve, and end
# with the generation's verdict. The control channel is polled
# between serving slices, never waited on: a parent that stopped
# reading cannot block fan-out, and a parent that went away - the
# pipe at end of file, or another process standing where the parent
# stood - tears the family down whole, escalation and all, inside
# the same teardown a stop frame runs.
# ---------------------------------------------------------------------

# _close_inherited_descriptors()
# POSIX: closes every descriptor past stdin, stdout and stderr.
# The spawn already inherits exactly those three (issue 593), and
# this is the companion's own proof of it: no HTTP listener, no
# harness pipe and no open file of the parent's can stand in the
# process that serves the streams, whatever road spawned it.
# Input: none.
# Output: nothing.
sub _close_inherited_descriptors {
    return if is_windows();
    my @fds;
    for my $dir ( '/proc/self/fd', '/dev/fd' ) {
        if ( opendir my $dh, $dir ) {
            @fds = grep { /\A\d+\z/ && $_ > 2 } readdir $dh;
            closedir $dh;
            last if @fds;
        }
    }
    @fds = ( 3 .. 1024 ) if !@fds;
    POSIX::close($_) for @fds;
    return;
}

# The sessions-root seams (items 100 and 103, widened by issue
# 595's lifecycle pins). Files in the sessions root, markers
# written by the companion beside them, in the standing shape:
# each stands in for a failure no honest staging reaches from
# outside - a crash just after ready, a companion that will not
# stop, a stopped frame over a standing process, a blocked hello
# or loop, a loop throw, a stray print - and each is an operator
# brake besides. A seam never does the product's job: teardown,
# escalation and the verdict stay the product's.
sub _seam_path {
    my ( $cfg, $name ) = @_;
    return File::Spec->catfile( $cfg->{paths}->sessions_root, $name );
}
sub _seam_marker {
    my ( $cfg, $name, $content ) = @_;
    if ( open my $fh, '>', _seam_path( $cfg, $name ) ) {
        print {$fh} $content // "$$\n";
        close $fh;
    }
    return;
}
sub _seam_seconds {
    my ( $cfg, $name ) = @_;
    my $seconds = 10;
    if ( open my $fh, '<', _seam_path( $cfg, $name ) ) {
        my $content = do { local $/; <$fh> };
        close $fh;
        $seconds = $1 + 0 if defined $content && $content =~ /(\d+(?:\.\d+)?)/;
    }
    return $seconds;
}

# _blocked_sleep($cfg, $seconds)
# A blocked state that still hears its parent go (issue 595): the
# sleep runs in short slices with the control channel polled in
# each, so end of file or a parent no longer standing ends the
# block at once instead of at the block's own end. Blocked,
# sleeping and setup-blocked companions die inside the bound this
# way; an operating-system-suspended process (SIGSTOP) can run no
# code and is the documented exception, never claimed here.
# Input: configuration and seconds.
# Output: true where the generation ended inside the block.
sub _blocked_sleep {
    my ( $cfg, $seconds ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        _poll_control($cfg);
        return 1 if _control_ended($cfg);
        my $left = $deadline - Time::HiRes::time();
        Time::HiRes::sleep( $left < 0.05 ? $left : 0.05 ) if $left > 0;
    }
    _poll_control($cfg);
    return _control_ended($cfg);
}

# _move_stdout_off_control()
# STDOUT off the control channel (issue 595): the channel is the
# pipe the spawn made, and a stray print must land in the log,
# never inside a frame. POSIX: the pipe is duplicated to its own
# close-on-exec descriptor, nonblocking, and STDOUT is reopened
# on stderr whole, descriptor and glob. Windows: the native
# write road owns the pipe handle and its nowait mode, so the
# Perl STDOUT glob is moved onto stderr and the handle stays the
# channel's; a native library writing the raw handle is the
# native layer's named limit there.
# Input: none.
# Output: nothing.
sub _move_stdout_off_control {
    if ( is_windows() ) {
        if ( open my $err, '>&', \*STDERR ) {
            *STDOUT = $err;
        }
        return;
    }
    open my $control, '>&', \*STDOUT or return;
    binmode $control;
    my $flags = fcntl( $control, Fcntl::F_GETFL(), 0 );
    fcntl( $control, Fcntl::F_SETFL(), $flags | O_NONBLOCK )
      if defined $flags;
    my $descriptor = fcntl( $control, Fcntl::F_GETFD(), 0 );
    fcntl( $control, Fcntl::F_SETFD(), $descriptor | Fcntl::FD_CLOEXEC() )
      if defined $descriptor;
    $CONTROL_OUT_FH = $control;
    open STDOUT, '>&', \*STDERR;
    return;
}

# _control_write($bytes)
# One nonblocking write to the parent, on the moved descriptor
# where one stands and the native stdout road otherwise (the
# queue's own unit road included). write_own_stdout's answers:
# the count moved, undef with $! set where nothing moved.
# Input: byte string.
# Output: count or undef.
sub _control_write {
    my ($bytes) = @_;
    return syswrite( $CONTROL_OUT_FH, $bytes ) if $CONTROL_OUT_FH;
    return write_own_stdout($bytes);
}

# _companion_send($cfg, $frame)
# Queues one verdict or lifecycle frame for the parent, stamped
# with the generation and token, ahead of any registry snapshot
# still owed, and tries the pipe at once. Verdicts never coalesce.
# Input: configuration and frame hash reference.
# Output: nothing.
sub _companion_send {
    my ( $cfg, $frame ) = @_;
    $frame->{generation} = $cfg->{generation} + 0;
    $frame->{token}      = $cfg->{token};
    my $bytes   = _control_frame_bytes($frame);
    my $control = $cfg->{control};
    my $frames  = @{ $control->{queue} } + ( length( $control->{out} // '' ) ? 1 : 0 );
    my $standing = length( $control->{out} // '' );
    $standing += length $_ for @{ $control->{queue} };
    if (   $frames >= CONTROL_QUEUE_MAX_FRAMES
        || $standing + length $bytes > CONTROL_QUEUE_MAX_BYTES )
    {

        # Loud and final for the generation, in plain words: a
        # verdict queue past its bound means a parent that stopped
        # reading, and shedding verdicts to fit would be the
        # silent drop ruling 2 forbids. Everything already owed
        # stands queued; the channel is faulted so the generation
        # ends down rather than serving behind a dead road.
        $control->{eof} = 1;
        die "websocket companion control queue full, queue bound of "
          . CONTROL_QUEUE_MAX_FRAMES . " frames and "
          . CONTROL_QUEUE_MAX_BYTES . " bytes reached\n";
    }
    push @{ $control->{queue} }, $bytes;
    _companion_flush($cfg);
    return;
}

# _companion_flush($cfg)
# Writes what the parent's pipe will take right now, and no more:
# the frame already in flight whole first, then queued verdicts,
# then the one registry snapshot owed. A full pipe leaves the rest
# standing for the next slice; a dead reader is the parent gone,
# judged as end of file.
# Input: configuration.
# Output: nothing.
sub _companion_flush {
    my ($cfg) = @_;
    my $control = $cfg->{control};
    my $moved   = 0;
    while (1) {
        return if $moved >= CONTROL_DRAIN_MAX;
        if ( !length $control->{out} ) {
            $control->{out} =
                @{ $control->{queue} } ? shift @{ $control->{queue} }
              : defined $control->{registry} ? delete $control->{registry}
              : '';
            return if !length $control->{out};
        }
        my $written = _control_write( $control->{out} );
        if ( !defined $written ) {
            return if $!{EAGAIN} || $!{EWOULDBLOCK};
            $control->{eof} = 1;
            return;
        }
        return if $written == 0;
        $moved += $written;
        substr( $control->{out}, 0, $written ) = '';
    }
}

# _companion_flush_whole($cfg, $seconds)
# The ending flush: the verdict frame must reach the parent before
# the process goes, so this one wait is bounded rather than a
# slice - and still bounded, because a parent that will not read
# cannot hold the companion's exit.
# Input: configuration and bound in seconds.
# Output: nothing.
sub _companion_flush_whole {
    my ( $cfg, $seconds ) = @_;
    my $control  = $cfg->{control};
    my $deadline = Time::HiRes::time() + $seconds;
    while (1) {
        _companion_flush($cfg);
        return
          if $control->{eof}
          || ( !length $control->{out}
            && !@{ $control->{queue} }
            && !defined $control->{registry} );
        return if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep(0.005);
    }
}

# _poll_control($cfg, $state?)
# One nonblocking read of the parent's frames, between serving
# slices. A stop frame, end of file, a faulted channel or a parent
# no longer standing as this process's parent each end the
# generation through the teardown; a registry request is answered
# from the producers standing now, the newest request only, so
# requests owed through a wedge coalesce instead of queueing
# stale answers. Frames for another generation or token, and
# unknown types, fault the channel loud.
# Input: configuration and the serving state, where one stands.
# Output: nothing.
sub _poll_control {
    my ( $cfg, $state ) = @_;
    my $control = $cfg->{control};
    if ( !$control->{eof} ) {
        my $channel_ended = 0;
        my $drained       = 0;
        while ( $drained < CONTROL_DRAIN_MAX ) {
            my $bytes = read_own_stdin();
            if ( !defined $bytes ) {
                last if $!{EAGAIN} || $!{EWOULDBLOCK};
                $control->{eof} = 1;
                $channel_ended  = 1;
                last;
            }
            if ( $bytes eq '' ) {
                $control->{eof} = 1;
                $channel_ended  = 1;
                last;
            }
            $drained += length $bytes;
            $control->{in} .= $bytes;
        }
        my @frames = eval { _control_frames_from( \$control->{in} ) };
        if ($@) {
            warn "websocket companion: $@";
            $control->{eof} = 1;
            @frames         = ();
        }
        elsif ( $channel_ended && length $control->{in} ) {

            # End of file alone is the parent gone, a clean
            # ending; end of file mid-frame is a fault and is
            # named loud, never swallowed as the same ending
            # (issue 595). The partial bytes apply nothing.
            warn 'websocket companion: a truncated control frame '
              . 'stood at end of file, '
              . length( $control->{in} )
              . " partial bytes; the channel is faulted\n";
            $control->{in} = '';
        }
        for my $frame (@frames) {
            if (   ( $frame->{generation} // -1 ) != $cfg->{generation}
                || ( $frame->{token} // '' ) ne $cfg->{token} )
            {
                warn "websocket companion: a control frame for another "
                  . "generation or token; the channel is faulted\n";
                $control->{eof} = 1;
                last;
            }
            if ( $frame->{type} eq 'stop' ) {
                if ( -e _seam_path( $cfg, 'ws-ignore-stop' ) ) {

                    # The ignore-stop seam: the stop frame is seen,
                    # named, and not obeyed, producers serving on.
                    # KILL still ends it; that is the escalation's
                    # cell, not this seam's.
                    _seam_marker( $cfg, 'ws-ignore-stop.seen' )
                      if !$cfg->{seam_ignore_seen}++;
                    $SIG{TERM} = 'IGNORE' if !$cfg->{windows};
                }
                elsif ( -e _seam_path( $cfg, 'ws-stopped-standing' ) ) {

                    # The stopped-standing seam: a clean stopped
                    # frame over a process that keeps standing,
                    # the hostile shape stop() must never read as
                    # success.
                    if ( !$cfg->{seam_stopped_sent}++ ) {
                        _seam_marker( $cfg, 'ws-stopped-standing.seen' );
                        $SIG{TERM} = 'IGNORE' if !$cfg->{windows};
                        _companion_send( $cfg, { type => 'stopped', failures => [] } );
                    }
                }
                else {
                    $control->{stop} = 1;
                }
            }
            elsif ( $frame->{type} eq 'registry_request' ) {
                $control->{registry_request} = $frame->{request_id}
                  if defined $frame->{request_id}
                  && $frame->{request_id} > ( $control->{registry_request} || 0 );
            }
            else {
                warn "websocket companion: an unknown control frame type "
                  . "'$frame->{type}'; the channel is faulted\n";
                $control->{eof} = 1;
                last;
            }
        }
    }

    # The parent identity, POSIX: end of file is the deciding road
    # and this is its witness - a parent killed outright reparents
    # the companion at once, so another pid standing as the parent
    # means the web process that spawned this generation is gone,
    # whatever copy of a pipe end anyone else may hold.
    $control->{eof} = 1
      if !$cfg->{windows} && getppid() != $cfg->{web_pid};

    if ( $state && $control->{registry_request} ) {
        my $id = delete $control->{registry_request};
        _companion_send(
            $cfg,
            {   type       => 'registry',
                request_id => $id + 0,
                identities =>
                  [ map { _bytes_b64($_) } sort keys %{ $state->{producers} } ],
            }
        );
    }
    _companion_flush($cfg);
    return;
}

# _control_ended($cfg)
# Whether this generation is over: a stop frame, or the parent
# gone. Every companion state judges the same answer.
# Input: configuration.
# Output: boolean.
sub _control_ended {
    my ($cfg) = @_;
    return ( $cfg->{control}{stop} || $cfg->{control}{eof} ) ? 1 : 0;
}

# _run_companion()
# The companion process's entry, the one thing its argv names.
# Reads the hello - the frozen config, the paths, the timing knobs,
# the generation, the token and the web pid, all of it on the pipe
# and none of it in argv or the environment - answers that it is
# up, and serves. Stdout is frames only, so bare prints are sent to
# stderr where warnings already stand. A first setup failure rides
# its failed frame and the process exits; every other ending
# carries the stopped frame with the generation's failures whole,
# where a parent still stands to read it.
# Input: none; the hello frame on stdin.
# Output: never returns; exits the process.
sub _run_companion {
    _close_inherited_descriptors();
    _move_stdout_off_control();
    $SIG{PIPE} = 'IGNORE';

    # The collaborators' modules load before the boot frame, so
    # the boot bound carries the interpreter and the load and
    # setup_seconds carries the hello and the setup together
    # (issue 595). A load that throws is held for its failed
    # frame: the token that frame needs rides the hello still.
    my $loaded = eval { _load_serving_modules(); 1 };
    my $load_error = $loaded ? undef : ( $@ || 'unknown error' );
    {
        my $booted = _control_frame_bytes( { type => 'booted', pid => $$ + 0 } );
        my $until  = Time::HiRes::time() + 5;
        while ( length $booted && Time::HiRes::time() < $until ) {
            my $written = _control_write($booted);
            if ( defined $written ) { substr( $booted, 0, $written ) = '' }
            elsif ( $!{EAGAIN} || $!{EWOULDBLOCK} ) { Time::HiRes::sleep(0.005) }
            else { last }
        }
    }
    my $buffer   = '';
    my $hello;
    my $deadline = Time::HiRes::time() + 30;
    # Every faulted hello is loud on stderr before the exit
    # (issue 595): a silent exit 1 names nothing an operator
    # or a parent can act on, and the channel is the spawn's
    # own pipe pair, so anything but one whole hello is a
    # fault by name - truncated, malformed, missing its
    # token, or no hello at all.
    my $hello_fault = sub {
        my ($words) = @_;
        warn "websocket companion: hello fault: $words\n";
        exit 1;
    };
    while ( !$hello ) {
        my $bytes = read_own_stdin();
        if ( defined $bytes ) {
            if ( $bytes eq '' ) {
                $hello_fault->(
                    length $buffer
                    ? 'a truncated hello frame stood at end of file, '
                      . length($buffer) . ' partial bytes'
                    : 'the control channel ended before any hello'
                );
            }
            $buffer .= $bytes;
            my @frames = eval { _control_frames_from( \$buffer ) };
            if ($@) {
                my $error = $@;
                chomp $error;
                $hello_fault->("a malformed hello: $error");
            }
            $hello = $frames[0] if @frames;
            next if $hello;
        }
        elsif ( !$!{EAGAIN} && !$!{EWOULDBLOCK} ) {
            $hello_fault->("the control channel read failed: $!");
        }
        $hello_fault->('no hello stood inside the bound')
          if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep(0.005);
    }
    $hello_fault->("the first frame was '$hello->{type}', not a hello")
      if $hello->{type} ne 'hello';
    $hello_fault->('the hello carried no spawn token')
      if !defined $hello->{token} || $hello->{token} eq '';
    $hello_fault->('the hello carried no generation')
      if !defined $hello->{generation};
    $hello_fault->('the hello carried no web pid')
      if !defined $hello->{web_pid};
    require Developer::Dashboard::PathRegistry;
    my $settings = _thawed_web_settings( $hello->{web_settings} );
    my $cfg      = {
        paths => Developer::Dashboard::PathRegistry->_from_companion_snapshot(
            $hello->{paths}
        ),
        host              => $settings->{host},
        port              => $settings->{websocket_port},
        web_settings      => $settings,
        wide_open         => $settings->{host} eq '0.0.0.0' ? 1 : 0,
        windows           => is_windows() ? 1 : 0,
        idle_seconds      => $hello->{idle_seconds} + 0,
        handshake_seconds => $hello->{handshake_seconds} + 0,
        liveness_seconds  => ( $hello->{liveness_seconds} // 45 ) + 0,
        generation        => $hello->{generation} + 0,
        token             => $hello->{token},
        web_pid           => $hello->{web_pid} + 0,
        stop_failures     => [],
        control           => {
            in       => $buffer,
            out      => '',
            queue    => [],
            registry => undef,
            stop     => 0,
            eof      => 0,
        },
    };
    if ( -e _seam_path( $cfg, 'ws-hello-block' ) ) {

        # The hello-block seam: after the hello, before the
        # starting frame, blocked the seconds its content carries
        # - hearing the parent go all the same.
        _seam_marker( $cfg, 'ws-hello-block.active' );
        exit 1 if _blocked_sleep( $cfg, _seam_seconds( $cfg, 'ws-hello-block' ) );
    }
    _companion_send( $cfg, { type => 'starting' } );
    if ( defined $load_error ) {
        chomp $load_error;
        _companion_send( $cfg,
            { type => 'failed', error_b64 => _bytes_b64($load_error) } );
        _companion_flush_whole( $cfg, 2 );
        exit 1;
    }
    _serve($cfg);
    if ( $cfg->{setup_failed} ) {
        _companion_flush_whole( $cfg, 2 );
        exit 1;
    }
    _companion_send(
        $cfg,
        {   type     => 'stopped',
            failures => [ map { _bytes_b64($_) } @{ $cfg->{stop_failures} } ],
        }
    );
    _companion_flush_whole( $cfg, 2 );
    exit 0;
}


# _serve($cfg)
# The companion's one serving attempt (issue 595: supervision
# goes whole). There is no internal restart: a setup failure is
# the failed start, and a loop that ends for any reason but the
# generation ending - a throw that escaped slice containment,
# the force-exit seam - tears its producers down, is loud, stands
# in the stopped verdict, and the companion exits. Realtime is
# down until a stop and a start, Michael's option 2; a fresh
# state is never served over the old family, no empty registry
# is published by a cycle, and per-client and per-producer
# containment inside the loop stands as it always has.
# Input: configuration hash reference from the hello.
# Output: nothing.
sub _serve {
    my ($cfg) = @_;

    # The producers are this process's children and their exit
    # states are collected explicitly by the reaper, never through
    # a signal handler; a no-op handler keeps the despatch harmless
    # wherever the platform would otherwise make it fatal.
    local $SIG{CHLD} = sub { };
    _poll_control($cfg);
    return if _control_ended($cfg);
    my $state;
    my $setup_ok = eval { $state = _serve_setup($cfg); 1 };
    if ( !$setup_ok ) {
        my $err = $@ || 'unknown error';
        if ( my $listener = delete $cfg->{setup_listener} ) {
            close $listener;
        }
        chomp $err;
        $cfg->{setup_failed} = 1;
        _companion_send( $cfg,
            { type => 'failed', error_b64 => _bytes_b64($err) } );
        return;
    }
    return if !$state;
    _companion_send(
        $cfg,
        {   type     => 'ready',
            pid      => $$ + 0,
            host_b64 => _bytes_b64( $cfg->{host} ),
            port     => $cfg->{port} + 0,
        }
    );
    if ( -e _seam_path( $cfg, 'ws-exit-after-ready' ) ) {

        # The exit-after-ready seam: the ready frame flushed
        # whole, the marker naming pid and port, and the process
        # gone without serving - the crash start() must honour.
        _companion_flush_whole( $cfg, 2 );
        _seam_marker( $cfg, 'ws-exit-after-ready.done', "$$ $cfg->{port}\n" );
        exit 1;
    }
    if ( -e _seam_path( $cfg, 'ws-stray-stdout' ) ) {

        # The stray-STDOUT seam: one line to STDOUT by name, after
        # ready. Off the channel it is a log line; on it, it
        # would be a corrupt frame.
        my $selected = select STDOUT;
        local $| = 1;
        print STDOUT "websocket companion stray STDOUT seam line\n";
        select $selected;
        _seam_marker( $cfg, 'ws-stray-stdout.done' );
    }
    my $reason;
    my $finished = eval { $reason = _serve_loop( $cfg, $state ); 1 };
    if ( !$finished ) {
        my $err = $@ || 'unknown error';
        chomp $err;
        warn "websocket serving loop failed: $err; the companion exits\n";
        _report_stop_failure( $cfg,
            "the serving loop failed and the companion exited: $err" );

        # The throw skipped the loop's own shutdown, producers and
        # all: the teardown runs here, the same escalation, before
        # the verdict - a loop failure never orphans its family.
        my $torn = eval { _teardown_state( $cfg, $state ); 1 };
        if ( !$torn ) {
            my $teardown_error = $@ || 'unknown error';
            chomp $teardown_error;
            _report_stop_failure( $cfg,
                "the producer teardown after the loop failure threw: $teardown_error" );
        }
    }
    elsif ( ( $reason // '' ) eq 'force_exit' ) {
        warn "websocket serving loop ended without a stop frame "
          . "(the ws-force-exit seam); the companion exits\n";
        _report_stop_failure( $cfg,
            'the serving loop ended without a stop frame and the companion exited' );
    }
    return;
}

# _guard($step, $code)
# Runs one slice step of the serving loop contained: an error the
# step throws is logged with the step's name and the loop carries
# on with the next step, so ordinary client activity that makes
# any one step throw (a session lookup, a producer dereference, a
# status row build, a collector tick read) cannot end serving.
# The error is surfaced in the log, never swallowed.
# Input: step name and the code reference to run.
# Output: true when the step ran clean, false when it threw.
sub _guard {
    my ( $step, $code ) = @_;
    my $ok = eval { $code->(); 1 };
    if ( !$ok ) {
        my $error = $@ || 'unknown error';
        chomp $error;
        warn "websocket serving: $step step failed and was contained: $error\n";
    }
    return $ok;
}

# _load_serving_modules()
# Every module the serving side builds with, loaded once. The
# companion loads them before it answers its hello (see
# _run_companion); the setup calls it again, where it is the
# cached no-op that keeps the setup honest on its own.
# Input: none.
# Output: nothing.
sub _load_serving_modules {
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::SkillDispatcher;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::Config;

    # Named in its own right, not left to arrive transitively:
    # _command_env_overlay localises the EnvAudit inventory in
    # this process, and a local on a package that was never loaded
    # here would isolate nothing.
    require Developer::Dashboard::EnvAudit;
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::Prompt;
    require Developer::Dashboard::Web::App;
    require File::Temp;
    return;
}

# _serve_setup($cfg)
# The companion's setup phase: binds the listener on the frozen
# host and port and builds the collaborators the loop serves with.
# Everything
# here runs before a single connection is served, and a failure
# here is a setup failure - _serve and start() treat it
# apart from a serving failure (see _serve and start()).
# Input: configuration hash reference.
# Output: the serving state hash reference, or undef when the
# generation ended during its setup and must not serve.
sub _serve_setup {
    my ($cfg) = @_;
    require File::Spec;
    # The setup seam (item 103): while this file exists in the
    # sessions root the setup dies here, before the listener is
    # bound - the test contract for a setup failure, standing in
    # for the failures a corrupt configuration or a broken install
    # would cause at the same phase, and an operator's brake
    # besides.
    if ( -e File::Spec->catfile( $cfg->{paths}->sessions_root, 'ws-setup-fail' ) ) {
        die "websocket serving setup failed: the ws-setup-fail seam is present in the sessions root\n";
    }
    # The blocking seam (item 103): while this file exists in the
    # sessions root the setup waits the seconds its content
    # carries (10 when the content is empty or carries no number)
    # before it proceeds - the test contract for a setup that
    # blocks past start()'s bounded wait, standing in for a
    # collaborator stuck in a native call.
    if ( -e _seam_path( $cfg, 'ws-setup-block' ) ) {
        _blocked_sleep( $cfg, _seam_seconds( $cfg, 'ws-setup-block' ) );
    }
    _poll_control($cfg);
    return undef if _control_ended($cfg);

    # The companion binds, on the frozen snapshot and nothing
    # re-read: a held port is this bind's own loud error, naming
    # host:port, the holder untouched. SO_REUSEADDR is judged per
    # platform, never carried blind: on POSIX it lets a restarted
    # generation take its port back from a socket the kernel is
    # still tearing down, while on Windows the same flag on a
    # second socket can hijack a standing listener - so there
    # the socket is built by hand and SO_EXCLUSIVEADDRUSE is
    # set before the bind, the only order Windows honours, and
    # no reuse stands at all (issue 595). Port 0 binds an
    # ephemeral port and the configuration carries the real one
    # from here, the port readiness reports. No internal
    # supervision restarts this loop (issue 595).
    my $listener;
    if ( $cfg->{windows} ) {
        require Socket;
        $listener = IO::Socket::INET->new(
            Proto => 'tcp',
            Type  => Socket::SOCK_STREAM(),
        ) or die "Unable to bind the websocket listener on $cfg->{host}:$cfg->{port}: $!\n";

        # Winsock defines SO_EXCLUSIVEADDRUSE as the complement
        # of SO_REUSEADDR; Socket may or may not carry the name.
        my $exclusive =
          defined &Socket::SO_EXCLUSIVEADDRUSE
          ? Socket::SO_EXCLUSIVEADDRUSE()
          : ~Socket::SO_REUSEADDR();
        my $address = Socket::inet_aton( $cfg->{host} );
        if (   !defined $address
            || !$listener->setsockopt( Socket::SOL_SOCKET(), $exclusive,
                pack( 'i', 1 ) )
            || !$listener->bind(
                Socket::sockaddr_in( $cfg->{port}, $address ) )
            || !$listener->listen(32) )
        {
            my $error = $!;
            close $listener;
            die "Unable to bind the websocket listener on $cfg->{host}:$cfg->{port}: $error\n";
        }
    }
    else {
        $listener = IO::Socket::INET->new(
            LocalAddr => $cfg->{host},
            LocalPort => $cfg->{port},
            Listen    => 32,
            Proto     => 'tcp',
            ReuseAddr => 1,
        ) or die "Unable to bind the websocket listener on $cfg->{host}:$cfg->{port}: $!\n";
    }
    $cfg->{setup_listener} = $listener;
    $cfg->{port}           = $listener->sockport;
    $listener->blocking(0);
    _load_serving_modules();

    my $paths       = $cfg->{paths};
    my $collectors  = Developer::Dashboard::Collector->new( paths => $paths );
    my $sessions    = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $dispatcher  = Developer::Dashboard::SkillDispatcher->new( paths => $paths );
    my $auth        = Developer::Dashboard::Auth->new(
        paths => $paths,
        files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    );
    # The Config object serves the status payload's collector
    # reads only: web settings are the hello's frozen snapshot,
    # never re-read here, so a config edit landed mid-setup or
    # mid-serve belongs to the next generation whole.
    my $config = Developer::Dashboard::Config->for_paths($paths);
    my $sans   = $cfg->{web_settings}{ssl_subject_alt_names} || [];
    my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $prompt     = Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => $indicators,
    );
    # The minimal host for the /system/status payload builder: the
    # builder reads only its config and its prompt's indicator
    # store, so the worker carries exactly those two collaborators
    # and calls the endpoint's own method (see _status_payload).
    my $status_host = bless {
        config => $config,
        prompt => $prompt,
    }, 'Developer::Dashboard::Web::App';
    _poll_control($cfg);
    if ( _control_ended($cfg) ) {
        close $listener;
        delete $cfg->{setup_listener};
        return undef;
    }
    delete $cfg->{setup_listener};

    return {
        listener  => $listener,
        clients   => {},    # fd => client record
        producers => {},    # identity => producer record
        dying     => [],    # displaced terminating records (issue 342)
        dirty     => 1,     # registry snapshot owes publishing
        auth      => $auth,
        sans      => $sans,
        cfg       => $cfg,
        status_host => $status_host,
        started_at  => time(),
        collectors  => $collectors,
        sessions    => $sessions,
        dispatcher  => $dispatcher,
        # The force-exit seam (item 100): while this file exists in
        # the sessions root the loop leaves at the next slice
        # boundary and the companion exits (issue 595: no internal
        # restart). It is the test contract for a loop ending
        # without a stop, and an operator's brake besides.
        force_exit => File::Spec->catfile( $paths->sessions_root, 'ws-force-exit' ),
    };
}

# _serve_loop($cfg, $state)
# The event loop over the state _serve_setup built: accepts
# connections, performs handshakes, parses frames, routes
# subscriptions, polls producers and reaps idle identities, in
# short select slices so the control channel is serviced
# between slices.
# Input: configuration hash reference and serving state.
# Output: nothing.
sub _serve_loop {
    my ( $cfg, $state ) = @_;
    my $collectors = $state->{collectors};
    my $sessions   = $state->{sessions};
    my $dispatcher = $state->{dispatcher};
    my $listener   = $state->{listener};

    if ( -e _seam_path( $cfg, 'ws-ignore-stop' ) ) {
        _seam_marker( $cfg, 'ws-ignore-stop.active' );
        $SIG{TERM} = 'IGNORE' if !$cfg->{windows};
    }
    my $reason = 'ended';
    while (1) {
        _poll_control( $cfg, $state );
        last if _control_ended($cfg);
        if ( -e $state->{force_exit} ) { $reason = 'force_exit'; last }
        if ( -e _seam_path( $cfg, 'ws-loop-throw' ) ) {

            # The loop-throw seam: a named serving-loop error,
            # escaping slice containment whole. Teardown of the
            # standing state is the product's job, in _serve.
            _seam_marker( $cfg, 'ws-loop-throw.seen' );
            die "websocket serving loop seam throw (ws-loop-throw)\n";
        }
        if ( !$cfg->{seam_loop_blocked} && -e _seam_path( $cfg, 'ws-loop-block' ) ) {

            # The loop-block seam, once per generation: sleeping
            # inside the loop, hearing the parent go all the same.
            $cfg->{seam_loop_blocked} = 1;
            _seam_marker( $cfg, 'ws-loop-block.active' );
            last if _blocked_sleep( $cfg, _seam_seconds( $cfg, 'ws-loop-block' ) );
        }

        my ( $ready_r, $ready_w ) = _select_ready( $state, 0.05 );
        for my $sock ( @{ $ready_r || [] } ) {
            if ( $sock == $listener ) {
                _guard( 'accept', sub { _accept_clients( $cfg, $state ) } );
            }
            else {
                _guard( 'read', sub { _read_client( $cfg, $state, $sock, $collectors, $sessions, $dispatcher ) } );
            }
        }
        for my $sock ( @{ $ready_w || [] } ) {
            my $fd = fileno $sock;
            next if !defined $fd;
            my $client = $state->{clients}{$fd} or next;
            _guard( 'flush', sub { _flush_client( $state, $client ) } );
        }
        _guard( 'flush pending', sub { _flush_pending($state) } );
        _guard( 'producer tick', sub { _tick_producers( $cfg, $state, $collectors ) } );
        _guard( 'idle reap',     sub { _reap_idle( $cfg, $state ) } );
        _guard( 'handshake reap', sub { _reap_handshakes( $cfg, $state ) } );
        _guard( 'liveness',      sub { _tick_liveness( $cfg, $state ) } );
        if ( $state->{dirty} ) {
            # The snapshot owed is always the latest one (see
            # _publish_registry), so the newest state cannot be
            # lost to a full pipe.
            my $published;
            _guard( 'registry publish', sub { $published = _publish_registry( $cfg, $state ) } );
            $state->{dirty} = 0 if $published;
        }
    }

    _teardown_state( $cfg, $state );
    return $reason;
}

# _teardown_state($cfg, $state)
# The serving state's shutdown, once: the loop's own ending and
# _serve's road after a throw run the same teardown, and a second
# call over a torn state does nothing.
# Input: configuration and serving state.
# Output: nothing.
sub _teardown_state {
    my ( $cfg, $state ) = @_;
    return if $state->{torn_down}++;
    my $listener = $state->{listener};

    # Shutdown: close every client, terminate every command producer
    # with the reaper's escalation (TERM, the one-second interval,
    # then KILL for whatever has not exited), release the listener,
    # and publish the empty registry. A producer whose
    # leader is already collected still stands in the set while its
    # census or its settled termination set names anyone (issue
    # 479): keying the teardown on the pid alone dropped exactly
    # the recorded descendants the census exists to keep hold of.
    my @commands = grep {
        $_->{kind} eq 'cmd'
          && ( $_->{pid}
            || keys %{ $_->{census} || {} }
            || keys %{ $_->{termination_targets} || {} } )
    } _all_producers($state);
    my @failures;
    my $terminated = eval {
        @failures = _terminate_with_escalation(@commands);
        1;
    };
    if ( !$terminated ) {
        my $error = $@ || 'unknown error';
        chomp $error;
        @failures = ("the producer teardown threw: $error");
    }
    _report_stop_failure( $cfg, $_ ) for @failures;
    for my $producer ( _all_producers($state) ) {
        _close_producer_files($producer);
    }
    for my $client ( values %{ $state->{clients} } ) {
        close $client->{sock};
    }
    close $listener;

    # Issue 479: an empty registry is a stopped claim. Where
    # the teardown refused, threw or left anyone standing, the
    # record stands as it was and nothing publishes it away;
    # stop() dies over the stopped frame's verdict beside it.
    if ( !@failures ) {
        $state->{producers} = {};
        $state->{dying}     = [];
        _publish_registry( $cfg, $state );
    }
    return;
}

# _select_sets($state, $clients, $with_listener)
# Builds the read and write select sets for one group of clients:
# the listener when it is named and every client in the group for
# reading, and every client in the group with a pending out-buffer
# for writing.
# Input: serving state, an array reference of client records, and a
#        flag naming whether the listener stands in this group.
# Output: (IO::Select for reading, IO::Select for writing).
sub _select_sets {
    my ( $state, $clients, $with_listener ) = @_;
    my $readers = IO::Select->new;
    $readers->add( $state->{listener} ) if $with_listener;
    my $writers = IO::Select->new;
    for my $client ( @{$clients} ) {
        $readers->add( $client->{sock} );
        $writers->add( $client->{sock} ) if length $client->{out};
    }
    return ( $readers, $writers );
}

# _select_ready($state, $timeout)
# Waits one loop slice for sockets ready to read or write, without
# ever handing one select a set a platform may quietly shorten.
# Issue 549: the readers are the listener plus every client, so the
# 64th client at the MAX_CLIENTS cap makes 65, and Winsock silently
# drops sockets past FD_SETSIZE (64) from an fd_set, as
# xlib/GoRoutineEvent.h already documents in this product. The
# dropped handshake was never read, no 101 was sent, and the cap
# never filled on Windows. While each set stands at most
# SELECT_SET_BOUND, safely under 64, this is the single select the
# loop has always run, unchanged on every platform. Over the bound
# the clients are chunked in fd order, SELECT_SET_BOUND to a chunk
# with the listener in the first, so no set passes 61, and read and
# write sets are chunked together by client. A zero-timeout sweep of
# every chunk answers at once when anything is ready; when nothing
# is, one blocking select spends the slice on a rotating chunk and
# the sweep runs again, so the slice stays about its named length,
# a chunk away from the rotation waits at most one extra slice, and
# no chunk starves. The threshold is the same on every platform, so
# the cap cell exercises the chunked road where it can be seen, not
# only on the leg that starved. The cap itself, handshake bounds and
# producers are untouched: producers were never in select.
# Input: serving state and the slice length in seconds.
# Output: (array reference of readable sockets, array reference of
#         writable sockets).
sub _select_ready {
    my ( $state, $timeout ) = @_;
    my @clients = values %{ $state->{clients} };
    my $writing = grep { length $_->{out} } @clients;
    if ( @clients + 1 <= SELECT_SET_BOUND && $writing <= SELECT_SET_BOUND ) {
        my ( $ready_r, $ready_w ) = IO::Select->select(
            _select_sets( $state, \@clients, 1 ), undef, $timeout );
        return ( $ready_r || [], $ready_w || [] );
    }

    @clients = sort { $a->{fd} <=> $b->{fd} } @clients;
    my @chunks;
    push @chunks, [ splice @clients, 0, SELECT_SET_BOUND ] while @clients;
    my $chunk_select = sub {
        my ( $index, $wait ) = @_;
        my ( $ready_r, $ready_w ) = IO::Select->select(
            _select_sets( $state, $chunks[$index], $index == 0 ),
            undef, $wait );
        return ( $ready_r || [], $ready_w || [] );
    };
    my $sweep = sub {
        my ( @ready_r, @ready_w );
        for my $index ( 0 .. $#chunks ) {
            my ( $r, $w ) = $chunk_select->( $index, 0 );
            push @ready_r, @{$r};
            push @ready_w, @{$w};
        }
        return ( \@ready_r, \@ready_w );
    };

    my ( $ready_r, $ready_w ) = $sweep->();
    return ( $ready_r, $ready_w ) if @{$ready_r} || @{$ready_w};

    my $turn = ( $state->{select_chunk} // 0 ) % @chunks;
    $state->{select_chunk} = $turn + 1;
    my ( $waited_r, $waited_w ) = $chunk_select->( $turn, $timeout );
    ( $ready_r, $ready_w ) = $sweep->();

    # The waited chunk may answer in both readings; a socket is
    # serviced once a slice, as the single select always had it.
    my $once = sub {
        my %seen;
        return [ grep { !$seen{"$_"}++ } @_ ];
    };
    return ( $once->( @{$waited_r}, @{$ready_r} ),
        $once->( @{$waited_w}, @{$ready_w} ) );
}

# _accept_clients($cfg, $state)
# Accepts every pending connection on the listener and registers it
# in the handshake state.
# Input: configuration and serving state.
# Output: nothing.
sub _accept_clients {
    my ( $cfg, $state ) = @_;
    # The handshake phase is bounded by MAX_CLIENTS like the
    # open phase (issue 549 security scan): a socket that never
    # speaks stands until the reap, so an uncapped accept is an
    # uncapped descriptor table. Counted before the loop and
    # carried through it, so a bulk backlog cannot jump the
    # cap in one call; connections past it are accepted and
    # closed, never left pending to spin the listener.
    my $handshaking = grep { ( $_->{phase} // '' ) eq 'handshake' }
      values %{ $state->{clients} };
    while ( my $sock = $state->{listener}->accept ) {
        if ( $handshaking >= MAX_CLIENTS ) {
            close $sock;
            next;
        }
        $handshaking++;
        $sock->blocking(0);
        my $peer = $sock->peerhost;
        my $fd   = fileno $sock;
        $state->{clients}{$fd} = {
            sock        => $sock,
            fd          => $fd,
            phase       => 'handshake',
            accepted_at => time(),
            in          => '',
            out         => '',
            cookie      => undef,
            peer        => $peer,
            # The one peer decision for this connection, taken at
            # accept time from the kernel-supplied address through
            # Auth's IP semantics: the command-subscription gate
            # consults it, and send inherits its standing from the
            # subscription the decision admitted. An address that
            # could not be obtained is not loopback (fail closed).
            peer_is_loopback => $state->{auth}->ip_is_loopback($peer) ? 1 : 0,
            frag_opcode => undef,
            frag_data   => '',
            subs        => {},
            ended_subs  => {},
            last_sent_at => time(),
            # Issue 549: the last-received clock, stamped at
            # accept and on every frame, pong included.
            last_received_at => Time::HiRes::time(),
            last_ping_at     => undef,
            liveness_seq     => 0,
        };
    }
    return;
}

# _read_client($cfg, $state, $sock, $collectors, $sessions, $dispatcher)
# Reads what one readable client socket offers and advances its
# state: handshake bytes until the header terminator, then frames.
# A read of zero bytes (or an error) drops the client.
# Input: configuration, serving state, the readable socket, and the
#        worker-side Collector, SessionStore and SkillDispatcher.
# Output: nothing.
sub _read_client {
    my ( $cfg, $state, $sock, $collectors, $sessions, $dispatcher ) = @_;
    my $fd     = fileno $sock;
    return if !defined $fd;
    my $client = $state->{clients}{$fd} or return;
    my $chunk  = '';
    my $n      = sysread( $sock, $chunk, 16_384 );
    if ( !defined $n || $n == 0 ) {
        _drop_client( $cfg, $state, $client );
        return;
    }
    # A draining transport (issue 549) is already evicted:
    # whatever it still sends is discarded, never routed, so
    # no subscription can stand again behind the close frame.
    # End of file above still drops it at once.
    return if $client->{phase} eq 'draining';
    $client->{in} .= $chunk;
    if ( $client->{phase} eq 'handshake' ) {
        if ( index( $client->{in}, "\r\n\r\n" ) < 0 ) {
            _drop_client( $cfg, $state, $client )
              if length $client->{in} > MAX_HANDSHAKE_BYTES;
            return;
        }
        _answer_handshake( $cfg, $state, $client );
        return if !$state->{clients}{$fd} || $client->{phase} ne 'open';
        return if !length $client->{in};
    }
    _consume_frames( $cfg, $state, $client, $collectors, $sessions, $dispatcher );
    return;
}

# _answer_handshake($cfg, $state, $client)
# Answers one complete upgrade request: a 101 with the RFC 6455
# accept value when the request is a websocket upgrade carrying a
# key, and a plain 400 otherwise. Before the upgrade, the web
# layer's own trust checks run on every bind, because a WebSocket
# is not same-origin-bound: the Host must be a trusted local alias
# through Auth's semantics, and a cross-site Origin (or Referer,
# its legacy fallback) is refused - both with a named 403 refusal,
# never a silent drop. Requests carrying neither Origin nor Referer
# are non-browser clients and pass the source check, mirroring the
# web layer. The session cookie is remembered for the subscription
# gate. A client that takes the open count past MAX_CLIENTS is
# dropped on the usual drop path after its 101 is flushed.
# Input: configuration, serving state and the client record (its
#        in-buffer holds the request head; any bytes past the head
#        stay buffered as frame bytes).
# Output: nothing.
sub _answer_handshake {
    my ( $cfg, $state, $client ) = @_;
    my $end = index( $client->{in}, "\r\n\r\n" );
    my $head = substr( $client->{in}, 0, $end );
    $client->{in} = substr( $client->{in}, $end + 4 );
    my %headers;
    for my $line ( split /\r\n/, $head ) {
        my ( $name, $value ) = split /:\s*/, $line, 2;
        $headers{ lc $name } = $value if defined $name && defined $value;
    }
    $client->{cookie}  = $headers{cookie};
    $client->{referer} = $headers{referer};
    my $key = $headers{'sec-websocket-key'};
    my $upgrade = lc( $headers{upgrade} // '' );
    if ( !defined $key || $key eq '' || $upgrade !~ /websocket/ ) {
        $client->{out} .= "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n";
        _flush_client( $state, $client );
        my $fd = $client->{fd};
        close $client->{sock};
        delete $state->{clients}{$fd} if defined $fd;
        return;
    }
    my $host = $headers{host};
    if ( defined $host && $host ne ''
        && !$state->{auth}->host_is_local_alias(
            host                 => $host,
            extra_loopback_hosts => $state->{sans},
        ) )
    {
        _refuse_handshake( $state, $client, 'untrusted Host' );
        return;
    }
    my ( $source, $source_kind ) = _browser_source( \%headers );
    if ( $source ne ''
        && !_source_is_same_site( $state, $source, $host ) )
    {
        _refuse_handshake( $state, $client, "cross-site $source_kind" );
        return;
    }
    my $accept = encode_base64( sha1( $key . WS_GUID ), '' );
    $client->{out} .=
        "HTTP/1.1 101 Switching Protocols\r\n"
      . "Upgrade: websocket\r\n"
      . "Connection: Upgrade\r\n"
      . "Sec-WebSocket-Accept: $accept\r\n\r\n";
    $client->{phase} = 'open';
    $client->{last_received_at} = Time::HiRes::time();
    _flush_client( $state, $client );
    my $open = grep { $_->{phase} eq 'open' } values %{ $state->{clients} };
    _drop_client( $cfg, $state, $client ) if $open > MAX_CLIENTS;
    return;
}

# _refuse_handshake($state, $client, $cause)
# Answers a handshake with a named 403 refusal and closes the
# connection: the refusal always names its cause, never a silent
# drop.
# Input: serving state, the client record, and the cause text.
# Output: nothing.
sub _refuse_handshake {
    my ( $state, $client, $cause ) = @_;
    my $body = "Handshake refused: $cause\n";
    $client->{out} .=
        "HTTP/1.1 403 Forbidden\r\n"
      . "Content-Type: text/plain; charset=utf-8\r\n"
      . 'Content-Length: ' . length($body) . "\r\n"
      . "Connection: close\r\n\r\n"
      . $body;
    _flush_client( $state, $client );
    my $fd = $client->{fd};
    close $client->{sock};
    delete $state->{clients}{$fd} if defined $fd;
    return;
}

# _browser_source($headers)
# Picks the header that names the browser context a handshake came
# from, mirroring the web layer: Origin wins when present, Referer
# is the legacy fallback.
# Input: headers hash reference.
# Output: (source value, 'Origin' or 'Referer'); the value is empty
#         when the request carries neither.
sub _browser_source {
    my ($headers) = @_;
    my $origin = $headers->{origin};
    return ( $origin, 'Origin' ) if defined $origin && !ref $origin && $origin ne '';
    my $referer = $headers->{referer};
    return ( $referer, 'Referer' ) if defined $referer && !ref $referer && $referer ne '';
    return ( '', 'Origin' );
}

# _source_is_same_site($state, $source, $host)
# Decides whether one Origin or Referer value names this dashboard
# itself, mirroring the web layer's same-site rule: the serialized
# authority must equal the request's own Host header, or the source
# host must be a trusted local alias through Auth. An opaque "null"
# origin never matches.
# Input: serving state, the source header value, and the request's
#        Host header.
# Output: boolean true when the source is this dashboard's own.
sub _source_is_same_site {
    my ( $state, $source, $host ) = @_;
    my $authority = _source_authority($source);
    return 0 if !defined $authority;
    my $request_host = defined $host && !ref $host ? lc $host : '';
    $request_host =~ s/^\s+//;
    $request_host =~ s/\s+$//;
    return 1 if $request_host ne '' && lc($authority) eq $request_host;
    return 1 if $state->{auth}->host_is_local_alias(
        host                 => $authority,
        extra_loopback_hosts => $state->{sans},
    );
    return 0;
}

# _source_authority($value)
# Extracts the host[:port] authority from one Origin or Referer
# header value, mirroring the web layer: everything from the first
# path, query or fragment delimiter is dropped, and the opaque
# "null" origin and values with embedded userinfo or whitespace are
# unparsable, which callers treat as foreign.
# Input: raw header string.
# Output: authority string, or undef when unparsable.
sub _source_authority {
    my ($value) = @_;
    return undef if !defined $value;
    $value =~ s/^\s+//;
    $value =~ s/\s+$//;
    return undef if $value eq '' || lc($value) eq 'null';
    return undef if $value !~ m{\A[A-Za-z][A-Za-z0-9+.-]*://([^/?#]+)}s;
    my $authority = $1;
    return undef if $authority =~ /[\@\s]/;
    return $authority;
}

# _decode_file_text($bytes)
# Issue 549, the one decode at the file boundary: output files
# and logs are bytes, the wire is text, so a line is decoded as
# UTF-8 exactly once here and the utf8 JSON encoder encodes it
# exactly once. Valid text arrives as itself; an invalid
# sequence becomes U+FFFD by named rule, with the valid text
# around it intact, never a death and never mojibake.
# Input: byte string.
# Output: character string.
sub _decode_file_text {
    my ($bytes) = @_;
    return Encode::decode( 'UTF-8', $bytes, Encode::FB_DEFAULT() );
}

# _disk_name($name)
# A collector name as it stands on disk: identities are character
# strings from the decoded text frame, and the filesystem carries
# their UTF-8 bytes, named here rather than left to whatever
# encoding a syscall would guess.
# Input: collector name character string.
# Output: byte string.
sub _disk_name {
    my ($name) = @_;
    return Encode::encode_utf8($name);
}

# _spawn_bytes($text)
# Issue 549, the one encode at the spawn boundary: the native
# spawn reads argv, environment and redirect paths as bytes
# (SvPVbyte), which downgrades a character string that fits in
# Latin-1 to those single bytes and dies on a wider one, so a
# decoded subscription argument must be encoded as UTF-8
# exactly once here. The utf8 flag is the judgement: a flagged
# string is characters and is encoded, an unflagged string is
# already bytes - a path read from disk, an environment value
# from the process - and passes unchanged, never double-encoded.
# ASCII reads the same either way.
# Input: character or byte string.
# Output: byte string.
sub _spawn_bytes {
    my ($text) = @_;
    return Encode::is_utf8($text) ? Encode::encode_utf8($text) : $text;
}

# _consume_frames($cfg, $state, $client, $collectors, $sessions, $dispatcher)
# Parses and acts on every complete frame in the client's in-buffer:
# text messages go to the subscription router decoded once
# (issue 549; invalid UTF-8 closes with 1007, binary stays
# unjudged bytes), a close is
# answered with a close and drops the client, a ping is answered
# with a pong. Fragmented messages are accumulated until their
# final fragment.
# Input: configuration, serving state, client record, and the
#        worker-side helpers.
# Output: nothing.
sub _consume_frames {
    my ( $cfg, $state, $client, $collectors, $sessions, $dispatcher ) = @_;
    while (1) {
        my ( $consumed, $fin, $opcode, $payload ) = _parse_frame( $client->{in} );
        last if !defined $consumed;
        if ( $consumed < 0 ) {    # beyond the payload cap, or a protocol error
            _drop_client( $cfg, $state, $client );
            return;
        }
        substr( $client->{in}, 0, $consumed ) = '';
        $client->{last_received_at} = Time::HiRes::time();
        if ( $opcode == 8 ) {     # close
            _queue_frame( $client, 8, '' );
            _flush_client( $state, $client );
            _drop_client( $cfg, $state, $client );
            return;
        }
        if ( $opcode == 9 ) {     # ping
            _queue_frame( $client, 10, $payload );
            next;
        }
        next if $opcode == 10;    # pong: the stamp above is its whole job
        if ( $opcode == 0 || $opcode == 1 || $opcode == 2 ) {
            if ( $opcode != 0 ) {
                $client->{frag_opcode} = $opcode;
                $client->{frag_data}   = '';
            }
            if ( length( $client->{frag_data} ) + length($payload) > MAX_FRAME_PAYLOAD ) {
                _drop_client( $cfg, $state, $client );
                return;
            }
            $client->{frag_data} .= $payload;
            next if !$fin;
            my $message  = $client->{frag_data};
            my $kind     = $client->{frag_opcode};
            $client->{frag_opcode} = undef;
            $client->{frag_data}   = '';
            # Issue 549: a binary message is bytes, never UTF-8
            # judged, and this protocol carries no binary verb,
            # so it is received and left at that. A text message
            # is decoded once, strictly: invalid UTF-8 is the
            # RFC's invalid payload, closed with 1007, never
            # routed as mojibake.
            next if defined $kind && $kind == 2;
            my $text = eval { Encode::decode( 'UTF-8', $message, Encode::FB_CROAK() ) };
            if ( !defined $text ) {
                _queue_frame( $client, 8, pack( 'n', 1007 ) );
                _flush_client( $state, $client );
                _drop_client( $cfg, $state, $client );
                return;
            }
            _route_subscription( $cfg, $state, $client, $text, $collectors, $sessions, $dispatcher );
            my $fd = $client->{fd};
            return if !defined $fd || !$state->{clients}{$fd};
        }
        else {
            # A reserved opcode (3 to 7, 11 to 15) names no frame this
            # protocol speaks: a protocol error, closing the
            # connection like the other frame-layer errors.
            _drop_client( $cfg, $state, $client );
            return;
        }
    }
    return;
}

# _parse_frame($buffer)
# Parses one RFC 6455 frame from the head of the buffer. The
# reading is strict, as the RFC requires of a server: a client frame
# with any RSV bit set, or without the mask bit, is a protocol
# error, reported the same way as a frame beyond the payload cap.
# Input: the client's in-buffer.
# Output: an empty list when the frame is incomplete; (-1) when the
#         frame is a protocol error or its declared payload exceeds
#         the cap; otherwise (bytes consumed, fin flag, opcode,
#         unmasked payload).
sub _parse_frame {
    my ($buffer) = @_;
    return if length $buffer < 2;
    my ( $b1, $b2 ) = unpack 'CC', substr( $buffer, 0, 2 );
    my $fin     = $b1 & 0x80 ? 1 : 0;
    my $rsv     = ( $b1 >> 4 ) & 0x07;
    my $opcode  = $b1 & 0x0F;
    my $masked  = $b2 & 0x80 ? 1 : 0;
    return -1 if $rsv;
    return -1 if !$masked;
    my $length  = $b2 & 0x7F;
    my $offset  = 2;
    if ( $length == 126 ) {
        return if length $buffer < $offset + 2;
        $length = unpack 'n', substr( $buffer, $offset, 2 );
        $offset += 2;
    }
    elsif ( $length == 127 ) {
        return if length $buffer < $offset + 8;
        my ( $hi, $lo ) = unpack 'NN', substr( $buffer, $offset, 8 );
        return -1 if $hi;
        $length = $lo;
        $offset += 8;
    }
    return -1 if $length > MAX_FRAME_PAYLOAD;
    # RFC 6455 control frames (issue 549 security scan): 125
    # bytes at most, never fragmented. Judged here at the frame
    # layer, so an oversized ping is never echoed whole as a
    # pong and no control payload reaches a queue unbounded.
    return -1 if $opcode >= 8 && ( !$fin || $length > 125 );
    my $mask = '';
    if ($masked) {
        return if length $buffer < $offset + 4;
        $mask = substr( $buffer, $offset, 4 );
        $offset += 4;
    }
    return if length $buffer < $offset + $length;
    my $payload = $length ? substr( $buffer, $offset, $length ) : '';
    if ($masked) {
        my $plain = '';
        $plain .= chr( ord( substr( $payload, $_, 1 ) ) ^ ord( substr( $mask, $_ % 4, 1 ) ) )
          for 0 .. $length - 1;
        $payload = $plain;
    }
    return ( $offset + $length, $fin, $opcode, $payload );
}

# _frame_bytes($opcode, $payload)
# Serialises one server frame (FIN set, unmasked, with the RFC 6455
# length forms).
# Input: opcode and payload string.
# Output: the frame bytes.
sub _frame_bytes {
    my ( $opcode, $payload ) = @_;
    my $length = length $payload;
    my $head   = chr( 0x80 | $opcode );
    if ( $length < 126 ) {
        $head .= chr($length);
    }
    elsif ( $length < 65_536 ) {
        $head .= chr(126) . pack( 'n', $length );
    }
    else {
        $head .= chr(127) . pack( 'NN', 0, $length );
    }
    return $head . $payload;
}

# _queue_frame($client, $opcode, $payload)
# Appends one frame to the client's out-buffer and tries to flush
# it straight away. A client whose buffer grows past the cap is
# dropped by the caller-visible flag: the buffer stops growing and
# the next flush attempt closes the socket (handled in _flush_client
# through the overflow marker).
# Input: client record, opcode, payload.
# Output: nothing.
sub _queue_frame {
    my ( $client, $opcode, $payload ) = @_;
    # Nothing is routed behind a draining loud close
    # (issue 549): the 4001 or 4002 frame ends the stream.
    return if ( $client->{phase} // '' ) eq 'draining';
    return if $client->{overflow};
    # The retained-bytes ceiling (issue 549 security scan): a
    # frame that would carry the queue past MAX_OUT_BUFFER is
    # refused whole and sets the latch, never appended first -
    # one frame could otherwise retain megabytes past the cap.
    # The frames before it stay, so the loud 4002 close behind
    # them still parses, and the latch means the refusal is
    # never a silent discard with a hole in the stream.
    my $frame = _frame_bytes( $opcode, $payload );
    if ( length( $client->{out} ) + length($frame) > MAX_OUT_BUFFER ) {
        $client->{overflow} = 1;
        return;
    }
    $client->{out} .= $frame;
    return;
}

# _queue_text($client, $text)
# Queues one text frame. Every queued frame stamps the client's
# last-sent time: the liveness tick measures the connection's
# silence from it, so any traffic at all holds the heartbeat off.
# Input: client record and payload text.
# Output: nothing.
sub _queue_text {
    my ( $client, $text ) = @_;
    $client->{last_sent_at} = time();
    # The envelope arrives as JSON bytes already; a bare
    # character string (a protocol error naming a non-ASCII
    # token) is encoded once, here at the wire.
    $text = Encode::encode_utf8($text) if Encode::is_utf8($text);
    _queue_frame( $client, 1, $text );
    return;
}

# _envelope($identity, $payload, %extra)
# The one wire shape (item 87): a JSON object carrying the
# subscription identity a frame belongs to and its payload, the
# payload keeping its nature - a text line stays a string, a JSON
# snapshot stays a JSON value, never double-encoded as text. A
# client routes on the identity alone. Issue 389: the envelope
# also carries a structural kind, set at every emission site -
# "output" for a producer's own output, "refusal" (with a
# refusal_kind of "subscription" or "send") for a refusal, and
# "closing" for the frame that ends a run - so a client tells
# protocol signals from output by the field, never by the
# payload text. Extra fields arrive as key/value pairs and are
# merged into the envelope.
# Input: subscription string form, the payload value, and any
#        extra envelope fields.
# Output: the envelope as JSON text.
sub _envelope {
    my ( $identity, $payload, %extra ) = @_;
    return json_encode( { identity => $identity, payload => $payload, %extra } );
}

# _queue_envelope($client, $identity, $payload, %extra)
# Queues one enveloped frame to one client.
# Input: client record, subscription string form, payload value,
#        and any extra envelope fields.
# Output: nothing.
sub _queue_envelope {
    my ( $client, $identity, $payload, %extra ) = @_;
    _queue_text( $client, _envelope( $identity, $payload, %extra ) );
    return;
}

# _queue_subscription_refusal($client, $identity, $message)
# Queues one subscription refusal, typed as one (issue 389): the
# envelope carries kind "refusal" and refusal_kind
# "subscription", so the client marks that subscription not
# live on the field, never on the refusal text.
# Input: client record, subscription string form, refusal text.
# Output: nothing.
sub _queue_subscription_refusal {
    my ( $client, $identity, $message ) = @_;
    _queue_bounded_refusal( $client, $identity, $message,
        kind => 'refusal', refusal_kind => 'subscription' );
    return;
}

# _queue_bounded_refusal($client, $identity, $message, %extra)
# One refusal envelope, bounded whole (issue 549 security
# scan). A refusal echoes a client-named identity, and control
# characters escape sixfold in JSON, so a hostile half-megabyte
# identity drew a multi-megabyte answer retained on a socket
# that never reads. An answer inside MAX_HANDSHAKE_BYTES - the
# bound a whole request head already takes - travels exact, so
# ordinary identities are refused by their exact name; past it
# the identity and the message are cut to a named prefix, the
# refusal still named, never echoed unbounded and never
# silently swallowed. A cut identity no longer routes to the
# page entry that named it: that is the price of the bound, and
# no lawful page names an identity anywhere near it.
# Input: client record, identity, refusal text, envelope fields.
# Output: nothing.
sub _queue_bounded_refusal {
    my ( $client, $identity, $message, %extra ) = @_;
    my $text = _envelope( $identity, $message, %extra );
    if ( length($text) > MAX_HANDSHAKE_BYTES - 10 ) {
        my $cut = sub {
            my ($value) = @_;
            $value = '' if !defined $value;
            return length($value) > 512
              ? substr( $value, 0, 512 ) . '...'
              : $value;
        };
        $text = _envelope( $cut->($identity), $cut->($message), %extra );
    }
    _queue_text( $client, $text );
    return;
}

# _begin_draining_close($state, $client, $code, $reason, $bound, $now)
# The one loud bounded close (issue 549), shared by the liveness
# eviction (4001) and the output overflow (4002) so the two can
# never drift apart. A plain socket close reads to the page as an
# ordinary network drop, and its replay would restart short-form
# commands that finished meanwhile, so the application code is
# what ends those entries. The frame drains, it is not discarded:
# the client can stand here with a backlog pending, the kernel
# may end mid-frame, and one flush then a drop would lose the
# close with the backlog and read as 1006 - close bytes behind a
# blindly truncated frame would parse as its payload. So the
# logical slot and the subscriptions are reclaimed at once (the
# cap counts open clients, producers take their idle stamp),
# nothing further is routed either way, and the transport stands
# draining its whole-frame backlog until the close frame is out
# or one bound passes. The close is appended directly, past the
# overflow latch, and the deadline bounds the drain. A bound that
# is not positive (liveness disabled) takes the production 45
# seconds: disabling liveness must not silence the overflow
# close, and the drain stays bounded either way.
# Input: serving state, client record, close code and reason,
#        drain bound in seconds, and the current HiRes time.
# Output: nothing.
sub _begin_draining_close {
    my ( $state, $client, $code, $reason, $bound, $now ) = @_;
    $bound = 45 if !defined $bound || $bound <= 0;
    # The draining phase is bounded by MAX_CLIENTS (issue 549
    # security scan), here at the one transition both loud
    # closes share, so neither the eviction nor the overflow
    # road can accumulate transports and retained backlogs past
    # it by repeated cycles. Past the cap the oldest draining
    # transport - the earliest deadline, the one that has had
    # longest to deliver its close - is dropped for the new
    # one, rather than a total cap that would block legitimate
    # new clients behind peers that never read.
    my @draining = grep { ( $_->{phase} // '' ) eq 'draining' }
      values %{ $state->{clients} };
    while ( @draining >= MAX_CLIENTS ) {
        my ($oldest) = sort {
            ( $a->{drain_deadline} // 0 ) <=> ( $b->{drain_deadline} // 0 )
        } @draining;
        _drop_client( $state->{cfg} || {}, $state, $oldest );
        @draining = grep { $_ != $oldest } @draining;
    }
    $client->{out} .= _frame_bytes( 8, pack( 'n', $code ) . $reason );
    $client->{overflow}       = 0;
    $client->{phase}          = 'draining';
    $client->{drain_deadline} = $now + $bound;
    $client->{in}             = '';
    _leave_subscriptions( $state, $client );
    return;
}

# _flush_client($state, $client)
# Writes as much of the client's out-buffer as the socket takes.
# The overflow latch (the client's queued output passed the
# out-buffer bound, so its stream is already being discarded at
# queue time and the connection can never deliver it whole - the
# kernel may still accept the backlog into its own buffers, so the
# latch, not a write error, is the reliable signal) ends the
# connection loudly, never silently (issue 549): close 4002
# d2-overflow drains behind the buffered whole frames inside one
# liveness bound, the slot and subscriptions reclaimed the slice
# the latch is met. A write that fails with a real error (a dead
# socket) still drops the client whole. A would-block failure
# under the bound is transient and the buffer is kept for the
# next slice, so a live but slow client is untouched.
# Input: serving state and client record.
# Output: nothing.
sub _flush_client {
    my ( $state, $client ) = @_;
    if ( $client->{overflow} ) {
        # Only a client still standing can drain; one already
        # dropped has no transport left to be loud on.
        return if !$state->{clients}{ $client->{fd} };
        _begin_draining_close(
            $state, $client, 4002, 'd2-overflow',
            ( $state->{cfg} || {} )->{liveness_seconds},
            Time::HiRes::time() );
        # Fall through: this slice already tries the drain.
    }
    if ( !length $client->{out} ) {
        _drop_client( $state->{cfg} || {}, $state, $client )
          if ( $client->{phase} // '' ) eq 'draining';
        return;
    }
    my $written = syswrite( $client->{sock}, $client->{out} );
    if ( !defined $written || $written == 0 ) {
        my $errno = $! + 0;
        my $would_block = $errno == Errno::EAGAIN() || $errno == Errno::EWOULDBLOCK();
        _drop_client( $state->{cfg} || {}, $state, $client ) if !$would_block;
        return;
    }
    substr( $client->{out}, 0, $written ) = '';
    # The drain is done the moment the close frame is out
    # (issue 549): the transport closes behind it, so a
    # resumed reader ends on the loud code, never a plain drop.
    _drop_client( $state->{cfg} || {}, $state, $client )
      if ( $client->{phase} // '' ) eq 'draining' && !length $client->{out};
    return;
}

# _flush_pending($state)
# Retries the flush of every client holding buffered output, once
# per serving slice. Select only reports a socket writable when its
# kernel buffer has room, so a client whose peer stopped reading
# would otherwise never be flushed again after the first partial
# write, and the failed write that ends it would never be seen.
# Input: serving state.
# Output: nothing.
sub _flush_pending {
    my ($state) = @_;
    # An array snapshot: a flush can begin a draining close
    # that drops another transport, and a values list holds
    # aliases a deleted entry would free under the loop.
    my @clients = values %{ $state->{clients} };
    for my $client (@clients) {
        _flush_client( $state, $client )
          if $state->{clients}{ $client->{fd} } && length $client->{out};
    }
    return;
}

# _tick_liveness($cfg, $state)
# Issue 549 first: an open connection that has received nothing
# for liveness_seconds (45 in production) is evicted: its
# subscriptions leave their producers, empty producers take
# their idle stamp, and the slot returns, inside the bound plus
# one loop tick, while the transport drains its pending bytes
# and the 4001 close frame inside one further bound. A protocol ping rides a
# third of the bound of received silence; a browser pongs it
# itself, and any frame at all restamps the clock, so a healthy
# idle page stands and a busy one is never pinged into a drop.
# The connection heartbeat (item 87) stays beside it: a
# connection that has had no frame queued to it for the same
# beat (15 seconds in production) receives one liveness
# envelope under the reserved ws:liveness identity, its payload
# an object carrying a per-connection rising sequence number.
# Any other traffic resets the clock (every queue stamps
# last_sent_at), so a busy connection never sees a beat, and the
# reserved identity is never a subscription - it sits outside
# the subscription grammar, so no client can subscribe to it.
# A client can therefore treat the bound of total silence as a
# stale connection and close it itself. Only established connections are beaten on:
# a socket still in its handshake phase is not in the frame
# protocol yet.
# Input: serving state.
# Output: nothing.
sub _tick_liveness {
    my ( $cfg, $state ) = @_;
    my $bound = $cfg->{liveness_seconds};
    $bound = 45 if !defined $bound;
    my $beat = $bound / 3;
    my $now  = Time::HiRes::time();
    my @clients = values %{ $state->{clients} };
    for my $client (@clients) {
        next if !$state->{clients}{ $client->{fd} };
        if ( $client->{phase} eq 'draining' ) {
            # The drain deadline (issue 549): a peer that never
            # reads loses the transport inside one liveness
            # bound of its close. The flush slices carry
            # the bytes meanwhile.
            _drop_client( $cfg, $state, $client )
              if defined $client->{drain_deadline}
              && $now >= $client->{drain_deadline};
            next;
        }
        next if $client->{phase} ne 'open';
        my $received = $client->{last_received_at};
        if ( $bound > 0 && defined $received && $now - $received >= $bound ) {
            # The eviction is distinguishable on the wire
            # (issue 549): application code 4001 with reason
            # d2-liveness, through the shared draining close -
            # a trickling client can stand here with a backlog
            # pending, and the close must drain behind it, not
            # be lost with it.
            _begin_draining_close( $state, $client, 4001,
                'd2-liveness', $bound, $now );
            _flush_client( $state, $client );
            next;
        }
        if ( $beat > 0
            && defined $received
            && $now - $received >= $beat
            && ( !defined $client->{last_ping_at} || $now - $client->{last_ping_at} >= $beat ) )
        {
            $client->{last_ping_at} = $now;
            _queue_frame( $client, 9, '' );
            _flush_client( $state, $client );
            next if !$state->{clients}{ $client->{fd} };
        }
        next if $beat <= 0 || time() - ( $client->{last_sent_at} // time() ) < $beat;
        _queue_envelope( $client, 'ws:liveness',
            { seq => ++$client->{liveness_seq} } );
        _flush_client( $state, $client );
    }
    return;
}

# _drop_client($cfg, $state, $client)
# Removes one client everywhere: from every producer it subscribed
# to (stamping the idle clock on any producer it leaves empty) and
# from the client table, and closes its socket. The entry is keyed
# by the fd recorded on the client record at accept time, never by
# a fresh fileno of the socket, so dropping a client whose socket
# is already closed still removes its real entry.
# Input: configuration, serving state, client record.
# Output: nothing.
sub _drop_client {
    my ( $cfg, $state, $client ) = @_;
    my $fd = $client->{fd};
    return if !defined $fd || !$state->{clients}{$fd};
    delete $state->{clients}{$fd};
    _leave_subscriptions( $state, $client );
    close $client->{sock};
    return;
}

# _leave_subscriptions($state, $client)
# Removes one client from every producer it subscribed to,
# stamping the idle clock on any producer it leaves empty, and
# clears its subscription set. The drop path and the liveness
# eviction share it: an evicted transport may stand draining,
# but its subscriptions are reclaimed the moment it is evicted
# (issue 549).
# Input: serving state and client record.
# Output: nothing.
sub _leave_subscriptions {
    my ( $state, $client ) = @_;
    my $fd = $client->{fd};
    for my $identity ( keys %{ $client->{subs} } ) {
        my $producer = $state->{producers}{$identity};
        if ( !$producer || !$producer->{subscribers}{$fd} ) {
            # Issue 342: the subscription may stand on a displaced
            # dying record under this identity; leave that record,
            # not the fresh one that took its slot.
            my $dying = _dying_holding( $state, $identity, $client );
            $producer = $dying if $dying;
        }
        next if !$producer;
        delete $producer->{subscribers}{$fd};
        if ( !keys %{ $producer->{subscribers} } ) {
            $producer->{last_empty_at} = time();
        }
    }
    $client->{subs} = {};
    return;
}

# ---------------------------------------------------------------------
# Subscriptions and producers. One producer per identity: a second
# subscriber joins the live producer's stream and no second producer
# starts. A collector producer tails the collector's combined log; a
# command producer runs the dotted command once through spawn() with
# its output redirected to a file the producer tails the same way.
# ---------------------------------------------------------------------

# _route_subscription($cfg, $state, $client, $raw, $collectors, $sessions, $dispatcher)
# Answers one subscription message: a named refusal frame for a
# malformed subscription, a failed security gate, an unknown
# collector or an unknown command; otherwise the client joins the
# identity's producer (created on first subscription). The security
# gate: it is entered for a command subscription on every bind and
# for every subscription under a 0.0.0.0 bind, and inside it a
# loopback peer is exempt for every kind (the exemption follows
# the peer, decided once at accept time), while a non-loopback
# peer must present the helper-login session; a non-command
# subscription on a loopback bind never enters the gate at all.
# Input: configuration, serving state, client record, the raw
#        subscription string, and the worker-side helpers.
# Output: nothing.
sub _route_subscription {
    my ( $cfg, $state, $client, $raw, $collectors, $sessions, $dispatcher ) = @_;
    # The send verb (item 85): a text frame "send " plus the
    # identity, a space and the payload delivers the payload to
    # that subscription's running command. It is recognised here,
    # beside the unsubscribe verb and before the subscription
    # grammar: the frame is input for a subscription the
    # connection already holds, not a new subscription, and the
    # held-only rule carries the helper-login gate with it (a
    # connection the gate refused holds nothing to send to).
    # _handle_send holds the whole contract.
    if ( defined $raw && $raw =~ /\Asend (.+)\z/s ) {
        _handle_send( $cfg, $state, $client, $1 );
        return;
    }
    # The unsubscribe verb (item 84, Ryan's ruling (b)): a text
    # frame "unsubscribe " plus the identity removes that identity
    # from this connection at once. It is recognised here, before
    # the subscription grammar (the verb is not a ws: frame) and
    # before the session gate (leaving creates nothing and must
    # stay possible on an expired session). An accepted verb is
    # silent; an identity this connection does not hold draws a
    # named refusal and the connection stays open.
    if ( defined $raw && $raw =~ /\Aunsubscribe (.+)\z/s ) {
        my $target   = $1;
        my $identity = $target;
        if ( !$client->{subs}{$identity} ) {
            # The verb names the identity in the subscription
            # grammar the client used, but a command's held
            # identity is the registry form (ws:cmd:<skill>:<name>,
            # not ws:cmd@<dotted>), so resolve the string the way
            # a subscription resolves before judging whether this
            # connection holds it. Without this, leaving a command
            # subscription was refused by name and no idle clock
            # ever started for it while the connection stayed open.
            my ($parsed) = _parse_subscription($target);
            $identity = $parsed->{identity} if $parsed;
            if ( !$client->{subs}{$identity}
                && $parsed
                && $parsed->{kind} eq 'cmd'
                && ( $parsed->{form} // '' ) eq 'colon' )
            {
                # Issue 317: the verb may name the id in an earlier
                # spelling (the arguments a replacement moved this
                # connection away from); the held subscription is
                # the id, so resolve to the id's current run this
                # connection holds.
                for my $held ( keys %{ $client->{subs} } ) {
                    my $held_producer = $state->{producers}{$held} or next;
                    next if ( $held_producer->{form} // '' ) ne 'colon';
                    next if $held_producer->{name} ne $parsed->{name};
                    next if $held_producer->{command} ne $parsed->{command};
                    $identity = $held;
                    last;
                }
            }
        }
        if ( $client->{subs}{$identity} ) {
            my $producer = $state->{producers}{$identity};
            if ( $producer && !$producer->{subscribers}{ $client->{fd} } ) {
                # Issue 342: the slot may have been taken by a
                # fresh record while this client's subscription
                # stands on the displaced dying record under the
                # same identity; the unsubscribe belongs to the
                # record that holds the client.
                my $dying = _dying_holding( $state, $identity, $client );
                $producer = $dying if $dying;
            }
            if ($producer) {
                delete $producer->{subscribers}{ $client->{fd} };
                if ( !keys %{ $producer->{subscribers} } ) {
                    $producer->{last_empty_at} = time();
                }
            }
            delete $client->{subs}{$identity};
        }
        else {
            _queue_subscription_refusal( $client, $target,
                "Subscription refused: this connection is not subscribed to '$target'" );
            _flush_client( $state, $client );
        }
        return;
    }
    my ( $parsed, $refusal ) = _parse_subscription($raw);
    if ( !$parsed ) {
        # Two failure shapes (item 87). A frame that does not open
        # with the ws: scheme is not a subscription attempt at all:
        # it draws the one bare connection-level protocol error. A
        # subscription-shaped frame that fails the grammar names
        # an identity, so its refusal travels in an envelope under
        # the identity it answers - the frame's own string, minus
        # any arguments part it carried.
        if ( $raw !~ /\Aws:/ ) {
            my ($token) = $raw =~ /\A([^ \t\n\f\r\x0B]*)/;
            # Bounded like every refusal (issue 549): the bare
            # token is client-named and echoed raw.
            $token = substr( $token, 0, 512 ) . '...'
              if defined $token && length($token) > 512;
            _queue_text( $client,
                "Protocol error: invalid frame - '"
                  . ( defined $token ? $token : '' )
                  . "' is not a supported operation" );
        }
        else {
            my $attempted = $raw;
            $attempted =~ s/\?.*\z//s;
            _queue_subscription_refusal( $client, $attempted, $refusal );
        }
        _flush_client( $state, $client );
        return;
    }
    # The built-in status command's identity is canonicalised in
    # _cmd_identity, so the parse here already carries it.
    if ( $cfg->{wide_open} || $parsed->{kind} eq 'cmd' || $parsed->{kind} eq 'attach' ) {
        # The loopback exemption (item 92, completed by item 109):
        # a subscription of any kind from a loopback peer needs no
        # helper-login session, on either bind - the exemption
        # follows the peer, not the kind, the decision taken once
        # at accept time and carried on the client record. Every
        # other gated case (a non-loopback peer of any kind under
        # a wide bind, and a non-loopback command peer on either
        # bind) goes through the session check exactly as before.
        my $exempt = $client->{peer_is_loopback};
        if ( !$exempt ) {
            my $session = $sessions->from_cookie(
                $client->{cookie},
                remote_addr => $client->{peer},
            );
            if ( !$session ) {
                _queue_subscription_refusal( $client, $raw,
                    'Subscription refused: the helper login is required before this subscription is accepted' );
                _flush_client( $state, $client );
                return;
            }
        }
    }
    my $identity = $parsed->{identity};
    if ( $parsed->{kind} eq 'attach' ) {
        # Issue 437: the attach joins the id's standing run
        # under the run's own identity - the common path below
        # registers this client on that producer, which is also
        # what revives the run inside its idle grace - and it
        # never creates or replaces a run. With nothing
        # standing it is refused by name: never run, swept
        # after its grace, or already terminating (the id
        # lookup excludes terminating records) all read the
        # same, and the built-in status run is @-keyed, so no
        # id addresses it.
        my $standing = $parsed->{command} eq 'd2.ws.status'
          ? undef
          : _id_run_for( $state, $parsed );
        if ( !$standing ) {
            _queue_subscription_refusal( $client, $raw,
                "Subscription refused: the attach for '$parsed->{name}' found no standing run" );
            _flush_client( $state, $client );
            return;
        }
        $identity = $standing->{identity};
    }
    my $producer = $state->{producers}{$identity};
    if ( $producer && $producer->{terminating_at} ) {
        # Issue 342: a subscribe landing in the record's
        # terminating window does not join the dying run. The
        # record is displaced - its teardown proceeds from the
        # displaced list exactly as it would have from the slot -
        # and the creation path below starts a fresh producer
        # under the identity for this client.
        _displace_terminating( $state, $producer );
        $producer = undef;
    }
    my $replaced;
    if ( !$producer
        && $parsed->{kind} eq 'cmd'
        && ( $parsed->{form} // '' ) eq 'colon'
        && $parsed->{command} ne 'd2.ws.status' )
    {
        # Issue 317: the name segment is the id, so a colon-form
        # subscription addresses the id's standing run, not only the
        # exact identity it spells. A run whose arguments match
        # joins under its own identity; a run whose arguments
        # differ is replaced once the new run exists (below), so a
        # failed creation leaves it standing.
        my $standing = _id_run_for( $state, $parsed );
        if ($standing) {
            if ( ( $standing->{args} // '' ) eq ( $parsed->{args} // '' ) ) {
                $producer = $standing;
                $identity = $standing->{identity};
            }
            else {
                $replaced = $standing;
            }
        }
    }
    if ( !$producer ) {
        if ( $parsed->{kind} eq 'collector' ) {
            my $job = eval { $collectors->read_job( _disk_name( $parsed->{name} ) ) };
            if ( !$job ) {
                _queue_subscription_refusal( $client, $raw, "Subscription refused: unknown collector '$parsed->{name}'" );
                _flush_client( $state, $client );
                return;
            }
            $producer = _new_collector_producer( $cfg, $parsed );
        }
        elsif ( $parsed->{kind} eq 'collectors' ) {
            $producer = _new_collectors_producer( $cfg, $parsed );
        }
        elsif ( $parsed->{kind} eq 'cmd' && $parsed->{command} eq 'd2.ws.status' ) {
            $producer = _new_status_producer( $cfg, $parsed );
        }
        else {
            my ( $created, $error ) = _new_command_producer( $cfg, $parsed, $dispatcher );
            if ( !$created ) {
                _queue_subscription_refusal( $client, $raw, $error );
                _flush_client( $state, $client );
                return;
            }
            $producer = $created;
        }
        $producer->{started_at} = time();
        $producer->{owner}      = _owner_label($client);
        $state->{producers}{$identity} = $producer;
        $state->{dirty} = 1;
        if ($replaced) {
            _replace_id_run( $state, $replaced, $producer );
            $replaced = undef;
        }
        # Publish the new producer at once, not only at the end of
        # the pass: a subscription whose routing does real work
        # (the all-collectors snapshot build) would otherwise keep
        # producer_count reading zero until the pass finished. The
        # end-of-pass publish still runs on the dirty flag, so this
        # earlier snapshot can only ever be overtaken, never lost.
        _publish_registry( $cfg, $state );
    }
    my $fd = $client->{fd};
    $producer->{subscribers}{$fd} = $client;
    $producer->{last_empty_at} = undef;
    $client->{subs}{$identity} = 1;
    delete $client->{ended_subs}{$identity};
    if ( $producer->{kind} eq 'collector' && $producer->{fresh} ) {
        $producer->{fresh} = 0;
        _queue_envelope( $client, _envelope_form($producer), $_, kind => 'output' )
          for @{ $producer->{recent} };
        _flush_client( $state, $client );
    }
    if ( $producer->{kind} eq 'collectors' ) {
        my $payload = _status_payload($state);
        if ($payload) {
            $producer->{last_rows} = _payload_rows($payload);
            _stamp_output( $producer, json_encode($payload) );
            _queue_envelope( $client, _envelope_form($producer), $payload, kind => 'output' );
            _flush_client( $state, $client );
        }
    }
    if ( $producer->{kind} eq 'cmd' && $producer->{internal_status} ) {
        my $values = _status_snapshot_values( $cfg, $state );
        _stamp_output( $producer,
            join( "\n", map { json_encode_with_options($_) } @$values ) );
        _queue_envelope( $client, _envelope_form($producer), $_, kind => 'output' )
          for @$values;
        _flush_client( $state, $client );
    }
    return;
}

# _new_collectors_producer($cfg, $parsed)
# Builds the all-collectors status producer: one shared producer
# for the ws:collectors identity, carrying the rows it last
# published so its tick can push only the rows that move.
# Input: configuration and the parsed subscription.
# Output: producer record.
sub _new_collectors_producer {
    my ( $cfg, $parsed ) = @_;
    return {
        kind          => 'collectors',
        name          => 'collectors',
        identity      => 'ws:collectors',
        subscribers   => {},
        last_empty_at => undef,
        last_rows     => {},
        last_check    => time(),
    };
}

# _new_status_producer($cfg, $parsed)
# Builds the built-in d2.ws.status producer (item 84 part 2): an
# internal producer behind the cmd grammar. The status data lives
# only in this worker's memory, so no external command could ever
# report it; the producer is special-cased here instead of being
# resolved through the skill dispatcher. Its kind stays cmd, so
# the every-bind session gate and the cmd idle rule apply
# unchanged, and it carries no pid of its own - the reaper deletes
# a pid-less cmd producer the moment its idle window closes.
# Input: configuration and the parsed subscription.
# Output: the producer record.
sub _new_status_producer {
    my ( $cfg, $parsed ) = @_;
    return {
        kind            => 'cmd',
        internal_status => 1,
        name            => 'd2.ws.status',
        command         => 'd2.ws.status',
        identity        => $parsed->{identity},
        subscribers     => {},
        last_empty_at   => undef,
        terminating_at  => undef,
        killed          => 0,
        pid             => undef,
        file            => undef,
        last_snapshot_at => 0,
    };
}

# _owner_label($client)
# The owner a status row names for a producer: the page that
# opened the creating connection, read from the handshake Referer
# the client record retained (its path is the page), or the
# connection endpoint label for a client that sent none.
# Input: client record.
# Output: owner string.
sub _owner_label {
    my ($client) = @_;
    my $referer = $client->{referer};
    if ( defined $referer && $referer ne '' ) {
        my $path = $referer;
        $path =~ s{\A[a-zA-Z][a-zA-Z0-9+.-]*://[^/]+}{};
        return $path ne '' ? $path : $referer;
    }
    return defined $client->{peer} && $client->{peer} ne ''
      ? $client->{peer}
      : 'direct connection';
}

# _tick_status($cfg, $state, $producer)
# One status producer pass: a fresh snapshot every 2 seconds.
# Each snapshot value (the summary, then one row per live
# identity) travels as its own enveloped frame (item 87); the
# producer's output stamp keeps the snapshot's joined text form,
# exactly as the pre-envelope wire carried it.
# Input: configuration, serving state, producer record.
# Output: nothing.
sub _tick_status {
    my ( $cfg, $state, $producer ) = @_;
    my $now = time();
    return if $now - $producer->{last_snapshot_at} < 2;
    $producer->{last_snapshot_at} = $now;
    my $values = _status_snapshot_values( $cfg, $state );
    _stamp_output( $producer, join( "\n", map { json_encode_with_options($_) } @$values ) );
    _broadcast( $state, $producer, $_ ) for @$values;
    return;
}

# _status_snapshot_values($cfg, $state)
# Assembles one status snapshot as its values: the server summary
# object (its uptime, the live subscription count, the total
# receivers, the companion's CPU and memory figures, and the web
# and companion pids, each named),
# then one row per live subscription identity, including the
# status identity's own row. Figures are measured, never invented;
# a figure the platform cannot give reads null.
# Input: configuration and serving state.
# Output: array reference of hash references.
sub _status_snapshot_values {
    my ( $cfg, $state ) = @_;
    my $now = time();
    my $total_receivers = 0;
    $total_receivers += scalar keys %{ $_->{subscribers} }
      for values %{ $state->{producers} };
    my ( $server_cpu, $server_mem ) = _process_figures( $state, $$ );
    # Issue 595: the summary names which process is which. The
    # server figures are measured on the companion, the process
    # serving the streams, and the web pid is the process that
    # spawned this generation - never one bare pid a reader must
    # guess at, and never the companion silently reported as the
    # web process.
    my $summary = {
        server_uptime_seconds => $now - ( $state->{started_at} || $now ),
        live_subscriptions    => scalar keys %{ $state->{producers} },
        total_receivers       => $total_receivers,
        server_cpu_percent    => $server_cpu,
        server_memory_percent => $server_mem,
        web_pid               => $cfg->{web_pid} + 0,
        companion_pid         => $$ + 0,
    };
    my @values = ($summary);
    for my $identity ( sort keys %{ $state->{producers} } ) {
        push @values, _status_row( $cfg, $state, $state->{producers}{$identity}, $now );
    }
    return \@values;
}

# _status_snapshot($cfg, $state)
# The snapshot in its joined text form, kept for the status
# producer's output stamp (see _tick_status).
# Input: configuration and serving state.
# Output: the snapshot as newline-joined JSON lines.
sub _status_snapshot {
    my ( $cfg, $state ) = @_;
    my $values = _status_snapshot_values( $cfg, $state );
    return join "\n", map { json_encode_with_options($_) } @$values;
}

# _status_row($cfg, $state, $producer, $now)
# One identity's status row, in the plan's field set. Internal
# producers (the collectors stream and the status stream itself)
# report the companion process's pid and figures - the process
# that runs them - as the
# documentation states; a collector row reads its loop pid from
# the collector's own records, the same read _collector_running
# makes.
# Input: configuration, serving state, producer record, now.
# Output: the row hash reference.
sub _status_row {
    my ( $cfg, $state, $producer, $now ) = @_;
    my ( $service, $activity, $pid, $producer_state );
    if ( $producer->{kind} eq 'collector' ) {
        $service  = $producer->{name};
        $activity = 'tail';
        $pid      = _collector_loop_pid( $cfg->{paths}, $producer->{name} );
        $producer_state = $producer->{ended} ? 'stopped' : ( $producer->{running} ? 'running' : 'stopped' );
    }
    elsif ( $producer->{kind} eq 'collectors' ) {
        $service        = 'collectors';
        $activity       = 'status';
        $pid            = $$;
        $producer_state = 'running';
    }
    elsif ( $producer->{internal_status} ) {
        $service        = $producer->{command};
        $activity       = $producer->{command};
        $pid            = $$;
        $producer_state = 'running';
    }
    else {
        $service  = $producer->{command};
        $activity = $producer->{command}
          . ( defined $producer->{args} && $producer->{args} ne '' ? " $producer->{args}" : '' );
        $pid = $producer->{pid};
        $producer_state = $producer->{terminating_at} ? 'terminating'
          : $producer->{pid} ? 'running' : 'ended';
    }
    my ( $cpu, $mem ) = defined $pid ? _process_figures( $producer, $pid ) : ( undef, undef );
    my $started = $producer->{started_at} || $now;
    return {
        identity       => $producer->{identity},
        owner          => $producer->{owner},
        service        => $service,
        activity       => $activity,
        subscribed     => $started,
        uptime_seconds => $now - $started,
        receivers      => scalar keys %{ $producer->{subscribers} },
        cpu_percent    => $cpu,
        memory_percent => $mem,
        last_output    => $producer->{last_output},
        last_output_at => $producer->{last_output_at},
        producer_state => $producer_state,
        producer_pid   => $pid,
    };
}

# _collector_loop_pid($paths, $name)
# The pid in one collector's loop.json state file, or undef when
# the file or the pid is not there - the pid half of the read
# _collector_running makes for its yes or no.
# Input: PathRegistry and collector name.
# Output: pid or undef.
sub _collector_loop_pid {
    my ( $paths, $name ) = @_;
    $name = _disk_name($name);
    my $state_file = File::Spec->catfile( $paths->collector_dir($name), 'loop.json' );
    return undef if !-f $state_file;
    open my $fh, '<:raw', $state_file or return undef;
    local $/;
    my $text = <$fh>;
    close $fh;
    return ( defined $text && $text =~ /"pid"\s*:\s*(\d+)/ ) ? $1 + 0 : undef;
}

# _process_figures($holder, $pid)
# Measured CPU and memory for one process, on the CollectorRunner
# precedent: /proc first, and undef where the platform cannot say
# (off Linux both figures read null). CPU percent is the process's
# utime plus stime advance over the wall time since the holder's
# last sample of this pid, as a percent of one core; the first
# sample of a pid reads 0. Memory percent is the resident set
# against the system total. The sample lives on the holder (a
# producer record, or the serving state for the server's own
# figures), keyed by pid so a recycled pid restarts its sample.
# Input: the sample holder hash reference and the pid.
# Output: (cpu percent or undef, memory percent or undef).
sub _process_figures {
    my ( $holder, $pid ) = @_;
    return ( undef, undef ) if !defined $pid || !-d '/proc';
    my $stat = _read_small_file("/proc/$pid/stat");
    return ( undef, undef ) if !defined $stat;
    my $rest = $stat;
    $rest =~ s/.*\)\s+//s or return ( undef, undef );
    my @fields = split /\s+/, $rest;
    # After the parenthesised name: field 3 is state, so utime
    # (field 14) sits at index 11 and stime (field 15) at 12.
    my $ticks = ( $fields[11] || 0 ) + ( $fields[12] || 0 );
    my $now = Time::HiRes::time();
    my $cpu = 0;
    my $sample = $holder->{_figure_sample};
    if ( $sample && $sample->{pid} == $pid && $now > $sample->{at} ) {
        my $clock_ticks = _clock_ticks_per_second();
        if ($clock_ticks) {
            $cpu = 100 * ( ( $ticks - $sample->{ticks} ) / $clock_ticks ) / ( $now - $sample->{at} );
            $cpu = 0 if $cpu < 0;
            $cpu = int( $cpu * 10 + 0.5 ) / 10;
        }
    }
    $holder->{_figure_sample} = { pid => $pid, ticks => $ticks, at => $now };
    my $mem;
    my $status  = _read_small_file("/proc/$pid/status");
    my $meminfo = _read_small_file('/proc/meminfo');
    my ($rss)   = defined $status  ? $status =~ /^VmRSS:\s*(\d+)\s*kB/m       : ();
    my ($total) = defined $meminfo ? $meminfo =~ /^MemTotal:\s*(\d+)\s*kB/m : ();
    if ( defined $rss && defined $total && $total ) {
        $mem = int( 1000 * $rss / $total + 0.5 ) / 10;
    }
    return ( $cpu, $mem );
}

# _clock_ticks_per_second()
# The kernel clock ticks per second for /proc stat accounting:
# POSIX sysconf where it answers, the near-universal 100 where
# it does not.
# Input: nothing.
# Output: ticks per second.
sub _clock_ticks_per_second {
    my $ticks = eval {
        require POSIX;
        POSIX::sysconf( POSIX::_SC_CLK_TCK() );
    };
    return $ticks && $ticks > 0 ? $ticks : 100;
}

# _read_small_file($path)
# Reads one small procfs-style file whole, or undef.
# Input: file path.
# Output: content string or undef.
sub _read_small_file {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return undef;
    local $/;
    my $content = <$fh>;
    close $fh;
    return $content;
}

# _status_payload($state)
# Builds the all-collectors status payload through the very
# builder the /system/status endpoint answers with - Web::App's
# _page_status_payload, called on the worker's minimal host
# carrying the same Config and the same IndicatorStore (through
# Prompt) the builder reads - so the stream and the endpoint can
# never drift apart.
# Input: serving state.
# Output: the payload hash reference, or undef when it cannot be
#         built this pass. A builder failure is never silent: it
#         warns, naming the error, and the caller sends nothing.
sub _status_payload {
    my ($state) = @_;
    my $host = $state->{status_host} or return undef;
    my $unchanged = 0;
    my $payload = eval { $host->_page_status_payload( \$unchanged, 0 ) };
    if ($@) {
        my $error = $@;
        chomp $error;
        warn "websocket status payload failed: $error";
        return undef;
    }
    return $payload && ref($payload) eq 'HASH' ? $payload : undef;
}

# _payload_rows($payload)
# Maps a status payload to its rows by collector name, each row in
# the canonical JSON the house encoder produces - the exact bytes
# a push frame carries for that row, and the form the tick diffs.
# Input: payload hash reference.
# Output: hash reference of name to row JSON.
sub _payload_rows {
    my ($payload) = @_;
    my %rows;
    for my $name ( keys %{ $payload->{hash} || {} } ) {
        $rows{$name} = json_encode( $payload->{hash}{$name} );
    }
    return \%rows;
}

# _new_collector_producer($cfg, $parsed)
# Builds a collector producer over the collector's combined log,
# primed with the recent-lines block a first subscriber is sent.
# Input: configuration and the parsed subscription.
# Output: producer record.
sub _new_collector_producer {
    my ( $cfg, $parsed ) = @_;
    my $file = File::Spec->catfile(
        $cfg->{paths}->collector_dir( _disk_name( $parsed->{name} ) ),
        'combined',
    );
    my $producer = {
        kind          => 'collector',
        name          => $parsed->{name},
        identity      => $parsed->{identity},
        file          => $file,
        log_file      => File::Spec->catfile(
            $cfg->{paths}->collector_dir( _disk_name( $parsed->{name} ) ),
            'log',
        ),
        subscribers   => {},
        last_empty_at => undef,
        running       => undef,
        ended         => 0,
        fresh         => 1,
        recent        => [],
        last_content  => undef,
        last_stat     => undef,
        state_checked_at => 0,
    };
    $producer->{recent} = _recent_block($producer);
    return $producer;
}

# _command_env_overlay($cfg, $dispatcher, $skill, $spec)
# Builds the environment overlay a command subscription hands to
# its command, the same merged skill environment the normal
# dispatcher builds for the same command: the dispatcher's skill
# environment base (the DEVELOPER_DASHBOARD_SKILL_* values and the
# child PERL5LIB) with EnvLoader's runtime layers loaded over it in
# their established order (home first, then skill root layers, then
# skill CLI layers, then deeper runtime layers, so a later layer
# wins for the same name). The load runs against a localised copy
# of the server environment, with the EnvAudit inventory and @INC
# localised alongside it (the same isolation EnvLoader's own
# into-hash loads use), so the server process's own environment is
# never mutated; the result is only the keys the base and the
# layers add or change, which is exactly the overlay spawn's env
# option applies to the child. No environment value is placed in
# the subscription identity or the status stream.
# Input: configuration, the dispatcher, the skill name, and the
# dispatcher's command spec for the command.
# Output: overlay hash reference, or undef when the environment
# could not be loaded (the caller then does not spawn at all; the
# underlying error is deliberately not propagated, because it can
# carry values from the failing environment file).
sub _command_env_overlay {
    my ( $cfg, $dispatcher, $skill, $spec ) = @_;
    my @env_layers = @{ $spec->{env_skill_layers} || $spec->{skill_layers} || [] };
    my $overlay = eval {
        my %base = $dispatcher->skill_env(
            skill_name   => $skill,
            skill_path   => $spec->{skill_path},
            skill_layers => \@env_layers,
            command      => $spec->{command_name},
        );
        my %before = %ENV;
        my %merged;
        {
            local %ENV = ( %ENV, %base );
            local $ENV{DEVELOPER_DASHBOARD_ENV_AUDIT};
            local %Developer::Dashboard::EnvAudit::AUDIT;
            local @INC = @INC;
            Developer::Dashboard::EnvLoader->load_skill_runtime_layers(
                paths        => $cfg->{paths},
                skill_layers => \@env_layers,
            );
            %merged = %ENV;
        }
        my %out;
        for my $key ( sort keys %merged ) {
            # The audit switch is server-side bookkeeping, not a
            # skill environment value, and the localised copy above
            # leaves it undefined in the merged hash; spawn env
            # values must be defined scalars, so an undefined merged
            # value never enters the overlay.
            next if $key eq 'DEVELOPER_DASHBOARD_ENV_AUDIT';
            next if !defined $merged{$key};
            next
              if exists $before{$key}
              && defined $before{$key}
              && $before{$key} eq $merged{$key};
            $out{$key} = $merged{$key};
        }
        \%out;
    };
    return $overlay;
}

# _capture_root_token($pid)
# The producer leader's start token, read at the spawn while
# the pid is known to name the child just started (issue
# 479): the row must name this process as the parent, so a
# number already reissued in the spawn window binds no
# token. The token is what every later census and leader
# signal judges the root by; where it cannot be captured -
# Windows, whose producers terminate over the spawn registry
# and the Job Object, or an unreadable row - the record
# carries none and the root stands only on the kernel's own
# unreaped-child answer (see _own_child_standing).
# Input: spawned pid.
# Output: start token, or undef.
sub _capture_root_token {
    my ($pid) = @_;
    my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
    return undef if !$row || ( $row->{ppid} // 0 ) != $$;
    return $row->{start_token};
}

# _new_command_producer($cfg, $parsed, $dispatcher)
# Resolves the dotted command through the skill dispatcher and
# starts it once through spawn(), its merged output redirected to a
# fresh file the producer tails. The command is spawned with the
# merged skill environment overlay the normal dispatcher would
# give it (see _command_env_overlay), scoped to the child through
# spawn's env option; when that environment cannot be loaded the
# command is not spawned at all and the subscription is refused
# with a terminal line naming the failure in general words.
# Input: configuration, the parsed subscription, and the dispatcher.
# Output: (producer record, undef) or (undef, refusal string).
sub _new_command_producer {
    my ( $cfg, $parsed, $dispatcher ) = @_;
    my ( $skill, $command ) = split /\./, $parsed->{command}, 2;
    # Issue 549: the dispatcher joins these names to roots
    # read from the process as bytes - a UTF-8 home above
    # all - and a decoded name joined to a byte root makes
    # perl upgrade the root's bytes as Latin-1, mojibaking
    # the very path that stands on disk. The names cross
    # to disk bytes here, before any join, as collector
    # names already do; the identity and refusal words
    # keep the decoded command.
    $skill   = _disk_name($skill)   if defined $skill;
    $command = _disk_name($command) if defined $command;
    my $spec = $command ? $dispatcher->command_spec( $skill, $command ) : undef;
    my $path = $spec ? $spec->{cmd_path} : undef;
    return ( undef, "Subscription refused: unknown command '$parsed->{command}'" )
      if !$path;
    my $env_overlay = _command_env_overlay( $cfg, $dispatcher, $skill, $spec );
    return ( undef, "Subscription refused: the skill environment could not be loaded for command '$parsed->{command}'" )
      if !$env_overlay;
    # Issue 549: the frame was decoded once, and decoding
    # must not re-tokenise it. Only the ASCII separators the
    # byte road always split on may split, so a nonbreaking
    # space stays inside its argument. The tokens are matched
    # rather than split out on purpose: perl's split on a
    # whitespace-only pattern takes its special whitespace
    # road and splits a decoded string on Unicode whitespace
    # whatever the pattern names, /a and an explicit ASCII
    # class included - measured on this perl. The two frame
    # tokens above are matched the same way for the same
    # reason.
    my @args = defined $parsed->{args} ? $parsed->{args} =~ /([^ \t\n\f\r\x0B]+)/g : ();
    my $tmp  = File::Temp->new( UNLINK => 0, SUFFIX => '.wslog' );
    my $file = $tmp->filename;
    close $tmp;
    # The spawned pid must BE the command's pid - the pid the stream
    # names and the idle rule terminates - so the command runs inside
    # one wrapper process, never behind a second exec'd parent. The
    # wrapper merges the command's stderr into its stdout, so the
    # stream carries both. A perl command (the skill CLI shape: a
    # perl shebang) is run in-process with autoflush on, because a
    # perl child writing to a file or pipe block-buffers its output
    # and nothing would stream until it exited; running it in the
    # wrapper with $| set makes its lines land as it prints them,
    # and its $$ is the wrapper's pid. Any other command is exec'd,
    # keeping the same pid.
    my $wrapper = _subreaper_prefix()
      . ( _is_perl_script($path)
      ? 'open(STDERR, q{>&}, STDOUT) or exit 127; $| = 1;'
      . ' my $script = shift @ARGV; $0 = $script; my $ok = do $script;'
      . ' if ($@) { print STDERR $@; exit 255; }'
      . ' if (!defined $ok && $!) { print STDERR $!; exit 255; }'
      . ' exit 0;'
      : 'open(STDERR, q{>&}, STDOUT) or exit 127; exec { $ARGV[0] } @ARGV' );
    # The send verb's input channel (item 85): on POSIX the
    # command's stdin is a per-producer FIFO. The serving side
    # opens a keeper handle on it read-write BEFORE the spawn -
    # the child's own read open then never waits for a writer,
    # and the command never sees an end of input when the last
    # real writer closes between sends. The write end is opened
    # per drain, nonblocking, in _drain_input. Any failure in
    # the FIFO setup falls back to the null device, the pre-item
    # shape, and sends then drain nowhere. On Windows the
    # channel is the native spawn's stdin pipe (issue 272 part
    # 1): the spawn creates the pipe, the serving side holds
    # its write end against the child's pid, and _drain_input
    # writes through it under the same contract.
    my ( $fifo, $keeper );
    if ( !$cfg->{windows} ) {
        my $candidate = "$file.fifo";
        if ( POSIX::mkfifo( $candidate, 0600 )
            && sysopen( $keeper, $candidate, O_RDWR ) )
        {
            $fifo = $candidate;
        }
        else {
            unlink $candidate;
            $keeper = undef;
        }
    }
    # Issue 549: every string the native spawn reads crosses
    # the spawn boundary as bytes - the redirect paths and the
    # environment overlay here, the argv below - so a decoded
    # skill path or environment value is encoded once and a
    # byte string from disk or the process is left as it stands.
    my %spawn_options = (
        stdout        => _spawn_bytes($file),
        stderr        => File::Spec->devnull(),
        process_group => 1,
        env           => {
            map { _spawn_bytes($_) => _spawn_bytes( $env_overlay->{$_} ) }
              keys %{$env_overlay}
        },
    );
    if ( $cfg->{windows} ) {
        $spawn_options{stdin_pipe} = 1;
        # The Job Object option (issue 313 D2): on Windows the
        # native spawn runs the command inside a job created
        # for it, so termination reaches its whole tree.
        $spawn_options{job_object} = 1;
    }
    else {
        $spawn_options{stdin} = defined $fifo ? _spawn_bytes($fifo) : File::Spec->devnull();
    }
    my $pid = eval {
        spawn( [ map { _spawn_bytes($_) } ( $^X, '-e', $wrapper, $path, @args ) ],
            \%spawn_options );
    };
    if ( !$pid ) {
        close $keeper if $keeper;
        unlink $fifo  if $fifo;
        return ( undef, "Subscription refused: command '$parsed->{command}' could not be started" );
    }
    return (
        {
            kind          => 'cmd',
            form          => $parsed->{form},
            name          => $parsed->{name},
            command       => $parsed->{command},
            args          => $parsed->{args},
            identity      => $parsed->{identity},
            pid           => $pid,
            root_token    => _capture_root_token($pid),
            census        => {},
            file          => $file,
            offset        => 0,
            partial       => '',
            subscribers   => {},
            last_empty_at => undef,
            terminating_at => undef,
            killed        => 0,
            exit_seen_at  => undef,
            output_moved_at => undef,
            escape_warned => 0,
            read_failed   => 0,
            content_observed => 0,
            in_fifo       => $fifo,
            in_keeper     => $keeper,
            in_pipe_pid   => $cfg->{windows} ? $pid : undef,
            in_fh         => undef,
            in_queue      => '',
        },
        undef
    );
}

# _is_perl_script($path)
# Whether a resolved command file is a perl script, read from its
# shebang line.
# Input: file path.
# Output: true when the shebang names perl.
sub _is_perl_script {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return 0;
    my $line = <$fh>;
    close $fh;
    return ( defined $line && $line =~ /^#!.*\bperl\b/ ) ? 1 : 0;
}

my $_SUBREAPER_PREFIX;

# _subreaper_prefix()
# The command wrapper's first step on Linux (issue 313 D2):
# the spawned process sets the child-subreaper flag on itself,
# so it is the subreaper for its own subtree and a descendant
# orphaned mid-run is adopted by the command instead of
# escaping to init, where neither the walk nor the census
# could see it in time. The flag can only be set by the
# process that is to hold it, and the native spawn offers no
# pre-exec hook, so the call is made here, in the one piece of
# code that runs in the spawned process before the command:
# a syscall() whose two numbers the native layer vouches for
# (GoRoutine's subreaper_syscall: the prctl number for the
# build architecture and the set-child-subreaper constant).
# The flag is preserved across the exec shape's exec. Off
# Linux the prefix is empty and the wrapper is unchanged.
# Input: none.
# Output: the wrapper prefix text, possibly empty.
sub _subreaper_prefix {
    if ( !defined $_SUBREAPER_PREFIX ) {
        $_SUBREAPER_PREFIX = '';
        my ( $number, $constant ) =
          Developer::Dashboard::GoRoutine::subreaper_syscall();
        if ( defined $number && defined $constant ) {
            $_SUBREAPER_PREFIX = "syscall($number, $constant, 1); ";
        }
    }
    return $_SUBREAPER_PREFIX;
}

# _recent_block($producer)
# The recent-lines block for a collector producer: the stdout lines
# of the collector log's most recent entries (the runs already
# completed when the subscription arrives), with the combined
# file's current content appended when it is a newer run the log
# has not recorded yet, capped at the last RECENT_LINES lines. The
# combined content is remembered as the last delivered content, so
# the follow poll only delivers a run whose output actually
# differs. The log carries the recent block because the combined
# file holds only the single latest run, and that run can be
# replaced between a subscriber arriving and the block being read;
# the log's last entries are settled history.
# Input: producer record.
# Output: array reference of lines (no trailing newlines).
sub _recent_block {
    my ($producer) = @_;

    # The already-settled compare is on the raw bytes, never
    # the decoded lines (issue 549): two runs differing only
    # in invalid bytes decode to the same U+FFFD line, and
    # comparing decoded suppressed the newer run. Decoding
    # happens once, on the lines actually delivered.
    my @lines = _log_recent_lines_raw($producer);
    my ( $content, $signature ) = _read_collector_content($producer);
    if ( defined $content ) {
        $producer->{last_content} = $content;
        $producer->{last_stat}    = $signature;
        my @current = _content_lines_raw($content);
        if (@current) {
            my $already = @lines >= @current
              && join( "\n", @lines[ -@current .. -1 ] ) eq join( "\n", @current );
            push @lines, @current if !$already;
        }
    }
    splice( @lines, 0, @lines - RECENT_LINES ) if @lines > RECENT_LINES;
    return [ map { _decode_file_text($_) } @lines ];
}

# _log_recent_lines_raw($producer)
# Extracts the stdout lines of the collector log's most recent
# entries: the log is append-only, one formatted entry per run
# (Collector's append_log_entry), so its tail is the collector's
# settled output history. Entries are walked from the newest
# backwards until RECENT_LINES lines are gathered.
# Input: producer record.
# Output: list of lines (no trailing newlines), oldest first.
sub _log_recent_lines_raw {
    my ($producer) = @_;
    my $file = $producer->{log_file};
    return if !defined $file || !-f $file;
    open my $fh, '<:raw', $file or return;
    my $size = -s $fh;
    my $start = $size > 262_144 ? $size - 262_144 : 0;
    seek $fh, $start, 0;
    local $/;
    my $bytes = <$fh>;
    close $fh;
    return if !defined $bytes || $bytes eq '';
    my @raw = split /\n/, $bytes, -1;
    shift @raw if $start > 0 && @raw;    # the first may be a partial line
    my @entries;
    my $current;
    for my $line (@raw) {
        if ( $line =~ /^=== collector / ) {
            $current = [];
            push @entries, $current;
            next;
        }
        next if !$current;
        push @{$current}, $line;
    }
    my @blocks;
    for my $entry ( reverse @entries ) {
        my @stdout;
        my $in_stdout = 0;
        for my $line ( @{$entry} ) {
            if ( $line eq '[stdout]' ) { $in_stdout = 1; next; }
            if ( $line eq '[stderr]' || $line eq '[error]' ) { $in_stdout = 0; next; }
            push @stdout, $line if $in_stdout;
        }
        pop @stdout while @stdout && $stdout[-1] eq '';
        for (@stdout) { s/\r\z// }
        unshift @blocks, \@stdout if @stdout;
        my $total = 0;
        $total += @{$_} for @blocks;
        last if $total >= RECENT_LINES;
    }
    my @lines = map { @{$_} } @blocks;
    splice( @lines, 0, @lines - RECENT_LINES ) if @lines > RECENT_LINES;
    return @lines;
}

# _read_collector_content($producer)
# Reads a collector producer's combined file whole (it holds one
# run's output, atomically replaced per run) with its stat signature.
# Input: producer record.
# Output: (content, "dev:inode:size:mtime" signature), or an empty
#         list when the file is absent or unreadable.
sub _read_collector_content {
    my ($producer) = @_;
    my $file = $producer->{file};
    return if !-f $file;
    my @stat = stat $file;
    return if !@stat;
    open my $fh, '<:raw', $file or return;
    local $/;
    my $content = <$fh>;
    close $fh;
    return if !defined $content;
    return ( $content, join( ':', @stat[ 0, 1, 7, 9 ] ) );
}

# _content_lines($content)
# Splits file content into lines without their terminators; a
# trailing partial segment (no newline yet) is held back by the
# append poll, but a replaced run's output is complete by
# construction, so only the empty segment after a final newline is
# dropped here.
# Input: content string.
# Output: list of lines.
sub _content_lines {
    my ($content) = @_;
    return map { _decode_file_text($_) } _content_lines_raw($content);
}

# _content_lines_raw($content)
# The same split on the raw bytes, for a compare that must tell
# runs differing only in invalid bytes apart (issue 549).
# Input: content byte string.
# Output: list of byte lines (no trailing newlines).
sub _content_lines_raw {
    my ($content) = @_;
    return if !defined $content || $content eq '';
    my @lines = split /\n/, $content, -1;
    pop @lines if @lines && $lines[-1] eq '';
    for (@lines) { s/\r\z// }
    return @lines;
}

# _poll_collector($producer)
# The collector follow poll: the combined file is atomically
# replaced on every run, so a run is new when the file's stat
# signature moved and its content differs from the last delivered
# content. A new run's lines are the whole new content's lines.
# Input: producer record.
# Output: list of lines (no trailing newlines).
sub _poll_collector {
    my ($producer) = @_;
    my $file = $producer->{file};
    return if !-f $file;
    my @stat = stat $file;
    return if !@stat;
    my $signature = join( ':', @stat[ 0, 1, 7, 9 ] );
    return if defined $producer->{last_stat} && $signature eq $producer->{last_stat};
    my ( $content, $fresh_signature ) = _read_collector_content($producer);
    return if !defined $content;
    $producer->{last_stat} = $fresh_signature;
    return if defined $producer->{last_content} && $content eq $producer->{last_content};
    $producer->{last_content} = $content;
    return _content_lines($content);
}

# _poll_tail($producer)
# Reads every complete line appended to the producer's file since
# the last poll. A file that shrank (rotated or recreated) restarts
# from its beginning. The trailing segment without a newline stays
# in the producer's partial field until a later segment completes
# it; the completion path delivers a held partial as the final
# line (see _tick_command). A file that can no longer be read is
# not silent: once content has been observed from it, the loss is
# noted on the record (see _note_output_read_failure).
# Input: producer record.
# Output: list of lines (no trailing newlines).
sub _poll_tail {
    my ($producer) = @_;
    my $file = $producer->{file};
    if ( !-f $file ) {
        _note_output_read_failure($producer);
        return;
    }
    my $size = -s $file;
    if ( $size < $producer->{offset} ) {
        $producer->{offset}  = 0;
        $producer->{partial} = '';
    }
    return if $size == $producer->{offset};
    open my $fh, '<:raw', $file or do {
        _note_output_read_failure($producer);
        return;
    };
    seek $fh, $producer->{offset}, 0;
    local $/;
    my $bytes = <$fh>;
    close $fh;
    return if !defined $bytes || $bytes eq '';
    $producer->{offset} += length $bytes;
    $producer->{content_observed} = 1;
    my $data = $producer->{partial} . $bytes;
    my @lines = split /\n/, $data, -1;
    # The held partial stays bytes: a character split across
    # polls is decoded only once its line stands whole.
    $producer->{partial} = pop @lines;
    for (@lines) { s/\r\z// }
    return map { _decode_file_text($_) } @lines;
}

# _note_output_read_failure($producer)
# The producer's output file can no longer be read. That is a
# failure only once content has been observed from it: the witness
# is the record's content_observed flag, set when the poll offset
# first advances and never cleared - a shrink reset zeroes the
# offset, but it must not erase the fact that reading had begun,
# or a file that vanishes after a shrink would pass as one that
# never held anything. A file gone before any content existed -
# including the start window before the first write lands - is
# not known to have lost anything and stays silent. The first
# detection warns once, naming the producer by its subscription
# form, and the record carries the fact so the completion closes
# the stream with the loss named instead of the clean end (see
# _tick_command). The record still completes; nothing wedges.
# Input: producer record.
# Output: nothing.
sub _note_output_read_failure {
    my ($producer) = @_;
    return if $producer->{read_failed};
    return if !$producer->{content_observed};
    $producer->{read_failed} = 1;
    warn "websocket producer " . _subscription_form($producer)
      . ": its output can no longer be read\n";
    return;
}

# _broadcast($state, $producer, $payload, $own_output, $kind)
# Sends one payload to every subscriber of a producer, flushing
# each, inside the item 87 envelope naming the producer's
# subscription form. The payload keeps its nature (a text line
# stays a string, a JSON snapshot stays a value). The output stamp
# is taken from the payload's own text form BEFORE the wrap, so
# the status rows keep carrying the raw line. A subscriber whose
# out-buffer has overflowed is dropped. The envelope kind (issue
# 389) defaults to "output"; the frame that ends a stream is
# broadcast with kind "closing", so a client settles a run on
# that field and never on the closing text.
# Input: serving state, producer record, payload value, the
#        own-output stamp flag, and the optional envelope kind.
# Output: nothing.
sub _broadcast {
    my ( $state, $producer, $payload, $own_output, $kind ) = @_;
    _stamp_output( $producer, ref $payload ? json_encode($payload) : $payload )
      if $own_output;
    my $wire = _envelope( _envelope_form($producer), $payload,
        kind => ( $kind // 'output' ) );
    for my $client ( values %{ $producer->{subscribers} } ) {
        _queue_text( $client, $wire );
        _flush_client( $state, $client );
    }
    return;
}

# _stamp_output($producer, $line)
# Records the producer's own most recent output line for the
# status rows (item 84): the line truncated to 200 characters,
# with the time it was produced. Server-generated end and control
# frames never call this - they are not the producer's output
# (Ryan's ruling on the item 84 preparation).
# Input: producer record and the output line.
# Output: nothing.
sub _stamp_output {
    my ( $producer, $line ) = @_;
    return if !defined $line;
    $producer->{last_output}    = length($line) > 200 ? substr( $line, 0, 200 ) : $line;
    $producer->{last_output_at} = time();
    return;
}

# _tick_producers($cfg, $state, $collectors)
# One producer pass: collector producers deliver new log lines and
# follow their collector's run state (a stop ends the stream with a
# named end frame, a start reattaches the tail on the same
# subscription); command producers deliver new output lines and end
# when their command exits.
# Input: configuration, serving state, and the Collector store.
# Output: nothing.
sub _tick_producers {
    my ( $cfg, $state, $collectors ) = @_;
    _refresh_census($state);
    for my $producer ( _all_producers($state) ) {
        if ( $producer->{kind} eq 'collector' ) {
            _tick_collector( $cfg, $state, $producer );
        }
        elsif ( $producer->{kind} eq 'collectors' ) {
            _tick_collectors( $cfg, $state, $producer );
        }
        else {
            _tick_command( $cfg, $state, $producer );
        }
    }
    return;
}

# _tick_collectors($cfg, $state, $producer)
# One all-collectors producer pass, once a second: the payload is
# rebuilt through the endpoint's builder and diffed against the
# rows last published. A collector whose row moved is pushed as
# the row itself, at the moment the lifecycle writes that moved
# it are seen; a collector whose row did not move is never
# pushed. When the collector set itself changes, a fresh full
# snapshot goes out instead, so a listener's picture is never
# left holding a row the payload no longer carries.
# Input: configuration, serving state, producer record.
# Output: nothing.
sub _tick_collectors {
    my ( $cfg, $state, $producer ) = @_;
    my $now = time();
    return if $now == $producer->{last_check};
    $producer->{last_check} = $now;
    my $payload = _status_payload($state) or return;
    my $rows = _payload_rows($payload);
    my @names_now  = sort keys %{$rows};
    my @names_last = sort keys %{ $producer->{last_rows} };
    if ( "@names_now" ne "@names_last" ) {
        $producer->{last_rows} = $rows;
        _broadcast( $state, $producer, $payload, 1 );
        return;
    }
    for my $name (@names_now) {
        next if $rows->{$name} eq $producer->{last_rows}{$name};
        $producer->{last_rows}{$name} = $rows->{$name};
        _broadcast( $state, $producer, $payload->{hash}{$name}, 1 );
    }
    return;
}

# _tick_collector($cfg, $state, $producer)
# One collector producer pass: run-state following, then new lines.
# Input: configuration, serving state, producer record.
# Output: nothing.
sub _tick_collector {
    my ( $cfg, $state, $producer ) = @_;
    my $now = time();
    if ( $now != $producer->{state_checked_at} ) {
        $producer->{state_checked_at} = $now;
        my $running = _collector_running( $cfg->{paths}, $producer->{name} );
        if ( defined $producer->{running} && $running != $producer->{running} ) {
            if ( !$running && !$producer->{ended} ) {
                $producer->{ended} = 1;
                _broadcast( $state, $producer,
                    "Collector '$producer->{name}' stopped - stream ended",
                    undef, 'closing' );
            }
            elsif ( $running && $producer->{ended} ) {
                $producer->{ended} = 0;
                # Reattach: forget the delivered content so the next
                # poll delivers the restarted collector's current
                # output once, then follows its runs again.
                $producer->{last_content} = undef;
                $producer->{last_stat}    = undef;
            }
        }
        $producer->{running} = $running;
    }
    return if $producer->{ended};
    my @lines = _poll_collector($producer);
    _broadcast( $state, $producer, $_, 1 ) for @lines;
    return;
}

# _collect_ended_producer($producer)
# Collects an ended command producer's child without ever
# blocking the serving slice, and clears the recorded pid
# when it collects. No call reachable from here may wait:
# the blocking wait can stall the slice for seconds wherever
# exit-confirmation and waitability diverge - the Windows
# shape issue 291 pins - and while the slice stalls it
# cannot fan out the surviving subscriptions' ticks. The
# collection is therefore built only from calls that cannot
# wait. On Windows: the native exited check (a zero-timeout
# wait on a fresh handle) confirms the exit, and the child
# is closed out by releasing the spawn registry's kept
# handle - dropping it lets the terminated child's process
# object go away, which is the whole of a Windows
# collection once the exit status is not needed. reap_child
# is deliberately not used here: its collection step is the
# native wait itself, so it can block in the slice wherever
# the native exited check and the native wait diverge,
# which is the failure this helper exists to remove. On
# POSIX: a WNOHANG waitpid collects a zombie, and an exited
# child there is always waitable, so the diverged case does
# not arise from the platform itself. The exit status is
# not read on either arm: neither caller used the wait's
# return.
# Output: 1 when the child was collected by this call, -1
# when there is nothing left to collect - the collection
# already landed elsewhere, the issue 266 wedge, where the
# recorded pid stands reaped and process_exited still reads
# true through its no-longer-ours fallback - and 0 when the
# collection is still pending, the exit confirmed but the
# child not yet in a state the non-blocking calls can close
# out. The distinction is the callers': the tick completes
# its finalise on any answer, while the idle reaper frees
# its record on a landed or a moot collection and stands
# only on a pending one.
sub _collect_ended_producer {
    my ($producer) = @_;
    my $pid = $producer->{pid} or return 0;
    if ( is_windows() ) {
        # A pid the registry no longer holds has nothing left
        # to collect: its entry is released only by a
        # collection or a release, so the collection already
        # landed elsewhere.
        return -1 if !Developer::Dashboard::GoRoutine::is_spawn_child($pid);
        return 0 if !Developer::Dashboard::GoRoutine::process_exited($pid);
        Developer::Dashboard::GoRoutine::release_child($pid);
        $producer->{pid} = undef;
        return 1;
    }
    # The waitpid reads the child's status into $?, which is
    # the caller's own exit-status word: localise it so the
    # collection never decides the serving process's $?.
    local $?;
    my $waited = waitpid( $pid, POSIX::WNOHANG() );
    if ( $waited == $pid ) {
        $producer->{pid} = undef;
        return 1;
    }
    return -1 if $waited == -1 && $!{ECHILD};
    return 0;
}

# _tick_command($cfg, $state, $producer)
# One command producer pass: new output lines, then the exit check.
# A command's exit is confirmed over its output, not just its
# process (issue 266): when the recorded pid has exited, the
# producer stands in a confirming state while its final output
# drains. Output that still arrives after that point means work
# has escaped supervision - it re-parented out of the recorded
# pid and its process group - so no stream-ended frame is sent,
# the surviving output keeps streaming to any attached receiver,
# a warning naming the producer and the shutdown failure goes to
# the serving loop's stderr once, and the record is freed as
# completed only when the output has been quiet for the idle
# window. A producer whose output stays quiet completes after a
# short confirmation window: drained once more, its subscribers
# told the stream ended and detached, and the identity freed.
# Input: configuration, serving state, producer record.
# Output: nothing.
my $EXIT_CONFIRM_SECONDS = 2;
sub _tick_command {
    my ( $cfg, $state, $producer ) = @_;
    if ( $producer->{internal_status} ) {
        _tick_status( $cfg, $state, $producer );
        return;
    }
    my $offset_before = $producer->{offset};
    my @lines = _poll_tail($producer);
    _broadcast( $state, $producer, $_, 1 ) for @lines;
    $producer->{output_moved_at} = Time::HiRes::time()
      if $producer->{offset} != $offset_before;
    _drain_input($producer) if length $producer->{in_queue};
    return if !$producer->{pid} && !$producer->{escape_warned};
    return if $producer->{terminating_at} && !$producer->{escape_warned};
    return if $producer->{pid} && !process_exited( $producer->{pid} );
    my $now = Time::HiRes::time();
    if ( !defined $producer->{exit_seen_at} ) {
        # First sight of the exit: drain what is already written
        # and stand in the confirming state. The growth baseline
        # is taken after this drain, so the command's own final
        # output never reads as surviving work.
        $producer->{exit_seen_at} = $now;
        my @rest = _poll_tail($producer);
        _broadcast( $state, $producer, $_, 1 ) for @rest;
        $producer->{output_moved_at} = $now;
        return;
    }
    if ( !$producer->{escape_warned}
        && defined $producer->{output_moved_at}
        && $producer->{output_moved_at} > $producer->{exit_seen_at} )
    {
        $producer->{escape_warned} = 1;
        warn "websocket producer $producer->{identity}: the recorded process has exited but output is still arriving, so the command's work has escaped supervision and its shutdown cannot be confirmed";
    }
    my $complete = $producer->{escape_warned}
      ? $now - ( $producer->{output_moved_at} // $now ) >= $cfg->{idle_seconds}
      : $now - $producer->{exit_seen_at} >= $EXIT_CONFIRM_SECONDS;
    return if !$complete;
    my @rest = _poll_tail($producer);
    _broadcast( $state, $producer, $_, 1 ) for @rest;
    # A held partial segment is the producer's final line: the
    # command has ended, so no later segment can complete it,
    # and discarding it would lose the tail of the output.
    if ( length( $producer->{partial} // '' ) ) {
        my $tail = $producer->{partial};
        $tail =~ s/\r\z//;
        _broadcast( $state, $producer, _decode_file_text($tail), 1 );
        $producer->{partial} = '';
    }
    _broadcast( $state, $producer,
        $producer->{read_failed}
          ? "Command '$producer->{command}' finished - output could not be read, stream ended"
          : "Command '$producer->{command}' finished - stream ended",
        undef, 'closing' );
    # The collection is attempted without blocking (issue
    # 291): whether it lands now or is left outstanding, the
    # finalise completes - the record goes either way, so an
    # ending subscription can never stall the slice behind a
    # wait the platform is not ready to answer.
    _collect_ended_producer($producer);
    $producer->{pid} = undef;
    _detach_all( $state, $producer );
    _close_producer_files($producer);
    _forget_producer( $state, $producer );
    $state->{dirty} = 1;
    return;
}

# _collector_running($paths, $name)
# Whether a collector's loop is currently running, read from the
# loop's own records: its loop.json state file inside the collector
# directory, or its pidfile in the collectors root, with the named
# pid alive.
# Input: PathRegistry and collector name.
# Output: true when the loop is running.
sub _collector_running {
    my ( $paths, $name ) = @_;
    $name = _disk_name($name);
    my $state_file = File::Spec->catfile( $paths->collector_dir($name), 'loop.json' );
    if ( -f $state_file ) {
        if ( open my $fh, '<:raw', $state_file ) {
            local $/;
            my $text = <$fh>;
            close $fh;
            if ( defined $text && $text =~ /"pid"\s*:\s*(\d+)/ ) {
                return kill( 0, $1 ) ? 1 : 0;
            }
        }
        return 0;
    }
    my $pid_file = File::Spec->catfile( $paths->collectors_root, "$name.pid" );
    if ( -f $pid_file ) {
        if ( open my $fh, '<', $pid_file ) {
            my $pid = <$fh>;
            close $fh;
            if ( defined $pid && $pid =~ /(\d+)/ ) {
                return kill( 0, $1 ) ? 1 : 0;
            }
        }
        return 0;
    }
    return 0;
}

# _reap_handshakes($cfg, $state)
# The handshake bound: a connection that has not completed its
# handshake within handshake_seconds of being accepted is closed,
# so a client that connects and stalls (or sends nothing) cannot
# hold a slot for the life of the routine. Completed handshakes
# leave the phase and are never reaped here.
# Input: configuration and serving state.
# Output: nothing.
sub _reap_handshakes {
    my ( $cfg, $state ) = @_;
    my $bound = $cfg->{handshake_seconds};
    return if !defined $bound;
    my $now = time();
    # Collect first, drop after: _drop_client deletes from the
    # clients hash, and deleting while iterating its values can
    # silently skip entries, which would let a stalled connection
    # escape this reap pass.
    my @stalled;
    for my $client ( values %{ $state->{clients} } ) {
        next if $client->{phase} ne 'handshake';
        next if $now - $client->{accepted_at} < $bound;
        push @stalled, $client;
    }
    _drop_client( $cfg, $state, $_ ) for @stalled;
    return;
}

# _reap_idle($cfg, $state)
# The idle rule: an identity with no listener for longer than the
# idle window is terminated and freed. A collector producer simply
# stops (the collector itself is never touched); a command producer
# has its running command terminated (TERM first, KILL after a
# second's grace) and is freed once the process is gone.
# Input: configuration and serving state.
# Output: nothing.
sub _reap_idle {
    my ( $cfg, $state ) = @_;
    my $now = time();
    # The sweep covers the displaced list beside the slots
    # (issue 342): a displaced record's completion step and free
    # are owed by this same branch, on the same bounds.
    for my $producer ( _all_producers($state) ) {
        if ( $producer->{kind} eq 'cmd' && $producer->{terminating_at} ) {
            # An escaped producer (issue 266) is freed by its tick
            # under the quiet-output rule, never by this branch:
            # its recorded pid is already gone, and the record
            # stands until the surviving output stops.
            next if $producer->{escape_warned};
            if ( !$producer->{killed}
                && $now - $producer->{terminating_at} >= 1 )
            {
                # The escalation's completion step (issue 313 D2,
                # split on Q's adjudication): the stored set is
                # KILLed here, on a later sweep than the TERM
                # step, so no sweep ever holds the serving loop
                # for the interval.
                _termination_completion_step($producer);
                $producer->{killed} = 1;
            }

            # Issue 479: freed only where the completion has
            # run and its whole settled set is gone, judged by
            # token. A descendant standing through its KILL
            # keeps the record - for the next sweep, and for
            # the shutdown teardown and stop() behind it -
            # never forgotten beside its dead leader.
            # No stored set at all is no set owed: a record
            # whose TERM step never settled one (its pid
            # already reaped elsewhere) frees on its leader.
            my $set_gone = ( $producer->{killed}
                  || !$producer->{termination_targets} )
              && !_termination_standing( [],
                [ $producer->{termination_targets} || {} ] );
            if ( $producer->{pid} && process_exited( $producer->{pid} ) ) {
                # The same non-blocking collection as the tick's
                # finalise (issue 291): the record is freed once
                # the collection lands - or once it is moot, the
                # pid already reaped elsewhere (issue 266) - and
                # stands for the next sweep only while a
                # collection is genuinely pending. A record whose
                # completion step has not run stands for it: its
                # stored set is still owed its KILL.
                if ( _collect_ended_producer($producer) != 0 && $set_gone )
                {
                    _close_producer_files($producer);
                    _forget_producer( $state, $producer );
                    $state->{dirty} = 1;
                }
            }
            elsif ( !$producer->{pid} && $set_gone ) {
                # Collected by an earlier step, the completion
                # has run and its set is gone: nothing stands
                # to keep the record.
                _close_producer_files($producer);
                _forget_producer( $state, $producer );
                $state->{dirty} = 1;
            }
            next;
        }
        next if keys %{ $producer->{subscribers} };
        next if !defined $producer->{last_empty_at};
        next if $now - $producer->{last_empty_at} < $cfg->{idle_seconds};
        if ( $producer->{kind} eq 'collector' ) {
            _close_producer_files($producer);
            _forget_producer( $state, $producer );
            $state->{dirty} = 1;
        }
        elsif ( $producer->{kind} eq 'collectors' ) {
            _forget_producer( $state, $producer );
            $state->{dirty} = 1;
        }
        else {
            # The escalation's TERM step only (issue 313 D2,
            # split on Q's adjudication): the set is settled and
            # stored and the TERM lands here; the completion
            # step runs from the terminating branch once the
            # interval has passed, so this sweep returns at
            # once. The record is freed here only when the TERM
            # step already collected the pid and no set stands
            # stored for the completion. Over an absent process
            # table the termination warns once, as the shutdown
            # path's does (see _warn_table_absent).
            my ( $table, $rows, $absent ) = _table_snapshot();
            _warn_table_absent() if $absent;
            _termination_term_step( $table, $rows, $producer );
            $producer->{terminating_at} = $now;
            if ( !$producer->{pid} && !$producer->{escape_warned}
                && !$producer->{termination_targets} )
            {
                _close_producer_files($producer);
                _forget_producer( $state, $producer );
                $state->{dirty} = 1;
            }
        }
    }
    return;
}

# The signal numbers the native validate-and-signal step
# takes: TERM and KILL are 15 and 9 on every platform this
# product runs.
my %SIGNAL_NUMBER = ( TERM => 15, KILL => 9 );

# _own_child_standing($pid)
# Issue 479: whether the kernel still holds one pid as this
# process's own unreaped child, standing. process_exited
# proves no such thing - its waitid answers ECHILD for a
# child another waiter or a SIGCHLD disposition already
# reaped, and the fallback probe then reads whoever holds
# the reissued number as a live child - so no signal and no
# census root in this file stands on it. A WNOHANG waitpid
# answering zero is the proof: the child stands, it is
# still ours, and its number cannot have been reissued. A
# waitpid that collects the child, or knows no such child,
# ends the proof in the same moment. The window that stays
# is named, not hidden: a child that exits and is reaped
# elsewhere between this answer and the send can still see
# its number reissued inside that gap, which is why a
# captured root token, validated at the send itself, is
# preferred wherever the record carries one. On Windows
# the spawn registry entry is the standing answer, with its
# own named limit: the native spawn closes its handle and
# the registry reopens the bare pid, so a number reissued
# inside that window, or an open that failed and left the
# entry unpinned, pins nobody - closing that is a native
# change, not this file's to make.
# Input: pid integer.
# Output: boolean.
sub _own_child_standing {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 1 || $pid == $$;
    return Developer::Dashboard::GoRoutine::is_spawn_child($pid) ? 1 : 0
      if is_windows();
    local $?;
    return waitpid( $pid, POSIX::WNOHANG() ) == 0 ? 1 : 0;
}

# _token_not_before($token, $bound)
# Whether one start token stands at or after another, like
# for like within one table: raw start ticks on Linux,
# seconds and microseconds on macOS. A real descendant
# never starts before its parent, so a chain hop that does
# is a reissued number the non-atomic table read caught
# mid-change, and it proves nobody. Compared in parts,
# never as a float, so the microsecond field judges
# exactly; a token that cannot be read proves nothing.
# Input: two start tokens.
# Output: boolean.
sub _token_not_before {
    my ( $token, $bound ) = @_;
    return 0 if !defined $token || $token !~ /\A\d+(?:\.\d+)?\z/;
    return 0 if !defined $bound || $bound !~ /\A\d+(?:\.\d+)?\z/;
    my ( $t_sec, $t_frac ) = split /\./, $token;
    my ( $b_sec, $b_frac ) = split /\./, $bound;
    return length($t_sec) > length($b_sec) ? 1 : 0
      if length($t_sec) != length($b_sec);
    return $t_sec gt $b_sec ? 1 : 0 if $t_sec ne $b_sec;
    $t_frac = substr( ( $t_frac // '' ) . '000000', 0, 6 );
    $b_frac = substr( ( $b_frac // '' ) . '000000', 0, 6 );
    return $t_frac ge $b_frac ? 1 : 0;
}

# _proven_root_row($producer, $table)
# Issue 479: the census root, proven in one table snapshot
# before any walk roots at it. The walk used to root at the
# recorded pid unchecked, so a leader reaped elsewhere and
# its number reissued made a stranger's whole tree the
# census, each entry then killed token-exact - exactness
# about the wrong family. Now the row must stand live and
# be this producer's own: its token exact against the one
# captured at the spawn, or, where no token was captured,
# this process named as its parent and the kernel still
# holding it as an unreaped child, which binds the token
# for every later judgement. A zombie roots no walk - its
# children reparented at its exit - and an absent row
# proves nobody.
# Input: producer record and a table snapshot hash.
# Output: the root row, or undef where the root is unproven.
sub _proven_root_row {
    my ( $producer, $table ) = @_;
    my $pid = $producer->{pid} or return undef;
    my $row = $table->{$pid} or return undef;
    return undef if !defined $row->[1] || ( $row->[2] // '' ) eq 'Z';
    if ( defined $producer->{root_token} ) {
        return $row->[1] eq $producer->{root_token} ? $row : undef;
    }
    return undef if ( $row->[0] // 0 ) != $$ || !_own_child_standing($pid);
    $producer->{root_token} = $row->[1];
    return $row;
}

# _proven_descendants($producer, $table, $rows)
# One snapshot's descendants of a proven root, each judged
# on its own chain: the native walk finds the candidates,
# and a candidate stands only where the ppid chain in this
# same snapshot ends at the root with every hop started
# not before its parent. Membership of the leader's
# process group proves nobody here (issue 479): an unreaped
# leader pins the group number, not its membership, and a
# process that joined the group is no descendant for
# standing in it. The named cost: a descendant orphaned
# out of every chain before any census saw it - its
# intermediate dead, the leader no subreaper for it - is
# beyond this set, where the bare group signal once took
# it and any joiner with it. A census recorded while the
# chain still read keeps such a descendant by its token
# (see _refresh_census); one nobody ever bound is left.
# Input: producer record, a table snapshot and its rows.
# Output: hashref of pid to start token, or undef where the
#         root itself is unproven in this snapshot.
sub _proven_descendants {
    my ( $producer, $table, $rows ) = @_;
    return undef if !$rows || !_proven_root_row( $producer, $table );
    my $root = $producer->{pid};
    my %proven;
    for my $pid (
        @{ Developer::Dashboard::GoRoutine::descendants_of( $rows, $root ) } )
    {
        my %seen;
        my $current = $pid;
        my $chain   = 1;
        while ( $current != $root ) {
            my $row = $table->{$current};
            if ( !$row || $seen{$current}++ ) { $chain = 0; last; }
            my $parent = $table->{ $row->[0] };
            if ( !$parent || !_token_not_before( $row->[1], $parent->[1] ) ) {
                $chain = 0;
                last;
            }
            $current = $row->[0];
        }
        $proven{$pid} = $table->{$pid}[1] if $chain;
    }
    return \%proven;
}

# _signal_producer($producer, $signal)
# Signals a command producer's leader by its exact pid,
# only where its identity is proven at the send (issue
# 479). No signal in this file is a process-group signal
# any more: the negative pid took every member of the
# group unchecked - a joiner, a descendant nobody bound,
# and, once the leader stood reaped and its number
# reissued, a stranger's group entire - while
# process_exited reading false proved none of it ours. The
# family is still the unit at every step (item 84), reached
# as the proven leader here plus the censused descendants
# beside it (see _signal_targets), one exact pid each. A
# record carrying the spawn token is judged by the native
# validate-and-signal step, so a reissued number is refused
# at the send; a tokenless record stands only on the
# kernel's unreaped-child answer in the same moment. On
# Windows the registry entry gates the native terminate,
# whose Job Object carries the tree by birth descent - the
# members are never individually checked, and the registry
# handle race named at _own_child_standing stands.
# Input: producer record and signal name.
# Output: true where the signal was sent, false where
#         nobody was signalled.
sub _signal_producer {
    my ( $producer, $signal ) = @_;
    my $pid = $producer->{pid} or return 0;
    if ( !is_windows() && defined $producer->{root_token} ) {
        my $result = Developer::Dashboard::GoRoutine::validate_and_signal(
            $pid, $producer->{root_token}, $SIGNAL_NUMBER{$signal} );
        return $result && $result->{signalled} ? 1 : 0;
    }
    return 0 if !_own_child_standing($pid);
    terminate_process( $pid, $signal );
    return 1;
}

# _forget_unproven_leader($producer)
# A leader whose identity could not be proven at its signal
# is named and dropped from the record, never signalled on
# trust and never left standing in the record to be judged
# again by a later sweep (issue 479): our child is gone or
# unprovable, the number may be a stranger's, and the
# record's censused descendants are still owed their own
# token-exact steps beside it.
# Input: producer record.
# Output: nothing.
sub _forget_unproven_leader {
    my ($producer) = @_;
    warn "websocket producer "
      . ( $producer->{identity} // $producer->{pid} )
      . ": the recorded leader pid $producer->{pid} could not be proven "
      . "this producer's own child, so it was left alone";
    $producer->{pid} = undef;
    return;
}

# _terminate_command($producer)
# Sends TERM to a command producer's proven leader, if it
# is still there. Its descendants ride the escalation's
# censused set beside this call, never a group signal.
# Input: producer record.
# Output: nothing.
sub _terminate_command {
    my ($producer) = @_;
    return if !$producer->{pid};
    if ( process_exited( $producer->{pid} ) ) {
        # Collecting the pid never frees the record: the record's
        # owner decides when it goes (the tick, under the
        # quiet-output rule for an escaped producer). The
        # collection itself is the non-blocking one (issue 291),
        # and it is not a lesser collection for that: on the
        # shutdown path this call is the last chance to collect
        # the pid, and the non-blocking collection lands wherever
        # the platform lets it land without waiting - a zombie is
        # collected by the WNOHANG wait, and a terminated Windows
        # child is closed out by releasing its kept handle - so
        # no exited pid is left standing for want of a wait this
        # path may not perform.
        _collect_ended_producer($producer);
        $producer->{pid} = undef;
        return;
    }
    _forget_unproven_leader($producer)
      if !_signal_producer( $producer, 'TERM' );
    return;
}

# _table_snapshot()
# One read of the process table through the native primitive
# (issue 325 Stage 2): the table read, its parse and the walk
# live in the native layer now, one parser per platform, and
# this layer reaches the primitive by its fully-qualified name
# at the point of use. The snapshot carries the rows as the
# primitive returned them (for the native walk), the same rows
# keyed by pid as [parent pid, start token, state] (for this
# layer's root proof, merge and standing checks), and whether
# the table was
# absent - the platform has a table and it could not be read,
# as distinct from Windows, whose table is empty by design
# because its producers terminate over their Job Objects.
# Input: none.
# Output: (hashref pid => [parent pid, start token, state],
# the rows
# arrayref, absent flag).
sub _table_snapshot {
    my $snapshot = Developer::Dashboard::GoRoutine::process_table();
    my %table;
    for my $row ( @{ $snapshot->{rows} || [] } ) {
        $table{ $row->{pid} } =
          [ $row->{ppid}, $row->{start_token}, $row->{state} ];
    }
    return ( \%table, $snapshot->{rows} || [], $snapshot->{table_absent} ? 1 : 0 );
}

# _warn_table_absent()
# The ruled warning surface for a termination over an absent
# process table (issue 325 Stage 2, restated by issue 479):
# the proven leader still takes its signal, and any census
# recorded earlier still rides by its tokens, but no fresh
# descendant census can be taken and no group signal is sent
# in its place - a bare group number proves no member ours -
# so a descendant nobody bound while the table stood is
# beyond this termination, and that degradation is said out
# loud, once per termination, instead of passing in silence.
# The census refresh never warns: an absent table there only
# means the census stands as recorded until the next refresh.
# Input: none.
# Output: nothing.
sub _warn_table_absent {
    warn "websocket termination: the process table is absent, "
      . "so the descendant census is unavailable, no group signal "
      . "is sent in its place, and this termination covers the "
      . "proven leader and any recorded census only";
    return;
}

# _refresh_census($state)
# The descendant census (issue 313 D2): while a command
# producer runs, the process table is scanned once a second -
# one shared scan for every producer, and only while a
# command producer is live - and each live producer's census
# is refreshed from the walk. An entry is pid plus start
# token, held on the producer record. A recorded entry
# survives a refresh while the table still holds the same
# process under the pid, even when the walk can no longer
# reach it: its intermediate may have exited, orphaning it
# out of the tree, which is exactly the escape the census
# exists to keep hold of. The Linux subreaper adoption keeps
# most orphans inside the walk besides; the census is the
# net for the rest. The table read and the walk are the
# native primitives (issue 325 Stage 2); the merge rule
# stays here, as policy.
# Input: serving state.
# Output: nothing.
sub _refresh_census {
    my ($state) = @_;
    my @live = grep { $_->{kind} eq 'cmd' && $_->{pid} }
      values %{ $state->{producers} };
    return if !@live;
    my $now = time();
    return if $state->{census_at} && $now - $state->{census_at} < 1;
    $state->{census_at} = $now;
    my ( $table, $rows ) = _table_snapshot();
    return if !%{$table};
    for my $producer (@live) {

        # The root is proven in this snapshot before the walk
        # (issue 479, see _proven_descendants): an unproven
        # root - reaped elsewhere, its number reissued, a
        # zombie - refreshes nothing, and the census recorded
        # while the root still stood proven is kept as it
        # stands rather than overwritten by a stranger's tree.
        my $fresh = _proven_descendants( $producer, $table, $rows );
        next if !defined $fresh;
        my %census = %{$fresh};
        for my $pid ( keys %{ $producer->{census} || {} } ) {
            next if exists $census{$pid};
            my $row = $table->{$pid} or next;
            $census{$pid} = $row->[1]
              if defined $row->[1] && defined $producer->{census}{$pid}
              && $row->[1] eq $producer->{census}{$pid};
        }
        $producer->{census} = \%census;
    }
    return;
}

# _termination_targets($producer, $table, $rows)
# The set a termination signals beside the proven leader:
# the union of the producer's recorded census - bound while
# its root stood proven, each entry still judged by its own
# token at the send - and a fresh walk of the table taken at
# termination time under a root proven in that same snapshot
# (issue 479), before any signal lands, because the leader's
# TERM can kill the intermediate links a later walk would
# have to follow. An unproven root adds nothing fresh: the
# recorded set alone stands. Entries are pid => start token,
# validated again at each signal.
# Input: producer record, a table snapshot and its rows.
# Output: hashref of the targets.
sub _termination_targets {
    my ( $producer, $table, $rows ) = @_;
    my %targets = (
        %{ $producer->{census} || {} },

        # A set an earlier TERM step already settled stands in
        # the union too: the shutdown teardown re-runs the
        # escalation over records whose leader is collected,
        # and settling from the census alone would drop exactly
        # the targets that step bound.
        %{ $producer->{termination_targets} || {} },
    );
    my $fresh = _proven_descendants( $producer, $table, $rows );
    $targets{$_} = $fresh->{$_} for keys %{ $fresh || {} };
    return \%targets;
}

# _signal_targets($targets, $signal)
# Signals a termination target set, one pid at a time,
# through the native validate-and-signal step (issue 325
# Stage 2): every entry is revalidated against its start
# token immediately before its signal - the process now
# holding the pid must be the very process the census
# captured - and an entry that fails validation is never
# signalled, because its pid has been recycled to an
# unrelated process. On Linux the signal travels through
# a pidfd opened after the comparison where the kernel
# offers one, which pins whoever holds the pid at open:
# narrower than compare-then-kill, never atomic - a pid
# recycled between the comparison and the open still
# receives it (issue 479).
# Input: target set and signal name.
# Output: nothing.
sub _signal_targets {
    my ( $targets, $signal ) = @_;
    my $number = $SIGNAL_NUMBER{$signal} or return;
    for my $pid ( sort { $a <=> $b } keys %{$targets} ) {
        Developer::Dashboard::GoRoutine::validate_and_signal(
            $pid, $targets->{$pid}, $number );
    }
    return;
}

# _termination_standing($producers, $target_sets)
# Whether anything a termination covers still stands: a
# producer pid that has not exited, or a census target still
# alive. A zombie counts as gone - it has exited and only
# its collection is outstanding, which is its own parent's
# business, not the wait's. The target check reads one table
# snapshot for the whole call: a target the table no longer
# holds, or holds as a zombie, does not stand.
# Input: producer records and their target sets.
# Output: true when something stands.
sub _termination_standing {
    my ( $producers, $target_sets ) = @_;
    for my $producer ( @{$producers} ) {
        return 1 if $producer->{pid} && !process_exited( $producer->{pid} );
    }
    my %targets;
    for my $set ( @{$target_sets} ) {
        $targets{$_} = $set->{$_} for keys %{$set};
    }
    return 0 if !%targets;
    my ( $table, undef, $absent ) = _table_snapshot();

    # Issue 619: an absent table holds no target because it
    # holds nobody, never because the targets are gone. A
    # recorded set no table can judge stands unjudged, so
    # no record is freed and no teardown reads clean over
    # it; a termination with no recorded set keeps the
    # ruled absent-table degradation.
    return 1 if $absent;
    for my $pid ( keys %targets ) {
        my $row = $table->{$pid} or next;

        # The number alone stands for nobody (issue 479): a
        # target whose pid was reissued in the interval is
        # gone, however live its new holder reads.
        return 1
          if defined $targets{$pid}
          && defined $row->[1]
          && $row->[1] eq $targets{$pid}
          && ( $row->[2] // '' ) ne 'Z';
    }
    return 0;
}

# _termination_term_step($table, $rows, @producers)
# The escalation's TERM step: each producer's signalled set is
# settled from the shared table scan and stored on its record,
# then the proven leader's TERM and the census TERM land, exact
# pids only. Settling every set before the first signal
# matters: the leader's TERM can kill the intermediate links a
# later walk would follow.
# Input: a process table, its rows and producer records.
# Output: the settled target sets, in producer order.
sub _termination_term_step {
    my ( $table, $rows, @producers ) = @_;
    my @targets = map { _termination_targets( $_, $table, $rows ) } @producers;
    $producers[$_]{termination_targets} = $targets[$_] for 0 .. $#producers;
    _terminate_command($_) for @producers;
    _signal_targets( $targets[$_], 'TERM' ) for 0 .. $#producers;
    return @targets;
}

# _termination_completion_step($producer, $targets)
# The escalation's completion step, run once the interval has
# passed: a producer pid that exited is collected where it
# stands, one that stands proven is KILLed by its exact pid,
# and the settled set is KILLed entry by entry, every entry
# revalidated against its start token immediately before its
# signal (see _signal_targets). A leader still standing is
# censused once more before its KILL, under the same root
# proof, so a descendant born inside the interval under a
# stubborn leader is bound while its chain still reads - the
# bare group KILL once took it unchecked, joiners with it. A
# descendant born and orphaned inside the interval, its chain
# already gone, stays the named limit. The stored set stands
# on the record (issue 479): clearing it here was how the
# reaper freed a record whose descendants stood through
# their KILL, and the shutdown then had nobody left to
# judge. The reaper's killed flag is what runs this step
# once per termination.
# Input: a producer record and its settled target set (default:
# the set stored on the record by the TERM step).
# Output: nothing.
sub _termination_completion_step {
    my ( $producer, $targets ) = @_;
    $targets = $producer->{termination_targets} if !defined $targets;
    $targets = {} if !defined $targets;
    my $table_lost = 0;
    if ( $producer->{pid} ) {
        if ( process_exited( $producer->{pid} ) ) {
            _collect_ended_producer($producer);
            $producer->{pid} = undef;
        }
        else {
            my ( $table, $rows, $absent ) = _table_snapshot();
            $table_lost = $absent ? 1 : 0;
            my $fresh = _proven_descendants( $producer, $table, $rows );
            $targets->{$_} = $fresh->{$_} for keys %{ $fresh || {} };
            _forget_unproven_leader($producer)
              if !_signal_producer( $producer, 'KILL' );
        }
    }
    _signal_targets( $targets, 'KILL' );
    $producer->{termination_targets} = $targets;
    return $table_lost;
}

# _terminate_with_escalation(@producers)
# Terminates command producers with the reaper's escalation as
# one blocking sequence: the TERM step (see
# _termination_term_step), a one-second interval while the pids
# and the settled sets leave, then the completion step (see
# _termination_completion_step). The shutdown teardown runs it
# whole over every command producer at once - a teardown may
# wait. The idle reaper never runs it whole: a sweep may not
# wait, so the reaper calls the two steps itself, the TERM step
# at the expiry sweep and the completion step from its
# terminating branch once the interval has passed (Q's
# adjudication on PR 323). The interval here is polled in
# slices so a family that dies by its TERM ends the wait at
# once and a clean shutdown is never delayed by it.
# No group signal stands in the set at all (issue 479): each
# producer's proven leader and its descendant census (see
# _refresh_census) are signalled by exact pid at both steps,
# every census entry revalidated against its start token
# immediately before its signal (see _signal_targets), so a
# descendant that left the process group and one that stayed
# in it are reached the same proven way, and a joiner is
# reached by neither. On Windows the census is empty by
# design: the producer's Job Object carries the whole tree
# by birth descent instead, and the native terminate reaches
# the job's membership, whose members are never individually
# checked. Over an absent process table the termination warns
# once (see _warn_table_absent) and the proven leader's signal
# still lands.
# Input: producer records.
# Output: the failures, empty only where everyone this
#         termination covers is proven gone (issue 479): a
#         family standing through its KILL. Callers that
#         clean a record away
#         must judge this; the shutdown teardown reports it
#         to stop().
sub _terminate_with_escalation {
    my (@producers) = @_;
    return () if !@producers;
    # The signalled set is settled before the first signal:
    # one shared table scan serves every producer in the call.
    my ( $table, $rows, $absent ) = _table_snapshot();
    _warn_table_absent() if $absent;
    my @targets = _termination_term_step( $table, $rows, @producers );
    my $waited = 0;
    while ( $waited < 1 ) {
        last if !_termination_standing( \@producers, \@targets );
        select( undef, undef, undef, 0.05 );
        $waited += 0.05;
    }
    my $table_lost = 0;
    $table_lost =
      _termination_completion_step( $producers[$_], $targets[$_] )
      || $table_lost
      for 0 .. $#producers;

    # Issue 479: the KILL is looked for, bounded, as the TERM
    # interval is. Sending it was the end of this road, so a
    # leader or recorded descendant standing through it - a
    # signal the kernel delivered to nobody, a process wedged
    # past KILL - was success by silence. A token mismatch at
    # a send is not a survivor: that number's holder is not
    # the recorded process, and the standing check judges
    # every target by its token, never its number.
    $waited = 0;
    while ( $waited < 2 ) {
        last if !_termination_standing( \@producers, \@targets );
        select( undef, undef, undef, 0.05 );
        $waited += 0.05;
    }
    # An absent table from the first read stays the ruled
    # degradation (issue 325, warned once above). Issue 619:
    # a table this escalation read and then lost - at the
    # completion census, or by the final judgement - judged
    # no descendant born inside the interval, so it is a
    # failure stop() carries, never a clean teardown over a
    # family never rejudged whole.
    my ( undef, undef, $final_absent ) = _table_snapshot();
    $table_lost = 1 if !$absent && $final_absent;
    my @failures;
    push @failures,
      'the process table was lost mid-termination, so the producers'
      . ' families were not judged whole'
      if $table_lost && !$absent;
    if ( _termination_standing( \@producers, \@targets ) ) {
        push @failures,
          'producers or their recorded descendants still standing '
          . 'after TERM and KILL: '
          . join( ', ',
            map { $_->{identity} // $_->{pid} // 'unnamed producer' }
              @producers );
    }
    return @failures;
}

# _detach_all($state, $producer)
# Detaches every subscriber of a producer (used when a command
# producer ends under its subscribers): their subscriptions to this
# identity are forgotten; their connections stay open.
# Input: serving state and producer record.
# Output: nothing.
sub _detach_all {
    my ( $state, $producer ) = @_;
    for my $client ( values %{ $producer->{subscribers} } ) {
        # Issue 342: a client who also stands on a fresh record
        # that took this identity's slot holds a live subscription
        # under the same identity; this record's ending must not
        # forget or tombstone that subscription.
        my $standing = $state->{producers}{ $producer->{identity} };
        next
          if $standing
          && $standing != $producer
          && $standing->{subscribers}{ $client->{fd} };
        delete $client->{subs}{ $producer->{identity} };
        # The send verb's tombstone (item 85): the identity is
        # remembered as ended on this connection, so a later send
        # to it draws the ended refusal rather than not-held. It
        # lives and dies with the client record, so a reconnect
        # collapses the two refusals again, as documented.
        $client->{ended_subs}{ $producer->{identity} } = 1;
    }
    $producer->{subscribers} = {};
    return;
}

# _close_producer_files($producer)
# Removes a command producer's output file and its input channel
# (the write and keeper handles and the FIFO itself, item 85).
# Collector producers own no files (the log is the collector's).
# Input: producer record.
# Output: nothing.
sub _close_producer_files {
    my ($producer) = @_;
    if ( $producer->{kind} eq 'cmd' && $producer->{file} ) {
        unlink $producer->{file};
        $producer->{file} = undef;
    }
    if ( $producer->{in_fh} ) {
        close $producer->{in_fh};
        $producer->{in_fh} = undef;
    }
    if ( $producer->{in_keeper} ) {
        close $producer->{in_keeper};
        $producer->{in_keeper} = undef;
    }
    if ( $producer->{in_fifo} ) {
        unlink $producer->{in_fifo};
        $producer->{in_fifo} = undef;
    }
    if ( $producer->{in_pipe_pid} ) {
        close_stdin( $producer->{in_pipe_pid} );
        $producer->{in_pipe_pid} = undef;
    }
    $producer->{in_queue} = '';
    return;
}

# _publish_registry($cfg, $state)
# Publishes the current producer identity set to the parent over
# the control channel, latest-wins: the snapshot owed is one slot,
# replaced whole by every newer state, so a parent that stopped
# reading can neither block fan-out nor lose the latest registry
# to a full pipe (issue 332, across the process boundary). A frame
# already in flight finishes whole first; verdicts stand ahead of
# the slot and never coalesce into it. Identities travel base64,
# byte for byte.
# Input: configuration and serving state.
# Output: true value; the latest state stands owed or sent.
sub _publish_registry {
    my ( $cfg, $state ) = @_;
    # Identities are character strings here (issue 549); _bytes_b64
    # encodes a flagged key as UTF-8 once and leaves bytes as they
    # stand, and the parent decodes once - never encoded twice.
    $cfg->{control}{registry} = _control_frame_bytes(
        {   type       => 'registry',
            generation => $cfg->{generation} + 0,
            token      => $cfg->{token},
            identities =>
              [ map { _bytes_b64($_) } sort keys %{ $state->{producers} } ],
        }
    );
    _companion_flush($cfg);
    return 1;
}

1;

__END__

=head1 NAME

Developer::Dashboard::WebSocket - the dashboard's WebSocket server (item 80)

=head1 SYNOPSIS

  my $server = Developer::Dashboard::WebSocket->new(
      paths        => $paths,
      idle_seconds => 30,
  );
  $server->start;
  my $port  = $server->port;
  my $total = $server->producer_count;
  my $one   = $server->producer_count('ws:collector:demo');
  $server->stop;

=head1 DESCRIPTION

One server object on its own listener. C<new> requires the paths registry and dies
without it, and takes optional C<idle_seconds>, C<handshake_seconds>,
C<setup_seconds> and C<liveness_seconds>, each a non-negative number; nothing listens until C<start>.
C<start> spawns the companion process that serves the streams - the same
perl, so realtime does not need interpreter threads - and either returns with
the companion serving on the listener it bound itself, or dies with the
companion ended and nothing held, so a server that is not running never
leaves a bound port or an orphaned process behind. Config is read once,
by the caller, and frozen into the companion's start; the two talk over
the inherited pipe pair alone, so no control port exists. C<port> is the
bound port the companion reported, or undef before C<start>.
C<producer_count> counts the standing producers, or, given a subscription
string, answers C<1> when a producer runs for that identity and C<0>
otherwise, from the newest registry the companion stands behind. C<stop>
asks the companion to stop, judges the teardown verdict it answers with,
and reaps it, dying by name where a stop was not proven rather than
returning success over it. A companion that dies is loud and is never
restarted silently; recovery is a stop and a start.

The bounds are constants rather than settings, because a subscriber must not be
able to raise them. C<MAX_CLIENTS> caps the open clients, C<MAX_HANDSHAKE_BYTES>
the buffered handshake bytes tolerated while the header terminator is still
absent - it is not a cap on a complete header, since the read that brings the
terminator can carry the head past it by up to one read - C<MAX_FRAME_PAYLOAD> one
frame and one reassembled fragmented message, and C<MAX_OUT_BUFFER> what may queue
for a client that is not reading, past which that client is marked overflowed
rather than growing the server. C<INPUT_QUEUE_MAX> is the per-producer input queue
for the send verb: a single payload over it is refused whole, and a send that
would carry the queue past it draws the queue-full refusal. C<RECENT_LINES>
limits the collector log history replayed to the first subscriber of a newly
created collector producer, before the follow begins; a client joining a
producer that already stands gets no replay. C<WS_GUID> is the fixed RFC 6455
handshake GUID.

=head1 METHODS

=head2 new

  my $server = Developer::Dashboard::WebSocket->new(
      paths => $paths, %args );

Builds a websocket server over the required paths registry, dying without
one. Idle_seconds and handshake_seconds default to 30, setup_seconds to 5 and
liveness_seconds to 45; each must be a non-negative number or the
constructor dies naming it. Liveness_seconds is how long an open
connection may receive nothing before it is evicted with close code 4001
and its slot and producers reclaimed, with the protocol ping and the
C<ws:liveness> heartbeat at a third of it; 0 disables drop, ping and
heartbeat together, though an overflow close 4002 still drains inside 45
seconds. It is a constructor seam only: the production server is built
with the paths registry alone, so production always runs 45, and no
configuration key sets it.
Returns the server, not running and holding no listener; host and port come
from the web settings at start, not from here.

=head2 start

  $server->start;

Reads the web settings once, freezes them with the paths and the timing
knobs, spawns the companion process for a fresh generation, and blocks to
proven readiness before returning 1: the companion binds the listener
itself and reports the real host and port, port 0 included, so readiness
is only ever the owned companion answering, proven in its serving loop
by its registry answer, so an exit just after ready fails the start. A
server already running returns 1 where its companion stands and dies
loud where it has died; recovery is a stop and a start. A listener that
cannot bind dies with the companion's own bind error, naming the host
and port, the holder untouched. A setup that fails, or whose hello and
setup together do not complete within setup_seconds of the companion
booting, dies with that error after the companion is ended and reaped,
so a failed start never leaves a bound port or a blocked process behind.

=head2 stop

  $server->stop;

Asks the companion to stop over the control channel and judges its
verdict, the whole stop bounded inside ten seconds. The companion is the
only witness to whether its producers stopped, so its stopped frame
carries the teardown failures whole, and an exit without that frame - a
crash, a kill, a faulted channel - is a failure by name. A companion that
will not answer is ended by escalation on its proven identity alone, and
that escalation is itself the loud verdict, its censused producers
ended with it and never orphaned. Success stands only over a proven,
reaped exit; an exit never proven keeps the record whole. With no
failure standing, the producers are forgotten and
stop returns 1. With one, stop dies naming what was not proven stopped,
the record is retained, and a second stop repeats that verdict instead of
reading not-running as stopped; a server that never ran, or stopped
cleanly, returns 1. The bound port stays readable through port until the
next start.

=head2 tick

  my $down = $server->tick;

The standing serve's pump and reap: reads the control channel without
waiting, and where it has ended or the companion has exited, names
realtime down loud once, clears the dead registry, runs the
constructor's on_down record where one stands, and reaps what has
exited. Returns true where realtime is down. The serve loops call
tick_standing, which ticks this process's one standing companion at
most four times a second and does nothing where none stands;
standing_companion answers whether this process holds one, which the
Windows standalone serve asks before it binds its ticking listener;
close_control_in_child, in a worker forked from the serve, closes the
control pipe ends and drops the copied record whole. There is no
internal restart anywhere: a loop throw or ending tears the producers
down, is loud, and the companion exits. Blocked and sleeping
companions hear their parent go inside their block; an
operating-system-suspended process can run no code and is the named
exception to that bound.

=head2 port

  my $port = $server->port;

Takes no argument and returns the port the listener bound to, which is the
real port when the settings asked for an ephemeral one, or undef before the
first successful start and after a failed one.

=head2 producer_count

  my $count = $server->producer_count;
  my $live  = $server->producer_count($subscription);

With no argument, returns how many producers are live, from the newest
registry the companion stands behind, pulled bounded for the state as it
is now over the snapshots it pushes. With a subscription string,
returns 1 when a producer runs for that subscription's identity and 0
otherwise, an unparseable subscription included; while the server runs it
allows a brief settle window, so a subscription routed a moment ago is
counted rather than missed. An observability seam: it starts and stops
nothing.

=head1 PURPOSE

A WebSocket server for the dashboard, built from the ground up in
this module: core sockets for transport, the RFC 6455 handshake and
framing implemented here, and the GoRoutine family for all
concurrency. It serves three subscription kinds on its own listener:
collector log streams (ws:collector:<name>), which tail a registered
collector's log with follow; command streams
(ws:cmd:<name>:<dotted.command>?<args> and its short form
ws:cmd@<dotted.command>?<args>), which run a dotted CLI command once
per identity and stream its output to every subscriber of that
identity; and the all-collectors status stream (ws:collectors),
which carries every collector's status row, snapshot first and then
a push as each row moves.

=head1 WHY IT EXISTS

The dashboard page needs live collector logs and live command output
without polling, and the item 80 specification fixes how that server
may be built: no CPAN WebSocket module, no Starman or Plack for this
server, no direct process or thread machinery - the GoRoutine family
is the concurrency model, exactly as it is everywhere else in the
product. Building the protocol in-module keeps those promises in one
auditable place (the t/1043 source pin reads this file for them).

=head1 WHEN TO USE

The web control layer (RuntimeManager) starts and stops this server
with the web service, so its lifecycle follows the web's start, stop
and restart: a restart is a stop and a start, and the listener is
released and rebound with the web's. Direct use is for tests and
tools that need a server bound to a fixture home's web settings.

=head1 HOW TO USE

  my $server = Developer::Dashboard::WebSocket->new(
      paths             => $paths,
      idle_seconds      => 30,    # optional; 30 is the production default
      handshake_seconds => 30,    # optional; 30 is the production default
      setup_seconds     => 5,     # optional; 5 is the production default
      liveness_seconds  => 45,    # optional; 45 is the production default
  );
  $server->start;            # binds web_settings' websocket_port
  my $port  = $server->port;
  my $total = $server->producer_count;
  my $one   = $server->producer_count('ws:collector:demo');
  $server->stop;             # releases the listener

Construction requires the paths registry and dies without it;
idle_seconds, handshake_seconds, setup_seconds and liveness_seconds are
optional
and must each be a non-negative number. start spawns the
companion, which binds the listener itself; a bind failure dies
there, synchronously, rather than leaving a half-started server
behind. start also waits for the companion's first setup outcome:
when the setup the loop serves with cannot be built - or does
not complete within setup_seconds - start dies carrying that
failure with the companion ended, so a started server is always
a serving one.

The handshake is the RFC 6455 opening handshake: the accept value
is the base64 SHA-1 of the client's key with the protocol GUID.
Client frames are unmasked as they are read, fragmented messages
are reassembled across continuation frames, a ping is answered
with a pong, and a close frame ends the connection. The frame
reading is strict: a client frame with any RSV bit set, or without
the mask bit, is a protocol error and closes the connection.

Because a WebSocket is not same-origin-bound, the handshake also
performs its own trust checks on every bind: a Host that stands
must be a trusted local alias through Auth's semantics, and a
cross-site Origin (or Referer, its legacy fallback) is refused -
both as a named 403 refusal. These handshake checks judge the
alias name only, unlike the web layer's cross-site check: a
numeric port is stripped before the name is compared and no
effective-port comparison is made, so a trusted local name on
another port passes the source check here where the web layer
would refuse it, and an absent or empty Host passes the Host
check. A source authority equal to the Host header whole also
counts. Requests carrying neither Origin nor Referer are
non-browser clients and pass the source check.

The listener bounds what an unauthenticated caller can make it
hold: the handshake head is capped at 16 KB, a reassembled
fragmented message is capped in total at the 4 MB single-frame
payload cap, at most 64 clients are held open at once, and a
connection that has not completed its handshake within 30
seconds of being accepted is dropped - in each case the excess
is dropped on the usual drop path, and a client inside every
bound is unaffected.

The websocket port is a web setting: Config's web_settings reports
websocket_port (7531 when unset), read through the same accessors as
the other web settings. The bind follows the web host setting:
127.0.0.1 by default. The helper login (the web's own session,
presented as the dashboard_session cookie) is required before a
command subscription from a non-loopback peer is accepted, on every
bind, and before any subscription from a non-loopback peer under a
0.0.0.0 bind; a subscription of any kind from a loopback peer is
accepted with no session on either bind (the exemption follows the
peer, decided once at accept time through Auth's IP loopback
semantics), and a non-command subscription on a loopback bind runs
without it.

Subscriptions arrive as one text frame after the handshake.
Refusals are named, never silent: a malformed subscription, an
unknown collector, arguments on a collector subscription, an
unknown command and a security refusal each answer with a text
frame naming the cause, and so does a frame that is neither a
subscription nor one of the two verbs, with the connection
staying open. One producer runs per identity; a second
subscriber joins the live stream. An identity with no listener for
longer than the idle window is terminated and freed: for a
collector stream the tail stops and the collector itself is never
touched; for a command stream the running command is terminated
with its whole process family (commands spawn as process-group
leaders and termination signals the group, the KILL escalation
included);
for the status stream the producer is simply freed, as there is
nothing running to terminate.
A collector stop ends its stream with a named end frame, and a
collector start reattaches the tail for live subscriptions.

A connection leaves one identity with the unsubscribe verb, a
text frame of the form C<unsubscribe E<lt>identityE<gt>>. The
verb is accepted in silence and the stream stops; the
connection's receivers for the identity drop at once, and the
last listener leaving hands the producer to the idle rule as
usual. An identity the connection does not hold is refused by
name, and the connection stays open. Subscribing again on the
same connection re-primes the stream.

A connection sends input to a command it holds with the send
verb, a text frame of the form C<send E<lt>identityE<gt>
E<lt>payloadE<gt>>, resolved against the identities the
connection holds, longest match wins. The payload is written as
bytes to the running command's own stdin; only command
subscriptions take input. The refusals are named, with the
connection staying open: an identity not held; an identity that
takes no input (collector streams, the status streams and the
internal producers); a command that has already ended, kept
distinct from not held while the connection lives; and a full
input queue. Input is buffered per producer up to 64 KiB and a
payload larger than the bound is refused whole. Sending input
works the same on Windows as on the other platforms: the same
per-command queue, the same bound and the same refusals.

The all-collectors identity, ws:collectors, takes no arguments
and is a status stream, not a log: its one shared producer answers
every subscription with a full snapshot of every registered
collector's current status, in exactly the payload the
/system/status endpoint returns - the snapshot is built through
that endpoint's own payload builder, so the two can never drift -
and then pushes each collector's row at the moment the row moves,
as the collector lifecycle writes land. A collector whose row
does not move is never pushed, and a stop that moves no row
pushes nothing. The identity cannot collide with a collector
named all: ws:collector:all still means that collector's log.

A collector's combined file holds its latest run's output and is
atomically replaced on every run (Collector's write_result), so
the collector tail is a replacement watch: on subscription the
recent lines come from the collector log's most recent entries
(the settled history the combined file's single latest run cannot
guarantee), with the combined file's current content appended
when it is a newer run, and each later run whose output differs
is delivered line by line as it lands.

=head1 WHAT USES IT

RuntimeManager starts and stops the server with the web service.
The item 80 pins (t/1043 to t/1050, through Local::WebSocketProbe)
exercise it directly.

=head1 CONSTANTS

These limits are user-visible behaviour, not tuning knobs: there is no
configuration key for any of them. Each is callable as, for example,
C<Developer::Dashboard::WebSocket::MAX_CLIENTS()>.

=head2 INPUT_QUEUE_MAX

C<65536> bytes (64 KiB) of buffered payload per producer for the send verb. A
single payload over the bound is refused whole, and a send that would carry
the queue past it draws the queue-full refusal.

=head2 WS_GUID

C<258EAFA5-E914-47DA-95CA-C5AB0DC85B11>, the fixed RFC 6455 handshake GUID
hashed with the client key to form C<Sec-WebSocket-Accept>.

=head2 RECENT_LINES

C<50>, the collector log history replayed to the first subscriber of a newly
created collector producer; a client joining a producer that already stands
gets no replay.

=head2 MAX_FRAME_PAYLOAD

C<4_194_304> bytes (4 MiB), bounding one frame and one reassembled
fragmented message.

=head2 MAX_HANDSHAKE_BYTES

C<16_384> bytes (16 KiB) of buffered handshake bytes tolerated while the
header terminator is still absent. It is not a cap on a complete header: the
read that brings the terminator can carry the head past it by up to one read.

=head2 MAX_CLIENTS

C<64>; a client that takes the open count past it is dropped.

=head2 MAX_OUT_BUFFER

C<1_048_576> bytes (1 MiB) that may queue for a client that is not reading,
past which that client is marked overflowed rather than growing the server.

=head2 CONTROL_FRAME_MAX

C<16_777_216> bytes (16 MiB), the hard maximum of one control frame
between the web process and the companion. The largest legitimate frames
are the hello, a registry snapshot of every standing identity and a
stopped verdict carrying every teardown failure whole; the bound clears
those by orders of magnitude, a length past it is refused before any body
byte is believed, and a receiver's buffer grows only by bytes that really
arrive.

=head2 CONTROL_QUEUE_MAX_FRAMES, CONTROL_QUEUE_MAX_BYTES

C<512> frames and C<33_554_432> bytes (32 MiB), the companion's verdict
queue bound in count and in bytes. A frame that would pass either is a
loud channel fault and the generation ends down: verdicts never coalesce
and never drop silently, and everything already queued stands. The
registry snapshot beside the queue is one latest-wins slot, never a queue.

=head2 CONTROL_PARENT_MAX_BYTES, CONTROL_DRAIN_MAX

C<1_048_576> bytes (1 MiB) of lifecycle frames may stand queued in the
parent, at most C<CONTROL_QUEUE_MAX_FRAMES> of them and one lone frame up
to the frame maximum excepted; registry requests coalesce into one
latest-wins slot, so a wedged companion grows nothing and a stop frame is
never lost behind a request flood. C<CONTROL_DRAIN_MAX>, also 1 MiB, is
where one drain either way stops, so no single tick starves the web or
the serving loop behind a flood.

=head1 EXAMPLES

  ws:collector:ws.demo
      Recent lines of the ws.demo collector's log, then new lines
      as they are written.

  ws:cmd:demo:wsfixture.lines?alpha beta
      Runs wsfixture.lines with the arguments alpha and beta and
      streams its output; the identity is name + command + args.

  ws:cmd@wsfixture.lines?alpha beta
      The short form: the command serves as the name, so this is
      the same identity and stream as
      ws:cmd:wsfixture.lines:wsfixture.lines?alpha beta.

  ws:collectors
      A snapshot of every registered collector's status, in the
      /system/status payload shape, then a push each time a
      collector's status row changes.

  ws:cmd@d2.ws.status
      The built-in status command: a snapshot of the stream
      server itself - a summary plus one row per live identity
      (owner, service, activity, receivers, CPU and memory, the
      latest output, the producer's state and pid) - repeated
      every 2 seconds.

=head1 SAFETY

The listener binds the web host setting and defaults to loopback,
like the web itself. Command subscriptions run real commands with
the caller's privileges, so they are gated on the web's own
session check on every bind, with one exception: a connection
whose peer is loopback needs no session for any subscription -
the exemption follows the peer, not the bind. A
connection from anywhere else keeps the session requirement, and
sending input to a command inherits that gate, because a connection can
send only to a subscription it holds; collector
subscriptions and the all-collectors status subscription are
gated on that check for a non-loopback peer under a non-loopback
bind. The security shape is the web's shape, not a new one.

=cut
