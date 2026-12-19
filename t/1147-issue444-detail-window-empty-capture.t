# Issue 444 pins: the Mac detail window opens empty, or not at
# all, for empty captures.
#
# The detail window never reads anything live: it shows the
# detail payload _entry_payloads composes from the last capture.
# A capture that exists but holds no output composes a detail of
# length 0, and the helper's open returns silently on it - no
# window opens. A whitespace-only capture composes a blank
# detail: the window opens empty under a meaningful hint. The
# ticket's ruled fix sits in _entry_payloads, after composition:
# a detail that is empty or whitespace-only is handed over as
# the statement "The last run captured no output.", asserted
# byte-exactly in these pins, while a real capture's detail
# stands verbatim and the hint's composition does not change.
#
# Eight cells, Priya's pin plan as settled on the ticket:
#   1. empty capture            -> the statement (red at master)
#   2. whitespace-only capture  -> the statement (red at master)
#   3. real capture             -> verbatim detail (control)
#   4. no capture               -> unchanged statement (control)
#   5. stderr-only capture      -> verbatim stderr (control: the
#      substitution judges the composed detail, stdout with
#      stderr appended, never stdout alone)
#   6. the overwrite shape: a click-run that prints nothing
#      recomposes over a previously readable held detail - the
#      recomposed detail is the statement, not the empty string
#      (red at master)
#   7. the layered road: an empty stdout in the earlier lookup
#      root shadows a real capture in a later root - read_output
#      hands the build the empty file under a real last_run, and
#      the composed detail is the statement, not length 0
#      (red at master)
#   8. the name split: a separately-named indicator's entry
#      composes its hint and detail from the real capture filed
#      under the collector's filing name, not the no-capture
#      statement (red at master)
#
# Every cell asserts its premise first - the capture state the
# pin judges stands as staged - so no pin can pass on nothing.

use strict;
use warnings;

use Test::More;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();
use Developer::Dashboard::SystemMenu      ();

my $STATEMENT   = 'The last run captured no output.';
my $NO_CAPTURE  = 'No captured result yet.';
my $LAST_RUN    = '2026-12-15T10:00:00Z';

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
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

sub _write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>:raw', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return;
}

sub _slurp {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh or die "Unable to close $path: $!";
    return defined $text ? $text : '';
}

# Fixture collectors, one per cell shape. toggle.status backs
# cell 6: it prints a readable line until its flag file stands,
# then prints nothing, so one collector carries both the held
# readable detail and the no-output click-run.
#
# Every fixture command runs through the small Perl helper
# below rather than a shell spelling. The first spellings were
# POSIX ('true', 'printf ... >&2', a shell conditional): on
# the Windows leg a collector command is executed as a
# PowerShell script, where a merely missing command still
# exits 0 but the '>&2' spelling fails at parse time, so the
# err.status run exited 1 and the run stopped at that premise
# (proof 866, staged 16 Dec 2026) - and behind the passing
# exit codes the missing commands left the shell's error
# records on stderr instead of the staged captures. The
# helper makes each fixture's bytes identical on every
# platform (the $^X fixture shape t/1102's corrected fixtures
# use): binmode streams, the staged text on the staged
# stream, exit 0.
my $readable_file = File::Spec->catfile( $home, 'readable.txt' );
_write_file( $readable_file, "READABLE_HELD_DETAIL\n" );
my $toggle_flag = File::Spec->catfile( $home, 'toggle.quiet' );

my $fixture_script = File::Spec->catfile( $home, 'fixture-run.pl' );
_write_file( $fixture_script, <<'PERL' );
use strict;
use warnings;
binmode STDOUT;
binmode STDERR;
my ( $mode, @args ) = @ARGV;
if ( $mode eq 'empty' ) { exit 0; }
if ( $mode eq 'blank' ) { print "  \n\n \t \n"; exit 0; }
if ( $mode eq 'real' )  { print "REAL_LINE_ONE\nREAL_LINE_TWO\n"; exit 0; }
if ( $mode eq 'err' )   { print STDERR "ERR_ONLY_LINE\n"; exit 0; }
if ( $mode eq 'split' ) { print "SPLIT_CAPTURE_MARKER\n"; exit 0; }
if ( $mode eq 'joined' ) { print "REAL_JOINED_CAPTURE\n"; exit 0; }
if ( $mode eq 'toggle' ) {
    my ( $flag, $readable ) = @args;
    exit 0 if -f $flag;
    open my $fh, '<:raw', $readable
      or die "Unable to read $readable: $!";
    local $/;
    my $content = <$fh>;
    close $fh or die "Unable to close $readable: $!";
    print $content if defined $content;
    exit 0;
}
die "unknown fixture mode $mode\n";
PERL


