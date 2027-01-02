package Developer::Dashboard::WebSocket;

use strict;
use warnings;
{
    package IO::Socket::SSL;
    our $SSL_ERROR;
}
our $VERSION = '6.59';

use Digest::SHA qw(sha1);
use Encode ();
use Errno ();
use File::Basename qw(dirname);
use Fcntl qw(O_NONBLOCK O_RDWR O_WRONLY);
use File::Spec;
use File::Temp qw(tempfile);
use IO::Select;
use IO::Socket::INET;
use MIME::Base64 qw(encode_base64);
use JSON::XS qw(encode_json decode_json);
use Scalar::Util qw(refaddr);
use Time::HiRes ();

use Developer::Dashboard::Config;
use Developer::Dashboard::EnvLoader;
use Developer::Dashboard::GoRoutine qw(go channel choose context waitgroup spawn process_exited terminate_process wait_process write_stdin close_stdin);
use Developer::Dashboard::JSON qw(json_encode json_encode_with_options);
use Developer::Dashboard::Platform qw(is_windows);
use Developer::Dashboard::WebSocket::Companion::Environment qw(runtime_environment_keys);
use Developer::Dashboard::Web::Source qw(source_authority authority_parts effective_authority_port valid_port);
use POSIX ();

# The per-producer input queue bound for the send verb (item 85):
# 64 KiB of buffered payload bytes. A single payload over the
# bound is refused whole, and a send that would carry the queue
# past it draws the queue-full refusal.
use constant INPUT_QUEUE_MAX => 65536;

# Item 80: a WebSocket server built from the ground up. Transport is
# Perl core sockets only (IO::Socket::INET), with the RFC 6455
# handshake and framing implemented in this module. The web process
# owns a separate companion process for the listener and its lifecycle;
# that child runs the serving loop and its command producers through the
# GoRoutine engine. Channels and waitgroups coordinate routines inside
# the child, while the parent and child use a private control pipe.

use constant WS_GUID   => '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
use constant RECENT_LINES     => 50;
use constant MAX_FRAME_PAYLOAD => 4_194_304;
use constant MAX_HANDSHAKE_BYTES => 16_384;
use constant MAX_CLIENTS => 64;
use constant SELECT_SET_BOUND => 60;
# Issue 547: connections still in a handshake - the TLS phase
# and the websocket upgrade together - are capped apart from
# the open clients, at the same 64: each costs a slice of the
# serving loop for up to the handshake window, so an unbounded
# run of them is work no open client asked for. A connection
# past the cap is closed at accept, counted and logged, and
# the client's own backed-off retry is its road back.
use constant MAX_HANDSHAKE_CLIENTS => 64;
use constant MAX_OUT_BUFFER    => 1_048_576;
# Issue 547, Q review: every certificate death carries this
# sentinel as its first bytes, so the one caller that must tell
# a certificate death from any other start failure
# (RuntimeManager's companion) discriminates on the sentinel
# alone, never on user-visible wording an OS message could
# share or a wording change could demote. A string, not a
# blessed error, on purpose: the serving setup's death crosses
# a channel from the cloned interpreter as a string, and the
# sentinel must survive that road. The caller strips it before
# anything is shown; the message behind it still names the
# certificate.
use constant CERTIFICATE_DEATH => 'DD-WS-CERTIFICATE-DEATH: ';

my $NEXT_SERVER_ID = 0;
my $NEXT_PRODUCER_RUN_ID = 0;
my $NEXT_HOOK_JOB_ID = 0;
my $WEBSOCKET_PROCESS_NONCE = join '-', $$, sprintf( '%.9f', Time::HiRes::time() );

# _monotonic_now()
# Reads the monotonic clock used for WebSocket elapsed-time bounds.
# Input: none.
# Output: seconds from an unspecified monotonic epoch.
sub _monotonic_now {
    return Time::HiRes::clock_gettime( Time::HiRes::CLOCK_MONOTONIC() );
}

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
#        setup_seconds (how long start() waits for the serving
#        routine's first setup outcome before reporting the start
#        as failed; 30 when omitted) and optional
#        liveness_seconds (issue 549: how long an open connection
#        may receive nothing before it is dropped and its slot
#        and producers reclaimed; 45 when omitted, the production
#        bound, with both ping and heartbeat at
#        min(liveness_seconds / 3, 15 seconds)).
#        serving_port (the public HTTP or HTTPS port used to judge
#        browser source authorities; when absent, the runtime
#        environment and then configured web port are consulted).
#        host (issue 862: the serving session's effective host,
#        handed over by the serve that starts the companion;
#        start() binds it in place of the saved settings host.
#        When absent, the saved host stands, as before).
#        no_editor (issue 862: the serving session's no-editor
#        flag, handed over on the same terms as the host; the
#        command gates take it first, an explicit false
#        included, with the saved setting only as fallback.
#        When absent, the saved setting stands, as before.
#        The value rides the construction alone and is never
#        persisted).
#        and, for issue 547, optional
#        ssl (terminate TLS on the websocket port instead of
#        serving plain) with optional ssl_cert_file and
#        ssl_key_file naming another certificate pair; absent,
#        the dashboard pair (Web::Server's self-signed pair)
#        stands.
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
    my $setup = defined $args{setup_seconds} ? $args{setup_seconds} : 30;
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
        serving_port => $args{serving_port},
        serving_port_explicit => exists $args{serving_port} ? 1 : 0,
        session_host => $args{host},
        session_no_editor => $args{no_editor},
        ssl          => $args{ssl} ? 1 : 0,
        ssl_cert_file => $args{ssl_cert_file},
        ssl_key_file  => $args{ssl_key_file},
        running      => 0,
        listener     => undef,
        port         => undef,
        host         => undef,
        producer_map => {},
        chan_registry => "ws:$id:registry",
        ctx_root      => "ws:$id:ctx",
        ctx_run       => "ws:$id:run",
        generation    => 0,
        wg            => "ws:$id:wg",
    }, $class;
    channel( slot => $self->{chan_registry}, 64 );
    return $self;
}

# _ssl_pair_or_die($host, $hosts, $validity_days)
# Issue 547: resolves and proves the certificate pair an ssl
# construction will serve, before anything binds. The explicit
# pair when the constructor named one, the dashboard pair
# otherwise. The certificate must parse, stand inside its
# validity window now (an expired certificate is a named
# death here, never a bridge browsers refuse in silence), and
# the pair must load together as one server context, so a
# mismatched or unusable key fails the same way. Certificate
# validity failures name the certificate; other generation
# failures keep their original error. Because this runs before
# the bind, nothing ever serves plain behind it.
# Input: bind host, optional configured host names and certificate lifetime
#        in days.
# Output: (certificate file, key file, certificate digest); dies
#         with a certificate sentinel for invalid pairs or the
#         original generation error.
sub _ssl_pair_or_die {
    my ( $self, $host, $hosts, $validity_days ) = @_;
    require IO::Socket::SSL;
    require IO::Socket::SSL::Utils;
    my ( $cert_file, $key_file ) =
      ( $self->{ssl_cert_file}, $self->{ssl_key_file} );
    die CERTIFICATE_DEATH
      . "websocket certificate override is incomplete: ssl_cert_file and ssl_key_file must be given together, neither half is borrowed from the dashboard pair\n"
      if defined $cert_file xor defined $key_file;
    if ( !defined $cert_file ) {
        require Developer::Dashboard::Web::Server;

        # Background start must prepare the same dashboard pair
        # as the foreground server. Legacy pairs inside their
        # validity window are regenerated; expired or not-yet-
        # valid pairs still die at the generation guard.
        my $prepared = eval {
            Developer::Dashboard::Web::Server::generate_self_signed_cert(
                host          => $host,
                hosts         => ref($hosts) eq 'ARRAY' ? $hosts : [],
                validity_days => $validity_days,
            );
            1;
        };
        my $prepare_error = $@;
        if ( !$prepared ) {
            if (
                $prepare_error =~ /\ADashboard SSL certificate [^\n]+ (?:has expired|is not yet valid); refusing to regenerate an existing pair in silence\b/
              )
            {
                die CERTIFICATE_DEATH . 'websocket certificate pair is unusable: '
                  . $prepare_error;
            }
            die(
                length $prepare_error
                  ? $prepare_error
                  : 'The dashboard certificate pair could not be prepared'
            );
        }

        # A missing dashboard pair is a certificate death like
        # any other (CodeRabbit, PR 557): the lookup throws
        # before this module can name it, and an unmarked throw
        # read as an ordinary companion warning - the serve
        # stood with no bridge and no retry if the file came
        # back. Marked here, it stops the ssl serve by name.
        my @dash = eval {
            Developer::Dashboard::Web::Server::get_ssl_cert_paths();
        };
        die CERTIFICATE_DEATH . 'websocket certificate pair is unusable: '
          . ( $@ || 'the dashboard pair does not stand' ) . "\n"
          if @dash != 2;
        ( $cert_file, $key_file ) = @dash;
    }
    my ( undef, $digest ) = _prove_ssl_pair( $cert_file, $key_file );
    return ( $cert_file, $key_file, $digest );
}

# _prove_ssl_pair($cert_file, $key_file, $expected_digest)
# The one proof, run at start() and again in the serving
# setup that builds the context actually served (CodeRabbit,
# PR 557): filenames alone carry no proof across that gap, so
# a pair rotated, replaced or left expired between the start
# and the setup - or between a serving failure and the
# supervisor's recovery - was adopted on loadability alone.
# Setup re-proves the validity window and the pair loading
# together, and requires the certificate's digest to be the
# one start() proved: the new pair is a restart's, as the
# Guide says, never a silent adoption mid-serve.
# Input: certificate file, key file, and the digest start()
#        proved, when one stands.
# Output: (server context, certificate digest); dies with
#         the certificate sentinel on any unusable pair.
sub _prove_ssl_pair {
    my ( $cert_file, $key_file, $expected_digest ) = @_;
    require IO::Socket::SSL;
    require IO::Socket::SSL::Utils;

    # Explicit, never transitive (Amazon Q, PR 557): the
    # X509_free calls below are this module's own, and
    # IO::Socket::SSL::Utils loading Net::SSLeay behind us is
    # its implementation detail, not a promise. Required here,
    # on the TLS road only, so a plain websocket serve still
    # loads no SSL at all.
    require Net::SSLeay;
    require Digest::SHA;
    # One snapshot per proof (CodeRabbit, PR 557): the file is
    # read once, and that reading is what is hashed, parsed,
    # judged for its window and loaded into the context.
    # Reopening the path at context creation let a pair
    # replaced between the hashing and the loading serve
    # under the proved digest - a valid certificate B on the
    # same key, never judged. The key still loads by path,
    # and that window is closed by OpenSSL itself: a key that
    # does not match the snapshot certificate fails the load
    # (key values mismatch, probed), so only the proved
    # pair's own key can stand in the context.
    my $snapshot = eval {
        open my $fh, '<', $cert_file or die "$!\n";
        binmode $fh;
        local $/;
        my $content = <$fh>;
        close $fh;
        $content;
    };
    die CERTIFICATE_DEATH . "websocket certificate $cert_file is unusable: "
      . ( $@ || 'it does not read' ) . "\n"
      if !defined $snapshot || $snapshot eq '';
    my $digest = Digest::SHA::sha256_hex($snapshot);
    die CERTIFICATE_DEATH
      . "websocket certificate $cert_file is not the pair this start proved; "
      . "a rotated pair is a restart's\n"
      if defined $expected_digest && $digest ne $expected_digest;

    # The whole snapshot chain, leaf first, as the chain file
    # road loaded it: an explicit pair may carry intermediates,
    # and proving the leaf alone must not strip them.
    my @blocks =
      $snapshot =~ /(-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----)/gs;
    my @certs;
    my $parse_error;
    for my $block (@blocks) {
        my $parsed = eval { IO::Socket::SSL::Utils::PEM_string2cert($block) };
        if ( !$parsed ) { $parse_error = $@; last; }
        push @certs, $parsed;
    }
    if ( !@certs || defined $parse_error ) {
        Net::SSLeay::X509_free($_) for @certs;
        die CERTIFICATE_DEATH . "websocket certificate $cert_file is unusable: "
          . ( $parse_error || 'it does not parse as a certificate' ) . "\n";
    }
    # CERT_asHash can truly die on a readable certificate (an
    # unknown subjectAltName type is its own die). That death
    # becomes a named certificate death here, with every
    # reading freed - never a bare throw skipping the cleanup,
    # and never silence, which would let an expired pair with
    # a strange name slip the window guard whole.
    my $standing = eval { IO::Socket::SSL::Utils::CERT_asHash( $certs[0] ) };
    if ( !$standing ) {
        my $reason = $@ || 'its standing does not read';
        Net::SSLeay::X509_free($_) for @certs;
        die CERTIFICATE_DEATH
          . "websocket certificate $cert_file is unusable: $reason\n";
    }
    my $now      = time();
    my $window_death =
        defined $standing->{not_after} && $standing->{not_after} <= $now
      ? "websocket certificate $cert_file has expired\n"
      : defined $standing->{not_before} && $standing->{not_before} > $now
      ? "websocket certificate $cert_file is not yet valid\n"
      : undef;
    if ( defined $window_death ) {
        Net::SSLeay::X509_free($_) for @certs;
        die CERTIFICATE_DEATH . $window_death;
    }
    my $context = eval {
        IO::Socket::SSL::SSL_Context->new(
            SSL_server   => 1,
            SSL_cert     => \@certs,
            SSL_key_file => $key_file,
        );
    };
    if ( !$context ) {
        my $reason =
          $@ || IO::Socket::SSL::errstr() || 'the pair does not load';

        # Our leaf reading is still ours on a failed load: a
        # context that took it holds its own reference, and a
        # raw X509 pointer destroys nothing when the Perl
        # scalar goes, so leaving it leaks per failed proof.
        # The chain is not freed here - a part-built context
        # may already own it outright.
        Net::SSLeay::X509_free( $certs[0] );
        die CERTIFICATE_DEATH
          . "websocket certificate $cert_file and its key are unusable together: "
          . $reason . "\n";
    }

    # The context holds its own reference to the leaf and owns
    # the chain outright (CTX_add_extra_chain_cert does not
    # duplicate), so the leaf's reading is freed and the chain
    # is the context's to release.
    Net::SSLeay::X509_free( $certs[0] );
    return ( $context, $digest );
}

# start()
# Reads the web settings (host and websocket_port) through Config,
# binds the listener, starts the serving routine, and waits for
# the routine's first setup outcome before returning: a start
# whose serving setup fails - or does not complete within
# setup_seconds - is a failed start, reported here. From the bind
# on, start() keeps one lifecycle rule: it returns with the
# serving routine under way and the listener owned, or it dies
# with the listener closed and nothing held, so a not-running
# server never leaves a bound port behind and stop() has nothing
# to leak.
# Input: none.
# Output: true value.
sub start {
    my ($self) = @_;
    die $self->{stop_error} if defined $self->{stop_error};
    if ( $self->{running} ) {
        # The serving loop lives in a separate companion process, so its
        # retirement cannot be observed through a GoRoutine channel in the
        # parent. A live companion means the current start still owns the
        # listener. An exited companion must pass stop()'s exit-status check
        # before a replacement generation may start.
        my $companion = $self->{companion};
        my $pid = $companion ? $companion->pid : undef;
        die "WebSocket server is marked running without a companion process\n"
          if !defined $pid;
        return 1 if !process_exited($pid);
        $self->stop();
    }
    # A start attempt never carries a previous port: if the
    # pre-bind proof dies, port() is undef, as documented.
    $self->{port} = undef;
    my $config   = Developer::Dashboard::Config->for_paths( $self->{paths} );
    my $settings = $config->web_settings;
    # Issue 862: a companion started by a serve binds the
    # session's effective host the serve handed over - a one-off
    # or project-layer host lives only in that session, and the
    # fresh Config above can read only the saved host, so without
    # the hand-over the HTTP listener and the companion bind
    # different addresses on the same serve. Nothing is saved:
    # the value rides the construction alone.
    my $host     = defined $self->{session_host} ? $self->{session_host} : $settings->{host};
    my $port     = $settings->{websocket_port};
    my $serving_port = _resolve_serving_port( $self, $settings );
    my @certificate_hosts = @{ $settings->{ssl_subject_alt_names} || [] };
    my $requested_web_host = $ENV{DEVELOPER_DASHBOARD_WEB_HOST};
    push @certificate_hosts, $requested_web_host
      if defined $requested_web_host
      && length $requested_web_host
      && !grep { $_ eq $requested_web_host } @certificate_hosts;
    # Issue 547: the pair is proven before the bind, so an
    # unusable certificate is a failed start with no port held
    # and nothing serving plain under an ssl construction.
    my ( $ssl_cert_file, $ssl_key_file, $ssl_cert_digest ) =
      $self->{ssl}
      ? $self->_ssl_pair_or_die( $host, \@certificate_hosts,
            $settings->{ssl_validity_days} )
      : ( undef, undef, undef );
    $self->{host}     = $host;
    $self->{port}     = undef;
    my $started  = eval {
        $self->{producer_map} = {};
        $self->_drain_registry;
        # Each companion launch receives a fresh generation and registry
        # path. The child owns its GoRoutine setup channel; readiness and
        # setup errors cross the process boundary through the private pipe.
        $self->{generation}++;
        $self->{ctx_run} = "ws:$self->{id}:run:g$self->{generation}";
        my $chan_setup = "ws:$self->{id}:setup:g$self->{generation}";
        $self->{chan_stop} = "ws:$self->{id}:stop:g$self->{generation}";
        $self->{stop_error} = undef;
        my $paths = $self->{paths};
        my ( $registry_fh, $registry_file ) = tempfile(
            'dd-ws-registry-XXXXXXXX',
            DIR    => $paths->temp_root,
            UNLINK => 0,
        );
        $self->{registry_file} = $registry_file;
        close $registry_fh or die "cannot close WebSocket registry placeholder: $!\n";
        unlink $registry_file or die "cannot prepare WebSocket registry path: $!\n";
        my $cfg = {
            paths        => {
                home            => $paths->home,
                app_name        => $paths->app_name,
                cwd             => $paths->{cwd},
                workspace_roots => [ $paths->workspace_roots ],
                project_roots   => [ $paths->project_roots ],
                named_paths     => $paths->named_paths,
            },
            host         => $host,
            port         => $port,
            serving_port => $serving_port,
            ( defined $self->{session_no_editor}
                ? ( session_no_editor => $self->{session_no_editor} ? 1 : 0 )
                : () ),
            wide_open    => $host eq '0.0.0.0' ? 1 : 0,
            windows      => is_windows() ? 1 : 0,
            idle_seconds => $self->{idle_seconds},
            handshake_seconds => $self->{handshake_seconds},
            liveness_seconds => $self->{liveness_seconds},
            ready_dir     => $paths->temp_root,
            registry_file => $registry_file,
            ssl          => $self->{ssl},
            ssl_cert_file => $ssl_cert_file,
            ssl_key_file  => $ssl_key_file,
            ssl_cert_digest => $ssl_cert_digest,
            runtime_environment => _encode_environment_pairs( \%ENV, [ runtime_environment_keys() ] ),
            command_environment => _encode_environment_pairs( \%ENV ),
        };
        require Developer::Dashboard::WebSocket::Companion;
        $self->{companion} = Developer::Dashboard::WebSocket::Companion->new;
        $self->{running} = 1;
        $self->{companion}->start($cfg);
        $self->{port} = $self->{companion}->wait_ready( $self->{setup_seconds} );
        1;
    };
    if ( !$started ) {
        my $error = $@ || 'unknown error';
        # Startup cleanup must stop the exact companion that was launched.
        # If child teardown cannot be confirmed, retain its ownership and
        # registry state so a later stop can retry instead of reporting a
        # clean failed start over a live listener.
        my $cleanup_error;
        if ( $self->{companion} ) {
            eval { $self->{companion}->stop; 1 } or $cleanup_error = $@ || 'unknown companion cleanup error';
        }
        if ( !defined $cleanup_error
            && defined $self->{registry_file} && -e $self->{registry_file} ) {
            unlink $self->{registry_file}
              or $cleanup_error ||= "cannot remove WebSocket registry file: $!\n";
        }
        if ( defined $cleanup_error && $cleanup_error ne '' ) {
            $self->{stop_error} = "WebSocket startup cleanup also failed: $cleanup_error";
            $error .= $self->{stop_error};
        }
        else {
            $self->{running} = 0;
            $self->{port} = undef;
            $self->{producer_map} = {};
            delete $self->{registry_file};
            delete $self->{stop_error};
        }
        die $error;
    }
    return 1;
}

