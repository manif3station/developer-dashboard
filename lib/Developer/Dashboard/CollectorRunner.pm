package Developer::Dashboard::CollectorRunner;

use strict;
use warnings;

our $VERSION = '6.59';

use Capture::Tiny qw(capture);
use Developer::Dashboard::PathIdentity qw(current_working_directory);
use File::Spec;
use File::Temp qw(tempfile);
use POSIX qw(setsid strftime);
use Template;
use Time::HiRes qw(sleep time);

use Developer::Dashboard::InternalCLI ();
use Developer::Dashboard::FileSlurp qw(slurp_file);
use Developer::Dashboard::JSON qw(json_decode json_decode_stored json_encode_stored);
use Developer::Dashboard::Config;
use Developer::Dashboard::PerlEnv ();
use Developer::Dashboard::CommandRunner ();
use Developer::Dashboard::CronSchedule ();
use Developer::Dashboard::TimeUtils qw(_now_iso8601);
use Developer::Dashboard::Platform qw(command_in_path is_windows shell_command_argv);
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
    _powershell_single_quote
    _process_exists
    _read_process_env_marker
    _reap_child_process
    _powershell_command
    _rename_path
    _replace_state_file
    _source_is_movable
    _unlink_path
    _helper_file_supports_internal_command
    _same_pid_namespace
    _close_inherited_fds
    _dashboard_core_helper_path
    _taskkill_command
    _bounded_system
    _stop_deadline_spent
    _charged_sleep
    _lock_file_until_stop_deadline
    _refuse_unknown_stop_scan
    _rethrow_unknown_stop_scan
);

our $SIGNAL_RUNNER;
our $SIGNAL_LOOP_NAME;
our $SIGNAL_LOOP_WORKERS;
our %LOOP_PUBLICATION_LOCK_DEPTH;

# Default Linux procfs root. A test may use a private directory to exercise
# process enumeration on macOS and Windows without touching real processes.
our $PROCFS_ROOT = '/proc';

# new(%args)
# Constructs the collector execution runtime.
# Input: collectors, files, paths, and optional indicators objects.
# Output: Developer::Dashboard::CollectorRunner object.
sub new {
    my ( $class, %args ) = @_;
    my $collectors = $args{collectors} || die 'Missing collector store';
    my $files      = $args{files}      || die 'Missing file registry';
    my $paths      = $args{paths}      || die 'Missing path registry';

    return bless {
        collectors => $collectors,
        files      => $files,
        indicators => $args{indicators},
        paths      => $paths,
    }, $class;
}

# DD-881: the cwd-alias fallback below must dispatch ONLY to these no-arg
# PathRegistry directory getters - never to any other public method
# (register_named_paths/unregister_named_path mutate state, resolve_dir
# and others take required arguments), or a job-config-supplied cwd that
# merely collides with a method name becomes an arbitrary method call.
# Mirrors PathRegistry's own %RESOLVABLE_ACCESSOR (DD-870).
my %RESOLVABLE_ACCESSOR = map { $_ => 1 } qw(
  home runtime_root home_runtime_root home_runtime_path project_runtime_root
  state_root state_base_root cache_root home_cache_root logs_root
  dashboards_root bookmarks bookmarks_root cli_root skills_root
  collectors_root indicators_root sessions_root temp_root config_root
  auth_root repo_dashboard_root users_root current_project_root
  current_working_directory cwd
);

# run_once($job)
# Executes a collector job a single time with cwd/env/timeout handling; cwd
# may be a built-in accessor, configured path alias, or skill Folder.pm alias.
# Input: collector job hash reference.
# Output: result hash reference with stdout, stderr, exit_code, and timed_out.
sub run_once {
    my ( $self, $job ) = @_;
    die 'Collector job must be a hash' if ref($job) ne 'HASH';
    my $name = $job->{name} || die 'Collector job missing name';
    my ( $mode, $source ) = $self->_collector_source($job);

    my $cwd = $job->{cwd};
    $cwd = current_working_directory() if !$cwd;
    if ( !File::Spec->file_name_is_absolute($cwd) && $RESOLVABLE_ACCESSOR{$cwd} ) {
        $cwd = $self->{paths}->$cwd();
    }
    elsif ( !File::Spec->file_name_is_absolute($cwd) ) {
        $cwd = $self->_resolve_collector_cwd_alias($cwd);
    }

    die "Collector cwd '$cwd' does not exist" if !-d $cwd;

    # Item 56: a job may declare its variables in an 'environment' block
    # (the config.json shape) instead of the older 'env' field. The two
    # merge into one effective environment for the command, the block
    # winning on a clash because it is the entry's own declaration; the
    # merged hash is what is persisted and what _run_job applies, so a
    # reloaded job keeps its block and the runner's own environment is
    # never touched.
    my $effective_env;
    if ( ref( $job->{env} ) eq 'HASH' || ref( $job->{environment} ) eq 'HASH' ) {
        $effective_env = {
            %{ $job->{env}         || {} },
            %{ $job->{environment} || {} },
        };
    }

    my $started_at = _now_iso8601( tz => "local" );
    # Normalize the timeout to milliseconds once and persist it under its own
    # field. Storing a millisecond value under the seconds-keyed 'timeout' field
    # made a persisted-and-reloaded job (for example the Windows worker re-read,
    # and the watchdog stale window) re-inflate the timeout by 1000x, so keep
    # 'timeout' as seconds and record the derived 'timeout_ms' explicitly.
    my $timeout_ms = $self->_normalize_timeout_ms($job);
    $self->{collectors}->write_job(
        $name,
        {
            name       => $name,
            command    => $job->{command},
            code       => $job->{code},
            mode       => $mode,
            cwd        => $cwd,
            interval   => !defined $job->{interval} ? undef : ( defined $job->{interval} && $job->{interval} =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/ && $job->{interval} > 0 && $job->{interval} - $job->{interval} == 0 ? $job->{interval} + 0 : 30 ),
            cron       => $job->{cron},
            schedule   => $job->{schedule},
            timeout    => $job->{timeout},
            timeout_ms => $timeout_ms,
            indicator  => $job->{indicator},
            env        => $effective_env,
            environment => $job->{environment},
            output_format => $job->{output_format},
            updated_at => $started_at,
        }
    );
    $self->{collectors}->mark_run_started(
        $name,
        {
            enabled         => 1,
            last_started_at => $started_at,
            schedule        => $self->_schedule_mode($job),
        }
    );

    # Item 30: while the worker is on the run, the collector's indicator
    # reads 'running' (the orange page circle), so write that state before
    # the job executes. The post-run write below replaces it with ok or
    # error. The write is best-effort: an indicator bookkeeping failure
    # must never block or fake the run itself.
    if ( $self->{indicators} && ref( $job->{indicator} ) eq 'HASH' ) {
        my $existing_indicator = eval {
            $self->{indicators}->get_indicator( $job->{indicator}{name} || $job->{name} );
        } || {};
        my $running_payload = eval {
            $self->{indicators}->collector_indicator_candidate(
                $job,
                existing => $existing_indicator,
                status   => 'running',
            );
        };
        if ($running_payload) {
            eval {
                $self->{indicators}->set_indicator(
                    $running_payload->{name},
                    %{$running_payload},
                );
            };
        }
    }

    my $indicator_payload;
    my $complete_stdout;
    my ( $stdout, $stderr, $exit_code, $timed_out ) = ( '', '', 255, 0 );
    my $ok = eval {
        ( $stdout, $stderr, $exit_code, $timed_out ) = $self->_run_job(
            mode       => $mode,
            source     => $source,
            cwd        => $cwd,
            env        => $effective_env,
            timeout_ms => $timeout_ms,
            complete_stdout_ref => \$complete_stdout,
        );
        # Issue 552: templates judge the complete stdout; what
        # is kept, persisted and returned is capped in both
        # modes. Command mode caps inside the runner and fills
        # the complete channel; code mode returns the whole
        # capture, so it is the complete text and the cap lands
        # here. Capping capped text is a no-op.
        $complete_stdout = $stdout if !defined $complete_stdout;
        $stdout = Developer::Dashboard::CommandRunner::capped_output($stdout);
        $stderr = Developer::Dashboard::CommandRunner::capped_output($stderr);

        if ( $self->{indicators} && ref( $job->{indicator} ) eq 'HASH' ) {
            my $existing_indicator = eval {
                $self->{indicators}->get_indicator( $job->{indicator}{name} || $job->{name} );
            } || {};
            $indicator_payload = $self->{indicators}->collector_indicator_candidate(
                $job,
                existing => $existing_indicator,
                status => $exit_code ? 'error' : 'ok',
            );
            my $materialized = eval {
                $self->_materialize_indicator_state(
                    job       => $job,
                    indicator => $indicator_payload,
                    stdout    => $complete_stdout,
                );
            };
            if ( !$materialized ) {
                my $error = "$@";
                $error =~ s/\s+\z//;
                $stderr = $self->_append_error_text( $stderr, $error );
                $exit_code = 255 if !$exit_code;
                $indicator_payload->{status} = 'error';
            }
            else {
                $indicator_payload = $materialized;
            }
        }
        return 1;
    };
    if ( !$ok ) {
        my $error = "$@";
        $error =~ s/\s+\z//;
        $stderr = $self->_append_error_text( $stderr, $error );
        $exit_code = 255;
    }

    # The completion path can itself fail - the capture's
    # write-sequence allocation, say - after the job has
    # finished executing. The failed path still writes the
    # final indicator state before the error rethrows, so
    # the indicator never stands at running over a finished
    # run; the catch-up writes the indicator only, and the
    # run's release, already counted inside the failed
    # completion, is never decremented a second time here.
    # Issue 552: an error appended after the first cap cannot
    # push persisted or returned stderr back over it.
    $stderr = Developer::Dashboard::CommandRunner::capped_output($stderr);
    my $committed_status;
    my $finished = eval {
        $self->{collectors}->mark_run_finished(
            $name,
            committed_identity => \$committed_status,
            exit_code => $exit_code,
            stdout    => $stdout,
            stderr    => $stderr,
            started_at => $started_at,
            output_format => $job->{output_format},
            timed_out  => $timed_out,
        );
        1;
    };
    my $finish_error = $@;
    if ($indicator_payload) {
        # A post-commit failure (the log write) does not
        # uncommit the capture: a committed zero-exit run
        # keeps its ok state and identity, and the error
        # still rethrows below.
        $indicator_payload->{status} =
          ( ( $finished || ref($committed_status) eq 'HASH' )
            && !$exit_code ) ? 'ok' : 'error';
        delete @{$indicator_payload}{
            qw(terminal_capture_seq terminal_capture_domain
              terminal_capture_marker)
        };
        if ( ref($committed_status) eq 'HASH' ) {
            # The terminal write carries the completed
            # capture's exact identity. If its own sequence
            # allocation fails and it keeps the running
            # record's standing number, only this exact
            # generation - sequence, domain and marker - is
            # confirmed by the record; the standing number
            # is never treated as a new write.
            # The identity comes from the status this run's
            # own completion committed and returned, never a
            # later read: a successor capture can land
            # between the commit and this terminal write,
            # and a fresh read would write the successor's
            # generation into this run's record.
            my $collector_status =
              ref($committed_status) eq 'HASH' ? $committed_status : {};
            if ( defined $collector_status->{capture_seq}
                && defined $collector_status->{capture_domain}
                && defined $collector_status->{last_run} )
            {
                $indicator_payload->{terminal_capture_seq} =
                  $collector_status->{capture_seq};
                $indicator_payload->{terminal_capture_domain} =
                  $collector_status->{capture_domain};
                $indicator_payload->{terminal_capture_marker} =
                  $collector_status->{last_run};
            }
        }
        if ($finished) {
            $self->{indicators}->set_indicator(
                $indicator_payload->{name},
                %{$indicator_payload},
            );
        }
        else {
            # The catch-up write is itself unguarded by
            # anything else on this path: its own failure
            # must not mask the completion error, which is
            # the primary error the caller acts on.
            eval {
                $self->{indicators}->set_indicator(
                    $indicator_payload->{name},
                    %{$indicator_payload},
                );
                1;
            };
        }
    }
    die $finish_error if !$finished;

    return {
        name      => $name,
        exit_code => $exit_code,
        stdout    => $stdout,
        stderr    => $stderr,
        timed_out => $timed_out ? 1 : 0,
    };
}

# _resolve_collector_cwd_alias($name)
# Resolves a relative collector cwd from configured aliases, then installed
# skill Folder.pm aliases, without dispatching arbitrary registry methods.
# Input: relative cwd or alias string.
# Output: resolved path string, or the original string if no alias applies.
sub _resolve_collector_cwd_alias {
    my ( $self, $name ) = @_;
    my $paths = $self->{paths};
    return $name if !defined $name || ref($name);
    return $name if !$paths->can('named_paths') || !$paths->can('resolve_dir');

    my $config = Developer::Dashboard::Config->for_paths($paths);
    $paths->register_named_paths( $config->path_aliases );
    my $configured = $paths->named_paths;
    return $paths->resolve_dir($name) if exists $configured->{$name};

    if ( $name =~ /\A[A-Za-z0-9_.-]+\.[A-Za-z0-9_.-]+\z/ ) {
        require Developer::Dashboard::CLI::Paths;
        my $target = Developer::Dashboard::CLI::Paths::_skill_folder_alias_target(
            paths => $paths,
            name  => $name,
        );
        return $target if defined $target;
    }

    return $name;
}

# _normalize_timeout_ms($job)
# Normalizes a collector job timeout to milliseconds, preferring an explicit
# millisecond value and otherwise converting the seconds-keyed timeout, so a
# persisted-and-reloaded job keeps the same effective timeout instead of being
# re-inflated by 1000x.
# Input: collector job hash reference.
# Output: timeout in milliseconds, or undef when no timeout is configured.
sub _normalize_timeout_ms {
    my ( $self, $job ) = @_;
    return undef if ref($job) ne 'HASH';
    return $job->{timeout_ms} if $job->{timeout_ms};
    return $job->{timeout} * 1000 if $job->{timeout};
    return undef;
}

# _materialize_indicator_state(%args)
# Renders TT-backed collector indicator fields into their live persisted values.
# The template judges only runs that produced output (issue 468): a run
# with an empty stdout has nothing to render against, so its record stands
# as the run left it - the command's own stream and exit, with no template
# complaint appended and no exit upgrade. A run that produced output is
# judged on it exactly as before, invalid JSON included.
# Input: collector job hash, normalized indicator hash, and stdout text.
# Output: normalized indicator hash reference with rendered live values.
sub _materialize_indicator_state {
    my ( $self, %args ) = @_;
    my $job       = $args{job}       || die 'Missing collector job';
    my $indicator = $args{indicator} || die 'Missing indicator payload';
    my %materialized = %{$indicator};

    if ( defined $materialized{icon_template} && $materialized{icon_template} ne ''
        && defined $args{stdout} && $args{stdout} ne '' ) {
        $materialized{icon} = $self->_render_indicator_icon_template(
            collector_name => $job->{name},
            template       => $materialized{icon_template},
            stdout         => $args{stdout},
        );
    }

    return \%materialized;
}

# _render_indicator_icon_template(%args)
# Renders one collector indicator icon TT template against stdout JSON.
# Input: collector_name string, TT template string, and stdout JSON text.
# Output: rendered icon string.
sub _render_indicator_icon_template {
    my ( $self, %args ) = @_;
    my $collector_name = $args{collector_name} || die 'Missing collector name';
    my $template_text  = $args{template}       || die 'Missing indicator icon template';
    my $vars = $self->_indicator_template_vars(
        collector_name => $collector_name,
        stdout         => $args{stdout},
    );
    my $tt = Template->new();
    my $rendered = '';
    $tt->process( \$template_text, $vars, \$rendered )
      or die sprintf "Collector '%s' indicator icon template failed: %s\n", $collector_name, $tt->error();
    return $rendered;
}

# _indicator_template_vars(%args)
# Decodes collector stdout JSON into the TT variable set for indicator
# templates.
# Input: collector_name string and stdout JSON text.
# Output: hash reference of template variables.
sub _indicator_template_vars {
    my ( $self, %args ) = @_;
    my $collector_name = $args{collector_name} || die 'Missing collector name';
    my $stdout = defined $args{stdout} ? $args{stdout} : '';
    my $decoded = eval { json_decode($stdout) };
    if ($@) {
        my $error = "$@";
        $error =~ s/\s+\z//;
        die sprintf "Collector '%s' indicator icon template requires collector stdout JSON: %s\n", $collector_name, $error;
    }

    my %vars = ( data => $decoded );
    if ( ref($decoded) eq 'HASH' ) {
        %vars = ( %vars, %{$decoded} );
    }
    return \%vars;
}

# _append_error_text($stderr, $error)
# Appends one explicit runtime error line to captured stderr text.
# Input: existing stderr text and error text string.
# Output: merged stderr text string.
sub _append_error_text {
    my ( $self, $stderr, $error ) = @_;
    $stderr = '' if !defined $stderr;
    $error  = '' if !defined $error;
    return $stderr if $error eq '';
    $stderr .= "\n" if $stderr ne '' && $stderr !~ /\n\z/;
    return $stderr . $error . "\n";
}

# _collector_source($job)
# Resolves whether a collector should execute shell command text or Perl code.
# Input: collector job hash reference.
# Output: list of execution mode string and source text string.
sub _collector_source {
    my ( $self, $job ) = @_;
    return ( 'command', $job->{command} ) if defined $job->{command} && $job->{command} ne '';
    return ( 'code', $job->{code} ) if defined $job->{code} && $job->{code} ne '';
    my $name = ref($job) eq 'HASH' ? ( $job->{name} || '(unnamed)' ) : '(unnamed)';
    die "Collector '$name' missing command or code";
}

# _run_job(%args)
# Dispatches collector execution to shell-command or Perl-code mode.
# Input: mode string, source text, cwd path, env hash, and timeout_ms.
# Output: list of stdout, stderr, exit_code, and timed_out flag.
sub _run_job {
    my ( $self, %args ) = @_;
    my $mode = $args{mode} || die 'Missing collector mode';
    return $self->_run_command(%args) if $mode eq 'command';
    return $self->_run_code(%args) if $mode eq 'code';
    die "Unknown collector mode '$mode'";
}

# start_loop($job)
# Starts a managed collector loop for interval or cron schedules.
# Input: collector job hash reference.
# Output: existing or newly spawned collector child-process PID integer.
sub start_loop {
    my ( $self, $job ) = @_;
    die 'Collector job must be a hash' if ref($job) ne 'HASH';
    my $name = $job->{name} || die 'Collector job missing name';
    return $self->_with_loop_publication_lock( $name, sub {
        return $self->_start_loop_locked($job);
    } );
}

# _start_loop_locked($job)
# Starts or adopts one collector loop while its per-name publication lock is held.
# Input: collector job hash reference.
# Output: existing or newly spawned collector child-process PID integer.
sub _start_loop_locked {
    my ( $self, $job ) = @_;
    my $interval = $self->_effective_interval_seconds($job);
    my $configured_interval = defined $job->{interval} && $job->{interval} =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/ && $job->{interval} > 0 && $job->{interval} - $job->{interval} == 0 ? $job->{interval} + 0 : 30;
    my $name = $job->{name} || die 'Collector job missing name';
    my $schedule_mode = $self->_schedule_mode($job);
    die "Collector '$name' uses manual schedule and should be run on demand" if $schedule_mode eq 'manual';
    if ( $schedule_mode eq 'cron' ) {
        my ( undef, $cron_error ) = _parse_cron_expression( $job->{cron} );
        die "Collector '$name' has invalid cron expression: $cron_error\n" if $cron_error;
    }

    # DD-737: a collector with neither 'command' nor 'code' used to be launched
    # into a loop anyway, which then died on its very first tick inside
    # _collector_source and every tick after that, forever, without ever
    # disabling itself - observed on a real machine as hundreds of unreaped
    # zombie loop-worker processes from one permanently misconfigured
    # collector. _collector_source already performs exactly the check this
    # needs; running it here, before any pidfile or child-process launch, turns a doomed
    # loop into an immediate, visible failure instead.
    $self->_collector_source($job);

    my $pidfile = $self->_pidfile($name);
    my $title   = $self->_process_title($name);

    # Issue 733 REFUSE-AND-REPORT (Michael's ruling, 2 Jan 2027):
    # a start that finds a live record in its own namespace that
    # it cannot prove is its own refuses loudly and spawns
    # nothing over it. The gate runs before adoption and before
    # any cleanup, so a refused record stands byte-identical.
    $self->{_start_refusal} = undef;
    if ( my $refusal = $self->_loop_start_refusal( $name, $pidfile, $title ) ) {
        $self->{_start_refusal} = $refusal;
        warn "$refusal\n";
        return undef;
    }

    my $adopted_pid = $self->_adopt_existing_loop_if_running(
        pidfile       => $pidfile,
        name          => $name,
        title         => $title,
        interval      => $interval,
        schedule_mode => $schedule_mode,
    );
    return $adopted_pid if defined $adopted_pid;

    my $started_pid = $self->_start_windows_loop_process(
        configured_interval => $configured_interval,
        interval            => $interval,
        job                 => $job,
        name                => $name,
        schedule_mode       => $schedule_mode,
        title               => $title,
    );
    $self->{_spawned_loop_pid}{$name} = $started_pid
      if defined $started_pid && $started_pid =~ /\A[1-9][0-9]*\z/;
    return $started_pid;
}