# Issue 551 proof 1148: the command grammar follows the run
# path's actual route (issue 494), not the platform alone.
# Where a POSIX shell stands on Windows it takes every run,
# so a PowerShell call operator is a shell syntax error
# (exit 2) and an unquoted backslash path is mangled by the
# shell; where none stands, PowerShell needs the operator.
# Fixtures therefore run this test's own Perl on a helper
# relative to the job's cwd, spelled for the route in force.
sub _perl_command {
    my (@args) = @_;
    require Developer::Dashboard::CommandRunner;
    my $call = join ' ', map { qq{"$_"} } ( $^X, @args );
    my $posix = $^O ne 'MSWin32'
      || defined Developer::Dashboard::CommandRunner::_windows_posix_shell();
    return $posix ? $call : "& $call";
}

sub _fixture_command {
    my (@call_args) = @_;
    # Relative to the job's cwd: an absolute backslash path
    # is mangled by a POSIX shell on Windows.
    @call_args = map { my $a=$_; $a =~ s{.*[\\/]}{}; $a } @call_args;
    return _perl_command( 'fixture-run.pl', @call_args );
}

my $empty_job = {
    name      => 'empty.status',
    command   => _fixture_command('empty'),
    cwd       => $home,
    indicator => { macmenu => 1, icon => 'E', label => 'Empty' },
};
my $blank_job = {
    name      => 'blank.status',
    command   => _fixture_command('blank'),
    cwd       => $home,
    indicator => { macmenu => 1, icon => 'B', label => 'Blank' },
};
my $real_job = {
    name      => 'real.status',
    command   => _fixture_command('real'),
    cwd       => $home,
    indicator => { macmenu => 1, icon => 'R', label => 'Real' },
};
my $fresh_job = {
    name      => 'fresh.status',
    command   => 'echo never seen',
    cwd       => $home,
    indicator => { macmenu => 1, icon => 'N', label => 'Fresh' },
};
my $err_job = {
    name      => 'err.status',
    command   => _fixture_command('err'),
    cwd       => $home,
    indicator => { macmenu => 1, icon => 'X', label => 'Err only' },
};
my $toggle_job = {
    name    => 'toggle.status',
    command => _fixture_command( 'toggle', $toggle_flag, $readable_file ),
    cwd       => $home,
    indicator => { macmenu => 1, icon => 'T', label => 'Toggle' },
};
my $split_job = {
    name    => 'builds',
    command => _fixture_command('split'),
    cwd     => $home,
    indicator => {
        macmenu => 1,
        name    => 'build.status',
        icon    => 'S',
        label   => 'Builds',
    },
};

my $config = {
    collectors => [
        $empty_job, $blank_job, $real_job, $fresh_job,
        $err_job,   $toggle_job, $split_job,
    ]
};
$store->sync_collectors( $config->{collectors} );

for my $job ( $empty_job, $blank_job, $real_job, $err_job, $toggle_job,
    $split_job )
{
    my $run = $runner->run_once($job);
    is( $run->{exit_code}, 0,
        "premise: the $job->{name} collector run succeeds" );
}

sub _wire_entry {
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    );
    my $summary = $items->[0];
    die "premise failure: no macOS summary item was projected\n"
      if !defined $summary;
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    return \%entry;
}

my $entry = _wire_entry();

