use strict;
use warnings;

# t/1156-issue472-sibling-index.t
#
# Issue 472 (SystemMenu): build the sibling-record index once
# per wire rebuild. _entry_payloads is called per entry from
# wire_items, and inside it _sibling_records called
# list_indicators afresh each time, so a wire rebuild with S
# split-name entries reaching the capture-ownership tie
# scanned and parsed the whole indicator store S times, where
# one scan plus per-entry filtering suffices. Raised as a
# Nitpick by CodeRabbit on PR 456 (review 6368508626),
# verified on the code by the 443 pair's tester, and ruled a
# follow-up on a fresh head after 443 and 444 merged.
#
# The pins: a counting wrapper around
# IndicatorStore::list_indicators, proven live on a direct
# call before it judges anything; one wire rebuild over three
# staged rename-back collectors, each of whose entries
# reaches the ownership tie, plus one plain split entry whose
# capture the same consultation settles as its own (premises
# assert the tie's decision in each entry's payload, so the
# four listings the old shape performs in one rebuild are
# sibling consultations, not accidents); the
# scan-once pin, which stands red against the per-entry shape
# and green only when the rebuild lists the store once; and
# identity pins holding the threaded rebuild's payloads
# string-equal to the per-entry two-argument calls across
# every staged shape, so the optimisation cannot change a
# resolution. Two sections from the PR 483 review round sit
# below the composition pins: the runtime-layer guard (the
# fixture must never let an inherited layer's records fall
# under its sync cleanup), and the mid-rebuild interleaving
# (a record landing after the snapshot must still settle
# its capture, on one refresh at most). The header's next
# lines predate those sections; read them as the original
# contract the sections extend.
# single resolution. The two-argument call the 444 statement
# layer rides on, and the three-argument call carrying the
# held record, are pinned as composing unchanged.

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib 't/lib';

use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();
use Developer::Dashboard::SystemMenu      ();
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

sub _count_lines {
    my ($path) = @_;
    return 0 if !-e $path;
    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $bytes = <$fh>;
    close $fh or die "Unable to close $path: $!";
    return 0 if !defined $bytes;
    return scalar( () = $bytes =~ /\n/g );
}

# The counting wrapper: every list_indicators call in the
# process is counted, and the pins read the count across a
# single call or a single rebuild, so what is judged is the
# delta one operation performs. The wrapper also carries the
# mid-rebuild injection the interleaving pins below arm: a
# callback fired once, after the first listing that carries
# it returns, so a run can be landed inside a rebuild, after
# its snapshot is taken, exactly as a scheduled run lands
# while the menu rebuilds.
my $listings = 0;
my $inject;
my %on_listing;
my $real_list_indicators =
  \&Developer::Dashboard::IndicatorStore::list_indicators;
my $_fire_injections = sub {
    if ($inject) {
        my $cb = $inject;
        $inject = undef;
        $cb->();
    }
    if ( my $cb = delete $on_listing{$listings} ) {
        $cb->();
    }
};
no warnings 'redefine';
*Developer::Dashboard::IndicatorStore::list_indicators = sub {
    if ( !wantarray ) {
        my $result = $real_list_indicators->(@_);
        $listings++;
        $_fire_injections->();
        return $result;
    }
    my @results = $real_list_indicators->(@_);
    $listings++;
    $_fire_injections->();
    return @results;
};
use warnings;

my $before_direct = $listings;
$store->list_indicators;
is( $listings - $before_direct, 1,
    'counting premise: the wrapper counts a direct '
      . 'list_indicators call exactly once - the scan counts '
      . 'below cannot pass vacuously' );

# Fixtures. Three rename-back collectors (the shape that
# reaches the ownership tie): each runs under its a name,
# runs under its b name, and its job is then restored to the
# a name, so the a entry's standing capture is the b run's
# and the payload read must judge its ownership through the
# sibling records. One plain split collector, whose capture
# the same consultation judges and settles as its own, as
# the control.
my @tie_jobs;
my %counter_of;
for my $i ( 1 .. 3 ) {
    my $counter = File::Spec->catfile( $home, "col$i.runs" );
    $counter_of{"s$i-a.status"} = $counter;
    my $mk = sub {
        my ( $rec, $marker ) = @_;
        return {
            name    => "col$i",
            command => "echo run >> $counter; echo $marker",
            cwd     => $home,
            indicator =>
              { name => $rec, macmenu => 1, icon => "C$i", label => "Col $i" },
        };
    };
    push @tie_jobs,
      { a => $mk->( "s$i-a.status", "A_MARKER_$i" ),
        b => $mk->( "s$i-b.status", "B_MARKER_$i" ) };
}
my $plain_counter = File::Spec->catfile( $home, 'plain.runs' );
my $plain_job = {
    name    => 'plainbuilds',
    command => "echo run >> $plain_counter; echo PLAIN_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'plain.status',
        macmenu => 1,
        icon    => 'P',
        label   => 'Plain'
    },
};
my $config = {
    collectors => [ ( map { $_->{a} } @tie_jobs ), $plain_job ] };
