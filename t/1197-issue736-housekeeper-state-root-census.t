#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Errno qw(EIO EPERM);

use lib 'lib';

use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Housekeeper;
use Developer::Dashboard::JSON qw(json_encode_stored);

my $home = tempdir( CLEANUP => 1 );
my $state_parent = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state_parent;
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
local $ENV{DEVELOPER_DASHBOARD_CHECKERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $keeper = Developer::Dashboard::Housekeeper->new( paths => $paths );
my $state_base = $paths->state_base_root;
my $current_pid = $$;
my $dead_pid_fixture = 2147483646;
my $real_probe_state_pid = \&Developer::Dashboard::Housekeeper::_probe_state_pid;

# _state_root_fixture($name, $age, $files)
# Creates one isolated stale-state root and ages it after writing its files.
# Input: unique directory name, age in seconds, and relative-path/content pairs.
# Output: absolute state-root directory path.
sub _state_root_fixture {
    my ( $name, $age, $files ) = @_;
    my $root = File::Spec->catdir( $state_base, $name, 'candidate' );
    for my $relative ( sort keys %{$files} ) {
        my $file = File::Spec->catfile( $root, split m{/}, $relative );
        my ( $volume, $directory ) = File::Spec->splitpath($file);
        make_path( File::Spec->catpath( $volume, $directory, '' ) );
        open my $fh, '>:raw', $file or die "Unable to write $file: $!";
        print {$fh} $files->{$relative} or die "Unable to write $file: $!";
        close $fh or die "Unable to close $file: $!";
    }
    make_path($root) if !-d $root;
    my $old = time - $age;
    utime $old, $old, $root or die "Unable to age $root: $!";
    return $root;
}

# _root_bytes($root)
# Reads every regular file in a fixture as path/content pairs for exact retention checks.
# Input: state-root path.
# Output: hash reference of relative file names to raw bytes.
sub _root_bytes {
    my ($root) = @_;
    my %files;
    return \%files if !-d $root;
    require File::Find;
    File::Find::find(
        {
            no_chdir => 1,
            wanted   => sub {
                return if !-f $_;
                my $relative = substr( $_, length($root) + 1 );
                open my $fh, '<:raw', $_ or die "Unable to read $_: $!";
                local $/;
                $files{$relative} = <$fh>;
                close $fh or die "Unable to close $_: $!";
            },
        },
        $root,
    );
    return \%files;
}

# _cleanup_root($root, $minimum_age)
# Runs the product stale-root predicate and cleanup against one isolated root.
# Input: state-root path and minimum age in seconds.
# Output: list of cleanup summaries returned for that root.
sub _cleanup_root {
    my ( $root, $minimum_age, %options ) = @_;
    no warnings qw(redefine once);
    local *Developer::Dashboard::PathRegistry::state_base_root = sub {
        return dirname($root);
    };
    local *Developer::Dashboard::Housekeeper::_probe_state_pid = sub {
        my ( $self, $pid, $probe ) = @_;
        return $options{probe_status} if exists $options{probe_status};
        return 0 if !defined $probe && $pid eq "$dead_pid_fixture";
        return $real_probe_state_pid->( $self, $pid, $probe );
    };
    my @retained;
    my @removed = $keeper->_cleanup_state_roots(
        min_age_seconds => $minimum_age,
        scanned         => { state_roots => 0 },
        retained        => \@retained,
    );
    return { removed => \@removed, retained => \@retained };
}

my $live_unproven = _state_root_fixture(
    'issue736-live-unproven-pidfile',
    7200,
    {
        'collectors/alpha.pid'                  => "$current_pid\n",
        'collectors/alpha/loop.json'             => "{torn loop record",
        'runtime.json'                           => json_encode_stored({ runtime_root => '/gone/alpha' }),
    },
);
my $unproven_bytes = _root_bytes($live_unproven);
my $live_unproven_result = _cleanup_root( $live_unproven, 60 );
ok( -d $live_unproven, 'a stale root with a live unproven pidfile holder is retained' );
is_deeply( _root_bytes($live_unproven), $unproven_bytes,
    'the live-unproven root and every record remain byte-identical' );
ok( kill( 0, $current_pid ), 'housekeeping does not signal the live unproven holder' );
ok( !grep( { $_->{path} eq $live_unproven } @{ $live_unproven_result->{removed} } ),
    'housekeeping does not report a live-unproven root as removed' );
ok( grep( { $_->{path} eq $live_unproven } @{ $live_unproven_result->{retained} } ),
    'housekeeping names a retained live-unproven root in its result' );

my $released_root = _state_root_fixture(
    'issue736-holder-release',
    7200,
    {
        'collectors/alpha.pid'       => "$current_pid\n",
        'collectors/alpha/loop.json' => '{torn while holder is live',
    },
);
my $released_result = _cleanup_root( $released_root, 60 );
ok( -d $released_root, 'a live holder retains its old root before the holder record is cleared' );
ok( grep( { $_->{path} eq $released_root } @{ $released_result->{retained} } ),
    'the first cleanup names the holder-retained root' );
my $released_pidfile = File::Spec->catfile( $released_root, 'collectors', 'alpha.pid' );
open my $released_fh, '>', $released_pidfile or die "Unable to update $released_pidfile: $!";
print {$released_fh} "$dead_pid_fixture\n" or die "Unable to update $released_pidfile: $!";
close $released_fh or die "Unable to close $released_pidfile: $!";
my $released_again = _cleanup_root( $released_root, 60 );
ok( !-e $released_root, 'a later cleanup removes the old root once no holder remains' );
ok( grep( { $_->{path} eq $released_root } @{ $released_again->{removed} } ),
    'retention does not latch after its holder is no longer discoverable' );

my $run_retained = _state_root_fixture(
    'issue736-run-retained-summary',
    7200,
    {
        'collectors/alpha.pid'       => "$current_pid\n",
        'collectors/alpha/loop.json' => '{torn loop record',
    },
);
my $run_temp = tempdir( CLEANUP => 1 );
my $run_summary;
{
    no warnings qw(redefine once);
    local *File::Spec::tmpdir = sub { return $run_temp };
    local *Developer::Dashboard::PathRegistry::state_base_root = sub { return dirname($run_retained) };
    $run_summary = $keeper->run( min_age_seconds => 60 );
}
ok( grep( { $_->{path} eq $run_retained } @{ $run_summary->{retained} } ),
    'run() exposes the retained state-root name and reason to its caller' );

my $live_record_only = _state_root_fixture(
    'issue736-live-readable-record',
    7200,
    {
        'collectors/alpha/loop.json' => json_encode_stored({ pid => $current_pid, status => 'unknown' }),
        'runtime.json'               => json_encode_stored({ runtime_root => '/gone/alpha' }),
    },
);
my $record_bytes = _root_bytes($live_record_only);
my $record_result = _cleanup_root( $live_record_only, 60 );
ok( -d $live_record_only, 'a live pid named only by a readable record retains the whole stale root' );
is_deeply( _root_bytes($live_record_only), $record_bytes,
    'the readable-record holder root remains byte-identical' );
ok( grep( { $_->{path} eq $live_record_only } @{ $record_result->{retained} } ),
    'housekeeping names a root retained for a readable-record holder' );

my $permission_denied = _state_root_fixture(
    'issue736-pid-probe-eperm',
    7200,
    {
        'collectors/alpha.pid' => "2147483647\n",
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/eperm' }),
    },
);
my $permission_bytes = _root_bytes($permission_denied);
my $permission_probe = $keeper->_probe_state_pid( 2147483647, sub { $! = EPERM; return 0 } );
ok( !defined $permission_probe, 'the PID probe reports EPERM as uncertain rather than dead' );
my $stale_errno_probe;
{
    local $! = EPERM;
    $stale_errno_probe = $keeper->_probe_state_pid( $dead_pid_fixture, sub { return 0 } );
}
is( $stale_errno_probe, 0, 'a stale EPERM value does not classify a dead PID as uncertain' );
my $permission_result = _cleanup_root( $permission_denied, 60, probe_status => undef );
ok( -d $permission_denied, 'a PID probe denied with EPERM retains the root as uncertain' );
is_deeply( _root_bytes($permission_denied), $permission_bytes,
    'the EPERM root remains byte-identical' );
like( $permission_result->{retained}[0]{reason} // '', qr/EPERM|cannot be signalled/i,
    'the EPERM retention reason is reported' );

my $live_worker_array = _state_root_fixture(
    'issue736-live-worker-array',
    7200,
    {
        'collectors/alpha/loop.json' => json_encode_stored({
            pid => $dead_pid_fixture, active_worker_pids => [$current_pid],
        }),
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/worker-array' }),
    },
);
my $worker_array_result = _cleanup_root( $live_worker_array, 60 );
ok( -d $live_worker_array, 'a live PID in active_worker_pids retains the root' );
ok( grep( { $_->{path} eq $live_worker_array } @{ $worker_array_result->{retained} } ),
    'the active_worker_pids retention is named' );

my $live_worker_tokens = _state_root_fixture(
    'issue736-live-worker-tokens',
    7200,
    {
        'collectors/alpha/loop.json' => json_encode_stored({
            pid => $dead_pid_fixture, active_worker_tokens => { $current_pid => { ticks => 1 } },
        }),
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/worker-tokens' }),
    },
);
my $worker_tokens_result = _cleanup_root( $live_worker_tokens, 60 );
ok( -d $live_worker_tokens, 'a live PID key in active_worker_tokens retains the root' );
ok( grep( { $_->{path} eq $live_worker_tokens } @{ $worker_tokens_result->{retained} } ),
    'the active_worker_tokens retention is named' );

my $torn_worker_array = _state_root_fixture(
    'issue736-torn-worker-array',
    7200,
    {
        'collectors/alpha/loop.json' =>
          '{"pid":' . $dead_pid_fixture . ',"active_worker_pids":[' . $current_pid,
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/torn-worker-array' }),
    },
);
my $torn_worker_array_bytes = _root_bytes($torn_worker_array);
my $torn_worker_array_result = _cleanup_root( $torn_worker_array, 60 );
ok( -d $torn_worker_array,
    'an incomplete active_worker_pids collection retains the root when its contents cannot be fully inspected' );
is_deeply( _root_bytes($torn_worker_array), $torn_worker_array_bytes,
    'the torn worker-array holder root remains byte-identical' );
ok( grep( { $_->{path} eq $torn_worker_array } @{ $torn_worker_array_result->{retained} } ),
    'housekeeping names the root retained for an incomplete worker array' );

my $torn_worker_tokens = _state_root_fixture(
    'issue736-torn-worker-tokens',
    7200,
    {
        'collectors/alpha/loop.json' =>
          '{"pid":' . $dead_pid_fixture . ',"active_worker_tokens":{"' . $current_pid . '":',
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/torn-worker-tokens' }),
    },
);
my $torn_worker_tokens_bytes = _root_bytes($torn_worker_tokens);
my $torn_worker_tokens_result = _cleanup_root( $torn_worker_tokens, 60 );
ok( -d $torn_worker_tokens,
    'an incomplete active_worker_tokens map retains the root when its contents cannot be fully inspected' );
is_deeply( _root_bytes($torn_worker_tokens), $torn_worker_tokens_bytes,
    'the torn worker-token holder root remains byte-identical' );
ok( grep( { $_->{path} eq $torn_worker_tokens } @{ $torn_worker_tokens_result->{retained} } ),
    'housekeeping names the root retained for an incomplete worker-token map' );

my $torn_dead_worker_array = _state_root_fixture(
    'issue736-torn-dead-worker-array',
    7200,
    {
        'collectors/alpha/loop.json' =>
          '{"pid":' . $dead_pid_fixture . ',"active_worker_pids":[' . $dead_pid_fixture . '],"broken":',
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/torn-dead-worker-array' }),
    },
);
my $torn_dead_worker_array_result = _cleanup_root( $torn_dead_worker_array, 60 );
ok( !-e $torn_dead_worker_array,
    'a torn record with a complete dead worker array remains eligible for age cleanup' );
ok( grep( { $_->{path} eq $torn_dead_worker_array } @{ $torn_dead_worker_array_result->{removed} } ),
    'age cleanup reports the torn no-live-worker array root' );

my $torn_dead_worker_tokens = _state_root_fixture(
    'issue736-torn-dead-worker-tokens',
    7200,
    {
        'collectors/alpha/loop.json' => '{"pid":' . $dead_pid_fixture
          . ',"active_worker_tokens":{"' . $dead_pid_fixture . '":{"ticks":1}},"broken":',
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/torn-dead-worker-tokens' }),
    },
);
my $torn_dead_worker_tokens_result = _cleanup_root( $torn_dead_worker_tokens, 60 );
ok( !-e $torn_dead_worker_tokens,
    'a torn record with a complete dead worker-token map remains eligible for age cleanup' );
ok( grep( { $_->{path} eq $torn_dead_worker_tokens } @{ $torn_dead_worker_tokens_result->{removed} } ),
    'age cleanup reports the torn no-live-worker token root' );

my $worker_key_string_record = json_encode_stored({
    pid => $dead_pid_fixture,
    message => "literal 'active_worker_pids':[" . $current_pid . ']',
});
$worker_key_string_record =~ s/\}\s*\z// or die 'Unable to make the worker-key string fixture torn';
my $torn_worker_key_in_string = _state_root_fixture(
    'issue736-torn-worker-key-in-string',
    7200,
    {
        'collectors/alpha/loop.json' => $worker_key_string_record . ',"broken":',
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/torn-worker-key-in-string' }),
    },
);
my $torn_worker_key_in_string_result = _cleanup_root( $torn_worker_key_in_string, 60 );
ok( !-e $torn_worker_key_in_string,
    'a worker-key-looking string in a torn record is not treated as a live worker collection' );
