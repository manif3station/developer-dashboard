use strict;
use warnings;
use Test::More;

# t/1287-issue803-write-sequence.t
#
# Issue 803: the shipped, non-menu sections that stood inside
# t/1156, moved here verbatim so they keep running on every
# leg while t/1156's macOS-only menu projection skips whole
# on MSWin32. WriteSequence ships on Windows (Collector and
# IndicatorStore draw from it on record and capture writes,
# and _path_separator has an explicit MSWin32 limb), and this
# is its sole test file: counter crash-safety and never-empty,
# a standing counter never reset (garbled and open failure),
# allocation before outputs, terminal-write recovery, failed
# allocation and completion-error callers, publication
# failure, counter domain from the pinned and issuing roots,
# one root per write, counter maximum, and destination root
# UNC, extended-length and drive prefixes, and the direct
# r1 to r4 allocation, committed-identity and log-failure
# cells. The inherited
# runtime-layer guard moves with them; it judges
# IndicatorStore sync cleanup, not the menu. No cell is lost
# or duplicated: these sections were removed from t/1156 in
# the same commit, and Mac and Linux judge the same total
# across the two files. flock, atomic rename and lock failure
# are exactly where Windows semantics differ, so no skip
# stands here beyond the cells' own named ones.

use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);

use lib 't/lib';

use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();
use Developer::Dashboard::WriteSequence   ();
use JSON::XS                              ();

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths      = Developer::Dashboard::PathRegistry->new;
my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $collectors = Developer::Dashboard::Collector->new(
    files => $files, paths => $paths );
my $store = Developer::Dashboard::IndicatorStore->new(
    files => $files, paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $collectors,
    files      => $files,
    indicators => $store,
    paths      => $paths,
);

# The plain job the runtime-layer guard syncs, as in t/1156.
my $plain_job = {
    name    => 'plainbuilds',
    command => "echo run >> plain.runs; echo PLAIN_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'plain.status',
        macmenu => 1,
        icon    => 'P',
        label   => 'Plain'
    },
};

# --- The guard against an inherited runtime layer --------
#
# PathRegistry reads DEVELOPER_DASHBOARD_RUNTIME_LAYERS from
# the environment, so without the guard at the top of this
# file an inherited layer joins the fixture's roots, and
# IndicatorStore's sync cleanup - which deletes every
# managed record whose collector is not in the synced set,
# across all roots - would delete that layer's records when
# this fixture syncs only its own collectors. The staging
# below proves both directions: the exposed construction
# deletes a staged layer record (the control), and the
# guarded construction leaves it standing.

ok( !exists $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS},
    'guard: the inherited runtime layers variable is '
      . 'deleted in this process before the paths are built' );

{
    my $layer_root = File::Spec->catdir( $home, 'inherited-layer' );
    make_path( File::Spec->catdir( $layer_root, '.developer-dashboard' ) );

    # A registry rescans its layers on every unscoped call, so
    # each construction is used only inside the environment
    # scope it was built for: the exposed half lives inside
    # the set-variable scope, the guarded half inside the
    # deleted-variable scope, and the verdicts are carried out
    # as plain facts.
    my ( $saw_extra_root, $saw_record, $control_deleted,
        $guarded_blind, $guarded_left_standing );
    {
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} =
          $layer_root;
        my $epaths = Developer::Dashboard::PathRegistry->new;
        my $estore = Developer::Dashboard::IndicatorStore->new(
            files => Developer::Dashboard::FileRegistry->new(
                paths => $epaths
            ),
            paths => $epaths,
        );
        my %guarded_root;
        {
            local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
            delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
            my $gpaths = Developer::Dashboard::PathRegistry->new;
            %guarded_root =
              map { $_ => 1 } $gpaths->indicators_roots;
        }
        my ($layer_indicators) =
          grep { !$guarded_root{$_} } $epaths->indicators_roots;
        $saw_extra_root = $layer_indicators ? 1 : 0;
        my $outside_dir =
          File::Spec->catdir( $layer_indicators, 'outside.status' );
        my $stage_outside = sub {
            make_path($outside_dir);
            open my $fh, '>',
              File::Spec->catfile( $outside_dir, 'status.json' )
              or die "Unable to stage the layer record: $!";
            print {$fh} JSON::XS->new->canonical->encode(
                {   name                 => 'outside.status',
                    collector_name       => 'outside',
                    managed_by_collector => 1,
                    status               => 'ok',
                }
            );
            close $fh or die "Unable to close the layer record: $!";
        };
        $stage_outside->();
        $saw_record = ( grep { $_->{name} eq 'outside.status' }
              $estore->list_indicators ) ? 1 : 0;
        $estore->sync_collectors( [$plain_job] );
        $control_deleted = !( grep { $_->{name} eq 'outside.status' }
              $estore->list_indicators ) ? 1 : 0;
        $stage_outside->();
        {
            local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
            delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
            my $gpaths = Developer::Dashboard::PathRegistry->new;
            my $gstore = Developer::Dashboard::IndicatorStore->new(
                files => Developer::Dashboard::FileRegistry->new(
                    paths => $gpaths
                ),
                paths => $gpaths,
            );
            $guarded_blind = !( grep { $_->{name} eq 'outside.status' }
                  $gstore->list_indicators ) ? 1 : 0;
            $gstore->sync_collectors( [$plain_job] );
        }
        $guarded_left_standing =
          ( grep { $_->{name} eq 'outside.status' }
              $estore->list_indicators ) ? 1 : 0;
    }
    ok( $saw_extra_root,
        'layer premise: with the variable set, an extra '
          . 'indicators root - the layer\'s - joins the paths, '
          . 'and the guarded paths do not carry it' );
    ok( $saw_record,
        'layer premise: the staged layer record is listed '
          . 'through the exposed paths' );
    ok( $guarded_blind,
        'layer premise: the guarded paths do not see the '
          . 'layer record - it lives only in the layer' );
    ok( $control_deleted,
        'layer control: syncing only the fixture collectors '
          . 'through the exposed paths deletes the layer '
          . 'record - the exposure is live' );
    ok( $guarded_left_standing,
        'guarded: the layer record stands after the same '
          . 'sync through the guarded paths' );
}