$store->sync_collectors( $config->{collectors} );
for my $pair (@tie_jobs) {
    my $run_a = $runner->run_once( $pair->{a} );
    is( $run_a->{exit_code}, 0, 'tie premise: the a run succeeds' );
    $collectors->write_job( $pair->{a}{name}, $pair->{b} );
    my $run_b = $runner->run_once( $pair->{b} );
    is( $run_b->{exit_code}, 0, 'tie premise: the b run succeeds' );
    $collectors->write_job( $pair->{a}{name}, $pair->{a} );
    is( _count_lines( $counter_of{ $pair->{a}{indicator}{name} } ),
        2, 'tie premise: the collector has run exactly twice' );
}
my $plain_run = $runner->run_once($plain_job);
is( $plain_run->{exit_code}, 0,
    'control premise: the plain split run succeeds' );
is( _count_lines($plain_counter), 1,
    'control premise: the plain split collector has run '
      . 'exactly once' );

sub _summary {
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    );
    return $items->[0];
}

sub _wire_entries {
    my ($summary) = @_;
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    return \%entry;
}

# Tie premises on the wire output itself: each a entry's
# payload withholds the b run's capture - the ownership tie
# decided against it - so each of those entries' reads
# consulted the sibling records on the per-entry shape.
my $entries = _wire_entries( _summary() );
for my $i ( 1 .. 3 ) {
    my $entry = $entries->{"s$i-a.status"};
    ok( $entry, "tie premise: the s$i-a entry stands in the menu" );
    is( $entry->{detail}, 'No captured result yet.',
        "tie premise: the s$i-a payload withholds the b run's "
          . 'capture - the ownership tie decided for this entry' );
}
like( $entries->{'plain.status'}{detail}, qr/\APLAIN_MARKER\b/,
    'control premise: the plain entry carries its own '
      . 'capture, judged by the same sibling consultation '
      . 'and settled as its own' );

# The scan-once pin: one wire rebuild lists the store
# exactly once for the sibling path, however many entries
# reach the tie. The summary is projected before the count
# opens, so the delta is the rebuild's alone.
my $rebuild_summary = _summary();
my $before_rebuild  = $listings;
my $rebuilt         = _wire_entries($rebuild_summary);
is( $listings - $before_rebuild, 1,
    'scan-once: one wire rebuild lists the indicator store '
      . 'exactly once, with four bridged entries consulting '
      . 'the sibling records' );

# Identity: the threaded rebuild's payloads equal the
# per-entry two-argument calls', string for string, on every
# staged entry - the optimisation changes no resolution.
my $summary = _summary();
my %projected = map { $_->{name} => $_ } @{ $summary->{menu} };
for my $name ( sort keys %projected ) {
    my ( $hint, $detail ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        $projected{$name}, $collectors );
    is( $rebuilt->{$name}{hint}, $hint,
        "identity: the rebuilt $name hint equals the "
          . 'two-argument call\'s' );
    is( $rebuilt->{$name}{detail}, $detail,
        "identity: the rebuilt $name detail equals the "
          . 'two-argument call\'s' );
}