ok( grep( { $_->{path} eq $torn_worker_key_in_string } @{ $torn_worker_key_in_string_result->{removed} } ),
    'age cleanup reports the root with only a worker-key-looking string' );

my $torn_null_worker_array = _state_root_fixture(
    'issue736-torn-null-worker-array',
    7200,
    {
        'collectors/alpha/loop.json' => '{"pid":' . $dead_pid_fixture . ',"active_worker_pids":null,"broken":',
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/torn-null-worker-array' }),
    },
);
my $torn_null_worker_array_result = _cleanup_root( $torn_null_worker_array, 60 );
ok( !-e $torn_null_worker_array,
    'a null active_worker_pids value in a torn record means there are no workers' );
ok( grep( { $_->{path} eq $torn_null_worker_array } @{ $torn_null_worker_array_result->{removed} } ),
    'age cleanup reports the root with a null worker array' );

my $torn_null_worker_tokens = _state_root_fixture(
    'issue736-torn-null-worker-tokens',
    7200,
    {
        'collectors/alpha/loop.json' => '{"pid":' . $dead_pid_fixture . ',"active_worker_tokens":null,"broken":',
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/torn-null-worker-tokens' }),
    },
);
my $torn_null_worker_tokens_result = _cleanup_root( $torn_null_worker_tokens, 60 );
ok( !-e $torn_null_worker_tokens,
    'a null active_worker_tokens value in a torn record means there are no workers' );