# --- The counter update is crash-safe -------------------
#
# Recheck finding (3) on PR 483 (comment 4950332970),
# staged as holding. The counter is updated in place -
# truncate, then print - so every update passes through
# an empty file, and a process stopped in that window
# leaves the counter empty; the next call reads no
# digits and reissues sequence 1 over records already
# carrying higher numbers. The update must leave the
# previous value intact when it cannot complete: the
# counter is never observed empty once it has held a
# value, and no number is ever reissued. The hammering
# writer is a separate perl process launched in the
# suite's own pattern - no direct fork stands in this
# suite (t/246) - and it stops itself after two minutes
# whatever the parent does.

{
    my $counter_file =
      File::Spec->catfile( $paths->state_root, 'write-sequence' );
    my $highest =
      Developer::Dashboard::WriteSequence::next_write_number($paths);
    my $hammer = File::Spec->catfile( $home, 'crash-hammer.pl' );
    {
        open my $fh, '>:raw', $hammer or die $!;
        print {$fh} <<'HAMMER';
use strict;
use warnings;
use Developer::Dashboard::PathRegistry  ();
use Developer::Dashboard::WriteSequence ();

my $paths = Developer::Dashboard::PathRegistry->new;
my $until = time() + 120;
while ( time() < $until ) {
    Developer::Dashboard::WriteSequence::next_write_number($paths);
}
HAMMER
        close $fh or die $!;
    }
    my $repo = File::Spec->catdir( $Bin, File::Spec->updir() );
    my @inc_args;
    for my $entry (@INC) {
        next if ref $entry || $entry eq '.';
        my $abs = File::Spec->file_name_is_absolute($entry)
          ? $entry
          : File::Spec->catdir( $repo, $entry );
        push @inc_args, '-I', $abs;
    }
    my $writer_out;
    my $pid;
    {
        local $ENV{HOME} = $home;
        $pid = open $writer_out, '-|', $^X, @inc_args, $hammer;
    }
    die "Unable to launch the hammering writer" if !$pid;
    my $saw_empty = 0;
    my $deadline  = time() + 20;
    while ( time() < $deadline ) {
        my $size = -s $counter_file;
        if ( defined $size && $size == 0 ) { $saw_empty = 1; last }
        select undef, undef, undef, 0.001;
    }
    kill 9, $pid;
    close $writer_out;
    ok( !$saw_empty,
        'crash-safety: the counter is never observed '
          . 'empty while updates run - an update that '
          . 'cannot complete leaves the previous value '
          . 'intact' );
    my $next =
      Developer::Dashboard::WriteSequence::next_write_number($paths);
    ok( $next > $highest + 1,
        'crash-safety premise held: the launched writer '
          . 'issued numbers of its own while it ran - '
          . 'the counter advanced past anything the '
          . 'parent alone could have issued' );
    ok( $next > $highest,
        'crash-safety: the number issued after the '
          . 'interrupted updater exceeds every number '
          . 'issued before it - no reissue' );
}

# --- A standing counter is never reset ---------------
#
# Recheck Major on PR 483 (comment 4953178191), staged
# as holding. The counter load treats every open
# failure as an absent counter and every unreadable
# content as zero, so a counter standing at 41 that
# the process cannot read is replaced by 1, and a
# garbled counter is replaced by 1 the same way -
# numbers already carried by records and captures are
# issued again. Only a counter that does not exist
# may start at 1; a standing counter that cannot be
# read, or whose contents are not a number, fails the
# call and is preserved.