# _await_setup($cfg)
# Waits for the companion's readiness record within setup_seconds. Returns
# after the child reports its bound listener; dies with the child's setup
# error or the timeout when readiness is not published.
# Input: configuration hash reference from start().
# Output: true value.
sub _await_setup {
    my ( $self, $cfg ) = @_;
    die "WebSocket companion is not available for setup wait\n"
      if !$self->{companion};
    $self->{port} = $self->{companion}->wait_ready( $self->{setup_seconds} );
    return 1;
}

# stop()
# Stops the owned companion and confirms that its listener process has
# exited, so the websocket port refuses connections once stop() returns.
# The child reports an explicit teardown failure and nonzero process
# status when its serving loop or producers did not stop cleanly. Those
# results are surfaced here; running, companion and registry state stay
# available for retry until child exit and registry cleanup are confirmed.
# Input: optional absolute shared stop deadline in seconds since the epoch.
# Output: true value, or dies naming what was not proven stopped.
sub stop {
    my ( $self, $shared_deadline ) = @_;
    die $self->{stop_error} if !$self->{running} && $self->{stop_error};
    return 1 if !$self->{running};
    if ( !$self->{companion_stopped} ) {
        my $stopped = eval { $self->{companion}->stop($shared_deadline) };
        my $stop_error = $@;
        if ( !$stopped ) {
            $self->{stop_error} = $stop_error || "WebSocket companion did not stop cleanly\n";
            die $self->{stop_error};
        }
        $self->{companion_stopped} = 1;
    }
    my $registry_clean = eval {
        $self->_drain_registry if defined $self->{registry_file} && -e $self->{registry_file};
        if ( defined $self->{registry_file} && -e $self->{registry_file} ) {
            unlink $self->{registry_file}
              or die "cannot remove WebSocket registry file: $!\n";
        }
        1;
    };
    if ( !$registry_clean ) {
        $self->{stop_error} = $@ || "WebSocket registry cleanup failed\n";
        die $self->{stop_error};
    }
    $self->{running} = 0;
    $self->{listener} = undef;
    delete $self->{registry_file};
    $self->{producer_map} = {};
    delete $self->{companion_stopped};
    delete $self->{stop_error};
    return 1;
}

# _encode_environment_pairs($environment, $keys)
# Encodes environment names and values as base64 byte pairs for the private
# companion startup frame. Input: environment hash reference and optional
# allowlist array reference. Output: array reference of encoded key/value pairs.
sub _encode_environment_pairs {
    my ( $environment, $keys ) = @_;
    die "companion environment source must be a hash reference\n"
      if ref $environment ne 'HASH';
    die "companion environment allowlist must be an array reference\n"
      if defined $keys && ref $keys ne 'ARRAY';
    my @names = defined $keys ? @{$keys} : sort keys %{$environment};
    for my $name (@names) {
        die "companion environment keys must be non-empty scalars without '=' or NUL\n"
          if !defined $name || ref $name || $name eq '' || $name =~ /[=\0]/;
    }
    my %seen;
    @names = grep {
        !$seen{$_}++ && exists $environment->{$_} && defined $environment->{$_}
    } @names;
    my @pairs;
    for my $name (@names) {
        my $value = $environment->{$name};
        die "companion environment values must be defined scalars without NUL\n"
          if !defined $value || ref $value || $value =~ /\0/;
        my ( $key_bytes, $value_bytes ) = ( $name, $value );
        utf8::encode($key_bytes) if utf8::is_utf8($key_bytes);
        utf8::encode($value_bytes) if utf8::is_utf8($value_bytes);
        push @pairs, [ encode_base64( $key_bytes, q{} ), encode_base64( $value_bytes, q{} ) ];
    }
    return \@pairs;
}

# _report_stop_failure($cfg, $failure)
# Issue 479: one teardown failure, from the serving routine to
# the stop() that must judge it, over the generation's stop
# channel. A try-send: a channel already full of failures has
# the verdict, and the routine must never block its ending on
# a caller who may not be stopping it at all (a force-exit or a
# loop failure under a server nobody has stopped yet; the
# failure stands in the channel for the stop that comes).
# Input: configuration and failure text.
# Output: nothing.
sub _report_stop_failure {
    my ( $cfg, $failure ) = @_;
    chomp $failure;
    $cfg->{stop_failure} ||= $failure;
    return if !$cfg->{chan_stop};
    choose( { send => [ $cfg->{chan_stop}, $failure ] }, { default => 1 } );
    return;
}

# port()
# Input: none.
# Output: the port the listener is bound to, or undef before start().
sub port {
    my ($self) = @_;
    return $self->{port};
}

# _run_companion($cfg)
# Runs the WebSocket supervisor in its dedicated companion process.
# Input: decoded startup configuration with reconstructed PathRegistry and
# private control/readiness paths. Output: nothing; the routine returns only
# after EOF-driven listener and producer teardown.
sub _run_companion {
    my ($cfg) = @_;
    die "WebSocket companion configuration must be a hash reference\n"
      if ref $cfg ne 'HASH';
    die "WebSocket companion paths must be a PathRegistry object\n"
      if !ref $cfg->{paths} || !$cfg->{paths}->isa('Developer::Dashboard::PathRegistry');
    die "WebSocket companion readiness file is required\n"
      if !defined $cfg->{ready_file} || ref $cfg->{ready_file};
    _serve($cfg);
    return;
}

# producer_count($identity?)
# Observability seam: with no argument, the number of live producers;
# with a subscription string, 1 when a producer runs for that
# subscription's identity and 0 otherwise. The serving routine
# publishes a fresh registry snapshot over its channel on every
# change; this method drains whatever snapshots are waiting and
# answers from the newest.
# Input: optional subscription string.
# Output: integer count.
sub producer_count {
    my ( $self, $identity ) = @_;
    if ( defined $identity ) {
        my ( $parsed, undef ) = _parse_subscription($identity);
        return 0 if !$parsed;
        if ( $self->{running} ) {
            # The registry snapshot travels from the serving
            # routine on its own thread; give it a brief settle
            # window, so a subscription routed a moment ago is
            # counted rather than reported as no producer while
            # its routing is still in flight.
            my $deadline = Time::HiRes::time() + 1;
            while (1) {
                $self->_drain_registry;
                return 1 if $self->{producer_map}{ $parsed->{identity} };
                return 0 if Time::HiRes::time() >= $deadline;
                Time::HiRes::sleep(0.005);
            }
        }
        return $self->{producer_map}{ $parsed->{identity} } ? 1 : 0;
    }
    $self->_drain_registry if $self->{running};
    return scalar keys %{ $self->{producer_map} };
}

# _drain_registry()
# Takes every waiting registry snapshot from the serving routine and
# keeps the newest as this object's producer map.
# Input: none.
# Output: nothing.
sub _drain_registry {
    my ($self) = @_;
    if ( $self->{running} && defined $self->{registry_file} && -e $self->{registry_file} ) {
        my $fh = _open_registry_for_read( $self->{registry_file} );
        if ( !$fh ) {
            return if $!{ENOENT};
            die "cannot read WebSocket producer registry: $!\n";
        }
        my %current;
        while ( my $line = <$fh> ) {
            die "WebSocket producer registry contains an invalid identity record\n"
              if $line !~ /\A(?:[0-9a-f]{2})+\n\z/;
            my $bytes = pack 'H*', substr( $line, 0, -1 );
            $current{ Encode::decode( 'UTF-8', $bytes, Encode::FB_DEFAULT() ) } = 1;
        }
        close $fh or die "cannot close WebSocket producer registry: $!\n";
        $self->{producer_map} = \%current;
        return;
    }
    while (1) {
        my $snapshot;
        my $which = choose(
            { receive => $self->{chan_registry}, into => \$snapshot },
            { default => 1 },
        );
        last if $which < 0;
        if ( ref $snapshot eq 'HASH' ) {

            # The snapshot crosses from the serving routine
            # as UTF-8 bytes (issue 549, named at the publish
            # boundary), while identities here are character
            # strings: decode the keys once, so producer_count
            # finds a non-ASCII collector under the identity
            # its subscriber used.
            $self->{producer_map} = {
                map { Encode::decode( 'UTF-8', $_, Encode::FB_DEFAULT() ) => 1 }
                  keys %{$snapshot}
            };
        }
    }
    return;
}