ok( grep( { $_->{path} eq $torn_null_worker_tokens } @{ $torn_null_worker_tokens_result->{removed} } ),
    'age cleanup reports the root with a null worker-token map' );

my @worker_token_pids;
Developer::Dashboard::Housekeeper::_collect_record_pids(
    { active_worker_tokens => { 41 => { pid => 42 } } },
    \@worker_token_pids,
);
is_deeply( \@worker_token_pids, ['41'],
    'worker token metadata is not recursively treated as another PID source' );

my $dead_workers = _state_root_fixture(
    'issue736-dead-workers',
    7200,
    {
        'collectors/alpha/loop.json' => json_encode_stored({
            pid => $dead_pid_fixture,
            active_worker_pids => [$dead_pid_fixture],
            active_worker_tokens => { $dead_pid_fixture => { ticks => 1 } },
        }),
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/dead-workers' }),
    },
);
my $worker_probe_count = 0;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::Housekeeper::_probe_state_pid = sub {
        $worker_probe_count++;
        return 0;
    };
    my $worker_census = $keeper->_state_root_holder_census($dead_workers);
    ok( !$worker_census->{retain}, 'dead worker PID sources produce a clean holder census' );
}
is( $worker_probe_count, 1, 'duplicate direct worker PID sources are probed only once' );
_cleanup_root( $dead_workers, 60 );
ok( !-e $dead_workers, 'roots with only dead persisted worker PIDs remain cleanable' );

my $name_suffix_directories = _state_root_fixture(
    'issue736-collector-directory-suffixes',
    7200,
    {
        'collectors/report.json/worker.pid'       => "$dead_pid_fixture\n",
        'collectors/report.pid/worker.json'       => json_encode_stored({ pid => $dead_pid_fixture }),
        'collectors/report.json.daily/worker.pid' => "$dead_pid_fixture\n",
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/suffix-directories' }),
    },
);
_cleanup_root( $name_suffix_directories, 60 );
ok( !-e $name_suffix_directories,
    'collector directories whose names contain .json or .pid are inspected and cleanable' );

my $partial_directory = _state_root_fixture(
    'issue736-partial-directory-read',
    7200,
    { 'runtime.json' => json_encode_stored({ runtime_root => '/gone/partial-directory' }) },
);
my $partial_directory_result;
my $partial_directory_handle;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::Housekeeper::_read_state_directory_entries = sub {
        my ( $self, $dh ) = @_;
        $partial_directory_handle = $dh;
        return ( undef, 'simulated readdir error after partial results' );
    };
    local *Developer::Dashboard::Housekeeper::_close_state_directory = sub {
        my ( $self, $dh, $directory ) = @_;
        CORE::closedir($dh) or die "Unable to close simulated directory $directory: $!";
        return "simulated closedir error for $directory";
    };
    $partial_directory_result = _cleanup_root( $partial_directory, 60 );
}
ok( -d $partial_directory, 'a partial directory listing error retains the root' );
like( $partial_directory_result->{retained}[0]{reason} // '', qr/partial results/,
    'the partial directory listing error is named' );
like( $partial_directory_result->{retained}[0]{reason} // '', qr/simulated closedir error/,
    'the close error is reported alongside the partial listing error' );
ok( !defined fileno($partial_directory_handle), 'the directory handle closes after a partial read error' );

my $failed_record_read = _state_root_fixture(
    'issue736-record-read-error',
    7200,
    { 'runtime.json' => json_encode_stored({ runtime_root => '/gone/read-error' }) },
);
my $failed_record_result;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::Housekeeper::_read_state_record = sub {
        return ( undef, 'simulated read error after open' );
    };
    $failed_record_result = _cleanup_root( $failed_record_read, 60 );
}
ok( -d $failed_record_read, 'a failed state record read retains the root' );
like( $failed_record_result->{retained}[0]{reason} // '', qr/simulated read error/,
    'the failed state record read is named' );