# Composition: the three-argument call, carrying the entry's
# held record as the live-entry path passes it, resolves
# exactly as the two-argument call does.
for my $name ( 's1-a.status', 'plain.status' ) {
    my ($record) = grep { ( $_->{name} // '' ) eq $name }
      $store->list_indicators;
    ok( $record && ( $record->{name} // '' ) eq $name,
        "composition premise: the $name record stands" );
    my ( $hint2, $detail2 ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        $projected{$name}, $collectors );
    my ( $hint3, $detail3 ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        $projected{$name}, $collectors, $record );
    is( $hint3, $hint2,
        "composition: the three-argument $name hint equals "
          . 'the two-argument call\'s' );
    is( $detail3, $detail2,
        "composition: the three-argument $name detail "
          . 'equals the two-argument call\'s' );
}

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

# --- The record that appears during the rebuild ----------
#
# CodeRabbit's interleaving, staged through the real build:
# two collectors renamed from b to a, their entries projected
# before either a record exists, and both a runs landing
# inside the rebuild, after its snapshot is taken - the
# injection the wrapper carries fires them at that exact
# point. The ticket's terms admit no window: each entry must
# resolve exactly as the per-entry scan resolved it, and the
# per-entry scan, listing after the runs landed, settles
# both captures as their own. The rebuild may refresh its
# index once when the snapshot's tie evidence comes back
# empty; it may not scan per entry.

my @mid_jobs;
my @mid_b_jobs;
for my $pair (
    [ 'mid1', 'mid1b.status', 'mid1a.status', 'MID1_A_MARKER' ],
    [ 'mid2', 'mid2b.status', 'mid2a.status', 'MID2_A_MARKER' ],
  )
{
    my ( $name, $b_name, $a_name, $marker ) = @{$pair};
    my $job_b = {
        name    => $name,
        command => "echo ${name}_B",
        cwd     => $home,
        indicator =>
          { name => $b_name, macmenu => 1, icon => 'M', label => uc $name },
    };
    my $job_a = {
        name    => $name,
        command => "echo $marker",
        cwd     => $home,
        indicator =>
          { name => $a_name, macmenu => 1, icon => 'M', label => uc $name },
    };
    push @mid_b_jobs, $job_b;
    push @mid_jobs,   $job_a;
}
$store->sync_collectors( \@mid_b_jobs );
for my $job_b (@mid_b_jobs) {
    $runner->run_once($job_b);
}
for my $job_a (@mid_jobs) {
    $collectors->write_job( $job_a->{name}, $job_a );
}

{
    my $config  = { collectors => \@mid_jobs };
    my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my ( $item1 ) = grep { $_->{name} eq 'mid1a.status' }
      @{ $summary->{menu} };
    my ( $item2 ) = grep { $_->{name} eq 'mid2a.status' }
      @{ $summary->{menu} };
    ok( $item1 && $item2,
        'mid-rebuild premise: both a entries are projected '
          . 'before either a record exists' );
    ok( !( grep { $_->{name} eq 'mid1a.status' || $_->{name} eq 'mid2a.status' }
            $store->list_indicators ),
        'mid-rebuild premise: neither a record stands before '
          . 'the rebuild' );

    $inject = sub {
        for my $name (qw(mid1 mid2)) {
            my $job = $collectors->read_job($name);
            $runner->run_once($job);
        }
    };
    my $before = $listings;
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my $delta = $listings - $before;
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    like( $entry{'mid1a.status'}{detail} || '',
        qr/MID1_A_MARKER/,
        'mid-rebuild: the first capture, landed after the '
          . 'snapshot, settles as its own' );
    like( $entry{'mid2a.status'}{detail} || '',
        qr/MID2_A_MARKER/,
        'mid-rebuild: the second capture settles on the '
          . 'refreshed index, not on a refresh of its own' );
    is( $delta, 2,
        'mid-rebuild: the rebuild lists twice at the ceiling '
          . '- the snapshot and one refresh - never per entry' );
    ok( ( grep { $_->{name} eq 'mid1a.status' } $store->list_indicators )
          && ( grep { $_->{name} eq 'mid2a.status' }
            $store->list_indicators ),
        'mid-rebuild premise held: both a records stand after '
          . 'the rebuild - the runs really landed inside it' );
}

# --- The recheck round: build-time evidence, lazy index --
#
# Three sections from CodeRabbit's recheck on PR 483
# (review 6373885786), all staged as holding and ruled in
# whole. The root fix for the first two: the index records
# its build time, and an entry whose filed capture is newer
# than the index it would be judged against falls back to
# the live per-entry scan - evidence must not predate the
# capture it judges. The third: the index is built lazily,
# at the first entry that reaches the ownership tie.

# (3) A direct-only rebuild lists zero times: no entry
# reaches the tie, so no index is built at all. At the
# eager head this rebuild listed once. The fixture is
# genuinely direct-only - each collector records under
# its own name exactly, so the direct read settles it -
# and the premise is asserted on the per-entry shape
# itself: the two-argument calls for these entries list
# zero times, while a bridged-to-filing control entry's
# call lists once, so the instrument is proven able to
# tell a tie consultation from none before the zero is
# judged. (The first staging of this section used
# .status-named records, which bridge to the filing name
# and do reach the tie - Yusuf's instrumented catch.)
{
    my @direct_jobs;
    for my $pair ( [ 'q1', 'Q1_MARKER' ], [ 'q2', 'Q2_MARKER' ] ) {
        my ( $name, $marker ) = @{$pair};
        push @direct_jobs,
          { name    => $name,
            command => "echo $marker",
            cwd     => $home,
            indicator =>
              { name => $name, macmenu => 1, icon => 'Q', label => uc $name },
          };
    }
    my $control_job = {
        name    => 'p1',
        command => 'echo P1_MARKER',
        cwd     => $home,
        indicator =>
          { name => 'p1.status', macmenu => 1, icon => 'P', label => 'P1' },
    };
    $store->sync_collectors( [ @direct_jobs, $control_job ] );
    $runner->run_once($_) for @direct_jobs, $control_job;
    my $all_summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [ @direct_jobs, $control_job ] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my %projected = map { $_->{name} => $_ } @{ $all_summary->{menu} };
    my $before_direct = $listings;
    my ( $q_hint, $q_detail ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        $projected{'q1'}, $collectors );
    is( $listings - $before_direct, 0,
        'lazy premise: the direct entry\'s per-entry call '
          . 'lists zero times - it never reaches the tie' );
    like( $q_detail, qr/Q1_MARKER/,
        'lazy premise: the direct entry settles on the '
          . 'direct read and carries its capture' );
    my $before_control = $listings;
    Developer::Dashboard::SystemMenu::_entry_payloads(
        $projected{'p1.status'}, $collectors );
    is( $listings - $before_control, 1,
        'lazy control: the bridged-to-filing entry\'s '
          . 'per-entry call lists once - the instrument '
          . 'tells a tie consultation from none' );
    my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => \@direct_jobs },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $before = $listings;
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    like( $entry{'q1'}{detail} || '', qr/Q1_MARKER/,
        'lazy premise: the rebuilt direct entry carries '
          . 'its capture' );
    is( $listings - $before, 0,
        'lazy: a direct-only rebuild lists the store zero '
          . 'times - no entry reaches the tie, no index is '
          . 'built' );
}

# (1) The straddling ordering: the first run lands after
# the snapshot and spends the refresh; the second lands
# after the refresh, before its entry is judged. Its
# capture is newer than the refreshed index, so the entry
# falls back to the live scan and settles; the rebuild
# lists three times - snapshot, refresh, one fallback.
{
    my @v_b;
    my @v_a;
    for my $pair (
        [ 'v1', 'v1b.status', 'v1a.status', 'V1_A_MARKER' ],
        [ 'v2', 'v2b.status', 'v2a.status', 'V2_A_MARKER' ],
      )
    {
        my ( $name, $b_name, $a_name, $marker ) = @{$pair};
        push @v_b,
          { name    => $name,
            command => "echo ${name}_B",
            cwd     => $home,
            indicator =>
              { name => $b_name, macmenu => 1, icon => 'V', label => uc $name },
          };
        push @v_a,
          { name    => $name,
            command => "echo $marker",
            cwd     => $home,
            indicator =>
              { name => $a_name, macmenu => 1, icon => 'V', label => uc $name },
          };
    }
    $store->sync_collectors( \@v_b );
    $runner->run_once($_) for @v_b;
    $collectors->write_job( $_->{name}, $_ ) for @v_a;
    my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => \@v_a },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $base = $listings;
    $on_listing{ $base + 1 } = sub { $runner->run_once( $v_a[0] ) };
    $on_listing{ $base + 2 } = sub { $runner->run_once( $v_a[1] ) };
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    like( $entry{'v1a.status'}{detail} || '', qr/V1_A_MARKER/,
        'straddle: the first capture settles on the '
          . 'refreshed index' );
    like( $entry{'v2a.status'}{detail} || '', qr/V2_A_MARKER/,
        'straddle: the second capture, newer than the '
          . 'refreshed index, settles on the live fallback' );
    is( $listings - $base, 3,
        'straddle: the rebuild lists three times - the '
          . 'snapshot, the one refresh, and the one fallback '
          . 'scan for the entry the refresh came too early '
          . 'to cover' );
}

# (2) The B-less membership staging, at the wire level:
# B's run and a content-preserving rewrite of A's record
# both land inside the rebuild, after the snapshot. The
# snapshot's membership lacks B while A's record, timed
# live, follows B's capture - at the eager head A's entry
# displays B's capture. The capture is newer than the
# snapshot, so the entry falls back to the live scan and
# withholds, as the live call does.
{
    my $job_a = {
        name    => 'w1',
        command => 'echo W1A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'w1a.status', macmenu => 1, icon => 'W', label => 'W1' },
    };
    my $job_b = {
        name    => 'w1',
        command => 'echo W1B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'w1b.status', macmenu => 1, icon => 'W', label => 'W1' },
    };
    $store->sync_collectors( [$job_a] );
    $runner->run_once($job_a);
    my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [$job_a] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    $inject = sub {
        $collectors->write_job( 'w1', $job_b );
        $runner->run_once($job_b);
        $collectors->write_job( 'w1', $job_a );
        my ($rec_a) = grep { $_->{name} eq 'w1a.status' }
          $store->list_indicators;
        $store->set_indicator( 'w1a.status', %{$rec_a} );
    };
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    ok( ( grep { $_->{name} eq 'w1b.status' } $store->list_indicators ),
        'membership premise held: the B record stands after '
          . 'the rebuild - its run really landed inside it' );
    my ( $live_hint, $live_detail ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        $entry{'w1a.status'}, $collectors );
    is( $live_detail, 'No captured result yet.',
        'membership control: the live per-entry call '
          . 'withholds the B capture from the A entry' );
    is( $entry{'w1a.status'}{detail} || '', $live_detail,
        'membership: the wire entry withholds the B capture '
          . 'exactly as the live call does - no false settle '
          . 'from the snapshot\'s frozen membership' );
}

# --- The reload must revalidate the filing name --------
#
# Receipt (3) on PR 483 (review 6374963467), staged as
# holding and ruled for the recompute. The lazy build
# reloads the entry's record; if a successor collector's
# record write lands during the build - the record under
# the entry's name now naming the successor - the filing
# computed from the pre-build record is stale, and the
# ownership tie, which runs only when the standing record
# names the filing collector, is skipped on the mismatch,
# leaving the filed capture to settle unjudged on its
# default. The filing must be recomputed from the
# reloaded record, so the threaded path resolves exactly
# as the live call resolves.

{
    my $job_a = {
        name    => 'x1',
        command => 'echo X1A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'x1a.status', macmenu => 1, icon => 'X', label => 'X1' },
    };
    my $job_b = {
        name    => 'x1',
        command => 'echo X1B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'x1b.status', macmenu => 1, icon => 'X', label => 'X1' },
    };
    $store->sync_collectors( [$job_a] );
    $runner->run_once($job_a);
    $collectors->write_job( 'x1', $job_b );
    $runner->run_once($job_b);
    $collectors->write_job( 'x1', $job_a );
    my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [$job_a] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];

    my $control_wire =
      Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %control_entry =
      map { $_->{name} => $_ } @{ $control_wire->[0]{menu} };
    is( $control_entry{'x1a.status'}{detail} || '',
        'No captured result yet.',
        'reload control: with no owner change during the '
          . 'build, the wire entry withholds the B capture '
          . '- the tie rejects it in the standing shape' );

    $inject = sub {
        my ($rec) = grep { $_->{name} eq 'x1a.status' }
          $store->list_indicators;
        $store->set_indicator( 'x1a.status',
            %{ $rec || {} }, collector_name => 'xd' );
    };
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    my ($rec_now) = grep { $_->{name} eq 'x1a.status' }
      $store->list_indicators;
    is( $rec_now->{collector_name} || '', 'xd',
        'reload premise held: the record under the entry '
          . 'now names the successor - its write really '
          . 'landed during the build' );
    my ( $live_hint, $live_detail ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        $entry{'x1a.status'}, $collectors );
    is( $live_detail, 'No captured result yet.',
        'reload control: the live per-entry call withholds '
          . 'on the same state - it resolves the filing '
          . 'from the current record' );
    is( $entry{'x1a.status'}{detail} || '', $live_detail,
        'reload: the wire entry resolves exactly as the '
          . 'live call does after the owner change - the '
          . 'filing recomputed from the reloaded record, '
          . 'the B capture never settling unjudged' );
}