{
    my $home2 = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home2;
    delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
    my $paths2 =
      Developer::Dashboard::PathRegistry->new;
    my $counter2 =
      File::Spec->catfile( $paths2->state_root, 'write-sequence' );
    my $write_counter = sub {
        my ($text) = @_;
        open my $fh, '>:raw', $counter2 or die $!;
        print {$fh} $text;
        close $fh or die $!;
    };
    my $read_counter = sub {
        open my $fh, '<:raw', $counter2 or die $!;
        my $text = do { local $/; <$fh> };
        close $fh;
        return $text;
    };
    is( Developer::Dashboard::WriteSequence::next_write_number($paths2),
        1, 'counter premise held: an absent counter '
          . 'legitimately issues 1' );
    $write_counter->("41\n");
    is( Developer::Dashboard::WriteSequence::next_write_number($paths2),
        42, 'counter premise held: a readable counter '
          . 'at 41 issues 42' );
    $write_counter->("41\n");
    my $blocker = File::Spec->catfile( $home2, 'blocker' );
    {
        open my $fh, '>:raw', $blocker or die $!;
        print {$fh} 'x';
        close $fh or die $!;
    }
    rename $counter2, "$counter2.saved" or die $!;
    my $linked =
      symlink File::Spec->catfile( $blocker, 'sub', 'write-sequence' ),
      $counter2;
  SKIP: {
        if ( !$linked ) {
            rename "$counter2.saved", $counter2 or die $!;
            skip 'this host cannot create symlinks, '
              . 'so the open-failure staging cannot '
              . 'be built', 2;
        }
        my $open_failed =
          eval { Developer::Dashboard::WriteSequence::next_write_number($paths2); 1 }
          ? 0 : 1;
        my $preserved = -l $counter2
          && do {
            open my $fh, '<:raw', "$counter2.saved" or die $!;
            my $text = do { local $/; <$fh> };
            close $fh;
            defined $text && $text eq "41\n";
          };
        unlink $counter2;
        rename "$counter2.saved", $counter2 or die $!;
        ok( $open_failed,
            'counter: a standing counter whose open fails '
              . 'fails the call - it is not treated as an '
              . 'absent counter' );
        ok( $preserved,
            'counter: the standing counter\'s value is '
              . 'preserved across the failed call - no 1 '
              . 'is issued or stored over it' );
    }
    $write_counter->("garbled\n");
    my $garbled_failed =
      eval { Developer::Dashboard::WriteSequence::next_write_number($paths2); 1 }
      ? 0 : 1;
    ok( $garbled_failed && $read_counter->() eq "garbled\n",
        'counter: a counter whose contents are not a '
          . 'number fails the call and is preserved, '
          . 'not reset to 1' );
}

# --- The sequence is allocated before the outputs ----
#
# Recheck Major on PR 483 (comment 4953178116), staged
# as holding, with the Minor folded into the same
# comment. write_result replaces stdout, stderr and
# combined before it takes the capture's number, so a
# failed allocation leaves new output bytes standing
# beside the previous generation's marker, sidecar and
# status, and read_output pairs the new bytes with the
# old capture time; and because the status write never
# runs, the run the completion belonged to is never
# released - the collector stays marked running. The
# allocation comes first: when it fails, the previous
# result stands entire, and the failed path releases
# the run mark exactly once without recording a
# completion.

{
    my $job_c1 = {
        name    => 'c1',
        command => 'echo FIRST_RUN',
        cwd     => $home,
        indicator =>
          { name => 'c1.status', macmenu => 1, icon => 'C', label => 'C1' },
    };
    $store->sync_collectors( [$job_c1] );
    $collectors->write_job( 'c1', $job_c1 );
    $runner->run_once($job_c1);
    my $before = $collectors->read_status('c1');
    $collectors->update_status( 'c1',
        sub { my ($p) = @_; return { %{$p}, running => 1, active_runs => 1 } } );
    my $lock_path =
      File::Spec->catfile( $paths->state_root, 'write-sequence.lock' );
    unlink $lock_path;
    make_path($lock_path);
    my $died = eval {
        $collectors->write_result( 'c1',
            exit_code => 0, stdout => "SECOND_RUN\n", stderr => '',
            status_callback => sub { return { running => 0, active_runs => 0 } } );
        1;
    } ? 0 : 1;
    my $out_after = $collectors->read_output('c1');
    my $st_after  = $collectors->read_status('c1');
    ok( $died,
        'allocation premise held: with the counter\'s '
          . 'lock unopenable, the completion call fails '
          . 'at the allocation' );
    is( $out_after->{combined}, "FIRST_RUN\n",
        'allocation: the previous output stands '
          . 'entire - the failed allocation replaced '
          . 'no output file' );
    ok( $st_after->{running} == 0 && $st_after->{active_runs} == 0,
        'allocation: the failed path releases the '
          . 'run mark exactly once - the collector does '
          . 'not stay marked running' );
    ok( $st_after->{last_run} eq $before->{last_run}
          && $st_after->{capture_seq} == $before->{capture_seq},
        'allocation: the failed path records no '
          . 'completion - the standing generation is '
          . 'still the previous run\'s' );
    remove_tree($lock_path);
}