my $partial_read_path = File::Spec->catfile( $failed_record_read, 'runtime.json' );
my $partial_read_count = 0;
my ( $partial_read_bytes, $partial_read_error ) = $keeper->_read_state_bytes(
    $partial_read_path,
    sub {
        my ( $fh, $chunk_ref, $limit ) = @_;
        $partial_read_count++;
        if ( $partial_read_count == 1 ) {
            ${$chunk_ref} = 'partial bytes';
            return length ${$chunk_ref};
        }
        $! = EIO;
        return;
    },
);
ok( !defined $partial_read_bytes, 'a partial state-file read followed by an I/O error is not returned as valid bytes' );
like( $partial_read_error // '', qr/Unable to read state file .*Input\/output error/,
    'a partial state-file read reports its I/O error explicitly' );

my $live_supervisor = _state_root_fixture(
    'issue736-live-supervisor',
    7200,
    {
        'collector-supervisor.pid'  => "$current_pid\n",
        'collector-supervisor.json' => json_encode_stored({ pid => $current_pid, status => 'unknown' }),
        'runtime.json'              => json_encode_stored({ runtime_root => '/gone/supervisor' }),
    },
);
my $supervisor_bytes = _root_bytes($live_supervisor);
my $supervisor_result = _cleanup_root( $live_supervisor, 60 );
ok( -d $live_supervisor, 'a live supervisor holder in the complete root census is retained' );
is_deeply( _root_bytes($live_supervisor), $supervisor_bytes,
    'the live supervisor root and records remain byte-identical' );
ok( grep( { $_->{path} eq $live_supervisor } @{ $supervisor_result->{retained} } ),
    'housekeeping names a root retained for a supervisor holder' );

SKIP: {
    my $live_proven_runner = $keeper->_collector_runner;
    my $live_proven_token = $live_proven_runner->_loop_start_token($current_pid);
    if ( !defined $live_proven_token ) {
        skip 'process start-token inspection is unsupported on this operating system', 3
          if $^O !~ /\A(?:linux|darwin|MSWin32)\z/;
        die "Unable to inspect the current process start token on supported platform $^O";
    }
    my %live_proven_token_field = defined $live_proven_token->{ticks}
      ? ( startticks => $live_proven_token->{ticks} )
      : ( starttime => $live_proven_token->{started} );
    my $live_proven = _state_root_fixture(
        'issue736-live-proven-loop',
        7200,
        {
            'collectors/alpha.pid' => "$current_pid\n",
            'collectors/alpha/loop.json' => json_encode_stored({
                pid          => $current_pid,
                name         => 'alpha',
                process_name => $live_proven_runner->_process_title('alpha'),
                status       => 'running',
                kind         => 'collector',
                %live_proven_token_field,
            }),
            'runtime.json' => json_encode_stored({ runtime_root => '/gone/proven' }),
        },
    );
    ok( $live_proven_runner->_is_managed_loop_in_state_root( $current_pid, 'alpha', $live_proven ),
        'the proven-loop premise is accepted by the real state-root identity check' );
    my $proven_result = _cleanup_root( $live_proven, 60 );
    ok( -d $live_proven, 'a collector loop proven by its root-scoped record is retained' );
    ok( grep( { $_->{path} eq $live_proven } @{ $proven_result->{retained} } ),
        'housekeeping names a root retained for a proven loop' );
}

my $running_loop_without_pid = _state_root_fixture(
    'issue736-running-loop-without-pid',
    7200,
    {
        'collectors/alpha/loop.json' => json_encode_stored({ status => 'running' }),
        'runtime.json'               => json_encode_stored({ runtime_root => '/gone/running-no-pid' }),
    },
);
my $running_loop_bytes = _root_bytes($running_loop_without_pid);
my $running_loop_result = _cleanup_root( $running_loop_without_pid, 60 );
ok( -d $running_loop_without_pid,
    'a running collector loop without a numeric PID is retained as an unproven holder' );
is_deeply( _root_bytes($running_loop_without_pid), $running_loop_bytes,
    'an active loop record without a numeric PID remains byte-identical' );
ok( grep( { $_->{path} eq $running_loop_without_pid } @{ $running_loop_result->{retained} } ),
    'housekeeping names a root retained for an active loop without a numeric PID' );

my $collector_start_race = _state_root_fixture(
    'issue736-collector-start-race',
    7200,
    {
        'collectors/seed/placeholder' => 'present',
        'runtime.json'                => json_encode_stored({ runtime_root => '/gone/racing' }),
    },
);
my $race_census_called = 0;
my @race_retained;
my @race_removed;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::PathRegistry::state_base_root = sub {
        return dirname($collector_start_race);
    };
    local *Developer::Dashboard::Housekeeper::_state_root_holder_census = sub {
        my ( $self, $root ) = @_;
        $race_census_called++;
        my $pidfile = File::Spec->catfile( $root, 'collectors', 'alpha', 'alpha.pid' );
        make_path( dirname($pidfile) );
        open my $fh, '>', $pidfile or die "Unable to create raced pidfile $pidfile: $!";
        print {$fh} "$current_pid\n" or die "Unable to write raced pidfile $pidfile: $!";
        close $fh or die "Unable to close raced pidfile $pidfile: $!";
        return { retain => 0, reason => '' };
    };
    @race_removed = $keeper->_cleanup_state_roots(
        min_age_seconds => 60,
        scanned         => { state_roots => 0 },
        retained        => \@race_retained,
    );
}
is( $race_census_called, 1, 'the collector-start race is staged after a completed census' );
is( $keeper->_probe_state_pid($current_pid), 1,
    'the process used for the post-census race is live but has no collector identity proof' );
ok( -d $collector_start_race, 'a collector starting between census and removal retains its root' );
is( scalar @race_removed, 0, 'a post-census live collector is not reported as removed' );
ok( grep( { $_->{path} eq $collector_start_race } @race_retained ),
    'housekeeping reports the root retained for the post-census collector' );
like( $race_retained[0]{reason} // '', qr/Live or unproven collector PID/,
    'the post-census live PID check supplies the retained-root reason' );