# --- Membership is revalidated at the tie --------------
#
# Receipt (4) on PR 483 (review 6375581961), staged as
# holding and ruled for revalidation by name. The indexed
# tie takes membership from the snapshot but timestamps
# live: a sibling whose record is rewritten naming a
# successor collector inside the build-to-check window
# still stands in the snapshot under the filing name, its
# new live stamp follows the capture, and when the
# entry's own record is re-persisted after it, the
# departed sibling supplies the first following write and
# the entry's own capture is withheld - where the live
# call, filtering membership by the current record,
# excludes the sibling and settles. Membership must be
# revalidated by name at the tie: a snapshot sibling
# whose current record no longer names the filing
# collector is dropped, exactly as the live call drops
# it.

{
    my $job_s = {
        name    => 'w3',
        command => 'echo W3S_RUN',
        cwd     => $home,
        indicator =>
          { name => 'w3s.status', macmenu => 1, icon => 'W', label => 'W3' },
    };
    my $job_a = {
        name    => 'w3',
        command => 'echo W3A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'w3a.status', macmenu => 1, icon => 'W', label => 'W3' },
    };
    $store->sync_collectors( [$job_s] );
    $runner->run_once($job_s);
    $collectors->write_job( 'w3', $job_a );
    $runner->run_once($job_a);
    $collectors->write_job( 'w3', $job_a );
    my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [$job_a] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];

    my $control_wire =
      Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %control_entry =
      map { $_->{name} => $_ } @{ $control_wire->[0]{menu} };
    is( $control_entry{'w3a.status'}{detail} || '',
        "W3A_RUN\n",
        'revalidation control: with no change inside the '
          . 'window, the wire entry settles its own '
          . 'capture - the standing judgement in the '
          . 'undisturbed shape' );

    $inject = sub {
        my ($rec_s) = grep { $_->{name} eq 'w3s.status' }
          $store->list_indicators;
        $store->set_indicator( 'w3s.status',
            %{ $rec_s || {} }, collector_name => 'wg' );
        my ($rec_a) = grep { $_->{name} eq 'w3a.status' }
          $store->list_indicators;
        $store->set_indicator( 'w3a.status', %{ $rec_a || {} } );
    };
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    my ($rec_s_now) = grep { $_->{name} eq 'w3s.status' }
      $store->list_indicators;
    is( $rec_s_now->{collector_name} || '', 'wg',
        'revalidation premise held: the sibling now names '
          . 'the successor - its change of collector '
          . 'really landed inside the window' );
    my ( $live_hint, $live_detail ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        $entry{'w3a.status'}, $collectors );
    is( $live_detail, "W3A_RUN\n",
        'revalidation control: the live per-entry call '
          . 'settles the capture on the same state - it '
          . 'excludes the departed sibling by its current '
          . 'collector' );
    is( $entry{'w3a.status'}{detail} || '', $live_detail,
        'revalidation: the wire entry resolves exactly '
          . 'as the live call does - membership '
          . 'revalidated by name at the tie, the '
          . 'departed sibling dropped, the entry\'s own '
          . 'capture settled' );
}

