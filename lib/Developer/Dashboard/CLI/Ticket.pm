package Developer::Dashboard::CLI::Ticket;

use strict;
use warnings;

our $VERSION = '6.59';

my $DOCKER_WORKSPACE_CONFIGS = '/dev/shm/developer-dashboard-workspace-config';

use Capture::Tiny qw(capture);
use Developer::Dashboard::PathIdentity qw(current_working_directory _ancestor_walk_at_bound _ancestor_walk_examinable);
use Exporter 'import';
use File::Basename qw(dirname);
use File::Spec ();
use Developer::Dashboard::EnvAudit;
use Developer::Dashboard::EnvLoader;
use Developer::Dashboard::Platform qw(command_in_path command_in_path_direct shell_quote_for);

our @EXPORT_OK = qw(
  apply_ticket_status
  apply_workspace_environment
  apply_workspace_status
  build_ticket_plan
  build_workspace_plan
  list_sessions
  registered_workspace_dir
  resolve_attach_runner
  resolve_ticket_request
  resolve_workspace_request
  run_ticket_command
  run_workspace_command
  session_exists
  split_workspace_change_dir_args
  ticket_environment
  workspace_environment
  tmux_command
);

# split_workspace_change_dir_args($argv)
# Separates workspace directory/build options from the remaining argv so the
# options can appear before or after the workspace name. Uppercase -C means
# change directory and build a stopped Docker workspace; lowercase -c does not.
# Input: array reference of workspace command arguments.
# Output: cleaned argv array reference, change-directory flag, Docker-mode flag,
# and explicit Docker-build flag.
sub split_workspace_change_dir_args {
    my ($argv) = @_;
    die 'Workspace args must be an array reference' if ref($argv) ne 'ARRAY';
    my $change_dir = 0;
    my $docker = 0;
    my $force_build = 0;
    my @clean;
    for my $arg ( @{$argv} ) {
        if ( defined $arg && $arg eq '-c' ) {
            $change_dir = 1;
            next;
        }
        if ( defined $arg && $arg eq '-C' ) {
            $change_dir = 1;
            $force_build = 1;
            next;
        }
        if ( defined $arg && ( $arg eq '-d' || $arg eq '--docker' ) ) {
            $docker = 1;
            next;
        }
        push @clean, $arg;
    }
    return ( \@clean, $change_dir, $docker, $force_build );
}

# registered_workspace_dir($name)
# Resolves configured path aliases and skill Folder.pm methods like shell cdr.
# Input: workspace name string.
# Output: registered directory path string, or empty string when the name is
# not registered.
sub registered_workspace_dir {
    my ($name) = @_;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::Config;
    my $home = $ENV{HOME} || '';
    my @roots = grep { -d } map { "$home/$_" } qw(projects src work);
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home,
        cwd             => current_working_directory(),
        workspace_roots => \@roots,
        project_roots   => \@roots,
    );
    my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    $paths->register_named_paths( $config->path_aliases );
    # An unregistered name is the expected signal to try Folder.pm; all other
    # PathRegistry failures must remain visible to the caller.
    my $target = eval { $paths->resolve_dir($name) };
    my $resolve_error = $@;
    die $resolve_error if $resolve_error ne '' && $resolve_error !~ /\AUnknown directory name /;
    return $target if defined $target;

    # Config aliases have first refusal. Resolve a skill Folder.pm method only
    # after the normal registry lookup has no result.
    require Developer::Dashboard::CLI::Paths;
    $target = Developer::Dashboard::CLI::Paths::_skill_folder_alias_target(
        paths => $paths,
        name  => $name,
    );
    return defined $target ? $target : '';
}

# resolve_workspace_request(%args)
# Resolves the target workspace reference from argv or the current environment.
# Input: args array reference and optional env_ticket/env_workspace scalar.
# Output: non-empty workspace/session name string or dies when none is available.
sub resolve_workspace_request {
    my (%args) = @_;
    my $argv = $args{args} || [];
    die 'Workspace args must be an array reference' if ref($argv) ne 'ARRAY';

    my $workspace = $argv->[0];
    $workspace = $args{env_workspace} if !defined $workspace || $workspace eq '';
    $workspace = $args{env_ticket} if ( !defined $workspace || $workspace eq '' ) && defined $args{env_ticket};
    $workspace = $ENV{WORKSPACE_REF} if !defined $workspace || $workspace eq '';
    $workspace = $ENV{TICKET_REF} if ( !defined $workspace || $workspace eq '' ) && defined $ENV{TICKET_REF};
    die "Please specify a workspace name\n" if !defined $workspace || $workspace eq '';
    return $workspace;
}

# resolve_ticket_request(%args)
# Compatibility wrapper for the older ticket terminology.
# Input: args array reference plus optional env_ticket value. Unlike
#        resolve_workspace_request it never reads the process environment.
# Output: workspace/session name string; dies when no name is available.
sub resolve_ticket_request {
    my (%args) = @_;
    my $argv = $args{args} || [];
    die 'Ticket args must be an array reference' if ref($argv) ne 'ARRAY';

    my $ticket = $argv->[0];
    $ticket = $args{env_ticket} if !defined $ticket || $ticket eq '';
    die "Please specify a ticket name\n" if !defined $ticket || $ticket eq '';
    return $ticket;
}

# workspace_environment($workspace)
# Builds the tmux environment values that travel with one workspace session.
# Input: non-empty workspace/session name string.
# Output: hash reference of tmux environment variable names and values.
sub workspace_environment {
    my ( $workspace, %args ) = @_;
    die "Workspace name is required\n" if !defined $workspace || $workspace eq '';
    my %env = (
        WORKSPACE_REF                   => $workspace,
        TICKET_REF                      => $workspace,
        B                               => $workspace,
        OB                              => "origin/$workspace",
        DEVELOPER_DASHBOARD_TMUX_STATUS => 1,
    );
    my $cwd = $args{cwd};
    $cwd = current_working_directory() if !defined $cwd || $cwd eq '';
    my $layered = _workspace_layered_env( cwd => $cwd );
    @env{ keys %{$layered} } = values %{$layered} if %{$layered};
    $env{DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS} = join ':', sort keys %{$layered};
    return {
        %env,
    };
}

# ticket_environment($ticket)
# Compatibility wrapper for the older ticket terminology.
# Input: non-empty ticket/session name string.
# Output: hash reference of tmux environment values.
sub ticket_environment {
    my ( $ticket, %args ) = @_;
    die "Ticket name is required\n" if !defined $ticket || $ticket eq '';
    my $env = workspace_environment( $ticket, %args );
    delete $env->{WORKSPACE_REF};
    delete $env->{DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS};
    return $env;
}