my $supervisor_start_race = _state_root_fixture(
    'issue736-supervisor-start-race',
    7200,
    { 'runtime.json' => json_encode_stored({ runtime_root => '/gone/supervisor-racing' }) },
);
my @supervisor_race_retained;
my @supervisor_race_removed;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::PathRegistry::state_base_root = sub {
        return dirname($supervisor_start_race);
    };
    local *Developer::Dashboard::Housekeeper::_state_root_holder_census = sub {
        my ( $self, $root ) = @_;
        my $pidfile = File::Spec->catfile( $root, 'collector-supervisor.pid' );
        open my $fh, '>', $pidfile or die "Unable to create raced supervisor pidfile $pidfile: $!";
        print {$fh} "$current_pid\n" or die "Unable to write raced supervisor pidfile $pidfile: $!";
        close $fh or die "Unable to close raced supervisor pidfile $pidfile: $!";
        my $old = time - 7200;
        utime $old, $old, $root or die "Unable to age supervisor race root $root: $!";
        return { retain => 0, reason => '', collector_pidfiles => {} };
    };
    @supervisor_race_removed = $keeper->_cleanup_state_roots(
        min_age_seconds => 60,
        scanned         => { state_roots => 0 },
        retained        => \@supervisor_race_retained,
    );
}
ok( -d $supervisor_start_race, 'a supervisor PID file appearing after census retains its state root' );
is( scalar @supervisor_race_removed, 0, 'a post-census supervisor is not reported as removed' );
like( $supervisor_race_retained[0]{reason} // '', qr/supervisor PID.*final recheck/,
    'post-census supervisor retention identifies the final PID recheck' );

my $multiline_collector_recheck = _state_root_fixture(
    'issue736-multiline-collector-final-recheck',
    7200,
    {
        'collectors/alpha.pid' => "$dead_pid_fixture $current_pid\n",
        'runtime.json'         => json_encode_stored({ runtime_root => '/gone/multiline-collector-recheck' }),
    },
);
my $multiline_collector_pidfile = File::Spec->catfile( $multiline_collector_recheck, 'collectors', 'alpha.pid' );
my $multiline_collector_raw = "$dead_pid_fixture $current_pid\n";
my %multiline_collector_probe_count;
my @multiline_collector_retained;
my @multiline_collector_removed;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::PathRegistry::state_base_root = sub {
        return dirname($multiline_collector_recheck);
    };
    local *Developer::Dashboard::Housekeeper::_state_root_holder_census = sub {
        return {
            retain             => 0,
            reason             => '',
            collector_pidfiles => { $multiline_collector_pidfile => $multiline_collector_raw },
        };
    };
    local *Developer::Dashboard::Housekeeper::_probe_state_pid = sub {
        my ( $self, $pid ) = @_;
        $multiline_collector_probe_count{$pid}++;
        return $pid eq "$current_pid" ? 1 : 0;
    };
    @multiline_collector_removed = $keeper->_cleanup_state_roots(
        min_age_seconds => 60,
        scanned         => { state_roots => 0 },
        retained        => \@multiline_collector_retained,
    );
}
is( $multiline_collector_probe_count{"$current_pid"} || 0, 1,
    'an unchanged collector PID file with a non-bare first line reaches later numeric tokens at final recheck' );
ok( -d $multiline_collector_recheck,
    'a live later collector PID token retains the state root at final recheck' );
is( scalar @multiline_collector_removed, 0,
    'a live later collector PID token is not reported as removed' );

my $multiline_supervisor_recheck = _state_root_fixture(
    'issue736-multiline-supervisor-final-recheck',
    7200,
    {
        'collector-supervisor.pid' => "$dead_pid_fixture $current_pid\n",
        'runtime.json'             => json_encode_stored({ runtime_root => '/gone/multiline-supervisor-recheck' }),
    },
);
my $multiline_supervisor_pidfile = File::Spec->catfile( $multiline_supervisor_recheck, 'collector-supervisor.pid' );
my $multiline_supervisor_raw = "$dead_pid_fixture $current_pid\n";
my %multiline_supervisor_probe_count;
my @multiline_supervisor_retained;
my @multiline_supervisor_removed;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::PathRegistry::state_base_root = sub {
        return dirname($multiline_supervisor_recheck);
    };
    local *Developer::Dashboard::Housekeeper::_state_root_holder_census = sub {
        return {
            retain             => 0,
            reason             => '',
            collector_pidfiles => { $multiline_supervisor_pidfile => $multiline_supervisor_raw },
        };
    };
    local *Developer::Dashboard::Housekeeper::_probe_state_pid = sub {
        my ( $self, $pid ) = @_;
        $multiline_supervisor_probe_count{$pid}++;
        return $pid eq "$current_pid" ? 1 : 0;
    };
    @multiline_supervisor_removed = $keeper->_cleanup_state_roots(
        min_age_seconds => 60,
        scanned         => { state_roots => 0 },
        retained        => \@multiline_supervisor_retained,
    );
}
is( $multiline_supervisor_probe_count{"$current_pid"} || 0, 1,
    'the supervisor final recheck probes a later numeric PID token' );
ok( -d $multiline_supervisor_recheck,
    'a live later supervisor PID token retains the state root at final recheck' );
is( scalar @multiline_supervisor_removed, 0,
    'a live later supervisor PID token is not reported as removed' );
like( $multiline_supervisor_retained[0]{reason} // '', qr/Live or unproven supervisor PID.*final recheck/,
    'the later supervisor PID token supplies the final-recheck retention reason' );

my $reused_pid_race = _state_root_fixture(
    'issue736-reused-pid-race',
    7200,
    {
        'collectors/alpha.pid' => "$dead_pid_fixture\n",
        'runtime.json'         => json_encode_stored({ runtime_root => '/gone/reused-pid' }),
    },
);
my $reused_pid_probe_count = 0;
my @reused_pid_retained;
my @reused_pid_removed;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::PathRegistry::state_base_root = sub {
        return dirname($reused_pid_race);
    };
    local *Developer::Dashboard::Housekeeper::_probe_state_pid = sub {
        my ( $self, $pid ) = @_;
        is( $pid, "$dead_pid_fixture", 'the reused PID fixture is probed from its recorded numeric PID' );
        $reused_pid_probe_count++;
        return $reused_pid_probe_count == 1 ? 0 : 1;
    };
    @reused_pid_removed = $keeper->_cleanup_state_roots(
        min_age_seconds => 60,
        scanned         => { state_roots => 0 },
        retained        => \@reused_pid_retained,
    );
}
is( $reused_pid_probe_count, 2, 'an unchanged numeric PID is probed again at the final removal decision' );
ok( -d $reused_pid_race, 'a PID that becomes live after census retains its state root' );
is( scalar @reused_pid_removed, 0, 'a newly live reused PID is not reported as removed' );
like( $reused_pid_retained[0]{reason} // '', qr/Live or unproven collector PID.*final recheck/,
    'the reused live PID retention reason identifies the final check' );