# _adopt_existing_loop_if_running(%args)
# Checks whether a collector loop is already running for this name and, if
# so, adopts it - rewriting its recorded state (and repairing a missing or
# stale pidfile) rather than letting start_loop spawn a duplicate process. Runs before
# any child-process launch, so it carries none of start_loop's process-start timing risk.
# Input: pidfile path, collector name, process title, effective interval,
# and schedule mode.
# Output: the adopted PID if a genuinely running loop was found and adopted;
# undef if start_loop should proceed to spawn a fresh loop process.
sub _adopt_existing_loop_if_running {
    my ( $self, %args ) = @_;
    my ( $pidfile, $name, $title, $interval, $schedule_mode )
      = @args{qw(pidfile name title interval schedule_mode)};

    # The pidfile is a RECORD of what is running, not the authority on it. Asking
    # only the file is what let 27 supervisor loops accumulate for a collector
    # declared singleton: once the file was gone - a crash before the write, a
    # cleanup, a /tmp sweep - every start launched another loop that nothing could
    # see, stop or count, and each one went on spawning work every interval.
    #
    # So if the record is missing, empty, or names no proven managed loop, ask
    # the process table before spawning, then consult the parent's state record
    # if process-title matching has not caught a newly started child yet. An
    # existing loop is adopted and its record rewritten, which also repairs a
    # stale pidfile.
    my $existing = -f $pidfile ? do { my $recorded = slurp_file($pidfile); chomp $recorded; $recorded } : undef;
    if (!$existing) {
        $existing = $self->_find_running_loop($name);
        if (!$existing) {
            # The launcher records the spawned process PID and its intended title before
            # returning from start_loop. A concurrent start can therefore see a
            # valid state record while the child is still adopting that title,
            # which makes process-table matching temporarily miss it. Consult
            # that launcher-written state before deciding to spawn another loop.
            # loop_state dies on a state file that stays empty or torn (a
            # write caught half way, a crash mid-write). That is no record
            # of a running loop, so it must mean "nothing to adopt" and let
            # start_loop spawn, not make the start itself die.
            my $state = eval { $self->loop_state($name) };
            my $state_pid = ref($state) eq 'HASH' ? $state->{pid} : undef;
            $existing = $state_pid
              if defined $state_pid
              && "$state_pid" =~ /\A[1-9][0-9]*\z/
              && $self->_state_confirms_managed_loop( $name, $state_pid );
        }
    }

    # A positive pidfile value may be stale. Before removing either record,
    # retry process-table and committed-state discovery so a proven successor
    # can be adopted rather than duplicated.
    if ( $existing
        && !$self->_is_managed_loop( $existing, $name )
        && !$self->_state_confirms_managed_loop( $name, $existing ) )
    {
        my $successor = $self->_find_running_loop($name);
        if ( !$successor ) {
            my $state = eval { $self->loop_state($name) };
            my $state_pid = ref $state eq 'HASH' ? $state->{pid} : undef;
            $successor = $state_pid
              if defined $state_pid
              && "$state_pid" =~ /\A[1-9][0-9]*\z/
              && $self->_state_confirms_managed_loop( $name, $state_pid );
        }
        $existing = $successor if $successor;
    }

    # Truthy rather than merely defined, and that is the guarantee the line above
    # already gives: an empty or zero pidfile leaves $existing false, and that case
    # is replaced by process-table and state discovery, each of which returns a
    # live pid or undef. So a false-but-defined $existing cannot arrive here.
    #
    # This read `defined $existing` with a further `$pid &&` inside, and that inner
    # test was the last genuinely uncovered condition in lib (DD-532): unreachable
    # by construction, while looking reachable enough that three rounds of theories
    # were spent on an unrelated line before anyone read the per-outcome counts.
    # Deleting the dead test beats annotating it - the guarantee is now stated once,
    # where it actually holds, rather than re-checked where it cannot fail.
    if ($existing) {
        my $pid = $existing;
        # Recognize an already-running managed loop by its recorded state as
        # well as by proc/ps identity, so the supervisor's start_loop does not
        # create a DUPLICATE loop when it races the fresh loop before that loop
        # has set its process title.
        # Issue 733: a proven holder that is dead but unreaped (proc
        # state Z) is not adopted - kill(0) succeeds on the corpse and
        # both proof readers still read proven on it, so the judgement
        # seam here must exclude it explicitly; the dead record then
        # falls to the cleanup below and start_loop spawns a fresh
        # generation over it (December rule 4).
        if ( !$self->_pid_is_zombie($pid) && ( $self->_is_managed_loop( $pid, $name ) || $self->_state_confirms_managed_loop( $name, $pid ) ) ) {
            my %identity = $self->_loop_identity_fields($pid);
            my $token = $identity{startticks} // $identity{starttime};
            if ( !defined $token || $token eq '' ) {
                warn "Collector loop $pid for '$name' has no readable start token; no record will be published, proceeding without a record\n";
                return $pid;
            }
            if ( !$self->_is_managed_loop( $pid, $name )
                && !$self->_state_confirms_managed_loop( $name, $pid ) ) {
                return undef;
            }
            $self->_write_loop_state(
                $name,
                {
                    pid          => $pid,
                    name         => $name,
                    process_name => $title,
                    interval     => $interval,
                    schedule     => $schedule_mode,
                    status       => 'running',
                    heartbeat_at => _now_iso8601( tz => "local" ),
                    %identity,
                }
            );

            # Repair a missing or stale record, AFTER the state and never before:
            # running_loops keys on the pidfile and identifies the pid from the
            # recorded state, so a pidfile existing without one is exactly the
            # window DD-488 closed. Adopting a loop found in the process table and
            # leaving its pidfile absent would fix the duplicate while leaving the
            # collector invisible to stop and to status, which both key off that
            # file - one missing record causing two more symptoms.
            #
            # Route this repair through FileRegistry so buffered write and
            # close failures are reported and the prior pidfile remains intact.
            my $pidfile_matches = -f $pidfile && eval {
                my $recorded = slurp_file($pidfile);
                chomp $recorded;
                defined $recorded && $recorded =~ /\A\d+\z/ && $recorded == $pid;
            };
            if ( !$pidfile_matches ) {
                $self->{files}->write( $pidfile, $pid );
            }
            return $pid;
        }
        my $cleanup_state = eval { $self->loop_state($name) };
        if ($@) {
            my $error = $@ || 'unknown loop-state read error';
            chomp $error;
            warn "d2: cannot read collector '$name' loop state during stale-start cleanup; preserving its files: $error\n";
            return undef;
        }
        $self->_cleanup_loop_files( $name, $cleanup_state );
    }

    return undef;
}

# last_start_refusal()
# Issue 733: the refusal message the most recent start_loop on
# this runner refused with, or undef when it did not refuse. The
# watchdog reads it to write the blocked outcome a refusal
# demands instead of a restart verdict.
# Input: none.
# Output: refusal message string or undef.
sub last_start_refusal {
    my ($self) = @_;
    return $self->{_start_refusal};
}

# _loop_refusal_message($name, $pid, $pidfile, $statefile, $shape)
# Issue 733: the one refusal text for the loop road. It names
# the record found - the held pid, the collector namespace, what
# proof failed, in the product's prove-centred vocabulary - and
# the remedy tied to the found record: its own file paths and
# the clear instruction governing them.
# Input: collector name, held pid, pidfile path, state file
# path, and the record shape word ('record' or 'worker').
# Output: refusal message string.
sub _loop_refusal_message {
    my ( $self, $name, $pid, $pidfile, $statefile, $shape ) = @_;
    return sprintf
      "d2: refusing to start collector '%s': live %s pid %d stands in this collector's record (pidfile %s, state record %s) and no proof proves it is this runtime's own loop - the record is unproven, the recorded start token cannot prove the holder, and identity proof does not prove the holder managed by this runtime. Nothing was spawned over it and its record files were left unchanged. To clear it, stop pid %d and remove the record files %s and %s, then start the collector again",
      $name, $shape, $pid, $pidfile, $statefile, $pid, $pidfile, $statefile;
}

# _find_unproven_loop_by_title($name, $title)
# Issue 733: the discovery census for the start gate. A loop
# whose record files are lost at steady state is invisible to
# every proof road (its own $0 assignment has overwritten the
# environ and cmdline the proof readers judge), so the gate
# asks the process table by exact title, the candidacy the
# identity principle allows: discovery alone never proves
# identity, so a live title holder this runtime cannot prove
# its own is refused and named, never spawned over and never
# adopted from discovery alone.
# Input: collector name and process title strings.
# Output: a live unproven pid carrying the title, or undef.
sub _find_unproven_loop_by_title {
    my ( $self, $name, $title ) = @_;
    opendir my $dh, $PROCFS_ROOT or return;
    my @candidates = sort { $a <=> $b } grep { /\A[0-9]+\z/ } readdir $dh;
    closedir $dh;
    for my $pid (@candidates) {
        next if $pid == $$;
        next if !$self->_pid_live_for_start($pid);
        next if !$self->_same_pid_namespace($pid);
        my $cmdline = $self->_read_proc_file("$PROCFS_ROOT/$pid/cmdline");
        next if !defined $cmdline || $cmdline eq '';
        my $running = $self->_read_process_title($pid);
        next if !defined $running || $running ne $title;
        next
          if $self->_is_managed_loop( $pid, $name )
          || $self->_state_confirms_managed_loop( $name, $pid );
        return $pid + 0;
    }
    return;
}

# _loop_start_refusal($name, $pidfile, $title)
# Issue 733 REFUSE-AND-REPORT gate for the loop road, judged
# before adoption and before any cleanup or spawn:
# - a live pid named by the pidfile or the state record that
#   identity proof cannot prove is this runtime's own loop
#   refuses, naming the record;
# - a dead loop's live recorded worker refuses the same way
#   (December rule 5: the worker is asked before any spawn);
# - a live loop discovered by title census with its record
#   lost refuses, naming the found pid;
# - a torn state record with nobody discoverable warns loud
#   and lets the start proceed (December rule 4: torn-nobody
#   spawns loud, it does not brick the start).
# A proven holder never refuses: adoption is its road. A dead
# or zombie holder never refuses: the dead-record road is its
# road. The gate writes nothing.
# Input: collector name, pidfile path and process title.
# Output: refusal message string, or undef when the start may
# proceed.
sub _loop_start_refusal {
    my ( $self, $name, $pidfile, $title ) = @_;
    my $statefile = $self->_statefile($name);

    my $pidfile_pid;
    if ( -f $pidfile ) {
        my $recorded = eval { slurp_file($pidfile) };
        if ( defined $recorded ) {
            chomp $recorded;
            $pidfile_pid = $recorded
              if defined $recorded && $recorded =~ /\A[1-9][0-9]*\z/;
        }
    }

    my $state;
    my $torn = 0;
    if ( -f $statefile ) {
        $state = eval { $self->loop_state($name) };
        $torn = 1 if $@;
    }
    my $state_hash = ref($state) eq 'HASH' ? $state : undef;

    my %seen;
    my @candidates;
    for my $pid ( $pidfile_pid, $state_hash ? $state_hash->{pid} : undef ) {
        next if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/ || $seen{$pid}++;
        push @candidates, $pid + 0;
    }
    # A proven candidate takes the adoption road, never the
    # refusal: a stale pidfile beside a proven successor in the
    # state record is the race adoption already sorts out.
    for my $pid (@candidates) {
        next if !$self->_pid_live_for_start($pid);
        return undef
          if $self->_is_managed_loop( $pid, $name )
          || $self->_state_confirms_managed_loop( $name, $pid );
    }
    for my $pid (@candidates) {
        next if !$self->_pid_live_for_start($pid);
        # A record naming the starting process itself is stale
        # by construction: this process is the starter, not a
        # loop for this collector, so the named pid is proven
        # not to hold the seat - the ordinary road replaces the
        # record (the issue 479 stale-pidfile road).
        next if $pid == $$;
        return $self->_loop_refusal_message( $name, $pid, $pidfile, $statefile, 'record' );
    }

    # The worker ask: the recorded loop pid is not live, but the
    # record names live workers. A live worker this runtime
    # cannot prove blocks the spawn and keeps its record.
    my $loop_pid_live = grep { $self->_pid_live_for_start($_) } @candidates;
    if ( $state_hash && !$loop_pid_live ) {
        for my $worker ( $self->_state_active_worker_pids($name) ) {
            next if !$self->_pid_live_for_start($worker);
            return $self->_loop_refusal_message( $name, $worker, $pidfile, $statefile, 'worker' );
        }
    }

    # The record-lost census: no live record candidate stands,
    # so ask the process table before any spawn.
    if ( my $found = $self->_find_unproven_loop_by_title( $name, $title ) ) {
        return $self->_loop_refusal_message( $name, $found, $pidfile, $statefile, 'record' );
    }

    # This runner's own spawn ledger is the last discovery road
    # for a generation whose record files were lost after this
    # process started it. The ledger names only the pid this
    # runner spawned for this collector; it is not identity
    # proof, so a spawned pid that is still live for a start
    # (it answers kill(0) and is not a dead-but-unreaped corpse,
    # judged by _pid_live_for_start like every other seam in
    # this gate) and cannot be proven through any record or
    # census road is refused and named, never duplicated. Once
    # the spawned pid is dead or stands as a corpse, the ledger
    # entry is stale and clears, and the dead-record road
    # proceeds to a fresh generation.
    if ( my $spawned = $self->{_spawned_loop_pid}{$name} ) {
        if ( $self->_pid_live_for_start($spawned) ) {
            return $self->_loop_refusal_message( $name, $spawned, $pidfile, $statefile, 'record' );
        }
        delete $self->{_spawned_loop_pid}{$name};
    }

    if ($torn) {
        warn "d2: collector '$name' loop state record $statefile is torn or unreadable; "
          . "a whole census discovered no live loop for '$name', so a fresh loop will be started and the torn record replaced\n";
    }
    return undef;
}


# _start_windows_loop_process(%args)
# Launches one detached collector loop helper through the native GoRoutine
# process API on every supported operating system.
# Input: collector job hash, collector name, title, effective interval,
# configured interval, and schedule mode.
# Output: detached loop pid integer.
sub _start_windows_loop_process {
    my ( $self, %args ) = @_;
    my $job                 = $args{job}                 || die 'Missing collector job';
    my $name                = $args{name}                || die 'Missing collector name';
    return $self->_with_loop_publication_lock( $name, sub {
        my ( $marker_fh, $marker_path ) = tempfile(
            'loop-publication-XXXXXXXX',
            DIR    => $self->{paths}->collector_dir($name),
            UNLINK => 0,
        );
        close $marker_fh or do {
            my $error = "$!";
            unlink $marker_path if -e $marker_path;
            die "Unable to close collector publication marker $marker_path: $error\n";
        };
        my $pid;
        my $ok = eval {
            $pid = $self->_start_windows_loop_process_locked(
                %args, publication_marker => $marker_path );
            1;
        };
        my $error = $@;
        if ( !$ok ) {
            my $remove_error;
            if ( -e $marker_path && !unlink $marker_path ) {
                $remove_error = "$!";
            }
            chomp $error;
            die "Unable to start collector '$name': $error"
              . ( defined $remove_error
                  ? "; unable to remove publication marker $marker_path: $remove_error"
                  : '' ) . "\n";
        }
        my $decision = -f $marker_path ? slurp_file($marker_path) : undef;
        if ( !defined $decision || $decision ne "tokenless\n" ) {
            if ( -e $marker_path && !unlink $marker_path ) {
                warn "Unable to remove collector publication marker $marker_path: $!\n";
            }
        }
        return $pid;
    } );
}

# _start_windows_loop_process_locked(%args)
# Starts a detached loop while the per-collector publication lock is held.
# Input: collector job, name, title, intervals, schedule mode and marker path.
# Output: detached loop pid integer.
sub _start_windows_loop_process_locked {
    my ( $self, %args ) = @_;
    my $job                 = $args{job}                 || die 'Missing collector job';
    my $name                = $args{name}                || die 'Missing collector name';
    my $publication_marker  = $args{publication_marker} || die 'Missing collector publication marker';
    my $title               = $args{title};
    $title = $self->_process_title($name) if !$title;
    my $interval            = defined $args{interval} ? $args{interval} : 30;
    my $configured_interval = defined $args{configured_interval} ? $args{configured_interval} : 30;
    my $schedule_mode       = $args{schedule_mode}       || 'interval';
    my $pidfile             = $self->_pidfile($name);

    # Item 66: the stored job records only what the job itself
    # configures. The resolved interval default (30) is a runtime
    # figure - it lives in the loop state, not in the job - so a
    # cron job must not gain an interval here, and a stamped one is
    # dropped again whenever the resolved mode is cron (the mode
    # _schedule_mode resolves, where cron beats interval). An
    # interval job keeps its own configured value untouched.
    my %stored_job = %{$job};
    if ( $schedule_mode eq 'cron' ) {
        delete $stored_job{interval};
    }
    elsif ( defined $stored_job{interval} ) {
        $stored_job{interval} = defined $stored_job{interval} && $stored_job{interval} =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/ && $stored_job{interval} > 0 && $stored_job{interval} - $stored_job{interval} == 0 ? $stored_job{interval} + 0 : 30;
    }
    $stored_job{schedule} = $schedule_mode;
    $self->{collectors}->write_job( $name, \%stored_job );

    my @command = $self->_windows_background_loop_command($name);
    # The loop's identity marker travels in the INITIAL environ, not in a
    # post-exec $ENV assignment: the kernel environ block is fixed at exec,
    # so a variable assigned after startup is invisible to /proc readers on
    # every platform. The marker is what identifies the loop where its $0
    # title cannot be observed (Windows, and qemu user-mode emulation, where
    # the guest's $0 write never reaches the host's /proc). Workers are NOT
    # given it: _run_loop_child deletes it from %ENV before spawning any,
    # so a worker can never be mistaken for its supervisor by this test.
    # The runtime marker travels the same way: it is the environ-visible
    # runtime identity, and the finder scopes its title and marker branches
    # through it, so a loop from another runtime is never adopted.
    #
    # The markers are localized into this process's %ENV for the spawn call
    # itself, not only passed in the env option: the GoRoutine wrapper
    # honours that option on Windows (it merges the overrides into the
    # parent environ for the spawn), but on POSIX the native spawn passes
    # the parent environ verbatim and never reads the option, so the
    # markers would never reach the child's initial environ there. The
    # localization ends when this block exits, so the markers never leak
    # into this process's own environment - and the loop child deletes
    # them from its %ENV before spawning workers, while its /proc environ
    # block (the initial one) still shows them.
    my $runtime_key = $self->_runtime_state_key;
    my $pid;
    {
        local $ENV{DEVELOPER_DASHBOARD_LOOP_NAME}    = $name;
        local $ENV{DEVELOPER_DASHBOARD_LOOP_RUNTIME} = $runtime_key;
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $self->{paths}->state_root;
        local $ENV{DEVELOPER_DASHBOARD_LOOP_WAIT_FOR_PUBLICATION} = 1;
        local $ENV{DEVELOPER_DASHBOARD_LOOP_PUBLICATION_MARKER} = $publication_marker;
        $pid = $self->_spawn_windows_background_command( @command, { env => { DEVELOPER_DASHBOARD_LOOP_NAME => $name, DEVELOPER_DASHBOARD_LOOP_RUNTIME => $runtime_key, DEVELOPER_DASHBOARD_RUNTIME_ROOT => $self->{paths}->state_root, DEVELOPER_DASHBOARD_LOOP_WAIT_FOR_PUBLICATION => 1, DEVELOPER_DASHBOARD_LOOP_PUBLICATION_MARKER => $publication_marker } } );
    }
    die "Unable to launch collector '$name' on Windows\n" if !$pid;

    my %identity = $self->_loop_identity_fields($pid);
    my $token = $identity{startticks} // $identity{starttime};
    if ( !defined $token || $token eq '' ) {
        warn "Collector loop $pid for '$name' has no readable start token; no record will be published, proceeding without a record\n";
        $self->{files}->write( $publication_marker, "tokenless\n" );
        return $pid;
    }
    my %verified_identity = $self->_loop_identity_fields($pid);
    my $verified_token = $verified_identity{startticks} // $verified_identity{starttime};
    if ( !defined $verified_token || $verified_token eq '' ) {
        warn "Collector loop $pid for '$name' lost its readable start token; no record will be published, proceeding without a record\n";
        $self->{files}->write( $publication_marker, "tokenless\n" );
        return $pid;
    }
    my $generation_matches = _tokens_exact(
        { ticks => $identity{startticks}, started => $identity{starttime} },
        { ticks => $verified_identity{startticks}, started => $verified_identity{starttime} },
    );
    die "Collector loop $pid identity changed before publication; refusing to claim a replacement generation\n"
      if !$generation_matches;
    for my $key (qw(runtime home kind)) {
        next if !defined $identity{$key} && !defined $verified_identity{$key};
        die "Collector loop $pid identity changed before publication; refusing to claim a replacement generation\n"
          if !defined $identity{$key} || !defined $verified_identity{$key}
          || "$identity{$key}" ne "$verified_identity{$key}";
    }

    my $state_written = eval {
        $self->_write_loop_state(
            $name,
            {
            pid          => $pid,
            name         => $name,
            process_name => $title,
            command      => $job->{command},
            cwd          => $job->{cwd},
            interval     => $interval,
            ( $interval != $configured_interval ? ( configured_interval => $configured_interval ) : () ),
            schedule     => $schedule_mode,
            status       => 'starting',
            started_at   => _now_iso8601( tz => "local" ),
            heartbeat_at => _now_iso8601( tz => "local" ),

            # Issue 479: the loop record carries the spawn's
            # start token and scope; the old generation's
            # token never rides the merge into this one.
            startticks => undef,
            starttime  => undef,
                %identity,
            }
        );
        1;
    };
    if ( !$state_written ) {
        my $publish_error = $@ || 'unknown collector loop state publication failure';
        chomp $publish_error;
        my $cleanup = $self->_terminate_spawned_loop_process( $pid, \%identity );
        die "Unable to publish collector loop state for spawned process $pid: $publish_error"
          . ( $cleanup
              ? '; spawned process teardown completed'
              : '; spawned process teardown could not be proven complete' ) . "\n";
    }
    $self->{files}->write( $pidfile, $pid );
    return $pid;
}

# _terminate_spawned_loop_process($pid, $identity)
# Ends a newly spawned loop only while its captured start token still names
# the live holder. It is used when the state record cannot be published, so a
# loop is never left alive without a record. A changed or unreadable token
# refuses every signal.
# Input: spawned pid integer and its captured identity hash reference.
# Output: true when the exact spawned generation exited; false otherwise.
sub _terminate_spawned_loop_process {
    my ( $self, $pid, $identity ) = @_;
    return 0 if ref($identity) ne 'HASH';
    my %token;
    $token{ticks} = $identity->{startticks} if defined $identity->{startticks};
    $token{started} = $identity->{starttime} if defined $identity->{starttime};
    return 0 if !%token;
    my $proof = { kind => 'collector-spawn', pid => $pid, token => \%token };
    return 0 if !$self->_signal_proven( 'TERM', $pid, $proof );
    my $deadline = time() + 1;
    while ( time() < $deadline ) {
        return 1 if $self->_reap_child_process($pid);
        sleep 0.05;
    }
    $self->_signal_proven( 'KILL', $pid, $proof );
    $deadline = time() + 1;
    while ( time() < $deadline ) {
        return 1 if $self->_reap_child_process($pid);
        sleep 0.05;
    }
    return $self->_reap_child_process($pid) ? 1 : 0;
}

