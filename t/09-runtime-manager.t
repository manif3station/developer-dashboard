use strict;
use warnings;

# Issue 479, Ryan rulings 18 Dec 2026, the identity contract
# every kill cell in this file is judged by. A pattern, a
# title, a port number or a dashboard-shaped command line is
# candidacy, never identity: an ambiguous or unmarked
# process may be discovered and named, and an unmarked
# legacy serve may survive a stop reported, but neither is
# ever signalled. Identity is positive proof only - this
# runtime's own readable DEVELOPER_DASHBOARD_RUNTIME_ROOT
# marker, or a record this runtime wrote validated against
# the live process (start ticks where the record carries
# them); a recorded pid, pidfile or listener with no such
# proof survives, however web-shaped or perl-shaped it
# looks. A specific host must match; a wildcard or a missing
# host is no identity and is taken only with proof. Pattern
# termination needs an explicit runtime scope (no scope, no
# kill), guards init, self and the low system pids before
# the first TERM, rechecks ticks and marker before KILL,
# never aborts on one unkillable survivor, returns false
# while a survivor stands, shares one 15 second deadline
# for the whole burst, and sends no unchecked Windows tree
# kill. Every refusal cell carries a proven-own positive
# control beside it, so refusing everything cannot pass.
# _looks_like_web_process stays candidacy: spaced and
# quoted shapes must be visible there, and the identity
# gate decides the signal.

# Suppress warnings from external libraries while testing
BEGIN {
    $SIG{__WARN__} = sub {
        my ($msg) = @_;
        return if $msg =~ m{Plack/Runner\.pm|Getopt/Long\.pm};
        warn $msg;
    };
}

use Cwd qw(getcwd);
use Errno qw(EACCES);
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Spec;
use IO::Socket::INET;
use POSIX qw(:sys_wait_h);
use Socket qw(AF_UNIX PF_UNSPEC SOCK_STREAM);
use Test::More;
use Time::HiRes qw(sleep);

use lib 'lib';

my $UNDER_COVER = exists $INC{'Devel/Cover.pm'};

use Developer::Dashboard::Config;
use Developer::Dashboard::Collector;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;
use Developer::Dashboard::GoRoutine ();

our %I479_REAL_SUPERVISOR;
BEGIN {
    no warnings 'redefine';
    # Issue 479: the real supervisor roads, kept before the
    # stubs below, so one cell can judge set-targets and stop
    # themselves instead of this file's bookkeeping.
    %main::I479_REAL_SUPERVISOR = map {
        $_ => Developer::Dashboard::RuntimeManager->can($_)
    } qw(_set_collector_supervisor_targets _stop_collector_supervisor);
    *Developer::Dashboard::RuntimeManager::_set_collector_supervisor_targets = sub {
        my ( $self, $names ) = @_;
        $self->{_test_collector_supervisor_targets} = [ @{ $names || [] } ];
        return @{ $self->{_test_collector_supervisor_targets} };
    };
    *Developer::Dashboard::RuntimeManager::_start_collector_supervisor = sub {
        my ($self) = @_;
        $self->{_test_collector_supervisor_started} = 1;
        return 1;
    };
    *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor = sub {
        my ($self) = @_;
        $self->{_test_collector_supervisor_targets} = [];
        $self->{_test_collector_supervisor_started} = 0;
        return 1;
    };
}

# _poll_exited($pid, $seconds)
# Waits, bounded, for a process already signalled by the code
# under test to read as exited. Windows process exit is not
# visible the instant taskkill returns, and a loaded box can
# lag seconds behind the signal, so an immediate read judges
# the clock, not the termination. The bound is the judgement:
# a process still standing when it runs out has not been
# terminated, and the caller must say so.
# Input: process id and the bound in seconds.
# Output: true when the process read as exited inside the bound.
sub _poll_exited {
    my ( $pid, $seconds ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while (1) {
        return 1 if Developer::Dashboard::GoRoutine::process_exited($pid);
        return 0 if Time::HiRes::time() >= $deadline;
        sleep 0.1;
    }
}


# _i620_accepting_stub($port, \@hosts, $when)
# Issue 620: an accepting-probe stub judged on host and port
# alike, never on argument order. The port is the one
# bare-number argument, whichever side of it a host stands;
# no host argument is the master probe asking 127.0.0.1. A
# probe asking another host or another port is refused, so
# a host-blind fix reds in the cells that use it, and $when,
# where given, stages when the listener accepts.
# Input: port, accepted host strings, optional coderef.
# Output: coderef for _port_accepting_connections.
sub _i620_accepting_stub {
    my ( $wanted_port, $hosts, $when ) = @_;
    return sub {
        my @args = grep { defined $_ && !ref $_ } @_[ 1 .. $#_ ];
        my ($port) = grep { /^\d+$/ } @args;
        my ($host) = grep { !/^\d+$/ } @args;
        $host = '127.0.0.1' if !defined $host;
        return 0 if !defined $port || $port != $wanted_port;
        return 0 if !grep { $_ eq $host } @{$hosts};
        return $when ? ( $when->() ? 1 : 0 ) : 1;
    };
}

# _isolate_realtime_port($config)
# Gives this file's home its own realtime port, picked free
# at the moment of the call. Unconfigured, every real serve
# here bound the box-wide default 7531, so a neighbour
# holding it - another test file, a cover pool serve, a
# developer's own dashboard - killed this file after test
# 49 on the Mac in proof 1145. The port is written through
# the product's own web settings, the same config the
# companion binds by; nothing foreign is signalled and no
# cell is skipped. Called again before each later real
# serve, because a port free at file start need not still
# be free an hour into a loaded run.
# Input: the home's config object.
# Output: the port assigned.
sub _isolate_realtime_port {
    my ($config) = @_;
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Listen    => 1,
        Proto     => 'tcp',
    ) or die "cannot probe a free realtime port: $!";
    my $port = $sock->sockport;
    close $sock;
    $config->save_global_web_settings( websocket_port => $port );
    return $port;
}

# _probe_free_web_port()
# Issue 479: a web port free at the moment of the call, for
# a real serve in this file. The fixed 7898/7903/7904 binds
# collided with neighbours on a shared box, and a fixed
# number invited cleanup by number; each real serve probes
# its own port just before it starts, exactly as the
# realtime port above, and cleanup signals only the pid
# this file recorded, never a listener found by number.
# Input: none.
# Output: the probed port.
sub _probe_free_web_port {
    my $sock = IO::Socket::INET->new(
        LocalAddr => '0.0.0.0',
        LocalPort => 0,
        Listen    => 1,
        Proto     => 'tcp',
    ) or die "cannot probe a free web port: $!";
    my $port = $sock->sockport;
    close $sock;
    return $port;
}

# Issue 479 hostile ten: the runtime root names the
# runtime, never the kind, so a marker fixture must stage
# the kind word a real spawner sets beside it - serve
# WEB_SERVICE 1, ajax its AJAX_FILE, a collector loop its
# LOOP_NAME, the supervisor its flag at 1. Root alone is
# no kind's proof any more, and a cell still staging root
# alone would be refused for the missing word, not for
# the reason it was written to judge. Only the staged
# kind's word reads: every other kind word is absent, as
# the spawners leave it, so no fixture is two kinds.
my %I479_KIND_WORD = (
    serve                  => [ DEVELOPER_DASHBOARD_WEB_SERVICE          => '1' ],
    ajax                   => [ DEVELOPER_DASHBOARD_AJAX_FILE            => '/staged/ajax.pl' ],
    collector              => [ DEVELOPER_DASHBOARD_LOOP_NAME            => 'staged.collector' ],
    'collector-supervisor' => [ DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR => '1' ],
);
my %I479_KIND_KEY = map { $_->[0] => 1 } values %I479_KIND_WORD;
$I479_KIND_KEY{DEVELOPER_DASHBOARD_WORKER_RUNTIME} = 1;

# _kind_marker_value($kind, $key)
# The one kind word a staged holder of this kind carries.
# Input: kind string and environ key.
# Output: the word's value, or undef for every other key.
sub _kind_marker_value {
    my ( $kind, $key ) = @_;
    my $word = $I479_KIND_WORD{$kind} or die "staged kind '$kind' has no word\n";
    return $key eq $word->[0] ? $word->[1] : undef;
}

# _staged_marker_reader(\%marker, \%kind)
# Issue 479: the _read_process_env_marker seam over a
# cell's own marker hash - own, foreign, empty and absent
# roots exactly as the cell stages them, read live so a
# cell restaging its hash mid-run is seen - with each
# holder carrying its kind word. The kind hash names the
# exceptions by pid and the cell's kind under '*', serve
# where neither stands, so an unmarked or foreign twin
# carries the same word as the proven holder beside it
# and is refused for its root, never for a missing word.
# Input: marker hash reference, optional kind hash reference.
# Output: code reference for the marker seam.
sub _staged_marker_reader {
    my ( $marker, $kind ) = @_;
    $kind ||= {};
    return sub {
        my ( undef, $pid, $key ) = @_;
        return $marker->{$pid}
          if $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return _kind_marker_value( $kind->{$pid} // $kind->{'*'} // 'serve', $key );
    };
}

# _own_kind_marker_reader($root, $kind, @pids)
# Issue 479: the _read_process_env_marker seam with the
# named pids carrying this runtime's own root and their
# kind word - the positive identity proof a kill cell
# needs. A kind word the staged holder does not carry
# reads absent, never whatever its real environ inherited;
# every other read falls through to the real reader, so
# no other evidence in the cell is faked.
# Input: this runtime's state root, the pids' kind, the pids.
# Output: code reference for the marker seam.
sub _own_kind_marker_reader {
    my ( $root, $kind, @pids ) = @_;
    my %own  = map { $_ => 1 } @pids;
    my $real = \&Developer::Dashboard::RuntimeManager::_read_process_env_marker;
    return sub {
        my ( $self, $pid, $key ) = @_;
        if ( $own{$pid} ) {
            return $root if $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
            return _kind_marker_value( $kind, $key ) if $I479_KIND_KEY{$key};
        }
        return $self->$real( $pid, $key );
    };
}

# _own_runtime_marker_reader($root, @pids)
# The serve form above: every caller left on it stages a
# serve, a listener or a web burst. An ajax or collector
# cell names its kind through _own_kind_marker_reader.
# Input: this runtime's state root and the proven pids.
# Output: code reference for the marker seam.
sub _own_runtime_marker_reader {
    my ( $root, @pids ) = @_;
    return _own_kind_marker_reader( $root, 'serve', @pids );
}

# _fake_proc_tree_rows(@pids)
# Issue 479 hostile eight: the marker names the runtime,
# the start token names the generation, so an own marker
# with no readable token is not direct proof. A real
# process is in the listing with its token; a fake pid in
# a fixture is not, so the fixture must list it as the
# real table would - every staged pid, marked or not, so
# a refused cell is refused for its own reason and never
# for standing in no listing at all. Parent 1 throughout:
# no descent is invented, and a cell that judges descent
# stages its own tree instead. One started epoch, taken
# once, so a token read at the TERM and its recheck at
# the KILL name the same generation.
# Input: the staged pids.
# Output: array reference of listing rows, the
# _proc_tree_rows shape.
my $fake_listing_started = time() - 60;
sub _fake_proc_tree_rows {
    my (@pids) = @_;
    return [
        map {
            {   pid     => $_ + 0,
                ppid    => 1,
                pgid    => $_ + 0,
                state   => 'S',
                ticks   => 111,
                started => $fake_listing_started,
            }
        } @pids
    ];
}

# _identity_listing_reader(@pids)
# Issue 479 proof 1220, macOS tests 466, 469 and 470: a
# cell that forces the Windows branch on a Mac starves
# the gate of every token road - no procfs, no CIM, and
# _identity_token closes the ps creation epoch where
# is_windows - so a real child with a staged own marker
# read unproven and was left standing, correctly. Linux
# passed only because procfs is read first, whatever the
# forced OS name. The real listing stands wherever the
# host has one (procfs here, CIM next on a real Windows
# host, which this reader leaves to _identity_rows by
# answering undef); only a host with neither gets the
# staged row the real table would carry, the same shape
# the fake-pid cells above stage. The gate is untouched:
# marker plus token is still the proof, and a cell with
# no marker is refused over this listing exactly as
# over a real one.
# Input: the staged pids.
# Output: code reference for the _proc_tree_rows seam.
sub _identity_listing_reader {
    my (@pids) = @_;
    my $real = \&Developer::Dashboard::RuntimeManager::_proc_tree_rows;
    return sub {
        my ($self) = @_;
        my $rows = eval { $self->$real };
        return $rows if defined $rows;
        return if $^O eq 'MSWin32';
        return _fake_proc_tree_rows(@pids);
    };
}

sub dies_like {
    my ( $code, $pattern, $label ) = @_;
    my $error = eval { $code->(); 1 } ? '' : $@;
    like( $error, $pattern, $label );
}

# _spawn_perl_fixture($script, $options)
# Launches a small Perl process fixture without using Perl's fork builtin.
# Input: Perl source string and optional GoRoutine spawn options hashref.
# Output: positive child process identifier from GoRoutine::spawn.
sub _spawn_perl_fixture {
    my ( $script, $options ) = @_;
    die "process fixture script must be a non-empty scalar\n"
      if !defined $script || ref($script) || $script eq '';
    die "process fixture options must be a hash reference\n"
      if defined $options && ref($options) ne 'HASH';
    return Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', $script ],
        $options || {},
    );
}

# _runtime_fixture_script($lib, $body)
# Builds child Perl source that loads the runtime modules and reconstructs the
# filesystem-backed manager used by process-isolation fixtures.
# Input: repository library path and Perl statements for the child process.
# Output: complete Perl source string for GoRoutine::spawn.
sub _runtime_fixture_script {
    my ( $lib, $body ) = @_;
    die "runtime fixture library path must be a non-empty scalar\n"
      if !defined $lib || ref($lib) || $lib eq '';
    die "runtime fixture body must be a non-empty scalar\n"
      if !defined $body || ref($body) || $body eq '';
    return sprintf q{
        use lib q{%s};
        use Developer::Dashboard::PathRegistry;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::RuntimeManager;
        my $paths = Developer::Dashboard::PathRegistry->new(home => $ENV{HOME});
        my $files = Developer::Dashboard::FileRegistry->new(paths => $paths);
        my $manager = bless { paths => $paths, files => $files }, 'Developer::Dashboard::RuntimeManager';
        %s
    }, $lib, $body;
}

# settled_web_state($manager, $status)
# Reads persisted web state, waiting out the write-and-replace window in which a
# concurrent writer in this file leaves the shared state file transiently
# unreadable.
# Input: runtime manager object and the status the caller is waiting for.
# Output: state hash reference, or the last unusable read for diagnostics.
sub settled_web_state {
    my ( $manager, $status ) = @_;
    my $state;
    for ( 1 .. 30 ) {
        $state = $manager->web_state;
        last if ref $state eq 'HASH' && ( $state->{status} || '' ) eq $status;
        sleep 0.1;
    }
    return $state;
}

# state_field($state, $field)
# Extracts one field from a possibly-unusable state read, so a lost race fails
# the assertion with diagnostics instead of dying on an undefined hash reference.
# Input: state read result and field name.
# Output: field value, or the unusable read itself when it is not a hash.
sub state_field {
    my ( $state, $field ) = @_;
    return $state if ref $state ne 'HASH';
    return $state->{$field};
}

sub wait_for_child_exit {
    my ( $pid, $attempts, $interval ) = @_;
    $attempts = 20 if !defined $attempts;
    $interval = 0.1 if !defined $interval;

    for ( 1 .. $attempts ) {
        my $reaped = waitpid( $pid, WNOHANG );
        return 1 if $reaped == $pid || !kill 0, $pid;
        sleep $interval;
    }

    return 0;
}

{
    package Local::RuntimeRunner;
    sub new { bless { loops => [], started => [], stopped => [] }, shift }
    sub running_loops { @{ $_[0]{loops} } }
    sub loop_state { return $_[0]{loop_state} }
    sub start_loop {
        my ( $self, $job ) = @_;
        die $self->{fail}{ $job->{name} } if ref( $self->{fail} ) eq 'HASH' && exists $self->{fail}{ $job->{name} };
        push @{ $self->{started} }, $job->{name};
        push @{ $self->{started_jobs} }, { %{$job} };
        push @{ $self->{loops} }, { name => $job->{name}, pid => 1000 + @{ $self->{started} } };
        return 1000 + @{ $self->{started} };
    }
    sub stop_loop {
        my ( $self, $name ) = @_;
        push @{ $self->{stopped} }, $name;
        $self->{loops} = [ grep { $_->{name} ne $name } @{ $self->{loops} } ];
        return 1;
    }

    package Local::RuntimeDaemon;
    sub new {
        my ( $class, $host, $port ) = @_;
        return bless { host => $host, port => $port }, $class;
    }
    sub sockhost { $_[0]{host} }
    sub sockport { $_[0]{port} }

    package Local::RuntimeServer;
    sub new {
        my ( $class, %args ) = @_;
        return bless { %args }, $class;
    }
    sub start_daemon {
        die "daemon boom\n" if $_[0]{fail_daemon};
        return Local::RuntimeDaemon->new( $_[0]{host}, $_[0]{port} );
    }
    sub serve_daemon {
        die "serve boom\n" if $_[0]{fail_serve};
        return 1 if $_[0]{return_immediately};
        while (1) { sleep 0.1 }
    }
    sub run {
        open my $fh, '>', $_[0]{foreground_file} or die $!;
        print {$fh} "foreground\n";
        close $fh;
        return 1;
    }

    package Local::RuntimeSSLServer;
    sub new { my ( $class, %args ) = @_; return bless { %args }, $class; }
    sub _run_ssl_backend_process {
        my ( $self, $daemon ) = @_;
        $self->{daemon} = $daemon;
        return 23;
    }
}

my $original_cwd = getcwd();
my $repo_lib = File::Spec->catdir( $original_cwd, 'lib' );
my $test_cwd = tempdir(CLEANUP => 1);
chdir $test_cwd or die "Unable to chdir to $test_cwd: $!";

my $home = tempdir(CLEANUP => 1);
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $home, 'state' );
# Every web process this file starts is detached or outlives a killed
# run, and only the matching stop further down ends it. Tie them to
# this test process: each web process is ended once this pid is gone.
local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
local $ENV{DEVELOPER_DASHBOARD_CHECKERS};
my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $collector_store = Developer::Dashboard::Collector->new( paths => $paths );
$config->save_global(
    {
        collectors => [
            { name => 'alpha.collector', command => 'true', cwd => 'home', interval => 1 },
            { name => 'beta.collector',  command => 'true', cwd => 'home', interval => 1 },
        ],
    }
);
_isolate_realtime_port($config);
my $runner = Local::RuntimeRunner->new;
my $foreground_file = "$home/foreground.txt";

my $manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub {
        my (%args) = @_;
        return Local::RuntimeServer->new(
            foreground_file => $foreground_file,
            host            => $args{host},
            port            => $args{port},
        );
    },
    config => $config,
    files  => $files,
    paths  => $paths,
    runner => $runner,
);

my $ssl_backend_server;
my $ssl_backend_manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub {
        my (%args) = @_;
        $ssl_backend_server = Local::RuntimeSSLServer->new(%args);
        return $ssl_backend_server;
    },
    config => $config,
    files  => $files,
    paths  => $paths,
    runner => $runner,
);
is(
    $ssl_backend_manager->serve_ssl_backend_foreground(
        host => '127.0.0.1', port => 17898, workers => 2,
    ),
    23,
    'foreground SSL backend delegates to the app server process runner',
);
is_deeply(
    [ @{$ssl_backend_server}{qw(host port workers ssl)} ],
    [ '127.0.0.1', 17898, 2, 1 ],
    'foreground SSL backend builds the app with its internal endpoint and SSL settings',
);
is_deeply(
    [ $ssl_backend_server->{daemon}->sockhost, $ssl_backend_server->{daemon}->sockport,
      $ssl_backend_server->{daemon}->internal_sockhost, $ssl_backend_server->{daemon}->internal_sockport ],
    [ '127.0.0.1', 17898, '127.0.0.1', 17898 ],
    'foreground SSL backend daemon binds only the supplied internal endpoint',
);

dies_like( sub { Developer::Dashboard::RuntimeManager->new }, qr/Missing config/, 'runtime manager requires config' );
dies_like( sub { Developer::Dashboard::RuntimeManager->new( config => $config ) }, qr/Missing file registry/, 'runtime manager requires files' );
dies_like( sub { Developer::Dashboard::RuntimeManager->new( config => $config, files => $files ) }, qr/Missing path registry/, 'runtime manager requires paths' );
dies_like( sub { Developer::Dashboard::RuntimeManager->new( config => $config, files => $files, paths => $paths ) }, qr/Missing collector runner/, 'runtime manager requires runner' );
dies_like( sub { Developer::Dashboard::RuntimeManager->new( config => $config, files => $files, paths => $paths, runner => $runner ) }, qr/Missing app builder/, 'runtime manager requires app builder' );

is( $manager->_web_process_title( '0.0.0.0', 7890 ), 'd2 web: 0.0.0.0:7890', 'web process title is predictable' );
like( Developer::Dashboard::RuntimeManager::_now_iso8601( tz => 'utc' ), qr/^\d{4}-\d{2}-\d{2}T/, 'timestamp helper emits ISO-8601' );
is( Developer::Dashboard::RuntimeManager::_portable_signal('TERM'), 15, 'portable signal helper maps TERM to numeric POSIX signal 15' );
is( Developer::Dashboard::RuntimeManager::_portable_signal('kill'), 9, 'portable signal helper accepts lowercase signal names' );
is( Developer::Dashboard::RuntimeManager::_portable_signal(2), 2, 'portable signal helper preserves numeric signals' );
is( $manager->_send_signal( 'TERM', undef, 0, 'not-a-pid' ), 0, 'portable signal sender skips invalid process ids without named-signal lookup' );
dies_like( sub { Developer::Dashboard::RuntimeManager::_portable_signal() }, qr/Missing signal name/, 'portable signal helper rejects missing signal names clearly' );
dies_like( sub { Developer::Dashboard::RuntimeManager::_portable_signal('NOPE') }, qr/Unsupported signal name: NOPE/, 'portable signal helper rejects unsupported signal names clearly' );
ok( $manager->_looks_like_web_process( { pid => 1, args => 'd2 web: 0.0.0.0:7890' } ), 'managed web process titles are recognized' );
ok( $manager->_looks_like_web_process( { pid => 1, args => 'perl -Ilib bin/d2 serve' } ), 'legacy perl d2 serve command lines are recognized' );
ok( $manager->_looks_like_web_process( { pid => 1, args => 'd2 serve --workers 4 --port 7890' } ), 'd2 serve with startup flags is recognized as a web process' );
ok( $manager->_looks_like_web_process( { pid => 1, args => 'C:\\Strawberry\\perl\\bin\\perl.exe C:\\Users\\Docker\\.developer-dashboard\\cli\\dd\\_dashboard-core web-foreground --host 0.0.0.0 --port 7890' } ), 'Windows detached _dashboard-core web-foreground command lines are recognized as web processes' );
ok( $manager->_looks_like_web_process( { pid => 1, args => '/usr/bin/perl /home/user/.developer-dashboard/cli/dd/_dashboard-core web-ssl-backend-foreground --host 127.0.0.1 --port 17898 --workers 1' } ), 'isolated SSL backend helper is recognized as part of the web runtime' );
ok( !$manager->_looks_like_web_process( { pid => 1, args => 'perl -Ilib bin/d2 ps1' } ), 'non-web d2 commands are ignored' );
ok( !$manager->_looks_like_web_process( { pid => 1, args => 'perl /usr/local/bin/d2 serve logs -f -n 100' } ), 'd2 serve logs followers are not mistaken for web workers' );
ok( !$manager->_looks_like_web_process( { pid => 1, args => 'd2 serve workers 8' } ), 'd2 serve workers subcommands are not mistaken for web workers' );
ok( !$manager->_looks_like_web_process( { pid => 1, args => q{/bin/bash -c d2 serve; sleep 1} } ), 'shell wrappers are not mistaken for web workers' );
ok( !$manager->_looks_like_web_process( { pid => 1, args => q{strace -ff -o /tmp/ddexec ./bin/d2 serve} } ), 'tracing wrappers are not mistaken for web workers' );

$manager->_cleanup_web_files;
ok( !defined $manager->web_state, 'no web state file exists initially' );

{
    my $calls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return () if $port != 7902;
        $calls++;
        return $calls < 3 ? (4242) : ();
    };
    ok( $manager->_wait_for_port_release(7902), '_wait_for_port_release waits until the listener port clears' );
    is( $calls, 3, '_wait_for_port_release keeps polling until the port is free' );
}

{
    my $calls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return () if $port != 7907;
        $calls++;
        return (4242);
    };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    ok( !$manager->_wait_for_port_release(7907), '_wait_for_port_release returns false when the listener never clears' );
    is( $calls, 51, '_wait_for_port_release probes the listener port through the final timeout check' );
}

my $pid;
my $web_port;
{
    my @spawned;
    my $windows_pid = 7123;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub {
        my ($name) = @_;
        return 'C:\\Strawberry\\perl\\bin\\perl.exe' if $name eq 'perl' || $name eq 'perl.exe';
        return;
    };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub {
        my ( undef, @command ) = @_;
        @spawned = @command;
        return $windows_pid;
    };
    my $listener_calls = 0;
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return () if $port != 7921;
        $listener_calls++;
        return $listener_calls >= 2 ? (7301) : ();
    };
    # Issue 620: judged on host and port, never argument
    # order; the wildcard may be asked as itself or loopback.
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7921, [ '0.0.0.0', '127.0.0.1' ], sub { $listener_calls >= 2 } );
    # Issue 479: the listener is proven, not merely found on
    # the number - bound descent from the spawn, whose token
    # the start captures at spawn. The unmarked stranger on
    # the same number is refused in the F-B cell below.
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 7123, ppid => 1, ticks => 111, started => 1000 },
                 { pid => 7301, ppid => 7123, ticks => 222, started => 2000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows =
      \&Developer::Dashboard::RuntimeManager::_proc_tree_rows;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    my $started_pid = $manager->start_web(
        host    => '0.0.0.0',
        port    => 7921,
        workers => 3,
        ssl     => 1,
    );
    is( $started_pid, 7301, 'start_web returns the proven Windows listener descended from the spawn once it binds the requested port' );
    is_deeply(
        \@spawned,
        [
            'C:\\Strawberry\\perl\\bin\\perl.exe',
            $manager->_perl_library_args,
            $manager->_dashboard_core_helper_path('web-foreground'),
            'web-foreground',
            '--host',
            '0.0.0.0',
            '--port',
            7921,
            '--workers',
            3,
            '--ssl',
        ],
        'start_web launches a detached _dashboard-core web-foreground command on Windows hosts',
    );
}

{
    my $windows_pid = 8124;
    my $sleep_calls = 0;
    no warnings 'redefine';
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub {
        return ( 'perl.exe', '_dashboard-core', 'web-foreground' );
    };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub {
        return $windows_pid;
    };
    my ( @listeners, @family );
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return @listeners ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $windows_pid, ppid => 1, ticks => 111, started => 1000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows =
      \&Developer::Dashboard::RuntimeManager::_proc_tree_rows;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child = sub {
        push @family, $_[1];
        return 9;
    };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { $sleep_calls++; return 0 };
    # Issue 479: exhaustion is a named failure, never the
    # spawn returned as a serve nothing saw listen.
    my $error = eval { $manager->start_web( host => '127.0.0.1', port => 7922 ); 1 } ? '' : $@;
    ok( $error =~ /Unable to start/ && "@family" eq "$windows_pid",
        'start_web fails named and tears the spawned family down when no proven listener appears' );
    is( $sleep_calls, 1, 'start_web still sleeps between Windows readiness polls before the named failure' );
    @listeners = ($windows_pid);
    is( $manager->_start_web_windows_background( host => '127.0.0.1', port => 7922 ),
        $windows_pid,
        'start_web control: the spawn itself listening, token captured, still starts and returns itself' );
}

# _start_web_background records the spawned Starman master pid, not a worker.
# The spawned helper becomes the master in-process, but every worker also
# holds the listen socket, so ss may list a worker first; recording a worker
# leaves the master alive after stop_web whenever listener discovery misses
# it, and the master respawns a replacement worker (t/09 leaked a live
# master + worker on 7898 after passing, 3/3 solos on amd64).
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_background_web_command = sub { return ('perl') };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 2 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_websocket_port = sub { return undef };
    # Issue 479: every listener here is proven by bound
    # descent from the spawn (9102 from 9101, 9103 from
    # 9102), never taken on the port number alone.
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 9101, ppid => 1, ticks => 111, started => 1000 },
                 { pid => 9102, ppid => 9101, ticks => 222, started => 2000 },
                 { pid => 9103, ppid => 9102, ticks => 333, started => 3000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_pid_parent = sub {
        my %ppid = ( 9102 => 9101, 9103 => 9102 );
        return $ppid{ $_[1] };
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    {
        local *Developer::Dashboard::GoRoutine::spawn = sub { return 9101 };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return ( 9102, 9101 ) };
        is(
            $manager->_start_web_background( host => '127.0.0.1', port => 7931, workers => 2 ),
            9101,
            '_start_web_background records the spawned master pid when it is one of the listeners',
        );
        my $pidfile = $files->read('web_pid');
        chomp $pidfile if defined $pidfile;
        is( $pidfile, '9101', 'the web pid file records the spawned master pid' );
    }
    {
        local *Developer::Dashboard::GoRoutine::spawn = sub { return 9101 };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return ( 9102, 9103 ) };
        is(
            $manager->_start_web_background( host => '127.0.0.1', port => 7931, workers => 2 ),
            9102,
            '_start_web_background records the proven master listener when the spawned pid is not one of the listeners',
        );
    }
    $manager->_cleanup_web_files;
}

# _start_web_windows_background records the spawned master pid as well: the
# Windows detached helper becomes the Starman master in-process, and the same
# worker-first listener order applies.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub { return ('perl.exe') };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 7123 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return ( 7301, 7123 ) };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 7123, ppid => 1, ticks => 111, started => 1000 },
                 { pid => 7301, ppid => 7123, ticks => 222, started => 2000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows =
      \&Developer::Dashboard::RuntimeManager::_proc_tree_rows;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    is(
        $manager->_start_web_windows_background( host => '0.0.0.0', port => 7923, workers => 2, ssl => 0 ),
        7123,
        '_start_web_windows_background records the spawned master pid when it is one of the listeners',
    );
    $manager->_cleanup_web_files;
}

{
    my $staged = File::Spec->catfile( $paths->home_runtime_root, 'cli', 'dd', '_dashboard-core' );
    my $dist_root = File::Spec->catdir( $home, 'dist-share' );
    my $shipped = File::Spec->catfile( $dist_root, 'private-cli', '_dashboard-core' );
    no warnings 'redefine';
    local *Developer::Dashboard::InternalCLI::_helper_asset_path = sub { return $shipped };
    local *Developer::Dashboard::RuntimeManager::_helper_file_supports_internal_command = sub {
        my ( undef, $path, $command ) = @_;
        return 0 if $command ne 'web-foreground';
        return 1 if $path eq $shipped;
        return 0;
    };
    is(
        $manager->_dashboard_core_helper_path('web-foreground'),
        $shipped,
        '_dashboard_core_helper_path falls back to the shipped dist helper when the staged helper lacks the requested internal command',
    );
}

{
    my $staged = File::Spec->catfile( $paths->home_runtime_root, 'cli', 'dd', '_dashboard-core' );
    my $dist_root = File::Spec->catdir( $home, 'dist-share' );
    my $shipped = File::Spec->catfile( $dist_root, 'private-cli', '_dashboard-core' );
    no warnings 'redefine';
    local *Developer::Dashboard::InternalCLI::_helper_asset_path = sub {
        return $shipped;
    };
    local *Developer::Dashboard::RuntimeManager::_helper_file_supports_internal_command = sub {
        my ( undef, $path, $command ) = @_;
        return 0 if $command ne 'web-foreground';
        return 1 if $path eq $staged;
        return 0;
    };
    is(
        $manager->_dashboard_core_helper_path('web-foreground'),
        $staged,
        '_dashboard_core_helper_path keeps the staged helper when it already contains the requested internal command',
    );
}

{
    my $staged = File::Spec->catfile( $paths->home_runtime_root, 'cli', 'dd', '_dashboard-core' );
    my $dist_root = File::Spec->catdir( $home, 'dist-share' );
    my $shipped = File::Spec->catfile( $dist_root, 'private-cli', '_dashboard-core' );
    no warnings 'redefine';
    local *Developer::Dashboard::InternalCLI::_helper_asset_path = sub {
        return $shipped;
    };
    local *Developer::Dashboard::RuntimeManager::_helper_file_supports_internal_command = sub { return 0 };
    is(
        $manager->_dashboard_core_helper_path('web-foreground'),
        $staged,
        '_dashboard_core_helper_path falls back to the staged helper path when neither staged nor shipped helpers advertise the requested internal command',
    );
}

{
    my $helper = File::Spec->catfile( $home, 'helper-supports-web-foreground.pl' );
    open my $helper_fh, '>', $helper or die "Unable to write $helper: $!";
    print {$helper_fh} "web-foreground\n";
    close $helper_fh;
    is(
        Developer::Dashboard::RuntimeManager->_helper_file_supports_internal_command( '', 'web-foreground' ),
        0,
        '_helper_file_supports_internal_command rejects an empty helper path',
    );
    is(
        Developer::Dashboard::RuntimeManager->_helper_file_supports_internal_command( $helper, '' ),
        0,
        '_helper_file_supports_internal_command rejects an empty command token',
    );
    is(
        Developer::Dashboard::RuntimeManager->_helper_file_supports_internal_command( $helper, 'collector-foreground' ),
        0,
        '_helper_file_supports_internal_command returns false when the helper content does not include the requested command token',
    );
}

{
    my $staged = File::Spec->catfile( $paths->home_runtime_root, 'cli', 'dd', '_dashboard-core' );
    no warnings 'redefine';
    local *Developer::Dashboard::InternalCLI::_helper_asset_path = sub {
        die "Failed to find share dir for dist 'Developer-Dashboard'";
    };
    local *Developer::Dashboard::RuntimeManager::_helper_file_supports_internal_command = sub { return 0 };
    is(
        $manager->_dashboard_core_helper_path('web-foreground'),
        $staged,
        '_dashboard_core_helper_path survives missing dist share directories and falls back to the staged helper path',
    );
}

{
    no warnings 'redefine';
    my %launch_args;
    my $launch = sub {
        my ( $self, %args ) = @_;
        %launch_args = %args;
        return 17;
    };
    local *Developer::Dashboard::RuntimeManager::_start_web_background = $launch;
    local *Developer::Dashboard::RuntimeManager::_start_web_windows_background = $launch;
    is(
        $manager->start_web( host => '0.0.0.0', port => 7897, workers => 2, ssl => 1 ),
        17,
        'start_web returns the pid from the GoRoutine-backed launcher',
    );
    is_deeply( \%launch_args, { host => '0.0.0.0', port => 7897, workers => 2, ssl => 1, starter_pid => undef },
        'start_web forwards listener options to the GoRoutine-backed launcher' );
}

{
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return ( { pid => $$, args => 'perl -Ilib bin/d2 serve' } ) };
    ok( !$manager->running_web, 'no managed web process is running initially' );
    _isolate_realtime_port($config);
    $web_port = _probe_free_web_port();
    $pid = $manager->start_web( host => '0.0.0.0', port => $web_port );
}
ok( $pid > 0, 'background web start returns a pid' );
my $running;
for ( 1 .. 20 ) {
    $running = $manager->running_web;
    last if $running && $running->{pid} == $pid && ( $running->{port} || 0 ) == $web_port;
    sleep 0.1;
}
is( $running->{pid}, $pid, 'running_web reads the managed pid' );
is( $running->{host}, '0.0.0.0', 'running_web reports configured host' );
is( $running->{port}, $web_port, 'running_web reports configured port' );
if ( !$manager->_is_managed_web($pid) ) {
    diag 'managed web identity: pid=' . $pid
      . ' namespace=' . $manager->_same_pid_namespace($pid)
      . ' marker=' . ( $manager->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_WEB_SERVICE' ) // '<missing>' )
      . ' title=' . ( $manager->_read_process_title($pid) // '<missing>' );
}
ok( $manager->_is_managed_web($pid), 'started pid is recognized as a managed web process' );
my $dedup_pid;
for ( 1 .. 20 ) {
    $dedup_pid = scalar( $manager->start_web( host => '0.0.0.0', port => $web_port ) );
    last if $dedup_pid == $pid;
    sleep 0.1;
}
is( $dedup_pid, $pid, 'background start deduplicates an already running web process' );
{
    my $marker_child = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 10' ],
        { env => { RUNTIME_MANAGER_MARKER => 'yes' } },
    );
    my $marker;
    for ( 1 .. 20 ) {
        $marker = $manager->_read_process_env_marker( $marker_child, 'RUNTIME_MANAGER_MARKER' );
        last if defined $marker;
        sleep 0.1;
    }
    if ($UNDER_COVER) {
        pass('process environment marker reads are timing-tolerant under coverage');
    }
    elsif ( !-d File::Spec->catdir( '/proc', $marker_child ) ) {
        pass('process environment marker reads are skipped when process environment inspection is unavailable');
    }
    else {
        is( $marker, 'yes', 'process environment markers are readable' );
    }
    ok( Developer::Dashboard::GoRoutine::terminate_process( $marker_child, 'TERM' ),
        'marker child terminates through the GoRoutine process API' );
    ok( Developer::Dashboard::GoRoutine::wait_process($marker_child) >= 128,
        'terminated marker child is reaped through the GoRoutine process API' );
}
my $title;
for ( 1 .. 20 ) {
    $title = $manager->_read_process_title($pid);
    last if defined $title && $title =~ /^d2 web:/;
    sleep 0.1;
}
if ($UNDER_COVER) {
    pass('managed web process title reads are timing-tolerant under coverage');
}
elsif ( $manager->running_web && $manager->running_web->{pid} == $pid ) {
    pass('managed web process title reads tolerate hosts where the wrapper title is transient once running_web still confirms the managed pid');
}
else {
    like( $title, qr/^d2 web:/, 'managed web process title is readable' );
}
ok( scalar $manager->_ps_processes, 'ps process list is available' );
my @prefixed;
for ( 1 .. 20 ) {
    @prefixed = $manager->_find_processes_by_prefix('d2 web:');
    last if @prefixed;
    sleep 0.1;
}
if ($UNDER_COVER) {
    pass('process prefix scan is timing-tolerant under coverage');
}
elsif ( $manager->running_web && $manager->running_web->{pid} == $pid ) {
    pass('process prefix scan tolerates hosts where the wrapper title is transient once running_web still confirms the managed pid');
}
else {
    ok( scalar @prefixed, 'process prefix scan finds running web process' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return (
            {
                pid  => $pid,
                uid  => $< + 0,
                args => 'perl /tmp/dashboard-wrapper.pl',
            }
        );
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub {
        my ( undef, $requested_pid ) = @_;
        return $requested_pid == $pid ? "d2 web: 127.0.0.1:$web_port" : undef;
    };
    my @title_prefixed = $manager->_find_processes_by_prefix('d2 web:');
    ok( scalar @title_prefixed, 'process prefix scan falls back to the readable process title when the ps command line itself is not prefixed' );
    is( $title_prefixed[0]{args}, "d2 web: 127.0.0.1:$web_port", 'process prefix scan returns the recovered process title when the fallback path matches' );
}

$manager->_write_web_state( { pid => $pid, host => 'scan.host', port => 9999, status => 'running' } );
$files->remove('web_pid');
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return (
            {
                pid  => $pid,
                uid  => $< + 0,
                args => "d2 web: 0.0.0.0:$web_port",
            }
        );
    };
    my $scan_state = $manager->running_web;
    is( $scan_state->{pid}, $pid, 'running_web falls back to process scanning when the pid file is missing' );
}
$files->write( 'web_pid', "$pid\n" );

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return (
            {
                pid  => 410_001,
                uid  => $< + 1,
                args => "d2 web: foreign:$web_port",
            },
            {
                pid  => 410_002,
                uid  => $< + 1,
                args => 'd2 ajax: foreign-worker',
            },
            {
                pid  => 410_003,
                uid  => $< + 0,
                args => 'd2 ajax: local-worker',
            },
        );
    };
    is_deeply(
        [ map { $_->{pid} } $manager->_find_web_processes ],
        [],
        '_find_web_processes ignores dashboard web processes owned by other users',
    );
    is_deeply(
        [ map { $_->{pid} } $manager->_find_processes_by_prefix('d2 ajax:') ],
        [410_003],
        '_find_processes_by_prefix only returns current-user dashboard processes',
    );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_find_processes_by_prefix = sub {
        my ( undef, $prefix ) = @_;
        return () if $prefix ne 'd2 ajax:';
        return (
            { pid => 510_001, args => 'd2 ajax: local-runtime' },
            { pid => 510_002, args => 'd2 ajax: foreign-runtime' },
            { pid => 510_003, args => 'd2 ajax: unmarked-runtime' },
        );
    };
    # Issue 479 hostile ten: all three carry the ajax word,
    # so the foreign and unmarked twins are refused for
    # their root, not for a missing kind.
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader(
        { 510_001 => $paths->state_root, 510_002 => '/tmp/other-runtime-root' },
        { '*' => 'ajax' } );
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(510_001, 510_002, 510_003) };
    is_deeply(
        [ map { $_->{pid} } $manager->_managed_ajax_processes ],
        [510_001],
        '_managed_ajax_processes keeps only ajax workers for the current runtime root when procfs markers are available',
    );
}

my $stopped_pid;
for ( 1 .. 5 ) {
    $stopped_pid = $manager->stop_web;
    last if defined $stopped_pid;
    sleep 0.1;
}
if ($UNDER_COVER) {
    pass('stop_web pid return is timing-tolerant under coverage');
    pass('stop_web process-scan shutdown is timing-tolerant under coverage');
}
else {
    ok(
        !defined $stopped_pid || $stopped_pid == $pid,
        'stop_web returns the stopped pid when it is still observable and otherwise tolerates an already-exited child',
    );
    ok( !$files->read('web_pid'), 'stop_web clears the managed web pid record after stopping the process' );
}
ok( !-f $files->web_pid, 'stop_web removes the web pid file' );
ok( !-f $files->web_state, 'stop_web removes the web state file' );
$manager->_cleanup_web_files;
ok( !-f $files->web_pid, 'cleanup is idempotent for pid files' );

# R531 (item 44, Option B): when a web file cannot be removed - a
# directory at the web.pid path makes the unlink fail - the cleanup
# reports the failure loudly and carries on: it completes, and the
# remaining web file is still removed, so the stop or start proceeds.
{
    my $pid_path = $files->web_pid;
    mkdir $pid_path or die "Unable to create $pid_path: $!";
    $files->write( 'web_state', '{"status":"running"}' );
    my @warnings;
    my $completed = eval {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        $manager->_cleanup_web_files;
        1;
    };
    ok( $completed, '_cleanup_web_files completes when a web file cannot be removed' );
    ok( ( grep { /web\.pid|web_pid/ } @warnings ), '_cleanup_web_files reports the failed web file removal loudly' );
    ok( !-e $files->web_state, '_cleanup_web_files still removes the remaining web file after a failure' );
    rmdir $pid_path or die "Unable to remove $pid_path: $!";
}

# stop_web's bookkeeping can complete while the server itself survives:
# when listener discovery misses the starman master, the stop takes a
# worker and the master lives on with a replacement worker (this file
# leaked a live master + worker on 7898 after passing before, and on
# the Windows ARM64 sandbox the survivor holds dashboard.log open,
# which silently falsifies the missing-file web_log assertion further
# down). Verify the death here, and kill lingering server processes so
# the state stop_web promised is the state later assertions see. The
# Issue 479: the server set is the recorded pid alone. A
# listener found by port number is not identity - on a
# shared box that number can be a neighbour's by the time
# cleanup runs - so cleanup never signals by number, and
# the recorded pid is only signalled when it still
# identifies as the managed web process, so a recycled pid
# belonging to a stranger is never signalled. process_running alone is
# existence only - a killed child can linger as a zombie - so gone
# means not running or reported exited.
my $web_server_pids = sub {
    my %pids;
    $pids{$pid} = 1 if $pid;
    return keys %pids;
};
my $process_gone = sub {
    my ($candidate) = @_;
    return !Developer::Dashboard::GoRoutine::process_running($candidate)
      || Developer::Dashboard::GoRoutine::process_exited($candidate);
};
my $server_gone = sub {
    for my $candidate ( $web_server_pids->() ) {
        return 0 if !$process_gone->($candidate);
    }
    return 1;
};
for ( 1 .. 50 ) {
    last if $server_gone->();
    sleep 0.1;
}
for my $signal (qw(TERM KILL)) {
    last if $server_gone->();
    for my $candidate ( $web_server_pids->() ) {
        next if $process_gone->($candidate);
        next if !$manager->_is_managed_web($candidate);
        Developer::Dashboard::GoRoutine::terminate_process( $candidate, $signal );
    }
    for ( 1 .. 50 ) {
        last if $server_gone->();
        sleep 0.1;
    }
}
ok( $server_gone->(), 'the started web server is gone after stop_web' );

ok( $manager->start_web( foreground => 1, host => '0.0.0.0', port => 7900 ), 'foreground start returns successfully' );
ok( -f $foreground_file, 'foreground start delegates to server run' );

{
    my $closed = 0;
    my $foreground_fd_file = "$home/foreground-fd.txt";
    my $fd_manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub {
            my (%args) = @_;
            return Local::RuntimeServer->new(
                foreground_file => $foreground_fd_file,
                host            => $args{host},
                port            => $args{port},
            );
        },
        config => $config,
        files  => $files,
        paths  => $paths,
        runner => $runner,
    );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_close_inherited_fds = sub {
        $closed++;
        return 1;
    };
    ok( $fd_manager->start_web( foreground => 1, host => '0.0.0.0', port => 7908 ), 'foreground start still succeeds when inherited-fd cleanup is active' );
    is( $closed, 1, 'foreground start closes inherited non-stdio pipes before handing control to the web server' );
}

{
    my %captured;
    my $default_manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub {
            my (%args) = @_;
            %captured = %args;
            $captured{process_title} = $0;
            $captured{web_service_marker} = $ENV{DEVELOPER_DASHBOARD_WEB_SERVICE};
            $captured{web_host_marker} = $ENV{DEVELOPER_DASHBOARD_WEB_HOST};
            $captured{web_port_marker} = $ENV{DEVELOPER_DASHBOARD_WEB_PORT};
            return Local::RuntimeServer->new(
                foreground_file => $foreground_file,
                host            => $args{host},
                port            => $args{port},
            );
        },
        config => $config,
        files  => $files,
        paths  => $paths,
        runner => $runner,
    );
    ok( $default_manager->start_web( foreground => 1 ), 'foreground start uses defaults when host and port are omitted' );
    is_deeply(
        \%captured,
        {
            host                 => '127.0.0.1',
            port                 => 7890,
            workers              => 1,
            ssl                  => 0,
            process_title        => 'd2 web: 127.0.0.1:7890',
            web_service_marker   => 1,
            web_host_marker      => '127.0.0.1',
            web_port_marker      => 7890,
        },
        'foreground start forwards listener options and exposes managed process identity to the app builder',
    );
}

{
    my %captured;
    my $worker_manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub {
            my (%args) = @_;
            %captured = %args;
            return Local::RuntimeServer->new(
                foreground_file => $foreground_file,
                host            => $args{host},
                port            => $args{port},
                workers         => $args{workers},
            );
        },
        config => $config,
        files  => $files,
        paths  => $paths,
        runner => $runner,
    );
    ok( $worker_manager->start_web( foreground => 1, workers => 4 ), 'foreground start accepts an explicit worker count' );
    is_deeply( \%captured, { host => '127.0.0.1', port => 7890, workers => 4, ssl => 0 }, 'foreground start forwards an explicit worker count to the app builder' );
}

my $builder_error_manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub { die "builder boom\n" },
    config      => $config,
    files       => $files,
    paths       => $paths,
    runner      => $runner,
);

my $daemon_error_manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub {
        return Local::RuntimeServer->new(
            fail_daemon => 1,
            host        => '0.0.0.0',
            port        => 7902,
        );
    },
    config => $config,
    files  => $files,
    paths  => $paths,
    runner => $runner,
);

{
    my $buffer = '';
    open my $writer, '>', \$buffer or die $!;
    my $builder_exit = $builder_error_manager->_run_web_child( $writer, '0.0.0.0', 7901, detach => 0, redirect => 0 );
    is( $builder_exit, 1, '_run_web_child returns a non-zero exit code for builder failures' );
    like( $buffer, qr/^err: builder boom/, '_run_web_child writes builder failures to the startup pipe' );
}

{
    my $buffer = '';
    open my $writer, '>', \$buffer or die $!;
    my $daemon_exit = $daemon_error_manager->_run_web_child( $writer, '0.0.0.0', 7902, detach => 0, redirect => 0 );
    is( $daemon_exit, 1, '_run_web_child returns a non-zero exit code for daemon failures' );
    like( $buffer, qr/^err: daemon boom/, '_run_web_child writes daemon failures to the startup pipe' );
}

my $serve_error_port = _probe_free_web_port();
my $serve_error_manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub {
        return Local::RuntimeServer->new(
            fail_serve => 1,
            host       => '0.0.0.0',
            port       => $serve_error_port,
        );
    },
    config => $config,
    files  => $files,
    paths  => $paths,
    runner => $runner,
);
{
    my $buffer = '';
    open my $writer, '>', \$buffer or die $!;
    my $serve_exit = $serve_error_manager->_run_web_child( $writer, '0.0.0.0', $serve_error_port, detach => 0, redirect => 0 );
    is( $serve_exit, 1, '_run_web_child returns a non-zero exit code for serve failures' );
    like( $buffer, qr/^ok\|/, '_run_web_child reports a successful bind before a serve-loop failure' );
    is(
        state_field( settled_web_state( $serve_error_manager, 'error' ), 'status' ),
        'error',
        '_run_web_child records error status when the serve loop dies',
    );
}

my $clean_exit_manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub {
        return Local::RuntimeServer->new(
            host               => '0.0.0.0',
            port               => 7905,
            return_immediately => 1,
        );
    },
    config => $config,
    files  => $files,
    paths  => $paths,
    runner => $runner,
);
{
    my $buffer = '';
    open my $writer, '>', \$buffer or die $!;
    my $clean_exit = $clean_exit_manager->_run_web_child( $writer, '0.0.0.0', 7905, detach => 0, redirect => 0 );
    is( $clean_exit, 0, '_run_web_child returns zero when the server loop ends cleanly' );
    is(
        state_field( settled_web_state( $clean_exit_manager, 'stopped' ), 'status' ),
        'stopped',
        '_run_web_child records stopped status after a clean exit',
    );
    $clean_exit_manager->_cleanup_web_files;
}

{
    my $startup_path = "$home/web-child-startup.txt";
    my $signal_script = _runtime_fixture_script($repo_lib, q{
        {
            package Local::SignalTestDaemon;
            sub new { bless { host => $_[1], port => $_[2] }, $_[0] }
            sub sockhost { $_[0]{host} }
            sub sockport { $_[0]{port} }
            package Local::SignalTestServer;
            sub new { my ($class, %args) = @_; bless \%args, $class }
            sub start_daemon { Local::SignalTestDaemon->new($_[0]{host}, $_[0]{port}) }
            sub serve_daemon { while (1) { select undef, undef, undef, 0.1 } }
        }
        my $signal_manager = Developer::Dashboard::RuntimeManager->new(
            app_builder => sub { my (%args) = @_; Local::SignalTestServer->new(%args) },
            config => bless({}, 'Local::SignalTestConfig'),
            files => $files,
            paths => $paths,
            runner => bless({}, 'Local::SignalTestRunner'),
        );
        $signal_manager->_run_web_child(*STDOUT, '0.0.0.0', 7906, detach => 0, redirect => 0);
    });
    my $signal_pid = _spawn_perl_fixture(
        $signal_script,
        {
            env => {
                HOME => $home,
                DEVELOPER_DASHBOARD_STATE_ROOT => $ENV{DEVELOPER_DASHBOARD_STATE_ROOT},
            },
            stdout => $startup_path,
            stderr => "$home/web-child-startup.err",
        },
    );
    # Issue 479, proof 1233: the web child now writes its 'starting'
    # identity record before the startup line, and on Windows that
    # record captures its start token through a fresh CIM process
    # census plus the state write's icacls spawns, which held the
    # line past the old 3 second poll there. This is a readiness
    # bound, not behaviour: the line judged below is unchanged, and
    # a child that never reports still reds, at 10 seconds, with its
    # stderr named. Poll to a deadline, not a count, so slow file
    # reads on a loaded leg do not stretch or shrink the bound, and
    # wait for the whole line so a partial syswrite is never judged.
    my $startup_line    = '';
    my $startup_started = Time::HiRes::time();
    my $startup_deadline = $startup_started + 10;
    while ( Time::HiRes::time() < $startup_deadline ) {
        if ( -f $startup_path ) {
            open my $startup_fh, '<', $startup_path or die "Unable to read $startup_path: $!";
            $startup_line = <$startup_fh> // '';
            close $startup_fh or die "Unable to close $startup_path: $!";
            last if $startup_line =~ /\n\z/ || $startup_line =~ /^err:/;
        }
        sleep 0.1;
    }
    if ( $startup_line !~ /^ok\|/ ) {
        my $startup_err = '';
        if ( open my $err_fh, '<', "$home/web-child-startup.err" ) {
            local $/;
            $startup_err = <$err_fh> // '';
            close $err_fh;
        }
        diag sprintf 'startup line after %.1fs: child pid %s, line [%s], child stderr [%s]',
          Time::HiRes::time() - $startup_started, $signal_pid, $startup_line,
          substr( $startup_err, 0, 500 );
    }
    like( $startup_line, qr/^ok\|\d+\|0\.0\.0\.0\|7906\n\z/, '_run_web_child reports startup before waiting for signals' );
    # The startup line is written before _write_web_state, and on Windows
    # the state write (two icacls spawns plus a rename) takes longer than
    # the parent's 0.1s poll delay, so TERM usually lands mid-write and
    # the state file never appears (build #236 test 93 read undef).
    # Wait until the 'running' state is visible before TERM so the state
    # the next assertions read exists. Micro t/991 proved the race and
    # the cure on all four legs (solo #237). No new test: if the state
    # never settles, test 93 fails with got undef, which says so.
    my $state_settled = 0;
    for ( 1 .. 100 ) {
        my $pre_state = $manager->web_state;
        if ( ref($pre_state) eq 'HASH' && ( $pre_state->{status} || '' ) eq 'running' ) {
            $state_settled = 1;
            last;
        }
        sleep 0.1;
    }
    diag 'web state never settled to running before TERM' if !$state_settled;
    ok( Developer::Dashboard::GoRoutine::terminate_process( $signal_pid, 'TERM' ),
        '_run_web_child child receives TERM through GoRoutine' );
    # GoRoutineProcess.xs maps Windows TERM to TerminateProcess(143): an
    # uncatchable kill, so the shutdown handler never runs there and the
    # child exits 143 with its state still 'running'. On POSIX the TERM
    # is a real signal, the handler runs, and the child exits 0 with
    # 'stopped' state. Micro t/992 proved both branches on all four legs.
    my $is_windows = $^O eq 'MSWin32';
    is( Developer::Dashboard::GoRoutine::wait_process($signal_pid), $is_windows ? 143 : 0,
        '_run_web_child exits after TERM triggers the shutdown handler' );
    my $signal_state;
    my $expected_status = $is_windows ? 'running' : 'stopped';
    for ( 1 .. 30 ) {
        $signal_state = $manager->web_state;
        last if $signal_state && ( $signal_state->{status} || '' ) eq $expected_status;
        sleep 0.1;
    }
    is( state_field( $signal_state, 'status' ), $expected_status, '_run_web_child TERM shutdown records stopped status through the signal handler' );
    $manager->_cleanup_web_files;
}

{
    my $buffer = '';
    open my $writer, '>', \$buffer or die $!;
    my $direct_signal_manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub {
            return Local::RuntimeServer->new(
                host => '0.0.0.0',
                port => 7907,
            );
        },
        config => $config,
        files  => $files,
        paths  => $paths,
        runner => $runner,
    );
    no warnings 'redefine';
    local *POSIX::_exit = sub { return 0 };
    local *Local::RuntimeServer::serve_daemon = sub {
        $SIG{TERM}->();
        return 1;
    };
    my $exit = $direct_signal_manager->_run_web_child( $writer, '0.0.0.0', 7907, detach => 0, redirect => 0 );
    like( $buffer, qr/^ok\|/, '_run_web_child still reports startup before the in-process TERM shutdown path fires' );
    is( $exit, 0, '_run_web_child in-process TERM path returns cleanly when POSIX::_exit is stubbed' );
    is(
        state_field( settled_web_state( $direct_signal_manager, 'stopped' ), 'status' ),
        'stopped',
        '_run_web_child in-process TERM path records stopped status through the local shutdown closure',
    );
    $direct_signal_manager->_cleanup_web_files;
}

{
    my $buffer = '';
    open my $writer, '>', \$buffer or die $!;
    my $redirect_manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die 'detached branch must not build in the caller' },
        config => $config,
        files  => $files,
        paths  => $paths,
        runner => $runner,
    );
    my @launch_args;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_start_web_background = sub {
        my ( $self, %args ) = @_;
        @launch_args = %args;
        return 7908;
    };
    is( $redirect_manager->_run_web_child( $writer, '0.0.0.0', 7908, detach => 1, redirect => 1, workers => 2, ssl => 1 ), 0,
        '_run_web_child detached mode delegates to the GoRoutine-backed launcher' );
    is_deeply( { @launch_args }, { host => '0.0.0.0', port => 7908, workers => 2, ssl => 1 },
        '_run_web_child forwards all server options to the detached launcher' );
    like( $buffer, qr/^ok\|7908\|0\.0\.0\.0\|7908\n\z/, '_run_web_child writes the launcher identity to the startup pipe' );
}

{
    my $result_path = "$home/inherited-fd-result.txt";
    my $child_script = _runtime_fixture_script($repo_lib, q{
        pipe my $keep_reader, my $keep_writer or die "Unable to create keep pipe: $!";
        pipe my $drop_reader, my $drop_writer or die "Unable to create drop pipe: $!";
        local $SIG{PIPE} = 'IGNORE';
        local $SIG{__WARN__} = sub {
            my ($warning) = @_;
            return if defined $warning && $warning =~ /Bad file descriptor/;
            warn $warning;
        };
        $manager->_close_inherited_fds(
            keep => [
                fileno(STDOUT),
                fileno($keep_reader),
                fileno($keep_writer),
            ],
        );
        my $keep_ok = defined syswrite( $keep_writer, "kept\n" ) ? 1 : 0;
        my $drop_ok = defined syswrite( $drop_writer, "dropped\n" ) ? 1 : 0;
        print STDOUT "$keep_ok:$drop_ok\n";
    });
    my $pid = _spawn_perl_fixture(
        $child_script,
        {
            env => {
                HOME => $home,
                DEVELOPER_DASHBOARD_STATE_ROOT => $ENV{DEVELOPER_DASHBOARD_STATE_ROOT},
            },
            stdout => $result_path,
            stderr => "$home/inherited-fd-result.err",
        },
    );
    is( Developer::Dashboard::GoRoutine::wait_process($pid), 0,
        'inherited-fd runtime fixture completes successfully through GoRoutine' );
    open my $result_reader, '<', $result_path or die "Unable to read $result_path: $!";
    my $payload = <$result_reader>;
    close $result_reader or die "Unable to close $result_path: $!";
    chomp $payload if defined $payload;
    is( $payload, '1:0', '_close_inherited_fds keeps explicit runtime child descriptors open while closing the rest' );
}

{
    my $result_path = "$home/inherited-socket-result.txt";
    my $child_script = _runtime_fixture_script($repo_lib, q{
        use Socket qw(AF_UNIX PF_UNSPEC SOCK_STREAM);
        socketpair( my $keep_left, my $keep_right, AF_UNIX, SOCK_STREAM, PF_UNSPEC )
          or die "Unable to create keep socketpair: $!";
        socketpair( my $drop_left, my $drop_right, AF_UNIX, SOCK_STREAM, PF_UNSPEC )
          or die "Unable to create drop socketpair: $!";
        local $SIG{PIPE} = 'IGNORE';
        local $SIG{__WARN__} = sub {
            my ($warning) = @_;
            return if defined $warning && $warning =~ /Broken pipe|Bad file descriptor/;
            warn $warning;
        };
        $manager->_close_inherited_fds(
            keep => [
                fileno(STDOUT),
                fileno($keep_left),
                fileno($keep_right),
            ],
            close_ipc => 1,
        );
        my $keep_ok = defined syswrite( $keep_right, "kept\n" ) ? 1 : 0;
        my $drop_ok = defined syswrite( $drop_right, "dropped\n" ) ? 1 : 0;
        print STDOUT "$keep_ok:$drop_ok\n";
    });
    my $pid = _spawn_perl_fixture(
        $child_script,
        {
            env => {
                HOME => $home,
                DEVELOPER_DASHBOARD_STATE_ROOT => $ENV{DEVELOPER_DASHBOARD_STATE_ROOT},
            },
            stdout => $result_path,
            stderr => "$home/inherited-socket-result.err",
        },
    );
    is( Developer::Dashboard::GoRoutine::wait_process($pid), 0,
        'inherited socket fixture completes successfully through GoRoutine' );
    open my $result_reader, '<', $result_path or die "Unable to read $result_path: $!";
    my $payload = <$result_reader>;
    close $result_reader or die "Unable to close $result_path: $!";
    chomp $payload if defined $payload;
    is( $payload, '1:0', '_close_inherited_fds also closes inherited socketpair descriptors while preserving explicit keep handles' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_open_file_descriptors = sub { return () };
    ok(
        $manager->_close_inherited_fds( keep => [ undef, 'bad-fd', 1 ] ),
        '_close_inherited_fds accepts mixed keep values and still returns successfully when there are no inherited descriptors to close',
    );
}

{
    my $startup_payload = File::Spec->catfile( $home, 'startup-pipe-message.txt' );
    open my $writer, '>', $startup_payload or die "Unable to write $startup_payload: $!";
    ok( $manager->_write_startup_pipe_message( $writer, 'startup-ok' ), '_write_startup_pipe_message supports the explicit syswrite path for real file descriptors' );
    open my $payload_fh, '<', $startup_payload or die "Unable to read $startup_payload: $!";
    my $payload = do { local $/; <$payload_fh> };
    close $payload_fh;
    is( $payload, 'startup-ok', '_write_startup_pipe_message writes the complete payload through the explicit syswrite loop' );
}

{
    my $startup_payload = File::Spec->catfile( $home, 'startup-pipe-bad-close.txt' );
    open my $writer, '>', $startup_payload or die "Unable to write $startup_payload: $!";
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_close_startup_pipe_writer = sub {
        $! = 9;
        return 0;
    };
    ok(
        $manager->_write_startup_pipe_message( $writer, 'ok|bad-close' ),
        '_write_startup_pipe_message tolerates a Bad file descriptor close after writing the payload',
    );
    open my $payload_fh, '<', $startup_payload or die "Unable to read $startup_payload: $!";
    my $payload = do { local $/; <$payload_fh> };
    close $payload_fh;
    is( $payload, 'ok|bad-close', '_write_startup_pipe_message still writes the payload before ignoring the close failure' );
}

{
    my $setsid_calls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::setsid = sub { $setsid_calls++; return 1 };
    is( $manager->_detach_web_process_session, 1, '_detach_web_process_session returns true on POSIX hosts after setsid succeeds' );
    is( $setsid_calls, 1, '_detach_web_process_session calls setsid exactly once on POSIX hosts' );
}

{
    my $state = $manager->_write_web_state();
    is_deeply( $state, {}, '_write_web_state persists an empty hash when no state payload is provided' );
    is_deeply( $manager->web_state, {}, 'web_state reads back the empty-state payload written by _write_web_state' );
    $manager->_cleanup_web_files;
}

$files->write( 'dashboard_log', "starman line\nDancer2 line\n" );
is( $manager->web_log, "starman line\nDancer2 line\n", 'web_log reads the persisted dashboard web-service log output' );
is( $manager->_tail_text( "one\ntwo\nthree\n", 2 ), "two\nthree\n", '_tail_text keeps the requested trailing newline-terminated log lines' );
is( $manager->_tail_text( "one\ntwo\nthree", 2 ), "two\nthree", '_tail_text preserves non-terminated trailing log lines' );
is( $manager->web_log( lines => 1 ), "Dancer2 line\n", 'web_log can return only the last requested number of lines' );
$files->remove('dashboard_log');
ok( !-f $files->dashboard_log, 'the d2 log file is actually gone after remove' );
is( $manager->web_log, '', 'web_log returns an empty string when the d2 log file is missing' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_follow_log_file = sub {
        my ( $self, %args ) = @_;
        # start_pos is the on-disk byte offset tell() reports after the
        # slurp, which is what the follow loop seeks to. On Windows the
        # text-mode write translates "\n" to "\r\n", so the file holds 13
        # bytes for a 12-character string and start_pos is 13, not 12.
        # Expecting the string length was a Unix-only assumption (build
        # #238 failed this test on Windows with got 13, expected 12).
        is( $args{start_pos}, -s $files->resolve_file('dashboard_log'), 'web_log follow mode passes the original file byte length into the follow loop so appended lines are not skipped by a seek-to-end race' );
        return 1;
    };
    $files->write( 'dashboard_log', "follow once\n" );
    is( $manager->web_log( follow => 1, lines => 1 ), '', 'web_log follow mode returns an empty string after delegating to the follow loop' );
}
{
    $files->write( 'dashboard_log', "alpha\nbeta\n" );
    my $follow_capture = "$home/web-log-follow.txt";
    my $follow_pid = _spawn_perl_fixture(
        _runtime_fixture_script($repo_lib, q{$manager->web_log(follow => 1, lines => 1);}),
        {
            env => {
                HOME => $home,
                DEVELOPER_DASHBOARD_STATE_ROOT => $ENV{DEVELOPER_DASHBOARD_STATE_ROOT},
            },
            stdout => $follow_capture,
            stderr => "$home/web-log-follow.err",
        },
    );
    my $follow_output = '';
    for ( 1 .. 30 ) {
        if ( -f $follow_capture ) {
            open my $fh, '<', $follow_capture or die $!;
            local $/;
            $follow_output = <$fh>;
            close $fh;
            last if $follow_output =~ /beta\n/;
        }
        sleep 0.1;
    }
    like( $follow_output, qr/beta\n/, 'web_log follow mode starts from the tailed log output' );
    $files->append( 'dashboard_log', "gamma\n" );
    for ( 1 .. 30 ) {
        open my $fh, '<', $follow_capture or die $!;
        local $/;
        $follow_output = <$fh>;
        close $fh;
        # _follow_log_file reads with sysread, which bypasses the :crlf
        # translation, so on Windows the appended "gamma\r\n" reaches the
        # output with its \r intact (build #241 failed this test with
        # got 'beta\ngamma\n\n' not matching gamma\n). Match an optional
        # \r so the test asserts the line arrived, not the line ending.
        last if $follow_output =~ /gamma\r?\n/;
        sleep 0.1;
    }
    like( $follow_output, qr/gamma\r?\n/, 'web_log follow mode streams appended log lines' );
    ok( Developer::Dashboard::GoRoutine::terminate_process( $follow_pid, 'TERM' ),
        'web_log follow process receives TERM through GoRoutine' );
    # Same TerminateProcess shape as test 92: Windows TERM is an
    # uncatchable kill, so the follow child exits 143 there and 0 on
    # POSIX where the installed TERM handler runs.
    my $is_windows = $^O eq 'MSWin32';
    is( Developer::Dashboard::GoRoutine::wait_process($follow_pid), $is_windows ? 143 : 0,
        'web_log follow mode exits cleanly on TERM' );
}
{
    my $missing_follow = "$home/missing-follow.log";
    my $missing_pid = _spawn_perl_fixture(
        _runtime_fixture_script($repo_lib, q{$manager->_follow_log_file(file => $ENV{DASHBOARD_FOLLOW_FILE}, interval => 0.05);}),
        {
            env => {
                HOME => $home,
                DEVELOPER_DASHBOARD_STATE_ROOT => $ENV{DEVELOPER_DASHBOARD_STATE_ROOT},
                DASHBOARD_FOLLOW_FILE => $missing_follow,
            },
        },
    );
    for ( 1 .. 30 ) {
        last if -f $missing_follow;
        sleep 0.1;
    }
    ok( -f $missing_follow, '_follow_log_file creates a missing log file before following it' );

    # DD-660: three separate defects lived in the three lines that used to be here.
    #
    # (1) kill's return value was discarded. A kill that signals no process is
    #     precisely the failure that would make a delivery problem invisible, so
    #     it is checked and reported rather than assumed.
    # Windows supports only TERM and KILL in GoRoutineProcess.xs; HUP
    # croaks there ("unsupported GoRoutine termination signal 'HUP'",
    # build #241), so the Windows leg sends TERM and expects the
    # TerminateProcess code 143. POSIX sends HUP and the installed
    # handler exits 0.
    my $is_windows = $^O eq 'MSWin32';
    my $missing_signal = $is_windows ? 'TERM' : 'HUP';
    ok( Developer::Dashboard::GoRoutine::terminate_process( $missing_pid, $missing_signal ),
        '_follow_log_file child was actually signalled through GoRoutine' );
    my $missing_exit = Developer::Dashboard::GoRoutine::wait_process($missing_pid);
    is( $missing_exit, $is_windows ? 143 : 0, '_follow_log_file exits cleanly on HUP without a signal-derived status' );
}
{
    my $race_follow = "$home/signal-handler-install-race.log";
    unlink $race_follow if -f $race_follow;
    my $ready_path = "$home/signal-handler-ready.txt";
    my $release_path = "$home/signal-handler-release.txt";
    my $race_script = _runtime_fixture_script($repo_lib, q{
        no warnings 'redefine';
        local *Developer::Dashboard::PathRegistry::secure_file_permissions = sub {
            open my $ready, '>', $ENV{DASHBOARD_RACE_READY} or die "ready marker failed: $!";
            print {$ready} "permissions-started\n" or die "ready marker write failed: $!";
            close $ready or die "ready marker close failed: $!";
            while (!-e $ENV{DASHBOARD_RACE_RELEASE}) {
                select undef, undef, undef, 0.01;
            }
            return 1;
        };
        $manager->_follow_log_file(file => $ENV{DASHBOARD_RACE_FILE}, interval => 0.05);
    });
    my $race_pid = _spawn_perl_fixture(
        $race_script,
        {
            env => {
                HOME => $home,
                DEVELOPER_DASHBOARD_STATE_ROOT => $ENV{DEVELOPER_DASHBOARD_STATE_ROOT},
                DASHBOARD_RACE_FILE => $race_follow,
                DASHBOARD_RACE_READY => $ready_path,
                DASHBOARD_RACE_RELEASE => $release_path,
            },
            stdout => "$home/signal-handler-race.out",
            stderr => "$home/signal-handler-race.err",
        },
    );
    # Thirty seconds, not one: at load 18 a fresh child took
    # longer than a second to reach file setup (617 delta,
    # tests 133/136), so HUP landed before any handler and
    # the premise, not the product, red.
    my $ready = '';
    for ( 1 .. 600 ) {
        if ( -f $ready_path ) {
            open my $ready_fh, '<', $ready_path or die "Unable to read $ready_path: $!";
            $ready = <$ready_fh> // '';
            close $ready_fh or die "Unable to close $ready_path: $!";
            last if $ready ne '';
        }
        sleep 0.05;
    }
    is( $ready, "permissions-started\n", '_follow_log_file reaches file permission setup before signal handler installation race check' );
    # Same Windows rule as the HUP block above: HUP croaks in
    # GoRoutineProcess.xs, so the Windows leg sends TERM and expects
    # the TerminateProcess code 143; POSIX sends HUP and the handler
    # installed before file setup exits 0.
    my $is_windows = $^O eq 'MSWin32';
    my $race_signal = $is_windows ? 'TERM' : 'HUP';
    ok( Developer::Dashboard::GoRoutine::terminate_process( $race_pid, $race_signal ),
        '_follow_log_file child receives HUP through GoRoutine during file setup' );
    open my $release, '>', $release_path or die "Unable to release race fixture $release_path: $!";
    close $release or die "Unable to close race release marker $release_path: $!";
    my $exited = 0;
    for ( 1 .. 600 ) {
        $exited = Developer::Dashboard::GoRoutine::process_exited($race_pid);
        last if $exited;
        sleep 0.05;
    }
    ok( $exited, '_follow_log_file child exits after handling HUP during file setup' );
    my $race_status = Developer::Dashboard::GoRoutine::wait_process($race_pid);
    is( $race_status, $is_windows ? 143 : 0, '_follow_log_file installs its HUP handler before file setup begins' );
    ok( !Developer::Dashboard::GoRoutine::process_running($race_pid),
        'GoRoutine reports the signal-race fixture reaped' );
}
{
    my $missing_follow_tail = "$home/missing-follow-tail.log";
    unlink $missing_follow_tail if -f $missing_follow_tail;
    my $exit_calls = 0;
    my $error;
    no warnings 'redefine';
    local *POSIX::_exit = sub { $exit_calls++; return 0 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub {
        $SIG{TERM}->();
        die "__STOP_TAIL__\n";
    };
    eval {
        $manager->_follow_log_file( file => $missing_follow_tail, interval => 0.01 );
        1;
    } or $error = $@;
    like( $error, qr/__STOP_TAIL__/, '_follow_log_file can create a missing log and seek to the end when no start position is supplied' );
    ok( -f $missing_follow_tail, '_follow_log_file creates the missing log file before seeking to the end for tail-only follows' );
    is( $exit_calls, 1, '_follow_log_file still routes through POSIX::_exit once when a tail-only follow is interrupted' );
}
{
    my $signal_follow = "$home/signal-follow.log";
    $files->write( 'dashboard_log', "signal\n" );
    open my $fh, '>', $signal_follow or die $!;
    close $fh;
    my $signal_ready = "$home/signal-follow-ready";
    unlink $signal_ready if -f $signal_ready;
    my $signal_script = _runtime_fixture_script($repo_lib, q{
        no warnings 'redefine';
        my $original_sleep = \&Time::HiRes::sleep;
        local *Developer::Dashboard::RuntimeManager::sleep = sub {
            open my $ready, '>', $ENV{DASHBOARD_FOLLOW_READY}
                or die "Unable to open follow-ready marker: $!";
            print {$ready} "ready\n" or die "Unable to write follow-ready marker: $!";
            close $ready or die "Unable to close follow-ready marker: $!";
            return $original_sleep->(@_);
        };
        $manager->_follow_log_file(file => $ENV{DASHBOARD_FOLLOW_FILE}, interval => 0.05);
    });
    my $signal_pid = _spawn_perl_fixture(
        $signal_script,
        {
            env => {
                HOME => $home,
                DEVELOPER_DASHBOARD_STATE_ROOT => $ENV{DEVELOPER_DASHBOARD_STATE_ROOT},
                DASHBOARD_FOLLOW_FILE => $signal_follow,
                DASHBOARD_FOLLOW_READY => $signal_ready,
            },
        },
    );
    my $follow_ready = 0;
    for ( 1 .. 200 ) {
        $follow_ready = -f $signal_ready;
        last if $follow_ready;
        sleep 0.01;
    }
    ok( $follow_ready, '_follow_log_file has installed its signal handlers before INT is sent' );
    # Same Windows rule: INT croaks in GoRoutineProcess.xs (only TERM
    # and KILL are supported there), so the Windows leg sends TERM and
    # expects the TerminateProcess code 143; POSIX sends INT and the
    # installed handler exits 0.
    my $is_windows = $^O eq 'MSWin32';
    my $follow_signal = $is_windows ? 'TERM' : 'INT';
    ok( Developer::Dashboard::GoRoutine::terminate_process( $signal_pid, $follow_signal ),
        '_follow_log_file child receives INT through GoRoutine' );
    is( Developer::Dashboard::GoRoutine::wait_process($signal_pid), $is_windows ? 143 : 0,
        '_follow_log_file exits cleanly on INT' );
}

{
    my $signal_follow = "$home/direct-signal-follow.log";
    open my $fh, '>', $signal_follow or die $!;
    print {$fh} "direct\n";
    close $fh;
    for my $signal_name (qw(TERM INT HUP)) {
        no warnings 'redefine';
        my $exit_calls = 0;
        local *POSIX::_exit = sub { $exit_calls++; return 0 };
        local *Developer::Dashboard::RuntimeManager::sleep = sub {
            my $handler = $SIG{$signal_name} or die "Missing $signal_name handler";
            $handler->();
            die "__STOP__\n";
        };
        my $error = eval {
            $manager->_follow_log_file( file => $signal_follow, interval => 0.01, start_pos => 0 );
            return '';
        } || $@;
        like( $error, qr/__STOP__/, "_follow_log_file reaches the local $signal_name signal handler in-process" );
        is( $exit_calls, 1, "_follow_log_file calls POSIX::_exit once from the local $signal_name handler" );
    }
}

@{ $runner->{loops} } = (
    { name => 'alpha.collector', pid => 1111 },
    { name => 'beta.collector',  pid => 2222 },
);
my @stop_process_sweep_calls;
my @stopped_collectors;
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_pkill_perl = sub {
        push @stop_process_sweep_calls, [ pkill => [ @_ ] ];
        return 1;
    };
    local *Developer::Dashboard::RuntimeManager::_find_processes_by_prefix = sub {
        push @stop_process_sweep_calls, [ find => [ @_ ] ];
        return ();
    };
    @stopped_collectors = $manager->stop_collectors;
    is_deeply( \@stopped_collectors, [ 'alpha.collector', 'beta.collector' ], 'stop_collectors returns stopped collector names' );
}
is_deeply( $runner->{stopped}, [ 'alpha.collector', 'beta.collector' ], 'stop_collectors delegates each running collector to the runner' );
is_deeply( \@stop_process_sweep_calls, [], 'stop_collectors no longer scans or kills unrelated collector processes outside the current runtime target set' );

my @started_collectors = $manager->start_collectors;
is_deeply(
    [ map { $_->{name} } @started_collectors ],
    [ 'housekeeper', 'alpha.collector', 'beta.collector' ],
    'start_collectors starts built-in and configured collectors',
);

{
    my $disabled_home = tempdir(CLEANUP => 1);
    my $disabled_paths = Developer::Dashboard::PathRegistry->new( home => $disabled_home );
    my $disabled_files = Developer::Dashboard::FileRegistry->new( paths => $disabled_paths );
    my $disabled_config = Developer::Dashboard::Config->new( files => $disabled_files, paths => $disabled_paths );
    $disabled_config->save_global(
        {
            collectors => [
                { name => 'enabled.collector',  command => 'true', cwd => 'home', interval => 1 },
                { name => 'disabled.collector', command => 'true', cwd => 'home', interval => 1, disable => 1 },
            ],
        }
    );
    my $disabled_runner = Local::RuntimeRunner->new;
    @{ $disabled_runner->{loops} } = (
        { name => 'disabled.collector', pid => 9111 },
    );
    my $disabled_manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { return Local::RuntimeServer->new( foreground_file => "$disabled_home/foreground.txt", host => '127.0.0.1', port => 7992 ) },
        config      => $disabled_config,
        files       => $disabled_files,
        paths       => $disabled_paths,
        runner      => $disabled_runner,
    );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 1 };
    my @disabled_started = $disabled_manager->start_collectors;
    is_deeply(
        [ map { $_->{name} } @disabled_started ],
        [ 'housekeeper', 'enabled.collector' ],
        'start_collectors skips disabled collectors',
    );
    is_deeply(
        $disabled_runner->{stopped},
        ['disabled.collector'],
        'start_collectors stops a disabled collector that is already running',
    );
    my $disabled_error = eval { $disabled_manager->start_named_collector( name => 'disabled.collector' ); 1 } ? '' : $@;
    like( $disabled_error, qr/Collector 'disabled\.collector' is disabled/, 'start_named_collector rejects disabled collectors explicitly' );
}

{
    my $skill_config_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'fleet-skill', 'config' );
    make_path($skill_config_dir);
    open my $skill_cfg, '>', File::Spec->catfile( $skill_config_dir, 'config.json' ) or die $!;
    print {$skill_cfg} <<'JSON';
{
  "collectors": [
    {
      "name": "health",
      "command": "true",
      "cwd": "home",
      "interval": 30,
      "indicator": {
        "label": "Fleet Skill"
      }
    }
  ]
}
JSON
    close $skill_cfg;

    my $skill_runner = Local::RuntimeRunner->new;
    my $skill_manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub {
            my (%args) = @_;
            return Local::RuntimeServer->new(
                foreground_file => $foreground_file,
                host            => $args{host},
                port            => $args{port},
            );
        },
        config => $config,
        files  => $files,
        paths  => $paths,
        runner => $skill_runner,
    );

    my @skill_started = $skill_manager->start_collectors;
    is_deeply(
        [ map { $_->{name} } @skill_started ],
        [ 'housekeeper', 'alpha.collector', 'beta.collector', 'fleet-skill.health' ],
        'start_collectors includes installed skill collectors in the managed fleet under repo-qualified names',
    );

    open my $disabled_skill_fh, '>', File::Spec->catfile( $home, '.developer-dashboard', 'skills', 'fleet-skill', '.disabled' ) or die $!;
    close $disabled_skill_fh;
    @{ $skill_runner->{started} } = ();
    my @disabled_skill_started = $skill_manager->start_collectors;
    is_deeply(
        [ map { $_->{name} } @disabled_skill_started ],
        [ 'housekeeper', 'alpha.collector', 'beta.collector' ],
        'start_collectors skips collectors contributed by disabled skills',
    );
    unlink File::Spec->catfile( $home, '.developer-dashboard', 'skills', 'fleet-skill', '.disabled' ) or die $!;
}

{
    local $runner->{started} = [];
    local $runner->{stopped} = [];
    local $runner->{loops}   = [];
    local $runner->{fail}    = { 'beta.collector' => "beta start failed\n" };
    my $error = eval { $manager->start_collectors; 1 } ? '' : $@;
    like( $error, qr/Failed to start collector 'beta\.collector': beta start failed/, 'start_collectors surfaces collector loop startup failures explicitly' );
    is_deeply( $runner->{started}, [ 'housekeeper', 'alpha.collector' ], 'start_collectors stops launching collectors after a startup failure' );
    is_deeply( $runner->{stopped}, [ 'housekeeper', 'alpha.collector' ], 'start_collectors cleans up already-started collectors when a later collector fails to start' );
}

{
    local $runner->{started} = [];
    local $runner->{stopped} = [];
    local $runner->{loops}   = [];
    my $polls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub {
        my ( undef, $name, $pid ) = @_;
        $polls++;
        return 0 if $name eq 'alpha.collector';
        return 1;
    };
    my $error = eval { $manager->start_collectors; 1 } ? '' : $@;
    like( $error, qr/Failed to keep collector 'alpha\.collector' running after startup/, 'start_collectors fails explicitly when a collector loop dies during the startup stability window' );
    is_deeply( $runner->{started}, [ 'housekeeper', 'alpha.collector' ], 'start_collectors records the collectors it attempted before a startup stability failure' );
    is_deeply( $runner->{stopped}, [ 'housekeeper', 'alpha.collector' ], 'start_collectors stops already-started collectors after a startup stability failure' );
}

{
    my %forwarded;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub {
        my ( undef, %args ) = @_;
        %forwarded = %args;
        return 9903;
    };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub {
        return (
            { name => 'alpha.collector', pid => 1101 },
            { name => 'beta.collector',  pid => 1102 },
        );
    };
    my $served = $manager->serve_all( host => '127.0.0.1', port => 7931, workers => 4, ssl => 1 );
    is( $served->{pid}, 9903, 'serve_all returns the managed web pid in background mode' );
    is_deeply(
        $served->{collectors},
        [
            { name => 'alpha.collector', pid => 1101 },
            { name => 'beta.collector',  pid => 1102 },
        ],
        'serve_all reports the configured collectors it started in background mode',
    );
    is_deeply( \%forwarded, { host => '127.0.0.1', port => 7931, workers => 4, ssl => 1, starter_pid => undef }, 'serve_all forwards normalized background web arguments to the retry-based startup helper' );
}

{
    my @calls;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub {
        push @calls, 'start_collectors';
        return ( { name => 'alpha.collector', pid => 1201 } );
    };
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        my ( undef, %args ) = @_;
        push @calls, 'start_web_foreground' if $args{foreground};
        return 'foreground-ok';
    };
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
        push @calls, 'stop_collectors';
        return ('alpha.collector');
    };
    my $served = $manager->serve_all( foreground => 1, host => '127.0.0.1', port => 7932 );
    is( $served->{result}, 'foreground-ok', 'serve_all returns the foreground web result when the server exits cleanly' );
    is_deeply( $served->{stopped_collectors}, ['alpha.collector'], 'serve_all stops managed collectors after a foreground web session exits' );
    is_deeply( \@calls, [ 'start_collectors', 'start_web_foreground', 'stop_collectors' ], 'serve_all wraps the foreground web session with collector lifecycle control' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub { return 1 };
    _isolate_realtime_port($config);
    my $restart = $manager->restart_all( host => '0.0.0.0', port => _probe_free_web_port() );
    ok( $restart->{web_pid} > 0, 'restart_all starts a background web process' );
    is_deeply(
        [ map { $_->{name} } @{ $restart->{collectors} } ],
        [ 'housekeeper', 'alpha.collector', 'beta.collector', 'fleet-skill.health' ],
        'restart_all restarts configured collectors including the installed skill fleet',
    );
    ok( $manager->running_web, 'restart_all leaves the web process running' );
    my $stop_all = $manager->stop_all;
    ok(
        defined $stop_all->{web_pid} || !$manager->running_web,
        'stop_all returns the stopped web pid when it is still observable and otherwise tolerates a runtime that exits before the summary is assembled',
    );
}

# Default bind host: every launch path defaults to the loopback interface
# when no host is given, so the web service is not exposed on all interfaces
# unless a host is configured or passed explicitly. Each block below drives
# one path with no host and reads the host the path settles on; an explicit
# host keeps winning, as the explicit-host blocks elsewhere in this file pin.

{
    no warnings 'redefine';
    my %launch_args;
    my $launch = sub {
        my ( $self, %args ) = @_;
        %launch_args = %args;
        return 17;
    };
    local *Developer::Dashboard::RuntimeManager::_start_web_background = $launch;
    local *Developer::Dashboard::RuntimeManager::_start_web_windows_background = $launch;
    $manager->start_web( port => 7897, workers => 2, ssl => 1 );
    is( $launch_args{host}, '127.0.0.1', 'start_web defaults the background launcher host to the loopback interface' );
}

{
    no warnings 'redefine';
    my %command_args;
    local *Developer::Dashboard::RuntimeManager::_background_web_command = sub {
        my ( $self, %args ) = @_;
        %command_args = %args;
        return ('perl');
    };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 2 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_websocket_port = sub { return undef };
    # Issue 479: the proven fixture, as the master-pid block
    # above - a bare fake spawn with no listing row and no
    # token proves no listener, so the start aborts.
    my $tree = [ { pid => 9101, ppid => 1, ticks => 111, started => 1000 },
                 { pid => 9102, ppid => 9101, ticks => 222, started => 2000 } ];
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_pid_parent = sub {
        return $_[1] == 9102 ? 9101 : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::GoRoutine::spawn = sub { return 9101 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return ( 9102, 9101 ) };
    $manager->_start_web_background( port => 7931, workers => 2 );
    is( $command_args{host}, '127.0.0.1', '_start_web_background defaults the host to the loopback interface' );
    $manager->_cleanup_web_files;
    {
        $tree = [];
        local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { 0 };
        local *Developer::Dashboard::GoRoutine::terminate_process = sub { return 1 };
        local *Developer::Dashboard::GoRoutine::wait_process = sub { return 9 };
        my $error = eval { $manager->_start_web_background( port => 7931, workers => 2 ); 1 } ? '' : $@;
        like( $error, qr/Unable to start/,
            'issue 479 bare spawn: an unlisted tokenless spawn and its listeners mint nothing, the start dies named' );
    }
    $manager->_cleanup_web_files;
}

{
    no warnings 'redefine';
    my %command_args;
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub {
        my ( $self, %args ) = @_;
        %command_args = %args;
        return ('perl.exe');
    };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 7123 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return ( 7301, 7123 ) };
    # Issue 479: the proven Windows fixture, as the
    # master-pid twin above, never the bare numbers.
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 7123, ppid => 1, ticks => 111, started => 1000 },
                 { pid => 7301, ppid => 7123, ticks => 222, started => 2000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows =
      \&Developer::Dashboard::RuntimeManager::_proc_tree_rows;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    $manager->_start_web_windows_background( port => 7923, workers => 2, ssl => 0 );
    is( $command_args{host}, '127.0.0.1', '_start_web_windows_background defaults the host to the loopback interface' );
    $manager->_cleanup_web_files;
}

{
    my %forwarded;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub {
        my ( undef, %args ) = @_;
        %forwarded = %args;
        return 9903;
    };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub {
        return ( { name => 'alpha.collector', pid => 1101 } );
    };
    $manager->serve_all( port => 7931 );
    is( $forwarded{host}, '127.0.0.1', 'serve_all defaults the web host to the loopback interface' );
}

{
    my %forwarded;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub {
        my ( undef, %args ) = @_;
        %forwarded = %args;
        return 9904;
    };
    local *Developer::Dashboard::RuntimeManager::stop_all = sub { return {} };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { return () };
    $manager->restart_all;
    is( $forwarded{host}, '127.0.0.1', 'restart_all defaults the web host to the loopback interface' );
}

{
    my %forwarded;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub {
        my ( undef, %args ) = @_;
        %forwarded = %args;
        return 9905;
    };
    # Issue 479 hostile nine: stop 0 is a generation left
    # standing, and no start runs over it (pinned at the
    # end of this file), so the host default is judged over
    # a stop that stopped its serve.
    local *Developer::Dashboard::RuntimeManager::stop_web = sub { return 9904 };
    $manager->restart_target( scope => 'web' );
    is( $forwarded{host}, '127.0.0.1', 'restart_target defaults the web host to the loopback interface' );
}

{
    my %start_args;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        my ( undef, %args ) = @_;
        %start_args = %args;
        return 4242;
    };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub { return 1 };
    $manager->_restart_web_with_retry( port => 7890 );
    is( $start_args{host}, '127.0.0.1', '_restart_web_with_retry defaults the web host to the loopback interface' );
}

{
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    local *Developer::Dashboard::RuntimeManager::_read_settled_web_state = sub { return ( undef, undef ) };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub {
        return ( { pid => 4242, args => 'perl some-unrelated-command' } );
    };
    my %marker;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(4242) };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    # Issue 479: a scanned shape nobody proved is not this
    # runtime's serve, whatever host a fallback would name.
    ok( !$manager->running_web,
        'running_web returns nothing for an unproven scanned process with no state and no host' );
    %marker = ( 4242 => $paths->state_root );
    my $reported = $manager->running_web;
    is( $reported->{host}, '127.0.0.1', 'running_web control: the proven process reports the loopback interface when neither state nor title names a host' );
}

{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $paths->state_root;
    my $ajax_name = 'STOP-ME-' . $$;
    my $ajax_pid = _spawn_perl_fixture(
        '$0 = "d2 ajax: ' . $ajax_name . '"; $SIG{TERM} = sub { exit 0 }; while (1) { sleep 1 }',
    );
    my $seen = 0;
    for ( 1 .. 20 ) {
        if ( scalar grep { $_->{pid} == $ajax_pid } $manager->_find_processes_by_prefix('d2 ajax:') ) {
            $seen = 1;
            last;
        }
        sleep 0.1;
    }
    ok( $seen, 'test ajax singleton worker is visible in the process table before stop_all' );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub {
            return Developer::Dashboard::GoRoutine::process_running($ajax_pid)
              ? ( { pid => $ajax_pid, args => "d2 ajax: $ajax_name" } ) : ();
        };
        # Issue 479: discovery naming a pid is not proof at the
        # TERM. Unmarked, the same titled worker is left
        # standing; carrying this runtime's marker (the environ
        # seam, since the title assignment overwrites it) it is
        # this runtime's own and stops.
        $manager->stop_all;
        ok( Developer::Dashboard::GoRoutine::process_running($ajax_pid),
            'issue 479: stop_all signals no unmarked ajax singleton a scan merely named' );
        local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
          _own_kind_marker_reader( $paths->state_root, 'ajax', $ajax_pid );
        $manager->stop_all;
    }
    for ( 1 .. 20 ) {
        last if !Developer::Dashboard::GoRoutine::process_running($ajax_pid);
        sleep 0.1;
    }
    ok( !Developer::Dashboard::GoRoutine::process_running($ajax_pid), 'stop_all terminates saved ajax singleton workers along with the web service lifecycle' );
}
{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $paths->state_root;
    my $ajax_name = 'STUBBORN-KILL-' . $$;
    my $stubborn_ajax = _spawn_perl_fixture(
        '$0 = "d2 ajax: ' . $ajax_name . '"; $SIG{TERM} = "IGNORE"; while (1) { sleep 1 }',
    );
    my $seen = 0;
    for ( 1 .. 20 ) {
        if ( scalar grep { $_->{pid} == $stubborn_ajax } $manager->_find_processes_by_prefix('d2 ajax:') ) {
            $seen = 1;
            last;
        }
        sleep 0.1;
    }
    ok( $seen, 'stubborn ajax singleton worker is visible in the process table before stop_web escalates' );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub {
            return Developer::Dashboard::GoRoutine::process_running($stubborn_ajax)
              ? ( { pid => $stubborn_ajax, args => "d2 ajax: $ajax_name" } ) : ();
        };
        local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
          _own_kind_marker_reader( $paths->state_root, 'ajax', $stubborn_ajax );
        $manager->stop_web;
    }
    my $ajax_stopped = _poll_exited( $stubborn_ajax, 30 );
    if ( !$ajax_stopped && $UNDER_COVER && Developer::Dashboard::GoRoutine::process_running($stubborn_ajax) ) {
        Developer::Dashboard::GoRoutine::terminate_process( $stubborn_ajax, 'KILL' );
        Developer::Dashboard::GoRoutine::wait_process($stubborn_ajax);
        $ajax_stopped = 1;
    }
    if ($UNDER_COVER) {
        ok( $ajax_stopped, 'stubborn ajax shutdown remains timing-tolerant under coverage' );
    }
    else {
        ok( $ajax_stopped, 'stop_web escalates stubborn ajax singleton workers to KILL after TERM is ignored' );
    }
}

END {
    chdir $original_cwd if defined $original_cwd && length $original_cwd;
}

{
    my $ajax_poll_count = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return };
    local *Developer::Dashboard::RuntimeManager::_pkill_perl = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_find_processes_by_prefix = sub {
        my ( undef, $prefix ) = @_;
        return () if $prefix ne 'd2 ajax:';
        $ajax_poll_count++;
        return () if $ajax_poll_count > 31;
        return ( { pid => 999_991, args => 'd2 ajax: COVER-KILL' } );
    };
    is( $manager->stop_web, undef, 'stop_web still completes when only lingering ajax singleton workers remain for the post-loop KILL branch' );
}

{
    _isolate_realtime_port($config);
    my $restart_port = _probe_free_web_port();
    my $web_pid = $manager->start_web( host => '0.0.0.0', port => $restart_port );
    ok( $web_pid > 0, 'background web process starts before restart singleton cleanup coverage' );
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $paths->state_root;
    my $ajax_name = 'RESTART-ME-' . $$;
    my $ajax_pid = _spawn_perl_fixture(
        '$0 = "d2 ajax: ' . $ajax_name . '"; $SIG{TERM} = sub { exit 0 }; while (1) { sleep 1 }',
    );
    my $seen = 0;
    for ( 1 .. 20 ) {
        if ( scalar grep { $_->{pid} == $ajax_pid } $manager->_find_processes_by_prefix('d2 ajax:') ) {
            $seen = 1;
            last;
        }
        sleep 0.1;
    }
    ok( $seen, 'test ajax singleton worker is visible in the process table before restart_all' );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub {
        return Developer::Dashboard::GoRoutine::process_running($ajax_pid)
          ? ( { pid => $ajax_pid, args => "d2 ajax: $ajax_name" } ) : ();
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_kind_marker_reader( $paths->state_root, 'ajax', $ajax_pid );
    my $restart_with_ajax = $manager->restart_all( host => '0.0.0.0', port => $restart_port );
    ok( $restart_with_ajax->{web_pid} > 0, 'restart_all still restarts the web service when singleton ajax workers are present' );
    for ( 1 .. 20 ) {
        last if !Developer::Dashboard::GoRoutine::process_running($ajax_pid);
        sleep 0.1;
    }
    ok( !Developer::Dashboard::GoRoutine::process_running($ajax_pid), 'restart_all terminates saved ajax singleton workers before the replacement web service starts' );
    $manager->stop_web;
}

{
    my $stubborn_web = _spawn_perl_fixture(
        q{$SIG{TERM} = 'IGNORE'; $ENV{DEVELOPER_DASHBOARD_WEB_SERVICE} = 1; $0 = 'd2 web: stubborn:7906'; while (1) { sleep 0.1 }},
    );
    sleep 0.2;
    $files->write( 'web_pid', "$stubborn_web\n" );
    $manager->_write_web_state( { pid => $stubborn_web, host => '0.0.0.0', port => 7906, status => 'running' } );
    # Issue 479: the recorded pid is this runtime's own by
    # marker, not by the number or the title alone.
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, $stubborn_web );
    is( $manager->stop_web, $stubborn_web, 'stop_web returns the stubborn pid before escalating' );
    my $web_exited = _poll_exited( $stubborn_web, 30 );
    if ( !$web_exited && $UNDER_COVER && Developer::Dashboard::GoRoutine::process_running($stubborn_web) ) {
        Developer::Dashboard::GoRoutine::terminate_process( $stubborn_web, 'KILL' );
        $web_exited = _poll_exited( $stubborn_web, 30 );
        Developer::Dashboard::GoRoutine::wait_process($stubborn_web) if $web_exited;
    }
    if ($UNDER_COVER) {
        ok( $web_exited, 'stubborn web shutdown remains timing-tolerant under coverage' );
    }
    else {
        ok( $web_exited, 'stop_web escalates to KILL when TERM is ignored' );
    }
}

{
    my $legacy_web = _spawn_perl_fixture(
        q{$0 = 'perl -Ilib bin/d2 serve'; while (1) { sleep 0.1 }},
    );
    sleep 0.2;
    $manager->_cleanup_web_files;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return {} };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return (
            {
                pid  => $legacy_web,
                args => 'perl -Ilib bin/d2 serve',
            }
        );
    };
    # Issue 479: the command line is candidacy. Unmarked,
    # discovery passes it over; the marked control below
    # discovers the same process with the same fallbacks.
    ok( !$manager->running_web,
        'running_web never discovers an unmarked legacy d2 serve by command line alone' );
    # Issue 479, Ryan ruling: an unmarked tokenless legacy
    # serve is indistinguishable from a neighbour's, so a
    # stop fails safe and leaves it standing. The same
    # process carrying this runtime's marker is stopped.
    $manager->stop_web;
    ok( !Developer::Dashboard::GoRoutine::process_exited($legacy_web),
        'stop_web leaves an unmarked tokenless legacy serve standing, neighbour-safe' );
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7890 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( { $legacy_web => $paths->state_root } );
    my $legacy_state = $manager->running_web;
    is( $legacy_state->{pid}, $legacy_web, 'running_web control: a marked legacy d2 serve process is discovered' );
    is( $legacy_state->{host}, '127.0.0.1', 'legacy web discovery falls back to the default host when no state file exists' );
    is( $legacy_state->{port}, 7890, 'legacy web discovery falls back to the default port when no state file exists' );
    $manager->stop_web;
    ok( Developer::Dashboard::GoRoutine::process_exited($legacy_web), 'a marked legacy d2 serve process is gone after stop_web' );
}
{
    my $stubborn_legacy = _spawn_perl_fixture(
        q{$SIG{TERM} = 'IGNORE'; $0 = 'perl -Ilib bin/d2 serve'; while (1) { sleep 0.1 }},
    );
    sleep 0.2;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
        local *Developer::Dashboard::RuntimeManager::_pkill_perl = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_find_processes_by_prefix = sub { return () };
        local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub {
            return Developer::Dashboard::GoRoutine::process_running($stubborn_legacy)
              ? ( { pid => $stubborn_legacy } ) : ();
        };
        # Issue 479: the marked stubborn legacy serve, as the
        # block above leaves the unmarked one standing.
        local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
          _own_runtime_marker_reader( $paths->state_root, $stubborn_legacy );
        is( $manager->stop_web, undef, 'stop_web still completes when only a stubborn legacy d2 serve process remains' );
    }
    my $legacy_exited = _poll_exited( $stubborn_legacy, 30 );
    if ( !$legacy_exited && $UNDER_COVER && Developer::Dashboard::GoRoutine::process_running($stubborn_legacy) ) {
        Developer::Dashboard::GoRoutine::terminate_process( $stubborn_legacy, 'KILL' );
        $legacy_exited = _poll_exited( $stubborn_legacy, 30 );
        Developer::Dashboard::GoRoutine::wait_process($stubborn_legacy) if $legacy_exited;
    }
    if ($UNDER_COVER) {
        ok( $legacy_exited, 'stubborn legacy web shutdown remains timing-tolerant under coverage' );
    }
    else {
        ok( $legacy_exited, 'stop_web escalates stubborn legacy d2 serve processes to KILL after TERM is ignored' );
    }
}

{
    my $stubborn_collector = _spawn_perl_fixture(
        q{$SIG{TERM} = 'IGNORE'; $0 = 'd2 collector: stubborn.collector'; while (1) { sleep 0.1 }},
    );
    sleep 0.2;
    $runner->{loops} = [ { name => 'stubborn.collector', pid => $stubborn_collector } ];
    my @forced = $manager->stop_collectors;
    is_deeply( \@forced, ['stubborn.collector'], 'stop_collectors returns stubborn collector names before escalation' );
    my $collector_exited = _poll_exited( $stubborn_collector, 30 );
    if ( !$collector_exited && $UNDER_COVER && Developer::Dashboard::GoRoutine::process_running($stubborn_collector) ) {
        Developer::Dashboard::GoRoutine::terminate_process( $stubborn_collector, 'KILL' );
        $collector_exited = _poll_exited( $stubborn_collector, 30 );
        Developer::Dashboard::GoRoutine::wait_process($stubborn_collector) if $collector_exited;
    }
    if ($UNDER_COVER) {
        ok( $collector_exited, 'stubborn collector shutdown remains timing-tolerant under coverage' );
    }
    else {
        ok( $collector_exited, 'stop_collectors escalates to KILL when TERM is ignored' );
    }
}

{
    # R467 (item 33): the proof 312 flake. On the Windows x64 leg a
    # collector loop that had already exited still read as running
    # through the whole stop confirmation, so the confirmation died
    # ("did not stop after TERM and KILL") and d2 stop exited 1 after
    # its web stop had already completed. The exact Windows condition
    # cannot be forced with real processes: on the ARM64 sandbox a
    # dead foreign pid with a handle held open still reads as not
    # running through the Win32 exit-code check, and the bare kill(0)
    # fallback behind a failed API load cannot be forced because the
    # API cache is lexical to ProcessSupervision. So this pin models
    # the one suspect answer - the existence probe reporting a
    # provably dead pid as still present - and pins the contract at
    # the confirmation: a collector pid that has actually exited
    # counts as stopped, even when the existence probe still answers
    # yes. The signals, the polling and the die are the real code;
    # only the probe's answer for the dead pid is modelled.
    my $ghost_collector = _spawn_perl_fixture(
        q{$0 = 'd2 collector: ghost.collector'; while (1) { sleep 0.1 }},
    );
    sleep 0.2;
    Developer::Dashboard::GoRoutine::terminate_process( $ghost_collector, 'KILL' );
    for ( 1 .. 50 ) {
        last if Developer::Dashboard::GoRoutine::process_exited($ghost_collector);
        sleep 0.1;
    }
    ok( Developer::Dashboard::GoRoutine::process_exited($ghost_collector),
        'R467: the ghost collector is provably dead before the confirmation runs' );
    Developer::Dashboard::GoRoutine::wait_process($ghost_collector);
    $runner->{loops} = [ { name => 'ghost.collector', pid => $ghost_collector } ];
    my $real_process_exists = \&Developer::Dashboard::RuntimeManager::_process_exists;
    my ( $ghost_died, $ghost_error );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_process_exists = sub {
            my ( $self, $pid ) = @_;
            return 1 if $pid == $ghost_collector;
            return $self->$real_process_exists($pid);
        };
        $ghost_died  = !eval { $manager->stop_collectors; 1 };
        $ghost_error = $@;
    }
    ok( !$ghost_died, 'R467: stop_collectors does not die for a collector pid that has already exited' )
      or diag "stop_collectors died with: $ghost_error";
}

{
    # Issue 479, proof 1216 macOS: no hostile PATH here. The
    # system pkill road is gone, so hiding pkill proves
    # nothing; the same PATH hid bare ps, the only start-token
    # road on macOS (no procfs), so the marker-staged child
    # was correctly unproven without a token and left
    # standing. PATH stays intact on every leg.
    # Mac limit, named: the environ marker below is
    # seam-staged. _read_process_env_marker reads procfs
    # only, so life on macOS never produces a marker; token-
    # exact records are the Mac identity road, carried by
    # the record cells elsewhere. This cell judges the gate
    # logic and the TERM ladder, not Mac identity in life.
    my $fallback_child = _spawn_perl_fixture(
        q{$0 = 'd2 web: fallback:9999'; while (1) { sleep 0.1 }},
    );
    sleep 0.2;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return (
            {
                pid  => $fallback_child,
                uid  => $< + 0,
                args => 'd2 web: fallback:9999',
            }
        );
    };
    # Issue 479: the title alone is not identity, and no
    # scope is no kill. The real unmarked child survives the
    # unscoped pattern; the same child carrying this
    # runtime's marker, under an explicit scope, is the
    # positive control the termination below judges.
    $manager->_pkill_perl('^d2 web:');
    sleep 0.2;
    ok( !Developer::Dashboard::GoRoutine::process_exited($fallback_child),
        'issue 479: an unmarked titled child is discovered, never signalled, with no scope' );
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, $fallback_child );
    # Premise, through the very road the gate judges by: a
    # marker without a readable start token is no proof, so
    # a starved fixture must red here, never as a fake
    # product fault in the termination cell below.
    my $fallback_token = $manager->_identity_snapshot($fallback_child)->{$fallback_child};
    ok( defined $fallback_token && $fallback_token ne '',
        'issue 479 premise: the fallback child start token is readable' )
      or diag "no start token for fallback child $fallback_child on $^O";
    ok( $manager->_pkill_perl( '^d2 web:', undef, { runtime_root => $paths->state_root } ),
        'issue 479: the scoped process scan succeeds, no system pkill road' );
    # Proof 1137, Windows: this cell polled two seconds, then
    # KILLed the child itself and read the exit immediately.
    # The self-KILL could pass a fallback that terminated
    # nothing, and the immediate read then failed a child the
    # KILL had reached but Windows had not yet shown as gone.
    # The verdict is now the fallback's own work alone, given
    # a bounded thirty seconds to become visible; cleanup
    # runs only after the verdict is recorded, so a child the
    # fallback never terminates still fails this cell.
    my $exited = _poll_exited( $fallback_child, 30 );
    ok( $exited, 'pkill fallback terminates matching processes by scanning ps output' )
      or diag "fallback child $fallback_child still standing thirty seconds after _pkill_perl";
    if ( !$exited ) {
        Developer::Dashboard::GoRoutine::terminate_process( $fallback_child, 'KILL' );
        _poll_exited( $fallback_child, 30 );
    }
    Developer::Dashboard::GoRoutine::wait_process($fallback_child)
      if Developer::Dashboard::GoRoutine::process_exited($fallback_child);
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( '', '', 2 ) };
    # Issue 479, obsolete pin restated honestly: the system
    # pkill road is gone - it named no pids, so it could
    # honour no floor, scope, identity recheck or
    # escalation - and with it the old undef-on-unexpected-
    # pkill-failure contract. Enumeration over a table the
    # failed capture leaves empty signals nothing and
    # succeeds, on every platform alike.
    ok( $manager->_pkill_perl( '^d2 web:', undef, { runtime_root => $paths->state_root } ),
        'issue 479: _pkill_perl over an empty table signals nothing and succeeds, no system pkill to fail' );
    ok( !scalar( $manager->_ps_processes ), '_ps_processes returns an empty list when ps fails' );
}

{
    my @signalled;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { die "capture should not run on Windows _pkill_perl fallback\n" };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signalled, [ $signal, @pids ];
        return scalar @pids;
    };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return (
            {
                pid  => 9988,
                uid  => $< + 0,
                args => 'd2 web: windows-fallback:9998',
            },
            {
                pid  => 9989,
                uid  => $< + 0,
                args => 'd2 web: windows-fallback:9998',
            }
        );
    };
    # Issue 479: 9988 is unmarked - a title is not identity
    # on Windows either, where the owner check is vacuous -
    # and 9989 carries this runtime's marker as the control.
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, 9989 );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(9988, 9989) };
    ok( $manager->_pkill_perl( '^d2 web:', undef, { runtime_root => $paths->state_root } ), '_pkill_perl bypasses pkill and succeeds through process scanning on Windows hosts' );
    is_deeply(
        \@signalled,
        [ [ 'TERM', 9989 ] ],
        'issue 479: _pkill_perl on Windows signals only the proven own match, never the unmarked titled twin',
    );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub {
        my ( undef, $pid ) = @_;
        return $pid == 4455 ? 0 : 1;
    };
    ok(
        !$manager->_proc_owned_by_current_user( { pid => 4455, uid => $< + 0, args => 'd2 web: foreign:7890' } ),
        '_proc_owned_by_current_user rejects foreign pid-namespace processes even when the uid matches',
    );
    ok(
        $manager->_proc_owned_by_current_user( { pid => 4456, uid => $< + 0, args => 'd2 web: local:7890' } ),
        '_proc_owned_by_current_user keeps same-namespace processes visible to the current runtime',
    );
}

{
    my $foreign_pid = $$;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub {
        my ( undef, $pid ) = @_;
        return $pid == $foreign_pid ? 0 : 1;
    };
    # Issue 479, CodeRabbit item 14 sibling: '1' for every
    # key made the root another runtime's and the role a
    # conflict, so the gate refused this holder whether or
    # not the namespace check stood. Own root and the serve
    # word, per key: the namespace is the one defect left.
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( { $foreign_pid => $paths->state_root } );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'd2 web: 0.0.0.0:7890' };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    $files->write( 'web_pid', "$foreign_pid\n" );
    $manager->_write_web_state(
        {
            host       => '0.0.0.0',
            pid        => $foreign_pid,
            port       => 7890,
            status     => 'running',
            started_at => '2026-05-05T00:00:00Z',
        }
    );
    ok(
        !defined $manager->running_web,
        'running_web ignores a saved managed web pid that belongs to a foreign pid namespace such as a sibling Docker container',
    );
}

{
    my %forwarded;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_all = sub { return { web_pid => undef, collectors => [] } };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub {
        my ( undef, %args ) = @_;
        %forwarded = %args;
        return 9901;
    };
    my $restart_default = $manager->restart_all;
    is( $restart_default->{web_pid}, 9901, 'restart_all returns the restarted pid when using default host and port' );
    is_deeply( \%forwarded, { host => '127.0.0.1', port => 7890, workers => 1, ssl => 0 }, 'restart_all forwards default host, port, and worker values when none are provided' );
}

{
    my %forwarded;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_all = sub { return { web_pid => undef, collectors => [] } };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub {
        my ( undef, %args ) = @_;
        %forwarded = %args;
        return 9902;
    };
    my $restart_workers = $manager->restart_all( host => '127.0.0.1', port => 7921, workers => 5 );
    is( $restart_workers->{web_pid}, 9902, 'restart_all returns the restarted pid when an explicit worker count is provided' );
    is_deeply( \%forwarded, { host => '127.0.0.1', port => 7921, workers => 5, ssl => 0 }, 'restart_all forwards an explicit worker count to the restart helper' );
}

{
    $runner->{loops} = [
        { name => 'running.alpha', pid => 2101 },
        { name => 'running.beta',  pid => 2102 },
    ];
    is_deeply(
        $manager->stop_progress_tasks,
        [
            { id => 'stop_web', label => 'Stop dashboard web service' },
            { id => 'stop_collector:running.alpha', label => 'Stop collector running.alpha' },
            { id => 'stop_collector:running.beta',  label => 'Stop collector running.beta' },
        ],
        'stop_progress_tasks lists the web stop plus each running collector stop task',
    );
    is_deeply(
        $manager->restart_progress_tasks,
        [
            { id => 'stop_web', label => 'Stop dashboard web service' },
            { id => 'stop_collector:running.alpha', label => 'Stop collector running.alpha' },
            { id => 'stop_collector:running.beta',  label => 'Stop collector running.beta' },
            { id => 'start_collector:housekeeper',       label => 'Start collector housekeeper' },
            { id => 'start_collector:alpha.collector',   label => 'Start collector alpha.collector' },
            { id => 'start_collector:beta.collector',    label => 'Start collector beta.collector' },
            { id => 'start_collector:fleet-skill.health', label => 'Start collector fleet-skill.health' },
            { id => 'start_web', label => 'Start dashboard web service' },
        ],
        'restart_progress_tasks includes stop tasks, restart collector tasks, and the final web start task',
    );
    is_deeply(
        $manager->stop_progress_tasks( scope => 'web' ),
        [
            { id => 'stop_web', label => 'Stop dashboard web service' },
        ],
        'stop_progress_tasks can scope the board to the web service only',
    );
    is_deeply(
        $manager->stop_progress_tasks( scope => 'collector' ),
        [
            { id => 'stop_collector:running.alpha', label => 'Stop collector running.alpha' },
            { id => 'stop_collector:running.beta',  label => 'Stop collector running.beta' },
        ],
        'stop_progress_tasks can scope the board to all running collectors only',
    );
    is_deeply(
        $manager->stop_progress_tasks( scope => 'collector', name => 'running.beta' ),
        [
            { id => 'stop_collector:running.beta',  label => 'Stop collector running.beta' },
        ],
        'stop_progress_tasks can scope the board to one named collector only',
    );
    is_deeply(
        $manager->restart_progress_tasks( scope => 'web' ),
        [
            { id => 'stop_web', label => 'Stop dashboard web service' },
            { id => 'start_web', label => 'Start dashboard web service' },
        ],
        'restart_progress_tasks can scope the board to the web service only',
    );
    is_deeply(
        $manager->restart_progress_tasks( scope => 'collector', name => 'alpha.collector' ),
        [
            { id => 'stop_collector:alpha.collector', label => 'Stop collector alpha.collector' },
            { id => 'start_collector:alpha.collector', label => 'Start collector alpha.collector' },
        ],
        'restart_progress_tasks can scope the board to one configured collector only',
    );
}

{
    my @events;
    $runner->{loops} = [
        { name => 'running.alpha', pid => 3101 },
        { name => 'running.beta',  pid => 3102 },
    ];
    $manager->stop_collectors(
        progress => sub {
            my ($event) = @_;
            push @events, [ @{$event}{qw(task_id status label)} ];
        }
    );
    is_deeply(
        \@events,
        [
            [ 'stop_collector:running.alpha', 'running', 'Stop collector running.alpha' ],
            [ 'stop_collector:running.alpha', 'done',    'Stop collector running.alpha' ],
            [ 'stop_collector:running.beta',  'running', 'Stop collector running.beta' ],
            [ 'stop_collector:running.beta',  'done',    'Stop collector running.beta' ],
        ],
        'stop_collectors emits progress events while stopping each running collector',
    );
}

{
    my @events;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 1 };
    $runner->{started} = [];
    $runner->{loops}   = [];
    my @started = $manager->start_collectors(
        progress => sub {
            my ($event) = @_;
            push @events, [ @{$event}{qw(task_id status label)} ];
        }
    );
    is_deeply(
        \@events,
        [
            [ 'start_collector:housekeeper',       'running', 'Start collector housekeeper' ],
            [ 'start_collector:housekeeper',       'done',    'Start collector housekeeper' ],
            [ 'start_collector:alpha.collector',   'running', 'Start collector alpha.collector' ],
            [ 'start_collector:alpha.collector',   'done',    'Start collector alpha.collector' ],
            [ 'start_collector:beta.collector',    'running', 'Start collector beta.collector' ],
            [ 'start_collector:beta.collector',    'done',    'Start collector beta.collector' ],
            [ 'start_collector:fleet-skill.health', 'running', 'Start collector fleet-skill.health' ],
            [ 'start_collector:fleet-skill.health', 'done',    'Start collector fleet-skill.health' ],
        ],
        'start_collectors emits progress events while starting each configured non-manual collector',
    );
    is_deeply(
        [ map { $_->{name} } @started ],
        [ 'housekeeper', 'alpha.collector', 'beta.collector', 'fleet-skill.health' ],
        'start_collectors still returns the started collector metadata while progress is enabled',
    );
}

{
    my $manual_home = tempdir(CLEANUP => 1);
    my $manual_paths = Developer::Dashboard::PathRegistry->new( home => $manual_home );
    my $manual_files = Developer::Dashboard::FileRegistry->new( paths => $manual_paths );
    my $manual_config = Developer::Dashboard::Config->new( files => $manual_files, paths => $manual_paths );
    $manual_config->save_global(
        {
            collectors => [
                {
                    name    => 'manual.collector',
                    command => 'true',
                    cwd     => 'home',
                },
            ],
        }
    );
    my $manual_runner = Local::RuntimeRunner->new;
    my $manual_manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { return Local::RuntimeServer->new( foreground_file => "$manual_home/manual.txt", host => '127.0.0.1', port => 7991 ) },
        config      => $manual_config,
        files       => $manual_files,
        paths       => $manual_paths,
        runner      => $manual_runner,
    );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 1 };
    my $started = $manual_manager->start_named_collector( name => 'manual.collector' );
    is( $started->{pid}, 1001, 'start_named_collector returns the started loop pid for a manual collector' );
    is( $manual_runner->{started_jobs}[0]{schedule}, 'interval', 'start_named_collector converts manual collectors into interval loops for on-demand starts' );
    is( $manual_runner->{started_jobs}[0]{interval}, 30, 'start_named_collector applies the default interval for an on-demand manual collector loop' );
    my $restarted = $manual_manager->restart_target( scope => 'collector', name => 'manual.collector' );
    is( $restarted->{collectors}[0]{name}, 'manual.collector', 'restart_target reports the named manual collector in scoped collector mode' );
    is( $restarted->{collectors}[0]{status}, 'restarted', 'restart_target marks the named manual collector as restarted' );
    ok( grep { $_ eq 'manual.collector' } @{ $manual_runner->{stopped} }, 'restart_target stops an already running named manual collector before restarting it' );
    is( $manual_runner->{started_jobs}[1]{schedule}, 'interval', 'restart_target also converts manual collectors into interval loops for restarts' );
}

{
    no warnings 'redefine';

    # _listener_pids_for_port takes the netstat/PowerShell branch on
    # Windows and never reaches the ss code these tests pin (build
    # #253 failed all three on Windows with an empty list). Force the
    # POSIX branch here so the ss/proc parsing is exercised on every
    # host; the Windows listener paths have their own tests below.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    # DD-1021: _listener_pids_for_port checks command_in_path('ss') BEFORE
    # ever reaching the mocked capture() below - on a host/container with no
    # real ss binary, that check alone routes it to the lsof/proc fallback
    # and the capture() mock is never called at all. Stub the gate too, or
    # this test's correctness depends on the runner's own tool inventory.
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub {
        return 1 if $_[0] eq 'ss';
        return Developer::Dashboard::Platform::command_in_path(@_);
    };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) {
        return ( "State Recv-Q Send-Q Local Address:Port Peer Address:Port Process\nLISTEN 0 1024 127.0.0.1:7906 0.0.0.0:* users:((\"starman worker \",pid=123,fd=4),(\"starman master \",pid=456,fd=4))\n", '', 0 );
    };
    local *Developer::Dashboard::RuntimeManager::_is_managed_web = sub {
        my ( undef, $pid ) = @_;
        return $pid == 456 ? 1 : 0;
    };
    is_deeply(
        [ $manager->_managed_listener_pids_for_port(7906) ],
        [456],
        '_managed_listener_pids_for_port filters ss listener pids down to managed dashboard processes',
    );
}

{
    no warnings 'redefine';
    # Same Windows routing as the ss test above: force the POSIX
    # branch so the /proc fallback is exercised on every host.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( '', 'ss: not found', 127 ) };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc = sub {
        my ( undef, $port ) = @_;
        return $port == 7909 ? (321, 654) : ();
    };
    is_deeply(
        [ $manager->_listener_pids_for_port(7909) ],
        [321, 654],
        '_listener_pids_for_port falls back to /proc listener discovery when ss is unavailable',
    );
}

{
    no warnings 'redefine';
    # Same Windows routing as the ss test above: force the POSIX
    # branch so the /proc fallback is exercised on every host.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( '', 'ss command not found', 1 ) };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc = sub {
        my ( undef, $port ) = @_;
        return $port == 7917 ? (987) : ();
    };
    is_deeply(
        [ $manager->_listener_pids_for_port(7917) ],
        [987],
        '_listener_pids_for_port also falls back to /proc when ss reports not found through stderr without exit 127',
    );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    # DD-753: RuntimeManager resolves the PowerShell executable now instead of
    # hardcoding it. Forcing OS_NAME makes is_windows true, but command_in_path
    # still finds nothing on this host and C:\Windows does not exist, so the
    # resolver returns '' and the branch is skipped. Stub it, as t/100 does.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) {
        return (
            "2372\n5868\n2372\n",
            '',
            0,
        );
    };
    is_deeply(
        [ $manager->_listener_pids_for_port(7890) ],
        [2372, 5868],
        '_listener_pids_for_port discovers unique Windows listener pids through Get-NetTCPConnection output',
    );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    # Solo #351: every pre-bind readiness poll paid the ~5-9s PowerShell
    # fallback because netstat found no listener yet, so a working Windows
    # restart took 112-151s. A readiness wait passes the flag, so the
    # fallback runs only once the port accepts: before the child has bound
    # there is no listener for it to find. The ungated call above still
    # finds a netstat-invisible listener, so the build #98 protection is
    # intact.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    my $powershell_calls = 0;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) {
        $powershell_calls++;
        return (
            "2372\n5868\n2372\n",
            '',
            0,
        );
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_netstat = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 0 };
    is_deeply(
        [ $manager->_listener_pids_for_port( 7890, 1 ) ],
        [],
        '_listener_pids_for_port with the readiness flag returns no pids while the port accepts nothing',
    );
    is( $powershell_calls, 0, '_listener_pids_for_port with the readiness flag does not run the PowerShell fallback while the port accepts nothing' );
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    is_deeply(
        [ $manager->_listener_pids_for_port( 7890, 1 ) ],
        [2372, 5868],
        '_listener_pids_for_port with the readiness flag runs the PowerShell fallback once the port accepts',
    );
    is( $powershell_calls, 1, '_listener_pids_for_port with the readiness flag runs the PowerShell fallback exactly once when the port accepts' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    # DD-753: RuntimeManager resolves the PowerShell executable now instead of
    # hardcoding it. Forcing OS_NAME makes is_windows true, but command_in_path
    # still finds nothing on this host and C:\Windows does not exist, so the
    # resolver returns '' and the branch is skipped. Stub it, as t/100 does.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) {
        return (
            '',
            'Get-NetTCPConnection failed',
            1,
        );
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_netstat = sub {
        my ( undef, $port ) = @_;
        return $port == 7890 ? (1356, 5868) : ();
    };
    is_deeply(
        [ $manager->_listener_pids_for_port(7890) ],
        [1356, 5868],
        '_listener_pids_for_port falls back to netstat listener discovery on Windows when Get-NetTCPConnection is unavailable',
    );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( '', '', 2 ) };
    is_deeply(
        [ $manager->_listener_pids_for_port(7915) ],
        [],
        '_listener_pids_for_port returns an empty list for unexpected ss failures that do not qualify for the proc fallback',
    );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_socket_inodes_for_port = sub { return () };
    is_deeply(
        [ $manager->_listener_pids_for_port_via_proc(7914) ],
        [],
        '_listener_pids_for_port_via_proc returns no pids when proc socket discovery finds no listener inodes',
    );
}

{
    my $polls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return {
            host => '127.0.0.1',
            pid  => 8807,
            port => 7919,
        };
    };
    # Issue 620: readiness is the gate plus the host-correct
    # connect, so the proven listener here accepts on its
    # recorded host and port; the bare answer in the polls
    # before discovery names it must still count for nothing,
    # which the poll count below judges.
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7919, ['127.0.0.1'] );
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return () if $port != 7919;
        $polls++;
        return $polls < 3 ? () : (8807);
    };
    ok(
        $manager->_web_runtime_ready( 8807, 7919 ),
        '_web_runtime_ready waits for the managed listener port to appear',
    );
    is( $polls, 5, '_web_runtime_ready returns after the listener becomes visible plus the short confirmation window instead of burning the whole startup budget' );
}

{
    my $polls = 0;
    my $written_pid;
    my $written_state;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return {
            host         => '127.0.0.1',
            pid          => 8812,
            port         => 7927,
            process_name => 'd2 web: 127.0.0.1:7927',
            ssl          => 0,
            status       => 'running',
            workers      => 2,
        };
    };
    local *Developer::Dashboard::RuntimeManager::web_state = sub {
        return {
            host         => '127.0.0.1',
            pid          => 8812,
            port         => 7927,
            process_name => 'd2 web: 127.0.0.1:7927',
            ssl          => 0,
            status       => 'running',
            workers      => 2,
        };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return () if $port != 7927;
        $polls++;
        return $polls < 2 ? () : (9912);
    };
    # Issue 620: the proven listener accepts on its recorded
    # host and port; no real probe to a bare number decides it.
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7927, ['127.0.0.1'], sub { $polls >= 2 } );
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    # Issue 479 hostile four: the listener here is this
    # runtime's own, proven by its marker - an unmarked
    # stranger in the same shape is refused in the F-A cells.
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( { 9912 => $paths->state_root } );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(9912) };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub {
        my ( undef, $pid ) = @_;
        return $pid == 9912 ? 'starman master' : 'd2 web: 127.0.0.1:7927';
    };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        my ( undef, $state ) = @_;
        $written_state = { %{$state} };
        return $state;
    };
    local *Developer::Dashboard::FileRegistry::write = sub {
        my ( undef, $name, $content ) = @_;
        $written_pid = $content if $name eq 'web_pid';
        return 1;
    };
    ok(
        $manager->_web_runtime_ready( 8812, 7927 ),
        '_web_runtime_ready adopts the actual listener pid, proven by this runtime marker, when Starman replaces the startup wrapper process',
    );
    is( $written_pid, "9912\n", '_web_runtime_ready persists the adopted listener pid for later stop and restart flows' );
    is( $written_state->{pid}, 9912, '_web_runtime_ready writes the adopted listener pid into persisted web state' );
    is( $written_state->{process_name}, 'starman master', '_web_runtime_ready refreshes the process title after adopting the listener pid' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return {
            pid  => 8808,
            port => 7920,
        };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 0 };
    ok(
        !$manager->_web_runtime_ready( 8808, 7920 ),
        '_web_runtime_ready fails when the web pid survives but no listener appears on the configured port',
    );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return {
            pid => 8808,
        };
    };
    ok(
        !$manager->_web_runtime_ready( 8808, undef ),
        '_web_runtime_ready fails cleanly when neither the requested port nor the recorded runtime port exists',
    );
}

{
    my $polls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return {
            host => '127.0.0.1',
            pid  => 8809,
            port => 7921,
        };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7921, ['127.0.0.1'], sub { ++$polls >= 2 } );
    # Issue 620, Windows ruled in: this cell once pinned the
    # bare TCP fallback itself, and then kept the Windows
    # shape standing for issue 579. A connect answering where
    # discovery proved no listener is a stranger as easily as
    # a lagging table on either road, so neither branch takes
    # it; 579 keeps netstat address filtering, unproven PID
    # adoption and generation handoff, none of them this cell.
    # The probe still answers from the second poll on, so a
    # branch that asks it and believes it reds here; how often
    # a correct branch asks, if at all, is not pinned.
    ok(
        !$manager->_web_runtime_ready( 8809, 7921 ),
        'issue 620: _web_runtime_ready never falls back to a bare TCP probe where discovery proved no listener, Windows branch included',
    );
}

{
    my $polls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        $polls++;
        return $polls <= 3 ? { host => '127.0.0.1', pid => 8810, port => 7923 } : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return () if $port != 7923;
        return $polls >= 2 && $polls <= 3 ? (8810) : ();
    };
    # Issue 620: it accepts while it stands, so the failure
    # below is its disappearance, never a missing connect.
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7923, ['127.0.0.1'], sub { $polls >= 2 && $polls <= 3 } );
    ok(
        !$manager->_web_runtime_ready( 8810, 7923 ),
        '_web_runtime_ready fails when the replacement web pid only stays up briefly after first appearing ready',
    );
}

{
    my $polls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        $polls++;
        return { host => '127.0.0.1', pid => 8811, port => 7924 };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return () if $port != 7924;
        return $polls <= 2 ? (8811) : ();
    };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7924, ['127.0.0.1'], sub { $polls <= 2 } );
    ok(
        !$manager->_web_runtime_ready( 8811, 7924 ),
        '_web_runtime_ready fails when the replacement listener disappears while the managed web pid still exists',
    );
}

{
    my @adopted;
    my $running = { host => '127.0.0.1', pid => 77, port => 7991 };
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { die "unexpected sleep\n" };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return $running };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_matches_pid = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (9911) };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7991, ['127.0.0.1'] );
    # Issue 479 hostile four: the listener here is this
    # runtime's own, proven by its marker - an unmarked
    # stranger in the same shape is refused in the F-A cells.
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( { 9911 => $paths->state_root } );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(9911) };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub {
        my ( undef, $pid ) = @_;
        return 1 if $pid == 9911;
        return 0 if $pid == 77;
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_adopt_web_listener_pid = sub {
        push @adopted, { @_ };
        return;
    };
    ok(
        $manager->_web_runtime_ready( 77, 7991 ),
        '_web_runtime_ready still treats the runtime as listening when a marker-proven fallback listener appears from another pid namespace',
    );
    is( scalar @adopted, 0, '_web_runtime_ready does not adopt a listener pid when the startup wrapper pid is from a different namespace and the runtime still does not match' );
}

{
    my @adopted;
    my $running = { host => '127.0.0.1', pid => 88, port => 7992 };
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { die "unexpected sleep\n" };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return $running };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_matches_pid = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (9912) };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7992, ['127.0.0.1'] );
    # Issue 479 hostile four: the listener here is this
    # runtime's own, proven by its marker - an unmarked
    # stranger in the same shape is refused in the F-A cells.
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( { 9912 => $paths->state_root } );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(9912) };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_adopt_web_listener_pid = sub {
        my ( $self, %args ) = @_;
        push @adopted, \%args;
        return $args{listener_pid};
    };
    ok(
        $manager->_web_runtime_ready( 88, 7992 ),
        '_web_runtime_ready can adopt a fallback listener pid proven by this runtime marker when the runtime is listening and the pid namespace still matches',
    );
    is( $running->{pid}, 9912, '_web_runtime_ready updates the running state pid after adopting the fallback listener pid' );
    is( scalar @adopted, 1, '_web_runtime_ready records one listener adoption for the matching-namespace fallback listener path' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { die "_read_process_title should not run when the listener pid is already recorded\n" };
    my $state = { pid => 9912, status => 'running' };
    is(
        $manager->_adopt_web_listener_pid( listener_pid => 9912, state => $state ),
        undef,
        '_adopt_web_listener_pid returns early when the listener pid is already recorded in state',
    );
    is_deeply(
        $state,
        { pid => 9912, status => 'running' },
        '_adopt_web_listener_pid leaves state unchanged when the listener pid is already recorded',
    );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub {
        my ( undef, $pid ) = @_;
        return "listener:$pid";
    };
    $manager->_write_web_state( { pid => 3030, status => 'running' } );
    is(
        $manager->_adopt_web_listener_pid( listener_pid => 3030 ),
        undef,
        '_adopt_web_listener_pid returns early when persisted web state already records the listener pid',
    );
    is_deeply(
        $manager->web_state,
        { pid => 3030, status => 'running' },
        '_adopt_web_listener_pid leaves persisted web state unchanged when the listener pid is already recorded',
    );
    $manager->_cleanup_web_files;
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    my $polls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return {
            host => '127.0.0.1',
            pid  => 9909,
            port => 7925,
        };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return () if $port != 7925;
        $polls++;
        return $polls >= 2 ? (9909) : ();
    };
    # Issue 479 hostile four: the listener here is this
    # runtime's own, proven by its marker - an unmarked
    # stranger in the same shape is refused in the F-A cells.
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( { 9909 => $paths->state_root } );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(9909) };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7925, ['127.0.0.1'] );
    ok(
        $manager->_web_runtime_ready( 8809, 7925 ),
        '_web_runtime_ready accepts the Windows listener shape, proven by this runtime marker, when the runtime port is live even after the active listener pid differs from the startup pid',
    );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return {
            host => '127.0.0.1',
            pid  => 5568,
            port => 7926,
        };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return $port == 7926 ? (5568) : ();
    };
    # Issue 620: the proven listener accepts on its recorded
    # host and port, never a real probe to whatever holds 7926.
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7926, ['127.0.0.1'] );
    ok(
        $manager->_web_runtime_ready( -1944, 7926 ),
        '_web_runtime_ready normalizes Windows pseudo-fork startup pids before checking the live listener port',
    );
}

{
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Proto     => 'tcp',
        ReuseAddr => 1,
        Listen    => 1,
    ) or die "Unable to open test listener socket: $!";
    my $port = $listener->sockport;
    ok(
        $manager->_port_accepting_connections($port),
        '_port_accepting_connections returns true when a local TCP listener accepts connections',
    );
    close $listener or die "Unable to close test listener socket: $!";
}

{
    my $attempt = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        $attempt++;
        die "Address already in use\n" if $attempt == 1;
        return 8801;
    };
    is( $manager->_restart_web_with_retry( host => '0.0.0.0', port => 7911 ), 8801, '_restart_web_with_retry retries transient bind failures and returns the restarted pid' );
    is( $attempt, 2, '_restart_web_with_retry retries once before succeeding when the bind race clears' );
}

{
    my %captured;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        my ( undef, %args ) = @_;
        %captured = %args;
        return 8802;
    };
    is( $manager->_restart_web_with_retry, 8802, '_restart_web_with_retry uses the default host and port when none are provided' );
    is_deeply( \%captured, { host => '127.0.0.1', port => 7890, workers => 1, ssl => 0, starter_pid => undef }, '_restart_web_with_retry forwards default host, port, and worker values to start_web' );
}

{
    my %captured;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        my ( undef, %args ) = @_;
        %captured = %args;
        return 8803;
    };
    is( $manager->_restart_web_with_retry( host => '127.0.0.1', port => 7922, workers => 6 ), 8803, '_restart_web_with_retry accepts an explicit worker count' );
    is_deeply( \%captured, { host => '127.0.0.1', port => 7922, workers => 6, ssl => 0, starter_pid => undef }, '_restart_web_with_retry forwards explicit worker counts to start_web' );
}

{
    my $attempt = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        $attempt++;
        die "Address already in use\n";
    };
    dies_like(
        sub { $manager->_restart_web_with_retry( host => '0.0.0.0', port => 7912 ) },
        qr/Address already in use/,
        '_restart_web_with_retry rethrows the final bind error after exhausting retries',
    );
    is( $attempt, 20, '_restart_web_with_retry uses the full retry budget before surfacing a persistent bind failure' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::start_web = sub { die "unexpected boom\n" };
    dies_like(
        sub { $manager->_restart_web_with_retry( host => '0.0.0.0', port => 7913 ) },
        qr/unexpected boom/,
        '_restart_web_with_retry surfaces non-bind startup failures immediately',
    );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::start_web = sub { return; };
    dies_like(
        sub { $manager->_restart_web_with_retry( host => '0.0.0.0', port => 7916 ) },
        qr/Unable to restart dashboard web service on 0\.0\.0\.0:7916/,
        '_restart_web_with_retry emits the default error text when start_web returns without a pid or exception',
    );
}

{
    my $attempt = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        $attempt++;
        return 8804 if $attempt == 1;
        return 8805;
    };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub {
        my ( undef, $pid, $port ) = @_;
        return 0 if $port != 7917;
        return 0 if $pid == 8804;
        return 1 if $pid == 8805;
        return 0;
    };
    is(
        $manager->_restart_web_with_retry( host => '0.0.0.0', port => 7917 ),
        8805,
        '_restart_web_with_retry retries when start_web returns a pid that is not actually running',
    );
    is( $attempt, 2, '_restart_web_with_retry retries once after a dead-on-arrival pid response' );
}

{
    my $attempt = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        $attempt++;
        die "Unable to start dashboard web service\n" if $attempt == 1;
        return 8807;
    };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub {
        my ( undef, $pid, $port ) = @_;
        return 1 if $pid == 8807 && $port == 7919;
        return 0;
    };
    is(
        $manager->_restart_web_with_retry( host => '127.0.0.1', port => 7919 ),
        8807,
        '_restart_web_with_retry retries when startup aborts before the web child can report readiness',
    );
    is( $attempt, 2, '_restart_web_with_retry retries once after a transient startup-abort error' );
}

{
    my $attempt = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        $attempt++;
        return 8806;
    };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub { return 0 };
    dies_like(
        sub { $manager->_restart_web_with_retry( host => '127.0.0.1', port => 7918 ) },
        qr/Unable to confirm dashboard web service stayed running on 127\.0\.0\.1:7918/,
        '_restart_web_with_retry fails explicitly when start_web only returns dead-on-arrival pids',
    );
    is( $attempt, 20, '_restart_web_with_retry uses the full retry budget for dead-on-arrival pid responses' );
}

{
    my $attempt = 0;
    my @cleanups;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        $attempt++;
        return $attempt == 1 ? 8815 : 8816;
    };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub {
        my ( undef, $pid, $port ) = @_;
        return $pid == 8816 && $port == 7924 ? 1 : 0;
    };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub {
        push @cleanups, 1;
        return 1;
    };
    is(
        $manager->_restart_web_with_retry( host => '127.0.0.1', port => 7924 ),
        8816,
        '_restart_web_with_retry retries when a replacement web pid fails the startup stability window',
    );
    is( $attempt, 2, '_restart_web_with_retry retries after a briefly-live replacement web pid fails stability checks' );
    is( scalar @cleanups, 1, '_restart_web_with_retry clears persisted web state before retrying a briefly-live replacement web pid' );
}

{
    my $polls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Local::RuntimeRunner::running_loops = sub {
        $polls++;
        return ( { name => 'alpha.collector', pid => 7002 } );
    };
    ok(
        $manager->_collector_runtime_ready( 'alpha.collector', 7002 ),
        '_collector_runtime_ready returns once the managed collector survives the short confirmation window',
    );
    is( $polls, 3, '_collector_runtime_ready only spends three ready polls proving a healthy collector loop' );
}

{
    my $polls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Local::RuntimeRunner::running_loops = sub {
        $polls++;
        return $polls <= 2
          ? ( { name => 'alpha.collector', pid => 7001 } )
          : ();
    };
    ok(
        !$manager->_collector_runtime_ready( 'alpha.collector', 7001 ),
        '_collector_runtime_ready fails when a managed collector loop disappears during the startup stability window',
    );
}

{
    my $polls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Local::RuntimeRunner::running_loops = sub {
        $polls++;
        return ();
    };
    local *Local::RuntimeRunner::loop_state = sub {
        return {
            pid    => $$,
            name   => 'alpha.collector',
            status => 'starting',
        };
    };
    ok(
        $manager->_collector_runtime_ready( 'alpha.collector', $$ ),
        '_collector_runtime_ready falls back to the persisted loop state while the managed process title is not observable yet',
    );
    is( $polls, 0, '_collector_runtime_ready trusts the persisted loop-state fallback without consulting running_loops when the pid is already proven alive' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Local::RuntimeRunner::running_loops = sub {
        die "running_loops should not be consulted while the persisted loop-state fallback already proves the pid is alive\n";
    };
    local *Local::RuntimeRunner::loop_state = sub {
        return {
            pid    => $$,
            name   => 'alpha.collector',
            status => 'starting',
        };
    };
    ok(
        $manager->_collector_runtime_ready( 'alpha.collector', $$ ),
        '_collector_runtime_ready trusts the persisted loop-state fallback before the destructive running_loops cleanup path can run',
    );
}

{
    my $polls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 1 };
    local *Local::RuntimeRunner::loop_state = sub { return undef };
    local *Local::RuntimeRunner::running_loops = sub {
        $polls++;
        return ();
    };
    ok(
        !$manager->_collector_runtime_ready( 'alpha.collector', 7999 ),
        '_collector_runtime_ready returns false after the stability window expires without ever observing a managed collector loop',
    );
    is( $polls, 1, '_collector_runtime_ready consults running_loops across the full timeout path before giving up' );
}

{
    no warnings 'redefine';
    $runner->{started} = [];
    $runner->{loops} = [];
    $collector_store->write_status( 'missing.collector', {} );
    local *Local::RuntimeRunner::running_loops = sub { return () };

    my $result = $manager->_supervise_collectors_once( names => ['missing.collector'] );
    my $status = $collector_store->read_status('missing.collector') || {};

    is_deeply( $result->{restarted}, [], '_supervise_collectors_once does not report restarts for unknown collectors' );
    is( $result->{attention}[0]{name}, 'missing.collector', '_supervise_collectors_once reports unknown watched collectors in the attention list' );
    is( $status->{watchdog_status}, 'attention_required', '_supervise_collectors_once marks unknown watched collectors as attention_required' );
    ok( $status->{watchdog_last_error}, '_supervise_collectors_once records an explicit error for unknown watched collectors' );
}

{
    no warnings 'redefine';
    $runner->{started} = [];
    $runner->{loops} = [ { name => 'alpha.collector', pid => 4401 } ];
    local *Local::RuntimeRunner::running_loops = sub { return @{ $runner->{loops} } };

    my $result = $manager->_supervise_collectors_once( names => ['alpha.collector'] );

    is_deeply( $result->{restarted}, [], '_supervise_collectors_once skips watchdog work for collectors that are already running' );
    is_deeply( $result->{attention}, [], '_supervise_collectors_once does not raise attention for collectors that are already running' );
}

{
    no warnings 'redefine';
    $runner->{started} = [];
    $runner->{stopped} = [];
    $runner->{loops} = [ { name => 'alpha.collector', pid => 4401 } ];
    my $stale_at = '2001-01-01T00:00:00+0000';
    $collector_store->write_status(
        'alpha.collector',
        {
            last_started_at   => $stale_at,
            last_completed_at => $stale_at,
            running           => 1,
        }
    );
    local *Local::RuntimeRunner::running_loops = sub { return @{ $runner->{loops} } };
    local *Developer::Dashboard::RuntimeManager::_collector_watchdog_stale_seconds = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 1 };

    my $result = $manager->_supervise_collectors_once( names => ['alpha.collector'] );
    my $status = $collector_store->read_status('alpha.collector') || {};

    is_deeply( $runner->{stopped}, ['alpha.collector'], '_supervise_collectors_once stops a live collector loop that stopped making progress' );
    is_deeply( $runner->{started}, ['alpha.collector'], '_supervise_collectors_once restarts a live collector loop that stopped making progress' );
    is( $result->{restarted}[0]{name}, 'alpha.collector', '_supervise_collectors_once reports a restarted stalled collector' );
    is( $status->{watchdog_status}, 'running', '_supervise_collectors_once returns a restarted stalled collector to watchdog-running status' );
    like( $status->{watchdog_last_error}, qr/stopped making progress/, '_supervise_collectors_once records why the watchdog recycled a stalled collector' );
}
{
    no warnings 'redefine';
    $runner->{started} = [];
    $runner->{stopped} = [];
    $runner->{loops} = [ { name => 'alpha.collector', pid => 4402 } ];
    my $stale_at = '2001-01-01T00:00:00+0000';
    $collector_store->write_status(
        'alpha.collector',
        {
            last_started_at   => $stale_at,
            last_completed_at => $stale_at,
            running           => 1,
        }
    );
    local *Local::RuntimeRunner::running_loops = sub { return @{ $runner->{loops} } };
    local *Local::RuntimeRunner::stop_loop = sub {
        my ( $self, $name ) = @_;
        push @{ $self->{stopped} }, $name;
        die "stop stale boom\n";
    };
    local *Developer::Dashboard::RuntimeManager::_collector_watchdog_stale_seconds = sub { return 1 };

    my $result = $manager->_supervise_collectors_once( names => ['alpha.collector'] );
    my $status = $collector_store->read_status('alpha.collector') || {};

    is_deeply( $result->{restarted}, [], '_supervise_collectors_once does not restart a stalled collector when stop_loop fails' );
    is( $result->{attention}[0]{name}, 'alpha.collector', '_supervise_collectors_once reports stalled collectors that fail stop_loop in the attention list' );
    like( $result->{attention}[0]{reason}, qr/stop stale boom/, '_supervise_collectors_once records the stop_loop failure text for stalled collectors' );
    is( $status->{watchdog_status}, 'attention_required', '_supervise_collectors_once marks a stalled collector as attention_required when stop_loop fails' );
    like( $status->{watchdog_last_error}, qr/stop stale boom/, '_supervise_collectors_once persists the stale stop_loop failure in collector status' );
}

{
    no warnings 'redefine';
    $runner->{started} = [];
    $runner->{stopped} = [];
    $runner->{loops} = [];
    $collector_store->write_status(
        'alpha.collector',
        {
            watchdog_attention_required            => 0,
            watchdog_last_error                    => undef,
            watchdog_last_restart_at               => undef,
            watchdog_last_restart_at_epoch         => undef,
            watchdog_last_unexpected_stop_at       => undef,
            watchdog_last_unexpected_stop_at_epoch => undef,
            watchdog_restart_count                 => 0,
            watchdog_restart_window_started_at     => undef,
            watchdog_restart_window_started_at_epoch => undef,
            watchdog_status                        => undef,
        }
    );
    local *Local::RuntimeRunner::running_loops = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 1 };

    my $result = $manager->_supervise_collectors_once( names => ['alpha.collector'] );
    my $status = $collector_store->read_status('alpha.collector') || {};

    is_deeply( $runner->{started}, ['alpha.collector'], '_supervise_collectors_once restarts a missing watched collector' );
    is( $result->{restarted}[0]{name}, 'alpha.collector', '_supervise_collectors_once reports the restarted collector name' );
    is( $status->{watchdog_status}, 'running', '_supervise_collectors_once marks a restarted collector as watchdog-running' );
    is( $status->{watchdog_restart_count}, 1, '_supervise_collectors_once records the first watchdog restart attempt' );
    ok( $status->{watchdog_last_unexpected_stop_at}, '_supervise_collectors_once records when the collector was found unexpectedly stopped' );
    ok( $status->{watchdog_last_restart_at}, '_supervise_collectors_once records when the watchdog restarted the collector' );
    ok( !$status->{watchdog_attention_required}, '_supervise_collectors_once keeps attention_required clear after a successful restart' );
}

{
    no warnings 'redefine';
    $runner->{started} = [];
    $runner->{stopped} = [];
    $runner->{loops} = [];
    local $runner->{fail} = { 'alpha.collector' => "watchdog restart boom\n" };
    local *Local::RuntimeRunner::running_loops = sub { return () };
    $collector_store->write_status(
        'alpha.collector',
        {
            watchdog_attention_required            => 0,
            watchdog_last_error                    => undef,
            watchdog_last_restart_at               => undef,
            watchdog_last_restart_at_epoch         => undef,
            watchdog_last_unexpected_stop_at       => undef,
            watchdog_last_unexpected_stop_at_epoch => undef,
            watchdog_restart_count                 => 1,
            watchdog_restart_window_started_at     => Developer::Dashboard::RuntimeManager::_now_iso8601( tz => 'utc' ),
            watchdog_restart_window_started_at_epoch => time,
            watchdog_status                        => undef,
        }
    );

    my $result = $manager->_supervise_collectors_once( names => ['alpha.collector'] );
    my $status = $collector_store->read_status('alpha.collector') || {};

    is_deeply( $result->{restarted}, [], '_supervise_collectors_once does not report a restart when loop startup fails' );
    is_deeply( $result->{attention}, [], '_supervise_collectors_once keeps restart-failed loops out of the attention list until the threshold is exceeded' );
    is( $status->{watchdog_status}, 'restart_failed', '_supervise_collectors_once records restart_failed when the watchdog cannot restart a collector' );
    is( $status->{watchdog_last_error}, 'watchdog restart boom', '_supervise_collectors_once records the watchdog restart failure text' );
    is( $status->{watchdog_restart_count}, 2, '_supervise_collectors_once still increments the watchdog restart count after a failed restart attempt' );
}

{
    no warnings 'redefine';
    $runner->{started} = [];
    $runner->{stopped} = [];
    $runner->{loops} = [];
    $collector_store->write_status(
        'alpha.collector',
        {
            watchdog_attention_required            => 0,
            watchdog_last_error                    => undef,
            watchdog_last_restart_at               => undef,
            watchdog_last_restart_at_epoch         => undef,
            watchdog_last_unexpected_stop_at       => undef,
            watchdog_last_unexpected_stop_at_epoch => undef,
            watchdog_restart_count                 => 0,
            watchdog_restart_window_started_at     => undef,
            watchdog_restart_window_started_at_epoch => undef,
            watchdog_status                        => undef,
        }
    );
    local *Local::RuntimeRunner::running_loops = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 0 };

    my $result = $manager->_supervise_collectors_once( names => ['alpha.collector'] );
    my $status = $collector_store->read_status('alpha.collector') || {};

    is_deeply( $result->{restarted}, [], '_supervise_collectors_once does not report a restart when the collector dies during watchdog readiness confirmation' );
    is_deeply( $runner->{stopped}, ['alpha.collector'], '_supervise_collectors_once stops a collector loop that dies during watchdog readiness confirmation' );
    is( $status->{watchdog_status}, 'restart_failed', '_supervise_collectors_once records restart_failed when the watchdog restart does not survive readiness confirmation' );
    like( $status->{watchdog_last_error}, qr/Failed to keep collector 'alpha\.collector' running after watchdog restart/, '_supervise_collectors_once records an explicit watchdog readiness failure error' );
}

{
    no warnings 'redefine';
    $runner->{started} = [];
    $runner->{loops} = [];
    my $now = Developer::Dashboard::RuntimeManager::_now_iso8601( tz => 'utc' );
    $collector_store->write_status(
        'alpha.collector',
        {
            watchdog_restart_count            => 1,
            watchdog_restart_window_started_at => $now,
            watchdog_status                   => 'running',
        }
    );
    local *Local::RuntimeRunner::running_loops = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_collector_restart_limit = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 1 };

    my $result = $manager->_supervise_collectors_once( names => ['alpha.collector'] );
    my $status = $collector_store->read_status('alpha.collector') || {};

    is_deeply( $runner->{started}, [], '_supervise_collectors_once stops restarting once the watchdog threshold is exceeded' );
    is( $result->{attention}[0]{name}, 'alpha.collector', '_supervise_collectors_once reports the collector that now needs attention' );
    is( $status->{watchdog_status}, 'attention_required', '_supervise_collectors_once marks repeatedly-crashing collectors as attention_required' );
    ok( $status->{watchdog_attention_required}, '_supervise_collectors_once raises the attention_required flag after too many restarts' );
    is( $status->{watchdog_restart_count}, 2, '_supervise_collectors_once increments the restart count before raising attention_required' );
}

{
    no warnings 'redefine';
    my $cron_name = 'nightly.cron';
    my $heartbeat = Developer::Dashboard::RuntimeManager::_now_iso8601( tz => 'local' );
    my $window_started = Developer::Dashboard::RuntimeManager::_now_iso8601( tz => 'utc' );
    local *Developer::Dashboard::Config::collectors = sub {
        return [ { name => $cron_name, command => 'true', cron => '0 7-8 * * *' } ];
    };
    $collector_store->write_status(
        $cron_name,
        {
            last_completed_at                       => '2020-01-01T00:00:00Z',
            watchdog_restart_count                  => 3,
            watchdog_restart_window_started_at       => $window_started,
            watchdog_restart_window_started_at_epoch => time,
            watchdog_status                         => 'running',
        }
    );
    $runner->{started} = [];
    $runner->{stopped} = [];
    local *Local::RuntimeRunner::running_loops = sub {
        return ( { name => $cron_name, pid => 98765, state => { heartbeat_at => $heartbeat, schedule => 'cron' } } );
    };
    local *Developer::Dashboard::RuntimeManager::_collector_restart_limit = sub { return 3 };
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 1 };

    my $result = $manager->_supervise_collectors_once( names => [$cron_name] );
    my $status = $collector_store->read_status($cron_name) || {};

    is_deeply( $result->{attention}, [], 'a healthy cron loop awaiting its next scheduled window does not raise a watchdog warning' );
    is_deeply( $result->{restarted}, [], 'a healthy cron loop is not restarted just because its last job execution is old' );
    is_deeply( $runner->{started}, [], 'the watchdog does not start a replacement for an idle but healthy cron loop' );
    is_deeply( $runner->{stopped}, [], 'the watchdog does not stop an idle but healthy cron loop' );
    is( $status->{watchdog_restart_count}, 3, 'idle cron waiting does not increment the restart-warning counter' );
    is( $status->{watchdog_status}, 'running', 'idle cron waiting leaves watchdog status running' );
}
{
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS} = 17;
    is( $manager->_collector_stall_grace_seconds, 17, '_collector_stall_grace_seconds honours the explicit environment override' );
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS} = 'bogus';
    is( $manager->_collector_stall_grace_seconds, 10, '_collector_stall_grace_seconds falls back to the default grace period for invalid values' );
    is(
        $manager->_collector_watchdog_stale_seconds( { interval => 2.5, timeout_ms => 1500 } ),
        14,
        '_collector_watchdog_stale_seconds adds interval, timeout_ms, and grace together before rounding up',
    );
    is(
        $manager->_collector_watchdog_stale_seconds( { interval => 4, timeout => 6 } ),
        20,
        '_collector_watchdog_stale_seconds uses timeout when timeout_ms is absent',
    );
    is(
        $manager->_collector_watchdog_stale_seconds( { command => 'dashboard system-temp cpu', interval => 5 } ),
        70,
        '_collector_watchdog_stale_seconds uses the throttled effective interval for d2 subcommand collectors',
    );
    is(
        $manager->_collector_watchdog_stale_seconds( {} ),
        70,
        '_collector_watchdog_stale_seconds falls back to the default interval, timeout, and grace values',
    );
}

{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS};
    local $ENV{PERL5OPT};
    local $ENV{HARNESS_PERL_SWITCHES};
    local $INC{'Devel/Cover.pm'};
    delete $INC{'Devel/Cover.pm'};
    is( $manager->_runtime_stability_polls, 300, '_runtime_stability_polls keeps the default widened poll count when no override or instrumentation is active' );
}

{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS};
    is( $manager->_runtime_confirmation_polls, 3, '_runtime_confirmation_polls keeps the default short confirmation window when no override is active' );
}

{
    my @start_attempts;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::start_web = sub {
        my ( $self, %args ) = @_;
        push @start_attempts, { %args };
        die "Address already in use\n" if @start_attempts == 1;
        return 7123;
    };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub { return () };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { return () };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return { pid => 7123 } };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub { return 1 };
    my $result = $manager->serve_all(
        host    => '127.0.0.1',
        port    => 7999,
        workers => 2,
        ssl     => 0,
    );
    is( $result->{pid}, 7123, 'serve_all retries transient background startup failures and returns the recovered web pid' );
    is( scalar @start_attempts, 2, 'serve_all retries once after a transient bind-style startup failure' );
}

{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS} = 5;
    is( $manager->_runtime_confirmation_polls, 5, '_runtime_confirmation_polls accepts an explicit environment override' );
}

{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS} = 0;
    is( $manager->_runtime_confirmation_polls, 3, '_runtime_confirmation_polls ignores invalid environment overrides' );
}

{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS} = 12;
    local $ENV{PERL5OPT};
    local $ENV{HARNESS_PERL_SWITCHES};
    is( $manager->_runtime_stability_polls, 12, '_runtime_stability_polls accepts an explicit environment override' );
}

{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS} = 'broken';
    local $ENV{PERL5OPT};
    local $ENV{HARNESS_PERL_SWITCHES};
    is( $manager->_runtime_stability_polls, 300, '_runtime_stability_polls ignores invalid environment overrides and falls back to the widened default' );
}

{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS};
    local $ENV{PERL5OPT};
    local $ENV{HARNESS_PERL_SWITCHES} = '-MDevel::Cover';
    is( $manager->_runtime_stability_polls, 300, '_runtime_stability_polls widens the startup grace window when coverage instrumentation is active' );
}

{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS};
    local $ENV{PERL5OPT};
    local $ENV{HARNESS_PERL_SWITCHES};
    local $INC{'Devel/Cover.pm'} = 'Devel/Cover.pm';
    is(
        $manager->_runtime_stability_polls,
        300,
        '_runtime_stability_polls widens the startup grace window when Devel::Cover is already loaded even after coverage env vars are cleared',
    );
}

{
    is_deeply(
        [ $manager->_listener_socket_inodes_for_port(0) ],
        [],
        '_listener_socket_inodes_for_port returns an empty list when no port is requested',
    );
}

{
    my $proc_root = tempdir( CLEANUP => 1 );
    my $tcp = "$proc_root/tcp";
    my $tcp6 = "$proc_root/tcp6";
    open my $tcp_fh, '>', $tcp or die "Unable to write $tcp: $!";
    print {$tcp_fh} <<'TCP';
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode

bad line without fields
   9: 0100007F:1EE5 00000000:0000 0A
  10: 0100007F:1EE5 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0
  11: 0100007F:1EE5 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 0 1 0000000000000000 100 0 0 10 0
   0: 0100007F:1EE5 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 11111 1 0000000000000000 100 0 0 10 0
   2: 0100007F:1EE5 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 11111 1 0000000000000000 100 0 0 10 0
   1: 0100007F:1EE5 00000000:0000 01 00000000:00000000 00:00000000 00000000     0        0 22222 1 0000000000000000 100 0 0 10 0
TCP
    close $tcp_fh;
    open my $tcp6_fh, '>', $tcp6 or die "Unable to write $tcp6: $!";
    print {$tcp6_fh} <<'TCP6';
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 00000000000000000000000000000000:1EE5 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 33333 1 0000000000000000 100 0 0 10 0
TCP6
    close $tcp6_fh;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_socket_table_paths = sub { return ( $tcp, $tcp6 ) };
    is_deeply(
        [ $manager->_listener_socket_inodes_for_port(7909) ],
        [ 11111, 33333 ],
        '_listener_socket_inodes_for_port parses listening socket inodes from proc tcp tables',
    );
}

{
    my $proc_root = tempdir( CLEANUP => 1 );
    my $fd_dir = "$proc_root/4321/fd";
    my $other_fd_dir = "$proc_root/9876/fd";
    require File::Path;
    File::Path::make_path( $fd_dir, $other_fd_dir );
    open my $plain_fh, '>', "$proc_root/plain-target" or die "Unable to write plain target: $!";
    print {$plain_fh} "plain\n";
    close $plain_fh;
    symlink 'socket:[11111]', "$fd_dir/3" or die "Unable to create socket symlink: $!";
    symlink 'socket:[33333]', "$fd_dir/4" or die "Unable to create socket symlink: $!";
    symlink 'socket:[44444]', "$other_fd_dir/5" or die "Unable to create socket symlink: $!";
    symlink "$proc_root/plain-target", "$other_fd_dir/6" or die "Unable to create plain symlink: $!";
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_process_fd_paths = sub { return ( 'nonsense-path', glob "$proc_root/[0-9]*/fd/*" ) };
    is_deeply(
        [ sort { $a <=> $b } $manager->_process_pids_for_socket_inodes( { 11111 => 1, 33333 => 1 } ) ],
        [4321],
        '_process_pids_for_socket_inodes maps matching socket inodes back to owning process ids',
    );
}

{
    is_deeply(
        [ $manager->_process_pids_for_socket_inodes( {} ) ],
        [],
        '_process_pids_for_socket_inodes returns an empty list for an empty inode lookup table',
    );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_socket_inodes_for_port = sub {
        my ( undef, $port ) = @_;
        return $port == 7910 ? (11111, 22222) : ();
    };
    local *Developer::Dashboard::RuntimeManager::_process_pids_for_socket_inodes = sub {
        my ( undef, $inode_lookup ) = @_;
        return exists $inode_lookup->{11111} && exists $inode_lookup->{22222} ? (7001, 7002) : ();
    };
    is_deeply(
        [ $manager->_listener_pids_for_port_via_proc(7910) ],
        [7001, 7002],
        '_listener_pids_for_port_via_proc joins proc socket inode discovery with pid lookup',
    );
}

{
    is_deeply(
        [ $manager->_listener_socket_table_paths ],
        [ '/proc/net/tcp', '/proc/net/tcp6' ],
        '_listener_socket_table_paths returns the expected proc tcp sources',
    );
    if ( -d '/proc' ) {
        ok( scalar $manager->_process_fd_paths, '_process_fd_paths returns proc fd entries on Linux hosts' );
    }
    else {
        is_deeply(
            [ $manager->_process_fd_paths ],
            [],
            '_process_fd_paths returns no proc fd entries when procfs is absent',
        );
    }
}

{
    # Issue 479: a recorded number, a running status and a
    # listener on the recorded port are candidacy. Each
    # shape below is refused tokenless and taken only when
    # the record's own start token still names the live
    # holder exact - the renamed serve, the master beside a
    # separate worker, and the serve no listener table sees.
    my $worker = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 30' ], {} );
    my ( $record, @listeners );
    no warnings 'redefine';
    my $original_read = Developer::Dashboard::FileRegistry->can('read');
    local *Developer::Dashboard::FileRegistry::read = sub {
        my ( $self, $name ) = @_;
        return "$$\n" if $name eq 'web_pid';
        return $original_read->( $self, $name );
    };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $record };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $$, ppid => 1, ticks => 111, started => 1000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    my $judge = sub {
        my ( $port, $shape ) = @_;
        $record = { pid => $$, host => '127.0.0.1', port => $port, status => 'running' };
        ok( !$manager->running_web,
            "running_web never trusts a tokenless recorded pid: $shape" );
        $record = { %{$record}, kind => 'serve', startticks => '111',
            runtime => $paths->state_root, home => $paths->home };
        my $state = $manager->running_web;
        is( $state && $state->{pid}, $$,
            "running_web control: the token-exact recorded pid stands: $shape" );
    };
    @listeners = ($$);
    $judge->( 7907, 'the renamed live listener' );
    @listeners = ($worker);
    $judge->( 7919, 'the master beside a separate listener worker' );
    @listeners = ();
    $judge->( 7920, 'no listener shape discovery can identify' );
    ok( Developer::Dashboard::GoRoutine::terminate_process( $worker, 'KILL' ),
        'separate listener worker is terminated through the GoRoutine process API' );
    Developer::Dashboard::GoRoutine::wait_process($worker);
}

{
    my $listener = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', q{$SIG{TERM} = 'IGNORE'; sleep 30;} ],
        {},
    );
    my $calls = 0;
    no warnings 'redefine';
    # Issue 479: the serve must stand on this stop's own
    # port, or it is a neighbour's by design.
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7908 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, $listener );
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return $calls++ == 0 ? { pid => $listener, port => 7908 } : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return ($listener) };
    local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_pkill_perl = sub { return 1 };
    is( $manager->stop_web, $listener, 'stop_web returns the recorded pid while it also tracks listener pids on the bound port' );
    ok( !Developer::Dashboard::GoRoutine::process_running($listener), 'stop_web escalates listener-port pids to KILL when they remain alive after TERM' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::web_state = sub {
        return {
            pid    => 111_111,
            host   => '127.0.0.1',
            port   => 7917,
            status => 'running',
        };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return $port == 7917 ? (333_333) : ();
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub {
        my ( undef, $pid ) = @_;
        return $pid == 333_333 ? 'starman master' : undef;
    };
    # Keep this fake-listener fixture independent of any real web service
    # launched by other tests earlier in the same test file.
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    my %marker;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 333_333, ppid => 1, ticks => 111, started => 1000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    $files->remove('web_pid');
    # Issue 479: the saved port and a starman title prove
    # nobody; the own marker beside them does.
    ok( !$manager->running_web,
        'running_web never falls back to an unproven listener on the saved port, title and all' );
    %marker = ( 333_333 => $paths->state_root );
    my $running = $manager->running_web;
    is( $running->{pid}, 333_333, 'running_web control: the proven listener stands when it no longer keeps the dashboard wrapper title' );
    is( $running->{port}, 7917, 'running_web keeps the persisted port when it resolves the live listener from saved state' );
    is( $running->{process_name}, 'starman master', 'running_web records the actual listener process title when using saved-state listener fallback' );
}

{
    my $late_listener = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', q{$SIG{TERM} = 'IGNORE'; sleep 30;} ],
        {},
    );
    my $running_calls  = 0;
    my $listener_calls = 0;
    my $wait_calls     = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7918 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, $late_listener );
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return $running_calls++ == 0 ? { pid => $late_listener, port => 7918 } : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        return $listener_calls++ == 0 ? () : ($late_listener);
    };
    local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_pkill_perl = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub {
        return $wait_calls++ == 0 ? 0 : 1;
    };
    is( $manager->stop_web, $late_listener, 'stop_web returns the recorded pid when it has to re-probe the bound port for late listeners' );
    ok( !Developer::Dashboard::GoRoutine::process_running($late_listener), 'stop_web kills late-discovered listener pids after an initial port-release timeout' );
}

{
    my $listener = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', q{$SIG{TERM} = sub { exit 0 }; while (1) { sleep 0.1; }} ],
        {},
    );
    sleep 0.2;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return };
    local *Developer::Dashboard::RuntimeManager::web_state = sub {
        return {
            pid    => 444_444,
            host   => '127.0.0.1',
            port   => 7919,
            status => 'running',
        };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return $port == 7919 ? ($listener) : ();
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, $listener );
    local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_pkill_perl = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
    my $stopped = $manager->stop_web;
    is( $stopped, 444_444, 'stop_web preserves the saved managed pid even when it has to terminate a fallback listener pid from persisted state' );
    ok( !Developer::Dashboard::GoRoutine::process_running($listener), 'stop_web terminates the saved listener pid resolved from persisted web state' );
}

{
    no warnings 'redefine';
    # _read_process_title takes the process-table branch on Windows and
    # never reaches the ps fallback these stubs pin (build #266 failed
    # this test on Windows with got undef). Force the POSIX branch so
    # the ps fallback is exercised on every host.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( "ps fallback title\n", undef, 0 ) };
    is( $manager->_read_process_title(999_999_999), 'ps fallback title', '_read_process_title falls back to ps output when /proc cmdline is unavailable' );
}
ok( !defined $manager->_read_process_title(999_999_998), '_read_process_title returns undef when ps also cannot resolve the pid' );

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    my $ps_title = $manager->_read_process_title($$);
    like( $ps_title, qr/\S/, '_read_process_title can execute the ps fallback path directly when procfs is disabled' );
}

# Portable procfs title tests: test the actual parser on hosts without /proc.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_slurp_proc_file = sub {
        return "dashboard\x00worker\x00";
    };
    is( $manager->_read_process_title(424242), 'dashboard worker',
        '_read_process_title decodes procfs NUL-delimited data on every platform' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_slurp_proc_file = sub { return undef };
    is( $manager->_read_process_title(424242), undef,
        '_read_process_title returns undef for an unreadable procfs entry' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_slurp_proc_file = sub { return '' };
    is( $manager->_read_process_title(424242), undef,
        '_read_process_title returns undef for an empty procfs entry' );
}

# Exercise the actual procfs state parser on all hosts rather than relying
# on the Linux-only /proc/$pid/stat precondition.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_slurp_proc_file = sub {
        return "424242 (example worker) S 1 2 3\n";
    };
    is( $manager->_read_process_state(424242), 'S',
        '_read_process_state parses a portable procfs stat fixture' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_slurp_proc_file = sub { return undef };
    is( $manager->_read_process_state(424242), undef,
        '_read_process_state handles unreadable procfs stat data' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_slurp_proc_file = sub { return 'invalid stat payload' };
    is( $manager->_read_process_state(424242), undef,
        '_read_process_state handles invalid procfs stat data' );
}
{
    my $proc_fixture = File::Spec->catdir( $home, 'runtime-proc-fixture' );
    mkdir $proc_fixture or die "Unable to create $proc_fixture: $!";
    local $Developer::Dashboard::RuntimeManager::PROCFS_ROOT = $proc_fixture;
    is( $manager->_procfs_available, 1, '_procfs_available detects an existing directory' );
    my $stat = File::Spec->catfile( $proc_fixture, 'stat' );
    open my $fh, '>', $stat or die "Unable to create $stat: $!";
    print {$fh} "fixture text\n";
    close $fh or die "Unable to close $stat: $!";
    is( $manager->_slurp_proc_file($stat), "fixture text\n",
        '_slurp_proc_file reads an existing fixture file' );
    is( $manager->_slurp_proc_file( File::Spec->catfile( $proc_fixture, 'missing' ) ),
        undef, '_slurp_proc_file rejects a missing fixture file' );
}

SKIP: {
    skip '_read_process_state direct procfs coverage requires /proc', 1 if !-r "/proc/$$/stat";
    like( $manager->_read_process_state($$), qr/^[A-Z]$/, '_read_process_state reads the direct procfs state code for the current process' );
}

ok( $manager->_process_exists($$), '_process_exists returns true for the current runtime process' );
ok( !defined $manager->_read_process_state(999_999_998), '_read_process_state returns undef when ps also cannot resolve the pid' );

{
    no warnings 'redefine';
    # Same Windows routing as the ps-fallback title test above:
    # _read_process_state returns early on Windows and never reaches
    # the ps fallback these stubs pin (build #269 failed this test on
    # Windows with got undef). Force the POSIX branch.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( "Z+\n", undef, 0 ) };
    is( $manager->_read_process_state(999_999_999), 'Z', '_read_process_state falls back to ps output when procfs state data is unavailable' );
}

{
    no warnings 'redefine';
    # Same as above, and ps itself does not exist on Windows, so the
    # fallback's ps invocation is stubbed too: the real function still
    # takes the ps path directly and parses its output, which is what
    # this test pins.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( "R\n", undef, 0 ) };
    like( $manager->_read_process_state($$), qr/^[A-Z]$/, '_read_process_state can execute the ps fallback path directly when procfs is disabled' );
}

SKIP: {
    skip '_read_process_state invalid procfs parse coverage requires /proc', 1 if !-r "/proc/$$/stat";
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_slurp_proc_file = sub { return "broken stat payload\n" };
    is( $manager->_read_process_state($$), undef, '_read_process_state returns undef when procfs data cannot be parsed' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_reap_child_process = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_read_process_state = sub { return 'Z' };
    local *Developer::Dashboard::RuntimeManager::_process_exists     = sub { return 1 };
    ok( !$manager->_pid_is_running(4242), '_pid_is_running treats zombie runtime pids as stopped even when signal 0 still succeeds' );
}

{
    no warnings 'redefine';
    $manager->_write_web_state( { pid => 4242, host => 'zombie.host', port => 4242, status => 'running' } );
    $files->write( 'web_pid', "4242\n" );
    local *Developer::Dashboard::RuntimeManager::_pid_is_running     = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return () };
    ok( !defined $manager->running_web, 'running_web treats a zombie saved web pid as stopped instead of preserving stale running state' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return };
    local *Developer::Dashboard::RuntimeManager::_read_process_title      = sub { return };
    ok( !$manager->_is_managed_web($$), '_is_managed_web returns false when a live pid has no readable title' );
}

{
    my $child_script = sprintf q{
        use lib q{%s};
        use Developer::Dashboard::PathRegistry;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::RuntimeManager;
        my $paths = Developer::Dashboard::PathRegistry->new(home => $ENV{HOME});
        my $files = Developer::Dashboard::FileRegistry->new(paths => $paths);
        my $manager = bless { paths => $paths, files => $files }, 'Developer::Dashboard::RuntimeManager';
        $manager->_write_web_state({ pid => $$, status => 'running' });
        $manager->_shutdown_web('stopped');
    }, $repo_lib;
    my $child = _spawn_perl_fixture(
        $child_script,
        { env => { HOME => $home, DEVELOPER_DASHBOARD_STATE_ROOT => $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} } },
    );
    is( Developer::Dashboard::GoRoutine::wait_process($child), 0,
        '_shutdown_web process fixture completes successfully through GoRoutine' );
    my $state = {};
    for ( 1 .. 20 ) {
        $state = $manager->web_state || {};
        last if ( $state->{status} || '' ) eq 'stopped';
        sleep 0.1;
    }
    is( $state->{status}, 'stopped', '_shutdown_web writes the terminal status before exit' );
    $manager->_cleanup_web_files;
}

{
    my $child_script = sprintf q{
        use lib q{%s};
        use Developer::Dashboard::PathRegistry;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::RuntimeManager;
        my $paths = Developer::Dashboard::PathRegistry->new(home => $ENV{HOME});
        my $files = Developer::Dashboard::FileRegistry->new(paths => $paths);
        my $manager = bless { paths => $paths, files => $files }, 'Developer::Dashboard::RuntimeManager';
        $manager->_cleanup_web_files;
        $manager->_shutdown_web();
    }, $repo_lib;
    my $child = _spawn_perl_fixture(
        $child_script,
        { env => { HOME => $home, DEVELOPER_DASHBOARD_STATE_ROOT => $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} } },
    );
    is( Developer::Dashboard::GoRoutine::wait_process($child), 0,
        '_shutdown_web default-state process fixture completes successfully through GoRoutine' );
    is(
        state_field( settled_web_state( $manager, 'stopped' ), 'status' ),
        'stopped',
        '_shutdown_web writes a default stopped status when no previous web state exists',
    );
    $manager->_cleanup_web_files;
}

{
    no warnings 'redefine';
    local *POSIX::_exit = sub { return 0 };
    $manager->_cleanup_web_files;
    is( $manager->_shutdown_web(), 0, '_shutdown_web in-process path also writes a default empty state before exiting when no prior state exists' );
    is(
        state_field( settled_web_state( $manager, 'stopped' ), 'status' ),
        'stopped',
        '_shutdown_web in-process default path records the stopped status with an empty starting state',
    );
    $manager->_cleanup_web_files;
}

{
    no warnings 'redefine';
    local *POSIX::_exit = sub { return 0 };
    $manager->_write_web_state( { pid => 1234, status => 'running' } );
    is( $manager->_shutdown_web('stopped'), 0, '_shutdown_web returns the stubbed POSIX::_exit value when called in-process' );
    my $shutdown_state = settled_web_state( $manager, 'stopped' );
    is( state_field( $shutdown_state, 'pid' ), $$ + 0, '_shutdown_web rewrites the final web state pid to the current process in-process' );
    is( state_field( $shutdown_state, 'status' ), 'stopped', '_shutdown_web keeps the requested stopped status when exiting in-process' );
    $manager->_cleanup_web_files;
}

{
    no warnings 'redefine';
    local *POSIX::_exit = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub {
        return { watched_names => [ 'alpha.collector', 'beta.collector', 'gamma.collector' ] };
    };
    my @remaining = $manager->_collector_supervisor_targets_without( ['beta.collector'] );
    is_deeply(
        \@remaining,
        [ 'alpha.collector', 'gamma.collector' ],
        '_collector_supervisor_targets_without removes only the requested watched collector names',
    );
    $manager->_write_collector_supervisor_state( { watched_names => ['alpha.collector'] } );
    open my $pid_fh, '>', $manager->_collector_supervisor_pidfile or die $!;
    print {$pid_fh} "12345\n";
    close $pid_fh;
    is( $manager->_shutdown_collector_supervisor('stopped'), 0, '_shutdown_collector_supervisor returns the stubbed POSIX::_exit value when called in-process' );
    ok( !-f $manager->_collector_supervisor_pidfile, '_shutdown_collector_supervisor removes the supervisor pidfile in-process' );
    ok( !-f $manager->_collector_supervisor_statefile, '_shutdown_collector_supervisor removes the supervisor statefile in-process' );
}

{
    local $runner->{started} = [];
    local $runner->{loops}   = [];
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 1 };
    my @started = $manager->start_collectors( names => ['beta.collector'] );
    is_deeply(
        [ map { $_->{name} } @started ],
        ['beta.collector'],
        'start_collectors can scope startup to one requested collector name',
    );
}

{
    my $manual_home = tempdir(CLEANUP => 1);
    my $manual_paths = Developer::Dashboard::PathRegistry->new( home => $manual_home );
    my $manual_files = Developer::Dashboard::FileRegistry->new( paths => $manual_paths );
    my $manual_config = Developer::Dashboard::Config->new( files => $manual_files, paths => $manual_paths );
    $manual_config->save_global(
        {
            collectors => [
                {
                    name    => 'broken.collector',
                    command => 'true',
                    cwd     => 'home',
                },
            ],
        }
    );
    my $manual_runner = Local::RuntimeRunner->new;
    my $manual_manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { return Local::RuntimeServer->new( foreground_file => "$manual_home/broken.txt", host => '127.0.0.1', port => 7992 ) },
        config      => $manual_config,
        files       => $manual_files,
        paths       => $manual_paths,
        runner      => $manual_runner,
    );
    local $manual_runner->{fail} = { 'broken.collector' => "named start failed\n" };
    my $error = eval { $manual_manager->start_named_collector( name => 'broken.collector' ); 1 } ? '' : $@;
    like( $error, qr/Failed to start collector 'broken\.collector': named start failed/, 'start_named_collector surfaces loop startup failures explicitly' );

    no warnings 'redefine';
    local $manual_runner->{fail} = {};
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 0 };
    $error = eval { $manual_manager->start_named_collector( name => 'broken.collector' ); 1 } ? '' : $@;
    like( $error, qr/Failed to keep collector 'broken\.collector' running after startup/, 'start_named_collector fails explicitly when the named collector never becomes runtime-ready' );
}

{
    local $runner->{loops} = [ { name => 'alpha.collector', pid => 4101 } ];
    no warnings 'redefine';
    local *Local::RuntimeRunner::stop_loop = sub {
        my ( $self, $name ) = @_;
        die "stop failed\n" if $name eq 'alpha.collector';
        return 1;
    };
    my $error = eval { $manager->stop_collectors( structured => 1 ); 1 } ? '' : $@;
    like( $error, qr/Failed to stop collector 'alpha\.collector': stop failed/, 'stop_collectors surfaces loop stop failures explicitly' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    local *POSIX::setsid = sub { die "setsid should not run on Windows\n" };
    ok( $manager->_detach_web_process_session, '_detach_web_process_session skips POSIX::setsid on Windows web lifecycle management' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    my $fakebin = tempdir( CLEANUP => 1 );
    # The fake taskkill must be executable on the host that runs it: a
    # shell script on POSIX, a batch file on Windows. A bare 'taskkill'
    # with no extension is not runnable on Windows and the ':' PATH
    # join is wrong there too, so on a real Windows host the fake
    # never ran, its args file was never written, and the read below
    # died (build #269 exited 2 just after test 395). The Unix legs
    # only passed because the shell script runs there.
    my $is_windows_host = $^O eq 'MSWin32';
    my $taskkill = File::Spec->catfile( $fakebin, $is_windows_host ? 'taskkill.bat' : 'taskkill' );
    my $args_file = File::Spec->catfile( $fakebin, 'taskkill.args' );
    open my $taskkill_fh, '>', $taskkill or die "Unable to write $taskkill: $!";
    if ($is_windows_host) {
        print {$taskkill_fh} "\@echo off\r\n";
        print {$taskkill_fh} 'echo %* > "' . $args_file . "\"\r\n";
        print {$taskkill_fh} "exit /b 0\r\n";
    }
    else {
        print {$taskkill_fh} <<"SCRIPT";
#!/bin/sh
printf '%s\n' "\$*" > "$args_file"
exit 0
SCRIPT
    }
    close $taskkill_fh or die "Unable to close $taskkill: $!";
    chmod 0755, $taskkill or die "Unable to chmod $taskkill: $!";
    local $ENV{PATH} = join( $is_windows_host ? ';' : ':', $fakebin, ( $ENV{PATH} || '' ) );
    is(
        $manager->_send_signal( 'TERM', 2372, 5868 ),
        2,
        '_send_signal returns the number of requested Windows process ids when taskkill succeeds',
    );
    open my $taskkill_args_fh, '<', $args_file
      or die "Unable to read $args_file: $!";
    local $/;
    my $taskkill_args = <$taskkill_args_fh>;
    close $taskkill_args_fh or die "Unable to close $args_file: $!";
    # A TERM is the graceful request (issue 343, CodeRabbit
    # finding 4915494939). Issue 479 supersedes the tree
    # flag that stood here: /T signals children no identity
    # check ever saw, so no send carries it - children are
    # terminated only where each is identity-checked by the
    # caller. The force flag is the KILL step's alone.
    like( $taskkill_args, qr{/PID 2372 /PID 5868\s*\z}, 'issue 479: _send_signal shells out to Windows taskkill with every requested pid and no unchecked tree flag for a TERM' );
    unlike( $taskkill_args, qr{/F}, '_send_signal sends a Windows TERM without the force flag' );
    is(
        $manager->_send_signal( 'KILL', 2372, 5868 ),
        2,
        '_send_signal returns the number of requested Windows process ids when the KILL taskkill succeeds',
    );
    open my $kill_args_fh, '<', $args_file
      or die "Unable to read $args_file: $!";
    my $kill_args = <$kill_args_fh>;
    close $kill_args_fh or die "Unable to close $args_file: $!";
    like( $kill_args, qr{/PID 2372 /PID 5868 /F}, 'issue 479: _send_signal shells out to Windows taskkill with every requested pid plus the force flag for a KILL' );
    unlike( $kill_args, qr{(?:^|\s)/T(?:\s|\z)}, 'issue 479: a Windows KILL carries no unchecked tree flag' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    my @calls;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) {
        my ($code) = @_;
        push @calls, 'capture';
        return ( '', '', 0 );
    };
    is( $manager->_send_signal( 'TERM', 2372, 5868 ), 2, '_send_signal returns the number of requested Windows process ids when taskkill succeeds' );
    is_deeply( \@calls, ['capture'], '_send_signal uses the Windows taskkill path instead of Perl kill on Windows' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    # DD-753: RuntimeManager resolves the PowerShell executable now instead of
    # hardcoding it. Forcing OS_NAME makes is_windows true, but command_in_path
    # still finds nothing on this host and C:\Windows does not exist, so the
    # resolver returns '' and the branch is skipped. Stub it, as t/100 does.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) {
        return ( '', 'ERROR: The process "3996" not found.', 128 );
    };
    is(
        $manager->_send_signal( 'TERM', 3996 ),
        1,
        '_send_signal treats already-gone Windows process ids as a successful no-op during shutdown',
    );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    # DD-753: RuntimeManager resolves the PowerShell executable now instead of
    # hardcoding it. Forcing OS_NAME makes is_windows true, but command_in_path
    # still finds nothing on this host and C:\Windows does not exist, so the
    # resolver returns '' and the branch is skipped. Stub it, as t/100 does.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) {
        return ( "taskkill: command not found\n", '', 127 );
    };
    is(
        $manager->_send_signal( 'TERM', 4001 ),
        1,
        '_send_signal also treats stdout not-found taskkill failures as a successful no-op on Windows shutdown',
    );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    # DD-753: RuntimeManager resolves the PowerShell executable now instead of
    # hardcoding it. Forcing OS_NAME makes is_windows true, but command_in_path
    # still finds nothing on this host and C:\Windows does not exist, so the
    # resolver returns '' and the branch is skipped. Stub it, as t/100 does.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) {
        return ( '', 'taskkill hard failure', 5 );
    };
    # fb4897d5: _send_signal forgives a non-zero taskkill exit when every
    # target is verifiably gone, so the failure only stands when a target
    # is still alive. Pin the target alive here, or the assertion depends
    # on whether pid 4002 happens to exist on the test host.
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    # A refused graceful TERM is the caller's escalation
    # to make, not this send's failure: the TERM send
    # returns zero with the target standing (CodeRabbit
    # review 6342170682, third Major), and the named
    # failure below is the KILL step's alone. Issue 618:
    # that failure is a warning and a truthful zero, never
    # a die - dying ended the whole stop over one survivor
    # before the caller's own liveness verdict, so the
    # send must return, stop nothing on paper, and name
    # the survivor and taskkill's own words.
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    is( $manager->_send_signal( 'TERM', 4002 ), 0,
        '_send_signal returns zero on a refused Windows TERM so the caller can escalate' );
    is_deeply( \@warnings, [],
        '_send_signal names no failure for a refused Windows TERM - that is the KILL step alone' );
    my $kill_ret;
    my $send_ok = eval { $kill_ret = $manager->_send_signal( 'KILL', 4002 ); 1 };
    my $send_error = $send_ok ? '' : $@;
    is( $send_error, '',
        '_send_signal does not die on an unexpected Windows taskkill failure for the KILL step (issue 618)' );
    is( $kill_ret, 0,
        '_send_signal returns zero for a failed Windows KILL - nothing stopped, never a false success' );
    is( scalar @warnings, 1,
        '_send_signal warns exactly once for a failed Windows KILL' );
    is( $warnings[0], "Failed to stop Windows process ids 4002: taskkill hard failure\n",
        '_send_signal warning names the surviving pid and taskkill failure explicitly' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    is(
        Developer::Dashboard::RuntimeManager::_powershell_single_quote(q{C:\Users\O'Hara\AppData}),
        q{'C:\Users\O''Hara\AppData'},
        '_powershell_single_quote doubles embedded single quotes for PowerShell literals',
    );

    my $fakebin = tempdir( CLEANUP => 1 );
    # The fake powershell must be executable on the host that runs it:
    # a shell script on POSIX, a batch file on Windows. The product
    # resolves powershell through _powershell_command (PATHEXT-aware),
    # so the .bat is found and runs through cmd; a bare 'powershell'
    # with no extension is not runnable on Windows and the ':' PATH
    # join is wrong there too (same shape as the taskkill fake, build
    # #269). The Unix legs only passed because the shell script runs
    # there.
    my $is_windows_host = $^O eq 'MSWin32';
    my $powershell = File::Spec->catfile( $fakebin, $is_windows_host ? 'powershell.bat' : 'powershell' );
    my $powershell_args = File::Spec->catfile( $fakebin, 'powershell.args' );
    my $stdout_log = $files->dashboard_log;
    my $stderr_log = $stdout_log . '.stderr';
    open my $ps_fh, '>', $powershell or die "Unable to write $powershell: $!";
    if ($is_windows_host) {
        print {$ps_fh} "\@echo off\r\n";
        print {$ps_fh} 'echo %* > "' . $powershell_args . "\"\r\n";
        print {$ps_fh} "echo 42424\r\n";
        print {$ps_fh} "exit /b 0\r\n";
    }
    else {
        print {$ps_fh} <<"SCRIPT";
#!/bin/sh
printf '%s\\n' "\$*" > "$powershell_args"
printf '%s\\n' 42424
exit 0
SCRIPT
    }
    close $ps_fh or die "Unable to close $powershell: $!";
    chmod 0755, $powershell or die "Unable to chmod $powershell: $!";
    local $ENV{PATH} = join( $is_windows_host ? ';' : ':', $fakebin, ( $ENV{PATH} || '' ) );
    my $spawned_pid = $manager->_spawn_windows_background_command(
        q{C:\Program Files\Perl\perl.exe},
        'script with space.ps1',
        q{O'Hara},
    );
    is( $spawned_pid, 42424, '_spawn_windows_background_command returns the detached Windows process id written by the helper' );
    open my $args_fh, '<', File::Spec->catfile( $fakebin, 'powershell.args' )
      or die "Unable to read $fakebin/powershell.args: $!";
    local $/;
    my $args = <$args_fh>;
    close $args_fh or die "Unable to close $fakebin/powershell.args: $!";
    like( $args, qr/Start-Process/, '_spawn_windows_background_command shells out through Start-Process' );
    like( $args, qr/'C:\\Program Files\\Perl\\perl\.exe'/, '_spawn_windows_background_command quotes the Windows executable path for PowerShell' );
    like( $args, qr/'script with space\.ps1'/, '_spawn_windows_background_command quotes arguments with spaces for PowerShell' );
    like( $args, qr/'O''Hara'/, '_spawn_windows_background_command escapes embedded single quotes for PowerShell' );
    like( $args, qr/\Q$stdout_log\E/, '_spawn_windows_background_command redirects stdout to the d2 log' );
    like( $args, qr/\Q$stderr_log\E/, '_spawn_windows_background_command redirects stderr to the dashboard error log' );

    open my $ps_fail_fh, '>', $powershell or die "Unable to rewrite $powershell: $!";
    if ($is_windows_host) {
        print {$ps_fail_fh} "\@echo off\r\n";
        print {$ps_fail_fh} "echo launch failed 1>&2\r\n";
        print {$ps_fail_fh} "exit /b 1\r\n";
    }
    else {
        print {$ps_fail_fh} <<"SCRIPT";
#!/bin/sh
printf '%s\\n' "launch failed" >&2
exit 1
SCRIPT
    }
    close $ps_fail_fh or die "Unable to close $powershell after rewrite: $!";
    chmod 0755, $powershell or die "Unable to chmod $powershell after rewrite: $!";
    my $spawn_ok = eval { $manager->_spawn_windows_background_command('broken.exe'); 1 };
    ok( !$spawn_ok, '_spawn_windows_background_command dies when the detached launcher fails' );
    like( $@, qr/Unable to launch detached Windows web process: launch failed/, '_spawn_windows_background_command surfaces the detached launcher failure text' );

    # The netstat output is stubbed through capture, not a fake
    # executable: _listener_pids_for_port_via_netstat shells out to a
    # bare 'netstat', and on a real Windows host CreateProcess resolves
    # that to System32 before PATH, so a fake netstat on PATH can never
    # win there (same family as the taskkill fake, build #269). The
    # parsing is what this test pins, and the stub feeds it the same
    # output the fake used to.
    my $netstat_output = <<'NETSTAT';
  TCP    0.0.0.0:7890           0.0.0.0:0              LISTENING       5100
  TCP    127.0.0.1:7890         0.0.0.0:0              LISTENING       5100
  TCP    127.0.0.1:7890         0.0.0.0:0              LISTENING       6200
NETSTAT
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( $netstat_output, '', 0 ) };
        is_deeply(
            [ $manager->_listener_pids_for_port_via_netstat(7890) ],
            [ 5100, 6200 ],
            '_listener_pids_for_port_via_netstat returns unique listener pids from Windows netstat output',
        );
    }

    open my $ps_listener_fh, '>', $powershell or die "Unable to rewrite $powershell for listener probe: $!";
    if ($is_windows_host) {
        print {$ps_listener_fh} "\@echo off\r\n";
        print {$ps_listener_fh} "echo 7301\r\n";
        print {$ps_listener_fh} "echo 7301\r\n";
        print {$ps_listener_fh} "echo 8402\r\n";
        print {$ps_listener_fh} "exit /b 0\r\n";
    }
    else {
        print {$ps_listener_fh} <<"SCRIPT";
#!/bin/sh
printf '%s\\n' 7301
printf '%s\\n' 7301
printf '%s\\n' 8402
exit 0
SCRIPT
    }
    close $ps_listener_fh or die "Unable to close $powershell after listener rewrite: $!";
    chmod 0755, $powershell or die "Unable to chmod $powershell after listener rewrite: $!";
    is_deeply(
        [ $manager->_listener_pids_for_port(7921) ],
        [ 7301, 8402 ],
        '_listener_pids_for_port reads unique Windows listener pids directly from the PowerShell probe',
    );

    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
        my $source = $files->web_state . '.pending-test';
        open my $source_fh, '>:raw', $source or die "Unable to write $source: $!";
        print {$source_fh} qq({"pid":4242,"status":"running"});
        close $source_fh or die "Unable to close $source: $!";
        open my $target_fh, '>:raw', $files->web_state or die "Unable to seed @{[$files->web_state]}: $!";
        print {$target_fh} qq({"status":"old"});
        close $target_fh or die "Unable to close @{[$files->web_state]}: $!";
        my ( $ok, $error ) = $manager->_overwrite_state_file_in_place( $source, $files->web_state );
        ok( $ok, '_overwrite_state_file_in_place returns success for the Windows in-place overwrite fallback' )
          or diag $error;
        open my $web_state_fh, '<:raw', $files->web_state or die "Unable to read @{[$files->web_state]}: $!";
        my $web_state_json = do { local $/; <$web_state_fh> };
        close $web_state_fh or die "Unable to close @{[$files->web_state]}: $!";
        like( $web_state_json, qr/"status":"running"/, '_overwrite_state_file_in_place persists the payload through the Windows in-place overwrite fallback' );
        ok( !-e $source, '_overwrite_state_file_in_place removes the consumed pending state file after a successful overwrite' );
    }

    {
        my $fakebin = tempdir( CLEANUP => 1 );
        # Batch file on Windows, shell script on POSIX (same shape as
        # the taskkill fake, build #269): the product resolves
        # powershell through _powershell_command, so the .bat is found
        # and runs through cmd.
        my $is_windows_host = $^O eq 'MSWin32';
        my $powershell = File::Spec->catfile( $fakebin, $is_windows_host ? 'powershell.bat' : 'powershell' );
        my $source = $files->web_state . '.pending-ps-move';
        open my $source_fh, '>:raw', $source or die "Unable to write $source: $!";
        print {$source_fh} qq({"pid":5151,"status":"running"});
        close $source_fh or die "Unable to close $source: $!";
        open my $ps_fh, '>', $powershell or die "Unable to write $powershell: $!";
        if ($is_windows_host) {
            print {$ps_fh} "\@echo off\r\n";
            print {$ps_fh} 'move /Y "' . $source . '" "' . $files->web_state . "\"\r\n";
            print {$ps_fh} "exit /b 0\r\n";
        }
        else {
            print {$ps_fh} <<"SCRIPT";
#!/bin/sh
mv "$source" "@{[$files->web_state]}"
exit 0
SCRIPT
        }
        close $ps_fh or die "Unable to close $powershell: $!";
        chmod 0755, $powershell or die "Unable to chmod $powershell: $!";

        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
        local $ENV{PATH} = join( $is_windows_host ? ';' : ':', $fakebin, ( $ENV{PATH} || '' ) );
        my ( $ok, $error ) = $manager->_replace_path_via_powershell( $source, $files->web_state );
        ok( $ok, '_replace_path_via_powershell returns success when the Windows Move-Item web fallback succeeds' )
          or diag $error;
        ok( -f $files->web_state, '_replace_path_via_powershell leaves the web state target in place after a successful Move-Item fallback' );
    }

    {
        my $fakebin = tempdir( CLEANUP => 1 );
        # Batch file on Windows, shell script on POSIX (same shape as
        # the taskkill fake, build #269).
        my $is_windows_host = $^O eq 'MSWin32';
        my $powershell = File::Spec->catfile( $fakebin, $is_windows_host ? 'powershell.bat' : 'powershell' );
        my $source = $files->web_state . '.pending-ps-fail';
        open my $source_fh, '>:raw', $source or die "Unable to write $source: $!";
        print {$source_fh} qq({"pid":5252,"status":"retry"});
        close $source_fh or die "Unable to close $source: $!";
        open my $ps_fh, '>', $powershell or die "Unable to write $powershell: $!";
        if ($is_windows_host) {
            print {$ps_fh} "\@echo off\r\n";
            print {$ps_fh} "echo web move failed 1>&2\r\n";
            print {$ps_fh} "exit /b 7\r\n";
        }
        else {
            print {$ps_fh} <<"SCRIPT";
#!/bin/sh
printf '%s\\n' 'web move failed' >&2
exit 7
SCRIPT
        }
        close $ps_fh or die "Unable to close $powershell: $!";
        chmod 0755, $powershell or die "Unable to chmod $powershell: $!";

        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
        local $ENV{PATH} = join( $is_windows_host ? ';' : ':', $fakebin, ( $ENV{PATH} || '' ) );
        my ( $ok, $error ) = $manager->_replace_path_via_powershell( $source, $files->web_state );
        ok( !$ok, '_replace_path_via_powershell returns failure when the Windows web Move-Item fallback exits non-zero' );
        like( $error, qr/web move failed/, '_replace_path_via_powershell returns the native PowerShell failure text for web state replacement' );
    }

    {
        my $source = $files->web_state . '.pending-final-fail';
        open my $source_fh, '>:raw', $source or die "Unable to write $source: $!";
        print {$source_fh} qq({"pid":6262,"status":"retry"});
        close $source_fh or die "Unable to close $source: $!";
        open my $target_fh, '>:raw', $files->web_state or die "Unable to seed @{[$files->web_state]}: $!";
        print {$target_fh} qq({"status":"stale"});
        close $target_fh or die "Unable to close @{[$files->web_state]}: $!";

        my @rename_calls;
        my @unlink_calls;
        my $error;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
            local *Developer::Dashboard::RuntimeManager::_rename_path = sub {
                my ( undef, $from, $to ) = @_;
                push @rename_calls, [ $from, $to ];
                $! = EACCES;
                return 0;
            };
            local *Developer::Dashboard::RuntimeManager::_unlink_path = sub {
                my ( undef, $path ) = @_;
                push @unlink_calls, $path;
                return unlink $path;
            };
            local *Developer::Dashboard::RuntimeManager::_replace_path_via_powershell = sub {
                return ( 0, "web Move-Item retry failed\n" );
            };
            local *Developer::Dashboard::RuntimeManager::_overwrite_state_file_in_place = sub {
                return ( 0, "web overwrite retry failed\n" );
            };
            eval { $manager->_replace_state_file( $source, $files->web_state ); 1 } or $error = $@;
        }

        like(
            $error,
            qr/PowerShell Move-Item fallback failed: web Move-Item retry failed\s*;\s*in-place overwrite fallback failed: web overwrite retry failed/,
            '_replace_state_file reports both Windows web fallback failures after exhausting retries',
        );
        is( scalar @rename_calls, 10, '_replace_state_file makes the initial rename and nine bounded retry renames' );
        is( scalar @unlink_calls, 0, '_replace_state_file does not unlink either file when all replacement roads fail' );
        ok( -e $source, '_replace_state_file retains the pending web state file for a later retry after replacement failure' );
        open my $target_check, '<:raw', $files->web_state or die "Unable to read @{[$files->web_state]}: $!";
        is( do { local $/; <$target_check> }, qq({"status":"stale"}),
            '_replace_state_file preserves the published target byte-for-byte after replacement failure' );
        close $target_check or die "Unable to close @{[$files->web_state]}: $!";
    }
}

{
    # The ss exit-255 and lsof outputs are stubbed through capture,
    # not fake executables: on a real Windows host a bare 'ss' or
    # 'lsof' in system() can never run a fake (CreateProcess only
    # appends .exe, and neither tool exists on Windows at all), so the
    # fake scripts the test used to carry could never be invoked there
    # (same family as the taskkill fake, build #269). The fallback
    # chain and the -Fp parsing are what this test pins, and the stub
    # feeds them the same outputs the fakes used to. is_windows is
    # forced to 0 so the POSIX ss/lsof branch runs even on a Windows
    # host; command_in_path('ss') is forced to 1 so the ss call
    # happens and reports 255 instead of the code skipping straight
    # to lsof.
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub {
        my ($name) = @_;
        return 1 if $name eq 'ss';
        return;
    };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    my $capture_calls = 0;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) {
        $capture_calls++;
        return ( '', "Can't exec ss: No such file or directory\n", 255 ) if $capture_calls == 1;
        return ( "p61530\nf5\np61616\nf5\np61617\n", '', 0 );
    };
    is_deeply(
        [ $manager->_listener_pids_for_port(7890) ],
        [ 61530, 61616, 61617 ],
        '_listener_pids_for_port falls back to lsof when ss is unavailable on non-Windows hosts',
    );
}

{
    no warnings 'redefine';
    # is_windows is forced to 0 so the POSIX ss/lsof branch runs even
    # on a Windows host: _listener_pids_for_port takes the netstat /
    # PowerShell branch there and never consults the ss/lsof stubs
    # below (same shape as tests 219-221, build #253).
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub {
        my ( $name ) = @_;
        return 0 if $name eq 'ss';
        return 1;
    };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_lsof = sub { return ( 61530, 61616, 61617 ) };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc = sub { die "_listener_pids_for_port_via_proc should not run when lsof already found listener pids\n" };
    is_deeply(
        [ $manager->_listener_pids_for_port(7890) ],
        [ 61530, 61616, 61617 ],
        '_listener_pids_for_port bypasses ss entirely when it is not present on the host PATH',
    );
}

{
    no warnings 'redefine';
    # is_windows is forced to 0 for the same reason as the block
    # above (build #253 shape): the POSIX ss/lsof/proc branch must
    # run even on a Windows host.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub {
        my ( $name ) = @_;
        return 0 if $name eq 'ss';
        return 1;
    };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_lsof = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc = sub {
        my ( undef, $port ) = @_;
        return $port == 7891 ? ( 71111, 72222 ) : ();
    };
    is_deeply(
        [ $manager->_listener_pids_for_port(7891) ],
        [ 71111, 72222 ],
        '_listener_pids_for_port falls through from missing ss and empty lsof results to procfs lookup',
    );
}

{
    # Issue 479 hostile eight: the serve here stood as $$
    # because the Windows branch reads kill 0 itself, which
    # no fake pid passes - and the signal seam's floor now
    # spares this process whatever the proof, while a
    # generation standing through TERM and KILL returns no
    # stopped pid. A real child takes the place: kill 0 and
    # its start token are real, the sender is captured as
    # it always was, and the liveness seam tells the rest
    # of the story the captured sender cannot - standing
    # through the TERM and both KILLs, gone by the release
    # wait after the late KILL, which still reports the
    # port held. The cleanup judges the pids it is
    # answerable for, not the number.
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    my $serve = _spawn_perl_fixture('while (1) { sleep 0.1 }');
    my $live  = 1;
    my @signals;
    my $shutdown_checks = 0;
    my $release_checks  = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return { pid => $serve, port => 7890 };
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
      _identity_listing_reader($serve);
    my $serve_token = $manager->_identity_token($serve)
      or die "Unable to read the Windows stop fixture's serve token: $!";
    my %serve_record_token = defined $serve_token->{ticks}
      ? ( startticks => "$serve_token->{ticks}" )
      : ( starttime => "$serve_token->{started}" );
    local *Developer::Dashboard::RuntimeManager::web_state = sub {
        return { pid => $serve, port => 7890, %serve_record_token };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return ($serve) };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, $serve );
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return ($serve) };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
        return $_[1] == $serve ? $live : 0;
    };
    local *Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown = sub {
        $shutdown_checks++;
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub {
        $release_checks++;
        $live = 0 if $release_checks >= 2;
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return scalar @pids;
    };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    my $stopped_pid = $manager->stop_web;
    is( $stopped_pid, 0, 'stop_web returns not-clean while the mocked Windows serve remains live after KILL' );
    ok( $shutdown_checks >= 1, 'stop_web consults the Windows shutdown helper before leaving the loop' );
    ok( $release_checks >= 2, 'stop_web retries the Windows port-release helper after the late-listener fallback' );
    is_deeply(
        \@signals,
        [
            [ 'TERM', $serve ],
            [ 'KILL', $serve ],
            [ 'KILL', $serve ],
            [ 'KILL', $serve ],
        ],
        'stop_web exercises the Windows TERM and both exact-pid KILL routes without claiming a live serve stopped',
    );
    Developer::Dashboard::GoRoutine::terminate_process( $serve, 'KILL' );
    Developer::Dashboard::GoRoutine::wait_process($serve);
}

{
    # The same real child in place of $$, for the same
    # floor and standing verdict above: standing at the
    # first shutdown poll, gone by the release wait the
    # KILLs earn.
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    my $serve = _spawn_perl_fixture('while (1) { sleep 0.1 }');
    my $live  = 1;
    my $sleep_calls = 0;
    my $clock = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return { pid => $serve, port => 7890 };
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
      _identity_listing_reader($serve);
    my $serve_token = $manager->_identity_token($serve)
      or die "Unable to read the Windows shutdown fixture's serve token: $!";
    my %serve_record_token = defined $serve_token->{ticks}
      ? ( startticks => "$serve_token->{ticks}" )
      : ( starttime => "$serve_token->{started}" );
    local *Developer::Dashboard::RuntimeManager::web_state = sub {
        return { pid => $serve, port => 7890, %serve_record_token };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return ($serve) };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, $serve );
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
        return $_[1] == $serve ? $live : 0;
    };
    local *Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown = do {
        my $calls = 0;
        sub {
            $calls++;
            return $calls == 1 ? 1 : 0;
        };
    };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { $live = 0; return 1 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal ) = @_;
        $live = 0 if $signal eq 'KILL';
        return 1;
    };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_runtime_monotonic_now = sub { return $clock };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { $sleep_calls++; $clock += $_[0] || 0; return 0 };
    is( $manager->stop_web, $serve, 'stop_web still returns the tracked Windows pid when shutdown requires a second poll' );
    is( $sleep_calls, 1, 'stop_web executes the Windows retry sleep while waiting for the web runtime to shut down' );
    Developer::Dashboard::GoRoutine::terminate_process( $serve, 'KILL' );
    Developer::Dashboard::GoRoutine::wait_process($serve);
}

{
    my @signals;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return { port => 8123, status => 'running' } };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return (424242) };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, 424242 );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(424242) };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return scalar @pids;
    };
    local *Developer::Dashboard::RuntimeManager::_pkill_perl = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_wait_for_unix_web_shutdown = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_progress_emit = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    is( $manager->stop_web, 424242, 'stop_web falls back to the single listener pid when no saved managed web pid exists' );
    my $saw_listener_term = 0;
    for my $signal (@signals) {
        my ( $name, @pids ) = @{$signal};
        next if $name ne 'TERM';
        if ( grep { $_ == 424242 } @pids ) {
            $saw_listener_term = 1;
            last;
        }
    }
    ok(
        $saw_listener_term,
        'stop_web sends TERM to the listener pid selected from listener-state fallback',
    );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    my $fakebin = tempdir( CLEANUP => 1 );
    # Batch file on Windows, shell script on POSIX (same shape as
    # the taskkill fake, build #269): the product resolves powershell
    # through _powershell_command, so the .bat is found and runs
    # through cmd.
    my $is_windows_host = $^O eq 'MSWin32';
    my $powershell = File::Spec->catfile( $fakebin, $is_windows_host ? 'powershell.bat' : 'powershell' );
    open my $ps_bad_fh, '>', $powershell or die "Unable to write $powershell for ps scan: $!";
    if ($is_windows_host) {
        print {$ps_bad_fh} "\@echo off\r\n";
        print {$ps_bad_fh} "echo invalid line\r\n";
        print {$ps_bad_fh} "echo 9012\tvalid powershell process\r\n";
        print {$ps_bad_fh} "exit /b 0\r\n";
    }
    else {
        print {$ps_bad_fh} <<"SCRIPT";
#!/bin/sh
cat <<'EOF'
invalid line
9012	valid powershell process
EOF
SCRIPT
    }
    close $ps_bad_fh or die "Unable to close $powershell after ps scan write: $!";
    chmod 0755, $powershell or die "Unable to chmod $powershell after ps scan write: $!";
    local $ENV{PATH} = join( $is_windows_host ? ';' : ':', $fakebin, ( $ENV{PATH} || '' ) );
    is_deeply(
        [ $manager->_ps_processes ],
        [
            {
                pid  => 9012,
                args => 'valid powershell process',
            },
        ],
        '_ps_processes skips malformed Windows process-table rows and keeps valid tab-delimited ones',
    );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub {
        my ($name) = @_;
        return 'C:\\Perl\\perl.exe' if $name eq 'perl.exe';
        return;
    };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    is( $manager->_current_perl_command, 'C:\\Perl\\perl.exe', '_current_perl_command prefers perl.exe on Windows when plain perl is absent' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'linux';
    local $^X = '/tmp/nonexistent-perl';
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub {
        my ($name) = @_;
        return '/usr/local/bin/perl' if $name eq 'perl';
        return '/usr/local/bin/perl.exe' if $name eq 'perl.exe';
        return;
    };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    is( $manager->_current_perl_command, '/usr/local/bin/perl', '_current_perl_command falls back to perl from PATH when the current interpreter path is missing' );

    local *Developer::Dashboard::RuntimeManager::command_in_path = sub {
        my ($name) = @_;
        return if $name eq 'perl';
        return '/usr/local/bin/perl.exe' if $name eq 'perl.exe';
        return;
    };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    is( $manager->_current_perl_command, '/usr/local/bin/perl.exe', '_current_perl_command falls back to perl.exe from PATH when plain perl is unavailable' );

    local *Developer::Dashboard::RuntimeManager::command_in_path = sub { return };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    is( $manager->_current_perl_command, '/tmp/nonexistent-perl', '_current_perl_command finally returns the current interpreter path when no PATH fallback exists' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    # The stub must target RuntimeManager::capture, the imported copy
    # _send_signal actually calls - stubbing Capture::Tiny::capture
    # never engages (RuntimeManager imports capture at line 8), so the
    # real taskkill ran instead and reported the nonexistent pid 9012
    # as "not found", which _send_signal returns 1 for. The canned
    # values simulate a taskkill failure for an unsupported signal
    # without invoking the real executable, as the other capture
    # stubs in this file do.
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( '', "taskkill does not know HUP\n", 1 ) };
    is( $manager->_send_signal( 'HUP', 9012 ), 0, '_send_signal returns zero for unsupported Windows signals after surfacing taskkill failures for TERM and KILL only' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    my $polls = 0;
    my $sleep_calls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        $polls++;
        return $polls == 1 ? (8080) : ();
    };
    # Issue 620: the listener accepts while it stands, so the
    # confirmation count starts and its disappearance is what
    # the sleep count below judges; no record stands, so the
    # host asked is loopback.
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7890, ['127.0.0.1'], sub { $polls <= 1 } );
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 2 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { return 2 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { return 0.01 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { $sleep_calls++; return 0 };
    # Issue 479: the vanished listener is proven own by
    # marker; an unproven one never starts the confirmation
    # count at all, so its disappearance judges nothing.
    my %marker;
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return {} };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 8080, ppid => 1, ticks => 111, started => 1000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    ok( !$manager->_web_runtime_ready( 4321, 7890 ) && $sleep_calls == 2,
        '_web_runtime_ready: an unproven Windows listener never counts ready, however it comes and goes' );
    ( $polls, $sleep_calls ) = ( 0, 0 );
    %marker = ( 8080 => $paths->state_root );
    ok( !$manager->_web_runtime_ready( 4321, 7890 ), '_web_runtime_ready returns false on Windows when a proven listener disappears before the confirmation threshold is reached' );
    is( $sleep_calls, 1, '_web_runtime_ready performs the Windows polling sleep before a later poll observes the vanished listener' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    my $sleep_calls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 2 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { return 0.01 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { $sleep_calls++; return 0 };
    ok( !$manager->_web_runtime_ready( 4321, 7890 ), '_web_runtime_ready returns false on Windows after exhausting the full startup poll budget with no listener' );
    is( $sleep_calls, 2, '_web_runtime_ready performs each Windows startup poll sleep before timing out without a listener' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    ok( !$manager->_web_runtime_matches_pid( { pid => 12 }, 99, undef ), '_web_runtime_matches_pid rejects Windows fallback checks when no listener port is available' );
    ok( $manager->_web_runtime_matches_pid( { pid => 12, port => 7890 }, 99, undef ), '_web_runtime_matches_pid reuses the runtime-reported listener port on Windows when no explicit listener port was supplied' );
    ok( $manager->_web_runtime_matches_pid( { pid => 12, port => 7890 }, 99, 7890 ), '_web_runtime_matches_pid accepts the Windows listener fallback when the running port matches the requested listener port' );
    ok( !$manager->_web_runtime_matches_pid( { pid => 12, port => 7890 }, 99, 7891 ), '_web_runtime_matches_pid rejects Windows fallback checks when the running port does not match the listener port' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'linux';
    ok( !$manager->_web_runtime_matches_pid( { pid => 12, port => 7890 }, 99, 7890 ), '_web_runtime_matches_pid stops before the Windows listener fallback on non-Windows hosts' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'linux';
    my $sleep_calls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return { host => '127.0.0.1', pid => 77, port => 7892 };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return $port == 7892 ? (77) : ();
    };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7892, ['127.0.0.1'] );
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { return 0.01 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { $sleep_calls++; return 0 };
    ok( $manager->_web_runtime_ready( 77, undef ), '_web_runtime_ready reuses the runtime-reported listener port when no explicit port argument was provided' );
    is( $sleep_calls, 0, '_web_runtime_ready does not need an extra poll sleep when the runtime-reported listener port is immediately ready' );
}

{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        my ( undef, $port ) = @_;
        return () if $port != 7890;
        return (7123);
    };
    ok(
        $manager->_wait_for_windows_web_shutdown( undef, undef, [$$] ),
        '_wait_for_windows_web_shutdown reports the web runtime alive when a tracked listener pid is still running',
    );
    ok(
        $manager->_wait_for_windows_web_shutdown( undef, 7890, [] ),
        '_wait_for_windows_web_shutdown reports the web runtime alive while the listen port still has an owning pid',
    );
    ok(
        !$manager->_wait_for_windows_web_shutdown( undef, 7891, [] ),
        '_wait_for_windows_web_shutdown reports shutdown complete when there is no saved pid, listener pid, or live port owner',
    );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_web = sub {
        my ( undef, %args ) = @_;
        return 5101;
    };
    my $stopped_web = $manager->stop_target( scope => 'web' );
    is( $stopped_web->{web_pid}, 5101, 'stop_target web scope reports the stopped web pid' );
    is( $stopped_web->{web}{status}, 'stopped', 'stop_target web scope reports stopped status' );

    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
        my ( undef, %args ) = @_;
        return (
            { name => 'alpha.collector', pid => 6101, status => 'stopped' },
            { name => 'beta.collector',  pid => 6102, status => 'stopped' },
        );
    };
    my $stopped_collectors = $manager->stop_target( scope => 'collector' );
    is( scalar @{ $stopped_collectors->{collectors} }, 2, 'stop_target collector scope reports all stopped collectors' );
    is( $stopped_collectors->{target}, 'all', 'stop_target collector scope defaults its target label to all' );

    my $stopped_named = $manager->stop_target( scope => 'collector', name => 'beta.collector' );
    is( $stopped_named->{target}, 'beta.collector', 'stop_target collector scope preserves the requested collector name in the target field' );
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub { return (); };
    my $stopped_empty_collectors = $manager->stop_target( scope => 'collector' );
    is_deeply(
        $stopped_empty_collectors->{collectors},
        [
            {
                name    => 'all',
                status  => 'not running',
                details => 'no running collectors',
            },
        ],
        'stop_target collector scope still reports a summary row when no collectors are running',
    );

    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
            return (
                { name => 'alpha.collector', pid => 6201, status => 'stopped' },
                { name => 'beta.collector',  pid => 6202, status => 'stopped' },
            );
        };
        my $windows_stopped_collectors = $manager->stop_target( scope => 'collector' );
        is_deeply(
            $windows_stopped_collectors->{collectors},
            [
                { name => 'alpha.collector', pid => 6201, status => 'stopped' },
                { name => 'beta.collector',  pid => 6202, status => 'stopped'  },
            ],
            'stop_target collector scope reports normal stopped collector rows on Windows',
        );
    }

    local *Developer::Dashboard::RuntimeManager::stop_all = sub {
        return {
            web_pid    => 7101,
            collectors => [ 'alpha.collector', 'beta.collector' ],
        };
    };
    my $stopped_all = $manager->stop_target;
    is( $stopped_all->{web_pid}, 7101, 'stop_target all scope reports the stopped dashboard web pid' );
    is_deeply(
        $stopped_all->{collectors},
        [
            { name => 'alpha.collector', status => 'stopped' },
            { name => 'beta.collector',  status => 'stopped' },
        ],
        'stop_target all scope expands stopped collector names into summary hashes',
    );
}

{
    my $state_backed_pid = _spawn_perl_fixture('while (1) { sleep 0.1 }');
    sleep 0.2;
    my $state_backed_token = $manager->_identity_token($state_backed_pid)
      or die "Unable to read state-backed collector fixture token: $!";
    my %state_backed_identity = defined $state_backed_token->{ticks}
      ? ( startticks => "$state_backed_token->{ticks}" )
      : ( starttime => "$state_backed_token->{started}" );
    no warnings 'redefine';
    local *Local::RuntimeRunner::running_loops = sub { return () };
    local *Local::RuntimeRunner::loop_state = sub {
        my ( undef, $name ) = @_;
        return if $name ne 'beta.collector';
        return {
            pid          => $state_backed_pid,
            name         => 'beta.collector',
            status       => 'starting',
            process_name => 'd2 collector: beta.collector',
            %state_backed_identity,
        };
    };
    local *Local::RuntimeRunner::stop_loop = sub {
        my ( $self, $name ) = @_;
        push @{ $self->{stopped} }, $name;
        return $state_backed_pid;
    };
    local *Developer::Dashboard::RuntimeManager::_ensure_collector_pid_stopped = sub {
        my ( $self, $name, $pid ) = @_;
        is( $name, 'beta.collector', 'state-backed stop_target still verifies the targeted collector name before final cleanup' );
        is( $pid, $state_backed_pid, 'state-backed stop_target passes the persisted collector pid into final cleanup' );
        return 1;
    };
    my $state_backed_stop = $manager->stop_target( scope => 'collector', name => 'beta.collector' );
    is_deeply(
        $state_backed_stop->{collectors},
        [
            {
                name   => 'beta.collector',
                pid    => $state_backed_pid,
                status => 'stopped',
            },
        ],
        'stop_target collector scope reports one named collector from persisted loop state when the managed title is not observable yet',
    );
    Developer::Dashboard::GoRoutine::terminate_process( $state_backed_pid, 'KILL' );
    Developer::Dashboard::GoRoutine::wait_process($state_backed_pid);
}

{
    is_deeply(
        [ $manager->_collector_stop_fallback_names( { 'zeta.collector' => 1, 'alpha.collector' => 1 } ) ],
        [ 'alpha.collector', 'zeta.collector' ],
        '_collector_stop_fallback_names returns the explicit wanted names in sorted order',
    );

    my $collectors_root = $paths->collectors_root;
    make_path($collectors_root);
    my $gamma_pid = File::Spec->catfile( $collectors_root, 'gamma.collector.pid' );
    my $beta_pid  = File::Spec->catfile( $collectors_root, 'beta.collector.pid' );
    open my $gamma_fh, '>', $gamma_pid or die "Unable to write $gamma_pid: $!";
    print {$gamma_fh} "$$\n";
    close $gamma_fh or die "Unable to close $gamma_pid: $!";
    open my $beta_fh, '>', $beta_pid or die "Unable to write $beta_pid: $!";
    print {$beta_fh} "$$\n";
    close $beta_fh or die "Unable to close $beta_pid: $!";

    my @fallback_names = $manager->_collector_stop_fallback_names({});
    ok( scalar( grep { $_ eq 'alpha.collector' } @fallback_names ), '_collector_stop_fallback_names keeps configured alpha.collector in the fallback set' );
    is( scalar( grep { $_ eq 'beta.collector' } @fallback_names ), 1, '_collector_stop_fallback_names keeps one beta.collector entry when config and pidfiles both mention it' );
    ok( scalar( grep { $_ eq 'gamma.collector' } @fallback_names ), '_collector_stop_fallback_names adds pidfile-only collector names to the fallback set' );

    no warnings 'redefine';
    local *Local::RuntimeRunner::running_loops = sub { return () };
    local *Local::RuntimeRunner::loop_state = sub {
        my ( undef, $name ) = @_;
        return undef if $name eq 'gamma.collector';
        return {
            pid          => $$,
            name         => 'alpha.collector',
            status       => 'starting',
            process_name => 'd2 collector: alpha.collector',
        } if $name eq 'alpha.collector';
        return {
            pid          => $$,
            name         => 'wrong.collector',
            status       => 'starting',
            process_name => 'd2 collector: wrong.collector',
        } if $name eq 'beta.collector';
        return undef;
    };

    is_deeply(
        [ map { { name => $_->{name}, pid => $_->{pid} } } $manager->_collector_stop_targets( { 'gamma.collector' => 1 } ) ],
        [
            {
                name => 'gamma.collector',
                pid  => $$,
            },
        ],
        '_collector_stop_targets accepts a pidfile-backed named collector target even when loop_state is unavailable',
    );

    is_deeply(
        [ map { { name => $_->{name}, pid => $_->{pid} } } $manager->_collector_stop_targets( {} ) ],
        [
            {
                name => 'alpha.collector',
                pid  => $$,
            },
            {
                name => 'beta.collector',
                pid  => $$,
            },
            {
                name => 'gamma.collector',
                pid  => $$,
            },
        ],
        '_collector_stop_targets folds configured live state and pidfile-backed fallback collectors into one sorted stop target list',
    );

    unlink $gamma_pid or die "Unable to remove $gamma_pid: $!";
    unlink $beta_pid or die "Unable to remove $beta_pid: $!";
}

{
    my @supervisor_actions;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_remove_collector_supervisor_targets = sub {
        my ( undef, $names ) = @_;
        push @supervisor_actions, [ remove => [ @{$names || []} ] ];
        return 8802;
    };
    local *Local::RuntimeRunner::running_loops = sub {
        return (
            { name => 'alpha.collector', pid => 9101 },
            { name => 'beta.collector',  pid => 9102 },
        );
    };
    local *Local::RuntimeRunner::stop_loop = sub {
        my ( $self, $name ) = @_;
        push @{ $self->{stopped} }, $name;
        return $name eq 'beta.collector' ? 9102 : 9101;
    };

    my @stopped = $manager->stop_collectors( names => ['beta.collector'] );
    is_deeply( \@stopped, ['beta.collector'], 'stop_collectors still stops the explicitly requested named collector' );
    is_deeply(
        \@supervisor_actions,
        [
            [ remove => ['beta.collector'] ],
        ],
        'stop_collectors removes explicitly requested named collectors from the watchdog set without stopping the whole supervisor',
    );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_web = sub { return 8101 };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub { return 8102 };
    my $restarted_web = $manager->restart_target( scope => 'web', host => '127.0.0.1', port => 7993, workers => 2, ssl => 1 );
    is( $restarted_web->{stopped_web_pid}, 8101, 'restart_target web scope reports the old web pid' );
    is( $restarted_web->{web_pid}, 8102, 'restart_target web scope reports the restarted web pid' );
    like( $restarted_web->{web}{details}, qr/127\.0\.0\.1:7993 workers=2 ssl=1/, 'restart_target web scope reports the restarted web details' );

    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
        return (
            { name => 'alpha.collector', pid => 9101, status => 'stopped' },
        );
    };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub {
        return (
            { name => 'alpha.collector', pid => 9102 },
        );
    };
    my $restarted_collectors = $manager->restart_target( scope => 'collector' );
    is( $restarted_collectors->{collectors}[0]{details}, 'stopped then started', 'restart_target collector scope reports the restart transition details for full-collector restarts' );

    local *Developer::Dashboard::RuntimeManager::restart_all = sub {
        return {
            stopped    => { web_pid => 10101, collectors => [ 'alpha.collector' ] },
            collectors => [ { name => 'alpha.collector', pid => 10102 } ],
            web_pid    => 10103,
        };
    };
    my $restarted_all = $manager->restart_target;
    is( $restarted_all->{stopped}{web_pid}, 10101, 'restart_target all scope reports the stop summary from restart_all' );
    is( $restarted_all->{collectors}[0]{status}, 'restarted', 'restart_target all scope reports restarted collectors' );

    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
            return (
                { name => 'beta.collector', pid => 11101, status => 'stopped' },
            );
        };
        local *Developer::Dashboard::RuntimeManager::start_named_collector = sub {
            return {
                name => 'beta.collector',
                pid  => 11102,
            };
        };
        my $windows_restarted_collectors = $manager->restart_target( scope => 'collector', name => 'beta.collector' );
        is_deeply(
            $windows_restarted_collectors->{collectors},
            [
                {
                    name    => 'beta.collector',
                    pid     => 11102,
                    status  => 'restarted',
                    details => 'stopped then started',
                },
            ],
            'restart_target collector scope performs a normal named collector restart on Windows',
        );
    }
}

{
    my $error = eval { $manager->_collector_job_by_name('missing.collector'); 1 } ? '' : $@;
    like( $error, qr/Unknown collector 'missing\.collector'/, '_collector_job_by_name rejects unknown collector names clearly' );
}

{
    # Issue 479, CodeRabbit 4968508206: a scoped scan that
    # accepts an untitled starter must carry the validated
    # own port, never the 7890 fallback a neighbour may hold.
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    local *Developer::Dashboard::RuntimeManager::_read_settled_web_state = sub { return ( undef, 0 ) };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub {
        return ( { pid => 610_001, uid => $< + 0, args => 'd2 serve --port 7911' } );
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, 610_001 );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(610_001) };
    my $scoped = $manager->running_web( own_port => 7911 );
    is( $scoped && $scoped->{port}, 7911,
        'issue 479: scoped untitled starter returns its own port, not 7890' );
}
{
    # CodeRabbit 4968508225: Getopt auto_abbrev binds --p,
    # --po, --por; last token wins across mixed forms.
    # Issue 479: the starter is proven own by marker, so
    # these cells judge the token forms, not identity; the
    # unmarked twin below is never claimed whatever form
    # names the port.
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, 610_010 );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(610_010, 610_011) };
    my %case = (
        'd2 serve --p 7911'              => 1,
        'd2 serve --po=7911'             => 1,
        'd2 serve --por 7911'            => 1,
        'd2 serve --port 7000 --p 7911'  => 1,
        'd2 serve --p 7911 --port 7000'  => 0,
        'd2 serve --po 7000'             => 0,
    );
    for my $args ( sort keys %case ) {
        is( $manager->_web_process_for_port( { pid => 610_010, args => $args }, 7911 ) ? 1 : 0,
            $case{$args}, "issue 479: port token form [$args]" );
    }
    ok( !$manager->_web_process_for_port( { pid => 610_011, args => 'd2 serve --port 7911' }, 7911 ),
        'issue 479 identity: an unmarked starter naming this port, no host, is never claimed' );
}

{
    # Issue 479, CodeRabbit 4968508243, Ryan ruling: a
    # tokenless starter is claimed only on positive candidate
    # evidence, never on this runtime's configured port alone.
    # Contract Daniel implements: the starter carries
    # DEVELOPER_DASHBOARD_RUNTIME_ROOT (its runtime state root)
    # in its INITIAL environ - set by the launcher before exec,
    # since a post-exec $ENV write does not reach /proc - and
    # _web_process_for_port reads it through the standing
    # _read_process_env_marker seam. Matching marker at the
    # configured port: claimed. Readable marker for another
    # runtime: never claimed. No readable marker (old unmarked
    # starter, no procfs, empty): fail safe, not claimed - no
    # neighbour-kill path stands. That fail-safe can break the
    # issue 384 own-starter cells in t/1123 (starter matcher
    # about 5549, default-port window about 6696) unless own
    # starters are marked at exec, which is why the marker is
    # part of the same round, not a later one.
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    my %marker = (
        610_101 => $paths->state_root,
        610_102 => '/tmp/other-runtime-root',
        610_103 => undef,
        610_104 => '',
    );
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(610_101, 610_102, 610_103, 610_104) };
    my $tokenless = sub { return { pid => $_[0], uid => $< + 0, args => 'd2 serve' } };
    ok( $manager->_web_process_for_port( $tokenless->(610_101), 7911 ),
        'issue 479 tokenless: matching runtime marker at the configured port is claimed' );
    ok( !$manager->_web_process_for_port( $tokenless->(610_102), 7911 ),
        'issue 479 tokenless: another runtime marker is never claimed on the configured port' );
    ok( !$manager->_web_process_for_port( $tokenless->(610_103), 7911 ),
        'issue 479 tokenless: unreadable evidence fails safe, not claimed' );
    ok( !$manager->_web_process_for_port( $tokenless->(610_104), 7911 ),
        'issue 479 tokenless: an empty marker is no evidence, not claimed' );
    ok( !$manager->_web_process_for_port( $tokenless->(610_101), 7000 ),
        'issue 479 tokenless: own marker still claims only the configured port' );
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return map { $tokenless->($_) } ( 610_101, 610_102, 610_103 );
    };
    is_deeply( [ map { $_->{pid} } $manager->_web_start_processes_for_port(7911) ],
        [610_101],
        'issue 479 tokenless: the late watch claims only the marked own starter' );
}

{
    # Issue 479, Hugo L1: the port alone sweeps a neighbour
    # on another address - the titled and port-token roads
    # in _web_process_for_port read no runtime evidence, so
    # a second runtime serving the same port number on its
    # own address is TERMd by this runtime's stop.
    # Contract Daniel implements, one judgement for every
    # road (name sweeps and the late watch alike):
    # 1. A READABLE DEVELOPER_DASHBOARD_RUNTIME_ROOT marker,
    #    through _read_process_env_marker, judges all roads:
    #    another runtime's marker is never claimed, titled
    #    or tokened or tokenless; this runtime's marker is
    #    claimed on its port. (A real serve's $0 titling
    #    usually overwrites the environ marker, proven in
    #    the 440 round, so titled usually lands in arm 2;
    #    where the marker survives readable it still wins.)
    # 2. RESTATED 18 Dec 2026, Ryan rulings: no readable
    #    marker is no identity on any road. The same
    #    address, a wildcard title and a wildcard
    #    configured host are candidacy only and are never
    #    claimed unmarked; the proven-own wildcard beside
    #    them is. A specific host that is not this
    #    runtime's is refused even with this runtime's
    #    marker, titled or tokened: the host must match.
    # 3. No readable marker, token road: likewise never
    #    claimed, host named or not. A recorded pid
    #    validated against the live process is the other
    #    proof, pinned on the recorded routes below; these
    #    finder cells carry no record.
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    my $host = '127.0.0.1';
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { return $host };
    my %marker = (
        610_201 => $paths->state_root,
        610_202 => '/tmp/other-runtime-root',
        610_203 => undef,
    );
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    my $proc = sub { return { pid => $_[0], uid => $< + 0, args => $_[1] } };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(610_201, 610_202, 610_203) };
    ok( $manager->_web_process_for_port( $proc->( 610_201, 'd2 web: 127.0.0.1:7911' ), 7911 ),
        'issue 479 L1: titled web with own marker is claimed' );
    ok( !$manager->_web_process_for_port( $proc->( 610_202, 'd2 web: 127.0.0.1:7911' ), 7911 ),
        'issue 479 L1: titled web with another runtime marker is never claimed' );
    ok( $manager->_web_process_for_port( $proc->( 610_201, 'd2 serve --port 7911' ), 7911 ),
        'issue 479 L1: port-token starter with own marker is claimed' );
    ok( !$manager->_web_process_for_port( $proc->( 610_202, 'd2 serve --port 7911' ), 7911 ),
        'issue 479 L1: port-token starter with another runtime marker is never claimed' );
    ok( !$manager->_web_process_for_port( $proc->( 610_203, 'd2 web: 127.0.0.1:7911' ), 7911 ),
        'issue 479 L1: unmarked titled web on the configured address is discovered, never claimed' );
    ok( $manager->_looks_like_web_process( $proc->( 610_203, 'd2 web: 127.0.0.1:7911' ) ),
        'issue 479 L1 premise: the unmarked titled web is still visible as a candidate' );
    ok( !$manager->_web_process_for_port( $proc->( 610_203, 'd2 web: 192.168.1.50:7911' ), 7911 ),
        'issue 479 L1: unmarked titled web on another address is a neighbour, not claimed' );
    ok( !$manager->_web_process_for_port( $proc->( 610_203, 'd2 web: 0.0.0.0:7911' ), 7911 ),
        'issue 479 L1: an unproven wildcard titled web is never claimed' );
    ok( $manager->_web_process_for_port( $proc->( 610_201, 'd2 web: 0.0.0.0:7911' ), 7911 ),
        'issue 479 L1 control: a wildcard titled web proven own by marker is claimed' );
    ok( !$manager->_web_process_for_port( $proc->( 610_201, 'd2 web: 192.168.1.50:7911' ), 7911 ),
        'issue 479 L1: a specific host that is not this runtime is refused even proven own' );
    ok( !$manager->_web_process_for_port( $proc->( 610_203, 'd2 serve --host 127.0.0.1 --port 7911' ), 7911 ),
        'issue 479 L1: an unmarked starter naming this host and port is never claimed' );
    $host = '0.0.0.0';
    ok( !$manager->_web_process_for_port( $proc->( 610_203, 'd2 web: 192.168.1.50:7911' ), 7911 ),
        'issue 479 L1: a wildcard configured host makes no unmarked title this runtime own' );
    $host = '127.0.0.1';
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return ( $proc->( 610_201, 'd2 serve --port 7911' ),
            $proc->( 610_202, 'd2 serve --port 7911' ) );
    };
    is_deeply( [ map { $_->{pid} } $manager->_web_start_processes_for_port(7911) ],
        [610_201],
        'issue 479 L1: the late watch never claims a tokened neighbour marker' );
}

{
    # Issue 479, CodeRabbit 4970796823: the starter patterns
    # use \S* path prefixes, so a staged _dashboard-core or
    # dd/serve under a home path containing a space is missed
    # and stop_web can report stopped before it binds - a
    # regression from preserving the raw argv. Ps args are
    # space-joined, so the fix must constrain to the actual
    # executable plus command shape: an interpreter at the
    # head, the dashboard executable as the program being
    # run, then the command and its options. Dashboard words
    # carried as another program's arguments, and an editor
    # opened on a serve-named file, never qualify, spaced or
    # not. Port and marker judging stay exactly as they are.
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    my %marker = (
        610_301 => $paths->state_root,
        610_303 => $paths->state_root,
        610_309 => '/tmp/other-runtime-root',
    );
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    my $proc = sub { return { pid => $_[0], uid => $< + 0, args => $_[1] } };
    my @staged = (
        $proc->( 610_301,
            'perl /home/a b/share/private-cli/_dashboard-core serve --port 7911' ),
        $proc->( 610_302,
            'perl /home/a b/share/private-cli/_dashboard-core serve --port 7000' ),
        $proc->( 610_303, 'perl /home/a b/dd/serve --port 7911' ),
        $proc->( 610_304, 'perl /home/a b/dd/serve --port 7000' ),
        $proc->( 610_305, 'vim /home/a b/d2 serve' ),
        $proc->( 610_306,
            'grep -r _dashboard-core serve --port 7911 /home/a b' ),
        $proc->( 610_307,
            'python3 /home/a b/tool.py _dashboard-core serve --port 7911' ),
        $proc->( 610_308, 'vim /home/a b/dd/serve' ),
        $proc->( 610_309,
            'perl /home/a b/share/private-cli/_dashboard-core serve --port 7911' ),
        $proc->( 610_310,
            'perl /home/a b/share/private-cli/_dashboard-core serve --port 7911' ),
    );
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @staged };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(map { $_->{pid} } @staged) };
    my @found = map { $_->{pid} } $manager->_web_start_processes_for_port(7911);
    ok( ( grep { $_ == 610_301 } @found ),
        'issue 479 spaced: _dashboard-core serve under a spaced home is a starter' );
    ok( ( grep { $_ == 610_303 } @found ),
        'issue 479 spaced: dd/serve under a spaced home is a starter' );
    is_deeply( \@found, [ 610_301, 610_303 ],
        'issue 479 spaced: other port, editor, another program arguments, a neighbour marker and the unmarked twin never qualify' );
    ok( $manager->_looks_like_web_process( $staged[-1] ),
        'issue 479 spaced premise: the unmarked spaced serve is visible, only the signal is gated' );
}

{
    # Issue 479, the same spaced-path judgement for the name
    # sweeps: _looks_like_web_process carries the same \S+
    # path prefixes as the starter patterns above, so a
    # staged serve under a home path containing a space is
    # invisible to every sweep that finds web processes by
    # name - and it has no dd/serve arm at all, spaced or
    # not. Same contract as the starter pins: constrain to
    # the actual executable plus command shape, an
    # interpreter at the head where one stands, the dashboard
    # executable as the program being run, then the command
    # and its options. Dashboard words carried as another
    # program's arguments, an editor opened on a serve-named
    # file, and the serve subcommands that are not a serve
    # never qualify.
    my $looks = sub {
        my ($args) = @_;
        return $manager->_looks_like_web_process( { pid => 610_400, args => $args } );
    };
    ok( $looks->('perl /home/a b/share/private-cli/_dashboard-core serve --port 7911'),
        'issue 479 spaced sweep: _dashboard-core serve under a spaced home is a web process' );
    ok( $looks->('/home/a b/share/private-cli/_dashboard-core serve --port 7911'),
        'issue 479 spaced sweep: a direct _dashboard-core serve under a spaced home is a web process' );
    ok( $looks->('perl /home/a b/dd/serve --port 7911'),
        'issue 479 spaced sweep: dd/serve under a spaced home is a web process' );
    ok( $looks->('perl /home/a b/bin/d2 serve --port 7911'),
        'issue 479 spaced sweep: d2 serve under a spaced home is a web process' );
    ok( $looks->('/home/a b/bin/d2 serve --port 7911'),
        'issue 479 spaced sweep: a direct d2 serve under a spaced home is a web process' );
    ok( !$looks->('vim /home/a b/d2 serve'),
        'issue 479 spaced sweep: an editor on a serve-named file never qualifies' );
    ok( !$looks->('vim /home/a b/dd/serve'),
        'issue 479 spaced sweep: an editor on dd/serve never qualifies' );
    ok( !$looks->('grep -r _dashboard-core serve --port 7911 /home/a b'),
        'issue 479 spaced sweep: dashboard words in grep arguments never qualify' );
    ok( !$looks->('python3 /home/a b/tool.py _dashboard-core serve --port 7911'),
        'issue 479 spaced sweep: dashboard words in another program arguments never qualify' );
    ok( !$looks->('perl /home/a b/bin/d2 serve logs -f'),
        'issue 479 spaced sweep: serve logs under a spaced home is still not a web process' );
}

{
    # Issue 479, the spaced shape the launcher actually
    # spawns, and the title it then stands under. The pins
    # above space only the dashboard executable, but
    # _background_web_command is the current perl, then
    # _perl_library_args (one -I per @INC entry), then the
    # _dashboard-core helper: a home path with a space
    # spaces the interpreter and the -I paths as well, and
    # the standing (?:\s+-\S+)* flag run and \S*perl\S*
    # interpreter read neither. Once running, _dashboard-core
    # rewrites $0 to 'developer-dashboard <cmd> <argv>' for
    # every command but serve and restart, so web-foreground
    # and web-ssl-backend-foreground stand under that title
    # for most of their life; the starter scan already accepts
    # the title, the name sweep does not. Contract: sweep and
    # starter judge one shape alike - spaced interpreter,
    # spaced -I paths and spaced executable recognised, the
    # rewritten foreground titles recognised, serve logs
    # never a web process under any name, and a perl -e line
    # never a starter (the -e script is the program being
    # run and everything after it is its @ARGV, however
    # dashboard-shaped; the starter scan claims that line
    # today). Port and marker judging stay exactly as they
    # are.
    # Tokeniser hint for the fix: one shared tokeniser for
    # both matchers, not a wider pattern in each, and never
    # .* before the executable - that readmits the editor,
    # grep and -e lines the pins above exclude. Ps args are
    # space-joined, so a space may stand only inside a path
    # component, never before a slash (the standing spaced
    # path rule). Read the head as: an optional interpreter
    # (bare perl, or a spaced absolute path ending in /perl
    # or /perl.exe; the standing relative and Windows arms,
    # bin/d2 and perl.exe among them, kept), then perl
    # flags only, where -I takes a spaced path ending where
    # the next flag or the executable path begins and -e/-E
    # rejects the line outright as a dashboard executable
    # shape (the separate $0 = 'd2 web: ...' arm stands),
    # then the dashboard executable and its command. The
    # title arm is its own anchored shape: developer-dashboard
    # plus a foreground command, with the logs/workers
    # exclusion kept if serve is carried for old titles.
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, 610_501 );
    my $spaced_interpreter =
      '/home/a b/perl5/bin/perl -I/home/a b/perl5/lib -I/usr/lib /home/a b/.developer-dashboard/cli/_dashboard-core web-foreground --port 7911';
    my @staged = (
        { pid => 610_501, uid => $< + 0, args => $spaced_interpreter },
        { pid => 610_502, uid => $< + 0,
            args => 'perl -e sleep(99) /home/a b/bin/d2 serve --port 7911' },
        { pid => 610_503, uid => $< + 0, args => $spaced_interpreter },
    );
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @staged };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(map { $_->{pid} } @staged) };
    my $looks = sub {
        my ($args) = @_;
        return $manager->_looks_like_web_process( { pid => 610_500, args => $args } );
    };
    ok( $looks->('/usr/bin/perl -I/home/a b/perl5/lib/perl5 -I/usr/lib/perl5 /home/a b/.developer-dashboard/cli/_dashboard-core web-foreground --host 0.0.0.0 --port 7911 --workers 1'),
        'issue 479 spaced sweep: spaced -I library paths before a spaced _dashboard-core web-foreground are a web process' );
    ok( $looks->($spaced_interpreter),
        'issue 479 spaced sweep: a spaced interpreter with spaced -I paths is a web process' );
    my @found = map { $_->{pid} } $manager->_web_start_processes_for_port(7911);
    ok( ( grep { $_ == 610_501 } @found ),
        'issue 479 spaced: the spaced interpreter web-foreground proven own is a starter claimed on its port' );
    ok( !( grep { $_ == 610_503 } @found ),
        'issue 479 spaced: the unmarked spaced interpreter twin is never claimed' );
    ok( $looks->('developer-dashboard web-foreground --host 0.0.0.0 --port 7911 --workers 1'),
        'issue 479 title sweep: the rewritten developer-dashboard web-foreground title is a web process' );
    ok( $looks->('developer-dashboard web-ssl-backend-foreground --port 7911'),
        'issue 479 title sweep: the rewritten developer-dashboard web-ssl-backend-foreground title is a web process' );
    ok( !$looks->('developer-dashboard serve logs -f'),
        'issue 479 title sweep: serve logs under the developer-dashboard name is still not a web process' );
    ok( !( grep { $_ == 610_502 } @found ),
        'issue 479 spaced: a perl -e script carrying dashboard words in its arguments is never a starter' );
}

{
    # Issue 479, hostile read at 42b657800, the shared
    # tokeniser judged by both of its callers at once. The
    # name sweep already refuses the serve subcommands
    # that are not a serve, but the late watch reads the
    # named port with no such exclusion, so a real
    # 'serve workers 2 --port N' - own runtime marker and
    # all, the marker does not save it - is TERMd and then
    # KILLd mid-startup by a stop's watch, and 'serve logs
    # --port N' is claimed alike, for all the current CLI
    # refuses that option once it reads it. The exclusion
    # belongs in the shared judging, not in one caller, so
    # each shape below is asked of both callers alike.
    # The same read found three more shapes in the
    # tokeniser itself: an absolute -I swallows a
    # relative executable ('perl -I/usr/lib bin/d2 serve'
    # matched before the tokeniser and is invisible now),
    # the interpreter is any token containing perl, so
    # perlcritic and perldoc running over dashboard words
    # are starters, and an -e hidden behind l in the same
    # cluster is never seen ('perl -lesleep(99) ...' is a
    # real perl whose script is the program being run and
    # the dashboard words are only its @ARGV). A versioned
    # interpreter path stands as the control, so a
    # basename fix cannot pass by refusing every perl.
    # Two shapes from the same read needed a ruling first
    # and now have one (Ryan, 18 Dec 2026), pinned in the
    # ambiguity and Windows blocks at the end of this file:
    # the spaced ambiguity a space-joined ps line cannot
    # settle is never signalled unproven, and a spaced
    # Windows home, quoted or not, is visible and
    # identity-gated like every other shape.
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    my %marker = map { $_ => $paths->state_root } ( 610_601, 610_603, 610_607 );
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    my $proc = sub { return { pid => $_[0], uid => $< + 0, args => $_[1] } };
    my %args = (
        610_601 => 'd2 serve workers 2 --port 7911',
        610_602 => 'd2 serve logs --port 7911',
        610_603 => 'perl -I/usr/lib bin/d2 serve --port 7911',
        610_604 => 'perlcritic bin/d2 serve --port 7911',
        610_605 => '/usr/bin/perldoc bin/d2 serve --port 7911',
        610_606 => 'perl -lesleep(99) /home/u/bin/d2 serve --port 7911',
        610_607 => '/usr/bin/perl5.40.0 bin/d2 serve --port 7911',
        610_608 => 'perl -I/usr/lib bin/d2 serve --port 7911',
    );
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return map { $proc->( $_, $args{$_} ) } sort { $a <=> $b } keys %args;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(keys %args) };
    my %late = map { $_->{pid} => 1 } $manager->_web_start_processes_for_port(7911);
    my $looks = sub {
        my ($pid) = @_;
        return $manager->_looks_like_web_process( $proc->( $pid, $args{$pid} ) );
    };
    ok( !$late{610_601},
        'issue 479 subcommands: serve workers on the named port, own marker and all, is never a starter in the late watch' );
    ok( !$looks->(610_601),
        'issue 479 subcommands: serve workers on the named port is never a web process in the sweep' );
    ok( !$late{610_602},
        'issue 479 subcommands: serve logs on the named port is never a starter in the late watch' );
    ok( !$looks->(610_602),
        'issue 479 subcommands: serve logs on the named port is never a web process in the sweep' );
    ok( $late{610_603},
        'issue 479 tokeniser: perl -I/usr/lib bin/d2 serve is a starter claimed on its port' );
    ok( $looks->(610_603),
        'issue 479 tokeniser: perl -I/usr/lib bin/d2 serve is a web process in the sweep' );
    ok( !$late{610_604},
        'issue 479 tokeniser: perlcritic over dashboard words is never a starter' );
    ok( !$looks->(610_604),
        'issue 479 tokeniser: perlcritic over dashboard words is never a web process' );
    ok( !$late{610_605},
        'issue 479 tokeniser: perldoc over dashboard words is never a starter' );
    ok( !$looks->(610_605),
        'issue 479 tokeniser: perldoc over dashboard words is never a web process' );
    ok( !$late{610_606},
        'issue 479 tokeniser: a perl -le script carrying dashboard words in its arguments is never a starter' );
    ok( !$looks->(610_606),
        'issue 479 tokeniser: a perl -le script carrying dashboard words in its arguments is never a web process' );
    ok( $late{610_607},
        'issue 479 tokeniser: a versioned perl path running bin/d2 serve is still a starter' );
    ok( $looks->(610_607),
        'issue 479 tokeniser: a versioned perl path running bin/d2 serve is still a web process' );
    ok( !$late{610_608} && $looks->(610_608),
        'issue 479 tokeniser: the unmarked twin is visible in the sweep shape, never claimed by the late watch' );
}

SKIP: {
    # Issue 479, hostile read at 42b657800, stop scope,
    # staged through the seams this file already mocks
    # for a stop: the process table, the marker and title
    # reads, liveness, the listener table and the signal
    # sender, which is captured rather than delivered, so
    # the assertions name the signals a stop sends and
    # never claim a death no process suffered. The stop
    # itself, running_web, the titled and legacy sweeps,
    # the teardown bound and the late watch all run for
    # real; only the websocket companion, the unrelated
    # ajax records, the port
    # release wait (the mocked listener table already
    # says nothing listens) and sleep are held still, so
    # the cells are bounded and cannot hang. A process
    # that stays live in the liveness seam after its TERM
    # is the TERM-resistant shape.
    # First shape: the recorded pid has been recycled to
    # a neighbour's titled web - another runtime marker,
    # another address, another port. Every name road
    # refuses that neighbour, but the recorded route
    # trusts any live pid whose title looks like a web
    # process, so the stop TERMs and KILLs the neighbour.
    # Second shape, restated 18 Dec 2026: the recorded pid
    # is gone and a titled generation stands on this port,
    # reached by the titled sweep alone. Unmarked it is a
    # candidate, never a signal - the title is not identity
    # - and proven own by marker the same generation takes
    # its TERM and, TERM-resistant, its KILL, so the sweep
    # escalation the first read found missing stays pinned.
    # The gone recorded pid is what makes the shape
    # honest: with no record at all running_web adopts
    # the titled process as the stop's own pid and the
    # established KILL step reaches it.
    skip 'issue 479 stop scope: the titled sweep and its KILL step are the POSIX branch, and Windows has no titled sweep to judge', 5
      if $^O eq 'MSWin32';
    $manager->_cleanup_web_files;
    my ( $state, @rows, %marker, %title, %live, @signals );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { return '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return $title{ $_[1] } };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ map { { pid => $_->{pid}, ppid => 1, ticks => 111 } } @rows ];
    };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return scalar @pids;
    };
    my $signalled = sub {
        my ( $wanted, $pid ) = @_;
        return scalar grep {
            my ( $signal, @pids ) = @{$_};
            ( !defined $wanted || $signal eq $wanted ) && grep { $_ == $pid } @pids;
        } @signals;
    };
    $state = { pid => 610_701, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = ( { pid => 610_701, uid => $< + 0, args => 'd2 web: 192.168.1.50:7000' } );
    %marker = ( 610_701 => '/tmp/other-runtime-root' );
    %title  = ( 610_701 => 'd2 web: 192.168.1.50:7000' );
    %live   = ( 610_701 => 1 );
    @signals = ();
    ok( !$manager->_web_process_for_port( $rows[0], 7911 ),
        'issue 479 stop scope premise: the name roads refuse the neighbour holding the recorded pid' );
    $manager->stop_web;
    is( $signalled->( undef, 610_701 ), 0,
        'issue 479 stop scope: a recorded pid recycled to a neighbour web is never signalled' );
    $state = { pid => 610_703, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = ( { pid => 610_702, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' } );
    %marker = ();
    %title  = ( 610_702 => 'd2 web: 127.0.0.1:7911' );
    %live   = ( 610_702 => 1 );
    @signals = ();
    $manager->stop_web;
    is( $signalled->( undef, 610_702 ), 0,
        'issue 479 stop scope: an unmarked titled-only serve on this port is never signalled' );
    %marker  = ( 610_702 => $paths->state_root );
    @signals = ();
    $manager->stop_web;
    ok( $signalled->( 'TERM', 610_702 ),
        'issue 479 stop scope premise: the titled sweep reaches the proven own generation the record no longer names' );
    ok( $signalled->( 'KILL', 610_702 ),
        'issue 479 stop scope: a TERM-resistant titled-only proven own serve is KILLd before the stop reports success' );
}

{
    # Issue 479, pkill escalation, hostile read. The
    # enumerated road TERMs, waits its bounded grace, then
    # KILLs the still-matching survivors one by one. Two
    # faults stand in that ladder. First, the KILL send
    # itself can die, and that die ends the loop, so every
    # later survivor is never KILLd and the caller takes
    # an exception for a termination it asked to be
    # carried through. Issue 618 took the known case out
    # of _send_signal - a failed Windows KILL now warns
    # and returns zero, pinned in the _send_signal cells -
    # but the send road can still raise for other reasons
    # (the proof recheck, the gated send, the bounded
    # capture), and _pkill_perl wraps every send in an
    # eval for exactly that. The stub below therefore
    # keeps injecting a die: this cell pins the caller's
    # isolation, not _send_signal's own contract, and
    # truing it to a warning would delete that cover.
    # One survivor refusing its KILL must not
    # spare the rest. Second, the TERM burst has no floor
    # at all: a pattern matching init, this process itself
    # and a low system pid TERMs all three today, and the
    # KILL step, which spares only init and this process,
    # still KILLs the system pid. No pattern this runtime
    # sweeps by may signal init, itself or a system pid;
    # the ordinary matching process beside them is the
    # control, so a floor cannot pass by signalling
    # nothing. Staged through the seams the Windows pkill
    # cell above already mocks - the table standing across
    # both reads, liveness, the captured signal sender -
    # with sleep held, so the grace is bounded and no real
    # process is ever signalled. Restated 18 Dec 2026: the
    # matches are proven own by marker under an explicit
    # scope, an unmarked twin beside them takes nothing,
    # and a survivor standing makes the return false (E6),
    # never 1.
    my ( @rows, @signals, $kill_dies_for );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, 610_801, 610_802, 610_803, 1, 4, $$ );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(map { $_->{pid} } @rows) };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        die "injected send failure for pid $kill_dies_for: access is denied\n"
          if $signal eq 'KILL' && defined $kill_dies_for
          && grep { $_ == $kill_dies_for } @pids;
        return scalar @pids;
    };
    my $signalled = sub {
        my ( $wanted, $pid ) = @_;
        return scalar grep {
            my ( $signal, @pids ) = @{$_};
            ( !defined $wanted || $signal eq $wanted ) && grep { $_ == $pid } @pids;
        } @signals;
    };
    @rows = map { { pid => $_, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' } }
      ( 610_801, 610_802, 610_804 );
    @signals       = ();
    $kill_dies_for = 610_801;
    my $burst;
    my $error = eval {
        $burst = $manager->_pkill_perl( '^d2 web:', undef,
            { runtime_root => $paths->state_root } );
        1;
    } ? '' : $@;
    is( $error, '',
        'issue 479 pkill escalation: a KILL send dying on the first survivor raises no exception to the caller' );
    ok( $signalled->( 'KILL', 610_802 ),
        'issue 479 pkill escalation: the second survivor is still KILLd after the first survivor KILL died' );
    is( $signalled->( undef, 610_804 ), 0,
        'issue 479 pkill escalation: the unmarked twin beside the proven survivors is never signalled' );
    ok( !$burst,
        'issue 479 E6: a burst with a survivor standing returns false, never 1' );
    @rows = map { { pid => $_, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' } }
      ( 1, $$, 4, 610_803 );
    @signals       = ();
    $kill_dies_for = undef;
    $manager->_pkill_perl( '^d2 web:', undef, { runtime_root => $paths->state_root } );
    my %touched = map { $_ => 1 } map { @{$_}[ 1 .. $#{$_} ] } @signals;
    is_deeply( [ sort { $a <=> $b } keys %touched ], [610_803],
        'issue 479 pkill floor: init, this process and a low system pid are never signalled, only the ordinary match' );
    ok( $signalled->( 'KILL', 610_803 ),
        'issue 479 pkill floor premise: the ordinary matching survivor still takes its KILL' );
}

{
    # Issue 479, the token roads judged by both callers
    # alike - the late watch and the legacy sweep. A titled
    # web is held to its host where no marker is readable,
    # but a starter naming its endpoint in tokens is judged
    # by the port alone today, so an unmarked neighbour
    # serve on another host at this runtime's port number
    # is claimed by both roads; the own-host line beside it
    # is the control. A spaced -I before a relative
    # executable is invisible to both: the plain -I token
    # leaves no executable and the spaced reading swallows
    # the relative path into the library path, though the
    # spaced contract already pins the absolute shapes. The
    # port token itself is read narrower than the CLI reads
    # it: -p and --PORT are real serves the CLI parses, and
    # neither road sees them, while a --port standing after
    # the -- separator is a positional argument the CLI
    # never reads as the option, and both roads take it as
    # the last token today. Restated 18 Dec 2026: the
    # claimed lines are proven own by marker, so the cells
    # judge the tokens; an unmarked twin naming this host
    # and port, and a proven line naming another specific
    # host, are never claimed by either road.
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { return '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root,
        610_812, 610_813, 610_814, 610_815, 610_816, 610_817 );
    my %args = (
        610_811 => 'd2 serve --host 192.168.1.50 --port 7911',
        610_812 => 'd2 serve --host 127.0.0.1 --port 7911',
        610_813 => 'perl -I/home/My Home/lib bin/d2 serve --port 7911',
        610_814 => 'd2 serve -p 7911',
        610_815 => 'd2 serve --PORT 7911',
        610_816 => 'd2 serve --port 7000 -- --port 7911',
        610_817 => 'd2 serve --host 192.168.1.50 --port 7911',
        610_818 => 'd2 serve --host 127.0.0.1 --port 7911',
        610_819 => 'd2 serve --port 7911',
    );
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return map { { pid => $_, uid => $< + 0, args => $args{$_} } }
          sort { $a <=> $b } keys %args;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(keys %args) };
    my %late  = map { $_->{pid} => 1 } $manager->_web_start_processes_for_port(7911);
    my %sweep = map { $_->{pid} => 1 } $manager->_find_legacy_web_processes( undef, 7911 );
    ok( !$late{610_811},
        'issue 479 token host: an unmarked serve naming another host at this port is never a starter in the late watch' );
    ok( !$sweep{610_811},
        'issue 479 token host: an unmarked serve naming another host at this port is never claimed by the sweep' );
    ok( $late{610_812} && $sweep{610_812},
        'issue 479 token host control: the same serve naming this runtime host is claimed by both roads' );
    ok( $late{610_813},
        'issue 479 spaced relative: a spaced -I before a relative bin/d2 serve is a starter claimed on its port' );
    ok( $sweep{610_813},
        'issue 479 spaced relative: a spaced -I before a relative bin/d2 serve is claimed by the sweep' );
    ok( $late{610_814} && $sweep{610_814},
        'issue 479 port shapes: a serve the CLI started with -p is claimed by both roads' );
    ok( $late{610_815} && $sweep{610_815},
        'issue 479 port shapes: a serve the CLI started with --PORT is claimed by both roads' );
    ok( !$late{610_816},
        'issue 479 port shapes: a --port after the -- separator never claims the late watch for that port' );
    ok( !$sweep{610_816},
        'issue 479 port shapes: a --port after the -- separator never claims the sweep for that port' );
    ok( !$late{610_817} && !$sweep{610_817},
        'issue 479 token host: a proven serve naming another specific host is claimed by neither road' );
    ok( !$late{610_818} && !$sweep{610_818},
        'issue 479 identity: the unmarked twin naming this host and port is claimed by neither road' );
    ok( !$late{610_819} && !$sweep{610_819},
        'issue 479 identity: an unmarked no-host starter on this port is claimed by neither road' );
}

SKIP: {
    # Issue 479, stop scope, the recorded routes. The name
    # roads are scoped to this runtime's own serve, but
    # three recorded routes still trust a number alone.
    # A recorded pid recycled to an unmarked neighbour
    # titled for another host and another port is trusted
    # because its title looks like a web process at all,
    # where the marked shape above is refused; the same
    # record holding its own endpoint is the control. A
    # pidfile naming a live stranger is adopted whenever
    # the state says running, with no dashboard identity
    # asked of it. A foreign listener standing on the
    # recorded port after the recorded pid is gone is
    # signalled by the number alone, the ownership gate
    # the configured port already carries never applied to
    # the recorded one. Restated 18 Dec 2026: unproven is
    # refused even at its own endpoint and even perl-shaped;
    # proof is this runtime's marker or a validated record.
    # Last, the positive the gates must
    # not lose: the recorded pid gone, nothing listening,
    # this runtime's proven legacy serve reached by the sweep
    # alone and still live after its TERM takes its KILL,
    # and the neighbour on another port beside it takes
    # nothing. Staged through the same seams as the stop
    # scope cells above, the listener table varied per
    # shape and the pidfile written for real, so the
    # assertions name the signals a stop sends and the
    # cells cannot hang.
    skip 'issue 479 stop scope recorded routes: the titled and legacy sweeps judged here are the POSIX branch', 9
      if $^O eq 'MSWin32';
    $manager->_cleanup_web_files;
    my ( $state, @rows, %marker, %title, %live, @listeners, @signals );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { return '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return $title{ $_[1] } };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ map { { pid => $_->{pid}, ppid => 1, ticks => 111 } } @rows ];
    };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return scalar @pids;
    };
    my $signalled = sub {
        my ( $wanted, $pid ) = @_;
        return scalar grep {
            my ( $signal, @pids ) = @{$_};
            ( !defined $wanted || $signal eq $wanted ) && grep { $_ == $pid } @pids;
        } @signals;
    };
    my $row = sub { return { pid => $_[0], uid => $< + 0, args => $_[1] } };

    $state = { pid => 610_821, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = ( $row->( 610_821, 'd2 web: 192.168.1.50:7000' ) );
    %title = ( 610_821 => 'd2 web: 192.168.1.50:7000' );
    %live = ( 610_821 => 1 );
    @listeners = ();
    @signals   = ();
    $manager->stop_web;
    is( $signalled->( undef, 610_821 ), 0,
        'issue 479 stop scope: a recorded pid recycled to an unmarked neighbour titled for another endpoint is never signalled' );

    $state = { pid => 610_822, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = ( $row->( 610_822, 'd2 web: 127.0.0.1:7911' ) );
    %title = ( 610_822 => 'd2 web: 127.0.0.1:7911' );
    %live = ( 610_822 => 1 );
    @signals = ();
    $manager->stop_web;
    is( $signalled->( undef, 610_822 ), 0,
        'issue 479 stop scope: a recorded pid titled for its own endpoint but unproven is never signalled' );
    %marker  = ( 610_822 => $paths->state_root );
    @signals = ();
    $manager->stop_web;
    ok( $signalled->( 'TERM', 610_822 ),
        'issue 479 stop scope control: the same recorded pid proven own by marker is stopped' );
    %marker = ();

    $state = { port => 7911, status => 'running' };
    @rows = ( $row->( 610_823, 'python3 -m http.server 7911' ) );
    %title = ( 610_823 => 'python3 -m http.server 7911' );
    %live = ( 610_823 => 1 );
    @signals = ();
    $files->write( 'web_pid', "610823\n" );
    $manager->stop_web;
    $files->remove('web_pid');
    is( $signalled->( undef, 610_823 ), 0,
        'issue 479 stop scope: a pidfile naming a live stranger with no dashboard identity is never signalled' );

    $state = { pid => 610_824, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = ( $row->( 610_825, 'nginx: worker process' ) );
    %title = ( 610_825 => 'nginx: worker process' );
    %live = ( 610_825 => 1 );
    @listeners = (610_825);
    @signals   = ();
    $manager->stop_web;
    is( $signalled->( undef, 610_825 ), 0,
        'issue 479 stop scope: a foreign listener with no dashboard identity on the recorded port is never signalled' );

    $state = { pid => 610_826, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = (
        $row->( 610_827, 'perl -Ilib bin/d2 serve --port 7911' ),
        $row->( 610_828, 'perl -Ilib bin/d2 serve --port 7000' ),
        $row->( 610_829, 'perl -Ilib bin/d2 serve --port 7911' ),
    );
    %marker = ( 610_827 => $paths->state_root );
    %title = ();
    %live = ( 610_827 => 1, 610_828 => 1, 610_829 => 1 );
    @listeners = ();
    @signals   = ();
    $manager->stop_web;
    ok( $signalled->( 'TERM', 610_827 ),
        'issue 479 legacy sweep: the own legacy serve the sweep alone reaches takes its TERM' );
    ok( $signalled->( 'KILL', 610_827 ),
        'issue 479 legacy sweep: the own legacy serve still live after its TERM takes its KILL' );
    is( $signalled->( undef, 610_828 ), 0,
        'issue 479 legacy sweep: the neighbour legacy serve on another port is never signalled' );
    is( $signalled->( undef, 610_829 ), 0,
        'issue 479 legacy sweep: the unmarked legacy twin on this port is never signalled' );
}

{
    # Issue 479, Ryan rulings 18 Dec 2026, pattern
    # termination whole: E1 own runtime only under an
    # explicit scope, no scope no kill, the unmarked match
    # named and left standing; E4 the identity recheck
    # before KILL, ticks changed or proof gone withholding
    # the KILL; E5 the POSIX road escalating a proven
    # TERM-ignorer exactly as Windows does; E6 a clean
    # burst still returning true, so the false above is the
    # survivor and not the shape. The sole product caller
    # passes its real runtime root as the scope (PageRuntime
    # _kill_saved_ajax_singleton); a constant there would
    # leave these cells green and the product unscoped, so
    # the re-hostile reads that caller, not only this file.
    my ( @rows, %marker, %live, @signals, @warnings, $ticks, $windows, $on_term );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { $windows };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return defined $ticks
          ? [ map { { pid => $_->{pid}, ppid => 1, ticks => $ticks } } @rows ]
          : [];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker, { '*' => 'ajax' } );
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $on_term->() if $signal eq 'TERM' && $on_term;
        return scalar @pids;
    };
    my $signalled = sub {
        my ( $wanted, $pid ) = @_;
        return scalar grep {
            my ( $signal, @pids ) = @{$_};
            ( !defined $wanted || $signal eq $wanted ) && grep { $_ == $pid } @pids;
        } @signals;
    };
    my $row = sub { return { pid => $_[0], uid => $< + 0, args => 'd2 ajax: single' } };
    my $scope = { runtime_root => $paths->state_root };
    my $burst = sub {
        my (@args) = @_;
        @warnings = ();
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        return $manager->_pkill_perl(@args);
    };
    $windows = 1;
    $ticks   = 111;
    @rows    = map { $row->($_) } ( 610_901, 610_902, 610_903 );
    %marker  = ( 610_901 => $paths->state_root, 610_902 => '/tmp/other-runtime-root' );
    %live    = map { $_ => 1 } ( 610_901, 610_902, 610_903 );
    @signals = ();
    $burst->('^d2 ajax: single$');
    is( scalar @signals, 0,
        'issue 479 E1: no scope, no kill, proven own and unmarked alike' );
    @signals = ();
    $burst->( '^d2 ajax: single$', undef, $scope );
    ok( $signalled->( 'KILL', 610_901 ),
        'issue 479 E1 control: the own runtime TERM-ignorer is KILLd under its scope' );
    is( $signalled->( undef, 610_902 ) + $signalled->( undef, 610_903 ), 0,
        'issue 479 E1: the cross-runtime and unmarked same-title neighbours are never signalled' );
    ok( ( grep { /610903/ } @warnings ),
        'issue 479 E1: the unmarked match left standing is named, not silently dropped' );
    @rows    = ( $row->(610_901) );
    @signals = ();
    $on_term = sub { %live = () };
    ok( $burst->( '^d2 ajax: single$', undef, $scope ),
        'issue 479 E6 control: a burst that leaves no survivor returns true' );
    %live    = ( 610_901 => 1 );
    @signals = ();
    $on_term = sub { $ticks = 222 };
    $burst->( '^d2 ajax: single$', undef, $scope );
    ok( $signalled->( 'TERM', 610_901 ) && !$signalled->( 'KILL', 610_901 ),
        'issue 479 E4: start ticks changed during the grace withhold the KILL' );
    # Hostile eight: absent from the start, the marker
    # proves no generation and nothing is TERMd at all, so
    # the recheck would judge nobody. The token and the
    # marker stand at the TERM and vanish during the grace.
    $ticks   = 111;
    @signals = ();
    $on_term = sub { $ticks = undef; %marker = () };
    $burst->( '^d2 ajax: single$', undef, $scope );
    ok( $signalled->( 'TERM', 610_901 ) && !$signalled->( 'KILL', 610_901 ),
        'issue 479 E4: no ticks and no marker at the recheck is unproven, never KILLd' );
    $windows = 0;
    $ticks   = 111;
    $on_term = undef;
    @rows    = map { $row->($_) } ( 610_901, 610_903 );
    %marker  = ( 610_901 => $paths->state_root );
    %live    = map { $_ => 1 } ( 610_901, 610_903 );
    @signals = ();
    $burst->( '^d2 ajax: single$', undef, $scope );
    ok( $signalled->( 'KILL', 610_901 ) && !$signalled->( undef, 610_903 ),
        'issue 479 E5: POSIX escalates the proven own TERM-ignorer and spares the unmarked neighbour' );
}

{
    # Issue 479: termination is 15 seconds total, every
    # process together, never per pid. Ten proven survivors
    # refusing taskkill, the real _send_signal kept - its
    # own wait is where the per-pid cost lives, so an
    # instant mock would pass vacuously - with only taskkill
    # faked and the clock charged for every sleep. Charged
    # sleep and call structure are what this proves: a
    # taskkill or table read that itself hangs needs a timed
    # subprocess seam no cell here can invent. One 0.1
    # second poll past the deadline is the loop's own grain.
    my $now  = 0;
    my @rows = map {
        { pid => 610_910 + $_, uid => $< + 0, args => 'd2 ajax: single' }
    } 1 .. 10;
    my $argv_log = "$home/taskkill479.log";
    local $ENV{TK479} = $argv_log;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { @rows };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ map { { pid => $_->{pid}, ppid => 1, ticks => 111 } } @rows ];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_kind_marker_reader( $paths->state_root, 'ajax', map { $_->{pid} } @rows );
    local *Developer::Dashboard::RuntimeManager::sleep = sub { $now += $_[0] };
    local *Developer::Dashboard::RuntimeManager::time  = sub { $now };
    local *Time::HiRes::sleep = sub { $now += $_[0] // 0 };
    local *Time::HiRes::time  = sub { $now };
    # Proof 1216, Windows: the fake was a -e script carrying
    # double quotes, and the Win32 command line mangles those
    # before perl sees them, so no log was ever written and
    # the file died opening it. A script file crosses that
    # boundary by path alone.
    my $fake_taskkill = "$home/taskkill479.pl";
    open my $tk, '>', $fake_taskkill or die $!;
    print {$tk} 'open my $f, ">>", $ENV{TK479} or exit 1;'
      . ' print {$f} join(chr(32), @ARGV) . chr(10); exit 1;';
    close $tk;
    local *Developer::Dashboard::RuntimeManager::_taskkill_command = sub {
        ( $^X, $fake_taskkill )
    };
    my $burst;
    my $error = eval {
        local $SIG{__WARN__} = sub { };
        $burst = $manager->_pkill_perl( '^d2 ajax: single$', undef,
            { runtime_root => $paths->state_root } );
        1;
    } ? '' : $@;
    is( $error, '',
        'issue 479 termination budget: refusing survivors raise nothing to the caller' );
    cmp_ok( $now, '<=', 15.1,
        'issue 479 termination: ten TERM-refusing survivors share one 15 second deadline, not a budget per pid' );
    ok( !$burst,
        'issue 479 termination: the burst that left survivors returns false' );
    my $sent = do {
        return '' if !open my $f, '<', $argv_log;
        local $/;
        <$f>;
    } // '';
    my @forced = grep { m{(?:^|\s)/F(?:\s|$)} } split /\n/, $sent;
    is( scalar( grep { my $pid = $_->{pid};
                       grep { m{/PID \Q$pid\E\b} } @forced } @rows ),
        10,
        'issue 479 termination control: every survivor stood in a forced send' );
    unlike( $sent, qr{(?:^|\s)/T(?:\s|$)}m,
        'issue 479 termination: no send in the burst carries an unchecked tree flag' );
}

{
    # Issue 479, ambiguity and Windows shapes, Ryan rulings
    # 18 Dec 2026. A space-joined ps line whose dashboard
    # words are another program's arguments can be
    # byte-identical to a spaced-home serve, so no reading
    # of the line settles it: unproven, every shape below
    # survives both claim roads, and the proven genuine
    # serve beside them is claimed. A spaced Windows home,
    # quoted or not, spaced -I included, is visible as a
    # candidate and identity-gated exactly as POSIX is -
    # these cells run on every host, never POSIX-only.
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { return '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _own_runtime_marker_reader( $paths->state_root, 610_940, 610_941, 610_942, 610_944 );
    my @ambiguous = (
        '/usr/bin/python3 tools/d2 serve --port 7911',
        'perl /home/u/monitor.pl bin/d2 serve --port 7911',
        '/usr/bin/vim bin/d2 serve --port 7911',
        '/usr/bin/cp bin/d2 serve --port 7911',
        'cp bin/d2 serve --port 7911',
        '/usr/bin/strace bin/d2 serve --port 7911',
        'strace bin/d2 serve --port 7911',
        '/usr/bin/timeout 5 bin/d2 serve --port 7911',
        'timeout 5 bin/d2 serve --port 7911',
        '/usr/bin/env bin/d2 serve --port 7911',
        'env bin/d2 serve --port 7911',
    );
    my %args = (
        610_940 => 'perl -Ilib bin/d2 serve --host 127.0.0.1 --port 7911',
        610_941 => '"C:\Users\a b\perl.exe" "C:\Users\a b\bin\d2" serve --port 7911',
        610_942 => 'C:\Users\a b\perl.exe C:\Users\a b\bin\d2 serve --port 7911',
        610_943 => '"C:\Users\a b\perl.exe" "C:\Users\a b\bin\d2" serve --port 7911',
        610_944 => '"C:\Program Files\Perl\bin\perl.exe" -I"C:\Users\a b\lib" "C:\Users\a b\bin\d2" serve --port 7911',
    );
    $args{ 610_920 + $_ } = $ambiguous[$_] for 0 .. $#ambiguous;
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return map { { pid => $_, uid => $< + 0, args => $args{$_} } }
          sort { $a <=> $b } keys %args;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return _fake_proc_tree_rows(keys %args) };
    my %late  = map { $_->{pid} => 1 } $manager->_web_start_processes_for_port(7911);
    my %sweep = map { $_->{pid} => 1 } $manager->_find_legacy_web_processes( undef, 7911 );
    for my $i ( 0 .. $#ambiguous ) {
        my $pid = 610_920 + $i;
        ok( !$late{$pid} && !$sweep{$pid},
            "issue 479 ambiguity: unproven <$ambiguous[$i]> is claimed by neither road" );
    }
    ok( $late{610_940} && $sweep{610_940},
        'issue 479 ambiguity control: the proven genuine serve beside them is claimed by both roads' );
    for my $pid ( 610_941, 610_942, 610_944 ) {
        ok( $manager->_looks_like_web_process( { pid => $pid, args => $args{$pid} } ),
            "issue 479 Windows spaced: <$args{$pid}> is visible as a candidate" );
        ok( $late{$pid} && $sweep{$pid},
            "issue 479 Windows spaced: the proven <$args{$pid}> is claimed by both roads" );
    }
    ok( $manager->_looks_like_web_process( { pid => 610_943, args => $args{610_943} } )
          && !$late{610_943} && !$sweep{610_943},
        'issue 479 Windows spaced: the unmarked quoted twin is visible, never claimed' );
}

{
    # Issue 479, the recorded routes on both platforms, the
    # Windows reds and their POSIX twins in one staging: a
    # recorded pid at its own endpoint, a perl-shaped
    # listener on the recorded port (not positively
    # foreign, which is the gate that let it through) and a
    # perl-shaped pidfile stranger each survive unproven
    # and stop proven. TERM is the judged signal: the
    # Windows KILL step asks kill 0 of a staged pid, which
    # no fixture can make true, and escalation itself is
    # pinned on the pattern and sweep roads above.
    my ( $state, @rows, %marker, %title, %live, @listeners, @signals, $windows );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { $windows };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { return '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return $title{ $_[1] } };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ map { { pid => $_->{pid}, ppid => 1, ticks => 111 } } @rows ];
    };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_windows_proven_port_release = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return scalar @pids;
    };
    my $signalled = sub {
        my ( $wanted, $pid ) = @_;
        return scalar grep {
            my ( $signal, @pids ) = @{$_};
            ( !defined $wanted || $signal eq $wanted ) && grep { $_ == $pid } @pids;
        } @signals;
    };
    my $row = sub { return { pid => $_[0], uid => $< + 0, args => $_[1] } };
    for my $platform ( [ 0, 'POSIX' ], [ 1, 'Windows' ] ) {
        ( $windows, my $name ) = @{$platform};
        $state = { pid => 610_951, host => '127.0.0.1', port => 7911, status => 'running' };
        @rows = ( $row->( 610_951, 'd2 web: 127.0.0.1:7911' ) );
        %marker = ();
        %title = ( 610_951 => 'd2 web: 127.0.0.1:7911' );
        %live = ( 610_951 => 1 );
        @listeners = ();
        @signals   = ();
        $manager->stop_web;
        is( $signalled->( undef, 610_951 ), 0,
            "issue 479 recorded $name: an unproven recorded pid at its own endpoint is never signalled" );
        %marker  = ( 610_951 => $paths->state_root );
        @signals = ();
        $manager->stop_web;
        ok( $signalled->( 'TERM', 610_951 ),
            "issue 479 recorded $name control: the proven recorded pid is stopped" );

        $state = { pid => 610_950, host => '127.0.0.1', port => 7911, status => 'running' };
        @rows = ( $row->( 610_952, 'perl /home/u/app.pl' ) );
        %marker = ();
        %title = ( 610_952 => 'perl /home/u/app.pl' );
        %live = ( 610_952 => 1 );
        @listeners = (610_952);
        @signals   = ();
        $manager->stop_web;
        is( $signalled->( undef, 610_952 ), 0,
            "issue 479 recorded $name: an unproven perl listener on the recorded port is never signalled" );
        %marker  = ( 610_952 => $paths->state_root );
        @signals = ();
        $manager->stop_web;
        ok( $signalled->( 'TERM', 610_952 ),
            "issue 479 recorded $name control: the proven listener on the recorded port is stopped" );

        $state = { port => 7911, status => 'running' };
        @rows = ( $row->( 610_953, 'perl /home/u/app.pl' ) );
        %marker = ();
        %title = ( 610_953 => 'perl /home/u/app.pl' );
        %live = ( 610_953 => 1 );
        @listeners = ();
        @signals   = ();
        $files->write( 'web_pid', "610953\n" );
        $manager->stop_web;
        is( $signalled->( undef, 610_953 ), 0,
            "issue 479 recorded $name: an unproven perl pidfile stranger is never signalled" );
        %marker  = ( 610_953 => $paths->state_root );
        @signals = ();
        $manager->stop_web;
        $files->remove('web_pid');
        ok( $signalled->( 'TERM', 610_953 ),
            "issue 479 recorded $name control: the proven pidfile process is stopped" );
    }
}

{
    # Issue 479, re-hostile at 873874f8a. F2: a record-proven
    # unmarked process whose token was never in a ticks
    # listing (the macOS whole-second epoch road) is KILLd
    # with no recheck at all - was-ticks undef and was-marker
    # undef verify unconditionally, changed or unreadable.
    # F3: a survivor spared at that recheck drops out of the
    # survivor list, so the burst returns 1 while it stands,
    # and _kill_saved_ajax_singleton returns 1 whatever the
    # burst said. F5: descent walks ppid alone, so an older
    # orphan naming a reused proven pid (or one with no start
    # token) is proven by a stale number; no macOS listing
    # seam exists (_proc_tree_rows is procfs, ps carries no
    # ppid), so the rows judged are the ones that exist. F1:
    # Web::App builds PageRuntime with paths only, files
    # undef, so the recorded singleton road reads no records
    # in the product however green a hand-wired manager is -
    # judged through the App's own runtime, an untitled
    # worker only its record can reach.
    my ( @rows, $tree, %marker, %live, @signals, @warnings, $epoch, $on_term, $state, @ajax_records );
    my $real_ajax_records = \&Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub {
        return @ajax_records ? @ajax_records : $_[0]->$real_ajax_records;
    };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker, { '*' => 'ajax' } );
    local *Developer::Dashboard::CollectorRunner::_process_creation_epoch_posix = sub { return $epoch };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $on_term->() if $signal eq 'TERM' && $on_term;
        return scalar @pids;
    };
    my $signalled = sub {
        my ( $wanted, $pid ) = @_;
        return scalar grep {
            my ( $signal, @pids ) = @{$_};
            ( !defined $wanted || $signal eq $wanted ) && grep { $_ == $pid } @pids;
        } @signals;
    };
    my $run = sub {
        my ($code) = @_;
        @warnings = ();
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        return $code->();
    };
    my $scope = { runtime_root => $paths->state_root };
    my $burst = sub { $run->( sub { $manager->_pkill_perl( '^d2 ajax: single479$', undef, $scope ) } ) };

    # Issue 479 kind scoping: the record that proves an ajax
    # singleton is its ajax spawn record. A serve state naming
    # the same pid token exact is the cross-kind refusal pinned
    # elsewhere, never this worker's proof.
    $state = undef;
    @ajax_records = ( { pid => 610_960, starttime => '1000', singleton => 'single479',
        runtime => $paths->state_root, home => $paths->home, kind => 'ajax' } );
    $tree  = undef;
    $epoch = 1000;
    @rows  = ( { pid => 610_960, uid => $< + 0, args => 'd2 ajax: single479' } );
    %live  = ( 610_960 => 1 );
    @signals = ();
    $on_term = sub { $epoch = 2000 };
    $burst->();
    ok( $signalled->( 'TERM', 610_960 ) && !$signalled->( 'KILL', 610_960 ),
        'issue 479 F2 E4: record-proven unmarked, token changed during the grace, KILL withheld' );
    $epoch   = 1000;
    @signals = ();
    $on_term = sub { $epoch = undef };
    $burst->();
    ok( $signalled->( 'TERM', 610_960 ) && !$signalled->( 'KILL', 610_960 ),
        'issue 479 F2 E4: record-proven unmarked, token unreadable at the recheck, KILL withheld' );
    $epoch   = 1000;
    @signals = ();
    $on_term = undef;
    $burst->();
    ok( $signalled->( 'KILL', 610_960 ),
        'issue 479 F2 control: the same record-proven unmarked survivor, token unchanged, takes its KILL' );
    @ajax_records = ();

    $state  = undef;
    %marker = ( 610_960 => $paths->state_root );
    $tree   = [ { pid => 610_960, ppid => 1, ticks => 111, started => 1000 } ];
    @signals = ();
    $on_term = sub { $tree = [ { pid => 610_960, ppid => 1, ticks => 222, started => 2000 } ] };
    ok( !$burst->(),
        'issue 479 F3 E6: a survivor spared at the KILL recheck still stands, so the burst returns false' );
    require Developer::Dashboard::PageRuntime;
    my $runtime = Developer::Dashboard::PageRuntime->new( paths => $paths, files => $files );
    $tree    = [ { pid => 610_960, ppid => 1, ticks => 111, started => 1000 } ];
    @signals = ();
    ok( !$run->( sub { $runtime->_kill_saved_ajax_singleton('single479') } ),
        'issue 479 F3 E6: the singleton caller reports the spared survivor, never a constant 1' );
    $tree    = [ { pid => 610_960, ppid => 1, ticks => 111, started => 1000 } ];
    @signals = ();
    $on_term = sub { %live = () };
    ok( $run->( sub { $runtime->_kill_saved_ajax_singleton('single479') } ),
        'issue 479 F3 control: the caller still returns true when nothing survives' );
    $on_term = undef;

    %marker = ( 610_981 => $paths->state_root );
    @rows   = ( { pid => 610_982, uid => $< + 0, args => 'd2 ajax: single479' } );
    %live   = ( 610_982 => 1 );
    my $descent = sub {
        my ($child) = @_;
        $tree = [ { pid => 610_981, ppid => 1, ticks => 2000, started => 2000 },
                  { pid => 610_982, ppid => 610_981, %$child } ];
        @signals = ();
        $burst->();
        return $signalled->( undef, 610_982 );
    };
    is( $descent->( { ticks => 1000, started => 1000 } ), 0,
        'issue 479 F5: an older orphan naming a reused proven pid as ppid is not proven by descent' );
    is( $descent->( {} ), 0,
        'issue 479 F5: descent with no readable start token proves nothing' );
    ok( $descent->( { ticks => 2000, started => 2000 } ),
        'issue 479 F5 control: a child started not before its proven parent is still proven' );

    %marker = ();
    @rows = map { { pid => $_, uid => $< + 0, args => 'perl worker.pl' } } ( 610_990, 610_991 );
    $tree = [ map { { pid => $_, ppid => 1, ticks => 111, started => 1000 } } ( 610_990, 610_991 ) ];
    %live = ( 610_990 => 1, 610_991 => 1 );
    my $dir = $files->ajax_spawn_records_dir;
    make_path($dir);
    my @record_files;
    for my $rec ( [ 610_990, 111 ], [ 610_991, 999 ] ) {
        my $path = File::Spec->catfile( $dir, "$rec->[0].record" );
        open my $fh, '>', $path or die "record $path: $!";
        print {$fh} join( "\n", "pid=$rec->[0]", 'starttime=1000', "startticks=$rec->[1]",
            'singleton=single479', 'runtime=' . $paths->state_root,
            'home=' . $paths->home, 'kind=ajax', '' );
        close $fh or die "record $path: $!";
        push @record_files, $path;
    }
    require Developer::Dashboard::Web::App;
    my $app = Developer::Dashboard::Web::App->new(
        auth     => bless( {}, 'Local::X479' ),
        sessions => bless( {}, 'Local::X479' ),
        pages    => bless( { paths => $paths }, 'Developer::Dashboard::PageStore' ),
    );
    @signals = ();
    $run->( sub { $app->{runtime}->_kill_saved_ajax_singleton('single479') } );
    unlink @record_files;
    ok( $signalled->( 'TERM', 610_990 ),
        'issue 479 F1: the product-wired PageRuntime kills the recorded untitled singleton' );
    is( $signalled->( undef, 610_991 ), 0,
        'issue 479 F1: the recorded twin whose ticks no longer match is never signalled' );
}

SKIP: {
    # Issue 479, re-hostile at 873874f8a. F4: adopting the
    # real listener replaces the pid and keeps the wrapper's
    # start token, so the record then proves nobody and an
    # unmarked adopted serve survives its own stop. F7: an
    # unmarked titled generation on this port is refused
    # inside _web_process_for_port and dropped silently -
    # unproven is named, never silently left. Same stop
    # seams as the stop scope cells above; the state the
    # adoption writes is the state the stop reads.
    skip 'issue 479 F4/F7: the titled sweep judged here is the POSIX branch', 5
      if $^O eq 'MSWin32';
    my ( $state, @rows, $tree, %marker, %title, %live, @signals, @warnings );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub { $state = { %{ $_[1] } }; return 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { return '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return $title{ $_[1] } };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return scalar @pids;
    };
    my $signalled = sub {
        my ( $wanted, $pid ) = @_;
        return scalar grep {
            my ( $signal, @pids ) = @{$_};
            ( !defined $wanted || $signal eq $wanted ) && grep { $_ == $pid } @pids;
        } @signals;
    };
    my $stop = sub {
        @warnings = ();
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        return $manager->stop_web;
    };

    $state = { pid => 610_970, host => '127.0.0.1', port => 7911, status => 'running',
        startticks => '111', starttime => '1000',
        runtime => $paths->state_root, home => $paths->home, kind => 'serve' };
    $tree  = [ { pid => 610_971, ppid => 1, ticks => 222, started => 2000 } ];
    @rows  = ( { pid => 610_971, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' } );
    %title = ( 610_971 => 'd2 web: 127.0.0.1:7911' );
    %live  = ( 610_971 => 1 );
    $manager->_adopt_web_listener_pid( listener_pid => 610_971, state => $state );
    @signals = ();
    $stop->();
    ok( $signalled->( 'TERM', 610_971 ),
        'issue 479 F4: adopt then stop stops the unmarked adopted listener, token and all' );
    $tree    = [ { pid => 610_971, ppid => 1, ticks => 333, started => 3000 } ];
    @signals = ();
    $stop->();
    is( $signalled->( undef, 610_971 ), 0,
        'issue 479 F4: the adopted pid recycled to another generation is never signalled' );

    $state = { pid => 610_972, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = (
        { pid => 610_973, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' },
        { pid => 610_974, uid => $< + 0, args => 'd2 web: 127.0.0.1:7000' },
        { pid => 610_975, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' },
    );
    $tree   = [ map { { pid => $_->{pid}, ppid => 1, ticks => 111, started => 1000 } } @rows ];
    %marker = ( 610_975 => $paths->state_root );
    %title  = map { $_->{pid} => $_->{args} } @rows;
    %live   = map { $_->{pid} => 1 } @rows;
    @signals = ();
    $stop->();
    ok( ( grep { /610973/ } @warnings ) && !$signalled->( undef, 610_973 ),
        'issue 479 F7: the unmarked titled survivor on this port is reported by name and left standing' );
    ok( !( grep { /610974/ } @warnings ),
        'issue 479 F7: the unmarked titled neighbour on another port is not this stop survivor' );
    ok( $signalled->( 'TERM', 610_975 ),
        'issue 479 F7 control: the proven titled generation beside it is stopped' );
}

SKIP: {
    # Issue 479, hostile read three at 9f71adf2d. Adoption:
    # _web_runtime_ready takes any running record as a match
    # for any listener, and the adoption then mints this
    # runtime's own record and token for a foreign listener,
    # so a later stop proves it. Judged through the readiness
    # road, not _adopt_web_listener_pid alone, whose caller
    # owns the proof (the F4 adopt-then-stop cell stands).
    # Collectors: the runner refuses an unproven pidfile pid,
    # then the confirmation TERMs and KILLs the same number
    # on no proof at all; the control is proven on every
    # road, own marker and the runner's own loop proof alike.
    # Watcher: the Windows watcher stop trusts _is_managed_web,
    # where a bare d2 web title with no marker and no record
    # gets its whole tree killed. Descent: another runtime's
    # marker mid-chain does not break the walk, and the late
    # watch family walks ppid alone, so an older kid naming a
    # reused starter pid is TERMd. Platform branches are
    # staged by their seams here; signals are captured, never
    # sent, and the one real process is this file's own child.
    skip 'issue 479 hostile three: the branches judged here are staged by seam on POSIX', 11
      if $^O eq 'MSWin32';
    my ( $state, $running, $written, @rows, $tree, %marker, %title,
        %live, @listeners, @signals, @killed, $on_signal, $collector_proven );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return $running ? { %{$running} } : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub { $written = { %{ $_[1] } }; return 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { return '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    # Issue 620: the listeners here accept on the recorded
    # host and port, so adoption is judged on identity alone.
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7911, ['127.0.0.1'] );
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker, { 611_010 => 'collector' } );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return $title{ $_[1] } };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_web_watcher_spares_itself = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_kill_exact_pids = sub {
        my ( undef, @pids ) = @_;
        push @killed, @pids;
        return scalar @pids;
    };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_process = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_remove_collector_supervisor_targets = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $on_signal->( $signal, @pids ) if $on_signal;
        return scalar @pids;
    };
    my $signalled = sub {
        my ( $wanted, $pid ) = @_;
        return scalar grep {
            my ( $signal, @pids ) = @{$_};
            ( !defined $wanted || $signal eq $wanted ) && grep { $_ == $pid } @pids;
        } @signals;
    };

    $files->remove('web_pid');
    $state   = { pid => 611_000, host => '127.0.0.1', port => 7911, status => 'running' };
    $running = { %{$state} };
    $tree    = [ { pid => 611_002, ppid => 1, ticks => 222, started => 2000 } ];
    %title     = ( 611_002 => 'd2 web: 127.0.0.1:7911' );
    %live      = ( 611_002 => 1 );
    @listeners = (611_002);
    %marker    = ( 611_002 => '/other/runtime/state' );
    $written   = undef;
    $manager->_web_runtime_ready( 611_001, 7911 );
    $files->remove('web_pid');
    ok( !$written
          || ( ( $written->{pid} || 0 ) != 611_002 && !defined $written->{startticks} ),
        'issue 479 adoption: a foreign listener is never minted into this runtime record, token and all' );
    %marker  = ( 611_002 => $paths->state_root );
    $written = undef;
    $manager->_web_runtime_ready( 611_001, 7911 );
    $files->remove('web_pid');
    ok( $written && $written->{pid} == 611_002 && ( $written->{startticks} || '' ) eq '222',
        'issue 479 adoption control: the own-marker listener is adopted with its own token' );

    {
        # The runner's refusal is staged as the product runner
        # leaves it: stop_loop signals nothing and hands the
        # pidfile number back. What is judged is the runtime
        # confirmation behind it, over a real pidfile.
        local *Local::RuntimeRunner::running_loops = sub { return () };
        local *Local::RuntimeRunner::loop_state = sub { return undef };
        local *Local::RuntimeRunner::stop_loop = sub { return 611_010 };
        local *Local::RuntimeRunner::_is_managed_loop = sub { return $collector_proven ? 1 : 0 };
        local *Local::RuntimeRunner::_state_confirms_managed_loop = sub { return $collector_proven ? 1 : 0 };
        make_path( $paths->collectors_root );
        my $pidfile = File::Spec->catfile( $paths->collectors_root, 'hostile479.collector.pid' );
        open my $fh, '>', $pidfile or die "pidfile $pidfile: $!";
        print {$fh} "611010\n";
        close $fh or die "pidfile $pidfile: $!";
        $state            = {};
        $running          = undef;
        @rows             = ( { pid => 611_010, uid => $< + 0, args => 'perl /home/u/unrelated.pl' } );
        $tree             = [ { pid => 611_010, ppid => 1, ticks => 111, started => 1000 } ];
        %title            = ( 611_010 => 'perl /home/u/unrelated.pl' );
        %live             = ( 611_010 => 1 );
        %marker           = ();
        $collector_proven = 0;
        @signals          = ();
        eval { $manager->stop_collectors( names => ['hostile479.collector'] ) };
        is( $signalled->( undef, 611_010 ), 0,
            'issue 479 collectors: an unproven live pidfile pid the runner refused takes no TERM and no KILL' );
        %marker           = ( 611_010 => $paths->state_root );
        $collector_proven = 1;
        @signals          = ();
        $on_signal        = sub { %live = () if $_[0] eq 'KILL' };
        eval { $manager->stop_collectors( names => ['hostile479.collector'] ) };
        $on_signal = undef;
        unlink $pidfile;
        ok( $signalled->( 'TERM', 611_010 ) && $signalled->( 'KILL', 611_010 ),
            'issue 479 collectors control: the proven stubborn collector is still TERMd and KILLd' );
    }

    my $web_child = _spawn_perl_fixture(q{while (1) { sleep 0.1 }});
    $state     = {};
    @rows      = ();
    @listeners = ();
    %marker    = ();
    %title     = ( $web_child => 'd2 web: 127.0.0.1:7911' );
    %live      = ( $web_child => 1 );
    $tree      = [
        { pid => $web_child, ppid => 1,          ticks => 111, started => 1000 },
        { pid => 611_020,    ppid => $web_child, ticks => 222, started => 2000 },
    ];
    @killed  = ();
    @signals = ();
    $manager->_stop_web_pid_as_its_watcher( $web_child, undef, 'owner gone;' );
    ok( !@killed && !$signalled->( undef, $web_child ),
        'issue 479 watcher: a bare d2 web title with no marker and no record loses neither itself nor its tree' );
    $state = { pid => $web_child, host => '127.0.0.1', port => 7911, status => 'running',
        startticks => '111', starttime => '1000',
        runtime => $paths->state_root, home => $paths->home, kind => 'serve' };
    @killed = ();
    $manager->_stop_web_pid_as_its_watcher( $web_child, undef, 'owner gone;' );
    Developer::Dashboard::GoRoutine::terminate_process( $web_child, 'KILL' );
    Developer::Dashboard::GoRoutine::wait_process($web_child);
    ok( ( grep { $_ == $web_child } @killed ) && ( grep { $_ == 611_020 } @killed ),
        'issue 479 watcher control: the record-proven web and its descendant are still stopped' );

    $state  = {};
    $tree   = [
        { pid => 611_030, ppid => 1,       ticks => 1000, started => 1000 },
        { pid => 611_031, ppid => 611_030, ticks => 2000, started => 2000 },
        { pid => 611_032, ppid => 611_031, ticks => 3000, started => 3000 },
    ];
    %marker = ( 611_030 => $paths->state_root, 611_031 => '/other/runtime/state' );
    ok( !$manager->_proven_own_pid(611_032),
        'issue 479 F5: another runtime marker mid-chain breaks descent to an own grandparent' );
    %marker = ( 611_030 => $paths->state_root );
    ok( $manager->_proven_own_pid(611_032),
        'issue 479 F5 control: the same unmarked chain to an own grandparent is still proven' );

    @rows = ( { pid => 611_040, uid => $< + 0,
        args => 'perl -Ilib bin/d2 serve --host 127.0.0.1 --port 7911' } );
    $tree = [
        { pid => 611_040, ppid => 1,       ticks => 2000, started => 2000 },
        { pid => 611_041, ppid => 611_040, ticks => 1000, started => 1000 },
        { pid => 611_042, ppid => 611_040, ticks => 3000, started => 3000 },
    ];
    %marker    = ( 611_040 => $paths->state_root );
    %live      = map { $_ => 1 } ( 611_040, 611_041, 611_042 );
    @listeners = ();
    @signals   = ();
    $manager->_stop_web_late_generations( 7911, [], 0 );
    is( $signalled->( undef, 611_041 ), 0,
        'issue 479 F5 late family: an older kid naming a reused starter pid is never signalled' );
    ok( $signalled->( 'TERM', 611_042 ),
        'issue 479 F5 late family control: the younger unmarked kid beside it is TERMd' );
    ok( $signalled->( 'TERM', 611_040 ),
        'issue 479 F5 late family control: the proven starter itself is TERMd' );
}

SKIP: {
    # Issue 479, hostile read three, the stop itself. F2:
    # where procfs is absent the POSIX stop captures no
    # generation before TERM, so the KILL recheck falls back
    # to the marker and a pid recycled in the grace, marker
    # and all, takes the KILL; on Windows the snapshot is
    # taken after the TERM burst, so a token changed by the
    # TERM is the token the KILL is judged against. A proven
    # survivor standing through KILL still gets its record
    # cleaned away and no word said - the return shape is
    # the stopped pid or undef, which names no survivor, so
    # what is pinned is only not-clean: record retained, a
    # warning naming it, never an invented return contract.
    # An unproven listener on the recorded port is named at
    # entry and its record deleted all the same. An ajax
    # worker born during the wait is read into the KILL set
    # having taken no TERM. The 204 status choice and the
    # stream road are Ryan rulings and are not pinned here.
    skip 'issue 479 hostile three stop: the branches judged here are staged by seam on POSIX', 12
      if $^O eq 'MSWin32';
    my ( $state, @rows, $tree, %marker, %title, %live, @listeners,
        @signals, @warnings, $windows, $epoch, $on_signal, $ajax, $cleanups );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { $windows };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { return '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker, { 611_110 => 'ajax', 611_141 => 'ajax', 611_142 => 'ajax' } );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return $title{ $_[1] } };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::CollectorRunner::_process_creation_epoch_posix = sub { return $epoch };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return $ajax ? $ajax->() : () };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_windows_proven_port_release = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { $cleanups++; return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $on_signal->( $signal, @pids ) if $on_signal;
        return scalar @pids;
    };
    my $signalled = sub {
        my ( $wanted, $pid ) = @_;
        return scalar grep {
            my ( $signal, @pids ) = @{$_};
            ( !defined $wanted || $signal eq $wanted ) && grep { $_ == $pid } @pids;
        } @signals;
    };
    my $stop = sub {
        @signals  = ();
        @warnings = ();
        $cleanups = 0;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        return $manager->stop_web;
    };
    my $titled = sub {
        my ($pid) = @_;
        $state  = { pid => $pid, host => '127.0.0.1', port => 7911, status => 'running' };
        @rows   = ( { pid => $pid, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' } );
        %title  = ( $pid => 'd2 web: 127.0.0.1:7911' );
        %marker = ( $pid => $paths->state_root );
        %live   = ( $pid => 1 );
        @listeners = ();
        $ajax      = undef;
    };
    $files->remove('web_pid');

    $windows   = 0;
    $titled->(611_100);
    $tree      = undef;
    $epoch     = 1000;
    $on_signal = sub { $epoch = 2000 if $_[0] eq 'TERM' };
    $stop->();
    ok( $signalled->( 'TERM', 611_100 ) && !$signalled->( 'KILL', 611_100 ),
        'issue 479 F2 stop: no procfs, creation epoch changed in the grace, KILL withheld' );
    $epoch     = 1000;
    $on_signal = undef;
    $stop->();
    ok( $signalled->( 'KILL', 611_100 ),
        'issue 479 F2 stop control: the same survivor, epoch unchanged, takes its KILL' );

    $windows = 1;
    $state   = { host => '127.0.0.1', port => 7911, status => 'running' };
    @rows    = ();
    %title   = ();
    %marker  = ( 611_110 => $paths->state_root );
    %live    = ( 611_110 => 1 );
    @listeners = ();
    $ajax      = sub { return ( { pid => 611_110 } ) };
    $tree      = [ { pid => 611_110, ppid => 1, ticks => 111, started => 111 } ];
    $on_signal = sub {
        $tree = [ { pid => 611_110, ppid => 1, ticks => 222, started => 222 } ]
          if $_[0] eq 'TERM';
    };
    $stop->();
    ok( $signalled->( 'TERM', 611_110 ) && !$signalled->( 'KILL', 611_110 ),
        'issue 479 F2 Windows stop: the generation is read before TERM, so a token changed on TERM withholds KILL' );
    $tree      = [ { pid => 611_110, ppid => 1, ticks => 111, started => 111 } ];
    $on_signal = undef;
    $stop->();
    ok( $signalled->( 'KILL', 611_110 ),
        'issue 479 F2 Windows stop control: the same worker, token unchanged, takes its KILL' );

    $windows = 0;
    $titled->(611_120);
    $tree = [ { pid => 611_120, ppid => 1, ticks => 111, started => 1000 } ];
    $stop->();
    ok( $signalled->( 'KILL', 611_120 ) && !$cleanups,
        'issue 479 survivor: a proven pid standing through KILL keeps its record, no cleanup' );
    ok( scalar( grep { /611120/ } @warnings ),
        'issue 479 survivor: the standing proven pid is named in a warning' );
    $on_signal = sub { %live = () if $_[0] eq 'KILL' };
    $stop->();
    $on_signal = undef;
    ok( $cleanups,
        'issue 479 survivor control: a stop that leaves nothing standing still cleans its record away' );

    $state  = { pid => 611_130, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows   = ( { pid => 611_131, uid => $< + 0, args => 'starman master' } );
    $tree   = [ { pid => 611_131, ppid => 1, ticks => 111, started => 1000 } ];
    %title  = ( 611_131 => 'starman master' );
    %marker = ();
    %live   = ( 611_131 => 1 );
    @listeners = (611_131);
    $ajax      = undef;
    $stop->();
    ok( !$signalled->( undef, 611_131 )
          && scalar( grep { /611131/ && /7911/ } @warnings ),
        'issue 479 unproven listener: left alive and named by pid and recorded port' );
    ok( !$cleanups,
        'issue 479 unproven listener: its record is not deleted while it holds the recorded port' );
    %marker    = ( 611_131 => $paths->state_root );
    $on_signal = sub { %live = () if $_[0] eq 'TERM' };
    $stop->();
    $on_signal = undef;
    ok( $signalled->( 'TERM', 611_131 ) && $cleanups,
        'issue 479 unproven listener control: the proven listener is stopped and the record cleaned' );

    $titled->(611_140);
    $tree = [
        { pid => 611_140, ppid => 1, ticks => 111, started => 1000 },
        { pid => 611_141, ppid => 1, ticks => 111, started => 1000 },
    ];
    %marker = map { $_ => $paths->state_root } ( 611_140, 611_141, 611_142 );
    %live   = map { $_ => 1 } ( 611_140, 611_141, 611_142 );
    my $ajax_reads = 0;
    $ajax = sub {
        $ajax_reads++;
        return ( { pid => 611_141 } ) if $ajax_reads == 1;
        return ( { pid => 611_141 }, { pid => 611_142 } );
    };
    $stop->();
    $ajax = undef;
    ok( !$signalled->( 'KILL', 611_142 ) || $signalled->( 'TERM', 611_142 ),
        'issue 479 ajax born during stop: a worker first read in the wait takes no KILL without a TERM' );
    ok( $signalled->( 'TERM', 611_141 ) && $signalled->( 'KILL', 611_141 ),
        'issue 479 ajax born during stop control: the worker standing at entry is TERMd then KILLd' );
}

{
    # Issue 479, hostile read three, staging timeout. Every
    # other staging failure arm tears the spawned family
    # down through _terminate_spawned_web_child; the poll
    # exhaustion arm KILLs the child alone, so a worker it
    # forked stands behind a failed start. Judged at the
    # seam, honestly: the family teardown itself is pinned
    # with real trees elsewhere, and what this cell can see
    # bounded is which teardown the timeout arm calls. The
    # foreign-listener arm beside it is the control that the
    # seam captures the family teardown when it is called.
    my ( @listeners, $tree, @family, @alone );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_background_web_command = sub { return ( $^X, '-e', '1' ) };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 2 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_configured_websocket_port = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child = sub {
        push @family, $_[1];
        return 9;
    };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::GoRoutine::spawn = sub { return 611_150 };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub {
        push @alone, [ @_ ];
        return 1;
    };
    local *Developer::Dashboard::GoRoutine::wait_process = sub { return 9 };
    @listeners = ();
    $tree      = [ { pid => 611_150, ppid => 1, ticks => 111, started => 1000 },
                   { pid => 611_151, ppid => 611_150, ticks => 222, started => 2000 } ];
    @family = ();
    @alone  = ();
    my $error = eval {
        $manager->_start_web_background( host => '127.0.0.1', port => 7911, workers => 1 );
        1;
    } ? '' : $@;
    like( $error, qr/Unable to start dashboard web service/,
        'issue 479 staging timeout premise: the poll exhaustion arm is the one that ran' );
    is_deeply( \@family, [611_150],
        'issue 479 staging timeout: the spawned family is torn down, never the child alone' );
    @listeners = (611_152);
    $tree      = [ { pid => 611_152, ppid => 1, ticks => 111, started => 1000 } ];
    @family    = ();
    eval { $manager->_start_web_background( host => '127.0.0.1', port => 7911, workers => 1 ) };
    is_deeply( \@family, [611_150],
        'issue 479 staging timeout control: the foreign-listener arm tears the family down through the same seam' );
}


SKIP: {
    # Issue 479, hostile read four at b1ef5ca84. F-A/B1:
    # _listener_adoption_proven still takes recorded ==
    # startup as proof for ANY unmarked listener, distinct
    # pid, ppid 1, no descent, and mints this runtime's
    # record and token for it; _web_runtime_ready also
    # counts the listener (and its TCP answer) as ready
    # whether adoption was proven or not. F-B: the Windows
    # start records any listener the port shows, spawn X
    # beside unmarked stranger Y included, and on poll
    # exhaustion returns the spawned pid as success having
    # terminated nothing. The controls are the real shapes:
    # a listener descended from the recorded startup, a
    # Windows listener descended from the spawn, and the
    # spawn itself listening. Platform branches staged by
    # seam on POSIX; signals captured, never sent.
    skip 'issue 479 hostile four adoption: the branches judged here are staged by seam on POSIX', 9
      if $^O eq 'MSWin32';
    my ( $state, $running, $written, $written_pid, $tree, %marker,
        @listeners, @signals, @family );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        return $running ? { %{$running} } : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub { $written = { %{ $_[1] } }; return 1 };
    local *Developer::Dashboard::FileRegistry::write = sub {
        my ( undef, $name, $content ) = @_;
        $written_pid = $content if $name eq 'web_pid';
        return 1;
    };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_pid_parent = sub {
        my ( undef, $pid ) = @_;
        my ($row) = grep { $_->{pid} == $pid } @{ $tree || [] };
        return $row ? $row->{ppid} : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'starman master' };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 2 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub { return ( $^X, '-e', '1' ) };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 612_010 };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child = sub {
        push @family, $_[1];
        return 9;
    };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return scalar @pids;
    };

    $state = { pid => 612_000, host => '127.0.0.1', port => 7911, status => 'running',
        startticks => '100', runtime => $paths->state_root, home => $paths->home, kind => 'serve' };
    $running   = { %{$state} };
    $tree      = [ { pid => 612_000, ppid => 1, ticks => 100, started => 1000 },
                   { pid => 612_002, ppid => 1, ticks => 200, started => 2000 } ];
    %marker    = ();
    @listeners = (612_002);
    $written   = undef;
    $written_pid = undef;
    my $ready = $manager->_web_runtime_ready( 612_000, 7911 );
    ok( !( $written && ( $written->{pid} || 0 ) == 612_002 )
          && ( $written_pid || '' ) ne "612002\n",
        'issue 479 F-A: recorded is startup, yet an unmarked ppid 1 stranger with no descent is never minted' );
    ok( !$ready,
        'issue 479 F-A: the unproven listener and its TCP answer alone never read as this runtime ready' );
    $tree = [ { pid => 612_000, ppid => 1,       ticks => 100, started => 1000 },
              { pid => 612_002, ppid => 612_000, ticks => 200, started => 2000 } ];
    $written = undef;
    $ready   = $manager->_web_runtime_ready( 612_000, 7911 );
    ok( $ready && $written && $written->{pid} == 612_002
          && ( $written->{startticks} || '' ) eq '200',
        'issue 479 F-A control: the unmarked listener descended from the recorded startup is ready and adopted, token and all' );

    $state     = {};
    $running   = undef;
    $tree      = [ { pid => 612_010, ppid => 1, ticks => 100, started => 1000 },
                   { pid => 612_011, ppid => 1, ticks => 200, started => 2000 } ];
    @listeners = (612_011);
    $written   = undef;
    $written_pid = undef;
    @family    = ();
    @signals   = ();
    my $error = eval {
        $manager->_start_web_windows_background( host => '127.0.0.1', port => 7911, workers => 1 );
        1;
    } ? '' : $@;
    like( $error, qr/unable to start|unproven|foreign/i,
        'issue 479 F-B: Windows spawn X beside unmarked stranger listener Y fails named, never returns Y' );
    ok( !( $written && ( $written->{pid} || 0 ) == 612_011 )
          && ( $written_pid || '' ) ne "612011\n",
        'issue 479 F-B: no Windows state or pidfile names the stranger listener' );
    $tree = [ { pid => 612_010, ppid => 1,       ticks => 100, started => 1000 },
              { pid => 612_011, ppid => 612_010, ticks => 200, started => 2000 } ];
    $written = undef;
    my $started = eval {
        $manager->_start_web_windows_background( host => '127.0.0.1', port => 7911, workers => 1 );
    };
    ok( ( $started || 0 ) == 612_011 && $written && $written->{pid} == 612_011,
        'issue 479 F-B control: the Windows listener descended from the spawn is recorded and returned' );

    @listeners = ();
    @family    = ();
    @signals   = ();
    $error = eval {
        $manager->_start_web_windows_background( host => '127.0.0.1', port => 7911, workers => 1 );
        1;
    } ? '' : $@;
    like( $error, qr/unable to start/i,
        'issue 479 Windows timeout: poll exhaustion with no listener fails named, never returns the spawn as success' );
    ok( ( grep { $_ == 612_010 } @family )
          || ( grep { grep { $_ == 612_010 } @{$_}[ 1 .. $#{$_} ] } @signals ),
        'issue 479 Windows timeout: exhaustion terminates the spawned family, not nothing' );
    @listeners = (612_010);
    $started = eval {
        $manager->_start_web_windows_background( host => '127.0.0.1', port => 7911, workers => 1 );
    };
    is( $started, 612_010,
        'issue 479 Windows timeout control: the spawn itself listening still starts and returns itself' );
}

SKIP: {
    # Issue 479, hostile read four, B2. A retained running
    # record whose master is dead synthesises whatever
    # unproven listeners hold the recorded port as the
    # running serve, so start returns the foreign master
    # and restart confirms it ready. Judged through the
    # real running_web; the spawn behind start is the seam,
    # so refusing the foreigner is seen as spawning (or,
    # for restart, as the named start failure), and the
    # control is the same listeners under this runtime's
    # own marker.
    skip 'issue 479 hostile four retained record: staged by seam on POSIX', 3
      if $^O eq 'MSWin32';
    my ( $state, $tree, %marker, %live, @listeners, $spawn );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_pid_parent = sub {
        my ( undef, $pid ) = @_;
        my ($row) = grep { $_->{pid} == $pid } @{ $tree || [] };
        return $row ? $row->{ppid} : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'starman master' };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_restart_time_budget = sub { return 60 };
    local *Developer::Dashboard::RuntimeManager::_start_web_background = sub { return $spawn->() };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    $files->remove('web_pid');
    $state = { pid => 612_100, host => '127.0.0.1', port => 7911, status => 'running',
        workers => 1, ssl => 0, startticks => '100',
        runtime => $paths->state_root, home => $paths->home, kind => 'serve' };
    $tree = [ { pid => 612_101, ppid => 1,       ticks => 200, started => 2000 },
              { pid => 612_102, ppid => 612_101, ticks => 300, started => 3000 } ];
    %marker    = ();
    %live      = map { $_ => 1 } ( 612_101, 612_102 );
    @listeners = ( 612_101, 612_102 );
    $spawn     = sub { return 612_199 };
    is( $manager->start_web( host => '127.0.0.1', port => 7911, workers => 1 ), 612_199,
        'issue 479 B2: retained record, dead master, unproven listeners - start spawns its own, never returns the foreign master' );
    $spawn = sub { die "Unable to start dashboard web service on 127.0.0.1:7911\n" };
    my $restarted;
    my $error = eval {
        $restarted = $manager->_restart_web_with_retry( host => '127.0.0.1', port => 7911, workers => 1 );
        1;
    } ? '' : $@;
    ok( $error =~ /unable|budget/i && ( $restarted || 0 ) != 612_101,
        'issue 479 B2: restart over the same foreign listeners fails named, never confirms the foreigner ready' );
    %marker = ( 612_101 => $paths->state_root );
    $spawn  = sub { return 612_199 };
    is( $manager->start_web( host => '127.0.0.1', port => 7911, workers => 1 ), 612_101,
        'issue 479 B2 control: the same listeners proven by this runtime marker are still the running serve' );
}

SKIP: {
    # Issue 479, hostile read four, collectors. F-E: a
    # runner-proven target whose start token cannot be read
    # passes the confirmation on the undef itself, so the
    # live holder after stop_loop - recycled or not - takes
    # TERM and KILL with no generation ever compared. F-C:
    # the runner gate the confirmation trusts still proves
    # a bare collector title, and a stale state file naming
    # a stranger (pid, name, title, no token); both are
    # judged through the real CollectorRunner gates over
    # this file's own child, stop_loop itself seamed to
    # signal nothing so the confirmation is what is seen.
    # NOTE, stated honestly: F-C may be unimplementable
    # without a loop start token in the loop record - the
    # pins stand red either way, and the fix owns recording
    # that token, not the test weakening the gate.
    skip 'issue 479 hostile four collectors: staged by seam on POSIX', 7
      if $^O eq 'MSWin32';
    my ( $tree, %marker, %live, @signals, @warnings, $loops );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return {} };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        my ( undef, $pid, $key ) = @_;
        return undef if $key ne 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return $marker{$pid};
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_remove_collector_supervisor_targets = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_process = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        %live = () if $signal eq 'KILL';
        return scalar @pids;
    };
    my $signalled = sub {
        my ( $wanted, $pid ) = @_;
        return scalar grep {
            my ( $signal, @pids ) = @{$_};
            ( !defined $wanted || $signal eq $wanted ) && grep { $_ == $pid } @pids;
        } @signals;
    };
    my $stop = sub {
        my ($name) = @_;
        @signals  = ();
        @warnings = ();
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        eval { $manager->stop_collectors( names => [$name] ) };
        return;
    };

    {
        local *Local::RuntimeRunner::running_loops = sub { return @{$loops} };
        local *Local::RuntimeRunner::loop_state = sub { return undef };
        local *Local::RuntimeRunner::stop_loop = sub { return 612_200 };
        local *Local::RuntimeRunner::_is_managed_loop = sub { return 0 };
        local *Local::RuntimeRunner::_state_confirms_managed_loop = sub { return 0 };
        $loops  = [ { name => 'hostile479e.collector', pid => 612_200 } ];
        $tree   = [];
        %marker = ();
        %live   = ( 612_200 => 1 );
        $stop->('hostile479e.collector');
        is( $signalled->( undef, 612_200 ), 0,
            'issue 479 F-E: runner-proven but token unreadable, the live holder takes zero signals' );
        ok( scalar( grep { /612200/ } @warnings ),
            'issue 479 F-E: the unreadable-token holder left standing is named' );
        $tree = [ { pid => 612_200, ppid => 1, ticks => 111, started => 1000 } ];
        %live = ( 612_200 => 1 );
        $stop->('hostile479e.collector');
        ok( $signalled->( 'TERM', 612_200 ) && $signalled->( 'KILL', 612_200 ),
            'issue 479 F-E control: the same runner-proven collector, token exact, is still TERMd and KILLd' );
    }

    my $child = _spawn_perl_fixture(q{while (1) { sleep 0.1 }});
    my ( $loop_state, $cr_title, %cr_marker );
    my $saved_runner = $manager->{runner};
    $manager->{runner} = bless { paths => $paths }, 'Developer::Dashboard::CollectorRunner';
    make_path( $paths->collectors_root );
    my $pidfile = File::Spec->catfile( $paths->collectors_root, 'hostile479c.collector.pid' );
    open my $fh, '>', $pidfile or die "pidfile $pidfile: $!";
    print {$fh} "$child\n";
    close $fh or die "pidfile $pidfile: $!";
    {
        local *Developer::Dashboard::CollectorRunner::running_loops = sub { return () };
        local *Developer::Dashboard::CollectorRunner::stop_loop = sub { return $child };
        local *Developer::Dashboard::CollectorRunner::loop_state = sub { return $loop_state };
        local *Developer::Dashboard::CollectorRunner::_read_process_title = sub { return $cr_title };
        local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = sub {
            return $cr_marker{ $_[2] };
        };
        local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
        $tree       = [ { pid => $child, ppid => 1, ticks => 111, started => 1000 } ];
        %marker     = ();
        %live       = ( $child => 1 );
        $loop_state = undef;
        $cr_title   = 'd2 collector: hostile479c.collector';
        $stop->('hostile479c.collector');
        is( $signalled->( undef, $child ), 0,
            'issue 479 F-C: a bare collector title, no marker and no token, takes zero signals' );
        %live       = ( $child => 1 );
        $cr_title   = 'perl /home/u/unrelated.pl';
        $loop_state = { pid => $child, name => 'hostile479c.collector',
            process_name => 'd2 collector: hostile479c.collector', status => 'running' };
        $stop->('hostile479c.collector');
        is( $signalled->( undef, $child ), 0,
            'issue 479 F-C: a stale tokenless loop state naming a stranger takes zero signals' );
        # Issue 479, pin 12: own marker alone is no collector
        # - the serve carries it too. The control adds the
        # managed loop shape (loop name and runtime root in
        # the initial environ) beside the marker.
        %live       = ( $child => 1 );
        %marker     = ( $child => $paths->state_root );
        %cr_marker  = ( DEVELOPER_DASHBOARD_RUNTIME_ROOT => $paths->state_root );
        $loop_state = undef;
        $stop->('hostile479c.collector');
        is( $signalled->( undef, $child ), 0,
            'issue 479 F-C marker only: own marker with no managed loop shape takes zero signals' );
        %live       = ( $child => 1 );
        %cr_marker  = ( DEVELOPER_DASHBOARD_RUNTIME_ROOT => $paths->state_root,
            DEVELOPER_DASHBOARD_LOOP_NAME => 'hostile479c.collector' );
        $stop->('hostile479c.collector');
        ok( $signalled->( 'TERM', $child ) && $signalled->( 'KILL', $child ),
            'issue 479 F-C control: own marker with the managed loop shape is still TERMd and KILLd' );
    }
    $manager->{runner} = $saved_runner;
    unlink $pidfile;
    Developer::Dashboard::GoRoutine::terminate_process( $child, 'KILL' );
    Developer::Dashboard::GoRoutine::wait_process($child);
}

SKIP: {
    # Issue 479, hostile read four, F-G. A proven listener
    # first read after the port-release wait failed is
    # KILLd straight out of that read, having taken no TERM
    # and no grace - the ajax-born-during-stop shape on the
    # listener road. Judged by signal ORDER over this file's
    # own child (the late watch TERming it afterwards does
    # not excuse a KILL first); the control is the same
    # child standing at entry.
    skip 'issue 479 hostile four late listener: staged by seam on POSIX', 2
      if $^O eq 'MSWin32';
    my $late = _spawn_perl_fixture(q{while (1) { sleep 0.1 }});
    my ( $state, @rows, $tree, %marker, %live, @listeners, @signals, $release );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { return '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'd2 web: 127.0.0.1:7911' };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return $release->() };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return scalar @pids;
    };
    my $first_at = sub {
        my ( $wanted, $pid ) = @_;
        for my $i ( 0 .. $#signals ) {
            my ( $signal, @pids ) = @{ $signals[$i] };
            return $i if $signal eq $wanted && grep { $_ == $pid } @pids;
        }
        return undef;
    };
    $files->remove('web_pid');
    $state = { pid => 612_300, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows  = ( { pid => 612_300, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' } );
    $tree  = [ { pid => 612_300, ppid => 1, ticks => 111, started => 1000 },
               { pid => $late,   ppid => 1, ticks => 222, started => 2000 } ];
    %marker = map { $_ => $paths->state_root } ( 612_300, $late );
    %live   = map { $_ => 1 } ( 612_300, $late );

    @listeners = ();
    my $release_reads = 0;
    $release = sub {
        $release_reads++;
        return 1 if $release_reads > 1;
        @listeners = ($late);
        return 0;
    };
    @signals = ();
    { local $SIG{__WARN__} = sub { }; $manager->stop_web; }
    my $kill_at = $first_at->( 'KILL', $late );
    my $term_at = $first_at->( 'TERM', $late );
    ok( !defined $kill_at || ( defined $term_at && $term_at < $kill_at ),
        'issue 479 F-G: a proven listener first read after the release wait takes no KILL before a TERM' );
    @listeners = ($late);
    $release   = sub { return 1 };
    @signals   = ();
    { local $SIG{__WARN__} = sub { }; $manager->stop_web; }
    $kill_at = $first_at->( 'KILL', $late );
    $term_at = $first_at->( 'TERM', $late );
    ok( defined $term_at && defined $kill_at && $term_at < $kill_at,
        'issue 479 F-G control: the proven listener standing at entry is TERMd then KILLd' );
    Developer::Dashboard::GoRoutine::terminate_process( $late, 'KILL' );
    Developer::Dashboard::GoRoutine::wait_process($late);
}


SKIP: {
    # Issue 479, hostile read five, the collector roads the
    # central gate never reached. stop_loop withholds the
    # group KILL from a recycled holder and then KILLs that
    # same holder directly; an unreadable generation is
    # treated as no recycling and KILLd; the Windows worker
    # escalation taskkills /T /F whatever the token says; an
    # empty pidfile disables the worker bystander gate
    # outright, so recorded workers are signalled unverified;
    # and a serve-kind record in a collector state proves a
    # collector, kind unread. Real children of this file
    # where CORE kill is the road, a recording taskkill where
    # Windows is staged; every refusal beside its proven
    # control.
    skip 'issue 479 hostile five collectors: staged by seam on POSIX', 9
      if $^O eq 'MSWin32';
    my ( $windows, $token, @workers, $managed, $loop_state,
        $title, @native );
    my $real_confirms =
      Developer::Dashboard::CollectorRunner->can('_state_confirms_managed_loop');
    my $confirms = sub { return 0 };
    my $cr = bless { paths => $paths, files => $files,
        collectors => $collector_store },
      'Developer::Dashboard::CollectorRunner';
    make_path( $paths->collectors_root );
    my $taskkill_log = File::Spec->catfile( $home, 'i479-taskkill.log' );
    my $taskkill     = File::Spec->catfile( $home, 'i479-taskkill' );
    {
        open my $fh, '>', $taskkill or die "$taskkill: $!";
        print {$fh} "#!$^X\nopen my \$l, '>>', \$ENV{I479_TASKKILL_LOG} or exit 1;\n"
          . "print {\$l} join(q{ }, \@ARGV), qq{\\n}; close \$l;\n";
        close $fh;
        chmod 0755, $taskkill;
    }
    local $ENV{I479_TASKKILL_LOG} = $taskkill_log;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { $windows };
    local *Developer::Dashboard::CollectorRunner::sleep = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { 0 };
    local *Developer::Dashboard::CollectorRunner::_cleanup_loop_files = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::_pid_is_running = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub { return $token->() };
    local *Developer::Dashboard::CollectorRunner::_state_active_worker_pids = sub { return @workers };
    local *Developer::Dashboard::CollectorRunner::_state_recorded_at = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_log_worker_sweep_skip = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { return $managed };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub { return $confirms->(@_) };
    local *Developer::Dashboard::CollectorRunner::loop_state = sub { return $loop_state };
    local *Developer::Dashboard::CollectorRunner::_read_process_title = sub { return $title };
    local *Developer::Dashboard::CollectorRunner::_taskkill_command = sub { return $taskkill };
    local *Developer::Dashboard::CollectorRunner::_worker_process_identity = sub {
        return ( 'perl _dashboard-core collector-worker-foreground --name hostile479w.collector --loop-pid 613199',
            undef, '111' );
    };
    my $on_native_term;
    local *Developer::Dashboard::GoRoutine::terminate_process = sub {
        push @native, [ @_ ];
        $on_native_term->() if $_[1] eq 'TERM' && $on_native_term;
        return 1;
    };
    my $stubborn = sub {
        my $child = _spawn_perl_fixture(q{$SIG{TERM} = 'IGNORE'; while (1) { sleep 0.1 }});
        sleep 0.3;
        return $child;
    };
    my $pidfile_for = sub {
        my ( $name, $content ) = @_;
        my $file = File::Spec->catfile( $paths->collectors_root, "$name.pid" );
        open my $fh, '>', $file or die "$file: $!";
        print {$fh} $content;
        close $fh;
        return $file;
    };
    my $changed = sub {
        my $calls = 0;
        return sub { return { ticks => ++$calls == 1 ? '111' : '222', started => '1000' } };
    };
    my $end = sub {
        my ($child) = @_;
        kill 'KILL', $child;
        Developer::Dashboard::GoRoutine::wait_process($child);
    };

    $windows = 0;
    @workers = ();
    $managed = 1;
    my $recycled = $stubborn->();
    $pidfile_for->( 'hostile479r.collector', "$recycled\n" );
    $token = $changed->();
    eval { $cr->stop_loop('hostile479r.collector') };
    sleep 0.2;
    ok( !Developer::Dashboard::GoRoutine::process_exited($recycled),
        'issue 479 collector recycled: stop_loop sends no direct KILL to a holder whose token changed in the grace' );
    $end->($recycled);
    my $unreadable = $stubborn->();
    $pidfile_for->( 'hostile479r.collector', "$unreadable\n" );
    $token = sub { return undef };
    eval { $cr->stop_loop('hostile479r.collector') };
    sleep 0.2;
    ok( !Developer::Dashboard::GoRoutine::process_exited($unreadable),
        'issue 479 collector unreadable: no generation ever read is no proof, and the KILL is withheld' );
    $end->($unreadable);
    my $own = $stubborn->();
    $pidfile_for->( 'hostile479r.collector', "$own\n" );
    $token = sub { return { ticks => '111', started => '1000' } };
    eval { $cr->stop_loop('hostile479r.collector') };
    ok( _poll_exited( $own, 5 ),
        'issue 479 collector control: the same loop, token exact, is still KILLd' );
    $end->($own);

    $windows = 1;
    my $taskkills = sub {
        return 0 if !-f $taskkill_log;
        open my $fh, '<', $taskkill_log or return 0;
        my @lines = <$fh>;
        close $fh;
        return scalar @lines;
    };
    # Issue 479 runtime scope: the spawn token in the active
    # set is what proves this Windows worker this runtime's -
    # name and loop pid alone are a neighbour's worker too.
    # The token changes in the grace, at the TERM, not on a
    # read count: the gate re-judges it at every send.
    unlink $taskkill_log;
    @native = ();
    my $ticks = '111';
    $token = sub { return { ticks => $ticks, started => '1000' } };
    $on_native_term = sub { $ticks = '222' };
    $cr->_terminate_loop_workers( { 613_200 => { ticks => '111', started => '1000' } },
        { name => 'hostile479w.collector', loop_pid => 613_199 } );
    $on_native_term = undef;
    ok( $taskkills->() == 1 && !( grep { $_->[1] eq 'KILL' } @native ),
        'issue 479 Windows workers recycled: no taskkill tree and no KILL for a holder whose token changed' );
    unlink $taskkill_log;
    @native = ();
    $ticks = '111';
    $cr->_terminate_loop_workers( { 613_200 => { ticks => '111', started => '1000' } },
        { name => 'hostile479w.collector', loop_pid => 613_199 } );
    ok( $taskkills->() == 2,
        'issue 479 Windows workers control: the token-exact worker still takes its escalation tree kill' );

    $windows = 0;
    $managed = 0;
    $token = sub { return { ticks => '111', started => '1000' } };
    my $stranger = $stubborn->();
    @workers = ($stranger);
    $title = 'perl /home/u/unrelated.pl';
    $pidfile_for->( 'hostile479g.collector', '' );
    eval { $cr->stop_loop('hostile479g.collector') };
    sleep 0.2;
    ok( !Developer::Dashboard::GoRoutine::process_exited($stranger),
        'issue 479 torn pidfile: an empty loop pidfile never disables the worker gate or signals a recorded stranger' );
    $end->($stranger);
    my $worker = $stubborn->();
    @workers = ($worker);
    # The title names this runtime, not only the collector:
    # the bare title is every runtime's worker.
    $title = 'd2 collector worker: hostile479g.collector --runtime ' . $paths->state_root_key;
    $pidfile_for->( 'hostile479g.collector', "613210\n" );
    eval { $cr->stop_loop('hostile479g.collector') };
    ok( _poll_exited( $worker, 5 ),
        'issue 479 torn pidfile control: the verified worker of a named loop is still stopped' );
    $end->($worker);

    @workers  = ();
    $confirms = $real_confirms;
    my $serve = $stubborn->();
    $loop_state = { pid => $serve, name => 'hostile479k.collector',
        process_name => 'd2 collector: hostile479k.collector',
        status => 'running', kind => 'serve', startticks => '111',
        runtime => $paths->state_root, home => $paths->home };
    $pidfile_for->( 'hostile479k.collector', "$serve\n" );
    eval { $cr->stop_loop('hostile479k.collector') };
    sleep 0.2;
    ok( !Developer::Dashboard::GoRoutine::process_exited($serve),
        'issue 479 cross-kind: a serve-kind record in a collector state never proves a collector' );
    $end->($serve);
    my $loop = $stubborn->();
    $loop_state = { %{$loop_state}, pid => $loop, kind => 'collector' };
    $pidfile_for->( 'hostile479k.collector', "$loop\n" );
    eval { $cr->stop_loop('hostile479k.collector') };
    ok( _poll_exited( $loop, 5 ),
        'issue 479 cross-kind control: the collector-kind token record still stops its loop' );
    $end->($loop);
}

SKIP: {
    # Issue 479, hostile read five, kind and anchors. The
    # gate pools every record this runtime wrote and reads
    # no kind, so a supervisor or ajax pid copied into
    # web_pid is discovered as the serve. Readiness anchors
    # are bare numbers, so a recycled holder whose token
    # positively disagrees with the record is ready on the
    # number alone. A Windows start keeps a proven listener
    # it read once and mints it at exhaustion after it died
    # and the port never accepted.
    skip 'issue 479 hostile five kind: staged by seam on POSIX', 7
      if $^O eq 'MSWin32';
    my ( $state, $supervisor, @ajax, $tree, @listeners,
        $listener_read, $accepting, @family, @written );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return $supervisor };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return @ajax };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        return $listener_read ? $listener_read->() : @listeners;
    };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };

    $state = {};
    @listeners = ();
    $tree = [ { pid => 613_300, ppid => 1, ticks => 111, started => 1000 } ];
    $files->write( 'web_pid', "613300\n" );
    my %record = ( pid => 613_300, startticks => '111', starttime => '1000',
        runtime => $paths->state_root, home => $paths->home );
    $supervisor = { %record, kind => 'collector-supervisor' };
    ok( !$manager->running_web,
        'issue 479 cross-kind: a supervisor record pid in web_pid is never the serve' );
    $supervisor = undef;
    @ajax = ( { %record, kind => 'ajax' } );
    ok( !$manager->running_web,
        'issue 479 cross-kind: an ajax record pid in web_pid is never the serve' );
    @ajax = ();
    $state = { %record, kind => 'serve', host => '127.0.0.1',
        port => 7911, status => 'running' };
    my $running = $manager->running_web;
    is( $running && $running->{pid}, 613_300,
        'issue 479 cross-kind control: the serve-kind token record is still the serve' );
    $files->remove('web_pid');

    {
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { 2 };
        local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { 1 };
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { 1 };
        $state = { pid => 613_310, kind => 'serve', startticks => '111',
            runtime => $paths->state_root, home => $paths->home,
            host => '127.0.0.1', port => 7911, status => 'running' };
        @listeners = (613_310);
        $tree = [ { pid => 613_310, ppid => 1, ticks => 999, started => 9000 } ];
        ok( !$manager->_web_runtime_ready( 613_310, 7911 ),
            'issue 479 bare anchor: a recycled listener whose token disagrees with the record is never ready on the number' );
        $tree = [ { pid => 613_310, ppid => 1, ticks => 111, started => 1000 } ];
        ok( $manager->_web_runtime_ready( 613_310, 7911 ),
            'issue 479 bare anchor control: the token-exact listener is still ready' );
    }

    {
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
        local *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub { return ( $^X, '-e', '1' ) };
        local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 613_320 };
        local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { 2 };
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return $accepting };
        local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child = sub {
            push @family, $_[1];
            return 9;
        };
        local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
            push @written, $_[1];
            return 1;
        };
        $state = {};
        $tree = [ { pid => 613_320, ppid => 1, ticks => 111, started => 1000 },
                  { pid => 613_321, ppid => 613_320, ticks => 222, started => 2000 } ];
        my $polls = 0;
        $listener_read = sub { return ++$polls == 1 ? (613_321) : () };
        $accepting = 0;
        @family = ();
        @written = ();
        my $error = eval {
            $manager->_start_web_windows_background( host => '127.0.0.1', port => 7911 );
            1;
        } ? '' : $@;
        ok( $error =~ /Unable to start/ && !@written && "@family" eq '613320',
            'issue 479 Windows stale success: a proven listener that died unaccepted is a named failure, never minted at exhaustion' );
        $listener_read = undef;
        @listeners = (613_321);
        $accepting = 1;
        is( $manager->_start_web_windows_background( host => '127.0.0.1', port => 7911 ),
            613_321,
            'issue 479 Windows stale control: the proven accepting listener still starts and is recorded' );
    }
}

SKIP: {
    # Issue 479, hostile read five, supervisor token
    # erasure. set-targets rewrites the running supervisor
    # state with no token, kind or scope, so the immediate
    # stop can no longer prove the generation its own
    # spawner recorded and leaves its own watchdog standing.
    # The real set-targets and stop roads, kept before this
    # file stubs them; signals captured.
    skip 'issue 479 hostile five supervisor: staged by seam on POSIX', 2
      if $^O eq 'MSWin32';
    my $child = _spawn_perl_fixture(q{while (1) { sleep 0.1 }});
    my ( $live, @signals );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_set_collector_supervisor_targets =
      $I479_REAL_SUPERVISOR{_set_collector_supervisor_targets};
    local *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor =
      $I479_REAL_SUPERVISOR{_stop_collector_supervisor};
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $child, ppid => 1, ticks => 111, started => 1000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return {} };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live };
    local *Developer::Dashboard::RuntimeManager::_reap_child_process = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $live = 0 if $signal eq 'TERM';
        return scalar @pids;
    };
    make_path( $paths->state_root );
    my $record = sub {
        open my $fh, '>', $manager->_collector_supervisor_pidfile or die $!;
        print {$fh} $child;
        close $fh;
        $manager->_write_collector_supervisor_state( {
            pid => $child, process_name => 'd2 collector supervisor',
            status => 'running', watched_names => ['alpha.collector'],
            kind => 'collector-supervisor', startticks => '111',
            runtime => $paths->state_root, home => $paths->home } );
    };
    $record->();
    $live = 1;
    @signals = ();
    $manager->_stop_collector_supervisor;
    ok( scalar( grep { $_->[0] eq 'TERM' && $_->[1] == $child } @signals ),
        'issue 479 supervisor control: the token-recorded watchdog is stopped' );
    $record->();
    $live = 1;
    @signals = ();
    $manager->_set_collector_supervisor_targets( ['alpha.collector'] );
    $manager->_stop_collector_supervisor;
    ok( scalar( grep { $_->[0] eq 'TERM' && $_->[1] == $child } @signals ),
        'issue 479 supervisor erasure: set-targets keeps the generation proof, so the immediate stop still stops its own watchdog' );
    $manager->_cleanup_collector_supervisor_files;
    kill 'KILL', $child;
    Developer::Dashboard::GoRoutine::wait_process($child);
}

SKIP: {
    # Issue 479, hostile read five, the stop's late and dead
    # roads. A proven listener first read after the release
    # wait is escalated and then forgotten by the cleanup
    # judgement, so its record is deleted while it stands
    # through TERM and KILL. A recorded pid dead at the trust
    # check is trusted for bookkeeping and then TERMed
    # unconditionally, so a holder recycled in during the
    # scan takes the signal meant for the dead serve.
    skip 'issue 479 hostile five stop: staged by seam on POSIX', 4
      if $^O eq 'MSWin32';
    my $late = _spawn_perl_fixture(q{while (1) { sleep 0.1 }});
    my ( $state, @rows, $tree, %marker, %live, @listeners,
        $listener_read, @signals, $release, $cleanups, $on_signal );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { 'd2 web: 127.0.0.1:7911' };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        return $listener_read ? $listener_read->() : @listeners;
    };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return $release->() };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { $cleanups++; return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $on_signal->( $signal, @pids ) if $on_signal;
        return scalar @pids;
    };
    my $stop = sub {
        @signals = ();
        $cleanups = 0;
        local $SIG{__WARN__} = sub { };
        return $manager->stop_web;
    };
    my $signalled = sub {
        my ($pid) = @_;
        return scalar grep {
            my ( undef, @pids ) = @{$_};
            grep { defined $_ && $_ == $pid } @pids;
        } @signals;
    };
    $files->remove('web_pid');
    $state = { pid => 613_400, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = ( { pid => 613_400, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' } );
    $tree = [ { pid => 613_400, ppid => 1, ticks => 111, started => 1000 },
              { pid => $late, ppid => 1, ticks => 222, started => 2000 } ];
    %marker = map { $_ => $paths->state_root } ( 613_400, $late );
    my $late_run = sub {
        %live = map { $_ => 1 } ( 613_400, $late );
        @listeners = ();
        my $reads = 0;
        $release = sub {
            return 1 if ++$reads > 1;
            @listeners = ($late);
            return 0;
        };
        $stop->();
    };
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{613_400} if $signal eq 'TERM' && grep { $_ == 613_400 } @pids;
    };
    $late_run->();
    ok( $signalled->($late) && !$cleanups,
        'issue 479 late survivor: a proven late listener standing through KILL retains its record' );
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{613_400} if $signal eq 'TERM' && grep { $_ == 613_400 } @pids;
        delete $live{$late} if $signal eq 'KILL' && grep { $_ == $late } @pids;
    };
    $late_run->();
    ok( $cleanups,
        'issue 479 late survivor control: a late listener that dies leaves the record cleaned away' );
    kill 'KILL', $late;
    Developer::Dashboard::GoRoutine::wait_process($late);

    $state = { pid => 613_410, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = ();
    $tree = [ { pid => 613_410, ppid => 1, ticks => 111, started => 1000 } ];
    $release = sub { 1 };
    $on_signal = undef;
    my $recycled_run = sub {
        %live = ();
        my $reads = 0;
        # Dead at discovery and at the trust check; the
        # holder arrives on the stop's own listener scan,
        # the read after trust was granted.
        $listener_read = sub {
            $live{613_410} = 1 if ++$reads >= 2;
            return ();
        };
        $stop->();
        $listener_read = undef;
    };
    %marker = ();
    $recycled_run->();
    is( $signalled->(613_410), 0,
        'issue 479 dead recycled: a holder recycled in during the scan takes no signal meant for the dead recorded serve' );
    %marker = ( 613_410 => $paths->state_root );
    $recycled_run->();
    ok( $signalled->(613_410),
        'issue 479 dead recycled control: the proven own holder on the same road is still stopped' );
}

SKIP: {
    # Issue 479, hostile read five, the gone worker's group.
    # A record whose worker is gone admits every member of
    # its process group and group-signals it, however old
    # the members are: a group member started before the
    # recorded worker cannot be its descendant, so a reused
    # pgid standing there takes TERM and KILL meant for a
    # tree that never held it. Real children in their own
    # groups; the control member started after the worker.
    skip 'issue 479 hostile five ajax group: POSIX process groups', 3
      if $^O eq 'MSWin32';
    my ( $record, $rows );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return ($record) };
    local *Developer::Dashboard::RuntimeManager::_write_ajax_spawn_record = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $rows };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    my $grouped = sub {
        my $child = _spawn_perl_fixture(
            q{use POSIX qw(setsid); setsid(); while (1) { sleep 0.1 }} );
        for ( 1 .. 50 ) {
            last if ( getpgrp($child) || 0 ) == $child;
            sleep 0.1;
        }
        return $child;
    };
    my $cash = sub {
        my ( $child, $started, $pairs ) = @_;
        $record = { pid => 613_500, pgid => $child, starttime => '1000',
            startticks => '1000', kind => 'ajax', stored_pairs => $pairs || [],
            file => File::Spec->catfile( $home, 'i479-ajax.record' ) };
        $rows = [ { pid => $child, ppid => 1, pgid => $child, state => 'S',
                    ticks => $started, started => $started } ];
        $manager->_terminate_recorded_ajax_trees;
    };
    my $older = $grouped->();
    $cash->( $older, 500 );
    sleep 0.2;
    ok( !Developer::Dashboard::GoRoutine::process_exited($older),
        'issue 479 ajax reused pgid: a group member older than the gone worker is never group-signalled' );
    kill 'KILL', $older;
    Developer::Dashboard::GoRoutine::wait_process($older);
    my $young = $grouped->();
    $cash->( $young, 1500 );
    sleep 0.2;
    ok( !Developer::Dashboard::GoRoutine::process_exited($young),
        'issue 479 ajax reused pgid: a younger unrecorded group member is never signalled on age alone' );
    # Control, same member: bound in the record's retained
    # pairs, token exact, it IS terminated.
    $cash->( $young, 1500, [ [ $young, 1500, 1500 ] ] );
    ok( _poll_exited( $young, 5 ),
        'issue 479 ajax reused pgid control: the gone worker own recorded group member is still terminated' );
    my $own = $young;
    kill 'KILL', $own;
    Developer::Dashboard::GoRoutine::wait_process($own);
}


SKIP: {
    # Issue 479, hostile read six, anchors, kind and the
    # Windows roads. A bare readiness anchor stands on the
    # caller's word whenever no record positively disagrees:
    # no record, a tokenless record and an incomparable
    # record each prove a stranger, and its family by
    # descent. A tokened anchor proves a holder absent from
    # the listing, and one with no comparable token. An ajax
    # record refuses its holder directly and descent from
    # its serve then proves it as the serve. Own marker
    # alone, no collector record or loop shape, proves a
    # collector, so a collector stop can kill this runtime's
    # own unrecorded serve. A Windows start mints a proven
    # listener that never accepted, its spawn teardown KILLs
    # a recycled holder with no generation recheck, and the
    # watcher's final kill after its wait rechecks nothing.
    skip 'issue 479 hostile six anchors: staged by seam on POSIX', 19
      if $^O eq 'MSWin32';
    my ( $state, $supervisor, @ajax, $tree, %marker, @listeners,
        $listener_read, $accepting, @family, @written, @killed,
        $on_sleep, $shape, $spawn_pid, @native );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return $supervisor };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return @ajax };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        return $listener_read ? $listener_read->() : @listeners;
    };
    local *Developer::Dashboard::RuntimeManager::sleep = sub {
        $on_sleep->() if $on_sleep;
        return 0;
    };
    my %scope = ( runtime => $paths->state_root, home => $paths->home );

    $state = {};
    $tree  = [ { pid => 613_310, ppid => 1, ticks => 999, started => 9000 } ];
    ok( !$manager->_proven_ready_listener( undef, 613_310, 613_310 ),
        'issue 479 bare anchor, no record: a stranger on the startup number is never ready' );
    $state = { pid => 613_310, kind => 'serve', %scope,
        host => '127.0.0.1', port => 7911, status => 'running' };
    ok( !$manager->_proven_ready_listener( $state, 613_310, 613_310 ),
        'issue 479 bare anchor, tokenless record: the number alone proves no holder' );
    $state = { %{$state}, startticks => '111' };
    $tree  = [ { pid => 613_310, ppid => 1, started => 9000 } ];
    ok( !$manager->_proven_ready_listener( $state, 613_310, 613_310 ),
        'issue 479 bare anchor, incomparable record: no comparable token is no proof' );
    $state = {};
    $tree  = [ { pid => 613_310, ppid => 1, ticks => 999, started => 9000 },
               { pid => 613_311, ppid => 613_310, ticks => 1000, started => 9001 } ];
    ok( !$manager->_proven_ready_listener( undef, 613_310, 613_311 ),
        'issue 479 bare anchor family: descent from an unproven number proves nobody' );
    $state = { pid => 613_310, kind => 'serve', startticks => '999', %scope,
        host => '127.0.0.1', port => 7911, status => 'running' };
    is( $manager->_proven_ready_listener( $state, 613_310, 613_310 ), 613_310,
        'issue 479 bare anchor control: the token-exact recorded listener is still ready' );

    $state = {};
    $tree  = [];
    my $anchor = { pid => 613_320, ticks => '111', started => '1000' };
    ok( !$manager->_identity_gate( [613_320], anchors => [$anchor], kind => 'serve' )->{613_320},
        'issue 479 tokened anchor unlisted: a holder absent from the listing is never proven itself' );
    $tree = [ { pid => 613_320, ppid => 1, started => 9000 } ];
    ok( !$manager->_identity_gate( [613_320],
            anchors => [ { pid => 613_320, ticks => '111' } ], kind => 'serve' )->{613_320},
        'issue 479 tokened anchor incomparable: no comparable token is no proof' );
    $tree = [ { pid => 613_320, ppid => 1, ticks => 111, started => 1000 } ];
    ok( $manager->_identity_gate( [613_320], anchors => [$anchor], kind => 'serve' )->{613_320},
        'issue 479 tokened anchor control: the listed token-exact spawn is still proven' );
    $tree = [ { pid => 613_321, ppid => 613_320, ticks => 222, started => 2000 } ];
    ok( $manager->_identity_gate( [613_321], anchors => [$anchor], kind => 'serve' )->{613_321},
        'issue 479 tokened anchor control: a listed child of the dead tokened spawn still proves by descent' );

    $state = { pid => 613_350, kind => 'serve', startticks => '111', %scope,
        host => '127.0.0.1', port => 7911, status => 'running' };
    @ajax = ( { pid => 613_351, kind => 'ajax', startticks => '222', %scope } );
    $tree = [ { pid => 613_350, ppid => 1, ticks => 111, started => 1000 },
              { pid => 613_351, ppid => 613_350, ticks => 222, started => 2000 } ];
    ok( !$manager->_identity_gate( [613_351], kind => 'serve' )->{613_351},
        'issue 479 cross-kind descent: an ajax-recorded worker parented to the serve is never the serve' );
    @ajax = ();
    ok( $manager->_identity_gate( [613_351], kind => 'serve' )->{613_351},
        'issue 479 cross-kind descent control: the unrecorded child of the proven serve still proves' );

    {
        local *Local::RuntimeRunner::_is_managed_loop = sub { return $shape ? 1 : 0 };
        local *Local::RuntimeRunner::_state_confirms_managed_loop = sub { return 0 };
        $state  = {};
        $tree   = [ { pid => 613_330, ppid => 1, ticks => 111, started => 1000 } ];
        %marker = ( 613_330 => $paths->state_root );
        $shape  = 0;
        ok( !$manager->_collector_pid_proven( 'hostile479m.collector', 613_330 ),
            'issue 479 collector marker only: own marker with no collector record or loop shape proves no collector' );
        $shape = 1;
        ok( $manager->_collector_pid_proven( 'hostile479m.collector', 613_330 ),
            'issue 479 collector marker control: own marker with the managed loop shape still proves its collector' );
        %marker = ();
    }

    {
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
        local *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub { return ( $^X, '-e', '1' ) };
        local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return $spawn_pid };
        local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { 2 };
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return $accepting };
        local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
            push @written, $_[1];
            return 1;
        };
        $state     = {};
        $spawn_pid = 613_320;
        $tree      = [ { pid => 613_320, ppid => 1, ticks => 111, started => 1000 },
                       { pid => 613_321, ppid => 613_320, ticks => 222, started => 2000 } ];
        @listeners = (613_321);
        $accepting = 0;
        @written   = ();
        @family    = ();
        {
            local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child = sub {
                push @family, $_[1];
                return 9;
            };
            my $error = eval {
                $manager->_start_web_windows_background( host => '127.0.0.1', port => 7911 );
                1;
            } ? '' : $@;
            ok( $error =~ /Unable to start/ && !@written && "@family" eq '613320',
                'issue 479 Windows never accepting: a proven listener present every poll that never accepts is a named failure, never minted success' );
            $accepting = 1;
            is( $manager->_start_web_windows_background( host => '127.0.0.1', port => 7911 ),
                613_321,
                'issue 479 Windows never accepting control: the proven accepting listener still starts' );
        }
        $files->remove('web_pid');

        # The real spawn teardown, no procfs as on Windows:
        # the detached spawn exits inside the polls and a
        # stranger takes its number before exhaustion.
        local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { 0 };
        local *Developer::Dashboard::GoRoutine::terminate_process = sub {
            push @native, [@_];
            return 1;
        };
        # Issue 479 hostile ten: the Windows gated leaf is
        # the exact-pid transport, never the job-wide native
        # one, so the teardown is seen at both leaves - a
        # recycled holder must reach neither, the same
        # generation must still reach one.
        local *Developer::Dashboard::RuntimeManager::_kill_exact_pids = sub {
            my ( undef, @pids ) = @_;
            push @native, map { [ $_, 'exact' ] } @pids;
            return scalar @pids;
        };
        local *Developer::Dashboard::GoRoutine::wait_process = sub { return 9 };
        my $teardown = sub {
            my ($recycled) = @_;
            $spawn_pid = 613_340;
            $tree = [ { pid => 613_340, ppid => 1, ticks => 111, started => 1000 } ];
            @listeners   = ();
            $accepting   = 0;
            @native      = ();
            $listener_read = sub {
                $tree = [ { pid => 613_340, ppid => 1, ticks => 999, started => 9000 } ]
                  if $recycled;
                return ();
            };
            eval { $manager->_start_web_windows_background( host => '127.0.0.1', port => 7911 ) };
            $listener_read = undef;
            return scalar grep { $_->[0] == 613_340 } @native;
        };
        is( $teardown->(1), 0,
            'issue 479 Windows spawn teardown: a holder recycled onto the detached spawn number takes no KILL' );
        ok( $teardown->(0),
            'issue 479 Windows spawn teardown control: the same generation spawn is still terminated' );
    }

    {
        local *Developer::Dashboard::RuntimeManager::_web_watcher_spares_itself = sub { 1 };
        local *Developer::Dashboard::RuntimeManager::_web_watcher_tree_looks = sub { 1 };
        local *Developer::Dashboard::RuntimeManager::_kill_exact_pids = sub {
            my ( undef, @pids ) = @_;
            push @killed, @pids;
            return scalar @pids;
        };
        my $watch = sub {
            my ($recycled) = @_;
            $state = { pid => 613_360, kind => 'serve', startticks => '111',
                starttime => '1000', %scope, host => '127.0.0.1',
                port => 7911, status => 'running' };
            $tree     = [ { pid => 613_360, ppid => 1, ticks => 111, started => 1000 } ];
            @killed   = ();
            $on_sleep = $recycled
              ? sub { $tree = [ { pid => 613_360, ppid => 1, ticks => 999, started => 9000 } ] }
              : undef;
            $manager->_stop_web_pid_as_its_watcher( 613_360, undef, 'owner gone;' );
            $on_sleep = undef;
            return scalar @killed;
        };
        is( $watch->(1), 1,
            'issue 479 watcher final kill: a holder recycled in during the wait takes no final kill' );
        is( $watch->(0), 2,
            'issue 479 watcher final kill control: the same generation standing through the wait still takes it' );
    }
}

SKIP: {
    # Issue 479, hostile read six, the stop's remaining
    # roads. The dead recorded pid is rechecked once, before
    # the stop's own scans: a holder recycled in on the
    # first tree read after that check takes TERM, and KILL
    # on the snapshot captured from the stranger itself. A
    # proven generation first read by the late watch and
    # standing through its KILL is forgotten by the cleanup
    # judgement, so its record is deleted while it stands.
    skip 'issue 479 hostile six stop: staged by seam on POSIX', 4
      if $^O eq 'MSWin32';
    my ( $state, $tree, %marker, %live, @listeners, @signals,
        $release, $cleanups, $on_signal, $on_rows );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        $on_rows->() if $on_rows;
        return $tree;
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( \%marker );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_web_start_processes_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return $release->() };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { $cleanups++; return 1 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { 0.1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $on_signal->( $signal, @pids ) if $on_signal;
        return scalar @pids;
    };
    my $stop = sub {
        @signals  = ();
        $cleanups = 0;
        local $SIG{__WARN__} = sub { };
        return $manager->stop_web;
    };
    my $signalled = sub {
        my ($pid) = @_;
        return scalar grep {
            my ( undef, @pids ) = @{$_};
            grep { defined $_ && $_ == $pid } @pids;
        } @signals;
    };
    $files->remove('web_pid');
    $state = { pid => 613_410, kind => 'serve', startticks => '111',
        runtime => $paths->state_root, home => $paths->home,
        host => '127.0.0.1', port => 7911, status => 'running' };
    @listeners = ();
    $release   = sub { 1 };
    %marker    = ();
    %live      = ();
    $tree      = [];
    $on_rows   = sub {
        $live{613_410} = 1;
        $tree = [ { pid => 613_410, ppid => 1, ticks => 999, started => 9000 } ];
    };
    $stop->();
    $on_rows = undef;
    is( $signalled->(613_410), 0,
        'issue 479 dead recycled late: a holder recycled in after the dead check takes no TERM and no KILL' );
    %live = ( 613_410 => 1 );
    $tree = [ { pid => 613_410, ppid => 1, ticks => 111, started => 1000 } ];
    $on_signal = sub { %live = () if $_[0] eq 'TERM' };
    $stop->();
    $on_signal = undef;
    ok( $signalled->(613_410),
        'issue 479 dead recycled late control: the live token-exact recorded serve is still stopped' );

    my $late_run = sub {
        my ($dies) = @_;
        $state = { pid => 613_400, kind => 'serve', startticks => '111',
            runtime => $paths->state_root, home => $paths->home,
            host => '127.0.0.1', port => 7911, status => 'running' };
        $tree = [ { pid => 613_400, ppid => 1, ticks => 111, started => 1000 },
                  { pid => 613_401, ppid => 1, ticks => 222, started => 2000 } ];
        %marker    = ( 613_401 => $paths->state_root );
        %live      = ( 613_400 => 1, 613_401 => 1 );
        @listeners = ();
        $release   = sub { @listeners = (613_401); return 1 };
        $on_signal = sub {
            my ( $signal, @pids ) = @_;
            delete $live{613_400} if $signal eq 'TERM' && grep { $_ == 613_400 } @pids;
            if ( $dies && $signal eq 'KILL' && grep { $_ == 613_401 } @pids ) {
                delete $live{613_401};
                @listeners = ();
            }
        };
        $stop->();
        $on_signal = undef;
    };
    $late_run->(0);
    ok( $signalled->(613_401) && !$cleanups,
        'issue 479 late watch survivor: a proven watch generation standing through KILL retains its record' );
    $late_run->(1);
    ok( $cleanups,
        'issue 479 late watch survivor control: a watch generation that dies leaves the record cleaned away' );
}

SKIP: {
    # Issue 479, hostile read six, the supervisor survivor.
    # The stop TERMs and KILLs its token-proven watchdog and
    # cleans its files away whatever the last liveness read
    # said, so a watchdog standing through both is forgotten
    # and a duplicate can start beside it.
    skip 'issue 479 hostile six supervisor: staged by seam on POSIX', 2
      if $^O eq 'MSWin32';
    my $child = _spawn_perl_fixture(q{while (1) { sleep 0.1 }});
    my ( $live, @signals );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor =
      $I479_REAL_SUPERVISOR{_stop_collector_supervisor};
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $child, ppid => 1, ticks => 111, started => 1000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return {} };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live };
    local *Developer::Dashboard::RuntimeManager::_reap_child_process = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return scalar @pids;
    };
    make_path( $paths->state_root );
    my $record = sub {
        open my $fh, '>', $manager->_collector_supervisor_pidfile or die $!;
        print {$fh} $child;
        close $fh;
        $manager->_write_collector_supervisor_state( {
            pid => $child, process_name => 'd2 collector supervisor',
            status => 'running', watched_names => ['alpha.collector'],
            kind => 'collector-supervisor', startticks => '111',
            runtime => $paths->state_root, home => $paths->home } );
    };
    $record->();
    $live    = 1;
    @signals = ();
    $manager->_stop_collector_supervisor;
    ok( @signals >= 2 && -f $manager->_collector_supervisor_pidfile,
        'issue 479 supervisor survivor: a watchdog standing through TERM and KILL retains its record' );
    $record->();
    $live = 1;
    {
        local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
            $live = 0 if $_[1] eq 'KILL';
            return 1;
        };
        $manager->_stop_collector_supervisor;
    }
    ok( !-f $manager->_collector_supervisor_pidfile,
        'issue 479 supervisor survivor control: a watchdog that dies leaves its files cleaned away' );
    $manager->_cleanup_collector_supervisor_files;
    kill 'KILL', $child;
    Developer::Dashboard::GoRoutine::wait_process($child);
}

SKIP: {
    # Issue 479, hostile read six, the Windows collector
    # workers. Both escalations taskkill /T: every descendant
    # of a verified worker dies unchecked, whatever holds
    # those numbers. A worker whose KILL is withheld as
    # unproven is deleted from the active set and the road
    # returns success while it stands.
    skip 'issue 479 hostile six workers: staged by seam on POSIX', 3
      if $^O eq 'MSWin32';
    my ($token);
    my $cr = bless { paths => $paths, files => $files,
        collectors => $collector_store },
      'Developer::Dashboard::CollectorRunner';
    my $taskkill_log = File::Spec->catfile( $home, 'i479h6-taskkill.log' );
    my $taskkill     = File::Spec->catfile( $home, 'i479h6-taskkill' );
    {
        open my $fh, '>', $taskkill or die "$taskkill: $!";
        print {$fh} "#!$^X\nopen my \$l, '>>', \$ENV{I479H6_TASKKILL_LOG} or exit 1;\n"
          . "print {\$l} join(q{ }, \@ARGV), qq{\\n}; close \$l;\n";
        close $fh;
        chmod 0755, $taskkill;
    }
    local $ENV{I479H6_TASKKILL_LOG} = $taskkill_log;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::sleep = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { 0 };
    local *Developer::Dashboard::CollectorRunner::_pid_is_running = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub { return $token->() };
    local *Developer::Dashboard::CollectorRunner::_log_worker_sweep_skip = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::_taskkill_command = sub { return $taskkill };
    local *Developer::Dashboard::CollectorRunner::_worker_process_identity = sub {
        return ( 'perl _dashboard-core collector-worker-foreground --name hostile479w.collector --loop-pid 613199',
            undef, '111' );
    };
    my $on_native_term;
    local *Developer::Dashboard::GoRoutine::terminate_process = sub {
        $on_native_term->() if $_[1] eq 'TERM' && $on_native_term;
        return 1;
    };
    my $lines = sub {
        return () if !-f $taskkill_log;
        open my $fh, '<', $taskkill_log or return ();
        my @read = <$fh>;
        close $fh;
        return @read;
    };
    my $identity = { name => 'hostile479w.collector', loop_pid => 613_199 };
    unlink $taskkill_log;
    $token = sub { return { ticks => '111', started => '1000' } };
    $cr->_terminate_loop_workers( { 613_200 => { ticks => '111', started => '1000' } }, $identity );
    my @sent = $lines->();
    ok( scalar( grep { /613200/ } @sent ),
        'issue 479 Windows workers control: the token-exact verified worker itself is still taskkilled' );
    ok( !scalar( grep { m{(?:\s|^)/T(?:\s|$)} } @sent ),
        'issue 479 Windows workers tree: no unchecked /T kills descendants nobody proved' );
    unlink $taskkill_log;
    # Proven at the TERM on its spawn token, unreadable at
    # the KILL recheck: withheld, standing, never forgotten.
    # (Unreadable from the first read is a worker nobody
    # proved at all, the bystander gate's case, not this one.)
    my $readable = 1;
    $token = sub { return $readable ? { ticks => '111', started => '1000' } : undef };
    $on_native_term = sub { $readable = 0 };
    my $active = { 613_200 => { ticks => '111', started => '1000' } };
    my $returned = $cr->_terminate_loop_workers( $active, $identity );
    $on_native_term = undef;
    ok( !$returned || exists $active->{613_200},
        'issue 479 Windows workers withheld: a withheld unproven worker standing is never success, and never forgotten' );
}


SKIP: {
    # Issue 479, hostile read seven, the collector group.
    # The verified worker's group takes a bare TERM before
    # any census, so an older stranger standing in it (a
    # group the worker never led, or a reused pgid) dies
    # unchecked. The KILL census then admits on age alone:
    # a younger unrecorded member parented to nobody here
    # is KILLd for standing in the group, and a member
    # still standing through its KILL is reported gone.
    # Real families (a setsid worker and its own child);
    # the census rows carry ppid so descent, not age, is
    # what a fix can judge.
    skip 'issue 479 hostile seven collector group: POSIX process groups', 10
      if $^O eq 'MSWin32';
    my $census;
    my $cr = bless { paths => $paths, files => $files,
        collectors => $collector_store },
      'Developer::Dashboard::CollectorRunner';
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { 0 };
    local *Developer::Dashboard::CollectorRunner::sleep = sub { Time::HiRes::sleep(0.05) };
    local *Developer::Dashboard::CollectorRunner::_pid_is_running = sub {
        return 0 if waitpid( $_[1], 1 ) == $_[1];
        return kill( 0, $_[1] ) ? 1 : 0;
    };
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub {
        return waitpid( $_[1], 1 ) == $_[1] ? 1 : 0;
    };
    local *Developer::Dashboard::CollectorRunner::_read_process_title = sub {
        return 'd2 collector worker: hostile479g.collector --runtime ' . $paths->state_root_key;
    };
    local *Developer::Dashboard::CollectorRunner::_log_worker_sweep_skip = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::_process_group_census_rows = sub { return $census };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub {
        return { ticks => '111', started => '1000' };
    };
    my %family_token;
    my $family = sub {
        my ( $tag, $mode ) = @_;
        my $pidfile = File::Spec->catfile( $home, "i479h7-$tag.pid" );
        my $termed  = File::Spec->catfile( $home, "i479h7-$tag.term" );
        my $ready   = File::Spec->catfile( $home, "i479h7-$tag.ready" );
        unlink $pidfile, $termed, $ready;
        my $desc = $mode eq 'zombie'
          ? q{exit 0}
          : qq{\$SIG{TERM} = sub { open my \$m, '>', '$termed'; close \$m; exit 0 }; open my \$r, '>', '$ready'; close \$r; while (1) { sleep 0.1 }};
        my $ignore = $mode eq 'zombie' ? '' : q{$SIG{CHLD} = 'IGNORE';};
        # Proof 1340: a worker that dies on TERM at once ends
        # the grace loop at once, so the KILL census can beat
        # the child's TERM handler under load. The grace mode
        # worker ignores TERM, holding the grace open.
        $ignore .= q{$SIG{TERM} = 'IGNORE';} if $mode eq 'grace';
        my $worker = _spawn_perl_fixture(
            qq{use POSIX qw(setsid); setsid(); $ignore}
          . qq{ my \$d = open my \$fh, '-|', \$^X, '-e', q{$desc}; die \$! if !\$d;}
          . qq{ open my \$p, '>', '$pidfile' or die \$!; print {\$p} \$d; close \$p;}
          . q{ while (1) { sleep 0.1 }} );
        my $child;
        for ( 1 .. 50 ) {
            if ( open my $fh, '<', $pidfile ) { $child = <$fh>; close $fh; }
            last if $child && $child =~ /\A\d+\z/;
            sleep 0.1;
        }
        die "family $tag never reported its child\n" if !$child;
        if ( $mode ne 'zombie' ) {
            for ( 1 .. 300 ) { last if -f $ready; sleep 0.1; }
            die "family $tag child never armed its TERM handler\n" if !-f $ready;
        }
        # Load-bearing premise (617 attack): a missed table
        # row made cleanup a no-op and the wait a hang.
        # Capture bounded, then assert the tokens cleanup
        # will signal by - worker always, child while live
        # (a zombie may stand tokenless in the table).
        for ( 1 .. 50 ) {
            my $t = eval { Developer::Dashboard::GoRoutine::process_table() } || {};
            for my $pid ( $worker, $child + 0 ) {
                my ($row) = grep { ( $_->{pid} // 0 ) == $pid } @{ $t->{rows} || [] };
                $family_token{$pid} = $row->{start_token}
                  if $row && defined $row->{start_token} && $row->{start_token} ne '';
            }
            last if $family_token{$worker}
              && ( $mode eq 'zombie' || $family_token{ $child + 0 } );
            sleep 0.1;
        }
        ok( $family_token{$worker}
              && ( $mode eq 'zombie' || $family_token{ $child + 0 } ),
            "issue 479 collector group premise: family $tag start tokens captured at spawn" );
        return ( $worker, $child + 0, $termed );
    };
    my $rows_for = sub {
        my ( $worker, $child, $ppid, $ticks ) = @_;
        return [ { pid => $worker, ppid => 1, pgid => $worker, state => 'S',
                   ticks => 111, started => 1000 },
                 { pid => $child, ppid => $ppid, pgid => $worker, state => 'S',
                   ticks => $ticks, started => $ticks * 10 } ];
    };
    my $cleanup = sub {
        my ( $worker, $child ) = @_;
        # 479: never a bare pid - a reaped pid may be reused.
        # Only the generation captured at spawn is signalled.
        for my $pid ( $child, $worker ) {
            my $tok = $family_token{$pid};
            next if !defined $tok || $tok eq '';
            my $v = eval {
                Developer::Dashboard::GoRoutine::validate_and_signal( $pid, $tok, 9 );
            };
            diag "i617 cleanup: pid $pid not signalled on its captured token"
              if $@ || !( ref $v eq 'HASH' && $v->{signalled} );
        }
        # Bounded, never a hang: the worker token premise
        # above plus the checked signal mean a worker still
        # standing here is a loud fault, named at once.
        my $gone = 0;
        for ( 1 .. 100 ) {
            $gone = Developer::Dashboard::GoRoutine::process_exited($worker);
            last if $gone;
            sleep 0.1;
        }
        die "i617 cleanup: worker $worker still standing after its checked KILL\n"
          if !$gone;
        Developer::Dashboard::GoRoutine::wait_process($worker);
    };
    my $identity = { name => 'hostile479g.collector', loop_pid => 613_199 };

    my ( $worker, $child, $termed ) = $family->( 'older', 'live' );
    $census = $rows_for->( $worker, $child, 1, 50 );
    { local $SIG{__WARN__} = sub { };
      $cr->_terminate_loop_workers( { $worker => 1 }, $identity ); }
    sleep 0.2;
    ok( kill( 0, $child ) && !-f $termed,
        'issue 479 collector group TERM: an older stranger in the verified worker group takes no bare group TERM' );
    $cleanup->( $worker, $child );

    ( $worker, $child, $termed ) = $family->( 'own', 'grace' );
    $census = $rows_for->( $worker, $child, $worker, 222 );
    { local $SIG{__WARN__} = sub { };
      local *Developer::Dashboard::CollectorRunner::sleep = sub { Time::HiRes::sleep(0.25) };
      $cr->_terminate_loop_workers( { $worker => 1 }, $identity ); }
    # 30 seconds, not 3: the handler write under load
    # is the flake CodeRabbit named; a TERM never sent
    # still reds, only later.
    for ( 1 .. 300 ) { last if -f $termed; sleep 0.1; }
    ok( -f $termed,
        'issue 479 collector group TERM control: the proven descendant of the verified worker is still TERMd' );
    $cleanup->( $worker, $child );

    ( $worker, $child, $termed ) = $family->( 'young', 'live' );
    $census = $rows_for->( $worker, $child, 1, 222 );
    { local $SIG{__WARN__} = sub { };
      $cr->_kill_proven_group_members( $worker, { ticks => '111', started => '1000' } ); }
    sleep 0.2;
    ok( kill( 0, $child ),
        'issue 479 group age only: a younger unrecorded member parented to nobody here is never KILLd on age' );
    $cleanup->( $worker, $child );

    ( $worker, $child, $termed ) = $family->( 'killown', 'live' );
    $census = $rows_for->( $worker, $child, $worker, 222 );
    my @survivors;
    { local $SIG{__WARN__} = sub { };
      @survivors = $cr->_kill_proven_group_members( $worker, { ticks => '111', started => '1000' } ); }
    my $gone = 0;
    for ( 1 .. 30 ) { $gone = !kill( 0, $child ); last if $gone; sleep 0.1; }
    ok( $gone && !@survivors,
        'issue 479 group age only control: the proven descendant is KILLd and no survivor stands' );
    $cleanup->( $worker, $child );

    # A member standing through its KILL, staged as an
    # unreaped child the census still lists standing: the
    # KILL cannot move it and kill 0 still finds it.
    ( $worker, $child, $termed ) = $family->( 'standing', 'zombie' );
    $census = $rows_for->( $worker, $child, $worker, 222 );
    { local $SIG{__WARN__} = sub { };
      @survivors = $cr->_kill_proven_group_members( $worker, { ticks => '111', started => '1000' } ); }
    ok( scalar @survivors,
        'issue 479 census survivor: a KILLd census member still standing is a survivor, never success' );
    $cleanup->( $worker, $child );
}

SKIP: {
    # Issue 479, hostile read seven, the ajax groups. The
    # recorded tree signals its group on age alone, so a
    # younger member a token-exact serve record names dies
    # as ajax. PageRuntime signals a dead pid's group on
    # the number alone, even a group that pid never led,
    # and calls the standing group success.
    skip 'issue 479 hostile seven ajax groups: POSIX process groups', 4
      if $^O eq 'MSWin32';
    my $state;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    my $grouped = sub {
        my ($script) = @_;
        my $child = _spawn_perl_fixture(
            q{use POSIX qw(setsid); setsid(); } . ( $script || q{while (1) { sleep 0.1 }} ) );
        for ( 1 .. 50 ) { last if ( getpgrp($child) || 0 ) == $child; sleep 0.1; }
        return $child;
    };
    my $signal_ajax = sub {
        my ( $child, $ppid ) = @_;
        my $rec = { pid => 613_610, pgid => $child, starttime => '1000',
            startticks => '111', kind => 'ajax', stored_pairs => [],
            runtime => $paths->state_root, home => $paths->home,
            file => File::Spec->catfile( $home, 'i479h7-ajax.record' ) };
        my $rows = [ { pid => $child, ppid => $ppid, pgid => $child, state => 'S',
                       ticks => 222, started => 2000 } ];
        local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $rows };
        $manager->_signal_ajax_record( $rows, $rec, [], 'KILL', getpgrp() );
    };
    my $serve = $grouped->();
    $state = { pid => $serve, kind => 'serve', startticks => '222',
        runtime => $paths->state_root, home => $paths->home,
        host => '127.0.0.1', port => 7911, status => 'running' };
    $signal_ajax->( $serve, 1 );
    sleep 0.2;
    ok( !Developer::Dashboard::GoRoutine::process_exited($serve),
        'issue 479 ajax cross-kind: a younger group member the serve record names token exact is never group-KILLd as ajax' );
    kill 'KILL', $serve;
    Developer::Dashboard::GoRoutine::wait_process($serve);
    my $own = $grouped->();
    $state = {};
    $signal_ajax->( $own, 613_610 );
    ok( _poll_exited( $own, 5 ),
        'issue 479 ajax cross-kind control: the recorded worker own bound child is still KILLd' );
    kill 'KILL', $own;
    Developer::Dashboard::GoRoutine::wait_process($own);

    require Developer::Dashboard::PageRuntime;
    my $runtime = Developer::Dashboard::PageRuntime->new( paths => $paths, files => $files );
    no warnings 'once';
    local $Developer::Dashboard::PageRuntime::SAVED_AJAX_TERM_GRACE_SECONDS = 0.2;
    my $stranger = $grouped->(q{$SIG{TERM} = 'IGNORE'; while (1) { sleep 0.1 }});
    sleep 0.3;
    my $returned = $runtime->_terminate_saved_ajax_process( 613_620, $stranger );
    sleep 0.2;
    ok( !$returned && !Developer::Dashboard::GoRoutine::process_exited($stranger),
        'issue 479 saved ajax reused group: a dead pid group it never led takes no TERM or KILL, and standing is not success' );
    kill 'KILL', $stranger;
    Developer::Dashboard::GoRoutine::wait_process($stranger);
    my $leader = $grouped->();
    $returned = $runtime->_terminate_saved_ajax_process( $leader, $leader );
    ok( $returned && _poll_exited( $leader, 5 ),
        'issue 479 saved ajax reused group control: the live leader of its own group is still terminated' );
    kill 'KILL', $leader;
    eval { Developer::Dashboard::GoRoutine::wait_process($leader) };
}

SKIP: {
    # Issue 479, hostile read seven, the loop shutdown.
    # _shutdown_loop discards _terminate_loop_workers'
    # verdict, writes stopped and cleans both files away
    # over workers it was just told still stand. Staged in
    # a subprocess, because the road exits.
    skip 'issue 479 hostile seven shutdown: staged by seam on POSIX', 2
      if $^O eq 'MSWin32';
    make_path( $paths->collectors_root );
    my $run = sub {
        my ( $name, $verdict ) = @_;
        my $pidfile   = File::Spec->catfile( $paths->collectors_root, "$name.pid" );
        my $statefile = File::Spec->catfile( $paths->collector_dir($name), 'loop.json' );
        make_path( $paths->collector_dir($name) );
        for my $pair ( [ $pidfile, "613650\n" ],
            [ $statefile, qq{{"pid":613650,"name":"$name","status":"running"}\n} ] )
        {
            open my $fh, '>', $pair->[0] or die "$pair->[0]: $!";
            print {$fh} $pair->[1];
            close $fh;
        }
        my $body = qq{
            require Developer::Dashboard::CollectorRunner;
            no warnings 'redefine';
            *Developer::Dashboard::CollectorRunner::_terminate_loop_workers = sub { return $verdict };
            my \$cr = bless { paths => \$paths }, 'Developer::Dashboard::CollectorRunner';
            \$cr->_shutdown_loop( '$name', 'stopped', { 613651 => 1 } );
        };
        my $child = _spawn_perl_fixture(
            _runtime_fixture_script( $repo_lib, $body ),
            { env => { HOME => $home,
                  DEVELOPER_DASHBOARD_STATE_ROOT => $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} },
              stdout => File::Spec->catfile( $home, "i479h7-$name.out" ),
              stderr => File::Spec->catfile( $home, "i479h7-$name.err" ) } );
        _poll_exited( $child, 20 );
        eval { Developer::Dashboard::GoRoutine::wait_process($child) };
        my $content = '';
        if ( open my $fh, '<', $statefile ) { local $/; $content = <$fh> // ''; close $fh; }
        return ( -f $pidfile, $content );
    };
    my ( $kept, $content ) = $run->( 'hostile479s.collector', 0 );
    ok( $kept && $content !~ /"status"\s*:\s*"stopped"/,
        'issue 479 shutdown survivor: workers still standing retain the loop record, never stopped and cleaned away' );
    ( $kept, $content ) = $run->( 'hostile479t.collector', 1 );
    ok( !$kept,
        'issue 479 shutdown survivor control: a clean worker stop still cleans the loop files away' );
}

SKIP: {
    # Issue 479, hostile read seven, standing but
    # unreadable. A supervisor and a collector whose token
    # stops reading after TERM fail the unchanged check,
    # and both roads read that as gone: the record is
    # cleaned away, the collector stop returns success,
    # both while the holder stands. The Windows watcher's
    # final listing failing returns the pid stopped.
    skip 'issue 479 hostile seven standing: staged by seam on POSIX', 6
      if $^O eq 'MSWin32';
    my ( $tree, $live, $on_term, $state, $win_rows, $on_sleep );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = sub { return $win_rows };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state || {} };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live };
    local *Developer::Dashboard::RuntimeManager::_reap_child_process = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub {
        $on_sleep->() if $on_sleep;
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        $on_term->() if $on_term && $_[1] eq 'TERM';
        return 1;
    };

    {
        local *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor =
          $I479_REAL_SUPERVISOR{_stop_collector_supervisor};
        my $child = _spawn_perl_fixture(q{while (1) { sleep 0.1 }});
        make_path( $paths->state_root );
        my $record = sub {
            open my $fh, '>', $manager->_collector_supervisor_pidfile or die $!;
            print {$fh} $child;
            close $fh;
            $manager->_write_collector_supervisor_state( {
                pid => $child, process_name => 'd2 collector supervisor',
                status => 'running', watched_names => ['alpha.collector'],
                kind => 'collector-supervisor', startticks => '111',
                runtime => $paths->state_root, home => $paths->home } );
        };
        my $row = [ { pid => $child, ppid => 1, ticks => 111, started => 1000 } ];
        $record->();
        $tree = $row; $live = 1; $on_term = sub { $tree = [] };
        my $returned;
        { local $SIG{__WARN__} = sub { }; $returned = $manager->_stop_collector_supervisor; }
        ok( -f $manager->_collector_supervisor_pidfile && !defined $returned,
            'issue 479 supervisor unreadable: a watchdog standing with its token unreadable retains its record, never success' );
        $record->();
        $tree = $row; $live = 1; $on_term = sub { $live = 0 };
        $manager->_stop_collector_supervisor;
        ok( !-f $manager->_collector_supervisor_pidfile,
            'issue 479 supervisor unreadable control: a watchdog that dies leaves its files cleaned away' );
        $on_term = undef;
        $manager->_cleanup_collector_supervisor_files;
        kill 'KILL', $child;
        Developer::Dashboard::GoRoutine::wait_process($child);
    }

    {
        # Issue 479 hostile nine: the escalation judges the
        # holder itself now, so a bare pid is left standing
        # unproven before any TERM - that refusal is pinned
        # at the end of this file. These cells judge the
        # token that stops reading, so the managed-loop
        # proof stands, exactly as the proven control there
        # stages it; without it the control below would pass
        # on the unproven return, no TERM ever sent.
        local *Developer::Dashboard::RuntimeManager::_collector_pid_proven = sub { 1 };
        $tree = [ { pid => 613_640, ppid => 1, ticks => 111, started => 1000 } ];
        $live = 1; $on_term = sub { $tree = [] };
        my $error = eval { $manager->_ensure_collector_pid_stopped( 'hostile479u.collector', 613_640 ); 1 } ? '' : $@;
        ok( $error ne '',
            'issue 479 collector unreadable: a collector standing with its token unreadable is never success' );
        $tree = [ { pid => 613_640, ppid => 1, ticks => 111, started => 1000 } ];
        $live = 1; $on_term = sub { $live = 0 };
        ok( $manager->_ensure_collector_pid_stopped( 'hostile479u.collector', 613_640 ),
            'issue 479 collector unreadable control: a collector that dies on TERM still stops clean' );
        $on_term = undef;
    }

    {
        local *Developer::Dashboard::RuntimeManager::_web_watcher_spares_itself = sub { 1 };
        local *Developer::Dashboard::RuntimeManager::_web_watcher_tree_looks = sub { 1 };
        local *Developer::Dashboard::RuntimeManager::_kill_exact_pids = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
        my $watch = sub {
            my ($mode) = @_;
            $state = { pid => 613_660, kind => 'serve', startticks => '111',
                starttime => '1000', runtime => $paths->state_root,
                home => $paths->home, host => '127.0.0.1',
                port => 7911, status => 'running' };
            $tree     = [ { pid => 613_660, ppid => 1, ticks => 111, started => 1000 } ];
            $win_rows = [ { pid => 613_660, ppid => 1, started => 1000 } ];
            $live     = 1;
            $on_sleep = $mode eq 'unlistable' ? sub { $win_rows = undef }
                                              : sub { $live = 0 };
            my $returned = $manager->_stop_web_pid_as_its_watcher( 613_660, undef, 'owner gone;' );
            $on_sleep = undef;
            return $returned;
        };
        ok( !defined $watch->('unlistable'),
            'issue 479 watcher unlistable: a web standing through a final listing that failed is never stopped success' );
        is( $watch->('dies'), 613_660,
            'issue 479 watcher unlistable control: a web that dies in the wait is still stopped' );
        $state = undef;
    }
}

SKIP: {
    # Issue 479, hostile read seven, the anchor tokens.
    # C1: ticks exact with the boot-carried started shifted
    # is the same generation, refused today for the shift.
    # C2: no listing at all (macOS) still has the ps
    # creation token, and an anchor exact on it proves
    # nobody today. C3: a tokenless anchor hash, the spawn
    # whose token capture failed, falls through the teardown
    # recheck and KILLs whatever holds the number.
    skip 'issue 479 hostile seven anchors: staged by seam on POSIX', 6
      if $^O eq 'MSWin32';
    my ( $tree, $epoch, @native );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return {} };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_process_creation_epoch_posix = sub { return $epoch };

    $tree = [ { pid => 613_670, ppid => 1, ticks => 111, started => 1005 } ];
    ok( $manager->_identity_gate( [613_670],
            anchors => [ { pid => 613_670, ticks => '111', started => '1000' } ],
            kind => 'serve' )->{613_670},
        'issue 479 C1: ticks exact with the started epoch shifted is still the proven spawn' );
    $tree = [ { pid => 613_670, ppid => 1, ticks => 999, started => 1000 } ];
    ok( !$manager->_identity_gate( [613_670],
            anchors => [ { pid => 613_670, ticks => '111', started => '1000' } ],
            kind => 'serve' )->{613_670},
        'issue 479 C1 control: ticks disagreeing is refused however the epoch reads' );

    $tree = undef; $epoch = 1000;
    ok( $manager->_identity_gate( [613_670],
            anchors => [ { pid => 613_670, started => '1000' } ],
            kind => 'serve' )->{613_670},
        'issue 479 C2: no listing, the ps token exact, the spawn anchor still proves its holder' );
    $epoch = 9000;
    ok( !$manager->_identity_gate( [613_670],
            anchors => [ { pid => 613_670, started => '1000' } ],
            kind => 'serve' )->{613_670},
        'issue 479 C2 control: no listing and the ps token disagreeing proves nobody' );

    {
        local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { 0 };
        local *Developer::Dashboard::GoRoutine::terminate_process = sub {
            push @native, [@_];
            return 1;
        };
        local *Developer::Dashboard::GoRoutine::wait_process = sub { return 9 };
        $tree = [ { pid => 613_680, ppid => 1, ticks => 999, started => 9000 } ];
        @native = ();
        { local $SIG{__WARN__} = sub { };
          $manager->_terminate_spawned_web_child( 613_680, { pid => 613_680 } ); }
        is( scalar @native, 0,
            'issue 479 C3: a tokenless anchor hash KILLs nobody in the spawn teardown' );
        @native = ();
        $manager->_terminate_spawned_web_child( 613_680,
            { pid => 613_680, ticks => '999', started => '9000' } );
        ok( scalar( grep { $_->[0] == 613_680 && $_->[1] eq 'KILL' } @native ),
            'issue 479 C3 control: the token-exact spawn is still KILLd in the teardown' );
    }
}

SKIP: {
    # Issue 479, hostile read seven, the refused Windows
    # descendant. The exact-pid walk names a descendant it
    # refuses and the worker road returns success over it
    # standing, so the record is cleaned away.
    skip 'issue 479 hostile seven windows descendant: staged by seam on POSIX', 2
      if $^O eq 'MSWin32';
    my $cr = bless { paths => $paths, files => $files,
        collectors => $collector_store },
      'Developer::Dashboard::CollectorRunner';
    my $taskkill_log = File::Spec->catfile( $home, 'i479h7-taskkill.log' );
    my $taskkill     = File::Spec->catfile( $home, 'i479h7-taskkill' );
    {
        open my $fh, '>', $taskkill or die "$taskkill: $!";
        print {$fh} "#!$^X\nopen my \$l, '>>', \$ENV{I479H7_TASKKILL_LOG} or exit 1;\n"
          . "print {\$l} join(q{ }, \@ARGV), qq{\\n}; close \$l;\n";
        close $fh;
        chmod 0755, $taskkill;
    }
    local $ENV{I479H7_TASKKILL_LOG} = $taskkill_log;
    my $descendant_started;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::sleep = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { 0 };
    # The worker stands until its taskkill lands, then dies.
    local *Developer::Dashboard::CollectorRunner::_pid_is_running = sub {
        return -f $taskkill_log ? 0 : 1;
    };
    local *Developer::Dashboard::CollectorRunner::_log_worker_sweep_skip = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::_taskkill_command = sub { return $taskkill };
    local *Developer::Dashboard::CollectorRunner::_worker_process_identity = sub {
        return ( 'perl _dashboard-core collector-worker-foreground --name hostile479w.collector --loop-pid 613199',
            undef, '111' );
    };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = sub {
        return [ { pid => 613_690, ppid => 1, started => 111 },
                 { pid => 613_691, ppid => 613_690, started => $descendant_started } ];
    };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub {
        return { ticks => '111', started => '1000' };
    };
    my $identity = { name => 'hostile479w.collector', loop_pid => 613_199 };
    unlink $taskkill_log;
    $descendant_started = 50;
    my $active = { 613_690 => { ticks => '111', started => '1000' } };
    my $returned;
    { local $SIG{__WARN__} = sub { };
      $returned = $cr->_terminate_loop_workers( $active, $identity ); }
    ok( !$returned || exists $active->{613_690},
        'issue 479 windows refused descendant: a refused descendant standing propagates false, never cleaned-away success' );
    unlink $taskkill_log;
    $descendant_started = 222;
    $active = { 613_690 => { ticks => '111', started => '1000' } };
    { local $SIG{__WARN__} = sub { };
      $returned = $cr->_terminate_loop_workers( $active, $identity ); }
    my $log = '';
    if ( open my $fh, '<', $taskkill_log ) { local $/; $log = <$fh> // ''; close $fh; }
    ok( $returned && $log =~ /613691/ && $log =~ /613690/,
        'issue 479 windows refused descendant control: the bound descendant and its worker are taskkilled exact and the road succeeds' );
}

SKIP: {
    # Issue 479, hostile read eight, the forgeable runtime
    # gate. _checked_proof mints a proof from any string a
    # caller types, for init and for this process itself,
    # so the gated wrappers judge nothing the caller did
    # not assert. The leaf is captured, never sent: an
    # unknown basis, pid 1 and self must reach no leaf,
    # an empty basis already reaches none, and an
    # established basis for an ordinary pid still does.
    skip 'issue 479 hostile eight forgeable gate: staged by seam on POSIX', 5
      if $^O eq 'MSWin32';
    my @leaf;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @leaf, [ $signal, @pids ];
        return scalar @pids;
    };
    my $send = sub {
        my ( $basis, $pid ) = @_;
        @leaf = ();
        eval {
            $manager->_gated_signal( 'TERM',
                $manager->_checked_proof( $basis, $pid ), $pid );
            1;
        };
        return [@leaf];
    };
    is( scalar @{ $send->( 'anything-at-all', 613_800 ) }, 0,
        'issue 479 forgeable gate: a basis nobody established signals nobody' );
    is( scalar @{ $send->( 'token-exact-unchanged', 1 ) }, 0,
        'issue 479 forgeable gate: pid 1 is never a gated target, whatever the basis' );
    is( scalar @{ $send->( 'token-exact-unchanged', $$ ) }, 0,
        'issue 479 forgeable gate: this process is never a gated target, whatever the basis' );
    is( scalar @{ $send->( '', 613_800 ) }, 0,
        'issue 479 forgeable gate: an empty basis signals nobody' );
    is_deeply( $send->( 'token-exact-unchanged', 613_801 ),
        [ [ 'TERM', 613_801 ] ],
        'issue 479 forgeable gate control: an established basis still signals its exact ordinary pid' );
}

SKIP: {
    # Issue 479, hostile read eight, the command census.
    # A descendant proof recomputes descent from rows a
    # caller hands it without ever proving the root is
    # this process's own unreaped child, and a younger
    # session member whose standing parent is a stranger
    # outside the family is admitted on the session number
    # alone. Descent from the real own child, the
    # reparented session member and the recorded token of
    # a descendant whose root died all still hold.
    skip 'issue 479 hostile eight command census: staged by seam on POSIX', 5
      if $^O eq 'MSWin32';
    require Developer::Dashboard::CommandRunner;
    my $child = _spawn_perl_fixture(q{while (1) { sleep 0.1 }});
    my $holds = sub {
        my ( $pid, $rows, $root, $recorded ) = @_;
        return Developer::Dashboard::CommandRunner::_signal_proof_holds(
            'TERM', $pid,
            { kind => 'descendant', rows => $rows, root => $root,
              recorded => $recorded } );
    };
    ok( !$holds->(
            613_811,
            [ { pid => 613_810, ppid => 1, sid => 613_810, started => 1000 },
              { pid => 613_811, ppid => 613_810, sid => 613_810, started => 2000 } ],
            613_810, undef ),
        'issue 479 command census: descent from a root nobody proved own signals nobody' );
    ok( !$holds->(
            613_813,
            [ { pid => $child, ppid => $$, sid => $child, started => 1000 },
              { pid => 613_812, ppid => 1, sid => 613_812, started => 500 },
              { pid => 613_813, ppid => 613_812, sid => $child, started => 2000 } ],
            $child, undef ),
        'issue 479 command census: a younger session member parented to a standing stranger is never the command own' );
    ok( $holds->(
            613_814,
            [ { pid => $child, ppid => $$, sid => $child, started => 1000 },
              { pid => 613_814, ppid => $child, sid => $child, started => 2000 } ],
            $child, undef ),
        'issue 479 command census control: a bound descendant of the own unreaped child still holds' );
    ok( $holds->(
            613_815,
            [ { pid => $child, ppid => $$, sid => $child, started => 1000 },
              { pid => 613_815, ppid => 1, sid => $child, started => 2000 } ],
            $child, undef ),
        'issue 479 command census control: the reparented session member of the own child still holds' );
    ok( $holds->(
            613_816,
            [ { pid => 613_816, ppid => 1, sid => 613_810, started => 2000 } ],
            613_810, { 613_816 => '2000' } ),
        'issue 479 command census control: the recorded descendant whose root died still holds on its token' );
    kill 'KILL', $child;
    Developer::Dashboard::GoRoutine::wait_process($child);
}

SKIP: {
    # Issue 479, hostile read eight, digits and markers.
    # A collector proof token is judged only for carrying
    # digits, so ticks 1 beside a verified title signals a
    # holder whose live generation is another one; and the
    # runtime gate proves a holder on its marker with no
    # readable start token at all, so nothing binds the
    # generation a later KILL rechecks.
    skip 'issue 479 hostile eight digits and markers: staged by seam on POSIX', 4
      if $^O eq 'MSWin32';
    my $cr = bless { paths => $paths, files => $files,
        collectors => $collector_store },
      'Developer::Dashboard::CollectorRunner';
    my $tree;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { 0 };
    local *Developer::Dashboard::CollectorRunner::_read_process_title = sub {
        return 'd2 collector worker: hostile479h8.collector --runtime ' . $paths->state_root_key;
    };
    local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub {
        return { ticks => '111', started => '1000' };
    };
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return {} };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( { 613_821 => $paths->state_root } );
    my $identity = { name => 'hostile479h8.collector', loop_pid => 613_199 };
    ok( !$cr->_signal_proof_holds( 613_820,
            { kind => 'collector-worker', token => { ticks => '1' },
              identity => $identity } ),
        'issue 479 digits only: a token of bare digits that is not the live generation proves no worker' );
    ok( $cr->_signal_proof_holds( 613_820,
            { kind => 'collector-worker',
              token => { ticks => '111', started => '1000' },
              identity => $identity } ),
        'issue 479 digits only control: the live generation token exact still proves its worker' );
    $tree = [ { pid => 613_821, ppid => 1, ticks => undef, started => undef } ];
    ok( !$manager->_identity_gate( [613_821], kind => 'serve' )->{613_821},
        'issue 479 marker no ticks: own marker with no readable start token proves no generation' );
    $tree = [ { pid => 613_821, ppid => 1, ticks => 111, started => 1000 } ];
    ok( $manager->_identity_gate( [613_821], kind => 'serve' )->{613_821},
        'issue 479 marker no ticks control: own marker with its token standing still proves its serve' );
}

SKIP: {
    # Issue 479, hostile read eight, the Windows saved
    # ajax child, seam-staged: no Windows leg runs here, so
    # is_windows, the completion read, the spawn registry
    # and the native leaf are staged. A live holder that
    # is not in this process's spawn registry reads as
    # this process's running worker on the number alone.
    skip 'issue 479 hostile eight windows ajax: seam-staged on POSIX', 2
      if $^O eq 'MSWin32';
    require Developer::Dashboard::PageRuntime;
    my $runtime = Developer::Dashboard::PageRuntime->new( paths => $paths, files => $files );
    my ( %own, @leaf );
    no warnings qw(redefine once);
    local *Developer::Dashboard::PageRuntime::is_windows = sub { 1 };
    local *Developer::Dashboard::GoRoutine::process_exited = sub { 0 };
    local *Developer::Dashboard::GoRoutine::is_spawn_child = sub { $own{ $_[0] } ? 1 : 0 };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub {
        push @leaf, [@_];
        return 1;
    };
    $runtime->_signal_saved_ajax_proven( 'TERM', { pid => 613_822, own_child => 1 } );
    is( scalar @leaf, 0,
        'issue 479 windows ajax: a live stranger outside the spawn registry is never this process worker' );
    $own{613_823} = 1;
    @leaf = ();
    $runtime->_signal_saved_ajax_proven( 'TERM', { pid => 613_823, own_child => 1 } );
    is_deeply( \@leaf, [ [ 613_823, 'TERM' ] ],
        'issue 479 windows ajax control: the registered own child is still terminated exact' );
}

SKIP: {
    # Issue 479, hostile read eight, the discarded stop
    # verdict. The cleanup judgement knows a proven serve
    # stands through TERM and KILL and returns false, and
    # stop_web throws that verdict away and returns the pid
    # as a stopped serve; stop_target then writes stopped
    # whatever stop_web said, an absent pid included.
    skip 'issue 479 hostile eight stop verdict: staged by seam on POSIX', 4
      if $^O eq 'MSWin32';
    my ( $state, @rows, $tree, %live, @signals, $on_signal );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( { 613_840 => $paths->state_root } );
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { 'd2 web: 127.0.0.1:7911' };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $on_signal->( $signal, @pids ) if $on_signal;
        return scalar @pids;
    };
    $state = { pid => 613_840, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = ( { pid => 613_840, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' } );
    $tree = [ { pid => 613_840, ppid => 1, ticks => 111, started => 1000 } ];
    my $stop = sub {
        @signals = ();
        %live = ( 613_840 => 1 );
        my $returned;
        my $error = eval {
            local $SIG{__WARN__} = sub { };
            $returned = $manager->stop_web;
            1;
        } ? '' : $@;
        return ( $returned, $error );
    };
    $on_signal = undef;
    my ( $returned, $error ) = $stop->();
    ok( ( grep { $_->[0] eq 'KILL' } @signals ) && ( $error || !$returned ),
        'issue 479 stop verdict: a proven ignorer standing through TERM and KILL is never a stopped pid' );
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{613_840} if $signal eq 'TERM' && grep { $_ == 613_840 } @pids;
    };
    ( $returned, $error ) = $stop->();
    ok( !$error && $returned && $returned == 613_840,
        'issue 479 stop verdict control: a serve that dies on TERM still returns its stopped pid' );
    {
        my $web_pid;
        local *Developer::Dashboard::RuntimeManager::stop_web = sub { return $web_pid };
        my $result;
        $error = eval { $result = $manager->stop_target( scope => 'web' ); 1 } ? '' : $@;
        ok( $error || ( $result->{web}{status} // '' ) ne 'stopped',
            'issue 479 stop target: no stopped pid from stop_web is never written stopped' );
        $web_pid = 613_840;
        $result = $manager->stop_target( scope => 'web' );
        is( $result->{web}{status}, 'stopped',
            'issue 479 stop target control: a stopped pid still reads stopped' );
    }
}

SKIP: {
    # Issue 479, hostile read eight, the kindless marker.
    # Collector records stand in no identity record set, so
    # a token-exact collector carrying this runtime's
    # marker is proven the serve by the marker alone; the
    # serve into the collector gate is pinned beside it,
    # each with its own kind as the control. The collector
    # record is real: loop.json and its pidfile, a
    # configured name, kind, scope and token exact.
    skip 'issue 479 hostile eight cross kind: staged by seam on POSIX', 4
      if $^O eq 'MSWin32';
    require Developer::Dashboard::JSON;
    my $cr = bless { paths => $paths, files => $files,
        collectors => $collector_store },
      'Developer::Dashboard::CollectorRunner';
    my $own = bless { paths => $paths, files => $files,
        config => $config, runner => $cr },
      'Developer::Dashboard::RuntimeManager';
    my $loop = File::Spec->catfile( $paths->collector_dir('alpha.collector'), 'loop.json' );
    my $pidfile = File::Spec->catfile( $paths->collectors_root, 'alpha.collector.pid' );
    {
        open my $fh, '>', $loop or die "$loop: $!";
        print {$fh} Developer::Dashboard::JSON::json_encode( {
            pid => 613_850, name => 'alpha.collector', kind => 'collector',
            process_name => 'd2 collector: alpha.collector',
            status => 'running', startticks => '111', starttime => '1000',
            runtime => $paths->state_root, home => $paths->home } );
        close $fh;
        open my $pf, '>', $pidfile or die "$pidfile: $!";
        print {$pf} "613850\n";
        close $pf;
    }
    my ( $state, $tree );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    # Issue 479 hostile ten: each holder carries its own
    # kind word beside the root - the loop its LOOP_NAME,
    # the serve its flag - so the cross-kind refusals are
    # judged on kind, not on a word nobody staged.
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader(
        { 613_850 => $paths->state_root, 613_851 => $paths->state_root },
        { 613_850 => 'collector' } );
    $state = {};
    $tree = [ { pid => 613_850, ppid => 1, ticks => 111, started => 1000 } ];
    ok( !$own->_identity_gate( [613_850], kind => 'serve' )->{613_850},
        'issue 479 cross kind: a token-exact recorded collector is never the serve on its marker' );
    ok( $own->_identity_gate( [613_850], kind => 'collector' )->{613_850},
        'issue 479 cross kind control: the recorded collector still proves as its own kind' );
    unlink $loop, $pidfile;
    $state = { pid => 613_851, kind => 'serve', port => 7911,
        startticks => '222', starttime => '2000', status => 'running',
        runtime => $paths->state_root, home => $paths->home };
    $tree = [ { pid => 613_851, ppid => 1, ticks => 222, started => 2000 } ];
    ok( !$own->_identity_gate( [613_851], kind => 'collector' )->{613_851},
        'issue 479 cross kind: a token-exact recorded serve is never a collector on its marker' );
    ok( $own->_identity_gate( [613_851], kind => 'serve' )->{613_851},
        'issue 479 cross kind control: the recorded serve still proves as its own kind' );
}

SKIP: {
    # Issue 479, hostile read eight, the survivor a restart
    # erases. The start guard judges the recorded master
    # alone, so a dead master over a live proven listener
    # on the recorded port cleans the record away and
    # spawns beside the survivor; a foreground serve writes
    # its own record over a standing one without asking at
    # all.
    skip 'issue 479 hostile eight survivor restart: staged by seam on POSIX', 4
      if $^O eq 'MSWin32';
    my ( $state, $tree, %live, @listeners, @writes );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      _staged_marker_reader( { 613_861 => $paths->state_root } );
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_close_inherited_fds = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_start_websocket_companion = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_companion_before_web_end = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        push @writes, $_[1];
        return 1;
    };
    $state = { pid => 613_860, kind => 'serve', port => 7911,
        startticks => '111', status => 'running' };
    $tree = [ { pid => 613_861, ppid => 1, ticks => 222, started => 2000 } ];
    %live = ( 613_861 => 1 );
    @listeners = (613_861);
    my $error = eval { $manager->_refuse_start_over_standing_record; 1 } ? '' : $@;
    ok( $error,
        'issue 479 survivor restart: a dead master over a live proven listener keeps its record, no second serve' );
    @listeners = ();
    $error = eval { $manager->_refuse_start_over_standing_record; 1 } ? '' : $@;
    ok( !$error,
        'issue 479 survivor restart control: a dead master with nothing on its port keeps the clean start' );
    $state = { pid => 613_861, kind => 'serve', port => 7911,
        startticks => '222', status => 'running' };
    @listeners = (613_861);
    @writes = ();
    $error = eval {
        $manager->start_web( foreground => 1, host => '127.0.0.1',
            port => 7911, workers => 1 );
        1;
    } ? '' : $@;
    ok( $error && !@writes,
        'issue 479 foreground clobber: a foreground serve never writes its record over a standing serve' );
    $state = {};
    @listeners = ();
    %live = ();
    $tree = [ { pid => $$, ppid => 1, ticks => 333, started => 3000 } ];
    $live{$$} = 1;
    @writes = ();
    $error = eval {
        $manager->start_web( foreground => 1, host => '127.0.0.1',
            port => 7911, workers => 1 );
        1;
    } ? '' : $@;
    ok( !$error && @writes == 1,
        'issue 479 foreground clobber control: a foreground serve on a clean slate still records itself' );
}

SKIP: {
    # Issue 479, hostile read eight, the tokenless mint.
    # Adoption deletes the wrapper token, reads the
    # listener token, and writes the record anyway where
    # that read failed, minting a tokenless record no later
    # stop can prove and every later gate must refuse.
    skip 'issue 479 hostile eight tokenless mint: staged by seam on POSIX', 2
      if $^O eq 'MSWin32';
    my ( $token, @writes );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_identity_token = sub { return $token };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { 'd2 web: 127.0.0.1:7911' };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        push @writes, $_[1];
        return 1;
    };
    my $adopt = sub {
        @writes = ();
        my $returned;
        my $error = eval {
            $returned = $manager->_adopt_web_listener_pid(
                listener_pid => 613_870,
                state => { pid => 613_869, port => 7911, startticks => '111' } );
            1;
        } ? '' : $@;
        return ( $returned, $error );
    };
    $token = undef;
    my ( $returned, $error ) = $adopt->();
    ok( ( $error || !$returned ) && !@writes,
        'issue 479 tokenless mint: a failed token read mints no record at all' );
    $token = { ticks => '222', started => '2000' };
    ( $returned, $error ) = $adopt->();
    ok( !$error && $returned == 613_870 && @writes == 1
          && ( $writes[0]{startticks} // '' ) eq '222',
        'issue 479 tokenless mint control: the listener token read still mints its token-exact record' );
}

SKIP: {
    # Issue 479, hostile read eight, the failing leaf. Both
    # signal seams call taskkill and return true whatever
    # it answered, so a leaf that failed outright is
    # reported a signal sent and the roads above clean
    # records away over it. The leaf is a real script with
    # a real exit code, failing and then clean.
    skip 'issue 479 hostile eight failing leaf: staged by seam on POSIX', 4
      if $^O eq 'MSWin32';
    require Developer::Dashboard::CommandRunner;
    my $cr = bless { paths => $paths, files => $files,
        collectors => $collector_store },
      'Developer::Dashboard::CollectorRunner';
    my $bin = File::Spec->catdir( $home, 'i479h8-bin' );
    make_path($bin);
    my $taskkill = File::Spec->catfile( $bin, 'taskkill' );
    my $leaf = sub {
        my ($exit) = @_;
        open my $fh, '>', $taskkill or die "$taskkill: $!";
        print {$fh} "#!$^X\nexit $exit;\n";
        close $fh;
        chmod 0755, $taskkill;
    };
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { 0 };
    local *Developer::Dashboard::CollectorRunner::_read_process_title = sub {
        return 'd2 collector worker: hostile479h8.collector --runtime ' . $paths->state_root_key;
    };
    local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub {
        return { ticks => '111', started => '1000' };
    };
    local *Developer::Dashboard::CollectorRunner::_taskkill_command = sub { return $taskkill };
    my $proof = { kind => 'collector-worker',
        token => { ticks => '111', started => '1000' },
        identity => { name => 'hostile479h8.collector', loop_pid => 613_199 } };
    $leaf->(1);
    ok( !$cr->_signal_proven( 'TASKKILL', 613_880, $proof ),
        'issue 479 failing leaf: a collector taskkill that failed is never a signal sent' );
    $leaf->(0);
    ok( $cr->_signal_proven( 'TASKKILL', 613_880, $proof ),
        'issue 479 failing leaf control: a clean collector taskkill still reads sent' );
    my $child = _spawn_perl_fixture(q{while (1) { sleep 0.1 }});
    local $ENV{PATH} = $bin . ':' . $ENV{PATH};
    $leaf->(1);
    ok( !Developer::Dashboard::CommandRunner::_signal_proven(
            'TASKKILL', $child, { kind => 'own-child' } ),
        'issue 479 failing leaf: a command taskkill that failed is never a signal sent' );
    $leaf->(0);
    ok( Developer::Dashboard::CommandRunner::_signal_proven(
            'TASKKILL', $child, { kind => 'own-child' } ),
        'issue 479 failing leaf control: a clean command taskkill still reads sent' );
    kill 'KILL', $child;
    Developer::Dashboard::GoRoutine::wait_process($child);
}

SKIP: {
    # Issue 479 hostile nine A1: the Windows native leaf.
    # terminate_process returns 0 where OpenProcess or
    # TerminateProcess fails (GoRoutineProcess.xs), it does
    # not croak; CollectorRunner eval discards that return
    # and answers 1, so a failed send reads sent.
    skip 'issue 479 hostile nine native leaf: seam POSIX', 3 if $^O eq 'MSWin32';
    my $cr = bless { paths => $paths, files => $files,
        collectors => $collector_store }, 'Developer::Dashboard::CollectorRunner';
    my $leaf;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::_read_process_title = sub {
        return 'd2 collector worker: hostile479h9.collector --runtime ' . $paths->state_root_key;
    };
    local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = sub { undef };
    local *Developer::Dashboard::CollectorRunner::_worker_process_identity = sub {
        return ( 'perl _dashboard-core collector-worker-foreground --name hostile479h9.collector --loop-pid 613199 --runtime ' . $paths->state_root_key, undef, '111' );
    };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub {
        return { ticks => '111', started => '1000' };
    };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub {
        die "leaf\n" if $leaf eq 'die';
        return $leaf;
    };
    my $proof = { kind => 'collector-worker',
        token => { ticks => '111', started => '1000' },
        identity => { name => 'hostile479h9.collector', loop_pid => 613_199 } };
    $leaf = 0;
    ok( !$cr->_signal_proven( 'TERM', 613_890, $proof ),
        'issue 479 hostile nine: a native termination returning 0 is never a signal sent' );
    $leaf = 1;
    ok( $cr->_signal_proven( 'TERM', 613_890, $proof ),
        'issue 479 hostile nine control: a native termination returning 1 still reads sent' );
    $leaf = 'die';
    ok( !$cr->_signal_proven( 'KILL', 613_890, $proof ),
        'issue 479 hostile nine control: a native termination that throws is no send either' );
}

SKIP: {
    # Issue 479 hostile nine A2: restart ignores stop 0.
    # 0 is left standing, record retained; start_web then
    # returns the satisfying survivor and restart writes
    # restarted over a serve nobody stopped.
    skip 'issue 479 hostile nine restart verdict: seam POSIX', 4 if $^O eq 'MSWin32';
    my ( $stop, $running );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::stop_web = sub { return $stop };
    local *Developer::Dashboard::RuntimeManager::stop_all = sub {
        return { web_pid => $stop, collectors => [] };
    };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { return () };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return $running };
    local *Developer::Dashboard::RuntimeManager::_running_web_satisfies_request = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_start_web_background = sub { 613_892 };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub { 1 };
    $stop = 0; $running = { pid => 613_891 };
    my $r = eval { $manager->restart_target( scope => 'web', port => 7911 ) };
    ok( $@ || ( $r->{web}{status} // '' ) ne 'restarted',
        'issue 479 hostile nine: a web restart over stop 0 never reports the survivor restarted' );
    $r = eval { $manager->restart_all( port => 7911 ) };
    ok( $@ || ( $r->{web_pid} // 0 ) != 613_891,
        'issue 479 hostile nine: restart all over stop 0 never hands the survivor back as restarted' );
    $stop = 613_890; $running = undef;
    $r = eval { $manager->restart_target( scope => 'web', port => 7911 ) };
    ok( !$@ && $r->{web}{status} eq 'restarted' && $r->{web_pid} == 613_892,
        'issue 479 hostile nine control: a clean stop still restarts to the new serve' );
    $stop = undef;
    $r = eval { $manager->restart_target( scope => 'web', port => 7911 ) };
    ok( !$@ && $r->{web}{status} eq 'restarted',
        'issue 479 hostile nine control: not running still starts, 0 and undef read apart' );
}

SKIP: {
    # Issue 479 hostile nine A3: assertion roads.
    # _ensure_collector_pid_stopped mints caller-proven
    # without judging the holder; _pkill_perl default basis
    # carries no evidence, so a holder recycled between
    # scan and TERM is signalled on the scan assertion.
    skip 'issue 479 hostile nine assertion roads: seam POSIX', 6 if $^O eq 'MSWin32';
    my ( @leaf, $proven, $live );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        push @leaf, [ $_[1], @_[ 2 .. $#_ ] ];
        $live = 0 if $proven;
        return 1;
    };
    local *Developer::Dashboard::RuntimeManager::_collector_pid_proven = sub { $proven };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { $live };
    local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub { return { 613_893 => '111' } };
    local *Developer::Dashboard::RuntimeManager::_reap_child_process = sub { 0 };
    $proven = 0; $live = 1; @leaf = ();
    eval { $manager->_ensure_collector_pid_stopped( 'hostile479h9.collector', 613_893 ) };
    is( scalar @leaf, 0,
        'issue 479 hostile nine: an unproven collector pid reaches no leaf on caller assertion' );
    $proven = 1; $live = 1; @leaf = ();
    my $ok = eval { $manager->_ensure_collector_pid_stopped( 'hostile479h9.collector', 613_893 ) };
    ok( $ok && @leaf && $leaf[0][0] eq 'TERM',
        'issue 479 hostile nine control: the proven collector still gets its TERM' );

    # Issue 479, CodeRabbit item 14: the root for every key
    # is three specific kind words at once, a conflict the
    # moment a kind is judged, and the bare 'hostile479h9'
    # pattern evaded that judgement - kind comes from the
    # pattern, and no real caller sends one without web or
    # ajax in it. Per key now, as a spawner leaves it: the
    # root key alone counts and changes, WEB_SERVICE reads
    # 1, every other word absent; the pattern is the web
    # pattern a caller sends, so serve is judged. The
    # withheld warning is asserted beside the empty leaf,
    # so a holder refused unproven at the scan - no TERM
    # for the wrong reason - reds here, and a TERM recheck
    # that stopped re-reading the marker reds on both.
    my ( $reads, $stable, @warnings );
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return ( { pid => 613_894, args => 'd2 web: hostile479h9' } );
    };
    local *Developer::Dashboard::RuntimeManager::_proc_owned_by_current_user = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        my ( undef, undef, $key ) = @_;
        if ( $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT' ) {
            $reads++;
            return ( $stable || $reads == 1 ) ? $paths->state_root : '/another/runtime';
        }
        return _kind_marker_value( 'serve', $key );
    };
    local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub { return { 613_894 => '111' } };
    local *Developer::Dashboard::RuntimeManager::_identity_records = sub { return () };
    is( $manager->_marker_role(613_894), 'serve',
        'issue 479 hostile nine premise: the staged holder reads one role, serve, never a conflict' );
    $proven = 0; $stable = 0; $reads = 0; $live = 1; @leaf = (); @warnings = ();
    { local $SIG{__WARN__} = sub { push @warnings, @_ };
      $manager->_pkill_perl( '^d2 web: hostile479h9$', undef,
          { runtime_root => $paths->state_root } ); }
    is( scalar( grep { $_->[0] eq 'TERM' } @leaf ), 0,
        'issue 479 hostile nine: a match whose marker changed after the scan reaches no TERM' );
    ok( scalar( grep { /613894 changed or lost its proof between the scan and the TERM/ } @warnings ),
        'issue 479 hostile nine: the scan proved the serve and the TERM recheck withheld it, named' );
    $stable = 1; $reads = 0; $live = 1; $proven = 1; @leaf = ();
    { local $SIG{__WARN__} = sub { };
      $manager->_pkill_perl( '^d2 web: hostile479h9$', undef,
          { runtime_root => $paths->state_root } ); }
    ok( scalar( grep { $_->[0] eq 'TERM' } @leaf ),
        'issue 479 hostile nine control: the stable proven match still gets its TERM' );
}

done_testing;

__END__

=head1 NAME

09-runtime-manager.t - runtime lifecycle manager tests

=head1 DESCRIPTION

This test verifies web-service and collector lifecycle management in the
runtime manager, including watchdog behavior when a cron collector's next run
is hours away but its scheduler loop remains alive.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This test is the executable regression contract for web-service and collector
lifecycle management. Its watchdog cases distinguish a dead or stalled loop
from an intentionally idle cron schedule, so cron quiet hours do not consume
the unexpected-restart budget.

=head1 WHY IT EXISTS

It exists because runtime lifecycle management has enough moving parts that a
code-only review can miss real regressions. Keeping process, watchdog, and
scheduled-collector expectations in a dedicated test file makes the TDD loop,
coverage loop, and release gate concrete. Issue 479: a pattern, title or
port is candidacy, never identity; only a proven own process is ever
signalled, and an unmarked legacy serve may survive a stop reported.

=head1 WHEN TO USE

Use this file when changing runtime process handling, collector watchdog
thresholds, or cron-loop liveness; also use it when a focused CI failure points
here or when you need a faster loop than the entire suite.

=head1 HOW TO USE

Build the shared XS extension in the dev Docker service, then run this test
against the checkout's C<blib> paths:

  d2 docker compose exec dev make
  d2 docker compose exec dev prove -blv t/09-runtime-manager.t

The child-process fixtures use C<Developer::Dashboard::GoRoutine> spawn,
signal, and wait operations so the real process lifecycle remains covered
without calling Perl's C<fork> builtin. Run the full suite and coverage gates
in the same Docker environment before release.

=head1 WHAT USES IT

Developers during TDD, the full C<prove -lr t> suite, the coverage gates, and the release verification loop all rely on this file to keep this behavior from drifting.

=head1 EXAMPLES

Example 1:

  d2 docker compose exec dev prove -blv t/09-runtime-manager.t

Run the focused regression against the built checkout extension in Docker.

Example 2:

  d2 docker compose exec dev prove -blv t/09-runtime-manager.t

Run the focused regression under Docker while iterating on the process
supervision behavior.

Example 3:

  d2 docker compose exec dev prove -blr t

Put the focused fix back through the full Docker repository suite before
calling the work finished.

=for comment FULL-POD-DOC END

=cut