my $multiline_reused_pid_race = _state_root_fixture(
    'issue736-multiline-reused-pid-race',
    7200,
    {
        'collectors/alpha.pid' => "$dead_pid_fixture\n2147483645\n",
        'runtime.json'         => json_encode_stored({ runtime_root => '/gone/multiline-reused-pid' }),
    },
);
my $multiline_probe_count = 0;
my @multiline_retained;
my @multiline_removed;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::PathRegistry::state_base_root = sub {
        return dirname($multiline_reused_pid_race);
    };
    local *Developer::Dashboard::Housekeeper::_probe_state_pid = sub {
        $multiline_probe_count++;
        return $multiline_probe_count == 4 ? 1 : 0;
    };
    @multiline_removed = $keeper->_cleanup_state_roots(
        min_age_seconds => 60,
        scanned         => { state_roots => 0 },
        retained        => \@multiline_retained,
    );
}
is( $multiline_probe_count, 4, 'every numeric PID token is checked during census and final recheck' );
ok( -d $multiline_reused_pid_race, 'a later live numeric token retains a multiline PID file root' );
is( scalar @multiline_removed, 0, 'a later live PID token prevents removal' );
like( $multiline_retained[0]{reason} // '', qr/Live or unproven collector PID.*final recheck/,
    'the later live token supplies the final-recheck retention reason' );

my $collector_read_race = _state_root_fixture(
    'issue736-collector-read-race',
    7200,
    {
        'collectors/seed/placeholder' => 'present',
        'runtime.json'                => json_encode_stored({ runtime_root => '/gone/read-race' }),
    },
);
my @collector_read_retained;
my $read_race_census_calls = 0;
my $read_race_pidfile = File::Spec->catfile( $collector_read_race, 'collectors', 'alpha.pid' );
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::PathRegistry::state_base_root = sub {
        return dirname($collector_read_race);
    };
    local *Developer::Dashboard::Housekeeper::_state_root_holder_census = sub {
        my ( $self, $root ) = @_;
        $read_race_census_calls++;
        my $pidfile = File::Spec->catfile( $root, 'collectors', 'alpha.pid' );
        open my $fh, '>', $pidfile or die "Unable to create raced PID file $pidfile: $!";
        print {$fh} "$current_pid\n" or die "Unable to write raced PID file $pidfile: $!";
        close $fh or die "Unable to close raced PID file $pidfile: $!";
        return { retain => 0, reason => '' };
    };
    # Deterministic race seam: fail only the newly staged PID file read.
    local *Developer::Dashboard::Housekeeper::_read_collector_pidfile = sub {
        my ( $self, $pidfile ) = @_;
        return ( undef, "simulated open failure for $pidfile" ) if $pidfile eq $read_race_pidfile;
        return ( undef, "unexpected PID file read: $pidfile" );
    };
    $keeper->_cleanup_state_roots(
        min_age_seconds => 60,
        scanned         => { state_roots => 0 },
        retained        => \@collector_read_retained,
    );
}
is( $read_race_census_calls, 1, 'the PID-entry read race is staged after the holder census' );
ok( -d $collector_read_race, 'an unreadable PID entry added after census retains the state root' );
like( $collector_read_retained[0]{reason} // '', qr/simulated open failure/,
    'a post-census PID entry open failure has a visible retain reason' );

my $metadata_read_race = _state_root_fixture(
    'issue736-metadata-read-race',
    7200,
    { 'runtime.json' => json_encode_stored({ runtime_root => '/gone/metadata-race' }) },
);
my $metadata_scalar = $keeper->_read_state_metadata($metadata_read_race);
is( ref($metadata_scalar), 'HASH', 'runtime metadata keeps its hash return in scalar context' );
my ( $metadata_list, $metadata_list_error ) = $keeper->_read_state_metadata($metadata_read_race);
is( ref($metadata_list), 'HASH', 'runtime metadata returns its hash in list context' );
ok( !defined $metadata_list_error, 'a successful list-context metadata read has no error' );
my $invalid_metadata = _state_root_fixture(
    'issue736-invalid-runtime-metadata',
    7200,
    { 'runtime.json' => '[]' },
);
my $invalid_metadata_scalar;
my $invalid_metadata_scalar_ok = eval {
    $invalid_metadata_scalar = $keeper->_read_state_metadata($invalid_metadata);
    1;
};
ok( $invalid_metadata_scalar_ok && !defined $invalid_metadata_scalar,
    'invalid runtime metadata keeps its undef return in scalar context' );
my ( $invalid_metadata_list, $invalid_metadata_error ) = $keeper->_read_state_metadata($invalid_metadata);
ok( !defined $invalid_metadata_list, 'invalid runtime metadata has no hash in list context' );
like( $invalid_metadata_error // '', qr/Runtime metadata is invalid/,
    'list context reports an invalid runtime metadata reason' );
my @metadata_read_retained;
my $metadata_read_census_calls = 0;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::PathRegistry::state_base_root = sub {
        return dirname($metadata_read_race);
    };
    local *Developer::Dashboard::Housekeeper::_state_root_holder_census = sub {
        $metadata_read_census_calls++;
        return { retain => 0, reason => '' };
    };
    local *Developer::Dashboard::Housekeeper::_state_root_has_live_collectors = sub {
        return;
    };
    local *Developer::Dashboard::Housekeeper::_read_state_metadata = sub {
        return ( undef, 'simulated metadata read failure after census' );
    };
    $keeper->_cleanup_state_roots(
        min_age_seconds => 60,
        scanned         => { state_roots => 0 },
        retained        => \@metadata_read_retained,
    );
}
is( $metadata_read_census_calls, 1, 'metadata failure is injected after the holder census' );
ok( -d $metadata_read_race, 'a runtime metadata read failure after census retains the state root' );
like( $metadata_read_retained[0]{reason} // '', qr/simulated metadata read failure/,
    'a post-census metadata read failure has a visible retain reason' );