# _tmux_socket_directory(%args)
# Selects the directory tmux should use for its server socket when /tmp is not
# writable in a container or other restricted runtime.
# Input: optional tmpdir, fallback, and is_writable callback for deterministic
# tests; otherwise checks /tmp and /dev/shm directly on Unix, or the platform
# temp directory for both on Windows, and honors TMUX_TMPDIR.
# Output: an explicit socket directory, or undef to keep tmux's /tmp default.
sub _tmux_socket_directory {
    my (%args) = @_;
    return $ENV{TMUX_TMPDIR} if defined $ENV{TMUX_TMPDIR} && $ENV{TMUX_TMPDIR} ne '';

    # The Unix defaults do not exist on Windows, where /tmp is not writable
    # (or present) and /dev/shm never exists, so the check below died before
    # tmux was even reached. On Windows the platform temp directory is both
    # the default and the fallback; tmux keeps its own default when it is
    # writable, and an explicit tmpdir or fallback argument still wins.
    my $tmpdir   = $args{tmpdir}   || ( $^O eq 'MSWin32' ? File::Spec->tmpdir() : '/tmp' );
    my $fallback = $args{fallback} || ( $^O eq 'MSWin32' ? File::Spec->tmpdir() : '/dev/shm' );
    my $is_writable = $args{is_writable};
    if ( !defined $is_writable ) {
        $is_writable = sub { return -w $_[0] };
    }
    elsif ( !$is_writable ) {
        $is_writable = sub { return -w $_[0] };
    }
    die 'tmux socket directory writable check must be a code reference'
      if ref($is_writable) ne 'CODE';

    return if $is_writable->($tmpdir);
    die "tmux cannot write its default socket directory '$tmpdir'; no writable socket directory is available\n"
      if !-d $fallback || !$is_writable->($fallback);
    return $fallback;
}

# tmux_command(%args)
# Runs one tmux command and captures stdout, stderr, and exit status.
# Input: args array reference for tmux.
# Output: hash reference with stdout, stderr, and exit_code keys.
sub tmux_command {
    my (%args) = @_;

    # DD-597: system() below mutates the caller's global $? as a side
    # effect; without this guard that stays set in the caller's process
    # after this sub returns, regardless of the exit code already captured
    # in this sub's own return value.
    local $?;
    my $argv = $args{args} || [];
    die 'tmux args must be an array reference' if ref($argv) ne 'ARRAY';
    my $socket_directory = _tmux_socket_directory();
    local $ENV{TMUX_TMPDIR} = $socket_directory if defined $socket_directory;

    my ( $stdout, $stderr, $exit_code ) = capture {
        system 'tmux', @{$argv};
        return $? >> 8;
    };

    return {
        stdout    => $stdout,
        stderr    => $stderr,
        exit_code => $exit_code,
    };
}

# exec_workspace_attach(%args)
# Hands this process over to tmux for the attach, replacing the process image so
# no perl parent is left waiting behind an interactive session.
# Input: args array reference for tmux.
# Output: never returns on success; dies when the handoff itself fails.
sub exec_workspace_attach {
    my (%args) = @_;

    # No default. An argv of [] would exec a bare tmux, which is not an attach at
    # all, and the fallback was a branch that could only be exercised by letting
    # this replace the test process. Requiring the caller to say what it wants is
    # both safer and testable.
    my $argv = $args{args};

    die 'tmux args must be an array reference' if ref($argv) ne 'ARRAY';
    my $socket_directory = _tmux_socket_directory();
    local $ENV{TMUX_TMPDIR} = $socket_directory if defined $socket_directory;

    # The raw exec lives in _exec_tmux because Devel::Cover cannot attribute a
    # statement that follows a failed exec in the same sub; tests replace
    # _exec_tmux to reach the die below in-process.
    _exec_tmux( @{$argv} );
    die "Unable to exec tmux to attach the workspace session: $!\n";
}

# _exec_tmux(@args)
# Performs the bare exec of tmux; returns only when the exec fails.
# Input: tmux argument list.
# Output: false when exec fails, never returns on success.
sub _exec_tmux {
    my (@args) = @_;
    if ( $^O eq 'MSWin32' ) {
        # Perl's exec() with a bare name on Windows falls back to cmd,
        # which runs a .bat twin - but the calling process exits before
        # the batch completes, so the attach-session log line lands after
        # the caller has already read the log (t/05 tests 725/726: the
        # attach step raced the test's log read). Resolve 'tmux' to a
        # runnable file first (a .bat twin counts, an extensionless
        # script does not), then run it with system() and exit with the
        # child's status, so the caller still never returns and the
        # attach completes before the caller resumes - the same shape as
        # OpenFile::_exec_raw's Windows branch (t/05 line 2403). When
        # nothing resolves, return false exactly as a failed exec does,
        # so exec_workspace_attach dies and t/770's failure path holds.
        my $resolved = command_in_path_direct('tmux');
        if ( !defined $resolved ) {
            $! = 2;    # ENOENT
            warn "Can't exec \"tmux\": $!";
            return 0;
        }
        my $rc;
        {
            local $SIG{__WARN__} = sub { return };
            $! = 0;
            $rc = system { $resolved } ( $resolved, @args );
        }
        if ( $rc == -1 || $! ) {
            warn "Can't exec \"tmux\": $!";
            return 0;
        }
        exit( $rc >> 8 );
    }
    return exec 'tmux', @args;
}

# resolve_attach_runner(%args)
# Chooses what performs the attach: an explicitly supplied runner, otherwise an
# injected tmux runner, otherwise the real exec handoff.
# Input: optional attach and tmux coderefs.
# Output: coderef that performs the attach.
#
# The tmux fallback is deliberate rather than incidental. A caller that injects a
# tmux runner is observing this command instead of running it, and an observer
# that got a real exec would have its process replaced mid-test. Routing the
# attach to the same injected runner makes that impossible by construction, which
# is worth more than the symmetry of always execing.
sub resolve_attach_runner {
    my (%args) = @_;
    return $args{attach} || $args{tmux} || \&exec_workspace_attach;
}

# _tmux_stdout(%args)
# Runs one tmux command and returns trimmed stdout when the command succeeds.
# Input: tmux runner coderef plus argv array reference.
# Output: stdout string, or undef when tmux exits non-zero.
sub _tmux_stdout {
    my (%args) = @_;
    my $tmux = $args{tmux} || \&tmux_command;
    my $argv = $args{args} || [];
    my $result = $tmux->( args => $argv );
    return if ( $result->{exit_code} || 0 ) != 0;
    my $stdout = $result->{stdout};
    return if !defined $stdout;
    $stdout =~ s/\r?\n\z//;
    return $stdout;
}

# _dashboard_command_path()
# Resolves the explicit d2 entrypoint path used in tmux status commands.
# Input: none.
# Output: absolute/relative d2 command path string, or "d2" as a final fallback.
sub _dashboard_command_path {
    return $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT}
      if defined $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT}
      && $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} ne '';
    my $path = command_in_path('d2');
    return $path if defined $path;
    return 'd2';
}