# --- Ownership is ordered by sequence, not by clock -----
#
# The granularity limb (build 904's Windows failure,
# design settled and ruled): on the Windows proof leg the
# modification stamps the tie reads are quantised to one
# second, so two causally ordered writes inside one second
# read with the same stamp, the stable sort keeps listing
# order, and the wrong record is named the capture's
# owner. The tie must order by the store's monotonic
# write sequence instead of by clock. This section stages
# the platform's reading directly: the membership shape
# (the capture is the second run's, the first record
# re-persisted after it), judged once in true stamp order
# as the control, then with the capture file and both
# record files set to one shared whole second - the
# reading the Windows leg hands the tie - where the
# sequence, not the stamp, must still name the second
# run's record as the first following write.

{
    my $job_a = {
        name    => 'w4',
        command => 'echo W4A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'w4a.status', macmenu => 1, icon => 'W', label => 'W4' },
    };
    my $job_b = {
        name    => 'w4',
        command => 'echo W4B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'w4b.status', macmenu => 1, icon => 'W', label => 'W4' },
    };
    $store->sync_collectors( [$job_a] );
    $runner->run_once($job_a);
    $collectors->write_job( 'w4', $job_b );
    $runner->run_once($job_b);
    $collectors->write_job( 'w4', $job_a );
    my ($rec_a) = grep { $_->{name} eq 'w4a.status' }
      $store->list_indicators;
    $store->set_indicator( 'w4a.status', %{ $rec_a || {} } );
    my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [$job_a] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];

    my $control_wire =
      Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %control_entry =
      map { $_->{name} => $_ } @{ $control_wire->[0]{menu} };
    is( $control_entry{'w4a.status'}{detail} || '',
        'No captured result yet.',
        'sequence control: in true stamp order the wire '
          . 'entry withholds the second run\'s capture - '
          . 'the tie names its record as the first '
          . 'following write on this platform as it '
          . 'stands' );

    my $cap_file;
    for my $root ( $paths->collectors_root ) {
        my $candidate =
          File::Spec->catfile( $root, 'w4', 'last_run' );
        $cap_file = $candidate if -e $candidate;
    }
    my @rec_files;
    for my $root ( $paths->indicators_roots ) {
        for my $name ( 'w4a.status', 'w4b.status' ) {
            my $candidate =
              File::Spec->catfile( $root, $name, 'status.json' );
            push @rec_files, $candidate if -e $candidate;
        }
    }
    my $capture_stamp =
      Developer::Dashboard::SystemMenu::_capture_file_mtime(
        $collectors, 'w4' );
    my $shared = int($capture_stamp);
    utime $shared, $shared, $cap_file, @rec_files;
    my $cap_read =
      Developer::Dashboard::SystemMenu::_capture_file_mtime(
        $collectors, 'w4' );
    my $a_read =
      Developer::Dashboard::SystemMenu::_record_file_mtime(
        $collectors, 'w4a.status' );
    my $b_read =
      Developer::Dashboard::SystemMenu::_record_file_mtime(
        $collectors, 'w4b.status' );
    is( "$cap_read/$a_read/$b_read",
        "$shared/$shared/$shared",
        'sequence premise held: the capture and both '
          . 'records now read at one shared whole second '
          . '- the stamp evidence is exactly what the '
          . 'Windows leg hands the tie' );

    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    is( $entry{'w4a.status'}{detail} || '',
        'No captured result yet.',
        'sequence: with the stamps collapsed to one '
          . 'second, the wire entry still withholds - '
          . 'the store\'s write sequence names the '
          . 'second run\'s record as the first following '
          . 'write, not the listing order of tied stamps' );
}