my $age_change_root = _state_root_fixture(
    'issue736-age-check-changed',
    7200,
    { 'runtime.json' => json_encode_stored({ runtime_root => '/gone/age-check' }) },
);
my ( $age_check_count, @age_change_retained ) = (0);
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::PathRegistry::state_base_root = sub {
        return dirname($age_change_root);
    };
    local *Developer::Dashboard::Housekeeper::_path_is_old_enough = sub {
        $age_check_count++;
        return $age_check_count == 1;
    };
    $keeper->_cleanup_state_roots(
        min_age_seconds => 60,
        scanned         => { state_roots => 0 },
        retained        => \@age_change_retained,
    );
}
is( $age_check_count, 2, 'state-root age is checked again immediately before deletion' );
ok( -d $age_change_root, 'a state root that changes age status is retained' );
like( $age_change_retained[0]{reason} // '', qr/changed after age check/,
    'the retention reason reports an age-check race instead of a live runtime' );

my $unknown_supervisor = _state_root_fixture(
    'issue736-unknown-supervisor-state',
    7200,
    {
        'collector-supervisor.json' => json_encode_stored({ status => 'launching' }),
        'runtime.json'              => json_encode_stored({ runtime_root => '/gone/unknown-supervisor' }),
    },
);
my $unknown_supervisor_bytes = _root_bytes($unknown_supervisor);
my $unknown_supervisor_result = _cleanup_root( $unknown_supervisor, 60 );
ok( -d $unknown_supervisor, 'unknown supervisor state with a possible holder is retained' );
is_deeply( _root_bytes($unknown_supervisor), $unknown_supervisor_bytes,
    'unknown supervisor state remains byte-identical' );
ok( grep( { $_->{path} eq $unknown_supervisor } @{ $unknown_supervisor_result->{retained} } ),
    'housekeeping names the root retained for unknown supervisor state' );

my $invalid_supervisor_pid = _state_root_fixture(
    'issue736-invalid-supervisor-pid',
    7200,
    {
        'collector-supervisor.json' => json_encode_stored({ status => 'running', pid => '0' }),
        'runtime.json'              => json_encode_stored({ runtime_root => '/gone/invalid-supervisor-pid' }),
    },
);
my $invalid_supervisor_result = _cleanup_root( $invalid_supervisor_pid, 60 );
ok( -d $invalid_supervisor_pid, 'a running supervisor with an invalid PID retains the state root' );
like( $invalid_supervisor_result->{retained}[0]{reason} // '', qr/no valid PID/,
    'an invalid running-supervisor PID has a visible retention reason' );

my $empty_pidfile_root = _state_root_fixture(
    'issue736-aged-empty-pidfile',
    7200,
    {
        'collectors/alpha/alpha.pid' => '',
        'collectors/beta/beta.pid' => "$dead_pid_fixture\nmetadata\n",
        'runtime.json' => json_encode_stored({ runtime_root => '/gone/empty-pidfile' }),
    },
);
my $empty_pidfile_census = $keeper->_state_root_holder_census($empty_pidfile_root);
my $empty_pidfile_path = File::Spec->catfile( $empty_pidfile_root, 'collectors', 'alpha', 'alpha.pid' );
is( $empty_pidfile_census->{collector_pidfiles}{$empty_pidfile_path}, '',
    'the census snapshots nested PID files using the native path separator' );
my $multiline_pidfile_path = File::Spec->catfile( $empty_pidfile_root, 'collectors', 'beta', 'beta.pid' );
is( $empty_pidfile_census->{collector_pidfiles}{$multiline_pidfile_path}, "$dead_pid_fixture\nmetadata\n",
    'the census snapshots complete PID file bytes for recheck comparison' );
my $empty_pidfile_result = _cleanup_root( $empty_pidfile_root, 60 );
ok( !-e $empty_pidfile_root, 'an unchanged aged empty PID file does not retain a root forever' );
ok( grep( { $_->{path} eq $empty_pidfile_root } @{ $empty_pidfile_result->{removed} } ),
    'age cleanup reports the root with an unchanged empty PID file' );

SKIP: {
    my $mkfifo_available = eval { require POSIX; POSIX->can('mkfifo') };
    skip 'POSIX::mkfifo is unavailable on this platform', 2 if !$mkfifo_available;
    my $nonregular_record = _state_root_fixture(
        'issue736-nonregular-record',
        7200,
        { 'runtime.json' => json_encode_stored({ runtime_root => '/gone/nonregular-record' }) },
    );
    my $fifo = File::Spec->catfile( $nonregular_record, 'collector.pid' );
    my $mkfifo_status = eval { POSIX::mkfifo( $fifo, 0600 ) };
    if ($@) {
        skip 'POSIX::mkfifo is not implemented on this architecture', 2
          if $@ =~ /POSIX::mkfifo not implemented on this architecture/;
        die "Unable to create named pipe $fifo: $@";
    }
    die "Unable to create named pipe $fifo: $!" if !defined $mkfifo_status || $mkfifo_status != 0;
    my $old = time - 7200;
    utime $old, $old, $nonregular_record or die "Unable to age $nonregular_record: $!";
    my $nonregular_result = _cleanup_root( $nonregular_record, 60 );
    ok( -d $nonregular_record, 'a non-regular PID record retains the state root without opening it' );
    like( $nonregular_result->{retained}[0]{reason} // '', qr/non-regular|cannot be read/,
        'a non-regular PID record has a visible retention reason' );
}

SKIP: {
    my $target = tempdir( CLEANUP => 1 );
    my $target_file = File::Spec->catfile( $target, 'state.json' );
    open my $target_fh, '>:raw', $target_file or die "Unable to write $target_file: $!";
    print {$target_fh} json_encode_stored({ pid => $dead_pid_fixture }) or die "Unable to write $target_file: $!";
    close $target_fh or die "Unable to close $target_file: $!";
    my $old = time - 7200;
    utime $old, $old, $target or die "Unable to age $target: $!";
    my $group = File::Spec->catdir( $state_base, 'issue736-root-symlink' );
    make_path($group);
    my $root_link = File::Spec->catfile( $group, 'candidate' );
    skip 'symbolic links are unavailable on this platform', 2 if !symlink $target, $root_link;
    my $link_result = _cleanup_root( $root_link, 60 );
    ok( -l $root_link, 'a symbolic-link state root is retained without following or removing its target' );
    ok( grep( { $_->{path} eq $root_link } @{ $link_result->{retained} } ),
        'housekeeping names a symbolic-link state root it cannot safely census' );
}