# _run_loop_child(%args)
# Runs the managed collector child loop, including daemon setup and loop work.
# Input: collector job, name, process title, interval, schedule mode, and optional daemonize/single_tick flags.
# Output: true value for test mode or never returns in normal daemon mode.
sub _run_loop_child {
    my ( $self, %args ) = @_;
    my $job           = $args{job}           || die 'Missing collector job';
    my $name          = $args{name}          || die 'Missing collector name';
    my $title         = $args{title};
    $title = $self->_process_title($name) if !$title;
    # Issue 584: the loop normalises its own interval through
    # the _effective_interval_seconds rule, before daemonizing.
    # Zero, negative, non-numeric or undefined falls back to
    # thirty seconds; the anchored first due time is now, so
    # single_tick still ticks at once and returns.
    my $interval = defined $args{interval} && $args{interval} =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/ && $args{interval} > 0 && $args{interval} - $args{interval} == 0
      ? $args{interval} + 0
      : 30;
    my $configured_interval = defined $job->{interval}
      ? ( $job->{interval} =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/ && $job->{interval} - $job->{interval} == 0 ? $job->{interval} + 0 : undef )
      : 30;
    my $schedule_mode = $args{schedule_mode} || 'interval';
    my $daemonize     = exists $args{daemonize} ? $args{daemonize} : 1;
    my $single_tick   = $args{single_tick} ? 1 : 0;

    my $wait_for_publication = delete $ENV{DEVELOPER_DASHBOARD_LOOP_WAIT_FOR_PUBLICATION};
    my $publication_marker = delete $ENV{DEVELOPER_DASHBOARD_LOOP_PUBLICATION_MARKER};
    $self->_await_loop_publication( $name, $publication_marker )
      if defined $wait_for_publication && $wait_for_publication eq '1';

    $self->_scrub_coverage_environment;

    if ($daemonize) {
        $self->_detach_process_session;
        open STDIN, '<', File::Spec->devnull() or die $!;
        open STDOUT, '>>', $self->{files}->collector_log or die $!;
        open STDERR, '>>', $self->{files}->collector_log or die $!;
        $self->_close_inherited_fds( close_ipc => 1 );
    }

    # The identity marker is NOT assigned here any more. It arrives in the
    # child's INITIAL environ (see _start_windows_loop_process): the kernel
    # environ block is fixed at exec, so a post-exec $ENV assignment is
    # invisible to /proc readers and the marker was a dead recognition path.
    # It is deleted from %ENV instead, before any worker is spawned, so a
    # worker forked from this loop cannot inherit it and be mistaken for a
    # second supervisor by the marker test. The loop's own /proc environ
    # block still shows it - that block is the initial one, unaffected by
    # this delete. The runtime marker is deleted the same way, so a worker
    # never carries this runtime's identity either.
    delete $ENV{DEVELOPER_DASHBOARD_LOOP_NAME};
    delete $ENV{DEVELOPER_DASHBOARD_LOOP_RUNTIME};
    $ENV{DEVELOPER_DASHBOARD_LOOP_STATUS} = 'running';
    $0 = $title;
    local $SIGNAL_RUNNER    = $self;
    local $SIGNAL_LOOP_NAME = $name;
    my %active_workers;
    local $SIGNAL_LOOP_WORKERS = \%active_workers;
    local $SIG{CHLD} = sub {
        return if !$SIGNAL_RUNNER || ref($SIGNAL_LOOP_WORKERS) ne 'HASH';
        $SIGNAL_RUNNER->_reap_finished_loop_workers($SIGNAL_LOOP_WORKERS);
        return;
    };
    local $SIG{TERM} = \&_signal_stop;
    local $SIG{INT}  = \&_signal_stop;
    local $SIG{HUP}  = \&_signal_stop;
    my ( $execution_mode, $max_parallel ) = $self->_collector_execution_policy($job);

    # The process this loop's lifetime is tied to, when the starter opted
    # in through DEVELOPER_DASHBOARD_LIFETIME_PID, how many polls in a
    # row it has been seen dead, and how long the loop has slept since
    # the last poll. Undef pid when the starter did not opt in, which is
    # every ordinary user: the sleep below then never polls anything.
    my $lifetime_owner = { pid => $self->_lifetime_owner_pid, dead_polls => 0, slept => 0 };

    # Item 66 part 2: the loop seeds its own started_at. The spawning
    # parent's seed is written once by another process, and the loop's
    # later state writes only carry it forward through the
    # _write_loop_state merge, so a state file lost or torn while the
    # loop lives came back without it and the collector list Uptime
    # fell back to '-' for a running loop. The loop therefore keeps
    # the moment it began and restores that moment on any tick whose
    # recorded state has lost it; a recorded started_at (the parent's
    # seed, or a value a later writer set) is preserved exactly as
    # read, never overwritten by the loop's own. The choice is
    # settled again at write time: a tick whose started_at came
    # from the recorded state passes the loop's seed with its
    # write as the fallback, so a state file lost or torn between
    # the tick's read and its write is recreated holding the seed
    # (the loop's real age), while a record still standing keeps
    # its recorded value exactly.
    my $loop_started_at = _now_iso8601( tz => "local" );

    # Issue 464: an interval loop's ticks are anchored to an
    # absolute schedule - due times at the loop's start plus k
    # times the interval - instead of a relative sleep of the
    # full interval after each tick's work, counted down by
    # nominal slice lengths. On a loaded host every relative
    # slice overshoots and the overshoot is invisible, so the
    # cadence stretches permanently and silently. Here the loop
    # sleeps only the time left to the next due time, a wake
    # past a due time ticks at once, due times missed entirely
    # are skipped rather than burst, and each fired tick's
    # lateness is carried in the loop state as last_tick_slip_ms
    # beside the ticks_due and ticks_fired counts, so a degraded
    # cadence is a measured fact in the run. The anchor and
    # every comparison read a monotonic clock
    # (CLOCK_MONOTONIC), never the wall clock: a wall step - an
    # NTP correction, a stepped rig clock - would otherwise
    # stretch every due time by the step while the recorded
    # slip read zero, the same invisible stretch from a second
    # cause. The state's started_at and heartbeat fields keep
    # the wall clock exactly as they are.
    my $next_due          = Time::HiRes::clock_gettime( Time::HiRes::CLOCK_MONOTONIC() );
    my $ticks_due         = 0;
    my $ticks_fired       = 0;
    my $last_tick_slip_ms;

    while (1) {
        $self->_reap_finished_loop_workers( \%active_workers );
        my $recorded_state = eval { $self->loop_state($name) };
        $recorded_state = {} if ref($recorded_state) ne 'HASH';
        my $started_at = $recorded_state->{started_at} || $loop_started_at;
        my $started_at_fallback = $recorded_state->{started_at}
          ? $loop_started_at
          : undef;
        my $cycle_now = Time::HiRes::clock_gettime( Time::HiRes::CLOCK_MONOTONIC() );
        my $cycle_slip_ms;
        if ( $schedule_mode eq 'interval' && $cycle_now >= $next_due ) {
            $cycle_slip_ms = int( ( $cycle_now - $next_due ) * 1000 + 0.5 );

            # Count every due time the skip passes, not one per
            # cycle: ticks_due names the beats the schedule owed,
            # however many a long stall swallowed at once. The
            # count is arithmetic, never a loop over the beats
            # (issues 479 and 584): a tiny interval after a stall
            # owes beats by the million, and a non-positive
            # interval - the direct entry tests drive, real
            # starts floor it - never advances a due time at all,
            # so the loop form spun forever before the first
            # state write. A non-positive interval counts the one
            # beat standing and re-anchors to now, so a single
            # tick ticks once and returns, with no sleep invented
            # for it. Inside the positive guard the epsilon
            # covers float representation only (about 1e-12 on
            # the ratio), never a beat still microseconds from
            # its deadline.
            if ( $interval > 0 ) {
                my $ratio = ( $cycle_now - $next_due ) / $interval;
                if ( $ratio - $ratio != 0 ) {

                    # A tiny finite interval overflows the ratio:
                    # cap the count and re-anchor, never Inf.
                    $ticks_due += 1000000000000000;
                    $next_due = $cycle_now + $interval;
                }
                else {
                    my $beats = int( $ratio + 0.0000000001 ) + 1;
                    $ticks_due += $beats;
                    $next_due  += $beats * $interval;
                }
            }
            else {
                $ticks_due++;
                $next_due = $cycle_now;
            }
        }
        $self->_write_loop_state(
            $name,
            {
                pid          => $$,
                name         => $name,
                process_name => $title,
                command      => $job->{command},
                cwd          => $job->{cwd},
                interval     => $interval,
                ( defined $configured_interval && $interval != $configured_interval ? ( configured_interval => $configured_interval ) : () ),
                schedule     => $schedule_mode,
                status       => 'running',
                mode         => $execution_mode,
                multiple     => $max_parallel,
                active_runs  => scalar keys %active_workers,
                active_worker_pids => [ $self->_active_worker_pids( \%active_workers ) ],
                active_worker_tokens => $self->_active_worker_tokens( \%active_workers ),
                started_at   => $started_at,
                ( defined $started_at_fallback ? ( _started_at_fallback => $started_at_fallback ) : () ),
                heartbeat_at => _now_iso8601( tz => "local" ),
                ( $schedule_mode eq 'interval' ? (
                    ticks_due   => $ticks_due,
                    ticks_fired => $ticks_fired,
                    ( defined $last_tick_slip_ms ? ( last_tick_slip_ms => $last_tick_slip_ms ) : () ),
                ) : () ),
            }
        );
        my $due = $self->_job_is_due( $job, $name );
        if ( $schedule_mode eq 'interval' ) {

            # An interval job is due only when its anchored due
            # time has been reached; _job_is_due alone would
            # fire on every cycle.
            $due = defined $cycle_slip_ms ? 1 : 0;
        }
        if ( $due && scalar( keys %active_workers ) < $max_parallel ) {
            my $worker_pid = eval { $self->_start_loop_worker( $job, $name, $title ) };
            if ($@) {
                my $error = "$@";
                my $message = sprintf "[%s][%s] %s\n", _now_iso8601( tz => "local" ), $name, $error;
                $self->{files}->append( 'collector_log', $message );
                $self->{collectors}->append_log_entry(
                    $name,
                    happened_at => _now_iso8601( tz => "local" ),
                    error       => $error,
                    source      => 'loop error',
                );
                $self->_write_loop_state(
                    $name,
                    {
                        pid          => $$,
                        name         => $name,
                        process_name => $title,
                        command      => $job->{command},
                        cwd          => $job->{cwd},
                        interval     => $interval,
                        ( defined $configured_interval && $interval != $configured_interval ? ( configured_interval => $configured_interval ) : () ),
                        schedule     => $schedule_mode,
                        status       => 'error',
                        mode         => $execution_mode,
                        multiple     => $max_parallel,
                        active_runs  => scalar keys %active_workers,
                        active_worker_pids => [ $self->_active_worker_pids( \%active_workers ) ],
                        active_worker_tokens => $self->_active_worker_tokens( \%active_workers ),
                        started_at   => $started_at,
                        ( defined $started_at_fallback ? ( _started_at_fallback => $started_at_fallback ) : () ),
                        heartbeat_at => _now_iso8601( tz => "local" ),
                        error        => $error,
                    }
                );
            }
            elsif ($worker_pid) {
                # Issue 479: the spawn's start token, captured
                # by the spawner and recorded beside the pid, is
                # the worker's runtime-scoped record: a recycled
                # number, even in a neighbour's same-named
                # worker, never carries it. A failed read keeps
                # the bare pid, which then stands only on its
                # scoped title or environ, never on the record.
                $active_workers{$worker_pid} =
                  eval { $self->_loop_start_token($worker_pid) } || 1;
                if ( $schedule_mode eq 'interval' ) {
                    $ticks_fired++;
                    $last_tick_slip_ms = $cycle_slip_ms if defined $cycle_slip_ms;
                }
                $self->_write_loop_state(
                    $name,
                    {
                        active_runs        => scalar keys %active_workers,
                        active_worker_pids => [ $self->_active_worker_pids( \%active_workers ) ],
                        active_worker_tokens => $self->_active_worker_tokens( \%active_workers ),
                        ( $schedule_mode eq 'interval' ? (
                            ticks_due   => $ticks_due,
                            ticks_fired => $ticks_fired,
                            ( defined $last_tick_slip_ms ? ( last_tick_slip_ms => $last_tick_slip_ms ) : () ),
                        ) : () ),
                    }
                );
            }
        }
        # Issue 584: single_tick returns after its tick, never
        # sleeping out the normalised interval first.
        if ($single_tick) {
            $self->_settle_single_tick_workers( \%active_workers );
            return 1;
        }
        if ( $schedule_mode eq 'interval' ) {

            # Sleep only the time the anchored schedule has
            # left, never a further full interval: a wake past
            # the due time reaches the next cycle at once, and
            # that cycle ticks immediately instead of sleeping
            # again.
            my $until_due = $next_due - Time::HiRes::clock_gettime( Time::HiRes::CLOCK_MONOTONIC() );
            $self->_sleep_until_next_tick(
                interval       => $until_due > 0 ? $until_due : 0,
                active_workers => \%active_workers,
                name           => $name,
                lifetime_owner => $lifetime_owner,
            );
        }
        else {
            $self->_sleep_until_next_tick(
                interval       => $schedule_mode eq 'cron' ? 1 : $interval,
                active_workers => \%active_workers,
                name           => $name,
                lifetime_owner => $lifetime_owner,
            );
        }
    }
}

# _collector_execution_policy($job)
# Normalizes one collector loop execution policy from config, defaulting to
# singleton mode and a bounded multiple-run limit when requested.
# Input: collector job hash reference.
# Output: execution mode string and maximum parallel run count integer.
sub _collector_execution_policy {
    my ( $self, $job ) = @_;
    $job ||= {};
    my $mode = defined $job->{mode} && $job->{mode} ne '' ? $job->{mode} : 'singleton';
    die "Collector '$job->{name}' has unsupported mode '$mode'" if $mode ne 'singleton' && $mode ne 'multiple';
    return ( 'singleton', 1 ) if $mode eq 'singleton';
    my $max_parallel = defined $job->{multiple} ? $job->{multiple} : 2;
    die "Collector '$job->{name}' multiple value must be a positive integer"
      if $max_parallel !~ /^\d+$/ || $max_parallel < 1;
    return ( 'multiple', $max_parallel + 0 );
}

# _effective_interval_seconds($job)
# Normalizes one collector loop interval and applies a safety floor for
# dashboard-recursive shell collectors unless fast polling is explicitly
# allowed.
# Input: collector job hash reference.
# Output: positive numeric interval in seconds.
sub _effective_interval_seconds {
    my ( $self, $job ) = @_;
    $job ||= {};
    my $interval = defined $job->{interval} && $job->{interval} =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/ && $job->{interval} > 0 && $job->{interval} - $job->{interval} == 0
      ? $job->{interval} + 0
      : 30;
    return $interval if $job->{allow_fast_poll} || $job->{allow_fast_dashboard_poll};

    my $minimum = $self->_minimum_dashboard_command_interval_seconds;
    return $interval if $minimum < 1;
    return $interval if !$self->_is_dashboard_subcommand_collector($job);
    return $minimum if $interval < $minimum;
    return $interval;
}

# _minimum_dashboard_command_interval_seconds()
# Returns the safety floor for dashboard-recursive collector commands.
# Input: none.
# Output: non-negative numeric interval floor in seconds.
sub _minimum_dashboard_command_interval_seconds {
    my ($self) = @_;
    my $value = $ENV{DEVELOPER_DASHBOARD_MIN_DASHBOARD_COMMAND_INTERVAL_SECONDS};
    return 30 if !defined $value || $value eq '';
    return 30 if $value !~ /^(?:\d+|\d*\.\d+)$/;
    return $value + 0;
}

# _is_dashboard_subcommand_collector($job)
# Detects shell-command collectors that re-enter dashboard itself, which are
# significantly heavier than direct shell probes and should not hot-loop by
# default.
# Input: collector job hash reference.
# Output: boolean true when the collector command dispatches dashboard.
sub _is_dashboard_subcommand_collector {
    my ( $self, $job ) = @_;
    return 0 if ref($job) ne 'HASH';
    my $command = $job->{command};
    return 0 if !defined $command || $command eq '';
    return 1 if $command =~ /\A\s*(?:dashboard|d2)(?:\s|$)/;
    return 1 if $command =~ /\A\s*(?:"[^"]*\/(?:dashboard|d2)"|'[^']*\/(?:dashboard|d2)'|[^\s]+\/(?:dashboard|d2))(?:\s|$)/;
    return 0;
}

# _start_loop_worker($job, $name)
# Starts one collector execution worker from the scheduling loop so long
# collector runs do not block future interval ticks.
# Input: collector job hash reference and collector name string.
# Output: worker pid integer in the parent or never returns in the child.
sub _start_loop_worker {
    my ( $self, $job, $name, $title ) = @_;
    my @command = $self->_windows_background_worker_command( $name, $$ );

    # Issue 479: the worker's runtime scope travels in its
    # INITIAL environ, as the loop's does (localized for the
    # spawn, and in the env option for Windows), so a worker
    # whose title cannot be observed still names the one
    # runtime it belongs to. The worker deletes the marker
    # from %ENV before its job runs, so no command child
    # carries it. The helper argv cannot carry --runtime:
    # collector-worker-foreground accepts --name and
    # --loop-pid only and dies on anything left over, so the
    # Windows channel is the spawn token the loop records.
    my $key  = $self->_runtime_state_key;
    my $root = $self->{paths}->state_root;
    local $ENV{DEVELOPER_DASHBOARD_WORKER_RUNTIME} = $key;
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT}   = $root;
    return $self->_spawn_windows_background_command( @command,
        { env => { DEVELOPER_DASHBOARD_WORKER_RUNTIME => $key,
                   DEVELOPER_DASHBOARD_RUNTIME_ROOT   => $root } } );
}

# _run_loop_worker($job, $name, $title, $loop_pid)
# Executes one scheduled collector run in a worker child process.
# Input: collector job hash reference, collector name string, loop process
# title string, and owning loop pid integer.
# Output: never returns in normal operation.
sub _run_loop_worker {
    my ( $self, $job, $name, $title, $loop_pid ) = @_;
    delete $ENV{DEVELOPER_DASHBOARD_WORKER_RUNTIME};

    # Issue 479: the title names this runtime, not only the
    # collector. Every runtime runs a same-named worker under
    # the bare title, and on Linux this assignment overwrites
    # the environ too, so the key in the title is the scope
    # channel that survives there.
    $0 = "d2 collector worker: $name --runtime " . $self->_runtime_state_key;
    setsid() if !is_windows();
    # The worker inherits its standard handles from the native spawn layer, and
    # on Windows those handles have no Perl file descriptor behind them, so
    # Capture::Tiny's >&STDOUT duplication inside a job fails with
    # 'Inappropriate I/O control operation' and its <&STDIN duplication fails
    # with 'Bad file descriptor', and the job dies before its command runs.
    # Re-open the handles to the same log files the spawn layer already
    # targets (STDIN from devnull, matching the stdin the spawn layer already
    # passes; collector commands never read stdin), so the worker has real
    # descriptors before it runs. Windows only: on POSIX the worker is forked
    # from the daemonized loop child, which already has both handles on the
    # collector log, so there is nothing to repair — and re-opening STDERR
    # here would send worker stderr to '<log>.stderr', a different file
    # from the loop's own stderr.
    if ( is_windows() ) {
        open STDIN,  '<', File::Spec->devnull() or die $!;
        open STDOUT, '>>', $self->{files}->collector_log or die $!;
        open STDERR, '>>', $self->{files}->collector_log . '.stderr' or die $!;
    }
    local $SIG{TERM} = 'DEFAULT';
    local $SIG{INT}  = 'DEFAULT';
    local $SIG{HUP}  = 'DEFAULT';
    my $ok = eval { $self->run_once($job); 1 };
    if ( !$ok ) {
        my $error = "$@";
        my $message = sprintf "[%s][%s] %s\n", _now_iso8601( tz => "local" ), $name, $error;
        $self->{files}->append( 'collector_log', $message );
        $self->{collectors}->append_log_entry(
            $name,
            happened_at => _now_iso8601( tz => "local" ),
            error       => $error,
            source      => 'loop error',
        );
        my $state_pid      = $loop_pid;
        $state_pid = $$ if !$state_pid;
        my $state_title    = $title;
        $state_title = $self->_process_title($name) if !$state_title;
            my $state_schedule = $self->_schedule_mode($job);
        $self->_write_loop_state(
            $name,
            {
                pid          => $state_pid,
                name         => $name,
                process_name => $state_title,
                command      => $job->{command},
                cwd          => $job->{cwd},
                interval     => $self->_effective_interval_seconds($job),
                schedule     => $state_schedule,
                status       => 'error',
                error        => $error,
                heartbeat_at => _now_iso8601( tz => "local" ),
            }
        );
        exit 255;
    }
    exit 0;
}

# _reap_finished_loop_workers($active_workers)
# Reaps exited scheduled worker children and removes them from the active set
# so bounded parallel collector modes do not leak zombies.
# Input: hash reference keyed by active worker pid.
# Output: count of reaped worker processes.
sub _reap_finished_loop_workers {
    my ( $self, $active_workers ) = @_;

    # A REAP MUST LEAVE THE EXIT STATUS AND ERRNO AS IT FOUND THEM. The loop
    # runs this from its CHLD handler, and a handler can be delivered
    # straight after a system() the loop made itself, between the system()
    # and the statement that reads its exit status. Each wait below writes
    # the exit status: -1 while a worker is still running or is not a child
    # (with errno ECHILD), the worker's own status when it is reaped. A
    # "system ...; return $? >> 8" in the loop would then read a status the
    # command never set. Both values are restored when this sub returns,
    # whichever caller it has. The guard is here and not in
    # _waitpid_nonblocking because this sub is that wrapper's only caller
    # and no caller of this sub reads a worker's exit status.
    local $?;
    local $!;
    $active_workers ||= {};
    my $reaped = 0;
    for my $pid ( keys %{$active_workers} ) {
        my $waited = $self->_waitpid_nonblocking($pid);
        next if $waited != $pid;
        delete $active_workers->{$pid};
        $reaped++;
    }
    return $reaped;
}

# _waitpid_nonblocking($pid)
# Wraps non-blocking waitpid so loop-reap behaviour can be tested without
# relying on process timing races.
# Input: worker pid integer.
# Output: waitpid return value.
sub _waitpid_nonblocking {
    my ( $self, $pid ) = @_;
    if ( is_windows() ) {
        # A GoRoutine child is reaped through the native process API, which
        # the spawn registry keeps alive until it is collected. Any other
        # pid falls through to waitpid, which keeps its existing behaviour
        # for it.
        require Developer::Dashboard::GoRoutine;
        return $pid if Developer::Dashboard::GoRoutine::reap_child($pid);
    }
    return waitpid( $pid, 1 );
}

# _signal_proven($signal, $pid, $proof)
# Issue 479, hostile seven: THE signal seam for this file.
# Every TERM, KILL and taskkill /F this runner sends - a
# loop, a worker, a censused group member, a listed
# Windows descendant - goes through here, and the identity
# gate sits here, before the leaf, not in each caller
# where the duplicates kept the holes (a bare group TERM,
# an age-only census, an unchecked taskkill root).
# CollectorRunner cannot use RuntimeManager's gate at
# compile time (RuntimeManager uses this file), so the one
# seam for collector evidence lives here; the Windows tree
# listing is still borrowed from RuntimeManager at runtime
# only. No signal here is ever a process-group signal: a
# group is censused and its proven members are signalled
# by exact pid, one call each. The own-command wrappers at
# the end of this file delegate to CommandRunner for a
# command this process itself spawned and still holds;
# they send nothing from this file.
#
# A proof is a snapshot, never a flag a caller can mint:
# the kind, the captured generation token, and the
# evidence it was judged on (the loop identity, or the
# whole census or tree listing). The gate re-judges it at
# the seam - a loop or worker is verified again against
# its identity, a group member's descent or recorded
# token is recomputed from the census rows, a Windows
# descendant's chain and its root are recomputed from the
# listing - and a tokenless proof signals nobody. A loop
# or worker token is judged against the live holder here,
# exact, at every send: digits alone prove nobody, so a
# token that is not the generation now holding the number
# - stale, another process's, or a number somebody typed
# - signals nobody, and an unreadable live token fails
# closed the same way. The callers still read the
# generation once before TERM and recheck it at KILL
# (_generation_at_kill) to decide what a changed holder
# means for the record; the seam's own read is what makes
# the proof itself unforgeable, and it stands immediately
# before the leaf, which is the narrowest window there is.
# Input: 'TERM', 'KILL' or 'TASKKILL', the exact pid, and
# the proof hash reference.
# Output: true only where the gate held and the leaf
# itself reported the send - a taskkill that exits
# non-zero, a native termination that answers 0 or
# throws, or a kill
# the kernel delivers to nobody is never a signal sent,
# so no road above cleans a record away over it.
sub _signal_proven {
    my ( $self, $signal, $pid, $proof ) = @_;
    local $?;
    return 0 if $signal !~ /\A(?:TERM|KILL|TASKKILL)\z/;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 1 || $pid == $$;
    return 0 if !$self->_signal_proof_holds( $pid, $proof );
    return 0 if !$self->_census_row_still_live_holder( $pid, $proof );
    if ( $signal eq 'TASKKILL' ) {
        my @taskkill = ( _taskkill_command(), '/PID', $pid, '/F' );
        my ( $out, $err, $status ) = capture { _bounded_system @taskkill };
        return 1 if defined $status && $status == 0;

        # A proven target that ended between the live-holder
        # read and the send - the ordinary case where a slow
        # CIM road outlives a short-lived descendant - answers
        # taskkill's not-found, which is the stop's goal met,
        # never a refused survivor kept forever (proof 1278:
        # a descendant refused on exactly this, no left-alone
        # warning, worker kept). The same reading
        # _kill_exact_pids already takes. Every other failure
        # is named with taskkill's own words, so a survivor
        # warning never stands unexplained again.
        my $said = join ' ', grep { defined && /\S/ } $out, $err;
        return 1 if $said =~ /not found/i;
        $said =~ s/\s+/ /g;
        warn "d2 stop: taskkill pid $pid failed: $said\n";
        return 0;
    }
    if ( is_windows() ) {

        # Perl kill never reaches a CreateProcess child (it
        # has no console to deliver the event to); the
        # native process API maps TERM and KILL onto native
        # termination. Not every failure is an exception:
        # the leaf answers 0 where OpenProcess or
        # TerminateProcess fails and 1 only where the
        # termination was sent, so its answer is the send,
        # never the eval merely surviving. A failed leaf,
        # 0 or thrown alike, is a send that never happened,
        # never a death this road dies over.
        require Developer::Dashboard::GoRoutine;
        my $sent = eval {
            Developer::Dashboard::GoRoutine::terminate_process( $pid, $signal );
        };
        return $sent ? 1 : 0;
    }
    return kill( $signal eq 'TERM' ? 15 : 9, $pid ) ? 1 : 0;
}