# --- The terminal indicator write recovers -----------
#
# Recheck Minor on PR 483 (comment 4953178133), staged
# as holding. The runner's last act is the terminal
# indicator write, which takes a write number inside
# set_indicator; if the counter is unavailable at that
# moment - after the capture has committed and the
# collector status has recorded the completion -
# run_once raises and the indicator stands at running
# over a completed run. The terminal write recovers:
# the completed result is returned, and the indicator
# reaches its terminal state.

{
    my $job_c2 = {
        name    => 'c2',
        command => 'echo C2_RUN',
        cwd     => $home,
        indicator =>
          { name => 'c2.status', macmenu => 1, icon => 'C', label => 'C2' },
    };
    $store->sync_collectors( [$job_c2] );
    $collectors->write_job( 'c2', $job_c2 );
    $runner->run_once($job_c2);
    my ($rec_before) =
      grep { $_->{name} eq 'c2.status' } $store->list_indicators;
    is( $rec_before->{status}, 'ok',
        'terminal premise held: a clean run leaves '
          . 'the indicator at its terminal state' );
    my $lock_path =
      File::Spec->catfile( $paths->state_root, 'write-sequence.lock' );
    my $orig_wr = \&Developer::Dashboard::Collector::write_result;
    my $raised;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Collector::write_result = sub {
            my $result = $orig_wr->(@_);
            unlink $lock_path;
            make_path($lock_path);
            return $result;
        };
        $raised = eval { $runner->run_once($job_c2); 1 } ? 0 : 1;
    }
    my $st_c2 = $collectors->read_status('c2');
    my ($rec_after) =
      grep { $_->{name} eq 'c2.status' } $store->list_indicators;
    ok( $st_c2->{last_exit_code} == 0 && $st_c2->{running} == 0,
        'terminal premise held: the second run\'s '
          . 'capture committed and its status recorded '
          . 'the completion' );
    ok( !$raised,
        'terminal: the completed run is returned, '
          . 'not raised away, when the counter fails '
          . 'at the terminal write' );
    is( $rec_after->{status}, 'ok',
        'terminal: the indicator reaches its '
          . 'terminal state - it does not stand at '
          . 'running over a completed run' );
    remove_tree($lock_path);
}

# --- A failed allocation still writes the indicator --
#
# Recheck Minor on PR 483 (comment 4955693471), staged
# as holding. write_result's release runs the status
# callback and rethrows when the capture's allocation
# fails, but mark_run_finished sits outside run_once's
# eval, so the terminal indicator write never runs:
# the collector status shows the run released while
# the indicator stands at running over a job that
# finished executing. The failed path writes the
# final indicator state as well, and the release is
# counted exactly once - the catch-up writes the
# indicator only, never a second decrement. The
# count is staged where two releases show: the
# decrement is clamped at zero, so a double release
# from one standing run reads identically to one;
# the failed run is staged with a second run
# already standing, and one release leaves the
# count at one where two would leave it at zero.

{
    my $job_m1 = {
        name    => 'm1',
        command => 'echo M1_RUN',
        cwd     => $home,
        indicator =>
          { name => 'm1.status', macmenu => 1, icon => 'M', label => 'M1' },
    };
    $store->sync_collectors( [$job_m1] );
    $collectors->write_job( 'm1', $job_m1 );
    my $m1_ok = eval { $runner->run_once($job_m1); 1 };
    my ($m1_ind) =
      grep { $_->{name} eq 'm1.status' } $store->list_indicators;
    ok( $m1_ok && $m1_ind->{status} eq 'ok',
        'exception path, control: an unblocked run '
          . 'completes and its indicator stands at ok' );
    $collectors->mark_run_started('m1');
    my $lock =
      File::Spec->catfile( $paths->state_root, 'write-sequence.lock' );
    unlink $lock;
    File::Path::make_path($lock);
    my $m1_error = do {
        my $completed = eval { $runner->run_once($job_m1); 1 };
        $completed ? '' : "$@";
    };
    my $m1_raised = $m1_error ne '' ? 1 : 0;
    my $m1_status = $collectors->read_status('m1');
    my ($m1_ind2) =
      grep { $_->{name} eq 'm1.status' } $store->list_indicators;
    File::Path::remove_tree($lock);
    ok( $m1_raised,
        'exception path, premise held: with the '
          . 'counter blocked, the run\'s completion '
          . 'raises out of run_once, with a second '
          . 'run standing beside it' );
    like( $m1_error, qr/write-sequence\.lock/,
        'exception path, premise held: the error that '
          . 'reaches the caller is the failed open of '
          . 'the counter lock itself, not any raise '
          . 'from the run or its bookkeeping (recheck '
          . 'comment 4956778457)' );
    is( $m1_ind2->{status}, 'error',
        'exception path: the final indicator state '
          . 'is written on the failed path - the '
          . 'indicator does not stand at running over '
          . 'a finished run' );
    ok( $m1_status->{running} == 1 && $m1_status->{active_runs} == 1,
        'exception path: the run mark is released '
          . 'exactly once - of the two runs standing, '
          . 'one remains counted; a second decrement '
          . 'on the catch-up path would read zero' );
}

