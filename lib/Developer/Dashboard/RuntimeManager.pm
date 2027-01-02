package Developer::Dashboard::RuntimeManager;

use strict;
use warnings;

our $VERSION = '6.59';

use Capture::Tiny qw(capture);
use Fcntl qw(:flock);
use File::Spec;
use IO::Socket::INET;
use POSIX qw(setsid);
use Scalar::Util qw(refaddr);
use Time::Local qw(timegm);
use Time::HiRes qw(sleep time);

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::DirEntries qw(sorted_dir_entries);
use Developer::Dashboard::TimeUtils qw(_now_iso8601);
use Developer::Dashboard::InternalCLI ();
use Developer::Dashboard::JSON qw(json_decode json_decode_stored json_decode_stored_state json_encode_stored);
use Developer::Dashboard::Platform qw(command_in_path is_windows);
use Developer::Dashboard::Web::Source qw(valid_port);
use Developer::Dashboard::ProcessSupervision qw(
    _current_perl_command
    _perl_library_args
    _descriptor_is_inherited_pipe
    _open_file_descriptors
    _overwrite_state_file_in_place
    _pid_is_running
    _lifetime_owner_pid
    _lifetime_owner_is_gone
    _lifetime_owner_poll_seconds
    _pid_namespace_id
    _powershell_command
    _powershell_single_quote
    _taskkill_command
    _netstat_command
    _process_exists
    _read_process_env_marker
    _reap_child_process
    _rename_path
    _replace_state_file
    _source_is_movable
    _unlink_path
    _helper_file_supports_internal_command
    _same_pid_namespace
    _close_inherited_fds
    _dashboard_core_helper_path
    _bounded_system
    _stop_deadline_spent
    _charged_sleep
    _lock_file_until_stop_deadline
    _refuse_unknown_stop_scan
    _rethrow_unknown_stop_scan
);

our $SIGNAL_MANAGER;
our $COLLECTOR_SUPERVISOR_MANAGER;
# Root of the procfs tree probed by _procfs_available; tests point it at a
# missing directory to reach the no-procfs fallback on a Linux host.
our $PROCFS_ROOT = '/proc';
# Issue 479: a termination burst sets these for its own sends only -
# one shared deadline for every process together, and no unchecked
# Windows tree kill. Direct _send_signal callers keep their contract.
our $_SIGNAL_DEADLINE;
our $_SIGNAL_NO_TREE;
# Issue 618, Ryan's ruling: 180 seconds, shared. One stop
# sets one absolute deadline in ProcessSupervision and every
# phase, burst, command and scan under it is charged to that
# one deadline, so the ceiling is a wall clock the whole stop
# answers inside, never a sum of sleeps each road counted for
# itself.
our $STOP_CEILING_SECONDS = 180;

# _under_stop_ceiling($work)
# Runs one stop entry's work under the shared ceiling. Where
# a deadline already stands it is inherited exact and left
# standing - stop_all's phases share its one deadline, and a
# direct entry under a caller's deadline never resets it.
# Where none stands this entry sets its own, 180 seconds
# from now, and local clears it on a die as on a return, so
# no spent deadline leaks into later commands.
# Input: code reference. Output: the work's own, in the
# caller's context.
sub _under_stop_ceiling {
    my ( $self, $work ) = @_;
    return $work->()
      if defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE;
    local $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE =
      time() + $STOP_CEILING_SECONDS;
    return $work->();
}

# _signal_burst_deadline()
# The 15 second burst wait, never past the shared stop
# deadline: a burst inside a stop may end sooner than the
# ceiling, never reset or outlive it, and a burst entered
# with the ceiling already spent waits for nothing.
# Input: none. Output: absolute deadline.
sub _signal_burst_deadline {
    my $burst = time() + 15;
    my $shared = $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE;
    return defined $shared && $shared < $burst ? $shared : $burst;
}

# new(%args)
# Constructs the runtime lifecycle manager.
# Input: config, files, paths, runner, and app_builder objects/callbacks.
# Output: Developer::Dashboard::RuntimeManager object.
sub new {
    my ( $class, %args ) = @_;
    my $config      = $args{config}      || die 'Missing config';
    my $files       = $args{files}       || die 'Missing file registry';
    my $paths       = $args{paths}       || die 'Missing path registry';
    my $runner      = $args{runner}      || die 'Missing collector runner';
    my $app_builder = $args{app_builder} || die 'Missing app builder';

    return bless {
        app_builder => $app_builder,
        collectors  => $args{collectors} ? $args{collectors} : Developer::Dashboard::Collector->new( paths => $paths ),
        config      => $config,
        files       => $files,
        paths       => $paths,
        runner      => $runner,
    }, $class;
}

# _write_web_starting_record($host, $port, $workers, $ssl)
# Issue 479, proof 1225: the staging helper titles itself
# before it binds, and the $0 rewrite destroys the environ
# marker - so between the title and the running record it
# was provable by nothing: a stop in that window warned it
# unproven, its late watch presented only starters and web
# listeners, and the helper bound both ports behind a stop
# that reported success. The identity record therefore
# stands before the title, as 'starting': pid, start token
# and scope, no web_pid, never a running claim - a stop
# proves the titled helper token-exact from it, and the
# running record replaces it before the serve serves.
# Publish the complete identity before the serve starts. A
# missing token returns false; a failed write propagates.
# Input: host, port, workers, ssl, and optional status.
# Output: the state writer's true value or a propagated error.
sub _write_web_starting_record {
    my ( $self, $host, $port, $workers, $ssl, $status, $session ) = @_;
    $status = 'starting' if !defined $status;
    my %identity = $self->_record_identity_fields( $$, 'serve' );
    return 0 if !defined $identity{startticks} && !defined $identity{starttime};
    return $self->_write_web_state(
        {
            host => $host, pid => $$ + 0, port => $port + 0,
            process_name => $self->_web_process_title( $host, $port ),
            started_at => _now_iso8601( tz => 'utc' ),
            status => $status, workers => $workers + 0,
            ssl => $ssl + 0,
            %{ $session || {} },
            %identity,
        }
    );
}

# _web_session_flags(%args)
# Issue 862: the serve session's editor and indicators values,
# normalised for the web record. A key is carried only when the
# caller defined it, so a start that never named the flags leaves
# the record without them and the web app falls back to the
# standing config for those keys, exactly as before.
# Input: optional no_editor and no_indicators values.
# Output: hash of the defined keys as 0 or 1 numbers.
sub _web_session_flags {
    my ( $self, %args ) = @_;
    my %flags;
    $flags{no_editor}     = $args{no_editor} ? 1 : 0     if defined $args{no_editor};
    $flags{no_indicators} = $args{no_indicators} ? 1 : 0 if defined $args{no_indicators};
    return %flags;
}

# _effective_web_workers($workers)
# Issue 862, narrowed contract (proof 1622 ruling): the
# Standalone server Plack uses on Windows serves a single
# process whatever count it is handed, so on Windows the
# effective worker count of any serve is 1. The web record
# reports the effective count, and the satisfies comparison
# is made effective-to-effective, so a standing Windows serve
# is never churned for carrying the count it truly serves.
# Off Windows the configured count is the effective count.
# Input: a configured worker count.
# Output: the effective worker count for this platform.
sub _effective_web_workers {
    my ( $self, $workers ) = @_;
    return $workers if !defined $workers;
    return 1 if is_windows() && $workers > 1;
    return $workers + 0;
}

# _adopt_running_session_flags(%args)
# Issue 862: a restart of a live session adopts the running
# record's editor and indicators values unless the caller named
# them itself - the flags were the session's, never the saved
# config's, so the config cannot supply them on a restart.
# Adoption reads only the liveness-pruned running record: a
# record left standing by a crashed session is not a live
# session speaking, and donates nothing.
# Input: optional no_editor and no_indicators values.
# Output: the input hash with any undefined key filled from the
# running web record when that record carries it.
sub _adopt_running_session_flags {
    my ( $self, %args ) = @_;
    return %args if defined $args{no_editor} && defined $args{no_indicators};
    my $record = eval { $self->running_web } || {};
    return %args if ref($record) ne 'HASH';
    $args{no_editor}     = $record->{no_editor}     if !defined $args{no_editor}     && defined $record->{no_editor};
    $args{no_indicators} = $record->{no_indicators} if !defined $args{no_indicators} && defined $record->{no_indicators};
    return %args;
}

# _clear_own_web_starting_record()
# A start that dies before its running record takes its
# starting record with it, where the record still names
# this process - a successor's record is never touched.
# Input: none. Output: true value.
sub _clear_own_web_starting_record {
    my ($self) = @_;
    eval {
        my $state = $self->web_state;
        $self->_cleanup_web_files($state)
          if $state && ( $state->{pid} // 0 ) == $$
          && ( $state->{status} // '' ) =~ /\A(?:starting|running)\z/;
        1;
    };
    return 1;
}

# start_web(%args)
# Starts the dashboard web service in foreground or background mode.
# Input: host, port, worker count, ssl flag, and foreground options.
# Output: server return value in foreground mode or child pid in background mode.
sub start_web {
    my ( $self, %args ) = @_;
    my $host = '127.0.0.1';
    if ( defined $args{host} ) {
        $host = $args{host};
    }
    my $port = 7890;
    if ( defined $args{port} ) {
        $port = $args{port};
    }
    my $workers = 1;
    if ( defined $args{workers} ) {
        $workers = $args{workers};
    }
    my $ssl = $args{ssl} ? 1 : 0;
    die 'Worker count must be a positive integer' if $workers !~ /^\d+$/ || $workers < 1;
    my $foreground = $args{foreground} ? 1 : 0;
    my %session = $self->_web_session_flags(%args);

    if ($foreground) {
        # Issue 479 hostile eight: a foreground serve is a
        # start, so the standing-record guard binds it too.
        # It used to write its own record over a standing
        # serve without asking, erasing that generation's
        # identity and spawning a second serve beside it.
        # Judged before anything is closed, built or bound;
        # this process itself is the serve being started,
        # never the standing holder it refuses over.
        $self->_refuse_start_over_standing_record(
            self_is_serve => 1, port => $port,
            prepared_starter_pid => $args{starter_pid},
        );
        $self->_close_inherited_fds( preserve_harness => 1 );
        local $ENV{DEVELOPER_DASHBOARD_WEB_SERVICE} = 1;
        local $ENV{DEVELOPER_DASHBOARD_WEB_HOST}    = $host;
        local $ENV{DEVELOPER_DASHBOARD_WEB_PORT}    = $port;
        local $ENV{DEVELOPER_DASHBOARD_WEB_WORKERS} = $workers;
        local $ENV{DEVELOPER_DASHBOARD_WEB_SSL}     = $ssl;
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT} =
          $self->{paths} ? $self->{paths}->state_root : '';
        # One record, before the title: the foreground serve
        # is this process, so its identity record is the
        # running record itself, written early enough that a
        # stop during the build proves it; a failed build
        # clears it below. No second write replaces it.
        $self->_write_web_starting_record( $host, $port, $workers, $ssl, 'running', \%session )
          or die "Dashboard foreground serve has no readable start token; no service was started\n";
        local $0 = $self->_web_process_title( $host, $port );
        my $server = eval { $self->{app_builder}->( host => $host, port => $port, workers => $workers, ssl => $ssl ) };
        if ( my $build_error = $@ ) {
            $self->_clear_own_web_starting_record;
            die $build_error;
        }
        # Issue 479: a foreground serve records itself -
        # pid, start token and scope - before it serves, so
        # a later stop proves it instead of guessing from a
        # title. Best effort beside the serve itself.
        eval { $self->{files}->write( 'web_pid', "$$\n" ); 1; };
        my $companion_started = eval { $self->_start_websocket_companion( $port, $host, %session ); 1 };
        if ( !$companion_started ) {
            my $companion_error = $@ || 'the websocket companion did not start';
            $self->_clear_own_web_starting_record;
            eval {
                my $state = $self->web_state;
                $self->_cleanup_web_files($state)
                  if $state && ( $state->{pid} // 0 ) == $$;
                1;
            };
            die $companion_error;
        }
        my $result    = eval { $server->run };
        my $run_error = $@;
        $self->_stop_companion_before_web_end;
        eval {
            my $state = $self->web_state;
            $self->_cleanup_web_files($state)
              if $state && ( $state->{pid} // 0 ) == $$
              && ( $state->{status} // '' ) eq 'running';
            1;
        };
        die $run_error if $run_error;
        return $result;
    }

    my $running = $self->running_web;
    $running = undef if $running && ( $running->{pid} // 0 ) == $$;
    return $running->{pid}
      if $running
      && $self->_running_web_satisfies_request( $running, $host, $port, $workers, $ssl, %session );

    # Refuse over a standing service before SSL preparation can
    # rewrite the certificate files that service is using.
    $self->_refuse_start_over_standing_record(
        port => $port,
        ( defined $args{starter_pid} ? ( prepared_starter_pid => $args{starter_pid} ) : () ),
    );

    # Issue 547 criterion 3: a background SSL start prepares
    # the dashboard pair in this parent, before any child
    # spawns. Legacy pairs inside their validity window are
    # regenerated; expired or not-yet-valid pairs still die
    # at the generation guard. A profile-passing pair with a
    # mismatched key is not regenerated and fails the proof.
    # Nothing spawns, binds or records behind a failed pair.
    if ($ssl) {
        require Developer::Dashboard::Web::Server;
        my @pair = eval {
            Developer::Dashboard::Web::Server::get_ssl_cert_paths();
        };
        if ( @pair == 2 ) {
            require Developer::Dashboard::Config;
            my $settings = Developer::Dashboard::Config->for_paths( $self->{paths} )->web_settings;
            my @certificate_hosts = @{ $settings->{ssl_subject_alt_names} || [] };
            push @certificate_hosts, $settings->{host}
              if defined $settings->{host}
              && !grep { $_ eq $settings->{host} } @certificate_hosts;
            my $prepared = eval {
                Developer::Dashboard::Web::Server::generate_self_signed_cert(
                    host          => $host,
                    hosts         => \@certificate_hosts,
                    validity_days => $settings->{ssl_validity_days},
                );
                1;
            };
            if ( !$prepared ) {
                my $error = $@ || 'the dashboard certificate pair could not be prepared';
                chomp $error;
                die "Dashboard SSL start refused: $error\n";
            }
            require Developer::Dashboard::WebSocket;
            my $proved = eval {
                Developer::Dashboard::WebSocket::_prove_ssl_pair(@pair);
                1;
            };
            if ( !$proved ) {
                my $error = $@ || 'the dashboard certificate pair is unusable';
                my $sentinel =
                  Developer::Dashboard::WebSocket::CERTIFICATE_DEATH();
                $error = substr( $error, length $sentinel )
                  if index( $error, $sentinel ) == 0;
                chomp $error;
                die "Dashboard SSL start refused: $error\n";
            }
        }
    }

    if (is_windows()) {
        return $self->_start_web_windows_background(
            host    => $host,
            port    => $port,
            workers => $workers,
            ssl     => $ssl,
            %session,
            starter_pid => $args{starter_pid},
        );
    }

    return $self->_start_web_background(
        host    => $host,
        port    => $port,
        workers => $workers,
        ssl     => $ssl,
        %session,
        starter_pid => $args{starter_pid},
    );
}

# _start_websocket_companion($serving_port, $session_host, %session)
# Starts the item 80 WebSocket server (Developer::Dashboard::WebSocket)
# alongside the foreground web service, so the websocket lifecycle
# follows the web: it starts with the web, on the web settings'
# websocket port, and its listener is released when the web stops.
# A companion that cannot start is reported as a warning for a
# plain web serve. Under an SSL serve, every companion start
# failure is fatal: the web must not be recorded as running when
# its required wss endpoint is unavailable. A retained companion
# is asked to start again so its own lifecycle check can detect a
# retired serving loop and restart that generation.
# Input: actual public HTTP or HTTPS serving port, and the
#        serve session's effective host when the caller is a
#        serve (issue 862: the companion binds the session host,
#        not the saved host a fresh Config would read; the value
#        is handed over, never saved globally). The session's
#        no_editor flag rides the same hand-over (issue 862):
#        the companion's command gates take the session flag
#        first, an explicit false included, with the saved
#        setting only as fallback; it is handed over, never
#        persisted.
# Output: true when the companion is running, false when it is not.
sub _start_websocket_companion {
    my ( $self, $serving_port, $session_host, %session ) = @_;
    my $ssl = $ENV{DEVELOPER_DASHBOARD_WEB_SSL} ? 1 : 0;
    my $started = eval {
        my $server = $self->{websocket_server};
        if ( !$server ) {
            require Developer::Dashboard::WebSocket;
            my %websocket_args = (
                paths => $self->{paths},
                ssl   => $ssl,
                ( defined $session_host ? ( host => $session_host ) : () ),
                ( defined $session{no_editor} ? ( no_editor => $session{no_editor} ) : () ),
            );
            my $public_port = defined $serving_port
              ? valid_port($serving_port)
              : valid_port( $ENV{DEVELOPER_DASHBOARD_WEB_PORT} );
            $websocket_args{serving_port} = $public_port
              if defined $serving_port || defined $public_port;
            $server = Developer::Dashboard::WebSocket->new(%websocket_args);
            # Issue 343, arm one: register this process's
            # companion teardown as the web server's close hook,
            # so a signal-driven close of the serve - whose
            # handler exits the process from inside the close -
            # runs the teardown before the exit, the same stop
            # the process's other endings run through
            # _stop_companion_before_web_end. The registration
            # stands before the companion's start, not after it
            # (CodeRabbit finding 4903465768, adjudicated
            # accepted): a companion whose start throws - its
            # port already held, say - leaves the web process
            # serving with no companion, and the hook is the
            # only signal-path entry to the web-end teardown;
            # registered here, the close still runs it, and the
            # helper it names covers the companion-never-started
            # case by design. Registered after the start, a
            # failed start left the close with no hook at all
            # and the recorded trees standing.
            require Developer::Dashboard::Web::StarmanServer;
            Developer::Dashboard::Web::StarmanServer->set_close_hook(
                sub { $self->_stop_companion_before_web_end } );
        }
        $server->start;
        $self->{websocket_server} = $server if !$self->{websocket_server};
        1;
    };
    if ( !$started ) {
        my $error = $@ || 'unknown error';
        chomp $error;
        # Issue 384, third CodeRabbit round, findings
        # 4911214115 and 4911214128, as ruled: a bind failure
        # is the one companion failure the staging parent
        # must learn of, and it learns it from the companion
        # itself, not from the port table - a listener on
        # another address of the realtime port is no
        # conflict, and a listener the table cannot read on
        # a host without procfs is still a conflict when the
        # bind says so. The outcome is recorded beside the
        # web state for the staging poll to read; every
        # other companion failure stays the warning it has
        # always been, here and in the foreground form.
        if ( $error =~ /Unable to bind the websocket listener/ ) {
            my $ws_port = $self->_configured_websocket_port;
            if ( defined $ws_port && !$self->_record_companion_bind_failure($ws_port) ) {
                my $record_file = $self->_companion_bind_failure_file;
                my $fallback = defined $record_file ? "$record_file.fallback" : 'unavailable';
                warn "Unable to record websocket bind failure for port $ws_port at "
                  . ( $record_file // 'unavailable' ) . " or $fallback\n";
            }
        }
        # Issue 547: no SSL serve is recorded as running unless
        # its required wss listener is ready. Every start failure
        # is fatal for SSL, while a plain serve keeps its warning
        # path.
        my $sentinel = Developer::Dashboard::WebSocket->can('CERTIFICATE_DEATH')
          ? Developer::Dashboard::WebSocket::CERTIFICATE_DEATH()
          : undef;
        if ($ssl) {
            $error = substr( $error, length $sentinel )
              if defined $sentinel && index( $error, $sentinel ) == 0;
            die "Dashboard websocket companion did not start: $error\n";
        }
        warn "Dashboard websocket companion did not start: $error\n";
        return 0;
    }
    return 1;
}

# _companion_bind_failure_file()
# The file the companion's bind outcome is recorded in for
# the staging parent, beside the web state file.
# Input: none.
# Output: file path, or undef when no file registry is held.
sub _companion_bind_failure_file {
    my ($self) = @_;
    my $files = $self->{files} or return undef;
    my $state_file = eval { $files->web_state };
    return undef if !defined $state_file || $state_file eq '';
    return "$state_file.companion-bind-failure";
}

# _record_companion_bind_failure($ws_port)
# Records that this process's realtime companion failed to
# bind its port, for the staging parent's poll. The record
# is the staging's only word on the companion's bind: a
# failure that cannot be published must not read as a
# success (fifth CodeRabbit round, finding 4912894275), so
# when the record's own path cannot be written - a
# directory squatting on it is the staged case - the record
# is published on the fallback path beside it, and the
# staging read checks both. A record neither path can take
# is the named residual: the staging then has no word, as
# before this record existed. The record carries the
# writing process's own pid as its attempt identity (sixth
# CodeRabbit round, finding 4915492840): the cleanup before
# a spawn cannot stop an overlapping earlier start from
# publishing its own failure afterwards, and a start must
# fail only on its own child's word, so the staging read
# accepts a record only from the child it is staging.
# Input: realtime port number.
# Output: true when a failure record is fully written to either path, false otherwise.
sub _record_companion_bind_failure {
    my ( $self, $ws_port ) = @_;
    my $file = $self->_companion_bind_failure_file;
    return 0 if !defined $file;
    my @failures;
    for my $path ( $file, "$file.fallback" ) {
        my $fh;
        if ( !open $fh, '>', $path ) {
            push @failures, "Unable to open $path: $!";
            next;
        }
        my $write_ok = print {$fh} "port=$ws_port\nkind=bind\nattempt=$$\n";
        my $write_error = $!;
        my $close_ok = CORE::close($fh);
        my $close_error = $!;
        return 1 if $write_ok && $close_ok;
        push @failures, !$write_ok
          ? "Unable to write $path: $write_error"
          : "Unable to close $path: $close_error";
    }
    warn "Unable to publish websocket bind failure record for port $ws_port: "
      . join( '; ', @failures ) . "\n";
    return 0;
}

# _companion_bind_failure_in($file, $ws_port, $attempt)
# Reports whether one bind-failure record file names a
# bind failure for one realtime port. Where an attempt pid
# is given, the record must also carry that attempt's
# identity: a record from another start, or one too old to
# carry an identity at all, is not this start's word.
# Input: file path, realtime port number, and an optional
# attempt pid.
# Output: true when the file records the port's failure
# for the named attempt.
sub _companion_bind_failure_in {
    my ( $self, $file, $ws_port, $attempt ) = @_;
    return 0 if !defined $file || !-f $file;
    open my $fh, '<', $file or return 0;
    my $text = do { local $/; <$fh> };
    close $fh;
    return 0 if !defined $text || $text !~ /^port=$ws_port$/m;
    if ( defined $attempt ) {
        return ( $text =~ /^attempt=$attempt$/m ) ? 1 : 0;
    }
    return 1;
}

# _companion_bind_failure_for($ws_port, $attempt)
# Reports whether a companion bind failure stands recorded
# for one realtime port, on either publication path. Where
# an attempt pid is given, only that attempt's record
# counts (finding 4915492840).
# Input: realtime port number and an optional attempt pid.
# Output: true when a bind failure is recorded for the
# port by the named attempt.
sub _companion_bind_failure_for {
    my ( $self, $ws_port, $attempt ) = @_;
    return 0 if !defined $ws_port;
    my $file = $self->_companion_bind_failure_file;
    return 0 if !defined $file;
    return 1 if $self->_companion_bind_failure_in( $file, $ws_port, $attempt );
    return $self->_companion_bind_failure_in( "$file.fallback", $ws_port, $attempt );
}

# _stop_websocket_companion()
# Stops the WebSocket companion started by _start_websocket_companion,
# releasing its listener. A no-op when this process holds none (the
# usual case for a control process stopping a background web child:
# the companion lives and dies inside the web process itself).
# Input: none; forwards the current absolute stop deadline when set.
# Output: true value, or dies naming what the companion's
# own stop was not proven to have stopped. Issue 479: the
# object leaves this process only on a clean stop. Deleting
# it first and warning over the death threw away the record
# of the survivors and returned stopped over them, and a
# second stop then read no companion as a clean one. Kept,
# the companion repeats its verdict to the next stop. A
# caller with more teardown to run captures the death,
# finishes that teardown, and carries the verdict into its
# own - stop_web's 0, the web end's death.
sub _stop_websocket_companion {
    my ($self) = @_;
    my $server = $self->{websocket_server};
    return 1 if !$server;
    $server->stop($Developer::Dashboard::ProcessSupervision::STOP_DEADLINE);
    delete $self->{websocket_server};
    return 1;
}

# _stop_companion_before_web_end()
# Issue 343, arm one: the web process's own ending runs the
# websocket companion's stop before the process writes its
# final state and exits, so the serve loop unwinds through
# its teardown over every live producer instead of the
# process ending around them and leaving their trees
# standing. Every ending of a web process that holds the
# companion comes through here: the signal-driven endings
# (the server's own signal handling ends the serve, control
# returns to the caller, and the companion stop runs here
# before the process goes on to its final state write and
# exit) and the natural endings alike. A second signal
# while the teardown runs takes the immediate exit - the
# escape hatch for a wedged teardown: the handlers installed
# for the duration of this call write the final state and
# exit at once, without waiting for the teardown they
# interrupt. A process holding no companion (the usual case
# for a control process) passes through untouched. The
# escape covers the no-companion branch too: that branch
# runs the recorded trees' termination, an escalation of
# its own, and a signal landing inside it takes the same
# immediate exit rather than the default disposition
# (issue 343, CodeRabbit finding 4915494862). The escape's
# exit path cashes the recorded trees out before it shuts
# the web down (Q finding 4923131945): the shutdown it
# routes through never reaches the termination, so a
# second signal landing inside the cash-out would
# otherwise exit with the records it had not reached
# abandoned. The escape's cash-out is the bounded form -
# the termination's TERM sweep without its window or KILL
# step - so the exit stays the immediate exit the escape
# exists to buy, and the KILL escalation defers to the
# next cash-out of the same records under the arm's
# two-cash-out discipline rather than being lost. The
# escape disarms itself first, so a third signal takes
# the default disposition instead of re-entering it.
# Input: none.
# Output: true value.
sub _stop_companion_before_web_end {
    my ($self) = @_;
    my $escape = sub {
        $SIG{TERM} = 'DEFAULT';
        $SIG{INT}  = 'DEFAULT';
        $SIG{HUP}  = 'DEFAULT';
        $self->{_ajax_escape_cashout} = 1;
        $self->_terminate_recorded_ajax_trees;
        $self->_shutdown_web('stopped');
    };
    local $SIG{TERM} = $escape;
    local $SIG{INT}  = $escape;
    local $SIG{HUP}  = $escape;
    if ( !$self->{websocket_server} ) {
        # No companion to stop, but the recorded Ajax trees
        # (issue 343, record arm) end in this same web-end
        # sequence: a web process whose companion never
        # started still holds spawns the stop must reach.
        # Issue 619: their verdict is this ending's too - a
        # recorded tree left standing dies loud here, its
        # record retained, never a clean end over it. The
        # escape above stays the bounded exit: it cashes
        # out TERM only and exits whatever stands.
        die "d2 web end: recorded ajax trees still standing; "
          . "their records are retained for a later cash-out\n"
          if !$self->_terminate_recorded_ajax_trees;
        return 1;
    }
    # Issue 479: a companion not proven stopped does not
    # strand the recorded trees below, and is not swallowed
    # by them either. The death is held while the rest of
    # the teardown runs, then rethrown, so no caller writes
    # a stopped final state or returns a clean end over the
    # survivors. The one caller that cannot die - the
    # serve's close hook, inside a close that exits the
    # process either way - already warns the death by name
    # and claims no stop; the producer record stands
    # retained on disk for a later cash-out.
    my $stopped = eval { $self->_stop_websocket_companion; 1 };
    my $companion_error = $stopped ? undef : ( $@ || 'unknown error' );
    # Issue 343, record arm: the recorded Ajax trees end in
    # the same web-end sequence, under the same escape
    # handlers, so a direct signal to a foreground serve
    # terminates them through the serve's own teardown and
    # not only through a control side's stop.
    my $trees_clean = $self->_terminate_recorded_ajax_trees;
    die $companion_error if defined $companion_error;
    die "d2 web end: recorded ajax trees still standing after "
      . "the companion stop; their records are retained for a "
      . "later cash-out\n"
      if !$trees_clean;
    return 1;
}

# serve_ssl_backend_foreground(%args)
# Rebuilds the normal web application in the isolated TLS backend helper and
# runs its Starman runner against the frontend's internal loopback endpoint.
# Input: internal host, internal port, and worker count.
# Output: backend runner exit status.
# Named residual (issue 479 register, at the signal seam):
# the SSL watchdog is issue 527, not closed here.
sub serve_ssl_backend_foreground {
    my ( $self, %args ) = @_;
    my $host = $args{host} // die 'Missing SSL backend host';
    my $port = $args{port} // die 'Missing SSL backend port';
    my $workers = $args{workers} // 1;
    die 'SSL backend port must be a positive integer' if $port !~ /\A\d+\z/ || $port < 1;
    die 'Worker count must be a positive integer' if $workers !~ /\A\d+\z/ || $workers < 1;
    my $server = $self->{app_builder}->(
        host    => $host,
        port    => $port,
        workers => $workers,
        ssl     => 1,
    );
    require Developer::Dashboard::Web::Server::Daemon;
    my $daemon = Developer::Dashboard::Web::Server::Daemon->new(
        host          => $host,
        port          => $port,
        internal_host => $host,
        internal_port => $port,
    );
    return $server->_run_ssl_backend_process($daemon);
}

# _terminate_spawned_web_child($pid)
# Takes down a staging child whose start is being
# abandoned, with its family: the child can already have
# entered the server run and forked the serve's workers
# when the abort lands, and a kill on the child alone
# leaves those workers orphaned on the serve's ports
# (issue 384, the realtime-held staging cell, build 721
# test 346 on the ARM64 leg). The family is read from the
# process rows; without rows the child alone is taken,
# which is the reach the abort had.
#
# Issue 515: one census of a running family is not the
# family. The master can still be starting its workers,
# or respawning one, while the census walks, and a worker
# forked during or after it is invisible to the kill and
# holds the web port forever once its master is gone
# (build 962 test 455, workers ppid 1 in accept through a
# 90-second watch). So the child is stopped before any
# census, every member a census finds is stopped as it is
# found, and the census repeats until it finds nobody new
# with everyone standing stopped twice running - a fork
# already inside the kernel when its parent was stopped
# can land after the census that saw the parent stopped,
# which is what the second quiet census is for. Only a
# closed family is killed, in reverse with the child
# last, and every member is then verified dead by pid and
# start ticks, survivors killed again inside the bound: a
# pid standing under different ticks is a new process and
# is never touched. Ticks are captured once, at first
# sight, and every kill but the child's own is gated on
# them: a member whose ticks were never read, or whose
# pid stands under other ticks in the last census, is
# gone and is never killed by bare pid. The child itself
# is unreaped, so its pid cannot have been recycled. Both
# loops are bounded, so a member
# wedged in the kernel delays the teardown by the bound
# and no more. Expiry is not closure: a family that never
# closed inside the census bound may hold a worker forked
# after the last census, so the teardown warns that
# cleanup is incomplete rather than treating the collected
# family as complete in silence. The ticks gate reads a
# census snapshot, so a pid recycled between that census
# and its signal is a narrow remaining window; the members
# stand stopped across it, which is what keeps it narrow.
# Input: spawned child pid.
# Output: the child's wait status.
sub _terminate_spawned_web_child {
    my ( $self, $pid, $anchor ) = @_;
    # Issue 479: a detached spawn is not an unreaped child
    # whose number cannot move. Where the spawner captured
    # its token, the holder is rechecked token exact before
    # anything is STOPped or KILLd: a stranger recycled onto
    # the number, a holder with no comparable token, and a
    # number nobody lists take no signal at all. No anchor
    # is the established direct-child road.
    # Issue 479 C3: an anchor hash whose token capture
    # failed is a bare number in a hash - it fell through
    # this recheck and KILLd whatever held the number. An
    # anchor was offered, so the direct-child road is not
    # available: nobody is signalled, and the start names
    # its failure without waiting on a stranger. Issue 619:
    # nobody signalled is an incomplete family reach, and
    # it is said here, not left as a silent teardown - the
    # child and any worker it forked may stand on the ports.
    if ( ref $anchor eq 'HASH'
        && !defined $anchor->{ticks}
        && !defined $anchor->{started} )
    {
        warn "Dashboard web staging cleanup incomplete: the spawned child's token was never captured, so neither it nor its family could be proven or ended; a worker may still stand\n";
        return undef;
    }
    my $root_proof = $self->_checked_proof(
        ref $anchor eq 'HASH' ? 'spawn-anchor' : 'unreaped-direct-child',
        $pid );
    if ( ref $anchor eq 'HASH' ) {
        my $now = eval { $self->_identity_token($pid) };
        my $judged;
        for my $key (qw(ticks started)) {
            next if !$now || !defined $anchor->{$key} || !defined $now->{$key};

            # Ticks decide alone where both sides carry them
            # (C1); the epoch is the fallback.
            $judged = "$anchor->{$key}" eq "$now->{$key}" ? 1 : 0;
            last;
        }
        if ( !$judged ) {
            warn "Dashboard web staging cleanup incomplete: the spawned child's holder could not be proven its own generation, so its family was not censused or ended; a worker it forked may still stand\n";
            return Developer::Dashboard::GoRoutine::wait_process($pid);
        }
    }
    my @family = ($pid);
    my %ticks;
    my %last;
    if ( $self->_procfs_available ) {
        $self->_gated_kill( 'STOP', $root_proof, $pid );
        my %known = ( $pid => 1 );
        my $quiet = 0;
        my $until = time() + 10;
        while ( $quiet < 2 && time() < $until && !_stop_deadline_spent() ) {
            my $rows = $self->_proc_tree_rows or last;
            my ( %children_of, %row_of );
            for my $row ( @{$rows} ) {
                push @{ $children_of{ $row->{ppid} } }, $row->{pid};
                $row_of{ $row->{pid} } = $row;
            }
            my @queue = ($pid);
            my %seen  = ( $pid => 1 );
            my @new;
            while (@queue) {
                my $p = shift @queue;
                for my $kid ( @{ $children_of{$p} || [] } ) {
                    next if $seen{$kid}++;

                    # Issue 479: ppid alone is a number. A kid
                    # older than the process holding its parent
                    # pid names a reused pid, not this spawn's
                    # family, and is never STOPped or KILLd.
                    next if !$row_of{$p} || !$row_of{$kid}
                      || !_started_not_before( $row_of{$kid}, $row_of{$p} );

                    # Issue 619 hostile two: bound descent is
                    # not ownership over a neighbour. Another
                    # runtime's marked process launched from
                    # this spawn's worker breaks the family
                    # there, as the late watch already holds -
                    # never STOPped, never KILLd, and no block
                    # on the census closing.
                    next if $self->_positively_foreign_pid($kid);
                    push @queue, $kid;
                    push @new, $kid if !$known{$kid}++;
                }
            }
            %last = %row_of;
            $ticks{$_} = $row_of{$_}{ticks}
              for grep { $row_of{$_} && !exists $ticks{$_} } @family, @new;
            if (@new) {
                $self->_gated_kill( 'STOP',
                    $self->_checked_proof( 'bound-descent-from-spawn', @new ),
                    @new );
                push @family, @new;
                $quiet = 0;
            }
            elsif ( grep { $row_of{$_} && $row_of{$_}{state} !~ /\A[TtZX]\z/ } @family ) {
                $quiet = 0;
            }
            else {
                $quiet++;
            }
            _charged_sleep 0.02 if $quiet < 2;
        }
        warn "Dashboard web staging cleanup incomplete: the spawned child's family did not close inside the census bound, so a late worker may still stand\n"
          if $quiet < 2;
    }
    else {
        # Issue 619 hostile: without procfs (macOS, Windows)
        # the abort took the child alone and said nothing,
        # while workers the child already forked may stand
        # on the ports - the census-bound expiry above warns
        # in exactly this shape. No listing this teardown can
        # stop a family from is a loud limit, never a silent
        # complete; the child itself still ends below, and
        # nobody else is touched on suspicion.
        warn "Dashboard web staging cleanup incomplete: no procfs family census on this platform, so only the spawned child itself is ended and a worker it already forked may still stand\n";
    }
    for my $member ( reverse @family ) {
        if ( $member != $pid
            && !( defined $ticks{$member}
                && $last{$member}
                && defined $last{$member}{ticks}
                && $last{$member}{ticks} == $ticks{$member} ) )
        {

            # A member still listed live whose ticks were
            # never readable is unprovable, not gone: named,
            # never KILLd by bare pid. A changed token is a
            # new process and a vanished row is dead; neither
            # is this spawn's survivor.
            warn "Dashboard web staging cleanup incomplete: family pid $member stands with no readable start token, so it was named and never signalled by bare pid\n"
              if $last{$member}
              && ( $last{$member}{state} || '' ) ne 'Z'
              && !( defined $ticks{$member} && defined $last{$member}{ticks} );
            next;
        }
        $self->_gated_terminate(
            $member == $pid
            ? $root_proof
            : $self->_checked_proof( 'spawn-family-ticks-exact', $member ),
            $member, 'KILL' );
    }
    my $status = Developer::Dashboard::GoRoutine::wait_process($pid);
    my $until  = time() + 5;
    while ( @family > 1 && time() < $until && !_stop_deadline_spent() ) {
        my $rows = $self->_proc_tree_rows or last;
        my %row_of = map { $_->{pid} => $_ } @{$rows};
        my @standing = grep {
            $row_of{$_}
              && defined $ticks{$_}
              && defined $row_of{$_}{ticks}
              && $row_of{$_}{ticks} == $ticks{$_}
              && $row_of{$_}{state} ne 'Z'
        } @family[ 1 .. $#family ];
        last if !@standing;
        $self->_gated_terminate(
            $self->_checked_proof( 'spawn-family-ticks-exact', @standing ),
            $_, 'KILL' )
          for @standing;
        _charged_sleep 0.05;
    }
    if ( @family > 1 ) {

        # Issue 619: the verify bound expiring, or its
        # listing failing, is not the family dead. One last
        # listing names a ticks-exact survivor by pid; no
        # listing names the limit. Either way the start that
        # dies above this teardown is told its cleanup was
        # incomplete, in the same shape as every twin.
        my $rows = $self->_proc_tree_rows;
        if ( !defined $rows ) {
            warn "Dashboard web staging cleanup incomplete: the family verify listing failed, so a worker may still stand unjudged\n";
        }
        else {
            my %row_of = map { $_->{pid} => $_ } @{$rows};
            warn "Dashboard web staging cleanup incomplete: family pid $_ still standing after KILL inside the verify bound\n"
              for grep {
                $row_of{$_}
                  && defined $ticks{$_}
                  && defined $row_of{$_}{ticks}
                  && $row_of{$_}{ticks} == $ticks{$_}
                  && $row_of{$_}{state} ne 'Z'
              } @family[ 1 .. $#family ];
        }
    }
    return $status;
}


# _complete_record_or_no_pid($data, $kind)
# Issue 617: a live pid is published only with its start
# token. Only self-knowledge may mint that token: a writer
# handed another live pid with none drops it, never reads a
# stranger's token and publishes it as proven own (a child
# may have died and its pid recycled); a failed self read
# drops the pid too,
# never publishes it tokenless (a tokenless record blocks
# its own instance while no stop may signal it). A pid not
# running is bookkeeping no gate can prove either way and
# is left as the caller wrote it. A liveness probe error is
# surfaced to the writer, which must not persist an
# unverified pid.
# Input: record hash reference and kind. Output: record.
sub _complete_record_or_no_pid {
    my ( $self, $data, $kind ) = @_;
    return $data if ref $data ne 'HASH';
    $data = { %$data };
    for my $key (qw(startticks starttime)) {
        delete $data->{$key}
          if defined $data->{$key}
          && ( $data->{$key} !~ /\A[1-9]\d*\z/ );
    }
    my $pid = $data->{pid};
    return $data if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    return $data
      if ( defined $data->{startticks} && $data->{startticks} ne '' )
      || ( defined $data->{starttime} && $data->{starttime} ne '' );
    my $running = eval { $self->_pid_is_running($pid) };
    die "Unable to verify process $pid liveness before publishing its identity record: $@"
      if $@;
    return $data if !$running;
    delete @{$data}{qw(startticks starttime)};
    if ( $pid != $$ ) { delete $data->{pid}; return $data }
    my %fields = eval { $self->_record_identity_fields( $pid, $kind ) };
    if ( defined $fields{startticks} || defined $fields{starttime} ) {
        $data->{$_} = $fields{$_}
          for grep { defined $fields{$_} && !defined $data->{$_} }
          qw(startticks starttime runtime home kind);
        $data->{startticks} = $fields{startticks} if defined $fields{startticks};
        $data->{starttime}  = $fields{starttime}  if defined $fields{starttime};
    }
    else {
        delete $data->{pid};
    }
    return $data;
}

# _name_unproven_identity_records()
# Issue 617: every live record this runtime cannot prove -
# tokenless legacy, or a token that mismatches the holder -
# is named by kind and pid on one line, never signalled,
# never adopted, and never silently clobbered by the road
# that is about to start or stop over it. Ajax records the
# reader skips for an empty token are read raw here, or a
# stop could never see one to name.
# Input: none. Output: true when the record census completes.
# Dies when a record directory, record file, or process
# liveness probe cannot be read, so a failed census is not
# reported as a clean naming pass.
sub _name_unproven_identity_records {
    my ($self) = @_;
    return 1 if !ref $self || !$self->{paths};
    my @records = $self->_identity_records( strict => 1 );
    if ( $self->{files} ) {
        my $dir = $self->{files}->ajax_spawn_records_dir;
        die "Unable to resolve ajax spawn record directory\n" if !defined $dir || $dir eq '';
        if ( -e $dir || -l $dir ) {
            die "Ajax spawn record path is not a directory: $dir\n" if !-d $dir;
        }
        if ( -d $dir ) {
            opendir my $dh, $dir or die "Unable to read ajax spawn record directory $dir: $!\n";
            my @names;
            while (1) {
                $! = 0;
                my $name = readdir $dh;
                if ( !defined $name ) {
                    die "Unable to finish reading ajax spawn record directory $dir: $!\n" if $!;
                    last;
                }
                push @names, $name;
            }
            for my $name ( sort grep { /\A\d+(?:-\d+)?\.record\z/ } @names ) {
                my $path = File::Spec->catfile( $dir, $name );
                next if !-f $path;
                open my $fh, '<', $path or die "Unable to read ajax spawn record $path: $!\n";
                my %rec = ( kind => 'ajax' );
                while (1) {
                    $! = 0;
                    my $line = <$fh>;
                    if ( !defined $line ) {
                        die "Unable to finish reading ajax spawn record $path: $!\n" if $!;
                        last;
                    }
                    chomp $line;
                    $rec{$1} = $2
                      if $line =~ /\A(pid|starttime|startticks|runtime|home)=(.*)\z/;
                }
                CORE::close $fh or die "Unable to close ajax spawn record $path: $!\n";
                next if !defined $rec{pid} || $rec{pid} !~ /^\d+$/;
                delete $rec{starttime}
                  if defined $rec{starttime} && $rec{starttime} !~ /^\d+$/;
                push @records, \%rec
                  if !grep { ( $_->{kind} // '' ) eq 'ajax'
                    && ( $_->{pid} // 0 ) == $rec{pid} } @records;
            }
            closedir $dh or die "Unable to close ajax spawn record directory $dir: $!\n";
        }
    }
    for my $rec (@records) {
        my $pid  = $rec->{pid};
        my $kind = $rec->{kind} || 'serve';
        next if !defined $pid || $pid !~ /^\d+$/ || $pid < 1 || $pid == $$;
        next if !$self->_pid_is_running($pid);
        my $key = join ':', $kind, $pid,
          ( $rec->{startticks} // '' ), ( $rec->{starttime} // '' );
        next if $self->{_617_named}{$key}++;
        my $has_token = defined $rec->{startticks} || defined $rec->{starttime};
        my $proven = eval { $self->_proven_own_pid( $pid, kind => $kind ) };
        next if $proven && $has_token;
        my $word = ( defined $rec->{startticks} || defined $rec->{starttime} )
          ? 'unproven mismatched legacy' : 'tokenless legacy unproven';
        warn "d2: $word $kind record naming pid $pid is left standing, "
          . "never signalled and never adopted\n";
    }
    return 1;
}

# prepare_serve_workers_start(%args)
# Issue 617: a serve workers starter that will actually
# start the web service proves itself from birth. Before
# any helper it mints the complete serve record - pid,
# start token, runtime/home scope, host and port - so its
# own instance can prove and stop it pre-helper, and no
# neighbour can. A token that cannot be read mints no
# record or pidfile; Ryan's 19 Dec ruling requires a loud
# warning and continuation to the helper launch. The test-mode hold
# seam stands between the record and serve_all: when
# DD_TEST_MODE stands and DD_TEST_HOLD_SERVE_WORKERS names
# a path, "<path>.held" carries exactly the starter pid
# and one newline, and the road waits for "<path>.release"
# or a bound (600 seconds, or a positive
# DD_TEST_HOLD_SERVE_WORKERS_BOUND in test mode), then
# proceeds with the serve either way.
# Input: host, port and workers. Output: starter pid integer.
sub prepare_serve_workers_start {
    my ( $self, %args ) = @_;
    $self->_refuse_start_over_standing_record( self_is_serve => 1, port => $args{port} );
    my %fields = $self->_record_identity_fields( $$, 'serve' );
    if ( !defined $fields{startticks} && !defined $fields{starttime} ) {
        warn "Dashboard serve workers starter pid $$ has no readable start token; no record will be published, proceeding to helper launch\n";
        return $$;
    }
    my $starting_state = $self->_write_web_state(
        {
            host => $args{host}, pid => $$ + 0, port => $args{port} + 0,
            process_name => $self->_web_process_title( $args{host}, $args{port} ),
            started_at => _now_iso8601( tz => 'utc' ),
            status => 'starting', workers => ( $args{workers} || 1 ) + 0,
            %fields,
        }
    );
    die "Unable to publish Dashboard web starting state; serve-worker startup aborted\n"
      if ref $starting_state ne 'HASH';
    $self->{files}->write( 'web_pid', "$$\n" );
    my $hold = $ENV{DD_TEST_HOLD_SERVE_WORKERS};
    if ( defined $ENV{DD_TEST_MODE} && $ENV{DD_TEST_MODE} ne ''
        && $ENV{DD_TEST_MODE} ne '0' && defined $hold && $hold ne '' ) {
        my $bound = $ENV{DD_TEST_HOLD_SERVE_WORKERS_BOUND};
        $bound = defined $bound && $bound =~ /\A\d+(?:\.\d+)?\z/ && $bound > 0
          ? ( $bound > 600 ? 600 : $bound + 0 ) : 600;
        warn "d2: test hold for serve workers armed with bound $bound seconds\n";
        if ( open my $fh, '>', "$hold.held" ) {
            print {$fh} "$$\n" or die "Unable to write $hold.held: $!";
            CORE::close $fh or die "Unable to close $hold.held: $!";
        }
        else {
            die "Unable to arm serve-workers test hold $hold.held: $!";
        }
        my $until = time() + $bound;
        sleep 0.05 while time() < $until && !-e "$hold.release";
    }
    return $$;
}

# _refuse_start_over_standing_record()
# Issue 479: a start cleaned the web files unconditionally,
# so a record a stop had retained over a standing holder -
# proven through TERM and KILL, unreadable, or dropped
# unproven at the TERM - was thrown away by the next start,
# identity and all, and a second serve spawned beside it.
# A recorded pid still running is a named failure here,
# before anything is cleaned or spawned; a dead recorded
# pid keeps the established clean start.
# Input: none. Output: true, or dies naming the holder.
sub _refuse_start_over_standing_record {
    my ( $self, %opts ) = @_;
    my $state = eval { $self->web_state } || {};
    my $pid   = $state->{pid};
    $pid = undef
      if !defined $pid || $pid !~ /^\d+$/ || $pid < 1
      || $pid == $$;
    $pid = undef
      if defined $pid && defined $opts{prepared_starter_pid}
      && $opts{prepared_starter_pid} =~ /\A\d+\z/
      && $pid == $opts{prepared_starter_pid}
      && ( $state->{status} // '' ) eq 'starting'
      && ( $state->{kind} // '' ) eq 'serve'
      && ( defined $state->{startticks} || defined $state->{starttime} );
    if ( defined $pid && $self->_pid_is_running($pid)
        && !eval { $self->_proven_own_pid( $pid, kind => 'serve' ) } )
    {
        my $has_token = defined $state->{startticks} || defined $state->{starttime};
        my $wrong_kind = defined $state->{kind} && $state->{kind} ne ''
          && $state->{kind} ne 'serve';
        my $foreign_scope = !$self->_record_in_scope($state);
        my $recycled = $self->_record_holder_recycled( $state, $pid );
        if ( $has_token && !$wrong_kind && !$foreign_scope && !$recycled ) {
            die "Dashboard web service record retained: recorded pid $pid has an unreadable or incomparable start token; no second serve is spawned beside it\n";
        }
        # Issue 617: liveness alone refused every start for
        # ever over a tokenless or mismatched record, while
        # a stop correctly refused to signal the unproven
        # holder - the deadlock. Named, never signalled,
        # and the start proceeds over it. A proven holder,
        # stopped status and all, still refuses below.
        my $word = ( defined $state->{startticks} || defined $state->{starttime} )
          ? 'unproven mismatched legacy' : 'tokenless legacy unproven';
        warn "d2: $word serve record naming pid $pid is left standing, "
          . "never signalled and never adopted\n";
        $pid = undef;
    }
    if ( defined $pid && $self->_pid_is_running($pid) ) {

        # A listing that stands and does not name the pid is
        # that generation gone, whatever a liveness read said.
        # Issue 619 hostile two: so is a holder the record's
        # own token positively mismatches, and one another
        # runtime's marker proves a neighbour - the recorded
        # generation is gone on positive evidence, and
        # refusing every start until a stranger dies is the
        # availability loss inverted. Neither releases the
        # port judgement below: a worker of this runtime may
        # still hold the recorded port behind a recycled
        # master, and an unresolved holder there still
        # refuses. Missing or incomparable identity keeps
        # the record in place until the holder can be judged.
        my $rows = eval { $self->_identity_rows };
        die "Dashboard web service record retained: recorded pid $pid is still "
          . "standing, so its record is not cleaned away and no second serve "
          . "is spawned beside it; stop it first\n"
          if ( !defined $rows || grep { $_->{pid} == $pid } @$rows )
          && !$self->_positively_foreign_pid($pid)
          && !$self->_record_holder_recycled( $state, $pid, $rows );
    }

    # Issue 479 hostile eight: the recorded master is not
    # the whole serve. A dead master over a live proven
    # listener on the recorded port - a worker that kept
    # the socket, a generation a stop retained - was
    # cleaned away and a second serve spawned beside the
    # survivor, because this guard judged the master alone.
    # A listener the central gate proves this runtime's
    # serve retains the record exactly as a standing
    # master does; an unproven one is judged below, and
    # nothing on the port keeps the clean start.
    my $port = $state->{port};
    return 1 if !defined $port || $port !~ /^\d+$/ || $port < 1;
    my @listeners = grep {
        defined $_ && /^\d+$/ && $_ > 0
          && !( $opts{self_is_serve} && $_ == $$ )
          && $self->_pid_is_running($_)
    } eval { $self->_listener_pids_for_port($port) };
    return 1 if !@listeners;
    my $proven = eval { $self->_identity_gate( \@listeners, kind => 'serve' ) }
      || {};
    my @standing = grep { $proven->{$_} } @listeners;
    die "Dashboard web service record retained: proven listener pid(s) "
      . join( ', ', @standing )
      . " still hold recorded port $port, so its record is not cleaned "
      . "away and no second serve is spawned beside it; stop it first\n"
      if @standing;

    # Issue 619, Ryan ruling: master-dead is a loud limit,
    # no worker records. A listener on the recorded port
    # the gate cannot prove may be this runtime's own
    # orphaned worker, and cleaning the record away to
    # spawn beside it threw away the only identity standing
    # and read as a start over remains nobody had named.
    # Listed is not judged: no process table at all (the
    # macOS shape), a holder the table does not name, and
    # a listed holder the gate refuses - on Windows the
    # CIM listing always names it and no marker can be read
    # there, on Linux an env-cleared or unreadable worker
    # is listed the same way - are one shape, because a
    # gate refusal says unprovable, not stranger, and the
    # same port cannot be bound either way. A same-port
    # start therefore refuses on every road through here
    # (background, foreground, Windows), naming pid and
    # port, the record retained and nothing signalled on
    # suspicion; the manual step is the operator's, stated
    # in the death. A different requested port is not
    # blocked by the old recorded one; no record retains
    # nothing, and a holder with no record behind it stays
    # the staging foreign check's to name. No port asked
    # (the restart cleanup judgement) judges the recorded
    # port itself, so unprovable remains keep it.
    return 1
      if defined $opts{port}
      && ( $opts{port} !~ /^\d+$/ || $opts{port} != $port );
    return 1 if !defined $state->{pid};
    # Hostile two: a gate refusal says unprovable, another
    # runtime's readable marker says neighbour. The
    # neighbour retains no record of this runtime's - the
    # staging foreign check is what names a held port, on
    # the start that actually tries to bind it - while
    # every merely unprovable holder above still refuses,
    # a holder the master's record mismatches included:
    # that mismatch releases the master's claim, never the
    # port's, since an orphaned worker reusing the number
    # reads exactly the same.
    my @unprovable = grep {
        !$proven->{$_} && !$self->_positively_foreign_pid($_)
    } @listeners;
    return 1 if !@unprovable;
    die "Dashboard web service record retained: recorded pid "
      . ( $state->{pid} // 'unknown' )
      . " has no proven listener generation; unprovable listener pid(s) "
      . join( ', ', @unprovable )
      . " still hold recorded port $port - possibly this runtime's "
      . "own orphaned workers nothing can prove, so they are "
      . "named, never signalled, and no second serve is spawned "
      . "beside them; end them by hand or start on another port\n";
}


# _publish_spawned_web_state($state, $spawn_pid, $anchor)
# Writes one complete listener record and its pidfile. If the state record
# fails, ends only the spawned family identified by its anchor and reports
# publication and teardown errors. If the state record commits but pidfile
# publication fails, leaves that complete state discoverable and fails without
# terminating the recorded listener.
# Input: state hash, spawned root pid, and captured identity anchor.
# Output: published listener pid or a qualified error.
sub _publish_spawned_web_state {
    my ( $self, $state, $spawn_pid, $anchor ) = @_;
    die 'Missing web state payload' if ref $state ne 'HASH';
    die 'Missing spawned web process identity' if !defined $spawn_pid || ref $anchor ne 'HASH';
    die 'Spawned web state has no complete identity'
      if !defined $state->{pid}
      || ( !defined $state->{startticks} && !defined $state->{starttime} )
      || !defined $state->{kind}
      || !defined $state->{runtime}
      || !defined $state->{home};

    my $state_published = 0;
    my $published = eval {
        $self->_write_web_state($state)
          or die "Web state writer refused the complete spawned identity\n";
        $state_published = 1;
        $self->{files}->write( 'web_pid', "$state->{pid}\n" );
        1;
    };
    return $state->{pid} if $published;

    my $publish_error = $@ || 'unknown web state publication failure';
    chomp $publish_error;
    if ($state_published) {
        die "Unable to publish dashboard web identity for spawned process $spawn_pid: "
          . "$publish_error; complete listener state remains published for discovery\n";
    }
    my $cleanup_status;
    my $cleanup_ok = eval {
        $cleanup_status = $self->_terminate_spawned_web_child( $spawn_pid, $anchor );
        1;
    };
    if ( !$cleanup_ok ) {
        my $cleanup_error = $@ || 'unknown spawned-family teardown failure';
        chomp $cleanup_error;
        die "Unable to publish dashboard web identity for spawned process $spawn_pid: "
          . "$publish_error; spawned-family teardown also failed: $cleanup_error\n";
    }
    die "Unable to publish dashboard web identity for spawned process $spawn_pid: "
      . "$publish_error; spawned-family teardown completed with status "
      . ( defined $cleanup_status ? $cleanup_status : 'unknown' ) . "\n";
}

# _start_web_background(%args)
# Launches the web listener as an independently supervised GoRoutine child and
# persists its identity after the configured endpoint accepts connections.
# Input: host, port, worker count, ssl flag, and optional starter pid.
# Output: listener process id; dies with the child status if startup fails.
sub _start_web_background {
    my ( $self, %args ) = @_;
    my $host = defined $args{host} ? $args{host} : '127.0.0.1';
    my $port = defined $args{port} ? $args{port} : 7890;
    my $workers = defined $args{workers} ? $args{workers} : 1;
    my $ssl = $args{ssl} ? 1 : 0;

    my $prepared = eval { $self->web_state } || {};
    my $keep_prepared = defined $args{starter_pid}
      && $args{starter_pid} =~ /\A\d+\z/;
    warn "d2: prepared serve handoff mismatch: expected pid "
      . ( $args{starter_pid} // 'undef' ) . ", record pid "
      . ( $prepared->{pid} // 'undef' ) . ", status "
      . ( $prepared->{status} // 'undef' ) . ", kind "
      . ( $prepared->{kind} // 'undef' ) . ", token "
      . ( defined $prepared->{startticks} || defined $prepared->{starttime} ? 'present' : 'absent' )
      . "\n"
      if defined $args{starter_pid}
      && ( ( $prepared->{pid} // 0 ) != $args{starter_pid}
        || ( $prepared->{status} // '' ) ne 'starting'
        || ( $prepared->{kind} // '' ) ne 'serve'
        || ( !defined $prepared->{startticks} && !defined $prepared->{starttime} ) );
    $self->_refuse_start_over_standing_record(
        port => $port, ( $keep_prepared ? ( prepared_starter_pid => $args{starter_pid} ) : () ) );
    $self->_cleanup_web_files if !$keep_prepared;
    my @command = $self->_background_web_command(
        host    => $host,
        port    => $port,
        workers => $workers,
        ssl     => $ssl,
        $self->_web_session_flags(%args),
        starter_pid => $args{starter_pid},
    );
    require Developer::Dashboard::GoRoutine;
    my $log = $self->{files}->dashboard_log;
    my $pid;
    {
        # The pre-helper hold belongs only to this starter. Passing it to
        # the foreground helper would arm a second hold after release and
        # prevent that helper from ever binding the requested port.
        local $ENV{DD_TEST_HOLD_SERVE_WORKERS};
        local $ENV{DD_TEST_HOLD_SERVE_WORKERS_BOUND};
        delete @ENV{qw(DD_TEST_HOLD_SERVE_WORKERS DD_TEST_HOLD_SERVE_WORKERS_BOUND)};
        $pid = Developer::Dashboard::GoRoutine::spawn(
            \@command,
            {
                stdin  => File::Spec->devnull(),
                stdout => $log,
                stderr => $log . '.stderr',
                env    => {
                    DEVELOPER_DASHBOARD_WEB_SERVICE => 1,
                    DEVELOPER_DASHBOARD_WEB_HOST    => $host,
                    DEVELOPER_DASHBOARD_WEB_PORT    => $port,
                    DEVELOPER_DASHBOARD_WEB_WORKERS => $workers,
                    DEVELOPER_DASHBOARD_WEB_SSL     => $ssl,
                    DEVELOPER_DASHBOARD_RUNTIME_ROOT => $self->{paths} ? $self->{paths}->state_root : '',
                },
            },
        );
    }
    die "Unable to launch dashboard web service process\n" if !$pid;
    my $anchor = $self->_spawn_anchor($pid);

    for ( 1 .. $self->_runtime_stability_polls ) {
        # R343: a restart deadline bails out of the start poll as soon as
        # it passes, instead of running the full 300-poll budget while
        # the listener never appears. The caller then terminates the
        # child and dies, as on a poll exhaustion. The deadline lives in
        # $self->{_restart_deadline} while a restart is running, so a
        # plain start keeps its full poll budget.
        last if defined $self->{_restart_deadline} && time() >= $self->{_restart_deadline};

        # Issue 479 hostile ten: the web port check judged
        # every listener on the port, any address, so a
        # neighbour bound only to another specific address
        # failed this start and terminated its own new
        # child for a bind the neighbour could never have
        # taken. The companion road below already judges
        # contending listeners only, and the web road now
        # takes the same judging whole: only a listener
        # contending this start's own host - the host
        # itself, a wildcard, or one whose address could
        # not be read - can fail the start, stand for the
        # web side being up, or be minted. A proven
        # listener on another specific address is no more
        # this serve than a foreign one is its holder.
        my @listener_pids = $self->_listener_pids_for_port($port);
        @listener_pids = $self->_port_listeners_contending( $port, $host, @listener_pids )
          if @listener_pids;
        if (@listener_pids) {
            # Issue 384: a listener that belongs to another serve
            # means this start can never take the port - the child
            # it spawned cannot bind what a previous serve's
            # surviving processes still hold. Adopting one of those
            # listeners as the serve would report this serve staged
            # on their answers, so the staging fails loudly here,
            # as a named failure, instead. The message is worded to
            # stay outside the restart loop's retryable set: no
            # retry of the same start can take a held port.
            my @foreign = $self->_foreign_listener_pids( $pid, @listener_pids );
            if (@foreign) {
                $self->_terminate_spawned_web_child( $pid, $anchor );
                die "Dashboard web service staging failed on $host:$port: the port is held by process(es) "
                  . join( ', ', @foreign )
                  . " that are not part of this serve - a previous serve's processes still hold it\n";
            }
        }
        # Issue 384, CodeRabbit finding 4909683983: the web
        # port is only half the staging verdict. The
        # companion binds the realtime port inside the child
        # and its failure there is a warning the child
        # serves through, so a previous serve's processes
        # holding only the realtime port would leave this
        # serve staged on its web port with no companion of
        # its own - the ticket's staging success means the
        # serve's own processes hold both of its ports. The
        # verdict is the companion's own bind outcome,
        # recorded by the child as it started (third round,
        # findings 4911214115 and 4911214128, as ruled): the
        # port table cannot give it, since a listener on
        # another address of the realtime port is no
        # conflict and a listener the table cannot read is
        # still a conflict when the bind says so.
        my $ws_port = $self->_configured_websocket_port;
        if ( defined $ws_port && $ws_port != $port
            && $self->_companion_bind_failure_for( $ws_port, $pid ) )
        {
            $self->_terminate_spawned_web_child( $pid, $anchor );
            die "Dashboard web service staging failed on $host:$port: the realtime port $ws_port could not be bound by this serve's companion - another process holds it\n";
        }
        # The record's residue (sixth CodeRabbit round,
        # finding 4915493031): where the companion's bind
        # failed and its record could not be published on
        # either path, the staging has no word from the
        # child - but the port table can still show the one
        # shape that proves the companion does not hold its
        # port: the realtime port standing, on the
        # companion's own address, with every listener
        # there foreign to the spawned child, judged once
        # the web side stands, which is after the
        # companion's bind attempt by construction. The
        # address is part of the shape (eighth CodeRabbit
        # round, finding 4916794763): a companion that
        # bound its address and then failed a later setup
        # step closed its listener and continued with a
        # warning, so a foreign listener on another address
        # of the port is no conflict and must not fail a
        # working serve; only a listener contending the
        # companion's own address could have taken its
        # bind. A listener of the child's own family among
        # the contending listeners - its companion among
        # them - is the companion holding its port, and no
        # failure is read from the table then (finding
        # 4911214115's discipline, kept).
        if ( defined $ws_port && $ws_port != $port && @listener_pids ) {
            my @ws_listeners = $self->_listener_pids_for_port($ws_port);
            if (@ws_listeners) {
                # Issue 862: the contention is judged against
                # this serve's own host - the session host the
                # companion was handed and binds - not the
                # configured host. A one-off or project-layer
                # host differs from the saved one, and judging
                # the saved address both misses a foreign
                # listener on the address the companion
                # actually bound and can fail this serve over
                # a listener on an address its companion never
                # sought.
                my @contending = $self->_port_listeners_contending(
                    $ws_port, $host, @ws_listeners );
                if (@contending) {
                    my @ws_foreign =
                      $self->_foreign_listener_pids( $pid, @contending );
                    if ( @ws_foreign == @contending ) {
                        $self->_terminate_spawned_web_child( $pid, $anchor );
                        die "Dashboard web service staging failed on $host:$port: the realtime port $ws_port is held by process(es) "
                          . join( ', ', @ws_foreign )
                          . " that are not part of this serve - this serve's companion does not hold it\n";
                    }
                }
            }
        }
        # Issue 479: the mint below stands at the central
        # gate, anchored on the spawn. The foreign check
        # above fails a held port on positive evidence, but
        # a listener it cannot judge - absent from the
        # table, or naming the spawn with a stale ppid -
        # was minted on the port number alone. Only a
        # proven listener is recorded; none proven keeps
        # polling to the bound, then the spawn is torn down.
        my @own_listeners;
        my $generations = {};
        if (@listener_pids) {
            my $proven;
            ( $proven, $generations ) = $self->_identity_gate_generations(
                \@listener_pids, anchors => [$anchor], kind => 'serve' );
            @own_listeners = grep { $proven->{$_} } @listener_pids;

            # Issue 620 seat 7 (Hugo PR 688): the foreign
            # refusal above judges the contending set, but
            # it cannot save a start whose stranger is
            # absent from discovery while the proven
            # listener stands off the judged address or in
            # the other family - the probe then answers on
            # the stranger and the record mints the proven
            # pid at a host it never bound. The proven set
            # itself stands on the judged host, exactly as
            # readiness judges it. Nobody is killed for
            # standing elsewhere: the poll runs on and
            # exhaustion is the loud failure.
            if (@own_listeners) {
                my ( $standing, $unread ) =
                  $self->_judged_host_listener_set( $port, $host, @listener_pids );
                my %standing = map { $_ => 1 } @{$standing};

                # Issue 579, as the Windows start: an
                # unparseable listener on the port - own or
                # a contender the foreign check could not
                # judge - refuses the mint whole, and the
                # exhaustion below is the loud failure.
                @own_listeners = @{$unread}
                  ? ()
                  : grep { $standing{$_} } @own_listeners;
            }
        }
        if (@own_listeners && $self->_port_accepting_connections( $port, $host )) {
            # The recorded pid is the one stop_web signals first, so it
            # must be the serve's master: every worker also holds the
            # listen socket, and an enumeration may list a worker first.
            # Recording a worker means stop_web only ever signals that
            # worker directly: the master survives the stop whenever
            # listener discovery misses it (for example when the
            # persisted port is stale) and respawns a replacement
            # worker. _preferred_listener_pid makes the choice
            # deterministically - the spawned pid when it is itself a
            # listener (it is the master, and also our direct child, so
            # it is the pid stop_web can terminate and reap), otherwise
            # the listener the other listeners were forked from.
            my $listener_pid = $self->_preferred_listener_pid( $pid, @own_listeners );

            # Issue 479, PR 582 review: the port probe above
            # stands between the gate and the record, so the
            # holder is compared with the generation the
            # gate approved before anything is written. A
            # listener reissued or gone inside that interval
            # mints nothing and is never returned accepted;
            # the poll runs on, and a holder that stands
            # again is judged whole on a later poll.
            my $identity = $self->_approved_record_identity_fields(
                $listener_pid, 'serve', $generations->{$listener_pid} );
            if ($identity) {
                my $state = {
                    host         => $host,
                    pid          => $listener_pid,
                    port         => $port + 0,
                    process_name => $self->_web_process_title( $host, $port ),
                    started_at   => _now_iso8601( tz => 'utc' ),
                    status       => 'running',
                    workers      => $workers + 0,
                    ssl          => $ssl + 0,
                    $self->_web_session_flags(%args),
                    %{$identity},
                };
                return $self->_publish_spawned_web_state( $state, $pid, $anchor );
            }

            # Issue 579: a positively changed generation
            # refuses loudly here, never a silent re-poll.
            $self->_refuse_changed_start_generation(
                host => $host, port => $port, spawned_pid => $pid,
                anchor => $anchor, listener_pid => $listener_pid,
                approved => $generations->{$listener_pid} );
        }
        sleep $self->_runtime_poll_interval;
    }

    # Issue 479: poll exhaustion tears down the spawned
    # family, as every other staging failure arm does -
    # KILLing the child alone left a worker it forked
    # standing behind a failed start.
    my $exit = $self->_terminate_spawned_web_child( $pid, $anchor );
    die "Unable to start dashboard web service on $host:$port (child $pid exited with status "
      . ( defined $exit ? $exit : '?' ) . "); see $log and $log.stderr\n";
}

# _start_web_windows_background(%args)
# Launches the Windows web listener in a fresh detached serve process instead
# of pseudo-forking the active lifecycle helper.
# Input: host, port, worker count, and ssl flag.
# Output: detached serve pid integer after the listener is confirmed ready.
sub _start_web_windows_background {
    my ( $self, %args ) = @_;
    my $host = defined $args{host} ? $args{host} : '127.0.0.1';
    my $port = defined $args{port} ? $args{port} : 7890;
    my $workers = defined $args{workers} ? $args{workers} : 1;
    my $ssl = $args{ssl} ? 1 : 0;

    # Issue 734: the poll below was bounded only in count -
    # 300 polls at a 0.1s sleep, about 30s designed - while
    # every poll pays real Windows enumeration (netstat for
    # the pids, netstat again for the judged-host addresses,
    # a PowerShell refresh of about 5-9s where netstat names
    # nobody, the identity listing), none of it with a
    # per-call timeout. A refused start could run far past
    # its designed time before refusing (build 1435 was
    # still polling when the 180s FAIL-SAFE fired). The
    # plain start therefore also carries a wall-clock
    # deadline, 33 seconds from the start of the start:
    # over the designed 30s sleep window, so a proven
    # listener appearing late in that window on cheap polls
    # is still minted with margin, and far enough under the
    # stated 50s refusal budget that one whole slow poll
    # begun just before the deadline, plus the teardown of
    # the spawn, still lands inside it. The count stands
    # whole beside it, whichever bound is reached first,
    # and an earlier restart deadline still wins below.
    # Issue 862: the 33s cap is a PLAIN start's bound. Inside
    # _restart_web_with_retry it silently overrode the
    # restart's own 90s budget: every poll on Windows pays
    # real enumeration (netstat, plus PowerShell identity
    # reads of seconds each), and a proceeding serve - SSL
    # pair preparation, companion and backend spawn - that
    # needs longer than 33s to stand was torn down at the
    # cap and respawned from zero on every attempt, so no
    # attempt could ever be accepted and the loop died on
    # its budget with the listener never ready (proof 1623,
    # t/1304 tests 28 and 35, the same burn at both heads).
    # A governing restart deadline is the caller's chosen
    # budget for the whole restart, attempts included, so
    # it governs this poll too; the 33s cap binds only a
    # start no restart is driving.
    my $poll_deadline = defined $self->{_restart_deadline}
      ? $self->{_restart_deadline}
      : time() + 33;

    my $keep_prepared = defined $args{starter_pid}
      && $args{starter_pid} =~ /\A\d+\z/;
    $self->_refuse_start_over_standing_record(
        port => $port, ( $keep_prepared ? ( prepared_starter_pid => $args{starter_pid} ) : () ) );
    $self->_cleanup_web_files if !$keep_prepared;

    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT} =
      $self->{paths} ? $self->{paths}->state_root : '';
    local $ENV{DEVELOPER_DASHBOARD_WEB_SERVICE} = 1;
    my @command = $self->_windows_background_web_command(
        host    => $host,
        port    => $port,
        workers => $workers,
        ssl     => $ssl,
        $self->_web_session_flags(%args),
        starter_pid => $args{starter_pid},
    );
    my $pid;
    {
        local $ENV{DD_TEST_HOLD_SERVE_WORKERS};
        local $ENV{DD_TEST_HOLD_SERVE_WORKERS_BOUND};
        delete @ENV{qw(DD_TEST_HOLD_SERVE_WORKERS DD_TEST_HOLD_SERVE_WORKERS_BOUND)};
        $pid = $self->_spawn_windows_background_command(@command);
    }
    die "Unable to start dashboard web service on Windows\n" if !$pid;
    my $anchor = $self->_spawn_anchor($pid);

    my $running;
    my $accepted = 0;
    my @unproven;
    my @unparseable;
    for ( 1 .. $self->_runtime_stability_polls ) {
        # R343: a restart deadline bails out of the start poll as soon as
        # it passes, instead of running the full 300-poll budget while
        # the listener never appears. The caller then confirms the
        # runtime, which fails fast on the same deadline. The deadline
        # lives in $self->{_restart_deadline} while a restart is running,
        # so a plain start keeps its full poll budget.
        last if defined $self->{_restart_deadline} && time() >= $self->{_restart_deadline};
        # Issue 734: and the plain wall-clock deadline above,
        # so slow enumeration spends the window in time, not
        # only in count. A far restart deadline never extends
        # it; exhaustion either way is the same loud refusal.
        last if time() >= $poll_deadline;
        # The pid query runs on every poll, as the tests pin: a listener
        # is adopted as soon as the query reports it, even before the
        # port accepts connections. But the query's PowerShell fallback
        # costs ~5-9s per call on Windows (solo #351), and before the
        # child has bound there is no listener for it to find - every
        # pre-bind poll paid it. So the query is asked to run its
        # fallback only once the port accepts: the listener is then up,
        # netstat finds it directly in the normal case, and the fallback
        # runs at most once, for a live listener netstat cannot see
        # (build #98). The flag changes nothing when the port already
        # accepts, and nothing when netstat sees the listener.
        my @listener_pids = $self->_listener_pids_for_port( $port, 1, $host );

        # Issue 620 seat 7 (Hugo PR 688, the blocker):
        # readiness binds the proven pid to the judged
        # address, this start never did. An own listener
        # bound off the judged address or in the other
        # family, beside a stranger accepting on the
        # judged one, minted host judged, status running,
        # on the stranger answer - the record a later stop
        # proves from. The listener set stands on the
        # judged host before the gate, exactly as
        # readiness judges it; a foreign neighbour on
        # another address is neither minted nor a refusal,
        # and nobody foreign is ever killed - a set with
        # nobody proven on the judged host polls to the
        # loud exhaustion below.
        @unparseable = ();
        if (@listener_pids) {
            my ( $standing, $unread ) = $self->_judged_host_listener_set(
                $port, $host, @listener_pids );
            @unparseable = @{$unread};

            # Issue 579: unparseable address data fails
            # closed whole. A valid own listener beside a
            # contender nobody could parse mints nothing,
            # and an own listener whose only address is
            # unparseable never mints on port alone; the
            # poll runs to the loud exhaustion below, which
            # names them and tears the spawned family down.
            @listener_pids = @unparseable ? () : @{$standing};
        }

        # Issue 479 F-B: as the POSIX start, at the central
        # gate anchored on the spawn. Any listener the port
        # showed was minted here - spawn X beside an
        # unmarked stranger Y recorded and returned Y, and a
        # later stop proved it from that record.
        my ( $proven, $generations ) = @listener_pids
          ? $self->_identity_gate_generations( \@listener_pids,
            anchors => [$anchor], kind => 'serve' )
          : ( {}, {} );
        @unproven = grep { !$proven->{$_} } @listener_pids;
        @listener_pids = grep { $proven->{$_} } @listener_pids;
        if (@listener_pids) {
            # See _start_web_background: record the master pid, never a
            # worker an enumeration happens to list first.
            my $listener_pid = $self->_preferred_listener_pid( $pid, @listener_pids );
            $running = {
                host         => $host,
                pid          => $listener_pid,
                port         => $port + 0,
                process_name => $self->_web_process_title( $host, $port ),
                started_at   => _now_iso8601( tz => "utc" ),
                status       => 'running',
                workers      => $workers + 0,
                ssl          => $ssl + 0,
            };
            if ( $self->_port_accepting_connections( $port, $host ) ) {

                # Issue 479, PR 582 review: as the POSIX
                # start. The descendant's generation stands
                # only in the gate listing - the spawn anchor
                # names nobody below the spawn - and it is
                # compared with the holder standing after
                # the port probe, before the loop is left.
                # A reissued or gone listener accepts
                # nothing; the poll runs on and judges what
                # stands then whole.
                my $identity = $self->_approved_record_identity_fields(
                    $listener_pid, 'serve', $generations->{$listener_pid} );
                if ($identity) {
                    $running->{_identity_fields} = $identity;
                    $accepted = 1;
                    last;
                }

                # Issue 579: a positively changed generation
                # refuses loudly here, never a silent re-poll.
                $self->_refuse_changed_start_generation(
                    host => $host, port => $port, spawned_pid => $pid,
                    anchor => $anchor, listener_pid => $listener_pid,
                    approved => $generations->{$listener_pid} );
                $running = undef;
            }
        }
        else {

            # Issue 479: a proven listener read once and gone
            # by a later poll died unaccepted. Keeping it
            # minted it at exhaustion as a serve nothing
            # stands behind; only a listener the last poll
            # still sees may be recorded.
            $running = undef;
        }
        sleep $self->_runtime_poll_interval;
    }

    # Issue 479: a proven listener present every poll that
    # never accepted is not a serve. Only the poll whose
    # port accepted mints a record; exhaustion without it
    # is the named failure below, as on POSIX.
    if ( $running && $accepted ) {
        my $identity = delete $running->{_identity_fields};
        my $state = {
            %{$running},
            host         => $host,
            pid          => $running->{pid} ? $running->{pid} : $pid,
            port         => $port + 0,
            process_name => $running->{process_name},
            started_at   => $running->{started_at},
            status       => 'running',
            workers      => $workers + 0,
            ssl          => $ssl + 0,
            $self->_web_session_flags(%args),
            %{$identity},
        };
        return $self->_publish_spawned_web_state( $state, $pid, $anchor );
    }

    # Issue 479 F-B: poll exhaustion is a named failure, as
    # on POSIX - the spawned family is terminated and the
    # start dies. Returning the spawn as success reported a
    # serve nothing had seen listen, and left whatever it
    # forked standing behind a start that never staged.
    my $exit = $self->_terminate_spawned_web_child( $pid, $anchor );
    die "Unable to start dashboard web service on $host:$port (child $pid exited with status "
      . ( defined $exit ? $exit : '?' ) . ")"
      . ( @unparseable
        ? ": listener(s) " . join( ', ', @unparseable )
          . " carry an address this code cannot parse, so nothing is recorded from data nobody could read"
        : @unproven
        ? ": the port is held by unproven listener(s) " . join( ', ', @unproven )
          . " that are not part of this serve"
        : '' )
      . "\n";
}

# _running_web_satisfies_request($running, $host, $port, $workers, $ssl)
# Decides whether an already running web service satisfies a background start
# request. The endpoint decides identity and must be known: an unknown host or
# port is a mismatch, never an uninitialized-value warning. A property the
# persisted payload does not carry is unverifiable rather than different, so it
# never justifies forking a second listener onto an endpoint that already
# matches, which would strand the running child as an untrackable orphan.
# Input: running web state hash reference, requested host, port, worker count,
# and ssl flag.
# Output: boolean true when the running service already satisfies the request.
sub _running_web_satisfies_request {
    my ( $self, $running, $host, $port, $workers, $ssl, %session ) = @_;
    return 0 if !defined $running->{host} || !defined $running->{port};
    return 0 if $running->{host} ne $host;
    return 0 if $running->{port} != $port;
    # Issue 862, narrowed contract: the worker comparison is
    # effective-to-effective - on Windows the record carries
    # the count the serve truly runs (1), and a request naming
    # a saved or project count above one is satisfied by it.
    return 0 if defined $running->{workers}
      && $self->_effective_web_workers( $running->{workers} ) != $self->_effective_web_workers($workers);
    return 0 if defined $running->{ssl} && $running->{ssl} != $ssl;
    # Issue 862: the session flags compare effective against
    # effective, per flag, on the same terms as the workers
    # comparison above and the web app's own read: a side's
    # effective value is its flag when it carries one, else
    # the standing config's. Comparing only when both sides
    # carry the key let a flagless request be satisfied by a
    # session whose record disables the editor it never asked
    # about, and an explicit flag by a session whose record
    # carries no key over a config that enables it.
    for my $key (qw(no_editor no_indicators)) {
        return 0
          if $self->_session_flag_effective_value( $running->{$key}, $key )
          != $self->_session_flag_effective_value( $session{$key}, $key );
    }
    return 1;
}

# _session_flag_effective_value($value, $key)
# Issue 862: the effective value of one session flag for one
# side of the satisfies comparison - the side's own flag when
# it carries one, else the standing config's value for the
# key, which is the value the web app itself serves by when
# the session record carries no key. An unreadable config
# answers false, so two keyless sides still compare equal.
# Input: the side's flag value or undef, and the flag key.
# Output: 0 or 1.
sub _session_flag_effective_value {
    my ( $self, $value, $key ) = @_;
    return $value ? 1 : 0 if defined $value;
    my $config = $self->{config};
    return 0 if !$config;
    my $settings = eval { $config->web_settings };
    return 0 if !$settings || ref($settings) ne 'HASH';
    return $settings->{$key} ? 1 : 0;
}

# _state_settle_polls()
# Returns how many times a lifecycle read re-checks a state file that exists but
# yields no usable payload before concluding there is no state to read. The
# budget stays small on purpose: the window it covers is a single file
# replacement, and every probe pays it when a state file is corrupt rather than
# merely mid-write.
# Input: none.
# Output: positive poll count integer.
sub _state_settle_polls {
    return 10;
}

# _state_settle_interval()
# Returns the pause between re-checks of a state file that exists but yields no
# usable payload.
# Input: none.
# Output: fractional seconds.
sub _state_settle_interval {
    return 0.01;
}

# _read_settled_web_state()
# Reads persisted web state for lifecycle decisions, tolerating the brief window
# in which an existing state file is observable as empty or partially written.
# The lifecycle uses this answer to deduplicate starts and to delete persisted
# files, so a transient observation must never be treated as a fact.
# Input: none.
# Output: two-element list of the state hash reference or undef, and a flag that
# is true when a state file exists but never yielded a usable payload.
sub _read_settled_web_state {
    my ($self) = @_;
    my $file  = $self->{files}->web_state;
    my $polls = $self->_state_settle_polls;
    for my $attempt ( 1 .. $polls ) {
        my $state = $self->web_state;
        return ( $state, 0 ) if ref($state) eq 'HASH';
        return ( undef, 0 ) if !-f $file;
        sleep $self->_state_settle_interval if $attempt < $polls;
    }
    return ( undef, 1 );
}

# _web_state_with_endpoint($state, $pid)
# Builds the running-web answer for one live managed pid, filling a host or port
# the persisted payload does not carry from the live process title. Callers
# compare the reported endpoint against a requested one, so a gap in the
# persisted payload must never surface as an unknown endpoint.
# Input: persisted state hash reference and live process id.
# Output: web state hash reference carrying the live pid.
sub _web_state_with_endpoint {
    my ( $self, $state, $pid ) = @_;
    my $running = {
        %{$state},
        pid => $pid + 0,
    };
    return $running if defined $running->{host} && defined $running->{port};

    my $title = $self->_read_process_title($pid);
    if ( defined $title && $title =~ /^d2 web:\s+(\S+):(\d+)$/ ) {
        $running->{host} = defined $running->{host} ? $running->{host} : $1;
        $running->{port} = defined $running->{port} ? $running->{port} : $2 + 0;
    }
    return $running;
}

# running_web(%args)
# Discovers the currently running managed web service if present.
# Input: optional own_port. A caller that names it - a stop,
# issue 479 - scopes the process-table scan below to that
# port's serve, and a stop that can name no port at all adopts
# nothing by scan. The recorded routes keep their authority
# either way: a pid this runtime recorded is its own whatever
# port it stands on, so the scoping lives in the scan itself,
# never as a filter over the answer, where it would discard a
# recorded serve on an unconfigured port (t/09 test 366).
# Unscoped callers keep the established discovery.
# A live starting record is not reported as a running service, and unresolved
# orphan-family claims remain persisted until their generation is known gone.
# Output: web state hash reference or undef.
sub running_web {
    my ( $self, %args ) = @_;

    my ( $settled, $unresolved ) = $self->_read_settled_web_state;
    my $state = $settled || {};
    my $pruned_state;
    my $prune_ok = eval {
        $pruned_state = $self->_write_web_state( $state, { prune_unproven_family => 1 } );
        1;
    };
    if ($prune_ok) {
        $state = $pruned_state if ref $pruned_state eq 'HASH';
    }
    else {
        my $reason = $@ || 'unknown web state refresh error';
        chomp $reason;
        warn "d2: unable to refresh web state during discovery: $reason\n";
    }
    $state = {} if ref $state ne 'HASH';
    my $stale_start_pid = !$prune_ok
      && ( $state->{status} // '' ) eq 'starting'
      && defined $state->{pid} && $state->{pid} =~ /\A\d+\z/
      && $state->{pid} > 0 ? $state->{pid} : undef;
    # A failed refresh cannot prove this starting snapshot is current, but it
    # also cannot make that same pid a listener. Other independently proven
    # listener pids remain eligible below.
    # Only a successfully refreshed starting record may hide a listener
    # discovered through its independently proven pidfile. On refresh failure,
    # this snapshot may be stale and cannot veto that read-only discovery.
    if ( $prune_ok
        && ( $state->{status} // '' ) eq 'starting'
        && defined $state->{pid} && $state->{pid} =~ /\A\d+\z/ && $state->{pid} > 0
        && $self->_pid_is_running( $state->{pid} )
        && $self->_same_pid_namespace( $state->{pid} ) )
    {
        return;
    }
    my @retained_claims = ref $state->{unproven_family} eq 'ARRAY'
      ? @{ $state->{unproven_family} } : ();
    my $unproven_claim_held = @retained_claims ? 1 : 0;
    if ( my $pid = $self->{files}->read('web_pid') ) {
        chomp $pid;
        $pid = $self->_normalized_process_id($pid);
        if ( $pid && ( !defined $stale_start_pid || $pid != $stale_start_pid )
            && $self->_pid_is_running($pid) && $self->_same_pid_namespace($pid) ) {

            # Issue 479: discovery is a gate road. A pidfile
            # number, a running status or a managed title
            # never returns a holder a start would adopt and
            # a stop would signal; the central gate proves
            # it (own marker, or the record's token exact)
            # or discovery passes it over.
            if ( $self->_proven_own_pid( $pid, kind => 'serve' ) ) {
                return $self->_web_state_with_endpoint( $state, $pid );
            }
        }
    }

    for my $proc ( $self->_find_web_processes ) {
        next if defined $stale_start_pid && $proc->{pid} == $stale_start_pid;
        if ( exists $args{own_port} ) {

            # Issue 479: the scanned generic answer below
            # carries a fallback port, not the token its
            # starter named, so the process's own command
            # line is the evidence. A neighbour's serve is
            # passed over, and the scan goes on to this
            # runtime's own if it stands further down.
            next if !$self->_web_process_for_port( $proc, $args{own_port} );
        }
        else {

            # Issue 479: the unscoped scan stands at the
            # same gate as the scoped one - a titled web
            # nobody proved is a neighbour until proven
            # otherwise, whatever port its title names.
            next if !$self->_proven_own_pid( $proc->{pid}, kind => 'serve' );
        }
        if ( $proc->{args} =~ /^d2 web:\s+(\S+):(\d+)$/ ) {
            return {
                %$state,
                pid          => $proc->{pid},
                host         => $1,
                port         => $2 + 0,
                process_name => $proc->{args},
                status       => 'running',
            };
        }

        return {
            %$state,
            pid          => $proc->{pid},
            host         => $state->{host} || '127.0.0.1',
            # Issue 479, CodeRabbit 4968508206: a scoped scan
            # carries the validated own port, never a fallback
            # a neighbour may hold and the sweeps would move to.
            port         => exists $args{own_port} ? $args{own_port} + 0 : ( $state->{port} || 7890 ),
            process_name => $proc->{args},
            status       => 'running',
        };
    }

    my $record_held = $unproven_claim_held;
    if ( ( $state->{status} || '' ) eq 'running' ) {
        my @listener_pids = $self->_listener_pids_from_state($state);

        # Issue 479 B2: a retained record over a dead master
        # synthesises nothing from the port number. Only
        # listeners the central gate proves - own marker, a
        # validated record, bound descent - can be the
        # running serve; foreign listeners holding the
        # recorded port are passed over, so a start spawns
        # (and fails named on the held port) and a restart
        # never confirms the foreigner ready.
        my $proven = $self->_identity_gate( \@listener_pids, kind => 'serve' );

        # Issue 479: an unproven listener still holding the
        # recorded port keeps the record. Discovery returns
        # nothing for it, but deleting the record here threw
        # away the identity a stop is answerable for and
        # reported a clean slate over a held port.
        $record_held ||= grep { !$proven->{$_} } @listener_pids;
        @listener_pids = grep { $proven->{$_} } @listener_pids;
        if (@listener_pids) {
            # The pid this synthesis hands back is the one a later stop
            # signals first, so it takes the master among the listeners,
            # never a worker an enumeration lists first (issue 343).
            # Issue 384: the synthesis stands only when a master
            # stands among the listeners at all. A stopped serve's
            # orphaned workers hold the port with their master gone;
            # their parent reads point outside the set, and a
            # synthesis that named one of them would present a
            # previous serve's remains as the running serve - a
            # starting serve then reports staged on their answers.
            # When no parent could be read there is no evidence
            # either way, and the established choice stands.
            my ( $master_pid, $master_evidence ) = $self->_listener_master_pid(@listener_pids);
            if ( $master_evidence && !defined $master_pid ) {
                @listener_pids = ();
            }
            my $listener_pid = @listener_pids
              ? ( $master_evidence ? $master_pid : $self->_preferred_listener_pid( undef, @listener_pids ) )
              : undef;
            if ( defined $listener_pid ) {
                return {
                    %$state,
                    pid          => $listener_pid,
                    process_name => $self->_read_process_title($listener_pid) || ( $state->{process_name} || '' ),
                    status       => 'running',
                };
            }
        }
    }

    # A state file that exists but never yielded a usable payload is evidence of
    # nothing. Removing it here would destroy the persisted identity of a service
    # this probe merely failed to observe, so leave the files for the next read.
    warn "d2: retaining unresolved process-family claim(s) after web discovery found no usable listener\n"
      if $unproven_claim_held && !$unresolved;
    return if $unresolved || $record_held;

    return if !$prune_ok;
    $self->_cleanup_web_files($state);
    return;
}


# Issue 479, proven identity. A pattern, title, port or
# command shape is candidacy only. A pid may be signalled
# only on (a) a record this runtime wrote - pid plus start
# ticks or creation time, in this runtime/home scope,
# rechecked against the live process - or (b) this
# runtime's own DEVELOPER_DASHBOARD_RUNTIME_ROOT marker,
# with ticks rechecked where they were readable, or
# descent in the live tree from such a proven process
# (a serve's workers). Unproven processes are named,
# never signalled. Ticks: Linux procfs raw start ticks;
# Windows CreationDate UTC ticks, carried as a string so
# JSON never rounds them; macOS has no procfs, so the
# token is the ps creation epoch in whole seconds - the
# stated weakness is that a pid recycled inside the same
# second validates there. A record with no token at all
# is discovery, not identity.

# _identity_rows()
# One process listing carrying pid, ppid, ticks and started
# where the platform supplies them. If procfs is absent on a
# POSIX platform, use ps before the runner's shared census.
# Input: RuntimeManager object. Output: array reference, or
# undef where no listing could be read.
sub _identity_rows {
    my ($self) = @_;
    my $rows = eval { $self->_proc_tree_rows };
    return $rows if defined $rows;
    if ( is_windows() ) {
        local $@;
        my $win = eval { $self->_windows_process_tree_rows };
        _rethrow_unknown_stop_scan($@);
        return undef if !$win;
        return [ map { +{ %$_, ticks => $_->{started} } } @$win ];
    }
    my $runner = $self->{runner};
    return undef if !$runner || !$runner->can('_process_group_census_rows');
    return $runner->_process_group_census_rows;
}

# _identity_token($pid, $rows)
# The live start token of one pid from a listing, or the
# whole-second creation epoch where no listing exists.
# Input: pid, optional listing. Output: hash reference
# with ticks and/or started, or undef.
sub _identity_token {
    my ( $self, $pid, $rows ) = @_;
    return undef if !defined $pid || $pid !~ /^\d+$/;
    if ( !defined $rows || ref($rows) ne 'ARRAY' || !@{$rows} ) {
        $rows = eval { $self->_proc_tree_rows };
        if ( !defined $rows && is_windows() ) {
            local $@;
            my $win = eval { $self->_windows_process_tree_rows($pid) };
            _rethrow_unknown_stop_scan($@);
            $rows = $win ? [ map { +{ %$_, ticks => $_->{started} } } @$win ] : undef;
        }
    }
    if ( defined $rows ) {
        my ($row) = grep { $_->{pid} == $pid } @$rows;
        return undef if !$row;
        my %token;
        $token{ticks}   = "$row->{ticks}"   if defined $row->{ticks}   && $row->{ticks}   =~ /^\d+$/;
        $token{started} = "$row->{started}" if defined $row->{started} && $row->{started} =~ /^\d+$/;
        return %token ? \%token : undef;
    }
    return undef if is_windows();
    local $@;
    my $epoch = eval {
        Developer::Dashboard::CollectorRunner->_process_creation_epoch_posix($pid);
    };
    _rethrow_unknown_stop_scan($@);
    return defined $epoch ? { started => int($epoch) . '' } : undef;
}

# _record_identity_fields($pid, $kind)
# The scope and token fields a spawner writes into its
# record immediately after spawn, from its own paths,
# never from the process. Best effort: no readable token
# means a named survivor later, never a failed spawn.
# Input: pid and kind. Output: hash of record fields.
sub _record_identity_fields {
    my ( $self, $pid, $kind ) = @_;
    return $self->_record_identity_fields_from_token( $kind,
        scalar eval { $self->_identity_token($pid) } );
}

# _record_identity_fields_from_token($kind, $token)
# The record fields above, from a token the caller already
# holds, so a verified generation is written as judged and
# never re-read into another one.
# Input: kind and token hash reference or undef.
# Output: hash of record fields.
sub _record_identity_fields_from_token {
    my ( $self, $kind, $token ) = @_;
    my %fields = ( kind => $kind );
    if ( ref $self && $self->{paths} ) {
        $fields{runtime} = $self->{paths}->state_root;
        $fields{home}    = $self->{paths}->home;
    }
    if ($token) {
        $fields{startticks} = $token->{ticks}   if defined $token->{ticks};
        $fields{starttime}  = $token->{started} if defined $token->{started};
    }
    return %fields;
}

# _identity_gate_generations(\@pids, %opts)
# Issue 479, PR 582 review: the gate's verdict names pids,
# never the generations it approved, and a record minted
# from a token re-read after the gate laundered a pid
# reissued inside that interval - the replacement holder
# persisted under its own ticks, which a later stop then
# proved in full. A road that mints a record therefore
# takes its listing once, reads every candidate's token
# from that listing (the creation epoch where no listing
# exists, before the gate, so a holder that moves between
# the reads can only mismatch), and hands the same listing
# to the gate: the token carried is the generation judged,
# for a descendant no anchor names as much as for a spawn.
# Input: array reference of pids and gate options.
# Output: sealed verdict, and a hash reference of pid to
# approved token (undef where none was readable).
sub _identity_gate_generations {
    my ( $self, $pids, %opts ) = @_;
    my $rows = $self->_identity_rows;
    my %generation;
    for my $pid ( @{ $pids || [] } ) {
        next if !defined $pid || $pid !~ /^\d+$/;
        $generation{$pid} = defined $rows
          ? $self->_identity_token( $pid, $rows )
          : eval { $self->_identity_token($pid) };
    }
    my $proven = $self->_identity_gate( $pids, %opts, rows => $rows );
    return ( $proven, \%generation );
}

# _generation_unchanged($approved, $live)
# Whether a live token is the approved generation: ticks
# decide alone where both sides carry them, as the anchor
# judgement reads (the boot-carried epoch can shift under
# one generation), the epoch is the fallback, and a side
# missing, or nothing comparable, is no proof at all.
# Input: two token hash references or undef. Output: boolean.
sub _generation_unchanged {
    my ( $approved, $live ) = @_;
    return 0 if !$approved || !$live;
    for my $key (qw(ticks started)) {
        next if !defined $approved->{$key} || !defined $live->{$key};
        return "$approved->{$key}" eq "$live->{$key}" ? 1 : 0;
    }
    return 0;
}

# _approved_record_identity_fields($pid, $kind, $approved)
# The record fields for a gate-approved pid, only where the
# holder standing now is still the approved generation. A
# reissued, gone or unreadable holder mints nothing: the
# caller polls again, keeps the record it had, or fails its
# start, and no pid is published for a serve that is gone.
# The approved ticks stand in the record where they were
# read; the epoch is the live one, so a boot shift under
# one generation is recorded as it now stands.
# Input: pid, kind, approved token.
# Output: hash reference of record fields, or undef.
sub _approved_record_identity_fields {
    my ( $self, $pid, $kind, $approved ) = @_;
    my $live = eval { $self->_identity_token($pid) };
    return undef if !_generation_unchanged( $approved, $live );
    my %token;
    $token{ticks} = defined $approved->{ticks} ? $approved->{ticks} : $live->{ticks}
      if defined $approved->{ticks} || defined $live->{ticks};
    $token{started} =
      defined $live->{started} ? $live->{started} : $approved->{started}
      if defined $live->{started} || defined $approved->{started};
    return { $self->_record_identity_fields_from_token( $kind, \%token ) };
}

# _generation_words($pid, $token)
# One generation in words for a refusal: the pid, and the
# ticks where they were read, else the creation epoch.
# Input: pid and token hash reference or undef. Output: string.
sub _generation_words {
    my ( $pid, $token ) = @_;
    return "pid $pid ticks " . $token->{ticks}
      if $token && defined $token->{ticks};
    return "pid $pid started " . $token->{started}
      if $token && defined $token->{started};
    return "pid $pid with no readable start token";
}

# _generation_changed_error($host, $port, $old_pid, $old, $new_pid, $new)
# Issue 579, ruling 2: a generation change refuses loudly,
# naming the old and the new identity. The wording stands
# outside the restart loop's retryable set on purpose, and
# that loop also refuses it by name: a refusal silently
# re-run could succeed on the new generation, which is
# exactly what the ruling forbids.
# Input: host, port, old pid and token, new pid and token.
# Output: error string.
sub _generation_changed_error {
    my ( $host, $port, $old_pid, $old, $new_pid, $new ) = @_;
    return "Dashboard web service generation changed on $host:$port: "
      . _generation_words( $old_pid, $old )
      . " was replaced by "
      . _generation_words( $new_pid, $new )
      . "; refusing to confirm or record a serve across generations\n";
}

# _refuse_changed_start_generation(%args)
# Issue 579: where the holder standing after a start's port
# probe positively disagrees with the generation the gate
# approved, the spawned family is torn down and the start
# dies naming both generations - no silent re-poll to a
# generic exhaustion, and no re-run of selection onto the
# replacement. A gone or unreadable holder is no positive
# evidence either way, so the caller keeps polling, as
# before: a transient listing failure is not a recycling.
# Input: host, port, spawned pid, anchor, listener pid and
# approved token. Output: none, or dies.
sub _refuse_changed_start_generation {
    my ( $self, %args ) = @_;
    my $live = eval { $self->_identity_token( $args{listener_pid} ) };
    my $approved = $args{approved} || {};
    return
      if !_token_positively_mismatches( $approved->{ticks},
        $approved->{started}, $live );
    $self->_terminate_spawned_web_child( $args{spawned_pid}, $args{anchor} );
    die _generation_changed_error( $args{host}, $args{port},
        $args{listener_pid}, $approved, $args{listener_pid}, $live );
}

# _confirm_listener_generation($held, $listener_pid, $host, $port)
# Issue 579: readiness confirmation counts polls of one
# generation only. The first listening poll holds its pid
# and token; a later poll under another pid, or the same
# pid positively reissued, dies naming the old and the new
# identity, before anything is adopted or written. A token
# no listing could read judges nothing - the first readable
# token is held then - so a host without a listing keeps
# its established confirmation, pid change apart.
# Input: held generation hash reference or undef, listener
# pid, host and port. Output: the held generation, or dies.
sub _confirm_listener_generation {
    my ( $self, $held, $listener_pid, $host, $port ) = @_;
    my $live = eval { $self->_identity_token($listener_pid) };
    return { pid => $listener_pid, token => $live } if !$held;
    if ( $held->{pid} != $listener_pid
        || _token_positively_mismatches(
            ( $held->{token} || {} )->{ticks},
            ( $held->{token} || {} )->{started}, $live ) )
    {
        die _generation_changed_error( $host, $port,
            $held->{pid}, $held->{token}, $listener_pid, $live );
    }
    $held->{token} = $live if !$held->{token} && $live;
    return $held;
}

# _identity_records(%opts)
# Every record this runtime wrote that can prove a pid:
# the web state and the ajax spawn records.
# Input: optional strict flag. Output: list of record hash references; strict
# reads propagate state and directory errors for naming passes.
sub _identity_records {
    my ( $self, %opts ) = @_;
    return () if !ref $self;
    my @records;

    # Issue 479: a record proves only the kind of the file
    # it stands in. A kind the record names that is not its
    # file's kind is a copied record and proves nobody; a
    # record naming no kind (written before kinds) takes
    # its file's. The gate then reads kind on every record,
    # so a supervisor or ajax pid copied into web_pid is
    # never the serve.
    my $admit = sub {
        my ( $rec, $kind ) = @_;
        return if ref $rec ne 'HASH' || !$rec->{pid};
        return
          if defined $rec->{kind} && $rec->{kind} ne ''
          && $rec->{kind} ne $kind;
        push @records, { %$rec, kind => $kind };
    };
    if ( $opts{strict} ) {
        my $web_file = $self->{files} ? $self->{files}->web_state : undef;
        my $web_state = $self->web_state;
        die "Malformed existing web state record: $web_file\n"
          if defined $web_file && -f $web_file && ref $web_state ne 'HASH';
        my $supervisor_file = $self->_collector_supervisor_statefile;
        my $supervisor_state = $self->_collector_supervisor_state;
        die "Malformed existing collector supervisor state record: $supervisor_file\n"
          if -f $supervisor_file && ref $supervisor_state ne 'HASH';
        $admit->( $web_state, 'serve' );
        $admit->( $supervisor_state, 'collector-supervisor' );
    }
    else {
        $admit->( scalar eval { $self->web_state }, 'serve' );
        $admit->( scalar eval { $self->_collector_supervisor_state },
            'collector-supervisor' );
        $admit->( $_, 'ajax' )
          for $self->{files} ? eval { $self->_read_ajax_spawn_records } : ();
    }

    # Issue 479 hostile eight: collector loop records stand
    # in the set too. They stood in none, so a token-exact
    # recorded collector carrying this runtime's marker was
    # proven the serve by the marker alone - the marker
    # names the runtime, never the kind. Every loop record
    # on disk (configured, pidfiled, or a loop directory
    # left behind) is read under its file's kind, so the
    # cross-kind refusal above judges collectors exactly as
    # it judges the serve, the supervisor and ajax, and a
    # collector still proves as its own kind. One unreadable
    # loop record proves nobody and never fails the gate.
    if ( $self->{paths} ) {
        my %name;
        if ( $opts{strict} ) {
            $name{$_} = 1 for $self->_configured_collector_names;
        }
        else {
            $name{$_} = 1 for eval { $self->_configured_collector_names };
        }
        my $root = $opts{strict} ? $self->{paths}->collectors_root
                                 : eval { $self->{paths}->collectors_root };
        die "Collector records path is not a directory: $root\n"
          if $opts{strict} && defined $root && ( -e $root || -l $root ) && !-d $root;
        my $dh;
        if ( defined $root && -d $root ) {
            if ( !opendir( $dh, $root ) ) {
                die "Unable to read collector records directory $root: $!\n" if $opts{strict};
            }
        }
        if ($dh) {
            my @entries;
            if ( $opts{strict} ) {
                while (1) {
                    $! = 0;
                    my $entry = readdir $dh;
                    if ( !defined $entry ) {
                        die "Unable to finish reading collector records directory $root: $!\n" if $!;
                        last;
                    }
                    push @entries, $entry;
                }
            }
            else {
                @entries = readdir $dh;
            }
            for my $entry (@entries) {
                next if $entry =~ /\A\.\.?\z/;
                my $entry_path = File::Spec->catfile( $root, $entry );
                if ( -d $entry_path ) {
                    $name{$entry} = 1 if -f File::Spec->catfile( $entry_path, 'loop.json' );
                    next;
                }
                if ( $entry =~ /\A(.+)\.pid\z/ ) { $name{$1} = 1; next; }
            }
            closedir $dh or die "Unable to close collector records directory $root: $!\n"
              if $opts{strict};
            closedir $dh if !$opts{strict};
        }
        for my $name ( sort keys %name ) {
            my $rec;
            if ( $self->{runner} && ( $opts{strict}
                    ? $self->{runner}->can('loop_state')
                    : eval { $self->{runner}->can('loop_state') } ) ) {
                $rec = $opts{strict} ? $self->{runner}->loop_state($name)
                                     : eval { $self->{runner}->loop_state($name) };
            }
            if ( ref $rec ne 'HASH' && defined $root ) {
                my $file = File::Spec->catfile( $root, $name, 'loop.json' );
                if ( $opts{strict} && -e $file ) {
                    open my $fh, '<', $file or die "Unable to read collector loop record $file: $!\n";
                    local $/;
                    my $payload = scalar <$fh>;
                    CORE::close $fh or die "Unable to close collector loop record $file: $!\n";
                    $rec = json_decode_stored($payload);
                    die "Malformed existing collector loop state for '$name': decoded value is not a JSON object\n"
                      if ref $rec ne 'HASH';
                }
                elsif ( !$opts{strict} ) {
                    $rec = eval {
                        open my $fh, '<', $file or die $!;
                        local $/;
                        my $payload = scalar <$fh>;
                        CORE::close $fh;
                        json_decode_stored($payload);
                    };
                }
            }
            next if ref $rec ne 'HASH';

            # A loop record naming another collector is a
            # copied record, as a wrong kind is above.
            next if defined $rec->{name} && $rec->{name} ne $name;
            $admit->( $rec, 'collector' );
        }
    }
    return @records;
}

# _record_in_scope($rec)
# Whether one record stands in this runtime/home scope.
# Input: record. Output: boolean.
sub _record_in_scope {
    my ( $self, $rec ) = @_;
    return 1 if !ref $self || !$self->{paths};
    return 0 if defined $rec->{runtime} && $rec->{runtime} ne $self->{paths}->state_root;
    return 0 if defined $rec->{home}    && $rec->{home}    ne $self->{paths}->home;
    return 1;
}

# _record_proves_pid($rec, $pid, $rows, $kind)
# Whether one record, in this runtime/home scope and of
# the asked kind where one is asked, still names the live
# holder of a pid, token exact.
# Input: record, pid, optional listing, optional kind.
# Output: boolean.
sub _record_proves_pid {
    my ( $self, $rec, $pid, $rows, $kind ) = @_;
    return 0 if !$rec || !defined $rec->{pid} || $rec->{pid} !~ /^\d+$/ || $rec->{pid} != $pid;

    # Issue 479: kind is read, not assumed - a record
    # naming another kind never proves this one. No kind
    # named is a record from before kinds, judged by the
    # file its caller read it from.
    return 0
      if defined $kind && defined $rec->{kind} && $rec->{kind} ne ''
      && $rec->{kind} ne $kind;
    return 0 if !$self->_record_in_scope($rec);
    return 0 if !defined $rec->{startticks} && !defined $rec->{starttime};
    my $token = $self->_identity_token( $pid, $rows ) or return 0;
    return "$rec->{startticks}" eq $token->{ticks} ? 1 : 0
      if defined $rec->{startticks} && defined $token->{ticks};
    return "$rec->{starttime}" eq $token->{started} ? 1 : 0
      if defined $rec->{starttime} && defined $token->{started};
    return 0;
}

# _positively_foreign_pid($pid)
# Issue 619 hostile two: positive evidence is not missing
# evidence. Another runtime's readable state-root marker
# proves a neighbour, where a gate refusal alone says only
# unprovable - env cleared, unreadable, tokenless and a
# stranger read alike there. A positively foreign process
# is never signalled and never blocks this runtime's own
# verdict; an unprovable one still stands named and
# retained. A title or a pattern is neither.
# Input: pid. Output: boolean.
sub _positively_foreign_pid {
    my ( $self, $pid ) = @_;
    return 0 if !defined $pid || $pid !~ /^\d+$/;
    my $marker = $self->_runtime_marker_judgement( { pid => $pid } );
    return defined $marker && !$marker ? 1 : 0;
}

# _token_positively_mismatches($ticks, $started, $token)
# Whether a live token positively disagrees with a recorded
# generation: ticks decide alone where both sides carry
# them (C1), the epoch is the fallback, and nothing
# comparable - no listing, an unlisted holder, a tokenless
# record - is no evidence either way, never a recycling.
# Input: recorded ticks, recorded epoch, live token hash.
# Output: boolean.
sub _token_positively_mismatches {
    my ( $ticks, $started, $token ) = @_;
    return 0 if !$token;
    for my $pair ( [ $ticks, $token->{ticks} ], [ $started, $token->{started} ] ) {
        next if !defined $pair->[0] || !defined $pair->[1];
        return "$pair->[0]" eq "$pair->[1]" ? 0 : 1;
    }
    return 0;
}

# _record_holder_recycled($rec, $pid, $rows)
# Issue 619 hostile two: the record's own generation is
# gone on positive evidence - a comparable token on both
# sides, and not the same. That releases exactly the claim
# the record makes (its worker, its master); it says
# nothing about a holder some other route found standing
# on a port or in a group, who stays unprovable there.
# Input: record, pid, optional listing. Output: boolean.
sub _record_holder_recycled {
    my ( $self, $rec, $pid, $rows ) = @_;
    return 0 if !$rec || !$self->_record_in_scope($rec);
    my $token = @_ > 3 && defined $rows
      ? $self->_identity_token( $pid, $rows )
      : eval { $self->_identity_token($pid) };
    return _token_positively_mismatches( $rec->{startticks},
        $rec->{starttime}, $token );
}

# _pair_holder_recycled($pair, $rows)
# The retained pair's twin of _record_holder_recycled: a
# pair is [pid, epoch, ticks], and only a comparable
# mismatch releases it.
# Input: pair array reference, optional listing.
# Output: boolean.
sub _pair_holder_recycled {
    my ( $self, $pair, $rows ) = @_;
    return 0 if !$pair || !defined $pair->[0];
    my $token = @_ > 2 && defined $rows
      ? $self->_identity_token( $pair->[0], $rows )
      : eval { $self->_identity_token( $pair->[0] ) };
    return _token_positively_mismatches( $pair->[2], $pair->[1], $token );
}

# _recycled_ajax_child_standing($rec, $pid)
# Issue 618: Windows never reparents, so a recycled ajax
# record is not judged on the one-pid filter alone. A child
# still naming the recorded pid, started not before the
# worker and before the stranger now holding the pid, is
# the dead worker's own orphan standing, and consuming the
# record clean would discard the only record of it. A child
# started not before the stranger is the stranger's own,
# and one older than the worker was never its child. A
# listing that cannot be read, a holder no longer in it, or
# a claimant with no readable token is unknown, and unknown
# refuses: the record stands, nobody is signalled.
# Input: record, pid. Output: reason string, or undef where
# no orphan or unknown claimant stands.
sub _recycled_ajax_child_standing {
    my ( $self, $rec, $pid, $rows ) = @_;
    $rows = $self->_identity_rows if !defined $rows;
    return 'the process listing could not be read' if !defined $rows;
    my ($holder) = grep { $_->{pid} == $pid } @$rows;
    return 'the holder is no longer in the listing' if !$holder;
    my $worker = defined $rec->{startticks} ? "$rec->{startticks}"
      : defined $rec->{starttime} ? "$rec->{starttime}" : undef;
    my $stranger = defined $holder->{ticks} && $holder->{ticks} =~ /\A\d+\z/
      ? "$holder->{ticks}" : "$holder->{started}";
    return 'the tokens cannot be compared'
      if !defined $worker || $worker !~ /\A\d+\z/
      || !defined $stranger || $stranger !~ /\A\d+\z/;

    # Issue 618: a holder older than the worker cannot be
    # the pid's next generation, and the child interval
    # between them is empty by construction. Tokens that
    # cannot both be true of one pid are unknown, never
    # proven gone.
    return 'the holder token is older than the worker token, so who stands is unknown'
      if !_process_started_not_before( $stranger, $worker );
    for my $row (@$rows) {
        next if $row->{pid} == $pid || !defined $row->{ppid} || $row->{ppid} != $pid;
        my $child = defined $row->{ticks} && $row->{ticks} =~ /\A\d+\z/
          ? "$row->{ticks}" : $row->{started};
        return "child pid $row->{pid} carries no readable token"
          if !defined $child || $child !~ /\A\d+\z/;
        next if !_process_started_not_before( $child, $worker );
        next if _process_started_not_before( $child, $stranger );
        return "child pid $row->{pid} of the dead worker is still standing";
    }
    return undef;
}

# _dead_ajax_child_standing($rec, $pid)
# Issue 618: the dead form of the judgement above. Windows
# never reparents, so a worker already dead - at the first
# pass, or ended on the TERM inside the grace - can leave
# a live child still naming its pid, and liveness alone
# consuming the record would discard the only record of
# that orphan clean. A claimant started not before the
# worker stands; one older was never its child; a claimant
# with no readable token, or a record with no token to
# compare one against, is unknown. A listing that hung or
# failed dies by name in the scan itself inside a stop; a
# listing empty of every row, or no road at all, is
# unreadable here and refuses the same way.
# Input: record, pid. Output: reason string, or undef.
sub _dead_ajax_child_standing {
    my ( $self, $rec, $pid ) = @_;
    my $rows = $self->_identity_rows;
    # Issue 618: a full listing exiting 0 with no row at
    # all, not even the reader itself, answers no rows
    # here, and so does a road that never answered. That
    # is unreadable, never a table that answered nobody:
    # no claimant was judged, so unknown refuses.
    return 'the process listing could not be read, empty or unreadable'
      if !defined $rows || !@$rows;
    my $worker = defined $rec->{startticks} ? "$rec->{startticks}"
      : defined $rec->{starttime} ? "$rec->{starttime}" : undef;
    for my $row (@$rows) {
        next if $row->{pid} == $pid || !defined $row->{ppid} || $row->{ppid} != $pid;
        return "child pid $row->{pid} stands and the record carries no token to judge it against"
          if !defined $worker || $worker !~ /\A\d+\z/;
        my $child = defined $row->{ticks} && $row->{ticks} =~ /\A\d+\z/
          ? "$row->{ticks}" : $row->{started};
        return "child pid $row->{pid} carries no readable token"
          if !defined $child || $child !~ /\A\d+\z/;
        next if !_process_started_not_before( $child, $worker );
        return "child pid $row->{pid} of the dead worker is still standing";
    }
    return undef;
}

# _started_not_before($child_row, $parent_row)
# Issue 479 F5: whether one listing row started not before
# another, on the finest token both rows carry (ticks in
# preference to the whole-second started). Tokens compare
# as digit strings, never as numbers, so Windows UTC ticks
# keep every digit. No token both rows carry proves
# nothing: a stale ppid is a number, not a parent.
# Input: two listing rows. Output: boolean.
sub _started_not_before {
    my ( $child, $parent ) = @_;
    for my $key (qw(ticks started)) {
        my ( $c, $p ) = ( $child->{$key}, $parent->{$key} );
        next if !defined $c || !defined $p || $c !~ /^\d+$/ || $p !~ /^\d+$/;
        ( $c, $p ) = map { my $v = $_; $v =~ s/\A0+(?=\d)//; $v } ( $c, $p );
        return ( length($c) <=> length($p) || $c cmp $p ) >= 0 ? 1 : 0;
    }
    return 0;
}

# Issue 479, Ryan ruling, the sealed identity verdict. The
# established-basis list at the signal seam judges spelling;
# this judges provenance. A verdict is a blessed object
# whose signal-eligible pids live only in this lexical,
# inside-out registry, keyed by the object's address and
# copied at minting - no key, token or class name in the
# object itself can name a pid into it. Only two roads in
# this file mint one: _identity_gate, for its own judgement,
# and _checked_proof, for a named caller check beside its
# send (never for the gate's own basis). The _gated_*
# wrappers read the registry copy, never the object's hash,
# so a plain hash naming an established basis, a hash
# blessed into the verdict class by hand, a clone, and a
# genuine verdict with pids written into it afterwards all
# signal nobody beyond what was minted. The hash stays
# readable - $verdict->{$pid} - for the adoption, readiness
# and bookkeeping readers that signal nothing. A verdict
# minted with a vouched pid in play is adoption-only (see
# _identity_gate): its registry copy is empty, so vouched
# can never reach a leaf, directly or by descent from it.
# Perl has no private subs: code that calls the private
# _checked_proof itself is asserting it made that check,
# exactly as its callers here do; what the seal ends is a
# data shape - a hash from a record, a caller or a guess -
# passing as a judgement nobody made.
my %IDENTITY_VERDICT_SEAL;

# _mint_identity_verdict(\%proven, %opts)
# Input: pid to basis map a check in this file just made;
# adoption_only mints a verdict no signal may ride.
# Output: sealed verdict object, hash-readable.
sub _mint_identity_verdict {
    my ( $proven, %opts ) = @_;
    my $verdict = bless { %{$proven} },
      'Developer::Dashboard::RuntimeManager::_IdentityVerdict';
    $IDENTITY_VERDICT_SEAL{ refaddr $verdict } =
      $opts{adoption_only} ? {} : { %{$proven} };
    return $verdict;
}

# _sealed_proof_map($proof)
# Input: a claimed proof. Output: the registry copy minted
# for it, or undef for anything this file did not mint.
sub _sealed_proof_map {
    my ($proof) = @_;
    return undef
      if ref $proof ne 'Developer::Dashboard::RuntimeManager::_IdentityVerdict';
    return $IDENTITY_VERDICT_SEAL{ refaddr $proof };
}

# The registry entry dies with its verdict, so an address
# Perl later reuses carries no earlier judgement.
sub Developer::Dashboard::RuntimeManager::_IdentityVerdict::DESTROY {
    delete $IDENTITY_VERDICT_SEAL{ refaddr $_[0] };
    return;
}

# _marker_role($pid)
# Issue 479 hostile ten: the one role a holder's initial
# environ names, read only where the runtime-root marker
# already proved this runtime - a word with no root names
# no runtime and proves nobody here. The root names the
# runtime, never the kind, so marker proof for a kind must
# carry that kind's own word. Every kind the gate is asked
# for carries one: serve WEB_SERVICE, collector (the loop)
# LOOP_NAME, ajax AJAX_FILE, collector-supervisor
# COLLECTOR_SUPERVISOR. A collector worker carries
# WORKER_RUNTIME and is its own role, never the collector:
# the gate's collector is the loop its record names, and a
# worker proven the loop would take the loop's signals.
# The serve word is ambient, not specific: a serve keeps
# WEB_SERVICE in its environment, so an ajax worker, a
# supervisor or a loop it spawns inherits it beside the
# word its own spawner set, and that specific word is the
# role. The other spawners delete their word before
# spawning onward (loop, worker and supervisor alike), so
# two specific words at once name no one role and stand as
# a conflict. Flags count only at the 1 their spawners set;
# a named word counts only where it names something.
# Input: pid. Output: role string, 'conflict', or undef
# where no word is readable.
sub _marker_role {
    my ( $self, $pid ) = @_;
    my @specific;
    for my $word (
        [ DEVELOPER_DASHBOARD_AJAX_FILE            => 'ajax' ],
        [ DEVELOPER_DASHBOARD_LOOP_NAME            => 'collector' ],
        [ DEVELOPER_DASHBOARD_WORKER_RUNTIME       => 'collector-worker' ],
        [ DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR => 'collector-supervisor', 1 ],
      )
    {
        my $value = $self->_read_process_env_marker( $pid, $word->[0] );
        next if !defined $value || $value eq '';
        next if $word->[2] && $value ne '1';
        push @specific, $word->[1];
    }
    return 'conflict' if @specific > 1;
    return $specific[0] if @specific;
    my $web = $self->_read_process_env_marker( $pid,
        'DEVELOPER_DASHBOARD_WEB_SERVICE' );
    return defined $web && $web eq '1' ? 'serve' : undef;
}

# _identity_gate(\@pids, %opts)
# Issue 479, THE central identity gate. Every road that
# would signal, adopt, mint a record for, or count ready a
# process this runtime did not just spawn passes its
# candidates through here, so the principle stands at one
# seam instead of being re-argued per road: a pid is proven
# only by (a) this runtime's own runtime-root marker with
# the asked kind's own environ word beside it (see
# _marker_role; the root alone proves no kind),
# (b) a record this runtime wrote, pid plus start token in
# this runtime/home scope, rechecked exact against the live
# holder, (c) an anchor the caller itself vouches for - the
# pid it just spawned with its token captured at spawn,
# listed and token exact, or a pid the gated discovery
# seam proved this poll and the caller names as vouched -
# a bare number proves nobody - or (d) live
# descent from any of those, every hop bound: the parent
# stands in the same listing (or is the fresh spawn anchor,
# whose captured token stands for it after it exits and its
# child keeps naming it, the Windows shape), the child
# started not before it, and another runtime's readable
# marker anywhere in the chain breaks it. A title, a port,
# a pidfile number, a tokenless record, recorded-equals-
# startup and a TCP answer are candidacy, never identity.
# Another runtime's readable marker refuses outright.
# Input: array reference of pids; optional anchors (array
# reference of pids or {pid,ticks,started} hashes), extra
# records (array reference), the kind a record may prove
# directly, and ancestor_kinds descent may pass through.
# Output: sealed verdict of proven pids (hash-readable;
# adoption-only where a vouched pid was in play).
sub _identity_gate {
    my ( $self, $pids, %opts ) = @_;
    my @wanted = grep { defined $_ && /^\d+$/ && $_ > 0 } @{ $pids || [] };
    return _mint_identity_verdict( {} ) if !@wanted;
    my @records = ( $self->_identity_records, @{ $opts{records} || [] } );
    my %anchor;
    for my $a ( @{ $opts{anchors} || [] } ) {
        next if !defined $a;
        $a = { pid => $a } if ref $a ne 'HASH';
        next if !defined $a->{pid} || $a->{pid} !~ /^\d+$/ || $a->{pid} < 1;
        $anchor{ $a->{pid} } = $a;
    }
    # A supplied listing is the listing from the first
    # judgement on - cross-kind record refusal included -
    # never a re-read that could name another holder.
    my $rows      = exists $opts{rows} ? $opts{rows} : undef;
    my $rows_read = exists $opts{rows} ? 1 : 0;
    my $get_rows  = sub {
        $rows = $self->_identity_rows if !$rows_read++;
        return $rows;
    };

    # Issue 479, kind scoping: the caller's kind is the
    # only kind a record may prove directly, and a holder a
    # token-exact record of another kind names is that other
    # process, marker and all. Ancestors may also be the
    # kinds the caller names (an ajax worker under its
    # serve, a collector under its supervisor), never the
    # candidate itself. No kind asked is the generic sweep.
    my %ancestor_kind = map { $_ => 1 } @{ $opts{ancestor_kinds} || [] };
    my $kind_ok = sub {
        my ( $rec, $as_ancestor ) = @_;
        return 1 if !defined $opts{kind} || !defined $rec->{kind};
        return 1 if $rec->{kind} eq $opts{kind};
        return $as_ancestor && $ancestor_kind{ $rec->{kind} } ? 1 : 0;
    };
    my $records_for = sub {
        my ($pid) = @_;
        return grep {
            defined $_->{pid} && $_->{pid} =~ /^\d+$/ && $_->{pid} == $pid
        } @records;
    };

    # Whether a record of the asked kind positively
    # disagrees with the live holder: a comparable token on
    # both sides, and not the same. No readable token is no
    # evidence either way.
    my $record_disagrees = sub {
        my ( $pid, $row, $as_ancestor ) = @_;
        my @mine = grep { $kind_ok->( $_, $as_ancestor ) && $self->_record_in_scope($_) }
          $records_for->($pid);
        return 0 if !@mine;
        my $token = $row
          ? { ticks => $row->{ticks}, started => $row->{started} }
          : $self->_identity_token( $pid, $rows_read ? $rows : undef );
        return 0 if !$token;
        my $disagrees = 0;
        for my $rec (@mine) {
            my ( $recorded, $live ) =
                defined $rec->{startticks} && defined $token->{ticks}
              ? ( $rec->{startticks}, $token->{ticks} )
              : defined $rec->{starttime} && defined $token->{started}
              ? ( $rec->{starttime}, $token->{started} )
              : ( undef, undef );
            next if !defined $recorded;
            return 0 if "$recorded" eq "$live";
            $disagrees = 1;
        }
        return $disagrees;
    };

    # Issue 479: an anchor proves only what it carries. A
    # bare number - no record, a tokenless record or an
    # incomparable one behind it - proves nobody, itself or
    # by descent; the holder may still stand on its own
    # marker or validated record. A tokened anchor proves
    # the listed holder only token exact on every comparable
    # token: unlisted and incomparable are no proof, and a
    # positive mismatch is a recycled pid, refused outright
    # so descent cannot re-admit it. The one unlisted road
    # is descent from a dead tokened spawn, judged in the
    # walk below where the child itself is listed and bound.
    # Output: 'exact', 'mismatch' or undef for no proof.
    my $anchor_judgement = sub {
        my ( $a, $row ) = @_;
        return undef if !defined $a->{ticks} && !defined $a->{started};
        return undef if !$row;

        # Issue 479 C1: ticks are the boot-independent half
        # and decide alone where both sides carry them; the
        # boot-carried started epoch can shift under the same
        # generation and must not refuse it. The epoch is
        # the fallback where either side lacks ticks.
        for my $key (qw(ticks started)) {
            next if !defined $a->{$key} || !defined $row->{$key};
            return "$a->{$key}" eq "$row->{$key}" ? 'exact' : 'mismatch';
        }
        return undef;
    };

    # A pid the gated discovery seam (running_web) proved in
    # this same poll, named explicitly by its caller - never
    # inferred from a hash shape or a bare number. It is
    # still refused on another runtime's marker, a token-
    # exact record of another kind, or a record of the asked
    # kind that positively disagrees with the holder.
    # Issue 479, Ryan ruling: vouched is an adoption and
    # readiness word only, never general signal proof. Its
    # one caller is _proven_ready_listener, and any verdict
    # minted with a vouched pid in play is sealed
    # adoption-only below - readable for the adoption
    # judgement, empty at every signal leaf, the vouched pid
    # and anything proven by descent from it included. A
    # road that would signal re-judges without vouched.
    my %vouched = map { $_ => 1 }
      grep { defined $_ && /^\d+$/ && $_ > 0 } @{ $opts{vouched} || [] };
    my ( %direct, %refused );
    my $is_direct = sub {
        my ( $pid, $as_ancestor ) = @_;
        my $key = "$pid:" . ( $as_ancestor ? 1 : 0 );
        return $direct{$key} if exists $direct{$key};
        my @mine = $records_for->($pid);
        for my $rec (@mine) {
            if ( !$kind_ok->( $rec, $as_ancestor )
                && $self->_record_proves_pid( $rec, $pid, $rows_read ? $rows : undef ) )
            {
                $refused{$key} = 1;
                return $direct{$key} = 0;
            }
        }
        my $marker = $self->_runtime_marker_judgement( { pid => $pid } );
        if ( defined $marker && !$marker ) {
            $refused{$key} = 1;
            return $direct{$key} = 0;
        }
        if ( my $a = $anchor{$pid} ) {
            my $listing = $get_rows->();
            my ($row) = grep { $_->{pid} == $pid } @{ $listing || [] };

            # Issue 479 C2: no listing at all (macOS) is not
            # an unlisted holder - the ps creation token
            # still stands, and an anchor exact on it proves
            # its spawn. A listing that simply does not name
            # the pid proves nobody, as before.
            $row = $self->_identity_token($pid) if !$row && !defined $listing;
            my $judged = $anchor_judgement->( $a, $row );
            return $direct{$key} = 1 if defined $judged && $judged eq 'exact';
            if ( defined $judged && $judged eq 'mismatch' ) {
                $refused{$key} = 1;
                return $direct{$key} = 0;
            }
        }
        for my $rec (@mine) {
            next if !$kind_ok->( $rec, $as_ancestor );
            return $direct{$key} = 1
              if $self->_record_proves_pid( $rec, $pid, $rows_read ? $rows : undef );
        }

        # Issue 479 hostile ten: the marker names the
        # runtime, its word names the role, the start token
        # names the generation. The root alone proves no
        # kind, and a word naming another role refuses this
        # kind outright - marker, vouched and descent alike,
        # or an unrecorded ajax worker would stand proven
        # the serve by descent from the serve that spawned
        # it, and a chain through it would prove its
        # children too. An ancestor may carry the kinds the
        # caller names, exactly as a record may. What a
        # wrong word never overrules is the token-exact
        # anchor or record above: environ is inheritable (a
        # serve started from an ajax worker carries its
        # file word), a spawner's record of this generation
        # is not. A kind with no environ word of its own -
        # none the gate is asked for today - gains no marker
        # proof and loses no record or descent proof; no
        # kind asked is the generic sweep, where any one
        # role beside this runtime's root stands. A holder
        # with own marker and no readable token - a listing
        # row carrying none, a pid no listing names, no
        # creation epoch either - proves no generation a
        # later KILL could recheck (hostile eight), so it is
        # not direct proof here either.
        if ($marker) {
            my %word_kind = map { $_ => 1 }
              qw(serve collector ajax collector-supervisor);
            my $role = $self->_marker_role($pid);
            my $allowed =
                !defined $role || $role eq 'conflict' ? 0
              : !defined $opts{kind}                  ? 1
              : $role eq $opts{kind}                  ? 1
              : $as_ancestor && $ancestor_kind{$role} ? 1
              :                                         0;
            if ( defined $role && !$allowed
                && defined $opts{kind} && $word_kind{ $opts{kind} } )
            {
                $refused{$key} = 1;
                return $direct{$key} = 0;
            }
            if ($allowed) {
                my $listing = $get_rows->();
                my $token   = defined $listing
                  ? $self->_identity_token( $pid, $listing )
                  : $self->_identity_token($pid);
                return $direct{$key} = 1 if $token;
            }
        }
        return $direct{$key} = 1
          if $vouched{$pid}
          && !$record_disagrees->( $pid, undef, $as_ancestor );
        return $direct{$key} = 0;
    };
    my %proven;
    for my $pid (@wanted) {
        if ( $is_direct->($pid) ) { $proven{$pid} = 'identity-gate'; next; }

        # Refused outright is refused whole: an ajax-recorded
        # worker parented to the serve is never the serve by
        # descent, and a recycled anchor holder is never its
        # spawn's child (issue 479).
        next if $refused{"$pid:0"};
        my $marker = $self->_runtime_marker_judgement( { pid => $pid } );
        next if defined $marker && !$marker;
        my $listing = $get_rows->() or next;
        my %row_of = map { $_->{pid} => $_ } @$listing;
        my $cursor = $pid;
        my %seen;
        for ( 1 .. 32 ) {
            my $row = $row_of{$cursor} or last;
            my $ppid = $row->{ppid};
            last if !defined $ppid || $ppid <= 1 || $seen{$ppid}++;
            my $parent = $row_of{$ppid};
            my $dead_spawn = 0;
            if ( !$parent ) {

                # Only a fresh spawn anchor with its captured
                # token may stand for a parent no longer in
                # the listing; a dead recorded pid is a
                # number a recycled family could name.
                my $a = $anchor{$ppid} or last;
                last if !defined $a->{ticks} && !defined $a->{started};
                $parent = { pid => $ppid, ticks => $a->{ticks}, started => $a->{started} };
                $dead_spawn = 1;
            }
            last if !_started_not_before( $row, $parent );
            my $parent_marker =
              $self->_runtime_marker_judgement( { pid => $ppid } );
            last if defined $parent_marker && !$parent_marker;
            if ($dead_spawn) {

                # The listed child, bound to the captured
                # generation above, is the proof; the dead
                # spawn itself is never proven as a holder.
                $proven{$pid} = 'identity-gate';
                last;
            }
            if ( $is_direct->( $ppid, 1 ) ) { $proven{$pid} = 'identity-gate'; last; }
            last if $refused{"$ppid:1"};
            $cursor = $ppid;
        }
    }
    return _mint_identity_verdict( \%proven,
        adoption_only => %vouched ? 1 : 0 );
}

# _spawn_anchor($pid)
# The gate anchor for a pid this process just spawned: its
# start token captured now, so a recycled holder or a
# stranger family naming the number later in the same start
# is refused, and a child that outlives the spawn still
# proves its descent from the captured generation.
# Input: spawned pid. Output: anchor hash reference.
sub _spawn_anchor {
    my ( $self, $pid ) = @_;
    my $token = eval { $self->_identity_token($pid) } || {};
    return { pid => $pid, %$token };
}

# _proven_own_pids(@pids)
# The gate with no caller anchor: marker, validated record,
# or bound descent from either.
# Input: pids. Output: sealed verdict of proven pids.
sub _proven_own_pids {
    my ( $self, @pids ) = @_;
    my $opts = @pids && ref $pids[-1] eq 'HASH' ? pop @pids : {};
    return $self->_identity_gate( \@pids, %$opts );
}

# _proven_own_pid($pid)
# One-pid form of _proven_own_pids.
# Input: pid. Output: boolean.
sub _proven_own_pid {
    my ( $self, $pid, %opts ) = @_;
    return 0 if !defined $pid;
    return $self->_proven_own_pids( $pid, \%opts )->{$pid} ? 1 : 0;
}

# _identity_snapshot(@pids)
# The start token of each pid as it stands now, so an
# escalation can recheck the same generation before KILL
# even after its parent is gone.
# Input: pids. Output: hash reference pid to token string.
sub _identity_snapshot {
    my ( $self, @pids ) = @_;
    my $rows = $self->_identity_rows;
    my %snapshot;
    for my $pid ( grep { defined $_ && /^\d+$/ } @pids ) {
        my $token = defined $rows ? $self->_identity_token( $pid, $rows )
                                   : $self->_identity_token($pid);
        $snapshot{$pid} = $self->_pack_identity_snapshot($token);
    }
    return \%snapshot;
}

# _pack_identity_snapshot($token)
# Keeps both the raw start ticks and creation epoch, when
# readable, in one private snapshot value for later
# ticks-first comparison with an epoch fallback.
# Input: token hash reference or undef. Output: packed
# string, or undef when neither token is usable.
sub _pack_identity_snapshot {
    my ( $self, $token ) = @_;
    return undef if ref $token ne 'HASH';
    my @parts;
    push @parts, "ticks=$token->{ticks}"
      if defined $token->{ticks} && $token->{ticks} =~ /\A\d+\z/;
    push @parts, "started=$token->{started}"
      if defined $token->{started} && $token->{started} =~ /\A\d+\z/;
    return @parts ? join( ';', @parts ) : undef;
}

# _identity_snapshot_key($packed)
# Produces the stable generation key from a packed snapshot.
# Raw ticks win; creation epoch is used only when ticks are
# unavailable. Input: packed snapshot or undef. Output:
# typed key, or undef.
sub _identity_snapshot_key {
    my ( $self, $packed ) = @_;
    return undef if !defined $packed;
    my %parts = map { split /=/, $_, 2 } grep { /=/ } split /;/, $packed;
    return "ticks:$parts{ticks}" if defined $parts{ticks};
    return "started:$parts{started}" if defined $parts{started};
    return undef;
}

# _identity_unchanged($snapshot, @pids)
# Pids whose generation still matches the snapshot: token
# exact where one was read; where none was readable, only
# this runtime's own marker still standing proves it.
# Input: snapshot hash reference and pids. Output: pids.
sub _identity_unchanged {
    my ( $self, $snapshot, @pids ) = @_;
    my $opts = @pids && ref $pids[-1] eq 'HASH' ? pop @pids : {};
    my $now = $self->_identity_snapshot(@pids);
    return grep {
        defined $snapshot->{$_}
          ? ( $self->_identity_snapshot_relation( $snapshot->{$_}, $now->{$_} ) eq 'same' )
          : ( $opts->{kind} && $self->_proven_own_pid( $_, %$opts ) )
    } @pids;
}

# _identity_snapshot_relation($one, $other)
# Compares two packed identity snapshots by the finest
# stamp both carry. Raw ticks decide where both sides have
# them; creation epoch is the fallback. Incomparable or
# unreadable snapshots remain unknown, never a positive
# generation change.
# Input: two packed snapshots or undef. Output: same,
# changed or unknown.
sub _identity_snapshot_relation {
    my ( $self, $one, $other ) = @_;
    return 'unknown' if !defined $one || !defined $other;
    my %one = map { split /=/, $_, 2 } grep { /=/ } split /;/, $one;
    my %other = map { split /=/, $_, 2 } grep { /=/ } split /;/, $other;
    for my $key (qw(ticks started)) {
        next if !defined $one{$key} || !defined $other{$key};
        return $one{$key} eq $other{$key} ? 'same' : 'changed';
    }
    return 'unknown';
}

# _generation_state($snapshot, $pid, %opts)
# Issue 479: same, changed or unknown - the distinction a
# standing judgement needs. A token that stopped reading
# (or was never read, with no proof standing now) is
# unknown, never gone: reading it as gone cleaned records
# away over live holders. Only a positively different
# token is a different holder. Kind scopes the no-token
# proof exactly as _identity_unchanged.
# Input: snapshot, pid, optional kind options.
# Output: 'same', 'changed' or 'unknown'.
sub _generation_state {
    my ( $self, $snapshot, $pid, %opts ) = @_;
    if ( defined $snapshot->{$pid} ) {
        my $now = $self->_identity_snapshot($pid)->{$pid};
        return $self->_identity_snapshot_relation( $snapshot->{$pid}, $now );
    }
    # No kind asked is no kindless proof: unknown, which a
    # standing judgement retains exactly as same.
    return 'unknown' if !$opts{kind};
    return $self->_proven_own_pid( $pid, %opts ) ? 'same' : 'unknown';
}

# Issue 479, the signal seam. _identity_gate judged, but
# the sends themselves took bare pid lists, so every road
# re-argued (or forgot) the proof beside its kill. Now no
# road in this file signals except through the _gated_*
# wrappers below, and each wrapper signals only pids the
# sealed verdict it is handed was minted with: a gate
# verdict, or a
# _checked_proof naming the check the caller has just made
# (token-exact recheck, bound descent, retained pair,
# unreaped direct child, caller-proven collector). There
# is no group or tree send anywhere in this file: groups
# and trees are censused and each proven member is
# signalled by its exact pid. The leaf seams (_send_signal,
# native kill, GoRoutine terminate, _kill_exact_pids) stay
# the transports, so a stubbed leaf still captures exactly
# the proven pids and nothing unproven reaches it.

# Issue 479 hostile eight: the seam judges provenance, not
# spelling. A basis is one of the checks this file actually
# makes, named in this one list - the central gate's own
# verdict and each caller check beside its send - and
# anything else a caller types proves nobody, however the
# hash was built. A new road adds its check here, in the
# open, or its sends reach no leaf. The floor stands at the
# seam for every transport: init and this process itself
# are never gated targets, whatever the basis, and an
# empty target set calls no leaf at all. The seal above
# _identity_gate stands in front of this list: a plain
# hash naming an established basis is still a plain hash
# and reaches no leaf, however exactly it is spelled.
#
# Named residuals, ruled out of issue 479 and not closed
# here, so no reader takes the seam for more than it is:
# a subreaper reparenting a tree out of every walk root
# between census and send; the handle race between a
# generation recheck and the operating system's send
# itself (no pidfd or held Windows handle rides the
# proof); the SSL watchdog, issue 527; budgets counted
# in poll intervals rather than wall-clock, so a slow
# poll stretches the bound it names; and host-blind
# readiness, where the port answering on loopback is not
# the configured host proven bound.
my %ESTABLISHED_PROOF_BASIS = map { $_ => 1 } qw(
  identity-gate
  spawn-anchor unreaped-direct-child bound-descent-from-spawn
  spawn-family-ticks-exact gate-then-token-exact
  regate-at-TERM:serve regate-at-TERM:ajax token-exact-unchanged
  gate-or-bound-descent-this-poll generation-keyed-token-standing
  gate-roots-token-targets-retained-pairs ajax-record-token-exact
  gate-bound-descent gate-roots gate-fresh-at-KILL-step
  caller-proven-collector gate:serve gate:collector-supervisor
  gate-root-bound-descent-token-exact root-generation-exact
  own-child-ticks-exact proven-own-match token-and-marker-rechecked
);

# _checked_proof($basis, @pids)
# The one mint beside the gate: a caller in this file that
# has just made a named check seals exactly the pids that
# check proved. The gate's own basis is the gate's alone -
# a caller check may not spell itself a gate verdict.
# Input: the named check just made, and the pids it proved.
# Output: sealed verdict for the _gated_* wrappers; empty
# for a basis nobody established, or the gate's own.
sub _checked_proof {
    my ( $self, $basis, @pids ) = @_;
    return _mint_identity_verdict( {} )
      if !defined $basis
      || $basis eq 'identity-gate'
      || !$ESTABLISHED_PROOF_BASIS{$basis};
    return _mint_identity_verdict(
        {   map { $_ => $basis }
              grep { defined $_ && /^\d+$/ && $_ > 1 && $_ != $$ } @pids
        } );
}

# _proof_targets($proof, @pids)
# Input: claimed proof and candidate pids.
# Output: the candidates a sealed verdict was minted with
# under an established basis, in order, init and this
# process never among them. Anything this file did not
# mint - a plain hash above all - names nobody, and an
# adoption-only verdict names nobody here either.
sub _proof_targets {
    my ( $self, $proof, @pids ) = @_;
    my $sealed = _sealed_proof_map($proof) or return ();
    return grep {
        defined $_ && /^\d+$/ && $_ > 1 && $_ != $$
          && defined $sealed->{$_}
          && $ESTABLISHED_PROOF_BASIS{ $sealed->{$_} }
    } @pids;
}

# _gated_signal($signal, $proof, @pids)
# The _send_signal transport, proven pids only.
# Input: signal name, proof, pids. Output: the send's return.
sub _gated_signal {
    my ( $self, $signal, $proof, @pids ) = @_;
    my @targets = $self->_proof_targets( $proof, @pids );
    return 0 if !@targets;
    return $self->_send_signal( $signal, @targets );
}

# _gated_kill($signal, $proof, @pids)
# The native kill transport (POSIX-only roads), proven
# exact pids only - never a negative group pid.
# Input: signal name, proof, pids. Output: pids signalled.
sub _gated_kill {
    my ( $self, $signal, $proof, @pids ) = @_;
    my @targets = $self->_proof_targets( $proof, @pids );
    return 0 if !@targets;
    return kill $signal, @targets;
}

# _gated_terminate($proof, $pid, $signal)
# The GoRoutine terminate transport, one proven pid.
# Issue 479 hostile ten: on Windows that leaf is not one
# pid at all - a pid running in a Job Object is
# terminated over the job's whole membership
# (GoRoutineProcess.xs, dd_job_terminate), so a verdict
# sealed for one proven pid ended unproven job members
# too, and no proof this gate holds can widen to them.
# The Windows road therefore never reaches the job-wide
# leaf: it takes the exact-pid taskkill transport, the
# sealed pid alone and never the tree flag, and whoever
# else must end is proven and named by the caller, pid
# by pid. No graceful step is lost in the swap, since
# the Windows leaf never had one - TERM and KILL were
# both TerminateProcess, told apart only by the exit
# code (143 against 137), and that code is the one
# thing taskkill /F cannot carry; a signal the leaf
# refused there (HUP, INT) is still refused, never
# quietly turned into a force kill. The exact transport
# also answers a pid already gone as ended where the
# leaf answered 0, which no caller here judges by.
# POSIX keeps the native signal on the exact pid.
# Input: proof, pid, signal. Output: the terminate return.
sub _gated_terminate {
    my ( $self, $proof, $pid, $signal ) = @_;
    return 0 if !$self->_proof_targets( $proof, $pid );
    if ( is_windows() ) {
        die "unsupported GoRoutine termination signal '"
          . ( defined $signal ? $signal : '' ) . "'\n"
          if !defined $signal || ( $signal ne 'TERM' && $signal ne 'KILL' );
        return $self->_kill_exact_pids($pid);
    }
    return Developer::Dashboard::GoRoutine::terminate_process( $pid, $signal );
}

# _gated_exact_kill($proof, @pids)
# The Windows exact-pid taskkill transport, proven pids
# only, never the tree flag.
# Input: proof and pids. Output: _kill_exact_pids return.
sub _gated_exact_kill {
    my ( $self, $proof, @pids ) = @_;
    my @targets = $self->_proof_targets( $proof, @pids );
    return 0 if !@targets;
    return $self->_kill_exact_pids(@targets);
}

# _recorded_web_pid_trusted($pid)
# Decides whether a pid recorded in the web state may be signalled as
# the managed web server. A pid that is not running needs no proof:
# signalling it is a no-op, and stop_web's established bookkeeping
# (its return value, the reap list) keeps the recorded pid. A pid
# that IS running must be identified as a web process first: pids
# are recycled, and a live process that is not the web server is a
# bystander the stop must never signal (R441, R445). Issue 479: a
# readable runtime-root marker for another runtime refuses the
# pid before any title proof, exactly as it judges the name roads
# - a recorded pid recycled to a neighbour's titled web, another
# marker and all, is that neighbour, however web-shaped its title.
# The title or its port alone never refuse a recorded pid: the
# record's authority stands whatever port the serve bound, and an
# unmarked title carries no runtime identity either way.
# Input: candidate pid.
# Output: boolean true when the recorded pid may be treated as ours.
sub _recorded_web_pid_trusted {
    my ( $self, $pid ) = @_;
    return 0 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    # Not running needs no proof for bookkeeping; a live
    # holder is trusted only on proven identity (issue
    # 479): this runtime's marker, or the record's own
    # start token still matching the live process. A title
    # for its own endpoint, a perl shape or the number
    # itself prove nothing, and an exact token stands
    # whatever title the serve now carries.
    return 1 if !$self->_pid_is_running($pid);
    return $self->_proven_own_pid( $pid, kind => 'serve' );
}

# _escalate_proven_pids(\@pids, $snapshot, \@termed)
# Issue 479 F-G, the one escalation ladder a late read
# takes: gate first, then TERM before KILL with a recheck,
# for every generation alike. A proven process first read
# after a wait failed was KILLd straight out of that read,
# having taken no TERM and no grace; here a generation this
# stop has not TERMd takes its own TERM, generation
# captured first, and the teardown bound as its grace, and
# only the same generation, token exact, takes the KILL.
# A generation already TERMd escalates on its captured
# token alone. Unproven pids are named by the caller and
# never signalled here.
# Input: candidate pids, the stop's generation snapshot
# (mutated with fresh captures), pids already TERMd.
# Output: the proven pids escalated.
sub _escalate_proven_pids {
    my ( $self, $pids, $snapshot, $termed ) = @_;
    my $proven = $self->_identity_gate( $pids, kind => 'serve' );
    my @own = grep { $proven->{$_} } @{ $pids || [] };
    return () if !@own;
    my %termed = map { $_ => 1 } grep { defined $_ } @{ $termed || [] };
    my @fresh = grep { !$termed{$_} } @own;
    if (@fresh) {
        my $captured = $self->_identity_snapshot(@fresh);
        $snapshot->{$_} = $captured->{$_} for @fresh;
        $self->_gated_signal( 'TERM', $proven, @fresh );
        # The bound's return is advisory; the fresh identity
        # census below decides which proven survivors may be
        # escalated and contributes the final stop verdict.
        $self->_wait_for_web_teardown_bound(@fresh);
    }
    my @standing = grep { $self->_pid_is_running($_) } @own;
    my @unchanged = @standing
      ? $self->_identity_unchanged( $snapshot, @standing, { kind => 'serve' } )
      : ();
    if (@standing) {
        # Issue 695: a denied KILL dies at the leaf; the
        # caller catches it into the standing verdict the
        # cleanup judgement names, never a die out of stop.
        my $sent = eval {
            $self->_gated_signal( 'KILL',
                $self->_checked_proof( 'gate-then-token-exact', @unchanged ),
                @unchanged );
            1;
        };
        if ( !$sent ) {
            my $error = $@ || 'unknown error'; chomp $error;
            warn "d2 stop: KILL refused for proven pid(s) "
              . join( ',', @unchanged ) . " ($error); left standing\n";
        }
        else {
            $self->_wait_for_web_kill_confirmation( $snapshot, @unchanged );
        }
    }
    return @own;
}

# _wait_for_web_kill_confirmation($snapshot, @pids)
# Waits for proven process generations to disappear after KILL, up to the
# issue 574 five-second confirmation bound. A positively changed generation
# is no longer this stop's target; an unreadable or unchanged live identity
# remains unconfirmed. Already-gone targets return immediately without sleep.
# Input: generation snapshot hash reference and numeric process ids.
# Output: true when all named generations are confirmed gone, otherwise false.
sub _wait_for_web_kill_confirmation {
    my ( $self, $snapshot, @pids ) = @_;
    $snapshot = {} if ref($snapshot) ne 'HASH';
    my %seen;
    @pids = grep { defined $_ && /^\d+$/ && $_ > 0 && !$seen{$_}++ } @pids;
    my $standing = sub {
        my @found;
        for my $pid (@pids) {
            next if !$self->_pid_is_running($pid);
            next if defined $snapshot->{$pid}
              && $self->_generation_state( $snapshot, $pid, kind => 'serve' ) eq 'changed';
            push @found, $pid;
        }
        return @found;
    };
    my $deadline = $self->_runtime_monotonic_now + 5;
    while ( $standing->() ) {
        last if _stop_deadline_spent();
        my $remaining = $deadline - $self->_runtime_monotonic_now;
        last if $remaining <= 0;
        my $interval = $self->_runtime_poll_interval;
        $interval = $remaining if $interval > $remaining;
        die "Runtime poll interval must be positive for stop confirmation\n"
          if $interval <= 0;
        sleep $interval;
    }
    my @remaining = $standing->();
    if (@remaining) {
        $self->{_stop_kill_confirmation_failed} = 1;
        warn "d2 stop: process pid(s) " . join( ',', @remaining )
          . ( _stop_deadline_spent()
              ? " remained when the shared stop deadline expired after KILL; left standing\n"
              : " remained after the five-second KILL confirmation bound; left standing\n" );
        return 0;
    }
    return 1;
}

# _capture_proven_serve_family(\@roots, $snapshot, \@known, \@unproven, $tokens)
# Issue 695: proof available before the serve ends may not
# be thrown away. On Windows a plain descendant has no
# marker and no record, so descent proves it only while
# its serve stands in the listing; a census after the
# serve KILL can find it but never prove it, and every
# such stop was unfinished for ever. This discovers
# descent from the stopped roots in one listing, stands
# every candidate at the central gate under the serve
# kind, and captures the proven members' creation tokens
# into the stop's snapshot, so the caller may signal
# exactly those generations - identity rechecked token
# exact before any KILL. Unproven candidates take no signal
# here and are retained for the later cleanup judgement; a
# refused child can be orphaned when its parent is stopped,
# so the pre-stop census token must survive that change. A proven
# member with no readable token is not captured either,
# since no recheck could ever judge its KILL.
# Input: root pids, snapshot (mutated), pids already judged,
# optional unproven-pid array and token map (both mutated).
# Output: proven family pids captured for signal handling.
sub _capture_proven_serve_family {
    my ( $self, $roots, $snapshot, $known, $unproven, $tokens ) = @_;
    $unproven = [] if ref $unproven ne 'ARRAY';
    $tokens = {} if ref $tokens ne 'HASH';
    my %root = map { $_ => 1 }
      grep { defined $_ && /^\d+$/ && $_ > 1 } @{ $roots || [] };
    return () if !%root;
    my $rows = eval { $self->_identity_rows };
    return () if !defined $rows;
    my %known = map { $_ => 1 } grep { defined $_ } @{ $known || [] };
    $known{$_} = 1 for keys %root;
    my %by_pid = map { $_->{pid} => $_ } @$rows;
    my @candidates;
    for my $row (@$rows) {
        my $candidate = $row->{pid};
        next
          if !defined $candidate || $candidate <= 1
          || $candidate == $$ || $known{$candidate}
          || ( $row->{state} || '' ) eq 'Z'
          || !$self->_pid_is_running($candidate);
        my $family = 0;
        my %seen;
        my $walk = $row;
        while ( !$family && $walk && defined $walk->{ppid}
            && !$seen{ $walk->{ppid} }++ )
        {
            $family = 1 if $root{ $walk->{ppid} };
            $walk = $by_pid{ $walk->{ppid} };
        }
        push @candidates, $candidate if $family;
    }
    @candidates =
      grep { !$self->_positively_foreign_pid($_) } @candidates;
    return () if !@candidates;
    my $proven = $self->_identity_gate( \@candidates,
        kind => 'serve', rows => $rows );
    my @captured;
    for my $candidate (@candidates) {
        my $row   = $by_pid{$candidate};
        my $token = $row ? ( $row->{ticks} // $row->{started} ) : undef;
        if ( $proven->{$candidate} ) {
            next if !defined $token;
            $snapshot->{$candidate} = $self->_pack_identity_snapshot(
                { ticks => $row->{ticks}, started => $row->{started} } );
            push @captured, $candidate;
            next;
        }
        push @$unproven, $candidate;
        if ( defined $token ) {
            $snapshot->{$candidate} = $self->_pack_identity_snapshot(
                { ticks => $row->{ticks}, started => $row->{started} } );
            $tokens->{$candidate} = defined $row->{ticks}
              ? { startticks => "$row->{ticks}" }
              : { starttime => "$row->{started}" };
        }
        else {
            $tokens->{$candidate} = { unproven => 1 }
              if !exists $tokens->{$candidate};
        }
    }
    return @captured;
}

# _complete_serve_family(\@roots, $snapshot, \@known, $had_listing, $tokens)
# Issue 619: the teardown signalled the generations it
# could name - record, listeners, titled, legacy - and a
# proven member none of those routes listed was forgotten
# as finished: a worker forked inside the TERM burst, one
# orphaned to init by the master's TERM death, a
# TERM-ignoring or refused descendant. This censuses the
# stopped generations' family whole, bounded rounds so a
# child born inside one round's TERM is seen by the next:
# descent by ppid from a stopped root (the root itself
# may be gone; its number still names the chain), and
# members of a group a root led - a pgid is its leader's
# pid by construction, so an orphan that kept the group
# is found without assuming the root ever led one.
# Candidacy is never proof: every candidate stands at the
# central gate under the serve kind before any signal,
# and the escalation is the established ladder - TERM,
# teardown bound, token-exact KILL - exact pids only, no
# group send. A neighbour, an unrecorded bystander, or a
# descendant no marker or record proves takes no signal.
# Issue 619 hostile: no signal is not no verdict. Descent
# and group are discovery, and a candidate discovery found
# standing that the gate refuses - tokenless, env-cleared,
# wrong role, unreadable - is returned beside the proven
# set for the cleanup judgement to name and retain, never
# dropped into a silent clean; its census token rides the
# snapshot, so only a positively reissued pid releases
# it. Every candidate, proven or not, also becomes a
# discovery root for the next round: an orphan's own child
# chains to the orphan, not to the stopped root, and a
# child born beside a standing tokenless member is still
# inside the bounded rounds. Discovery widens, proof never
# does.
# Bounds named: a child born after the final census, one
# that left the group and the chain before any census,
# and a family no listing exists for (macOS) are outside
# this reach; the last is warned loud rather than read as
# a family judged whole, and what stands through the
# ladder, proven or unprovable, is returned for the
# cleanup judgement to name and retain.
# Issue 619 hostile two: positively foreign is not
# unprovable, and a listing lost is not a listing that
# never stood. A neighbour runtime's own marked process
# in the chain or the group is refused on positive
# evidence: never signalled, and no block on a clean
# stop for as long as the neighbour lives. No listing at
# the first census, where this stop never had one (the
# macOS shape), keeps its loud limit and no standing
# verdict, or every Mac stop is unfinished for ever; a
# listing lost after one that worked - in this census, or
# earlier in this stop, which the caller names - has
# judged nothing whole, and neither has a census bound
# that expires without a quiet round, so both return
# incomplete for the cleanup judgement to retain.
# Input: stopped root pids, the stop's generation
# snapshot (mutated with captures), pids already judged,
# and whether this stop has already read a listing.
# Output: proven family pids escalated, unprovable family
# pids found standing, as two array references, and an
# incomplete-census flag. The optional token hash receives
# only tokens present in the census listing.
sub _complete_serve_family {
    my ( $self, $roots, $snapshot, $known, $had_listing, $tokens ) = @_;
    $tokens = {} if ref $tokens ne 'HASH';
    my %root = map { $_ => 1 }
      grep { defined $_ && /^\d+$/ && $_ > 1 } @{ $roots || [] };
    return ( [], [], 0 ) if !%root;
    my %known = map { $_ => 1 } grep { defined $_ } @{ $known || [] };
    $known{$_} = 1 for keys %root;
    my ( @members, @unprovable );
    my $incomplete = 0;
    my $quiet      = 0;
    for ( 1 .. 3 ) {
        my $rows = eval { $self->_identity_rows };
        if ( !defined $rows ) {
            if ($had_listing) {
                warn "d2 stop: process listing lost mid-census, so the stopped serve's family was not judged whole - a worker born inside the teardown may still stand; record retained\n";
                $incomplete = 1;
            }
            else {
                warn "d2 stop: no process listing could census the stopped serve's family, so family cleanup is incomplete - a worker no route named may still stand\n";
            }
            last;
        }
        $had_listing = 1;
        my %by_pid = map { $_->{pid} => $_ } @$rows;
        my @candidates;
        for my $row (@$rows) {
            my $candidate = $row->{pid};
            next
              if !defined $candidate || $candidate <= 1
              || $candidate == $$ || $known{$candidate}
              || ( $row->{state} || '' ) eq 'Z'
              || !$self->_pid_is_running($candidate);
            my $family =
              ( defined $row->{pgid} && $root{ $row->{pgid} } ) ? 1 : 0;
            my %seen;
            my $walk = $row;
            while ( !$family && $walk && defined $walk->{ppid}
                && !$seen{ $walk->{ppid} }++ )
            {
                $family = 1 if $root{ $walk->{ppid} };
                $walk = $by_pid{ $walk->{ppid} };
            }
            push @candidates, $candidate if $family;
        }

        # The neighbour is not a candidate at all: its own
        # marker proves it another runtime's, so it takes
        # no signal, stands in no verdict, and a round that
        # found only neighbours is a quiet round. What
        # stands below it in the chain or the group is
        # discovered on its own row and judged on its own
        # evidence, never released or taken with it.
        @candidates =
          grep { !$self->_positively_foreign_pid($_) } @candidates;
        if ( !@candidates ) { $quiet = 1; last; }
        my @own = $self->_escalate_proven_pids( \@candidates, $snapshot, [] );
        my %own = map { $_ => 1 } @own;
        for my $candidate ( grep { !$own{$_} } @candidates ) {
            my $row = $by_pid{$candidate};
            my $token = $row ? ( $row->{ticks} // $row->{started} ) : undef;
            if ( defined $token ) {
                $snapshot->{$candidate} = $self->_pack_identity_snapshot(
                    { ticks => $row->{ticks}, started => $row->{started} } );
                $tokens->{$candidate} = defined $row->{ticks}
                  ? { startticks => "$row->{ticks}" }
                  : { starttime => "$row->{started}" };
            }
            elsif ( !exists $tokens->{$candidate} ) {
                $tokens->{$candidate} = { unproven => 1 };
            }
            push @unprovable, $candidate;
        }
        # Judged once per stop, proven or not: an unproven
        # candidate re-gated every round buys nothing, and
        # a proven one already took the whole ladder. Both
        # stay discovery roots, and a round that found only
        # unprovable members does not end the census - what
        # stands beside them is the next round's to see.
        $known{$_} = 1 for @candidates;
        $root{$_}  = 1 for @candidates;
        push @members, @own;
    }
    if ( $had_listing && !$quiet && !$incomplete ) {

        # The bound expired on a round that was still
        # finding members: a child born inside that round's
        # TERM was never censused, so this is the staging
        # census-bound expiry in the stop's shape - named
        # incomplete and retained, never a family judged
        # whole. The next stop censuses it again.
        warn "d2 stop: the family census did not close inside its bound, so a late worker may still stand unjudged; record retained\n";
        $incomplete = 1;
    }
    return ( \@members, \@unprovable, $incomplete );
}

# stop_web()
# Stops the managed web service, including older compatible process shapes.
# Input: none.
# Output, four verdicts no caller has to guess between
# (issue 479, Ryan ruling): the stopped pid, where a named
# serve stopped clean; undef, where the stop ended clean
# with no named pid to report - down already, or only
# unnamed generations cleared; and 0, where a generation
# was left standing - proven through TERM and KILL, an
# unproven holder of the recorded port, or a pid dropped
# standing - warned by name above, its record retained.
# The literal C<cleanup_failed> means teardown completed but
# a state file could not be removed; it is not a surviving pid.
# 0 and undef are both falsy, so every established caller
# that asks only "a stopped pid or not" reads exactly what
# it read before; a caller that asks which not, tests
# definedness. Census failures are held until the independent
# web teardown has a verdict; startup census failures remain
# fail-closed. No pid is ever 0, and 0 is never a pid.
sub stop_web {
    my ( $self, %args ) = @_;
    return $self->_under_stop_ceiling( sub { $self->_stop_web_work(%args) } );
}

# _stop_web_work(%args)
# stop_web's work itself, under the ceiling its entry set or
# inherited. Input and output: stop_web's.
sub _stop_web_work {
    my ( $self, %args ) = @_;
    $self->{_stop_kill_confirmation_failed} = 0;
    my $progress = $args{progress};
    $self->_progress_emit(
        $progress,
        {
            task_id => 'stop_web',
            status  => 'running',
            label   => 'Stop dashboard web service',
        }
    );
    # Issue 479: a companion this process holds and cannot
    # prove stopped does not abort the web stop - the serve
    # is still this stop's to end - but it is part of the
    # verdict: the cleanup judgement below retains the
    # record and returns 0, never a stopped pid over the
    # companion's survivors.
    my $companion_stopped = eval { $self->_stop_websocket_companion; 1 };
    my $companion_error;
    if ( !$companion_stopped ) {
        $companion_error = $@ || 'unknown error';
        chomp $companion_error;
        warn "d2 stop: websocket companion not proven stopped "
          . "($companion_error); record retained, web stop continues\n";
    }
    my $identity_census_error;
    if ( !$self->{_stop_all_identity_census_done} ) {
        my $census_ok = eval {
            $self->_name_unproven_identity_records;
            1;
        };
        if ( !$census_ok ) {
            $identity_census_error = $@ || 'unknown identity census failure';
            chomp $identity_census_error;
        }
    }
    my $finish_stop = sub {
        my ( $confirmed, $result ) = @_;
        if ($identity_census_error) {
            die "d2 stop: identity census failed after independent web teardown "
              . "completed ($identity_census_error)\n"
              if $confirmed;
            warn "d2 stop: identity census failed ($identity_census_error); "
              . "web teardown remains unconfirmed\n";
        }
        return $result;
    };
    my $saved_state = $self->web_state || {};
    # Issue 479: a stop ends its own serve only. The sweeps
    # below used to run box-wide - every titled web and
    # every legacy starter of the same user, any home, any
    # port - so a neighbouring runtime's stop or restart
    # TERMd fresh serves inside their first seconds (cover
    # 49, four starters dead 143). The stop's own serve is
    # the one on the port its record names, or the port it
    # is configured for, and running_web's scan is scoped to
    # that port so a neighbour is never adopted by pid
    # either. The recorded routes are not scoped: a pid this
    # runtime recorded stands as its own whatever port it
    # bound. A foreground serve started on an unrecorded,
    # unconfigured port is indistinguishable from a
    # neighbour's, so this stop leaves it standing rather
    # than guess.
    my $own_port = defined $saved_state->{port}
      && $saved_state->{port} =~ /^\d+$/ && $saved_state->{port} >= 1
      ? $saved_state->{port} + 0
      : $self->_configured_web_port;
    my $running = $self->running_web( own_port => $own_port );
    my $state = $running ? { %{$saved_state}, %{$running} } : $saved_state;
    my $pid = $saved_state->{pid};
    my $pid_from_state = defined $pid;
    $pid = $running->{pid} if !defined $pid && $running;
    # R445: a pid recorded in the web state is trusted only while the
    # process holding it is still identified as the web server. Pids
    # are recycled: once the real server is gone, the recorded pid can
    # name an unrelated live process, and signalling it kills a
    # bystander (R441 proved the stop phase did exactly that). A
    # recorded pid that fails the trust check is stale state: proceed
    # as if no pid were recorded, and signal nothing for it. A pid
    # from running_web needs no check - it was observed live.
    my $recorded_dead = $pid_from_state && defined $pid
      && $pid =~ /^\d+$/ && !$self->_pid_is_running($pid);
    if ( $pid_from_state && !$self->_recorded_web_pid_trusted($pid) ) {
        $pid = undef;
    }
    my $port = $state->{port};
    my $port_from_record = defined $port;
    # Issue 620: the waits below ask the host this serve
    # was recorded or configured on, never loopback by
    # assumption, or a specific-address listener netstat
    # cannot see reads released while it stands.
    my $host = $self->_resolved_web_host( $state->{host} );
    # Issue 479: a pidfile or listener synthesis naming a
    # positively foreign process (a python stranger, nginx)
    # is never signalled; the number alone is not identity.
    if ( $pid && !$pid_from_state && $self->_pid_is_running($pid)
        && !$self->_proven_own_pid( $pid, kind => 'serve' ) )
    {
        warn "d2 stop: pid $pid on port "
          . ( defined $port ? $port : '?' )
          . " is unproven (no own marker, no validated record); left standing\n";
        $pid = undef;
    }
    my @all_listeners = $self->_listener_pids_from_state($state);
    my $proven_listeners = $self->_proven_own_pids( @all_listeners, { kind => 'serve' } );
    for my $unproven ( grep { !$proven_listeners->{$_} } @all_listeners ) {
        warn "d2 stop: listener pid $unproven on port "
          . ( defined $port ? $port : '?' )
          . " is unproven; left standing\n";
    }
    my @listener_pids = grep { $proven_listeners->{$_} } @all_listeners;
    # Issue 479: the record is cleaned away only when the
    # stop leaves nothing standing it is answerable for.
    # A proven generation still standing through TERM and
    # KILL (same token the TERM went to), or an unproven
    # listener still holding the recorded port, keeps the
    # record and is named - deleting it reported a clean
    # stop over a live serve and threw away the identity
    # a later stop needs.
    my @unproven_recorded = $port_from_record
      ? grep { !$proven_listeners->{$_} } @all_listeners
      : ();
    my @dropped_at_term;
    my @unprovable_family;
    my %unprovable_family_tokens;
    # A prior stop may have left a family member alive without
    # signal authority. Carry only the token captured with that
    # census verdict; this claim never enters a signal candidate list.
    if ( ref $saved_state->{unproven_family} eq 'ARRAY' ) {
        for my $claim ( @{ $saved_state->{unproven_family} } ) {
            next if ref $claim ne 'HASH'
              || !defined $claim->{pid} || $claim->{pid} !~ /\A\d+\z/
              || $claim->{pid} <= 1;
            my $token = defined $claim->{startticks} ? $claim->{startticks}
              : $claim->{starttime};
            next if defined $token && $token !~ /\A\d+\z/;
            push @unprovable_family, $claim->{pid} + 0;
            $unprovable_family_tokens{$claim->{pid} + 0} = defined $token
              ? {
                    defined $claim->{startticks}
                      ? ( startticks => "$claim->{startticks}" )
                      : ( starttime => "$claim->{starttime}" )
                }
              : { unproven => 1 };
        }
    }
    my @identity_moved_family;
    my $family_incomplete   = 0;
    my $ajax_trees_standing = 0;
    my $send_checked = sub {
        my ( $signal, $basis, @pids ) = @_;
        # Issue 695: the caller catches the leaf die. A
        # KILL taskkill refuses (the DACL shape) dies in
        # _send_signal; that is a standing generation for
        # the cleanup judgement to name and retain, serve
        # and descendant alike, never a die out of the stop
        # and never a reason the rest of the stop is skipped.
        my $sent;
        my $ok = eval {
            $sent = $self->_gated_signal( $signal,
                $self->_checked_proof( $basis, @pids ), @pids );
            1;
        };
        if ( !$ok ) {
            my $error = $@ || 'unknown error'; chomp $error;
            warn "d2 stop: $signal refused for proven pid(s) "
              . join( ',', grep { defined $_ } @pids )
              . " ($error); left standing\n";
            return 0;
        }
        return $sent;
    };
    my $cleanup_unless_standing = sub {
        my ( $snapshot, @pids ) = @_;
        for my $family_pid ( keys %unprovable_family_tokens ) {
            my $token = $unprovable_family_tokens{$family_pid};
            next if exists $snapshot->{$family_pid};
            $snapshot->{$family_pid} = $self->_pack_identity_snapshot(
                { ticks => $token->{startticks}, started => $token->{starttime} } );
        }
        my %seen;
        # Unknown is standing: a token that stopped reading
        # over a live holder is not that holder gone. Only
        # a positively changed token releases the record.
        my @standing = grep {
            defined $_ && /^\d+$/ && $_ > 0 && !$seen{$_}++
              && $self->_pid_is_running($_)
              && $self->_generation_state( $snapshot, $_ ) ne 'changed'
        } @pids;
        warn "d2 stop: proven pid $_ still standing after TERM and KILL; "
          . "record retained, not cleaned away\n"
          for @standing;
        # Issue 619 hostile two, every dropped and unproven
        # set alike: a holder another runtime's marker
        # proves a neighbour is not this stop's survivor,
        # however it was discovered - listener on the
        # recorded port, dropped at the TERM, titled
        # generation, late listener, family member. Only
        # the unprovable stand here; a proven generation
        # above is judged by its token, never released by
        # a marker its own generation carries.
        my @holders = grep {
            $self->_pid_is_running($_)
              && !$self->_positively_foreign_pid($_)
        } @unproven_recorded;
        warn "d2 stop: unproven listener pid $_ on port "
          . ( defined $port ? $port : '?' )
          . " still holds the recorded port; record retained\n"
          for @holders;
        # Dropped at the TERM is left standing, and standing
        # retains: cleaning the record away here forgot the
        # very holder the drop had just named.
        my @dropped = grep {
            !$seen{$_}++ && $self->_pid_is_running($_)
              && !$self->_positively_foreign_pid($_)
        } @dropped_at_term;
        warn "d2 stop: pid $_ dropped unproven at the TERM is still "
          . "standing; record retained\n"
          for @dropped;

        # Issue 619 hostile: a family member the census
        # found and the gate refused was never signalled,
        # and standing here it is named and retained exactly
        # as a proven survivor is - judged at this cleanup,
        # after the recorded trees, so a member those trees
        # ended reads gone, and released only by death or a
        # positively reissued pid.
        my @family_standing = grep {
            !$seen{$_}++ && $self->_pid_is_running($_)
              && !$self->_positively_foreign_pid($_)
              && $self->_generation_state( $snapshot, $_ ) ne 'changed'
        } @unprovable_family;
        warn "d2 stop: unprovable family pid $_ still standing, "
          . "never signalled on descent or group alone; record retained\n"
          for @family_standing;
        my @retained_family;
        for my $family_pid (@family_standing) {
            my $token = $unprovable_family_tokens{$family_pid};
            if ( ref $token ne 'HASH' ) {
                my ($claim) = grep {
                    ref $_ eq 'HASH' && ($_->{pid} // 0) == $family_pid
                } @{ ref $saved_state->{unproven_family} eq 'ARRAY'
                    ? $saved_state->{unproven_family} : [] };
                $token = $claim if ref $claim eq 'HASH';
            }
            next if ref $token ne 'HASH';
            push @retained_family, { pid => $family_pid, unproven => 1 };
            $retained_family[-1]{startticks} = $token->{startticks}
              if defined $token->{startticks};
            $retained_family[-1]{starttime} = $token->{starttime}
              if !defined $token->{startticks} && defined $token->{starttime};
        }
        if (@family_standing) {
            my $persisted = eval {
                $self->_persist_unproven_family_state(
                    $saved_state, \@retained_family );
                1;
            };
            if ( !$persisted ) {
                my $error = $@ || 'unknown error';
                chomp $error;
                warn "d2 stop: unproven family persistence write failed ($error); existing record retained\n";
            }
        }
        # Issue 695: a captured descendant whose identity
        # moved inside the grace took no KILL - the holder
        # is nobody this stop proved - but the family was
        # never judged finished either: named, retained,
        # not released by the changed token alone.
        my @moved = grep {
            $self->_pid_is_running($_)
              && !$self->_positively_foreign_pid($_)
        } @identity_moved_family;
        warn "d2 stop: proven family pid $_ identity moved inside "
          . "the grace, never KILLd on the captured proof; record retained\n"
          for @moved;
        # Issue 619: a recorded ajax tree left standing is
        # this stop's survivor too - its verdict was
        # discarded beside a clean cleanup.
        warn "d2 stop: recorded ajax trees still standing; "
          . "record retained, not cleaned away\n"
          if $ajax_trees_standing;
        # A census that never judged the family whole -
        # listing lost after one that worked, or a bound
        # that expired still finding members - is standing
        # with nobody to name: named-but-finished was the
        # fault, and the record is what a later stop
        # censuses from.
        warn "d2 stop: family census incomplete; record retained, "
          . "not cleaned away\n"
          if $family_incomplete;
        return 0
          if @standing || @holders || @dropped || @family_standing || @moved
          || $family_incomplete || $companion_error
          || $ajax_trees_standing;
        my $cleanup_result;
        my $cleanup_ok = eval { $cleanup_result = $self->_cleanup_web_files($saved_state); 1 };
        if ( !$cleanup_ok || ( defined $cleanup_result && $cleanup_result eq 'cleanup_failed' ) ) {
            my $error = $@ || 'one or more web-state files could not be removed';
            chomp $error;
            warn "d2 stop: web teardown completed but state-file cleanup failed "
              . "($error); state-file cleanup may be needed later\n";
            return 'cleanup_failed';
        }
        return 1;
    };
    if ( !$pid && @listener_pids == 1 ) {
        $pid = $listener_pids[0];
    }
    my $configured_port_empty = 0;
    if ( !$pid && !@listener_pids ) {
        # Issue 384: the record is not the only way a serve
        # can stand, and a stop that reads only the record
        # can face a standing serve it cannot name - a
        # older foreground serve wrote no state, and a
        # later start that fails erases the state a stopped
        # serve left behind - and report success while
        # signalling nothing, leaving the serve's processes
        # holding both of its ports. The stop therefore
        # works on the port the serve is configured for, not
        # only on the port a record names: the configured
        # port is taken as the stop's port even when nothing
        # stands on it yet, so a start still inside its
        # staging window is inside this stop's watch
        # (CodeRabbit finding 4909683988).
        my $configured_port = $self->_configured_web_port;
        if ($configured_port) {
            $port = $configured_port if !defined $port;
            my @port_listeners =
              $self->_listener_pids_for_port($configured_port);
            if (@port_listeners) {
                # The configured number alone is not
                # ownership (CodeRabbit finding
                # 4909684017): another service of the same
                # user can listen on it, and the record's
                # authority came from the dashboard having
                # written it for a serve it started. Only
                # the listeners the family proofs admit are
                # taken as the serve's family here, with the
                # master among them as the pid when one
                # stands; an unproven listener is left
                # standing and unsignalled.
                my @proven = $self->_proven_serve_listeners(
                    $configured_port, \@port_listeners );
                if (@proven) {
                    @listener_pids = @proven;
                    my ( $master_pid, $master_evidence ) =
                      $self->_listener_master_pid(@proven);
                    $pid = $master_pid if defined $master_pid;
                }
            }
            # Issue 384, third CodeRabbit round, finding
            # 4911214159: the configured port adopted with
            # nothing standing on it is the pre-helper
            # window's home state. The serve's published
            # settings name a serve for this home, and a
            # start of it can be inside its first second -
            # spawned, not yet titled, not yet bound - while
            # this stop runs; a watch that ends on its first
            # clear poll reports success in front of a
            # generation that binds behind it. The flag
            # below earns the watch its transition window
            # for exactly this shape.
            $configured_port_empty = 1
              if !$pid && !@listener_pids;
        }
    }

    # Issue 479: the port the name sweeps are scoped to. A
    # stop that can name no port at all - no record, no
    # readable configuration - signals the recorded routes
    # only and sweeps nothing by name.
    my $sweep_port = defined $port && $port =~ /^\d+$/ && $port >= 1
      ? $port + 0
      : $own_port;

    # Issue 479: a recorded pid dead at the trust check was
    # trusted for bookkeeping alone. A holder recycled in
    # during this stop's own scans is a live process nobody
    # proved, and the TERM burst below must not reach it;
    # the proven own holder on the same road still stops.
    if ( $recorded_dead && $pid && $self->_pid_is_running($pid)
        && !$self->_proven_own_pid( $pid, kind => 'serve' ) )
    {
        warn "d2 stop: recorded pid $pid was dead at the trust check and "
          . "its new holder is unproven; left standing\n";
        push @dropped_at_term, $pid;
        $pid = undef;
    }

    # Issue 479: rechecked at the TERM itself, not only at
    # entry. This stop's own scans and captures are a window
    # a dead recorded pid - or a proven one - can be
    # recycled in, and a snapshot captured from the stranger
    # would then validate its KILL. A live holder the gate
    # no longer proves is named and dropped; a dead number
    # keeps its bookkeeping.
    # Every sweep takes it, each under its own kind: the
    # ajax, legacy and titled sweeps were gated only in
    # their scans, so a holder recycled between scan and
    # TERM took the sweep's signal on the scan's word.
    my $drop_unproven_live = sub {
        my $opts = @_ && ref $_[0] eq 'HASH'
          ? shift
          : { kind => 'serve', keep_first => 1 };
        my (@pids) = @_;
        my @live = grep { defined $_ && $self->_pid_is_running($_) } @pids;
        return @pids if !@live;
        my $proven = $self->_identity_gate(
            \@live,
            kind => $opts->{kind},
            $opts->{ancestor_kinds}
            ? ( ancestor_kinds => $opts->{ancestor_kinds} )
            : () );
        my %live = map { $_ => 1 } @live;
        my @kept;
        my $first = 1;
        for my $candidate (@pids) {
            if ( defined $candidate && $live{$candidate}
                && !$proven->{$candidate} )
            {
                if ( $self->_positively_foreign_pid($candidate) ) {
                    warn "d2 stop: pid $candidate is another runtime's "
                      . "own process; left alone, no verdict of this "
                      . "stop rides it\n";
                }
                else {
                    warn "d2 stop: pid $candidate is unproven at the TERM "
                      . "(recycled or never proven in this stop's scans); "
                      . "left standing\n";
                    push @dropped_at_term, $candidate;
                }

                # The first place is the stop's pid: dropped, it
                # stays undef, never the next listener's number.
                push @kept, undef if $first && $opts->{keep_first};
            }
            else {
                push @kept, $candidate;
            }
            $first = 0;
        }
        return @kept;
    };

    my $kill_confirmation_failed = 0;
    if (is_windows()) {
        # The TERM burst is deduplicated, as in the POSIX
        # branch below (issue 343, finding 4903465772): the
        # saved pid ordinarily stands in the listener list
        # too, and one stop delivers one TERM per process.
        my %term_sent;
        $term_sent{$pid} = 1 if $pid;
        my @listener_terms =
          grep { !$term_sent{$_}++ } @listener_pids;
        # The POSIX branch below stops the saved ajax singleton workers
        # with the web service; the Windows branch never did, so stop_all
        # left them running (build #243 failed t/09 test 170 on Windows
        # with the ajax child still alive after stop_all). Mirror it:
        # TERM the managed ajax workers, then KILL the ones still alive
        # after the web shutdown wait. The ajax and legacy sweeps run
        # back to back over the same process table, so share one scan:
        # each full enumeration costs a PowerShell Get-CimInstance
        # Win32_Process (seconds on Windows, solo #351).
        my @stop_scan = $self->_ps_processes;
        my @ajax_workers = $self->_managed_ajax_processes( \@stop_scan );
        my @ajax_worker_pids = map { $_->{pid} } @ajax_workers;
        # Same gap as the ajax workers above: the POSIX branch also
        # stops legacy d2 serve processes, the Windows branch never
        # did, so a stubborn legacy child survived stop_web (build
        # #246 failed t/09 test 186 on Windows). Mirror it the same way.
        my @legacy_web_pids = map { $_->{pid} } $self->_find_legacy_web_processes( \@stop_scan, $sweep_port );
        # Issue 479 F2: every generation is read BEFORE the
        # TERM burst, as on POSIX. A snapshot taken after
        # TERM judges the KILL against whatever holder the
        # TERM left behind, so a pid recycled in the grace
        # validated itself.
        # Re-gated at the TERM first, every sweep under its
        # kind, and only then captured: a snapshot taken
        # before the gate could capture the stranger the
        # gate was about to drop and validate its KILL.
        ( $pid, @listener_pids ) = $drop_unproven_live->( $pid, @listener_pids );
        @ajax_worker_pids = $drop_unproven_live->(
            { kind => 'ajax', ancestor_kinds => ['serve'] },
            @ajax_worker_pids );
        @legacy_web_pids =
          $drop_unproven_live->( { kind => 'serve' }, @legacy_web_pids );
        my $win_snapshot = $self->_identity_snapshot(
            grep { defined $_ } ( $pid, @listener_pids, @ajax_worker_pids, @legacy_web_pids ) );
        my $win_unchanged = sub {
            my $kind = shift;
            return $self->_identity_unchanged( $win_snapshot, @_, { kind => $kind } );
        };
        @listener_terms = grep {
            my $term = $_;
            grep { defined $_ && $_ == $term } @listener_pids
        } @listener_terms;
        # Issue 695: family proof captured while the serve
        # still stands, before any signal can end it.
        my @captured_family = $self->_capture_proven_serve_family(
            [ $pid, @listener_pids, @legacy_web_pids ], $win_snapshot,
            [ $pid, @listener_pids, @ajax_worker_pids, @legacy_web_pids ],
            \@unprovable_family, \%unprovable_family_tokens );
        $send_checked->( 'TERM', 'regate-at-TERM:serve', $pid ) if $pid;
        $send_checked->( 'TERM', 'regate-at-TERM:serve', @listener_terms )
          if @listener_terms;
        $send_checked->( 'TERM', 'regate-at-TERM:ajax', @ajax_worker_pids )
          if @ajax_worker_pids;
        $send_checked->( 'TERM', 'regate-at-TERM:serve', @legacy_web_pids )
          if @legacy_web_pids;
        $send_checked->( 'TERM', 'gate-bound-descent', @captured_family )
          if @captured_family;
        # Issue 343, arm one: the shutdown wait is the web
        # pid's teardown bound - it polls until the shutdown
        # completes or ten seconds of polling have passed,
        # and only then does the KILL below touch the web
        # pid, so the companion teardown the TERM triggered
        # inside the web process gets its bound first.
        my $shutdown_deadline = $self->_runtime_monotonic_now + 10;
        while ( $self->_wait_for_windows_web_shutdown( $pid, $port, \@listener_pids, !$port_from_record, $host ) ) {
            last if _stop_deadline_spent();
            my $remaining = $shutdown_deadline - $self->_runtime_monotonic_now;
            last if $remaining <= 0;
            my $interval = $self->_runtime_poll_interval;
            $interval = $remaining if $interval > $remaining;
            _charged_sleep $interval, \&sleep;
        }
        my @win_killed;
        my @win_root = $pid && kill( 0, $pid ) ? $win_unchanged->( 'serve', $pid ) : ();
        $send_checked->( 'KILL', 'token-exact-unchanged', @win_root ) if @win_root;
        push @win_killed, @win_root;
        my @still_listening = grep { kill 0, $_ } @listener_pids;
        my @win_listeners = $win_unchanged->( 'serve', @still_listening );
        $send_checked->( 'KILL', 'token-exact-unchanged', @win_listeners ) if @win_listeners;
        push @win_killed, @win_listeners;
        my @lingering_ajax = $win_unchanged->( 'ajax', grep { $self->_pid_is_running($_) } @ajax_worker_pids );
        $send_checked->( 'KILL', 'token-exact-unchanged', @lingering_ajax ) if @lingering_ajax;
        push @win_killed, @lingering_ajax;
        my @lingering_legacy = $win_unchanged->( 'serve', grep { $self->_pid_is_running($_) } @legacy_web_pids );
        $send_checked->( 'KILL', 'token-exact-unchanged', @lingering_legacy ) if @lingering_legacy;
        push @win_killed, @lingering_legacy;
        # Issue 695: captured members still standing take
        # the KILL only on the exact captured token, one
        # pid at a time so one denied send ends nobody
        # else's ladder; a moved identity takes no KILL
        # and stands named in the cleanup judgement.
        my @family_standing_win =
          grep { $self->_pid_is_running($_) } @captured_family;
        my @family_unchanged = @family_standing_win
          ? $win_unchanged->( 'serve', @family_standing_win ) : ();
        my %family_unchanged = map { $_ => 1 } @family_unchanged;
        push @identity_moved_family,
          grep { !$family_unchanged{$_} } @family_standing_win;
        $send_checked->( 'KILL', 'token-exact-unchanged', $_ )
          for @family_unchanged;
        push @win_killed, @family_unchanged;
        $kill_confirmation_failed = !$self->_wait_for_web_kill_confirmation( $win_snapshot, @win_killed );
        # Finding 4912894298: on a configuration-only port
        # the release waits judge the proven listeners, not
        # the port number alone; on a recorded port the
        # established port wait stands.
        my @late_escalated_win;
        my $port_released = !$port ? 1
          : $port_from_record ? $self->_wait_for_port_release( $port, $host )
          : $self->_wait_for_windows_proven_port_release( $port, $host );
        if ( $port && !$port_released ) {
            my @late_listeners = grep { kill 0, $_ } $self->_listener_pids_for_port($port);
            # Issue 384, third CodeRabbit round, finding
            # 4911214144: on a port the record named, the
            # listeners are the recorded serve's own, as in
            # the POSIX branch. On a port taken from the
            # configuration alone, a listener found by the
            # number alone is not this stop's to kill: only
            # the recorded pid, the recorded listeners, or a
            # process the managed-web proofs identify may be
            # signalled here.
            my @win_late = $self->_escalate_proven_pids(
                \@late_listeners, $win_snapshot,
                [ $pid, @listener_pids, @ajax_worker_pids, @legacy_web_pids ] );
            push @late_escalated_win, @win_late;
            if ($port_from_record) {
                my %own = map { $_ => 1 } @win_late;
                push @unproven_recorded,
                  grep { !$own{$_} } @late_listeners;
            }
            if ($port_from_record) {
                $self->_wait_for_port_release( $port, $host );
            }
            else {
                $self->_wait_for_windows_proven_port_release( $port, $host );
            }
        }
        # Issue 619: the family census is this branch's too,
        # not POSIX alone. The CIM listing carries no group,
        # but a Windows child keeps naming its parent after
        # the parent ends, so descent still finds a refused
        # or tokenless descendant; proven members take the
        # same exact-pid ladder, unprovable ones stand in
        # the cleanup judgement named and retained.
        my ( $win_family, $win_unprovable, $win_incomplete ) =
          $self->_complete_serve_family(
            [ $pid, @listener_pids, @legacy_web_pids, @late_escalated_win ],
            $win_snapshot,
            [ $pid, @listener_pids, @ajax_worker_pids, @legacy_web_pids,
              @late_escalated_win, @captured_family ],

            # A token in the snapshot is a CIM listing this
            # stop already read, so a census listing that
            # fails now was lost, never absent by platform.
            ( grep { defined $_ } values %{$win_snapshot} ) ? 1 : 0,
            \%unprovable_family_tokens );
        push @unprovable_family, @{$win_unprovable};
        $family_incomplete = $win_incomplete;
        # The POSIX branch below reaps the stopped children so a later
        # liveness check sees them gone; the Windows branch never did.
        # On Windows an exited GoRoutine child stays in the spawn
        # registry until it is reaped, and process_running reports
        # registry membership, so an unreaped listener still read as
        # running after stop_web (build #261 failed t/09 test 348 on
        # Windows; micro t/989 proved the child was dead and only the
        # registry entry survived). Mirror the reap here.
        $self->_reap_child_processes( $pid, @listener_pids, @legacy_web_pids, @ajax_worker_pids, @captured_family, @{$win_family} );
        $ajax_trees_standing = !$self->_terminate_recorded_ajax_trees;
        my $win_clean = $cleanup_unless_standing->(
            $win_snapshot, $pid, @listener_pids, @ajax_worker_pids,
            @legacy_web_pids, @late_escalated_win, @captured_family,
            @{$win_family} );
        # Issue 479 hostile eight: the cleanup judgement is
        # the stop's verdict, not bookkeeping beside it. A
        # generation standing through TERM and KILL, an
        # unproven holder of the recorded port, or a pid
        # dropped standing retains the record above and
        # returns no stopped pid here - returning it reported
        # a stopped serve over a live one, and every caller
        # above (stop_target, restart) believed it. Left
        # standing is 0, never the undef a clean down-already
        # stop returns (the contract above stop_web).
        my $win_cleanup_failed = defined $win_clean
          && !ref($win_clean) && $win_clean eq 'cleanup_failed';
        my $win_confirmed = $win_clean && !$win_cleanup_failed && !$kill_confirmation_failed
          && !$self->{_stop_kill_confirmation_failed};
        my $win_result = $win_cleanup_failed
          ? 'cleanup_failed'
          : $self->_web_stop_result( $pid, $win_confirmed );
        $self->_progress_emit(
            $progress,
            {
                task_id => 'stop_web',
                status  => $win_confirmed && !$identity_census_error ? 'done' : 'failed',
                label   => 'Stop dashboard web service',
            }
        );
        return $finish_stop->( $win_confirmed, $win_result );
    }

    # Issue 384, sixth CodeRabbit round, finding
    # 4915492907: the generations this burst is about to
    # signal are captured from one listing first, so the
    # late-generation watch below can be seeded with the
    # generation each TERM went to - the pid with its start
    # ticks - and not with the bare pid, whose next holder
    # may be a different serve entirely.
    my $term_rows = $self->_proc_tree_rows;
    my %term_ticks = $term_rows
      ? map { $_->{pid} => $_->{ticks} } @$term_rows
      : ();
    # Issue 479 F2: where procfs is absent that listing is
    # empty, so a pid's generation (its creation epoch) is
    # captured here, before its TERM, for every pid the
    # listing did not name - a KILL recheck with no token
    # fell back to the marker, and a pid recycled in the
    # grace, marker and all, took the KILL.
    # Captured after the TERM gate, never from the listing
    # above alone: that listing predates this stop's scans,
    # so its token for a pid recycled since would be the
    # dead generation's - or the stranger's. A fresh read
    # that gives no token leaves any earlier one standing.
    my $capture_generation = sub {
        my @wanted = grep { defined $_ && /^\d+$/ } @_;
        return if !@wanted;
        my $snapshot = $self->_identity_snapshot(@wanted);
        for my $wanted (@wanted) {
            $term_ticks{$wanted} = $snapshot->{$wanted}
              if defined $snapshot->{$wanted} || !exists $term_ticks{$wanted};
        }
    };
    ( $pid, @listener_pids ) = $drop_unproven_live->( $pid, @listener_pids );
    $capture_generation->( $pid, @listener_pids );
    # Capture the recorded serve's family while its parent
    # still stands. TERM can orphan a child before the final
    # census; keep every refused member and its token for the
    # cleanup verdict, and let the family gate end only
    # generations it proves.
    my ( $early_family, $early_unprovable, $early_incomplete ) =
      $self->_complete_serve_family(
        [ $pid, @listener_pids ], \%term_ticks,
        [ $pid, @listener_pids ], $term_rows ? 1 : 0,
        \%unprovable_family_tokens,
      );
    push @unprovable_family, @{$early_unprovable};
    $family_incomplete ||= $early_incomplete;
    # Issue 343, CodeRabbit finding 4903465772, adjudicated
    # accepted with the widened scope: the TERM burst is
    # deduplicated across all three of its routes, so one
    # stop delivers exactly one TERM to any process it
    # reaches by more than one route. The saved master
    # ordinarily stands in the listener list too (it bound
    # the port), and the title-pattern send names it a
    # third time; a duplicate TERM despatched after the
    # master has entered its close teardown trips the
    # teardown's escape hatch and cuts the teardown short.
    # The escape stays for a separate, later signal.
    $send_checked->( 'TERM', 'regate-at-TERM:serve', $pid ) if $pid;
    my %term_sent;
    $term_sent{$pid} = 1 if $pid;
    my @listener_terms =
      grep { !$term_sent{$_}++ } @listener_pids;
    $send_checked->( 'TERM', 'regate-at-TERM:serve', @listener_terms )
      if @listener_terms;
    # Issue 479: the titled sweep is enumerated from the
    # process table and scoped to this stop's port, never a
    # box-wide pkill by title prefix. Enumeration also sees
    # the adopted title a qemu guest carries in its argv,
    # which the anchored pkill pattern never matched. The
    # burst dedup above binds it: a master already TERMd by
    # pid or listener route takes no second TERM here. The
    # pids this sweep alone reaches are kept for the wait,
    # the teardown bound and the KILL step below: a titled
    # generation the record no longer names and no listener
    # row lists is still this stop's serve, and a
    # TERM-resistant one must not survive a stop that
    # reported success (issue 479).
    my @titled_web_pids;
    if ($sweep_port) {
        for my $proc ( $self->_find_web_processes ) {
            next if $proc->{args} !~ /^d2 web:/;
            next if $term_sent{ $proc->{pid} }++;
            if ( !$self->_web_process_for_port( $proc, $sweep_port ) ) {
                # Issue 479 F7: unproven is named, never
                # silently left - a titled generation on
                # this port with no own marker and no
                # validated record is this stop's survivor.
                # Issue 619: named is not finished either.
                # On a port the record named it stands in
                # the cleanup judgement with every other
                # dropped holder, record retained; a
                # configuration-only port keeps the warning
                # alone, as its unproven listeners do.
                if ( $self->_titled_web_candidate_for_port( $proc, $sweep_port ) ) {

                    # Hostile two: the titled twin of the
                    # family judgement. A neighbour's titled
                    # generation on this port is proven
                    # foreign by its marker, not unproven by
                    # its title, and blocks nothing.
                    if ( $self->_positively_foreign_pid( $proc->{pid} ) ) {
                        warn "d2 stop: titled pid $proc->{pid} on port "
                          . "$sweep_port is another runtime's own "
                          . "process; left alone\n";
                    }
                    else {
                        warn "d2 stop: titled pid $proc->{pid} on port "
                          . "$sweep_port is unproven (no own marker, no "
                          . "validated record); left standing\n";
                        push @dropped_at_term, $proc->{pid}
                          if $port_from_record;
                    }
                }
                next;
            }
            next
              if !$drop_unproven_live->( { kind => 'serve' }, $proc->{pid} );
            $capture_generation->( $proc->{pid} );
            $send_checked->( 'TERM', 'regate-at-TERM:serve', $proc->{pid} );
            push @titled_web_pids, $proc->{pid};
        }
    }
    # Issue 343, CodeRabbit finding 4903789167: the recorded
    # census is taken here, before the sweeps below can
    # signal a recorded worker, so each record's tree is
    # retained in its record while the worker still stands
    # to anchor the walk. The census signals nothing; the
    # cash-out at the end of this stop is kept, for spawns
    # that land after the census.
    $self->_census_recorded_ajax_trees;
    my @ajax_workers = $self->_managed_ajax_processes;
    my @ajax_worker_pids = $drop_unproven_live->(
        { kind => 'ajax', ancestor_kinds => ['serve'] },
        map { $_->{pid} } @ajax_workers );
    $capture_generation->(@ajax_worker_pids);
    $send_checked->( 'TERM', 'regate-at-TERM:ajax', @ajax_worker_pids );
    my %ajax_termed = map { $_ => 1 } @ajax_worker_pids;
    my @legacy_web_pids = $drop_unproven_live->( { kind => 'serve' },
        map { $_->{pid} } $self->_find_legacy_web_processes( undef, $sweep_port ) );
    $capture_generation->(@legacy_web_pids);
    $send_checked->( 'TERM', 'regate-at-TERM:serve', @legacy_web_pids );
    my $watch_ajax_workers = @ajax_worker_pids ? 1 : 0;
    for ( 1 .. 5 ) {
        if ($watch_ajax_workers) {
            @ajax_workers = $self->_managed_ajax_processes;
            @ajax_worker_pids = map { $_->{pid} } @ajax_workers;
            # Issue 479: a worker first read in the wait was
            # born during this stop. It takes its own TERM,
            # generation captured first, and the wait and
            # teardown bound below are its grace - never a
            # KILL read straight out of the wait with no
            # TERM before it. Only TERMd workers reach the
            # KILL step.
            my @born = $drop_unproven_live->(
                { kind => 'ajax', ancestor_kinds => ['serve'] },
                grep { !$ajax_termed{$_} } @ajax_worker_pids );
            if (@born) {
                $capture_generation->(@born);
                $send_checked->( 'TERM', 'regate-at-TERM:ajax', @born );
                $ajax_termed{$_} = 1 for @born;
            }
        }
        last if !$self->_wait_for_unix_web_shutdown(
            pid           => $pid,
            listener_pids => \@listener_pids,
            ajax_pids     => \@ajax_worker_pids,
            legacy_pids   => \@legacy_web_pids,
            titled_pids   => \@titled_web_pids,
        );
        _charged_sleep $self->_runtime_poll_interval;
    }

    # The bound's return is advisory here: this path takes a
    # fresh identity census below, escalates only unchanged
    # proven survivors, and reports the final standing set.
    $self->_wait_for_web_teardown_bound( $pid, @titled_web_pids );
    # Issue 479: identity rechecked before KILL - the same
    # generation the TERM went to, ticks exact where they
    # were read, own proof still standing where they were not.
    my $unchanged = sub {
        my $kind = shift;
        return $self->_identity_unchanged( \%term_ticks, @_, { kind => $kind } );
    };
    my @posix_killed;
    my @posix_root = $pid && $self->_pid_is_running($pid) ? $unchanged->( 'serve', $pid ) : ();
    $send_checked->( 'KILL', 'token-exact-unchanged', @posix_root ) if @posix_root;
    push @posix_killed, @posix_root;
    my @posix_ajax = $unchanged->( 'ajax', grep { $ajax_termed{$_} } @ajax_worker_pids );
    $send_checked->( 'KILL', 'token-exact-unchanged', @posix_ajax ) if @posix_ajax;
    push @posix_killed, @posix_ajax;
    my @still_listening = grep { kill 0, $_ } @listener_pids;
    my @posix_listeners = $unchanged->( 'serve', @still_listening );
    $send_checked->( 'KILL', 'token-exact-unchanged', @posix_listeners ) if @posix_listeners;
    push @posix_killed, @posix_listeners;
    my @posix_legacy = $unchanged->( 'serve', grep { $self->_pid_is_running($_) } @legacy_web_pids );
    $send_checked->( 'KILL', 'token-exact-unchanged', @posix_legacy ) if @posix_legacy;
    push @posix_killed, @posix_legacy;
    my @posix_titled = $unchanged->( 'serve', grep { $self->_pid_is_running($_) } @titled_web_pids );
    $send_checked->( 'KILL', 'token-exact-unchanged', @posix_titled ) if @posix_titled;
    push @posix_killed, @posix_titled;
    $kill_confirmation_failed = !$self->_wait_for_web_kill_confirmation( \%term_ticks, @posix_killed );
    my $released = $self->_wait_for_port_release( $port, $host );
    my @late_escalated;
    if ( !$released && $port ) {
        my @late_listeners = grep { kill 0, $_ } $self->_listener_pids_for_port($port);
        # On a port the record named, the listeners are the
        # recorded serve's own (the established discipline).
        # On a port taken from the configuration alone, the
        # same ownership gate as the adoption applies
        # (finding 4909684017): a foreign service that holds
        # or takes the number during the stop is not this
        # stop's to kill.
        my @late_all = @late_listeners;
        @late_listeners = $self->_proven_serve_listeners( $port, \@late_listeners );
        if ($port_from_record) {
            my %own = map { $_ => 1 } @late_listeners;
            push @unproven_recorded, grep { !$own{$_} } @late_all;
        }
        @late_escalated = $self->_escalate_proven_pids(
            \@late_listeners, \%term_ticks,
            [ $pid, @listener_pids, @titled_web_pids, @ajax_worker_pids,
              @legacy_web_pids ] );
        $self->_reap_child_processes(@late_listeners);
        $self->_wait_for_port_release( $port, $host );
    }
    $self->_reap_child_processes( $pid, @listener_pids, @legacy_web_pids, @ajax_worker_pids, @titled_web_pids );

    # Issue 384: the teardown above stops the generation
    # this stop read at entry. A serve that is still staging
    # when the stop lands can stage its next generation
    # behind the teardown and hold the ports under a stop
    # that already reported success, so the stop watches
    # for a late generation before it completes. The pids
    # the teardown already sent a TERM are named here so
    # the watch never delivers a second one (issue 343's
    # one-TERM rule binds the watch as it binds the burst).
    # The entry read also says whether the serve stood in
    # transition - listeners standing with no live master
    # among them, or a start already in flight - and a
    # transition earns the watch a minimum window, since a
    # first clear poll inside a staging window is the gap
    # the next generation binds through.
    my $in_transition = 0;
    if (@listener_pids) {
        $in_transition = 1 if !$pid || !grep { $_ == $pid } @listener_pids;
    }
    if ( !$in_transition && $port ) {
        $in_transition = 1 if $self->_web_start_processes_for_port($port);
    }
    # The configured port adopted empty (finding
    # 4911214159, in the adoption above) is a transition of
    # the same kind: nothing stands yet, and a start in
    # its pre-helper window is indistinguishable from a
    # serve that is simply down until it titles or binds.
    $in_transition = 1 if $configured_port_empty;
    my @term_seeds = map { [ $_, $term_ticks{$_} ] }
      grep { defined $_ }
      ( $pid, @listener_pids, @titled_web_pids, @legacy_web_pids, @late_escalated );
    my $watch_generations =
      $self->_stop_web_late_generations( $port, \@term_seeds, $in_transition,
        $term_rows ? 1 : 0 ) || {};
    $watch_generations = {} if ref $watch_generations ne 'HASH';
    for my $watch_pid ( keys %{$watch_generations} ) {
        $term_ticks{$watch_pid} = $watch_generations->{$watch_pid}
          if defined $watch_generations->{$watch_pid}
          || !exists $term_ticks{$watch_pid};
    }

    # Issue 619: the stopped generations' family whole,
    # after the watch so a late generation's members stand
    # in the same census - late-born, orphaned,
    # TERM-ignoring and refused proven members reached on
    # the established ladder, or named by the cleanup
    # judgement below with the record retained.
    my ( $family_members, $family_unprovable, $census_incomplete ) =
      $self->_complete_serve_family(
        [ $pid, @listener_pids, @titled_web_pids, @legacy_web_pids,
          @late_escalated, keys %{$watch_generations} ],
        \%term_ticks,
        [ $pid, @listener_pids, @titled_web_pids, @ajax_worker_pids,
          @legacy_web_pids, @late_escalated, keys %{$watch_generations} ],

        # The TERM listing is this stop's own proof a
        # listing stood: one that fails at the census after
        # it was lost mid-operation, and only a stop that
        # never had one keeps the macOS loud limit.
        $term_rows ? 1 : 0,
        \%unprovable_family_tokens );
    my @family_members = @{$family_members};
    push @unprovable_family, @{$family_unprovable};
    $family_incomplete = $self->_retain_web_family_incomplete(
        $family_incomplete, $census_incomplete, $self->{_late_watch_listing_lost} );
    warn "d2 stop: process listing lost in the late-generation watch, "
      . "so a generation staging behind the teardown was never judged; "
      . "record retained\n"
      if $self->{_late_watch_listing_lost};

    # Issue 343, record arm: the recorded Ajax trees are
    # terminated here, after the web pid is down so no new
    # spawn can land behind the teardown's back, with the
    # validated record reach beside the title and marker
    # finders above.
    $ajax_trees_standing = !$self->_terminate_recorded_ajax_trees;

    # Issue 479: the late escalated generations stand in
    # the cleanup judgement too - a proven late listener
    # standing through TERM and KILL retains its record.
    my $family_cleanup_members = $self->_merge_web_family_cleanup_members(
        $early_family, \@family_members );
    my $clean = $cleanup_unless_standing->( \%term_ticks,
        $pid, @listener_pids, @titled_web_pids, @ajax_worker_pids,
        @legacy_web_pids, @late_escalated, keys %{$watch_generations},
        @{$family_cleanup_members} );
    # Issue 479 hostile eight: as the Windows branch - a
    # stop that left a generation standing returns no
    # stopped pid, whatever it signalled, and says which
    # not: 0 left standing, undef clean with no named pid.
    my $cleanup_failed = defined $clean && !ref($clean) && $clean eq 'cleanup_failed';
    my $cleanup_confirmed = $clean && !$cleanup_failed && !$kill_confirmation_failed
      && !$self->{_stop_kill_confirmation_failed};
    my $stop_result = $cleanup_failed
      ? 'cleanup_failed'
      : $self->_web_stop_result( $pid, $cleanup_confirmed );
    $self->_progress_emit(
        $progress,
        {
            task_id => 'stop_web',
            status  => $cleanup_confirmed && !$identity_census_error ? 'done' : 'failed',
            label   => 'Stop dashboard web service',
        }
    );
    return $finish_stop->( $cleanup_confirmed, $stop_result );
}

# _merge_web_family_cleanup_members($early, $final)
# Keeps proven descendants from the initial family census in the final stop
# verdict, including descendants that were reparented before the later census.
# Input: array references of pids proven by the early and final censuses.
# Output: array reference of unique positive numeric pids in first-seen order.
sub _merge_web_family_cleanup_members {
    my ( $self, $early, $final ) = @_;
    my %seen;
    my @members = grep {
        defined $_ && /^\d+$/ && $_ > 1 && !$seen{$_}++
    } ( @{ ref $early eq 'ARRAY' ? $early : [] },
        @{ ref $final eq 'ARRAY' ? $final : [] } );
    return \@members;
}

# _retain_web_family_incomplete($prior, $census, $listing_lost)
# Preserves any earlier incomplete family census while adding the final census
# and late-watch listing outcome to the stop verdict.
# Input: prior incomplete flag, final census incomplete flag, and late-watch
#        listing-lost flag.
# Output: boolean incomplete flag.
sub _retain_web_family_incomplete {
    my ( $self, $prior, $census, $listing_lost ) = @_;
    return ( $prior || $census || $listing_lost ) ? 1 : 0;
}

# _web_stop_result($pid, $cleanup_confirmed)
# Converts stop cleanup and post-KILL confirmation into stop_web's public
# result, preserving the contract that zero means a survivor remains.
# Input: candidate process id and cleanup confirmation boolean.
# Output: numeric process id for confirmed stop, or zero for left standing.
sub _web_stop_result {
    my ( $self, $pid, $cleanup_confirmed ) = @_;
    return 0 if !$cleanup_confirmed || $self->{_stop_kill_confirmation_failed};
    return _numeric_pid($pid);
}

# _cli_serve_options($arguments)
# Issue 479: the port and host a starter named, read the way
# the CLI reads them. The serve options are Getopt::Long
# host=s and port=i with its defaults, verified against
# Getopt::Long itself: case-insensitive, unique abbreviations
# (-p, --po, -h), one or two dashes, space or equals form,
# the last value winning, and a standalone -- ending option
# parsing so a --port behind it is a positional the CLI never
# reads. -p7911 is an unknown option to the CLI, so it is not
# read here either. Quoted Windows tokens are tolerated.
# Input: argument string after the command (or a whole line).
# Output: hash reference with port and host, either possibly
# undefined.
sub _cli_serve_options {
    my ($arguments) = @_;
    my $text = defined $arguments ? $arguments : '';
    $text =~ s/(?:\A|\s)"?--"?(?:\s.*)?\z//s;
    my %found;
    my @ports = $text =~ /(?:^|\s)"?--?p(?:o(?:r(?:t)?)?)?(?:"?\s+"?|="?|")(\d+)(?="?(?:\s|$))/gi;
    $found{port} = $ports[-1] + 0 if @ports;
    my @hosts = $text =~ /(?:^|\s)"?--?h(?:o(?:s(?:t)?)?)?(?:"?\s+"?|="?|")([^\s"]+)"?(?=\s|$)/gi;
    $found{host} = $hosts[-1] if @hosts;
    return \%found;
}

# _serve_host_contends($host)
# Issue 479: whether a named host can be this runtime's,
# judged only after identity is proven. A different
# specific address is refused even proven own; a wildcard
# on either side contends only for a proven process, and
# no host named is taken only with proof.
# Input: host string or undef.
# Output: boolean.
sub _serve_host_contends {
    my ( $self, $host ) = @_;
    return 1 if !defined $host || $host eq '';
    my $configured = $self->_configured_web_host;
    return 1 if !defined $configured || $configured eq '';
    my %wildcard = map { $_ => 1 } qw(0.0.0.0 :: *);
    return 1 if $wildcard{$host} || $wildcard{$configured};
    return $host eq $configured ? 1 : 0;
}

# _dashboard_executable_shape($args)
# Issue 479: the one tokeniser both web matchers judge by -
# the starter scan and the name sweeps - so a shape one sees
# the other sees alike. Ps args are space-joined, so a space
# may stand only inside a path component, never before a
# slash and never before a flag: that is what lets a spaced
# home be read whole. RESIDUAL, stated truly (issue 479): a
# space-joined ps line is ambiguous in principle. A line
# whose dashboard words are another program's arguments can
# be byte-identical to a spaced-home serve, and no reading
# of the joined string settles it; only a marker, start
# ticks, or an OS exe/NUL-cmdline read proves identity.
# This shape is therefore candidacy, never proof, and an
# unmarked legacy process is discovered and named, and
# may survive a stop reported, but is never signalled:
# only an own marker or a validated record claims it. The head is an optional interpreter
# whose basename is perl itself, versioned or .exe as the
# host names it - never a token merely containing perl, so
# perlcritic and perldoc over dashboard words are another
# program, and a perl-named head that is not perl refuses
# the line whole, since the direct spaced-path reading
# would otherwise take '/usr/bin/perldoc bin' for one spaced
# component of the dashboard path - then perl flags only.
# An -I whose plain token
# already leaves the dashboard executable standing ends at
# that token, so an absolute -I never swallows a relative
# executable into a spaced component; a spaced -I path is
# read whole only where the plain reading leaves no
# executable. An -e or -E in flag position rejects the line
# outright, because the script is the program being run and
# everything after it is its @ARGV, however dashboard-shaped:
# -l and -0 take octal digits only, so an -e behind them in
# one cluster (-lesleep(99)) is still the script, while an e
# inside an argument-taking flag's value is that value. Then
# the dashboard executable and its command, with the serve
# subcommands that are not a serve - logs and workers -
# refused here, in the shared judging, so the late watch and
# the name sweeps refuse them alike. No .* stands before the
# executable, so an editor, a grep, a shell or tracing
# wrapper never qualifies. The dd/serve script form carries
# the command in the executable's own name; a bare
# developer-dashboard is the rewritten title.
# Input: process argument string.
# Output: executable name, command, remaining arguments and
# a bare flag, or an empty list when the line is not a
# dashboard executable shape.
sub _dashboard_executable_shape {
    my ($args) = @_;
    return () if !defined $args;
    $args =~ s/\A\s+//;
    # Windows CommandLine quotes spaced paths; the quoted and
    # unquoted forms must judge alike, so quotes are dropped
    # and the spaced-component rules below do the work.
    $args =~ tr/"//d;
    my $component  = qr{[^\/\s]+(?: +[^\/\s-][^\/\s]*)*};
    my $spaced_dir = qr{\/(?:$component\/)*};
    my $win_dir    = qr{[A-Za-z]:\\(?:[^\\\s]+(?: +[^\\\s-][^\\\s]*)*\\)*};
    my $perl_name  = qr{perl(?:\d+(?:\.\d+)*)?(?:\.exe)?}i;
    if ( $args =~ /\A(?:\S+\/env\s+)?(\S+)/ ) {
        my ($head) = $1 =~ /([^\\\/]+)\z/;
        return () if $head =~ /perl/i && $head !~ /\A$perl_name\z/;
    }
    my $executable_shape = sub {
        my ($line) = @_;
        return ()
          if $line !~
/\A($spaced_dir|$win_dir|\S*[\\\/])?(dd[\\\/]serve|d2|_dashboard-core|developer-dashboard)(?:\s+(.*))?\z/s;
        my ( $prefix, $executable, $rest ) = ( $1, $2, defined $3 ? $3 : '' );
        my ( $command, $arguments, $bare );
        if ( $executable =~ /\Add[\\\/]serve\z/ ) {
            ( $executable, $command, $arguments, $bare ) = ( 'dd/serve', 'serve', $rest, 0 );
        }
        else {
            return ()
              if $rest !~
              /\A(serve|web-foreground|web-ssl-backend-foreground)(?:\s+(.*))?\z/s;
            ( $command, $arguments, $bare ) =
              ( $1, defined $2 ? $2 : '', defined $prefix ? 0 : 1 );
        }
        return () if $command eq 'serve' && $arguments =~ /\A(?:logs|workers)(?:\s|\z)/;
        return ( $executable, $command, $arguments, $bare );
    };
    my @candidates;
    if ( $args =~ /\A(?:\S+\/env\s+)?(?:${spaced_dir}$perl_name|${win_dir}$perl_name|(?:\S*[\\\/])?$perl_name)\s+(.*)\z/si ) {
        push @candidates, [ 1, $1 ];
    }
    push @candidates, [ 0, $args ];
    for my $candidate (@candidates) {
        my ( $interpreted, $line ) = @$candidate;
        my $rejected = 0;
        while ( $interpreted && $line =~ /\A-/ ) {
            if ( $line =~ /\A--\s+(.*)\z/s ) { $line = $1; last; }
            if ( $line =~ /\A-I\s*\S+(?:\s+(.*))?\z/s ) {
                my $plain_after = defined $1 ? $1 : '';
                # A spaced -I path ends where the next flag or
                # the executable begins, but a greedy spaced
                # reading swallows a relative executable into
                # its last component ('-I/home/My Home/lib
                # bin/d2 serve' read 'lib bin' as one
                # component). Try every split, shortest -I
                # first, and take the first whose remainder is
                # a flag or a dashboard executable; the -I part
                # may carry no flag token and no space before a
                # slash.
                my $chosen;
                if ( (() = $executable_shape->($plain_after)) || $plain_after =~ /\A-/ ) {
                    $chosen = $plain_after;
                }
                else {
                    my $whole = $line;
                    $whole =~ s/\A-I\s*//;
                    my @splits;
                    while ( $whole =~ /\s+/g ) {
                        push @splits,
                          [ substr( $whole, 0, $-[0] ), substr( $whole, $+[0] ) ];
                    }
                    for my $split (@splits) {
                        my ( $path, $after ) = @$split;
                        next if $path =~ /(?:\A|\s)-/;
                        next if $path =~ /\s[\/\\]/;
                        if ( $after =~ /\A-/ || (() = $executable_shape->($after)) ) {
                            $chosen = $after;
                            last;
                        }
                    }
                }
                $line = defined $chosen ? $chosen : $plain_after;
                next;
            }
            if ( $line !~ /\A-(\S+)(?:\s+(.*))?\z/s ) { $rejected = 1; last; }
            my ( $cluster, $after ) = ( $1, defined $2 ? $2 : '' );
            my @chars = split //, $cluster;
            for ( my $i = 0; $i < @chars; $i++ ) {
                my $char = $chars[$i];
                if ( $char eq 'e' || $char eq 'E' ) { $rejected = 1; last; }
                if ( $char eq 'l' || $char eq '0' ) {
                    $i++ while $i + 1 < @chars && $chars[ $i + 1 ] =~ /[0-7]/;
                    next;
                }
                last if $char =~ /[IMmFidDxC]/;
            }
            last if $rejected;
            $after =~ s/\A\S+(?:\s+|\z)// if $cluster =~ /\A[IMmFC]\z/;
            $line = $after;
        }
        next if $rejected;
        my @shape = $executable_shape->($line);
        return @shape if @shape;
    }
    return ();
}

# _web_start_processes_for_port($port)
# Finds the processes of a web start that is still in flight
# for one port: the serve command and its foreground helper,
# before either has become the standing serve. A start in
# flight is how a further generation of the serve can stage
# behind a stop that already tore down the generation it
# read (issue 384). The scan reads the process table
# directly rather than the web-process finder: a starting
# process rewrites its title as it boots (the helper path,
# then the program name, then the web title once it stands),
# and only the start shapes below are stable across those
# rewrites - the command word that follows the program's
# own name, with the port it is starting on.
# Input: port number.
# Output: list of process hash references.
sub _web_start_processes_for_port {
    my ( $self, $port ) = @_;
    return () if !defined $port || $port !~ /^\d+$/;
    my @found;
    for my $proc ( $self->_ps_processes ) {
        next if $proc->{pid} == $$;
        next if !$self->_proc_owned_by_current_user($proc);
        my $args = $proc->{args} || '';
        # The match is anchored on the executable being run
        # (fifth CodeRabbit round, finding 4912894304): the
        # dashboard executable or its rewritten title at the
        # head of the command line, behind at most an
        # interpreter and its flags. Dashboard words carried
        # as another program's arguments - an editor opened
        # on a file named for the serve command is the staged
        # case - are not a start of the serve. The dd/serve
        # script form carries the command in the
        # executable's own name, with the options after it.
        # Issue 479, CodeRabbit 4970796823: an absolute
        # staged path may carry spaces inside its
        # components (a home path with a space). A space
        # can only stand inside a component, never before
        # a slash, so a second program or dashboard words
        # in another program's arguments still cannot be
        # read as the executable being run.
        my ( undef, $command, $rest ) = _dashboard_executable_shape($args);
        next if !defined $command;
        $rest = '' if !defined $rest;
        # The CLI's own option rules (finding 4912894318):
        # the port option takes its value in the space form
        # and the equals form alike. A repeated option
        # resolves to its LAST value, as the CLI's own
        # option resolution reads it (sixth CodeRabbit
        # round, finding 4915492876): a starter naming two
        # ports is starting on the second, and judging it
        # by the first would tear down a serve starting on
        # another port while the one for this port walks
        # past the scan.
        my $options = _cli_serve_options($rest);
        if ( defined $options->{port} ) {
            next if $options->{port} != $port;
            # Issue 479: a specific host that is not this
            # runtime's is a neighbour on the token road too,
            # exactly as on the titled road.
            next if !$self->_serve_host_contends( $options->{host} );

            # Issue 479, Hugo L1: a readable marker judges
            # the token road here as in the name sweeps - a
            # tokened neighbour is never torn down.
            next if !$self->_proven_own_pid( $proc->{pid}, kind => 'serve' );
        }
        elsif ( $command eq 'serve' ) {
            # Issue 384, third CodeRabbit round, finding
            # 4911214159, as ruled: a plain serve on the
            # configured default port carries no --port token
            # in its title during the interval before its
            # helper spawns. Its own published settings are
            # its startup identity: the serve wrote the
            # configured port the stop is watching before it
            # launched anything, so a serve-shaped process
            # whose remaining arguments are only the serve
            # command's own options is a starter for the
            # configured port. An explicit port override
            # always carries its token and is judged by it
            # above, never by the configuration.
            # Issue 479: the late watch claims only the
            # marked own starter, the same tokenless
            # judgement the name sweeps apply - a neighbour
            # on the configured port alone is never torn
            # down in a stop's watch window.
            next if !$self->_tokenless_own_starter( $proc, $port );
            next if $rest !~ /\A(?:\s*--?(?:host|port|workers)(?:\s+|=)\S+|\s*--?(?:ssl|no-ssl|editor|no-editor|endit|no-endit|indicator|no-indicator|indicators|no-indicators|foreground|no-foreground))*\s*\z/;
        }
        else {
            next;
        }
        push @found, $proc;
    }
    return @found;
}

# _stop_web_late_generations($port, $already_termed, $in_transition)
# Issue 384: after the teardown in stop_web, watch the
# serve's port for the teardown bound. While a start of the
# serve is still in flight or a further generation stands
# on the port, tear that generation and its starter down:
# a fresh arrival takes a TERM, and one still standing two
# seconds of polling after its TERM takes a KILL, so the
# master's own teardown runs first as in the main stop.
# The watch ends when a poll finds neither a standing
# generation nor a start in flight, or when the bound
# expires. A stop with no start in flight and nothing
# standing pays one process scan and returns at once. A
# pid the main teardown already sent a TERM is seeded as
# termed long ago: the watch may KILL it if it still
# stands, but it never delivers a second TERM (issue 343).
# When the stop's entry read showed the serve in
# transition, one clear poll does not end the watch: the
# next generation binds seconds into the window, so the
# watch asks for two seconds of consecutive clear polls
# before it believes the port is done.
# Input: port number (or undef), an array reference of
# the main teardown's TERM history - each entry a
# [pid, start ticks] pair naming the generation the
# teardown signalled, or a bare pid where no generation
# could be captured - and a flag for whether the entry
# read showed a serve in transition.
# Output: true value.
sub _stop_web_late_generations {
    my ( $self, $port, $already_termed, $in_transition, $had_listing ) = @_;
    $self->{_late_watch_listing_lost} = 0;
    return {} if !defined $port || $port !~ /^\d+$/;
    my %watch_seen;
    my $waited       = 0;
    my $poll         = 0;
    my $needed_clear = $in_transition ? 20 : 1;
    my $clear        = 0;
    # Admission and TERM history are keyed by process
    # generation - the pid with the start ticks the listing
    # read when the process was admitted - never by the bare
    # pid (fifth CodeRabbit round, finding 4912894325): a
    # pid is recycled, and a replacement standing under an
    # admitted pid is a different process, owed a fresh
    # proof and a fresh TERM, not the earlier process's
    # history. The main teardown's history enters the same
    # way (sixth CodeRabbit round, finding 4915492907):
    # only a seed that names its generation - the pid with
    # the ticks the teardown captured as it signalled -
    # marks that generation as termed; a bare pid names no
    # generation, and a replacement that has reused the pid
    # since takes its own TERM and its own window, never
    # the earlier serve's overdue mark.
    my %termed_at;
    my %seed_term_at;
    my %seed_generation;
    my $generation_token = sub {
        my ($value) = @_;
        return undef if !defined $value;
        return $value if $value =~ /\A(?:ticks|started):\d+\z/;
        return "ticks:$1" if $value =~ /\A(\d+)\z/;
        return $self->_identity_snapshot_key($value);
    };
    my $generation_snapshot = sub {
        my ($key) = @_;
        return undef if !defined $key;
        return "ticks=$1" if $key =~ /\Aticks:(\d+)\z/;
        return "started=$1" if $key =~ /\Astarted:(\d+)\z/;
        return undef;
    };
    for my $old ( @{ $already_termed || [] } ) {
        next if !defined $old;
        if ( ref $old eq 'ARRAY' ) {
            my ( $seed_pid, $seed_identity ) = @$old;
            next if !defined $seed_pid || $seed_pid !~ /^\d+$/;
            my $seed_key = $generation_token->($seed_identity);
            next if !defined $seed_key;
            $seed_term_at{"$seed_pid:$seed_key"} = -20;
            $seed_generation{$seed_pid} = $seed_key;
        }
    }
    # The generation last read with its ticks for each pid
    # in this watch. A census can lose a standing pid's
    # ticks mid-watch (sixth CodeRabbit round, finding
    # 4915492892): the pid then presents under a degraded
    # key, and that presentation is the known generation
    # continuing, not a new one - it takes no second TERM
    # and no KILL until a listing can distinguish the same
    # generation from a replacement again.
    my %known_key;
    # A generation admitted in any poll stays admitted while
    # the same generation stands: a starter the watch has
    # sent a TERM can die after its helper has spawned, and
    # the helper, reparented to init, would otherwise present
    # at the next poll as an unproven listener and be left
    # standing behind the stop. Admission is revalidated
    # against each poll's listing: an admitted pid counts
    # as present only while the listing shows that pid under
    # the admitted generation's ticks. Where no listing can
    # be read, admission carries on the pid alone, as before.
    # Admission is per generation and expires on proof of
    # going (eighth CodeRabbit round, finding 4916794773):
    # when a successor generation under an admitted pid is
    # itself proven on the census's serve evidence and
    # termed under its own key, the admission moves to the
    # successor's ticks - the earlier generation is proven
    # gone by the successor's standing - so the successor
    # keeps presenting under its own generation after its
    # starter evidence ends, as a renamed master does.
    my %admitted;
    while ( $waited < 10 ) {
        $poll++;
        # The starters are proven by their command shape, as
        # built. The standing listeners are held to the same
        # ownership gate as the configured-port adoption
        # (finding 4909684017): a foreign service that binds
        # the port during the watch is neither signalled nor
        # waited on - it is not a generation of this serve.
        my @listeners = $self->_listener_pids_for_port($port);
        my @standing  = $self->_proven_serve_listeners( $port, \@listeners );
        my @starters  = map { $_->{pid} } $self->_web_start_processes_for_port($port);
        my $rows      = $self->_proc_tree_rows;

        # Issue 619: a poll that cannot list, where this stop
        # or this watch already read a listing, is no clear
        # poll - a generation staging behind it was never
        # judged. A later listing that stands judges the
        # port whole again and clears the loss; no listing
        # from the first read keeps the platform limit. The
        # stop carries a loss still standing at the end into
        # its cleanup judgement.
        if ( defined $rows ) {
            $had_listing = 1;
            $self->{_late_watch_listing_lost} = 0;
        }
        elsif ($had_listing) {
            $self->{_late_watch_listing_lost} = 1;
        }
        my %ticks_of;
        if ($rows) {
            %ticks_of = map { $_->{pid} => $generation_token->( $_->{ticks} ) } @{$rows};
        }

        # Issue 479: no listing (macOS) left every generation
        # keyed pid:? and the overdue KILL went to the bare
        # number, whoever held it after the grace. The ps
        # creation token keys the generation where no listing
        # stands; where no token can be read at all the pid
        # takes its TERM on this poll's proof and no KILL.
        if ( !defined $rows ) {
            my $snapshot =
              $self->_identity_snapshot( @standing, @starters, @listeners,
                keys %admitted, keys %seed_generation );
            $ticks_of{$_} = $generation_token->( $snapshot->{$_} )
              for grep { defined $snapshot->{$_} } keys %$snapshot;
        }
        my $genkey = sub {
            my ($pid) = @_;
            my $ticks = $ticks_of{$pid};
            return defined $ticks ? "$pid:$ticks" : "$pid:?";
        };
        my %present;
        for my $pid ( @standing, @starters ) {
            $present{ $genkey->($pid) } = $pid;
        }
        for my $pid (@listeners) {
            next if !exists $admitted{$pid};
            if ( $rows || defined $admitted{$pid} ) {
                next if $rows && !exists $ticks_of{$pid};
                my $admitted_ticks = $admitted{$pid};
                next
                  if defined $admitted_ticks
                  && defined $ticks_of{$pid}
                  && $admitted_ticks ne $ticks_of{$pid};
            }
            $present{ $genkey->($pid) } = $pid;
        }
        # Issue 479, proof 1225: a generation this watch
        # admitted, or the main stop TERMd and seeded, is
        # present while that generation stands - token
        # exact, never a zombie - whatever it now presents
        # as. The staging helper titles itself before it
        # binds: once its starter is gone it is neither a
        # starter nor a web listener, and a watch that
        # presented only those read clear over it and let
        # it bind both ports behind the stop. A replacement
        # under the number carries other ticks and is never
        # presented on the earlier generation's admission.
        {
            my %row_of = $rows ? map { $_->{pid} => $_ } @{$rows} : ();
            for my $known ( \%admitted, \%seed_generation ) {
                for my $pid ( keys %{$known} ) {
                    my $ticks = $known->{$pid};
                    next if !defined $ticks;
                    if ($rows) {
                        my $row = $row_of{$pid} or next;
                        next if ( $row->{state} // '' ) eq 'Z';
                        next if !defined $ticks_of{$pid} || $ticks_of{$pid} ne $ticks;
                    }
                    else {
                        next
                          if !defined $ticks_of{$pid}
                          || $ticks_of{$pid} ne $ticks;
                    }
                    $present{"$pid:$ticks"} = $pid;
                }
            }
        }
        if ( @starters && $rows ) {
            # A starter's family is part of the generation:
            # the helper it spawned is this serve arriving,
            # before it holds the port or any state names it.
            my %children_of;
            my %row_of = map { $_->{pid} => $_ } @{$rows};
            for my $row ( @{$rows} ) {
                push @{ $children_of{ $row->{ppid} } }, $row->{pid};
            }
            for my $starter (@starters) {
                my @queue = ($starter);
                my %seen = ( $starter => 1 );
                while (@queue) {
                    my $p = shift @queue;
                    for my $kid ( @{ $children_of{$p} || [] } ) {
                        next if $seen{$kid}++;
                        # Issue 479 F5: ppid alone is a number,
                        # not a parent. Every hop binds as
                        # descent proof does - the kid started
                        # not before the process holding its
                        # parent pid, and another runtime's
                        # marker breaks the family there - so
                        # an older orphan naming a reused
                        # starter pid is never signalled.
                        next
                          if !$row_of{$p}
                          || !_started_not_before( $row_of{$kid}, $row_of{$p} );
                        my $kid_marker =
                          $self->_runtime_marker_judgement( { pid => $kid } );
                        next if defined $kid_marker && !$kid_marker;
                        push @queue, $kid;
                        $present{ $genkey->($kid) } = $kid;
                    }
                }
            }
        }
        $watch_seen{$_} = 1 for values %present;
        for my $pid ( values %present ) {
            next if !defined $ticks_of{$pid};
            $known_key{$pid} = $genkey->($pid);
            # Known admission ticks are never overwritten
            # (finding 4915492892): a poll that cannot read
            # the pid's ticks, or reads a replacement's,
            # does not rewrite the generation this watch
            # admitted it under.
            $admitted{$pid} = $ticks_of{$pid}
              if !defined $admitted{$pid};
        }
        if ( !%present ) {
            $clear++;
            last if $clear >= $needed_clear;
        }
        else {
            $clear = 0;
            my @fresh;
            for my $key ( keys %present ) {
                next if exists $termed_at{$key};
                if ( exists $seed_term_at{$key} ) {
                    $termed_at{$key} = delete $seed_term_at{$key};
                    # Admission is per generation (eighth
                    # CodeRabbit round, finding 4916794773):
                    # the generation the main stop termed is
                    # the admitted one under its own ticks.
                    my $seeded_pid = $present{$key};
                    $admitted{$seeded_pid} = $ticks_of{$seeded_pid}
                      if defined $ticks_of{$seeded_pid};
                    next;
                }
                # A degraded presentation of a pid whose
                # generation this watch knows is that
                # generation continuing (finding
                # 4915492892): no new TERM under the
                # degraded key.
                next
                  if $key =~ /:\?$/
                  && $known_key{ $present{$key} };
                push @fresh, $key;
            }
            if (@fresh) {
                my @fresh_pids = map { $present{$_} } @fresh;
                $self->_gated_signal( 'TERM',
                    $self->_checked_proof(
                        'gate-or-bound-descent-this-poll', @fresh_pids ),
                    @fresh_pids );
                $termed_at{$_} = $poll for @fresh;
                # The generation this watch has just termed
                # is admitted under its own ticks: the
                # earlier generation under the same pid is
                # proven gone by this one's standing in the
                # census, and its admission expires with it,
                # so the successor keeps presenting under
                # its own generation when its starter
                # evidence ends - a renamed master presents
                # as a listener only, and an admission frozen
                # at the earlier generation's ticks would
                # skip it and let the watch clear over a
                # live serve (finding 4916794773).
                for my $key (@fresh) {
                    my $fresh_pid = $present{$key};
                    $admitted{$fresh_pid} = $ticks_of{$fresh_pid}
                      if defined $ticks_of{$fresh_pid};
                }
            }
            # A pid:? generation takes no KILL: no token was
            # ever read for it, so nothing says the holder
            # after the grace is the generation TERMd.
            my @overdue =
              grep { $_ !~ /:\?$/
                  && defined $termed_at{$_}
                  && $termed_at{$_} < $poll - 20
                  && $self->_pid_is_running( $present{$_} ) }
              keys %present;
            if (@overdue) {
                my @overdue_pids = map { $present{$_} } @overdue;
                $self->_gated_signal( 'KILL',
                    $self->_checked_proof(
                        'generation-keyed-token-standing', @overdue_pids ),
                    @overdue_pids );
                $self->_reap_child_processes(@overdue_pids);
            }
        }
        _charged_sleep $self->_runtime_poll_interval;
        $waited += $self->_runtime_poll_interval;
    }

    # Issue 479: the generations this watch admitted, pid to
    # a packed identity snapshot (undef where no token could
    # be read), so the stop's cleanup judgement can consume a
    # valid snapshot without confusing it with this watch's
    # typed comparison key.
    return { map { $_ => $generation_snapshot->( $admitted{$_} ) } keys %watch_seen };
}

# _wait_for_web_teardown_bound(@pids)
# Issue 343, arm one: after the TERM, the control side gives
# the web process the named ten-second teardown bound to run
# its companion teardown and exit before any KILL touches
# the web pid. The TERM is the request; the teardown it
# triggers inside the web process is what terminates the
# spawned producer trees, and a KILL landing inside the
# bound would end the web process around them. A web pid
# that exits inside the bound is never KILLed; one still
# standing at the bound takes the KILL ladder as before.
# Issue 479: a titled generation the sweep alone reached is
# a web master on the same terms, so it stands inside the
# same bound, counted once for the whole set. The bound is
# bounded by a monotonic deadline, so slow polling cannot
# extend the wait beyond ten elapsed seconds.
# Input: web pids (undef entries ignored).
# Output: 1 where none stands, 0 where one stands past the bound.
sub _wait_for_web_teardown_bound {
    my ( $self, @pids ) = @_;
    @pids = grep { defined $_ && $_ =~ /^\d+$/ && $_ > 0 } @pids;
    return 1 if !@pids;
    my $deadline = $self->_runtime_monotonic_now + 10;
    while ( grep { $self->_pid_is_running($_) } @pids ) {
        last if _stop_deadline_spent();
        my $remaining = $deadline - $self->_runtime_monotonic_now;
        last if $remaining <= 0;
        my $interval = $self->_runtime_poll_interval;
        $interval = $remaining if $interval > $remaining;
        _charged_sleep $interval;
    }
    # Issue 618: the verdict is who stands, never the wait
    # itself - pids standing past the window, or past a spent
    # shared deadline that cut the window short, are unclean.
    return ( grep { $self->_pid_is_running($_) } @pids ) ? 0 : 1;
}

# _wait_for_unix_web_shutdown(%args)
# Checks whether Unix web shutdown still has managed web, ajax worker, legacy
# serve, titled web, or listener processes alive before escalation to KILL.
# Input: optional pid integer plus array references for listener_pids,
# ajax_pids, legacy_pids, and titled_pids.
# Output: boolean true when shutdown work is still pending.
sub _wait_for_unix_web_shutdown {
    my ( $self, %args ) = @_;
    my $pid = $args{pid};
    my @listener_pids = @{ $args{listener_pids} || [] };
    my @ajax_pids     = @{ $args{ajax_pids}     || [] };
    my @legacy_pids   = @{ $args{legacy_pids}   || [] };
    my @titled_pids   = @{ $args{titled_pids}   || [] };

    return 1 if defined $pid && $pid =~ /^\d+$/ && $pid > 0 && $self->_pid_is_running($pid);
    return 1 if grep { defined $_ && $self->_pid_is_running($_) } @ajax_pids;
    return 1 if grep { defined $_ && $self->_pid_is_running($_) } @legacy_pids;
    return 1 if grep { defined $_ && $self->_pid_is_running($_) } @titled_pids;
    return 1 if grep { defined $_ && /^\d+$/ && kill 0, $_ } @listener_pids;
    return 0;
}

# _managed_ajax_processes($rows)
# Returns dashboard Ajax singleton workers that belong to the current runtime so
# web stop and restart actions do not interfere with unrelated dashboard Ajax
# processes owned by the same user.
# Input: optional process-table rows (array reference as returned by
# _ps_processes) to search instead of scanning the table again; callers
# that already hold a scan pass its rows in.
# Output: list of ajax process hash references for the active runtime root.
#
# A real Ajax worker is found two ways. By its adopted title, `d2 ajax:
# <singleton>`, which _find_processes_by_prefix matches - on a host where
# the title is observable. And, where procfs exists, by its pre-exec
# environment marker DEVELOPER_DASHBOARD_AJAX_SINGLETON, which the worker
# is spawned with (see PageRuntime::_saved_ajax_env). The marker scan is
# what finds a real worker under qemu user-mode emulation: the worker's
# literal argv never contains 'd2 ajax:' (only the env var holds the
# singleton name, and the $0 assignment that would show it is invisible
# there), so the prefix scan alone can never see it. The scan is a no-op
# where there is no procfs (Windows, macOS): _read_process_env_marker
# reads nothing there, so nothing extra is ever matched. A worker's own
# children inherit its environ, so the scan can also match a descendant of
# a worker - that descendant belongs to the worker's subtree, and stopping
# it with the web runtime is the intended outcome, not a false positive.
sub _managed_ajax_processes {
    my ( $self, $rows ) = @_;
    my $runtime_root = $self->{paths} ? $self->{paths}->state_root : '';
    my @matches;
    my %seen_pid;
    for my $proc ( $self->_find_processes_by_prefix( 'd2 ajax:', $rows ) ) {
        # Issue 479: a title is not identity on any platform.
        next if !$self->_proven_own_pid( $proc->{pid}, kind => 'ajax', ancestor_kinds => ['serve'] );
        push @matches, $proc;
        $seen_pid{ $proc->{pid} } = 1;
    }
    for my $rec ( eval { $self->_read_ajax_spawn_records } ) {
        my $pid = $rec->{pid};
        next if !defined $pid || $seen_pid{$pid};
        next if !$self->_pid_is_running($pid);
        next if !$self->_record_proves_pid( $rec, $pid, undef, 'ajax' );
        push @matches,
          { pid => $pid + 0, args => 'd2 ajax: ' . ( $rec->{singleton} // '' ) };
        $seen_pid{$pid} = 1;
    }
    if ( $self->_procfs_available ) {
        my @table = ref($rows) eq 'ARRAY' ? @{$rows} : $self->_ps_processes;
        for my $proc ( @table ) {
            next if $seen_pid{ $proc->{pid} };
            next if !$self->_proc_owned_by_current_user($proc);
            my $singleton = $self->_read_process_env_marker( $proc->{pid}, 'DEVELOPER_DASHBOARD_AJAX_SINGLETON' );
            next if !defined $singleton || $singleton eq '';
            my $marker = $self->_read_process_env_marker( $proc->{pid}, 'DEVELOPER_DASHBOARD_RUNTIME_ROOT' );

            # Issue 479: only this runtime's own non-empty
            # marker claims a singleton worker. An empty
            # runtime root is no scope at all - it claimed
            # every titled singleton, empty marker and all.
            next
              if $runtime_root eq ''
              || !defined $marker
              || $marker ne $runtime_root;
            my $title = $self->_read_process_title( $proc->{pid} );
            push @matches, {
                %{$proc},
                args => ( defined $title && $title ne '' ? $title : $proc->{args} ),
            };
            $seen_pid{ $proc->{pid} } = 1;
        }
    }
    return @matches;
}

# _proc_tree_rows()
# The POSIX process tree listing the recorded-Ajax census
# walks: every process with its parent pid, its process
# group, its state and its start token, read from procfs
# under this module's procfs root. The start token is the
# process's creation epoch in whole seconds - the raw
# start ticks of /proc/<pid>/stat carried onto the boot
# time, the primary path of the collector's portable
# creation-epoch discipline - so a row validates against a
# spawn record whichever of the portable source's paths
# wrote it. Each stat is read whole, never by its first
# line: a process name carrying a newline ends the first
# line before the name's closing parenthesis, and a
# first-line read drops the row whole - a child reachable
# only through this census would stand invisible to every
# walk the cash-out makes (issue 343, CodeRabbit finding
# 4903789174). The read distinguishes failure from
# emptiness:
# where the table is absent, its stat cannot be read, or
# no boot time can be established, the read fails and
# returns undef, never an empty listing - the cash-out
# validates and signals on what the listing shows, and an
# untrusted empty listing would read every record as gone
# and signal its group unvalidated.
# Input: none.
# Output: array reference of hash references with pid, ppid,
# pgid, state and started keys, plus ticks on procfs hosts;
# undef when neither procfs nor a complete POSIX ps listing
# can be trusted. POSIX ps start times are normalized to UTC
# epochs. Procfs ticks are the boot-time-independent half
# of identity: a record carrying ticks validates against
# them in preference to the boot-carried epoch (issue 343,
# CodeRabbit finding 4903789162).
sub _proc_tree_rows {
    my ($self) = @_;
    my @rows;
    return $self->_posix_process_tree_rows if !$self->_procfs_available && !is_windows();
    return if !$self->_procfs_available;
    my $btime;
    if ( open my $boot_fh, '<', "$PROCFS_ROOT/stat" ) {
        while ( my $line = <$boot_fh> ) {
            if ( $line =~ /^btime (\d+)/ ) { $btime = $1; last; }
        }
        close $boot_fh;
    }
    return if !defined $btime;
    my $hz = eval { POSIX::sysconf( POSIX::_SC_CLK_TCK() ) };
    $hz = 100 if !$hz || $hz !~ /^\d+$/;
    for my $dir ( glob("$PROCFS_ROOT/[0-9]*") ) {
        my ($pid) = $dir =~ m{/(\d+)\z};
        next if !$pid;
        open my $fh, '<', "$dir/stat" or next;
        my $stat = do { local $/; <$fh> };
        close $fh;
        next if !$stat;
        my $rp = rindex( $stat, ')' );
        next if $rp < 0;
        my @f = split ' ', substr( $stat, $rp + 2 );
        next if !defined $f[19] || $f[19] !~ /^\d+$/;
        push @rows, {
            pid     => $pid + 0,
            ppid    => $f[1] + 0,
            pgid    => $f[2] + 0,
            state   => $f[0],
            started => int( $btime + $f[19] / $hz ),
            ticks   => $f[19] + 0,
        };
    }
    return \@rows;
}

# _posix_process_tree_rows()
# Reads the POSIX process table when procfs is unavailable, including macOS.
# Input: RuntimeManager object reference.
# Output: an array reference of pid, parent pid, process group, state and UTC
# start-time records, or undef when the listing cannot be trusted. Kernel
# rows with pid or process group zero are ignored before start-time parsing.
sub _posix_process_tree_rows {
    my ($self) = @_;
    local $ENV{LC_ALL} = 'C';
    local $ENV{TZ} = 'UTC';
    my ( $stdout, $stderr, $exit ) = capture {
        _bounded_system 'ps', '-axo', 'pid=,ppid=,pgid=,stat=,lstart=';
        return $? >> 8;
    };
    return if !defined $exit || $exit != 0 || !defined $stdout || $stdout eq '';

    my %month = (
        Jan => 0, Feb => 1, Mar => 2, Apr => 3, May => 4, Jun => 5,
        Jul => 6, Aug => 7, Sep => 8, Oct => 9, Nov => 10, Dec => 11,
    );
    my @rows;
    for my $line ( split /\n/, $stdout ) {
        next if $line =~ /^\s*\z/;
        my ( $row_pid, $row_pgid ) =
          $line =~ /^\s*(\d+)\s+\d+\s+(\d+)\b/;
        next if defined $row_pid && ( $row_pid < 1 || $row_pgid < 1 );
        my ( $pid, $ppid, $pgid, $state, $dow, $mon, $day, $hour, $minute, $second, $year ) =
          $line =~ /^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s+(Mon|Tue|Wed|Thu|Fri|Sat|Sun)\s+(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+(\d{1,2})\s+(\d{2}):(\d{2}):(\d{2})\s+(\d{4})\s*\z/;
        return if !defined $year;
        my $started = eval { timegm( $second, $minute, $hour, $day, $month{$mon}, $year ) };
        return if $@ || !defined $started;
        my @utc = gmtime($started);
        my @weekday = qw(Sun Mon Tue Wed Thu Fri Sat);
        return if $utc[ 5 ] + 1900 != $year
          || $utc[4] != $month{$mon}
          || $utc[3] != $day
          || $utc[2] != $hour
          || $utc[1] != $minute
          || $utc[0] != $second
          || $weekday[ $utc[6] ] ne $dow;
        push @rows, {
            pid     => $pid + 0,
            ppid    => $ppid + 0,
            pgid    => $pgid + 0,
            state   => substr( $state, 0, 1 ),
            started => $started,
        };
    }
    return if !@rows;
    return \@rows;
}

# _read_ajax_spawn_records()
# Reads the saved-Ajax spawn records (issue 343) the serving
# side wrote at spawn: one file per spawn in the runtime's
# ajax-spawns directory, holding the worker's pid, process
# group and start token. A file that does not parse to a pid
# and a numeric start token is not a record and is skipped:
# it can never validate, so nothing is ever signalled for it.
# A record an earlier cash-out already escalated also
# carries that cash-out's retained pairs, one pair= line
# per pid-and-token pair; they are read into stored_pairs.
# Input: none.
# Output: list of record hash references, each with pid,
# pgid, starttime, startticks (where the spawn's table read
# supplied them), singleton, stored_pairs and file keys.
sub _read_ajax_spawn_records {
    my ($self) = @_;
    my $files = $self->{files} or return ();
    my $dir = $files->ajax_spawn_records_dir;
    return () if !-d $dir;
    opendir my $dh, $dir or return ();
    my @names = sort grep { /\A\d+(?:-\d+)?\.record\z/ } readdir $dh;
    closedir $dh;
    my @records;
    for my $name (@names) {
        my $path = File::Spec->catfile( $dir, $name );
        next if !-f $path;
        open my $fh, '<', $path or next;
        my %rec;
        my @stored_pairs;
        while ( my $line = <$fh> ) {
            chomp $line;
            $rec{$1} = $2 if $line =~ /\A(pid|pgid|starttime|startticks|singleton|runtime|home|kind|root|host|port|census_unjudged)=(.*)\z/;
            if ( $line =~ /\Apair=(\d+):(\d+)(?::(\d+))?\z/ ) {
                push @stored_pairs,
                  [ $1 + 0, $2 + 0, defined $3 ? $3 + 0 : undef ];
            }
        }
        close $fh;
        next if !defined $rec{pid} || $rec{pid} !~ /^\d+\z/;
        next if !defined $rec{starttime} || $rec{starttime} !~ /^\d+\z/;
        # Issue 618: a group of 0 or 1 is corrupt, never a
        # worker's group - left standing it skipped every
        # group probe and a dead leader was consumed clean
        # over its orphan group. The spawn's own shape is
        # the pid, as for a field that does not parse.
        $rec{pgid} = $rec{pid}
          if !defined $rec{pgid} || $rec{pgid} !~ /^\d+\z/ || $rec{pgid} <= 1;
        delete $rec{startticks}
          if defined $rec{startticks} && $rec{startticks} !~ /^\d+\z/;
        # Issue 618: only the latch's own spelling stands.
        delete $rec{census_unjudged}
          if defined $rec{census_unjudged} && $rec{census_unjudged} ne '1';
        $rec{file}         = $path;
        $rec{stored_pairs} = \@stored_pairs;
        push @records, \%rec;
    }
    return @records;
}

# _write_ajax_spawn_record($rec)
# Writes one spawn record back to its file with the
# escalation's retained pairs in it, one pair= line per
# pair, beside the fields the record already carries. A
# stop runs the cash-out more than once - the serve-side
# teardown and the control side's own stop both cash the
# records, and the first process can be ended by the second
# mid-escalation - so the retention lives in the record
# itself: whichever cash-out reaches a record reads every
# pair an earlier cash-out of that record validated, and
# leaves its own discoveries behind for the next. The write
# goes to a sibling temporary and is renamed over the
# record, so a reader never sees a half-written record.
# Input: record hash reference with file, pid, pgid,
# starttime, optionally startticks and singleton, plus the
# record's retained pairs under the usual keys. Optional
# second argument is true only when the caller already holds
# this record's stable sibling lock.
# Output: true value on success, false on failure - a
# failed write is distinct from a published one (third
# CodeRabbit round, finding 4911214174): the caller
# surfaces it to the stop path, and the previously
# published file stands either way.
sub _write_ajax_spawn_record {
    my ( $self, $rec, $sibling_lock_held ) = @_;
    my $path = $rec->{file} or return 0;
    my $active_locks = $self->{_ajax_spawn_record_lock_active};
    if ( ref($active_locks) ne 'HASH' ) {
        $active_locks = {};
        $self->{_ajax_spawn_record_lock_active} = $active_locks;
    }
    return 0 if $active_locks->{$path} && !$sibling_lock_held;
    local $active_locks->{$path} = 1;
    $rec = { %$rec };
    delete $rec->{startticks}
      if defined $rec->{startticks} && $rec->{startticks} !~ /\A[1-9]\d*\z/;
    # Issue 617: complete or none. Only self-knowledge may
    # mint a token; another pid with none, or a failed self
    # read, publishes nothing, never an empty starttime and
    # never a stranger as proven own.
    if ( !defined $rec->{starttime} || $rec->{starttime} !~ /^\d+$/ ) {
        delete $rec->{starttime};
        if ( defined $rec->{startticks} && $rec->{startticks} =~ /^\d+$/ ) {
            $rec->{starttime} = $rec->{startticks};
        }
        elsif ( defined $rec->{pid} && $rec->{pid} =~ /^\d+$/
            && $rec->{pid} == $$
            && eval { $self->_pid_is_running( $rec->{pid} ) } )
        {
            my %fields = eval { $self->_record_identity_fields( $rec->{pid}, 'ajax' ) };
            $rec->{$_} = $fields{$_}
              for grep { defined $fields{$_} && !defined $rec->{$_} }
              qw(startticks starttime runtime home kind);
            $rec->{starttime} //= $rec->{startticks};
        }
        return 0 if !defined $rec->{starttime} || $rec->{starttime} !~ /^\d+$/;
    }
    $rec->{pgid} //= $rec->{pid};
    # A stable sibling lock survives the record's atomic rename.
    # Every writer holds it across read, merge and replacement;
    # locking the record inode itself would leave a race because
    # rename installs a new inode at the same path.
    # Inside a stop, acquire it nonblocking and charge each wait
    # to the shared deadline; outside a stop keep the established
    # blocking lock behaviour.
    my $lock_fh;
    if ( !$sibling_lock_held ) {
        my $lock_path = "$path.lock";
        open $lock_fh, '>>', $lock_path or return 0;
        if ( defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE ) {
            my $locked = 0;
            while ( !_stop_deadline_spent() ) {
                if ( flock( $lock_fh, LOCK_EX | LOCK_NB ) ) {
                    $locked = 1;
                    last;
                }
                _charged_sleep(0.01);
            }
            return 0 if !$locked || _stop_deadline_spent();
        }
        else {
            flock( $lock_fh, LOCK_EX ) or return 0;
        }
    }
    # Merge before replacing (fifth CodeRabbit round,
    # finding 4912894330): the rename is atomic against
    # partial reads, but it publishes the writer's whole
    # snapshot, and a writer working from an older read
    # would silently drop a pair a newer census of the
    # same record had already published - the detached
    # descendant that pair names then has no record left
    # for the final pass to validate it from. So the
    # current file is read back first, and where it is the
    # same record of the same generation, its retained
    # pairs are merged into this write: a pair the current
    # file carries for a pid stands over this record's
    # older pair for that pid, and pairs only the current
    # file carries are added. Pairs are validated against
    # the live listing wherever they are used, so a pair
    # merged in for a process since gone signals nothing.
    my ($current) =
      grep { $_->{file} eq $path } $self->_read_ajax_spawn_records;
    if ( $current
        && $current->{pid} == $rec->{pid}
        && defined $rec->{starttime}
        && $current->{starttime} eq $rec->{starttime} )
    {
        my %fresh =
          map { $_->[0] => $_ } @{ $current->{stored_pairs} || [] };
        my @merged;
        my %used;
        for my $pair ( @{ $rec->{stored_pairs} || [] } ) {
            push @merged, $fresh{ $pair->[0] } || $pair;
            $used{ $pair->[0] } = 1;
        }
        for my $pair ( @{ $current->{stored_pairs} || [] } ) {
            push @merged, $pair if !$used{ $pair->[0] };
        }
        $rec->{stored_pairs} = \@merged;

        # Issue 618: the census latch is sticky and merges
        # from the current record on every write. A writer
        # working from an older read must never drop a latch
        # published by a newer unreadable census; a later
        # listing cannot prove that no child left the tree
        # during the unreadable window.
        $rec->{census_unjudged} = 1
          if $current->{census_unjudged};
    }
    my $tmp = "$path.tmp-$$";
    open my $fh, '>', $tmp or return 0;
    print {$fh} "pid=$rec->{pid}\n";
    print {$fh} "pgid=$rec->{pgid}\n";
    print {$fh} "starttime=$rec->{starttime}\n";
    print {$fh} "startticks=$rec->{startticks}\n" if defined $rec->{startticks};
    print {$fh} "singleton=$rec->{singleton}\n" if defined $rec->{singleton};
    print {$fh} "census_unjudged=1\n" if $rec->{census_unjudged};
    for my $key (qw(runtime home kind root host port)) {
        print {$fh} "$key=$rec->{$key}\n" if defined $rec->{$key};
    }
    my $pairs = $self->_ajax_record_retained_pairs($rec);
    for my $pair (@$pairs) {
        # Each pair carries the descendant's raw start ticks
        # beside its boot-carried epoch where the listing
        # supplied them (finding 4911214097): the ticks are
        # the boot-independent half of the pair's identity,
        # as the worker's own startticks are of the record's.
        my $line = "pair=$pair->[0]:$pair->[1]";
        $line .= ":$pair->[2]" if defined $pair->[2];
        print {$fh} "$line\n";
    }
    # CORE::close: plain close is POSIX::close in this file
    # (raw, no flush), and the rename must not publish the
    # record before its buffered pairs are written. A close
    # that fails leaves the previous record standing.
    CORE::close($fh) or do { unlink $tmp; return 0; };
    $self->_rename_path( $tmp, $path ) or do { unlink $tmp; return 0; };
    return 1;
}

# _consume_ajax_spawn_record_if_clear($rec, $clear)
# Consumes one saved-Ajax record only while holding the stable
# sibling lock used by publishers. The current record generation,
# sticky census latch, and retained pairs are reloaded under that
# lock before the caller's clear predicate is applied. Newly merged
# pairs are published under that same lock whenever the record stays,
# so a later process does not lose in-memory discoveries.
# Input: record hash reference and callback that accepts the current
# record and returns true only when it is safe to consume.
# Output: true when the record is absent or safely consumed, false
# when it is retained or the lock/removal could not be completed.
sub _consume_ajax_spawn_record_if_clear {
    my ( $self, $rec, $clear ) = @_;
    return 0 if ref($rec) ne 'HASH' || ref($clear) ne 'CODE';
    my $path = $rec->{file};
    return 0 if !defined $path || $path eq '';
    my $active_locks = $self->{_ajax_spawn_record_lock_active};
    if ( ref($active_locks) ne 'HASH' ) {
        $active_locks = {};
        $self->{_ajax_spawn_record_lock_active} = $active_locks;
    }
    return 0 if $active_locks->{$path};
    local $active_locks->{$path} = 1;

    my $lock_path = "$path.lock";
    open my $lock_fh, '>>', $lock_path or do {
        warn "Dashboard ajax spawn record $path could not be locked for consumption; record retained\n";
        return 0;
    };
    if ( defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE ) {
        my $locked = 0;
        while ( !_stop_deadline_spent() ) {
            if ( flock( $lock_fh, LOCK_EX | LOCK_NB ) ) {
                $locked = 1;
                last;
            }
            _charged_sleep(0.01);
        }
        if ( !$locked || _stop_deadline_spent() ) {
            warn "Dashboard ajax spawn record $path lock deadline expired before consumption; record retained\n";
            return 0;
        }
    }
    else {
        flock( $lock_fh, LOCK_EX ) or do {
            warn "Dashboard ajax spawn record $path could not be locked for consumption; record retained\n";
            return 0;
        };
    }

    my ($current) = grep { $_->{file} eq $path } $self->_read_ajax_spawn_records;
    return 1 if !$current && !-e $path;
    return 0 if !$current;
    return 0
      if $current->{pid} != $rec->{pid}
      || !defined $current->{starttime}
      || !defined $rec->{starttime}
      || $current->{starttime} ne $rec->{starttime};

    # Keep in-memory discoveries and the disk generation's newer
    # pair for each pid. A failed earlier write must not make the
    # caller forget a retained child, and an older pair must not
    # replace the current generation's pair.
    my %current_pair = map { $_->[0] => $_ }
      @{ $current->{stored_pairs} || [] };
    my %merged = %current_pair;
    for my $pair ( @{ $rec->{stored_pairs} || [] } ) {
        $merged{ $pair->[0] } //= $pair;
    }
    $current->{stored_pairs} = [ values %merged ];
    $current->{census_unjudged} = 1
      if $rec->{census_unjudged}
      || ( ref( $self->{_ajax_census_unjudged} ) eq 'HASH'
        && $self->{_ajax_census_unjudged}{$path} );

    my $retain_record = sub {
        if ( !$self->_write_ajax_spawn_record( $current, 1 ) ) {
            warn "Dashboard ajax spawn record $path could not publish merged retained state; record retained\n";
        }
        return 0;
    };

    return $retain_record->() if $current->{census_unjudged};
    return $retain_record->() if !$clear->($current);

    return 1 if !-e $path;
    if ( !unlink $path ) {
        warn "Dashboard ajax spawn record $path could not be removed after its locked clear check: $!; record retained\n";
        return $retain_record->();
    }
    return 1;
}

# _ajax_record_row_validates($row, $rec)
# Reports whether one listing row is the process one spawn
# record names, on the record's dual identity: where the
# record carries its raw start ticks and the row carries
# its own, the ticks decide - they never ride on the boot
# time, so a boot time that shifted between the spawn and
# this listing cannot fail the worker's own validation
# (issue 343, CodeRabbit finding 4903789162). Where either
# side lacks ticks - a record written by the portable
# source's ps fallback, which reports no ticks - the
# boot-carried start token decides, as it always has.
# Input: listing row hash reference, record hash reference.
# Output: true when the row validates as the recorded worker.
sub _ajax_record_row_validates {
    my ( $self, $row, $rec ) = @_;
    return 0 if !$row;
    if ( defined $rec->{startticks} && defined $row->{ticks} ) {
        return $row->{ticks} == $rec->{startticks} ? 1 : 0;
    }
    return $row->{started} eq $rec->{starttime} ? 1 : 0;
}

# _ajax_record_state($rows, $rec)
# Classifies one spawn record against one process listing:
# 'live' when the recorded pid stands with the recorded
# start token, 'gone' when no live process holds the pid (an
# unreaped zombie counts as gone - it is a dead process
# holding a stat), and 'recycled' when a live process holds
# the pid under a different start token, which proves the
# worker the record names is not the pid's holder. The
# zombie case takes the same token comparison as the live
# one: a zombie whose start token fails the record is a
# later generation that already exited, and reading it as
# the recorded worker's death would consume the record as
# gone while its retained pairs stand unreached (issue
# 343, CodeRabbit finding 4915495003). The token
# comparison is the record's dual identity (see
# _ajax_record_row_validates): the raw start ticks where
# both sides carry them, the boot-carried epoch otherwise.
# Input: listing rows array reference, record hash reference.
# Output: state string.
sub _ajax_record_state {
    my ( $self, $rows, $rec ) = @_;
    my ($row) = grep { $_->{pid} == $rec->{pid} } @$rows;
    return 'gone' if !$row;
    if ( $row->{state} eq 'Z' ) {
        return $self->_ajax_record_row_validates( $row, $rec )
          ? 'gone'
          : 'recycled';
    }
    return 'recycled' if !$self->_ajax_record_row_validates( $row, $rec );
    return 'live';
}

# _ajax_row_not_older_than_worker($row, $rec)
# Issue 479: a worker's tree holds nobody older than the
# worker. A group member or ppid claimant started before
# the recorded worker cannot be its descendant - a reused
# pgid standing where a gone worker's group was - so it is
# never admitted, counted standing, or signalled. Judged
# on the finest token both sides carry, as descent is.
# Input: listing row, record. Output: boolean.
sub _ajax_row_not_older_than_worker {
    my ( $self, $row, $rec ) = @_;
    return 1 if $row->{pid} == $rec->{pid};
    return _started_not_before( $row,
        { ticks => $rec->{startticks}, started => $rec->{starttime} } );
}

# _ajax_record_roots($rows, $rec)
# The walk roots for one spawn record against one process
# listing: the recorded worker when it stands as recorded,
# every process standing in the worker's process group, and
# every process still naming the worker as its parent, so
# the children of a worker that already exited are walked
# from the group members they stand beside. Each root
# carries its own start token. The roots are members of the
# record's set in their own right, not only walk anchors: a
# root that left the worker's group (a child that setpgid'd
# itself away) is reached by signalling it directly, never
# by the group signal. The record is revalidated against
# this listing before any root is admitted: where the
# recorded pid stands held by a process whose token fails
# the record (the pid was recycled inside the escalation),
# the listing admits no roots for the record at all - the
# group and parent rules would otherwise take the
# replacement's own children in as the tree's, on a record
# the replacement never belonged to (issue 343, the review
# body's additional finding). A worker that is gone from
# the listing admits its children by the group and parent
# rules exactly as before: that shape is the exited
# worker's ruled reach, not a recycling.
# Input: listing rows array reference, record hash reference.
# Output: hash reference of root pid to start token.
sub _ajax_record_roots {
    my ( $self, $rows, $rec ) = @_;
    my %roots;
    my ($worker_row) =
      grep { $_->{pid} == $rec->{pid} && $_->{state} ne 'Z' } @$rows;
    return \%roots
      if $worker_row && !$self->_ajax_record_row_validates( $worker_row, $rec );
    # Issue 479: group membership and age are candidacy,
    # never identity - a younger member a token-exact serve
    # record names died as ajax on age alone, and any younger
    # stranger in a reused group stood in the same place.
    # The candidates (the worker, its group, its direct
    # children) pass the central gate in this listing, kind
    # ajax, anchored on the record's own generation so a
    # bound child of a gone worker still proves its descent.
    # This runtime's own marker is positive identity for a
    # censused group member (the orphaned child that
    # inherited it), and a token-exact record of another
    # kind refuses before the marker is read. A markerless
    # reparented member with no retained pair is unproven
    # and left standing.
    my @candidates = grep {
        $_->{state} ne 'Z'
          && ( $_->{pid} == $rec->{pid}
            || ( defined $rec->{pgid} && $_->{pgid} == $rec->{pgid} )
            || $_->{ppid} == $rec->{pid} )
    } @$rows;
    my $proven = $self->_identity_gate(
        [ map { $_->{pid} } @candidates ],
        kind          => 'ajax',
        rows          => $rows,
        anchors       => [ {
                pid     => $rec->{pid},
                ticks   => $rec->{startticks},
                started => $rec->{starttime},
            } ],
        records => [ { %$rec, kind => 'ajax' } ],
    );
    for my $row (@candidates) {
        next if !$proven->{ $row->{pid} };
        $roots{ $row->{pid} } = $row->{started};
        # The root's raw start ticks ride beside its epoch
        # into the retained pairs (finding 4911214097).
        $rec->{_pair_ticks}{ $row->{pid} } = $row->{ticks}
          if exists $roots{ $row->{pid} } && defined $row->{ticks};
    }
    return \%roots;
}

# _ajax_record_targets($rows, $rec)
# The validated descendants census for one spawn record
# against one process listing: the walk from the record's
# roots (see _ajax_record_roots), where a process is taken
# only when its start time shows it is not older than the
# process holding its parent pid. The roots themselves are
# not returned - they are signalled as roots, by the group
# signal or directly. Zombies are dead processes and are
# never returned as targets. The caller is spared, as in
# the web tree walk this reuses.
# Input: listing rows array reference, record hash reference.
# Output: array reference of [pid, started] pairs, deepest
# first.
sub _ajax_record_targets {
    my ( $self, $rows, $rec ) = @_;
    my %by_pid = map { $_->{pid} => $_ } @$rows;
    my $roots = $self->_ajax_record_roots( $rows, $rec );
    return [] if !%$roots;
    my ( $found, $refused ) = $self->_descendant_pids_sparing( $rows, $roots, $$ );

    # Bound descent from a proven root, re-judged at the
    # gate so another runtime's marker or a token-exact
    # record of another kind below the root refuses there.
    my $proven = $self->_identity_gate(
        [ map { $_->[0] } @$found ],
        kind          => 'ajax',
        rows          => $rows,
        anchors       => [ {
                pid     => $rec->{pid},
                ticks   => $rec->{startticks},
                started => $rec->{starttime},
            } ],
        records => [ { %$rec, kind => 'ajax' } ],
    );
    my @live = grep {
        my $row = $by_pid{ $_->[0] };
        $row && $row->{state} ne 'Z' && $proven->{ $_->[0] };
    } @$found;
    for my $pair (@live) {
        my $row = $by_pid{ $pair->[0] };
        next if !$row || !defined $row->{ticks};
        $rec->{_pair_ticks}{ $pair->[0] } = $row->{ticks};
        # The tuple carries its own ticks from here (sixth
        # CodeRabbit round, finding 4915492936): the target
        # guard validates on what the tuple carries, never
        # on the record's map, which a later census rewrites.
        $pair->[2] = $row->{ticks} if !defined $pair->[2];
    }
    return \@live;
}

# _ajax_record_group_standing($rows, $rec)
# Reports whether any live process stands in one record's
# process group in one listing.
# Input: listing rows array reference, record hash reference.
# Output: true when a live group member stands.
sub _ajax_record_group_standing {
    my ( $self, $rows, $rec ) = @_;

    # Issue 619 hostile two: group membership is discovery,
    # and a member another runtime's marker proves a
    # neighbour is not this record's survivor, however
    # young it stands in the group. The worker's own row is
    # judged by its record token beside this, never
    # released here on a marker.
    return grep {
        $_->{pgid} == $rec->{pgid} && $_->{state} ne 'Z'
          && $self->_ajax_row_not_older_than_worker( $_, $rec )
          && ( $_->{pid} == $rec->{pid}
            || !$self->_positively_foreign_pid( $_->{pid} ) )
    } @$rows;
}

# _ajax_record_retained_pairs($rec)
# The pid-and-token pairs one record's escalation has
# discovered and retained: the walk roots and the census
# targets of the listings read so far, and any pairs an
# earlier cash-out of the same record wrote back into it,
# each pid with the start token it was discovered under.
# The retained set is the escalation's memory - a pair in
# it is judged and signalled by its own pid and token,
# never by whether a later walk can still reach it, so a
# child that reparents out of every root mid-escalation
# stays in the set until its own token says it is gone.
# Input: record hash reference.
# Output: array reference of [pid, started] pairs.
sub _ajax_record_retained_pairs {
    my ( $self, $rec ) = @_;
    my $ticks_of = sub {
        my ($pair) = @_;
        return $pair->[2] if defined $pair->[2];
        return $rec->{_pair_ticks}{ $pair->[0] };
    };
    # One pair is emitted per pid, and it is the NEWEST
    # the record holds for that pid (sixth CodeRabbit
    # round, finding 4915492925): the sources are not a
    # precedence order. A writer's older target for a pid
    # does not shadow the newer retained pair the write
    # itself just merged in from the current file - that
    # pair names the generation the final pass must
    # validate, and discarding it at emission loses the
    # newer generation's only record. Newness is read
    # ticks-first where both pairs carry ticks: the epoch
    # is carried from the boot time, and a backward clock
    # adjustment can shift it, giving a newer generation
    # a lower epoch than an older one while its ticks
    # run higher; the epoch decides only where a pair
    # lacks ticks (eighth CodeRabbit round, finding
    # 4916794787).
    my %best;
    my $consider = sub {
        my ( $pid, $epoch, $ticks ) = @_;
        $pid += 0;
        my $held = $best{$pid};
        if ( $held ) {
            if ( defined $ticks && defined $held->[2] ) {
                return if $ticks < $held->[2];
                return if $ticks == $held->[2] && $epoch <= $held->[1];
            }
            else {
                return if $epoch < $held->[1];
                if ( $epoch == $held->[1] ) {
                    return
                      if !defined $ticks
                      || ( defined $held->[2] && $ticks <= $held->[2] );
                }
            }
        }
        $best{$pid} = [ $pid, $epoch, $ticks ];
    };
    for my $pid ( keys %{ $rec->{roots} || {} } ) {
        $consider->( $pid, $rec->{roots}{$pid},
            $rec->{_pair_ticks}{$pid} );
    }
    for my $pair ( @{ $rec->{targets} || [] } ) {
        $consider->( $pair->[0], $pair->[1], $ticks_of->($pair) );
    }
    for my $pair ( @{ $rec->{stored_pairs} || [] } ) {
        $consider->( $pair->[0], $pair->[1], $ticks_of->($pair) );
    }
    return [ map { $best{$_} } sort { $a <=> $b } keys %best ];
}

# _ajax_record_retained_standing($rows, $rec)
# The retained pairs of one record that still stand in one
# listing: the pid stands in the listing, is not a zombie,
# and its start token in the listing still matches the
# token the pair was retained under - a recycled pid fails
# the token and is not standing, exactly as the recorded
# worker's own validation reads.
# Input: listing rows array reference, record hash reference.
# Output: array reference of the standing [pid, started]
# pairs.
sub _ajax_record_retained_standing {
    my ( $self, $rows, $rec ) = @_;
    my %by_pid = map { $_->{pid} => $_ } @$rows;
    my @standing;
    for my $pair ( @{ $self->_ajax_record_retained_pairs($rec) } ) {
        my $row = $by_pid{ $pair->[0] };
        next if !$row || $row->{state} eq 'Z';
        next if !$self->_ajax_row_not_older_than_worker( $row, $rec );
        # The pair's dual identity, as the worker's own
        # validation reads (finding 4911214097): the raw
        # start ticks where the pair carries them and the
        # row supplies them - they never ride on the boot
        # time - and the boot-carried epoch otherwise, for
        # pairs retained before the ticks were carried.
        if ( defined $pair->[2] && defined $row->{ticks} ) {
            next if $row->{ticks} != $pair->[2];
        }
        else {
            next if $row->{started} ne $pair->[1];
        }
        push @standing, $pair;
    }
    return \@standing;
}

# _ajax_record_anything_standing($rows, $rec)
# Reports whether one record still has anything to reach in
# one listing: its worker standing as recorded, a live
# member of its process group, a walk root standing with
# its token, a validated descendant, or a retained pair
# from an earlier listing of this escalation still standing
# with its token.
# Input: listing rows array reference, record hash reference.
# Output: true when anything stands.
sub _ajax_record_anything_standing {
    my ( $self, $rows, $rec ) = @_;
    my $record_state = $self->_ajax_record_state( $rows, $rec );
    return 1 if $record_state eq 'live';
    # A recycled record's group is the unrelated process's
    # own group now (a worker's pgid is ordinarily its own
    # pid): its standing must not keep the record alive
    # (issue 384, CodeRabbit finding 4909684032).
    return 1
      if $record_state ne 'recycled'
      && $self->_ajax_record_group_standing( $rows, $rec );
    my %by_pid = map { $_->{pid} => $_ } @$rows;
    my $roots  = $self->_ajax_record_roots( $rows, $rec );
    for my $pid ( keys %$roots ) {
        my $row = $by_pid{$pid};
        return 1 if $row && $row->{state} ne 'Z' && $row->{started} eq $roots->{$pid};
    }
    my $targets = $self->_ajax_record_targets( $rows, $rec );
    return 1 if @$targets;
    my $retained = $self->_ajax_record_retained_standing( $rows, $rec );
    return @$retained ? 1 : 0;
}

# _ajax_record_clear_on_fresh_census($rec)
# Judges the current record and its retained pairs against a
# process listing taken after the caller has reloaded that
# record under its sibling lock. An older listing cannot show
# a pair another cash-out published after that listing.
# Input: current record hash reference.
# Output: true only when a fresh, non-empty listing proves no
# recorded worker, tree root, target or retained pair stands.
sub _ajax_record_clear_on_fresh_census {
    my ( $self, $rec ) = @_;
    return 0 if ref($rec) ne 'HASH';
    my $rows = $self->_proc_tree_rows;
    return 0 if !defined $rows || ref($rows) ne 'ARRAY' || !@{$rows};
    return $self->_ajax_record_anything_standing( $rows, $rec ) ? 0 : 1;
}

# _signal_ajax_record($rows, $rec, $targets, $sig, $own_group)
# Signals one record's reach in one listing: the signal goes
# to the worker's whole process group, and individually to
# every walk root, census target and retained pair standing
# outside the group - the worker itself when it stands
# outside its own group, a direct child of the worker that
# setpgid'd itself away, the deeper descendants that left
# the group below it, and a child an earlier listing of
# this escalation retained that no walk in this listing can
# still reach, signalled on its retained pid only while
# its token still matches in this listing. The caller's own
# process group is never signalled as a group, and the
# caller itself never at all. The group signal is itself
# revalidated against this listing: where the recorded pid
# stands recycled in it, the group is no longer the tree's
# to signal and no group signal is sent - the record's
# retained pairs are still signalled individually below,
# each on its own token (issue 343, the review body's
# additional finding). The census targets passed in are
# revalidated the same way: a target pair is signalled
# only where this listing still shows its pid standing
# under the token the pair was admitted with, so a target
# admitted by an earlier census whose pid has since been
# recycled takes no signal meant for the dead process.
# Input: listing rows, record hash reference, census target
# pairs, signal name, the caller's own process group id.
# Output: true value.
sub _signal_ajax_record {
    my ( $self, $rows, $rec, $targets, $sig, $own_group ) = @_;
    my @individual = $self->_ajax_record_signal_pids( $rows, $rec, $targets );
    $self->_gated_kill( $sig,
        $self->_checked_proof(
            'gate-roots-token-targets-retained-pairs', @individual ),
        @individual );
    return 1;
}

# _ajax_record_signal_pids($rows, $rec, $targets)
# The exact pids one record's reach names in one listing,
# judged whole in that listing and signalled by nobody
# here, so the KILL step can carry the set it TERMd across
# its grace and revalidate those generations - and only
# those - in the listing taken after it.
# Input: listing rows, record hash reference, census pairs.
# Output: list of pids.
sub _ajax_record_signal_pids {
    my ( $self, $rows, $rec, $targets ) = @_;

    # Issue 479: no group signal at all. A group send reaches
    # members no census in this listing proved - a younger
    # stranger, a token-exact serve, a process forked after
    # the listing - on age at best. The group is censused
    # (the roots below) and every proven member, target and
    # retained pair is signalled by its exact pid. The
    # caller's own group needs no special case any more:
    # no group is ever signalled, and the caller itself is
    # spared below.
    my %by_pid = map { $_->{pid} => $_ } @$rows;
    my %signalled;
    my $roots    = $self->_ajax_record_roots( $rows, $rec );
    my $retained = $self->_ajax_record_retained_standing( $rows, $rec );
    # A direct target is judged on the same dual identity
    # as a retained pair (fifth CodeRabbit round, finding
    # 4912894340): the raw start ticks the target was
    # observed under decide where both sides carry them,
    # and the boot-carried epoch is the fallback where
    # either side lacks ticks, as the retained path reads.
    # On the epoch alone, a pid reused inside the same
    # second passed for the target and took its KILL. The
    # ticks are the TUPLE's own (sixth CodeRabbit round,
    # finding 4915492936): the record's pair-ticks map is
    # rewritten by every later census, so a tuple admitted
    # for one generation could be validated against a
    # replacement's ticks written into the map since - the
    # guard reads only what the tuple itself carries.
    my @target_pids = map { $_->[0] } grep {
        my $row = $by_pid{ $_->[0] };
        my $valid = 0;
        if ( $row && $row->{state} ne 'Z' ) {
            my $ticks = $_->[2];
            if ( defined $ticks && defined $row->{ticks} ) {
                $valid = $row->{ticks} == $ticks ? 1 : 0;
            }
            elsif ( defined $_->[1] && defined $row->{started} ) {
                $valid = $row->{started} eq $_->[1] ? 1 : 0;
            }
        }
        $valid;
    } @{ $targets || [] };
    my @retained_pids = map { $_->[0] } @{ $retained || [] };
    return grep { !$signalled{$_}++ && $_ != $$ && $_ > 1 }
      ( keys %$roots, @target_pids, @retained_pids );
}

# _latch_unjudged_ajax_census($rec)
# Issue 618: one latch for every face where a live recorded
# worker meets no listing - the stop census, a cash-out's
# own entry, an admit whose listing failed. Persisted in
# the record, carried in memory where the write fails.
# Input: record. Output: true where latched.
sub _latch_unjudged_ajax_census {
    my ( $self, $rec ) = @_;
    return 0 if !$self->_pid_is_running( $rec->{pid} );
    $rec->{census_unjudged} = 1;
    $self->{_ajax_census_unjudged}{ $rec->{file} } = 1;
    if ( !$self->_write_ajax_spawn_record($rec) ) {
        warn "Dashboard ajax spawn record $rec->{file} could not be updated with the unjudged census latch; it is carried in memory for this stop only\n";
    }
    return 1;
}

# _census_recorded_ajax_trees()
# The stop path's first recorded census (issue 343,
# CodeRabbit finding 4903789167): taken before any of the
# stop's own sweeps can signal a recorded worker, it walks
# every spawn record's tree while the worker still stands
# to anchor the walk, and writes the discovered roots and
# descendants back into the record as retained pairs. The
# census signals nothing itself. Without it, a worker the
# title sweep kills before any census has run takes the
# only links to its out-of-group children with it - the
# children reparent, match no group and carry no marker,
# and the cash-out at the end of the stop walks past them;
# with the pairs retained in the record, the cash-out
# reaches the children on their own pids and tokens
# however the worker died. A listing that fails leaves
# the records exactly as they stand, the cash-out's own
# discipline; a recycled record is left for the cash-out's
# own classification.
# Input: none.
# Output: true value.
sub _census_recorded_ajax_trees {
    my ($self) = @_;
    return 1 if is_windows();
    my @records = $self->_read_ajax_spawn_records;
    return 1 if !@records;
    $_->{census_unjudged} = 1
      for grep { $self->{_ajax_census_unjudged}{ $_->{file} } } @records;
    my $rows = $self->_proc_tree_rows;
    if ( !defined $rows || ref($rows) ne 'ARRAY' || !@{$rows} ) {

        # Issue 618, Q census: no listing is unknown, never
        # a census taken, and the unknown is latched into
        # the record itself where its worker stands live -
        # the caller discards this return, the sweeps may
        # fell the worker a moment later, and a cash-out
        # with no listing, or with one back after the worker
        # died, reaches nobody out of group and would
        # consume the record clean over a child no census
        # ever named. The latch lives in the record (and in
        # this process, where the write fails), so a later
        # cash-out in any process judges it. A later listing
        # cannot clear the latch: a child may have left the
        # tree while the listing was unavailable and no
        # later walk can prove that it was never there.
        # A worker already dead here latches nothing: a dead
        # record carrying nothing retained must still stop
        # clean on a host with no listing ever.
        $self->_latch_unjudged_ajax_census($_) for @records;
        return 0;
    }
    for my $rec (@records) {
        my $state = $self->_ajax_record_state( $rows, $rec );
        next if $state eq 'recycled';
        $rec->{targets} = $self->_ajax_record_targets( $rows, $rec );
        $rec->{roots}   = $self->_ajax_record_roots( $rows, $rec );
        if ( $state eq 'live' ) {
            $rec->{_census_cleared} = 1;
        }
        next
          if !%{ $rec->{roots} } && !@{ $rec->{targets} }
          && !$rec->{_census_cleared};
        if ( !$self->_write_ajax_spawn_record($rec) ) {
            warn "Dashboard ajax spawn record $rec->{file} could not be updated with the census's retained pairs; they are carried in memory for this stop only\n";
        }
    }
    return 1;
}

# _admit_ajax_records_published_since($seen, $own_group)
# The records one cash-out works on are not only the ones
# standing at its entry: a spawn inside the stop window
# publishes its record while the escalation runs, and a
# record directory read once at entry never acts on it
# (issue 343, CodeRabbit finding 4915494921). This pass
# admits every record the call has not seen: classified,
# written back with its census, and TERMed on the same
# validation as an entry record, so the caller's window
# and KILL step take it from there. The record directory
# is read BEFORE the process listing is taken (CodeRabbit
# review 6342170682, first Major): a worker that starts
# between the two reads must stand in the listing its
# record is judged against, or its census comes back
# empty and its out-of-group children are lost while its
# record is consumed. The fresh listing is returned to
# the caller, whose standing checks and cleanup judge
# from it from that point on. A listing that fails with
# records waiting is reported as a failure and admits
# nothing: the records stay exactly as they stand, the
# cash-out's own discipline for a failed listing.
# Input: hash reference of record files already seen, the
# caller's own process group.
# Output: array reference of newly admitted records, the
# fresh listing (undef when no record waited or the
# listing failed), and a listing-failed flag.
sub _admit_ajax_records_published_since {
    my ( $self, $seen, $own_group ) = @_;
    my @pending =
      grep { !$seen->{ $_->{file} } } $self->_read_ajax_spawn_records;
    return ( [], undef, 0 ) if !@pending;
    my $rows = $self->_proc_tree_rows;
    if ( !defined $rows || ref($rows) ne 'ARRAY' || !@{$rows} ) {
        # Issue 618: pending live records latch too - the
        # listing-lost verdict retains them this call, and
        # the latch is what a later dead-worker road judges.
        $self->_latch_unjudged_ajax_census($_) for @pending;
        return ( [], undef, 1 );
    }
    my @admitted;
    for my $rec (@pending) {
        $seen->{ $rec->{file} } = 1;
        $rec->{census_unjudged} = 1
          if $self->{_ajax_census_unjudged}{ $rec->{file} };
        if ( $self->_ajax_record_state( $rows, $rec ) eq 'live' ) {
            $rec->{_census_cleared} = 1;
        }
        $rec->{targets} = $self->_ajax_record_targets( $rows, $rec );
        $rec->{roots}   = $self->_ajax_record_roots( $rows, $rec );
        if ( !$self->_write_ajax_spawn_record($rec) ) {
            warn "Dashboard ajax spawn record $rec->{file} could not be updated with the census's retained pairs; they are carried in memory for this stop only\n";
        }
        $self->_signal_ajax_record( $rows, $rec, $rec->{targets}, 'TERM', $own_group );
        push @admitted, $rec;
    }
    return ( \@admitted, $rows, 0 );
}

# _terminate_recorded_ajax_trees()
# The recorded reach of the stop paths (issue 343): every
# saved-Ajax spawn wrote a record at spawn, and this is where
# the records are cashed. Each recorded pid is start-token
# validated before anything is signalled - a pid recycled
# onto an unrelated process fails the token and its record
# is dropped unsignalled, so a stop acting on a stale record
# signals no standing process. The validation is not the
# first pass's alone: every later pass revalidates the
# record against its own listing before that listing admits
# fresh roots or the record's group is signalled, so a pid
# recycled inside the signal window admits neither the
# replacement process nor its children to the later passes,
# while a pair retained under validation stays eligible on
# its own token. For a record that validates,
# and for one whose worker is already gone leaving its group
# and descendants standing, the reach is the worker's process
# group plus the validated descendants census: descendants
# that left the group, grandchildren the worker adopted as
# its subtree's subreaper, and the children of a worker that
# already exited are all reached, each validated by start
# time before it is signalled. TERM goes to the group and to
# every census pid outside it; the window that follows
# re-walks the census as it polls, so a child born inside
# the window is found and TERMed too, and the record
# directory is re-read on the same passes, so a record
# published inside the window is admitted and TERMed in
# the same call; at the KILL step the
# walk is taken again and what still stands takes the group
# KILL and the census KILL. Every pid the cash-out discovers
# is retained with its start token through the whole
# escalation, and the retained pairs are written back into
# the record itself, because a stop cashes the records
# more than once - the serve-side teardown first, the
# control side's own stop after it, the first process
# ending mid-escalation when the second stops the serve -
# so the retention has to live where any cash-out of the
# record can pick it up: standing is judged on the retained
# pairs as well as on each fresh walk, fresh finds are
# merged into the retained set rather than replacing it,
# and the KILL signals a retained pair on its own pid while
# its token still matches - so a child that reparents out
# of every walk root mid-escalation, TERMed at the census
# and still dying slowly, is KILLed from the retained pair
# and its record is consumed only when no retained pair
# stands. One with a set still standing is left for the
# next stop's validation. Runs on POSIX only:
# the record is a process-group shape, and the Windows stop
# paths keep their existing reaches.
# Input: none.
# Output: true value.
sub _terminate_recorded_ajax_trees {
    my ($self) = @_;
    my $active_locks = $self->{_ajax_spawn_record_lock_active};
    if ( ref($active_locks) eq 'HASH' && keys %$active_locks ) {
        my @paths = sort keys %$active_locks;
        warn "d2 stop: recorded ajax cash-out re-entered while its record lock is active; records retained: "
          . join( ', ', @paths ) . "\n";
        return 0;
    }
    if ( is_windows() ) {
        # Issue 479: the Windows recorded road. Each record
        # is validated on its CreationDate ticks before TERM
        # and again before KILL, single pid only - no
        # unchecked /T; the Job Object bounds the tree from
        # birth. A recycled or tokenless record is named and
        # left standing, never signalled. One shared 15
        # second deadline for the burst.
        local $_SIGNAL_DEADLINE = _signal_burst_deadline();
        my @records = $self->_read_ajax_spawn_records;
        return 1 if !@records;

        # Issue 619 hostile two: positively recycled is not
        # unproven, on this road as on POSIX. The record
        # carries its token and the CIM row for the live
        # holder a different one, so the worker is gone on
        # positive evidence; Windows pids are reissued fast,
        # and counting the stranger standing left every stop
        # unfinished and the record retained until that
        # stranger died. One judgement per record, worker
        # and retained pairs alike, at entry and again at
        # the end: dead, positively recycled, or another
        # runtime's marked holder releases exactly that
        # claim and consumes a record with nothing else
        # standing; tokenless, unreadable, unlisted and
        # incomparable stand named and retained, and nobody
        # unproven is ever signalled. A listing this cash-out
        # read and then lost judged nothing whole, as the
        # POSIX twins hold; no listing from the first read
        # keeps the live-unjudged discipline alone.
        my $entry_rows  = eval { $self->_identity_rows };
        my $had_listing = defined $entry_rows ? 1 : 0;
        my %standing_latched;
        my $record_standing = sub {
            my ( $rec, $rows ) = @_;
            my @who;
            for my $pair ( @{ $rec->{stored_pairs} || [] } ) {
                next if !$self->_pid_is_running( $pair->[0] );
                next
                  if defined $rows
                  && $self->_pair_holder_recycled( $pair, $rows );
                push @who, $pair->[0];
            }
            my $pid = $rec->{pid};
            if ( $self->_pid_is_running($pid) ) {
                my $recycled = defined $rows
                  && $self->_record_holder_recycled( $rec, $pid, $rows );
                if ( $recycled ) {
                    my $orphan = $self->_recycled_ajax_child_standing(
                        $rec, $pid, $rows );
                    if ( defined $orphan ) {
                        $standing_latched{ $rec->{file} } = 1;
                        push @who, $pid;
                    }
                }
                my $proven = defined $rows
                  && $self->_record_proves_pid( $rec, $pid, $rows, 'ajax' );
                push @who, $pid
                  if !$recycled
                  && ( $proven || !$self->_positively_foreign_pid($pid) );
            }
            else {
                my $orphan = $self->_dead_ajax_child_standing( $rec, $pid );
                if ( defined $orphan ) {
                    $standing_latched{ $rec->{file} } = 1;
                    push @who, $pid;
                }
            }
            my %seen;
            return grep { !$seen{$_}++ } @who;
        };
        my $listing_lost = sub {
            warn "d2 stop: process listing lost mid-escalation; "
              . "recorded ajax trees unjudged whole, records retained\n";
            return 0;
        };
        my $finish = sub {
            my $rows = eval { $self->_identity_rows };
            return $listing_lost->() if $had_listing && !defined $rows;
            my $standing = 0;
            for my $rec (@records) {
                my @who = $record_standing->( $rec, $rows );
                if ( $standing_latched{ $rec->{file} } ) {
                    $standing = 1;
                    warn "d2 stop: recorded ajax pid $rec->{pid} remains unclean after a prior orphan or unknown reading; record retained\n";
                    next;
                }
                if (@who) {
                    $standing = 1;
                    warn "d2 stop: recorded ajax pid $_ still standing; "
                      . "record retained, nothing signalled on suspicion\n"
                      for @who;
                }
                else {
                    my $consumed = $self->_consume_ajax_spawn_record_if_clear(
                        $rec,
                        sub {
                            my ($current) = @_;
                            my @who = $record_standing->( $current, $rows );
                            return !@who;
                        }
                    );
                    if ( !$consumed ) {
                        $standing = 1;
                        warn "d2 stop: recorded ajax pid $rec->{pid} changed or could not be judged under its record lock; record retained\n";
                    }
                }
            }
            return $standing ? 0 : 1;
        };
        my @live;
        for my $rec (@records) {
            my $pid = $rec->{pid};
            if ( !$self->_pid_is_running($pid) ) {
                my $orphan = $self->_dead_ajax_child_standing( $rec, $pid );
                if ( defined $orphan ) {
                    $standing_latched{ $rec->{file} } = 1;
                    warn "d2 stop: recorded ajax pid $pid dead but $orphan; record left standing\n";
                }
                next;
            }
            if ( !$self->_record_proves_pid( $rec, $pid, $entry_rows, 'ajax' ) ) {
                warn "d2 stop: recorded ajax pid $pid is unproven; left standing\n"
                  if $record_standing->( $rec, $entry_rows );
                next;
            }
            $had_listing = 1;
            push @live, $rec;
            eval {
                $self->_gated_signal( 'TERM',
                    $self->_checked_proof( 'ajax-record-token-exact', $pid ),
                    $pid );
                1;
            };
        }

        # The escape stays the bounded TERM sweep and its
        # caller exits whatever stands; the verdict it hands
        # back is still the honest one, and a record with
        # nothing standing is consumed on either road.
        return $finish->() if $self->{_ajax_escape_cashout} || !@live;
        for ( 1 .. 20 ) {
            last if !grep { $self->_pid_is_running( $_->{pid} ) } @live;
            last if time() >= $_SIGNAL_DEADLINE;
            _charged_sleep 0.1;
        }
        my $kill_rows = eval { $self->_identity_rows };
        return $listing_lost->() if $had_listing && !defined $kill_rows;
        for my $rec (@live) {
            my $pid = $rec->{pid};
            next if !$self->_pid_is_running($pid);
            if ( $self->_record_proves_pid( $rec, $pid, $kill_rows, 'ajax' ) ) {
                eval {
                    $self->_gated_signal( 'KILL',
                        $self->_checked_proof(
                            'ajax-record-token-exact', $pid ),
                        $pid );
                    1;
                };
            }
            elsif ( !( defined $kill_rows
                    && $self->_record_holder_recycled( $rec, $pid, $kill_rows ) ) )
            {

                # A generation positively reissued inside the
                # grace is gone, not a survivor; only a holder
                # nothing can judge is named standing here.
                warn "d2 stop: recorded ajax pid $pid could not be proven "
                  . "its recorded generation during the grace; left standing\n";
            }
        }
        for ( 1 .. 20 ) {
            last if !grep { $self->_pid_is_running( $_->{pid} ) } @live;
            last if time() >= $_SIGNAL_DEADLINE;
            _charged_sleep 0.1;
        }
        return $finish->();
    }
    my @records = $self->_read_ajax_spawn_records;
    $_->{census_unjudged} = 1
      for grep { $self->{_ajax_census_unjudged}{ $_->{file} } } @records;
    return 1 if !@records;
    my $own_group = getpgrp(0);

    # A listing that fails - no process table, or a table
    # whose boot time cannot be established - validates
    # nothing: the records are left exactly as they stand,
    # nothing signalled, nothing consumed, for a stop that
    # can judge them, the same discipline as a record whose
    # token fails. The check repeats at every re-read below:
    # a listing that fails mid-escalation stops the
    # escalation where it stands and preserves the records.
    my $rows = $self->_proc_tree_rows;
    if ( !defined $rows ) {
        # Issue 619: nothing judged is not finished. A live
        # recorded pid or retained pair no listing could
        # judge - the macOS shape - keeps its file and
        # returns standing, named and never signalled on
        # suspicion; it may be a reused stranger, so the
        # record reads unfinished until that pid dies. Every
        # named pid dead is clean, or a stale record would
        # be unfinished for ever.
        # Hostile two: no listing judges no token, but a
        # readable marker of another runtime still proves a
        # neighbour, and a neighbour retains no record here.
        my @live = grep {
            $self->_pid_is_running($_)
              && !$self->_positively_foreign_pid($_)
        } map { ( $_->{pid}, map { $_->[0] } @{ $_->{stored_pairs} || [] } ) }
          @records;
        warn "d2 stop: recorded ajax pid $_ is live and no listing "
          . "could judge it; record retained, nothing signalled\n"
          for @live;
        # Issue 618: a cash-out meeting a live worker with
        # no listing is the census face again - refusing
        # this call alone would let the next, worker dead,
        # consume clean. Latch first, then judge.
        $self->_latch_unjudged_ajax_census($_) for @records;
        my $unknown = 0;
        for my $rec (@records) {
            my $pgid = $rec->{pgid};
            $pgid = $rec->{pid}
              if !defined $pgid || $pgid !~ /\A\d+\z/ || $pgid <= 1;
            # Issue 618: the field alone is not trusted. A
            # corrupt pgid naming a truly dead third group
            # answers nobody over the orphan's own group,
            # so the recorded pid's own group is probed
            # beside the field and either standing refuses.
            my $group_standing = 0;
            for my $group ( $pgid, $rec->{pid} ) {
                next if !defined $group || $group !~ /\A\d+\z/ || $group <= 1;
                local $! = 0;
                $group_standing = 1 if kill( 0, -$group ) || $!{EPERM};
            }
            my $record_live = $self->_pid_is_running( $rec->{pid} )
              && !$self->_positively_foreign_pid( $rec->{pid} );
            $record_live ||= grep {
                $self->_pid_is_running( $_->[0] )
                  && !$self->_positively_foreign_pid( $_->[0] )
            } @{ $rec->{stored_pairs} || [] };
            if ( !$rec->{census_unjudged}
                && !$self->_pid_is_running( $rec->{pid} )
                && !$record_live
                && !$group_standing )
            {
                my $consumed = $self->_consume_ajax_spawn_record_if_clear(
                    $rec,
                    sub {
                        my ($current) = @_;
                        return 0 if $self->_pid_is_running( $current->{pid} );
                        return 0 if grep {
                            $self->_pid_is_running( $_->[0] )
                              && !$self->_positively_foreign_pid( $_->[0] )
                        } @{ $current->{stored_pairs} || [] };
                        my $current_group = $current->{pgid};
                        $current_group = $current->{pid}
                          if !defined $current_group
                          || $current_group !~ /\A\d+\z/
                          || $current_group <= 1;
                        for my $group ( $current_group, $current->{pid} ) {
                            next if !defined $group || $group !~ /\A\d+\z/ || $group <= 1;
                            local $! = 0;
                            return 0 if kill( 0, -$group ) || $!{EPERM};
                        }
                        return 1;
                    }
                );
                $unknown = 1 if !$consumed;
            }
            else {
                $unknown = 1;
                warn "d2 stop: recorded ajax pid $rec->{pid} census unjudged - no listing ever named its tree while it stood live; record retained, refusing clean\n"
                  if $rec->{census_unjudged};
            }
        }
        return $unknown ? 0 : 1;
    }
    if ( !@{$rows} ) {
        $self->_latch_unjudged_ajax_census($_) for @records;
        warn "d2 stop: process census returned no rows; records retained and stop refuses clean\n";
        return 0;
    }
    my @active;
    for my $rec (@records) {
        # A record whose worker's pid stands recycled is
        # not consumed here (issue 384, CodeRabbit finding
        # 4909684032): the record can carry retained pairs
        # from an earlier cash-out, and the retained-only
        # path below reaches exactly those - roots and
        # targets come back empty for a recycled worker,
        # the group signal is suppressed for that state,
        # and the retained pairs are signalled on their own
        # tokens. Unlinking at first sight of the recycling
        # would discard the pairs with the record.
        # Issue 618: a later listing proves only the worker's
        # current identity. It cannot account for a child
        # that may have left the tree during an earlier
        # unreadable census, so an existing latch stays set.
        if ( $self->_ajax_record_state( $rows, $rec ) eq 'live' ) {
            $rec->{_census_cleared} = 1;
        }
        $rec->{targets} = $self->_ajax_record_targets( $rows, $rec );
        $rec->{roots}   = $self->_ajax_record_roots( $rows, $rec );
        push @active, $rec;
    }
    return 1 if !@active;
    my %seen_record_file = map { $_->{file} => 1 } @records;

    # Issue 619 hostile: one verdict for a listing lost at
    # any point after the entry census - in the wait, at an
    # admit, at the re-read after the wait, after the fresh
    # grace, in the settle, in the escape's one re-read.
    # The twins used to disagree: the wait judged the worker
    # pid alone over a standing descendant, the re-reads
    # returned clean outright, the settle alone stood. A
    # cash-out that can no longer list has judged nothing
    # whole - not the last-known set, not a child born
    # inside the window, not records waiting to be admitted
    # - so it is standing, every record retained, the
    # last-known live pids named; the next cash-out that can
    # list judges it whole. The entry reading keeps its own
    # discipline above, where every named pid dead is clean.
    my $listing_lost = sub {
        my %seen;
        my @live = grep { !$seen{$_}++ && $self->_pid_is_running($_) }
          map {
            ( $_->{pid},
              ( map { $_->[0] } @{ $_->{stored_pairs} || [] } ),
              ( map { $_->[0] } @{ $_->{targets}      || [] } ),
              keys %{ $_->{roots} || {} } )
          } @active;
        warn "d2 stop: process listing lost mid-escalation with "
          . "recorded ajax pid $_ last known standing; record retained\n"
          for @live;
        warn "d2 stop: process listing lost mid-escalation; "
          . "recorded ajax trees unjudged whole, records retained\n"
          if !@live;
        return 0;
    };

    # The census's discoveries are written back into each
    # record before anything is signalled, so the retained
    # set survives this process: a stop's later cash-out of
    # the same record, in whichever process it runs, starts
    # from every pair this census validated.
    for my $rec (@active) {
        if ( !$self->_write_ajax_spawn_record($rec) ) {
            warn "Dashboard ajax spawn record $rec->{file} could not be updated with the census's retained pairs; they are carried in memory for this stop only\n";
        }
    }

    for my $rec (@active) {
        $self->_signal_ajax_record( $rows, $rec, $rec->{targets}, 'TERM', $own_group );
    }

    if ( $self->{_ajax_escape_cashout} ) {
        # The escape's bounded form (Q finding 4923131945,
        # reading ruled by Ryan): the TERM sweep above is
        # the whole of this call. One fresh listing judges
        # what the TERM felled, and a record with nothing
        # standing is consumed; what still stands keeps its
        # record, its KILL step deferred to the next
        # cash-out of the same record. No window, no KILL:
        # the exit this call precedes is the escape's
        # immediate one. The exit is the caller's whatever
        # stands; the verdict handed back is still honest -
        # standing or unjudged is never clean (issue 619).
        $rows = $self->_proc_tree_rows;
        return $listing_lost->() if !defined $rows;
        my $escape_standing = 0;
        for my $rec (@active) {
            if ( $rec->{census_unjudged}
                || $self->_ajax_record_anything_standing( $rows, $rec ) )
            {
                $escape_standing = 1;
                warn "d2 stop: recorded ajax pid $rec->{pid} census unjudged - no listing ever named its tree while it stood live; record retained, refusing clean\n"
                  if $rec->{census_unjudged};
            }
            else {
                my $consumed = $self->_consume_ajax_spawn_record_if_clear(
                    $rec,
                    sub {
                        my ($current) = @_;
                        return $self->_ajax_record_clear_on_fresh_census($current);
                    }
                );
                if ( !$consumed ) {
                    $escape_standing = 1;
                    warn "d2 stop: recorded ajax pid $rec->{pid} changed or could not be judged under its record lock; record retained\n";
                }
            }
        }
        return $escape_standing ? 0 : 1;
    }

    my $listing_failed = 0;
    my $waited         = 0;
    while ( $waited < 5 ) {
        my $standing = grep { $self->_ajax_record_anything_standing( $rows, $_ ) } @active;
        last if !$standing;
        _charged_sleep $self->_runtime_poll_interval;
        $waited += $self->_runtime_poll_interval;
        $rows = $self->_proc_tree_rows;
        if ( !defined $rows ) { $listing_failed = 1; last; }
        my ( $admitted, $admit_rows, $admit_failed ) =
          $self->_admit_ajax_records_published_since( \%seen_record_file,
            $own_group );
        if ($admit_failed) { $listing_failed = 1; last; }
        if ($admit_rows) {
            $rows = $admit_rows;
            push @active, @$admitted;
        }
        for my $rec (@active) {
            my $fresh = $self->_ajax_record_targets( $rows, $rec );
            my %known = map { $_->[0] => 1 } @{ $rec->{targets} };
            my @new = grep { !$known{ $_->[0] } } @$fresh;
            if (@new) {
                push @{ $rec->{targets} }, @new;
                my @new_pids = grep { $_ != $$ && $_ > 1 } map { $_->[0] } @new;
                $self->_gated_kill( 'TERM',
                    $self->_checked_proof( 'gate-bound-descent', @new_pids ),
                    @new_pids );
            }
            my $fresh_roots = $self->_ajax_record_roots( $rows, $rec );
            my @new_roots = grep { !exists $rec->{roots}{$_} } keys %$fresh_roots;
            if (@new_roots) {
                @{ $rec->{roots} }{ keys %$fresh_roots } = values %$fresh_roots;
                my @root_pids = grep { $_ != $$ && $_ > 1 } @new_roots;
                $self->_gated_kill( 'TERM',
                    $self->_checked_proof( 'gate-roots', @root_pids ),
                    @root_pids );
            }
            if ( @new || @new_roots ) {
                $self->_write_ajax_spawn_record($rec);
            }
        }
    }

    return $listing_lost->() if $listing_failed;

    $rows = $self->_proc_tree_rows;
    return $listing_lost->() if !defined $rows;
    my ( $admitted, $admit_rows, $admit_failed ) =
      $self->_admit_ajax_records_published_since( \%seen_record_file,
        $own_group );
    return $listing_lost->() if $admit_failed;
    if ($admit_rows) {
        $rows = $admit_rows;
        push @active, @$admitted;
    }
    if ( grep { $self->_ajax_record_anything_standing( $rows, $_ ) } @active ) {

        # Issue 479: a generation first found by the KILL
        # step's own walk - or a record admitted at it, TERMd
        # a moment ago - took the KILL with no TERM or no
        # grace before it. Fresh finds take their TERM here
        # and a bounded grace stands between that TERM and
        # any KILL below.
        my $fresh_termed = @$admitted ? 1 : 0;
        for my $rec (@active) {
            # The KILL step's walk is taken again, and what
            # it finds is merged into the retained set, never
            # put in its place: a pair an earlier listing -
            # or an earlier cash-out of this record -
            # retained stays in the set even when this walk
            # can no longer reach it, and is signalled below
            # on its own pid while its token still matches.
            my $fresh = $self->_ajax_record_targets( $rows, $rec );
            my %known = map { $_->[0] => 1 } @{ $rec->{targets} };
            my @new = grep { !$known{ $_->[0] } } @$fresh;
            push @{ $rec->{targets} }, @new;
            my $fresh_roots = $self->_ajax_record_roots( $rows, $rec );
            my @new_roots =
              grep { !exists $rec->{roots}{$_} } keys %$fresh_roots;
            @{ $rec->{roots} }{ keys %$fresh_roots } = values %$fresh_roots;
            my @fresh_pids = grep { $_ != $$ && $_ > 1 }
              ( ( map { $_->[0] } @new ), @new_roots );
            if (@fresh_pids) {
                $fresh_termed = 1;
                $self->_gated_kill( 'TERM',
                    $self->_checked_proof( 'gate-fresh-at-KILL-step',
                        @fresh_pids ),
                    @fresh_pids );
                $self->_write_ajax_spawn_record($rec);
            }
        }
        if ($fresh_termed) {

            # Issue 479, PR 582 review: the grace is two
            # seconds, and the KILL used to be judged whole
            # against the census taken before it, for every
            # active record, the old worker included - a
            # pid reissued inside the grace took a KILL
            # meant for the dead generation, where the
            # Windows road already re-proves its record
            # after its wait. The set each record TERMd is
            # carried across the grace as generations, the
            # listing is taken again after it, and the KILL
            # reaches only a carried pid still standing
            # under its own token there. Refreshing the
            # census whole instead would admit a root first
            # found after the grace to a KILL with no TERM
            # before it, the very shape the grace stands
            # against: what was born inside the grace takes
            # no KILL here, keeps its record standing below,
            # and is judged whole by the next cash-out. A
            # listing that fails after the grace sends no
            # KILL on the stale one and preserves the
            # records, the discipline of every re-read above.
            my %by_pid = map { $_->{pid} => $_ } @$rows;
            for my $rec (@active) {
                $rec->{_kill_generations} = {
                    map {
                        my $row = $by_pid{$_};
                        $_ => {
                            ticks   => $row ? $row->{ticks}   : undef,
                            started => $row ? $row->{started} : undef,
                        }
                    } $self->_ajax_record_signal_pids( $rows, $rec,
                        $rec->{targets} )
                };
            }
            my $grace = 0;
            while ( $grace < 2 ) {
                _charged_sleep( $self->_runtime_poll_interval, \&sleep );
                $grace += $self->_runtime_poll_interval;
            }
            $rows = $self->_proc_tree_rows;
            return $listing_lost->() if !defined $rows;
            %by_pid = map { $_->{pid} => $_ } @$rows;
            for my $rec (@active) {
                my $carried = delete $rec->{_kill_generations};
                my @individual = grep {
                    my $row = $by_pid{$_};
                    $row
                      && ( $row->{state} || '' ) ne 'Z'
                      && _generation_unchanged( $carried->{$_},
                        { ticks => $row->{ticks}, started => $row->{started} } );
                } keys %{$carried};
                $self->_gated_kill( 'KILL',
                    $self->_checked_proof(
                        'gate-roots-token-targets-retained-pairs', @individual ),
                    @individual );
            }
        }
        else {
            for my $rec (@active) {
                $self->_signal_ajax_record( $rows, $rec, $rec->{targets}, 'KILL',
                    $own_group );
            }
        }
        my $settle = 0;
        while ( $settle < 2 ) {
            $rows = $self->_proc_tree_rows;
            last if !defined $rows;
            last if !grep { $self->_ajax_record_anything_standing( $rows, $_ ) } @active;
            _charged_sleep $self->_runtime_poll_interval;
            $settle += $self->_runtime_poll_interval;
        }
    }

    return $listing_lost->() if !defined $rows;
    my $standing = 0;
    for my $rec (@active) {
        if ( $rec->{census_unjudged} ) {
            $standing = 1;
            warn "d2 stop: recorded ajax pid $rec->{pid} census unjudged - no listing ever named its tree while it stood live, so an out-of-group child may stand unknown; record retained, refusing clean\n";
        }
        elsif ( $self->_ajax_record_anything_standing( $rows, $rec ) ) {
            $standing = 1;

            # Issue 619: standing is named, pid by pid, not a
            # bare false - the tokenless group member no gate
            # proved and no signal touched stands in this list
            # beside a proven survivor, so the operator is told
            # who holds the record, never only that something
            # does.
            my %by_pid = map { $_->{pid} => $_ } @$rows;
            my %seen;
            my $rec_state = $self->_ajax_record_state( $rows, $rec );
            my @who = grep { !$seen{$_}++ && $by_pid{$_} && $by_pid{$_}{state} ne 'Z' }
              ( ( $rec_state eq 'live' ? $rec->{pid} : () ),
                ( $self->_ajax_record_state( $rows, $rec ) eq 'recycled' ? ()
                  : map { $_->{pid} }
                    grep { defined $rec->{pgid} && $_->{pgid} == $rec->{pgid}
                      && $self->_ajax_row_not_older_than_worker( $_, $rec )
                      && ( $_->{pid} == $rec->{pid}
                        || !$self->_positively_foreign_pid( $_->{pid} ) ) }
                    @$rows ),
                ( map { $_->[0] }
                    @{ $self->_ajax_record_retained_standing( $rows, $rec ) } ),
                keys %{ $self->_ajax_record_roots( $rows, $rec ) },
                ( map { $_->[0] } @{ $self->_ajax_record_targets( $rows, $rec ) } ) );
            @who = ( $rec->{pid} ) if !@who;
            warn "d2 stop: recorded ajax pid $_ still standing; "
              . "record retained\n"
              for @who;
        }
        else {
            my $consumed = $self->_consume_ajax_spawn_record_if_clear(
                $rec,
                sub {
                    my ($current) = @_;
                    return $self->_ajax_record_clear_on_fresh_census($current);
                }
            );
            if ( !$consumed ) {
                $standing = 1;
                warn "d2 stop: recorded ajax pid $rec->{pid} changed or could not be judged under its record lock; record retained\n";
            }
        }
    }
    return $standing ? 0 : 1;
}

# _numeric_pid($pid)
# Normalizes persisted pid values back to numeric scalars for lifecycle JSON
# output while preserving undef when no process id is available.
# Input: optional pid scalar.
# Output: numeric pid scalar or undef.
sub _numeric_pid {
    my ($pid) = @_;
    return undef if !defined $pid || $pid eq '';
    return $pid =~ /^\d+$/ ? $pid + 0 : $pid;
}



# _reap_child_processes(@pids)
# Reaps every direct child in one pid list when those children have already
# exited.
# Input: list of process id integers.
# Output: number of child processes reaped.
sub _reap_child_processes {
    my ( $self, @pids ) = @_;
    my $count = 0;
    for my $pid (@pids) {
        $count++ if $self->_reap_child_process($pid);
    }
    return $count;
}

# _wait_for_any_child_process($flags)
# Wraps waitpid for any direct child so the watchdog supervisor can reap exited
# adopted children without depending on implicit process cleanup.
# Input: waitpid flag integer such as WNOHANG.
# Output: reaped pid integer, zero when nothing is ready, or -1 when no child
# remains.
sub _wait_for_any_child_process {
    my ( $self, $flags ) = @_;
    return waitpid( -1, $flags );
}

# _reap_any_child_processes()
# Reaps every direct child that has already exited so long-lived runtime helper
# processes such as the collector watchdog do not accumulate zombies when they
# become the parent of dashboard-managed subprocesses.
# Input: none.
# Output: number of child processes reaped.
sub _reap_any_child_processes {
    my ($self) = @_;

    # A REAP MUST LEAVE THE EXIT STATUS AND ERRNO AS IT FOUND THEM. The
    # supervisor runs this from its CHLD handler, and on Linux that handler
    # is delivered straight after a system() the supervisor made itself,
    # between the system() and the statement that reads its exit status.
    # The wait below then finds no child and sets $? to -1 and $! to
    # ECHILD, so "system ...; return $? >> 8" read a failed command where
    # the command had exited 0 - the listener lookup came back empty and
    # the supervisor did not recognise its own recorded web. Both values
    # are restored when this sub returns, whichever caller it has.
    local $?;
    local $!;
    if ( is_windows() ) {
        # waitpid(-1) cannot see GoRoutine (CreateProcess) children, so
        # there is no wait-any equivalent on Windows. The spawn registry
        # knows every GoRoutine child this process started; reap the ones
        # that have already exited from there instead.
        require Developer::Dashboard::GoRoutine;
        return Developer::Dashboard::GoRoutine::reap_any_exited();
    }
    my $count = 0;
    while (1) {
        my $reaped = $self->_wait_for_any_child_process(1);
        last if !defined $reaped || $reaped <= 0;
        $count++;
    }
    return $count;
}

# _wait_for_windows_web_shutdown($pid, $port, $listener_pids, $proven_only, $host)
# Checks whether the Windows-managed web process and its listener port have
# both gone away after shutdown signals were sent.
# Input: optional saved pid, optional listen port, and array reference of
# listener pids discovered from persisted state.
# Output: boolean true while the web runtime still appears alive.
sub _wait_for_windows_web_shutdown {
    my ( $self, $pid, $port, $listener_pids, $proven_only, $host ) = @_;
    $host = $self->_resolved_web_host($host);
    my @listener_pids = ref($listener_pids) eq 'ARRAY' ? @{$listener_pids} : ();
    return 1 if $pid && kill 0, $pid;
    return 1 if grep { kill 0, $_ } @listener_pids;
    # R290: gate the PowerShell fallback on the port accepting, as the
    # readiness waits already do. Without the flag every poll while the
    # listener is gone pays the ~5s Get-NetTCPConnection fallback, and
    # this 30-poll shutdown wait burns ~150s and trips the 3-minute
    # fail-safe (proof 263 stalled here inside d2 restart, after test
    # 204, with zero test failures). With it, a gone listener costs one
    # fast netstat probe per poll; a live listener netstat cannot see is
    # still found once the port accepts.
    # Fifth CodeRabbit round, finding 4912894298: on a port
    # taken from the configuration alone, the wait is on the
    # listeners proven to be the serve's, not on any
    # listener the number alone finds - an unrelated service
    # standing on the configured port is not this stop's to
    # wait out. On a port the record named, the port's own
    # listeners are the serve's by the record, as before.
    if ($port) {
        my @standing = $self->_listener_pids_for_port( $port, 1, $host );
        @standing = $self->_proven_serve_listeners( $port, \@standing )
          if $proven_only;
        return 1 if scalar @standing;
        # Sixth CodeRabbit round, finding 4915492859: on
        # the proven-only read, an unrecorded listener the
        # proof cannot adopt is not proof that startup has
        # ended - a helper can be bound while its starter
        # has not yet written the pid and state the proof
        # reads, and Windows shows the launch command, not
        # the rewritten web title. A positively identified
        # start still in flight for the port is tracked
        # through that interval instead: the shutdown is
        # not complete while a start is still arriving.
        # The ownership requirement for signalling is
        # unchanged - the start is waited on, never
        # signalled from here.
        return 1
          if $proven_only
          && $self->_web_start_processes_for_port($port);
    }
    return 0;
}

# _wait_for_windows_proven_port_release($port, $host)
# The Windows branch's port-release wait on a port taken
# from the configuration alone (finding 4912894298): the
# same polling shape as _wait_for_port_release, judged on
# the listeners proven to be the serve's, so an unrelated
# listener on the configured port does not hold the stop
# for the wait's whole bound.
# Input: TCP port integer.
# Output: true when no proven listener stands on the port.
sub _wait_for_windows_proven_port_release {
    my ( $self, $port, $host ) = @_;
    return 1 if !$port;
    $host = $self->_resolved_web_host($host);
    # Finding 4915492859, as in the shutdown wait above:
    # the port is not released while a positively
    # identified start for it is still in flight, even
    # where no proven listener stands yet.
    for ( 1 .. 50 ) {
        my @standing = $self->_listener_pids_for_port( $port, 1, $host );
        return 1
          if !scalar $self->_proven_serve_listeners( $port, \@standing )
          && !$self->_web_start_processes_for_port($port);
        _charged_sleep 0.1;
    }
    my @standing = $self->_listener_pids_for_port( $port, 1, $host );
    return !scalar $self->_proven_serve_listeners( $port, \@standing )
      && !$self->_web_start_processes_for_port($port);
}

# _stop_loop_failures(@names)
# Issue 479: stops every named collector loop, attempting
# each whatever an earlier one did, and returns one line
# per collector not proven stopped, naming it and the
# runner's own error. The delegations that used to swallow
# a dying stop_loop - start rollbacks, the supervisor's
# exits - judge these lines instead: a caller already
# failing carries them in its death, a caller that must
# exit logs them and exits failed. Nobody reads an empty
# eval as a stopped collector, and the runner retains a
# failed collector's record either way.
# Input: list of collector name strings.
# Output: list of failure strings, empty when all stopped.
sub _stop_loop_failures {
    my ( $self, @names ) = @_;
    my @failures;
    for my $name (@names) {
        my $ok = eval {
            $self->{runner}->stop_loop( $name, { record_user_stop => 0 } );
            1;
        };
        next if $ok;
        my $error = $@ || 'unknown error';
        chomp $error;
        push @failures, "collector '$name' not proven stopped: $error";
    }
    return @failures;
}

# _rollback_stop_note(@names)
# Runs one start rollback's stops and renders what they
# could not prove stopped as the tail of the death the
# caller is already dying with, so a failed start never
# reads as a fleet put back the way it was found.
# Input: list of collector name strings.
# Output: empty string, or a note naming the survivors.
sub _rollback_stop_note {
    my ( $self, @names ) = @_;
    my @failures = $self->_stop_loop_failures(@names);
    return '' if !@failures;
    return '; rollback left standing: ' . join( '; ', @failures );
}

# start_collectors()
# Starts configured non-manual collectors in the background.
# Input: none.
# Output: list of started collector hashes.
sub start_collectors {
    my ( $self, %args ) = @_;
    my $progress = $args{progress};
    my %wanted = map { $_ => 1 } @{ $args{names} || [] };
    my @jobs = @{ $self->{config}->collectors };
    $self->_stop_disabled_collectors( jobs => \@jobs, progress => $progress, wanted => \%wanted );
    my @started;
    for my $job (@jobs) {
        next if ref($job) ne 'HASH';
        my $schedule = _job_schedule($job);
        my $name = $job->{name} || '(unnamed)';
        if (%wanted) {
            next if !$wanted{$name};
        }
        else {
            next if $schedule eq 'manual';
        }
        next if $self->_collector_disabled($job);
        $self->_progress_emit(
            $progress,
            {
                task_id => "start_collector:$name",
                status  => 'running',
                label   => "Start collector $name",
            }
        );
        my $pid = eval { $self->{runner}->start_loop($job) };
        if ($@) {
            my $error = $@;
            chomp $error;
            $error .= $self->_rollback_stop_note( map { $_->{name} } @started );
            $self->_progress_emit(
                $progress,
                {
                    task_id => "start_collector:$name",
                    status  => 'failed',
                    label   => "Start collector $name",
                }
            );
            die "Failed to start collector '$name': $error\n";
        }
        if ( defined $pid && !$self->_collector_runtime_ready( $job->{name}, $pid ) ) {
            my $rollback = $self->_rollback_stop_note(
                ( map { $_->{name} } @started ), $job->{name} );
            $self->_progress_emit(
                $progress,
                {
                    task_id => "start_collector:$name",
                    status  => 'failed',
                    label   => "Start collector $name",
                }
            );
            die "Failed to keep collector '$name' running after startup$rollback\n";
        }
        $self->_progress_emit(
            $progress,
            {
                task_id => "start_collector:$name",
                status  => 'done',
                label   => "Start collector $name",
            }
        );
        push @started, { name => $job->{name}, pid => $pid } if defined $pid;
    }
    $self->_merge_collector_supervisor_targets( [ map { $_->{name} } @started ] ) if @started;
    return @started;
}

# start_named_collector(%args)
# Starts one named collector loop, including on-demand manual collectors.
# Input: collector name string and optional progress callback.
# Output: hash reference with collector name and started pid.
sub start_named_collector {
    my ( $self, %args ) = @_;
    my $name = $args{name} || die "Missing collector name\n";
    my $job = $self->_collector_job_by_name($name);
    if ( $self->_collector_disabled($job) ) {
        $self->stop_collectors(
            names    => [$name],
            progress => $args{progress},
        );
        die "Collector '$name' is disabled\n";
    }
    my $loop_job = $self->_loop_job_for_named_start($job);
    my $progress = $args{progress};
    $self->_progress_emit(
        $progress,
        {
            task_id => "start_collector:$name",
            status  => 'running',
            label   => "Start collector $name",
        }
    );
    my $pid = eval { $self->{runner}->start_loop($loop_job) };
    if ($@) {
        my $error = $@;
        chomp $error;
        $self->_progress_emit(
            $progress,
            {
                task_id => "start_collector:$name",
                status  => 'failed',
                label   => "Start collector $name",
            }
        );
        die "Failed to start collector '$name': $error\n";
    }
    if ( defined $pid && !$self->_collector_runtime_ready( $name, $pid ) ) {
        my $rollback = $self->_rollback_stop_note($name);
        $self->_progress_emit(
            $progress,
            {
                task_id => "start_collector:$name",
                status  => 'failed',
                label   => "Start collector $name",
            }
        );
        die "Failed to keep collector '$name' running after startup$rollback\n";
    }
    $self->_progress_emit(
        $progress,
        {
            task_id => "start_collector:$name",
            status  => 'done',
            label   => "Start collector $name",
        }
    );
    $self->_merge_collector_supervisor_targets( [$name] );
    return {
        name => $name,
        pid  => $pid,
    };
}

# serve_all(%args)
# Starts the web service and ensures configured collector loops follow the same
# lifecycle action.
# Input: host, port, worker count, ssl flag, and foreground options.
# Output: hash reference describing the started web pid/result and collector actions.
sub serve_all {
    my ( $self, %args ) = @_;
    my $host = '127.0.0.1';
    $host = $args{host} if defined $args{host};
    my $port = 7890;
    $port = $args{port} if defined $args{port};
    my $workers = 1;
    $workers = $args{workers} if defined $args{workers};
    my $ssl = $args{ssl} ? 1 : 0;
    my $foreground = $args{foreground} ? 1 : 0;
    $self->_name_unproven_identity_records;

    if ($foreground) {
        my @collectors = $self->start_collectors( progress => $args{progress} );
        # The serve output's pid fields are numbers on every path
        # (see the note in the background branch below, item 106).
        for my $collector (@collectors) {
            $collector->{pid} = $collector->{pid} + 0 if defined $collector->{pid};
        }
        my $result = eval {
            $self->start_web(
                foreground => 1,
                host       => $host,
                port       => $port,
                workers    => $workers,
                ssl        => $ssl,
                $self->_web_session_flags(%args),
                starter_pid => $args{starter_pid},
            );
        };
        my $error = $@;
        my @stopped_collectors = $self->stop_collectors;
        die $error if $error;
        return {
            foreground         => 1,
            host               => $host,
            port               => $port,
            workers            => $workers,
            ssl                => $ssl,
            collectors         => \@collectors,
            stopped_collectors => \@stopped_collectors,
            result             => $result,
        };
    }

    my $pid = $self->_restart_web_with_retry(
        host     => $host,
        port     => $port,
        workers  => $workers,
        ssl      => $ssl,
        $self->_web_session_flags(%args),
        starter_pid => $args{starter_pid},
    );
    my @collectors = $self->start_collectors;
    # The serve output's pid fields are numbers whatever path
    # produced them (item 106): a spawn returns a number, but the
    # web start stringifies its pid on the way through its pidfile
    # write, and an adopted collector loop hands back its
    # pidfile's string - so without this the same field encodes
    # as a JSON number on one run and a quoted string on the
    # next. The values are normalised here, where serve_all
    # assembles the output.
    $pid = $pid + 0 if defined $pid;
    for my $collector (@collectors) {
        $collector->{pid} = $collector->{pid} + 0 if defined $collector->{pid};
    }
    return {
        host       => $host,
        port       => $port,
        workers    => $workers,
        ssl        => $ssl,
        pid        => $pid,
        collectors => \@collectors,
    };
}

# stop_collectors(%args)
# Stops selected managed collector loops, retaining an unproven live
# collector as a structured left-standing result for command callers.
# Input: optional progress callback, names array reference, structured result
# flag, include_configured flag controlling idle targets, and record_user_stop
# flag controlling whether idle configured jobs are recorded as user-stopped.
# Output: structured collector result hashes when requested; otherwise names.
sub stop_collectors {
    my ( $self, %args ) = @_;
    return $self->_under_stop_ceiling(
        sub { $self->_stop_collectors_work(%args) } );
}

# _stop_collectors_work(%args)
# stop_collectors' work itself, under the ceiling its entry
# set or inherited. Input and output: stop_collectors'. The include_configured
# and record_user_stop flags are distinct from structured result formatting.
sub _stop_collectors_work {
    my ( $self, %args ) = @_;
    my $progress = $args{progress};
    my %wanted = map { $_ => 1 } @{ $args{names} || [] };
    my $record_user_stop = exists $args{record_user_stop}
      ? ( $args{record_user_stop} ? 1 : 0 )
      : ( $args{structured} ? 1 : 0 );
    my $include_configured = exists $args{include_configured}
      ? ( $args{include_configured} ? 1 : 0 )
      : ( $args{structured} ? 1 : 0 );
    my @targets = $self->_collector_stop_targets( \%wanted, $include_configured );
    my @names = map { $_->{name} } @targets;
    my ( $supervisor_pid, $supervisor_error );
    if (%wanted) {
        my $supervisor_result = $self->_remove_collector_supervisor_targets( \@names );
        $supervisor_pid = $supervisor_result->{pid}
          if ref($supervisor_result) eq 'HASH'
          && ( $supervisor_result->{status} // '' ) eq 'left standing';
    }
    else {
        my $supervisor_result;
        my $supervisor_ok = eval {
            $supervisor_result = $self->_stop_collector_supervisor;
            1;
        };
        $supervisor_error = $@ || 'unknown collector supervisor stop failure'
          if !$supervisor_ok;
        $supervisor_pid = $supervisor_result->{pid}
          if ref($supervisor_result) eq 'HASH'
          && ( $supervisor_result->{status} // '' ) eq 'left standing';
    }
    my @stopped;
    for my $loop (@targets) {
        my $name = $loop->{name};
        $self->_progress_emit(
            $progress,
            {
                task_id => "stop_collector:$name",
                status  => 'running',
                label   => "Stop collector $name",
            }
        );
        my $loop_marker = defined $loop->{pid}
          ? $self->_runtime_marker_judgement( { pid => $loop->{pid} } )
          : undef;
        my $status = 'stopped';
        my $proven_snapshot =
          $loop->{runner_proven} && defined $loop->{pid}
          && !( defined $loop_marker && !$loop_marker )
          ? $self->_identity_snapshot( $loop->{pid} )
          : undef;
        # Issue 618: a collector proven standing through its
        # TERM and KILL, its workers standing, or group
        # survivors withheld unproven is this collector's
        # unclean verdict, never the fleet's fatality - the
        # re-die here left every collector after the survivor
        # unattempted and returned no verdict at all. Only
        # those standing shapes are consumed: an unknown scan
        # refusal and every other failure still travel as the
        # death they were, so unknown is never softened into
        # a list a caller could read clean.
        my $standing;
        my $is_standing = sub {
            my ($error) = @_;
            return defined $error
              && $error =~ /\ACollector '\Q$name\E' (?:did not stop after TERM and KILL|workers did not stop|process group survivors withheld|state-file cleanup was not confirmed)/;
        };
        my $pid = eval {
            $self->{runner}->stop_loop(
                $name, { record_user_stop => $record_user_stop } );
        };
        if ($@) {
            my $error = $@;
            chomp $error;
            if ( $is_standing->($error) ) {
                $standing = $error;
            }
            else {
                $self->_progress_emit(
                    $progress,
                    {
                        task_id => "stop_collector:$name",
                        status  => 'failed',
                        label   => "Stop collector $name",
                    }
                );
                die "Failed to stop collector '$name': $error\n";
            }
        }
        # Issue 479: the confirmation signals only a holder
        # proven this collector - the runner-proven
        # generation captured before stop_loop with its
        # token read and exact (F-E: an unreadable token
        # compared no generation at all, so the live holder
        # after stop_loop, recycled or not, took the
        # signals), or proof standing now. A
        # pidfile number the runner refused is named and
        # left standing, never TERMd and KILLd here.
        if ( $standing ) {
            # stop_loop already judged the survivor; no second
            # escalation runs over its verdict inside the same
            # ceiling.
        }
        elsif ( defined $loop->{pid} && $loop->{pid} =~ /^\d+$/
            && $self->_pid_is_running( $loop->{pid} )
            && !(
                ( $proven_snapshot
                    && defined $proven_snapshot->{ $loop->{pid} }
                    && $self->_identity_unchanged(
                        $proven_snapshot, $loop->{pid},
                        { kind => 'collector' } ) )
                || $self->_collector_pid_proven( $name, $loop->{pid} )
            ) )
        {
            warn "d2 stop: collector '$name' pidfile pid $loop->{pid} is unproven "
              . "(no own marker, no managed-loop proof); left standing\n";
            $status = 'left standing';
        }
        else {
            # Issue 479 hostile nine A3: the runner-proven
            # generation rides in as evidence the escalation
            # judges itself - a sealed proof beside the
            # snapshot captured before stop_loop, token exact
            # or nothing - never as a bare caller assertion
            # the escalation mints a basis from unchecked.
            my $ensured = eval {
                my $confirmed = $self->_ensure_collector_pid_stopped(
                    $name, $loop->{pid},
                    $proven_snapshot
                    ? { proof => $self->_checked_proof(
                            'caller-proven-collector', $loop->{pid} ),
                        snapshot => $proven_snapshot }
                    : undef );
                $confirmed ? 1 : 0;
            };
            if ( $@ ) {
                my $error = $@ || 'unknown error';
                chomp $error;
                die "$error\n" if !$is_standing->($error);
                $standing = $error;
            }
            elsif ( !$ensured ) {
                $standing = "collector '$name' pid $loop->{pid} is unproven; left standing";
            }
        }
        if ( $standing ) {
            warn "d2 stop: collector '$name' left standing: $standing; "
              . "record retained, remaining collectors continue\n";
            $self->_progress_emit(
                $progress,
                {
                    task_id => "stop_collector:$name",
                    status  => 'failed',
                    label   => "Stop collector $name",
                }
            );
            push @stopped, {
                name    => $name,
                pid     => defined $pid ? $pid : $loop->{pid},
                status  => 'left standing',
                details => $standing,
            };
            next;
        }
        $self->_progress_emit(
            $progress,
            {
                task_id => "stop_collector:$name",
                status  => $status eq 'stopped' ? 'done' : 'failed',
                label   => "Stop collector $name",
            }
        );
        push @stopped, {
            name   => $name,
            pid    => $pid,
            status => $status,
        };
    }
    if ( defined $supervisor_error ) {
        chomp $supervisor_error;
        die "Failed to stop collector supervisor: $supervisor_error\n";
    }
    if ( defined $supervisor_pid ) {
        push @stopped, {
            name    => 'collector-supervisor',
            pid     => $supervisor_pid,
            status  => 'left standing',
            details => 'collector supervisor remained live after its bounded stop attempt',
        };
    }
    return @stopped if $args{structured};
    # The plain road names only who stopped: a survivor in
    # this list was read stopped by every caller that maps it.
    return map { $_->{name} }
      grep { ( $_->{status} // '' ) eq 'stopped' } @stopped;
}

# _collector_pid_proven($name, $pid)
# Issue 479: whether a live holder is proven this
# collector now - this runtime's proven identity, or the
# runner's own managed-loop or state proof for this name,
# the same gate stop_loop itself holds. Another runtime's
# readable marker refuses outright. A pidfile number alone
# proves nothing.
# Input: collector name and pid. Output: boolean.
sub _collector_pid_proven {
    my ( $self, $name, $pid ) = @_;
    my $marker = $self->_runtime_marker_judgement( { pid => $pid } );
    return 0 if defined $marker && !$marker;

    # Issue 479: this runtime's marker alone is not a
    # collector - the serve, its workers and every child
    # carry it, so a collector stop could kill the runtime's
    # own unrecorded serve. A holder a token-exact record of
    # another kind names is that process; the collector
    # itself stands only on the runner's managed-loop shape
    # or its collector record below.
    for my $rec ( $self->_identity_records ) {
        next if !$self->_record_proves_pid( $rec, $pid );

        # Issue 479 hostile eight: collector records stand
        # in the set now, so this collector's own token-exact
        # record is its proof, not another process naming it.
        # A token-exact record of another kind, or of another
        # collector, still refuses outright.
        return 1
          if ( $rec->{kind} // '' ) eq 'collector'
          && ( !defined $rec->{name} || $rec->{name} eq $name );
        return 0;
    }
    my $runner = $self->{runner} or return 0;
    # Issue 618: the evals guard a runner that cannot answer,
    # never a scan the bound ended - that refusal travels,
    # or unknown reads as unproven and the live holder is
    # left under a clean verdict.
    local $@;
    my $managed = $runner->can('_is_managed_loop')
      ? eval { $runner->_is_managed_loop( $pid, $name ) } : undef;
    _rethrow_unknown_stop_scan($@);
    return 1 if $managed;
    $@ = '';
    my $confirmed = $runner->can('_state_confirms_managed_loop')
      ? eval { $runner->_state_confirms_managed_loop( $name, $pid ) } : undef;
    _rethrow_unknown_stop_scan($@);
    return 1 if $confirmed;
    return 0;
}

# _ensure_collector_pid_stopped($name, $pid, $evidence)
# Forces one targeted collector pid fully down after the runner has performed its
# own stop work so restart flows cannot get stuck behind a loop that survived
# state cleanup.
# Input: collector name string, optional collector pid integer, and
# optional runner-proven generation evidence (a sealed proof beside
# the start-token snapshot captured before stop_loop).
# Output: true when the target is confirmed down or already absent;
# false when an unproven live holder is named and left standing.
sub _ensure_collector_pid_stopped {
    my ( $self, $name, $pid, $evidence ) = @_;
    return 1 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    return 1 if !$self->_same_pid_namespace($pid);
    return 1 if !$self->_pid_is_running($pid);

    # Issue 479 hostile nine A3: the holder is judged here,
    # at the send, never taken on the caller's word. This
    # road minted caller-proven for any live number handed
    # in, so a caller whose filter had aged - or no filter
    # at all - TERMd whoever held the pid by then. Proof
    # standing now (_collector_pid_proven) carries it. So
    # does the one generation proof standing now cannot
    # re-make: on Linux a real loop's own title write has
    # overwritten its environ and command line, and
    # stop_loop has cleaned the loop record away, so the
    # runner-proven loop proves itself by nothing left on
    # disk or in the table - only the snapshot captured
    # while the runner still listed it, sealed beside its
    # proof and rechecked token exact here, names that
    # generation (F-E). A plain snapshot, a snapshot with
    # no token read, a changed token, another runtime's
    # marker, or a token-exact record of another kind or
    # another collector naming the holder is no evidence
    # at all: a refusal _collector_pid_proven made is never
    # overridden by the snapshot beside it.
    my $snapshot;
    if ( !$self->_collector_pid_proven( $name, $pid ) ) {
        my $captured =
          ref $evidence eq 'HASH' ? $evidence->{snapshot} : undef;
        my $offered = ref $captured eq 'HASH'
          && defined $captured->{$pid}
          && $self->_proof_targets( $evidence->{proof}, $pid );
        my $refused = !$offered;
        if ($offered) {
            my $marker = $self->_runtime_marker_judgement( { pid => $pid } );
            $refused = defined $marker && !$marker;
            for my $rec ( $refused ? () : $self->_identity_records ) {
                next if !$self->_record_proves_pid( $rec, $pid );
                $refused = 1
                  if ( $rec->{kind} // '' ) ne 'collector'
                  || ( defined $rec->{name} && $rec->{name} ne $name );
                last if $refused;
            }
        }
        if ( !$refused
            && $self->_identity_unchanged(
                $captured, $pid, { kind => 'collector' } ) )
        {
            $snapshot = $captured;
        }
        else {
            warn "d2 stop: collector '$name' pid $pid is unproven "
              . "(no managed-loop proof standing, no token-exact "
              . "runner-proven generation); left standing\n";
            return 0;
        }
    }
    # The generation the TERM goes to, captured at the send
    # where the holder proved itself now, and rechecked
    # before KILL below either way.
    $snapshot ||= $self->_identity_snapshot($pid);
    $self->_gated_signal( 'TERM',
        $self->_checked_proof( 'caller-proven-collector', $pid ), $pid );
    for ( 1 .. 20 ) {
        last if !$self->_pid_is_running($pid);
        _charged_sleep 0.1;
    }

    # Rechecked before KILL: the generation the TERM went
    # to, token exact; where no token was readable only
    # proof still standing at the gate carries it, never
    # the absence itself (issue 479 F-E).
    if ( $self->_pid_is_running($pid)
        && $self->_identity_unchanged( $snapshot, $pid,
            { kind => 'collector' } ) )
    {
        $self->_gated_signal( 'KILL',
            $self->_checked_proof( 'token-exact-unchanged', $pid ), $pid );
        for ( 1 .. 20 ) {
            last if !$self->_pid_is_running($pid);
            _charged_sleep 0.1;
        }
    }

    $self->_reap_child_process($pid);
    # A positively changed token is a different holder, not
    # this collector standing. Unknown - the token stopped
    # reading, or none was read and no proof stands - is the
    # proven collector still standing with its KILL
    # withheld, and withheld is never success.
    die "Collector '$name' did not stop after TERM and KILL\n"
      if $self->_pid_is_running($pid)
      && $self->_generation_state( $snapshot, $pid, kind => 'collector' )
      ne 'changed';
    return 1;
}

# _collector_supervisor_targets_without($names)
# Returns the current watchdog target set after removing one explicit list of
# collector names so targeted lifecycle commands can pause supervision without
# losing the remaining watched fleet.
# Input: array reference of collector names to remove.
# Output: ordered list of remaining watched collector names.
sub _collector_supervisor_targets_without {
    my ( $self, $names ) = @_;
    my %remove = map { $_ => 1 } $self->_normalized_collector_watch_names($names);
    my $state = $self->_collector_supervisor_state || {};
    return grep { !$remove{$_} } @{ $state->{watched_names} || [] };
}

# _collector_stop_targets($wanted, $include_configured)
# Resolves the collector loops that a stop request should target, including
# state-backed fallbacks when process-title discovery has not caught up yet.
# Input: hash reference of wanted collector names, or an empty hash for "all",
# and a boolean deciding whether unstarted configured jobs are included.
# Output: ordered list of collector loop hash references.
sub _collector_stop_targets {
    my ( $self, $wanted, $include_configured ) = @_;
    $wanted ||= {};
    my %wanted = %{$wanted};
    my @running = $self->{runner}->running_loops;
    # Issue 479: a loop the runner itself lists as running
    # is one its own gate proved (managed-loop or state
    # proof); a pidfile or state fallback below is a number
    # until proven. The provenance rides with the target so
    # the stop confirmation never has to guess it back.
    my @targets = map { +{ %$_, runner_proven => 1 } } grep {
        my $name = $_->{name};
        $name && ( !%wanted || $wanted{$name} );
    } @running;
    my %present = map { $_->{name} => 1 } @targets;

    for my $name ( $self->_collector_stop_fallback_names( \%wanted ) ) {
        next if $present{$name}++;
        next if !$self->{runner}->can('loop_state');
        my $state = eval { $self->{runner}->loop_state($name) };
        $state = {} if !$state || ref($state) ne 'HASH';
        my $pidfile = File::Spec->catfile( $self->{paths}->collectors_root, "$name.pid" );
        my $pid = $state->{pid};
        if ( -f $pidfile ) {
            open my $fh, '<', $pidfile or die "Unable to read $pidfile: $!";
            my $pid_text = <$fh>;
            close $fh;
            chomp $pid_text if defined $pid_text;
            $pid = $pid_text if defined $pid_text && $pid_text =~ /^\d+$/;
            push @targets, {
                name  => $name,
                pid   => $pid,
                state => $state,
            };
            next;
        }
        next if !defined $pid || $pid !~ /^\d+$/ || $pid < 1 || !kill 0, $pid;
        next if ( $state->{name} || '' ) ne $name;
        next if ( $state->{status} || '' ) !~ /^(?:starting|running|error)$/;
        push @targets, {
            name  => $name,
            pid   => $pid,
            state => $state,
        };
    }

    # On an explicit user stop, the target set is the configured collectors, not
    # the loop-evidence set: loop evidence above decided whether
    # there is a loop to kill, but a configured collector with no
    # loop evidence (never run, or added by a config edit) is still
    # a stop target, so its stop is recorded like any other. Plain
    # internal callers keep the loop-evidence set alone. A name
    # that is not a configured collector stays unresolvable. (The
    # fallback loop above marks every name it merely checked in
    # %present, so membership here is read from the targets
    # themselves.)
    if ($include_configured) {
        my %targeted = map { $_->{name} => 1 } @targets;
        for my $name ( $self->_configured_collector_names ) {
            next if $targeted{$name}++;
            next if %wanted && !$wanted{$name};
            push @targets, { name => $name, pid => undef, state => {} };
        }
    }

    @targets = sort { $a->{name} cmp $b->{name} } @targets;
    return @targets;
}

# _configured_collector_names()
# The names of the collectors the current configuration defines,
# read tolerantly: the production config object answers collectors(),
# a plain configuration hash carries the same list as a field.
# Input: none.
# Output: ordered list of collector name strings.
sub _configured_collector_names {
    my ($self) = @_;
    my $config = $self->{config} or return ();
    my $jobs;
    if ( ref($config) eq 'HASH' ) {
        $jobs = $config->{collectors};
    }
    else {
        $jobs = eval { $config->collectors };
    }
    return () if ref($jobs) ne 'ARRAY';
    my %seen;
    my @names;
    for my $job ( @{$jobs} ) {
        my $name = ref($job) eq 'HASH' ? ( $job->{name} || '' ) : '';
        next if $name eq '' || $seen{$name}++;
        push @names, $name;
    }
    return @names;
}

# _collector_stop_fallback_names($wanted)
# Enumerates collector names whose persisted loop state should be checked when
# process-title discovery misses a live collector loop.
# Input: hash reference of wanted collector names, or an empty hash for "all".
# Output: ordered list of collector name strings.
sub _collector_stop_fallback_names {
    my ( $self, $wanted ) = @_;
    $wanted ||= {};
    return sort keys %{$wanted} if %{$wanted};
    return () if !$self->{runner}->can('loop_state');

    my %seen;
    my @names;
    for my $job ( @{ $self->{config}->collectors || [] } ) {
        my $name = ref($job) eq 'HASH' ? ( $job->{name} || '' ) : '';
        next if $name eq '' || $seen{$name}++;
        push @names, $name;
    }

    my $collectors_root = eval { $self->{paths}->collectors_root };
    if ( defined $collectors_root && $collectors_root ne '' && -d $collectors_root ) {
        opendir( my $dh, $collectors_root ) or die "Unable to read $collectors_root: $!";
        for my $entry ( grep { /\.pid\z/ } sorted_dir_entries($dh) ) {
            my ($name) = $entry =~ /\A(.*)\.pid\z/;
            next if $name eq '' || $seen{$name}++;
            push @names, $name;
        }
        closedir($dh);
    }

    return @names;
}

# stop_all(%args)
# Names legacy identities before stopping managed collectors,
# then stops collectors and the web service. An identity-census
# failure is reported after both teardown attempts, so it cannot
# block the independent collector cleanup.
# Input: optional progress callback and structured flag for collector results.
# Output: hash reference describing the web and collector stop results.
sub stop_all {
    my ( $self, %args ) = @_;
    return $self->_under_stop_ceiling(
        sub {
            my $census_ok = eval { $self->_name_unproven_identity_records; 1 };
            my $census_error = $census_ok ? undef : ( $@ || 'unknown identity census failure' );
            my ( @collector_results, $collector_error );
            my $collectors_ok = eval {
                @collector_results = $self->stop_collectors(
                    progress => $args{progress}, structured => 1,
                    include_configured => 1,
                    record_user_stop => $args{structured} ? 1 : 0 );
                1;
            };
            $collector_error = $@ || 'unknown collector stop failure'
              if !$collectors_ok;
            my ( $web_pid, $web_ok, $web_error );
            $web_ok = eval {
                local $self->{_stop_all_identity_census_done} = 1;
                $web_pid = $self->stop_web( progress => $args{progress} );
                1;
            };
            $web_error = $@ || 'unknown web stop failure' if !$web_ok;
            if ( defined $census_error || defined $collector_error || defined $web_error ) {
                chomp $census_error if defined $census_error;
                chomp $collector_error if defined $collector_error;
                chomp $web_error if defined $web_error;
                die join( '; ', grep { defined && $_ ne '' }
                    ( defined $census_error ? "identity census failed: $census_error" : undef,
                      defined $collector_error ? "collector stop failed: $collector_error" : undef,
                      defined $web_error ? "web stop failed: $web_error" : undef ) ) . "\n";
            }
            my @collectors = map { $_->{name} }
              grep { ( $_->{status} // '' ) eq 'stopped' }
              @collector_results;
            my @collector_output = $args{structured}
              ? @collector_results
              : @collectors;
            return {
                web_pid          => $web_pid,
                collectors       => \@collector_output,
                collector_results => \@collector_results,
            };
        }
    );
}

# restart_all(%args)
# Restarts collectors and the web service together.
# Input: host, port, worker-count, and ssl options.
# Output: hash reference describing stopped and restarted processes.
sub restart_all {
    my ( $self, %args ) = @_;
    my $host = '127.0.0.1';
    if ( defined $args{host} ) {
        $host = $args{host};
    }
    my $port = 7890;
    if ( defined $args{port} ) {
        $port = $args{port};
    }
    my $workers = 1;
    if ( defined $args{workers} ) {
        $workers = $args{workers};
    }
    my $ssl = $args{ssl} ? 1 : 0;
    # Issue 862: adopt the running record's session flags before
    # the stop takes the record down, unless the caller named them.
    my %session = $self->_adopt_running_session_flags(
        $self->_web_session_flags(%args) );
    my %progress_args = defined $args{progress} ? ( progress => $args{progress} ) : ();
    my $stopped = $self->stop_all(%progress_args);
    my @collector_results = @{ $stopped->{collector_results} || [] };
    my @standing_collectors =
      grep { ( $_->{status} // '' ) ne 'stopped' } @collector_results;
    my %loopable = map { $_->{name} => 1 }
      grep { ref($_) eq 'HASH' && defined $_->{name} && $_->{name} ne ''
          && _job_schedule($_) ne 'manual' }
      @{ $self->{config}->collectors };
    my @restart_names = map { $_->{name} }
      grep { ( $_->{status} // '' ) eq 'stopped' && $loopable{ $_->{name} // '' } }
      @collector_results;
    my $supervisor_standing =
      grep { ( $_->{name} // '' ) eq 'collector-supervisor' } @standing_collectors;
    my @collectors = !$supervisor_standing && @restart_names
      ? $self->start_collectors( names => \@restart_names, %progress_args )
      : ();
    my @restart_withheld = $supervisor_standing
      ? map {
            {
                name    => $_,
                status  => 'not restarted',
                details => 'collector supervisor remained live; restart withheld',
            }
        } @restart_names
      : ();

    # Issue 479 hostile nine A2: stop_web 0 is a generation
    # left standing, its record retained - never undef (down
    # already) and never a stopped pid. No web start runs over
    # it: start_web hands a satisfying survivor straight back,
    # and a start the standing guard cannot prove can clean
    # the retained record away and spawn beside an unproven
    # holder. The collectors this restart stopped are already
    # back above; the web is reported left standing with no
    # restarted pid, so no caller can write restarted over a
    # serve nobody stopped.
    if ( defined $stopped->{web_pid}
        && ( !$stopped->{web_pid}
          || ( !ref( $stopped->{web_pid} ) && $stopped->{web_pid} eq 'cleanup_failed' ) ) ) {
        $self->_progress_emit(
            $args{progress},
            {
                task_id => 'start_web',
                status  => 'failed',
                label   => 'Start dashboard web service',
            }
        );
        return {
            stopped    => $stopped,
            collectors => \@collectors,
            standing_collectors => \@standing_collectors,
            restart_withheld => \@restart_withheld,
            web_pid    => undef,
            web_status => _stop_web_status( $stopped->{web_pid} ),
        };
    }
    my $web_pid = $self->_restart_web_with_retry(
        host     => $host,
        port     => $port,
        workers  => $workers,
        ssl      => $ssl,
        %session,
        %progress_args,
    );
    return {
        stopped    => $stopped,
        collectors => \@collectors,
        standing_collectors => \@standing_collectors,
        restart_withheld => \@restart_withheld,
        web_pid    => $web_pid,
        web_status => 'restarted',
    };
}

# _stop_web_status($stopped)
# stop_web's verdicts in words: a pid stopped, 0 left
# standing with its record retained, undef not running, and
# C<cleanup_failed> when teardown ended but state remains.
# Input: a stop_web return. Output: status string.
sub _stop_web_status {
    my ($stopped) = @_;
    return 'cleanup unconfirmed'
      if defined $stopped && !ref($stopped) && $stopped eq 'cleanup_failed';
    return 'stopped'       if $stopped;
    return 'left standing' if defined $stopped;
    return 'not running';
}

# stop_target(%args)
# Stops the requested runtime scope: all, web, all collectors, or one named collector.
# Input: scope string, optional collector name, and optional progress callback.
# Output: hash reference describing the stopped runtime entities.
sub stop_target {
    my ( $self, %args ) = @_;
    my $scope = $args{scope} || 'all';
    my %result = (
        action     => 'stop',
        scope      => $scope,
        target     => defined $args{name} && $args{name} ne '' ? $args{name} : ( $scope eq 'collector' ? 'all' : 'dashboard' ),
        collectors => [],
    );

    if ( $scope eq 'web' ) {
        my $pid = $self->stop_web( progress => $args{progress} );
        $result{web_pid} = $pid;
        # Issue 479 hostile eight: no stopped pid is never
        # written stopped, and the two nots read apart: 0 is
        # a generation left standing, record retained and
        # named in the warning; undef is not running.
        $result{web} = {
            pid     => _numeric_pid($pid),
            status  => _stop_web_status($pid),
            details => 'dashboard web service',
        };
        return \%result;
    }

    if ( $scope eq 'collector' ) {
        my @names = defined $args{name} && $args{name} ne '' ? ( $args{name} ) : ();
        my @collectors = $self->stop_collectors(
            progress   => $args{progress},
            ( @names ? ( names => \@names ) : () ),
            structured => 1,
        );
        if ( !@collectors ) {
            @collectors = (
                {
                    name    => @names ? $names[0] : 'all',
                    status  => 'not running',
                    details => 'no running collectors',
                }
            );
        }
        $result{collectors} = \@collectors;
        return \%result;
    }

    my $stopped = $self->stop_all( progress => $args{progress}, structured => 1 );
    $result{web_pid} = $stopped->{web_pid};
    $result{web} = {
        pid     => _numeric_pid( $stopped->{web_pid} ),
        status  => _stop_web_status( $stopped->{web_pid} ),
        details => 'dashboard web service',
    };
    $result{collectors} = [
        @{ $stopped->{collector_results} || [
            map { { name => $_, status => 'stopped' } }
              @{ $stopped->{collectors} || [] }
        ] }
    ];
    return \%result;
}

# restart_target(%args)
# Restarts the requested runtime scope: all, web, all collectors, or one named collector.
# Input: scope string, optional collector name, host, port, workers, ssl, and optional progress callback.
# Output: hash reference describing the restarted runtime entities.
sub restart_target {
    my ( $self, %args ) = @_;
    my $scope = $args{scope} || 'all';
    my $host = defined $args{host} ? $args{host} : '127.0.0.1';
    my $port = defined $args{port} ? $args{port} : 7890;
    my $workers = defined $args{workers} ? $args{workers} : 1;
    my $ssl = $args{ssl} ? 1 : 0;

    my %result = (
        action     => 'restart',
        scope      => $scope,
        target     => defined $args{name} && $args{name} ne '' ? $args{name} : ( $scope eq 'collector' ? 'all' : 'dashboard' ),
        collectors => [],
    );

    if ( $scope eq 'web' ) {
        # Issue 862: as restart_all - the running record's session
        # flags are adopted before the stop, unless named here.
        my %session = $self->_adopt_running_session_flags(
            $self->_web_session_flags(%args) );
        my $pid = $self->stop_web( progress => $args{progress} );

        # Issue 479 hostile nine A2, as restart_all: 0 left a
        # generation standing, record retained, so no start
        # runs over it and the survivor is never reported
        # restarted. Undef (down already) and a stopped pid
        # both start below, 0 and undef read apart.
        if ( defined $pid
            && ( !$pid || ( !ref($pid) && $pid eq 'cleanup_failed' ) ) ) {
            $self->_progress_emit(
                $args{progress},
                {
                    task_id => 'start_web',
                    status  => 'failed',
                    label   => 'Start dashboard web service',
                }
            );
            $result{stopped_web_pid} = $pid;
            $result{web_pid}         = undef;
            $result{web}             = {
                pid     => undef,
                status  => _stop_web_status($pid),
                details => $pid eq 'cleanup_failed'
                  ? 'web teardown completed but state-file cleanup failed; no second serve started'
                  : 'stop left a generation standing; record retained, no second serve started',
            };
            return \%result;
        }
        my $web_pid = $self->_restart_web_with_retry(
            host     => $host,
            port     => $port,
            workers  => $workers,
            ssl      => $ssl,
            %session,
            progress => $args{progress},
        );
        $result{stopped_web_pid} = $pid;
        $result{web_pid} = $web_pid;
        $result{web} = {
            pid     => $web_pid,
            status  => 'restarted',
            details => "$host:$port workers=$workers ssl=$ssl",
        };
        return \%result;
    }

    if ( $scope eq 'collector' ) {
        my @names = defined $args{name} && $args{name} ne '' ? ( $args{name} ) : ();
        my @stopped = $self->stop_collectors(
            progress   => $args{progress},
            ( @names ? ( names => \@names ) : () ),
            structured => 1,
        );
        # Issue 618: a collector left standing is never started
        # over and never written restarted; it rides into the
        # result with the stop's own verdict.
        my @standing =
          grep { ( $_->{status} // '' ) ne 'stopped' } @stopped;
        @stopped = grep { ( $_->{status} // '' ) eq 'stopped' } @stopped;
        my %standing_names = map { $_->{name} => 1 }
          grep { defined $_->{name} && $_->{name} ne '' } @standing;
        my @withheld_names = grep { !$standing_names{$_} }
          ( @names ? @names : map { $_->{name} } @stopped );
        my @restart_withheld = @standing
          ? map {
                {
                    name    => $_,
                    pid     => undef,
                    status  => 'not restarted',
                    details => 'a collector or supervisor remained live; restart withheld',
                }
            } @withheld_names
          : ();
        my @started;
        if (@names) {
            @started = ( $self->start_named_collector( name => $names[0], progress => $args{progress} ) )
              if !@standing;
        }
        elsif ( @stopped || @standing ) {
            # Restart the collectors that were actually running, including
            # manual ones. start_collectors with no names skips manual
            # collectors, so restart each stopped collector by name. A live
            # supervisor prevents every start in this scope as it does in
            # restart_all.
            @started = map { $self->start_named_collector( name => $_->{name}, progress => $args{progress} ) }
              @stopped if !@standing;
        }
        else {
            @started = $self->start_collectors(
                progress => $args{progress},
            );
        }
        my %stopped = map { $_->{name} => $_ } @stopped;
        $result{collectors} = [
            ( map {
                {
                    name   => $_->{name},
                    pid    => $_->{pid},
                    status => 'restarted',
                    details => defined $stopped{ $_->{name} } ? 'stopped then started' : 'started',
                }
            } @started ),
            ( map {
                {
                    name    => $_->{name},
                    pid     => $_->{pid},
                    status  => 'left standing',
                    details => $_->{details}
                      || 'stop left the collector standing; no second loop started',
                }
            } @standing ),
            @restart_withheld,
        ];
        return \%result;
    }

    my $restarted = $self->restart_all(
        host     => $host,
        port     => $port,
        workers  => $workers,
        ssl      => $ssl,
        # Issue 862: the session flags a caller named ride the
        # all-scope call too, a defined false included - dropping
        # them here left restart_all's adoption to re-apply the
        # old record's values over the caller's explicit word,
        # the opposite of what the web scope does above.
        ( defined $args{no_editor}     ? ( no_editor     => $args{no_editor} )     : () ),
        ( defined $args{no_indicators} ? ( no_indicators => $args{no_indicators} ) : () ),
        progress => $args{progress},
    );
    $result{stopped} = $restarted->{stopped};
    $result{web_pid} = $restarted->{web_pid};

    # Issue 479 hostile nine A2: the all scope carries
    # restart_all's own web verdict, never a restarted of
    # its own over a generation the stop left standing.
    my $web_status = $restarted->{web_status} || 'restarted';
    $result{web} = {
        pid     => $restarted->{web_pid},
        status  => $web_status,
        details => $web_status eq 'restarted'
        ? "$host:$port workers=$workers ssl=$ssl"
        : 'stop left a generation standing; record retained, no second serve started',
    };
    my %stopped_collectors =
      map { $_ => 1 } @{ $restarted->{stopped}{collectors} || [] };
    $result{collectors} = [
        ( map {
            {
                name    => $_->{name},
                pid     => $_->{pid},
                status  => 'restarted',
                details => $stopped_collectors{ $_->{name} }
                ? 'stopped then started'
                : 'started',
            }
        } @{ $restarted->{collectors} || [] } ),
        ( map {
            {
                name    => $_->{name},
                pid     => $_->{pid},
                status  => 'left standing',
                details => $_->{details}
                  || 'stop left the collector standing; no second loop started',
            }
        } @{ $restarted->{standing_collectors} || [] } ),
        ( map {
                {
                    name    => $_->{name},
                    pid     => undef,
                    status  => $_->{status},
                    details => $_->{details},
                }
            } @{ $restarted->{restart_withheld} || [] } ),
      ];
    return \%result;
}

# _collector_job_by_name($name)
# Finds one configured collector job by name.
# Input: collector name string.
# Output: collector job hash reference or dies when it is unknown.
sub _collector_job_by_name {
    my ( $self, $name ) = @_;
    die "Missing collector name\n" if !defined $name || $name eq '';
    for my $job ( @{ $self->{config}->collectors } ) {
        next if ref($job) ne 'HASH';
        next if ( $job->{name} || '' ) ne $name;
        return $job;
    }
    die "Unknown collector '$name'\n";
}

# _collector_disabled($job)
# Returns whether one collector job is explicitly disabled in config.
# Input: collector job hash reference.
# Output: boolean true when the collector should not be started.
sub _collector_disabled {
    my ( $self, $job ) = @_;
    return 0 if ref($job) ne 'HASH';
    return $job->{disable} ? 1 : 0;
}

# _stop_disabled_collectors(%args)
# Stops running collectors that are explicitly disabled in config before the
# startup loop continues with enabled jobs.
# Input: collector jobs array reference, optional progress callback, and
# optional wanted-name hash reference for scoped starts.
# Output: ordered list of disabled collector names that were targeted for stop.
sub _stop_disabled_collectors {
    my ( $self, %args ) = @_;
    my $jobs = $args{jobs};
    return () if ref($jobs) ne 'ARRAY';
    my $wanted = ref( $args{wanted} ) eq 'HASH' ? $args{wanted} : {};
    my %disabled;
    for my $job ( @{$jobs} ) {
        next if !$self->_collector_disabled($job);
        my $name = $job->{name} || '';
        next if $name eq '';
        next if %{$wanted} && !$wanted->{$name};
        $disabled{$name} = 1;
    }
    my @names = sort keys %disabled;
    return () if !@names;
    $self->stop_collectors(
        names    => \@names,
        progress => $args{progress},
    );
    return @names;
}

# _job_schedule($job)
# Resolves the schedule name of one collector job hash: the explicit schedule
# when present, otherwise cron, interval, or manual from the other fields.
# Input: collector job hash reference.
# Output: schedule name string (never empty).
sub _job_schedule {
    my ($job) = @_;
    return $job->{schedule} if $job->{schedule};
    return 'cron'     if $job->{cron};
    return 'interval' if $job->{interval};
    return 'manual';
}

# _loop_job_for_named_start($job)
# Normalizes one collector job into a loopable schedule for explicit named starts.
# Input: collector job hash reference.
# Output: collector job hash reference ready for CollectorRunner::start_loop.
sub _loop_job_for_named_start {
    my ( $self, $job ) = @_;
    my %loop_job = %{$job || {}};
    my $schedule = _job_schedule( \%loop_job );
    if ( $schedule eq 'manual' ) {
        $loop_job{interval} = defined $loop_job{interval} && $loop_job{interval} =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/ && $loop_job{interval} > 0 && $loop_job{interval} - $loop_job{interval} == 0 ? $loop_job{interval} + 0 : 30;
        $loop_job{schedule} = 'interval';
    }
    return \%loop_job;
}

# _supervise_collectors_once(%args)
# Runs one watchdog pass across the requested collector names, restarting
# unexpectedly-dead loops until the restart threshold is exceeded.
# Input: names array reference.
# Output: hash reference with restarted and attention arrays.
sub _supervise_collectors_once {
    my ( $self, %args ) = @_;
    my @names = $self->_normalized_collector_watch_names( $args{names} );
    my %running = map { $_->{name} => $_ } $self->{runner}->running_loops;
    my %result = (
        restarted => [],
        attention => [],
    );

    for my $name (@names) {
        my $outcome = $self->_supervise_one_collector( $name, $running{$name} );
        next if !$outcome;
        push @{ $result{ $outcome->{bucket} } }, $outcome->{entry};
    }

    return \%result;
}

# _supervise_one_collector($name, $running_entry)
# Runs one watchdog pass for a single named collector: checks whether it is
# stalled or dead, stops and restarts it if the restart budget allows, and
# records the outcome via the same status-writing and logging calls the
# original inline loop body used.
# Input: collector name, and its running_loops entry if currently running
# (undef otherwise).
# Output: undef when the collector needed no action (running and healthy);
# otherwise a hash reference with "bucket" ('restarted' or 'attention') and
# "entry" (the hash to push onto that bucket).
sub _supervise_one_collector {
    my ( $self, $name, $running_entry ) = @_;

    my $job = eval { $self->_collector_job_by_name($name) };
    if ( !$job ) {
        my $error = $@;    # _collector_job_by_name always dies (setting $@) when it yields a false job, so $@ is the message
        $self->_mark_collector_watchdog_attention(
            $name,
            $error,
            restart_count => 0,
        );
        return { bucket => 'attention', entry => { name => $name, reason => $error } };
    }

    my $status = $self->{collectors}->read_status($name) || {};
    my $stalled = $running_entry
      ? $self->_collector_stalled_for_watchdog( $job, $status, $running_entry )
      : 0;
    return undef if $running_entry && !$stalled;

    my $stopped_stalled = 0;
    if ($running_entry) {
        my $ok = eval {
            $self->{runner}->stop_loop( $name, { record_user_stop => 0 } );
            1;
        };
        if ( !$ok ) {
            my $error = $@;    # the failed stop_loop eval always leaves a truthy $@, so it carries the message
            chomp $error;
            # Issue 479: the verdict was already judged
            # here - attention, no restart over the standing
            # loop - but the attention write marked the
            # collector not running, which is the one thing
            # the failed stop had not proven.
            $self->_mark_collector_watchdog_attention(
                $name,
                $error,
                restart_count  => 0,
                retain_running => 1,
            );
            return { bucket => 'attention', entry => { name => $name, reason => $error } };
        }
        $stopped_stalled = 1;
    }

    my ( $restart_count, $window_started_at, $window_started_epoch ) =
      $self->_collector_watchdog_window($status);
    my $observed_at_epoch = time;
    my $observed_at = _now_iso8601( tz => "utc" );
    $restart_count++;

    if ( $restart_count > $self->_collector_restart_limit ) {
        my $message = sprintf
          "Collector '%s' stopped unexpectedly too many times within %s seconds; manual investigation is required",
          $name, $self->_collector_restart_window_seconds;
        $self->_mark_collector_watchdog_attention(
            $name,
            $message,
            observed_at            => $observed_at,
            observed_at_epoch      => $observed_at_epoch,
            restart_count          => $restart_count,
            window_started_at      => $window_started_at,
            window_started_epoch   => $window_started_epoch,
        );
        return { bucket => 'attention', entry => { name => $name, reason => $message } };
    }

    my $loop_job = $self->_loop_job_for_named_start($job);
    my $pid = eval { $self->{runner}->start_loop($loop_job) };
    my $start_error = $@;
    my @cleanup_failures;
    if ( !$start_error && defined $pid && !$self->_collector_runtime_ready( $name, $pid ) ) {
        @cleanup_failures = $self->_stop_loop_failures($name);
        $start_error = "Failed to keep collector '$name' running after watchdog restart"
          . ( @cleanup_failures
            ? '; cleanup left standing: ' . join( '; ', @cleanup_failures )
            : '' )
          . "\n";
    }

    if ($start_error) {
        chomp $start_error;
        $self->{collectors}->write_status(
            $name,
            {
                # Issue 479: a cleanup stop that was not
                # proven stopped writes no running verdict
                # at all - the standing record keeps its
                # own - and raises attention instead of
                # clearing it over the survivor.
                ( @cleanup_failures ? () : ( running => 0 ) ),
                watchdog_attention_required          => @cleanup_failures ? 1 : 0,
                watchdog_last_error                  => $start_error,
                watchdog_last_unexpected_stop_at     => $observed_at,
                watchdog_last_unexpected_stop_at_epoch => $observed_at_epoch,
                watchdog_restart_count               => $restart_count,
                watchdog_restart_window_started_at   => $window_started_at,
                watchdog_restart_window_started_at_epoch => $window_started_epoch,
                watchdog_status                      => 'restart_failed',
            }
        );
        $self->_log_collector_watchdog_event( $name, $start_error );
        return @cleanup_failures
          ? { bucket => 'attention', entry => { name => $name, reason => $start_error } }
          : undef;
    }

    $self->{collectors}->write_status(
        $name,
        {
            running                              => 1,
            watchdog_attention_required          => 0,
            watchdog_last_error                  => $stopped_stalled
              ? sprintf(
                "Collector '%s' stopped making progress and was restarted by the watchdog",
                $name
              )
              : undef,
            watchdog_last_restart_at             => $observed_at,
            watchdog_last_restart_at_epoch       => $observed_at_epoch,
            watchdog_last_unexpected_stop_at     => $observed_at,
            watchdog_last_unexpected_stop_at_epoch => $observed_at_epoch,
            watchdog_restart_count               => $restart_count,
            watchdog_restart_window_started_at   => $window_started_at,
            watchdog_restart_window_started_at_epoch => $window_started_epoch,
            watchdog_status                      => 'running',
        }
    );
    $self->_log_collector_watchdog_event( $name, "Watchdog restarted collector '$name' (attempt $restart_count)" );
    return { bucket => 'restarted', entry => { name => $name, pid => $pid } };
}

# _collector_stalled_for_watchdog($job, $status, $running_entry)
# Detects when a managed scheduled collector loop is alive but has stopped
# making progress long enough that the watchdog should recycle it. Cron loops
# are judged by their scheduler heartbeat rather than job execution time, since
# a long gap between scheduled runs is expected behavior.
# Input: collector job hash reference, collector status hash reference, and
# optional running-loop entry containing persisted loop state.
# Output: boolean true when the collector is stalled.
sub _collector_stalled_for_watchdog {
    my ( $self, $job, $status, $running_entry ) = @_;
    return 0 if ref($job) ne 'HASH';
    return 0 if ref($status) ne 'HASH';

    my $latest_epoch;
    if ( _job_schedule($job) eq 'cron' ) {
        my $loop_state = ref($running_entry) eq 'HASH' && ref( $running_entry->{state} ) eq 'HASH'
          ? $running_entry->{state}
          : {};
        my $heartbeat = $loop_state->{heartbeat_at};
        return 0 if !defined $heartbeat || $heartbeat eq '';
        $latest_epoch = eval { $self->{collectors}->_iso8601_to_epoch($heartbeat) } || 0;
    }
    else {
        $latest_epoch = $self->_collector_watchdog_last_progress_epoch($status);
    }
    return 0 if !$latest_epoch;
    my $stale_after = $self->_collector_watchdog_stale_seconds($job);
    return 0 if $stale_after < 1;
    # A loop that started less than one stale window ago cannot be stalled.
    # Its first run has not had a full window in which to happen yet, and
    # the collector status still carries the pre-start last-run timestamp,
    # so judging the fresh loop on that timestamp restarts a healthy loop
    # (t/05 test 319, round 78: the supervisor's first poll landed before
    # the fresh loop's first run and restarted it on the stale timestamp).
    if ( ref($running_entry) eq 'HASH' && ref( $running_entry->{state} ) eq 'HASH' ) {
        my $started_at = $running_entry->{state}->{started_at};
        if ( defined $started_at && $started_at ne '' ) {
            my $started_epoch = eval { $self->{collectors}->_iso8601_to_epoch($started_at) } || 0;
            return 0 if $started_epoch && time - $started_epoch < $stale_after;
        }
    }
    return time - $latest_epoch > $stale_after ? 1 : 0;
}

# _collector_watchdog_last_progress_epoch($status)
# Extracts the latest meaningful collector progress timestamp from persisted
# status fields so the watchdog can detect live-but-stalled collector loops.
# Input: collector status hash reference.
# Output: latest progress epoch integer or zero when no usable timestamp exists.
sub _collector_watchdog_last_progress_epoch {
    my ( $self, $status ) = @_;
    return 0 if ref($status) ne 'HASH';
    my @epochs;
    for my $field (qw(last_completed_at last_started_at last_run)) {
        my $timestamp = $status->{$field};
        next if !defined $timestamp || $timestamp eq '';
        my $epoch = eval { $self->{collectors}->_iso8601_to_epoch($timestamp) };
        next if !$epoch;
        push @epochs, $epoch;
    }
    return 0 if !@epochs;
    return ( sort { $b <=> $a } @epochs )[0];
}

# _collector_watchdog_stale_seconds($job)
# Builds the maximum no-progress window for a collector from its configured
# interval and timeout plus a small watchdog grace period.
# Input: collector job hash reference.
# Output: positive integer number of seconds.
sub _collector_watchdog_stale_seconds {
    my ( $self, $job ) = @_;
    $job ||= {};
    my $interval = Developer::Dashboard::CollectorRunner::_effective_interval_seconds(
        bless( {}, 'Developer::Dashboard::CollectorRunner' ),
        $job,
    );
    my $timeout = defined $job->{timeout_ms} && $job->{timeout_ms} =~ /^\d+$/ && $job->{timeout_ms} > 0
      ? ( $job->{timeout_ms} / 1000 )
      : defined $job->{timeout} && $job->{timeout} =~ /^(?:\d+|\d*\.\d+)$/ && $job->{timeout} > 0
      ? $job->{timeout}
      : 30;
    return int( $interval + $timeout + $self->_collector_stall_grace_seconds + 0.999999 );
}

# _collector_watchdog_window($status)
# Normalizes the collector watchdog restart window and counter from persisted
# collector status.
# Input: collector status hash reference.
# Output: restart count integer, window-start ISO-8601 string, and window-start epoch.
sub _collector_watchdog_window {
    my ( $self, $status ) = @_;
    $status ||= {};
    my $now_epoch = time;
    my $count = $status->{watchdog_restart_count} || 0;
    my $window_epoch = $status->{watchdog_restart_window_started_at_epoch};
    my $window_at = $status->{watchdog_restart_window_started_at};
    if ( !defined $window_epoch || $window_epoch !~ /^\d+(?:\.\d+)?$/ || ( $now_epoch - $window_epoch ) > $self->_collector_restart_window_seconds ) {
        $count = 0;
        $window_epoch = $now_epoch;
        $window_at = _now_iso8601( tz => "utc" );
    }
    return ( $count, $window_at, $window_epoch );
}

# _mark_collector_watchdog_attention($name, $message, %args)
# Persists the collector watchdog attention state and records an explicit log
# entry explaining why automatic restarts stopped.
# Input: collector name string, human-readable message, and optional timing/count fields.
# Output: true value.
sub _mark_collector_watchdog_attention {
    my ( $self, $name, $message, %args ) = @_;
    my $observed_at = $args{observed_at} ? $args{observed_at} : _now_iso8601( tz => "utc" );
    my $observed_at_epoch = defined $args{observed_at_epoch} ? $args{observed_at_epoch} : time;
    $self->{collectors}->write_status(
        $name,
        {
            # retain_running (issue 479): attention over a
            # collector not proven stopped leaves the
            # record's running verdict standing.
            ( $args{retain_running} ? () : ( running => 0 ) ),
            watchdog_attention_required          => 1,
            watchdog_last_error                  => $message,
            watchdog_last_unexpected_stop_at     => $observed_at,
            watchdog_last_unexpected_stop_at_epoch => $observed_at_epoch,
            watchdog_restart_count               => $args{restart_count},
            watchdog_restart_window_started_at   => $args{window_started_at},
            watchdog_restart_window_started_at_epoch => $args{window_started_epoch},
            watchdog_status                      => 'attention_required',
        }
    );
    $self->_log_collector_watchdog_event( $name, $message );
    return 1;
}

# _log_collector_watchdog_event($name, $message)
# Writes one explicit watchdog event to the global collector log and the named
# collector transcript log.
# Input: collector name string and message text.
# Output: true value.
sub _log_collector_watchdog_event {
    my ( $self, $name, $message ) = @_;
    chomp $message;
    my $timestamp = _now_iso8601( tz => "utc" );
    $self->{files}->append( 'collector_log', sprintf "[%s][watchdog][%s] %s\n", $timestamp, $name, $message );
    $self->{collectors}->append_log_entry(
        $name,
        happened_at => $timestamp,
        error       => $message,
        source      => 'watchdog',
    );
    return 1;
}

# _merge_collector_supervisor_targets($names)
# Adds collector names to the persisted watchdog target set and ensures the
# background supervisor process is running.
# Input: array reference of collector names.
# Output: supervisor pid integer or undef when no targets remain.
sub _merge_collector_supervisor_targets {
    my ( $self, $names ) = @_;
    my $state = $self->_collector_supervisor_state || {};
    my @merged = $self->_normalized_collector_watch_names( [ @{ $state->{watched_names} || [] }, @{ $names || [] } ] );
    return $self->_set_collector_supervisor_targets( \@merged );
}

# _remove_collector_supervisor_targets($names)
# Removes collector names from the persisted watchdog target set and stops the
# supervisor when no watched collectors remain.
# Input: array reference of collector names.
# Output: supervisor pid integer or undef.
sub _remove_collector_supervisor_targets {
    my ( $self, $names ) = @_;
    my %remove = map { $_ => 1 } $self->_normalized_collector_watch_names($names);
    my $state = $self->_collector_supervisor_state || {};
    my @remaining = grep { !$remove{$_} } @{ $state->{watched_names} || [] };
    return $self->_set_collector_supervisor_targets( \@remaining );
}

# _set_collector_supervisor_targets($names)
# Replaces the persisted watchdog target set, starting or stopping the
# supervisor process to match the desired collector fleet.
# Input: array reference of collector names.
# Output: supervisor pid integer or undef when stopped, or a left-standing
# result hash when its bounded stop attempt could not finish.
sub _set_collector_supervisor_targets {
    my ( $self, $names ) = @_;
    my @targets = $self->_normalized_collector_watch_names($names);
    if ( !@targets ) {
        return $self->_stop_collector_supervisor;
    }

    my $existing = $self->_collector_supervisor_state || {};
    my $pid = $self->_collector_supervisor_running;

    # Issue 479: rewriting the targets keeps the running
    # generation's proof. The bare rewrite erased token,
    # kind and scope, so the immediate stop could no longer
    # prove the watchdog its own spawner recorded and left
    # it standing. The recorded proof rides along while it
    # still names the holder. A supervisor the record does
    # not prove - the marker-alone road - is never recorded
    # on a token merely re-read here: the running check
    # above proved a generation and carried none of it, so
    # a pid reissued between that gate and a bare re-read
    # was persisted under the replacement holder's own
    # ticks, and a later stop proved that unmarked stranger
    # from the record in full. The token is minted only
    # from a fresh gate at write time, shape and all, and
    # only as the generation that gate approved; a holder
    # the fresh gate cannot prove, or one that moved inside
    # it, keeps its seat and its targets with no token at
    # all - tokenless proves nobody, and refusing the pid
    # here would start a second watchdog beside a running
    # one on a read that may only have failed.
    my %identity;
    if ($pid) {
        if ( $self->_record_proves_pid( $existing, $pid, undef,
                'collector-supervisor' ) )
        {
            %identity =
              map { defined $existing->{$_} ? ( $_ => $existing->{$_} ) : () }
              qw(kind startticks starttime runtime home);
        }
        else {
            my ( $proven, $generations ) = $self->_identity_gate_generations(
                [$pid],
                kind           => 'collector-supervisor',
                ancestor_kinds => ['serve'],
            );
            my $approved =
              $proven->{$pid} && $self->_collector_supervisor_shape($pid)
              ? $self->_approved_record_identity_fields( $pid,
                'collector-supervisor', $generations->{$pid} )
              : undef;
            %identity = $approved
              ? %{$approved}
              : $self->_record_identity_fields_from_token(
                'collector-supervisor', undef );
        }
        $identity{kind} = 'collector-supervisor';
    }
    $self->_write_collector_supervisor_state(
        {
            pid          => $pid,
            process_name => $self->_collector_supervisor_process_title,
            status       => $pid ? 'running' : 'starting',
            watched_names => \@targets,
            updated_at   => _now_iso8601( tz => "utc" ),
            %identity,
        }
    );
    return $pid if $pid;
    return $self->_start_collector_supervisor;
}

# _start_collector_supervisor()
# Starts the long-lived collector watchdog background process when it is not
# already running.
# Input: none.
# Output: supervisor pid integer or undef when no watched targets exist.
sub _start_collector_supervisor {
    my ($self) = @_;
    my $state = $self->_collector_supervisor_state || {};
    my @targets = $self->_normalized_collector_watch_names( $state->{watched_names} );
    return if !@targets;

    if ( my $running = $self->_collector_supervisor_running ) {
        return $running;
    }

    require Developer::Dashboard::GoRoutine;
    my @command = $self->_background_collector_supervisor_command;
    my $log = $self->{files}->collector_log;
    # The supervisor marker travels in the INITIAL environ, exactly like
    # the web marker: the kernel environ block is fixed at exec, so the
    # post-exec $ENV assignment in _run_collector_supervisor_child was
    # invisible to /proc readers on every platform. The child deletes it
    # from %ENV on entry, so a collector loop it restarts cannot inherit
    # it and be mistaken for a supervisor.
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        \@command,
        {
            stdin  => File::Spec->devnull(),
            stdout => $log,
            stderr => $log . '.stderr',
            env    => { DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR => 1 },
        },
    );
    die "Unable to launch detached collector supervisor process\n" if !$pid;

    my %identity = $self->_record_identity_fields( $pid, 'collector-supervisor' );
    my $token = $identity{startticks} // $identity{starttime};
    if ( !defined $token || $token eq '' ) {
        warn "Collector supervisor $pid has no readable start token; no record will be published, proceeding without a record\n";
        return $pid;
    }
    my %verified_identity = $self->_record_identity_fields( $pid, 'collector-supervisor' );
    my $verified_token = $verified_identity{startticks} // $verified_identity{starttime};
    if ( !defined $verified_token || $verified_token eq '' ) {
        warn "Collector supervisor $pid lost its readable start token; no record will be published, proceeding without a record\n";
        return $pid;
    }
    my $generation_matches = Developer::Dashboard::CollectorRunner::_tokens_exact(
        { ticks => $identity{startticks}, started => $identity{starttime} },
        { ticks => $verified_identity{startticks}, started => $verified_identity{starttime} },
    );
    die "Collector supervisor $pid identity changed before publication; refusing to claim a replacement generation\n"
      if !$generation_matches;
    for my $key (qw(runtime home kind)) {
        next if !defined $identity{$key} && !defined $verified_identity{$key};
        die "Collector supervisor $pid identity changed before publication; refusing to claim a replacement generation\n"
          if !defined $identity{$key} || !defined $verified_identity{$key}
          || "$identity{$key}" ne "$verified_identity{$key}";
    }
    my $anchor = {
        pid     => $pid,
        ( defined $identity{startticks} ? ( ticks => $identity{startticks} ) : () ),
        ( defined $identity{starttime}  ? ( started => $identity{starttime} ) : () ),
    };

    my $pidfile = $self->_collector_supervisor_pidfile;
    my $record = {
            %{$state},
            pid          => $pid,
            process_name => $self->_collector_supervisor_process_title,
            status       => 'running',
            started_at   => _now_iso8601( tz => "utc" ),
            heartbeat_at => _now_iso8601( tz => "utc" ),

            # Issue 479: the supervisor record carries the
            # spawn's start token and scope, so a later stop
            # proves this generation at the central gate
            # instead of trusting a title any runtime sets.
            # The old generation's token never rides along.
            startticks => undef,
            starttime  => undef,
            %identity,
    };
    my $state_written = eval {
        $self->_write_collector_supervisor_state($record);
        1;
    };
    if ( !$state_written ) {
        my $publish_error = $@ || 'unknown supervisor state publication failure';
        chomp $publish_error;
        my $cleanup_status;
        my $cleanup_ok = eval {
            $cleanup_status = $self->_terminate_spawned_web_child( $pid, $anchor );
            1;
        };
        my $cleanup_error = $@ || 'unknown supervisor teardown failure';
        chomp $cleanup_error;
        die "Unable to publish collector supervisor state for spawned process $pid: $publish_error"
          . ( $cleanup_ok
              ? "; spawned process teardown completed with status "
                . ( defined $cleanup_status ? $cleanup_status : 'unknown' )
              : "; spawned process teardown failed: $cleanup_error" ) . "\n";
    }
    my $pidfile_written = eval { $self->{files}->write( $pidfile, "$pid\n" ); 1 };
    if ( !$pidfile_written ) {
        my $publish_error = $@ || 'unknown supervisor pidfile publication failure';
        chomp $publish_error;
        die "Unable to publish collector supervisor pidfile $pidfile for spawned process $pid: "
          . "$publish_error; complete token-exact supervisor state remains published\n";
    }
    return $pid;
}

# _run_collector_supervisor_child(%args)
# Runs the collector watchdog loop in the detached supervisor process.
# Input: optional daemonize and redirect booleans.
# Output: never returns in normal operation.
sub _run_collector_supervisor_child {
    my ( $self, %args ) = @_;
    my $daemonize = exists $args{daemonize} ? $args{daemonize} : 1;
    my $redirect  = exists $args{redirect}  ? $args{redirect}  : 1;

    if ($daemonize) {
        $self->_detach_web_process_session;
    }
    if ($redirect) {
        open STDIN, '<', File::Spec->devnull() or die $!;
        open STDOUT, '>>', $self->{files}->collector_log or die $!;
        open STDERR, '>>', $self->{files}->collector_log or die $!;
        $self->_close_inherited_fds( close_ipc => 1 );
    }

    # The supervisor marker is NOT assigned here any more. It arrives in
    # the child's INITIAL environ (see _start_collector_supervisor): the
    # kernel environ block is fixed at exec, so a post-exec $ENV assignment
    # is invisible to /proc readers and the marker was a dead recognition
    # path. It is deleted from %ENV instead, before any collector is
    # supervised, so a loop this supervisor restarts cannot inherit it and
    # be mistaken for a supervisor itself. The delete also removes the
    # marker from the supervisor's own /proc environ block (Perl's delete
    # calls unsetenv, which rewrites that block), so after the first ~0.2s
    # of boot no recognition path sees the marker; only the process title
    # and the helper-command shape can identify the supervisor.
    delete $ENV{DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR};
    local $0 = $self->_collector_supervisor_process_title;
    local $COLLECTOR_SUPERVISOR_MANAGER = $self;
    my $shutdown = sub { $self->_shutdown_collector_supervisor('stopped') };
    local $SIG{CHLD} = sub {
        $COLLECTOR_SUPERVISOR_MANAGER->_reap_any_child_processes;
        return;
    };
    local $SIG{TERM} = $shutdown;
    local $SIG{INT}  = $shutdown;
    local $SIG{HUP}  = $shutdown;

    # The adopted serve (web) parent the supervisor follows, kept across
    # loop iterations: pid once a live web pid has been seen, and the
    # epoch the adopted parent was first seen dead. Empty until the
    # first live web pid is adopted, so a supervisor started before its
    # web (restart) or with no web at all (standalone collectors) never
    # exits on a parent it never had.
    my $serve_parent = {};

    # Epoch since which no watched loop has been running, for the
    # quiesce check below. Undef while any watched loop is alive.
    my $no_live_work_since;

    # The process this whole runtime's lifetime is tied to, when the
    # starter opted in through DEVELOPER_DASHBOARD_LIFETIME_PID, and how
    # many polls in a row it has been seen dead. Undef pid when the
    # starter did not opt in, which is every ordinary user.
    my $lifetime_owner = { pid => $self->_lifetime_owner_pid, dead_polls => 0 };

    while (1) {
        $self->_reap_any_child_processes;
        my $state = $self->_collector_supervisor_state || {};
        my @targets = $self->_normalized_collector_watch_names( $state->{watched_names} );
        if ( !@targets ) {
            $self->_shutdown_collector_supervisor('stopped');
        }
        $self->_check_collector_supervisor_parent( \@targets, $serve_parent );
        $self->_check_collector_supervisor_lifetime_owner( \@targets, $lifetime_owner );
        $self->_write_collector_supervisor_state(
            {
                %{$state},
                pid          => $$,
                process_name => $self->_collector_supervisor_process_title,
                status       => 'running',
                heartbeat_at => _now_iso8601( tz => "utc" ),
            }
        );
        eval { $self->_supervise_collectors_once( names => \@targets ) };
        if ($@) {
            my $error = "$@";
            chomp $error;
            $self->{files}->append( 'collector_log', sprintf "[%s][watchdog] %s\n", _now_iso8601( tz => "utc" ), $error );
            $self->_write_collector_supervisor_state(
                {
                    %{$state},
                    pid          => $$,
                    process_name => $self->_collector_supervisor_process_title,
                    status       => 'error',
                    error        => $error,
                    heartbeat_at => _now_iso8601( tz => "utc" ),
                }
            );
        }
        # Quiesce: a supervisor with no adopted parent (no web at all,
        # for example a standalone collector start) and no live watched
        # loop for a continuous period has nothing left to watch, so it
        # exits instead of idling forever over dead loops. The timer
        # resets whenever any watched loop is running, so a healthy
        # supervisor never quiesces. A clean `d2 stop` already stops
        # the supervisor, so this only covers the killed-run case,
        # where no stop ever runs; _start_collector_supervisor
        # respawns on the next collector start. When the loop scan
        # itself fails, stay alive rather than quiescing blind.
        if ( !defined $serve_parent->{pid} ) {
            my @live = eval { $self->{runner}->running_loops };
            my $scan_failed = $@ ? 1 : 0;
            my %watched = map { $_ => 1 } @targets;
            my $any_live = $scan_failed
              || scalar grep { $watched{ $_->{name} } } @live;
            if ($any_live) {
                $no_live_work_since = undef;
            }
            else {
                $no_live_work_since = time if !defined $no_live_work_since;
                if ( time - $no_live_work_since >= $self->_collector_supervisor_quiesce_seconds ) {
                    $self->_shutdown_collector_supervisor('quiesced');
                }
            }
        }
        sleep $self->_collector_supervisor_poll_interval;
    }
}

# _is_starman_worker($pid)
# Reports whether a pid is a Starman worker process. Workers hold the
# listen socket like the master, so listener discovery can record one
# in web.json, but a worker never dies on its own, so it must never be
# adopted as a supervisor parent. Starman sets a worker's title to
# "starman worker ..." and the master's to "starman master ...". An
# unreadable title is not a worker: adoption keeps its previous
# behaviour when the title cannot be read.
# Input: process id integer.
# Output: boolean true when the process title starts with "starman worker".
sub _is_starman_worker {
    my ( $self, $pid ) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 0;
    my $title = $self->_read_process_title($pid);
    return 0 if !defined $title;
    return $title =~ /\Astarman worker\b/ ? 1 : 0;
}

# _stop_supervisor_loops(@names)
# Issue 479: the supervisor's own exits. A stop that fails
# is not allowed to keep the supervisor alive - its parent
# or owner is gone either way - and it is not silent, and
# it is not a clean exit either: every loop is attempted,
# each one not proven stopped is written to the global
# collector log by name (best effort, as every supervisor
# log line is: a missing line must never keep it alive)
# and warned, its loop record retained by the runner, and
# the caller exits failed. The evals here used to discard
# the verdict whole and _exit(0) over the survivors.
# Input: list of collector name strings.
# Output: list of failure strings, empty when all stopped.
sub _stop_supervisor_loops {
    my ( $self, @names ) = @_;
    my @failures = $self->_stop_loop_failures(@names);
    for my $failure (@failures) {
        warn "d2 collector supervisor: $failure; record retained\n";
        eval {
            $self->{files}->append( 'collector_log',
                sprintf "[%s][supervisor] %s; record retained\n",
                _now_iso8601( tz => 'utc' ), $failure );
            1;
        };
    }
    return @failures;
}

# _check_collector_supervisor_parent($targets, $parent)
# Adopts the serve (web) pid as the supervisor's parent and exits
# once that parent has been dead longer than the grace period, stopping
# the watched loops on the way out. The spawner pid is deliberately NOT
# followed: restart and collector-start flows spawn the supervisor from
# short-lived CLI processes, so spawner-following would kill a healthy
# supervisor seconds after every restart. Adoption takes a dead pid as
# well as a live one, with dead_since starting at adoption, so a
# supervisor that starts after its web has already died still exits
# once the grace expires instead of idling forever; a new live web
# re-adopts on the next poll before the grace expires. A live Starman
# worker is never adopted: workers hold the listen socket like the
# master, so listener discovery can record one in web.json, but a
# worker never dies on its own, so a supervisor that adopts it stays
# alive forever. When web.json names a live worker and no parent is
# adopted, no adoption happens and the quiesce check applies; when an
# adopted parent is still alive, it still decides. A supervisor
# with no web at all (standalone collectors) never adopts here and
# keeps running while its loops are alive; once all its watched loops
# have been dead for the quiesce period it exits via the quiesce check
# in _run_collector_supervisor_child. Parent liveness is _pid_is_running,
# which is already platform-aware, so the identical code path runs on
# Windows; no getppid() anywhere (unimplemented on Strawberry Perl).
# Input: watched collector names array reference, and the parent-state
# hash reference the caller keeps across loop iterations.
# Output: never returns once the adopted parent has been dead past the
# grace period; otherwise undef.
sub _check_collector_supervisor_parent {
    my ( $self, $targets, $parent ) = @_;
    my $web = eval { $self->web_state };
    my $web_pid;
    if ( !$@ && $web && defined $web->{pid} && $web->{pid} =~ /\A\d+\z/ && $web->{pid} > 0 ) {
        $web_pid = $web->{pid} + 0;
    }
    my $web_running = defined $web_pid && $self->_pid_is_running($web_pid);
    if ($web_running) {
        if ( defined $parent->{pid} && $parent->{pid} == $web_pid ) {
            # Same pid as already adopted: refresh the grace and stay.
            # The title was checked at adoption, so there is no
            # per-poll title read here; on Windows a title read costs
            # a full process-table enumeration.
            $parent->{dead_since} = undef;
            return;
        }
        if ( $self->_is_starman_worker($web_pid) ) {
            # A live worker is not a parent. A live adopted parent
            # still decides (web.json can name a worker after a
            # restart that recorded one); otherwise no adoption
            # happens and the quiesce check applies.
            return if defined $parent->{pid} && $self->_pid_is_running( $parent->{pid} );
        }
        else {
            $parent->{pid}        = $web_pid;
            $parent->{dead_since} = undef;
            return;
        }
    }
    if ( defined $web_pid && !defined $parent->{pid} && !$web_running ) {
        # Adopt a dead web pid as well. A supervisor that starts after
        # its web has already died (or whose web.json names a pid from
        # an earlier run) would otherwise never adopt and never exit.
        # dead_since starts now, so the grace period still covers a
        # restart handover, and a new live web re-adopts on the next
        # poll before the grace expires.
        $parent->{pid}        = $web_pid;
        $parent->{dead_since} = time;
    }
    return if !defined $parent->{pid};
    $parent->{dead_since} = time if !defined $parent->{dead_since};
    return if time - $parent->{dead_since} < $self->_collector_supervisor_parent_grace_seconds;
    my @failures = $self->_stop_supervisor_loops( @{$targets} );
    $self->_shutdown_collector_supervisor( 'parent-gone', @failures ? 1 : 0 );
}

# _check_collector_supervisor_lifetime_owner($targets, $owner)
# Ends the whole runtime once the opted-in lifetime owner is dead: stops
# the watched loops, stops this runtime's own recorded web process, then
# shuts the supervisor down. The owner must be seen dead on two polls in a row, so one failed
# liveness probe cannot end a healthy runtime. Liveness is
# _pid_is_running, the same platform-aware check the serve-parent guard
# uses, so the identical path runs on Windows. A stop that fails is not
# allowed to keep the supervisor alive, and it is not silent either: the
# supervisor writes to the global collector log whether it stopped its
# recorded web process (naming owner pid and web pid), whether that
# stop died (with the error), or whether the recorded pid was running
# but not recognised as a managed web and so left alone. No recorded
# web, or one already gone, needs no line.
# Input: watched collector names array reference, and the owner-state
# hash reference the caller keeps across loop iterations (pid,
# dead_polls).
# Output: never returns once the owner has been confirmed dead;
# otherwise undef.
sub _check_collector_supervisor_lifetime_owner {
    my ( $self, $targets, $owner ) = @_;
    return if !$self->_lifetime_owner_is_gone($owner);
    my @failures = $self->_stop_supervisor_loops( @{$targets} );
    my $prefix = "lifetime owner gone; lifetime owner pid $owner->{pid} is gone;";
    my ( $recorded, $stopped );
    my $finished = eval {
        $recorded = $self->_recorded_web_pid_for_lifetime_owner;
        $stopped  = $self->_stop_recorded_web_for_lifetime_owner;
        1;
    };
    my $error = $@;
    eval {
        my $named = defined $recorded ? "recorded web pid $recorded" : 'the recorded web process';
        if ( !$finished ) {
            $error = 'unknown error' if !defined $error || !length $error;
            $self->_log_collector_supervisor_lifetime_event(
                "web not stopped: $prefix the stop attempt on $named died: $error");
        }
        elsif ($stopped) {
            $self->_log_collector_supervisor_lifetime_event("web stopped: $prefix web pid $stopped is stopping");
        }
        elsif ( defined $recorded && $self->_pid_is_running($recorded) ) {
            $self->_log_collector_supervisor_lifetime_event(
                "web not stopped: $prefix recorded web pid $recorded is not recognised as a managed dashboard web process and is left alone"
            );
        }
        1;
    };
    $self->_shutdown_collector_supervisor( 'lifetime-owner-gone',
        ( @failures || !$finished ) ? 1 : 0 );
}

# _log_collector_supervisor_lifetime_event($message)
# Appends one line to the global collector log saying what the collector
# supervisor did because its lifetime owner is gone. That is the one log
# a supervisor can always write to: it is the file its own watchdog
# events already go to, it lives under this runtime's logs root, and it
# belongs to no single collector, where the web owner watcher's log is
# named after a web pid the supervisor may not even have. A failed write
# is silent: a missing log line must never keep the supervisor alive.
# Input: message text without time stamp or line ending.
# Output: 1 when the line was written, otherwise undef.
sub _log_collector_supervisor_lifetime_event {
    my ( $self, $message ) = @_;
    return if !defined $message || !length $message;
    $message =~ s/\s+/ /g;
    $message =~ s/\A | \z//g;
    my $written = eval {
        $self->{files}->append( 'collector_log',
            sprintf "[%s][supervisor][lifetime-owner] %s\n", _now_iso8601( tz => 'utc' ), $message );
        1;
    };
    return $written ? 1 : undef;
}

# _recorded_web_pid_for_lifetime_owner()
# Reads the web pid this runtime itself recorded.
# Input: none.
# Output: pid integer, or undef when none is recorded or it is malformed.
sub _recorded_web_pid_for_lifetime_owner {
    my ($self) = @_;
    my $pid = $self->{files}->read('web_pid');
    return undef if !defined $pid;
    chomp $pid;
    return undef if $pid !~ /\A\d+\z/ || $pid < 1;
    return $pid + 0;
}

# _stop_recorded_web_for_lifetime_owner()
# Stops the one web process this runtime itself recorded, and nothing
# else. stop_web is deliberately not used here: even scoped to its
# own port since issue 479, it sweeps by name and watches for late
# generations, which is right for a user running `d2 stop` but
# wrong for a supervisor acting on its own some
# seconds after its owner died, when a different runtime (the next test
# run, for one) may already be up. The recorded pid is only signalled
# while it still proves to be a managed dashboard web process, so a pid
# that has been reused by something else is left alone. TERM first, a
# short wait, then KILL if it is still there.
# Input: none.
# Output: stopped web pid integer, or undef when there was nothing of
# this runtime's to stop.
sub _stop_recorded_web_for_lifetime_owner {
    my ($self) = @_;
    my $pid = $self->_recorded_web_pid_for_lifetime_owner;
    return if !defined $pid;
    return if !$self->_pid_is_running($pid) || !$self->_proven_own_pid( $pid, kind => 'serve' );
    return $self->_stop_web_pid_for_lifetime_owner($pid);
}

# _stop_web_pid_for_lifetime_owner($pid)
# Stops one web process by pid and nothing else: TERM first, a short
# wait, then KILL if it is still there. It stops the pid only while it
# still proves to be a managed dashboard web process, the same proof
# _stop_recorded_web_for_lifetime_owner makes: if the web process died
# and its pid was reused by an unrelated program, the pid is left alone.
# The proof is the env-marker read first, so a real web process passes
# it without touching runtime state; the state read behind it is only
# reached when the marker is absent, which is the case the guard exists
# for. That state read needs this object's file registry, so this must
# be called on a real object, never on the class name. Nothing is looked
# up by name here, for the reason given at
# _stop_recorded_web_for_lifetime_owner.
# Input: web process id integer.
# Output: the pid that was signalled, or undef when it is not stopped.
sub _stop_web_pid_for_lifetime_owner {
    my ( $self, $pid ) = @_;
    # Issue 479: proven identity only - a managed title or
    # service marker is candidacy - rechecked before KILL.
    return if !$self->_pid_is_running($pid) || !$self->_proven_own_pid( $pid, kind => 'serve' );
    my $snapshot = $self->_identity_snapshot($pid);
    $self->_gated_signal( 'TERM',
        $self->_checked_proof( 'gate:serve', $pid ), $pid );
    for ( 1 .. 30 ) {
        return $pid if !$self->_pid_is_running($pid);
        _charged_sleep $self->_runtime_poll_interval;
    }
    $self->_gated_signal( 'KILL',
        $self->_checked_proof( 'token-exact-unchanged', $pid ), $pid )
      if $self->_identity_unchanged( $snapshot, $pid, { kind => 'serve' } );
    return $pid;
}

# _web_watcher_spares_itself()
# Says whether the web owner watcher must stop its web without a tree
# kill. On Windows the watcher is a child of the web it watches, and the
# ordinary stop there is a whole-tree kill of the web, which ends the
# watcher inside its own stop before it can confirm anything or write a
# line (Jenkins run-tests #75). Everywhere else a signal to the web pid
# reaches that pid alone and the watcher outlives it.
# Input: none.
# Output: 1 on Windows, otherwise 0.
sub _web_watcher_spares_itself {
    return is_windows() ? 1 : 0;
}

# _web_watcher_tree_looks()
# Returns how many times the watcher lists the web's tree in one stop:
# the first listing, then looks for a child born after it.
# Input: none.
# Output: integer number of looks.
sub _web_watcher_tree_looks {
    return 3;
}

# _windows_process_tree_rows()
# Lists every process with its parent process id and its start time, so
# a caller can walk a process tree itself instead of asking taskkill
# for a tree kill. The start time is the creation time in ticks, a
# plain run of digits; it is empty when the system does not give one.
# Input: none.
# Output: array reference of hash references with pid, ppid and started
# keys, or undef when the listing could not be made.
sub _windows_process_tree_rows {
    my ( $self, $only_pid ) = @_;
    local $?;
    my $powershell = _powershell_command;
    return if !length $powershell;
    my ( $stdout, $stderr, $exit_code ) = capture {
        _bounded_system(
            $powershell,
            '-NoLogo',
            '-NoProfile',
            '-Command',
            # Issue 479, proof 1233: one pid is a CIM -Filter,
            # never a full Win32_Process enumeration filtered
            # afterwards - the starting record reads its own
            # token before the startup line, and the full scan
            # under load held that line past its reader. Same
            # shape CollectorRunner already uses.
            q{$ErrorActionPreference = 'Stop'; Get-CimInstance Win32_Process }
              . ( defined $only_pid && $only_pid =~ /^\d+$/
                  ? "-Filter 'ProcessId = $only_pid' " : '' )
              . q{| ForEach-Object { $t = ''; if ($null -ne $_.CreationDate) { $t = $_.CreationDate.ToUniversalTime().Ticks.ToString() }; [Console]::Out.WriteLine($_.ProcessId.ToString() + [char]9 + $_.ParentProcessId.ToString() + [char]9 + $t) }},
        );
        return $? >> 8;
    };
    # Issue 618: unknown refuses. This listing is the
    # identity evidence itself, and a 124 read as no listing
    # made every live holder merely unproven - records
    # cleaned away, collectors reported stopped and a
    # recorded ajax worker clean, all over processes still
    # standing. A recycled or tokenless record stays
    # positively unproven: only the bound's own 124 dies.
    _refuse_unknown_stop_scan( $exit_code, 'PowerShell process tree' );
    return if $exit_code != 0 || !defined $stdout;
    my @rows;
    for my $line ( split /\n/, $stdout ) {
        next if $line !~ /^\s*(\d+)\t(\d+)\t(\d*)\s*$/;
        push @rows, { pid => $1 + 0, ppid => $2 + 0, started => $3 };
    }
    return if !@rows;
    return \@rows;
}

# _process_started_not_before($child_started, $parent_started)
# Compares two start times given as runs of digits. A real child never
# starts before its parent, so a process that names a parent pid but is
# older than the process holding that pid is not its child: the pid was
# reused. A start time that cannot be read proves nothing.
# Input: child start time string, parent start time string.
# Output: 1 when both are readable and the child is not older, else 0.
sub _process_started_not_before {
    my ( $child, $parent ) = @_;
    return 0 if !defined $child  || $child  !~ /\A\d+\z/;
    return 0 if !defined $parent || $parent !~ /\A\d+\z/;
    $child  =~ s/\A0+(?=\d)//;
    $parent =~ s/\A0+(?=\d)//;
    return length $child > length $parent ? 1 : 0 if length $child != length $parent;
    return $child ge $parent ? 1 : 0;
}

# _descendant_pids_sparing($rows, $roots, $spare_pid)
# Walks a process listing down from the given tree members and returns
# every process below them that is not itself one of them, deepest
# first. The members are given with their start times, so a member that
# has already ended and left the listing still anchors the walk: a child
# keeps naming its parent pid after the parent is gone. The spared pid
# is never returned and nothing below it is walked, so the caller and
# its own helper commands are left out. A process is only taken as a
# child when its start time shows it is not older than its parent; one
# that fails that check is returned as refused instead and nothing
# below it is walked.
# Input: array reference of listing rows, hash reference of member pid
# to start time string, pid to spare.
# Output: two array references: [pid, start time] pairs to stop, deepest
# first, and refused pids with the reason, as "pid: reason" strings.
sub _descendant_pids_sparing {
    my ( $self, $rows, $roots, $spare_pid ) = @_;
    my %children;
    push @{ $children{ $_->{ppid} } }, $_ for grep { $_->{pid} != $_->{ppid} } @{ $rows || [] };
    my ( @found, @refused );
    my %seen  = map { $_ => 1 } keys %{ $roots || {} };
    my @queue = map { [ $_, $roots->{$_}, 0 ] } sort { $a <=> $b } keys %{ $roots || {} };
    while ( my $item = shift @queue ) {
        my ( $pid, $started, $depth ) = @{$item};
        for my $row ( sort { $a->{pid} <=> $b->{pid} } @{ $children{$pid} || [] } ) {
            next if $seen{ $row->{pid} }++;
            next if defined $spare_pid && $row->{pid} == $spare_pid;
            if ( !_process_started_not_before( $row->{started}, $started ) ) {
                my $why = defined $row->{started} && $row->{started} =~ /\A\d+\z/
                  ? 'it is older than the process holding its parent pid, so that pid was reused'
                  : 'a start time could not be read';
                push @refused, "$row->{pid}: $why";
                next;
            }
            push @found, [ $row->{pid}, $row->{started}, $depth + 1 ];
            push @queue, [ $row->{pid}, $row->{started}, $depth + 1 ];
        }
    }
    my @ordered = map { [ $_->[0], $_->[1] ] } sort { $b->[2] <=> $a->[2] || $a->[0] <=> $b->[0] } @found;
    return ( \@ordered, \@refused );
}

# _kill_exact_pids(@pids)
# Ends each given process by its exact pid on Windows, one taskkill per
# pid and never the tree option, in the order given.
# Input: process id values.
# Output: number of pids taskkill reported ended or already gone.
sub _kill_exact_pids {
    my ( $self, @pids ) = @_;
    local $?;
    my $ended = 0;
    for my $pid ( grep { defined $_ && /^\d+$/ && $_ > 0 } @pids ) {
        my @taskkill = ( _taskkill_command, '/PID', $pid, '/F' );
        my ( $stdout, $stderr, $exit_code ) = capture {
            _bounded_system @taskkill;
            return $? >> 8;
        };
        $ended++ if $exit_code == 0 || join( ' ', grep { defined } $stdout, $stderr ) =~ /not found/i;
    }
    return $ended;
}

# _stop_web_pid_as_its_watcher($pid, $log_path, $prefix)
# The stop the web owner watcher itself makes. Off Windows it is exactly
# _stop_web_pid_for_lifetime_owner. On Windows the watcher is a child of
# the web, so it lists the web's tree, leaves its own pid out, ends each
# descendant by exact pid, deepest first, then the web pid, and looks
# again for a child born in between; it then waits for the web pid to
# go, as the ordinary stop does. Nothing here writes the line that says
# the web was stopped: the caller writes it after this returns. What it
# does write is what it left alone and why. When the tree cannot be
# listed it says so, says that the tree kill it falls back to will end
# this watcher as well, and makes that tree kill, so no part of the tree
# is left behind for want of a listing.
# Input: web process id integer, log file path string or undef, the text
# that names the dead owner at the start of each line.
# Output: the pid that was stopped, or undef when it is not stopped.
sub _stop_web_pid_as_its_watcher {
    my ( $self, $pid, $log_path, $prefix ) = @_;
    return $self->_stop_web_pid_for_lifetime_owner($pid) if !$self->_web_watcher_spares_itself;
    # Issue 479: proven identity only, as the ordinary
    # lifetime-owner stop already holds. _is_managed_web
    # answers a bare d2 web title, and a title is candidacy:
    # an unmarked, unrecorded titled process lost its whole
    # tree to this watcher. This runtime's marker, its
    # validated record, or descent from either is the proof.
    # The tree root is captured at the start, in the same
    # listing the walk begins from, before the gate's own
    # reads can open a window a recycled holder walks
    # through with a later listing's token.
    my $rows = $self->_windows_process_tree_rows;
    my ($root) = grep { $_->{pid} == $pid } @{ $rows || [] };
    return if !$self->_pid_is_running($pid) || !$self->_proven_own_pid( $pid, kind => 'serve' );
    $prefix = '' if !defined $prefix;
    if ( !$rows || !$root || !defined $root->{started} || $root->{started} !~ /\A\d+\z/ ) {
        $self->_log_web_lifetime_owner_event( $log_path,
            "web tree not listed: $prefix the process tree of web pid $pid could not be listed with start times; stopping the proven web pid $pid alone, no unchecked tree kill, so its descendants are not reached by this watcher" );
        return $self->_stop_web_pid_for_lifetime_owner($pid);
    }
    my $looks = $self->_web_watcher_tree_looks;
    my %known = ( $pid => $root->{started} );

    # The web generation the stop went to, kept on its own:
    # the final kill below still needs it after a later look
    # has dropped the web pid from the known members.
    my $root_started = $root->{started};
    my ( %refused, %dropped, %refused_descendant );
    my $listing_lost = 0;
    for my $look ( 1 .. $looks ) {
        if ( $look > 1 ) {
            $rows = $self->_windows_process_tree_rows;
            if ( !$rows ) {

                # Issue 619: the first listing stood and the
                # tree was ended from it, so a later look
                # that cannot list has judged no child born
                # in between. The web going is not this stop
                # a success over a tree never rejudged whole;
                # a tree no first listing could name keeps
                # its ruled proven-pid-alone road above.
                $listing_lost = 1;
                last;
            }

            # Issue 479: a known member anchors the walk
            # only while the fresh listing still shows that
            # exact generation. A pid recycled to a younger
            # process has younger children too, and they
            # pass a not-before check against the old start,
            # so a recycled or gone member is dropped and
            # named before the walk, and its row leaves the
            # listing so the walk cannot take the new
            # holder in again as another member's child.
            my %fresh = map { $_->{pid} => $_ } @{$rows};
            for my $known_pid ( sort { $a <=> $b } keys %known ) {
                my $holder = $fresh{$known_pid};
                next
                  if $holder
                  && defined $holder->{started}
                  && $holder->{started} eq $known{$known_pid};
                $refused{ $known_pid . ': '
                      . ( $holder
                        ? 'the listing does not show its pid holding the stopped generation, so nothing below it is walked'
                        : 'it is gone from the listing, so nothing below it is walked' ) } = 1;
                delete $known{$known_pid};
                $dropped{$known_pid} = 1;
            }
            $rows = [ grep { !$dropped{ $_->{pid} } } @{$rows} ];
        }
        my ( $found, $refused ) = $self->_descendant_pids_sparing( $rows, \%known, $$ );
        $refused{$_} = 1 for @{$refused};
        for my $line ( @{$refused} ) {
            $refused_descendant{$1} = 1 if $line =~ /\A(\d+):/;
        }
        my @targets = grep { !$self->_positively_foreign_pid($_) }
          map { $_->[0] } @{$found};
        if ( $look == 1 ) {
            push @targets, $pid;
        }
        else {
            push @targets,
              map { $_->{pid} }
              grep { exists $known{ $_->{pid} } && defined $_->{started} && $_->{started} eq $known{ $_->{pid} } } @{$rows};
        }
        $known{ $_->[0] } = $_->[1]
          for grep { !$self->_positively_foreign_pid( $_->[0] ) } @{$found};
        last if !@targets;
        $self->_gated_exact_kill(
            $self->_checked_proof(
                'gate-root-bound-descent-token-exact', @targets ),
            @targets );
    }
    $self->_log_web_lifetime_owner_event( $log_path,
        "web tree member left alone: $prefix under web pid $pid, pid $_" )
      for sort keys %refused;
    # A refused descendant still standing is remembered:
    # the web going does not make this stop a success over
    # a tree member it named and left.
    $self->_log_web_lifetime_owner_event( $log_path,
        "web tree listing lost: $prefix the process tree of web pid $pid could not be listed again after its first look, so a descendant born in between was never judged and this stop is not a success" )
      if $listing_lost;
    my $refused_standing = sub {
        return 1 if $listing_lost;
        return grep { $self->_pid_is_running($_) } keys %refused_descendant;
    };
    for ( 1 .. 30 ) {
        return $refused_standing->() ? undef : $pid
          if !$self->_pid_is_running($pid);
        _charged_sleep $self->_runtime_poll_interval;
    }

    # Issue 479: the final kill rechecks the generation the
    # tree kill went to. A holder recycled in during the
    # wait is not the web - that generation is gone, so the
    # stop stands and the stranger takes no kill. A listing
    # that failed outright proves nothing either way, and a
    # web standing through it is never stopped success; a
    # listing that stands and does not name the pid is the
    # generation gone.
    my $final_rows = $self->_windows_process_tree_rows;
    return undef if !defined $final_rows;
    my ($holder) = grep { $_->{pid} == $pid } @{$final_rows};
    return $refused_standing->() ? undef : $pid
      if !$holder
      || !defined $holder->{started}
      || $holder->{started} ne $root_started;
    $self->_gated_exact_kill(
        $self->_checked_proof( 'root-generation-exact', $pid ), $pid );
    return $refused_standing->() ? undef : $pid;
}

# _log_web_lifetime_owner_event($log_path, $text)
# Appends one time-stamped line to the web owner watcher's log. Every
# line the watcher writes goes through here. A failed write is silent:
# a missing log must never keep the watcher alive or change its exit
# status.
# Input: log file path string (undef means no log is kept) and the line
# text without its time stamp or line ending.
# Output: 1 when the line was written, otherwise undef.
sub _log_web_lifetime_owner_event {
    my ( $self, $log_path, $text ) = @_;
    return if !defined $log_path || !length $log_path;
    return if !defined $text     || !length $text;
    $text =~ s/\s+/ /g;
    $text =~ s/\A | \z//g;
    open my $fh, '>>', $log_path or return;
    print {$fh} _now_iso8601( tz => 'utc' ) . " $text\n";
    CORE::close $fh;
    return 1;
}

# _log_web_lifetime_owner_stop($log_path, $owner_pid, $web_pid)
# Writes the one line that says a web process was stopped because its
# lifetime owner is gone, naming both pids, so a later reader has
# positive evidence the stop happened. A failed write is silent: the
# watcher has already stopped the web process, and a missing log must
# never keep it alive or change its exit status.
# Input: log file path string (undef means no log is kept), owner pid
# integer, web pid integer.
# Output: 1 when the line was written, otherwise undef.
sub _log_web_lifetime_owner_stop {
    my ( $self, $log_path, $owner_pid, $web_pid ) = @_;
    return if !defined $owner_pid || !defined $web_pid;
    return $self->_log_web_lifetime_owner_event( $log_path,
        "web stopped: lifetime owner gone; lifetime owner pid $owner_pid is gone; web pid $web_pid is stopping" );
}

# _web_lifetime_owner_watcher_object()
# Builds the runtime manager object the web owner watcher process works
# on. The watcher is started as a bare perl that calls
# _run_web_lifetime_owner_watcher on the class name, but the proof that
# a pid is a managed dashboard web process reads the persisted web state
# whenever the env-marker read gives nothing, and that read needs a file
# registry. The object must resolve the same state folder as the web
# process that started the watcher, or the watcher would look for
# web.json where its own web never wrote it. So the path registry is
# built exactly the way the private helper that serves the web builds
# its own (see _web_lifetime_owner_watcher_paths), and the file registry
# on those paths. The state folder itself is resolved from the home
# directory, the environment and the working directory, all of which
# the watcher inherits unchanged from the web process at the moment it
# is started. The configured file aliases that helper also registers
# are deliberately not read here: the web state file is always reached
# through the file registry's own web_state accessor, which no alias
# can redirect, and reading the whole configuration would give the
# watcher a way to fail that its web does not have once it is serving.
# The app builder refuses to run, because a watcher never serves.
# Input: none; called on the class name or on an object.
# Output: Developer::Dashboard::RuntimeManager object (an object
# invocant is returned as it is).
sub _web_lifetime_owner_watcher_object {
    my ($class) = @_;
    return $class if ref $class;
    require Developer::Dashboard::Config;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::PathRegistry;
    my $paths      = $class->_web_lifetime_owner_watcher_paths;
    my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
    return $class->new(
        app_builder => sub { die "the web lifetime owner watcher never serves\n" },
        collectors  => $collectors,
        config      => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
        files       => $files,
        paths       => $paths,
        runner      => Developer::Dashboard::CollectorRunner->new(
            collectors => $collectors,
            files      => $files,
            indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
            paths      => $paths,
        ),
    );
}

# _web_lifetime_owner_watcher_paths()
# Builds the path registry for the web owner watcher with the same
# arguments the private helper that serves the web gives its own
# (share/private-cli/_dashboard-core): the existing projects, src and
# work folders under the home directory as both workspace roots and
# project roots, and nothing else, so home, working directory and
# environment are read the same way in both processes. The home
# directory is the one the path registry itself resolves, which is the
# value that helper has already put in HOME before it starts anything.
# Input: none; called on the class name or on an object.
# Output: Developer::Dashboard::PathRegistry object.
sub _web_lifetime_owner_watcher_paths {
    require Developer::Dashboard::PathRegistry;
    my $paths = Developer::Dashboard::PathRegistry->new;
    my @roots = grep { -d } map { $paths->home_path($_) } qw(projects src work);
    return Developer::Dashboard::PathRegistry->new(
        home            => $paths->home,
        workspace_roots => [@roots],
        project_roots   => [@roots],
    );
}

# _web_pid_outlives_stop_confirm($pid)
# Says whether a web pid the watcher has just signalled is still running
# after a short bounded wait. The stop returns straight after its last
# signal, and a process that has just been signalled can still be seen
# for an instant, so one look straight away could report a web process
# as still running when it is already on its way out. This looks up to
# _web_stop_confirm_looks times, _web_stop_confirm_pause_seconds apart,
# and gives up waiting as soon as the pid is gone, so the "not
# confirmed" line is only written for a web process that really is
# still there about two seconds later.
# Input: web process id integer.
# Output: 1 when the pid is still running after every look, otherwise 0.
sub _web_pid_outlives_stop_confirm {
    my ( $self, $pid ) = @_;
    my $looks = $self->_web_stop_confirm_looks;
    for my $look ( 1 .. $looks ) {
        return 0 if !$self->_pid_is_running($pid);
        _charged_sleep $self->_web_stop_confirm_pause_seconds if $look < $looks;
    }
    return 1;
}

# _web_stop_confirm_looks()
# Returns how many times the watcher looks at a signalled web pid before
# it says the stop is not confirmed.
# Input: none.
# Output: integer number of looks.
sub _web_stop_confirm_looks {
    return 10;
}

# _web_stop_confirm_pause_seconds()
# Returns the pause between two of those looks, so ten looks take about
# two seconds in all.
# Input: none.
# Output: number of seconds.
sub _web_stop_confirm_pause_seconds {
    return 0.2;
}

# _run_web_lifetime_owner_watcher($web_pid, $log_path)
# Body of the watcher process a web process starts for itself when its
# starter opted in to a lifetime owner (see _start_lifetime_owner_watcher
# in Developer::Dashboard::Web::Server). It polls two pids: when the web
# process is gone the watcher has nothing left to do and ends; when the
# owner has been dead on two polls in a row it stops that one web
# process and ends. The web pid is only signalled straight after a poll
# that saw it alive. The watcher process calls this on the class name;
# once there is something to watch it builds a real object (see
# _web_lifetime_owner_watcher_object) and works on that, because the
# managed-web proof behind the stop reads the persisted web state
# whenever the env-marker read gives nothing. The watcher's own pid is
# refused as the web pid, and an owner that is the web process itself
# is refused, so nothing can be tied to itself.
# The proof behind the stop is _is_managed_web exactly as every other
# caller uses it; the watcher changes nothing about it. When the watcher
# could not build its object it says so at once in its log, in words
# that state it CANNOT stop the web process in that state, and carries
# on with the class name. The stop line is written once the stop has
# actually signalled the web pid, so the line never claims a stop that
# did not happen.
# The watcher never fails silently. Its first act once it has its
# object and something to watch is a line saying which web pid it
# watches for which owner, so a watcher that was started and then died
# before it could watch is told apart from one that is watching (the
# web process itself writes the line that says a watcher was started,
# or could not be). That line is not written by a watcher that could
# not build its object: it would read as a working watcher straight
# after the line that says it cannot work. Whatever it does once the
# owner is gone, it says in its log as well: a second line after the
# stop line when the signalled web pid is still running after a short
# bounded wait (see _web_pid_outlives_stop_confirm), a line when the web
# pid is running but does not prove to be a managed dashboard web
# process and so is left alone, and a line with the error when the stop
# attempt died, which is what happens to a watcher without its object.
# The log path is optional: with none the watcher does the same work
# and keeps no log. A web process that ended by itself before the stop
# needs no line.
# Input: web process id integer, log file path string or undef.
# Output: 0, the watcher's exit status, once there is nothing to watch.
sub _run_web_lifetime_owner_watcher {
    my ( $invocant, $web_pid, $log_path ) = @_;
    return 0 if !defined $web_pid || $web_pid !~ /\A\d+\z/ || $web_pid < 1 || $web_pid == $$;
    my $owner = { pid => $invocant->_lifetime_owner_pid, dead_polls => 0 };
    return 0 if !defined $owner->{pid} || $owner->{pid} == $web_pid;
    my $self  = eval { $invocant->_web_lifetime_owner_watcher_object };
    my $built = ref $self ? 1 : 0;
    if ( !$built ) {
        my $error = defined $@ && length $@ ? $@ : 'no object was returned';
        $self = $invocant;
        eval {
            $self->_log_web_lifetime_owner_event( $log_path,
                "watcher for web pid $web_pid could not build its runtime object: it CANNOT stop web pid $web_pid when the lifetime owner goes, and carries on only to say so in this log: $error"
            );
            1;
        };
    }
    eval {
        $self->_log_web_lifetime_owner_event( $log_path,
            "watcher pid $$ is watching web pid $web_pid for lifetime owner pid $owner->{pid}" )
          if $built;
        1;
    };
    while (1) {
        return 0 if !$self->_pid_is_running($web_pid);
        if ( $self->_lifetime_owner_is_gone($owner) ) {
            my $prefix = "lifetime owner gone; lifetime owner pid $owner->{pid} is gone;";
            my $stopped;
            my $finished = eval { $stopped = $self->_stop_web_pid_as_its_watcher( $web_pid, $log_path, $prefix ); 1 };
            my $error    = $@;
            eval {
                if ( !$finished ) {
                    $error = 'unknown error' if !defined $error || !length $error;
                    $self->_log_web_lifetime_owner_event( $log_path,
                        "web not stopped: $prefix the stop attempt on web pid $web_pid died: $error" );
                }
                elsif ($stopped) {
                    $self->_log_web_lifetime_owner_stop( $log_path, $owner->{pid}, $web_pid );
                    $self->_log_web_lifetime_owner_event( $log_path,
                        "web stop not confirmed: $prefix web pid $web_pid was signalled and is still running" )
                      if $self->_web_pid_outlives_stop_confirm($web_pid);
                }
                elsif ( $self->_pid_is_running($web_pid) ) {
                    $self->_log_web_lifetime_owner_event( $log_path,
                        "web not stopped: $prefix web pid $web_pid is not recognised as a managed dashboard web process and is left alone" );
                }
                1;
            };
            return 0;
        }
        sleep $self->_lifetime_owner_poll_seconds;
    }
}

# _shutdown_collector_supervisor($status, $exit_code)
# Persists the final watchdog supervisor state and removes its pid/state files.
# The supervisor's own files only: a collector its exit
# could not prove stopped keeps its loop record (issue
# 479), and that exit carries a failed code, not 0.
# Input: final status string and an optional exit code.
# Output: never returns.
sub _shutdown_collector_supervisor {
    my ( $self, $status, $exit_code ) = @_;
    $self->_reap_any_child_processes;
    my $state = $self->_collector_supervisor_state || {};
    $self->_write_collector_supervisor_state(
        {
            %{$state},
            pid          => $$,
            process_name => $self->_collector_supervisor_process_title,
            status       => $status || 'stopped',
            heartbeat_at => _now_iso8601( tz => "utc" ),
            stopped_at   => _now_iso8601( tz => "utc" ),
        }
    );
    $self->_cleanup_collector_supervisor_files;
    POSIX::_exit( $exit_code || 0 );
}

# _stop_collector_supervisor()
# Stops the background collector watchdog process when it is running.
# Input: none.
# Output: stopped supervisor pid integer, undef when no supervisor was
# running, or a left-standing result hash when it remains live.
sub _stop_collector_supervisor {
    my ($self) = @_;
    my $pid = $self->_collector_supervisor_running;
    if ($pid) {
        my $snapshot = $self->_identity_snapshot($pid);
        $self->_gated_signal( 'TERM',
            $self->_checked_proof( 'gate:collector-supervisor', $pid ),
            $pid );
        for ( 1 .. 20 ) {
            last if !$self->_pid_is_running($pid);
            _charged_sleep 0.1;
        }

        # Issue 479: KILL only the generation the TERM went
        # to, rechecked - never a recycled holder.
        $self->_gated_signal( 'KILL',
            $self->_checked_proof( 'token-exact-unchanged', $pid ), $pid )
          if $self->_pid_is_running($pid)
          && $self->_identity_unchanged( $snapshot, $pid,
            { kind => 'collector-supervisor' } );
        for ( 1 .. 20 ) {
            last if !$self->_pid_is_running($pid);
            _charged_sleep 0.1;
        }
        $self->_reap_child_process($pid);

        # Issue 479: a watchdog standing through TERM and
        # KILL, same generation, keeps its record and is
        # named - cleaning its files away forgot it and let
        # a duplicate start beside it. A changed token is a
        # different holder, not this supervisor standing.
        if ( $self->_pid_is_running($pid)
            && $self->_generation_state( $snapshot, $pid,
                kind => 'collector-supervisor' ) ne 'changed' )
        {
            warn "d2 stop: collector supervisor pid $pid still standing "
              . "after TERM and KILL; record retained, not cleaned away\n";
            return {
                pid => $pid, status => 'left standing',
                details => 'collector supervisor remained live after TERM and KILL',
            };
        }
    }
    $self->_cleanup_collector_supervisor_files;
    return $pid;
}

# _collector_supervisor_running()
# Returns the live watchdog supervisor pid when the managed process is still
# active in the current pid namespace.
# Input: none.
# Output: supervisor pid integer or undef.
sub _collector_supervisor_running {
    my ($self) = @_;
    my $state = $self->_collector_supervisor_state;
    if ( ref $state eq 'HASH' && defined $state->{pid}
        && $state->{pid} =~ /\A\d+\z/ && $state->{pid} > 0
        && kill( 0, $state->{pid} ) && $self->_same_pid_namespace( $state->{pid} )
        && $self->_is_collector_supervisor( $state->{pid} ) )
    {
        return $state->{pid} + 0;
    }
    my $pidfile = $self->_collector_supervisor_pidfile;
    return if !-f $pidfile;
    open my $fh, '<', $pidfile or die "Unable to read $pidfile: $!";
    my $pid = <$fh>;
    # Close before any cleanup: Windows refuses to unlink a file that is
    # still open, which left a stale pidfile behind there. CORE::close,
    # because close in this file is POSIX::close.
    CORE::close($fh);
    chomp $pid if defined $pid;
    if ( $pid && $pid =~ /^\d+$/ && kill( 0, $pid ) && $self->_same_pid_namespace($pid) && $self->_is_collector_supervisor($pid) ) {
        return $pid + 0;
    }
    $self->_cleanup_collector_supervisor_files;
    return;
}

# _is_collector_supervisor($pid)
# Confirms whether a pid belongs to the managed collector watchdog process.
# Issue 479: candidacy and identity, at the central gate.
# The supervisor title, the helper shape and the environ
# flag are shapes every runtime's supervisor carries; the
# gate must also prove the holder this runtime's own - the
# supervisor record's token exact, own marker, or bound
# descent - or a stop would signal a neighbour's watchdog
# for wearing the same title. The one shape-free road is
# the supervisor record itself proving the pid: a booting
# supervisor whose title has not landed yet is still the
# generation its spawner recorded.
# Input: process id integer.
# Output: boolean managed flag.
sub _is_collector_supervisor {
    my ( $self, $pid ) = @_;
    return 0 if !$pid || !kill 0, $pid;
    my $record = eval { $self->_collector_supervisor_state };
    return 1
      if ref $record eq 'HASH'
      && $self->_record_proves_pid( $record, $pid, undef, 'collector-supervisor' );
    return 0 if !$self->_proven_own_pid( $pid, kind => 'collector-supervisor', ancestor_kinds => ['serve'] );
    return $self->_collector_supervisor_shape($pid);
}

# _collector_supervisor_shape($pid)
# The shape half of _is_collector_supervisor alone: the
# supervisor environ flag, its exact title, or the helper
# command shape. Shape is candidacy, never identity -
# every runtime's supervisor carries it - so this is
# called only after the central gate has proven the
# holder, by _is_collector_supervisor above and by the
# targets rewrite minting a token from its fresh gate.
# Input: process id integer.
# Output: boolean supervisor-shape flag.
sub _collector_supervisor_shape {
    my ( $self, $pid ) = @_;
    my $marker = $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR' );
    return 1 if defined $marker && $marker eq '1';
    my $title = $self->_read_process_title($pid);
    return 0 if !defined $title || $title eq '';
    return 1 if $title eq $self->_collector_supervisor_process_title;
    return 1 if $self->_looks_like_collector_supervisor_process( { pid => $pid, args => $title } );
    return 0;
}

# _looks_like_collector_supervisor_process($proc)
# Determines whether one process record matches the detached watchdog command
# shape used on platforms that expose the helper command line instead of the
# process title.
# Input: process hash reference with args text.
# Output: boolean match flag.
#
# The helper-command shapes also allow one leading emulator token (a
# whitespace-separated token whose name contains `qemu-`): under qemu
# user-mode emulation every process shows as
# `/usr/bin/qemu-aarch64 <real-binary> <args>`, so the supervisor's spawn
# argv is prefixed by the emulator binary and the anchored patterns below
# would otherwise never match. Only the emulator token is skipped - the
# rest of the shape must still match in full, so an unrelated process can
# never match by sharing a prefix.
sub _looks_like_collector_supervisor_process {
    my ( $self, $proc ) = @_;
    return 0 if !$proc || !$proc->{args};
    return 1 if $proc->{args} =~ /^d2 collector supervisor$/;
    # The helper's own title between spawn and the supervisor's own $0
    # assignment: _dashboard-core sets $0 to 'developer-dashboard <command>'
    # before dispatching, so a booting supervisor carries
    # 'developer-dashboard collector-supervisor-foreground' for ~2.5s on the
    # Pi. By then the child has already deleted the environ marker from %ENV
    # (which removes it from /proc environ too) and the spawn-argv
    # shape below is gone, so without this pattern the supervisor is
    # unrecognisable to _is_collector_supervisor for the whole window. A
    # stop landing in it then sends no signal and the supervisor survives
    # to respawn the collector (t/05 test 319, round 71).
    return 1 if $proc->{args} =~ /^developer-dashboard collector-supervisor-foreground(?:\s+.*)?$/;
    return 1 if $proc->{args} =~ m{^(?:\S*qemu-\S*\s+)?(?:\S+[\\/])?_dashboard-core\s+collector-supervisor-foreground(?:\s+.*)?$};
    return 1 if $proc->{args} =~ m{^(?:\S*qemu-\S*\s+)?(?:\S+[\\/])?perl(?:\.exe)?(?:\s+-\S+)*\s+(?:\S+[\\/])?_dashboard-core\s+collector-supervisor-foreground(?:\s+.*)?$}i;
    return 0;
}

# _collector_supervisor_pidfile()
# Returns the watchdog supervisor pidfile path.
# Input: none.
# Output: file path string.
sub _collector_supervisor_pidfile {
    my ($self) = @_;
    return File::Spec->catfile( $self->{paths}->state_root, 'collector-supervisor.pid' );
}

# _collector_supervisor_statefile()
# Returns the watchdog supervisor state file path.
# Input: none.
# Output: file path string.
sub _collector_supervisor_statefile {
    my ($self) = @_;
    return File::Spec->catfile( $self->{paths}->state_root, 'collector-supervisor.json' );
}

# _collector_supervisor_state()
# Loads the persisted watchdog supervisor state.
# Input: none.
# Output: state hash reference or undef.
sub _collector_supervisor_state {
    my ($self) = @_;
    my $file = $self->_collector_supervisor_statefile;
    return if !-f $file;
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    local $/;
    return json_decode_stored_state( scalar <$fh> );
}

# _pending_collector_supervisor_state_file($file)
# Builds the per-writer staging path _write_collector_supervisor_state writes
# to before the atomic rename into $file. Its own sub (matching the pattern
# in Auth.pm/Collector.pm/SessionStore.pm/Zipper.pm) exists so a coverage test
# can exercise the real path-generation logic directly. DD-850: pid+wall-
# clock-second alone is NOT collision-safe (see DD-848) - the per-process
# monotonic counter below guarantees no two calls from one process ever
# collide, whatever the timing; cross-process collision remains prevented
# by pid uniqueness among live processes.
# Input: final destination file path string.
# Output: staging file path string.
my $_collector_supervisor_state_seq = 0;

sub _pending_collector_supervisor_state_file {
    my ( $self, $file ) = @_;
    return sprintf '%s.%s.%s.%s.pending', $file, $$, time, ++$_collector_supervisor_state_seq;
}

# _write_collector_supervisor_state($state)
# Atomically persists the watchdog supervisor state snapshot.
# Input: state hash reference.
# Output: written state hash reference.
sub _write_collector_supervisor_state {
    my ( $self, $data ) = @_;

    # Issue 479: a supervisor writing its own state stamps
    # its own token when the record carries none (the spawn
    # read failed, or the record was lost while it lived) -
    # self-knowledge, never a guess about another pid.
    if ( ref $data eq 'HASH' && ( $data->{pid} || 0 ) == $$
        && !defined $data->{startticks} && !defined $data->{starttime} )
    {
        $data = { %$data,
            $self->_record_identity_fields( $$, 'collector-supervisor' ) };
    }
    $data = $self->_complete_record_or_no_pid( $data, 'collector-supervisor' );
    my $file = $self->_collector_supervisor_statefile;
    my $tmp = $self->_pending_collector_supervisor_state_file($file);
    open my $fh, '>:raw', $tmp or die "Unable to write $tmp: $!";
    print {$fh} json_encode_stored( $data || {} )
      or die "Unable to write $tmp: $!";
    close $fh or die "Unable to close $tmp: $!";
    $self->{paths}->secure_file_permissions($tmp);
    $self->_replace_state_file( $tmp, $file );
    $self->{paths}->secure_file_permissions($file);
    return $data || {};
}

# _cleanup_collector_supervisor_files()
# Removes the watchdog supervisor pid and state files.
# Input: none.
# Output: true value.
sub _cleanup_collector_supervisor_files {
    my ($self) = @_;
    unlink $self->_collector_supervisor_pidfile if -f $self->_collector_supervisor_pidfile;
    unlink $self->_collector_supervisor_statefile if -f $self->_collector_supervisor_statefile;
    return 1;
}

# _collector_supervisor_process_title()
# Returns the managed process title used by the watchdog supervisor.
# Input: none.
# Output: process title string.
sub _collector_supervisor_process_title {
    return 'd2 collector supervisor';
}

# _normalized_collector_watch_names($names)
# Deduplicates and sorts collector names for the watchdog target set.
# Input: array reference or list-like scalar containing collector names.
# Output: ordered list of collector name strings.
sub _normalized_collector_watch_names {
    my ( $self, $names ) = @_;
    my @names = ref($names) eq 'ARRAY' ? @{$names} : ();
    my %seen;
    return sort grep { defined && $_ ne '' && !$seen{$_}++ } @names;
}

# _collector_restart_limit()
# Returns how many unexpected collector restarts are allowed within the active
# watchdog window before human attention is required.
# DD-624: the env var takes precedence (unchanged), then config.json's
# watchdog.restart_limit, then the hardcoded default - see
# Config::watchdog_restart_limit for the config-key documentation.
# Input: none.
# Output: positive integer restart limit.
sub _collector_restart_limit {
    my ($self) = @_;
    my $value = $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT};
    return $value if defined $value && $value =~ /^\d+$/ && $value > 0;
    $value = $self->{config}->watchdog_restart_limit;
    return $value if defined $value;
    return 3;
}

# _collector_restart_window_seconds()
# Returns the rolling time window used for watchdog restart-threshold tracking.
# DD-624: env var, then config.json's watchdog.restart_window_seconds, then
# the hardcoded default - see Config::watchdog_restart_window_seconds.
# Input: none.
# Output: positive integer number of seconds.
sub _collector_restart_window_seconds {
    my ($self) = @_;
    my $value = $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_WINDOW_SECONDS};
    return $value if defined $value && $value =~ /^\d+$/ && $value > 0;
    $value = $self->{config}->watchdog_restart_window_seconds;
    return $value if defined $value;
    return 300;
}

# _collector_stall_grace_seconds()
# Returns the extra grace period added to collector timeout-plus-interval
# windows before the watchdog treats a managed scheduled collector as stalled.
# DD-624: env var, then config.json's watchdog.stall_grace_seconds, then the
# hardcoded default - see Config::watchdog_stall_grace_seconds.
# Input: none.
# Output: positive integer number of seconds.
sub _collector_stall_grace_seconds {
    my ($self) = @_;
    my $value = $ENV{DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS};
    return $value if defined $value && $value =~ /^\d+$/ && $value > 0;
    $value = $self->{config}->watchdog_stall_grace_seconds;
    return $value if defined $value;
    return 10;
}

# _collector_supervisor_poll_interval()
# Returns how often the watchdog supervisor scans the collector fleet.
# Input: none.
# Output: positive fractional second poll interval.
sub _collector_supervisor_poll_interval {
    my ($self) = @_;
    my $value = $ENV{DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_POLL_INTERVAL};
    return $value if defined $value && $value =~ /^(?:\d+|\d*\.\d+)$/ && $value > 0;
    return 5;
}

# _collector_supervisor_parent_grace_seconds()
# Returns how long the adopted serve parent may be dead before the
# supervisor exits, in seconds. Covers the restart handover, where the
# old web is dead and the new one is not up yet.
# Input: none.
# Output: positive fractional second grace period.
sub _collector_supervisor_parent_grace_seconds {
    my ($self) = @_;
    my $value = $ENV{DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_PARENT_GRACE_SECONDS};
    return $value if defined $value && $value =~ /^(?:\d+|\d*\.\d+)$/ && $value > 0;
    return 30;
}

# _collector_supervisor_quiesce_seconds()
# Returns how long a supervisor with no adopted serve parent may have no
# live watched loop before it exits, in seconds. Covers the killed-run
# case, where no stop ever runs and the supervisor would otherwise idle
# forever over dead loops. A healthy supervisor resets the timer on
# every pass, so only a sustained dead state quiesces.
# Input: none.
# Output: positive fractional second quiesce period.
sub _collector_supervisor_quiesce_seconds {
    my ($self) = @_;
    my $value = $ENV{DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_QUIESCE_SECONDS};
    return $value if defined $value && $value =~ /^(?:\d+|\d*\.\d+)$/ && $value > 0;
    return 600;
}

# stop_progress_tasks()
# Builds the ordered task list shown for d2 stop progress output.
# Input: none.
# Output: array reference of task hash references.
sub stop_progress_tasks {
    my ( $self, %args ) = @_;
    my $scope = $args{scope} || 'all';
    my $name  = $args{name};
    my @tasks;
    if ( $scope eq 'all' || $scope eq 'web' ) {
        push @tasks,
          {
            id    => 'stop_web',
            label => 'Stop dashboard web service',
          };
    }
    if ( $scope eq 'all' || $scope eq 'collector' ) {
        my @loops = $self->{runner}->running_loops;
        my @names = defined $name && $name ne ''
          ? ($name)
          : map { $_->{name} } @loops;
        push @tasks, map {
            +{
                id    => "stop_collector:$_",
                label => "Stop collector $_",
            }
        } @names;
    }
    return \@tasks;
}

# restart_progress_tasks()
# Builds the ordered task list shown for d2 restart progress output.
# Input: none.
# Output: array reference of task hash references.
sub restart_progress_tasks {
    my ( $self, %args ) = @_;
    my $scope = $args{scope} || 'all';
    my $name  = $args{name};
    my @tasks = @{ $self->stop_progress_tasks };
    @tasks = @{ $self->stop_progress_tasks(%args) };
    if ( $scope eq 'all' || $scope eq 'collector' ) {
        my @collector_names;
        if ( defined $name && $name ne '' ) {
            @collector_names = ($name);
        }
        else {
            for my $job ( @{ $self->{config}->collectors } ) {
                next if ref($job) ne 'HASH';
                my $schedule = _job_schedule($job);
                next if $schedule eq 'manual';
                my $collector_name = $job->{name} || '(unnamed)';
                push @collector_names, $collector_name;
            }
        }
        push @tasks,
          map {
            {
                id    => "start_collector:$_",
                label => "Start collector $_",
            }
          } @collector_names;
    }
    if ( $scope eq 'all' || $scope eq 'web' ) {
        push @tasks,
          {
            id    => 'start_web',
            label => 'Start dashboard web service',
          };
    }
    return \@tasks;
}

# web_state()
# Loads the persisted web service state file.
# Input: none.
# Output: state hash reference or undef.
sub web_state {
    my ($self) = @_;
    my $file = $self->{files}->web_state;
    return if !-f $file;
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    local $/;
    return json_decode_stored_state( scalar <$fh> );
}

# _terminate_serve_children_before_exit()
# Issue 384: the immediate exit in _shutdown_web runs no
# destructors and no server close, so a web process that
# leaves by it - the escape hatch's second signal, above
# all - strands its own child processes: the pre-forked
# workers, which hold the web listen socket and the
# companion listener they inherited at fork, and the
# companion child itself. Those survivors keep both of
# the serve's listening ports, and a later serve on the
# same ports stages on their answers while its own
# companion never holds the realtime port. Before the
# exit, this process's validated child set is ended with
# KILL: the exit path is the one taken when a graceful
# close cannot be trusted to finish, so no gentler signal
# is owed - a worker left to finish its current request
# would hold its listeners for exactly the survival the
# ticket forbids. The set is this process's own children
# from one table listing, each revalidated against a
# fresh listing by pid, parent and start ticks before it
# is signalled - the recorded trees' cash-out discipline.
# A listing that fails leaves the set unvalidated and
# nothing is signalled, and the exit proceeds either
# way: the exit is never blocked by the table. On
# Windows the process's Job Object ends the family when
# the process exits, so there is nothing to signal; the
# table read is the procfs read, so a host without
# procfs takes the same boundary the cash-out takes.
# Input: none.
# Output: true value.
sub _terminate_serve_children_before_exit {
    my ($self) = @_;
    return 1 if is_windows();
    my $rows = $self->_proc_tree_rows;
    return 1 if !$rows;
    my %child;
    for my $row ( @{$rows} ) {
        next if $row->{ppid} != $$ || $row->{pid} == $$;
        next if $row->{state} eq 'Z';
        $child{ $row->{pid} } = $row->{ticks};
    }
    return 1 if !%child;
    my $fresh = $self->_proc_tree_rows;
    if ( !$fresh ) {

        # Issue 619: a listing lost after the one that found
        # the children is not the children gone. This exit
        # cannot retain a verdict, so it names the limit
        # loud instead of ending in silence over them.
        warn "d2 web end: process listing lost before the serve's "
          . "children could be rejudged, so a child may still stand "
          . "unended and unsignalled on suspicion\n";
        return 1;
    }
    my %standing = map { $_->{pid} => $_ } @{$fresh};
    for my $pid ( sort { $a <=> $b } keys %child ) {
        my $row = $standing{$pid} or next;
        next if $row->{ppid} != $$;
        next if $row->{state} eq 'Z';
        next if $row->{ticks} != $child{$pid};

        # A direct child another runtime's marker proves a
        # neighbour is that runtime's, ticks exact or not.
        next if $self->_positively_foreign_pid($pid);
        $self->_gated_kill( 'KILL',
            $self->_checked_proof( 'own-child-ticks-exact', $pid ), $pid );
    }
    return 1;
}

# _shutdown_web($status)
# Persists final web state and exits the web child.
# Input: final status string.
# Output: never returns.
sub _shutdown_web {
    my ( $self, $status ) = @_;
    $self->_terminate_serve_children_before_exit;
    my $state = $self->web_state;
    if ( !$state ) {
        $state = {};
    }
    my $final_status = 'stopped';
    if ( defined $status && $status ne '' ) {
        $final_status = $status;
    }
    my $write_options = $self->{_web_state_lock_handle}
      ? { lock_handle => $self->{_web_state_lock_handle} } : undef;
    $self->_write_web_state(
        {
            %$state,
            pid        => $self->_normalized_process_id($$),
            status     => $final_status,
            updated_at => _now_iso8601( tz => "utc" ),
        },
        $write_options,
    );
    POSIX::_exit(0);
}

# _run_web_child($writer, $host, $port, %args)
# Runs the daemonized web child lifecycle and reports startup status.
# Input: pipe writer handle, host, port, worker count, ssl flag, and detach/redirect options.
# Output: process exit code.
sub _valid_prepared_serve_record {
    my ( $self, $state, $host, $port ) = @_;
    return 0 if ref $state ne 'HASH';
    return 0 if !defined $state->{pid} || $state->{pid} !~ /\A\d+\z/ || $state->{pid} == $$;
    return 0 if ( $state->{status} // '' ) ne 'starting' || ( $state->{kind} // '' ) ne 'serve';
    return 0 if !defined $state->{startticks} && !defined $state->{starttime};
    return 0 if !defined $state->{port} || $state->{port} !~ /\A\d+\z/ || $state->{port} != $port;
    return 0 if !defined $state->{host} || $state->{host} ne $host;
    if ( $self->{paths} ) {
        return 0 if ( $state->{runtime} // '' ) ne $self->{paths}->state_root;
        return 0 if ( $state->{home} // '' ) ne $self->{paths}->home;
    }
    return $self->_recorded_web_pid_trusted( $state->{pid} ) ? 1 : 0;
}

# _write_prepared_serve_status($identity, $status, %fields)
# Updates a prepared starter record only while its pid, token and scope still
# match the captured identity, so a child without a readable token cannot
# replace the starter with a pid-less record.
# Input: complete starter state, new status, and optional status fields.
# Output: state writer result or a propagated identity/write error.
sub _write_prepared_serve_status {
    my ( $self, $identity, $status, %fields ) = @_;
    my $current = $self->web_state || {};
    my $token_matches = 0;
    for my $key (qw(startticks starttime)) {
        next if !defined $identity->{$key} || !defined $current->{$key};
        $token_matches = "$identity->{$key}" eq "$current->{$key}" ? 1 : 0;
        last;
    }
    die "Prepared serve identity changed before status update\n"
      if ( $current->{pid} // 0 ) != $identity->{pid}
      || !$token_matches
      || ( $current->{kind} // '' ) ne 'serve'
      || ( $current->{runtime} // '' ) ne ( $identity->{runtime} // '' )
      || ( $current->{home} // '' ) ne ( $identity->{home} // '' );
    return $self->_write_web_state( { %{$current}, %fields, status => $status } );
}

sub _run_web_child {
    my ( $self, $writer, $host, $port, %args ) = @_;
    my $detach   = exists $args{detach}   ? $args{detach}   : 1;
    my $redirect = exists $args{redirect} ? $args{redirect} : 1;
    my $workers  = exists $args{workers}  ? $args{workers}  : 1;
    my $ssl      = exists $args{ssl}      ? $args{ssl}      : 0;
    if ($detach) {
        my $pid = $self->_start_web_background(
            host    => $host,
            port    => $port,
            workers => $workers,
            ssl     => $ssl,
        );
        $self->_write_startup_pipe_message( $writer, join( '|', 'ok', $pid, $host, $port ) . "\n" );
        return 0;
    }
    if ($redirect) {
        open STDIN, '<', File::Spec->devnull() or die $!;
        open STDOUT, '>>', $self->{files}->dashboard_log or die $!;
        open STDERR, '>>', $self->{files}->dashboard_log or die $!;
    }
    $ENV{DEVELOPER_DASHBOARD_WEB_SERVICE} = 1;
    $ENV{DEVELOPER_DASHBOARD_WEB_HOST}    = $host;
    $ENV{DEVELOPER_DASHBOARD_WEB_PORT}    = $port;
    $ENV{DEVELOPER_DASHBOARD_WEB_WORKERS} = $workers;
    $ENV{DEVELOPER_DASHBOARD_WEB_SSL}     = $ssl;
    my $prepared_state = eval { $self->web_state } || {};
    my $preserve_prepared = $self->_valid_prepared_serve_record( $prepared_state, $host, $port );
    my %session = $self->_web_session_flags(%args);
    my $child_record_written = $self->_write_web_starting_record( $host, $port, $workers, $ssl, undef, \%session );
    # A child that can prove its own token has replaced the handoff with its
    # own starting record. Subsequent status writes must follow that identity,
    # not the now-obsolete starter snapshot.
    $preserve_prepared = 0 if $child_record_written;
    die "Dashboard web child has no readable start token or complete starter record; no service was started\n"
      if !$child_record_written && !$preserve_prepared;
    local $0 = $self->_web_process_title( $host, $port );
    local $SIGNAL_MANAGER = $self;
    my $shutdown = sub {
        $self->_stop_companion_before_web_end;
        $self->_shutdown_web('stopped');
    };
    local $SIG{TERM} = $shutdown;
    local $SIG{INT}  = $shutdown;
    local $SIG{HUP}  = $shutdown;

    my $server = eval { $self->{app_builder}->( host => $host, port => $port, workers => $workers, ssl => $ssl ) };
    if ( my $start_error = $@ ) {
        if ($preserve_prepared) {
            $self->_write_prepared_serve_status( $prepared_state, 'error', error => "$start_error" );
        }
        else {
            $self->_clear_own_web_starting_record;
        }
        $self->_write_startup_pipe_message( $writer, "err: $start_error" );
        return 1;
    }

    my $daemon = eval { $server->start_daemon };
    if ( my $start_error = $@ ) {
        if ($preserve_prepared) {
            $self->_write_prepared_serve_status( $prepared_state, 'error', error => "$start_error" );
        }
        else {
            $self->_clear_own_web_starting_record;
        }
        $self->_write_startup_pipe_message( $writer, "err: $start_error" );
        return 1;
    }

    my $bound_host = $daemon->sockhost;
    my $bound_port = $daemon->sockport;
    my $child_pid = $self->_normalized_process_id($$);

    # The startup pipe is a private handshake with the forking parent, which
    # persists pid and state synchronously before start_web returns. Signalling it
    # before this child's own state write therefore exposes no consumer-visible
    # window: every caller that learns about the service through start_web already
    # sees persisted state, and the write below only refreshes it with the bound
    # endpoint. Keep the order - reversing it would delay the parent's read
    # without closing any window.
    $self->_write_startup_pipe_message( $writer, join( '|', 'ok', $child_pid, $bound_host, $bound_port ) . "\n" );
    # Detached startup returned above, so this child path only needs the
    # inherited-fd cleanup when its I/O was redirected.
    $self->_close_inherited_fds( close_ipc => 1 ) if $redirect;

    if ($preserve_prepared) {
        $self->_write_prepared_serve_status(
            $prepared_state, 'running',
            bound_host => $bound_host,
            workers    => $workers + 0,
            ssl        => $ssl + 0,
        );
    }
    else {
        $self->_write_web_state(
            {
            host         => $host,
            pid          => $child_pid,
            port         => $bound_port + 0,
            process_name => $self->_web_process_title( $host, $port ),
            started_at   => _now_iso8601( tz => "utc" ),
            status       => 'running',
            bound_host   => $bound_host,
            workers      => $workers + 0,
            ssl          => $ssl + 0,
            $self->_record_identity_fields( $child_pid, 'serve' ),
            }
        );
    }

    eval { $server->serve_daemon($daemon) };
    if ($@) {
        $self->_stop_companion_before_web_end;
        my $message = sprintf "[%s][web] %s\n", _now_iso8601( tz => "utc" ), $@;
        $self->{files}->append( 'dashboard_log', $message );
        if ($preserve_prepared) {
            $self->_write_prepared_serve_status(
                $prepared_state, 'error',
                error      => "$@",
                updated_at => _now_iso8601( tz => 'utc' ),
                bound_host => $bound_host,
                workers    => $workers + 0,
            );
        }
        else {
            $self->_write_web_state(
                {
                host       => $host,
                pid        => $child_pid,
                port       => $bound_port + 0,
                status     => 'error',
                error      => "$@",
                updated_at => _now_iso8601( tz => "utc" ),
                bound_host => $bound_host,
                workers    => $workers + 0,
                }
            );
        }
        return 1;
    }

    $self->_stop_companion_before_web_end;
    if ($preserve_prepared) {
        $self->_write_prepared_serve_status(
            $prepared_state, 'stopped',
            updated_at => _now_iso8601( tz => 'utc' ),
            bound_host => $bound_host,
            workers    => $workers + 0,
        );
    }
    else {
        $self->_write_web_state(
            {
            host       => $host,
            pid        => $child_pid,
            port       => $bound_port + 0,
            status     => 'stopped',
            updated_at => _now_iso8601( tz => "utc" ),
            bound_host => $bound_host,
            workers    => $workers + 0,
            }
        );
    }
    return 0;
}

# _write_startup_pipe_message($writer, $message)
# Writes one startup status payload to the parent startup pipe without relying
# on buffered stdio semantics in detached children.
# Input: writable startup pipe handle and message string.
# Output: true value after the whole message is written and the handle closed.
sub _write_startup_pipe_message {
    my ( $self, $writer, $message ) = @_;
    $message = '' if !defined $message;
    my $fd = fileno($writer);
    if ( !defined $fd || $fd < 0 ) {
        print {$writer} $message or die "Unable to write startup pipe: $!";
    }
    else {
        my $offset = 0;
        while ( $offset < length $message ) {
            my $written = syswrite( $writer, $message, length($message) - $offset, $offset );
            die "Unable to write startup pipe: $!" if !defined $written;
            $offset += $written;
        }
    }
    if ( !$self->_close_startup_pipe_writer($writer) ) {
        die "Unable to close startup pipe: $!" if $! !~ /Bad file descriptor/;
    }
    return 1;
}

# _close_startup_pipe_writer($writer)
# Closes one startup pipe writer handle for web-service child startup reporting.
# Input: writable startup pipe handle.
# Output: true value when the close succeeds and false when the caller should
# inspect $! for an expected close failure such as Bad file descriptor.
sub _close_startup_pipe_writer {
    my ( $self, $writer ) = @_;
    return close $writer;
}

# _detach_web_process_session()
# Detaches the current web-service child from the parent session when the
# active platform supports POSIX setsid.
# Input: none.
# Output: true value after detaching or after explicitly skipping setsid on
# platforms that do not implement it.
sub _detach_web_process_session {
    my ($self) = @_;
    return 1 if is_windows();
    setsid() or die "Unable to detach dashboard web service: $!";
    return 1;
}


# web_log(%args)
# Returns dashboard web-service log output, with optional tailing and follow mode.
# Input: optional lines count and follow flag.
# Output: log text string for non-follow mode, or streamed output via STDOUT in follow mode.
sub web_log {
    my ( $self, %args ) = @_;
    my $file = $self->{files}->resolve_file('dashboard_log');
    my $lines = $args{lines};
    my $follow = $args{follow} ? 1 : 0;
    my $start_pos = 0;
    if ( defined $lines ) {
        die 'Line count must be a non-negative integer' if $lines !~ /^\d+$/;
    }
    return '' if !$follow && !-f $file;

    my $log = '';
    if ( -f $file ) {
        open my $fh, '<', $file or die "Unable to read $file: $!";
        local $/;
        $log = <$fh>;
        $start_pos = tell($fh);
        close $fh;
    }
    $log = $self->_tail_text( $log, $lines ) if defined $lines;
    return $log if !$follow;

    my $old_stdout = select STDOUT;
    $| = 1;
    select $old_stdout;
    print $log if $log ne '';
    $self->_follow_log_file(
        file      => $file,
        start_pos => $start_pos,
    );
    return '';
}

# _tail_text($text, $lines)
# Returns the last N logical lines from a text buffer.
# Input: text string and non-negative integer line count.
# Output: tailed text string.
sub _tail_text {
    my ( $self, $text, $lines ) = @_;
    return '' if !defined $text || $text eq '';
    return $text if !defined $lines;
    return '' if $lines == 0;
    my @parts = split /\n/, $text, -1;
    my $had_trailing_newline = $parts[-1] eq '' ? 1 : 0;
    pop @parts if $had_trailing_newline;
    my $start = @parts - $lines;
    $start = 0 if $start < 0;
    my $tail = join "\n", @parts[ $start .. $#parts ];
    $tail .= "\n" if $had_trailing_newline && $tail ne '';
    return $tail;
}

# _follow_log_file(%args)
# Streams appended content from one log file until interrupted, installing
# termination handlers before any filesystem setup so an early signal is clean.
# Input: file path plus optional poll interval seconds and start byte offset.
# Output: never returns under normal command use; prints new log chunks to STDOUT.
sub _follow_log_file {
    my ( $self, %args ) = @_;
    my $file = $args{file} || die 'Missing log file';
    my $interval = defined $args{interval} ? $args{interval} : 0.1;
    my $start_pos = $args{start_pos};
    local $SIG{TERM} = sub { POSIX::_exit(0) };
    local $SIG{INT}  = sub { POSIX::_exit(0) };
    local $SIG{HUP}  = sub { POSIX::_exit(0) };
    my $fh;
    if ( !open( $fh, '<', $file ) ) {
        open my $create_fh, '>>', $file or die "Unable to create $file: $!";
        close $create_fh;
        $self->{paths}->secure_file_permissions($file);
        open( $fh, '<', $file ) or die "Unable to read $file: $!";
    }
    if ( defined $start_pos ) {
        seek $fh, $start_pos, 0 or die "Unable to seek $file: $!";
    }
    else {
        seek $fh, 0, 2 or die "Unable to seek $file: $!";
    }
    while (1) {
        my $chunk = '';
        my $read = sysread( $fh, $chunk, 8192 );
        if ( defined $read && $read > 0 ) {
            print $chunk;
            next;
        }
        sleep $interval;
    }
}

# _pending_web_state_file($file)
# Builds the per-writer staging path _write_web_state writes to before the
# atomic rename into $file. Its own sub (matching the pattern in
# Auth.pm/Collector.pm/SessionStore.pm/Zipper.pm) exists so a coverage test
# can exercise the real path-generation logic directly. DD-850: pid+wall-
# clock-second alone is NOT collision-safe (see DD-848) - the per-process
# monotonic counter below guarantees no two calls from one process ever
# collide, whatever the timing; cross-process collision remains prevented
# by pid uniqueness among live processes.
# Input: final destination file path string.
# Output: staging file path string.
my $_web_state_seq = 0;

sub _pending_web_state_file {
    my ( $self, $file ) = @_;
    return sprintf '%s.%s.%s.%s.pending', $file, $$, time, ++$_web_state_seq;
}

# _open_web_state_lock()
# Opens the stable lock file and holds its exclusive lock for one complete
# web-state read-modify-write or cleanup operation.
# Input: none.
# Output: an open filehandle holding the web-state lock.
sub _open_web_state_lock {
    my ($self) = @_;
    my $file = $self->{files}->web_state;
    my $lock = "$file.lock";
    open my $lock_fh, '>>', $lock or die "Unable to open $lock: $!";
    $self->{paths}->secure_file_permissions($lock);
    if ( !_lock_file_until_stop_deadline( $lock_fh, $lock, 'web-state' ) ) {
        close $lock_fh or die "Unable to close expired web-state lock $lock: $!";
        die "d2 stop: web-state lock was not acquired before the shared deadline; state retained\n";
    }
    return $lock_fh;
}

# _persist_unproven_family_state($saved_state, $claims)
# Persists surviving process-family claims without replacing a newer web
# generation that may have been published after this stop took its snapshot.
# Input: the web-state snapshot captured at stop entry and an array reference
#        of unresolved family claim hashes.
# Output: the result of asking the state writer to merge supplied claims with
#         the latest state while holding its exclusive publication lock.
sub _persist_unproven_family_state {
    my ( $self, $saved_state, $claims ) = @_;
    return $self->_write_web_state( $saved_state,
        { merge_unproven_family => ( ref $claims eq 'ARRAY' ? $claims : [] ) } );
}

# _write_web_state($state, $options)
# Atomically persists the web service state snapshot under a stable exclusive
# lock. Optional claim settings preserve the latest generation and union or
# prune unresolved process-family claims while the lock is held. A supplied
# lock handle lets an interrupted state operation reuse its existing lock.
# Input: state hash reference and optional hash reference with a
#        merge_unproven_family array reference, prune_unproven_family boolean,
#        or lock_handle filehandle.
# Output: the complete written state hash reference.
sub _write_web_state {
    my ( $self, $data, $options ) = @_;
    my $file = $self->{files}->web_state;
    my $lock_fh = ref $options eq 'HASH' && $options->{lock_handle}
      ? $options->{lock_handle} : $self->_open_web_state_lock;
    local $self->{_web_state_lock_handle} = $lock_fh;

    my $payload = {};
    if ($data) {
        $payload = $data;
    }
    my $existing;
    my $existing_read = 0;
    if ( ref $options eq 'HASH'
        && ( ref $options->{merge_unproven_family} eq 'ARRAY'
          || $options->{prune_unproven_family} ) )
    {
        $existing = $self->web_state;
        $existing_read = 1;
        my $base = ref $existing eq 'HASH' ? $existing
          : ref $data eq 'HASH' ? $data : {};
        my @saved_claims = ref $base->{unproven_family} eq 'ARRAY'
          ? @{ $base->{unproven_family} } : ();
        my @all_claims = (
            ref $base->{unproven_family} eq 'ARRAY'
              ? @{ $base->{unproven_family} } : (),
            ref $options->{merge_unproven_family} eq 'ARRAY'
              ? @{ $options->{merge_unproven_family} } : (),
        );
        my %tokened_pid = map {
            ref $_ eq 'HASH' && defined $_->{pid}
              && ( defined $_->{startticks} || defined $_->{starttime} )
              ? ( $_->{pid} => 1 ) : ()
        } @all_claims;
        # A fresh token makes a same-pid tokenless claim redundant. Keep
        # distinct tokened generations separate because pid reuse is real.
        my %seen;
        my @merged;
        for my $claim (@all_claims) {
            next if ref $claim ne 'HASH' || !defined $claim->{pid}
              || $claim->{pid} !~ /\A\d+\z/ || $claim->{pid} <= 1
              || ( defined $claim->{startticks} && $claim->{startticks} !~ /\A\d+\z/ )
              || ( defined $claim->{starttime} && $claim->{starttime} !~ /\A\d+\z/ );
            my $claim_pid = $claim->{pid} + 0;
            my $has_token = defined $claim->{startticks} || defined $claim->{starttime};
            next if !$has_token && $tokened_pid{$claim_pid};
            if ( $has_token && $seen{"$claim_pid:unknown"} ) {
                @merged = grep {
                    !defined $_->{pid} || $_->{pid} != $claim_pid
                      || defined $_->{startticks} || defined $_->{starttime}
                } @merged;
                delete $seen{"$claim_pid:unknown"};
            }
            if ( $options->{prune_unproven_family} ) {
                next if !$self->_pid_is_running($claim_pid);
                my $snapshot = $self->_pack_identity_snapshot(
                    { ticks => $claim->{startticks}, started => $claim->{starttime} } );
                my $generation = defined $snapshot
                  ? $self->_generation_state( { $claim_pid => $snapshot }, $claim_pid )
                  : 'unknown';
                next if $generation eq 'changed';
            }
            my $key = join ':', $claim_pid,
              ( defined $claim->{startticks} ? "ticks=$claim->{startticks}"
                  : defined $claim->{starttime} ? "started=$claim->{starttime}" : 'unknown' );
            next if $seen{$key}++;
            push @merged, { %$claim };
        }
        if ( $options->{prune_unproven_family}
            && json_encode_stored(\@saved_claims) eq json_encode_stored(\@merged) )
        {
            return $base;
        }
        $payload = {
            %{$base},
            unproven_family => \@merged,
        };
    }
    # Issue 479: identity continuity. A rewrite naming the
    # same pid without identity fields keeps the token and
    # scope the spawner recorded; it never mints proof for
    # a pid no record named.
    if ( $payload->{pid} ) {
        $existing = eval { $self->web_state } if !$existing_read;
        if ( ref $existing eq 'HASH'
            && !exists $payload->{unproven_family}
            && ref $existing->{unproven_family} eq 'ARRAY'
            && @{ $existing->{unproven_family} } )
        {
            $payload = { %$payload };
            $payload->{unproven_family} = [ map { +{%$_} }
                grep { ref $_ eq 'HASH' } @{ $existing->{unproven_family} } ];
        }
        if ( ref $existing eq 'HASH'
            && ( $existing->{pid} // 0 ) == $payload->{pid}
            && !defined $payload->{startticks} && !defined $payload->{starttime} )
        {
            $payload = { %$payload };
            for my $key (qw(startticks starttime runtime home kind)) {
                $payload->{$key} = $existing->{$key}
                  if defined $existing->{$key} && !defined $payload->{$key};
            }
        }
    }
    # Issue 862, narrowed contract: the web record reports the
    # effective worker count for this platform - on Windows a
    # serve proceeds single-process whatever saved or project
    # count it was handed, and the record says so, never the
    # configured count it cannot honour.
    if ( defined $payload->{workers} ) {
        my $effective = $self->_effective_web_workers( $payload->{workers} );
        $payload = { %$payload, workers => $effective }
          if $effective != $payload->{workers};
    }
    $payload = $self->_complete_record_or_no_pid( $payload, 'serve' );
    my $tmp = $self->_pending_web_state_file($file);
    open my $fh, '>:raw', $tmp or die "Unable to write $tmp: $!";
    print {$fh} json_encode_stored($payload)
      or die "Unable to write $tmp: $!";
    close $fh or die "Unable to close $tmp: $!";
    $self->{paths}->secure_file_permissions($tmp);
    $self->_replace_state_file( $tmp, $file );
    $self->{paths}->secure_file_permissions($file);
    return $payload;
}




# _replace_path_via_powershell($source, $target)
# Uses the native Windows Move-Item path as a last-resort file replacement
# fallback when Perl's in-process rename fails inside detached Windows runtime
# flows.
# Input: source file path and destination file path.
# Output: boolean success flag and optional failure text string.
sub _replace_path_via_powershell {
    my ( $self, $source, $target ) = @_;

    # DD-597: system() below mutates the caller's global $? as a side effect;
    # without this guard that stays set in the caller's process after this
    # sub returns.
    local $?;
    return ( 0, '' ) if !is_windows();
    my @script = (
        q{$ErrorActionPreference = 'Stop'},
        'Move-Item -LiteralPath '
          . _powershell_single_quote($source)
          . ' -Destination '
          . _powershell_single_quote($target)
          . ' -Force',
    );
    my $powershell = _powershell_command;
    return ( 0, 'Unable to resolve a PowerShell executable for the dashboard runtime' )
      if !length $powershell;
    my ( $stdout, $stderr, $exit_code ) = capture {
        _bounded_system $powershell, '-NoLogo', '-NoProfile', '-Command', join '; ', @script;
        return $? >> 8;
    };
    return ( 1, '' ) if $exit_code == 0;
    return ( 0, join '', grep { defined && $_ ne '' } $stderr, $stdout );
}


# _web_state_generation_matches($current, $expected)
# Confirms that the state currently on disk still names the generation a
# caller captured before cleanup. Missing or incomparable identity tokens do
# not authorise deleting state.
# Input: current and expected web-state hash references.
# Output: boolean generation match.
sub _web_state_generation_matches {
    my ( $self, $current, $expected ) = @_;
    return 0 if ref $current ne 'HASH' || ref $expected ne 'HASH';
    return 0 if !defined $current->{pid} || !defined $expected->{pid}
      || $current->{pid} !~ /\A\d+\z/ || $expected->{pid} !~ /\A\d+\z/
      || $current->{pid} != $expected->{pid};
    for my $key (qw(runtime home kind port)) {
        my $current_value  = defined $current->{$key}  ? "$current->{$key}"  : '';
        my $expected_value = defined $expected->{$key} ? "$expected->{$key}" : '';
        return 0 if $current_value ne $expected_value;
    }
    my $current_token = $self->_pack_identity_snapshot(
        { ticks => $current->{startticks}, started => $current->{starttime} } );
    my $expected_token = $self->_pack_identity_snapshot(
        { ticks => $expected->{startticks}, started => $expected->{starttime} } );
    return 0 if !defined $current_token || !defined $expected_token;
    return $self->_identity_snapshot_relation( $current_token, $expected_token ) eq 'same' ? 1 : 0;
}

# _cleanup_web_files($expected_state)
# Removes persisted web pid and state files.
# Input: optional web-state hash reference captured by the caller.
# Output: true value. A file that cannot be removed is reported by a
#         warning naming it and the OS error, and the cleanup carries on with the next
#         file (item 44, Option B): a stale file left behind must never
#         be silent, and a failed removal must never abort the stop or
#         start that called the cleanup. If unresolved family claims remain,
#         their state is retained while the web pidfile is removed.
sub _cleanup_web_files {
    my ( $self, $expected ) = @_;
    my $lock_fh = $self->_open_web_state_lock;
    local $self->{_web_state_lock_handle} = $lock_fh;
    my $state = $self->web_state;
    if ( ref $expected eq 'HASH'
        && !( !defined $state && !defined $expected->{pid}
              && !-e $self->{files}->web_state
              && !-l $self->{files}->web_state )
        && !$self->_web_state_generation_matches( $state, $expected ) )
    {
        warn "d2: retained web state because cleanup snapshot no longer matches the current generation\n";
        return 0;
    }
    if ( ref $expected ne 'HASH' && ref $state eq 'HASH'
        && defined $state->{pid} && $state->{pid} =~ /\A\d+\z/
        && $self->_pid_is_running( $state->{pid} ) )
    {
        warn "d2: retained live web state because cleanup had no matching generation snapshot\n";
        return 0;
    }
    # A companion bind failure recorded by an earlier serve
    # must not outlive the serve: the staging poll reads the
    # record as the current start's own outcome. It is
    # cleared only after the state generation is authorised.
    my $bind_failure = $self->_companion_bind_failure_file;
    if ( defined $bind_failure ) {
        unlink $bind_failure if -f $bind_failure;
        unlink "$bind_failure.fallback" if -f "$bind_failure.fallback";
    }
    my @claims = ref $state eq 'HASH' && ref $state->{unproven_family} eq 'ARRAY'
      ? grep { ref $_ eq 'HASH' } @{ $state->{unproven_family} } : ();
    if (@claims) {
        my $remove_failed = 0;
        if ( !defined $self->{files}->remove('web_pid') ) {
            my $file = $self->{files}->resolve_file('web_pid');
            my $reason = $self->{files}->last_remove_error || 'unknown error';
            warn "Unable to remove $file while retaining process-family claims: $reason\n";
            $remove_failed = 1;
        }
        $self->_write_web_state( { unproven_family => [ map { +{%$_} } @claims ] },
            { lock_handle => $lock_fh } );
        warn "d2: retained unresolved process-family claims in web state during cleanup\n";
        return $remove_failed ? 'cleanup_failed' : 1;
    }
    my $remove_failed = 0;
    for my $name (qw(web_pid web_state)) {
        my $file   = $self->{files}->resolve_file($name);
        my $removed = $self->{files}->remove($name);
        next if defined $removed && !-e $file && !-l $file;
        my $reason = $self->{files}->last_remove_error;
        $reason = 'path remains after removal attempt' if !defined $reason || $reason eq '';
        warn "Unable to remove $file: $reason\n";
        $remove_failed = 1;
    }
    return $remove_failed ? 'cleanup_failed' : 1;
}




# _web_process_title($host, $port)
# Builds the managed web process title string.
# Input: host and port values.
# Output: process title string.
sub _web_process_title {
    my ( $self, $host, $port ) = @_;
    return "d2 web: $host:$port";
}

# _portable_signal($signal)
# Converts signal names used by dashboard lifecycle code into POSIX signal numbers.
# Input: signal name or numeric signal value.
# Output: numeric signal value safe for Perl builds that reject named signals.
sub _portable_signal {
    my ($signal) = @_;
    die 'Missing signal name' if !defined $signal || $signal eq '';
    return $signal + 0 if $signal =~ /^\d+$/;
    my %signal_number = (
        HUP  => 1,
        INT  => 2,
        TERM => 15,
        KILL => 9,
    );
    my $name = uc $signal;
    die "Unsupported signal name: $signal" if !exists $signal_number{$name};
    return $signal_number{$name};
}

# _send_signal($signal, @pids)
# Sends a portable numeric signal to live process ids.
# Input: signal name/number and candidate process id values.
# Output: number of process ids signalled by Perl kill.
sub _send_signal {
    my ( $self, $signal, @pids ) = @_;

    # DD-597: system() below (Windows taskkill path) mutates the caller's
    # global $? as a side effect; without this guard that stays set in the
    # caller's process after this sub returns.
    local $?;
    my @targets = grep { defined $_ && /^\d+$/ && $_ > 0 } @pids;
    return 0 if !@targets;
    if (is_windows()) {
        my $joined = join ',', @targets;
        my @taskkill = (_taskkill_command);
        for my $target (@targets) {
            push @taskkill, '/PID', $target;
        }
        # Issue 479: no send carries the tree flag - /T
        # signals children no identity check ever saw.
        # Children are terminated only where each is
        # identity-checked by the caller; the force flag
        # is the KILL step's alone.
        push @taskkill, '/F' if $signal =~ /\AKILL\z/i;
        my ( $stdout, $stderr, $exit_code ) = capture {
            _bounded_system @taskkill;
            return $? >> 8;
        };
        return scalar @targets if $exit_code == 0;
        if ( defined $stderr && $stderr =~ /not found/i ) {
            return scalar @targets;
        }
        if ( defined $stdout && $stdout =~ /not found/i ) {
            return scalar @targets;
        }
        if ( $signal =~ /^(?:TERM|KILL)$/i ) {
            # taskkill exits non-zero when ANY process in the tree fails,
            # even when the target itself was terminated: solo #220 saw the
            # target 9000 and one child terminated, but a just-exited worker
            # child refused with "The operation attempted is not
            # supported", so the restart died while the web was already
            # down and printed plain text instead of JSON. The stop's goal
            # is the target being gone: verify that directly, with the same
            # bounded wait the other stop paths use, and only report a
            # failure when a target is still alive afterwards. Callers re-verify liveness
            # themselves (stop_web escalates, _ensure_collector_pid_stopped
            # dies on a survivor), so a target that is verifiably gone can
            # never be masked by this.
            # Issue 618: 124 is the bounded road's timeout -
            # the command already spent its whole bound, or
            # the ceiling was spent before it started, so
            # the verify below reads liveness once and waits
            # for nothing. Waiting again would charge the
            # same hang twice.
            for ( 1 .. 20 ) {
                last if $exit_code == 124;
                last if !grep { $self->_pid_is_running($_) } @targets;
                last if defined $_SIGNAL_DEADLINE && time() >= $_SIGNAL_DEADLINE;
                last
                  if defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE
                  && time() >= $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE;
                _charged_sleep 0.1;
            }
            my @still_running = grep { $self->_pid_is_running($_) } @targets;
            return scalar @targets if !@still_running;
            # A graceful TERM the target refuses is not this
            # send's failure to report: since the TERM send
            # stopped carrying the force flag (finding
            # 4915494939), a standing target after the wait
            # is the caller's escalation to make - stop_web
            # checks liveness itself and sends its KILL step -
            # and dying here would end the stop before that
            # step runs (CodeRabbit review 6342170682, third
            # Major). The TERM send returns with nothing
            # stopped; the named failure below is the KILL step's.
            return 0 if $signal =~ /\ATERM\z/i;
        }
        # Issue 618: a failed KILL is reported, never fatal.
        # Dying here ended the whole stop over one survivor,
        # before the caller's own verdict - every caller
        # re-verifies liveness itself, so the truthful answer
        # is nothing stopped, the survivor named, and the
        # stop's verdict false over it. A hung taskkill
        # abandoned at its bound lands here the same way.
        warn "Failed to stop Windows process ids $joined: "
          . ( $stderr || '' ) . ( $stdout || '' ) . "\n"
          if $signal =~ /\AKILL\z/i;
        return 0;
    }
    my $portable_signal = _portable_signal($signal);
    return kill $portable_signal, @targets;
}

# _is_managed_web($pid)
# Checks whether a pid belongs to a managed dashboard web process.
# Issue 479: the central identity gate decides, as on every
# road. The web-service environ flag, a running record
# naming the pid on its own port and a d2 web title were the
# old proofs; every runtime's serve carries all three, so
# each one claimed a neighbour. Own marker, a validated
# record token, or bound descent from either is the proof.
# Input: process id integer.
# Output: boolean managed flag.
sub _is_managed_web {
    my ( $self, $pid ) = @_;
    return 0 if !$pid || !kill 0, $pid;
    return 0 if !$self->_same_pid_namespace($pid);
    return $self->_proven_own_pid( $pid, kind => 'serve' );
}

# _background_web_command(%args)
# Builds the detached helper command used to host the foreground web listener
# in its own process without also starting collector loops.
# Input: host, port, worker count, and ssl flag.
# Output: argument list for the private foreground supervisor helper.
sub _background_web_command {
    my ( $self, %args ) = @_;
    my $core = $self->_dashboard_core_helper_path('web-foreground');
    my $perl = $self->_current_perl_command;
    my @command = (
        $perl,
        $self->_perl_library_args,
        $core,
        'web-foreground',
        '--host',
        $args{host},
        '--port',
        $args{port},
        '--workers',
        $args{workers},
    );
    push @command, '--ssl' if $args{ssl};
    # Issue 862: a defined false ssl rides the command line too -
    # the foreground child initialises its ssl from the saved
    # settings, so an unforwarded false would be re-read there as
    # the saved value and the detached serve would serve SSL the
    # session refused.
    push @command, '--no-ssl' if defined $args{ssl} && !$args{ssl};
    # Issue 862: the session's editor and indicators values ride
    # the same command line as host, port, workers and ssl, so the
    # foreground child writes them into its own web record.
    push @command, '--no-editor' if $args{no_editor};
    push @command, '--editor' if defined $args{no_editor} && !$args{no_editor};
    push @command, '--no-indicators' if $args{no_indicators};
    push @command, '--indicators' if defined $args{no_indicators} && !$args{no_indicators};
    push @command, '--starter-pid', $args{starter_pid}
      if defined $args{starter_pid} && $args{starter_pid} =~ /\A\d+\z/;
    return @command;
}

# _windows_background_web_command(%args)
# Retains the historical Windows helper name while delegating to the shared
# platform-neutral command builder.
# Input: host, port, worker count, and ssl flag.
# Output: argument list for the private foreground supervisor helper.
sub _windows_background_web_command {
    my ( $self, %args ) = @_;
    return $self->_background_web_command(%args);
}

# _background_collector_supervisor_command()
# Builds the helper command used to start the detached collector watchdog on
# every supported platform.
# Input: none.
# Output: command list suitable for system 1, @command on Windows.
sub _background_collector_supervisor_command {
    my ($self) = @_;
    my $core = $self->_dashboard_core_helper_path('collector-supervisor-foreground');
    my $perl = $self->_current_perl_command;
    return (
        $perl,
        $self->_perl_library_args,
        $core,
        'collector-supervisor-foreground',
    );
}


# _spawn_windows_background_command(@command)
# Launches one detached background Windows process command and returns the
# spawned pid.
# Input: command list.
# Output: spawned pid integer or undef when the command could not be launched.
sub _spawn_windows_background_command {
    my ( $self, @command ) = @_;

    # DD-597: system() below mutates the caller's global $? as a side effect;
    # without this guard that stays set in the caller's process after this
    # sub returns.
    local $?;
    my $stdout_log = $self->{files}->dashboard_log;
    my $stderr_log = $stdout_log . '.stderr';
    my @script = (
        q{$ErrorActionPreference = 'Stop'},
        '$job = Start-Process'
          . ' -FilePath ' . _powershell_single_quote( $command[0] )
          . ' -ArgumentList ' . join( ', ', map { _powershell_single_quote($_) } @command[ 1 .. $#command ] )
          . ' -WindowStyle Hidden'
          . ' -RedirectStandardOutput ' . _powershell_single_quote($stdout_log)
          . ' -RedirectStandardError ' . _powershell_single_quote($stderr_log)
          . ' -PassThru',
        q{[Console]::Out.WriteLine($job.Id)},
    );
    my $powershell = _powershell_command;
    die "Unable to launch detached Windows web process: powershell is unavailable\n"
      if !length $powershell;
    my ( $stdout, $stderr, $exit_code ) = capture {
        system $powershell, '-NoLogo', '-NoProfile', '-Command', join '; ', @script;
        return $? >> 8;
    };
    die "Unable to launch detached Windows web process: $stderr$stdout"
      if $exit_code != 0;
    my ($pid) = grep { /^\d+$/ && $_ > 0 } split /\r?\n/, ( $stdout || '' );
    return $pid;
}


# _pkill_perl($pattern, $exclude, $scope)
# Issue 479: terminates processes whose command lines match
# a pattern, enumerated from the process table on every
# platform. The system pkill road is gone: it named no pids,
# so it could not honour the floor, a scope, an identity
# recheck or an escalation, and a TERM-ignoring worker
# survived ordinary Linux and macOS. The ladder is TERM, a
# bounded grace, an identity recheck, then KILL of the
# survivors, one by one: one unkillable process never aborts
# the rest and never raises to the caller (a browser request
# must not 500 for it), and the whole burst - every process
# together - shares one 15 second deadline for its waits,
# never a per-process budget. A taskkill or table read that
# itself hangs is outside that bound; no timeout wraps the
# external command today.
# Floor: init, the low system pids (Windows System is 4) and
# this process are never signalled, TERM included.
# Scope: a hash reference with runtime_root is required -
# no scope, no kill. Only proven own matches are signalled
# (own marker, or a validated record; a recorded singleton
# worker is a candidate even where its command line carries
# no title, the Windows ajax road). Cross-runtime and
# unproven matches are named and left standing; an unproven
# name alone does not falsify the burst.
# Identity recheck before every send: the evidence the
# scan judged is read again at the TERM (hostile nine
# A3 - a basis minted from the scan alone signalled a
# holder recycled between scan and send on the scan's
# assertion), and before KILL the start token read at
# TERM time - ticks, or the whole-second creation epoch
# where no ticks listing exists (issue 479 F2) - and any
# marker must be the same, so a recycled or unreadable
# pid is skipped and named. A holder spared at either
# recheck still stands, so it stays a survivor and the
# burst returns false for it (F3).
# Input: pattern, optional exclusion hash, optional scope.
# Output: 1 only when no survivor stands; 0 with the
# survivors named in a warning otherwise. Never 1 while a
# survivor stands.
sub _pkill_perl {
    my ( $self, $pattern, $exclude, $scope ) = @_;
    local $?;
    return 0 if !$scope || !$scope->{runtime_root};
    local $_SIGNAL_DEADLINE = _signal_burst_deadline();
    my $floor = sub { return $_[0] <= 4 || $_[0] == $$ };
    my $token_of = sub { return $self->_identity_snapshot( $_[0] )->{ $_[0] } };
    my $marker_of = sub {
        return eval {
            $self->_read_process_env_marker( $_[0],
                'DEVELOPER_DASHBOARD_RUNTIME_ROOT' );
        };
    };
    # Issue 479: kind on this road too. The singleton road
    # is ajax, a web pattern is serve, and an explicit scope
    # kind wins; a token-exact record of another kind names
    # that other process however the pattern reads.
    my $kind = $scope->{kind}
      || ( defined $scope->{singleton} || $pattern =~ /ajax/ ? 'ajax'
        : $pattern =~ /web/ ? 'serve'
        : undef );
    my @failures;

    # Issue 479 hostile nine A3: no default basis. The
    # default spelled proven-own-match for a send that had
    # rechecked nothing; every send below now names the
    # recheck it has just made, and a send naming none
    # mints an empty verdict and reaches no leaf.
    my $send = sub {
        my ( $signal, $pid, $basis ) = @_;
        my $ok = eval {
            $self->_gated_signal( $signal,
                $self->_checked_proof( $basis, $pid ), $pid );
            1;
        };
        push @failures, "$signal $pid: $@" if !$ok;
        return $ok;
    };
    my $wait_gone = sub {
        my (@pids) = @_;
        for ( 1 .. 20 ) {
            last if !grep { $self->_pid_is_running($_) } @pids;
            last if time() >= $_SIGNAL_DEADLINE;
            _charged_sleep 0.1;
        }
    };

    # Issue 479 hostile nine A3: the TERM carries evidence,
    # not the scan's assertion. Everything that proved the
    # match is read again at the send, through the same
    # seams the scan judged by: a marker read now must be
    # this runtime's own and the very marker the scan read
    # where one stood, a start token the scan read must
    # stand exact, and a match with neither token nor
    # marker to bind the holder to the judgement - the
    # gate's record and descent roads each stand on a
    # token, so this is the transient where the snapshot
    # read none - is withheld, never signalled on absence.
    # Token exact is what binds the holder to the scan's
    # whole judgement, kind refusal and any kind word in
    # its initial environ included: that environ is fixed
    # for a generation, so the recheck reads no word of
    # its own and depends on none. A holder withheld here
    # was proven at the scan and still stands, so it stays
    # a survivor below exactly as one spared at the KILL
    # recheck does (F3), and no later road in the burst
    # may admit it again.
    my ( %identity, %withheld );
    my $term_proven = sub {
        my ( $pid, $was ) = @_;
        my $now_marker = $marker_of->($pid);
        my $now_token  = $token_of->($pid);
        my $bound =
             !( defined $now_marker && $now_marker ne ''
                && $now_marker ne $scope->{runtime_root} )
          && !( defined $was->{marker} && $was->{marker} ne ''
                && ( !defined $now_marker
                     || $now_marker ne $was->{marker} ) )
          && !( defined $was->{token}
                && ( !defined $now_token
                     || $self->_identity_snapshot_relation( $was->{token}, $now_token ) ne 'same' ) )
          && ( defined $was->{token}
               || ( defined $was->{marker} && $was->{marker} ne '' ) );
        if ( !$bound ) {
            warn "d2: pid $pid changed or lost its proof between "
              . "the scan and the TERM; left standing\n";
            $withheld{$pid} = 1;
            return;
        }
        $identity{$pid} = {
            token  => $now_token // $was->{token},
            marker => defined $now_marker && $now_marker ne ''
              ? $now_marker
              : $was->{marker},
        };
        $send->( 'TERM', $pid, 'token-and-marker-rechecked' );
    };
    for my $proc ( $self->_ps_processes ) {
        my $pid = $proc->{pid};
        next if !defined $pid || $pid !~ /^\d+$/ || $floor->($pid);
        next if !$self->_proc_owned_by_current_user($proc);
        next if $exclude && $exclude->{$pid};
        next if !defined $proc->{args} || $proc->{args} !~ /$pattern/;
        my $marker = $marker_of->($pid);
        if ( defined $marker && $marker ne ''
            && $marker ne $scope->{runtime_root} )
        {
            warn "d2: pid $pid matches $pattern but belongs to "
              . "another runtime ($marker); left standing\n";
            next;
        }
        # Issue 479 hostile eight: as the central gate, the
        # marker here proves no generation without a readable
        # start token beside it.
        my $token = $token_of->($pid);
        # Issue 479: where a kind is known the root alone
        # proves nobody here either - the kind's own word
        # must stand beside it, as at the central gate, or
        # an own collector worker would take an ajax burst.
        my $proven = ( defined $marker && $marker eq $scope->{runtime_root}
              && defined $token
              && ( !$kind
                   || ( ref $self
                        && ( $self->_marker_role($pid) // '' ) eq $kind ) ) )
          || ( ref $self
            && $self->_proven_own_pid( $pid, $kind ? ( kind => $kind ) : () ) );
        if ( $proven && $kind && ref $self ) {
            for my $rec ( $self->_identity_records ) {
                next
                  if !defined $rec->{pid}
                  || $rec->{pid} !~ /^\d+$/
                  || $rec->{pid} != $pid
                  || ( $rec->{kind} // '' ) eq $kind;
                $proven = 0 if $self->_record_proves_pid( $rec, $pid );
            }
        }
        if ( !$proven ) {
            warn "d2: pid $pid matches $pattern but is unproven "
              . "(no own marker, no validated record); left standing\n";
            next;
        }
        $term_proven->( $pid, { token => $token, marker => $marker } );
    }
    if ( ref $self && defined $scope->{singleton} ) {
        for my $rec ( eval { $self->_read_ajax_spawn_records } ) {
            my $pid = $rec->{pid};
            next if !defined $pid || $floor->($pid)
              || $identity{$pid} || $withheld{$pid};
            next if ( $rec->{singleton} // '' ) ne $scope->{singleton};
            next if $exclude && $exclude->{$pid};
            next if !$self->_pid_is_running($pid);
            next if !$self->_record_proves_pid( $rec, $pid, undef, 'ajax' );
            # The recorded road is rechecked at its send
            # alike, another runtime's marker read now
            # included: a token-exact record whose holder
            # carried another runtime's marker was TERMd
            # here before, nothing having read it.
            $term_proven->( $pid,
                { token => $token_of->($pid), marker => $marker_of->($pid) } );
        }
    }
    my @termed = sort { $a <=> $b } keys %identity;
    $wait_gone->(@termed);
    my @survivors = grep { $self->_pid_is_running($_) } @termed;
    if (@survivors) {
        my $now_tokens = $self->_identity_snapshot(@survivors);
        my @verified;
        for my $pid (@survivors) {
            next if $floor->($pid);
            my $was = $identity{$pid} || {};
            if ( defined $was->{token}
                && $self->_identity_snapshot_relation( $was->{token}, $now_tokens->{$pid} ) ne 'same' )
            {
                warn "d2: pid $pid was recycled or unreadable during "
                  . "the grace; left standing\n";
                next;
            }
            my $now_marker = $marker_of->($pid);
            if ( defined $now_marker && $now_marker ne ''
                && $now_marker ne $scope->{runtime_root} )
            {
                warn "d2: pid $pid belongs to another runtime at "
                  . "the KILL; left standing\n";
                next;
            }
            if ( defined $was->{marker} && $was->{marker} ne '' ) {
                if ( !defined $now_marker || $now_marker ne $was->{marker} ) {
                    warn "d2: pid $pid lost its own marker during the "
                      . "grace; left standing\n";
                    next;
                }
            }
            elsif ( !defined $was->{token} ) {
                warn "d2: pid $pid has no start token or marker to "
                  . "recheck; left standing\n";
                next;
            }
            push @verified, $pid;
        }
        $send->( 'KILL', $_, 'token-and-marker-rechecked' ) for @verified;
        $wait_gone->(@verified);
        @survivors = grep { $self->_pid_is_running($_) } @survivors;
    }
    @survivors = sort { $a <=> $b } ( @survivors,
        grep { $self->_pid_is_running($_) } keys %withheld );
    if ( @survivors || @failures ) {
        warn "d2: termination of $pattern left survivors ("
          . join( ', ', @survivors ) . ")"
          . ( @failures ? "; failures: " . join( '; ', @failures ) : '' )
          . "\n";
        return 0 if @survivors;
    }
    return 1;
}

# _find_processes_by_prefix($prefix, $rows)
# Returns running processes whose command lines start with a prefix.
# Input: prefix string and optional process-table rows (array reference
# as returned by _ps_processes) to search instead of scanning the table
# again; callers that already hold a scan pass its rows in.
# Output: list of process hash references.
#
# A process also matches when its command line shows it ADOPTING the prefix
# as its title - a `$0 = "<prefix>..."` (or '$0 = ...') assignment in the
# program text. Under qemu user-mode emulation the guest's $0 write never
# reaches the host's /proc, so the adopted title itself is invisible, but
# the assignment that sets it is still visible in the spawn argv: a fixture
# child spawned as `perl -e '$0 = "d2 ajax: NAME"; ...'` shows
# `/usr/bin/qemu-aarch64 /usr/bin/perl -e $0 = "d2 ajax: NAME"; ...`.
# This is deliberately NOT a plain substring match: the assignment form is
# precise, and a plain substring would newly match unrelated processes whose
# own argv merely mentions the pattern - a `pkill -f '^d2 ajax: NAME$'`
# command line, for example, contains the pattern text but never a $0
# assignment.
sub _find_processes_by_prefix {
    my ( $self, $prefix, $rows ) = @_;
    my @matches;
    my @procs = ref($rows) eq 'ARRAY' ? @{$rows} : $self->_ps_processes;
    for my $proc ( @procs ) {
        next if !$self->_proc_owned_by_current_user($proc);
        if ( defined $proc->{args} && $proc->{args} =~ /^\Q$prefix\E/ ) {
            push @matches, $proc;
            next;
        }
        if ( defined $proc->{args} && $proc->{args} =~ /\$0\s*=\s*\\?["']\Q$prefix\E/ ) {
            push @matches, $proc;
            next;
        }
        # The title can differ from the scanned arguments (the qemu case
        # in the header comment), so fall back to a title read. Hand this
        # scan's rows in: on Windows the title is read out of those very
        # rows, and a fresh table scan per process would cost one full
        # PowerShell enumeration each.
        my $title = $self->_read_process_title( $proc->{pid}, \@procs );
        next if !defined $title;
        next if $title !~ /^\Q$prefix\E/ && $title !~ /\$0\s*=\s*\\?["']\Q$prefix\E/;
        push @matches, {
            %{$proc},
            args => $title,
        };
    }
    return @matches;
}

# _find_web_processes($rows)
# Returns managed or older-compatible dashboard web processes.
# Input: optional process-table rows (array reference as returned by
# _ps_processes) to search instead of scanning the table again; callers
# that already hold a scan pass its rows in.
# Output: list of process hash references.
sub _find_web_processes {
    my ( $self, $rows ) = @_;
    my @seen;
    my %seen_pid;
    for my $proc ( ref($rows) eq 'ARRAY' ? @{$rows} : $self->_ps_processes ) {
        next if $proc->{pid} == $$;
        next if $seen_pid{ $proc->{pid} }++;
        next if !$self->_proc_owned_by_current_user($proc);
        next if !$self->_looks_like_web_process($proc);
        my $adopted = $self->_adopted_process_title( $proc->{args} );
        if ( defined $adopted && $adopted =~ /^d2 web:\s+\S+:\d+$/ ) {
            $proc = { %{$proc}, args => $adopted };
        }
        push @seen, $proc;
    }
    return @seen;
}

# _listener_pids_from_state($state)
# Resolves live listener process ids from persisted web state when the saved
# wrapper pid is no longer the real listener process.
# Input: persisted web state hash reference.
# Output: list of live listener process ids bound to the saved port.
sub _listener_pids_from_state {
    my ( $self, $state ) = @_;
    return () if ref($state) ne 'HASH';
    my $port = $state->{port};
    return () if !defined $port || $port eq '';
    return grep { $self->_same_pid_namespace($_) } $self->_listener_pids_for_port($port);
}

# _proc_owned_by_current_user($proc)
# Checks whether one scanned process belongs to the current runtime user.
# Input: process hash reference with optional uid metadata.
# Output: boolean true when the process belongs to the current uid.
sub _proc_owned_by_current_user {
    my ( $self, $proc ) = @_;
    return 0 if !$proc || !$proc->{pid};
    return 0 if !$self->_same_pid_namespace( $proc->{pid} );
    return 1 if !defined $proc->{uid} || $proc->{uid} eq '';
    return ( $proc->{uid} + 0 ) == ( $< + 0 ) ? 1 : 0;
}

# _titled_web_candidate_for_port($proc, $port)
# Issue 479 F7: candidacy only, no identity - a titled web
# naming this port at a host that can be this runtime's.
# The stop judges proof separately, so an unproven
# candidate on this port can be named as its survivor
# instead of dropped silently, while a titled neighbour
# on another port or a foreign host is not this stop's.
# Input: process hash reference and port number.
# Output: boolean.
sub _titled_web_candidate_for_port {
    my ( $self, $proc, $port ) = @_;
    return 0 if !$proc || !defined $proc->{args} || !defined $port;
    return 0 if $proc->{args} !~ /^d2 web:\s+(\S+):(\d+)$/;
    my ( $host, $titled ) = ( $1, $2 );
    return 0 if $titled != $port;
    return $self->_serve_host_contends($host) ? 1 : 0;
}

# _web_process_for_port($proc, $port)
# Issue 479: decides whether one scanned web process is the
# serve for one port, the ownership test a stop's name
# sweeps apply. A titled web names its port in its title. A
# starter names it in its --port token, space or equals
# form, the last token winning as the CLI reads it (the
# issue 384 discipline). A starter with no token started on
# its own home's configured port, which this runtime can
# only claim when the port asked for is its configured one;
# a tokenless neighbour is the residual that discipline
# already carries, and no token at all never claims a
# recorded port the configuration does not name.
# Input: process hash reference and port number.
# Output: boolean true when the process is that port's serve.
sub _web_process_for_port {
    my ( $self, $proc, $port ) = @_;
    return 0 if !$proc || !defined $proc->{args};
    return 0 if !defined $port || $port !~ /^\d+$/ || $port < 1;
    my $args = $proc->{args};

    # Issue 479, Hugo L1: a readable runtime-root marker
    # judges every road - another runtime's marker is
    # never claimed whatever the port says, this
    # runtime's is claimed on its port. A titled serve's
    # $0 assignment usually overwrote the environ marker,
    # so the titled road usually falls to the host
    # comparison below; where the marker survives it wins.
    # Issue 479: candidacy first, identity always. No
    # marker and no validated record is never claimed, at
    # this address, a wildcard, or with no host; and a
    # specific host that is not this runtime's is refused
    # even proven own - the host must match.
    return 0 if !$self->_proven_own_pid( $proc->{pid}, kind => 'serve' );
    return $self->_titled_web_candidate_for_port( $proc, $port )
      if $args =~ /^d2 web:/;
    my ( undef, undef, $rest ) = _dashboard_executable_shape($args);
    my $options = _cli_serve_options( defined $rest ? $rest : $args );
    if ( defined $options->{port} ) {
        return 0 if $options->{port} != $port;
        return $self->_serve_host_contends( $options->{host} ) ? 1 : 0;
    }
    return $self->_tokenless_own_starter( $proc, $port );
}

# _runtime_marker_judgement($proc)
# Issue 479: 1 when the process carries this runtime's
# readable state-root marker, 0 when it carries another
# runtime's, undef when no marker is readable or this
# manager cannot name its own root.
# Input: process hash reference.
# Output: 1, 0 or undef.
sub _runtime_marker_judgement {
    my ( $self, $proc ) = @_;
    return undef if !$self->{paths} || !$proc || !$proc->{pid};
    my $marker = $self->_read_process_env_marker( $proc->{pid},
        'DEVELOPER_DASHBOARD_RUNTIME_ROOT' );
    return undef if !defined $marker || $marker eq '';
    return $marker eq $self->{paths}->state_root ? 1 : 0;
}

# _tokenless_own_starter($proc, $port)
# Issue 479, CodeRabbit 4968508243, Ryan's ruling: a
# starter with no port token is claimed on positive
# candidate evidence only, never the configured port
# alone. The launcher marks a serve's initial environ
# with its runtime state root; a matching marker at the
# configured port is claimed, another runtime's marker
# never, and no readable marker fails safe - no
# neighbour-kill path stands. Where environ cannot be
# read (Windows, macOS) tokenless starters are simply
# not claimed by name; recorded routes still stop. One
# judgement for the name sweeps and the late watch alike.
# Input: process hash reference and port number.
# Output: boolean true when the starter is this
# runtime's own for that port.
sub _tokenless_own_starter {
    my ( $self, $proc, $port ) = @_;
    my $configured = $self->_configured_web_port;
    return 0 if !defined $configured || $configured != $port;
    return 0 if !$self->{paths} || !$proc || !$proc->{pid};
    return $self->_proven_own_pid( $proc->{pid}, kind => 'serve' );
}

# _find_legacy_web_processes($rows, $port)
# Returns older-style d2 serve processes for one port
# (issue 479: a stop sweeps its own serve only, so the
# port is required and no port finds nothing).
# Input: optional process-table rows (array reference as returned by
# _ps_processes) to search instead of scanning the table again; callers
# that already hold a scan pass its rows in. Port number.
# Output: list of process hash references.
sub _find_legacy_web_processes {
    my ( $self, $rows, $port ) = @_;
    return () if !defined $port;
    return grep { $_->{args} !~ /^d2 web:/ && $self->_web_process_for_port( $_, $port ) }
      $self->_find_web_processes($rows);
}

# _looks_like_web_process($proc)
# Determines whether a process record matches known web worker forms.
# Input: process hash reference with args.
# Output: boolean match flag.
sub _looks_like_web_process {
    my ( $self, $proc ) = @_;
    return 0 if !$proc || !$proc->{pid} || !$proc->{args};
    return 1 if $proc->{args} =~ /^d2 web:\s+\S+:\d+$/;
    return 1 if $proc->{args} =~ /\$0\s*=\s*\\?["']d2 web:\s+\S+:\d+\\?["']/;
    # Issue 479: the same spaced-path judgement as the
    # starter patterns. An absolute staged path may carry
    # spaces inside its components (a home path with a
    # space), a space only inside a component and never
    # before a slash, so dashboard words carried as another
    # program's arguments still cannot be read as the
    # executable being run. The dd/serve script form, which
    # carries the command in the executable's own name,
    # stands here too, so a sweep sees what the late watch
    # sees. Port and marker judging stay with the callers.
    my ( $executable, $command, $rest, $bare ) =
      _dashboard_executable_shape( $proc->{args} );
    return 0 if !defined $executable;
    return 0 if $executable eq 'd2' && $command ne 'serve';
    return 0 if $executable eq 'developer-dashboard' && !$bare;
    return 0 if $rest =~ /\A(?:logs|workers)(?:\s|\z)/;
    return 1;
}

# _ps_processes()
# Reads the process table into normalized process records.
# Input: none.
# Output: list of process hash references.
sub _ps_processes {
    my ($self) = @_;

    # DD-597: system() below mutates the caller's global $? as a side effect;
    # without this guard that stays set in the caller's process after this
    # sub returns - a query function must not decide its caller's exit
    # status.
    local $?;
    if (is_windows()) {
        # The emitter uses [char]9, not a double-quoted format string:
        # double quotes do not survive the argv-to-CommandLine round
        # trip to powershell -Command (they arrive stripped, and the
        # -f format then fails to parse), while single quotes leave a
        # literal backtick-t in the output instead of a tab. Command
        # lines are flattened to one line first: a child spawned with a
        # multi-line -e script would otherwise split across output
        # lines and lose everything after the first newline, including
        # any $0 assignment it carries.
        my $powershell = _powershell_command;
        return () if !length $powershell;
        my ( $stdout, undef, $exit_code ) = capture {
            _bounded_system(
                $powershell,
                '-NoLogo',
                '-NoProfile',
                '-Command',
                q{$ErrorActionPreference = 'Stop'; Get-CimInstance Win32_Process | ForEach-Object { $cmd = $_.CommandLine; if ($null -eq $cmd) { $cmd = '' }; $cmd = $cmd -replace '\s+', ' '; [Console]::Out.WriteLine($_.ProcessId.ToString() + [char]9 + $cmd) }},
            );
            return $? >> 8;
        };
        _refuse_unknown_stop_scan( $exit_code, 'PowerShell process table' );
        return if $exit_code != 0;
        return () if !defined $stdout;
        my @procs;
        for my $line ( split /\n/, $stdout ) {
            next if $line !~ /^\s*(\d+)\t(.*)$/;
            push @procs, {
                pid  => $1 + 0,
                args => $2,
            };
        }
        return @procs;
    }
    my ( $stdout, undef, $exit_code ) = capture {
        _bounded_system 'ps', '-eo', 'pid=,uid=,args=';
        return $? >> 8;
    };
    _refuse_unknown_stop_scan( $exit_code, 'ps process table' );
    return if $exit_code != 0;
    my @procs;
    for my $line ( split /\n/, $stdout ) {
        next if $line !~ /^\s*(\d+)\s+(\d+)\s+(.*)$/;
        push @procs, {
            pid  => $1 + 0,
            uid  => $2 + 0,
            args => $3,
        };
    }
    return @procs;
}

# _managed_listener_pids_for_port($port)
# Returns managed web-service listener pids bound to one TCP port.
# Input: TCP port integer.
# Output: list of managed process ids.
sub _managed_listener_pids_for_port {
    my ( $self, $port ) = @_;
    return grep { $self->_is_managed_web($_) } $self->_listener_pids_for_port($port);
}

# _listener_pids_for_port($port, $fallback_when_accepting, $host)
# Returns TCP listener process ids bound to one port.
# Input: TCP port integer and optional flag: when true, the Windows
# PowerShell fallback runs only while the port accepts connections (a
# readiness wait passes this, so the fallback is not paid on every
# pre-bind poll for a listener that cannot exist yet).
# Output: list of process ids.
sub _listener_pids_for_port {
    my ( $self, $port, $fallback_when_accepting, $host ) = @_;

    # DD-597: system() below mutates the caller's global $? as a side effect;
    # without this guard that stays set in the caller's process after this
    # sub returns - a query function must not decide its caller's exit
    # status.
    local $?;
    return () if !$port;
    if (is_windows()) {
        # Netstat is ~100x faster than the PowerShell Get-NetTCPConnection
        # lookup on Windows (~0.03s vs ~4s per call, Jenkins build #98),
        # and every readiness wait polls this on each iteration
        # (_start_web_windows_background, _web_runtime_ready,
        # _wait_for_port_release). At PowerShell prices a stop whose
        # port-release wait runs its full 50-poll budget burns ~200s and
        # trips the 3-minute fail-safe (build #98 stop-cleanup). Try the
        # fast netstat path first; fall back to PowerShell only when
        # netstat finds no listener.
        my @netstat_pids = $self->_listener_pids_for_port_via_netstat($port);
        return @netstat_pids if @netstat_pids;
        # A readiness wait asks for the fallback only once the port
        # accepts: before the child has bound there is no listener for
        # the fallback to find, and each pre-bind poll paid ~5-9s for it
        # (solo #351: Windows restarts took 112-151s). The fallback still
        # runs when the port accepts, so a live listener netstat cannot
        # see (build #98) is still found. The shutdown and port-release
        # waits pass the flag too (R290): while the port is free there is
        # no live listener for the fallback to find, so returning () is
        # correct and saves the ~5s per poll that stalled proof 263.
        if ( $fallback_when_accepting && !$self->_port_accepting_connections( $port, $host ) ) {
            return ();
        }
        my $rows = $self->_powershell_listener_table( $port, 1 );
        my %seen;
        return grep { !$seen{$_}++ } map { $_->{pid} } @{$rows};
    }
    if ( !command_in_path('ss') ) {
        delete $self->{_listener_lsof_answered};
        my @pids = $self->_listener_pids_for_port_via_lsof($port);
        return @pids if @pids;
        return $self->_listener_pids_for_port_via_proc( $port,
            defined $self->{_listener_lsof_answered}
              && !$self->{_listener_lsof_answered} ? 1 : 2 );
    }
    my ( $stdout, $stderr, $exit_code ) = capture {
        _bounded_system 'ss', '-ltnp', "( sport = :$port )";
        return $? >> 8;
    };
    _refuse_unknown_stop_scan( $exit_code, 'ss listener', $stderr, 1 );
    my @pids;
    my $has_stdout = defined $stdout && $stdout ne '';
    if ( $exit_code == 0 && $has_stdout ) {

        # Issue 618: a LISTEN row with no pid= is a listener
        # the scan itself proved standing, its owner unknown
        # (another user's socket, ss without the rights to
        # name it). Inside a stop that refuses, as the proc
        # inode does; the fallback roads giving nobody never
        # launder it, and a query keeps degrading.
        if ( defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE ) {

            # Issue 618: re-read before refusing, as the proc
            # inode does. A pidless listener closing under
            # its own judgement is the ordinary stop race,
            # and dying on the first read makes an ordinary
            # stop fatal for a listener already gone. One
            # standing on every read refuses exactly as
            # before; a fresh read naming pids, or nobody,
            # is the judgement that stands.
            for ( 1 .. 3 ) {
                last
                  if !grep { /\bLISTEN\b/ && !/pid=\d+/ }
                  split /\n/, $stdout;
                die "d2 stop: ss listener scan for port $port found a "
                  . "listener standing with its owner unknown, refusing "
                  . "to report the stop clean\n"
                  if $_ == 3;
                _charged_sleep 0.1;
                my ( $fresh, undef, $fresh_exit ) = capture {
                    _bounded_system 'ss', '-ltnp', "( sport = :$port )";
                    return $? >> 8;
                };
                _refuse_unknown_stop_scan( $fresh_exit, 'ss listener' );
                $stdout = defined $fresh ? $fresh : '';
            }
        }
        my %seen;
        @pids = grep { !$seen{$_}++ } _ss_listener_pids($stdout);
        @pids = $self->_listener_pids_with_proc_holders( \@pids, $port ) if @pids;
    }
    else {
        my $ss_missing = 0;
        if ( $exit_code == 127 || $exit_code == 255 ) {
            $ss_missing = 1;
        }
        elsif ( defined $stderr && $stderr =~ /(?:not found|No such file or directory|Can't exec)/i ) {
            $ss_missing = 1;
        }
        if ($ss_missing) {
            delete $self->{_listener_lsof_answered};
            @pids = $self->_listener_pids_for_port_via_lsof($port);
            @pids = $self->_listener_pids_for_port_via_proc( $port,
                defined $self->{_listener_lsof_answered}
                  && !$self->{_listener_lsof_answered} ? 1 : 2 )
              if !@pids;
        }
    }
    return @pids;
}

# _listener_pids_with_proc_holders($pids, $port)
# Unions a listener pid list from ss with the full holder set the
# /proc enumeration finds for the same port. ss names only the
# holders it happens to associate with a shared listen socket: for a
# pre-forking server it can name a worker and miss the master that
# holds the same socket, and a stop that signals only the named
# subset never reaches the master's own shutdown, so the trees the
# serve spawned stand (issue 343). The /proc enumeration names every
# holder, so the union is the set a signal can actually reach the
# serve through. The union applies to the ss path only: hosts without
# ss take the lsof path, whose answer is final there (and which are
# the hosts without a /proc to union with). Called only when ss
# already found a listener, so the readiness and port-release polls
# for an unbound port pay no extra scan.
# Input: array reference of pid integers and a port integer.
# Output: deduplicated list of pid integers, the first source's order first.
sub _listener_pids_with_proc_holders {
    my ( $self, $pids, $port ) = @_;
    my %seen = map { $_ => 1 } @$pids;
    my @union = @$pids;
    for my $pid ( $self->_listener_pids_for_port_via_proc($port) ) {
        push @union, $pid if !$seen{$pid}++;
    }
    return @union;
}

# _configured_web_port()
# Issue 384: the port the web service is configured to
# listen on, from the manager's own configuration - the
# same settings the serve command takes its port from.
# A manager whose configuration cannot be read answers
# undef, and the caller keeps the recorded routes only.
# Input: none.
# Output: port number or undef.
sub _configured_web_port {
    my ($self) = @_;
    my $config = $self->{config};
    return undef if !$config;
    my $settings = eval { $config->web_settings };
    return undef if !$settings || ref($settings) ne 'HASH';
    my $port = $settings->{port};
    return undef if !defined $port || $port !~ /^\d+$/ || $port < 1;
    return $port + 0;
}

# _configured_web_host()
# The host the web settings name - the address the
# realtime companion binds, read the same way as the
# configured web port.
# Input: none.
# Output: host string, or undef when none is configured.
sub _configured_web_host {
    my ($self) = @_;
    my $config = $self->{config};
    return undef if !$config;
    my $settings = eval { $config->web_settings };
    return undef if !$settings || ref($settings) ne 'HASH';
    my $host = $settings->{host};
    return undef if !defined $host || $host eq '';
    return $host;
}

# _configured_websocket_port()
# Issue 384: the realtime port the web service's companion
# is configured to listen on, from the same web settings
# the companion itself binds by. A manager whose
# configuration cannot be read answers undef, and the
# caller keeps the web-port checks only.
# Input: none.
# Output: port number or undef.
sub _configured_websocket_port {
    my ($self) = @_;
    my $config = $self->{config};
    return undef if !$config;
    my $settings = eval { $config->web_settings };
    return undef if !$settings || ref($settings) ne 'HASH';
    my $port = $settings->{websocket_port};
    return undef if !defined $port || $port !~ /^\d+$/ || $port < 1;
    return $port + 0;
}

# _proven_serve_listeners($port, \@candidate_pids)
# Issue 384, CodeRabbit finding 4909684017, and the third
# round's ruling on finding 4911214245: the subset of a
# port's listeners that carry positive evidence of belonging
# to this dashboard's serve, as opposed to a foreign service
# that happens to listen on the configured number. Shared
# ports establish candidacy only, never identity: the
# structural proofs an earlier build admitted - a family
# that also holds the realtime port, two co-holders proving
# each other - are not dashboard evidence, since a foreign
# prefork service holding both configured numbers satisfies
# them with no dashboard identity anywhere. The proofs now,
# any one of which admits a listener: the exec-time service
# marker the background form is spawned with (read from the
# process's own environment, so a process that set it on
# itself after exec does not present it); the web title read
# from the process itself (finding 4911214193: the process
# rows carry no args field, so the title arm must read the
# process, as _is_managed_web does); the product's own
# record - the web state this dashboard wrote for its serve
# names its master, and a candidate that is that master on
# the port the state names is proven by the record; descent
# from a start of this serve still in flight, whose command
# shape the starter scan proves; a family carrying a
# dashboard title among its descendants - a foreground
# master's collectors and ajax workers keep the dashboard's
# titles though the server has renamed the master itself;
# and descent from any listener one of these proofs admits.
# A listener with none of these is left standing and
# unsignalled: a port number in the configuration is not
# ownership evidence, and the recorded-pid trust check in
# stop_web (R441/R445) already rules that this stop signals
# no unproven process.
# Input: port number and array reference of candidate pids.
# Output: list of the proven candidate pids.
sub _proven_serve_listeners {
    my ( $self, $port, $candidates ) = @_;
    my @cands = grep { $_ && $_ =~ /^\d+$/ } @{ $candidates || [] };
    return () if !@cands;
    # Issue 479: the service marker, a web title, a record
    # with no token and a titled family are candidacy, not
    # identity. Only own marker, a validated record, or
    # live descent from either proves a listener.
    my $proven = $self->_proven_own_pids( @cands, { kind => 'serve' } );
    return grep { $proven->{$_} } @cands;
}

# _listener_master_pid(@listener_pids)
# Issue 384: finds the master among a port's listeners, strictly:
# the listener the other listeners were forked from, with no
# fallback to an arbitrary listener when no such listener stands.
# A stopped serve's orphaned workers are exactly the set with no
# master in it - their parent is gone, so every parent read points
# outside the set - and a staging judgement that accepts one of
# them as the serve reports staged on a previous serve's answers.
# The second return value separates "no master" from "no
# evidence": when no listener's parent could be read at all (a
# stubbed enumeration, a host without procfs), the caller keeps
# its established fallback rather than judging on an empty read.
# Input: list of listener pid integers.
# Output: (master pid or undef, evidence flag) - the flag is true
# when at least one listener's parent was read.
sub _listener_master_pid {
    my ( $self, @listener_pids ) = @_;
    my @pids = grep { $_ && $_ =~ /^\d+$/ } @listener_pids;
    return ( undef, 0 ) if !@pids;
    my %is_listener = map { $_ => 1 } @pids;
    my %children;
    my $evidence = 0;
    for my $pid (@pids) {
        my $parent = $self->_pid_parent($pid);
        next if !defined $parent;
        $evidence = 1;
        $children{$parent}++ if $is_listener{$parent};
    }
    return ( undef, 0 ) if !$evidence;
    my $best;
    for my $pid (@pids) {
        next if !$children{$pid};
        $best = $pid if !defined $best || $children{$pid} > $children{$best};
    }
    return ( $best, 1 );
}

# _foreign_listener_pids($spawned_pid, @listener_pids)
# Issue 384: the listeners among a port's listeners that
# positively belong to some other serve: a listener pid that
# stands in the process table and is neither the pid this start
# spawned nor one of its descendants. A start whose port those
# processes hold can never take the port, however well they
# answer for it. The judgement rests on positive evidence only:
# a listener the table does not show (a stubbed enumeration, a
# process already gone) is not judged foreign, and a failed
# table read judges nothing - both keep the caller's
# established behaviour. The table read is the procfs read,
# with the platform's process listing as its fallback on a
# host without procfs (finding 4911214128).
# Input: spawned pid integer and a list of listener pid integers.
# Output: list of foreign listener pid integers.
sub _foreign_listener_pids {
    my ( $self, $spawned_pid, @listener_pids ) = @_;
    return () if !defined $spawned_pid || $spawned_pid !~ /^\d+$/;
    my $rows = $self->_proc_tree_rows;
    if ( !$rows ) {
        # Issue 384, third CodeRabbit round, finding
        # 4911214128: without procfs rows the read above
        # judges nothing, so a foreign listener on a host
        # without procfs was invisible to the check it
        # feeds. The platform's own process listing carries
        # the parentage the descent walk needs; fall back to
        # it, with the same positive-evidence discipline.
        return () if is_windows();
        local $?;
        my ( $stdout, undef, $exit_code ) = capture {
            _bounded_system 'ps', '-eo', 'pid=,ppid=';
            return $? >> 8;
        };
        return () if $exit_code != 0 || !defined $stdout;
        my @ps_rows;
        for my $line ( split /\n/, $stdout ) {
            next if $line !~ /^\s*(\d+)\s+(\d+)\s*$/;
            push @ps_rows, { pid => $1 + 0, ppid => $2 + 0 };
        }
        return () if !@ps_rows;
        $rows = \@ps_rows;
    }
    my %in_table = map { $_->{pid} => 1 } @{$rows};
    my %children_of;
    for my $row ( @{$rows} ) {
        push @{ $children_of{ $row->{ppid} } }, $row->{pid};
    }
    my %family = ( $spawned_pid => 1 );
    my @queue = ($spawned_pid);
    while (@queue) {
        my $p = shift @queue;
        for my $kid ( @{ $children_of{$p} || [] } ) {
            next if $family{$kid}++;
            push @queue, $kid;
        }
    }
    return grep { $in_table{$_} && !$family{$_} }
      grep { $_ && $_ =~ /^\d+$/ } @listener_pids;
}

# _preferred_listener_pid($spawned_pid, @listener_pids)
# Chooses the listener pid a web state records for a serve: the pid a
# later stop's first signal must reach, which is the serve's master.
# The spawned pid wins when it is itself a listener - it is the master
# the start spawned in-process, and also our direct child, so it is
# the pid stop_web can terminate and reap. Otherwise the master is
# the listener the other listeners were forked from: a pre-forking
# server's workers all hold the listen socket, and a state that
# records a worker leaves the master to survive the stop and respawn
# a replacement whenever discovery misses it (issue 343). With no
# parent among the set - a single-process server - the first
# listener stands. A false entry in the list is no listener at all:
# with no true listener named, the spawned pid stands, the start's
# established fallback for a discovery that reported a false pid.
# Input: optional spawned pid integer and a list of listener pid integers.
# Output: the chosen pid integer, or undef for an empty list.
sub _preferred_listener_pid {
    my ( $self, $spawned_pid, @listener_pids ) = @_;
    return undef if !@listener_pids;
    my @pids = grep { $_ && $_ =~ /^\d+$/ } @listener_pids;
    if ( !@pids ) {
        return $spawned_pid + 0 if defined $spawned_pid && $spawned_pid =~ /^\d+$/;
        return $listener_pids[0];
    }
    if ( defined $spawned_pid && $spawned_pid =~ /^\d+$/ ) {
        return $spawned_pid + 0 if grep { $_ == $spawned_pid } @pids;
    }
    my %is_listener = map { $_ => 1 } @pids;
    my %children;
    for my $pid (@pids) {
        my $parent = $self->_pid_parent($pid);
        $children{$parent}++ if defined $parent && $is_listener{$parent};
    }
    my $best;
    for my $pid (@pids) {
        next if !$children{$pid};
        $best = $pid if !defined $best || $children{$pid} > $children{$best};
    }
    return $best if defined $best;
    return $pids[0];
}

# _pid_parent($pid)
# Reads a process's parent pid from procfs. The command name in the
# stat line can contain spaces and parentheses, so the fields are
# taken after the final closing parenthesis, where the parent pid is
# the second field.
# Input: pid integer.
# Output: parent pid integer, or undef when it cannot be read (a host
# without procfs, or the process already gone); the caller falls back.
sub _pid_parent {
    my ( $self, $pid ) = @_;
    return undef if !$pid || $pid !~ /^\d+$/;
    open my $fh, '<', "/proc/$pid/stat" or return undef;
    my $stat = do { local $/; <$fh> };
    close $fh;
    return undef if !$stat;
    my $close = rindex( $stat, ')' );
    return undef if $close < 0;
    my @fields = split ' ', substr( $stat, $close + 2 );
    return undef if @fields < 2 || $fields[1] !~ /^\d+$/;
    return $fields[1] + 0;
}


# _powershell_listener_table($port, $fresh)
# Issue 620 seat 6: Get-NetTCPConnection carries the local
# address beside the owning pid, and expanding the pid alone
# discarded it. One table read serves discovery and the
# address judgement that follows it in the same poll: the
# fresh read discovery makes is held briefly, so readiness
# never pays the PowerShell price twice per poll. A single
# listener answers ConvertTo-Json as a bare object, never
# an array unasked, and both shapes are read. Plain pid
# lines (an older table shape) still name the listener,
# with no address carried.
# Input: TCP port and a fresh-read flag.
# Output: array reference of { pid, addr } rows.
sub _powershell_listener_table {
    my ( $self, $port, $fresh ) = @_;
    local $?;
    return [] if !$port;
    my $held = $self->{_powershell_listener_table};
    return $held->{rows}
      if !$fresh && $held && $held->{port} == $port
      && time() - $held->{at} < 5;
    my $powershell = _powershell_command;
    return [] if !length $powershell;
    my ( $stdout, $stderr, $exit_code ) = capture {
        _bounded_system(
            $powershell,
            '-NoLogo',
            '-NoProfile',
            '-Command',
            qq{\$ErrorActionPreference = 'Stop'; Get-NetTCPConnection -LocalPort $port -State Listen | Select-Object LocalAddress,LocalPort,State,OwningProcess | ConvertTo-Json -Compress},
        );
        return $? >> 8;
    };
    if ( $exit_code == 1
        && defined $stderr
        && $stderr =~ /Get-NetTCPConnection\s*:\s*No MSFT_NetTCPConnection objects found with property\s+['"]?LocalPort['"]?/i )
    {
        $exit_code = 0;
    }
    _refuse_unknown_stop_scan( $exit_code, 'PowerShell listener', $stderr );
    my @rows;
    if ( $exit_code == 0 && defined $stdout && $stdout =~ /\S/ ) {
        my $decoded = eval { json_decode($stdout) };
        if ( ref $decoded eq 'HASH' || ref $decoded eq 'ARRAY' ) {
            for my $row ( ref $decoded eq 'ARRAY' ? @{$decoded} : ($decoded) ) {
                next if ref $row ne 'HASH';
                my $pid = $row->{OwningProcess};
                next if !defined $pid || $pid !~ /^\d+$/;
                push @rows,
                  { pid => $pid + 0, addr => $row->{LocalAddress} };
            }
        }
        else {
            @rows = map { /^\s*(\d+)\s*$/ ? ( { pid => $1 + 0 } ) : () }
              split /\n/, $stdout;
        }
    }
    $self->{_powershell_listener_table} =
      { port => $port + 0, at => time(), rows => \@rows };
    return \@rows;
}

# _ss_listener_pids($text)
# The structural pids of ss users tuples, never every
# pid= in the line (issue 620 seat 8): the quoted comm is
# a name a stranger chooses, so a comm spelled pid=own
# attributed the stranger listener, and its address, to
# the own pid in discovery and in the address read alike.
# Real ss does not escape a quote in comm either, so a
# comm closing the quote and spelling pid=own (or even a
# short pid with fd= and a bracket, inside the 15 byte
# Linux comm bound) must not be read as the tuple. Each
# line is therefore parsed whole from the tuple end: the
# pid standing with fd= at the end of a tuple, tuples
# standing in sequence and nothing left over. An ordinary
# line parses with no quote inside any comm; a line a
# quote has spoiled parses only where every comm stands
# inside the real 15 byte bound, and only where exactly
# one reading of the line stands - an ambiguous line
# names nobody rather than a pid a stranger chose.
# Input: ss output or one line. Output: pid list.
sub _ss_listener_pids {
    my ($text) = @_;
    return () if !defined $text;
    my @pids;
    for my $line ( split /\n/, $text ) {
        $line =~ s/\r\z//;
        next if $line !~ /users:\((.*)\)[ \t]*\z/;
        my $tuples = $1;
        for my $quoted ( 0, 1 ) {
            my $parse;
            $parse = sub {
                my ($rest) = @_;
                return ( [] ) if $rest eq '';
                return ()
                  if $rest !~ /",pid=(\d+),fd=\d+\)\z/;
                my $pid = $1;
                my ( @lists, %seen );
                while ( $rest =~ /\(\"/g ) {
                    my $at = $-[0];
                    next
                      if $at
                      && substr( $rest, $at - 1, 1 ) ne ',';
                    my $before =
                      $at ? substr( $rest, 0, $at - 1 ) : '';
                    next if $before ne '' && $before !~ /\)\z/;
                    next
                      if substr( $rest, $at )
                      !~ /\A\("(.*)",pid=\d+,fd=\d+\)\z/s;
                    my $comm = $1;
                    next if $quoted ? length($comm) > 15
                      : $comm =~ /"/;
                    for my $head ( $parse->($before) ) {
                        my @list = ( @{$head}, $pid );
                        push @lists, \@list
                          if !$seen{ join ',', @list }++;
                    }
                }
                return @lists;
            };
            my @parses = $parse->($tuples);
            next if !@parses;
            push @pids, @{ $parses[0] } if @parses == 1;
            last;
        }
    }
    return @pids;
}

# _resolver_ipv4($host)
# The IPv4 address the real resolver gives a name - the
# same Socket::inet_aton road the INET probe connects by,
# localhost included (issue 620 seat 8): hard-coding
# localhost to 127.0.0.1 while the probe resolves it
# reopens the two-facts gap wherever a hosts file points
# the name elsewhere.
# Input: host name. Output: dotted IPv4 or undef.
sub _resolver_ipv4 {
    my ($host) = @_;
    my $packed = eval { require Socket; Socket::inet_aton($host) };
    return $packed ? Socket::inet_ntoa($packed) : undef;
}

# _unnamed_listeners(\%addrs, @pids)
# The candidate pids a table read has named no address
# for yet, so tables merge until every candidate is named
# or the tables are exhausted (issue 620 seat 8).
# Input: address hash reference, candidate pids.
# Output: the still unnamed pids.
sub _unnamed_listeners {
    my ( $addrs, @pids ) = @_;
    return grep { !$addrs->{$_} || !@{ $addrs->{$_} } } @pids;
}

# _parsed_ip($addr)
# One IP address in any spelling the tables or the
# configuration carry - dotted IPv4 with leading zeros,
# IPv6 compressed, expanded or bracketed - as its family
# and one normalised form, so spellings judge as the
# address, never the string (issue 620 seat 6).
# Input: address string or undef.
# Output: (family, normalised) or an empty list.
sub _parsed_ip {
    my ($addr) = @_;
    return if !defined $addr;
    $addr =~ s/^\s+|\s+$//g;
    $addr = $1 if $addr =~ /^\[(.+)\]$/;
    # A device or zone suffix (ss 127.0.0.2%lo, a link-local
    # zone) is not part of the address compared here, in
    # either family: discarding the whole IPv4 address for
    # its suffix read the pid unread and kept port-only
    # (issue 620 seat 8). The zone itself stays the named
    # residual - fe80::1 on one interface can still prove
    # another until a leg can stage it honestly.
    $addr =~ s/%.*$//;
    if ( $addr =~ /\A(\d+)\.(\d+)\.(\d+)\.(\d+)\z/ ) {
        my @octets = map { $_ + 0 } ( $1, $2, $3, $4 );
        return if grep { $_ > 255 } @octets;
        return ( 4, join '.', @octets );
    }
    return if $addr !~ /:/;
    if ( $addr =~ /^(.*:)(\d+\.\d+\.\d+\.\d+)$/ ) {
        my ( $head, $tail ) = ( $1, $2 );
        my ( undef, $v4 ) = _parsed_ip($tail);
        return if !defined $v4;
        my @o = split /\./, $v4;
        $addr = $head
          . sprintf( '%02x%02x:%02x%02x', @o );
    }
    return if $addr !~ /\A[0-9a-fA-F:]+\z/ || $addr =~ /:::/;
    my @groups;
    if ( $addr =~ /::/ ) {
        my ( $left, $right ) = split /::/, $addr, 2;
        return if defined $right && $right =~ /::/;
        my @l = length $left  ? split /:/, $left  : ();
        my @r = length $right ? split /:/, $right : ();
        return if @l + @r > 7;
        @groups = ( @l, (0) x ( 8 - @l - @r ), @r );
    }
    else {
        @groups = split /:/, $addr;
        return if @groups != 8;
    }
    return if grep { $_ !~ /\A[0-9a-fA-F]{1,4}\z/ } @groups;
    return ( 6, join ':', map { sprintf '%04x', hex $_ } @groups );
}

# _add_listener_addr(\%addrs, $pid, $addr)
# Holds one table address for one pid, normalised, every
# listener of a pid kept whole - no first or last row wins.
# Issue 579: an address the table carries that this code
# cannot parse is kept as it stands, never dropped. Dropping
# it read the pid as genuinely addressless and kept the
# narrow port-only judgement by accident; kept, the
# judgements below fail closed on it. No address at all
# (undef or empty) adds nothing, as before.
# Input: hash reference, pid and address string.
# Output: none.
sub _add_listener_addr {
    my ( $addrs, $pid, $addr ) = @_;
    return if !defined $pid || $pid !~ /^\d+$/;
    return if !defined $addr || $addr !~ /\S/;
    my ( $family, $normal ) = _parsed_ip($addr);
    if ( !defined $family ) {
        $normal = $addr;
        $normal =~ s/^\s+|\s+$//g;
    }
    push @{ $addrs->{ $pid + 0 } }, $normal
      if !grep { $_ eq $normal } @{ $addrs->{ $pid + 0 } || [] };
    return;
}

# _unparseable_bound_addrs(\@addrs)
# Issue 579: whether any bound address a table carried is
# one this code cannot parse. Such data is never a
# neighbour, never port-only and never a mint: the caller
# fails closed on the whole pid, valid rows beside it
# included, since the table cannot be trusted to have
# named every bind.
# Input: array reference of address strings. Output: boolean.
sub _unparseable_bound_addrs {
    my ($bound) = @_;
    for my $addr ( @{ $bound || [] } ) {
        my ($family) = _parsed_ip($addr);
        return 1 if !defined $family;
    }
    return 0;
}

# _listener_pids_for_port_via_lsof($port)
# Resolves TCP listener process ids from lsof output on hosts that do not ship
# the Linux ss utility, such as macOS.
# Input: TCP port integer.
# Output: list of process ids.
sub _listener_pids_for_port_via_lsof {
    my ( $self, $port ) = @_;

    # DD-597: system() below mutates the caller's global $? as a side effect;
    # without this guard that stays set in the caller's process after this
    # sub returns - a query function must not decide its caller's exit
    # status.
    local $?;
    return () if !$port;
    my ( $stdout, $stderr, $exit_code ) = capture {
        _bounded_system 'lsof', '-nP', "-iTCP:$port", '-sTCP:LISTEN', '-Fp';
        return $? >> 8;
    };
    _refuse_unknown_stop_scan( $exit_code, 'lsof listener', $stderr, 1, undef, 1 );

    # Issue 618: whether this road answered at all. Exit 0,
    # and exit 1 silent (no match, or a holder printed all
    # the same), are answers; the 127 Can't exec absence is
    # not, and only then must the proc road behind it answer
    # or refuse. A holder lsof itself printed on exit 1 is
    # read, never discarded into nobody.
    my $silent = !( defined $stderr && $stderr =~ /\S/ );
    $self->{_listener_lsof_answered} =
      ( $exit_code == 0 || ( $exit_code == 1 && $silent ) ) ? 1 : 0;
    return ()
      if !( $exit_code == 0 || ( $exit_code == 1 && $silent ) )
      || !defined $stdout || $stdout eq '';
    my %seen;
    my @pids;
    for my $line ( split /\n/, $stdout ) {
        next if $line !~ /^p(\d+)$/;
        my $pid = $1 + 0;
        next if $seen{$pid}++;
        push @pids, $pid;
    }
    return @pids;
}

# _listener_pids_for_port_via_netstat($port)
# Resolves TCP listener process ids from Windows netstat output.
# Input: TCP port integer.
# Output: list of process ids.
sub _listener_pids_for_port_via_netstat {
    my ( $self, $port ) = @_;

    # DD-597: system() below mutates the caller's global $? as a side effect;
    # without this guard that stays set in the caller's process after this
    # sub returns - a query function must not decide its caller's exit
    # status.
    local $?;
    return () if !$port;
    # Issue 618: the resolved spelling, never the bare
    # name CreateProcess answers from System32. Empty
    # resolution is the tool absent, not unknown: answer
    # nobody here so the caller's PowerShell fallback can
    # look, never a refusal over a road that could have.
    my $netstat = _netstat_command();
    return () if !length $netstat;
    my ( $stdout, $stderr, $exit_code ) = capture {
        # Issue 579: no -p. -p tcp is IPv4 only, so any
        # IPv4 listener hid an IPv6 one at the same port
        # whole; the unfiltered table carries both
        # families and the parser takes TCP LISTENING rows
        # alone.
        _bounded_system $netstat, '-ano';
        return $? >> 8;
    };
    _refuse_unknown_stop_scan( $exit_code, 'netstat listener', $stderr, 1, undef, 1 );
    return () if $exit_code != 0 || !defined $stdout || $stdout eq '';
    my %seen;
    my @pids;
    for my $line ( split /\n/, $stdout ) {
        next if $line !~ /^\s*TCP\s+\S+:$port\s+\S+\s+LISTENING\s+(\d+)\s*$/i;
        my $pid = $1 + 0;
        next if $seen{$pid}++;
        push @pids, $pid;
    }
    return @pids;
}

# _listener_pids_for_port_via_proc($port)
# Resolves TCP listener process ids from /proc when ss is unavailable.
# Input: TCP port integer.
# Output: list of process ids.
sub _listener_pids_for_port_via_proc {
    my ( $self, $port, $road_required ) = @_;

    # Issue 618: where ss and lsof are both absent this is
    # the only road left, and inside a stop no road answered
    # is unknown, never a released port. A table standing
    # empty answered and stays clean; no table at all
    # refuses, and a listening inode no fd attributes is a
    # listener proven standing with its owner unknown. The
    # union and query roads pass no requirement: ss already
    # answered there, and a query keeps degrading.
    my $in_stop =
      defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE;
    my $required = $road_required && $road_required == 1 && $in_stop;

    # Issue 618: lsof answering nobody (exit 1 silent,
    # another user's socket exactly) never launders a proc
    # table proving a listener. Mode 2 judges a table that
    # stands; no table at all stays lsof's road, clean,
    # and only the required road dies for want of one.
    my $judge = $road_required && $in_stop;
    if ($required) {
        my @tables = grep { -r $_ } $self->_listener_socket_table_paths;
        die "d2 stop: no listener scan road answered for port $port; "
          . "who stands is unknown, refusing to report the stop clean\n"
          if !@tables;
    }
    if ( !$judge ) {
        my %inode = map { $_ => 1 } $self->_listener_socket_inodes_for_port($port);
        return () if !%inode;
        return $self->_process_pids_for_socket_inodes( \%inode );
    }

    # Issue 618: the fresh table whole, never only the
    # inode first refused. A listener replaced during the
    # fd scan, attribution lost between scans, and a
    # listener closing mid-scan are all one shape: the
    # table moved, so it is judged again whole, bounded.
    # Holders come from the judging scan itself, never a
    # further scan nobody judged; a wait asking again
    # reads any loss after that moment for itself.
    for my $attempt ( 1 .. 4 ) {
        my %inode = map { $_ => 1 } $self->_listener_socket_inodes_for_port($port);
        return () if !%inode;
        my ( @pids, @unattributed, %seen );
        for my $inode ( sort { $a <=> $b } keys %inode ) {
            my @holders =
              $self->_process_pids_for_socket_inodes( { $inode => 1 } );
            if (@holders) {
                push @pids, grep { !$seen{$_}++ } @holders;
            }
            else {
                push @unattributed, $inode;
            }
        }
        return @pids if !@unattributed;
        my %still = map { $_ => 1 }
          $self->_listener_socket_inodes_for_port($port);
        return () if !%still;
        my $moved =
          ( join( ',', sort { $a <=> $b } keys %still )
              ne join( ',', sort { $a <=> $b } keys %inode ) ) ? 1 : 0;
        if ($moved) {
            next if $attempt < 4;
            die "d2 stop: listener scan for port $port never stood "
              . "still long enough to judge; who stands is unknown, "
              . "refusing to report the stop clean\n";
        }
        die "d2 stop: listener scan for port $port found a listening "
          . "socket no process attributes; a listener is standing, "
          . "its owner unknown, refusing to report the stop clean\n"
          if grep { $still{$_} } @unattributed;
    }
    return ();
}

# _listener_addrs_for_port($port)
# Returns, per listening process, the local addresses its
# listeners on the port are bound to, from the table the
# road already runs (issue 620 seat 6): procfs where it
# attributes (IPv6 hex decoded, never waved through), else
# ss or lsof with its name and type fields on POSIX, and
# netstat else the Get-NetTCPConnection table on Windows.
# Addresses stand normalised, every listener of a pid
# whole. A pid absent from the hash is the narrow case the
# table genuinely names with no address at all.
# Input: TCP port integer.
# Output: hash reference, possibly empty.
sub _listener_addrs_for_port {
    my ( $self, $port, @candidates ) = @_;
    return {} if !$port;
    my $hex_port = sprintf '%04X', $port;
    my %addr_of_inode;
    for my $file ( $self->_listener_socket_table_paths ) {
        next if !-r $file;
        open my $fh, '<', $file or next;
        while ( my $line = <$fh> ) {
            next if $line !~ /\S/;
            my @fields = split ' ', $line;
            next if @fields < 10;
            my ( $addr_hex, $local_port ) = split /:/, $fields[1], 2;
            next if !defined $local_port || uc($local_port) ne $hex_port;
            next if $fields[3] ne '0A';
            my $inode = $fields[9];
            next if !$inode;
            $addr_of_inode{ $inode + 0 } = $addr_hex;
        }
        close $fh;
    }
    my %addrs;
    for my $fd_path ( $self->_process_fd_paths ) {
        next if $fd_path !~ m{/(?:proc/)?(\d+)/fd/[^/]+$};
        my $pid    = $1 + 0;
        my $target = readlink $fd_path;
        next if !defined $target || $target !~ /^socket:\[(\d+)\]$/;
        my $addr_hex = $addr_of_inode{ $1 + 0 };
        next if !defined $addr_hex;
        my $addr;
        if ( length($addr_hex) == 8 ) {
            $addr = join '.',
              map { hex $_ } ( $addr_hex =~ /(..)(..)(..)(..)/ )[ 3, 2, 1, 0 ];
        }
        elsif ( length($addr_hex) == 32 ) {

            # Each 32-bit word stands little-endian as the
            # kernel writes it.
            my $bytes = join '',
              map { join '', reverse( $_ =~ /(..)(..)(..)(..)/ ) }
              ( $addr_hex =~ /(.{8})(.{8})(.{8})(.{8})/ );
            $addr = join ':', ( $bytes =~ /(.{4})/g );
        }
        else {
            # Issue 579: a table address in no shape this
            # read decodes is unparseable data present,
            # never genuinely no address.
            $addr = $addr_hex;
        }
        _add_listener_addr( \%addrs, $pid, $addr );
    }
    # Issue 620 seat 8: a partial first table never
    # short-circuits the next. Procfs attributing the
    # foreign pid only (hidepid, unreadable fds, another
    # uid, a parser miss) read the proven pid genuinely
    # addressless and kept port-only where ss names it
    # whole. Tables merge until every candidate the
    # caller judges is named or the tables are exhausted;
    # a read naming every candidate pays no second table,
    # so the ordinary poll costs what it cost.
    my @missing = _unnamed_listeners( \%addrs, @candidates );
    return \%addrs if @candidates && !@missing;
    return \%addrs if !@candidates && %addrs;
    my $table = $self->_listener_addrs_from_table( $port, @missing );
    for my $pid ( keys %{$table} ) {
        _add_listener_addr( \%addrs, $pid, $_ ) for @{ $table->{$pid} };
    }
    return \%addrs;
}

# _listener_addrs_from_table($port)
# Issue 620 seat 6: the address column of the enumeration
# table where procfs attributes nothing - Windows netstat,
# else the PowerShell table discovery just read; POSIX ss
# where it stands, else lsof asked for pid, type and name
# (a pid-only ask discarded the address, and lsof * takes
# its family from the type field). A row naming a pid with
# no address adds nothing, keeping that pid unread.
# Input: TCP port integer. Output: hash reference.
sub _listener_addrs_from_table {
    my ( $self, $port, @candidates ) = @_;
    local $?;
    my %addrs;
    if ( is_windows() ) {
        my ( $stdout, undef, $exit_code ) = capture {
            # Issue 579: no -p, as discovery above - the
            # address read takes both families whole, so a
            # pid holding both is judged on both rows.
            system 'netstat', '-ano';
            return $? >> 8;
        };
        if ( $exit_code == 0 && defined $stdout ) {
            for my $line ( split /\n/, $stdout ) {
                next
                  if $line !~ /^\s*TCP\s+(\S+):$port\s+\S+\s+LISTENING\s+(\d+)\s*$/i;
                _add_listener_addr( \%addrs, $2, $1 );
            }
        }
        return \%addrs
          if ( @candidates && !_unnamed_listeners( \%addrs, @candidates ) )
          || ( !@candidates && %addrs );
        _add_listener_addr( \%addrs, $_->{pid}, $_->{addr} )
          for @{ $self->_powershell_listener_table($port) };
        return \%addrs;
    }
    if ( command_in_path('ss') ) {
        my ( $stdout, undef, $exit_code ) = capture {
            system 'ss', '-ltnp', "( sport = :$port )";
            return $? >> 8;
        };
        if ( $exit_code == 0 && defined $stdout ) {
            for my $line ( split /\n/, $stdout ) {
                next if $line !~ /LISTEN/;
                my @fields = split ' ', $line;
                my ($at) = grep { $fields[$_] =~ /:$port$/ } 0 .. $#fields;
                next if !defined $at;
                my $local = $fields[$at];
                $local =~ s/:$port$//;
                if ( $local eq '*' ) {

                    # Real ss spells 0.0.0.0 whole and stands
                    # the IPv6 wildcard as * with peer *:*;
                    # the row carries the family, never a
                    # guess (issue 620 seat 8). Mapping * to
                    # 0.0.0.0 let an own :: listener prove a
                    # foreign 127.0.0.1 answer.
                    my $peer = $fields[ $at + 1 ] // '';
                    $local =
                      $peer =~ /\A\d+\.\d+\.\d+\.\d+:/ ? '0.0.0.0' : '::';
                }
                _add_listener_addr( \%addrs, $_, $local )
                  for _ss_listener_pids($line);
            }
        }
        return \%addrs
          if ( @candidates && !_unnamed_listeners( \%addrs, @candidates ) )
          || ( !@candidates && %addrs );
    }
    my ( $stdout, undef, $exit_code ) = capture {
        system 'lsof', '-nP', "-iTCP:$port", '-sTCP:LISTEN', '-Fptn';
        return $? >> 8;
    };
    return \%addrs if $exit_code != 0 || !defined $stdout;
    my ( $pid, $type );
    for my $line ( split /\n/, $stdout ) {
        if    ( $line =~ /^p(\d+)$/ ) { $pid = $1 + 0; $type = undef }
        elsif ( $line =~ /^t(\S+)$/ ) { $type = $1 }
        elsif ( $line =~ /^n(.+)$/ && defined $pid ) {
            my $name = $1;
            $name =~ s/\s+\(LISTEN\)$//;
            next if $name !~ s/:$port$//;
            $name = ( $type && $type eq 'IPv6' ) ? '::' : '0.0.0.0'
              if $name eq '*';
            _add_listener_addr( \%addrs, $pid, $name );
        }
    }
    return \%addrs;
}

# _port_listeners_contending($port, $host, @pids)
# The subset of a port's listeners whose bound addresses
# contend one host: a listener contends the host when it
# is bound to the host itself or to a wildcard address,
# which contends every address. A configured wildcard
# host is contended by every IPv4 listener, specific
# addresses included: the wildcard bind fails while any
# IPv4 listener stands on the port (finding 4918258357).
# A listener bound only to other specific addresses
# never contends a specific host - it could not have
# taken that host's bind. A listener whose address could
# not be read counts as contending, as does every
# listener when the host's own form is not one this read
# can compare: the port-only judgement is the fallback,
# never a weaker one (eighth CodeRabbit round, finding
# 4916794763). Only a dotted IPv4 host compares, with
# localhost read through the real resolver (seat 8) and
# leading zeros dropped,
# so an IPv6 host, a bare wildcard word, an empty host
# and
# any other hostname - whose resolved address this read
# never guesses, since a specific listener never equals
# a name and would have been waved through - all keep
# the port-only judgement (issue 479 hostile ten). The
# address read carries every table since issue 620 seat 6,
# but the neighbour is still spared only where its address
# is proven another specific one, never on a guess. This
# is the bind-conflict judgement; readiness takes the
# family-strict one in _listeners_on_judged_host.
# Input: port, host string or undef, listener pids.
# Output: list of contending pids.
sub _port_listeners_contending {
    my ( $self, $port, $host, @pids ) = @_;
    return @pids if !defined $host;
    if ( lc $host eq 'localhost' ) {
        my $resolved = _resolver_ipv4($host);
        return @pids if !defined $resolved;
        $host = $resolved;
    }
    return @pids if $host !~ /\A\d+\.\d+\.\d+\.\d+\z/;
    $host = join '.', map { $_ + 0 } split /\./, $host;
    my $wildcard_host = $host eq '0.0.0.0';
    my $addrs = $self->_listener_addrs_for_port( $port, @pids );
    my @contending;
    for my $pid (@pids) {
        my $bound = $addrs->{$pid};
        if ( !$bound || !@{$bound} || _unparseable_bound_addrs($bound) ) {

            # Issue 579: an unparseable address contends,
            # as an unread one does - it is never waved
            # through as a neighbour on another address.
            push @contending, $pid;
            next;
        }
        for my $addr ( @{$bound} ) {
            if (   $addr eq $host
                || $addr eq '0.0.0.0'
                || $addr eq '::'
                || $addr eq '*'
                || $addr =~ /^0+(?::0+)*$/
                || ( $wildcard_host && $addr =~ /^\d+\.\d+\.\d+\.\d+$/ ) )
            {
                push @contending, $pid;
                last;
            }
        }
    }
    return @contending;
}

# _listeners_on_judged_host($port, $host, @pids)
# Issue 620 seats 5 and 6: the listeners that could be the
# one a connect to the judged host reaches. Where the
# table carries an address, readiness matches address as
# well as port, family included: a proven listener on
# another specific address, or the other family, never
# reads ready on a stranger's answer nor reaches adoption.
# Wildcards are family-strict without dual-stack evidence
# in the table (Ryan, 19 Dec 2026): 0.0.0.0 never proves
# ::1 and :: never proves 127.0.0.1. A wildcard host is
# judged on its own family's loopback, the address the
# probe actually asks; a hostname on the address the real
# resolver gives it. Port-only stands only where the table
# genuinely carries no address for the pid, or the host
# resolves to nothing this read can compare.
# Input: port, host string, listener pids.
# Output: list of pids that could answer the judged host.
sub _listeners_on_judged_host {
    my ( $self, $port, $host, @pids ) = @_;
    my ($standing) = $self->_judged_host_listener_set( $port, $host, @pids );
    return @{$standing};
}

# _judged_host_listener_set($port, $host, @pids)
# The judgement above, with the unparseable listeners named
# beside it (issue 579). A pid whose table address cannot
# be parsed never stands on the judged host - port alone
# mints nothing from data nobody could read - and a start
# or a readiness confirmation must refuse whole while one
# stands on the port, valid own listener beside it
# included, so the set names them rather than dropping
# them in silence. One address read serves both answers.
# A host that resolves to nothing comparable keeps the
# port-only judgement for every pid the table names
# cleanly or not at all, never for an unparseable one.
# Input: port, host string, listener pids.
# Output: (standing pids, unparseable pids) array references.
sub _judged_host_listener_set {
    my ( $self, $port, $host, @pids ) = @_;
    return ( \@pids, [] ) if !@pids || !defined $host || $host eq '';
    $host = $1 if $host =~ /^\[(.+)\]$/;
    $host = '127.0.0.1' if $host eq '0.0.0.0' || $host eq '*';
    $host = '::1' if $host eq '::';
    my ( $family, $judged ) = _parsed_ip($host);
    if ( !defined $family ) {
        my $resolved = _resolver_ipv4($host);
        ( $family, $judged ) = _parsed_ip($resolved) if defined $resolved;
    }
    my $wildcard = !defined $family ? undef
      : $family == 4 ? '0.0.0.0' : join( ':', ('0000') x 8 );
    my $addrs = $self->_listener_addrs_for_port( $port, @pids );
    my ( @standing, @unparseable );
    for my $pid (@pids) {
        my $bound = $addrs->{$pid};
        if ( !$bound || !@{$bound} ) {
            push @standing, $pid;
            next;
        }
        if ( _unparseable_bound_addrs($bound) ) {
            push @unparseable, $pid;
            next;
        }
        if ( !defined $family ) {
            push @standing, $pid;
            next;
        }
        for my $addr ( @{$bound} ) {
            my ( $bound_family, $normal ) = _parsed_ip($addr);
            next if !defined $bound_family;
            if ( $bound_family == $family
                && ( $normal eq $judged || $normal eq $wildcard ) )
            {
                push @standing, $pid;
                last;
            }
        }
    }
    return ( \@standing, \@unparseable );
}

# _listener_socket_inodes_for_port($port)
# Reads /proc TCP tables and returns listener socket inodes for one port.
# Input: TCP port integer.
# Output: list of socket inode integers.
sub _listener_socket_inodes_for_port {
    my ( $self, $port ) = @_;
    return () if !$port;
    my $hex_port = sprintf '%04X', $port;
    my %seen;
    my @inodes;
    for my $file ( $self->_listener_socket_table_paths ) {
        next if !-r $file;
        open my $fh, '<', $file or next;
        while ( my $line = <$fh> ) {
            next if $line !~ /\S/;
            my @fields = split ' ', $line;
            next if @fields < 10;
            my ( undef, $local_port ) = split /:/, $fields[1], 2;
            next if !defined $local_port || uc($local_port) ne $hex_port;
            next if $fields[3] ne '0A';
            my $inode = $fields[9];
            next if !$inode || $seen{$inode}++;
            push @inodes, $inode + 0;
        }
        close $fh;
    }
    return @inodes;
}

# _listener_socket_table_paths()
# Returns the procfs TCP table files used for listener discovery.
# Input: none.
# Output: list of file path strings.
sub _listener_socket_table_paths {
    return ( '/proc/net/tcp', '/proc/net/tcp6' );
}

# _process_pids_for_socket_inodes($inode_lookup)
# Maps socket inode values back to owning process ids through /proc fd links.
# Input: hash reference keyed by socket inode.
# Output: list of process ids.
sub _process_pids_for_socket_inodes {
    my ( $self, $inode_lookup ) = @_;
    return () if !$inode_lookup || ref($inode_lookup) ne 'HASH' || !%{$inode_lookup};
    my %seen;
    my @pids;
    for my $fd_path ( $self->_process_fd_paths ) {
        next if $fd_path !~ m{/(?:proc/)?(\d+)/fd/[^/]+$};
        my $pid = $1 + 0;
        my $target = readlink $fd_path;
        next if !defined $target || $target !~ /^socket:\[(\d+)\]$/;
        next if !$inode_lookup->{$1};
        next if $seen{$pid}++;
        push @pids, $pid;
    }
    return @pids;
}

# _process_fd_paths()
# Returns the procfs file-descriptor paths used for socket owner discovery.
# Input: none.
# Output: list of file path strings.
sub _process_fd_paths {
    return glob '/proc/[0-9]*/fd/*';
}

# _wait_for_port_release($port, $host)
# Waits for a TCP port listener set to disappear after shutdown signals are sent.
# Input: TCP port integer.
# Output: true when the port is no longer listening.
sub _wait_for_port_release {
    my ( $self, $port, $host ) = @_;
    return 1 if !$port;
    $host = $self->_resolved_web_host($host);
    # R290: gate the PowerShell fallback on the port accepting, as the
    # readiness waits already do. Without the flag every poll while the
    # port is free pays the ~5s Get-NetTCPConnection fallback, and this
    # 50-poll wait burns ~250s and trips the 3-minute fail-safe (proof
    # 263 stalled here inside d2 restart, after test 204, with zero test
    # failures). With it, a free port costs one fast netstat probe per
    # poll; a live listener netstat cannot see is still found once the
    # port accepts.
    for ( 1 .. 50 ) {
        return 1 if !scalar $self->_listener_pids_for_port( $port, 1, $host );
        _charged_sleep 0.1;
    }
    return !scalar $self->_listener_pids_for_port( $port, 1, $host );
}

# _restart_time_budget()
# Returns the total wall-clock seconds one restart may spend trying to
# bring its listener up, including every retry, before it fails fast
# instead of burning the 3-minute FAIL-SAFE budget.
# Input: none.
# Output: positive integer seconds.
sub _restart_time_budget {
    my $override = $ENV{DEVELOPER_DASHBOARD_RESTART_TIME_BUDGET};
    return $override if defined $override && $override =~ /^\d+$/ && $override > 0;

    # Half the 3-minute FAIL-SAFE budget: the stop phase before the
    # restart is bounded to about 10s, so a restart that runs the full
    # budget still leaves about 80s for the harness to print the
    # failure. A healthy listener is ready in seconds, so the budget
    # only ever bites a slow-to-ready one.
    return 90;
}

# _restart_web_with_retry(%args)
# Restarts the web listener with retries for transient port-release races.
# Input: host, port, worker-count, and ssl values.
# Output: restarted web pid.
sub _restart_web_with_retry {
    my ( $self, %args ) = @_;
    my $host = '127.0.0.1';
    if ( defined $args{host} ) {
        $host = $args{host};
    }
    my $port = 7890;
    if ( defined $args{port} ) {
        $port = $args{port};
    }
    my $workers = 1;
    if ( defined $args{workers} ) {
        $workers = $args{workers};
    }
    my $ssl = $args{ssl} ? 1 : 0;
    my $progress = $args{progress};
    $self->_progress_emit(
        $progress,
        {
            task_id => 'start_web',
            status  => 'running',
            label   => 'Start dashboard web service',
        }
    );
    # R343: bound the total restart time on a wall-clock deadline. The
    # loop used to run up to 20 attempts, each attempt running a 300-poll
    # start loop and a 300-poll ready check, so a slow-to-ready listener
    # burned the 3-minute FAIL-SAFE budget (proof 283 stalled here inside
    # d2 restart, after test 205, with zero test failures). The deadline
    # lives in $self->{_restart_deadline} while this restart runs (local,
    # so it cannot leak into a later start), and the start and ready
    # poll loops bail out on it, so no single attempt can run past it,
    # and the loop dies on it instead of starting another attempt. The
    # restart fails fast with a clear error or succeeds within the
    # budget, never hangs past it.
    my $budget = $self->_restart_time_budget();
    my $deadline = time() + $budget;
    local $self->{_restart_deadline} = $deadline;
    my $attempts = 20;
    for my $attempt ( 1 .. $attempts ) {
        my $pid = eval { $self->start_web(
            host => $host, port => $port, workers => $workers, ssl => $ssl,
            $self->_web_session_flags(%args),
            starter_pid => $args{starter_pid} ) };
        my $error = $@;
        if ( defined $pid ) {
            if ( $self->_web_runtime_ready( $pid, $port, $host ) ) {
                $self->_progress_emit(
                    $progress,
                    {
                        task_id => 'start_web',
                        status  => 'done',
                        label   => 'Start dashboard web service',
                    }
                );
                return $pid;
            }
            # Issue 479 hostile eight: a start that returned
            # a pid minted a proven record; a ready check
            # that then fails does not prove that generation
            # gone. The record is cleaned only where the
            # standing guard passes - a survivor keeps its
            # record, and the next attempt refuses over it
            # by name instead of spawning beside it.
            $self->_cleanup_web_files
              if eval { $self->_refuse_start_over_standing_record; 1 };
            $error = "Unable to confirm dashboard web service stayed running on $host:$port (pid $pid)\n";
        }
        if ( !$error ) {
            $error = "Unable to restart dashboard web service on $host:$port\n";
        }
        # Issue 579: a generation refusal is never retryable,
        # whatever else its wording carries - one spawn, both
        # generations named, no silent re-run onto the new
        # one. Ordinary transient failures still retry.
        # Issue 862, narrowed contract: a workers refusal is
        # deterministic, not a transient start failure - it
        # reaches the caller as itself at once and is never
        # retried into a restart-budget burn (proof 1622).
        my $retryable_error = $error !~ /generation changed/
          && $error !~ /refuses workers=/
          && $error =~ /Address already in use|Unable to confirm dashboard web service stayed running|Unable to start dashboard web service/;
        $self->_progress_emit(
            $progress,
            {
                task_id => 'start_web',
                status  => 'failed',
                label   => 'Start dashboard web service',
            }
        ) if $attempt == $attempts || !$retryable_error;
        die $error if !$retryable_error;
        die $error if $attempt == $attempts;
        if ( time() >= $deadline ) {
            $self->_progress_emit(
                $progress,
                {
                    task_id => 'start_web',
                    status  => 'failed',
                    label   => 'Start dashboard web service',
                }
            );
            die "Dashboard web service restart exceeded its ${budget}s time budget on $host:$port; the listener was not ready in time\n";
        }
        sleep 0.25;
    }
}

# _progress_emit($progress, $event)
# Sends one lifecycle progress event to an optional progress callback.
# Input: optional progress coderef and event hash reference.
# Output: true value.
sub _progress_emit {
    my ( $self, $progress, $event ) = @_;
    return 1 if !$progress || ref($progress) ne 'CODE';
    $progress->($event);
    return 1;
}

# _web_runtime_ready($pid, $port, $host)
# Confirms that one reported web pid is still the active managed web process
# and that the configured listen port is actually bound, then keeps checking
# only long enough to catch an immediate post-ready crash.
# Input: process id integer and configured TCP port integer.
# Output: boolean true when the runtime exposed its listener and survived the
# short confirmation window afterwards.
# Issue 620: readiness is the identity gate plus a
# host-correct connect, never either alone. A bare TCP
# answer where discovery proved no listener is a stranger
# as easily as a lagging table, and a proven listener that
# stopped accepting, or answers only on another address,
# is not ready. The host is the caller's where given, else
# the running record's, else the configured host, else
# loopback.
sub _web_runtime_ready {
    my ( $self, $pid, $port, $given_host ) = @_;
    $pid = $self->_normalized_process_id($pid);
    return 0 if !defined $pid;
    return 0 if $pid !~ /^\d+$/;
    return 0 if $pid < 1;
    if ( defined $port && $port ne '' ) {
        return 0 if $port !~ /^\d+$/;
        return 0 if $port < 1;
    }
    if ( is_windows() && $port ) {
        my $ready_polls = 0;
        my $held_generation;
        for ( 1 .. $self->_runtime_stability_polls ) {
            # R343: a restart deadline reports the runtime not ready at
            # once when it passes, instead of running the full 300-poll
            # budget while the listener never appears. The deadline lives
            # in $self->{_restart_deadline} while a restart is running.
            return 0 if defined $self->{_restart_deadline} && time() >= $self->{_restart_deadline};
            # Consult running_web BEFORE the listener check, as the
            # POSIX branch does: the listener stubs in the tests count
            # running_web calls, so a listener that disappears after a
            # few running_web polls must be re-checked after them
            # (build #258 failed t/09 test 237 on Windows because the
            # listener was checked first and never saw the disappearance).
            my $running = $self->running_web;
            my $host = $self->_resolved_web_host(
                $given_host, $running ? $running->{host} : undef );
            # Gate the PowerShell fallback on the port accepting, as
            # _start_web_windows_background already does: without the flag
            # every poll while the listener is absent pays the ~5s
            # Get-NetTCPConnection fallback (solo #351), so this 300-poll
            # budget burns ~25 minutes of silence and trips the 3-minute
            # fail-safe (round 51 stalled here inside d2 restart, after
            # test 202, with zero test failures). With it, an absent
            # listener costs one fast netstat probe per poll and the budget
            # is the ~45s it was designed to be; a live listener netstat
            # cannot see is still found once the port accepts, and the
            # required connect below judges the same host.
            my ( $standing, $unread ) = $self->_judged_host_listener_set(
                $port, $host, $self->_listener_pids_for_port( $port, 1, $host ) );

            # Issue 579: an unparseable listener on the port
            # confirms nothing, valid own listener beside it
            # included, and nothing is adopted behind it.
            my @listener_pids = @{$unread} ? () : @{$standing};
            # The POSIX branch below adopts the real listener pid once
            # Starman replaces the startup wrapper; the Windows branch
            # never did, so the adopted pid was never persisted and the
            # namespace fallback tests never saw running_web consulted
            # (build #255 failed t/09 tests 229-231, 237 and 241-242 on
            # Windows). Mirror the matching and adoption here, keeping
            # the Windows listening and confirmation shape unchanged.
            my $matches_runtime = $running ? $self->_web_runtime_matches_pid( $running, $pid, $port ) : 0;
            my $listener_pid = @listener_pids
              ? $self->_proven_ready_listener( $running, $pid, @listener_pids, { discovery_proven => 1 } )
              : undef;
            # Issue 479 F-A and issue 620: only a gate-proven
            # listener accepting on the judged host is this
            # runtime ready, and only it is adopted. No bare
            # connect stands in for a listener discovery
            # could not prove.
            my $listening = defined $listener_pid
              && $self->_port_accepting_connections( $port, $host ) ? 1 : 0;

            # Issue 579: one generation across every
            # confirmation poll, judged before adoption, so
            # a changed generation dies by name and writes
            # nothing. The restart caller stands outside any
            # eval here, so the refusal reaches it whole.
            $held_generation = $self->_confirm_listener_generation(
                $held_generation, $listener_pid, $host, $port )
              if $listening;
            if ( $listening && $running
                && ( $matches_runtime || $self->_same_pid_namespace($pid) ) )
            {
                $self->_adopt_ready_listener( $listener_pid, $running );
                $running->{pid} = $listener_pid;
            }
            if ($listening) {
                $ready_polls++;
                return 1 if $ready_polls >= $self->_runtime_confirmation_polls;
            }
            elsif ($ready_polls) {
                return 0;
            }
            sleep $self->_runtime_poll_interval;
        }
        return 0;
    }

    my $ready_polls = 0;
    my $held_generation;
    for ( 1 .. $self->_runtime_stability_polls ) {
        # R343: a restart deadline reports the runtime not ready at once
        # when it passes, instead of running the full 300-poll budget
        # while the listener never appears. The deadline lives in
        # $self->{_restart_deadline} while a restart is running.
        return 0 if defined $self->{_restart_deadline} && time() >= $self->{_restart_deadline};
        my $running = $self->running_web;
        my $host = $self->_resolved_web_host(
            $given_host, $running ? $running->{host} : undef );
        my $listening = 0;
        my $matches_runtime = 0;
        my $listener_pid;
        if ($running) {
            $matches_runtime = $self->_web_runtime_matches_pid( $running, $pid, $port ) ? 1 : 0;
        }
        my $listener_port = 0;
        $listener_port = $port if $port;
        $listener_port = $running->{port} if !$listener_port && $running && $running->{port};
        if ($listener_port) {
            my ( $standing, $unread ) = $self->_judged_host_listener_set(
                $listener_port, $host,
                grep { $self->_same_pid_namespace($_) }
                  $self->_listener_pids_for_port($listener_port) );

            # Issue 579, as the Windows branch: an
            # unparseable listener confirms nothing.
            my @listener_pids = @{$unread} ? () : @{$standing};
            if (@listener_pids) {

                # Issue 479 F-A: as the Windows branch - only
                # a gate-proven listener is this runtime
                # listening, and only it may be minted into
                # the record a later stop would prove.
                $listener_pid =
                  $self->_proven_ready_listener( $running, $pid, @listener_pids, { discovery_proven => 1 } );
                if ( defined $listener_pid
                    && $self->_port_accepting_connections( $listener_port, $host ) )
                {
                    $listening = 1;

                    # Issue 579, as the Windows branch: one
                    # generation across the confirmation,
                    # judged before adoption.
                    $held_generation = $self->_confirm_listener_generation(
                        $held_generation, $listener_pid, $host, $listener_port );
                    if ( $running
                        && ( $matches_runtime || $self->_same_pid_namespace($pid) ) )
                    {
                        $matches_runtime = 1;
                        $self->_adopt_ready_listener( $listener_pid, $running );
                        $running->{pid} = $listener_pid;
                    }
                }
            }
            # Issue 620: discovery naming nobody is not
            # readiness, whatever answers the port.
        }
        if ($listening) {
            $ready_polls++;
            return 1 if $ready_polls >= $self->_runtime_confirmation_polls;
        }
        elsif ($ready_polls) {
            return 0;
        }
        sleep $self->_runtime_poll_interval;
    }
    return 0;
}

# _proven_ready_listener($running, $startup_pid, @listener_pids)
# Issue 479: the readiness road at the central gate. The
# anchors are the startup pid the caller spawned and the
# pid gated discovery already proved; recorded-equals-
# startup proves nothing about a third process. A listener
# stands only as an anchor itself, by own marker or a
# validated record, or by bound descent from any of those.
# Input: running record or undef, startup pid, listeners.
# Output: the preferred proven listener pid, or undef.
sub _proven_ready_listener {
    my ( $self, $running, $startup_pid, @listener_pids ) = @_;
    my $opts = @listener_pids && ref $listener_pids[-1] eq 'HASH'
      ? pop @listener_pids : {};

    # Issue 479: the startup and recorded numbers are not
    # anchors at all - a bare number proves nobody, so the
    # listener stands on its marker, its validated record,
    # or bound descent from either. The one vouched pid is
    # the one gated discovery (running_web) proved in this
    # same poll, and only where the caller says so in so
    # many words: a raw state hash handed in here vouches
    # for nothing. Vouched is this adoption and readiness
    # road's word alone: the verdict it mints is sealed
    # adoption-only, so nothing here can ride it to a
    # signal leaf; a stop re-judges the holder without it.
    my @vouched;
    push @vouched, $running->{pid}
      if $opts->{discovery_proven}
      && ref $running eq 'HASH' && defined $running->{pid};
    my $proven = $self->_identity_gate( \@listener_pids,
        vouched => \@vouched, kind => 'serve' );
    my @own = grep { $proven->{$_} } @listener_pids;
    return undef if !@own;
    return $self->_preferred_listener_pid( $startup_pid, @own );
}

# _adopt_ready_listener($listener_pid, $running)
# Issue 479 hostile ten: readiness and the record are two
# judgements. A vouched-only listener - proven only by
# descent from the pid gated discovery named this poll -
# may confirm readiness, and its verdict is sealed empty at
# every signal leaf; writing it into the web record with
# its own token defeated that seal by file, and the next
# gate proved it in full from the record readiness itself
# had minted. So the record moves only for a listener the
# gate proves with no vouched pid in play - its own marker
# and serve word, a validated record, or bound descent
# from either, which is every listener a token-exact
# wrapper record or a marked master stands behind. A
# vouched-only listener mints nothing, pidfile included,
# and the caller keeps the record it had, as a failed token
# read already leaves it; a later poll that can prove the
# holder adopts then. The adopter itself keeps its
# established contract, its caller owning the proof.
# Input: ready listener pid, running record.
# Output: the adopter's answer, or undef where nothing was
# minted.
sub _adopt_ready_listener {
    my ( $self, $listener_pid, $running ) = @_;
    return if !defined $listener_pid;

    # Issue 479, PR 582 review: the generation this proof
    # approved rides to the record, where the holder is
    # compared with it before anything is written. The
    # adopter's only guard refused a missing token, never
    # a different one, so a listener reissued between the
    # proof and the record was adopted under the
    # replacement's own ticks.
    my ( $proven, $generations ) = $self->_identity_gate_generations(
        [$listener_pid], kind => 'serve' );
    return if !$proven->{$listener_pid};
    return $self->_adopt_web_listener_pid(
        listener_pid   => $listener_pid,
        state          => $running,
        approved_token => $generations->{$listener_pid},
    );
}

# _listener_adoption_proven($running, $startup_pid, $listener_pid)
# One-listener form of _proven_ready_listener.
# Input: running record, startup pid, listener pid.
# Output: boolean.
sub _listener_adoption_proven {
    my ( $self, $running, $startup_pid, $listener_pid ) = @_;
    return 0 if !defined $listener_pid;
    my $proven = $self->_proven_ready_listener( $running, $startup_pid, $listener_pid );
    return defined $proven && $proven == $listener_pid ? 1 : 0;
}

# _adopt_web_listener_pid(%args)
# Replaces the transient startup wrapper pid in persisted web state with the
# real listener pid once the PSGI server has rebound under Starman.
# Input: listener_pid integer and optional current runtime-state hash reference.
# Output: adopted listener pid integer or undef when nothing was updated.
sub _adopt_web_listener_pid {
    my ( $self, %args ) = @_;
    my $listener_pid = $self->_normalized_process_id( $args{listener_pid} );
    return if !defined $listener_pid || $listener_pid !~ /^\d+$/ || $listener_pid < 1;
    return if !$self->_same_pid_namespace($listener_pid);

    my $state = ref( $args{state} ) eq 'HASH'
      ? { %{ $args{state} } }
      : { %{ $self->web_state || {} } };
    return if ( $state->{pid} || 0 ) == $listener_pid;

    $state->{pid} = $listener_pid + 0;
    # Issue 479 F4: the token moves with the pid. Keeping
    # the wrapper's start token beside the listener's pid
    # proved nobody, so an unmarked adopted serve survived
    # its own stop. The listener's own token and scope are
    # read now; no readable token leaves no token fields,
    # never the wrapper's.
    delete @{$state}{qw(startticks starttime)};
    $state->{status}     = 'running';
    $state->{updated_at} = _now_iso8601( tz => "utc" );
    my $title = $self->_read_process_title($listener_pid);
    $state->{process_name} = $title if defined $title && $title ne '';

    # Issue 479, PR 582 review: where the caller carried
    # the generation its proof approved, that comparison
    # is the last judgement before the write - the
    # namespace read and the title above both stand between
    # the proof and here. A reissued, gone or unreadable
    # holder, or an approved generation no token could be
    # read for, mints nothing, pidfile included, and the
    # caller keeps the record it had. A caller that owns
    # its proof whole and carries no token keeps the
    # established read.
    if ( exists $args{approved_token} ) {
        my $identity = $self->_approved_record_identity_fields(
            $listener_pid, 'serve', $args{approved_token} );
        return if !$identity;
        %{$state} = ( %{$state}, %{$identity} );
    }
    else {
        %{$state} =
          ( %{$state}, $self->_record_identity_fields( $listener_pid, 'serve' ) );
    }

    # Issue 479 hostile eight: a failed token read mints no
    # record at all. The wrapper's token is deleted above,
    # so writing anyway minted a tokenless record no later
    # stop can prove and every later gate must refuse - a
    # deadlock over a live serve. Nothing is written, the
    # pidfile included, and the caller keeps the record it
    # had; a later poll whose token read stands adopts then.
    return if !defined $state->{startticks} && !defined $state->{starttime};
    $self->_write_web_state($state);
    $self->{files}->write( 'web_pid', "$listener_pid\n" );
    return $listener_pid;
}

# _normalized_process_id($pid)
# Normalizes one observed process id into a positive integer on platforms such
# as Windows where pseudo-fork bookkeeping can surface a negative startup pid.
# Input: optional process id scalar.
# Output: positive integer process id or the original scalar when it is not a
# numeric pid.
sub _normalized_process_id {
    my ( $self, $pid ) = @_;
    return $pid if !defined $pid;
    return $pid if $pid !~ /^-?\d+$/;
    return abs($pid);
}

# _web_runtime_matches_pid($running, $pid, $port)
# Determines whether one observed runtime record matches the expected startup
# pid closely enough to prove the replacement web service stayed up.
# Input: running runtime hash reference, startup pid integer, and requested
# TCP port integer.
# Output: boolean true when the observed runtime matches the expected startup.
sub _web_runtime_matches_pid {
    my ( $self, $running, $pid, $port ) = @_;
    return 0 if !$running || ref($running) ne 'HASH';
    return 1 if ( $running->{pid} || 0 ) == $pid;
    return 0 if !is_windows();
    my $listener_port = 0;
    $listener_port = $port if $port;
    $listener_port = $running->{port} if !$listener_port && $running->{port};
    return 0 if !$listener_port;
    return 0 if ( $running->{port} || 0 ) != $listener_port;
    return 1;
}

# _collector_runtime_ready($name, $pid)
# Confirms that a newly started collector loop became visible and stayed alive
# long enough to catch an immediate post-ready crash.
# A single un-ready poll while the loop process is still alive is not
# evidence the loop died: the loop state file is metadata the child itself
# rewrites, and a poll can land while a state replace is in flight (the file
# transiently absent, or briefly holding a stale pid). Only a gone process
# fails fast; otherwise the confirmation count resets and polling continues
# until the stability budget is spent.
# Input: collector name string and process id integer.
# Output: boolean true when the collector loop became visible and survived the
# short confirmation window afterwards.
sub _collector_runtime_ready {
    my ( $self, $name, $pid ) = @_;
    return 0 if !defined $name || $name eq '';
    return 0 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    my $ready_polls = 0;
    for ( 1 .. $self->_runtime_stability_polls ) {
        my $state = $self->{runner}->can('loop_state') ? $self->{runner}->loop_state($name) : undef;
        my $state_ready = $state
          && ( $state->{pid} || 0 ) == $pid
          && ( $state->{name} || $name ) eq $name
          && ( $state->{status} || '' ) =~ /^(?:starting|running|error)$/
          && kill( 0, $pid );
        my ($running) = $state_ready
          ? ()
          : grep { $_->{name} eq $name && ( $_->{pid} || 0 ) == $pid } $self->{runner}->running_loops;
        if ( $state_ready || $running ) {
            $ready_polls++;
            return 1 if $ready_polls >= $self->_runtime_confirmation_polls;
        }
        elsif ( !kill( 0, $pid ) ) {
            # The loop process itself is gone: fail fast instead of burning
            # the rest of the stability budget waiting on a dead child.
            return 0;
        }
        else {
            # The process is alive but its loop state is transiently
            # un-ready. Reset the confirmation so it must be consecutive,
            # and keep polling until the budget is spent.
            $ready_polls = 0;
        }
        sleep $self->_runtime_poll_interval;
    }
    return 0;
}

# _runtime_stability_polls()
# Returns the number of readiness polls used to prove that a replacement
# runtime had enough time to become visible before it is declared dead on
# arrival.
# Input: none.
# Output: positive integer poll count.
sub _runtime_stability_polls {
    my $override = $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS};
    return $override if defined $override && $override =~ /^\d+$/ && $override > 0;

    my $perl5opt = join ' ', grep { defined && $_ ne '' } @ENV{qw(PERL5OPT HARNESS_PERL_SWITCHES)};
    return 300 if $perl5opt =~ /Devel::Cover/ || exists $INC{'Devel/Cover.pm'};

    return 300;
}

# _runtime_confirmation_polls()
# Returns the number of consecutive ready polls required after startup first
# becomes visible before the runtime is declared stable.
# Input: none.
# Output: positive integer poll count.
sub _runtime_confirmation_polls {
    my $override = $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS};
    return $override if defined $override && $override =~ /^\d+$/ && $override > 0;
    return 3;
}

# _runtime_poll_interval()
# Returns the sleep interval in seconds between runtime readiness polls.
# Input: none.
# Output: fractional seconds between polls.
sub _runtime_poll_interval {
    return 0.1;
}

# _runtime_monotonic_now()
# Returns monotonic time for bounded lifecycle waits. Fails visibly if the
# platform cannot provide CLOCK_MONOTONIC because a wall-clock fallback cannot
# guarantee the ticket's elapsed-time bound.
# Input: none. Output: seconds as a floating-point number.
sub _runtime_monotonic_now {
    my ($self) = @_;
    my $now = eval { Time::HiRes::clock_gettime( Time::HiRes::CLOCK_MONOTONIC() ) };
    die "Monotonic clock unavailable; refusing an unbounded stop confirmation\n"
      if !defined $now;
    return $now;
}

# _resolved_web_host(@candidates)
# Issue 620: the host a probe or wait must ask - the first
# candidate standing (an explicit argument, then a record),
# else the configured web host, else loopback. Never
# loopback by assumption where a host was named anywhere.
# Input: candidate host strings or undefs.
# Output: host string.
sub _resolved_web_host {
    my ( $self, @candidates ) = @_;
    for my $candidate (@candidates) {
        return $candidate if defined $candidate && $candidate ne '';
    }
    my $configured = $self->_configured_web_host;
    return defined $configured && $configured ne '' ? $configured : '127.0.0.1';
}

# _port_accepting_connections($port, $host)
# Checks whether one TCP port is currently accepting
# connections on the host judged (issue 620), loopback
# only where no host was given. A wildcard is asked on its
# own family's loopback, since a literal wildcard connect
# is routed there on some boxes and refused on others; a
# name is resolved as given, in the case given. An IPv6
# host is asked in its own family where IO::Socket::IP
# loads - optional, never a compile-time demand, and where
# it does not load the answer is no connect, never a
# loopback stand-in.
# Input: TCP port integer and optional host string.
# Output: boolean true when a TCP connection succeeds.
sub _port_accepting_connections {
    my ( $self, $port, $host ) = @_;
    return 0 if !defined $port || $port !~ /^\d+$/ || $port < 1;
    $host = '127.0.0.1' if !defined $host || $host eq '';
    $host = $1 if $host =~ /^\[(.+)\]$/;
    $host = '127.0.0.1' if $host eq '0.0.0.0' || $host eq '*';
    $host = '::1' if $host eq '::';
    my $class = 'IO::Socket::INET';
    if ( $host =~ /:/ ) {
        return 0 if !eval { require IO::Socket::IP; 1 };
        $class = 'IO::Socket::IP';
    }
    my $socket = $class->new(
        PeerAddr => $host,
        PeerPort => $port,
        Proto    => 'tcp',
        Timeout  => 1,
    );
    return 0 if !$socket;
    close $socket;
    return 1;
}





# _adopted_process_title($args)
# Extracts a $0-assigned process title from a command line. A $0 assignment
# never rewrites the Windows launch command line, but a child spawned with
# the assignment in its arguments still carries the assignment text there,
# so the title is recoverable from the command line even though the live
# title itself is invisible to another process. The same shape is already
# what _find_processes_by_prefix matches against. The quotes around the
# assignment may be backslash-escaped: the Windows spawn layer quotes an
# argument that contains spaces, so a -e script reaches the process table
# with its inner double quotes as \" rather than ".
# Input: command line string.
# Output: assigned title string or undef when the command line carries no
# $0 assignment.
sub _adopted_process_title {
    my ( $self, $args ) = @_;
    return if !defined $args || $args eq '';
    return $2 if $args =~ /\$0\s*=\s*\\?(["'])([^"']+?)\\?\1/;
    return;
}

# _read_process_title($pid, $rows)
# Reads a process command line for matching and diagnostics.
# Input: process id integer and optional process-table rows (array reference
# as returned by _ps_processes) to search instead of scanning the table
# again; callers that already hold a scan pass its rows in.
# Output: command line string or undef.
sub _read_process_title {
    my ( $self, $pid, $rows ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-590, same shape as
    # DD-585's fix in CollectorRunner.pm and DD-589's fix in IndicatorStore.pm).
    # The ps fallback below runs whenever /proc is unavailable and reads $?
    # into its own return value, but without this guard the raw, unshifted $?
    # from that subprocess stays set in the caller's process after this sub
    # returns. `local` restores the caller's $? on return regardless of how
    # many system() calls run inside.
    local $?;
    my $proc = "/proc/$pid/cmdline";
    if ( $self->_procfs_available ) {
        my $cmdline = $self->_slurp_proc_file($proc);
        return if !defined $cmdline;
        if ( $cmdline ne '' ) {
            $cmdline =~ s/\0/ /g;
            $cmdline =~ s/\s+$//;
            return $cmdline;
        }
        return;
    }

    if ( is_windows() ) {
        # ps does not exist on Windows, so read the command line from the
        # process table instead: a $0 assignment never rewrites the
        # Windows launch command line, but a child spawned with the
        # assignment in its arguments still carries it there, so the
        # adopted title is what callers match against. Without an
        # assignment the command line itself is the title, the same shape
        # ps args gives on POSIX. A pid the table no longer lists is
        # simply unknown. Callers already treat undef as unknown;
        # spawning cmd.exe for a ps that can never exist would only waste
        # a process and surface its "not recognized" text through the
        # capture. Callers that already hold a table scan pass its rows
        # in so this read costs no fresh scan.
        return if !defined $pid || $pid !~ /^\d+$/;
        my @table = ref($rows) eq 'ARRAY' ? @{$rows} : $self->_ps_processes;
        for my $row ( @table ) {
            next if $row->{pid} != $pid;
            my $adopted = $self->_adopted_process_title( $row->{args} );
            return $adopted if defined $adopted;
            return $row->{args} if defined $row->{args} && $row->{args} ne '';
            return;
        }
        return;
    }

    my ( $stdout, $stderr, $exit_code ) = capture {
        _bounded_system 'ps', '-o', 'args=', '-p', $pid;
        return $? >> 8;
    };
    # Issue 618: unknown refuses at the per-pid title scan
    # too, as in the collector runner: no answer is never
    # the negative answer that leaves a live holder clean.
    _refuse_unknown_stop_scan( $exit_code, 'process title', $stderr, undef, $stdout, 1, $pid );
    return if $exit_code != 0;
    $stdout =~ s/\s+$// if defined $stdout;
    return $stdout;
}

# _read_process_state($pid)
# Reads one process state code so lifecycle checks can distinguish live
# processes from zombie entries that still answer signal 0.
# Input: process id integer.
# Output: one-letter process state string or undef.
sub _read_process_state {
    my ( $self, $pid ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-590, same shape as
    # DD-585's fix in CollectorRunner.pm and DD-589's fix in IndicatorStore.pm).
    # The ps fallback below runs whenever /proc is unavailable and reads $?
    # into its own return value, but without this guard the raw, unshifted $?
    # from that subprocess stays set in the caller's process after this sub
    # returns. `local` restores the caller's $? on return regardless of how
    # many system() calls run inside.
    local $?;
    my $proc = "/proc/$pid/stat";
    if ( $self->_procfs_available ) {
        my $stat = $self->_slurp_proc_file($proc);
        return if !defined $stat;
        if ( $stat =~ /^\d+\s+\(.*\)\s+(\S)/s ) {
            return $1;
        }
        return;
    }

    if ( is_windows() ) {
        # As _read_process_title above: ps does not exist on Windows, so
        # a state that procfs did not supply is simply unavailable and
        # the callers treat undef as unknown.
        return;
    }

    my ( $stdout, undef, $exit_code ) = capture {
        _bounded_system 'ps', '-o', 'stat=', '-p', $pid;
        return $? >> 8;
    };
    return if $exit_code != 0;
    $stdout =~ s/^\s+|\s+$//g if defined $stdout;
    return if !defined $stdout || $stdout eq '';
    return substr( $stdout, 0, 1 );
}


# _procfs_available()
# Reports whether procfs-backed process inspection is available on the current host.
# Input: none.
# Output: boolean true when /proc exists and process readers should prefer it.
sub _procfs_available {
    return -d $PROCFS_ROOT ? 1 : 0;
}

# _slurp_proc_file($path)
# Reads one procfs-backed text payload when it is available on disk.
# Input: absolute procfs file path string.
# Output: file content string or undef when the proc entry is unreadable.
sub _slurp_proc_file {
    my ( $self, $path ) = @_;
    return if !defined $path || $path eq '';
    return if !-r $path;
    open my $fh, '<', $path or return;
    local $/;
    return scalar <$fh>;
}

1;

__END__

=head1 NAME

Developer::Dashboard::RuntimeManager - runtime lifecycle manager

=head1 SYNOPSIS

  my $runtime = Developer::Dashboard::RuntimeManager->new(...);
  my $pid = $runtime->start_web;

=head1 DESCRIPTION

This module manages the lifecycle of the dashboard web service and managed
collector loops, including stop and restart orchestration plus the collector
watchdog that restarts unexpectedly-dead loops and records explicit
attention-required state after repeated crashes. Shutdown uses numeric POSIX
signals internally so minimal Perl builds that reject named signals still stop
managed processes correctly. Cron loops are monitored by their scheduler
heartbeat rather than the age of the last scheduled job execution, so a valid
quiet period does not trigger repeated restart warnings.

One discovery limitation rides on the web host default. C<running_web>
reports a discovered web process from its recorded state or its process
title; where neither carries a host - a process found by scanning, with no
parseable title and no host in its state - the process is reported at the
default host, C<127.0.0.1>. An operator who explicitly configured a
non-default host, such as C<0.0.0.0>, and whose running listener is discovered
by that scan-fallback path will therefore see it reported as C<127.0.0.1>, and
the check that decides whether the running service already satisfies a start
request may fail to recognise it, starting a second listener on the same port
instead of reusing the one already running.

=head1 METHODS

=head2 new, start_web, serve_ssl_backend_foreground, running_web, stop_web, start_collectors, serve_all, stop_collectors, stop_all, restart_all, web_state, web_log

Construct and manage the dashboard runtime.

=head2 prepare_serve_workers_start

Prepare the current process as the starter for a web service launched with
multiple workers. The method records the starter's PID, process start token,
runtime and home scope, requested host and port, and C<starting> status before
the helper starts. This lets the starter prove its own identity before the
helper is available and prevents a neighbouring runtime from adopting it.

The method accepts named C<host>, C<port> and C<workers> arguments and returns
the starter PID. If neither process start token can be read, it warns and
returns the PID without publishing a state record or pidfile, allowing the
caller to continue to helper launch. In test mode, setting
C<DD_TEST_HOLD_SERVE_WORKERS> creates a C<.held> file containing the PID and
waits for the matching C<.release> file or the configured bounded timeout.

Example:

    my $starter_pid = $runtime->prepare_serve_workers_start(
        host => '127.0.0.1', port => 7890, workers => 2,
    );

=for comment FULL-POD-DOC START

=head2 start_named_collector

Takes named arguments: a collector C<name>, required, and an optional progress
callback. It starts that one collector loop, on-demand manual collectors
included, and merges it into the supervisor's targets. A disabled collector is
stopped and then refused by dying, and a loop that fails to start, or does not
stay running after startup, dies naming the collector rather than reporting a
pid that is already gone. Returns a hash reference with the collector C<name>
and the started C<pid>.

=head2 stop_target

Takes a C<scope> of C<all>, C<web> or C<collector>, an optional collector
C<name> and an optional progress callback, and stops exactly that scope: the
whole runtime, the web service, every collector, or the one named collector.
Returns a hash reference naming the action, the scope, the target and what was
stopped.

=head2 stop_all

Stops all managed collectors and the web service. It first performs the strict
identity census that names legacy process records, then attempts collector
teardown and web teardown even if that census fails. A census or web-stop error
is reported after the teardown attempts; the method never returns a clean
success after either error. It accepts an optional progress callback and a
C<structured> flag for collector results, and returns a hash reference with
C<web_pid> and the collector result list on success.

=head2 restart_target

The restart form of C<stop_target>, taking the same scope, name and progress
callback plus the web C<host>, C<port>, C<workers> and C<ssl> values a restarted
service binds with, defaulting to loopback, port 7890, one worker and no SSL.
Returns a hash reference describing the restarted entities. For an all-scope
restart, collectors left live by the stop phase remain in the C<collectors>
array with C<status> set to C<left standing> and their stop details; they are
not omitted or reported as restarted.

=head2 stop_progress_tasks

Takes the same optional C<scope> and C<name> a stop will be given and returns
an array reference of the ordered progress task hashes, each an C<id> and a
C<label>, that stop will report against: the web task when the scope includes
it, then one task per collector in scope, the named one or every loop currently
running. Building the list stops nothing, but it does read the running loops.

=head2 restart_progress_tasks

Takes the same optional C<scope> and C<name> and returns the ordered progress
tasks for a restart: that scope's stop tasks, then a start task per collector
in scope - the named one, or every configured collector whose schedule is not
manual - then the web start task when the scope includes it.

=head1 PURPOSE

This module manages the dashboard runtime processes. It starts, stops, and restarts the web listener, tracks the web pid, coordinates collector lifecycle around restart/stop flows, supervises managed collector loops with a watchdog, sends numeric POSIX shutdown signals for Alpine/iSH compatibility, and exposes the process-management behavior behind the serve/restart/stop command family.

=head1 WHY IT EXISTS

It exists because runtime lifecycle management needs one owner for pid files, process validation, restart ordering, watchdog restart thresholds, and port-release races. That keeps the browser server and collector loops moving together instead of leaving each command to improvise process control.

=head1 WHEN TO USE

Use this file when changing how the web process is launched, how restart waits for ports to free up, how collectors are stopped, restarted, or watchdog-supervised with the web process, or how runtime state is validated before a lifecycle command acts.

For cron collectors, keep scheduler-loop heartbeat separate from job progress:
an old execution timestamp is normal between scheduled runs, while a stale
loop heartbeat still indicates that the scheduler may need recovery.

The C<serve_ssl_backend_foreground> helper entry point rebuilds the normal
dashboard application in the separately supervised internal TLS backend
process. It accepts a host, positive port, and positive worker count, then
serves the TLS Starman runner on that internal endpoint and returns its exit
status. The public SSL frontend launches it through GoRoutine's native process
API so foreground and managed web serving share the same lifecycle contract.

The C<web_log> method reads the d2 log, optionally returns only the last
N lines, or follows appended data after printing that tail. A zero line count
prints no existing lines before follow mode begins; line counts must be
non-negative integers.

=head1 HOW TO USE

Construct it with the path registry and any required collaborators, then call the lifecycle methods from CLI helpers. Keep process orchestration here and let the command wrappers only parse arguments and print results.

=head1 WHAT USES IT

It is used by the C<d2 serve>, C<d2 restart>, and C<d2 stop> helpers, by integration smoke that exercises lifecycle commands, and by tests that cover pid handling and process validation.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::RuntimeManager -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/00-load.t t/21-refactor-coverage.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.

Example 5:

  d2 serve logs -t --tail=0

Read no current log lines with timestamps enabled. When combined with C<-f>,
this starts following future log entries without first printing the existing
content.


=for comment FULL-POD-DOC END

=cut