# --- Cell 1: an empty capture ---------------------------------
{
    my $output = $collectors->read_output('empty.status');
    ok( defined $output->{last_run} && $output->{last_run} ne '',
        'cell 1 premise: the empty collector has a last run standing' );
    is( $output->{stdout}, '', 'cell 1 premise: its stdout is empty' );
    is( $output->{stderr}, '', 'cell 1 premise: its stderr is empty' );
    ok( $entry->{'empty.status'},
        'cell 1 premise: the empty entry stands in the wire form' );
    is( $entry->{'empty.status'}{detail}, $STATEMENT,
        'cell 1: an empty capture composes the statement as its detail, '
          . 'byte-exactly' );
    like( $entry->{'empty.status'}{hint}, qr/\Aok - captured \S+\z/,
        'cell 1: the hint still names the status and capture time, '
          . 'with no content line' );
}

# --- Cell 2: a whitespace-only capture ------------------------
{
    my $output = $collectors->read_output('blank.status');
    ok( defined $output->{last_run} && $output->{last_run} ne '',
        'cell 2 premise: the blank collector has a last run standing' );
    ok( $output->{stdout} ne '' && $output->{stdout} !~ /\S/,
        'cell 2 premise: its stdout is non-empty whitespace only' );
    is( $entry->{'blank.status'}{detail}, $STATEMENT,
        'cell 2: a whitespace-only capture composes the statement '
          . 'as its detail, byte-exactly' );
}

# --- Cell 3 (control): a real capture -------------------------
{
    my $output = $collectors->read_output('real.status');
    is( $output->{stdout}, "REAL_LINE_ONE\nREAL_LINE_TWO\n",
        'cell 3 premise: the real capture stands as printed' );
    is( $entry->{'real.status'}{detail}, "REAL_LINE_ONE\nREAL_LINE_TWO\n",
        'cell 3 control: a real capture detail is byte-identical '
          . 'to today, verbatim' );
}

# --- Cell 4 (control): no capture -----------------------------
{
    my $output = $collectors->read_output('fresh.status');
    ok( !defined $output->{last_run} || $output->{last_run} eq '',
        'cell 4 premise: the fresh collector has no last run' );
    is( $entry->{'fresh.status'}{detail}, $NO_CAPTURE,
        'cell 4 control: a no-capture entry detail is unchanged' );
    is( $entry->{'fresh.status'}{hint}, $NO_CAPTURE,
        'cell 4 control: a no-capture entry hint is unchanged' );
}

# --- Cell 5 (control): a stderr-only capture ------------------
{
    my $output = $collectors->read_output('err.status');
    is( $output->{stdout}, '',
        'cell 5 premise: the err-only capture has empty stdout' );
    is( $output->{stderr}, "ERR_ONLY_LINE\n",
        'cell 5 premise: its stderr carries the captured line' );
    is( $entry->{'err.status'}{detail}, "ERR_ONLY_LINE\n",
        'cell 5 control: a stderr-only detail is the stderr text '
          . 'verbatim, so the substitution judges the composed '
          . 'detail and not stdout alone' );
}

# --- Cell 6: the overwrite shape ------------------------------
{
    package Sana444FakeItem;
    sub new { my ( $class, %held ) = @_; return bless \%held, $class }
    sub icon {
        my ( $self, @value ) = @_;
        $self->{icon} = $value[0] if @value;
        return $self->{icon};
    }
    sub payloads {
        my ( $self, @value ) = @_;
        @{$self}{qw(hint detail)} = @value if @value;
        return ( $self->{hint}, $self->{detail} );
    }
    package main;

    is( $entry->{'toggle.status'}{detail}, "READABLE_HELD_DETAIL\n",
        'cell 6 premise: the toggle entry holds a readable detail '
          . 'before the click-run' );
    _write_file( $toggle_flag, "quiet\n" );
    my $item = Sana444FakeItem->new;
    $entry->{'toggle.status'}{click}->($item);
    my $after = $collectors->read_output('toggle.status');
    is( $after->{stdout}, '',
        'cell 6 premise: the click-run printed nothing, and its '
          . 'capture now stands empty' );
    ok( defined $after->{last_run} && $after->{last_run} ne '',
        'cell 6 premise: the click-run still stands as the last run' );
    is( $item->{detail}, $STATEMENT,
        'cell 6: the recomposed detail after a no-output click-run '
          . 'is the statement, not the empty string that overwrote '
          . 'the readable detail' );
}