# --- The completion error survives a failing catch-up --
#
# Recheck Minor on PR 483 (comment 4956778436), staged
# as holding. The failed-completion path writes the
# final indicator state before rethrowing, but that
# write is itself unguarded: when the indicator write
# also fails, its error reaches the caller in place of
# the completion error, and the worker logs the wrong
# failure. The completion exception is the primary
# error and must be the one preserved.

{
    my $job_m4 = {
        name    => 'm4',
        command => 'echo M4_RUN',
        cwd     => $home,
        indicator =>
          { name => 'm4.status', macmenu => 1, icon => 'M', label => 'M4' },
    };
    $store->sync_collectors( [$job_m4] );
    $collectors->write_job( 'm4', $job_m4 );
    my $lock =
      File::Spec->catfile( $paths->state_root, 'write-sequence.lock' );
    unlink $lock;
    File::Path::make_path($lock);
    my $m4_control_error = do {
        my $completed = eval { $runner->run_once($job_m4); 1 };
        $completed ? '' : "$@";
    };
    like( $m4_control_error, qr/write-sequence\.lock/,
        'masking, control: with the catch-up healthy, '
          . 'the completion error - the failed open of '
          . 'the counter lock - reaches the caller' );
    my $m4_failed = 0;
    my $m4_threw  = 0;
    my $orig_mrf  = \&Developer::Dashboard::Collector::mark_run_finished;
    my $orig_si   = \&Developer::Dashboard::IndicatorStore::set_indicator;
    my $m4_error;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Collector::mark_run_finished = sub {
            my ( $self, @args ) = @_;
            my $result = eval { $orig_mrf->( $self, @args ) };
            $m4_failed = 1 if !$result;
            die $@ if !$result;
            return $result;
        };
        local *Developer::Dashboard::IndicatorStore::set_indicator = sub {
            my ( $self, @args ) = @_;
            if ($m4_failed) {
                $m4_threw = 1;
                die "staged indicator lock failure\n";
            }
            return $orig_si->( $self, @args );
        };
        $m4_error = do {
            my $completed = eval { $runner->run_once($job_m4); 1 };
            $completed ? '' : "$@";
        };
    }
    File::Path::remove_tree($lock);
    ok( $m4_threw,
        'masking, premise held: the catch-up indicator '
          . 'write was made to throw on the failed path' );
    like( $m4_error, qr/write-sequence\.lock/,
        'masking: the completion error reaches the '
          . 'caller even when the catch-up indicator '
          . 'write also fails - the indicator error '
          . 'does not mask it' );
}

# --- Publication failure releases the run mark once ----
#
# Outside-diff Minor on PR 483 review 6388439207,
# staged as holding. A last_run.seq rename failure
# raises after output and marker publication but
# before the status callback, leaving a stale active
# run through a repaired clean run. A pre-commit
# publication failure releases exactly once and keeps
# the original error; a log failure after the status
# commits must not release again.