# _open_registry_for_read($path)
# Opens one producer registry snapshot as raw bytes. Input: registry file path.
# Output: open file handle, or undef with the operating-system error in $!.
sub _open_registry_for_read {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return;
    return $fh;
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
    if ( _no_editor_now($cfg) ) {
        _send_refusal( $state, $client, $form,
            "Send refused: dashboard is running in read-only no-editor mode" );
        return;
    }
    if ( $producer->{kind} ne 'cmd' || $producer->{internal_status} ) {
        _send_refusal( $state, $client, $form, "Send refused: '$form' takes no input" );
        return;
    }
    if ( ( !$producer->{pid} && !$producer->{hook_pending} ) || $producer->{terminating_at} ) {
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
# returns the named refusal for it. Pure: used by the serving routine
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
        my ( $command, $metadata ) = split /\?/, $rest, 2;
        my $attempt_id;
        if ( defined $metadata ) {
            return ( undef, 'Subscription refused: an attach takes no arguments - it names the id and claims none' )
              if $metadata !~ /\Aattach_attempt_id=([0-9]{1,20})\z/;
            $attempt_id = $1;
        }
        else {
            # Keep the original suffix form for raw clients. A bridge
            # attaching a command whose name contains a hash uses the
            # metadata form above so a terminal #digits stays literal.
            $attempt_id = $1 if $command =~ s/#([0-9]{1,20})\z//;
            return ( undef, 'Subscription refused: malformed subscription (invalid attach attempt id)' )
              if index( $command, '#' ) >= 0;
        }
        return ( undef, 'Subscription refused: malformed subscription (an attach needs a command)' )
          if $command eq '';
        return (
            {
                kind     => 'attach',
                form     => 'attach',
                name     => $name,
                command  => $command,
                args     => undef,
                ( defined $attempt_id ? ( attempt_id => $attempt_id ) : () ),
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
    my $pending_fallback;
    for my $candidate ( values %{ $state->{producers} } ) {
        next if $candidate->{kind} ne 'cmd' || $candidate->{internal_status};
        next if ( $candidate->{form} // '' ) ne 'colon';
        next if $candidate->{terminating_at};
        next if $candidate->{name} ne $parsed->{name};
        next if $candidate->{command} ne $parsed->{command};
        if ( $candidate->{hook_pending} ) {
            $pending_fallback ||= $candidate;
            next;
        }
        return $candidate;
    }
    return $pending_fallback;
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
# leaves the old run standing untouched. Retiring a hook-pending old run marks
# it cancelled so a completed hook result is drained without starting its
# command, and its identity stays reserved until its termination targets end.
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
    $old->{hook_cancelled} = 1 if $old->{hook_pending};
    if ( !$old->{pid} && !$old->{escape_warned}
        && !keys %{ $old->{termination_targets} || {} } )
    {
        _finish_ended_producer( $state, $old );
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

# _cancelled_named_command_run($state, $parsed)
# Finds a cancelled colon-form command whose hook descendants are still
# terminating for the parsed named command.
# Input: serving state and parsed command subscription.
# Output: the matching cancelled producer, or undef when no reservation applies.
sub _cancelled_named_command_run {
    my ( $state, $parsed ) = @_;
    return undef if ref $parsed ne 'HASH'
      || $parsed->{kind} ne 'cmd'
      || ( $parsed->{form} // '' ) ne 'colon';
    for my $candidate ( _all_producers($state) ) {
        next if $candidate->{kind} ne 'cmd'
          || !$candidate->{hook_cancelled}
          || !$candidate->{terminating_at}
          || ( $candidate->{form} // '' ) ne 'colon'
          || $candidate->{name} ne $parsed->{name}
          || $candidate->{command} ne $parsed->{command};
        return $candidate;
    }
    return undef;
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

# _finish_ended_producer($state, $producer)
# Releases an ended producer or retains it for a later result-file cleanup
# retry while freeing its identity for a replacement producer.
# Input: serving state and ended producer record.
# Output: true when the producer was forgotten, false while cleanup is pending.
sub _finish_ended_producer {
    my ( $state, $producer ) = @_;
    if ( !_close_producer_files($producer) ) {
        _displace_terminating( $state, $producer );
        $producer->{files_cleanup_pending} = 1;
        $state->{dirty} = 1;
        return 0;
    }
    _forget_producer( $state, $producer );
    $state->{dirty} = 1;
    return 1;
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
# The serving routine. Everything below runs on the GoRoutine engine
# thread start() launches, in that thread's own interpreter: it builds
# its own Collector, SessionStore and SkillDispatcher against the
# paths it was handed, and it owns the listener duplicate, every
# client socket and every producer. The only traffic back to the
# caller's interpreter is the registry snapshot channel.
# ---------------------------------------------------------------------

# _serve($cfg)
# The go() callback and the serving routine's supervisor. Each
# attempt runs in two phases: the setup step (which builds the
# serving state and adopts the listener) and the serving loop
# over that state, and the phases fail differently. The first
# attempt's setup outcome is reported to start() on the
# generation's outcome channel: a setup failure there is a failed
# start, and the supervisor's work is done. After a successful
# setup, a loop exit for any reason other than cancellation - a
# failure that escaped the loop's own slice containment, or the
# force-exit seam - restarts the loop after a short pause, so
# serving resumes without a web service restart. A setup failure
# on a restart attempt is retried three times at the same pause,
# warning each time, and then the supervisor stops: a
# deterministic setup failure never heals, and must not re-die at
# quarter-second intervals forever, while a transient one gets
# its three chances. A serving-loop failure is surfaced as a
# warning naming the error, never swallowed silently. The
# waitgroup is marked done only when the supervisor leaves, which
# is what stop() waits on.
# Input: configuration hash reference from start().
# Output: nothing.
sub _serve {
    my ($cfg) = @_;
    # This routine's interpreter is cloned before the web server
    # installs its own child handler, so it holds no SIGCHLD
    # handler of its own. Perl's signal despatch treats a signal
    # despatched in an interpreter with no handler set for it as
    # fatal to the whole process: it reports that no signal
    # handler is set and exits with the signal number. The
    # producers are this process's children, so the first
    # producer death despatched in this interpreter would kill
    # the serve in the middle of whatever it was doing, the
    # shutdown teardown included. A no-op handler keeps the
    # despatch harmless; the producers' exit states are still
    # collected explicitly by the reaper, never through here.
    local $SIG{CHLD} = sub { };
    my $first          = 1;
    my $setup_failures = 0;
    while (1) {
        my $state;
        my $setup_ok = eval { $state = _serve_setup($cfg); 1 };
        if ( !$setup_ok ) {
            my $err = $@ || 'unknown error';
            chomp $err;
            if ($first) {
                Developer::Dashboard::WebSocket::Companion::publish_ready(
                    $cfg->{ready_file}, { ok => 0, error => $err } )
                  if $cfg->{ready_file};
                last;
            }
            $setup_failures++;
            warn "websocket serving loop failed: setup failed (retry $setup_failures of 3): $err\n";
            if ( $setup_failures >= 3 ) {
                warn "websocket serving: setup failed three times running; serving is down\n";
                last;
            }
            last if Developer::Dashboard::GoRoutine::context( err => $cfg->{ctx_run} );
            Time::HiRes::sleep(0.25);
            next;
        }
        $setup_failures = 0;
        if ( !$state ) {
            # The generation was cancelled during its setup and
            # never adopted the listener (see _serve_setup):
            # start() has already reported that start, so leave
            # without an outcome and without serving.
            last;
        }
        if ($first) {
            Developer::Dashboard::WebSocket::Companion::publish_ready(
                $cfg->{ready_file}, { ok => 1, port => $state->{listener}->sockport } )
              if $cfg->{ready_file};
            $first = 0;
        }
        my $finished = eval { _serve_loop( $cfg, $state ); 1 };
        if ( !$finished ) {
            my $err = $@ || 'unknown error';
            chomp $err;
            warn "websocket serving loop failed: $err\n";
            my $teardown = eval { _teardown_serving_state( $cfg, $state ) };
            if (!$teardown) {
                my $cleanup_error = $@ || 'unknown serving-state cleanup error';
                chomp $cleanup_error;
                $teardown = ["the serving loop failed and cleanup threw: $cleanup_error"];
            }
            if ( @{$teardown} ) {
                _report_stop_failure( $cfg, $_ ) for @{$teardown};
                die "websocket companion teardown failed: $cfg->{stop_failure}\n"
                  if defined $cfg->{stop_failure} && $cfg->{stop_failure} ne '';
            }
            warn "websocket serving loop recovered after confirmed producer and listener cleanup\n";
        }
        die "websocket companion teardown failed: $cfg->{stop_failure}\n"
          if defined $cfg->{stop_failure} && $cfg->{stop_failure} ne '';
        last if $cfg->{control_pipe} && Developer::Dashboard::GoRoutine::stdin_eof();
        last if Developer::Dashboard::GoRoutine::context( err => $cfg->{ctx_run} );
        Time::HiRes::sleep(0.25);
    }
    channel( send => $cfg->{chan_retired}, ['retired'] )
      if $cfg->{chan_retired};
    waitgroup( done => $cfg->{wg} );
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

# _serve_setup($cfg)
# The serving routine's setup phase: builds the collaborators the
# loop serves with and binds its own listener. Everything
# here runs before a single connection is served, and a failure
# here is a setup failure - the supervisor and start() treat it
# apart from a serving failure (see _serve and start()).
# Input: configuration hash reference.
# Output: the serving state hash reference, or undef when the
# generation was cancelled during its setup and must not serve.
sub _serve_setup {
    my ($cfg) = @_;
    require File::Spec;
    # The setup seam (item 103): while this file exists in the
    # sessions root the setup dies here, before the listener is
    # adopted - the test contract for a setup failure, standing in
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
    my $block_file = File::Spec->catfile( $cfg->{paths}->sessions_root, 'ws-setup-block' );
    if ( -e $block_file ) {
        my $seconds = 10;
        if ( open my $bf, '<', $block_file ) {
            my $content = do { local $/; <$bf> };
            close $bf;
            $seconds = $1 + 0 if defined $content && $content =~ /(\d+(?:\.\d+)?)/;
        }
        Time::HiRes::sleep($seconds) if $seconds > 0;
    }
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::SkillDispatcher;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::Config;
    # Named in its own right, not left to arrive transitively:
    # _command_env_overlay localises the EnvAudit inventory in
    # this interpreter, and a local on a package that was never
    # loaded here would isolate nothing.
    require Developer::Dashboard::EnvAudit;
    require File::Temp;

    my $paths       = $cfg->{paths};
    my $collectors  = Developer::Dashboard::Collector->new( paths => $paths );
    my $sessions    = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $dispatcher  = Developer::Dashboard::SkillDispatcher->new( paths => $paths );
    my $auth        = Developer::Dashboard::Auth->new(
        paths => $paths,
        files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    );
    my $config       = Developer::Dashboard::Config->for_paths($paths);
    my $web_settings = $config->web_settings;
    my $sans = $web_settings->{ssl_subject_alt_names} || [];
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::Prompt;
    require Developer::Dashboard::Web::App;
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
    # A generation cancelled while its setup was still running -
    # start() has already reported the failure or the timeout,
    # cancelled this context and closed the listener - must never
    # adopt: the raw descriptor may have been reused since the
    # close. The setup returns no state, and the supervisor reads
    # that as this generation's exit (see _serve).
    return undef
      if Developer::Dashboard::GoRoutine::context( err => $cfg->{ctx_run} );
    my $listener;
    if ( defined $cfg->{listener_fd} ) {
        $listener = IO::Socket::INET->new_from_fd( $cfg->{listener_fd}, 'r+' )
          or die "Unable to adopt the websocket listener: $!\n";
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
    $cfg->{port} = $listener->sockport;
    $listener->blocking(0);

    # Issue 547: the one TLS context every accept reuses, built
    # here, inside the serving routine's own interpreter, from
    # the pair start() proved before the bind. Never in start():
    # a Net::SSLeay context is a raw pointer, and no raw pointer
    # crosses the clone into this routine. Never per accept
    # either: the pair is proven at start and again here, and
    # no accept reads it from disk, so a pair deleted or
    # rotated after the start changes
    # nothing for the connections this listener serves - the
    # new pair is a restart's, proven at that start as this one
    # was. A pair that will not load here (deleted between the
    # proof and this setup is the shape) is a setup failure
    # naming the certificate, never a listener that closes
    # every client in silence.
    my $ssl_context;
    if ( $cfg->{ssl} ) {
        ( $ssl_context ) = _prove_ssl_pair(
            $cfg->{ssl_cert_file}, $cfg->{ssl_key_file}, $cfg->{ssl_cert_digest} );
    }

    return {
        ssl_context => $ssl_context,
        tls_failures => 0,        # failed TLS upgrades and handshakes, counted
        handshake_refusals => 0,  # connections past the handshake cap, counted
        serving_port => $cfg->{serving_port},
        listener_port => $listener->sockport,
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
        # boundary, and the supervisor's restart leaves again, so
        # serving is held down until the file is removed. It is the
        # test contract for the supervision behaviour, and an
        # operator's brake besides.
        force_exit => File::Spec->catfile( $paths->sessions_root, 'ws-force-exit' ),
    };
}

# _serve_loop($cfg, $state)
# The event loop over the state _serve_setup built: accepts
# connections, performs handshakes, parses frames, routes
# subscriptions, polls producers and reaps idle identities, in
# short select slices so the run context is serviced between
# slices.
# Input: configuration hash reference and serving state.
# Output: nothing.
sub _serve_loop {
    my ( $cfg, $state ) = @_;
    my $collectors = $state->{collectors};
    my $sessions   = $state->{sessions};
    my $dispatcher = $state->{dispatcher};
    my $listener   = $state->{listener};

    while (1) {
        last if $cfg->{control_pipe} && Developer::Dashboard::GoRoutine::stdin_eof();
        last if Developer::Dashboard::GoRoutine::context( err => $cfg->{ctx_run} );
        last if -e $state->{force_exit};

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
        _guard( 'tls handshake', sub { _advance_tls_clients( $cfg, $state ) } );
        _guard( 'tls pending', sub { _read_tls_pending( $cfg, $state, $collectors, $sessions, $dispatcher ) } );
        _guard( 'flush pending', sub { _flush_pending($state) } );
        _guard( 'session sweep', sub { _sweep_session_bound( $cfg, $state ) } );
        _guard( 'producer tick', sub { _tick_producers( $cfg, $state, $collectors ) } );
        _guard( 'idle reap',     sub { _reap_idle( $cfg, $state ) } );
        _guard( 'handshake reap', sub { _reap_handshakes( $cfg, $state ) } );
        _guard( 'liveness',      sub { _tick_liveness( $cfg, $state ) } );
        if ( $state->{dirty} ) {
            # The dirty flag clears only on a publish the channel
            # accepted: a dropped snapshot leaves the registry owed,
            # and the next pass re-publishes the current state, so
            # the latest state cannot be lost to a full channel.
            my $published;
            _guard( 'registry publish', sub { $published = _publish_registry( $cfg, $state ) } );
            $state->{dirty} = 0 if $published;
        }
    }

    # Shutdown: close every client, terminate every command producer
    # with the reaper's escalation (TERM, the one-second interval,
    # then KILL for whatever has not exited), release the listener
    # duplicate, and publish the empty registry. A producer whose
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
    for my $producer ( _all_producers($state) ) {
        if ( !_close_producer_files($producer) ) {
            push @failures, 'producer result channel file cleanup remains pending';
        }
    }
    _report_stop_failure( $cfg, $_ ) for @failures;
    for my $client ( values %{ $state->{clients} } ) {
        _close_client_socket( $client->{sock} );
    }
    $state->{clients}     = {};
    $state->{ssl_context} = undef;
    close $listener;

    # Issue 479: an empty registry is a stopped claim. Where
    # the teardown refused, threw or left anyone standing, the
    # record stands as it was and nothing publishes it away;
    # stop() dies over the channel's verdict beside it.
    if ( !@failures && !$cfg->{stop_failure} ) {
        $state->{producers} = {};
        $state->{dying}     = [];
        _publish_registry( $cfg, $state );
    }
    return;
}

# _teardown_serving_state($cfg, $state)
# Retries generation cleanup after an unexpected serving-loop exception.
# Inputs are the serving configuration and one generation's state. Output is
# an array reference of visible failures; an empty array confirms cleanup.
sub _teardown_serving_state {
    my ( $cfg, $state ) = @_;
    die "WebSocket serving teardown configuration must be a hash reference\n"
      if ref $cfg ne 'HASH';
    die "WebSocket serving teardown state must be a hash reference\n"
      if ref $state ne 'HASH';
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
    for my $producer ( _all_producers($state) ) {
        my $released;
        my $closed = eval { $released = _close_producer_files($producer); 1 };
        if ( !$closed || !$released ) {
            my $error = $@ || 'unknown producer file cleanup error';
            $error = 'result channel file cleanup remains pending' if $closed && !$released;
            chomp $error;
            push @failures, "the producer files could not be closed: $error";
        }
    }
    for my $client ( values %{ $state->{clients} || {} } ) {
        my $closed = eval { _close_client_socket( $client->{sock} ); 1 };
        if (!$closed) {
            my $error = $@ || 'unknown client cleanup error';
            chomp $error;
            push @failures, "a WebSocket client could not be closed: $error";
        }
    }
    $state->{clients}     = {};
    $state->{ssl_context} = undef;
    if ( $state->{listener} ) {
        close $state->{listener}
          or push @failures, "the WebSocket listener could not be closed: $!";
        $state->{listener} = undef;
    }
    if ( !@failures && !$cfg->{stop_failure} ) {
        $state->{producers} = {};
        $state->{dying}     = [];
        my $published = eval { _publish_registry( $cfg, $state ); 1 };
        if (!$published) {
            my $error = $@ || 'unknown registry publication error';
            chomp $error;
            push @failures, "the empty producer registry could not be published: $error";
        }
    }
    return \@failures;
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
# _note_counted($state, $key, $what)
# Issue 547: counts one refused or failed connection event in
# the serving state and logs it with its running count - the
# first, and every 64th after it, so a run of plain clients
# against the TLS listener, or of connections past the
# handshake cap, is on the record without the log carrying a
# line per connection. Nothing here closes in silence.
# Input: serving state, the counter's key and what happened.
# Output: nothing.
sub _note_counted {
    my ( $state, $key, $what ) = @_;
    my $count = ++$state->{$key};
    warn "websocket serving: $what (count $count)\n"
      if $count == 1 || $count % 64 == 0;
    return;
}

sub _accept_clients {
    my ( $cfg, $state ) = @_;
    # The existing plain-WebSocket cap remains MAX_CLIENTS.
    # TLS also counts its in-progress TLS phase against
    # MAX_HANDSHAKE_CLIENTS, apart from open clients. Count
    # before the loop and carry it through the backlog so a
    # bulk accept cannot jump either cap in one call.
    my $handshaking = grep {
        ( $_->{phase} // '' ) eq 'handshake'
          || ( $cfg->{ssl} && ( $_->{phase} // '' ) eq 'tls' )
    } values %{ $state->{clients} };
    my $handshake_limit = $cfg->{ssl} ? MAX_HANDSHAKE_CLIENTS : MAX_CLIENTS;
    while ( my $sock = $state->{listener}->accept ) {
        if ( $handshaking >= $handshake_limit ) {
            close $sock;
            _note_counted( $state, 'handshake_refusals',
                'a connection was refused at accept: the handshake cap of '
                  . $handshake_limit . ' stands full' )
              if $cfg->{ssl};
            next;
        }
        $handshaking++;
        $sock->blocking(0);
        my $peer = $sock->peerhost;
        my $fd   = fileno $sock;
        my $phase = 'handshake';
        if ( $cfg->{ssl} ) {
            # Issue 547: the accepted socket is upgraded in
            # place, handshake not started - the loop drives
            # it a slice at a time (see _advance_tls_clients),
            # so a plain client held open, or one that stalls
            # mid-ClientHello, wedges no other connection.
            require IO::Socket::SSL;
            # The setup's one context, reused: no certificate
            # or key is read from disk here.
            my $upgraded = IO::Socket::SSL->start_SSL(
                $sock,
                SSL_server         => 1,
                SSL_reuse_ctx      => $state->{ssl_context},
                SSL_startHandshake => 0,
            );
            if ( !$upgraded ) {
                close $sock;
                _note_counted( $state, 'tls_failures',
                    'a TLS upgrade failed at accept and the connection was closed: '
                      . ( IO::Socket::SSL::errstr() || 'no reason given' ) );
                next;
            }
            $phase = 'tls';
        }
        $state->{clients}{$fd} = {
            sock        => $sock,
            fd          => $fd,
            phase       => $phase,
            accepted_at => _monotonic_now(),
            in          => '',
            out         => '',
            cookie      => undef,
            peer        => $peer,
            # The one peer decision for this connection, taken at
            # accept time from the kernel-supplied address through
            # Auth's IP semantics, never the bind host: the
            # subscription gate consults it for every kind, and
            # send inherits its standing from the
            # subscription the decision admitted. An address that
            # could not be obtained is not loopback (fail closed).
            peer_is_loopback => $state->{auth}->ip_is_loopback($peer) ? 1 : 0,
            frag_opcode => undef,
            frag_data   => '',
            subs        => {},
            ended_subs  => {},
            last_sent_at => _monotonic_now(),
            # Issue 549: the last-received clock, stamped at
            # accept and on every frame, pong included.
            last_received_at => _monotonic_now(),
            last_ping_at     => undef,
            liveness_seq     => 0,
        };
    }
    return;
}

# _advance_tls_clients($cfg, $state)
# Issue 547: drives every connection still in its TLS
# handshake one non-blocking step. A handshake that completes
# joins the ordinary websocket handshake phase on the same
# socket; one that wants more bytes in either direction stands
# for the next slice, bounded by the same handshake reap as a
# stalled upgrade; one that fails - a plain client against
# the TLS listener is the staged case - is dropped on the
# usual path without taking the loop, or any other client,
# down with it.
# Input: configuration and serving state.
# Output: nothing.
sub _advance_tls_clients {
    my ( $cfg, $state ) = @_;
    return if !$cfg->{ssl};
    my @clients = grep { $_->{phase} eq 'tls' } values %{ $state->{clients} };
    for my $client (@clients) {
        my $done = $client->{sock}->accept_SSL;
        if ($done) {
            $client->{phase} = 'handshake';
            next;
        }
        my $want = $IO::Socket::SSL::SSL_ERROR;
        my $wants_read  = defined $want && $want == IO::Socket::SSL::SSL_WANT_READ();
        my $wants_write = defined $want && $want == IO::Socket::SSL::SSL_WANT_WRITE();
        next if $wants_read || $wants_write;
        _note_counted( $state, 'tls_failures',
            'a TLS handshake failed and the connection was dropped: '
              . ( defined $want && $want ne '' ? $want : 'no reason given' ) );
        _drop_client( $cfg, $state, $client );
    }
    return;
}

# _read_tls_pending($cfg, $state, $collectors, $sessions, $dispatcher)
# Issue 547: decrypted bytes can stand in a TLS socket's own
# buffer while its descriptor reads quiet, so select alone
# would leave a whole frame waiting for traffic that may
# never come. Every established TLS client holding pending
# bytes is read once a slice on the ordinary read path.
# The filter is every phase past 'tls', deliberately, not
# 'open' alone (Q review asked): in an ssl server a
# 'handshake' client has completed its TLS handshake on the
# same upgraded socket - _advance_tls_clients moves it there
# - and its websocket upgrade request can stand whole in the
# TLS record buffer, sent in the same flight, while the
# descriptor reads quiet. Draining only 'open' clients would
# leave that upgrade waiting for traffic that may never come,
# until the handshake reap drops a client that did
# everything right. There is no plain socket in an ssl
# server's client table to mask: every accept is upgraded
# before it is recorded, or dropped.
# Input: configuration, serving state and the worker-side
#        helpers the read path carries.
# Output: nothing.
sub _read_tls_pending {
    my ( $cfg, $state, $collectors, $sessions, $dispatcher ) = @_;
    return if !$cfg->{ssl};
    my @clients = grep { $_->{phase} ne 'tls' } values %{ $state->{clients} };
    for my $client (@clients) {
        next if !$state->{clients}{ $client->{fd} };
        my $sock = $client->{sock};
        next if !( $sock->can('pending') && $sock->pending );
        _read_client( $cfg, $state, $sock, $collectors, $sessions, $dispatcher );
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
    # A connection still in its TLS handshake is the TLS
    # step's to drive; its bytes are not websocket bytes yet.
    return if $client->{phase} eq 'tls';
    my $chunk  = '';
    my $n      = sysread( $sock, $chunk, 16_384 );
    if ( !defined $n ) {
        # A would-block read is transient, never a death: a
        # TLS socket can read quiet at the record layer while
        # its descriptor stood readable, and dropping it
        # there would kill live connections at random.
        my $errno = $! + 0;
        return if $errno == Errno::EAGAIN() || $errno == Errno::EWOULDBLOCK();
        _drop_client( $cfg, $state, $client );
        return;
    }
    if ( $n == 0 ) {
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
# key, and a plain 400 otherwise. Before the upgrade, Host must be a
# trusted local alias and any explicit Host port must name this
# companion's listener. Origin or Referer must name a trusted local
# alias at the public HTTP or HTTPS serving port. Duplicate authority
# headers and malformed explicit ports are refused. Requests carrying
# neither Origin nor Referer are non-browser clients. The session
# cookie is remembered for the subscription gate. A full client cap
# is refused before the 101 response.
# Input: configuration, serving state and the client record (its
#        in-buffer holds the request head; any bytes past the head
#        stay buffered as frame bytes).
# Output: nothing.
sub _answer_handshake {
    my ( $cfg, $state, $client ) = @_;
    my $end = index( $client->{in}, "\r\n\r\n" );
    my $head = substr( $client->{in}, 0, $end );
    $client->{in} = substr( $client->{in}, $end + 4 );
    my ( %headers, %header_count );
    for my $line ( split /\r\n/, $head ) {
        my $colon = index( $line, ':' );
        next if $colon < 1;
        my $name = substr( $line, 0, $colon );
        my $value = substr( $line, $colon + 1 );
        $value =~ s/\A[ \t]+//;
        my $key_name = lc $name;
        $header_count{$key_name}++;
        $headers{$key_name} = $value;
    }
    $client->{cookie}  = $headers{cookie};
    $client->{referer} = $headers{referer};
    my $key = $headers{'sec-websocket-key'};
    my $upgrade = lc( $headers{upgrade} // '' );
    if ( !defined $key || $key eq '' || $upgrade !~ /websocket/ ) {
        $client->{out} .= "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n";
        _flush_client( $state, $client );
        my $fd = $client->{fd};
        _close_client_socket( $client->{sock} );
        delete $state->{clients}{$fd} if defined $fd;
        return;
    }
    for my $authority_header (qw(host origin referer)) {
        if ( ( $header_count{$authority_header} || 0 ) > 1 ) {
            _refuse_handshake( $state, $client, "duplicate $authority_header header" );
            return;
        }
    }
    my $host = $headers{host};
    if ( defined $host && $host ne '' ) {
        $host =~ s/\A[ \t]+|[ \t]+\z//g;
        my $host_parts = authority_parts($host);
        if ( !$host_parts ) {
            _refuse_handshake( $state, $client, 'malformed Host authority' );
            return;
        }
        if ( !$host_parts->{valid} ) {
            _refuse_handshake( $state, $client, 'malformed Host port' );
            return;
        }
        if ( !$state->{auth}->host_is_local_alias(
            host                 => $host,
            extra_loopback_hosts => $state->{sans},
        ) ) {
            _refuse_handshake( $state, $client, 'untrusted Host' );
            return;
        }
        if ( $host_parts->{has_port}
            && ( !defined $state->{listener_port}
                || $host_parts->{port} != $state->{listener_port} ) )
        {
            _refuse_handshake( $state, $client, 'Host port does not match WebSocket listener' );
            return;
        }
    }
    my ( $source, $source_kind ) = _browser_source( \%headers );
    if ( $source ne '' && !defined $state->{serving_port} ) {
        _refuse_handshake( $state, $client, 'serving port is unavailable for browser source' );
        return;
    }
    if ( $source ne '' && !_source_is_same_site( $state, $source ) ) {
        _refuse_handshake( $state, $client, "cross-site $source_kind" );
        return;
    }
    my $open = grep { $_->{phase} eq 'open' } values %{ $state->{clients} };
    if ( $open >= MAX_CLIENTS ) {
        _note_counted( $state, 'handshake_refusals',
            'a connection was refused at handshake: the open-client cap of '
              . MAX_CLIENTS . ' stands full' );
        $client->{out} .=
            "HTTP/1.1 503 Service Unavailable\r\n"
          . "Content-Length: 0\r\n"
          . "Connection: close\r\n\r\n";
        _flush_client( $state, $client );
        _drop_client( $state->{cfg} || {}, $state, $client );
        return;
    }
    my $accept = encode_base64( sha1( $key . WS_GUID ), '' );
    $client->{out} .=
        "HTTP/1.1 101 Switching Protocols\r\n"
      . "Upgrade: websocket\r\n"
      . "Connection: Upgrade\r\n"
      . "Sec-WebSocket-Accept: $accept\r\n\r\n";
    $client->{phase} = 'open';
    $client->{last_received_at} = _monotonic_now();
    _flush_client( $state, $client );
    return;
}

# _refuse_handshake($state, $client, $cause)
# Answers a handshake with a named 403 refusal and closes the
# connection: the refusal names its cause and is flushed once
# before the close, so a peer not reading may never see it.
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
    _close_client_socket( $client->{sock} );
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

# _source_is_same_site($state, $source)
# Decides whether one Origin or Referer value names this dashboard.
# The source host must be a trusted local alias and its effective
# scheme port must equal the public web serving port. Host equality
# alone is not a trust path.
# Input: serving state and the source header value.
# Output: boolean true when the source is this dashboard's own.
sub _source_is_same_site {
    my ( $state, $source ) = @_;
    my $authority = source_authority($source);
    return 0 if !defined $authority;
    return 0 if !$state->{auth}->host_is_local_alias(
        host                 => $authority,
        extra_loopback_hosts => $state->{sans},
    );
    return 0 if !defined $state->{serving_port};
    my ($scheme) = ( $source // '' ) =~ /\A\s*([A-Za-z][A-Za-z0-9+.-]*):\/\//s;
    my %default_port = ( http => 80, ws => 80, https => 443, wss => 443 );
    return 0 if !defined $scheme || !exists $default_port{ lc $scheme };
    my $effective_port = effective_authority_port(
        $authority,
        $default_port{ lc( $scheme // '' ) },
    );
    return defined $effective_port && $effective_port == $state->{serving_port} ? 1 : 0;
}

# _resolve_serving_port($self, $settings)
# Resolves the public HTTP/HTTPS port used to judge browser source authorities.
# Input: WebSocket server object and its web settings hash reference.
# Output: a validated TCP port or undef when no valid source port is known.
sub _resolve_serving_port {
    my ( $self, $settings ) = @_;
    return valid_port( $self->{serving_port} ) if $self->{serving_port_explicit};
    my $environment_port = valid_port( $ENV{DEVELOPER_DASHBOARD_WEB_PORT} );
    return $environment_port if defined $environment_port;
    return valid_port( ref($settings) eq 'HASH' ? $settings->{port} : undef );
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

# _fail_frame_layer($cfg, $state, $client, $what)
# Issue 869: the loud end for a frame-layer protocol error.
# What stood before was a bare _drop_client: the peer saw a
# plain TCP close (1006 on its side, indistinguishable from a
# network failure) and the server recorded nothing. The ruling
# gives these errors the counted-drop shape the TLS seats
# already use: the drop is counted and logged through
# _note_counted, and the peer first receives a protocol close
# frame carrying 1002 through the bounded draining close, so
# the close is on the wire before the transport ends and
# nothing is routed on the way.
# A client whose output overflow is already latched keeps
# that ending: the same latch check the sibling loud closes
# make - the close is the latched 4002 d2-overflow at its
# server priority, not an ordinary 1002, and the counted
# line above still lands either way.
# Input: configuration, serving state, client record, and a
#        short statement of the error shape.
# Output: nothing.
sub _fail_frame_layer {
    my ( $cfg, $state, $client, $what ) = @_;
    _note_counted( $state, 'frame_errors',
        "a frame-layer protocol error ended the connection: $what" );
    my $overflow = $client->{overflow} ? 1 : 0;
    _begin_draining_close(
        $state, $client,
        $overflow ? 4002 : 1002,
        $overflow ? 'd2-overflow' : '',
        ( $state->{cfg} || {} )->{liveness_seconds},
        _monotonic_now(), $overflow );
    _flush_client( $state, $client );
    return;
}

# _consume_frames($cfg, $state, $client, $collectors, $sessions, $dispatcher)
# Parses and acts on every complete frame in the client's in-buffer:
# text messages go to the subscription router decoded once
# (issue 549; invalid UTF-8 closes with 1007, binary stays
# unjudged bytes), a close is
# answered with a close and drops the client, a ping is answered
# with a pong. Fragmented messages are accumulated until their
# final fragment. A frame-layer protocol error (a parser refusal,
# a fragmented message over the cap, a reserved opcode) ends
# loudly through _fail_frame_layer (issue 869).
# Input: configuration, serving state, client record, and the
#        worker-side helpers.
# Output: nothing.
sub _consume_frames {
    my ( $cfg, $state, $client, $collectors, $sessions, $dispatcher ) = @_;
    while (1) {
        my ( $consumed, $fin, $opcode, $payload ) = _parse_frame( $client->{in} );
        last if !defined $consumed;
        if ( $consumed < 0 ) {    # beyond the payload cap, or a protocol error
            _fail_frame_layer( $cfg, $state, $client,
                'a frame failed strict parsing (an RSV bit set, an unmasked frame, a non-minimal length, a declared payload over the cap, or a fragmented or oversized control frame)' );
            return;
        }
        substr( $client->{in}, 0, $consumed ) = '';
        $client->{last_received_at} = _monotonic_now();
        if ( $opcode == 8 ) {     # close
            if ( $client->{overflow} ) {
                _begin_draining_close(
                    $state, $client, 4002, 'd2-overflow',
                    ( $state->{cfg} || {} )->{liveness_seconds},
                    _monotonic_now(), 1 );
                _flush_client( $state, $client );
                return;
            }
            if ( length($payload) == 1 ) {
                _begin_draining_close(
                    $state, $client, 1002, '',
                    ( $state->{cfg} || {} )->{liveness_seconds},
                    _monotonic_now() );
                _flush_client( $state, $client );
                return;
            }
            my $code = length($payload) >= 2
              ? unpack( 'n', substr( $payload, 0, 2 ) )
              : undef;
            my $reason = defined $code ? substr( $payload, 2 ) : $payload;
            if ( defined $code
                && !( ( $code >= 1000 && $code <= 1014
                        && $code != 1004 && $code != 1005 && $code != 1006 )
                    || ( $code >= 3000 && $code <= 4999 ) ) ) {
                _begin_draining_close(
                    $state, $client, 1002, '',
                    ( $state->{cfg} || {} )->{liveness_seconds},
                    _monotonic_now() );
                _flush_client( $state, $client );
                return;
            }
            if ( length $reason ) {
                my $checked_reason = $reason;
                my $valid_reason = eval {
                    Encode::decode( 'UTF-8', $checked_reason, Encode::FB_CROAK() );
                    1;
                };
                if ( !$valid_reason ) {
                    _begin_draining_close(
                        $state, $client, 1007, '',
                        ( $state->{cfg} || {} )->{liveness_seconds},
                        _monotonic_now() );
                    _flush_client( $state, $client );
                    return;
                }
            }
            _begin_draining_close(
                $state, $client, $code, $reason,
                ( $state->{cfg} || {} )->{liveness_seconds},
                _monotonic_now() );
            _flush_client( $state, $client );
            return;
        }
        if ( $opcode == 9 ) {     # ping
            _queue_frame( $client, 10, $payload );
            next;
        }
        next if $opcode == 10;    # pong: the stamp above is its whole job
        if ( $opcode == 0 || $opcode == 1 || $opcode == 2 ) {
            # Issue 752, RFC 6455 section 5.4: fragmentation state
            # is judged before anything accumulates. A continuation
            # with no message in progress, and a new data frame
            # while a fragmented message is incomplete (control
            # frames above may still interleave), are protocol
            # errors whatever the FIN bit, payload or emptiness:
            # 1002 close in the 1007 shape, flushed first, client
            # dropped, nothing routed and no partial discarded
            # silently.
            if (   ( $opcode == 0 && !defined $client->{frag_opcode} )
                || ( $opcode != 0 && defined $client->{frag_opcode} ) )
            {
                # Issue 869: this seat ends loudly through
                # _fail_frame_layer, like the other frame-layer
                # errors - the counted line lands, and a latched
                # output overflow keeps its 4002 d2-overflow close
                # at its server priority instead of an ordinary
                # 1002. The draining close inside it keeps the
                # protocol close behind pending output until it
                # drains or the shared bound passes (issue 752),
                # stops reads and routing at once, and avoids an
                # abnormal 1006 drop on EAGAIN.
                _fail_frame_layer( $cfg, $state, $client,
                    $opcode == 0
                    ? 'a continuation frame arrived with no fragmented message in progress'
                    : 'a data frame arrived while a fragmented message was incomplete' );
                return;
            }
            if ( $opcode != 0 ) {
                $client->{frag_opcode} = $opcode;
                $client->{frag_data}   = '';
            }
            if ( length( $client->{frag_data} ) + length($payload) > MAX_FRAME_PAYLOAD ) {
                _fail_frame_layer( $cfg, $state, $client,
                    'a fragmented message grew past the payload cap' );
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
                # Once output overflow is latched, queued output
                # has already been refused and its loss is the
                # terminal condition. Do not let a later invalid
                # text frame in this read downgrade that signal to
                # 1007; retain 1007 when no output was lost.
                my $overflow = $client->{overflow} ? 1 : 0;
                _begin_draining_close(
                    $state, $client,
                    $overflow ? 4002 : 1007,
                    $overflow ? 'd2-overflow' : '',
                    ( $state->{cfg} || {} )->{liveness_seconds},
                    _monotonic_now(), $overflow );
                _flush_client( $state, $client );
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
            _fail_frame_layer( $cfg, $state, $client,
                "a frame carried the reserved opcode $opcode" );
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
    # Issue 752: RFC 6455 requires the minimal length encoding,
    # so a length a shorter form can hold is a frame error in
    # this seat, like RSV or a missing mask. The parser only
    # reports the error; the caller answers it with the 1002
    # protocol close (issue 869, _fail_frame_layer).
    if ( $length == 126 ) {
        return if length $buffer < $offset + 2;
        $length = unpack 'n', substr( $buffer, $offset, 2 );
        return -1 if $length < 126;
        $offset += 2;
    }
    elsif ( $length == 127 ) {
        return if length $buffer < $offset + 8;
        my ( $hi, $lo ) = unpack 'NN', substr( $buffer, $offset, 8 );
        return -1 if $hi;
        $length = $lo;
        return -1 if $length < 65_536;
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
    $client->{last_sent_at} = _monotonic_now();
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
# refusal_kind of "subscription", "send" or "session_revoked")
# for a refusal, and
# "closing" for the frame that ends a run - so a client tells
# protocol signals from output by the field, never by the
# payload text. Producer frames carry a server run_id so a
# delayed frame from an earlier run cannot confirm a later
# declaration of the same spelling. Extra fields arrive as
# key/value pairs and are merged into the envelope.
# Input: subscription string form, the payload value, and any
#        extra envelope fields.
# Output: the envelope as JSON text.
sub _envelope {
    my ( $identity, $payload, %extra ) = @_;
    return json_encode( { identity => $identity, payload => $payload, %extra } );
}

# _producer_run_id($cfg)
# Builds a producer run id that stays unique across server starts.
# Input: serving configuration with optional server_id and
#        server_generation fields.
# Output: a text id containing the process nonce, server identity,
#         generation, worker process id, and local producer sequence.
sub _producer_run_id {
    my ($cfg) = @_;
    my $server_id = defined $cfg->{server_id} ? $cfg->{server_id} : 'server';
    my $generation = defined $cfg->{server_generation}
      ? $cfg->{server_generation} : 0;
    return join '-', $WEBSOCKET_PROCESS_NONCE, $server_id,
      $generation, $$, ++$NEXT_PRODUCER_RUN_ID;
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
    my ( $client, $identity, $message, %extra ) = @_;
    _queue_bounded_refusal( $client, $identity, $message,
        kind => 'refusal', refusal_kind => 'subscription', %extra );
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

# _begin_draining_close($state, $client, $code, $reason, $bound, $now, $server_priority)
# The one bounded close transition (issue 549), used for peer
# closes and for server liveness eviction (4001) and output
# overflow (4002), so all three drain through the same frame path.
# Only the server-owned cases may request priority; a peer's echoed
# 4001 or 4002 status never grants it. A plain socket close reads to
# the page as an ordinary network drop, and its replay would restart
# short-form commands that finished meanwhile, so the server code is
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
# Input: serving state, client record, a close code and reason (or
#        undef code and the raw close payload), drain bound in seconds,
#        current monotonic time, and a boolean that only server-owned
#        eviction or overflow closes may set to claim priority.
# Output: nothing.
sub _begin_draining_close {
    my ( $state, $client, $code, $reason, $bound, $now, $server_priority ) = @_;
    $server_priority = $server_priority ? 1 : 0;
    $bound = 45 if !defined $bound || $bound <= 0;
    # The draining phase is bounded by MAX_CLIENTS (issue 549
    # security scan), here at the one transition both loud
    # closes share, so neither the eviction nor the overflow
    # road can accumulate transports and retained backlogs past
    # it by repeated cycles. Server eviction and overflow closes
    # take priority over ordinary peer closes: a normal close cannot
    # evict a pending 4001 or 4002. At a mixed cap, any arrival evicts
    # the oldest ordinary drain first. A server-priority close at an
    # all-priority cap evicts the oldest priority drain; an ordinary
    # close at that cap is dropped immediately.
    my @draining = grep { ( $_->{phase} // '' ) eq 'draining' }
      values %{ $state->{clients} };
    while ( @draining >= MAX_CLIENTS ) {
        my @ordinary = grep { !$_->{drain_loud} } @draining;
        if ( !$server_priority && !@ordinary ) {
            _drop_client( $state->{cfg} || {}, $state, $client );
            return;
        }
        my ($oldest) = sort {
            ( $a->{drain_deadline} // 0 ) <=> ( $b->{drain_deadline} // 0 )
        } ( @ordinary ? @ordinary : @draining );
        _drop_client( $state->{cfg} || {}, $state, $oldest );
        @draining = grep { $_ != $oldest } @draining;
    }
    my $payload = defined $code ? pack( 'n', $code ) . ( $reason // '' ) : ( $reason // '' );
    $client->{out} .= _frame_bytes( 8, $payload );
    $client->{overflow}       = 0;
    $client->{phase}          = 'draining';
    $client->{drain_loud}     = $server_priority;
    $client->{drain_deadline} = $now + $bound;
    $client->{in}             = '';
    # A draining connection only needs its pending output. An
    # unfinished fragmented message can hold up to the whole
    # 4 MiB inbound cap, so release its payload and opcode at
    # the transition while the close reply drains.
    $client->{frag_opcode}    = undef;
    $client->{frag_data}      = '';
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
    return if !$state->{clients}{ $client->{fd} };
    if ( $client->{overflow} ) {
        # Only a client still standing can drain; one already
        # dropped has no transport left to be loud on.
        return if !$state->{clients}{ $client->{fd} };
        _begin_draining_close(
            $state, $client, 4002, 'd2-overflow',
            ( $state->{cfg} || {} )->{liveness_seconds},
            _monotonic_now(), 1 );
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
    my $now  = _monotonic_now();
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
        my $application_beat = $beat > 15 ? 15 : $beat;
        if ( $bound > 0 && defined $received && $now - $received >= $bound ) {
            # The eviction is distinguishable on the wire
            # (issue 549): application code 4001 with reason
            # d2-liveness, through the shared draining close -
            # a trickling client can stand here with a backlog
            # pending, and the close must drain behind it, not
            # be lost with it.
            _begin_draining_close( $state, $client, 4001,
                'd2-liveness', $bound, $now, 1 );
            _flush_client( $state, $client );
            next;
        }
        if ( $application_beat > 0
            && defined $received
            && $now - $received >= $application_beat
            && ( !defined $client->{last_ping_at} || $now - $client->{last_ping_at} >= $application_beat ) )
        {
            $client->{last_ping_at} = $now;
            _queue_frame( $client, 9, '' );
            _flush_client( $state, $client );
            next if !$state->{clients}{ $client->{fd} };
            next if ( $client->{phase} // '' ) eq 'draining';
        }
        next if $application_beat <= 0
          || $now - ( $client->{last_sent_at} // $now ) < $application_beat;
        _queue_envelope( $client, 'ws:liveness',
            { seq => ++$client->{liveness_seq} } );
        _flush_client( $state, $client );
    }
    return;
}

# _session_for_client($sessions, $client)
# Reads the session identified by one client's cookie, making storage
# exceptions visible and returning no session so admission and rechecks
# both fail closed.
# Input: session store and client record.
# Output: session hash reference or undef.
sub _session_for_client {
    my ( $sessions, $client ) = @_;
    my $session = eval {
        $sessions->from_cookie( $client->{cookie},
            remote_addr => $client->{peer} );
    };
    if ($@) {
        my $error = $@;
        $error =~ s/[\r\n]+/ /g;
        warn "WebSocket session lookup failed; refusing the affected connection: $error\n";
        return;
    }
    return $session;
}

# _client_session_stands($state, $client)
# Rejudges one session-bound connection through the shared cookie lookup
# and account epoch check. A malformed stored expiry is a visible closed
# result instead of an exception that escapes the socket loop.
# Input: serving state and client record.
# Output: boolean.
sub _client_session_stands {
    my ( $state, $client ) = @_;
    my $session = _session_for_client( $state->{sessions}, $client );
    return 0 if !$session;
    return $state->{auth}->session_stands($session) ? 1 : 0;
}

# _drop_revoked_client($cfg, $state, $client)
# Ends one session-bound connection whose login no longer stands, named in
# the vocabulary the wire already has (issue 573): one refusal envelope with
# refusal_kind "session_revoked" under an identity the connection held.
# It removes the client from every producer immediately, then drains the
# refusal through the bounded transport path. EAGAIN and partial writes keep
# remaining bytes for later slices; the deadline drops a peer that never
# reads. An already-draining client keeps its queued close frame and
# priority; revocation shortens that existing deadline without restarting it
# or appending a second refusal after the close. Where delivered, the bridge
# takes the ordinary subscription-refusal
# road. No command output is queued after the refusal.
# Input: configuration, serving state, client record, and an optional remaining
#        budget in seconds or absolute monotonic deadline.
# Output: nothing.
sub _drop_revoked_client {
    my ( $cfg, $state, $client, $remaining_bound ) = @_;
    if ( ( $client->{phase} // '' ) eq 'draining' ) {
        # Preserve the close already queued by the earlier drain. It may
        # carry a priority overflow or liveness status; replacing or
        # discarding it here would turn a classified close into a bare
        # disconnect. Revocation only shortens its deadline, never extends
        # an earlier close budget or restarts the queued frame.
        my $now = _monotonic_now();
        my $remaining_drain = ref($remaining_bound) eq 'HASH'
          ? $remaining_bound->{deadline} - $now
          : $remaining_bound;
        my $drain_bound = defined $remaining_drain ? $remaining_drain : 9;
        $drain_bound = 0 if $drain_bound < 0;
        my $liveness_bound = ( $state->{cfg} || {} )->{liveness_seconds};
        $drain_bound = $liveness_bound
          if defined $liveness_bound && $liveness_bound > 0 && $liveness_bound < $drain_bound;
        my $revocation_deadline = $now + $drain_bound;
        if ( $drain_bound <= 0
            || ( defined $client->{drain_deadline} && $client->{drain_deadline} <= $now ) ) {
            _drop_client( $cfg, $state, $client );
            return;
        }
        $client->{drain_deadline} = $revocation_deadline
          if !defined $client->{drain_deadline}
          || $revocation_deadline < $client->{drain_deadline};
        return;
    }
    my ($held) = sort keys %{ $client->{subs} };
    my $identity = $held // $client->{session_bound_identity};
    if ( defined $held && $state->{producers}{$held} ) {
        $identity = _envelope_form( $state->{producers}{$held} );
    }
    if ( defined $identity && $identity ne '' ) {
        _queue_envelope( $client, $identity,
            'Session revoked: the helper login is no longer valid - this connection is closed',
            kind => 'refusal', refusal_kind => 'session_revoked' );
    }
    # The session sweep supplies the remaining budget after accounting for
    # its actual delay. A direct send check uses the full 9-second drain
    # budget because it detects revocation synchronously. A shorter configured
    # liveness interval still wins; it never expands the security deadline.
    my $now = _monotonic_now();
    my $remaining_drain = ref($remaining_bound) eq 'HASH'
      ? $remaining_bound->{deadline} - $now
      : $remaining_bound;
    my $drain_bound = defined $remaining_drain ? $remaining_drain : 9;
    if ( $drain_bound <= 0 ) {
        # The absolute sweep deadline has elapsed. Queue the close behind
        # the refusal and make one final nonblocking write attempt, without
        # retaining the transport beyond its security bound.
        _begin_draining_close( $state, $client, undef, '', 0.001, $now, 0 );
        _flush_client( $state, $client );
        _drop_client( $cfg, $state, $client );
        return;
    }
    my $liveness_bound = ( $state->{cfg} || {} )->{liveness_seconds};
    $drain_bound = $liveness_bound
      if defined $liveness_bound && $liveness_bound > 0 && $liveness_bound < $drain_bound;
    my ( $close_code, $close_reason, $server_priority ) = ( undef, '', 0 );
    if ( $client->{overflow} ) {
        ( $close_code, $close_reason, $server_priority ) = ( 4002, 'd2-overflow', 1 );
    }
    _begin_draining_close( $state, $client, $close_code, $close_reason,
        $drain_bound, $now, $server_priority );
    _flush_client( $state, $client );
    return;
}

# _sweep_session_bound($cfg, $state)
# The bounded revocation sweep (issue 573), about once a second inside the
# serving loop and before the producer tick, so a connection admitted once
# keeps neither output nor send past rotation, removal, logout, revoke or
# expiry, well inside the pinned 10-second bound. Session-bound clients
# only: a loopback-exempt connection, and one no subscription has
# admitted yet, is never swept, and the
# judgement is per client, so another user, and a second session of the
# same user, stream on untouched.
# Input: configuration and serving state.
# Output: nothing.
sub _sweep_session_bound {
    my ( $cfg, $state ) = @_;
    my $now = _monotonic_now();
    my $previous_sweep = $state->{session_sweep_at} // 0;
    return if $now - $previous_sweep < 1;
    $state->{session_sweep_at} = $now;
    my $revocation_deadline = $previous_sweep > 0 ? $previous_sweep + 10 : $now + 10;
    # A snapshot list, never the hash itself: dropping a client deletes
    # its entry, and mutating a hash while iterating it can skip or
    # revisit entries - a revoked connection left standing by the sweep
    # that exists to end it.
    my @clients = values %{ $state->{clients} };
    for my $client (@clients) {
        next if !$client->{session_bound};
        next if _client_session_stands( $state, $client );
        _drop_revoked_client( $cfg, $state, $client, { deadline => $revocation_deadline } );
    }
    return;
}
# _close_client_socket($sock)
# Closes one client socket for certain. A plain close on a
# non-blocking IO::Socket::SSL socket is not a close: its
# fast shutdown answers "try again" when the TLS shutdown
# would block (WANT_READ or WANT_WRITE), and close() returns
# without closing the underlying socket, leaving the
# descriptor and the TLS object standing into interpreter
# teardown - on Windows that teardown is where a serving
# routine can wedge the whole process exit (proof 1014:
# every t/1174 cell passed, then no exit for three minutes).
# The socket is shut down at the transport first, then the
# TLS layer is closed with no shutdown negotiation, so the
# descriptor is released in this slice, every time. The
# standing shutdown never sent a websocket close frame
# either, so no peer-visible contract changes.
# Input: the client socket.
# Output: nothing.
sub _close_client_socket {
    my ($sock) = @_;
    return if !$sock;
    if ( $sock->isa('IO::Socket::SSL') ) {
        eval { shutdown( $sock, 2 ) };
        eval { $sock->close( SSL_no_shutdown => 1 ) };
        return;
    }
    close $sock;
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
    _close_client_socket( $client->{sock} );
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
# A cancelled hook producer holds its named identity until its worker and
# descendant termination targets settle, so a new argument set cannot start a
# competing hook worker in that window.
# ---------------------------------------------------------------------

# _route_subscription($cfg, $state, $client, $raw, $collectors, $sessions, $dispatcher)
# Answers one subscription message: a named refusal frame for a
# malformed subscription, a failed security gate, an unknown
# collector or an unknown command; otherwise the client joins the
# identity's producer (created on first subscription). The security
# gate (issue 573, cell 85): the peer decides, never the bind host
# and never the kind. A loopback peer is exempt for every kind on
# every bind (the exemption follows the peer, decided once at
# accept time from the kernel-supplied address), and a
# non-loopback peer must present the helper-login session for
# every subscription on every bind - a specific LAN address, a
# 0.0.0.0 wide bind and any other spelling alike, collector and
# all-collectors streams included, so revocation can cut every
# stream a non-loopback peer holds.
# Input: configuration, serving state, client record, the raw
#        subscription string, and the worker-side helpers.
# Output: nothing.
sub _route_subscription {
    my ( $cfg, $state, $client, $raw, $collectors, $sessions, $dispatcher ) = @_;
    my $declaration_id;
    # The bridge marks only a redeclaration whose producer identity
    # must be correlated with its acceptance. Strip this control prefix
    # before parsing the unchanged subscription identity and arguments.
    if ( defined $raw && $raw =~ s/\Ad2-declare ([0-9]{1,20}) // ) {
        $declaration_id = $1;
    }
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
        my $rest = $1;
        # Issue 573: a session-bound connection is rechecked synchronously
        # before a send, so input after a revocation is refused at once and
        # never waits for the sweep to reach the command.
        if ( $client->{session_bound} && !_client_session_stands( $state, $client ) ) {
            _drop_revoked_client( $cfg, $state, $client );
            return;
        }
        _handle_send( $cfg, $state, $client, $rest );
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
        my ($parsed) = _parse_subscription($target);
        if ( !$client->{subs}{$identity} ) {
            # The verb names the identity in the subscription
            # grammar the client used, but a command's held
            # identity is the registry form (ws:cmd:<skill>:<name>,
            # not ws:cmd@<dotted>), so resolve the string the way
            # a subscription resolves before judging whether this
            # connection holds it. Without this, leaving a command
            # subscription was refused by name and no idle clock
            # ever started for it while the connection stayed open.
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
        if ( $parsed && $parsed->{kind} eq 'cmd' && ( $parsed->{form} // '' ) eq 'colon' ) {
            my $withdrawn = 0;
            for my $pending ( values %{ $state->{producers} || {} } ) {
                next if ref $pending->{replacement_queue} ne 'ARRAY';
                my @keep;
                for my $request ( @{ $pending->{replacement_queue} } ) {
                    if ( $request->{client} && $request->{client} == $client
                        && $request->{parsed}
                        && $request->{parsed}{identity} eq $parsed->{identity} )
                    {
                        $withdrawn = 1;
                        next;
                    }
                    push @keep, $request;
                }
                $pending->{replacement_queue} = \@keep;
            }
            # A queued replacement is a separate request from any run
            # the client already holds. Withdrawing that queue entry must
            # not detach the standing subscription as a side effect.
            return if $withdrawn;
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
    if ( ( $parsed->{kind} eq 'attach'
          || ( $parsed->{kind} eq 'cmd' && $parsed->{command} ne 'd2.ws.status' ) )
        && _no_editor_now($cfg) )
    {
        _queue_subscription_refusal( $client, $parsed->{identity},
            'Subscription refused: dashboard is running in read-only no-editor mode' );
        _flush_client( $state, $client );
        return;
    }
    # The built-in status command's identity is canonicalised in
    # _cmd_identity, so the parse here already carries it.
    # The loopback exemption (item 92, completed by item 109, and
    # issue 573 cell 85): a subscription of any kind from a
    # loopback peer needs no helper-login session, on any bind -
    # the exemption follows the peer, not the kind, the decision
    # taken once at accept time from the kernel-supplied address
    # through Auth's IP semantics (127.0.0.0/8, ::1 and an
    # IPv4-mapped address as the IPv4 address it is) and carried
    # on the client record. The bind host is no part of it: this
    # gate once called only 0.0.0.0 wide open, so bound to one
    # specific LAN address a non-loopback peer streamed a
    # collector log and the all-collectors snapshot with no
    # session at all, and revocation could not cut what was never
    # admitted by session. Every non-loopback peer now goes
    # through the one session check for every kind on every bind,
    # and admission binds the connection to that login, so the
    # sweep cuts a collector stream exactly as a command one. An
    # address that could not be obtained is not loopback, so it
    # is gated, never exempt. The gate stands before any producer
    # lookup or creation, so a refused peer is told no collector
    # name, run or snapshot beside the refusal.
    if ( !$client->{peer_is_loopback} ) {
        my $session = _session_for_client( $sessions, $client );
        # Issue 573: the account as it stands now must hold the epoch
        # copied into the session at issue, judged by the one shared
        # Auth check; admission keeps the standing named refusal exactly,
        # so a revoked session is never told apart from no session.
        if ( !$session || !$state->{auth}->session_stands($session) ) {
            _queue_subscription_refusal( $client, $raw,
                'Subscription refused: the helper login is required before this subscription is accepted' );
            _flush_client( $state, $client );
            return;
        }
        $client->{session_bound}          = 1;
        $client->{session_bound_identity} = $raw;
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
            my %attempt_extra = defined $parsed->{attempt_id}
              ? ( attach_attempt_id => $parsed->{attempt_id} ) : ();
            _queue_subscription_refusal( $client, $raw,
                "Subscription refused: the attach for '$parsed->{name}' found no standing run",
                %attempt_extra );
            _flush_client( $state, $client );
            return;
        }
        $identity = $standing->{identity};
    }
    my $producer = $state->{producers}{$identity};
    if ( $producer
        && $producer->{kind} eq 'cmd'
        && $producer->{hook_pending}
        && $producer->{replacement_for}
        && ref $producer->{replacement_queue} eq 'ARRAY'
        && @{ $producer->{replacement_queue} }
        && ( $parsed->{form} // '' ) eq 'colon' )
    {
        push @{ $producer->{replacement_queue} },
          { parsed => { %{$parsed} }, raw => $raw, client => $client,
            ( defined $declaration_id ? ( declaration_id => $declaration_id ) : () ) };
        return;
    }
    if ( $parsed->{kind} eq 'cmd'
        && ( $parsed->{form} // '' ) eq 'colon' )
    {
        my ($pending_replacement) = grep {
            $_->{kind} eq 'cmd'
              && ( !defined($producer) || $_ != $producer )
              && $_->{hook_pending}
              && $_->{replacement_for}
              && !$_->{terminating_at}
              && ( $_->{form} // '' ) eq 'colon'
              && $_->{name} eq $parsed->{name}
              && $_->{command} eq $parsed->{command}
        } values %{ $state->{producers} };
        if ($pending_replacement) {
            push @{ $pending_replacement->{replacement_queue} },
              { parsed => { %{$parsed} }, raw => $raw, client => $client,
                ( defined $declaration_id ? ( declaration_id => $declaration_id ) : () ) };
            return;
        }
    }
    if ( $producer && $producer->{kind} eq 'cmd'
        && ( ( $producer->{hook_pending}
                && ( $producer->{hook_cancelled} || $producer->{terminating_at} ) )
            || ( $producer->{hook_cancelled} && $producer->{terminating_at} ) ) )
    {
        _queue_subscription_refusal( $client, $raw,
            "Subscription refused: command '$producer->{command}' hooks are stopping" );
        _flush_client( $state, $client );
        return;
    }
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
    if ( !$producer && $parsed->{kind} eq 'cmd' && ( $parsed->{form} // '' ) eq 'colon' ) {
        my $cancelled_run = _cancelled_named_command_run( $state, $parsed );
        if ($cancelled_run) {
            _queue_subscription_refusal( $client, $raw,
                "Subscription refused: command '$cancelled_run->{command}' hooks are stopping" );
            _flush_client( $state, $client );
            return;
        }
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
        $producer->{run_id} = _producer_run_id($cfg);
        $producer->{started_at} = time();
        $producer->{owner}      = _owner_label($client);
        $state->{producers}{$identity} = $producer;
        $state->{dirty} = 1;
        if ($replaced) {
            if ( $producer->{hook_pending} ) {
                $producer->{replacement_for} = $replaced;
            }
            else {
                _replace_id_run( $state, $replaced, $producer );
            }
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
    delete $producer->{hook_cancelled};
    $client->{subs}{$identity} = 1;
    $producer->{pending_attempts}{$fd} = $raw if $producer->{hook_pending};
    delete $client->{ended_subs}{$identity};
    if ( defined $declaration_id && $parsed->{kind} eq 'cmd' ) {
        _queue_envelope( $client, $parsed->{identity}, '',
            kind => 'declaration', declaration_id => $declaration_id,
            run_id => $producer->{run_id} );
    }
    if ( $producer->{kind} eq 'collector' && $producer->{fresh} ) {
        $producer->{fresh} = 0;
        _queue_envelope( $client, _envelope_form($producer), $_,
            kind => 'output', run_id => $producer->{run_id} )
          for @{ $producer->{recent} };
        _flush_client( $state, $client );
    }
    if ( $producer->{kind} eq 'collectors' ) {
        my $payload = _status_payload($state);
        my $using_cached_payload = 0;
        # Issue 548: a builder that yields nothing sends this
        # tab no snapshot at all, so the next truthful tick
        # owes everyone the whole truth, identical rows or not.
        if ( !$payload ) {
            $producer->{owed_snapshot} = 1;
            # A builder failure remains visible through its warning, but a
            # subscriber can still receive the last known truthful picture.
            # Keep the debt set so the next successful tick reconciles every
            # subscriber against the shared broadcast baseline.
            if ( ref( $producer->{last_payload} ) eq 'HASH' ) {
                $payload = $producer->{last_payload};
                $using_cached_payload = 1;
            }
        }
        if ($payload) {
            # Issue 548: the snapshot goes to the new client
            # alone, so it must not move the shared broadcast
            # baseline while other tabs stand on it. A row or
            # set that moved inside this tick second would
            # otherwise never be diffed for the tabs already
            # open. Convergence happens on the tick: the next
            # pass diffs against the baseline those tabs hold
            # and broadcasts the move to everyone. No broadcast
            # is made at subscription time. A lone subscriber
            # has no other tab to strand, so its snapshot is
            # the baseline, as before.
            # A tab subscribing inside an empty window is
            # the same wipe in subscription shape: sent the
            # empty snapshot while collectors stand
            # configured and the baseline holds real rows, it
            # would stand empty for ever when the builder
            # recovers with those rows unchanged, because
            # the tick diffs identical rows and broadcasts
            # nothing. It is sent the last truthful snapshot
            # instead, to itself alone; the baseline is
            # unmoved, so any row or set that moved inside
            # the window still diffs and broadcasts on the
            # recovering tick. An empty payload with no
            # baseline rows needs no cache: recovery is a
            # set change and broadcasts whole.
            my $rows = _payload_rows($payload);
            my $order = _payload_order($payload);
            if ( !keys %{$rows}
                && ( keys %{ $producer->{last_rows} } || $producer->{owed_snapshot} )
                && _collectors_visible_configured($state) )
            {
                my $cached = $producer->{last_payload};
                if ( ref($cached) eq 'HASH' && keys %{ _payload_rows($cached) } ) {
                    $payload = $cached;
                }
                else {
                    $payload = undef;
                    $producer->{owed_snapshot} = 1;
                }
            }
            elsif ( !$using_cached_payload && keys %{ $producer->{subscribers} } == 1 ) {
                $producer->{last_payload}  = $payload;
                $producer->{last_rows}     = $rows;
                $producer->{last_order}    = $order;
                $producer->{owed_snapshot} = 0;
            }
            elsif ( _rows_differ( $rows, $producer->{last_rows} )
                || _orders_differ( $order, $producer->{last_order} ) )
            {
                # The fresh snapshot stands ahead of the baseline
                # the open tabs hold. A row that moves back
                # inside this tick second is byte-identical to
                # the baseline at the tick, so a plain diff
                # would send nothing and strand this tab on the
                # transient row for ever. The tick therefore
                # owes one full broadcast of the next truthful
                # payload, whatever the diff says. The baseline
                # and its snapshot stay unmoved until that tick.
                $producer->{owed_snapshot} = 1;
            }
            if ($payload) {
                _stamp_output( $producer, json_encode($payload) );
                _queue_envelope( $client, _envelope_form($producer), $payload,
                    kind => 'output', run_id => $producer->{run_id} );
                _flush_client( $state, $client );
            }
        }
    }
    if ( $producer->{kind} eq 'cmd' && $producer->{internal_status} ) {
        my $values = _status_snapshot_values( $cfg, $state );
        _stamp_output( $producer,
            join( "\n", map { json_encode_with_options($_) } @$values ) );
        _queue_envelope( $client, _envelope_form($producer), $_,
            kind => 'output', run_id => $producer->{run_id} )
          for @$values;
        _flush_client( $state, $client );
    }
    return;
}

# _no_editor_now($cfg)
# Reads the current no-editor policy for new command subscriptions
# and send frames. Issue 862: the serving session's own flag,
# handed over at the companion's construction, is taken first -
# an explicit false included - because a session flag is not a
# saved setting and the saved setting cannot speak for the
# session; the server's config object is the fallback, so a live
# settings change still applies to a serve that named no flag.
# Input: server worker configuration hash reference containing a Config object.
# Output: boolean true when the current web policy is read-only.
sub _no_editor_now {
    my ($cfg) = @_;
    die 'WebSocket worker configuration must be a hash reference'
      if ref($cfg) ne 'HASH';
    return $cfg->{session_no_editor} ? 1 : 0
      if defined $cfg->{session_no_editor};
    my $config = $cfg->{config};
    die 'WebSocket worker configuration is missing its Config object'
      if !ref($config) || !$config->can('web_settings');
    my $settings = $config->web_settings;
    die 'WebSocket Config->web_settings must return a hash reference'
      if ref($settings) ne 'HASH';
    return $settings->{no_editor} ? 1 : 0;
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
        last_order    => [],
        last_payload  => undef,
        owed_snapshot => 0,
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
# receivers, and the hosting process's CPU and memory figures),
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
    my $summary = {
        server_uptime_seconds => $now - ( $state->{started_at} || $now ),
        live_subscriptions    => scalar keys %{ $state->{producers} },
        total_receivers       => $total_receivers,
        server_cpu_percent    => $server_cpu,
        server_memory_percent => $server_mem,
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
# report the hosting web process's pid and figures, as the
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
    my $invalid_status = _invalid_collector_status_record($host);
    if ( defined $invalid_status ) {
        warn "websocket status payload failed: $invalid_status";
        return undef;
    }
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

# _invalid_collector_status_record($host)
# Checks configured, visible collector records before the payload builder can
# repair a malformed derived status file and accidentally publish stale rows.
# Input: the serving Web::App host.
# Output: an explicit failure string for a malformed or unreadable record, or
#         undef when every relevant record is readable or genuinely absent.
sub _invalid_collector_status_record {
    my ($host) = @_;
    my $config = $host->{config};
    my $store = $host->{prompt} && $host->{prompt}{indicators};
    return if !$config || !$store || !$store->can('list_indicators')
      || !$store->can('page_header_items');
    return if !$config->can('indicator_collector_config_valid');
    my $valid = eval { $config->indicator_collector_config_valid };
    if ($@) {
        my $error = $@;
        chomp $error;
        return "cannot validate collector configuration: $error";
    }
    return if !$valid;
    my $jobs = eval { $config->indicator_collectors };
    if ($@) {
        my $error = $@;
        chomp $error;
        return "cannot load collector configuration: $error";
    }
    return if ref($jobs) ne 'ARRAY';
    my $paths = $store->{paths};
    return if !$paths || !$paths->can('indicators_roots');
    my $platform = $^O eq 'darwin' ? 'macos'
      : $^O eq 'MSWin32' ? 'windows'
      : $^O eq 'linux'   ? 'ubuntu'
      : undef;
    return if !defined $platform;
    for my $job ( @{$jobs} ) {
        next if ref($job) ne 'HASH' || !defined $job->{name} || $job->{name} eq '';
        my $indicator = $job->{indicator};
        my $record_name = ref($indicator) eq 'HASH'
          && defined $indicator->{name} && $indicator->{name} ne ''
          ? $indicator->{name}
          : $job->{name};
        my $visible_indicator = {
            %{ ref($indicator) eq 'HASH' ? $indicator : {} },
            name => $record_name,
        };
        my @visible = $store->page_header_items(
            indicators => [$visible_indicator],
            platform   => $platform,
        );
        next if !@visible;
        for my $root ( $paths->indicators_roots ) {
            my $file = File::Spec->catfile(
                $root, $record_name, 'status.json' );
            next if !-e $file;
            my $record = eval { $store->_read_indicator_file_uncached($file) };
            if ($@) {
                my $error = $@;
                chomp $error;
                return "cannot read indicator status for collector '$job->{name}': $error";
            }
            return "malformed indicator status for collector '$job->{name}'" if !$record;
            last;
        }
    }
    return;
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

# _payload_order($payload)
# Reads the visible collector order from a status payload snapshot.
# Input: status payload hash reference.
# Output: array reference of indicator names in rendered order.
sub _payload_order {
    my ($payload) = @_;
    return [ map { $_->{prog} // '' } @{ $payload->{array} || [] } ];
}

# _orders_differ($order, $baseline)
# Whether two rendered collector name sequences differ.
# Input: current and previously broadcast order array references.
# Output: true when display order changed.
sub _orders_differ {
    my ( $order, $baseline ) = @_;
    $baseline = [] if ref($baseline) ne 'ARRAY';
    return 1 if @{$order} != @{$baseline};
    for my $index ( 0 .. $#{$order} ) {
        return 1 if $order->[$index] ne $baseline->[$index];
    }
    return 0;
}

# _rows_differ($rows, $baseline)
# Whether two row maps differ in set or in any row's bytes
# (issue 548): the question a non-lone snapshot asks of the
# shared baseline before the tick owes everyone the whole
# truth again.
# Input: two name to row JSON hash references.
# Output: true when they differ.
sub _rows_differ {
    my ( $rows, $baseline ) = @_;
    return 1 if keys %{$rows} != keys %{$baseline};
    for my $name ( keys %{$rows} ) {
        return 1
          if !exists $baseline->{$name}
          || $rows->{$name} ne $baseline->{$name};
    }
    return 0;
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
# never mutated; the complete merged snapshot is returned because
# the companion's bootstrap environment is deliberately scrubbed
# and cannot supply unchanged parent values. No environment value is placed in
# the subscription identity or the status stream.
# Input: configuration, the dispatcher, skill name, command spec, and optional
# hook-result state to expose through RESULT channels, plus an optional command
# producer that takes ownership of any file-backed result channels.
# Output: overlay hash reference, or undef when the environment
# could not be loaded (the caller then does not spawn at all; the
# underlying error is deliberately not propagated, because it can
# carry values from the failing environment file).
sub _command_env_overlay {
    my ( $cfg, $dispatcher, $skill, $spec, $hook_result, $producer ) = @_;
    my @env_layers = @{ $spec->{env_skill_layers} || $spec->{skill_layers} || [] };
    my $overlay = eval {
        my %base = $dispatcher->skill_env(
            skill_name   => $skill,
            skill_path   => $spec->{skill_path},
            skill_layers => \@env_layers,
            command      => $spec->{command_name},
            result_state => ref($hook_result) eq 'HASH' ? $hook_result->{result_state} : undef,
        );
        my %server_environment = ref $cfg->{command_environment} eq 'HASH'
          ? %{ $cfg->{command_environment} }
          : %ENV;
        my %merged;
        {
            local %ENV = ( %server_environment, %base );
            local $ENV{DEVELOPER_DASHBOARD_ENV_AUDIT};
            local %Developer::Dashboard::EnvAudit::AUDIT;
            local @INC = @INC;
            Developer::Dashboard::Runtime::Result::set_current(
                ref($hook_result) eq 'HASH' && ref($hook_result->{result_state}) eq 'HASH'
                  ? $hook_result->{result_state} : {}
            );
            if ( ref($hook_result) eq 'HASH' && ref($hook_result->{last_result}) eq 'HASH' ) {
                Developer::Dashboard::Runtime::Result::set_last_result( $hook_result->{last_result} );
            }
            else {
                Developer::Dashboard::Runtime::Result::clear_last_result();
            }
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
            $out{$key} = $merged{$key};
        }
        # A service environment may contain channels left by a prior
        # command. Send an explicit value for every result channel so a
        # child cannot prefer stale inline data over a new file-backed result.
        for my $key (qw(RESULT RESULT_FILE LAST_RESULT LAST_RESULT_FILE)) {
            $out{$key} = defined $merged{$key} ? $merged{$key} : '';
        }
        if ( ref($producer) eq 'HASH' ) {
            my $owned_files = Developer::Dashboard::Runtime::Result::take_channel_files();
            push @{ $producer->{result_channel_files} ||= [] }, @{$owned_files};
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
# Resolves the dotted command, preflights its environment, and starts an
# owned hook worker with a bounded JSON request in a private file. Valid UTF-8
# paths stay text; other filesystem bytes use a validated hexadecimal envelope.
# The worker runs the hook chain before the command; command output is
# redirected to a fresh file the producer tails. Service environment values
# are passed through spawn's env option, never in argv. When preflight or worker
# setup fails, the producer is not started and the subscription receives a
# terminal refusal.
# Input: configuration, the parsed subscription, and the dispatcher.
# Output: (producer record, undef) or (undef, refusal string).
sub _new_command_producer {
    my ( $cfg, $parsed, $dispatcher ) = @_;
    my ( $skill, $command ) = split /\./, $parsed->{command}, 2;
    my $worker_skill = $skill;
    my $worker_command = $command;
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
    my $spec = defined $command && $command ne ''
      ? $dispatcher->command_spec( $skill, $command ) : undef;
    my $path = $spec ? $spec->{cmd_path} : undef;
    return ( undef, "Subscription refused: unknown command '$parsed->{command}'" )
      if !$path;
    my $preflight_env_overlay = _command_env_overlay( $cfg, $dispatcher, $skill, $spec );
    return ( undef, "Subscription refused: the skill environment could not be loaded for command '$parsed->{command}'" )
      if !$preflight_env_overlay;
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
    my $tmp = eval { File::Temp->new( UNLINK => 0, SUFFIX => '.wslog' ) };
    if ( !$tmp ) {
        my $allocation_error = $@ || 'unknown tempfile allocation failure';
        warn "Unable to prepare command output tempfile for '$parsed->{command}': $allocation_error";
        return ( undef, "Subscription refused: command '$parsed->{command}' output could not be prepared" );
    }
    my $file = $tmp->filename;
    close $tmp or do { unlink $file; return ( undef, "Subscription refused: command '$parsed->{command}' output could not be prepared" ); };
    my $hook_result_tmp = eval { File::Temp->new( UNLINK => 0, SUFFIX => '.hook.json' ) };
    if ( !$hook_result_tmp ) {
        my $allocation_error = $@ || 'unknown tempfile allocation failure';
        if ( !unlink($file) && -e $file ) {
            warn "Unable to remove command output tempfile after hook-result allocation failed: $!\n";
        }
        warn "Unable to prepare hook-result tempfile for '$parsed->{command}': $allocation_error";
        return ( undef, "Subscription refused: command '$parsed->{command}' hook result could not be prepared" );
    }
    my $hook_result_file = $hook_result_tmp->filename;
    close $hook_result_tmp or do {
        unlink $file;
        unlink $hook_result_file;
        return ( undef, "Subscription refused: command '$parsed->{command}' hook result could not be prepared" );
    };
    my $producer = {
        kind          => 'cmd',
        form          => $parsed->{form},
        name          => $parsed->{name},
        command       => $parsed->{command},
        args          => $parsed->{args},
        identity      => $parsed->{identity},
        hook_pending  => 1,
        hook_dispatcher => $dispatcher,
        hook_skill    => $skill,
        hook_spec     => $spec,
        hook_preflight_env => $preflight_env_overlay,
        hook_path     => $path,
        hook_args     => \@args,
        pending_attempts => {},
        hook_command_environment => ref( $cfg->{command_environment} ) eq 'HASH'
          ? { %{ $cfg->{command_environment} } } : { %ENV },
        subscribers   => {},
        last_empty_at => undef,
        terminating_at => undef,
        killed        => 0,
        file          => $file,
        hook_result_file => $hook_result_file,
        offset        => 0,
        partial       => '',
        in_queue      => '',
    };
    my $command_environment = ref( $cfg->{command_environment} ) eq 'HASH'
      ? { %{ $cfg->{command_environment} } } : {};
    my $paths = $dispatcher->{manager}{paths};
    my $payload = eval {
        my $json_path_text = sub {
            my ($value) = @_;
            return $value if !defined $value || ref $value || utf8::is_utf8($value);
            my $bytes = $value;
            my $text = eval { Encode::decode( 'UTF-8', $bytes, Encode::FB_CROAK() ) };
            return $text if !$@;
            return { __dd_path_bytes_hex => unpack( 'H*', $value ) };
        };
        my $named_paths = $paths->named_paths;
        encode_json( {
            paths => {
                home => $json_path_text->( $paths->home ),
                app_name => $paths->app_name,
                cwd => $json_path_text->( $paths->cwd ),
                workspace_roots => [ map { $json_path_text->($_) } $paths->workspace_roots ],
                project_roots => [ map { $json_path_text->($_) } $paths->project_roots ],
                named_paths => {
                    map { $_ => $json_path_text->( $named_paths->{$_} ) } keys %{$named_paths}
                },
            },
            skill => $worker_skill, command => $worker_command, args => \@args,
        } );
    };
    if ( !defined $payload || $@ ) {
        my $payload_error = $@ || 'JSON encoder returned no payload';
        _close_producer_files($producer);
        return ( undef, "Subscription refused: command '$parsed->{command}' hook request could not be encoded: $payload_error" );
    }
    if ( length($payload) > 8 * 1024 * 1024 ) {
        _close_producer_files($producer);
        return ( undef, "Subscription refused: command '$parsed->{command}' hook request exceeds the size limit" );
    }
    my $hook_request_tmp = eval { File::Temp->new( UNLINK => 0, SUFFIX => '.hook.request.json' ) };
    if ( !$hook_request_tmp ) {
        _close_producer_files($producer);
        return ( undef, "Subscription refused: command '$parsed->{command}' hook request could not be prepared" );
    }
    my $hook_request_file = $hook_request_tmp->filename;
    $producer->{hook_request_file} = $hook_request_file;
    if ( !chmod 0600, $hook_request_file ) {
        _close_producer_files($producer);
        return ( undef, "Subscription refused: command '$parsed->{command}' hook request permissions could not be set" );
    }
    my $request_write_ok = binmode($hook_request_tmp) && print {$hook_request_tmp} $payload;
    my $request_close_ok = close $hook_request_tmp;
    if ( !$request_write_ok || !$request_close_ok ) {
        _close_producer_files($producer);
        return ( undef, "Subscription refused: command '$parsed->{command}' hook request could not be recorded" );
    }
    my $lib_root = dirname( dirname( dirname( $INC{'Developer/Dashboard/WebSocket.pm'} || '' ) ) );
    if ( !length $lib_root || !-d $lib_root ) {
        _close_producer_files($producer);
        return ( undef, "Subscription refused: command '$parsed->{command}' hook runtime could not be located" );
    }
    my $hook_runner = <<'HOOK_RUNNER';
use strict;
use warnings;
use Encode qw(encode_utf8);
use JSON::XS qw(encode_json decode_json);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SkillDispatcher;
my ( $request_path, $result_path ) = @ARGV;
my $response;
my $ok = eval {
    my $request_size = -s $request_path;
    die "hook request is missing or exceeds the size limit\n"
      if !defined $request_size || $request_size > 8 * 1024 * 1024;
    open my $request_fh, '<', $request_path or die "Unable to open hook request: $!\n";
    binmode $request_fh;
    my $request = '';
    while ( length($request) <= 8 * 1024 * 1024 ) {
        my $chunk;
        my $remaining = 8 * 1024 * 1024 + 1 - length($request);
        my $read_size = $remaining < 65_536 ? $remaining : 65_536;
        my $read_count = read( $request_fh, $chunk, $read_size );
        die "Unable to read hook request: $!\n" if !defined $read_count;
        last if !$read_count;
        $request .= $chunk;
    }
    close $request_fh or die "Unable to close hook request: $!\n";
    die "hook request is malformed or exceeds the size limit\n"
      if length($request) > 8 * 1024 * 1024 || length($request) != $request_size;
    my $payload = decode_json($request);
    my $path_spec = $payload->{paths};
    my $path_bytes = sub {
        my ($value) = @_;
        return undef if !defined $value;
        if ( ref $value eq 'HASH' ) {
            die "invalid encoded filesystem path payload\n"
              if keys(%{$value}) != 1
                || !defined $value->{__dd_path_bytes_hex}
                || ref $value->{__dd_path_bytes_hex}
                || $value->{__dd_path_bytes_hex} !~ /\A(?:[0-9a-f]{2})*\z/;
            return pack( 'H*', $value->{__dd_path_bytes_hex} );
        }
        die "invalid filesystem path payload type\n" if ref $value;
        return encode_utf8($value);
    };
    for my $key (qw(home cwd)) {
        $path_spec->{$key} = $path_bytes->( $path_spec->{$key} );
    }
    for my $key (qw(workspace_roots project_roots)) {
        die "invalid filesystem path array payload\n"
          if ref( $path_spec->{$key} ) ne 'ARRAY';
        $path_spec->{$key} = [ map { $path_bytes->($_) } @{ $path_spec->{$key} } ];
    }
    if ( ref $path_spec->{named_paths} eq 'HASH' ) {
        $path_spec->{named_paths} = {
            map { $_ => $path_bytes->( $path_spec->{named_paths}{$_} ) }
              keys %{ $path_spec->{named_paths} }
        };
    }
    my $paths = Developer::Dashboard::PathRegistry->new(%{$path_spec});
    my $dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $paths );
    my $hook_result = $dispatcher->execute_hooks(
        encode_utf8( $payload->{skill} ), encode_utf8( $payload->{command} ),
        @{ $payload->{args} || [] } );
    $response = { ok => 1, hook_result => $hook_result };
    1;
};
$response = { ok => 0, failure => "hook execution failed: $@" } if !$ok;
my $encoded = encode_json($response);
die "hook result exceeds the 8 MiB limit\n" if length($encoded) > 8 * 1024 * 1024;
open my $fh, '>', $result_path or die "Unable to write hook result: $!\n";
binmode $fh;
print {$fh} $encoded or die "Unable to write hook result: $!\n";
close $fh or die "Unable to close hook result: $!\n";
HOOK_RUNNER
    my %hook_spawn_options = (
        stdout => File::Spec->devnull(),
        stderr => _spawn_bytes($file),
        process_group => 1,
        env => { map { _spawn_bytes($_) => _spawn_bytes( $command_environment->{$_} ) }
            keys %{$command_environment} },
    );
    $hook_spawn_options{job_object} = 1 if $cfg->{windows};
    my @hook_include_args = map { ( '-I', _spawn_bytes($_) ) }
      grep { defined $_ && !ref $_ && -d $_ } @INC;
    my $hook_pid = eval {
        spawn( [ _spawn_bytes($^X), @hook_include_args, '-I', _spawn_bytes($lib_root), '-e', $hook_runner,
                _spawn_bytes($hook_request_file), _spawn_bytes($hook_result_file) ],
            \%hook_spawn_options );
    };
    if ( !$hook_pid ) {
        my $hook_error = $@ || 'unknown hook worker start failure';
        _close_producer_files($producer);
        warn "Unable to start hook worker for '$parsed->{command}': $hook_error";
        return ( undef, "Subscription refused: command '$parsed->{command}' hooks could not be started" );
    }
    $producer->{pid} = $hook_pid;
    $producer->{root_token} = _capture_root_token($hook_pid);
    $producer->{census} = {};
    return ( $producer, undef );
}

# _execute_command_hooks($command_environment, $dispatcher, $skill, $command, $args)
# Runs a command's hooks against the original service command environment,
# allowing the dispatcher to apply skill runtime layers over that snapshot.
# Input: command environment hash reference, skill dispatcher, skill name,
# command name, and an array reference of command arguments.
# Output: the hook result hash returned by execute_hooks.
sub _execute_command_hooks {
    my ( $command_environment, $dispatcher, $skill, $command, $args ) = @_;
    local %ENV = %{ $command_environment || {} };
    return $dispatcher->execute_hooks( $skill, $command, @{$args} );
}

# _start_command_after_hooks($cfg, $producer, $hook_result)
# Applies the completed hook state, records ordered hook output, and starts the
# command only after the serving loop has received the worker result.
# Input: serving configuration, pending command producer, and hook result.
# Output: true on spawn, false plus a safe refusal string on failure.
sub _start_command_after_hooks {
    my ( $cfg, $producer, $hook_result, $worker_env_overlay ) = @_;
    my $env_overlay = ref $worker_env_overlay eq 'HASH' ? $worker_env_overlay
      : ref( $hook_result->{hooks} ) eq 'HASH' && keys %{ $hook_result->{hooks} }
      ? _command_env_overlay(
        $cfg, $producer->{hook_dispatcher}, $producer->{hook_skill}, $producer->{hook_spec}, $hook_result,
        $producer )
      : $producer->{hook_preflight_env};
    return ( 0, "Subscription refused: the skill environment could not be loaded for command '$producer->{command}'" )
      if !$env_overlay;
    if ( !_write_command_hook_output( $producer->{file}, $hook_result ) ) {
        return ( 0, "Subscription refused: command '$producer->{command}' hook output could not be recorded" );
    }
    my $path = $producer->{hook_path};
    my @args = @{ $producer->{hook_args} || [] };
    my $queued_input = $producer->{in_queue} // '';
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
      : 'open(STDERR, q{>&}, STDOUT) or exit 127;'
      . ' exec { $ARGV[0] } @ARGV or do {'
      . ' my $error = $!;'
      . ' print STDERR "could not execute $ARGV[0]: $error\n";'
      . ' exit 127; }' );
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
        my $candidate = "$producer->{file}.fifo";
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
        stdout        => _spawn_bytes( $producer->{file} ),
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
        return ( 0, "Subscription refused: command '$producer->{command}' could not be started" );
    }
    @{$producer}{qw(pid root_token census terminating_at killed
      exit_seen_at output_moved_at escape_warned read_failed content_observed
      in_fifo in_keeper in_pipe_pid in_fh in_queue)} =
      ( $pid, _capture_root_token($pid), {}, undef, 0,
        undef, undef, 0, 0, 0, $fifo, $keeper,
        $cfg->{windows} ? $pid : undef, undef, $queued_input );
    delete $producer->{exit_status};
    delete @{$producer}{qw(hook_pending hook_slot hook_dispatcher hook_skill
      hook_spec hook_preflight_env hook_path hook_args pending_attempts)};
    return ( 1, undef );
}

# _write_command_hook_output($file, $hook_result)
# Appends the captured skill-hook stdout and stderr to the WebSocket producer
# log before the command starts.
# Input: producer log file path and the dispatcher's hook-result hash.
# Output: true when all hook output was written and the file closed cleanly,
# false when the caller must refuse the subscription and remove the log.
sub _write_command_hook_output {
    my ( $file, $hook_result ) = @_;
    return 1 if ref($hook_result) ne 'HASH' || ref($hook_result->{hooks}) ne 'HASH';
    open my $hook_log, '>>:raw', $file or return 0;
    my $write_ok = 1;
    my @entries = ref( $hook_result->{hook_order} ) eq 'ARRAY'
      ? @{ $hook_result->{hook_order} }
      : sort keys %{ $hook_result->{hooks} };
    for my $entry (@entries) {
        my $result = $hook_result->{hooks}{$entry};
        next if ref($result) ne 'HASH';
        if ( defined $result->{stdout} && $result->{stdout} ne '' ) {
            $write_ok = 0 if !print {$hook_log} $result->{stdout};
            last if !$write_ok;
        }
        if ( defined $result->{stderr} && $result->{stderr} ne '' ) {
            $write_ok = 0 if !print {$hook_log} $result->{stderr};
            last if !$write_ok;
        }
    }
    my $close_ok = close $hook_log;
    return $write_ok && $close_ok ? 1 : 0;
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
    my ( $state, $producer, $payload, $own_output, $kind, $extra ) = @_;
    _stamp_output( $producer, ref $payload ? json_encode($payload) : $payload )
      if $own_output;
    my $wire = _envelope( _envelope_form($producer), $payload,
        kind => ( $kind // 'output' ), run_id => $producer->{run_id},
        %{ $extra || {} } );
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

# _collectors_visible_configured($state)
# Whether any collector can produce a page row, using the same platform,
# stopped-state and prompt visibility rules as the payload builder. The worker
# host carries no request snapshot, so its config resolves the merged layers
# and skill collectors itself. Hidden or macmenu-moved collectors cannot
# produce a page row, so their empty projection is authoritative. Malformed or
# unreadable config or missing managed inventory cannot authorise a wipe.
# A malformed existing status record is different from missing inventory: it
# must leave the payload builder's failure visible. Unreadable config, roots,
# or status files answer true because uncertainty must never license a wipe.
# Input: serving state.
# Output: true when a visible collector stands configured or config is unknown.
sub _collectors_visible_configured {
    my ($state) = @_;
    my $host   = $state->{status_host} || {};
    my $config = $host->{config};
    return 1
      if !$config || !$config->can('indicator_collector_config_valid');
    my $valid = eval { $config->indicator_collector_config_valid };
    return 1 if !$valid;
    my $jobs   = $config && $config->can('indicator_collectors')
      ? eval { $config->indicator_collectors }
      : undef;
    return 1 if ref($jobs) ne 'ARRAY';
    for my $job (@{$jobs}) {
        next if ref($job) ne 'HASH' || !defined $job->{name} || $job->{name} eq '';
        my $indicator = $job->{indicator};
        next if ref($indicator) eq 'HASH'
          && exists $indicator->{prompt_visible}
          && !$indicator->{prompt_visible};
        my $store = $host->{prompt} && $host->{prompt}{indicators};
        return 1 if !$store || !$store->can('page_header_items');
        my $platform = $^O eq 'darwin' ? 'macos'
          : $^O eq 'MSWin32' ? 'windows'
          : $^O eq 'linux'   ? 'ubuntu'
          : undef;
        return 1 if !defined $platform;
        my @inventory = grep {
            ref($_) eq 'HASH' && $_->{managed_by_collector}
              && ( $_->{collector_name} // '' ) eq ( $job->{name} // '' )
        } $store->list_indicators;
        if ( !@inventory ) {
            my $paths = $store->{paths};
            return 1 if !$paths || !$paths->can('indicators_roots');
            my $record_name = ref($indicator) eq 'HASH'
              && defined $indicator->{name} && $indicator->{name} ne ''
              ? $indicator->{name}
              : $job->{name};
            my $corrupt = 0;
            for my $root ( $paths->indicators_roots ) {
                my $file = File::Spec->catfile(
                    $root, $record_name, 'status.json' );
                next if !-e $file;
                my $record = eval { $store->_read_indicator_file_uncached($file) };
                return 1 if $@;
                if ( !$record ) {
                    $corrupt = 1;
                    last;
                }
            }
            next if $corrupt;
            return 1;
        }
        return 1 if $store->page_header_items(
            indicators => \@inventory,
            platform   => $platform,
        );
    }
    return 0;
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
    my $order = _payload_order($payload);
    # Issue 548: an empty payload while a visible collector
    # still stands configured is never authoritative, even
    # when the shared baseline is empty. The builder returning
    # empty then (its no-store shape) must send nothing and
    # leave any owed full snapshot standing, so the next real
    # payload still converges. When no
    # indicator collector is configured the empty state is
    # the truth - all deleted - and it goes out below like
    # any set change.
    return if !keys %{$rows} && _collectors_visible_configured($state);
    # Past the guard the payload is truthful, empty only
    # when all are deleted: it is the snapshot a tab
    # subscribing inside a later empty window is sent.
    $producer->{last_payload} = $payload;
    # Issue 548: a snapshot that differed from the baseline
    # (or never arrived) is owed the whole truth once, here,
    # past the empty guard - a transient row that reverted
    # inside the tick second diffs identical and would
    # otherwise strand the tab that was sent it. The debt
    # stands through guarded empty ticks and is paid by the
    # first truthful payload.
    if ( $producer->{owed_snapshot} ) {
        $producer->{owed_snapshot} = 0;
        $producer->{last_rows}     = $rows;
        $producer->{last_order}    = $order;
        _broadcast( $state, $producer, $payload, 1 );
        return;
    }
    my @names_now  = sort keys %{$rows};
    my @names_last = sort keys %{ $producer->{last_rows} };
    if ( "@names_now" ne "@names_last"
        || _orders_differ( $order, $producer->{last_order} ) )
    {
        $producer->{last_rows} = $rows;
        $producer->{last_order} = $order;
        _broadcast( $state, $producer, $payload, 1 );
        return;
    }
    $producer->{last_order} = $order;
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
# out. The distinction is the callers': the worker tick and
# termination steps retain ownership on a pending result, while
# the idle reaper frees its record only on a landed or moot
# collection and stands on a pending one for another sweep.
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

# _capture_command_status($producer)
# Reads an ended command's true status without ever blocking
# (issue 548), before its closing frame is broadcast: the
# collection that used to run after the closing discarded the
# status, so exit 1, 255 and signal death all closed as
# success. On POSIX the WNOHANG waitpid both collects the
# zombie and reads its status word - a signal death carries
# the signal number and no code, a normal exit the code and
# no signal. On Windows the native exit-code read answers
# from the spawn registry's kept handle, before release_child
# drops it; Windows has no signal death here. A status that
# cannot be read - the pid already reaped elsewhere, no kept
# handle, not yet waitable - stands unknown, both fields
# null: no code is ever invented, and unknown is an error,
# never a success (Ryan's ruling, 17 Dec 2026). Only a known
# status is cached on the record: unknown is never final, on
# either platform, so a guarded tick retrying after a die
# between capture and forget reads the status again.
# Input: producer record.
# Output: hash reference { exit_code, signal }, numeric or
#         undef each, also stored on the record.
sub _capture_command_status {
    my ($producer) = @_;
    # exit_status is assigned only when at least one status field is defined
    # below, so an unknown { exit_code => undef, signal => undef } result
    # never reaches this early return and remains readable on a later retry.
    return $producer->{exit_status} if $producer->{exit_status};
    my $status = { exit_code => undef, signal => undef };
    my $pid = $producer->{pid};
    if ($pid) {
        if ( is_windows() ) {
            $status->{exit_code}
              = Developer::Dashboard::GoRoutine::child_exit_code($pid);
        }
        else {
            local $?;
            my $waited = waitpid( $pid, POSIX::WNOHANG() );
            if ( $waited == $pid ) {
                my $word = $?;
                if ( $word & 127 ) {
                    $status->{signal} = $word & 127;
                }
                else {
                    $status->{exit_code} = $word >> 8;
                }
            }
        }
    }
    $producer->{exit_status} = $status
      if defined $status->{exit_code} || defined $status->{signal};
    return $status;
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
# Failed producer-file cleanup is retried on a later tick after the ended
# record leaves the active identity slot.
# Input: configuration, serving state, producer record.
# Output: nothing.
my $EXIT_CONFIRM_SECONDS = 2;
sub _tick_command {
    my ( $cfg, $state, $producer ) = @_;
    if ( $producer->{files_cleanup_pending} ) {
        if ( _close_producer_files($producer) ) {
            delete $producer->{files_cleanup_pending};
            _forget_producer( $state, $producer );
            $state->{dirty} = 1;
        }
        return;
    }
    return if $producer->{hook_cancelled} && $producer->{terminating_at}
      && !$producer->{hook_pending};
    if ( $producer->{hook_pending} ) {
        my $outcome;
        if ( $producer->{hook_result_file} ) {
            return if $producer->{pid} && !process_exited( $producer->{pid} );
            if ( $producer->{pid} ) {
                $producer->{hook_worker_status} = _capture_command_status($producer);
                if ( !is_windows()
                    && ( defined $producer->{hook_worker_status}{exit_code}
                        || defined $producer->{hook_worker_status}{signal} ) )
                {
                    $producer->{pid} = undef;
                }
                else {
                    return if _collect_ended_producer($producer) == 0;
                }
            }
            $outcome = _read_command_hook_result($producer);
        }
        else {
            if ( !defined $producer->{hook_slot} ) {
                _refuse_pending_command( $cfg, $state, $producer,
                    "Subscription refused: command '$producer->{command}' hook worker state is missing" );
                return;
            }
            my $which = choose(
                { receive => $producer->{hook_slot}, into => \$outcome },
                { default => 1 },
            );
            return if $which < 0;
        }
        if ( $producer->{hook_cancelled} ) {
            delete $producer->{hook_pending};
            _close_producer_files($producer);
            $state->{dirty} = 1;
            return;
        }
        if ( ref $outcome ne 'HASH' || !$outcome->{ok}
            || ref $outcome->{hook_result} ne 'HASH' )
        {
            my $failure = ref $outcome eq 'HASH' && defined $outcome->{failure}
              ? $outcome->{failure} : 'hook worker returned no usable result';
            my $worker_status = $producer->{hook_worker_status};
            if ( ref $worker_status eq 'HASH' && defined $worker_status->{exit_code} ) {
                $failure .= " (worker exit code $worker_status->{exit_code})";
            }
            elsif ( ref $worker_status eq 'HASH' && defined $worker_status->{signal} ) {
                $failure .= " (worker terminated by signal $worker_status->{signal})";
            }
            warn "websocket command hook worker failed for '$producer->{command}': $failure";
            delete $producer->{hook_pending};
            _refuse_pending_command( $cfg, $state, $producer,
                "Subscription refused: command '$producer->{command}' hooks could not be completed" );
            return;
        }
        my $replacement_for = $producer->{replacement_for};
        my $replacement_dispatcher = $producer->{hook_dispatcher};
        my %hook_cfg = ref $cfg eq 'HASH' ? %{$cfg} : ();
        $hook_cfg{paths} = $producer->{hook_dispatcher}{manager}{paths}
          if !ref $hook_cfg{paths};
        $hook_cfg{command_environment} = $producer->{hook_command_environment};
        my ( $started, $error ) = _start_command_after_hooks(
            \%hook_cfg, $producer, $outcome->{hook_result}, undef );
        if ( !$started ) {
            warn "websocket command after-hook start failed for '$producer->{command}': $error";
            delete $producer->{hook_pending};
            _refuse_pending_command( $cfg, $state, $producer, $error );
            return;
        }
        if ($replacement_for) {
            _replace_id_run( $state, $replacement_for, $producer );
            delete $producer->{replacement_for};
        }
        delete $producer->{pending_attempts};
        _start_queued_id_replacement( $cfg, $state, $producer, $producer, $replacement_dispatcher )
          if @{ $producer->{replacement_queue} || [] };
    }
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
    # Issue 548: the true status is captured before the
    # closing, and the envelope always carries both fields,
    # numeric or null, never text parsing. The unreadable
    # text keeps precedence over failure, with the known
    # fields still riding; exit 0 stands word for word. A
    # status that could not be read at all closes as an
    # error in its own words, both fields null - unknown
    # is never reported as success.
    my $status = _capture_command_status($producer);
    my $closing_text =
        $producer->{read_failed}
      ? "Command '$producer->{command}' finished - output could not be read, stream ended"
      : defined $status->{signal}
      ? "Command '$producer->{command}' killed by signal $status->{signal} - stream ended"
      : defined $status->{exit_code} && $status->{exit_code} != 0
      ? "Command '$producer->{command}' failed with exit code $status->{exit_code} - stream ended"
      : defined $status->{exit_code}
      ? "Command '$producer->{command}' finished - stream ended"
      : "Command '$producer->{command}' finished - exit status could not be read, stream ended";
    # Fresh numerics: the closing text interpolated the stored
    # scalars, and a stringified scalar encodes as a JSON
    # string, not the numeric field the protocol carries.
    _broadcast( $state, $producer, $closing_text,
        undef, 'closing',
        {   exit_code => defined $status->{exit_code} ? $status->{exit_code} + 0 : undef,
            signal    => defined $status->{signal}    ? $status->{signal} + 0    : undef,
        } );
    # The collection is attempted without blocking (issue
    # 291): whether it lands now or is left outstanding, the
    # finalise completes - the record goes either way, so an
    # ending subscription can never stall the slice behind a
    # wait the platform is not ready to answer.
    _collect_ended_producer($producer);
    $producer->{pid} = undef;
    _detach_all( $state, $producer );
    if ( !_close_producer_files($producer) ) {
        _displace_terminating( $state, $producer );
        $producer->{files_cleanup_pending} = 1;
        return;
    }
    _forget_producer( $state, $producer );
    $state->{dirty} = 1;
    return;
}

# _read_command_hook_result($producer)
# Reads and removes a completed hook worker's private JSON result file. The
# file is bounded before decoding, and malformed, missing, or oversized data
# becomes an explicit failed hook outcome for the subscription path.
# Input: pending command producer with a hook_result_file path.
# Output: decoded result hash or a failed result hash.
sub _read_command_hook_result {
    my ($producer) = @_;
    if ( $producer->{hook_request_file} ) {
        my $request_path = $producer->{hook_request_file};
        if ( !unlink($request_path) && -e $request_path ) {
            return { ok => 0, failure => 'hook request file could not be removed' };
        }
        $producer->{hook_request_file} = undef;
    }
    my $path = $producer->{hook_result_file};
    return { ok => 0, failure => 'hook result file is missing' } if !defined $path || !-f $path;
    my $size = -s $path;
    if ( !defined $size || $size > 8 * 1024 * 1024 ) {
        unlink $path;
        $producer->{hook_result_file} = undef;
        return { ok => 0, failure => 'hook result file exceeds the size limit' };
    }
    my $text;
    my $fh;
    if ( !open $fh, '<', $path ) {
        unlink $path;
        $producer->{hook_result_file} = undef;
        return { ok => 0, failure => 'hook result file could not be opened' };
    }
    binmode $fh;
    {
        local $/;
        $text = <$fh>;
    }
    my $closed = close $fh;
    unlink $path;
    $producer->{hook_result_file} = undef;
    return { ok => 0, failure => 'hook result file could not be read' }
      if !defined $text || !$closed;
    my $outcome = eval { decode_json($text) };
    my $decode_error = $@;
    return { ok => 0, failure => 'hook result file is malformed: ' . ( $decode_error || 'top-level JSON value is not an object' ) }
      if $decode_error || ref $outcome ne 'HASH';
    return $outcome;
}

# _start_queued_id_replacement($cfg, $state, $completed, $replacement_for, $dispatcher)
# Starts the next queued replacement only after the current hook worker has
# succeeded or failed. It coalesces adjacent identical live requests, reuses a
# matching producer, preserves each declaration acknowledgement, and skips
# disconnected or draining clients. Intervening replacements retain their
# position. A terminating producer is moved out of the identity slot before a
# replacement starts. Failed starts are refused individually and the queue
# continues against the same last successfully running producer.
# Input: serving configuration and state, completed pending producer, and the
# producer that must remain standing until the queued replacement starts.
# Output: the newly pending producer, or undef when no queued request starts.
sub _start_queued_id_replacement {
    my ( $cfg, $state, $completed, $replacement_for, $dispatcher ) = @_;
    my @queued = @{ delete $completed->{replacement_queue} || [] };
    while (@queued) {
        my $request = shift @queued;
        my $client = $request->{client};
        next if !_queued_client_is_live( $state, $client );
        my $identity = $request->{parsed}{identity};
        my @same_identity = ($request);
        my @remaining;
        my $coalescing = 1;
        for my $queued_request (@queued) {
            next if !_queued_client_is_live( $state, $queued_request->{client} );
            if ( $coalescing && $queued_request->{parsed}
                && $queued_request->{parsed}{identity} eq $identity ) {
                push @same_identity, $queued_request;
                next;
            }
            $coalescing = 0;
            push @remaining, $queued_request;
        }
        my $existing = $state->{producers}{$identity};
        if ($existing) {
            if ( !$existing->{terminating_at} && !$existing->{hook_cancelled} ) {
                for my $accepted (@same_identity) {
                    my $accepted_client = $accepted->{client};
                    my $fd = $accepted_client->{fd};
                    $existing->{subscribers}{$fd} = $accepted_client;
                    $existing->{last_empty_at} = undef;
                    $accepted_client->{subs}{$identity} = 1;
                    delete $accepted_client->{ended_subs}{$identity};
                    if ( $existing->{hook_pending} ) {
                        $existing->{pending_attempts} ||= {};
                        $existing->{pending_attempts}{$fd} = $accepted->{raw};
                    }
                    if ( defined $accepted->{declaration_id} ) {
                        _queue_envelope( $accepted_client, $identity, '',
                            kind => 'declaration', declaration_id => $accepted->{declaration_id},
                            run_id => $existing->{run_id} );
                    }
                }
                my @next_queue = ( @{ $existing->{replacement_queue} || [] }, @remaining );
                $existing->{replacement_queue} = \@next_queue if @next_queue;
                _publish_registry( $cfg, $state );
                return $existing if $existing->{hook_pending} || !@next_queue;
                return _start_queued_id_replacement(
                    $cfg, $state, $existing, $existing, $dispatcher );
            }
            if ( $existing->{terminating_at} ) {
                _displace_terminating( $state, $existing );
            }
            else {
                for my $refused (@same_identity) {
                    _queue_subscription_refusal( $refused->{client}, $refused->{raw},
                        'Subscription refused: the matching command is stopping',
                        ( defined $refused->{declaration_id}
                            ? ( declaration_id => $refused->{declaration_id} ) : () ) );
                    _flush_client( $state, $refused->{client} );
                }
                @queued = @remaining;
                next;
            }
        }
        my $cancelled_run = _cancelled_named_command_run( $state, $request->{parsed} );
        if ($cancelled_run) {
            for my $refused (@same_identity) {
                _queue_subscription_refusal( $refused->{client}, $refused->{raw},
                    "Subscription refused: command '$cancelled_run->{command}' hooks are stopping",
                    ( defined $refused->{declaration_id}
                        ? ( declaration_id => $refused->{declaration_id} ) : () ) );
                _flush_client( $state, $refused->{client} );
            }
            @queued = @remaining;
            next;
        }
        my ( $created, $error ) = _new_command_producer(
            $cfg, $request->{parsed}, $dispatcher );
        if ( !$created ) {
            for my $failed_request (@same_identity) {
                my $failed_client = $failed_request->{client};
                _queue_subscription_refusal( $failed_client, $failed_request->{raw}, $error,
                    ( defined $failed_request->{declaration_id}
                        ? ( declaration_id => $failed_request->{declaration_id} ) : () ) );
                _flush_client( $state, $failed_client );
            }
            @queued = @remaining;
            next;
        }
        $created->{run_id} = _producer_run_id($cfg);
        $created->{started_at} = time();
        $created->{owner} = _owner_label($client);
        $created->{replacement_for} = $replacement_for;
        $created->{replacement_queue} = \@remaining if @remaining;
        $state->{producers}{ $created->{identity} } = $created;
        for my $accepted (@same_identity) {
            my $accepted_client = $accepted->{client};
            my $fd = $accepted_client->{fd};
            $created->{subscribers}{$fd} = $accepted_client;
            $created->{pending_attempts}{$fd} = $accepted->{raw};
            $accepted_client->{subs}{ $created->{identity} } = 1;
            delete $accepted_client->{ended_subs}{ $created->{identity} };
            if ( defined $accepted->{declaration_id} ) {
                _queue_envelope( $accepted_client, $accepted->{parsed}{identity}, '',
                    kind => 'declaration', declaration_id => $accepted->{declaration_id},
                    run_id => $created->{run_id} );
            }
        }
        _publish_registry( $cfg, $state );
        return $created;
    }
    return undef;
}

# _queued_client_is_live($state, $client)
# Confirms that a queued request still belongs to the exact connected client
# record currently registered under its file descriptor.
# Input: serving state and a candidate client record.
# Output: true only when the same client record remains registered.
sub _queued_client_is_live {
    my ( $state, $client ) = @_;
    return 0 if ref $client ne 'HASH' || !defined $client->{fd};
    return 0 if ( $client->{phase} // '' ) =~ /\A(?:closed|draining)\z/;
    return 0 if ref $state->{clients} ne 'HASH';
    return 0 if !$state->{clients}{ $client->{fd} };
    return $state->{clients}{ $client->{fd} } == $client ? 1 : 0;
}

# _refuse_cancelled_replacements($state, $producer)
# Refuses queued named replacements when cancellation ends the producer that
# owned their queue, so connected clients never wait on requests that cannot
# be started. Closed clients are ignored because they cannot receive a reply.
# Input: serving state and the cancelled command producer.
# Output: nothing.
sub _refuse_cancelled_replacements {
    my ( $state, $producer ) = @_;
    my @queued = @{ delete $producer->{replacement_queue} || [] };
    for my $request (@queued) {
        my $client = $request->{client};
        next if !_queued_client_is_live( $state, $client );
        _queue_subscription_refusal( $client, $request->{raw},
            'Subscription refused: pending replacement was cancelled before it could start',
            ( defined $request->{declaration_id}
                ? ( declaration_id => $request->{declaration_id} ) : () ) );
        _flush_client( $state, $client );
    }
    return;
}

# _refuse_pending_command($cfg, $state, $producer, $message)
# Refuses every subscriber attached while a command's hooks were pending,
# removes its identity, and closes its temporary output resources.
# Input: serving configuration and state, pending command producer, and safe
# refusal text.
# Output: nothing.
sub _refuse_pending_command {
    my ( $cfg, $state, $producer, $message ) = @_;
    my $replacement_for = delete $producer->{replacement_for};
    my $dispatcher = $producer->{hook_dispatcher};
    $producer->{hook_failure_reason} = $message;
    for my $fd ( keys %{ $producer->{pending_attempts} || {} } ) {
        my $client = $producer->{subscribers}{$fd} or next;
        my $raw = $producer->{pending_attempts}{$fd};
        _queue_subscription_refusal( $client, $raw, $message );
        delete $client->{subs}{ $producer->{identity} };
        delete $producer->{subscribers}{$fd};
    }
    _finish_ended_producer( $state, $producer );
    _start_queued_id_replacement( $cfg, $state, $producer, $replacement_for, $dispatcher )
      if $replacement_for && @{ $producer->{replacement_queue} || [] };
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
    my $now = _monotonic_now();
    # Collect first, drop after: _drop_client deletes from the
    # clients hash, and deleting while iterating its values can
    # silently skip entries, which would let a stalled connection
    # escape this reap pass.
    my @stalled;
    for my $client ( values %{ $state->{clients} } ) {
        next if $client->{phase} ne 'handshake' && $client->{phase} ne 'tls';
        next if $now - $client->{accepted_at} < $bound;
        push @stalled, $client;
    }
    for my $client (@stalled) {
        _note_counted( $state, 'tls_failures',
            'a TLS handshake timed out and the connection was dropped' )
          if ( $client->{phase} // '' ) eq 'tls';
        _drop_client( $cfg, $state, $client );
    }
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
                    _refuse_cancelled_replacements( $state, $producer )
                      if $producer->{hook_cancelled};
                    _finish_ended_producer( $state, $producer );
                }
            }
            elsif ( !$producer->{pid} && $set_gone ) {
                # Collected by an earlier step, the completion
                # has run and its set is gone: nothing stands
                # to keep the record.
                _refuse_cancelled_replacements( $state, $producer )
                  if $producer->{hook_cancelled};
                _finish_ended_producer( $state, $producer );
            }
            next;
        }
        next if keys %{ $producer->{subscribers} };
        next if !defined $producer->{last_empty_at};
        next if $now - $producer->{last_empty_at} < $cfg->{idle_seconds};
        if ( $producer->{kind} eq 'cmd' && $producer->{hook_pending} ) {
            # Hook execution runs in an owned process group, so the ordinary
            # TERM/KILL census can stop every hook child before the identity
            # is released or a replacement chain is accepted.
            $producer->{hook_cancelled} = 1;
            my ( $table, $rows, $absent ) = _table_snapshot();
            _warn_table_absent() if $absent;
            _termination_term_step( $table, $rows, $producer );
            $producer->{terminating_at} = $now;
            if ( !$producer->{pid} && !$producer->{termination_targets} ) {
                _refuse_cancelled_replacements( $state, $producer );
                _finish_ended_producer( $state, $producer );
            }
            $state->{dirty} = 1;
            next;
        }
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
                _finish_ended_producer( $state, $producer );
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
        # shutdown path this call is part of a bounded escalation.
        # A collection that remains pending keeps the pid recorded so
        # the owner can retry; only a landed or moot collection frees it.
        my $collected = _collect_ended_producer($producer);
        $producer->{pid} = undef if $collected != 0;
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
            my $collected = _collect_ended_producer($producer);
            # A confirmed exit is not proof that a non-blocking wait has
            # collected the child. Keep its pid and ownership record when
            # collection is still pending; the idle reaper will retry.
            $producer->{pid} = undef if $collected != 0;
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
# Removes command producer request, result and output files and its input
# channel (the write and keeper handles and the FIFO itself, item 85).
# Collector producers own no files (the log is the collector's).
# Input: producer record.
# Output: true when all owned files are released, false when producer-owned
# result-file cleanup is still pending and has been reported.
sub _close_producer_files {
    my ($producer) = @_;
    my $result_files_released = 1;
    if ( $producer->{kind} eq 'cmd' && $producer->{file} ) {
        unlink $producer->{file};
        $producer->{file} = undef;
    }
    if ( $producer->{hook_result_file} ) {
        unlink $producer->{hook_result_file};
        $producer->{hook_result_file} = undef;
    }
    if ( $producer->{hook_request_file} ) {
        unlink $producer->{hook_request_file};
        $producer->{hook_request_file} = undef;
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
    if ( ref( $producer->{result_channel_files} ) eq 'ARRAY'
        && @{ $producer->{result_channel_files} } )
    {
        my $released = eval {
            Developer::Dashboard::Runtime::Result::release_channel_files(
                $producer->{result_channel_files} );
            1;
        };
        if (!$released) {
            my $error = $@ || 'unknown cleanup error';
            $error =~ s/\s+\z//;
            warn "Unable to release result channel files: $error\n";
            $result_files_released = 0;
        }
        else {
            delete $producer->{files_cleanup_pending};
        }
    }
    $producer->{in_queue} = '';
    $producer->{files_cleanup_pending} = 1 if !$result_files_released;
    return $result_files_released ? 1 : 0;
}

# _publish_registry($cfg, $state)
# Publishes the current producer identity set to the caller's
# interpreter over the registry channel (a buffered try-send: the
# caller's next producer_count drains to the newest snapshot).
# A try-send the channel cannot accept at that moment is dropped,
# so delivery is reported back: the serve loop keeps the registry
# dirty until a publish is accepted and re-publishes the then-
# current state on the next pass, which is what guarantees the
# latest registry state is never permanently lost to one dropped
# publish (issue 332).
# Input: configuration and serving state.
# Output: true when the snapshot was accepted, false when dropped.
sub _publish_registry {
    my ( $cfg, $state ) = @_;
    # Identities are character strings here and the channel
    # carries bytes, so the keys are encoded as UTF-8 once at
    # this boundary (issue 549); _drain_registry decodes them.
    # _spawn_bytes leaves an unflagged key as it stands, so no
    # byte identity is ever encoded twice.
    my $snapshot = { map { _spawn_bytes($_) => 1 } keys %{ $state->{producers} } };
    if ( defined $cfg->{registry_file} ) {
        my $contents = join q{}, map { unpack( 'H*', $_ ) . "\n" } keys %{$snapshot};
        my ( $fh, $temporary ) = tempfile(
            'dd-ws-registry-update-XXXXXXXX',
            DIR    => dirname( $cfg->{registry_file} ),
            UNLINK => 0,
        );
        if ( !print {$fh} $contents ) {
            my $write_error = "$!";
            close $fh;
            my $cleanup_error = unlink $temporary ? q{} : "; cannot remove failed update: $!";
            die "cannot write WebSocket producer registry: $write_error$cleanup_error\n";
        }
        if ( !close $fh ) {
            my $close_error = "$!";
            my $cleanup_error = unlink $temporary ? q{} : "; cannot remove failed update: $!";
            die "cannot close WebSocket producer registry update: $close_error$cleanup_error\n";
        }
        if ( is_windows() && -e $cfg->{registry_file} ) {
            if ( !unlink $cfg->{registry_file} ) {
                my $remove_error = "$!";
                my $cleanup_error = unlink $temporary ? q{} : "; cannot remove pending update: $!";
                die "cannot replace WebSocket producer registry: $remove_error$cleanup_error\n";
            }
        }
        if ( !rename $temporary, $cfg->{registry_file} ) {
            my $rename_error = "$!";
            my $cleanup_error = unlink $temporary ? q{} : "; cannot remove unpublished update: $!";
            die "cannot publish WebSocket producer registry: $rename_error$cleanup_error\n";
        }
        return 1;
    }
    my $which = choose( { send => [ $cfg->{chan_registry}, $snapshot ] }, { default => 1 } );
    return $which == 0;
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
C<setup_seconds>, C<liveness_seconds> and C<serving_port>; the duration values
must be non-negative numbers. Nothing listens until C<start>. The web process
owns a companion process that binds the WebSocket listener and runs the serving
loop. C<start> waits for the child readiness record before returning. A failed
start dies after confirmed child and registry cleanup; if cleanup cannot be
confirmed, the server retains the companion and error so a later stop can retry.
C<port> is the companion's bound listener port, or undef before readiness.
C<producer_count> counts standing producers, or, given a subscription string,
answers C<1> when a producer runs for that identity and C<0> otherwise, reading
the newest registry snapshot published by the child. C<stop> stops the owned
companion, confirms its exit, and removes the registry; it dies by name when
teardown is not proven instead of returning success over it.
The startup frame carries an allowlisted runtime environment for layered path
setup and a separate parent environment snapshot for command launches. If a
serving-loop callback throws, the supervisor explicitly cleans producers,
client sockets, the listener, and the registry before starting another
generation; cleanup failures stop the supervisor. When control-pipe shutdown
does not complete within the bounded wait, the owner retains the child pid for
a later stop retry instead of signalling a process that may still own command
producers.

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
one. Idle_seconds and handshake_seconds default to 30, setup_seconds to 30 and
liveness_seconds to 45; each must be a non-negative number or the
constructor dies naming it. Liveness_seconds is how long an open
connection may receive nothing before it is evicted with close code 4001
and its slot and producers reclaimed, with the protocol ping and the
C<ws:liveness> heartbeat at min(liveness_seconds / 3, 15 seconds); 0 disables
drop, ping and heartbeat together, though an overflow close 4002 still drains inside 45
seconds. It is a constructor seam only: the production server is built
with the paths registry alone, so production always runs 45, and no
configuration key sets it.
Returns the server, not running and holding no listener. Host and WebSocket
listener port come from the web settings at start. An optional C<serving_port>
sets the public HTTP or HTTPS port used to validate browser Origin and Referer
authorities; if omitted, the runtime environment and then web configuration
are consulted.

=head2 start

  $server->start;

Reads the host and WebSocket listener port from the web settings, launches the
companion for a fresh generation and waits for its readiness record before
returning 1. A server already running returns 1 at once. A listener that cannot
bind dies naming the host and port. A setup failure or readiness timeout dies
after asking the child to stop. If child exit or registry cleanup is not
confirmed, the companion reference and failure remain available for a later
stop; a failed start never reports clean teardown while a listener may remain.

=head2 stop

  $server->stop;

Stops the owned companion, waits for and verifies that exact child process's
exit, then removes the registry file. A clean stop returns 1 and clears the
child and producer state. If child shutdown or registry cleanup fails, C<stop>
dies naming the unconfirmed action and retains the companion and registry
state for retry. A live companion is not signalled because it can still own
command producers. If the companion stopped but registry cleanup failed, a
later stop retries only registry cleanup; start remains blocked until cleanup
succeeds. A server that never ran, or already stopped cleanly,
returns 1. The bound port stays readable through C<port> until the next start.
On Windows, challenge-file ACL verification retries an account-name mismatch
with the canonical identity from bounded C<whoami> and keeps the fail-closed
result if the identities still do not match.

=head2 port

  my $port = $server->port;

Takes no argument and returns the port the listener bound to, which is the
real port when the settings asked for an ephemeral one, or undef before the
first successful start and after a failed one.

=head2 producer_count

  my $count = $server->producer_count;
  my $live  = $server->producer_count($subscription);

With no argument, returns how many producers are live, from the newest
registry snapshot the serving routine published. With a subscription string,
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

The child checks stdin EOF through the fully qualified
C<Developer::Dashboard::GoRoutine::stdin_eof> function. It does not import
that optional helper, so loading the WebSocket runtime does not require the
GoRoutine module to advertise it as an export.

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
      setup_seconds     => 30,    # optional; 30 is the production default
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
and must each be a non-negative number. start binds the listener
before anything is served, and a bind failure dies there,
synchronously, rather than leaving a half-started server behind.
start also waits for the serving routine's first setup outcome:
when the setup the loop serves with cannot be built - or does
not complete within setup_seconds - start dies carrying that
failure with the listener closed, so a started server is always
a serving one.

With C<< ssl => 1 >> the listener terminates TLS on the
websocket port (issue 547), so an HTTPS page's wss bridge
connects to the same server the plain ws bridge does. The
certificate is the dashboard pair, or the pair
C<ssl_cert_file> and C<ssl_key_file> name; the pair is proven
before the bind, and an expired, not yet valid or unusable
certificate is a failed start naming it, never a plain
listener standing in silence. Each TLS handshake is driven a
non-blocking slice at a time under the same handshake bound,
so a plain or stalled client wedges no other connection. The
pair is proven at start and proven again, its digest
included, in the serving routine's setup; the one TLS context
built there is reused by every accept, so no accept reads the
pair from disk, and a certificate deleted or rotated after
the start changes
nothing for an uninterrupted loop. If the loop exits,
automatic recovery rejects a changed digest and, after three
failed attempts, the worker retires; the next start is a
restart proving the pair then standing. In TLS mode
connections in a handshake are capped at 64 apart from the
open clients; plain admission is unchanged; a connection past the cap is
counted, as is every failed TLS upgrade or handshake. The server logs the
first event and each 64th event with its running count, so repeated failures
remain visible without producing one log line per connection. Nothing is
closed in silence.
Without ssl the plain listener is unchanged.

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
presented as the dashboard_session cookie) is required before any
subscription from a non-loopback peer is accepted, on every bind -
command, attach, collector and all-collectors alike, a specific LAN
address exactly as a 0.0.0.0 wide bind; a subscription of any kind
from a loopback peer is accepted with no session on any bind (the
exemption follows the peer, never the bind host, decided once at
accept time from the kernel-supplied address through Auth's IP
loopback semantics: 127.0.0.0/8, ::1, and an IPv4-mapped address as
the IPv4 address it is; an address that could not be obtained is
not loopback). The gate stands before any producer lookup, so a
refused peer is told no collector name or snapshot beside it.

Issue 573: the session is judged against the account as it stands
now, not only at admission, where a revoked session keeps the
standing named refusal exactly and is never told apart from no
session. A connection the gate admitted is session-bound: a sweep
about once a second, and a synchronous recheck before every send,
end it when the login no longer stands - password rotation, account
removal, logout of that session, an explicit revoke or expiry, a
corrupt record, or a session, account or layer that cannot be
judged, reading as no session with no deeper copy served,
landing the same way - well inside the pinned
10-second bound, with one refusal envelope of refusal_kind
C<session_revoked> under an identity it held, or the subscription
that bound it where it held none, its payload C<Session revoked: the
helper login is no longer valid - this connection is closed>, then
the standing drop. The envelope is best effort - one non-blocking
flush attempt starts a bounded drain of pending output; partial
writes and temporary backpressure retain the remainder for later
flushes, and a client that does not read is closed when the drain
deadline arrives. On output overflow the envelope may not queue or
write and the client may see only the priority close, which still
lands inside the bound. A session already in another draining phase
keeps its queued close frame and priority. Its deadline is shortened to
the earlier existing deadline or remaining ten-second bound, capped by a
shorter liveness setting; an expired budget closes immediately. A second
refusal is not appended after the existing close. The bridge has no C<session_revoked>
branch: it tests C<refusal_kind> only for C<send>, so an envelope
that arrives takes the ordinary subscription-refusal road, that
subscription not live unless the stale-unsubscribe shield consumes
it, with no redirect, and the reconnect replays what still stands
live into the gate. A loopback-exempt connection, and one no
subscription has admitted yet, is never swept, and other users
stream on untouched.

Subscriptions arrive as one text frame after the handshake.
Refusals are named where the socket can carry them: a malformed
subscription, an unknown collector, arguments on a collector
subscription, an unknown command and a security refusal each answer
with a text frame naming the cause, and so does a frame that is neither
a subscription nor one of the two verbs, with the connection staying
open. Delivery is best effort, though: every envelope queues behind
standing output, so a backed-up or non-reading client may never see it,
and one queued behind a backlog that then overflows is discarded with
the connection. One producer runs per identity; a second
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
subscriptions take input. The refusals of the send itself are named, with the
connection staying open: an identity not held; an identity that
takes no input (collector streams, the status streams and the
internal producers); a command that has already ended, kept
distinct from not held while the connection lives; and a full
input queue. Input is buffered per producer up to 64 KiB and a
payload larger than the bound is refused whole. Sending input
works the same on Windows as on the other platforms: the same
per-command queue, the same bound and the same refusals. A
session-bound connection whose login no longer stands is judged
before any of them and ended as above, the C<session_revoked>
envelope best effort and the close certain, so no input after a
revocation reaches a command.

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

C<64>; once full, a valid upgrade receives HTTP 503 with
C<Connection: close> before HTTP 101. The refusal increments the
handshake-refusal count, logged on the first refusal and each 64th refusal
after it.

=head2 MAX_OUT_BUFFER

C<1_048_576> bytes (1 MiB) that may queue for a client that is not reading,
past which that client is marked overflowed rather than growing the server.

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
gated on that same check for a non-loopback peer on every bind, a
specific LAN address included - the peer decides, never the bind
host. Admission is not the last judgement: a connection the gate
admitted is session-bound, swept about once a second and rechecked
before every send, and ended inside 10 seconds of the login being
cut or expiring, the named C<session_revoked> refusal best effort
where the socket can carry it and the close certain, so a stolen
or stale session keeps neither output nor input. The security shape
is the web's shape, not a new one.

=cut