# --- Cell 7: the layered road ---------------------------------
{
    my $layer_home = tempdir( CLEANUP => 1 );
    my $layer_a    = File::Spec->catdir( $layer_home, 'layer-a' );
    my $layer_b    = File::Spec->catdir( $layer_home, 'layer-b' );
    make_path( File::Spec->catdir( $layer_a, '.developer-dashboard' ) );
    make_path( File::Spec->catdir( $layer_b, '.developer-dashboard' ) );

    local $ENV{HOME} = $layer_home;
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = join "\n",
      File::Spec->catdir( $layer_a, '.developer-dashboard' ),
      File::Spec->catdir( $layer_b, '.developer-dashboard' );
    local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = undef;
    delete $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};

    my $lpaths = Developer::Dashboard::PathRegistry->new( home => $layer_home );
    my $lfiles = Developer::Dashboard::FileRegistry->new( paths => $lpaths );
    my $lcollectors = Developer::Dashboard::Collector->new(
        files => $lfiles, paths => $lpaths );
    my @roots = $lpaths->collectors_roots;
    ok( @roots >= 2,
        'cell 7 premise: the layered fixture has at least two '
          . 'collector lookup roots' );

    # The earlier lookup root holds only an empty stdout for this
    # collector; the later root holds the real capture in full.
    my $early_dir = File::Spec->catdir( $roots[0], 'layered.status' );
    my $later_dir = File::Spec->catdir( $roots[1], 'layered.status' );
    make_path($early_dir);
    make_path($later_dir);
    _write_file( File::Spec->catfile( $early_dir, 'stdout' ), '' );
    _write_file( File::Spec->catfile( $later_dir, 'stdout' ),
        "REAL_LAYERED_CAPTURE\n" );
    _write_file( File::Spec->catfile( $later_dir, 'stderr' ), '' );
    _write_file( File::Spec->catfile( $later_dir, 'last_run' ),
        "$LAST_RUN\n" );

    ok( -f File::Spec->catfile( $early_dir, 'stdout' ),
        'cell 7 premise: the empty stdout file stands in the '
          . 'earlier root' );
    is( _slurp( File::Spec->catfile( $early_dir, 'stdout' ) ), '',
        'cell 7 premise: that earlier stdout file is empty' );
    is( _slurp( File::Spec->catfile( $later_dir, 'stdout' ) ),
        "REAL_LAYERED_CAPTURE\n",
        'cell 7 premise: the later root holds the real capture' );

    my $output = $lcollectors->read_output('layered.status');
    is( $output->{stdout}, '',
        'cell 7 premise: read_output hands over the empty earlier '
          . 'stdout, shadowing the real later capture' );
    is( $output->{last_run}, $LAST_RUN,
        'cell 7 premise: read_output still hands over the real '
          . 'last run, so the composed input is an empty capture '
          . 'under a standing run' );

    # wire_items builds its payloads through this same function,
    # with the ambient collector; the layered cell calls it with
    # the layered collector so the layered read is what composes.
    my ( $hint, $detail ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        { name => 'layered.status', status => 'ok' }, $lcollectors );
    is( $hint, "ok - captured $LAST_RUN",
        'cell 7 premise: the layered hint is meaningful, naming '
          . 'the status and capture time over the empty detail' );
    is( $detail, $STATEMENT,
        'cell 7: the layered road composes the statement as its '
          . 'detail, not length 0' );
}

# --- Cell 8: the name split -----------------------------------
{
    my $filed = $collectors->read_output('builds');
    is( $filed->{stdout}, "SPLIT_CAPTURE_MARKER\n",
        'cell 8 premise: read_output under the filing name '
          . '(builds) returns the real capture' );
    ok( defined $filed->{last_run} && $filed->{last_run} ne '',
        'cell 8 premise: the filing name carries a last run' );
    my $record = $collectors->read_output('build.status');
    ok( !defined $record->{last_run} || $record->{last_run} eq '',
        'cell 8 premise: read_output under the record name '
          . '(build.status) returns no last run - the split itself '
          . 'stands on the fixture' );
    ok( $entry->{'build.status'},
        'cell 8 premise: the entry stands under its record name' );
    is( $entry->{'build.status'}{detail}, "SPLIT_CAPTURE_MARKER\n",
        'cell 8: the separately-named entry composes its detail '
          . 'from the real capture under the filing name' );
    like( $entry->{'build.status'}{hint},
        qr/: SPLIT_CAPTURE_MARKER\z/,
        'cell 8: its hint composes from that same real capture, '
          . 'not the no-capture statement' );
}