{
    my $job_n4_first = {
        name    => 'n4',
        command => 'echo N4_FIRST',
        cwd     => $home,
        indicator =>
          { name => 'n4.status', macmenu => 1, icon => 'N', label => 'N4' },
    };
    my $job_n4_second = { %{$job_n4_first}, command => 'echo N4_SECOND' };
    my $job_n4_third  = { %{$job_n4_first}, command => 'echo N4_THIRD' };
    $store->sync_collectors( [$job_n4_first] );
    $collectors->write_job( 'n4', $job_n4_first );
    $runner->run_once($job_n4_first);
    $collectors->mark_run_started('n4');
    my $n4_sidecar = File::Spec->catfile(
        ( $paths->collectors_roots )[0], 'n4', 'last_run.seq' );
    unlink $n4_sidecar;
    make_path($n4_sidecar);
    $collectors->write_job( 'n4', $job_n4_second );
    my $n4_error = do {
        my $completed = eval { $runner->run_once($job_n4_second); 1 };
        $completed ? '' : "$@";
    };
    my $n4_status = $collectors->read_status('n4');
    like( $n4_error, qr/last_run\.seq/,
        'publication failure, premise held: the '
          . 'original sidecar publication error reaches '
          . 'the caller' );
    ok( $n4_status->{active_runs} == 1 && $n4_status->{running} == 1,
        'publication failure: of two standing runs, '
          . 'exactly the failed run is released and '
          . 'the other remains counted' );
    remove_tree($n4_sidecar);
    $collectors->write_job( 'n4', $job_n4_third );
    $runner->run_once($job_n4_third);
    my $n4_status2 = $collectors->read_status('n4');
    ok( $n4_status2->{active_runs} == 1 && $n4_status2->{running} == 1,
        'publication failure: a repaired clean run '
          . 'leaves only the genuinely standing run, '
          . 'with no stale mark beside it' );

    my $job_n5_first = {
        name    => 'n5',
        command => 'echo N5_FIRST',
        cwd     => $home,
        indicator =>
          { name => 'n5.status', macmenu => 1, icon => 'N', label => 'N5' },
    };
    my $job_n5_second = { %{$job_n5_first}, command => 'echo N5_SECOND' };
    $store->sync_collectors( [$job_n5_first] );
    $collectors->write_job( 'n5', $job_n5_first );
    $runner->run_once($job_n5_first);
    $collectors->mark_run_started('n5');
    $collectors->write_job( 'n5', $job_n5_second );
    my $n5_error;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Collector::append_log_entry = sub {
            die "staged log failure\n";
        };
        $n5_error = do {
            my $completed = eval { $runner->run_once($job_n5_second); 1 };
            $completed ? '' : "$@";
        };
    }
    my $n5_status = $collectors->read_status('n5');
    like( $n5_error, qr/staged log failure/,
        'publication failure, premise held: the log '
          . 'write fails after the completion status '
          . 'has committed' );
    ok( $n5_status->{active_runs} == 1 && $n5_status->{running} == 1,
        'publication failure, control: the committed '
          . 'release is not decremented a second time '
          . 'when the log write fails' );
}

# --- Counter domain of the issuing counter (r9) --------
#
# The second half of t/1156's cross-process section: a nearer
# layer appearing after the counter issues must not relabel
# the capture's domain.

{
    my $sub = File::Spec->catdir( $home, 'r9-sub' );
    make_path($sub);
    chdir $sub or die "Unable to chdir $sub: $!";
    my $r9_old_domain = $paths->state_root_key;
    my $orig_atomic = \&Developer::Dashboard::PathRegistry::atomic_write_secure;
    my $r9_layer = File::Spec->catdir( $sub, '.developer-dashboard' );
    my $r9_armed = 1;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::PathRegistry::atomic_write_secure = sub {
            my $result = $orig_atomic->(@_);
            if ( $r9_armed && $_[2] =~ /write-sequence\z/ ) {
                $r9_armed = 0;
                make_path($r9_layer);
            }
            return $result;
        };
        $collectors->write_result( 'r9',
            exit_code => 0, stdout => "R9\n", stderr => '' );
    }
    my $r9_status = $collectors->read_status('r9');
    my $r9_new_domain = $paths->state_root_key;
    remove_tree($r9_layer);
    chdir $home or die "Unable to chdir $home: $!";
    ok( !$r9_armed && $r9_new_domain ne $r9_old_domain,
        'counter domain, premise held: a nearer layer '
          . 'appeared after the counter issued its number' );
    is( $r9_status->{capture_domain}, $r9_old_domain,
        'counter domain: the capture carries the domain '
          . 'of the counter that issued its sequence' );
}

# --- Counter domain from the pinned root --------------
#
# Hostile read of 9c512b27. Reading the domain before
# the number issues still resolves the runtime twice:
# a layer appearing between state_root and
# state_root_key relabels the old counter. The domain
# must come from the root already pinned.

{
    my $sub = File::Spec->catdir( $home, 'r10-sub' );
    make_path($sub);
    chdir $sub or die "Unable to chdir $sub: $!";
    my $old_domain = $paths->state_root_key;
    my $layer = File::Spec->catdir( $sub, '.developer-dashboard' );
    my $orig_root = \&Developer::Dashboard::PathRegistry::state_root;
    my $armed = 1;
    my ( $seq, $domain );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::PathRegistry::state_root = sub {
            my $root = $orig_root->(@_);
            if ($armed) {
                $armed = 0;
                make_path($layer);
            }
            return $root;
        };
        ( $seq, $domain ) =
          Developer::Dashboard::WriteSequence::next_write_number($paths);
    }
    my $new_domain = $paths->state_root_key;
    remove_tree($layer);
    chdir $home or die "Unable to chdir $home: $!";
    ok( !$armed && defined $seq && $new_domain ne $old_domain,
        'pinned domain, premise held: the layer appeared '
          . 'between root resolution and allocation' );
    is( $domain, $old_domain,
        'pinned domain: the pair carries the pinned '
          . 'counter root domain, not a second resolution' );
}

# --- One root per write, counter maximum --------------