# --- The capture pair is one generation -----------------
#
# Recheck finding (1) on PR 483 (comment 4950332936),
# staged as holding, and re-staged against the status
# tear after the first correction published the number
# in the status write. The capture's number stands in
# the collector's status beside the marker's own value,
# and a reader can be handed the new capture beside the
# previous capture's status - the state a status write
# that never landed leaves on disk permanently. The
# binding between marker and number therefore rests on
# three-way consistency - status, sidecar and marker
# agreeing - never on the marker's timestamp string
# alone: that string is second-precision, two runs
# inside one second share it, and a torn status whose
# string happens to match validates a number that is
# not the capture's own. And a pair that fails
# validation where a numbered generation stands is
# unjudgeable - the tie withholds - never legacy: an
# unnumbered reading hands the capture to the earliest
# numbered record under the legacy rule, the same wrong
# owner by another door. Unnumbered is reserved for a
# collector with no numbered generation standing at
# all.
#
# The one tear this binding cannot see stands as a
# NAMED RESIDUAL, ruled by Ryan on 16 Dec 2026 beside
# the shape-K precedent from issue 443: a run stopped
# between the marker write and the sidecar write, both
# runs inside one second, on a filesystem whose stamps
# are quantised to the second, the state persisting to
# a later read. There the second run's marker carries
# the first run's timestamp string - the marker's
# content is a bare timestamp by contract (t/07 and
# t/1147 hold it) and carries nothing
# generation-unique - so status, sidecar and marker
# all agree on the first run's generation, and the
# second run's capture is judged by the first run's
# number. Closing it would need generation-unique
# content in the marker, which the contract forbids,
# or a stamp-order cross-check, which cannot convict
# on the second-quantised platforms where the bound
# lives. The residual is named, not chased.