# _run_workspace_docker_compose(%args)
# Runs the public dashboard Docker Compose helper without invoking a shell.
# Input: Compose argv array reference, optional capture_stdout flag for internal
# status probes, and optional interactive flag for terminal-attached commands.
# Output: hash reference with stdout, stderr, and exit_code fields; interactive
# commands pass output directly through and return empty stdout/stderr strings.
sub _run_workspace_docker_compose {
    my (%args) = @_;
    local $?;
    my $argv = $args{args} || [];
    die 'Docker Compose args must be an array reference' if ref($argv) ne 'ARRAY';
    my $entrypoint;
    if ( defined $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} && $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} ne '' ) {
        $entrypoint = $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT};
    }
    else {
        $entrypoint = command_in_path('d2');
        $entrypoint = _dashboard_command_path() if !defined $entrypoint;
    }
    my ( $stdout, $stderr, $status, $exec_error );
    if ( $args{interactive} ) {
        $status = system { $entrypoint } $entrypoint, 'docker', 'compose', @{$argv};
        $exec_error = "$!" if $status == -1;
        $stdout = '';
        $stderr = '';
    }
    else {
        ( $stdout, $stderr, $status ) = capture {
            system { $entrypoint } $entrypoint, 'docker', 'compose', @{$argv};
            $exec_error = "$!" if $? == -1;
            return $?;
        };
    }
    if ( !defined $status || $status == -1 ) {
        my $detail = defined $exec_error ? $exec_error : 'process status was unavailable';
        die "Unable to execute d2 Docker Compose command '$entrypoint': $detail\n";
    }
    my $signal = $status & 127;
    my $exit_code = $signal ? 128 + $signal : $status >> 8;
    if ( !$args{capture_stdout} && $exit_code == 0 ) {
        print $stdout if defined $stdout && $stdout ne '';
        print STDERR $stderr if defined $stderr && $stderr ne '';
    }
    return {
        stdout    => $stdout,
        stderr    => $stderr,
        exit_code => $exit_code,
    };
}

# _run_docker_workspace(%args)
# Checks whether the Compose workspace service is already running; it starts a
# stopped service without a build by default, or with cached `up --build` when
# explicitly requested, registers the alias in a container-only config root,
# then starts the normal workspace command using that root, an explicit
# writable tmux socket directory, and a UTF-8 terminal locale.
# Input: workspace alias, resolved host directory, optional force_build boolean,
# and optional Compose runner.
# Output: hash reference describing startup/reuse and the completed workspace flow.
sub _run_docker_workspace {
    my (%args) = @_;
    my $workspace = $args{workspace} || die 'Missing workspace alias';
    my $target = $args{target} || die 'Missing workspace target directory';
    my $compose = $args{docker_compose} || \&_run_workspace_docker_compose;
    my $force_build = $args{force_build} ? 1 : 0;
    my $running = $compose->(
        args          => [ 'ps', '--status', 'running', '--services', 'workspace' ],
        stage         => 'check_running',
        project_root  => $target,
        capture_stdout => 1,
    );
    $running = { exit_code => $running } if !ref $running;
    die "Docker Compose runner must return an exit code for 'check_running'\n"
      if ref($running) ne 'HASH' || !defined $running->{exit_code};
    if ( $running->{exit_code} != 0 ) {
        my $detail = ( $running->{stderr} || '' ) . ( $running->{stdout} || '' );
        die "Unable to determine whether Docker workspace service 'workspace' is running (exit $running->{exit_code}); configure a 'workspace' service before retrying. No rebuild or in-container workspace commands were run. $detail";
    }
    my $already_running = grep { $_ eq 'workspace' } split /\R/, ( $running->{stdout} || '' );
    my @steps;
    if ( !$already_running ) {
        my @start_args = ('up', '-d');
        push @start_args, $force_build ? '--build' : '--no-build';
        push @start_args, 'workspace';
        push @steps, [ start => \@start_args ];
    }
    push @steps,
        [ register_alias => [ 'exec', '-e', "DEVELOPER_DASHBOARD_CONFIG_OVERLAY=$DOCKER_WORKSPACE_CONFIGS", 'workspace', 'd2', 'path', 'add', $workspace, '/workspace' ] ],
        [ start_workspace => [ 'exec', '-it', '-e', "DEVELOPER_DASHBOARD_CONFIG_OVERLAY=$DOCKER_WORKSPACE_CONFIGS", '-e', 'TMUX_TMPDIR=/dev/shm', '-e', 'LC_CTYPE=C.UTF-8', 'workspace', 'd2', 'workspace', $workspace, '-c' ] ];

    for my $step (@steps) {
        my ( $stage, $argv ) = @{$step};
        my $result = $compose->(
            args         => $argv,
            stage        => $stage,
            project_root => $target,
            interactive  => $stage eq 'start_workspace' || ( $stage eq 'start' && $force_build ) ? 1 : 0,
        );
        $result = { exit_code => $result } if !ref $result;
        die "Docker Compose runner must return an exit code for '$stage'\n"
          if ref($result) ne 'HASH' || !defined $result->{exit_code};
        next if $result->{exit_code} == 0;

        my $detail = ( $result->{stderr} || '' ) . ( $result->{stdout} || '' );
        if ( $stage eq 'start' ) {
            die "Unable to start Docker workspace service 'workspace' (exit $result->{exit_code}). Check the Compose output above; configure a 'workspace' service before retrying. No in-container workspace commands were run. $detail";
        }
        my $action = $stage eq 'register_alias' ? "register workspace alias '$workspace' inside Docker service 'workspace'" : "start workspace '$workspace' inside Docker service 'workspace'";
        my $output_hint = $stage eq 'start_workspace' ? ' Check the Docker Compose output above.' : '';
        die "Unable to $action (exit $result->{exit_code}).$output_hint $detail";
    }

    return {
        docker    => 1,
        workspace => $workspace,
        cwd       => $target,
        reused    => $already_running ? 1 : 0,
        stages    => [ map { $_->[0] } @steps ],
    };
}

# _workspace_env_home()
# Resolves the user's home directory the same way PathRegistry does
# ($HOME, then $USERPROFILE, then $HOMEDRIVE + $HOMEPATH), as a path
# identity for ancestor comparisons.
# Input: none.
# Output: home path identity string, or '' when no home resolves.
sub _workspace_env_home {
    my $home = $ENV{HOME};
    return Developer::Dashboard::EnvLoader->_path_identity($home)
      if defined $home && $home ne '';

    my $userprofile = $ENV{USERPROFILE};
    return Developer::Dashboard::EnvLoader->_path_identity($userprofile)
      if defined $userprofile && $userprofile ne '';

    my $homedrive = $ENV{HOMEDRIVE};
    my $homepath  = $ENV{HOMEPATH};
    if ( defined $homedrive && $homedrive ne '' && defined $homepath && $homepath ne '' ) {
        return Developer::Dashboard::EnvLoader->_path_identity( File::Spec->catdir( $homedrive, $homepath ) );
    }

    return '';
}

# _workspace_env_files(%args)
# Returns the ordered plain .env files that should seed one tmux workspace
# session, from the highest ancestor down to the current directory.
# The walk stops at the user's home directory: a workspace inherits the
# user's own defaults, but a stray .env above the home (a machine-level
# file in a shared ancestor, or one left in a temp root) must not leak
# into every workspace below it. When no home resolves the walk keeps
# its old bound at the filesystem root.
# Input: cwd path string.
# Output: ordered list of .env file paths.
sub _workspace_env_files {
    my (%args) = @_;
    my $cwd = $args{cwd};
    $cwd = current_working_directory() if !defined $cwd || $cwd eq '';
    my $dir = Developer::Dashboard::EnvLoader->_path_identity($cwd);
    return () if $dir eq '' || !_ancestor_walk_examinable($dir);
    my $top = _workspace_env_home();
    my @files;
    while (1) {
        my $file = File::Spec->catfile( $dir, '.env' );
        push @files, $file if -f $file;
        last if $top ne '' && $dir eq $top;
        last if $dir eq File::Spec->rootdir();
        last if _ancestor_walk_at_bound($dir);
        my $parent = dirname($dir);
        last if $parent eq $dir;
        $dir = $parent;
    }
    return reverse @files;
}