{
    my $sub = File::Spec->catdir( $home, 'r11-sub' );
    make_path($sub);
    chdir $sub or die "Unable to chdir $sub: $!";
    my $old_domain = $paths->state_root_key;
    my $old_dir    = $collectors->collector_paths('r11')->{dir};
    my $layer = File::Spec->catdir( $sub, '.developer-dashboard' );
    my $orig_paths = \&Developer::Dashboard::Collector::collector_paths;
    my $armed = 1;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Collector::collector_paths = sub {
            my $result = $orig_paths->(@_);
            if ($armed) { $armed = 0; make_path($layer); }
            return $result;
        };
        $collectors->write_result( 'r11',
            exit_code => 0, stdout => "R11\n", stderr => '' );
    }
    remove_tree($layer);
    chdir $home or die "Unable to chdir $home: $!";
    my $r11_status = $collectors->read_status('r11');
    ok( !$armed,
        'one root, premise held: layer appeared after '
          . 'destination resolution' );
    ok( -f File::Spec->catfile( $old_dir, 'status.json' ),
        'one root: completion status published beside '
          . 'the marker and sidecar' );
    is( $r11_status->{capture_domain}, $old_domain,
        'one root: capture sequence issued by the '
          . 'destination root counter' );

    my $sub2 = File::Spec->catdir( $home, 'r12-sub' );
    make_path($sub2);
    chdir $sub2 or die "Unable to chdir $sub2: $!";
    my $r12_old = $paths->state_root_key;
    my $layer2 = File::Spec->catdir( $sub2, '.developer-dashboard' );
    my $orig_lock =
      \&Developer::Dashboard::IndicatorStore::_lock_indicator_file;
    my $armed2 = 1;
    my $r12_rec;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::IndicatorStore::_lock_indicator_file =
          sub {
            my $result = $orig_lock->(@_);
            if ($armed2) { $armed2 = 0; make_path($layer2); }
            return $result;
          };
        $r12_rec = $store->set_indicator( 'r12.status',
            status => 'ok', label => 'R12' );
    }
    remove_tree($layer2);
    chdir $home or die "Unable to chdir $home: $!";
    is( $r12_rec->{write_domain}, $r12_old,
        'one root: indicator sequence issued by the '
          . 'locked destination root counter' );

    my $counter =
      File::Spec->catfile( $paths->state_root, 'write-sequence' );
    open my $in, '<:raw', $counter or die "read counter: $!";
    my $saved = do { local $/; <$in> };
    close $in;
    open my $out, '>:raw', $counter or die "write counter: $!";
    print {$out} "18446744073709551615\n";
    close $out;
    my $raised = eval {
        Developer::Dashboard::WriteSequence::next_write_number($paths);
        1;
    } ? 0 : 1;
    open my $again, '<:raw', $counter or die "read counter: $!";
    my $standing = do { local $/; <$again> };
    close $again;
    open my $restore, '>:raw', $counter or die "write counter: $!";
    print {$restore} $saved;
    close $restore;
    ok( $raised && $standing eq "18446744073709551615\n",
        'counter maximum: allocation fails before '
          . 'persisting a value its next call cannot read' );
}

# --- Destination root prefixes ------------------------

{
    my @cases = (
        [ '\\\\server\\share\\state\\abc\\collectors\\job',
          '\\\\server\\share\\state\\abc', 'UNC share' ],
        [ '\\\\?\\C:\\state\\abc\\indicators\\x.status',
          '\\\\?\\C:\\state\\abc', 'extended length' ],
        [ 'C:\\state\\abc\\collectors\\job', 'C:\\state\\abc', 'drive' ],
        [ '/state/abc/collectors/job', '/state/abc', 'POSIX' ],
        [ '/state/abc/collectors/job/', '/state/abc', 'trailing slash' ],
        [ 'state/abc/indicators/x.status', 'state/abc', 'relative' ],
    );
    for my $case (@cases) {
        is( Developer::Dashboard::WriteSequence::destination_state_root(
                $case->[0] ),
            $case->[1],
            "destination root: $case->[2] prefix stands exactly" );
    }
}

SKIP: {
    skip 'literal backslash names are a POSIX shape', 1
      if $^O eq 'MSWin32';
    is( Developer::Dashboard::WriteSequence::destination_state_root(
            '/state/abc/collectors/job\part' ),
        '/state/abc',
        'destination root: a literal backslash in a '
          . 'POSIX name is not a separator' );
}

# --- CodeRabbit 10:45 direct cells r1 to r4 -----------
#
# Issue 803: the direct shipped Collector and runner cells
# of t/1156's CodeRabbit 10:45 section, moved here verbatim
# so they run on Windows - lock-directory and release
# failure are exactly Windows-differing semantics, and none
# of these is menu-judged. Allocation-error preservation
# (r1), committed identity delivery (r2, r3; this is
# committed_identity's sole test cover) and r4's first two
# cells, the post-commit log error reaching the caller and
# the committed zero-exit run keeping its ok terminal
# state. r4's menu detail cell stays in t/1156 with its own
# duplicated staging, named there; no cell is duplicated.