# --- Cell 9: the layered road under a name split (joined) -----
# Added on the hostile read: cells 7 and 8 each move one axis -
# the layered read, the name split. Joined, the entry stands
# under its record name, the layered capture stands under the
# filing name, and the earlier root's empty stdout shadows the
# later root's real capture in filing-name space. The composed
# detail must still be the statement.
#
# Re-staged on the crossing ruling (16 Dec 2026): the first
# staging built the entry by hand with the filing name carried
# on it and staged no job and no record, so under the governing
# read-point mechanism there was nothing in the store to
# resolve from - a shape red in the composed run (tests 46-47
# at 92e99005), ruled as such by Ryan. The cell now stages the
# join the way cell 8 stages the split: a real job filed under
# the filing name, run through the real runner in the later
# root so its capture and its indicator record stand there,
# the earlier root holding only the empty shadow stdout,
# written before the run as an earlier run's leavings would
# be, and the payload read back through the real summary
# build. The claims and assertions are the same.
{
    my $join_home = tempdir( CLEANUP => 1 );
    my $join_a    = File::Spec->catdir( $join_home, 'join-a' );
    my $join_b    = File::Spec->catdir( $join_home, 'join-b' );
    make_path( File::Spec->catdir( $join_a, '.developer-dashboard' ) );
    make_path( File::Spec->catdir( $join_b, '.developer-dashboard' ) );

    local $ENV{HOME} = $join_home;
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = join "\n",
      File::Spec->catdir( $join_a, '.developer-dashboard' ),
      File::Spec->catdir( $join_b, '.developer-dashboard' );
    local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = undef;
    delete $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};

    my $jpaths = Developer::Dashboard::PathRegistry->new( home => $join_home );
    my $jfiles = Developer::Dashboard::FileRegistry->new( paths => $jpaths );
    my $jcollectors = Developer::Dashboard::Collector->new(
        files => $jfiles, paths => $jpaths );
    my @jroots = $jpaths->collectors_roots;
    ok( @jroots >= 2,
        'cell 9 premise: the joined fixture has at least two '
          . 'collector lookup roots' );

    # The earlier root holds only the empty shadow stdout for
    # the filing name, written before the run below.
    my $jearly = File::Spec->catdir( $jroots[0], 'splitlayer.status' );
    make_path($jearly);
    _write_file( File::Spec->catfile( $jearly, 'stdout' ), '' );

    _write_file( File::Spec->catfile( $join_b, 'fixture-run.pl' ),
        do { local $/; open my $sfh, '<', $fixture_script or die $!; <$sfh> } );
    my $join_job = {
        name    => 'splitlayer.status',
        command => _fixture_command('joined'),
        cwd     => $join_b,
        indicator => {
            macmenu => 1,
            name    => 'splitlayer.build',
            icon    => 'J',
            label   => 'Joined',
        },
    };

    # The real run, in the later root: registries rooted there,
    # with the layers lifted for the run's duration so the run
    # lands in that root alone.
    my $bstore;
    my $jrun;
    {
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = undef;
        delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
        my $bpaths = Developer::Dashboard::PathRegistry->new( home => $join_b );
        my $bfiles = Developer::Dashboard::FileRegistry->new( paths => $bpaths );
        my $bcollectors = Developer::Dashboard::Collector->new(
            files => $bfiles, paths => $bpaths );
        $bstore = Developer::Dashboard::IndicatorStore->new(
            files => $bfiles, paths => $bpaths );
        my $brunner = Developer::Dashboard::CollectorRunner->new(
            collectors => $bcollectors,
            files      => $bfiles,
            indicators => $bstore,
            paths      => $bpaths,
        );
        $bstore->sync_collectors( [$join_job] );
        $jrun = $brunner->run_once($join_job);
    }
    is( $jrun->{exit_code}, 0,
        'cell 9 premise: the joined collector run succeeds' );

    my $jlater = File::Spec->catdir( $jroots[1], 'splitlayer.status' );
    is( _slurp( File::Spec->catfile( $jlater, 'stdout' ) ),
        "REAL_JOINED_CAPTURE\n",
        'cell 9 premise: the later root holds the real capture '
          . 'the run wrote, under the filing name' );
    is( _slurp( File::Spec->catfile( $jearly, 'stdout' ) ), '',
        'cell 9 premise: the earlier root holds only the empty '
          . 'shadow stdout' );
    my $jlast = _slurp( File::Spec->catfile( $jlater, 'last_run' ) );
    $jlast =~ s/\r?\n\z//;
    ok( $jlast ne '',
        'cell 9 premise: the later root holds the run stamp' );
    ok( ( grep { $_->{name} eq 'splitlayer.build' }
            $bstore->list_indicators ),
        'cell 9 premise: the indicator record stands under the '
          . 'record name in the later root' );

    my $jfiled = $jcollectors->read_output('splitlayer.status');
    is( $jfiled->{stdout}, '',
        'cell 9 premise: the layered read under the filing name '
          . 'hands over the empty earlier stdout' );
    is( $jfiled->{last_run}, $jlast,
        'cell 9 premise: that read still hands over the real '
          . 'last run' );
    my $jrecord = $jcollectors->read_output('splitlayer.build');
    ok( !defined $jrecord->{last_run} || $jrecord->{last_run} eq '',
        'cell 9 premise: the record name reads no last run on '
          . 'the layered fixture - the split stands' );

    my $jitems = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [$join_job] },
        indicators => [ $bstore->list_indicators ],
        platform   => 'macos',
    );
    my $jwire = Developer::Dashboard::SystemMenu->wire_items(
        [ $jitems->[0] ] );
    my %jentry = map { $_->{name} => $_ } @{ $jwire->[0]{menu} };
    ok( $jentry{'splitlayer.build'},
        'cell 9 premise: the entry stands under its record name' );
    is( $jentry{'splitlayer.build'}{hint}, "ok - captured $jlast",
        'cell 9 premise: the joined hint is meaningful, naming '
          . 'the status and capture time over the empty detail' );
    is( $jentry{'splitlayer.build'}{detail}, $STATEMENT,
        'cell 9: the layered name-split join composes the '
          . 'statement as its detail, not length 0' );
}