# _census_row_still_live_holder($pid, $proof)
# Issue 479, PR 582 review: a census row is not the process
# now holding its number. _signal_proof_holds recomputes
# descent and record from the snapshot as captured, which
# is all a snapshot can say; between that census and this
# send stand the root's own stop, a filtered CIM
# re-verification and one spawn per target already sent,
# so a descendant that ended in the window - the ordinary
# case once its root is stopped - and whose number was
# reissued was signalled on the saved row alone. At the
# send itself, then, a group member's row token and a
# Windows descendant's listed CIM creation ticks must read
# exact against a fresh per-process read of the live
# holder, the same live judgement the loop and worker
# kinds already take inside the gate (which is why those
# kinds pass here untouched). An unreadable or absent live
# holder fails closed: nobody there to read is nobody
# proven, never a licence to send on the row. The named
# residual is the compare-to-send instant after this read;
# no pidfd or held handle rides the proof.
# Input: exact pid and proof hash reference.
# Output: boolean.
sub _census_row_still_live_holder {
    my ( $self, $pid, $proof ) = @_;
    my $kind = $proof->{kind} || '';
    return 1 if $kind ne 'group-member' && $kind ne 'windows-descendant';
    return 0 if ref( $proof->{rows} ) ne 'ARRAY';
    my ($row) = grep { $_->{pid} == $pid } @{ $proof->{rows} };
    return 0 if !$row;
    if ( $kind eq 'group-member' ) {

        # The live read comes from the census source itself,
        # read again at the send, never a different per-process
        # source: a row and its re-read then carry the same
        # token shape from the same table (procfs ticks, or the
        # ps start where procfs is absent), so a proven
        # descendant still in its censused generation is
        # signalled and only a number genuinely reissued since
        # the census - another token in the fresh table, or no
        # row at all - is refused. Judging the row against a
        # second source refused the proven descendant whenever
        # the two sources disagreed on shape or rounding, which
        # left it standing through TERM and KILL alike.
        my $fresh = $self->_process_group_census_rows or return 0;
        my ($live) = grep { $_->{pid} == $pid } @{$fresh};
        return 0 if !$live;
        return _tokens_exact(
            { ticks => $row->{ticks}, started => $row->{started} },
            { ticks => $live->{ticks}, started => $live->{started} } )
          ? 1 : 0;
    }
    return 0
      if !defined $row->{started} || $row->{started} !~ /\A\d+\z/;

    # Windows: both live roads read the one CIM field, the
    # CreationDate ticks of the number's holder - the
    # filtered per-process identity, and the listing source
    # read again at the send, one pid through its -Filter,
    # never a full enumeration. Either road reading the
    # listed ticks exact proves the holder still stands in
    # the listed generation, since a reissued number carries
    # its new holder's ticks on every CIM read alike and
    # matches neither; an absent or unreadable holder
    # matches neither either. Identity first, so the
    # ordinary proven descendant pays one filtered read.
    my ( undef, undef, $ticks ) = $self->_worker_process_identity($pid);
    return 1 if defined $ticks && "$ticks" eq "$row->{started}";
    my $fresh = eval {
        require Developer::Dashboard::RuntimeManager;
        Developer::Dashboard::RuntimeManager->_windows_process_tree_rows($pid);
    };
    return 0 if !$fresh;
    my ($live) = grep { $_->{pid} == $pid } @{$fresh};
    return $live && ( $live->{started} // '' ) eq "$row->{started}" ? 1 : 0;
}

# _signal_proof_holds($pid, $proof)
# The gate inside _signal_proven, one rule per kind, each
# recomputed from the evidence the proof carries. An
# unknown kind, a missing token and a proof for another
# pid all fail closed.
# Input: exact pid and proof hash reference.
# Output: boolean.
sub _signal_proof_holds {
    my ( $self, $pid, $proof ) = @_;
    return 0 if ref($proof) ne 'HASH';
    my $kind = $proof->{kind} || '';
    if ( $kind eq 'collector-worker' ) {
        return 0 if ref( $proof->{identity} ) ne 'HASH';
        return 0 if !$self->_worker_pid_is_verified( $pid, $proof->{identity} );

        # The token exact against the live holder, never
        # digits alone: a verified title beside another
        # generation's stamp is a holder nobody bound.
        return 0
          if !_tokens_exact( $proof->{token}, $self->_loop_start_token($pid) );

        # A taskkill root judged against a listing: where
        # the listing names the root, its start stamp must
        # be the captured generation exactly. A root the
        # listing does not name keeps its own direct proof
        # (the CIM argv and token above) and lends no proof
        # to any descendant; see _taskkill_verified_worker.
        if ( $proof->{rows} ) {
            my ($root) = grep { $_->{pid} == $pid } @{ $proof->{rows} };
            return 0
              if $root
              && ( $root->{started} // '' ) ne ( $proof->{bound} // '' );
        }
        return 1;
    }
    if ( $kind eq 'collector' ) {
        return 0 if !defined $proof->{name} || $proof->{name} eq '';
        return 0
          if !$self->_is_managed_loop( $pid, $proof->{name} )
          && !$self->_state_confirms_managed_loop( $proof->{name}, $pid );
        return _tokens_exact( $proof->{token},
            $self->_loop_start_token($pid) ) ? 1 : 0;
    }
    if ( $kind eq 'collector-spawn' ) {
        return 0 if ( $proof->{pid} // 0 ) != $pid;
        return _tokens_exact( $proof->{token},
            $self->_loop_start_token($pid) ) ? 1 : 0;
    }
    if ( $kind eq 'group-member' ) {
        return $self->_census_member_proven(
            $proof->{rows},       $proof->{leader},
            $proof->{generation}, $proof->{recorded}, $pid );
    }
    if ( $kind eq 'windows-descendant' ) {
        return _windows_descendant_proven(
            $proof->{rows}, $proof->{root}, $proof->{bound}, $pid );
    }
    return 0;
}

# _token_carries_digits($token)
# Whether a captured generation carries a usable start
# stamp at all, ticks or epoch. A tokenless spawn, whose
# token capture failed, proves nobody.
# Input: token hash reference or undef. Output: boolean.
sub _token_carries_digits {
    my ($token) = @_;
    return 0 if ref($token) ne 'HASH';
    return ( grep { defined $token->{$_} && $token->{$_} =~ /\A\d+\z/ }
          qw(ticks started) ) ? 1 : 0;
}

# _tokens_exact($one, $other)
# Whether two start tokens name one generation, judged on
# the finest stamp both sides carry: raw ticks where both
# have them (a boot-carried epoch can shift under the same
# ticks), else the whole-second epoch.
# Input: two token hash references or undef.
# Output: boolean.
sub _tokens_exact {
    my ( $one, $other ) = @_;
    return 0 if !_token_carries_digits($one) || !_token_carries_digits($other);
    for my $key (qw(ticks started)) {
        next if !defined $one->{$key}  || $one->{$key} !~ /\A\d+\z/;
        next if !defined $other->{$key} || $other->{$key} !~ /\A\d+\z/;
        return "$one->{$key}" eq "$other->{$key}" ? 1 : 0;
    }
    return 0;
}

# _census_member_proven($rows, $leader, $generation,
#   $recorded, $pid)
# Issue 479: whether one censused group member is proven
# the leader's own. Descent or record, never age alone:
# an older stranger and a younger unrecorded member
# parented to nobody here are both refused, however long
# they have stood in the group. Descent is the ppid chain
# in this census, every hop started not before its
# parent, ending at the leader bound to its captured
# generation. Record is the token the TERM census bound
# for this pid while descent still read, exact again now:
# a command child that ignores TERM reparents to init
# when its worker dies, so at KILL its chain is gone and
# only the record still names it - that record is what
# keeps the orphan cleanup without ever admitting a
# member nobody bound. A standing leader must really lead
# this group in the captured generation, and the caller's
# own group proves nobody.
# Input: census rows, leader pid, its captured generation,
# the recorded pid-to-token hash or undef, and the member
# pid. Output: boolean.
sub _census_member_proven {
    my ( $self, $rows, $leader, $generation, $recorded, $pid ) = @_;
    return 0 if !$rows || !_token_carries_digits($generation);
    return 0 if !defined $leader || $leader !~ /\A\d+\z/ || $pid == $leader;
    return 0 if $leader == getpgrp();
    my %by_pid = map { $_->{pid} => $_ } @{$rows};
    my $row = $by_pid{$pid} or return 0;
    return 0 if $row->{pgid} != $leader || ( $row->{state} // '' ) eq 'Z';
    return 0 if $by_pid{$$} && $by_pid{$$}->{pgid} == $leader;
    if ( my $standing = $by_pid{$leader} ) {
        return 0 if $standing->{pgid} != $leader;
        return 0
          if !_tokens_exact(
            { ticks => $standing->{ticks}, started => $standing->{started} },
            $generation );
    }
    my $token = { ticks => $row->{ticks}, started => $row->{started} };
    return 0 if !_token_carries_digits($token);
    return 1
      if $recorded && $recorded->{$pid}
      && _tokens_exact( $token, $recorded->{$pid} );
    my %seen;
    my $current = $row;
    while (1) {
        return 0 if $seen{ $current->{pid} }++;
        my $ppid = $current->{ppid};
        return 0 if !defined $ppid || $ppid !~ /\A\d+\z/;
        if ( $ppid == $leader ) {
            my $not_older =
              _row_not_older_than_generation( $current, $generation );
            return $not_older ? 1 : 0;
        }
        my $parent = $by_pid{$ppid} or return 0;
        my $not_older = _row_not_older_than_generation(
            $current,
            { ticks => $parent->{ticks}, started => $parent->{started} } );
        return 0 if !$not_older;
        $current = $parent;
    }
}

# _windows_descendant_proven($rows, $root, $bound, $pid)
# Whether one listed Windows descendant is proven the
# root's own: the root stands in the listing in the
# captured generation exactly, and the ppid chain from
# the descendant ends at that root, every hop started not
# before its parent. The walk that found the descendant
# is not the proof; this recomputation at the seam is.
# Input: tree rows, root pid, the root's captured start
# stamp, and the descendant pid. Output: boolean.
sub _windows_descendant_proven {
    my ( $rows, $root, $bound, $pid ) = @_;
    return 0 if !$rows || !defined $bound || $bound !~ /\A\d+\z/;
    return 0 if !defined $root || $root !~ /\A\d+\z/ || $pid == $root;
    my %by_pid = map { $_->{pid} => $_ } @{$rows};
    my $root_row = $by_pid{$root} or return 0;
    return 0 if ( $root_row->{started} // '' ) ne $bound;
    my $current = $by_pid{$pid} or return 0;
    my %seen;
    while (1) {
        return 0 if $seen{ $current->{pid} }++;
        return 0
          if !defined $current->{started}
          || $current->{started} !~ /\A\d+\z/;
        my $parent = $by_pid{ $current->{ppid} } or return 0;
        return 0
          if !defined $parent->{started}
          || $parent->{started} !~ /\A\d+\z/
          || $current->{started} < $parent->{started};
        return 1 if $parent->{pid} == $root;
        $current = $parent;
    }
}

# _taskkill_verified_worker($pid, $generation, $identity)
# Issue 479: the Windows worker kill, exact pids only,
# every one through _signal_proven. taskkill /T killed
# every descendant of a verified worker unchecked,
# whatever held those numbers, and the root itself was
# taskkilled unchecked against the listing. The tree is
# listed instead: a root the listing names in another
# generation is refused whole, root and tree alike; a
# descendant stands only bound to the worker's captured
# generation, every hop started not before its parent,
# and a refused one is named, left, and returned, so the
# road that cleans the record away hears about it.
# Proven descendants die deepest first, each by its exact
# pid, then the worker. No listing takes the verified
# worker alone, never a tree on trust; a listing that
# does not name the root takes the worker on its own
# direct proof and refuses every row naming it as parent,
# since no root in the listing bounds them. No captured
# generation signals nobody.
# Input: worker pid, its captured token or undef, and the
# loop identity.
# Output: hash reference of refused pids, proven
# descendant pids sent a taskkill, and whether the root
# itself was refused.
sub _taskkill_verified_worker {
    my ( $self, $pid, $generation, $identity ) = @_;
    my $verdict = { refused => [], proven => [], root_refused => 0 };
    my $bound = $generation
      ? ( $generation->{ticks} // $generation->{started} )
      : undef;
    return { %{$verdict}, root_refused => 1 }
      if !defined $bound || $bound !~ /\A\d+\z/;
    my $rows = eval {
        require Developer::Dashboard::RuntimeManager;
        Developer::Dashboard::RuntimeManager->_windows_process_tree_rows;
    };

    # Issue 618: the eval must not swallow the unknown
    # refusal itself. Swallowed, a tree nobody listed read
    # as no listing and the root was taskkilled clean over
    # it; the refusal travels and nobody is signalled.
    _rethrow_unknown_stop_scan($@);
    my @targets;
    if ($rows) {
        my ($root) = grep { $_->{pid} == $pid } @{$rows};
        if ( $root && ( $root->{started} // '' ) ne $bound ) {
            warn "d2 stop: worker pid $pid left alone, the tree "
              . "listing names it in another generation\n";
            return { %{$verdict}, root_refused => 1 };
        }
        if ($root) {
            my ( $found, $refused ) =
              Developer::Dashboard::RuntimeManager->_descendant_pids_sparing(
                $rows, { $pid => $bound }, $$ );
            warn "d2 stop: worker descendant left alone: under worker "
              . "pid $pid, pid $_\n"
              for @{$refused};
            $verdict->{refused} =
              [ map { /\A(\d+)/ ? $1 + 0 : () } @{$refused} ];
            @targets = map { $_->[0] } @{$found};
        }
        else {
            $verdict->{refused} =
              [ map { $_->{pid} } grep { $_->{ppid} == $pid } @{$rows} ];
            warn "d2 stop: worker descendant left alone: under worker "
              . "pid $pid, pid $_, the listing names no root to "
              . "bound it\n"
              for @{ $verdict->{refused} };
        }
    }
    my $root_proof = {
        kind     => 'collector-worker',
        token    => $generation,
        identity => $identity,
        rows     => $rows,
        bound    => $bound,
    };

    # The root is judged before any descendant is touched:
    # a tree whose root no longer proves itself lends no
    # proof to anything under it.
    return { %{$verdict}, root_refused => 1 }
      if !$self->_signal_proof_holds( $pid, $root_proof );
    for my $target (@targets) {
        if ( $self->_signal_proven(
                'TASKKILL', $target,
                {   kind  => 'windows-descendant',
                    rows  => $rows,
                    root  => $pid,
                    bound => $bound,
                } ) )
        {
            push @{ $verdict->{proven} }, $target;
        }
        else {
            push @{ $verdict->{refused} }, $target;
        }
    }
    my $sent = $self->_signal_proven( 'TASKKILL', $pid, $root_proof );
    $verdict->{root_refused} = 1 if !$sent;
    return $verdict;
}

# _terminate_loop_workers($active_workers, $identity)
# Stops and reaps all active scheduled collector workers during loop shutdown.
# Input: hash reference keyed by active worker pid, plus an identity
# hash reference (name, loop_pid, recorded_at) describing the loop the pids
# were recorded for. The identity drives the bystander gate below on every
# platform; the per-platform evidence differs (see _worker_pid_is_verified).
# Output: true only when no withheld or same-generation
# worker stands; a survivor stays in the active set.
sub _terminate_loop_workers {
    my ( $self, $active_workers, $identity ) = @_;
    $active_workers ||= {};

    # Issue 479: no identity, no signals. Every product
    # caller names the loop its pids belong to (the loop's
    # own shutdown included), so a bare set is a number
    # list nobody vouched for - the latent road where any
    # caller could have any pid group-killed unverified.
    # It fails closed, named, set kept; an empty set has
    # nothing to refuse.
    if ($identity) {

        # Issue 479: spawn tokens the caller itself captured
        # (the loop's in-memory set) ride the identity, so a
        # worker proves its scope even where its record was
        # lost. A bare 1 is no token and lends nothing.
        $identity = { %{$identity},
            worker_tokens => { %{ $self->_active_worker_tokens($active_workers) },
                               %{ $identity->{worker_tokens} || {} } } };
    }
    if ( !$identity ) {
        return 1 if !keys %{$active_workers};
        warn "d2 stop: collector workers left alone, no loop "
          . "identity to prove them: pid "
          . join( ', ', sort { $a <=> $b } grep { /\A\d+\z/ } keys %{$active_workers} )
          . "\n";
        return 0;
    }
    # Issue 479: the gate keys on the identity alone, never
    # on a loop pid being readable. A torn or empty pidfile
    # leaves loop_pid undef, and keying on it disabled the
    # gate outright, so every recorded worker number was
    # signalled unverified. Without a loop pid the POSIX
    # evidence (worker title for this name, creation bound)
    # still judges, and the Windows evidence, which names
    # the loop pid in the argv, fails closed.
    {
        # Bystander gate (item 60, Finding 1): the persisted worker set is
        # read at stop time, and a pid in it can have been reused by an
        # unrelated process spawned after the set was written - the sweep's
        # tree kill would then destroy a bystander. A running pid is killed
        # only when its identity verifies as a worker of this loop (see
        # _worker_pid_is_verified). A pid that fails is not killed and not
        # reaped: the recorded worker is gone by definition of the reuse,
        # so the sweep's purpose for that pid is already met, and the skip
        # is logged so the leftover stays visible.
        for my $pid ( keys %{$active_workers} ) {
            if ( !$self->_pid_is_running($pid) ) {
                # The recorded worker is gone: nothing to kill, and
                # the running check has already attempted its reap.
                # Remove it here all the same, so its number can
                # never reach the kill and reap loops below
                # unverified - if the number is reused in the
                # interim, the unconditional group kill and reap in
                # the last loop would land on the reuser, against
                # the contract stated above.
                delete $active_workers->{$pid};
                next;
            }
            next if $self->_worker_pid_is_verified( $pid, $identity );
            $self->_log_worker_sweep_skip( $pid, $identity );
            delete $active_workers->{$pid};
        }
    }
    my %generation =
      map { $_ => $self->_loop_start_token($_) } keys %{$active_workers};
    my $stopped = 1;
    my ( %recorded, %tree_refused, %tree_proven );
    my $worker_proof = sub {
        my ($pid) = @_;
        return {
            kind     => 'collector-worker',
            token    => $generation{$pid},
            identity => $identity,
        };
    };
    my $keep_tree_verdict = sub {
        my ( $pid, $verdict ) = @_;
        $tree_refused{$pid}{$_} = 1 for @{ $verdict->{refused} };
        $tree_proven{$pid}{$_}  = 1 for @{ $verdict->{proven} };
        return $verdict;
    };
    for my $pid ( keys %{$active_workers} ) {
        next if !$self->_pid_is_running($pid);
        if ( is_windows() ) {

            # The listed tree FIRST, while the worker is
            # still alive: a worker already dead from TERM
            # leaves its powershell/command descendants
            # orphaned with no root to bound them (probe643
            # proved stop_loop left the singleton worker's
            # powershell and long-running perl command
            # running, t/07 643). Exact pids only, root
            # checked, through the seam; then the native
            # TERM for any worker the taskkills leave
            # behind, and nothing at all where the root was
            # refused. taskkill is resolved through
            # _taskkill_command, the same helper
            # RuntimeManager's _send_signal uses, so both
            # kill paths find the same program (a bare name
            # handed to system() only ever finds a .exe).
            my $verdict = $keep_tree_verdict->(
                $pid,
                $self->_taskkill_verified_worker(
                    $pid, $generation{$pid}, $identity ) );
            $self->_signal_proven( 'TERM', $pid, $worker_proof->($pid) )
              if !$verdict->{root_refused} && $self->_pid_is_running($pid);
        }
        else {

            # Issue 479: the census before TERM, never a
            # bare group TERM. The snapshot is taken while
            # descent still reads, the leader is TERMd
            # first so it spawns nothing new, then its
            # proven members by exact pid; a stranger in
            # the group, older or younger, takes nothing.
            # The proven tokens are recorded for the KILL
            # census, where a TERM-ignoring child of a dead
            # worker has reparented out of every chain.
            my $census =
              $self->_census_group_members( $pid, $generation{$pid}, undef );
            $recorded{$pid} = _recorded_census_tokens($census);
            if ( $self->_signal_proven( 'TERM', $pid, $worker_proof->($pid) )
                && $census )
            {
                $self->_signal_census_members(
                    $pid, $generation{$pid}, undef, $census, 'TERM' );
            }
        }
    }
    for my $pid ( keys %{$active_workers} ) {
        for ( 1 .. 20 ) {
            last if !$self->_pid_is_running($pid);
            _charged_sleep 0.1;
        }

        # A command child that ignores SIGTERM can still be
        # alive in the worker's process group even after the
        # worker (group leader) has exited, and a running
        # leader is only signalled directly when it is still
        # alive.
        # Issue 479: the KILL step, tree kill included, is
        # withheld from a live holder whose token changed
        # in the grace, and from a recorded worker whose
        # generation was never proven at all - unreadable
        # is no proof, not no recycling. 'Gone' is no proof
        # either: the bare group number after the grace may
        # be a reused pgid, and pgid == pid was only ever
        # assumed, so the group is censused again and only
        # members proven the leader's own, by descent now
        # or by the TERM record, are KILLd, by exact pid
        # (see _kill_proven_group_members).
        my $at_kill  = $self->_generation_at_kill( $generation{$pid}, $pid );
        my $withheld = $at_kill eq 'recycled' || $at_kill eq 'unproven';
        my @group_survivors =
          ( !is_windows() && !$withheld )
          ? $self->_kill_proven_group_members(
            $pid, $generation{$pid}, $recorded{$pid} )
          : ();
        if ( is_windows() ) {
            if ( $self->_pid_is_running($pid) && !$withheld ) {

                # The POSIX group KILL has no Windows
                # equivalent, because the native spawn layer
                # creates no process groups; the listed
                # exact-pid tree is the equivalent, root
                # checked again, then the native KILL for a
                # worker it leaves behind.
                my $verdict = $keep_tree_verdict->(
                    $pid,
                    $self->_taskkill_verified_worker(
                        $pid, $generation{$pid}, $identity ) );
                $self->_signal_proven( 'KILL', $pid, $worker_proof->($pid) )
                  if !$verdict->{root_refused} && $self->_pid_is_running($pid);
            }
        }
        elsif ( $self->_pid_is_running($pid) && !$withheld ) {
            $self->_signal_proven( 'KILL', $pid, $worker_proof->($pid) );
        }

        # Wait, bounded, for the kill to take effect and the child to be
        # reapable before the single reap below: signal delivery and
        # process death lag under slow scheduling (qemu user-mode
        # emulation), so a lone non-blocking reap here can miss a child
        # that dies a moment later and leave it an unreaped zombie even
        # though this function promises to stop AND reap every worker.
        # _pid_is_running attempts a reap on each check, so this loop both
        # waits and reaps; it exits at once when the child is gone.
        for ( 1 .. 20 ) {
            last if !$self->_pid_is_running($pid);
            _charged_sleep 0.1;
        }
        $self->_reap_child_process($pid);

        # Issue 479: standing and refused both propagate.
        # A censused member standing through its KILL, a
        # refused member or Windows descendant, a proven
        # descendant still standing, an unlisted group -
        # each keeps the worker in the active set and this
        # road returns false, so no caller cleans the
        # record away over them. A refused descendant is
        # not re-judged by a liveness read here: it was
        # standing in the listing that refused it, and
        # this process has no proof of what became of a
        # process it could not prove.
        # Proven descendants get the same bounded wait the
        # worker got: taskkill returning is not the process
        # object gone under slow scheduling.
        for ( 1 .. 20 ) {
            last if !grep { $self->_pid_is_running($_) }
              keys %{ $tree_proven{$pid} || {} };
            _charged_sleep 0.1;
        }
        @group_survivors =
          grep { !/\A\d+\z/ || kill 0, $_ } @group_survivors;
        my @tree_survivors = (
            sort { $a <=> $b } keys %{ $tree_refused{$pid} || {} },
            grep { $self->_pid_is_running($_) }
              keys %{ $tree_proven{$pid} || {} },
        );
        if ( @group_survivors || @tree_survivors ) {
            warn "d2 stop: collector worker pid $pid kept, "
              . "survivors refused or standing: "
              . join( ', ', @group_survivors, @tree_survivors ) . "\n";
            $stopped = 0;
        }

        # Issue 479: a withheld worker standing - or the same
        # generation standing through its KILL - is never
        # success and never forgotten. It stays in the active
        # set, named, and this road returns false so no
        # caller cleans its record away. A recycled number is
        # the worker gone.
        if ( $self->_pid_is_running($pid)
            && $at_kill ne 'recycled'
            && ( $withheld || $at_kill eq 'exact' ) )
        {
            warn "d2 stop: collector worker pid $pid still standing "
              . ( $withheld
                ? "with its KILL withheld as unproven"
                : "after TERM and KILL" )
              . "; kept in the active set, not forgotten\n";
            $stopped = 0;
            next;
        }
        next if @group_survivors || @tree_survivors;
        delete $active_workers->{$pid};
    }
    return $stopped;
}

# _generation_at_kill($generation, $pid)
# Issue 479: rechecks one holder against the start token
# captured before TERM, at the moment KILL is considered.
# Output: 'gone' when nothing live holds the number (its
# group still faces the member census, never a bare pgid
# signal), 'exact' when
# the token still names this generation, 'recycled' when a
# readable token positively disagrees, and 'unproven' when
# either read gave no token - no generation ever read is no
# proof, never evidence that no recycling happened.
# Input: token hash reference or undef, and the pid.
sub _generation_at_kill {
    my ( $self, $generation, $pid ) = @_;
    return 'gone'     if !$self->_pid_is_running($pid);
    return 'unproven' if !$generation;
    my $now = $self->_loop_start_token($pid);
    return 'unproven' if !$now;
    my $changed = defined $generation->{ticks} && defined $now->{ticks}
      ? $generation->{ticks} ne $now->{ticks}
      : ( $generation->{started} // '' ) ne ( $now->{started} // '' );
    return $changed ? 'recycled' : 'exact';
}

# _census_group_members($pid, $generation, $recorded)
# Issue 479: one census of a leader's process group,
# judged member by member. A loop and a worker each
# setsid, so their own group is the one their pid leads -
# but that was assumed, never read: the bare pgid took a
# group TERM before any census and a censused KILL on age
# alone after it, so an older stranger, a reused pgid and
# a younger member parented to nobody here all died
# unchecked. Now the census comes before TERM and again
# before KILL, a member is proven only by descent in this
# census or by the record the TERM census bound (see
# _census_member_proven), and every other live member is
# refused by name. One refused member no longer withholds
# the proven ones, and no longer vanishes either: it is
# returned, and at KILL it is a survivor.
# Input: leader pid, its captured generation or undef, and
# the recorded pid-to-token hash or undef.
# Output: hash reference of the rows, the proven and
# refused live member rows, and every row the group lists
# (zombies included, so an unlisted member can be told
# from a listed dead one), or undef where no table could
# be listed.
sub _census_group_members {
    my ( $self, $pid, $generation, $recorded ) = @_;
    my $rows = $self->_process_group_census_rows or return undef;
    my @listed = grep { $_->{pgid} == $pid } @{$rows};
    my @members =
      grep { $_->{pid} != $pid && ( $_->{state} // '' ) ne 'Z' } @listed;
    my ( @proven, @refused );
    for my $row (@members) {
        if ( $self->_census_member_proven(
                $rows, $pid, $generation, $recorded, $row->{pid} ) )
        {
            push @proven, $row;
        }
        else {
            push @refused, $row;
        }
    }
    return {
        rows    => $rows,
        listed  => \@listed,
        proven  => \@proven,
        refused => \@refused,
    };
}

# _signal_census_members($pid, $generation, $recorded,
#   $census, $signal)
# Sends one signal to every proven member of one census,
# by exact pid through _signal_proven, which recomputes
# each member's proof from the census rows before the
# leaf. A member the seam refuses after all joins the
# refused set, never the sent one.
# Input: leader pid, generation, recorded hash or undef,
# the census, and 'TERM' or 'KILL'.
# Output: list of member pids the seam refused.
sub _signal_census_members {
    my ( $self, $pid, $generation, $recorded, $census, $signal ) = @_;
    my @refused;
    for my $row ( @{ $census->{proven} } ) {
        my $sent = $self->_signal_proven(
            $signal, $row->{pid},
            {   kind       => 'group-member',
                rows       => $census->{rows},
                leader     => $pid,
                generation => $generation,
                recorded   => $recorded,
            } );
        push @refused, $row->{pid} if !$sent;
    }
    return @refused;
}

# _recorded_census_tokens($census)
# The record a TERM census leaves for the KILL census: one
# token per proven member, bound while descent still
# read, before the leader's death reparents its children
# out of every chain.
# Input: census hash reference or undef.
# Output: pid-to-token hash reference.
sub _recorded_census_tokens {
    my ($census) = @_;
    return {} if !$census;
    return {
        map {
            $_->{pid} => { ticks => $_->{ticks}, started => $_->{started} }
        } @{ $census->{proven} }
    };
}

# _kill_proven_group_members($pid, $generation, $recorded)
# Issue 479: the collector group KILL, censused again.
# Proven members are KILLd by exact pid through the seam
# and then looked for: a member still standing through
# its KILL is a survivor, never success, and so is a
# refused member still standing, and so is a group still
# standing where no listed row accounts for it - a member
# the census never listed is not nobody. Unprovable
# members are withheld and named, never silently left.
# Input: leader pid, its captured generation or undef, and
# the TERM census record or undef.
# Output: survivors (pids, or the group itself where its
# members could not be listed or one stands unlisted),
# empty where nothing stands that this group must answer
# for.
sub _kill_proven_group_members {
    my ( $self, $pid, $generation, $recorded ) = @_;
    return () if !$pid || $pid !~ /\A\d+\z/ || $pid <= 1;
    my $census = $self->_census_group_members( $pid, $generation, $recorded );
    if ( !$census ) {
        return () if !kill 0, -$pid;
        warn "d2 stop: collector process group $pid still "
          . "standing but its members cannot be censused; "
          . "group KILL withheld\n";
        return ("group $pid");
    }
    my @seam_refused = $self->_signal_census_members(
        $pid, $generation, $recorded, $census, 'KILL' );

    # Bounded, as every other wait here: signal delivery
    # and process death lag under slow scheduling, so a
    # member is standing only where the whole window
    # leaves it standing. The refused are looked for over
    # the same window, never signalled: a worker born
    # between the TERM census and its loop's death stands
    # in the group unrecorded and reparented for the moment
    # its own startup takes, then dies of its own failing
    # job, and a stop that dies over that moment has judged
    # the clock, not the group. One still standing when the
    # window runs out is the survivor it looks like.
    for ( 1 .. 30 ) {
        last
          if !grep { $self->_pid_is_running( $_->{pid} ) }
          @{ $census->{proven} }, @{ $census->{refused} };
        _charged_sleep 0.1;
    }
    my %survivor = map { $_ => 1 }
      grep { $self->_pid_is_running($_) }
      ( ( map { $_->{pid} } @{ $census->{proven} }, @{ $census->{refused} } ),
        @seam_refused );
    my @survivors = sort { $a <=> $b } keys %survivor;
    if ( kill( 0, -$pid )
        && !grep { kill 0, $_->{pid} } @{ $census->{listed} } )
    {

        # The group answers and no listed row, zombie or
        # live, is the one answering: a member born or
        # moved in after the listing, or missed by it.
        # Nobody here can name it, so the group itself
        # stands as the survivor and the record is kept.
        push @survivors, "group $pid";
    }
    warn "d2 stop: collector process group $pid survivors "
      . "left alone or standing through KILL: @survivors\n"
      if @survivors;
    return @survivors;
}

# _row_not_older_than_generation($row, $generation)
# Issue 479: whether one census row started not before a
# captured generation, judged on the finest token both
# sides carry (raw ticks, else the whole-second epoch).
# Input: census row and generation token or undef.
# Output: boolean, or undef where no token compares.
sub _row_not_older_than_generation {
    my ( $row, $generation ) = @_;
    return undef if !$generation;
    for my $key (qw(ticks started)) {
        my ( $mine, $bound ) = ( $row->{$key}, $generation->{$key} );
        next if !defined $mine  || $mine !~ /\A\d+\z/;
        next if !defined $bound || $bound !~ /\A\d+\z/;
        return $mine >= $bound ? 1 : 0;
    }
    return undef;
}

# _process_group_census_rows()
# Issue 479: every process with its group, state and start
# token, for the group census above: procfs under
# $PROCFS_ROOT where it reads (raw ticks beside the
# boot-carried epoch, as the start token carries them),
# else the ps table where procfs is absent (macOS), its
# start time read and parsed exactly as
# _process_creation_epoch_posix reads one pid's, so a row
# and a token from that platform compare like for like.
# Input: none.
# Output: array reference of pid, ppid, pgid, state, started
# ticks rows, or undef where no table could be listed -
# never an empty listing passed off as nobody standing.
sub _process_group_census_rows {
    my ($self) = @_;
    local $?;
    my $boot  = $self->_read_proc_file("$PROCFS_ROOT/stat");
    my $btime = defined $boot && $boot =~ /^btime (\d+)/m ? $1 : undef;
    if ( defined $btime && opendir my $dh, $PROCFS_ROOT ) {
        my @pids = grep { /\A[0-9]+\z/ } readdir $dh;
        closedir $dh;
        my $hz = eval { POSIX::sysconf( POSIX::_SC_CLK_TCK() ) };
        $hz = 100 if !$hz || $hz !~ /^\d+$/;
        my @rows;
        for my $pid (@pids) {
            my $stat = $self->_read_proc_file("$PROCFS_ROOT/$pid/stat");
            next if !defined $stat;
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
        return \@rows if @rows;
    }
    my ( $table, undef, $exit_code ) = capture {
        local $ENV{TZ} = 'UTC';
        _bounded_system 'ps', '-eo', 'pid=,ppid=,pgid=,stat=,lstart=';
        return $? >> 8;
    };
    return undef if ( defined $exit_code && $exit_code != 0 ) || !$table;
    my @rows;
    for my $line ( split /\n/, $table ) {
        next if $line !~ /\A\s*(\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s+(.*\S)\s*\z/;
        my ( $pid, $ppid, $pgid, $state, $lstart ) = ( $1, $2, $3, $4, $5 );
        $lstart =~ s/\s+/ /g;
        my $piece = eval {
            require Time::Piece;
            Time::Piece->strptime( $lstart, '%a %b %d %H:%M:%S %Y' );
        };
        push @rows, {
            pid     => $pid + 0,
            ppid    => $ppid + 0,
            pgid    => $pgid + 0,
            state   => substr( $state, 0, 1 ),
            started => $piece ? $piece->epoch : undef,
            ticks   => undef,
        };
    }
    return @rows ? \@rows : undef;
}

# _worker_pid_is_verified($pid, $identity)
# Decides whether the process now at one recorded worker pid is a worker of
# the loop the pid was recorded for. Two checks, both of which must
# positively pass; anything unknown fails closed, because a leftover worker
# is visible and sweepable while a wrongly killed bystander is gone. The
# evidence differs by platform: on Windows the launch command line and the
# CIM creation stamp; on POSIX the worker title the child sets on itself
# (its launch argv is overwritten by that title) and the kernel start time.
# Input: worker pid integer and the identity hash reference (name, loop_pid,
# recorded_at) the pid was recorded under.
# Output: boolean.
sub _worker_pid_is_verified {
    my ( $self, $pid, $identity ) = @_;
    return $self->_worker_pid_is_verified_posix( $pid, $identity ) if !is_windows();
    my ( $cmdline, $created ) = $self->_worker_process_identity($pid);
    return 0 if !defined $cmdline || $cmdline eq '';
    # Command identity: the process must carry this loop's own worker shape,
    # spawned as collector-worker-foreground --name <name> --loop-pid <pid>
    # (see _windows_background_worker_command). A bystander holding a reused
    # pid fails this outright.
    return 0 if $cmdline !~ /collector-worker-foreground\b/;
    my $loop_pid = $identity->{loop_pid};

    # No loop pid (a torn pidfile) is nothing the argv can
    # be matched against, so this evidence fails closed.
    return 0 if !$loop_pid;
    return 0 if $cmdline !~ /--loop-pid\s+\Q$loop_pid\E(?:\s|$|")/;
    my $name = $identity->{name};
    if ( defined $name && $name ne '' ) {
        return 0 if $cmdline !~ /--name\s+\Q$name\E(?:\s|$|")/;
    }
    # Creation bound: the recorded worker was alive at the state write that
    # recorded its pid, so a process created after that write cannot be the
    # recorded process, whatever its command line says. The two-second
    # tolerance absorbs timestamp granularity in the state file's mtime and
    # in the CIM creation stamp. A creation time that cannot be read fails
    # closed, like every other unknown here.
    if ( defined $identity->{recorded_at} ) {
        return 0 if !defined $created;
        return 0 if $created > $identity->{recorded_at} + 2;
    }

    # Issue 479: name and loop pid are not scope - a neighbour
    # runtime's loop can hold a recycled loop number and run
    # the same-named worker. The runtime scope must prove
    # itself too (see _worker_scope_proven).
    return $self->_worker_scope_proven( $pid, $identity, $cmdline );
}

# _worker_process_identity($pid)
# Reads one process's command line and creation time on Windows via CIM, the
# same process-table source _read_process_title uses, in a single filtered
# query (each full enumeration costs seconds on Windows).
# Input: process id integer.
# Output: list of (command line string or undef, creation epoch seconds or
# undef).
sub _worker_process_identity {
    my ( $self, $pid ) = @_;
    local $?;
    return ( undef, undef ) if !defined $pid || $pid !~ /^\d+$/;
    my $powershell = _powershell_command;
    return ( undef, undef ) if !length $powershell;
    my $script = sprintf(
        q{$ErrorActionPreference = 'Stop'; Get-CimInstance Win32_Process -Filter 'ProcessId = %d' | ForEach-Object { $cmd = $_.CommandLine; if ($null -eq $cmd) { $cmd = '' }; $cmd = $cmd -replace '\s+', ' '; $t = ''; if ($null -ne $_.CreationDate) { $t = $_.CreationDate.ToUniversalTime().Ticks.ToString() }; [Console]::Out.WriteLine($cmd + [char]9 + $t) }},
        $pid,
    );
    my ( $line, $stderr, $exit_code ) = capture {
        _bounded_system( $powershell, '-NoLogo', '-NoProfile', '-Command', $script );
        return $? >> 8;
    };
    # Issue 618: unknown refuses at the per-pid identity
    # scan too. No answer read as a negative answer deleted
    # a live recorded worker as a bystander under a clean
    # verdict, and left a live loop tokenless. Inside a
    # stop a 124 dies by name, record and active set kept;
    # outside one the query degrades as it always did.
    _refuse_unknown_stop_scan( $exit_code, 'collector process identity', $stderr );
    return ( undef, undef ) if defined $exit_code && $exit_code != 0;
    return ( undef, undef ) if !defined $line;
    $line =~ s/\s+$//;
    return ( undef, undef ) if $line eq '';
    my ( $cmdline, $ticks ) = split /\t/, $line, 2;
    my $created;
    if ( defined $ticks && $ticks =~ /^\d+$/ ) {
        # CIM ticks are 100ns intervals since 0001-01-01 UTC; the Unix epoch
        # starts 621355968000000000 ticks in.
        $created = ( $ticks - 621355968000000000 ) / 10000000;
    }
    return ( $cmdline, $created, ( defined $ticks && $ticks =~ /^\d+$/ ? $ticks : undef ) );
}

# _worker_pid_is_verified_posix($pid, $identity)
# The POSIX half of the bystander gate. A worker child sets its own title to
# "d2 collector worker: <name>" (see _run_loop_worker), overwriting its
# launch argv, so the title is the command identity here; the creation bound
# is the same recorded-at rule as on Windows, read from the kernel start
# time instead of CIM.
# Input: worker pid integer and the identity hash reference.
# Output: boolean.
sub _worker_pid_is_verified_posix {
    my ( $self, $pid, $identity ) = @_;
    my $name = $identity->{name};
    return 0 if !defined $name || $name eq '';
    my $title = $self->_read_process_title($pid);
    return 0 if !defined $title || $title eq '';
    my $loop_pid = $identity->{loop_pid};
    return 0
      if $title !~ /\Ad2 collector worker: \Q$name\E(?:\s|$)/
      && !( $title =~ /\bcollector-worker-foreground\b/
        && $title =~ /--name\s+\Q$name\E(?:\s|$|")/
        && ( !defined $loop_pid || $loop_pid !~ /\A\d+\z/
          || $title =~ /--loop-pid\s+\Q$loop_pid\E(?:\s|$|")/ ) );
    if ( defined $identity->{recorded_at} ) {
        my $created = $self->_process_creation_epoch_posix($pid);
        return 0 if !defined $created;
        return 0 if $created > $identity->{recorded_at} + 2;
    }

    # Issue 479: the bare title is every runtime's title. The
    # helper argv above is the qemu channel, where the guest
    # title never reaches the host table; either shape still
    # needs this runtime's scope proven exactly.
    return $self->_worker_scope_proven( $pid, $identity, $title );
}

# _worker_scope_proven($pid, $identity, $text)
# Issue 479: whether one worker-shaped holder belongs to
# THIS runtime, exactly. A readable scope naming another
# runtime refuses outright, whatever else reads. Positive
# scope is one of: the runtime key in the visible title or
# argv, the worker marker in the initial
# environ, the spawn token this caller captured, or the
# spawn token this runtime's collector record holds for
# this pid - kind, runtime and home exact, the record's
# loop the identity's where one is named, and the token
# exact against the live holder. No scope at all - a bare
# same-named title, a tokenless record - proves nobody: a
# recycled pid in a neighbour's worker carries exactly
# that, and a leftover is visible where a neighbour killed
# is gone. A real worker always carries one: its title
# names the runtime, its environ does where the title
# cannot be seen, and its spawner records its token, the
# Windows channel, where neither is readable.
# Input: pid, identity hash reference, title or argv text.
# Output: boolean.
sub _worker_scope_proven {
    my ( $self, $pid, $identity, $text ) = @_;
    return 0 if !$self->{paths};
    my $key  = $self->_runtime_state_key;
    my $root = $self->{paths}->state_root;
    # A readable scope is a runtime key - 32 hex digits -
    # never any text after the word. On Windows the visible
    # command line is the launch argv, which can carry the
    # worker's own code, and a literal --runtime followed by
    # source text is not a scope naming another runtime:
    # judging it one refused a verified worker before its
    # spawn token, the real Windows channel, was ever read,
    # and the stop reported clean over it standing (proof
    # 1239). Every key-shaped value judges, so this runtime's
    # key first and a foreign key later still refuses.
    return 0
      if grep { lc($_) ne $key }
      $text =~ /--runtime\s+([0-9a-fA-F]{32})(?![0-9a-fA-F])/g;
    my $marker =
      $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_WORKER_RUNTIME' );
    return 0 if defined $marker && $marker ne '' && $marker ne $key;
    my $env_root =
      $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_RUNTIME_ROOT' );
    return 0 if defined $env_root && $env_root ne '' && $env_root ne $root;
    return 1 if $text =~ /--runtime\s+\Q$key\E(?:\s|$|")/;
    return 1 if defined $marker && $marker eq $key;
    my $live  = $self->_loop_start_token($pid);
    my $bound = ( $identity->{worker_tokens} || {} )->{$pid};
    return 1 if $bound && _tokens_exact( $bound, $live );
    return 0 if !defined $identity->{name} || $identity->{name} eq '';
    my $state = eval { $self->loop_state( $identity->{name} ) };
    return 0 if ref($state) ne 'HASH' || ( $state->{kind} || '' ) ne 'collector';
    return 0 if ( $state->{runtime} || '' ) ne $root;
    return 0 if ( $state->{home}    || '' ) ne $self->{paths}->home;
    return 0 if ( $state->{name}    || '' ) ne ( $identity->{name} || '' );
    my $loop_pid = $identity->{loop_pid};
    return 0
      if defined $loop_pid && $loop_pid =~ /\A\d+\z/
      && ( $state->{pid} || 0 ) != $loop_pid;
    my $recorded = ( $state->{active_worker_tokens} || {} )->{$pid};
    return ( $recorded && _tokens_exact( $recorded, $live ) ) ? 1 : 0;
}

# _active_worker_tokens($active_workers)
# The spawn tokens an active set holds, pid to token, for
# the loop record and the stop identity. A bare pid whose
# token read failed carries none.
# Input: hash reference keyed by worker pid.
# Output: pid-to-token hash reference.
sub _active_worker_tokens {
    my ( $self, $active_workers ) = @_;
    return { map { $_ => $active_workers->{$_} }
          grep { /\A\d+\z/ && _token_carries_digits( $active_workers->{$_} ) }
          keys %{ $active_workers || {} } };
}

# _process_creation_epoch_posix($pid)
# Returns one process's creation time as epoch seconds on POSIX: the boot
# time from $PROCFS_ROOT/stat plus the process start time from
# $PROCFS_ROOT/<pid>/stat, under the same procfs root every other procfs
# read in this file uses. Where procfs is absent (macOS), falls back to
# the start time ps reports. The fallback runs ps under UTC: ps renders
# the start time in the process's local zone while the parse below reads
# the fields as UTC, so under a shifted zone an unshifted render is the
# only one whose parse is the true epoch - a token written by the
# fallback under a local zone is off by exactly the zone's offset and
# fails validation against a token the procfs path wrote (issue 343,
# CodeRabbit finding 4903789157).
# Input: process id integer.
# Output: epoch seconds or undef when the time cannot be established.
sub _process_creation_epoch_posix {
    my ( $self, $pid ) = @_;
    local $?;
    return if !defined $pid || $pid !~ /^\d+$/;
    my $stat = $self->_read_proc_file("$PROCFS_ROOT/$pid/stat");
    if ( defined $stat && $stat =~ /^.*\)\s+(.*)$/s ) {
        # Fields after the parenthesised comm: state is field 3 overall, so
        # starttime (field 22) sits at index 19 of the remainder.
        my @fields = split /\s+/, $1;
        my $start_ticks = $fields[19];
        my $boot = $self->_read_proc_file("$PROCFS_ROOT/stat");
        my $btime = defined $boot && $boot =~ /^btime (\d+)/m ? $1 : undef;
        if ( defined $start_ticks && $start_ticks =~ /^\d+$/ && defined $btime ) {
            my $hz = eval { POSIX::sysconf( POSIX::_SC_CLK_TCK() ) };
            $hz = 100 if !$hz || $hz !~ /^\d+$/;
            return $btime + $start_ticks / $hz;
        }
    }
    my ( $lstart, $stderr, $exit_code ) = capture {
        local $ENV{TZ} = 'UTC';
        _bounded_system 'ps', '-o', 'lstart=', '-p', $pid;
        return $? >> 8;
    };
    # Issue 618: a creation time the bound ended is
    # unknown, never the failed creation bound that reads
    # a live recorded worker as a bystander.
    _refuse_unknown_stop_scan( $exit_code, 'collector process creation time', $stderr, undef, $lstart, 1, $pid );
    return if defined $exit_code && $exit_code != 0;
    return if !defined $lstart;
    $lstart =~ s/\s+/ /g;
    $lstart =~ s/^\s+|\s+$//g;
    return if $lstart eq '';
    my $piece = eval {
        require Time::Piece;
        Time::Piece->strptime( $lstart, '%a %b %d %H:%M:%S %Y' );
    };
    return if !$piece;
    return $piece->epoch;
}

# _process_start_ticks_posix($pid)
# Returns one process's raw start ticks on POSIX: field 22 of
# $PROCFS_ROOT/<pid>/stat, the clock ticks since boot the creation
# epoch above is carried onto the boot time from. The ticks are the
# boot-time-independent half of the process's identity: a boot time
# that shifts between two reads moves every epoch computed from it
# and no ticks, so a reader holding both halves validates on the
# ticks where it has them (issue 343, CodeRabbit finding 4903789162).
# There is no ps fallback - ps reports no ticks - so where the table
# read is unavailable the ticks are undef and the caller validates on
# the epoch alone.
# Input: process id integer.
# Output: start ticks integer or undef when they cannot be read.
sub _process_start_ticks_posix {
    my ( $self, $pid ) = @_;
    return if !defined $pid || $pid !~ /^\d+$/;
    my $stat = $self->_read_proc_file("$PROCFS_ROOT/$pid/stat");
    return if !defined $stat;
    my $rp = rindex( $stat, ')' );
    return if $rp < 0;
    my @fields = split /\s+/, substr( $stat, $rp + 2 );
    my $start_ticks = $fields[19];
    return if !defined $start_ticks || $start_ticks !~ /^\d+$/;
    return $start_ticks + 0;
}

# _state_recorded_at($name)
# Returns the moment the loop's persisted state was last written, as epoch
# seconds: the recorded-at bound the bystander gate checks worker creation
# times against.
# Input: collector name string.
# Output: epoch seconds or undef when no state file exists.
sub _state_recorded_at {
    my ( $self, $name ) = @_;
    my $file = $self->_statefile($name);
    my @stat = stat $file;
    return @stat ? $stat[9] : undef;
}

# _log_worker_sweep_skip($pid, $identity)
# Records one bystander-gate skip in the collector log, so a worker pid the
# sweep refused to kill stays visible instead of vanishing silently.
# Input: skipped pid integer and the identity hash reference.
# Output: true value.
sub _log_worker_sweep_skip {
    my ( $self, $pid, $identity ) = @_;
    my $name = $identity->{name};
    return 1 if !defined $name || $name eq '' || !$self->{collectors};
    eval {
        $self->{collectors}->append_log_entry(
            $name,
            happened_at => _now_iso8601( tz => "local" ),
            source      => 'loop worker sweep',
            error       => "Skipped recorded worker pid $pid: process identity not verified as a worker of loop pid " . ( $identity->{loop_pid} // 'unknown' ),
        );
    };
    return 1;
}

# _active_worker_pids($active_workers)
# Normalizes one active-worker tracking hash into a stable numeric pid list for
# persisted loop state and lifecycle diagnostics.
# Input: hash reference keyed by worker pid.
# Output: sorted list of numeric worker pids.
sub _active_worker_pids {
    my ( $self, $active_workers ) = @_;
    $active_workers ||= {};
    my @pids;
    for my $pid ( keys %{$active_workers} ) {
        next if $pid !~ /^\d+$/;
        next if $pid <= 0;
        push @pids, $pid;
    }
    return sort { $a <=> $b } @pids;
}

# _settle_single_tick_workers($active_workers)
# Gives single-tick test loops a bounded chance to observe immediate worker
# completion before returning control to the caller.
# Input: hash reference keyed by active worker pid.
# Output: true value after the bounded settle window.
sub _settle_single_tick_workers {
    my ( $self, $active_workers ) = @_;
    $active_workers ||= {};
    for ( 1 .. 50 ) {
        last if !keys %{$active_workers};
        $self->_reap_finished_loop_workers($active_workers);
        last if !keys %{$active_workers};
        sleep 0.01;
    }
    return 1;
}

# _sleep_until_next_tick(%args)
# Sleeps until the next collector loop tick while periodically reaping any
# finished worker children so zombies do not sit around for an entire interval
# when a CHLD wakeup is missed. When the starter opted in to a lifetime
# owner, the same slices also poll that owner, so a loop with an hour-long
# interval still notices its owner dying within seconds.
# Input: interval seconds and active_workers hash reference, plus the
# optional collector name and lifetime-owner state hash reference.
# Output: true value after the bounded sleep window completes.
sub _sleep_until_next_tick {
    my ( $self, %args ) = @_;
    my $remaining = defined $args{interval} ? $args{interval} : 0;
    $remaining = 0 if $remaining < 0;
    my $active_workers = $args{active_workers} || {};
    my $owner = $args{lifetime_owner};
    $owner = undef if ref($owner) ne 'HASH' || !defined $owner->{pid};
    my $slice = $remaining > 0.1 ? 0.1 : $remaining;
    while ( $remaining > 0 ) {
        $slice = $remaining if $remaining < $slice;
        sleep $slice;
        $remaining -= $slice;
        $self->_reap_finished_loop_workers($active_workers);
        next if !$owner;
        $owner->{slept} += $slice;
        next if $owner->{slept} < $self->_lifetime_owner_poll_seconds;
        $owner->{slept} = 0;
        $self->_check_loop_lifetime_owner( $args{name}, $owner, $active_workers );
    }
    return 1;
}

# _check_loop_lifetime_owner($name, $owner, $active_workers)
# Ends this collector loop once the opted-in lifetime owner is confirmed
# dead: records why in the collector log, then shuts down through the
# same path a stop signal takes, which ends the loop's workers, writes
# the final state and removes the loop's pid and state files. A loop
# started with no supervisor has nothing else that would ever end it
# when its starter is killed without running a stop. The log entry is
# not allowed to keep the loop alive when it fails.
# Input: collector name string, the owner-state hash reference the loop
# keeps across polls (pid, dead_polls), and the active worker hash
# reference.
# Output: never returns once the owner has been confirmed dead;
# otherwise undef.
sub _check_loop_lifetime_owner {
    my ( $self, $name, $owner, $active_workers ) = @_;
    return if !$self->_lifetime_owner_is_gone($owner);
    eval {
        $self->{collectors}->append_log_entry(
            $name,
            happened_at => _now_iso8601( tz => "local" ),
            source      => 'loop stopped: lifetime owner gone',
            error       => "lifetime owner pid $owner->{pid} is gone; loop pid $$ is stopping",
        );
        1;
    };
    $self->_shutdown_loop( $name, 'lifetime-owner-gone', $active_workers );
}

# stop_loop($name, $options)
# Stops a managed collector loop by collector name.
# Input: collector name string and optional hash with record_user_stop boolean.
# Output: stopped pid integer or undef when missing.
sub stop_loop {
    my ( $self, $name, $options ) = @_;
    my $record_user_stop = ref($options) eq 'HASH'
      && exists $options->{record_user_stop}
      ? ( $options->{record_user_stop} ? 1 : 0 ) : 1;
    my $pidfile = $self->_pidfile($name);

    # A missing pidfile does not mean nothing is running. Returning here - which
    # this did - is how a stop reported success while supervisor loops kept
    # firing every interval, and it is the same wrong assumption start_loop made.
    # Issue 479: a state file that stands but cannot be
    # read is not an absent collector. Every reader below
    # eval-swallows loop_state - discovery reads no loop,
    # the worker set reads empty, identity reads unproven -
    # so a torn record let this stop kill what the pidfile
    # named, or nothing at all, then mark stopped and clean
    # both files away over workers nobody had even listed.
    # The record is judged once, here, before any signal:
    # unreadable dies loudly with the record retained.
    # No state file is the absent case and stays quiet.
    if ( -f $self->_statefile($name) ) {
        my $readable = eval { $self->loop_state($name); 1 };
        if ( !$readable ) {
            my $error = $@ || 'unknown error';
            chomp $error;
            die "Collector '$name' loop state cannot be read, so its "
              . "loop and workers cannot be proven stopped; record "
              . "retained: $error\n";
        }
    }
    my $pid;
    my $recorded_pid;
    if ( -f $pidfile ) {
        $pid = slurp_file($pidfile);
        chomp $pid;
        $recorded_pid = $pid;

        # An empty or torn pidfile names nobody, exactly as
        # a missing one does: discovery below, never a stop
        # that sweeps workers and cleans the record away
        # while the loop the state confirms keeps firing.
        $pid = undef if $pid !~ /\A[1-9][0-9]*\z/;
    }
    if ( !defined $pid ) {
        $pid = $self->_find_running_loop($name);
        if ( !defined $pid ) {
            # The process-table scan is procfs-only: on Windows opendir
            # '/proc' fails, so it always returns undef and a loop whose
            # pidfile is gone could never be stopped there - it survived
            # stop_loop, held its log open, and (through the inherited
            # handles GoRoutine spawn passes) held prove's stdout pipe
            # open until the failsafe taskkilled the tree. Two live
            # survivors on win-ts proved it: stop-finds-probe-7896 (pid
            # 1396) and stop-finds-probe-10528 (pid 9276), both left by
            # direct runs of t/153 whose stop_loop returned without
            # signalling. Fall back to the launcher-written state, the
            # same channel _adopt_existing_loop_if_running already
            # trusts, validated the same way. A torn state file
            # never reaches here: it died loudly at entry, above,
            # so this eval covers only a record that went away
            # or turned unreadable between that read and this one.
            my $state = eval { $self->loop_state($name) };
            my $state_pid = ref($state) eq 'HASH' ? $state->{pid} : undef;
            $pid = $state_pid
              if defined $state_pid
              && "$state_pid" =~ /\A[1-9][0-9]*\z/
              && $self->_state_confirms_managed_loop( $name, $state_pid );
        }
        # No loop found is still not nothing standing: the
        # state may record workers of a loop already gone
        # (or of one discovery cannot confirm), and returning
        # here reported success over exactly those orphans.
        # Fall through: the else road below sweeps the
        # recorded workers and dies where any refuse or stand,
        # and a truly absent collector - no pid, no workers,
        # no files - still returns undef through it.
    }
    if ( defined $pid ) {
        # A pidfile can name a predecessor after its numeric PID has been
        # reused by an unrelated process. The committed loop state is the
        # generation authority: select its distinct, proven live PID even
        # while the stale number still answers kill(0), and never signal or
        # clean the successor's records through the reused predecessor PID.
        my $state = eval { $self->loop_state($name) };
        my $state_pid = ref($state) eq 'HASH' ? $state->{pid} : undef;
        if ( defined $state_pid && "$state_pid" =~ /\A[1-9][0-9]*\z/
            && $state_pid != $pid
            && !$self->_reap_child_process($state_pid)
            && $self->_same_pid_namespace($state_pid)
            && $self->_state_confirms_managed_loop( $name, $state_pid ) )
        {
            $pid = $state_pid;
        }
    }
    my $state_file = $self->_statefile($name);
    my $cleanup_snapshot;
    if ( -f $state_file ) {
        my $snapshot_read = eval {
            $cleanup_snapshot = $self->loop_state($name);
            1;
        };
        if ( !$snapshot_read ) {
            my $error = $@ || 'unknown loop-state read error';
            chomp $error;
            die "Collector '$name' cleanup snapshot cannot be read; no stop action was taken and records were retained: $error\n";
        }
    }
    else {
        $cleanup_snapshot = { state_absent => 1, pidfile_pid => $recorded_pid };
    }
    my @state_worker_pids = $self->_state_active_worker_pids($name);
    # Reconcile stale running status after every confirmed cleanup. User
    # stops write stopped_at; internal stops only clear running counters.
    my $mark_stopped = 1;
    my $workers_stopped = 1;
    my $already_reaped = $pid ? $self->_reap_child_process($pid) : 0;
    my $same_namespace = $pid ? $self->_same_pid_namespace($pid) : 0;
    if (
        $pid
        && !$already_reaped
        && $same_namespace
        && ( $self->_is_managed_loop( $pid, $name ) || $self->_state_confirms_managed_loop( $name, $pid ) )
      )
    {
        my $generation = $self->_loop_start_token($pid);
        my $loop_proof = {
            kind  => 'collector',
            token => $generation,
            name  => $name,
        };

        # Issue 479: the census before TERM, as for a
        # worker, so the KILL census holds a record for a
        # member the loop's death reparents out of every
        # chain. Then the loop FIRST, through the seam -
        # tokenless signals nobody, here as everywhere -
        # so it stops spawning new workers and its own
        # SIGTERM handler can terminate its accurate
        # in-memory worker set, then its proven group
        # members by exact pid. Scale the grace to the
        # recorded worker count so the loop is not KILL-9'd
        # mid-cleanup (its handler may spend up to ~2s per
        # stubborn worker).
        my $census = is_windows()
          ? undef
          : $self->_census_group_members( $pid, $generation, undef );
        my $recorded = _recorded_census_tokens($census);
        my $term_sent = $self->_signal_proven( 'TERM', $pid, $loop_proof );
        if ( $term_sent && $census ) {
            $self->_signal_census_members(
                $pid, $generation, undef, $census, 'TERM' );
        }
        my $grace = 20 + 20 * scalar(@state_worker_pids);
        for ( 1 .. $grace ) {
            last if !$self->_pid_is_running($pid);
            _charged_sleep 0.1;
        }
        # On Windows the loop's SIGTERM handler can never run (Perl kill TERM
        # terminates the process without delivering the signal), so the record
        # that distinguishes 'told to stop' from 'crashed' would never be
        # written. The stopper records it here, in the same words the handler
        # uses on Unix, so the collector log keeps the same meaning.
        # Only where the seam reported the TERM sent: a refused
        # gate or a native leaf answering 0 received nothing,
        # and the log must never say it did.
        if ( is_windows() && $term_sent ) {
            eval {
                $self->{collectors}->append_log_entry(
                    $name,
                    happened_at => _now_iso8601( tz => "local" ),
                    source      => 'loop stopped by signal',
                    error       => "SIGTERM received by pid $pid",
                );
            };
        }
        # Issue 479: the whole KILL step - group, tree and
        # direct alike - is withheld from a live holder
        # whose token changed in the grace, and from one
        # whose generation was never proven: unreadable is
        # no proof, not no recycling. Withholding the group
        # KILL and then KILLing the same holder directly was
        # the road this closes. A holder already gone is no
        # proof for its bare pgid either: the group is
        # censused and only members proven the loop's own
        # are KILLd, by exact pid (see
        # _kill_proven_group_members), by descent now or by
        # the TERM record. Only a positively
        # recycled number ends the stop quietly below; an
        # unproven live holder, or group survivors withheld
        # as unproven, still fail the stop loudly, record
        # retained, rather than being cleaned away.
        my $at_kill  = $self->_generation_at_kill( $generation, $pid );
        my $withheld = $at_kill eq 'recycled' || $at_kill eq 'unproven';
        my @group_survivors =
          ( !is_windows() && !$withheld )
          ? $self->_kill_proven_group_members( $pid, $generation, $recorded )
          : ();
        $self->_signal_proven( 'KILL', $pid, $loop_proof )
          if $self->_pid_is_running($pid) && !$withheld;
        for ( 1 .. 20 ) {
            last if !$self->_pid_is_running($pid);
            _charged_sleep 0.1;
        }
        # Backstop after the loop is gone: sweep any worker the loop did not
        # reap (the KILL escalation path skips its handler). Fix A keeps the
        # persisted set complete, and the sweep kills each worker's process
        # group so command subtrees are reaped too.
        $workers_stopped = $self->_terminate_loop_workers(
            { map { $_ => 1 } $self->_state_active_worker_pids($name) },
            { name => $name, loop_pid => $pid, recorded_at => $self->_state_recorded_at($name) },
        );
        $self->_reap_child_process($pid);
        die "Collector '$name' did not stop after TERM and KILL\n" if $self->_pid_is_running($pid) && $at_kill ne 'recycled';
        die "Collector '$name' workers did not stop; record retained\n"
          if !$workers_stopped;
        @group_survivors =
          grep { !/\A\d+\z/ || kill 0, $_ } @group_survivors;
        die "Collector '$name' process group survivors withheld "
          . "as unproven (@group_survivors); record retained\n"
          if @group_survivors;
    }
    else {
        # The loop is not signalable here (already dead/crashed, foreign
        # namespace, or unrecognized): still sweep any workers recorded in state
        # so a crashed loop does not leave orphaned worker subtrees behind.
        if (@state_worker_pids) {
            $workers_stopped = $self->_terminate_loop_workers(
                { map { $_ => 1 } @state_worker_pids },
                { name => $name, loop_pid => $pid, recorded_at => $self->_state_recorded_at($name) },
            );
            die "Collector '$name' workers did not stop; record retained\n"
              if !$workers_stopped;
        }
    }
    if ( $pid && !$same_namespace ) {
        my $cleaned = $self->_cleanup_loop_files(
            $name, $cleanup_snapshot, $workers_stopped,
            $mark_stopped, $record_user_stop );
        die "Collector '$name' state-file cleanup was not confirmed; record retained\n"
          if !$cleaned;
        delete $self->{_spawned_loop_pid}{$name};
        return $pid;
    }
    my $cleaned = $self->_cleanup_loop_files(
        $name, $cleanup_snapshot, $workers_stopped,
        $mark_stopped, $record_user_stop );
    die "Collector '$name' state-file cleanup was not confirmed; record retained\n"
      if !$cleaned;
    delete $self->{_spawned_loop_pid}{$name};

    # Nobody found returns what the pidfile recorded (a zero
    # or torn entry, or undef where no pidfile stood): the
    # discovery above is what changed, not the answer's shape.
    return defined $pid ? $pid : $recorded_pid;
}

# running_loops()
# Lists managed collector loops that are still running, using committed loop
# state when its pidfile is missing, unreadable, or stale.
# Input: none.
# Output: sorted list of loop hash references.
# _pid_is_zombie($pid)
# Issue 733: true when the pid is dead but unreaped (proc state
# Z). kill(0) succeeds on such a corpse and the record proof
# readers still read proven on it, so every judgement seam that
# treats a pid as a live holder - running_loops, adoption, the
# supervisor running check - must exclude it explicitly. The
# proof readers themselves are untouched: they judge the record,
# this judges the corpse. Callable as a method or as a plain
# function (RuntimeManager calls it fully qualified).
# Input: process id integer.
# Output: boolean zombie flag.
sub _pid_is_zombie {
    my $pid = pop @_;
    return 0 if !defined $pid || $pid !~ /\A[0-9]+\z/ || $pid <= 0;
    open my $fh, '<', "$PROCFS_ROOT/$pid/stat" or return 0;
    local $/;
    my $stat = <$fh>;
    close $fh;
    return 0 if !defined $stat;
    return ( $stat =~ /\) ([A-Za-z]) / && $1 eq 'Z' ) ? 1 : 0;
}

# _pid_live_for_start($pid)
# Issue 733: signal-liveness for a start decision - the pid
# answers kill(0) and is not a dead-but-unreaped corpse.
# Input: process id integer.
# Output: boolean live flag.
sub _pid_live_for_start {
    my ( $self, $pid ) = @_;
    return 0 if !defined $pid || $pid !~ /\A[0-9]+\z/ || $pid <= 0;
    return 0 if !kill 0, $pid;
    return $self->_pid_is_zombie($pid) ? 0 : 1;
}

sub running_loops {
    my ($self) = @_;
    my $root = $self->{paths}->collectors_root;
    opendir my $dh, $root or return;

    my @running;
    my @entries;
    while ( my $entry = readdir $dh ) {
        push @entries, $entry;
    }
    closedir $dh;

    my %running_names;
    my %stale_pidfile_names;
    my %reaped_pidfile_pids;
    my %cleaned_names;
    for my $entry (@entries) {
        next if $entry eq '.' || $entry eq '..';
        next if $entry !~ /^(.*)\.pid$/;
        my $name = $1;
        my $pid  = eval { slurp_file( File::Spec->catfile( $root, $entry ) ) };
        next if !$pid;
        chomp $pid;
        if ( $pid && $self->_reap_child_process($pid) ) {
            # A stale pidfile may name a reaped predecessor while the
            # committed loop state already names its live successor. Defer
            # cleanup until state-only discovery has had its chance.
            $stale_pidfile_names{$name} = 1;
            $reaped_pidfile_pids{$name}{$pid} = 1;
            next;
        }
        my $same_namespace = $pid ? $self->_same_pid_namespace($pid) : 0;
        if ( $pid && $same_namespace && !$self->_pid_is_zombie($pid) && ( $self->_is_managed_loop( $pid, $name ) || $self->_state_confirms_managed_loop( $name, $pid ) ) ) {
            push @running, { name => $name, pid => $pid, state => scalar $self->loop_state($name) };
            $running_names{$name} = 1;
            next;
        }
        next if $pid && !$same_namespace;
        $stale_pidfile_names{$name} = 1;
    }

    for my $name (@entries) {
        next if $name eq '.' || $name eq '..' || $running_names{$name};
        my $directory = File::Spec->catdir( $root, $name );
        next if -l $directory || !-d $directory;
        my $state_file = File::Spec->catfile( $directory, 'loop.json' );
        next if -l $state_file || !-f $state_file;
        my $state = eval { $self->loop_state($name) };
        next if ref $state ne 'HASH';
        my $pid = $state->{pid};
        next if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 0;
        if ( $reaped_pidfile_pids{$name}{$pid} ) {
            if ( $self->_same_pid_namespace($pid)
                && !$self->_pid_is_zombie($pid)
                && $self->_state_confirms_managed_loop( $name, $pid ) )
            {
                push @running, { name => $name, pid => $pid, state => $state };
                $running_names{$name} = 1;
            }
            else {
                next if ref( $state->{active_worker_pids} ) eq 'ARRAY'
                  && @{ $state->{active_worker_pids} };
                $self->_cleanup_loop_files( $name, $state );
                $cleaned_names{$name} = 1;
            }
            next;
        }
        if ( $self->_reap_child_process($pid) ) {
            next if ref( $state->{active_worker_pids} ) eq 'ARRAY'
              && @{ $state->{active_worker_pids} };
            $self->_cleanup_loop_files( $name, $state );
            $cleaned_names{$name} = 1;
            next;
        }
        next if !$self->_same_pid_namespace($pid);
        next if $self->_pid_is_zombie($pid);
        next if !$self->_state_confirms_managed_loop( $name, $pid );
        push @running, { name => $name, pid => $pid, state => $state };
        $running_names{$name} = 1;
    }

    # Stale same-namespace pidfiles are cleaned only after the committed-state
    # pass. If a valid successor state was found it already marks the name as
    # running; if state is unreadable or unprovable, preserve it for diagnosis.
    for my $name ( keys %stale_pidfile_names ) {
        next if $running_names{$name};
        next if $cleaned_names{$name};
        my $state_file = File::Spec->catfile(
            File::Spec->catdir( $root, $name ), 'loop.json' );
        next if -e $state_file || -l $state_file;
        my ($stale_pid) = keys %{ $reaped_pidfile_pids{$name} || {} };
        $self->_cleanup_loop_files( $name, { state_absent => 1, pidfile_pid => $stale_pid } );
    }

    my @sorted = @running;
    @sorted = sort _sort_loop_names @sorted;
    return @sorted;
}

# _await_loop_publication($name, $marker)
# Wait for the starter's publication decision before this child may run a tick.
# Input: collector name and unique publication marker path. Output: true when
# a committed record proves this process or the starter explicitly allowed
# the deliberate tokenless path.
sub _await_loop_publication {
    my ( $self, $name, $marker ) = @_;
    my $published = $self->_with_loop_publication_lock( $name, sub {
        return 1 if $self->_state_confirms_managed_loop( $name, $$ );
        return 0 if !defined $marker || $marker eq '' || !-f $marker;
        my $decision = slurp_file($marker);
        return 0 if !defined $decision || $decision ne "tokenless\n";
        if ( !unlink $marker ) {
            warn "Unable to remove consumed collector publication marker $marker: $!\n";
        }
        return 1;
    } );
    die "Collector loop '$name' publication was not confirmed for process $$; refusing to run a tick\n"
      if !$published;
    return 1;
}

# _state_active_worker_pids($name)
# Reads the persisted loop metadata for one collector and extracts any active
# worker pid list recorded by the loop process itself.
# Input: collector name string.
# Output: sorted list of numeric active worker pids.
sub _state_active_worker_pids {
    my ( $self, $name ) = @_;
    return () if !defined $name || $name eq '';
    my $state = eval { $self->loop_state($name) };
    return () if ref($state) ne 'HASH';
    my $active = $state->{active_worker_pids};
    return () if ref($active) ne 'ARRAY';
    my %seen;
    return sort { $a <=> $b } grep { defined && /^\d+$/ && $_ > 0 && !$seen{$_}++ } @{$active};
}

# _sort_loop_names()
# Sort callback for managed loop metadata rows by collector name.
# Input: package globals $a and $b containing loop hash references.
# Output: string comparison integer suitable for Perl sort.
sub _sort_loop_names {
    return $a->{name} cmp $b->{name};
}

# loop_state($name)
# Loads persisted loop state metadata for a collector.
# Input: collector name string.
# Output: state hash reference or undef.
sub loop_state {
    my ( $self, $name ) = @_;
    my $file = $self->_statefile($name);
    return if !-f $file;
    my $last_error = '';
    for ( 1 .. 3 ) {
        open my $fh, '<', $file or die "Unable to read $file: $!";
        local $/;
        my $payload = scalar <$fh>;
        close $fh;
        if ( $payload ne '' ) {
            my $decoded = eval { json_decode_stored($payload) };
            return $decoded if $decoded;
            $last_error = $@ || 'Unable to decode loop state JSON';
        }
        else {
            $last_error = "Loop state file $file was empty";
        }
        sleep 0.01 if $_ < 3;
    }
    die $last_error;
}

# _pidfile($name)
# Returns the pidfile path for a collector loop.
# Input: collector name string.
# Output: file path string.
sub _pidfile {
    my ( $self, $name ) = @_;
    return File::Spec->catfile( $self->{paths}->collectors_root, "$name.pid" );
}

# _statefile($name)
# Returns the loop state file path for a collector loop.
# Input: collector name string.
# Output: file path string.
sub _statefile {
    my ( $self, $name ) = @_;
    return File::Spec->catfile( $self->{paths}->collector_dir($name), 'loop.json' );
}

# _runtime_state_key()
# Returns this runner's runtime identity key (the 32-hex state-root key).
# Input: none.
# Output: 32-hex-character string.
sub _runtime_state_key {
    my ($self) = @_;
    return $self->{paths}->state_root_key;
}

# _loop_runtime_matches($pid, $name)
# Checks whether a process belongs to this runner's runtime, through any
# of three channels. The initial-environ marker is the channel where the
# title cannot be observed, and the --runtime command-line token is the
# channel where the environ cannot be read (Windows CIM, and qemu
# user-mode emulation, where the spawn argv is still visible). Neither
# survives on Linux for a RUNNING loop: the loop's $0 assignment
# overwrites its own /proc environ with spaces and its cmdline with the
# title, so both are unreadable there once the loop has started (verified
# with a local fork probe, and by solo #247's diag, which showed a
# one-entry environ of spaces). The third channel covers exactly that:
# the loop's own persisted state still names it, so our loop.json (pid,
# name, title, status) confirms a pid is our loop even when neither
# process-table channel can. A loop with none of the three - started by
# hand, or by an older version - never matches: adoption fails closed,
# so a foreign runtime's loop is never adopted in place of a fresh one.
# Input: process id integer and collector name string.
# Output: boolean match flag.
sub _loop_runtime_matches {
    my ( $self, $pid, $name ) = @_;
    return 0 if !$pid || !kill 0, $pid;
    my $key = $self->_runtime_state_key;
    my $marker = $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_LOOP_RUNTIME' );
    return 1 if defined $marker && $marker eq $key;
    my $title = $self->_read_process_title($pid);
    return 1 if defined $title && $title =~ /--runtime\s+\Q$key\E\b/;
    return 1 if $self->_state_confirms_managed_loop( $name, $pid );
    return 0;
}

# _process_title($name)
# Builds the managed process title string for a collector loop.
# Input: collector name string.
# Output: process title string.
sub _process_title {
    my ( $self, $name ) = @_;
    return "d2 collector: $name";
}

# _is_managed_loop($pid, $name)
# Checks whether a pid belongs to a managed collector loop.
# Issue 479 F-C: one proven-identity gate for the runner,
# the web gate's principle in collector evidence. A bare
# collector title, the loop-name environ flag alone and a
# Windows pidfile number were the old proofs, and every
# runtime's loop - or any process that sets the title -
# carries them, so a stop signalled strangers and
# neighbours. A holder is this loop only on (a) its initial
# environ naming this loop AND this runtime, (b) its launch
# argv naming this loop with this runtime's key, the
# Windows CIM and qemu channel, where the environ and the
# title are both unreadable, or (c) the loop record's start
# token exact in this scope (_state_confirms_managed_loop),
# the Linux channel, where the loop's own $0 assignment has
# overwritten environ and cmdline. Another runtime's
# readable marker refuses outright. A real loop always
# carries at least one: its spawner records the token, the
# loop stamps its own when the record has none, and its
# argv carries the runtime key where argv survives.
# Input: process id integer and collector name string.
# Output: boolean managed flag.
sub _is_managed_loop {
    my ( $self, $pid, $name ) = @_;
    return 0 if !$pid || !kill 0, $pid;
    return $self->_is_managed_loop_in_scope(
        $pid, $name,
        {   key    => $self->_runtime_state_key,
            root   => sub { $self->{paths} ? $self->{paths}->state_root : undef },
            record => sub { $self->_state_confirms_managed_loop( $name, $pid ) },
        } );
}

# _is_managed_loop_in_state_root($pid, $name, $dir)
# Issue 479, PR 582 review: liveness of a collector in a
# SCANNED state root, judged read-only in that root's own
# scope, for housekeeping only - nothing is ever signalled
# on this answer, and signalling keeps the strict current
# scope of _is_managed_loop above. Housekeeping used to ask
# the current runtime's gate about every aged root, so a
# neighbour's living loop was refused for correctly naming
# the neighbour - another runtime's readable marker, an
# argv key that is not the current key, a record read from
# the wrong root - and an aged root with no readable
# metadata was removed from under it; the current runtime's
# own collector, named by a stale pidfile in the scanned
# root, was accepted just as wrongly. A state root's
# directory name is its runtime key (the 32-hex hash of its
# runtime root), so the scanned scope is that key where the
# name carries one, the directory itself, and that
# directory's own loop record, token exact against the
# live holder - on Linux the only proof a running loop
# still carries, its environ and cmdline overwritten by
# its own $0 assignment. No path here creates or rewrites
# anything in the scanned root: state_root is never called
# for it, and a missing or unreadable record proves
# nothing rather than dying.
# Input: process id, collector name and state root path.
# Output: boolean managed flag.
sub _is_managed_loop_in_state_root {
    my ( $self, $pid, $name, $dir ) = @_;
    return 0 if !defined $dir || $dir eq '';
    $dir =~ s{[/\\]+\z}{} if length $dir > 1;
    my ($key) = $dir =~ m{(?:\A|[/\\])([0-9a-fA-F]{32})\z};
    return $self->_is_managed_loop_in_scope(
        $pid, $name,
        {   key    => $key,
            root   => $dir,
            record => sub {
                $self->_scanned_record_confirms_loop( $dir, $name, $pid );
            },
        } );
}

# _scanned_record_confirms_loop($dir, $name, $pid)
# The scanned root's own loop record, read where it stands
# and judged by the one record rule, in the scanned scope:
# its runtime, where the record names one, must be this
# directory, and no home is asked for, because the scanned
# runtime's home is not this process's to know. The name
# comes from a pidfile entry, so a name that is no plain
# directory entry reads no record at all.
# Input: state root path, collector name and pid.
# Output: boolean.
sub _scanned_record_confirms_loop {
    my ( $self, $dir, $name, $pid ) = @_;
    return 0
      if !defined $name || $name eq '' || $name =~ m{[/\\\0]}
      || $name eq '.' || $name eq '..';
    my $file = File::Spec->catfile( $dir, 'collectors', $name, 'loop.json' );
    return 0 if !-f $file;
    my $state = eval {
        open my $fh, '<', $file or die "Unable to read $file: $!";
        local $/;
        my $payload = scalar <$fh>;
        close $fh;
        json_decode_stored( $payload // '' );
    };
    return $self->_loop_record_confirms( $state, $name, $pid, $dir, undef );
}

# _is_managed_loop_in_scope($pid, $name, $scope)
# The one loop identity gate, in a named scope: the runtime
# key (where one is known), the state root, and the record
# judgement for that scope. See _is_managed_loop for the
# channels; a readable marker naming another key or root
# refuses outright in every scope.
# Input: pid, collector name and scope hash reference.
# Output: boolean managed flag.
sub _is_managed_loop_in_scope {
    my ( $self, $pid, $name, $scope ) = @_;
    return 0 if !$pid || !kill 0, $pid;
    return 0 if !$self->_same_pid_namespace($pid);
    my $key     = $scope->{key};
    my $runtime = $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_LOOP_RUNTIME' );
    return 0
      if defined $runtime && $runtime ne ''
      && ( !defined $key || $runtime ne $key );
    my $root = $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_RUNTIME_ROOT' );

    # The scope root is resolved only where a readable root
    # marker asks for it: the current scope's state_root
    # rewrites its own metadata, which a probe of a dead or
    # markerless holder never used to do.
    my $scope_root = defined $root
      ? ( ref( $scope->{root} ) eq 'CODE' ? $scope->{root}->() : $scope->{root} )
      : undef;
    return 0
      if defined $root && $root ne '' && defined $scope_root
      && $root ne $scope_root;
    my $marker = $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_LOOP_NAME' );
    return 1
      if defined $marker && $marker eq $name
      && ( ( defined $runtime && defined $key && $runtime eq $key )
        || ( defined $root && defined $scope_root && $root eq $scope_root ) );
    # Issue 479: the token-exact record is judged before the title.
    # Both prove the same loop, but on Windows the title is a
    # PowerShell CIM query and the record's token is another, so a
    # proven loop paid both on every probe - running_loops over two
    # loops took about 17 seconds under load in proof 1246, long
    # enough for a short-lived loop to end inside its own listing.
    # A record that proves nothing (missing, tokenless, another
    # holder) returns without a token query wherever it can, and
    # the launch-argv road below is unchanged for loops with no
    # proving record.
    return 1 if $scope->{record}->();
    return 0 if !defined $key;
    my $title = $self->_read_process_title($pid);
    return 1
      if defined $title
      && $title =~ /\bcollector-loop-foreground\b/
      && $title =~ /--name\s+\Q$name\E(?:\s|\z|")/
      && $title =~ /--runtime\s+\Q$key\E\b/;
    return 0;
}

# _find_running_loop($name)
# Finds a supervisor loop already running for one collector by asking the
# process table, for use when no pidfile records it.
# Input: collector name string.
# Output: process id of a live managed loop, or undef when none is running.
#
# This exists because the pidfile is a record and not the authority. A record can
# be lost while the thing it describes keeps running, and when that happened here
# every subsequent start launched another supervisor process: 27 were alive at once for a
# singleton collector, each firing every 900 seconds, while stop knew about one
# and status reported none.
#
# /proc is read directly rather than shelling out to ps, because a process search
# spawned from here would match itself - a trap this project has already been
# caught by twice, once killing its own command and once reading a finished job
# as still running for four hours.
sub _find_running_loop {
    my ( $self, $name ) = @_;
    return if !defined $name || $name eq '';

    opendir my $dh, $PROCFS_ROOT or return;
    my @candidates = sort { $a <=> $b } grep { /\A[0-9]+\z/ } readdir $dh;
    closedir $dh;

    # Identity by TITLE, not by the environment marker. _is_managed_loop accepts
    # either, which is right when confirming a pid you already have - but the
    # marker is set into %ENV and every spawned child process INHERITS it, so a collector's
    # own worker is indistinguishable from its supervisor by that test. Searching
    # on it found two "supervisors" four pids apart: the loop and the command it
    # had just spawned. A supervisor sets its own title; a worker does not carry
    # its parent's.
    #
    # That inheritance hazard is gone now: the loop carries the marker in its
    # INITIAL environ (see _start_windows_loop_process) and _run_loop_child
    # deletes it from %ENV before spawning any worker, so no worker ever
    # carries it. The marker is therefore a safe second identity below, and
    # it is the one that works where the title cannot be observed at all -
    # under qemu user-mode emulation the guest's $0 write never reaches the
    # host's /proc, so the title check can never match there. A third
    # identity covers a loop started without the marker (by hand, or by an
    # older version): its helper command shape, collector-loop-foreground
    # --name <name>, is still visible in the spawn argv under qemu, and a
    # worker's command (collector-worker-foreground) never matches it.
    my $title = $self->_process_title($name);
    for my $pid (@candidates) {
        next if $pid == $$;

        # DD-1054: skip a candidate whose /proc/$pid/cmdline is READABLE but
        # EMPTY before ever calling _read_process_title - that is the ordinary,
        # permanent shape of a kernel thread (kworker, ksoftirqd, ...), never a
        # race, and _read_process_title falls back to spawning a `ps` SUBPROCESS
        # per pid when cmdline is empty. On a host with hundreds of kernel
        # threads that made every collector start/check scan cost one subprocess
        # spawn per thread - reproduced live: 943 empty-cmdline /proc entries on
        # one host made `d2 serve --foreground` hang 90+ seconds with zero
        # output whenever any skill declared a collector. An empty cmdline can
        # never equal $title (a non-empty string), so skipping it here costs
        # nothing correct and removes the pathological cost entirely. Only a
        # genuinely UNREADABLE cmdline (undef - the process vanished between
        # readdir and this read) cannot identify a live process either. Skip it
        # here instead of calling _read_process_title: that fallback starts ps,
        # which can spend seconds searching PATH for a PID that no longer exists.
        my $cmdline = $self->_read_proc_file("$PROCFS_ROOT/$pid/cmdline");
        next if !defined $cmdline || $cmdline eq '';

        my $running = $self->_read_process_title($pid);
        next if !defined $running || $running eq '';
        # A process carrying this collector's exact title while living in a
        # DIFFERENT pid namespace cannot be constructed from a test without a
        # container runtime.
        #
        # Every branch below is also scoped to this runtime
        # (_loop_runtime_matches): the process table is global, and a loop
        # from a dead run carries the same title, the same helper shape and
        # the same name marker as one from this run. Without the scope, a
        # fresh runtime adopted the dead run's loop and rewrote its pidfile
        # and state into the fresh root, so the orphan was never replaced
        # and never died across runs. A loop with no runtime identity at
        # all never matches: adoption fails closed. The scope's state
        # channel is what makes this work on Linux, where the loop's $0
        # assignment has already overwritten its own /proc environ with
        # spaces and its cmdline with the title, so neither the marker nor
        # the token is readable for a running loop there.
        return $pid if $running eq $title && $self->_same_pid_namespace($pid) && $self->_loop_runtime_matches( $pid, $name );
        # The loop's helper command shape, visible in the spawn argv even
        # where the $0 title is not (qemu user-mode emulation).
        return $pid
          if $running =~ /collector-loop-foreground\s+--name\s+\Q$name\E(?:\s|\z)/
          && $self->_same_pid_namespace($pid)
          && $self->_loop_runtime_matches( $pid, $name );
        # The pre-exec identity marker, safe here because the loop deletes
        # it from %ENV before spawning workers, so no worker carries it.
        my $marker = $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_LOOP_NAME' );
        return $pid if defined $marker && $marker eq $name && $self->_same_pid_namespace($pid) && $self->_loop_runtime_matches( $pid, $name );
    }
    return;
}

# _loop_start_token($pid)
# Issue 479: one process's start token, the same evidence
# the web gate reads - Linux procfs ticks, Windows CIM
# creation ticks as a digit string, and the whole-second
# creation epoch where that is all the platform gives
# (macOS, with its stated same-second weakness).
# Input: pid. Output: hash reference with ticks and/or
# started, or undef.
sub _loop_start_token {
    my ( $self, $pid ) = @_;
    return undef if !defined $pid || $pid !~ /^\d+$/;
    if ( is_windows() ) {
        my ( undef, $created, $ticks ) = $self->_worker_process_identity($pid);
        my %token;
        $token{ticks}   = "$ticks"        if defined $ticks;
        $token{started} = int($created) . '' if defined $created;
        return %token ? \%token : undef;
    }
    my %token;
    my $ticks = $self->_process_start_ticks_posix($pid);
    $token{ticks} = "$ticks" if defined $ticks;
    my $epoch = $self->_process_creation_epoch_posix($pid);
    $token{started} = int($epoch) . '' if defined $epoch;
    return %token ? \%token : undef;
}

# _loop_identity_fields($pid)
# The token and scope fields a loop record carries, read at
# spawn by the spawner or by the loop itself - never minted
# for a holder somebody merely found.
# Input: pid. Output: hash of record fields.
sub _loop_identity_fields {
    my ( $self, $pid ) = @_;
    my %fields = ( kind => 'collector' );
    if ( $self->{paths} ) {
        $fields{runtime} = $self->{paths}->state_root;
        $fields{home}    = $self->{paths}->home;
    }
    my $token = eval { $self->_loop_start_token($pid) };
    if ($token) {
        $fields{startticks} = $token->{ticks}   if defined $token->{ticks};
        $fields{starttime}  = $token->{started} if defined $token->{started};
    }
    return %fields;
}

# _state_confirms_managed_loop($name, $pid)
# Confirms a managed collector loop from persisted loop-state metadata when the
# process marker or title is not observable yet.
# Input: collector name string and process id integer.
# Output: boolean managed flag.
sub _state_confirms_managed_loop {
    my ( $self, $name, $pid ) = @_;
    return 0 if !defined $name || $name eq '';
    return 0 if !$pid || !kill 0, $pid;
    my $state = eval { $self->loop_state($name) };
    return $self->_loop_record_confirms(
        $state, $name, $pid,
        $self->{paths} ? $self->{paths}->state_root : undef,
        $self->{paths} ? $self->{paths}->home       : undef );
}

# _loop_record_confirms($state, $name, $pid, $root, $home)
# The one loop-record rule, for the current runtime's record
# and a scanned root's alike: pid, name, title and kind exact,
# the runtime and home the scope knows exact where the record
# names them, and the start token exact against the live
# holder. A scope that knows no home (a scanned root) asks
# for none.
# Input: record hash or undef, name, pid, state root or undef,
# home or undef. Output: boolean.
sub _loop_record_confirms {
    my ( $self, $state, $name, $pid, $root, $home ) = @_;
    return 0 if !defined $name || $name eq '';
    return 0 if !$pid || !kill 0, $pid;
    return 0 if !$state || ref($state) ne 'HASH';
    return 0 if ( $state->{pid} || 0 ) != $pid;
    return 0 if ( $state->{name} || '' ) ne $name;
    return 0 if ( $state->{process_name} || '' ) ne $self->_process_title($name);
    return 0 if ( $state->{status} || '' ) eq 'stopped';

    # Issue 479 F-C: pid, name and title in a file are a
    # claim, not identity - a stale tokenless state naming
    # a stranger signalled that stranger. The record proves
    # the holder only in this runtime/home scope with its
    # start token rechecked exact against the live process,
    # the web gate's record rule in the runner's own record.
    # A record with no token (an older version's loop) is
    # discovery only; the loop's own next state write stamps
    # its token, so a living loop proves itself again.
    return 0
      if defined $root && defined $state->{runtime}
      && $state->{runtime} ne $root;
    return 0
      if defined $home && defined $state->{home}
      && $state->{home} ne $home;
    # Kind is read, not assumed from the file the record
    # sits in: a serve, supervisor or ajax record copied
    # into a collector state proves no collector, token
    # exact and all. Every token a loop record carries was
    # stamped beside its kind, so a token with no collector
    # kind is no loop record either.
    return 0 if ( $state->{kind} || '' ) ne 'collector';
    return 0 if !defined $state->{startticks} && !defined $state->{starttime};
    my $token = $self->_loop_start_token($pid) or return 0;
    return "$state->{startticks}" eq $token->{ticks} ? 1 : 0
      if defined $state->{startticks} && defined $token->{ticks};
    return "$state->{starttime}" eq $token->{started} ? 1 : 0
      if defined $state->{starttime} && defined $token->{started};
    return 0;
}


# _read_process_title($pid)
# Reads the command line title for a process.
# Input: process id integer.
# Output: process title string or undef.
sub _read_process_title {
    my ( $self, $pid ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-585). The ps fallback
    # below runs whenever /proc is unreadable for this pid, which is the ordinary
    # case for a process that vanished between readdir and the read. ps then exits
    # 1 and leaves $? at 256 - and Perl's exit status is whatever $? holds at exit.
    # A caller doing this inside an END block therefore inherits a false failure:
    # t/153 walked /proc in its END, one vanished pid poisoned $?, and Test::Builder
    # (whose END runs after, since END blocks are last-in-first-out) turned it into
    # "exited with 256" and failed the file at 255 with all 15 subtests passing.
    # CI run 32011417394 died exactly that way. Containing $? here fixes it for
    # every caller rather than for the one test that noticed.
    local $?;
    return if !defined $pid;
    my $proc = "/proc/$pid/cmdline";
    my $cmdline = $self->_read_proc_file($proc);
    if ( defined $cmdline && $cmdline ne '' ) {
        $cmdline =~ s/\0/ /g;
        $cmdline =~ s/\s+$//;
        return $cmdline;
    }

    if ( is_windows() ) {
        # ps does not exist on Windows, so read the command line from
        # the Windows process table via CIM, the same source
        # RuntimeManager::_ps_processes uses: a $0 assignment never
        # rewrites the Windows launch command line, but a child spawned
        # with the assignment in its arguments still carries it there.
        # The command line is the FULL launch command, not just the
        # title: the title rides inside it as a quoted argument, so a
        # token at its end is followed by a closing quote. Token
        # matches must therefore accept any non-word terminator (a word
        # boundary), not just whitespace or end of string.
        # The CIM -Filter keeps this to the one pid at the
        # provider; a Where-Object pipeline enumerated the whole
        # process table first and filtered afterwards (issue 479,
        # proof 1246). The command line
        # is flattened to one line first, mirroring _ps_processes, so a
        # child spawned with a multi-line -e script cannot split the
        # output. A pid the table no longer lists is simply unknown.
        # Callers already treat undef as unknown; spawning cmd.exe for
        # a ps that can never exist would only waste a process and
        # surface its "not recognized" text through the capture.
        return if !defined $pid || $pid !~ /^\d+$/;
        my $powershell = _powershell_command;
        return if !length $powershell;
        # The pid is interpolated with %d, never as a bare string: the
        # q{} literal below holds balanced braces throughout, so a
        # concatenation inside it would silently become part of the
        # script text instead of Perl code.
        my $script = sprintf(
            q{$ErrorActionPreference = 'Stop'; Get-CimInstance Win32_Process -Filter 'ProcessId = %d' | ForEach-Object { $cmd = $_.CommandLine; if ($null -eq $cmd) { $cmd = '' }; $cmd = $cmd -replace '\s+', ' '; [Console]::Out.WriteLine($cmd) }},
            $pid,
        );
        my ( $title, $stderr, $exit_code ) = capture {
            _bounded_system( $powershell, '-NoLogo', '-NoProfile', '-Command', $script );
            return $? >> 8;
        };
        # Issue 618: unknown refuses. A hung title scan made
        # a live loop unrecognized, so its stop marked it
        # stopped and destroyed its record over it.
        _refuse_unknown_stop_scan( $exit_code, 'collector process title', $stderr );
        return if defined $exit_code && $exit_code != 0;
        return if !defined $title;
        $title =~ s/\s+$//;
        return if $title eq '';
        return $title;
    }

    my ( $title, $stderr, $exit_code ) = capture {
        _bounded_system 'ps', '-o', 'args=', '-p', $pid;
        return $? >> 8;
    };
    _refuse_unknown_stop_scan( $exit_code, 'collector process title', $stderr, undef, $title, 1, $pid );
    return if defined $exit_code && $exit_code != 0;
    $title =~ s/\s+$// if defined $title;
    return $title;
}

# _read_process_state($pid)
# Reads one process state code so lifecycle checks can distinguish live
# processes from unreapable zombie entries.
# Input: process id integer.
# Output: one-letter process state string or undef.
sub _read_process_state {
    my ( $self, $pid ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-585). The ps fallback
    # below runs whenever /proc is unreadable for this pid, which is the ordinary
    # case for a process that vanished between readdir and the read. ps then exits
    # 1 and leaves $? at 256 - and Perl's exit status is whatever $? holds at exit.
    # A caller doing this inside an END block therefore inherits a false failure:
    # t/153 walked /proc in its END, one vanished pid poisoned $?, and Test::Builder
    # (whose END runs after, since END blocks are last-in-first-out) turned it into
    # "exited with 256" and failed the file at 255 with all 15 subtests passing.
    # CI run 32011417394 died exactly that way. Containing $? here fixes it for
    # every caller rather than for the one test that noticed.
    local $?;
    my $proc = "/proc/$pid/stat";
    my $stat = $self->_read_proc_file($proc);
    if ( defined $stat && $stat ne '' && $stat =~ /^\d+\s+\(.*\)\s+(\S)/s ) {
        return $1;
    }

    if ( is_windows() ) {
        # As _read_process_title above: ps does not exist on Windows, so
        # a state that procfs did not supply is simply unavailable and
        # the callers treat undef as unknown.
        return;
    }

    my ( $state, undef, $exit_code ) = capture {
        _bounded_system 'ps', '-o', 'stat=', '-p', $pid;
        return $? >> 8;
    };
    return if defined $exit_code && $exit_code != 0;
    $state =~ s/^\s+|\s+$//g if defined $state;
    return if !defined $state || $state eq '';
    return substr( $state, 0, 1 );
}

# _read_proc_file($file)
# Reads a procfs file when it is available.
# Input: file path string.
# Output: file content string or undef.
sub _read_proc_file {
    my ( $self, $file ) = @_;
    return if !-r $file;
    open my $fh, '<', $file or return;
    local $/;
    return scalar <$fh>;
}



# _pending_loop_state_file($file)
# Builds the per-writer staging path _write_loop_state writes to before the
# atomic rename into $file. Its own sub (matching the pattern in
# Auth.pm/Collector.pm/SessionStore.pm/Zipper.pm) exists so a coverage test
# can exercise the real path-generation logic directly. DD-850: pid+wall-
# clock-second alone is NOT collision-safe (see DD-848) - the per-process
# monotonic counter below guarantees no two calls from one process ever
# collide, whatever the timing; cross-process collision remains prevented
# by pid uniqueness among live processes.
# Input: final destination file path string.
# Output: staging file path string.
my $_loop_state_seq = 0;

sub _pending_loop_state_file {
    my ( $self, $file ) = @_;
    return sprintf '%s.%s.%s.%s.pending', $file, $$, time, ++$_loop_state_seq;
}

# _write_loop_state($name, $data)
# Atomically writes loop lifecycle metadata for a collector.
# Input: collector name string and partial state hash reference.
# The data may carry one directive key, _started_at_fallback, which
# is consumed here and never written: a caller whose data started_at
# was read from the recorded state passes its own seed under that
# key, and when the state on disk at this write has no started_at
# of its own (the file was lost or torn since the caller's read),
# the written state takes the fallback instead of the recorded value
# carried across the loss. While the record stands, the fallback
# never fires.
# Output: merged state hash reference.
sub _write_loop_state {
    my ( $self, $name, $data ) = @_;
    my $file = $self->_statefile($name);
    my $existing = eval { $self->loop_state($name) };
    # Issue 733: a state file holding a non-hash payload (the []
    # record) is no record at all for the merge - dereferencing it
    # as a hash died raw 'Not a HASH reference' inside the adopt
    # write, which is a crash shape, never a qualified outcome.
    $existing = {} if ref($existing) ne 'HASH';
    my %data = %{ $data || {} };
    my $started_at_fallback = delete $data{_started_at_fallback};
    my %state = (
        %$existing,
        %data,
        name => $name,
    );

    # A malformed or empty token is not identity proof. Drop
    # each malformed field before self-knowledge is applied;
    # a live stranger without a valid token must not be
    # published as this runtime's process.
    delete $state{startticks}
      if defined $state{startticks} && $state{startticks} !~ /\A[1-9]\d*\z/;
    delete $state{starttime}
      if defined $state{starttime} && $state{starttime} !~ /\A[1-9]\d*\z/;

    # Issue 479: a token belongs to one generation. A write
    # naming a different pid than the record held, carrying
    # no token of its own, drops the old generation's token
    # instead of merging it onto the new pid; and a loop
    # writing its own state stamps its own token when the
    # record has none - self-knowledge, the backstop for a
    # failed spawn read or a record lost while it lived.
    if ( defined $data{pid} && defined $existing->{pid}
        && $data{pid} != $existing->{pid}
        && !exists $data{startticks} && !exists $data{starttime} )
    {
        delete @state{qw(startticks starttime)};
    }
    if ( ( $state{pid} || 0 ) == $$
        && !defined $state{startticks} && !defined $state{starttime} )
    {
        %state = ( %state, $self->_loop_identity_fields($$) );
    }
    # Issue 617: a live pid is published only with its
    # token. Self was stamped above from self-knowledge;
    # another live pid with none is dropped, never minted
    # proven own from a stranger's token, and a failed self
    # read drops the pid too - never tokenless.
    if ( defined $state{pid} && $state{pid} =~ /^\d+$/ && $state{pid} > 0
        && !defined $state{startticks} && !defined $state{starttime}
        && kill( 0, $state{pid} ) )
    {
        delete $state{pid};
    }
    if (   defined $started_at_fallback
        && !defined $existing->{started_at}
        && defined $state{started_at} )
    {
        $state{started_at} = $started_at_fallback;
    }
    my $tmp = $self->_pending_loop_state_file($file);
    open my $fh, '>', $tmp or die "Unable to write $tmp: $!";
    my $write_error;
    print {$fh} json_encode_stored( \%state )
      or $write_error = "Unable to write $tmp: $!";
    my $closed = CORE::close $fh;
    $write_error ||= "Unable to close $tmp: $!" if !$closed;
    if ( defined $write_error ) {
        unlink $tmp or warn "Unable to remove incomplete loop-state staging file $tmp: $!\n"
          if -e $tmp || -l $tmp;
        die "$write_error\n";
    }
    if ( is_windows() ) {
        sleep 0.05;
    }
    else {
        $self->{paths}->secure_file_permissions($tmp);
    }
    $self->_replace_state_file( $tmp, $file );
    $self->{paths}->secure_file_permissions($file);
    return \%state;
}




# _replace_path_via_powershell($source, $target)
# Uses the native Windows Move-Item path as a last-resort file replacement
# fallback when Perl's in-process rename fails inside a collector child-process
# flow.
# Input: source file path and destination file path.
# Output: boolean success flag and optional failure text string.
sub _replace_path_via_powershell {
    my ( $self, $source, $target ) = @_;

    # DD-597: system() below mutates the caller's global $? as a side effect;
    # without this guard that stays set in the caller's process after this
    # sub returns.
    local $?;
    return ( 0, '' ) if !is_windows();
    my $powershell = _powershell_command;
    return ( 0, 'Unable to resolve a PowerShell executable for Windows state-file replacement' )
      if !defined $powershell || $powershell eq '';
    my @script = (
        q{$ErrorActionPreference = 'Stop'},
        'Move-Item -LiteralPath '
          . _powershell_single_quote($source)
          . ' -Destination '
          . _powershell_single_quote($target)
          . ' -Force',
    );
    my ( $stdout, $stderr, $exit_code ) = capture {
        _bounded_system $powershell, '-NoLogo', '-NoProfile', '-Command', join '; ', @script;
        return $? >> 8;
    };
    return ( 1, '' ) if $exit_code == 0;
    return ( 0, join '', grep { $_ ne '' } $stderr, $stdout );
}


# _windows_background_loop_command($name)
# Builds the detached helper command used to host one collector loop on
# Windows without entering the pseudo-fork code path.
# Input: collector name string.
# Output: command list suitable for Start-Process.
sub _windows_background_loop_command {
    my ( $self, $name ) = @_;
    my $core = $self->_dashboard_core_helper_path('collector-loop-foreground');
    my $perl = $self->_current_perl_command;
    # The --runtime token is the argv-visible runtime identity: it is the
    # one channel readable on every platform (CIM CommandLine on Windows,
    # host /proc cmdline under qemu), and the finder scopes its helper-shape
    # branch through it. The token is identity for observers, not an input
    # the loop acts on - the helper accepts and ignores it.
    return (
        $perl,
        $self->_perl_library_args,
        $core,
        'collector-loop-foreground',
        '--name',
        $name,
        '--runtime',
        $self->_runtime_state_key,
    );
}

# _windows_background_worker_command($name, $loop_pid)
# Builds the detached helper command used to host one collector worker on
# Windows when the loop schedule allows overlapping runs.
# Input: collector name string and owning loop pid integer.
# Output: command list suitable for Start-Process.
sub _windows_background_worker_command {
    my ( $self, $name, $loop_pid ) = @_;
    my $core = $self->_dashboard_core_helper_path('collector-worker-foreground');
    my $perl = $self->_current_perl_command;
    return (
        $perl,
        $self->_perl_library_args,
        $core,
        'collector-worker-foreground',
        '--name',
        $name,
        '--loop-pid',
        $loop_pid,
    );
}


# _spawn_windows_background_command(@command[, \%options])
# Launches one detached background Windows helper command and returns the
# spawned pid.
# Input: command list, plus an optional trailing options hashref. The only
# option read today is `env`, extra environment variables for the child.
# On Windows the GoRoutine wrapper merges them into the parent environ for
# the duration of the spawn, so the child inherits them in its initial
# environ at creation; on POSIX the native spawn passes the parent environ
# verbatim and never reads the option, so a caller that needs a marker in
# the child's initial environ localizes it into its own %ENV for the spawn
# call instead (see _start_windows_loop_process). A post-exec $ENV
# assignment is never a substitute: the kernel environ block is fixed at
# exec, so it is invisible to /proc readers on every platform.
# Output: spawned pid integer.
sub _spawn_windows_background_command {
    my ( $self, @command ) = @_;
    require Developer::Dashboard::GoRoutine;
    my $stdout_log = $self->{files}->collector_log;
    my $options = {};
    if ( @command && ref( $command[-1] ) eq 'HASH' ) {
        $options = pop @command;
    }
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        \@command,
        {
            stdin  => File::Spec->devnull(),
            stdout => $stdout_log,
            stderr => $stdout_log . '.stderr',
            ( defined $options->{env} ? ( env => $options->{env} ) : () ),
        },
    );
    die "Unable to launch detached collector process\n" if !$pid;
    return $pid;
}



# _cleanup_loop_files($name, $expected, $workers_stopped, $mark_stopped, $record_user_stop)
# Removes persisted loop files only while the publication lock protects the
# expected generation and no active worker records remain.
# Input: collector name string and expected state hash or state-absent snapshot.
#        booleans for worker completion, status recording, and user-stop state.
# Output: true when cleanup ran, false when current files must be retained.
sub _cleanup_loop_files {
    my ( $self, $name, $expected, $workers_stopped, $mark_stopped,
        $record_user_stop ) = @_;
    return $self->_with_loop_publication_lock( $name, sub {
        my $state_file = $self->_statefile($name);
        my $pidfile = $self->_pidfile($name);
        my $current;
        if ( -e $state_file || -l $state_file ) {
            return 0 if -l $state_file;
            $current = eval { $self->loop_state($name) };
            return 0 if ref($current) ne 'HASH';
            return 0 if ref($expected) ne 'HASH' || $expected->{state_absent};
            for my $key (qw(pid runtime home kind)) {
                next if !defined $expected->{$key} && !defined $current->{$key};
                return 0 if !defined $expected->{$key} || !defined $current->{$key}
                  || "$expected->{$key}" ne "$current->{$key}";
            }
            return 0 if !_tokens_exact(
                { ticks => $expected->{startticks}, started => $expected->{starttime} },
                { ticks => $current->{startticks}, started => $current->{starttime} },
            );
            my $workers = $current->{active_worker_pids};
            return 0 if !$workers_stopped && ref($workers) eq 'ARRAY' && @{$workers};
        }
        elsif ( ref($expected) eq 'HASH' && !$expected->{state_absent} ) {
            return 0 if -e $pidfile || -l $pidfile;
            # The loop may have handled TERM and removed both files itself.
            # With no pidfile there is no replacement generation to adopt;
            # continue so the caller can reconcile status under this lock.
        }
        if ( ref($expected) eq 'HASH' && $expected->{state_absent}
            && defined $expected->{pidfile_pid} && -f $pidfile )
        {
            my $recorded = eval { slurp_file($pidfile) };
            chomp $recorded if defined $recorded;
            return 0 if !defined $recorded || $recorded ne "$expected->{pidfile_pid}";
        }
        if ($mark_stopped) {
            my $recorded = eval {
                if ($record_user_stop) {
                    $self->{collectors}->record_stopped($name);
                }
                else {
                    $self->{collectors}->clear_running($name);
                }
                1;
            };
            if ( !$recorded ) {
                my $error = $@ || 'unknown status error';
                chomp $error;
                warn "Unable to record collector '$name' stopped status: $error\n";
                return 0;
            }
        }
        my $cleanup_ok = 1;
        for my $file ( $state_file, $pidfile ) {
            next if !-e $file && !-l $file;
            my ( $removed, $error );
            {
                local $! = 0;
                $removed = $self->_unlink_path($file);
                $error = "$!" if !$removed;
            }
            next if $removed && !-e $file && !-l $file;
            $error = 'path remains after removal attempt'
              if !defined $error || $error eq '';
            warn "Unable to remove collector state file $file: $error\n";
            $cleanup_ok = 0;
            last;
        }
        return $cleanup_ok ? 1 : 0;
    } );
}

# _with_loop_publication_lock($name, $callback)
# Serialises loop start or adoption and stale cleanup for one collector name.
# Input: collector name string and callback code reference.
# Output: callback result in the caller's context; dies on lock errors.
sub _with_loop_publication_lock {
    my ( $self, $name, $callback ) = @_;
    die 'Collector lock name is required' if !defined $name || $name eq '';
    die 'Collector lock callback is required' if ref($callback) ne 'CODE';
    if ( $LOOP_PUBLICATION_LOCK_DEPTH{$name} ) {
        return $callback->();
    }
    my $lockfile = File::Spec->catfile(
        $self->{paths}->collectors_root, ".${name}.publication.lock" );
    open my $lock, '>>', $lockfile or die "Unable to open collector publication lock $lockfile: $!";
    if ( !_lock_file_until_stop_deadline( $lock, $lockfile, 'collector publication' ) ) {
        close $lock or die "Unable to close expired collector publication lock $lockfile: $!";
        return 0;
    }
    local $LOOP_PUBLICATION_LOCK_DEPTH{$name} = 1;
    my $wantarray = wantarray;
    my ( @result, $result );
    if ($wantarray) {
        @result = $callback->();
    }
    elsif ( defined $wantarray ) {
        $result = $callback->();
    }
    else {
        $callback->();
    }
    close $lock or die "Unable to close collector publication lock $lockfile: $!";
    return $wantarray ? @result : $result;
}







# _detach_process_session()
# Detaches the current collector loop from the parent session when the active
# platform supports POSIX setsid.
# Input: none.
# Output: true value after detaching or after explicitly skipping setsid on
# platforms that do not implement it.
sub _detach_process_session {
    my ($self) = @_;
    return 1 if is_windows();
    setsid();
    return 1;
}

# _scrub_coverage_environment()
# Removes Devel::Cover-specific environment variables from managed collector
# children so daemonized loop processes do not inherit repository test
# instrumentation.
# Input: none.
# Output: none.
sub _scrub_coverage_environment {
    my ($self) = @_;
    return if !$self->_coverage_instrumentation_active;
    delete @ENV{qw(PERL5OPT HARNESS_PERL_SWITCHES)};
    return;
}

# _coverage_instrumentation_active()
# Detects whether the current process environment requests Devel::Cover
# instrumentation.
# Input: none.
# Output: boolean true when PERL5OPT or HARNESS_PERL_SWITCHES mentions
# Devel::Cover.
sub _coverage_instrumentation_active {
    my ($self) = @_;
    my $perl5opt = join ' ', grep { defined && $_ ne '' } @ENV{qw(PERL5OPT HARNESS_PERL_SWITCHES)};
    return $perl5opt =~ /Devel::Cover/ ? 1 : 0;
}

# _schedule_mode($job)
# Resolves the schedule mode of one collector job: an explicit schedule wins,
# otherwise a cron expression, then an interval, and finally manual.
# Input: collector job hash reference.
# Output: schedule mode string (cron, interval, manual, or the explicit value).
sub _schedule_mode {
    my ( $self, $job ) = @_;
    return $job->{schedule} if $job->{schedule};
    return 'cron'           if $job->{cron};
    return 'interval'       if $job->{interval};
    return 'manual';
}

# _job_is_due($job, $name)
# Decides whether the current loop tick should execute the collector job.
# Input: collector job hash reference and collector name string.
# Output: boolean due flag.
sub _job_is_due {
    my ( $self, $job, $name ) = @_;
    my $mode = $self->_schedule_mode($job);
    return 0 if $mode eq 'manual';
    return 1 if $mode eq 'interval';
    return $self->_cron_due( $job->{cron}, $name );
}

# _cron_due($expr, $name)
# Checks cron timing and de-duplicates within a single cron slot.
# Input: cron expression string and collector name string.
# Output: boolean due flag.
sub _cron_due {
    my ( $self, $expr, $name ) = @_;
    # A missing or malformed cron expression must not become an every-second
    # schedule. A fully-wildcard "* * * * *" still reaches the per-minute
    # last_cron_slot de-duplication below.
    my ( $fields, $error ) = _parse_cron_expression($expr);
    return 0 if $error;
    return 0 if !Developer::Dashboard::CronSchedule::cron_fields_match_now($fields);
    my @now = localtime();

    my $state = $self->loop_state($name) || {};
    my $stamp = strftime( '%Y-%m-%dT%H:%M%z', @now );
    return 0 if ( $state->{last_cron_slot} || '' ) eq $stamp;
    $self->_write_loop_state( $name, { last_cron_slot => $stamp } );
    return 1;
}

# The cron parser cluster (_parse_cron_expression through _cron_match)
# was extracted into Developer::Dashboard::CronSchedule - it is pure
# parsing and matching with no instance state, and IndicatorStore
# needs the same matcher for the cron paused indicator. These are
# thin one-line forwarders so every existing caller keeps working
# unchanged; _cron_due above keeps only the firing de-duplication.
sub _parse_cron_expression { return Developer::Dashboard::CronSchedule::parse_cron_expression(@_); }
sub _parse_cron_field      { return Developer::Dashboard::CronSchedule::parse_cron_field(@_); }
sub _cron_value            { return Developer::Dashboard::CronSchedule::cron_value(@_); }
sub _cron_wday_normalize   { return Developer::Dashboard::CronSchedule::cron_wday_normalize(@_); }
sub _cron_match            { return Developer::Dashboard::CronSchedule::cron_match(@_); }

# DD-947: this cluster (run_command through exit_code_from_status) was
# extracted into Developer::Dashboard::CommandRunner - confirmed zero
# instance-state ($self->{...}) dependency before the move. These are
# thin one-line forwarders so every existing caller of $self->_run_command
# etc. keeps working unchanged.
sub _run_command                { my $self = shift; return Developer::Dashboard::CommandRunner::run_command(@_); }
sub _await_windows_command      { my $self = shift; return Developer::Dashboard::CommandRunner::await_windows_command(@_); }
sub _spawn_windows_command      { my $self = shift; return Developer::Dashboard::CommandRunner::spawn_windows_command(@_); }
sub _record_command_pid         { my $self = shift; return Developer::Dashboard::CommandRunner::record_command_pid(@_); }
sub _command_launcher_argv      { my $self = shift; return Developer::Dashboard::CommandRunner::command_launcher_argv(@_); }
sub _command_pid_from_file      { my $self = shift; return Developer::Dashboard::CommandRunner::command_pid_from_file(@_); }
sub _await_command_pid          { my $self = shift; return Developer::Dashboard::CommandRunner::await_command_pid(@_); }
sub _forward_command_signal     { my $self = shift; return Developer::Dashboard::CommandRunner::forward_command_signal(@_); }
sub _terminate_command_process  { my $self = shift; return Developer::Dashboard::CommandRunner::terminate_command_process(@_); }
sub _exit_code_from_status      { return Developer::Dashboard::CommandRunner::exit_code_from_status(@_); }

# _run_code(%args)
# Executes Perl collector code with captured stdout/stderr and timeout handling.
# Input: source code string, cwd path, env hash, and timeout_ms.
# Output: list of stdout, stderr, exit_code, and timed_out flag.
sub _run_code {
    my ( $self, %args ) = @_;
    my $code       = $args{source};
    my $cwd        = $args{cwd};
    my $env        = ref( $args{env} ) eq 'HASH' ? $args{env} : {};
    my $timeout_ms = $args{timeout_ms} || 30_000;

    my $old = current_working_directory();
    chdir $cwd or die "Unable to chdir to $cwd: $!";
    local @ENV{ keys %$env } = values %$env if %$env;
    my $timed_out = 0;
    my ( $stdout, $stderr, $exit_code ) = capture {
        local $SIG{ALRM} = sub { die "__COLLECTOR_TIMEOUT__\n" };
        # Issue 552: code mode keeps the millisecond promise;
        # Time::HiRes::alarm is unimplemented on Windows, where
        # the whole-second alarm is the route.
        if ( $^O eq 'MSWin32' ) { alarm( int( ( $timeout_ms + 999 ) / 1000 ) ) }
        else { Time::HiRes::alarm( $timeout_ms / 1000 ) }
        my $result = eval $code;
        if ($@) {
            if ( $@ =~ /__COLLECTOR_TIMEOUT__/ ) {
                $timed_out = 1;
                alarm(0);
                return 124;
            }
            my $error = $@;
            print STDERR $error;
            alarm(0);
            return 255;
        }
        alarm(0);
        return ( defined $result && $result =~ /\A-?\d+\z/ ) ? $result : 0;
    };
    alarm(0);
    chdir $old or die "Unable to restore cwd to $old: $!";
    return ( $stdout, $stderr, $exit_code, $timed_out );
}

# _shutdown_loop($name)
# Persists shutdown state and exits a managed collector child.
# Input: collector name string.
# Output: never returns.
sub _shutdown_loop {
    my ( $self, $name, $status, $active_workers ) = @_;
    my $workers_stopped = ref($active_workers) ne 'HASH'
      || $self->_terminate_loop_workers(
        $active_workers,
        { name => $name, loop_pid => $$, recorded_at => undef },
      );

    # Issue 479: the verdict is honoured. Workers refused
    # or still standing keep the loop record exactly as it
    # stands - pidfile, running state, recorded worker set
    # and all - so the stopper's sweep still has something
    # true to work from. Writing stopped and cleaning both
    # files away over workers just reported standing was
    # the road this closes. The loop still exits: it was
    # told to stop, and its record, not its life, is what
    # the survivors need kept.
    if ( !$workers_stopped ) {
        warn "d2 stop: collector '$name' workers refused or "
          . "still standing; loop record retained, not stopped "
          . "and cleaned away\n";
        exit 0;
    }
    $self->_write_loop_state(
        $name,
        {
            pid          => $$,
            process_name => $self->_process_title($name),
            status       => $status || 'stopped',
            heartbeat_at => _now_iso8601( tz => "local" ),
            stopped_at   => _now_iso8601( tz => "local" ),
        }
    );
    my $final_state = eval { $self->loop_state($name) };
    if ( $@ || ref $final_state ne 'HASH' ) {
        my $error = $@ || 'final loop state is absent or not a hash';
        chomp $error;
        warn "d2: collector '$name' shutdown state cannot be read; preserving loop files: $error\n";
        exit 0;
    }
    $self->_cleanup_loop_files( $name, $final_state, $workers_stopped );
    exit 0;
}

# _signal_stop()
# Signal handler entrypoint for managed collector children.
# Input: none.
# Output: never returns when a managed runner is active.
sub _signal_stop {
    my ($signal) = @_;

    # Record WHICH signal stopped the loop. Perl hands the handler the signal
    # name and this threw it away, so a collector that stopped left no trace of
    # why - the state said 'stopped' and the pidfile was gone, which is
    # indistinguishable from an orderly shutdown, a watchdog, and somebody's
    # stray kill. That ambiguity cost hours on DD-532, where a supervisor was
    # being signalled during batch test runs and every investigation started
    # from "it died" rather than "it was told to stop".
    eval {
        $SIGNAL_RUNNER->{collectors}->append_log_entry(
            $SIGNAL_LOOP_NAME,
            happened_at => _now_iso8601( tz => "local" ),
            source      => 'loop stopped by signal',
            error       => 'SIG' . ( $signal // 'unknown' ) . " received by pid $$",
        );
    };

    $SIGNAL_RUNNER->_shutdown_loop( $SIGNAL_LOOP_NAME, 'stopped', $SIGNAL_LOOP_WORKERS );
}

1;

__END__

=head1 NAME

Developer::Dashboard::CollectorRunner - collector execution and loop management

=head1 SYNOPSIS

  my $runner = Developer::Dashboard::CollectorRunner->new(...);
  my $result = $runner->run_once($job);

=head1 DESCRIPTION

This module runs collector jobs on demand and as managed background loops. It
handles scheduling, timeout enforcement, process naming, persisted loop
state, shell-command collectors, Perl-code collectors, and TT-backed
collector indicator icon rendering from stdout JSON. Collector working
directories resolve built-in accessors and configured path aliases, followed
by skill-qualified aliases provided by installed C<lib/Folder.pm> modules.

=head1 CRON SCHEDULING

Managed loops infer cron mode from a non-empty C<cron> property or accept the
explicit C<schedule =E<gt> 'cron'> setting. The expression must contain exactly
five fields: minute, hour, day of month, month, and day of week. The parser
supports numeric values, comma-separated lists, ranges, range steps,
C<*/step>, and case-insensitive month and weekday names. Sunday may be 0 or 7.
When both date fields are restricted, either a day-of-month or day-of-week
match makes the date due. The loop evaluates machine-local time once per
second and persists the last matching minute to prevent duplicate runs.

Missing, empty, malformed, out-of-range, or overlong expressions are rejected
before a loop process is spawned. This keeps a bad configuration from turning
into an every-second job. See the user-facing dashboard documentation for the
C<config/config.json> example and accepted syntax.

=head1 METHODS

=head2 new, run_once, start_loop, stop_loop, running_loops, loop_state

Construct and manage collector execution.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module manages live collector execution. It turns stored collector jobs into processes, captures their output, updates collector state files, renders TT-backed collector indicator icons from stdout JSON when configured, tracks pid ownership, and exposes the start/stop/restart/run/status lifecycle used by the CLI and web-facing status features.

=head1 WHY IT EXISTS

It exists because collector process control is more than a single C<system()> call. The dashboard needs a single owner for pid validation, output capture, environment preparation, enabled/disabled state, and restart behavior so the prompt and browser status strip can trust the result.

=head1 WHEN TO USE

Use this file when changing collector process spawning, pid validation, restart semantics, background job cleanup, TT-backed indicator icon rendering, the contract between collector execution and persisted collector state, or how the collector's C<cwd> value resolves from path aliases.

=head1 HOW TO USE

Construct it with the path registry and collector store, then call the lifecycle methods for one collector name. Keep process-management behavior and TT-backed collector icon rendering here; the CLI wrappers should only parse arguments and print the returned state.

For C<run_once>, a relative C<cwd> first checks built-in directory accessors,
then configured aliases from merged d2 config, then a qualified skill
C<Folder.pm> method (for example C<collectorpaths.workspace>). If no alias
applies, an existing relative directory remains valid. Config aliases win over
skill methods with the same name; skill aliases are read-only.

A job may declare the variables for its command in an C<environment> block
(the C<config.json> entry shape) instead of prefixing the command string.
C<run_once> merges the block over the older C<env> field into one effective
environment, applies it to that command's run only, and persists both the
merged environment and the block itself, so a reloaded job keeps its
declared pairs. The runner process's own environment is never modified.

=head1 WHAT USES IT

It is used by the C<d2 collector ...> command family, by runtime restart/stop flows that manage collectors together with the web process, and by collector/runtimemanager regression tests.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::CollectorRunner -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/02-indicator-collector.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