SKIP: {
    my $unreadable = _state_root_fixture(
        'issue736-unreadable-record',
        7200,
        {
            'collectors/alpha/loop.json' => json_encode_stored({ status => 'running' }),
            'runtime.json'               => json_encode_stored({ runtime_root => '/gone/unreadable' }),
        },
    );
    my $record = File::Spec->catfile( $unreadable, 'collectors', 'alpha', 'loop.json' );
    chmod 0000, $record or die "Unable to make $record unreadable: $!";
    if ( open my $probe_fh, '<:raw', $record ) {
        close $probe_fh or die "Unable to close permission probe for $record: $!";
        chmod 0600, $record or die "Unable to restore permissions on $record: $!";
        skip 'the current process can open mode-zero records', 3;
    }
    my $unreadable_result = _cleanup_root( $unreadable, 60 );
    ok( -d $unreadable, 'a root with an unreadable state record is retained' );
    ok( grep( { $_->{path} eq $unreadable } @{ $unreadable_result->{retained} } ),
        'housekeeping names the unreadable state root' );
    chmod 0600, $record or die "Unable to restore permissions on $record: $!";
    open my $record_fh, '<:raw', $record or die "Unable to read $record after restoring permissions: $!";
    local $/;
    my $record_bytes_after = <$record_fh>;
    close $record_fh or die "Unable to close $record: $!";
    is( $record_bytes_after, json_encode_stored({ status => 'running' }),
        'unreadable state record bytes are unchanged after retention' );
}

my $torn_young = _state_root_fixture(
    'issue736-torn-young',
    30,
    { 'collectors/alpha/loop.json' => '{' },
);
_cleanup_root( $torn_young, 60 );
ok( -d $torn_young, 'a torn record without discoverable holders is retained before the existing age threshold' );

my $torn_old = _state_root_fixture(
    'issue736-torn-old',
    7200,
    { 'collectors/alpha/loop.json' => '{' },
);
my $torn_result = _cleanup_root( $torn_old, 60 );
ok( !-e $torn_old, 'an old torn record with no discoverable holder is removed past the threshold' );
ok( grep( { $_->{path} eq $torn_old } @{ $torn_result->{removed} } ),
    'age-based removal reports the torn no-holder root' );

my $dead_readable = _state_root_fixture(
    'issue736-dead-readable-control',
    7200,
    {
        'collectors/alpha.pid'      => "$dead_pid_fixture\n",
        'collectors/alpha/loop.json' => json_encode_stored({ pid => $dead_pid_fixture, status => 'stopped' }),
        'runtime.json'              => json_encode_stored({ runtime_root => '/gone/dead' }),
    },
);
_cleanup_root( $dead_readable, 60 );
ok( !-e $dead_readable, 'a dead readable control root is removed normally' );

my $active_root = $paths->state_root;
make_path( File::Spec->catdir( $active_root, 'collectors', 'unknown' ) );
my $active_record = File::Spec->catfile( $active_root, 'collectors', 'unknown', 'loop.json' );
open my $active_fh, '>:raw', $active_record or die "Unable to write $active_record: $!";
print {$active_fh} '{active torn record' or die "Unable to write $active_record: $!";
close $active_fh or die "Unable to close $active_record: $!";
my $active_old = time - 7200;
utime $active_old, $active_old, $active_root or die "Unable to age $active_root: $!";
my $active_result = _cleanup_root( $active_root, 60 );
ok( -d $active_root, 'an active runtime root is untouched even when its record is torn and old' );
ok( !grep( { $_->{path} eq $active_root } @{ $active_result->{removed} } ),
    'cleanup does not report the active root as removed' );

my $invalid_metadata_control = _state_root_fixture(
    'issue736-invalid-metadata-control',
    7200,
    { 'runtime.json' => "[]\n" },
);
my $invalid_metadata_result = _cleanup_root( $invalid_metadata_control, 60 );
ok( !-e $invalid_metadata_control, 'readable invalid metadata with no holders remains eligible for age cleanup' );
ok( grep( { $_->{path} eq $invalid_metadata_control } @{ $invalid_metadata_result->{removed} } ),
    'age cleanup reports the readable invalid-metadata root as removed' );

done_testing();

__END__

=head1 NAME

t/1197-issue736-housekeeper-state-root-census.t - pin Housekeeper protection of unknown and live state roots

=head1 DESCRIPTION

This test pins the issue 736 stale state-root cleanup boundary. It creates isolated
state roots containing live collector and supervisor holders, persisted worker
PIDs, torn loop records, dead readable records, and the active runtime root. It
also checks EPERM, partial directory reads, failed record reads, and collector
names that resemble record suffixes. All possible-holder roots remain unchanged,
no holder is signalled, and torn roots with no discoverable holder are retained
before the existing minimum age and removed after it. Complete worker
collections are recovered only from object-member keys; null means no workers,
and key-like text inside a string is ignored. Final rechecks inspect each
distinct numeric PID token in unchanged collector and supervisor PID files. The
fixture uses the current test process as an unproven live PID so it does not spawn
or signal an unrelated process.

=head1 PURPOSE

The test prevents stale cleanup from deleting a whole root while a holder remains
discoverable in a pidfile or readable record, while preserving age-based cleanup
for torn records only after a complete no-holder census.

=head1 WHEN TO RUN

Run this test when changing Housekeeper state-root cleanup, collector loop records,
supervisor state records, or the age threshold used by stale cleanup.

=head1 HOW TO RUN

Run the focused test from the repository root with:

  prove -Ilib -Iblib/lib -Iblib/arch t/1197-issue736-housekeeper-state-root-census.t

=head1 EXAMPLES

Run the pin by itself with C<prove -lv t/1197-issue736-housekeeper-state-root-census.t>.

Run the pin with Housekeeper's existing coverage file using C<prove -lv t/1197-issue736-housekeeper-state-root-census.t t/77-housekeeper-coverage.t> only when the active ticket or a reviewer explicitly requires that neighbour file.

=head1 USERS

This file is run by Perl's test harness and guards Housekeeper's production state-root cleanup behavior.

=cut