# _workspace_layered_env(%args)
# Loads the ordered plain .env chain for one tmux workspace into a temporary
# environment so the session can be seeded or refreshed without mutating the
# current process environment permanently.
# Input: cwd path string.
# Output: hash reference of environment keys and values loaded from the .env chain.
sub _workspace_layered_env {
    my (%args) = @_;
    my @files = _workspace_env_files(%args);
    return {} if !@files;

    my %base_env = %ENV;
    local %ENV = %base_env;
    Developer::Dashboard::EnvAudit->clear;
    Developer::Dashboard::EnvLoader->load_files( files => \@files );
    my $audit = Developer::Dashboard::EnvAudit->keys;
    my %loaded;
    for my $key ( sort keys %{$audit} ) {
        $loaded{$key} = $ENV{$key};
    }
    Developer::Dashboard::EnvAudit->clear;
    return \%loaded;
}

# apply_workspace_environment(%args)
# Refreshes the tmux session environment for one workspace so resumed sessions
# pick up the current layered .env values and dropped keys are unset.
# Input: session name, workspace env hash reference, and optional tmux runner.
# Output: true on success or dies on tmux errors.
sub apply_workspace_environment {
    my (%args) = @_;
    my $session = $args{session} || die 'Missing session name';
    my $tmux = $args{tmux} || \&tmux_command;
    my $env  = $args{env}  || {};
    die 'Workspace env must be a hash reference' if ref($env) ne 'HASH';

    my $existing_keys = _tmux_stdout(
        tmux => $tmux,
        args => [ 'show-environment', '-t', $session, 'DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS' ],
    );
    my %new = %{$env};
    my %new_keys = map { $_ => 1 } grep { $_ ne '' } split /:/, ( $new{DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS} || '' );
    my %existing = map { $_ => 1 } grep { $_ ne '' } split /:/, ( defined $existing_keys ? ( $existing_keys =~ s/^DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS=//r ) : '' );

    for my $key ( sort keys %existing ) {
        next if $new_keys{$key};
        my $unset = $tmux->( args => [ 'set-environment', '-t', $session, '-u', $key ] );
        die sprintf "Unable to refresh tmux workspace environment for '%s': %s%s",
          $session,
          ( $unset->{stderr} || '' ),
          ( $unset->{stdout} || '' )
          if $unset->{exit_code} != 0;
    }

    for my $key ( sort keys %new ) {
        my $set = $tmux->( args => [ 'set-environment', '-t', $session, $key, $new{$key} ] );
        die sprintf "Unable to refresh tmux workspace environment for '%s': %s%s",
          $session,
          ( $set->{stderr} || '' ),
          ( $set->{stdout} || '' )
          if $set->{exit_code} != 0;
    }

    return 1;
}

# apply_ticket_status(%args)
# Configures one tmux ticket session to render dashboard indicators on the top tmux status row.
# Input: session name plus optional tmux runner coderef and optional d2 command path override.
# Output: true on success, or dies when tmux refuses the session status update.
sub apply_workspace_status {
    return apply_ticket_status(@_);
}

# _tmux_status_interval_seconds()
# Returns the tmux status refresh cadence used by dashboard-managed ticket and
# workspace sessions.
# Input: none.
# Output: positive integer number of seconds.
sub _tmux_status_interval_seconds {
    return 15;
}

# apply_ticket_status(%args)
# Configures a tmux session's status bar to show the dashboard's ticket
# indicator on top while preserving whatever status line the session already
# had, restoring it below the indicator.
# Input: session name, and optional tmux/d2 command overrides for tests.
# Output: 1 on success, dies on a tmux configuration error.
sub apply_ticket_status {
    my (%args) = @_;
    my $session = $args{session} || die 'Missing session name';
    my $tmux = $args{tmux} || \&tmux_command;
    my $dashboard = $args{dashboard};
    $dashboard = _dashboard_command_path() if !$dashboard;

    my $default_status = _tmux_stdout(
        tmux => $tmux,
        args => [ 'show-options', '-gqv', '@dd_ticket_status_default' ],
    );
    if ( !defined $default_status || $default_status eq '' ) {
        $default_status = _tmux_stdout(
            tmux => $tmux,
            args => [ 'show-options', '-gqv', 'status-format[0]' ],
        );
        if ( defined $default_status && $default_status ne '' ) {
            my $saved = $tmux->(
                args => [ 'set-option', '-gq', '@dd_ticket_status_default', $default_status ],
            );
            die sprintf "Unable to record tmux ticket default status for '%s': %s%s",
              $session,
              ( $saved->{stderr} || '' ),
              ( $saved->{stdout} || '' )
              if $saved->{exit_code} != 0;
        }
    }

    my $indicator_status = sprintf '#(%s ps1 --mode tmux-status-top --width #{client_width})',
      shell_quote_for( 'sh', $dashboard );
    my @commands = (
        [ 'set-option', '-gq', 'status-position', 'bottom' ],
        [ 'set-option', '-gq', 'status',          '2' ],
        [ 'set-option', '-gq', 'status-interval', _tmux_status_interval_seconds() ],
        [ 'set-option', '-gq', 'status-format[0]', $indicator_status ],
        ( defined $default_status && $default_status ne ''
            ? ( [ 'set-option', '-gq', 'status-format[1]', $default_status ] )
            : () ),
        [ 'set-option', '-guq', 'status-format[2]' ],
    );

    for my $argv (@commands) {
        my $result = $tmux->( args => $argv );
        die sprintf "Unable to configure tmux ticket status for '%s': %s%s",
          $session,
          ( $result->{stderr} || '' ),
          ( $result->{stdout} || '' )
          if $result->{exit_code} != 0;
    }

    return 1;
}

# session_exists(%args)
# Checks whether the requested tmux session already exists.
# Input: session name and optional tmux runner coderef.
# Output: 1 when the normalized tmux session exists, 0 when it does not, or dies on tmux errors.
sub session_exists {
    my (%args) = @_;
    my $session = $args{session} || die 'Missing session name';
    my $tmux = $args{tmux} || \&tmux_command;
    my $result = $tmux->(
        args => [ 'has-session', '-t', _tmux_session_name($session) ],
    );

    return 1 if $result->{exit_code} == 0;
    return 0 if $result->{exit_code} == 1;
    die sprintf "Unable to inspect tmux session '%s': %s%s",
      $session,
      ( $result->{stderr} || '' ),
      ( $result->{stdout} || '' );
}

# _tmux_session_name($workspace)
# Converts the logical workspace reference to the tmux session identifier used
# by tmux, which normalizes periods to underscores and treats a raw period as a
# session/window target separator. Input: logical workspace name. Output: tmux
# session name with periods mapped to underscores.
sub _tmux_session_name {
    my ($workspace) = @_;
    die 'Missing session name' if !defined $workspace || $workspace eq '';
    $workspace =~ s/\./_/g;
    return $workspace;
}

# _verify_workspace_session_identity(%args)
# Rejects reuse of a normalized tmux session already tagged for a different
# logical workspace. Input: logical workspace, tmux-normalized session name,
# and optional runner. Output: true if untagged or correctly tagged; dies on a
# tmux query error or an identity collision.
sub _verify_workspace_session_identity {
    my (%args) = @_;
    my $workspace = $args{workspace} || die 'Missing workspace name';
    my $session = $args{tmux_session} || die 'Missing session name';
    my $tmux = $args{tmux} || \&tmux_command;
    my $result = $tmux->(
        args => [ 'show-environment', '-t', $session, 'WORKSPACE_REF' ],
    );
    return 1 if $result->{exit_code} == 1;
    die sprintf "Unable to verify tmux workspace session '%s': %s%s",
      $session,
      ( $result->{stderr} || '' ),
      ( $result->{stdout} || '' )
      if $result->{exit_code} != 0;

    my ($owner) = ( $result->{stdout} || '' ) =~ /^WORKSPACE_REF=(.*)\r?$/m;
    return 1 if !defined $owner || $owner eq '' || $owner eq $workspace;
    die sprintf "Tmux session '%s' belongs to workspace '%s', not '%s'; tmux normalizes periods to underscores\n",
      $session, $owner, $workspace;
}

# list_sessions(%args)
# Lists the current tmux session names for ticket completion and inspection.
# Input: optional tmux runner coderef.
# Output: ordered list of session name strings, or an empty list when tmux reports none.
sub list_sessions {
    my (%args) = @_;
    my $tmux = $args{tmux} || \&tmux_command;
    my $result = $tmux->(
        args => [ 'list-sessions', '-F', '#S' ],
    );

    return () if $result->{exit_code} == 1;
    die sprintf "Unable to list tmux ticket sessions: %s%s",
      ( $result->{stderr} || '' ),
      ( $result->{stdout} || '' )
      if $result->{exit_code} != 0;

    return grep { $_ ne '' } split /\r?\n/, ( $result->{stdout} || '' );
}

# build_workspace_plan(%args)
# Builds the tmux create/attach plan for one workspace session request.
# Input: args array reference, optional cwd/env_ticket/env_workspace values, and optional tmux runner coderef.
# Output: hash reference describing the logical workspace, normalized tmux session name, cwd, environment, and tmux argv lists.
sub build_workspace_plan {
    my (%args) = @_;
    my $workspace = resolve_workspace_request(
        args       => $args{args} || [],
        env_workspace => $args{env_workspace},
        env_ticket => $args{env_ticket},
    );
    my $plan_cwd = $args{cwd};
    $plan_cwd = current_working_directory() if !defined $plan_cwd || $plan_cwd eq '';

    my $env = workspace_environment( $workspace, cwd => $plan_cwd );
    my $tmux_session = _tmux_session_name($workspace);
    my $exists = session_exists(
        session => $workspace,
        tmux    => $args{tmux},
    );

    my @env_args;
    for my $name ( sort keys %{$env} ) {
        push @env_args, '-e', "$name=$env->{$name}";
    }

    return {
        session     => $workspace,
        tmux_session => $tmux_session,
        cwd         => $plan_cwd,
        env         => $env,
        exists      => $exists,
        create      => $exists ? 0 : 1,
        create_argv => [
            'new-session',
            '-d',
            @env_args,
            '-c', $plan_cwd,
            '-s', $tmux_session,
            '-n', 'Code1',
        ],
        attach_argv => [
            'attach-session',
            '-t', $tmux_session,
        ],
    };
}

# build_ticket_plan(%args)
# Compatibility wrapper for the older ticket terminology.
# Input: same as build_workspace_plan.
# Output: workspace plan hash reference.
sub build_ticket_plan {
    return build_workspace_plan(@_);
}

# run_workspace_command(%args)
# Creates or attaches to a local tmux workspace; Docker mode can instead start
# the configured Compose workspace service and launch that same command inside it.
# Input: args array reference plus optional cwd/env_ticket/env_workspace values,
#        tmux and attach runners, directory resolver, directory-change runner,
#        and Docker Compose runner.
# Output: Docker-flow result hash reference, or the local workspace plan when
#        an injected attach or tmux runner returns. A real local attach never
#        returns on success: the process is replaced, or exits with tmux.
sub run_workspace_command {
    my (%args) = @_;
    my $tmux = $args{tmux} || \&tmux_command;
    my $change_directory = ref $args{change_directory} eq 'CODE' ? $args{change_directory} : sub { chdir $_[0] };
    my ( $workspace_args, $change_dir, $docker, $force_build ) = split_workspace_change_dir_args( $args{args} || [] );
    my $workspace = resolve_workspace_request(
        args          => $workspace_args,
        env_workspace => $args{env_workspace},
        env_ticket    => $args{env_ticket},
    );
    my $resolver = $args{resolve_dir} || \&registered_workspace_dir;
    die "-C requires -d/--docker and a registered directory alias\n" if $force_build && !$docker;
    die "--docker requires -c or -C and a registered directory alias\n" if $docker && !$change_dir;
    die "Docker workspaces require a registered directory alias, not an absolute path\n"
      if $docker && File::Spec->file_name_is_absolute($workspace);
    my $target = $resolver->($workspace);
    if ($change_dir) {
        die "Workspace '$workspace' is not a registered d2 path, so -c has no directory to change into\n"
          if !defined $target || $target eq '';
        die "Workspace '$workspace' resolves to '$target', which is not a directory\n"
          if !-d $target;
        $change_directory->($target)
          or die "Unable to change directory to '$target' for workspace '$workspace': $!\n";
        $args{cwd} = $target;
    }
    elsif ( defined $target && $target ne '' ) {
        die "Workspace path alias '$workspace' resolves to '$target', which is not a directory\n"
          if !-d $target;
        $change_directory->($target)
          or die "Unable to change directory to '$target' for workspace path alias '$workspace': $!\n";
        $args{cwd} = $target;
    }
    if ($docker) {
        return _run_docker_workspace(
            workspace      => $workspace,
            target         => $target,
            force_build    => $force_build,
            docker_compose => $args{docker_compose},
        );
    }
    my $plan = build_workspace_plan(
        %args,
        args => $workspace_args,
        tmux => $tmux,
    );

    if ( $plan->{create} ) {
        my $created = $tmux->( args => $plan->{create_argv} );
        if ( $created->{exit_code} != 0 ) {
            my $create_detail = ( $created->{stderr} || '' ) . ( $created->{stdout} || '' );
            if ( $create_detail =~ /duplicate session/i ) {
                my ( $exists, $check_error );
                my $checked = eval {
                    $exists = session_exists(
                        session => $plan->{session},
                        tmux    => $tmux,
                    );
                    1;
                };
                $check_error = $@ if !$checked;
                die sprintf "Unable to create tmux ticket session '%s': %sSession recheck failed: %s",
                  $plan->{session}, $create_detail, $check_error
                  if !$checked;
                if ($exists) {
                    $plan->{exists} = 1;
                    $plan->{create} = 0;
                }
                else {
                    die sprintf "Unable to create tmux ticket session '%s': %s",
                      $plan->{session}, $create_detail;
                }
            }
            else {
                die sprintf "Unable to create tmux ticket session '%s': %s",
                  $plan->{session}, $create_detail;
            }
        }
    }

    _verify_workspace_session_identity(
        workspace    => $plan->{session},
        tmux_session => $plan->{tmux_session},
        tmux         => $tmux,
    ) if $plan->{exists};

    apply_workspace_environment(
        session => $plan->{tmux_session},
        env     => $plan->{env},
        tmux    => $tmux,
    );

    apply_ticket_status(
        session => $plan->{tmux_session},
        tmux    => $tmux,
    );

    # The handoff. Every tmux call above is a query or a setup command whose
    # output is read; this one is interactive and lasts as long as the session,
    # so it is not captured. On a real run this never returns.
    my $attach = resolve_attach_runner(%args);
    # A runner that reports nothing is a runner that raised nothing: treat a
    # missing exit code as success rather than comparing undef, which warns - and
    # warnings are errors here. Found by a test that returned nothing on purpose.
    my $attached = $attach->( args => $plan->{attach_argv} ) || {};
    $attached->{exit_code} = 0 if !defined $attached->{exit_code};
    die sprintf "Unable to attach tmux ticket session '%s': %s%s",
      $plan->{session},
      ( $attached->{stderr} || '' ),
      ( $attached->{stdout} || '' )
      if $attached->{exit_code} != 0;

    return $plan;
}

# run_ticket_command(%args)
# Compatibility wrapper for the older ticket terminology.
# Input: same as run_workspace_command, whose workspace resolution and Docker
#        options apply unchanged.
# Output: same as run_workspace_command, including the real local attach
#        never returning on success.
sub run_ticket_command {
    return run_workspace_command(@_);
}

1;

__END__

=head1 NAME

Developer::Dashboard::CLI::Ticket - private tmux ticket helper for Developer Dashboard

=head1 SYNOPSIS

  use Developer::Dashboard::CLI::Ticket qw(run_ticket_command);
  run_ticket_command( args => \@ARGV );

=head1 DESCRIPTION

Provides the shared implementation behind the private C<ticket> helper staged
under F<~/.developer-dashboard/cli/dd/> so C<dashboard ticket> can stay part of
the dashboard toolchain without installing a public top-level executable.

=for comment FULL-POD-DOC START

=head1 FUNCTIONS

=head2 split_workspace_change_dir_args

Takes an array reference of workspace command arguments, and dies on anything
else. It separates the directory and Docker options (C<-c>, C<-C>, C<-d> and
C<--docker>, wherever and however often they appear) from the remaining
arguments so the options can appear before or after the workspace name:
uppercase C<-C> means change directory and build a stopped Docker workspace,
lowercase C<-c> does not build. Returns a four-element list of the cleaned
argument array reference, the change-directory flag, the Docker-mode flag and
the explicit Docker-build flag.

  my ( $clean, $change_dir, $docker, $build ) =
    split_workspace_change_dir_args( [ 'foobar', '-d', '-C' ] );
  # $clean is ['foobar']; all three flags are 1

=head2 registered_workspace_dir

Takes a workspace name and resolves it the way the shell's C<cdr> does, through
configured path aliases first and skill folder methods only when no alias
matches. Returns the registered directory path, or an empty string when the
name is not registered. A resolution failure that is not a plain unknown name
is rethrown rather than read as absent. The returned path is not checked here:
callers that need a directory test it themselves.

  my $dir = registered_workspace_dir('foobar');
  print "foobar is not a registered alias\n" if $dir eq '';

=head2 resolve_workspace_request

Takes named arguments: an C<args> array reference (empty by default, and a
non-array dies) and optional C<env_workspace> and C<env_ticket> values. The
first non-empty of the first argument, C<env_workspace>, C<env_ticket>,
C<$ENV{WORKSPACE_REF}> and C<$ENV{TICKET_REF}> wins, in that order. Returns
that workspace or session name, and dies asking for a workspace name when
none is available.

  my $name = resolve_workspace_request(
      args          => [],
      env_workspace => 'parent.child.work',
      env_ticket    => 'DD-123',
  );
  # 'parent.child.work': env_workspace is read before env_ticket

=head2 resolve_ticket_request

The narrower older-ticket resolution: the first entry of the C<args> array
reference, then C<env_ticket>, and nothing else. Unlike
C<resolve_workspace_request> it never reads the process environment, so a
caller that wants C<$ENV{TICKET_REF}> honoured must pass it in. Returns the
name, or dies asking for a ticket name; a non-array C<args> also dies.

  my $ticket = resolve_ticket_request(
      args       => ['DD-123'],
      env_ticket => 'DD-999',
  );
  # 'DD-123'

=head2 workspace_environment

Takes a non-empty workspace name, and dies without one, plus an optional C<cwd>
defaulting to the current directory. Returns a hash reference of the tmux
environment variables that travel with that session: the workspace and ticket
references, the short C<B> binding and its C<OB> origin form, and the tmux
status flag. The layered plain F<.env> values resolved at that directory are
laid over those defaults, so an F<.env> entry of the same name wins, and
C<DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS> is set last to the colon-joined
sorted layered key list a later refresh uses to unset dropped keys.

  my $env = workspace_environment( 'parent.child.work', cwd => '/srv/foobar' );
  my @layered_keys =
    split /:/, $env->{DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS};

=head2 ticket_environment

The older-terminology form of C<workspace_environment>, taking the same name
and optional C<cwd>: the same hash with C<WORKSPACE_REF> and the layered
key-list entry removed. Dies without a name.

  my $env = ticket_environment( 'DD-123', cwd => '/srv/dd-123' );
  # exists $env->{WORKSPACE_REF} is false; TICKET_REF, B and OB remain

=head2 tmux_command

Takes an optional C<args> array reference for C<tmux>, empty by default, and
dies when a truthy supplied value is not an array reference. It runs that one tmux
command, capturing its output, and returns a hash reference with C<stdout>,
C<stderr> and C<exit_code>; a non-zero tmux exit is reported in that hash,
not thrown. The caller's C<$?> is left as it was found. This is the default
runner the other functions here accept an injection for.

  my $result = tmux_command( args => [ 'list-sessions', '-F', '#S' ] );
  print $result->{stdout} if $result->{exit_code} == 0;

=head2 exec_workspace_attach

Takes an C<args> array reference for C<tmux> and hands this process over to
tmux for the attach, so no Perl parent is left waiting behind an interactive
session: on Unix the exec replaces the process image, and on Windows tmux is
run and this process exits with tmux's own status. The arguments are
required, with no default: a bare tmux is not an attach. It never returns on
a successful handoff, and dies when the handoff itself fails. It is not
exported, so callers outside this module name it in full.

  Developer::Dashboard::CLI::Ticket::exec_workspace_attach(
      args => [ 'attach-session', '-t', 'parent_child_work' ] );
  # no code after this call runs on success; a failed handoff dies

=head2 resolve_attach_runner

Takes optional C<attach> and C<tmux> code references and returns the one that
performs the attach: an explicitly supplied attach runner, otherwise an
injected tmux runner, otherwise the real C<exec_workspace_attach> handoff. The
tmux fallback is deliberate. A caller that injects a tmux runner is observing
this command instead of running it, and an observer handed a real exec would
have its process replaced mid-test; routing the attach to the same injected
runner makes that impossible by construction.

  my $observed = sub { return { exit_code => 0 } };
  my $attach   = resolve_attach_runner( tmux => $observed );
  # $observed, never the real exec handoff

=head2 apply_workspace_environment

Takes a C<session> name, an C<env> hash reference (empty by default, which
unsets every layered key the session still carries and sets nothing) and an
optional C<tmux> runner, and refreshes that session's tmux environment so a
resumed session picks up the current layered env values and dropped keys are
unset. A missing session or a non-hash environment dies, as does a tmux
refusal. Returns C<1>.

  apply_workspace_environment(
      session => 'parent_child_work',
      env     => workspace_environment( 'parent.child.work', cwd => '/srv/foobar' ),
  );

=head2 apply_workspace_status

The workspace-named entry to C<apply_ticket_status>, taking and returning
exactly what that function does, global tmux defaults and all: the name does
not make the status rows session-scoped.

  my @argv;
  apply_workspace_status(
      session => 'foobar',
      tmux    => sub {
          my (%call) = @_;
          push @argv, $call{args};
          return { stdout => '', stderr => '', exit_code => 0 };
      },
  );
  # every recorded command is global (-g); none carries -t

=head2 apply_ticket_status

Takes a C<session> name and optional C<tmux> and C<dashboard> command
overrides, and configures the tmux status bar to show the dashboard indicator
on top. Despite the session argument, which is required but used only in
error messages, nothing here is session-scoped: every option is read and
written with C<-g> and no C<-t>, so it sets the server-wide defaults for
C<status-position>, a two-row C<status>, the refresh interval and
C<status-format[0]> (the indicator), and unsets C<status-format[2]>. Any
other session that inherits those global options changes with it; only a
session carrying its own session-level options is unaffected.

One global default row is preserved, not each session's previous row, which
is never read. When C<@dd_ticket_status_default> is unset or empty, the
current global C<status-format[0]> is saved under that name if it is
non-empty, and later calls reuse that saved row rather than recapturing one.
The saved row is written back as the global C<status-format[1]>, below the
indicator; when no default row is available at all, C<status-format[1]> is
left as it stands. The C<dashboard> override names the command the indicator
row runs, defaulting to the resolved C<d2> entrypoint. Returns C<1>, and dies
on a missing session or a tmux configuration error.

  apply_ticket_status( session => 'DD-123', dashboard => '/opt/d2/bin/d2' );
  # DD-123 is not singled out: the tmux server's global rows change

=head2 session_exists

Takes a C<session> name and an optional C<tmux> runner, and asks tmux about
the normalised name, with periods mapped to underscores. Returns C<1> when
that session exists and C<0> when tmux exits C<1> to say it does not; a
missing session name or any other tmux failure dies rather than reading as
absent.

  print "already there\n" if session_exists( session => 'parent.child.work' );
  # tmux was asked about parent_child_work

=head2 list_sessions

Takes an optional C<tmux> runner and lists the session names tmux reports,
in tmux's own order and normalised spelling, so a dotted workspace appears
with underscores. Returns that list of non-empty names, an empty list when
tmux exits C<1>, as it does when no server is running, and dies on any
other tmux failure rather than reporting an empty server.

  my @sessions = list_sessions();
  my $has_dd   = grep { $_ eq 'DD-123' } @sessions;

=head2 build_workspace_plan

Takes an C<args> array reference, optional C<cwd>, C<env_workspace> and
C<env_ticket> values and an optional C<tmux> runner, and builds the create or
attach plan for one workspace request. It queries tmux for whether the
session exists, but creates and attaches nothing. Returns a hash reference
with the logical C<session>, the normalised C<tmux_session>, C<cwd>, the
session C<env>, the C<exists> and C<create> flags, and the C<create_argv>
and C<attach_argv> tmux argument lists, both built whether or not creation
is needed.

  my $plan = build_workspace_plan(
      args => ['parent.child.work'],
      cwd  => '/srv/foobar',
  );
  # $plan->{tmux_session} is 'parent_child_work';
  # $plan->{create} is 1 only when that session is absent

=head2 build_ticket_plan

The older-terminology name for C<build_workspace_plan>, argument for argument
and behaviour for behaviour. It is a plain alias, so the workspace name
resolution applies, C<env_workspace> and process-environment fallbacks
included, not the narrower C<resolve_ticket_request>.

  my $plan = build_ticket_plan(
      args       => [],
      env_ticket => 'DD-123',
      cwd        => '/srv/dd-123',
  );
  # $plan->{session} is 'DD-123'

=head2 run_workspace_command

Takes an C<args> array reference plus optional C<cwd>, C<env_workspace> and
C<env_ticket> values, C<tmux> and C<attach> runners, a C<resolve_dir>
directory resolver, a C<change_directory> runner and a C<docker_compose>
runner. The directory and Docker options are split out of C<args> first and
the workspace name is resolved, then the resolver is asked about that name on
every run, with or without a directory option.

Registration decides the directory, not the option alone. A registered alias
changes directory into its target even without C<-c>, and the plan's C<cwd>
becomes that target; C<-c> or C<-C> only adds the refusal when there is no
alias to change into. So an unregistered name such as C<DD-123> without C<-c>
is a perfectly valid local workspace: no directory change happens and the
plan keeps the supplied C<cwd>, or the current directory, while the same name
with C<-c> dies naming the missing registration. A registered target that
is not a directory, and a directory change that fails, die in both forms.
The other refusals are explicit too: C<-C> without Docker mode, Docker mode
without C<-c> or C<-C>, and Docker mode given an absolute path instead of a
registered alias all die naming the problem. The absolute-path refusal is
Docker's alone.

Locally it creates the tmux session when absent, checks an existing
session's workspace identity, refreshes the session environment, applies
the global status defaults described under C<apply_ticket_status>, and
attaches. What comes back depends on the runners. With no injected C<attach>
or C<tmux> runner the attach is the real C<exec_workspace_attach> handoff,
which never returns on success (the process is replaced on Unix, and exits
with tmux's status on Windows) and dies when the handoff fails, so a real
local run hands its caller no plan at all. The local plan hash reference,
as built by C<build_workspace_plan>, is returned only when an injected
attach or tmux runner returns successfully; a runner that returns nothing,
or no C<exit_code>, counts as success, and a non-zero C<exit_code> dies.

Docker mode is separate and does return. It starts or reuses the configured
Compose C<workspace> service, registers the alias inside it and launches the
same workspace command there, dying at the first failed stage. On success it
returns a hash reference with C<docker> set to C<1>, the C<workspace> alias,
the host target as C<cwd>, C<reused> saying whether the service was already
running, and C<stages>, the stage names actually run, which carry C<start>
only when the service had to be started.

  my $plan = run_workspace_command(
      args        => ['DD-123'],
      resolve_dir => sub { return '' },
      tmux        => sub { return { stdout => '', stderr => '', exit_code => 0 } },
  );
  # unregistered and no -c, so no directory change; the injected
  # runner is the only reason a local plan comes back at all

  my $docker = run_workspace_command(
      args           => [ 'foobar', '-c', '-d' ],
      resolve_dir    => sub { return '.' },
      docker_compose => sub { return { stdout => "workspace\n", exit_code => 0 } },
  );
  # $docker->{reused} is 1 and $docker->{stages} is
  # ['register_alias', 'start_workspace']

=head2 run_ticket_command

The older-terminology name for C<run_workspace_command>, and a plain alias
for it: the same named arguments, the same C<-c>, C<-C> and Docker options
in C<args>, the same registered-alias directory change with or without
C<-c>, the same refusals, and the same results. In particular a real local
run does not return a plan, because the attach handoff replaces or exits the
process; a plan comes back only from an injected runner, and Docker mode
returns its own result hash reference.

  run_ticket_command( args => ['DD-123'] );
  # a successful local attach never returns to this line's caller

=head1 PURPOSE

This module owns the workspace-session runtime behind C<d2 workspace>.
It resolves the requested workspace reference, builds the C<tmux> environment,
decides whether the session already exists, creates the session when needed,
and attaches the terminal to the chosen workspace session. Logical dotted names
are mapped to tmux's underscore-normalized names because tmux parses a period as
a session/window target separator. Existing tagged sessions are checked against
C<WORKSPACE_REF> to avoid reusing a name collision for another workspace.
If concurrent callers race to create the same session, a duplicate-session
response is accepted only after a second tmux query confirms the session exists.
With C<-d> or C<--docker> plus C<-c> or C<-C> and a registered path alias, it
instead starts or reuses the Compose C<workspace> service, adds the alias as
C</workspace> inside the container, and invokes the same workspace helper
there. Lowercase C<-c> does not build a stopped service; uppercase C<-C>
requests a cached build with progress streamed to the terminal.

=head1 WHY IT EXISTS

It exists because ticket-session behavior needs to stay deterministic and
testable. Keeping session naming, environment variables, create-vs-attach
decisions, and tmux error handling in one module prevents wrappers and prompt
helpers from inventing different rules.

=head1 WHEN TO USE

Use this file when changing how C<dashboard ticket> chooses the ticket name,
what tmux environment variables it seeds, or how create/attach failures are
reported back to the user.
Use the Docker workspace option when the alias is mounted at C</workspace> in a
Compose service named C<workspace> and the interactive tmux session should run
inside that container; use uppercase C<-C> when a stopped service must be
built and the live build progress shown.

=head1 HOW TO USE

Call C<run_ticket_command> from the staged helper, passing the raw argv list.
With an explicit ticket argument, that becomes both the tmux session name and
the seeded C<TICKET_REF>/C<B>/C<OB> environment set. Without an explicit
argument, the module falls back to C<$ENV{TICKET_REF}> when present. If the
session does not exist it creates a detached C<Code1> window in the current
working directory before attaching; if the session already exists it skips
creation and attaches directly. Dotted workspace references use underscores in
the tmux session name while their original dotted value remains in
C<WORKSPACE_REF>. If a normalized name is tagged for another workspace, the
command reports the collision instead of attaching to that unrelated session.
If another caller creates the session between the initial check and create
request, it rechecks the named session and attaches only after confirming the
duplicate exists; unrelated create errors remain visible.

The C<-c> option may appear before or after the workspace name. It resolves
configured path aliases first, then skill-qualified methods from each installed
skill's C<lib/Folder.pm> through the shared validated C<d2 paths>/C<cdr>
loader. Dotted nested-skill names are supported at arbitrary installed depth,
for example C<parent.child.work>. The session and its layered environment
refresh both start in the resolved directory. If no alias resolves, C<-c>
fails with an explicit error.
If another command creates the session between the initial existence check and
the create request, the helper rechecks the exact name and attaches only when
that session is confirmed; other create errors remain visible.

For C<d2 workspace -c E<lt>aliasE<gt> --docker> (or the short C<-d>
form), the module changes into the resolved host directory and checks whether
the Compose C<workspace> service is already running. A stopped service starts
without building by default, including when the configured image is missing:

  d2 docker compose up -d --no-build workspace

Use uppercase C<-C> to explicitly build a stopped service:

  d2 workspace foobar -d -C
  d2 docker compose up -d --build workspace

Build output streams directly to the terminal. An already-running service is
reused even with C<-C>, so in-container work is not interrupted. After the
service is ready, both forms run these commands in order through the public
Docker Compose helper:

  d2 docker compose exec -e DEVELOPER_DASHBOARD_CONFIG_OVERLAY=/dev/shm/developer-dashboard-workspace-config workspace d2 path add <alias> /workspace
  d2 docker compose exec -it -e DEVELOPER_DASHBOARD_CONFIG_OVERLAY=/dev/shm/developer-dashboard-workspace-config -e TMUX_TMPDIR=/dev/shm workspace d2 workspace <alias> -c

The private config overlay under the container's C</dev/shm> tmpfs keeps the
container path mapping away from bind-mounted host config and temporary
directories. It is an additive config layer, so existing container settings
remain available while this alias override takes precedence. The host
alias continues to point at its original path (for example, C</tmp/foobar>);
only the container-side alias resolves to C</workspace>. Both in-container
commands use the same overlay so the workspace command can see the alias just
registered.

The final Compose exec also sets C<TMUX_TMPDIR=/dev/shm> and
C<LC_CTYPE=C.UTF-8> for the inner workspace process. The socket setting makes
the container use its writable tmpfs location even when the installed
in-container command does not yet include the automatic unwritable-C</tmp>
fallback. The UTF-8 character locale lets the attached tmux client render the
non-ASCII prompt and status icons without overriding the user's broader
C<LANG> formatting preferences; a POSIX character locale can render those
characters as underscores. Newly started servers inherit the locale too;
reattaching through C<d2 workspace> passes it to clients even when reusing an
existing server. Tmux creates its per-user socket directory under C</dev/shm>;
later clients use the same socket and locale settings. The outer
workspace command must come from an installation containing this handoff; an
older installed C<d2> that predates the fix will not pass these settings.

The command stops immediately if the service fails to start or either in-container
command fails. Startup errors ask the user to configure a Compose service named
C<workspace>; no alias registration or inner workspace command is attempted
after a failed start. C<-d> without C<-c> or C<-C>, C<-C> without Docker mode,
and Docker mode with a raw absolute path instead of a registered alias are
rejected. Without Docker mode the
existing local tmux behavior is unchanged. The final Compose C<exec> allocates
a TTY and directly inherits the caller's input/output so tmux can attach
interactively. Before tmux commands run, the helper honors C<TMUX_TMPDIR>; if it
is unset and C</tmp> is not writable, C</dev/shm> is selected for the server
socket. Later workspace commands make the same selection, allowing them to
reconnect to that container-local tmux server. A writable C</tmp> keeps tmux's
default socket directory.

=head1 WHAT USES IT

It is used by the C<dashboard ticket> helper, by prompt/bootstrap flows that
want consistent ticket-session environment variables, and by regression tests
that verify explicit ticket selection, environment fallback, and tmux
create/attach error handling.

=head1 EXAMPLES

  dashboard ticket DD-123
  dashboard ticket
  TICKET_REF=DD-123 dashboard ticket
  dashboard ticket feature-branch-42
  d2 workspace parent.child.work -c
  d2 workspace -c foobar --docker
  d2 workspace foobar -c -d
  d2 workspace foobar -d -C
  perl -Ilib -MDeveloper::Dashboard::CLI::Ticket=list_sessions -e 'print join qq(\n), list_sessions()'

=for comment FULL-POD-DOC END

=cut