done_testing();

__END__

=head1 NAME

t/1147-issue444-detail-window-empty-capture.t - issue 444 pins for the Mac system menu detail window

=head1 PURPOSE

Pins the payload composition behind the Mac system menu detail
window: a run that captured nothing hands the window the
statement "The last run captured no output." instead of an empty
or whitespace-only detail, across the direct, overwrite,
layered-read and name-split roads and the layered name-split
join, with real, no-capture and stderr-only captures standing
as controls.

=head1 WHY IT EXISTS

On a Mac the detail window sometimes opened completely empty,
and for a zero-length capture it did not open at all, because
the payload build handed the helper an empty detail and the
helper returned silently on it. These pins hold the ruled
statement substitution in _entry_payloads and the filing-name
resolution on the payload path, so the window always opens on
words.

=head1 WHEN TO USE

Run it while working on issue 444, and beside the system-menu
neighbour set (t/1102 and family) in any branch proof that
touches the payload build.

=head1 HOW TO USE

Run it with prove in the usual way:

  prove -Ilib -Iblib/lib -Iblib/arch t/1147-issue444-detail-window-empty-capture.t

It stages real collectors in a temporary home through the real
runner and reads the wire payloads back; the layered cell stages
two runtime layers and reads them through the real collector
store.

=head1 EXAMPLES

A collector whose last run printed nothing composes, at the
fixed head:

  hint:   ok - captured 2026-12-15T10:00:00Z
  detail: The last run captured no output.

=head1 WHAT USES IT

Nothing in the product uses it; it is a test-suite instrument
for the issue 444 change, in the family of the system-menu pin
files.

=cut