{
    my $seq_lock =
      File::Spec->catfile( $paths->state_root, 'write-sequence.lock' );

    $collectors->mark_run_started('r1');
    my $r1_status_lock = File::Spec->catfile(
        $collectors->collector_paths('r1')->{dir}, '.status.lock' );
    unlink $seq_lock;        make_path($seq_lock);
    unlink $r1_status_lock;  make_path($r1_status_lock);
    eval {
        $collectors->mark_run_finished( 'r1',
            exit_code => 0, stdout => "R1\n", stderr => '' );
    };
    my $r1_error = $@;
    remove_tree($seq_lock);
    remove_tree($r1_status_lock);
    like( $r1_error, qr/write-sequence/,
        'allocation error: a failed run release does not '
          . 'mask the write-sequence allocation error' );

    my $r2_identity;
    $collectors->write_result( 'r2',
        committed_identity => \$r2_identity,
        exit_code => 0, stdout => "R2_FIRST\n", stderr => '' );
    my $r2_first_seq = $r2_identity->{capture_seq};
    $collectors->write_result( 'r2',
        committed_identity => \$r2_identity,
        exit_code => 0, stdout => "R2_SECOND\n", stderr => '' );
    ok( $r2_identity->{capture_seq} > $r2_first_seq
          && $r2_identity->{capture_seq}
          == $collectors->read_status('r2')->{capture_seq},
        'identity delivery: a reused output scalar is '
          . 'refreshed to the second committed capture' );

    $collectors->mark_run_started('r3');
    $collectors->mark_run_started('r3');
    my $r3_raised = eval {
        $collectors->mark_run_finished( 'r3',
            committed_identity => \1,
            exit_code => 0, stdout => "R3\n", stderr => '' );
        1;
    } ? 0 : 1;
    ok( $r3_raised,
        'identity delivery, premise held: read-only '
          . 'identity delivery raised after the commit' );
    is( $collectors->read_status('r3')->{active_runs}, 1,
        'identity delivery: a post-commit delivery '
          . 'failure does not release the other run' );

    my $job_r4 = {
        name    => 'r4',
        command => 'echo R4_FIRST',
        cwd     => $home,
        indicator =>
          { name => 'r4.status', macmenu => 1, icon => 'R', label => 'R4' },
    };
    $store->sync_collectors( [$job_r4] );
    $collectors->write_job( 'r4', $job_r4 );
    $runner->run_once($job_r4);
    my $job_r4_second = { %{$job_r4}, command => 'echo R4_SECOND' };
    $collectors->write_job( 'r4', $job_r4_second );
    my $r4_error;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Collector::append_log_entry = sub {
            unlink $seq_lock;
            make_path($seq_lock);
            die "R4_LOG_FAILED\n";
        };
        eval { $runner->run_once($job_r4_second) };
        $r4_error = $@;
    }
    remove_tree($seq_lock);
    like( $r4_error, qr/R4_LOG_FAILED/,
        'log failure, premise held: the post-commit log '
          . 'error still reaches the caller' );
    my ($r4_rec) =
      grep { $_->{name} eq 'r4.status' } $store->list_indicators;
    is( $r4_rec->{status}, 'ok',
        'log failure: a committed zero-exit run keeps '
          . 'its ok terminal state' );
}

# Fixed plan: 57 on every leg. Sole conditionals are the
# symlink SKIP 2 and the MSWin32 POSIX-backslash skip 1,
# both counted; destination cases are a fixed 6. A dropped
# WriteSequence or r1-r4 cell must red the plan, not vanish.
done_testing(57);

__END__

=head1 NAME

t/1287-issue803-write-sequence.t - WriteSequence and its
collector and indicator callers, on every leg

=head1 PURPOSE

Pins the shipped write-sequence behaviour moved out of
t/1156 by issue 803: counter crash-safety, a standing
counter never reset, allocation order and failure paths,
counter domain and maximum, destination root prefixes, and
the inherited runtime-layer guard.

=head1 WHY IT EXISTS

t/1156's macOS-only menu projection skips whole on MSWin32
because uncached icacls reads cost about 19 minutes a
Windows run, but WriteSequence ships on Windows and t/1156
was its sole test file. These sections stand here verbatim
so no shipped Windows behaviour loses cover.

=head1 WHEN TO USE

Run when WriteSequence, the collector completion path, the
terminal indicator write or IndicatorStore sync cleanup
changes, and as part of the issue 803 proof beside t/1146
and t/1156.

=head1 HOW TO USE

Run with prove from the repository root:

  prove -Iblib/lib -Iblib/arch -Ilib \
    t/1287-issue803-write-sequence.t

after building with make. The file stages its own home,
collectors and counters.

=head1 WHAT USES IT

The issue 803 branch proof, and every whole-suite run on
Windows, Mac and Linux.

=head1 EXAMPLES

A counter standing garbled fails the call and is preserved,
not reset to 1; a UNC destination keeps its share prefix
exactly in the state root.

=cut