{
    my $job_a = {
        name    => 'z1',
        command => 'echo Z1A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'z1a.status', macmenu => 1, icon => 'Z', label => 'Z1' },
    };
    my $job_b = {
        name    => 'z1',
        command => 'echo Z1B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'z1b.status', macmenu => 1, icon => 'Z', label => 'Z1' },
    };
    $store->sync_collectors( [$job_a] );
    $runner->run_once($job_a);
    my $status_a = $collectors->read_status('z1');
    my %gen_a = (
        last_run       => $status_a->{last_run},
        capture_seq    => $status_a->{capture_seq},
        capture_domain => $status_a->{capture_domain},
    );
    $collectors->write_job( 'z1', $job_b );
    $runner->run_once($job_b);
    my $status_b = $collectors->read_status('z1');
    my %gen_b = (
        last_run       => $status_b->{last_run},
        capture_seq    => $status_b->{capture_seq},
        capture_domain => $status_b->{capture_domain},
    );
    $collectors->write_job( 'z1', $job_a );
    my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [$job_a] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];

    my ($status_file) =
      $collectors->_collector_file_candidates( 'z1', 'status.json' );
    my ($marker_file, $combined_file);
    for my $root ( $paths->collectors_roots ) {
        my $m = File::Spec->catfile( $root, 'z1', 'last_run' );
        $marker_file = $m if -e $m;
        my $c = File::Spec->catfile( $root, 'z1', 'combined' );
        $combined_file = $c if -e $c;
    }
    my $read_file = sub {
        my ($file) = @_;
        open my $fh, '<:raw', $file or die $!;
        my $text = do { local $/; <$fh> };
        close $fh;
        return $text;
    };
    my $write_file = sub {
        my ( $file, $text ) = @_;
        open my $fh, '>:raw', $file or die $!;
        print {$fh} $text;
        close $fh or die $!;
    };
    my $set_status_gen = sub {
        my (%gen) = @_;
        my $disk = JSON::XS->new->decode( $read_file->($status_file) );
        $disk->{last_run}       = $gen{last_run};
        $disk->{capture_seq}    = $gen{capture_seq};
        $disk->{capture_domain} = $gen{capture_domain};
        $write_file->( $status_file,
            JSON::XS->new->canonical->encode($disk) );
    };
    my $wire_detail_a = sub {
        my $wire =
          Developer::Dashboard::SystemMenu->wire_items( [$summary] );
        my ($e) =
          grep { $_->{name} eq 'z1a.status' } @{ $wire->[0]{menu} };
        return $e->{detail} || '';
    };

    is( $wire_detail_a->(), 'No captured result yet.',
        'generation control: with the second run\'s '
          . 'generation standing consistent, the wire '
          . 'entry withholds its capture - the standing '
          . 'judgement in the undisturbed shape' );

    # Distinct-second tear: the second run's generation
    # is advanced to a later timestamp, consistently,
    # and the status is then torn back to the first
    # run's generation - the marker on disk is the
    # second run's and its string differs from the torn
    # status's, so validation rejects the pair.
    my $later = '2026-12-16T19:30:00+0000';
    $write_file->( $marker_file, "$later\n" );
    $set_status_gen->( %gen_b, last_run => $later );
    $set_status_gen->(%gen_a);
    my $standing_marker = $read_file->($marker_file);
    chomp $standing_marker;
    my $torn_status = $collectors->read_status('z1');
    is( "$standing_marker/$torn_status->{last_run}/"
          . "$torn_status->{capture_seq}/"
          . $read_file->($combined_file),
        "$later/$gen_a{last_run}/$gen_a{capture_seq}/Z1B_RUN\n",
        'generation premise held, distinct seconds: the '
          . 'standing capture is the second run\'s, its '
          . 'marker a later second than the torn status '
          . 'carries, and the torn status carries the '
          . 'first run\'s number - the pair a status '
          . 'write that never landed leaves' );
    is( $wire_detail_a->(), 'No captured result yet.',
        'generation, distinct seconds: the wire entry '
          . 'withholds - a pair that fails validation '
          . 'where a numbered generation stands is '
          . 'unjudgeable, never legacy, so the second '
          . 'run\'s capture cannot fall to the first '
          . 'entry under the unnumbered rule' );

    # Same-second tear: both generations share one
    # marker string, so the torn status's string matches
    # the marker standing on disk exactly.
    $write_file->( $marker_file, "$gen_a{last_run}\n" );
    $set_status_gen->( %gen_b, last_run => $gen_a{last_run} );
    $set_status_gen->(%gen_a);
    my $marker_same = $read_file->($marker_file);
    chomp $marker_same;
    my $torn_same = $collectors->read_status('z1');
    is( "$marker_same/$torn_same->{last_run}/"
          . "$torn_same->{capture_seq}/"
          . $read_file->($combined_file),
        "$gen_a{last_run}/$gen_a{last_run}/"
          . "$gen_a{capture_seq}/Z1B_RUN\n",
        'generation premise held, one second: the '
          . 'standing capture is the second run\'s, the '
          . 'marker string and the torn status\'s string '
          . 'are the same second\'s, and the torn status '
          . 'carries the first run\'s number' );
    is( $wire_detail_a->(), 'No captured result yet.',
        'generation, one second: the wire entry '
          . 'withholds - the binding rests on status, '
          . 'sidecar and marker agreeing, never on the '
          . 'timestamp string alone, so a torn status '
          . 'that shares the second cannot validate a '
          . 'number that is not the capture\'s own' );
}

# --- Sequence numbers compare only within their domain --
#
# Recheck finding (2) on PR 483 (comment 4950332957),
# staged as holding. Each state root keeps its own
# counter, but the capture and record reads search all
# runtime layers: an inherited layer's capture at a high
# sequence in the layer's domain is compared against a
# local record at a far lower sequence in the local
# domain, the record reads as preceding a capture it in
# fact follows (its stamp follows the capture's), and
# the entry withholds with no refresh able to move the
# numbers. The collector's job is written locally, as a
# configured collector stands, so the filing resolves
# and the bridged judgement is the gate under test.
# Numbers must carry their counter domain and compare
# only inside it; a cross-domain pair falls back to the
# timestamp ordering.

{
    my ( $cross_detail, $cap_seq, $rec_seq, $stamp_accepts );
    {
        my $layer_root = File::Spec->catdir( $home, 'xroot-layer' );
        make_path( File::Spec->catdir( $layer_root, '.developer-dashboard' ) );
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = $layer_root;
        my $lpaths = Developer::Dashboard::PathRegistry->new;
        my $lfiles =
          Developer::Dashboard::FileRegistry->new( paths => $lpaths );
        my $lstore = Developer::Dashboard::IndicatorStore->new(
            files => $lfiles, paths => $lpaths );
        my $lcollectors = Developer::Dashboard::Collector->new(
            files => $lfiles, paths => $lpaths );
        my ( undef, $layer_ind ) = $lpaths->indicators_roots;
        my ( undef, $layer_col ) = $lpaths->collectors_roots;
        my $write = sub {
            my ( $file, $text ) = @_;
            open my $fh, '>:raw', $file or die $!;
            print {$fh} $text;
            close $fh or die $!;
        };
        my $rec_dir = File::Spec->catdir( $layer_ind, 'a1.status' );
        make_path($rec_dir);
        $write->(
            File::Spec->catfile( $rec_dir, 'status.json' ),
            JSON::XS->new->canonical->encode(
                {   name                 => 'a1.status',
                    collector_name       => 'a1',
                    managed_by_collector => 1,
                    status               => 'ok',
                    label                => 'A1',
                    write_seq            => 99999,
                }
            )
        );
        my $cap_dir = File::Spec->catdir( $layer_col, 'a1' );
        make_path($cap_dir);
        $write->( File::Spec->catfile( $cap_dir, 'last_run' ),
            "2026-12-16T10:00:00\n" );
        $write->( File::Spec->catfile( $cap_dir, 'last_run.seq' ),
            "100000\n" );
        $write->( File::Spec->catfile( $cap_dir, 'combined' ),
            "A1_LAYER_RUN\n" );
        $write->( File::Spec->catfile( $cap_dir, 'stdout' ),
            "A1_LAYER_RUN\n" );
        $write->( File::Spec->catfile( $cap_dir, 'stderr' ), '' );

        my $job_local = {
            name    => 'a1',
            command => 'echo A1_LAYER_RUN',
            cwd     => $home,
            indicator => {
                name    => 'a1.status',
                macmenu => 1,
                icon    => 'A',
                label   => 'A1 local',
            },
        };
        $lcollectors->write_job( 'a1', $job_local );
        $lstore->sync_collectors( [$job_local] );
        my ($pre) = grep { $_->{name} eq 'a1.status' }
          $lstore->list_indicators;
        $lstore->set_indicator( 'a1.status',
            %{ $pre || {} }, status => 'ok' );
        my ($lrec) = grep { $_->{name} eq 'a1.status' }
          $lstore->list_indicators;
        $rec_seq = $lrec->{write_seq};
        $cap_seq =
          Developer::Dashboard::SystemMenu::_capture_file_sequence(
            $lcollectors, 'a1' );
        my $cap_mtime =
          Developer::Dashboard::SystemMenu::_capture_file_mtime(
            $lcollectors, 'a1' );
        my $rec_mtime =
          Developer::Dashboard::SystemMenu::_record_file_mtime(
            $lcollectors, 'a1.status' );
        $stamp_accepts =
          ( defined $cap_mtime && defined $rec_mtime
              && $rec_mtime >= $cap_mtime ) ? 1 : 0;
        my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
            config     => { collectors => [$job_local] },
            indicators => [ $lstore->list_indicators ],
            platform   => 'macos',
        )->[0];
        my $wire =
          Developer::Dashboard::SystemMenu->wire_items( [$summary] );
        my ($e) = grep { $_->{name} eq 'a1.status' } @{ $wire->[0]{menu} };
        $cross_detail = $e->{detail};
    }
    is( "$cap_seq/$stamp_accepts", '100000/1',
        'domain premise held: the tie is handed a layer '
          . 'capture at sequence 100000 in the layer\'s '
          . 'counter domain, while the stamp order accepts '
          . 'the local record as following the capture' );
    ok( defined $rec_seq && $rec_seq < 100000,
        'domain premise held: the local record\'s '
          . 'sequence (' . ( defined $rec_seq ? $rec_seq : 'undef' )
          . ') stands below the layer capture\'s in raw '
          . 'number alone - the comparison the cross-domain '
          . 'reading makes, and the only one it can make' );
    is( $cross_detail, "A1_LAYER_RUN\n",
        'domain: the wire entry settles the inherited '
          . 'capture - numbers from different counter '
          . 'domains are never compared, and the '
          . 'cross-domain pair is ordered by its stamps '
          . 'as it was before the sequence' );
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

done_testing();

__END__

=head1 NAME

t/1156-issue472-sibling-index.t - pins for building the
sibling-record index once per wire rebuild

=head1 PURPOSE

Pins issue 472's contract: one wire rebuild lists the
indicator store exactly once for the capture-ownership
sibling path however many entries reach the tie, and every
entry's payloads are identical to the per-entry calls', so
the optimisation changes no resolution.

=head1 WHY IT EXISTS

The ownership tie inside _entry_payloads consulted the
sibling records per entry, and each consultation scanned
and parsed the whole indicator store afresh, so a wire
rebuild listed the store once per bridged entry where one
scan plus per-entry filtering suffices. CodeRabbit raised
the waste as a Nitpick on PR 456; these pins are the TDD
evidence that the threaded rebuild performs the one scan
and that no entry's resolution moved under it.

=head1 WHEN TO USE

Run when SystemMenu's wire rebuild, _entry_payloads or the
sibling-record path changes, and as part of the issue 472
branch proof beside t/1146 and t/1147.

=head1 HOW TO USE

Run with prove from the repository root:

  prove -Iblib/lib -Iblib/arch -Ilib \
    t/1156-issue472-sibling-index.t

after building with make. The file stages its own home,
collectors and captures, and counts the store's listings
through a wrapper around IndicatorStore::list_indicators.

=head1 WHAT USES IT

The issue 472 branch proof, and the hostile read of the
threaded rebuild on that branch.

=head1 EXAMPLES

One wire rebuild over three rename-back collectors and one
plain split collector performs four sibling consultations
on the per-entry shape and lists the store four times; the
pins require the threaded rebuild to list it exactly once
while every entry's hint and detail stay string-equal to
the per-entry calls'.

=cut
