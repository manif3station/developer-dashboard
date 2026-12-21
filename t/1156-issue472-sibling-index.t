use strict;
use warnings;
use Test::More;

# Issue 803: the system menu is macOS only and this file forces
# platform => 'macos' at every seat, so on Windows it judges no
# shipped Windows behaviour. It still paid uncached icacls ACL
# reads on every roots resolution (about 19 minutes, builds 1579/1586/1593),
# so Windows skips the file whole, here in BEGIN, before any
# product module loads or any fixture work runs. The logic is
# judged whole on Mac and Linux, unchanged. The named trade:
# incidental Windows path and ACL integration through this
# fixture goes with it; that ground stays with the ACL and path
# files. A skip is never a pass.
BEGIN {
    plan skip_all =>
      'issue 803: macOS-only system menu, judged whole on Mac and Linux; '
      . 'no shipped Windows behaviour here, and uncached icacls reads '
      . 'cost about 19 minutes a Windows run'
      if $^O eq 'MSWin32';
}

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
            command => "echo run >> col$i.runs; echo $marker",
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
    command => "echo run >> plain.runs; echo PLAIN_MARKER",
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
# timestamp ordering. The inherited capture stands with
# both carriers and an explicit domain - a matching
# status and a domain-and-number sidecar - and the
# premises below read both domains back through the
# tie's own readers and assert them defined and
# different, so the cross-domain comparison is the one
# the section claims to exercise (recheck comment
# 4953178219: the bare-number sidecar this section first
# staged left the capture's domain undefined, and the
# section passed even with every pair of defined
# domains treated as the same).

{
    my ( $cross_detail, $cap_seq, $rec_seq, $stamp_accepts,
        $cap_domain, $rec_domain );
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
        my $layer_key = $lpaths->_state_root_key($layer_root);
        my $cap_dir = File::Spec->catdir( $layer_col, 'a1' );
        make_path($cap_dir);
        $write->( File::Spec->catfile( $cap_dir, 'last_run' ),
            "2026-12-16T10:00:00\n" );
        $write->( File::Spec->catfile( $cap_dir, 'last_run.seq' ),
            "$layer_key:100000\n" );
        $write->(
            File::Spec->catfile( $cap_dir, 'status.json' ),
            JSON::XS->new->canonical->encode(
                {   last_run       => '2026-12-16T10:00:00',
                    capture_seq    => 100000,
                    capture_domain => $layer_key,
                }
            )
        );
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
        $rec_seq    = $lrec->{write_seq};
        $rec_domain = $lrec->{write_domain};
        $cap_seq =
          Developer::Dashboard::SystemMenu::_capture_file_sequence(
            $lcollectors, 'a1' );
        ( undef, undef, $cap_domain ) =
          Developer::Dashboard::SystemMenu::_capture_generation(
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
    ok( defined $cap_domain && defined $rec_domain
          && $cap_domain ne $rec_domain,
        'domain premise held: the capture\'s domain and '
          . 'the local record\'s domain are both defined '
          . 'and different - the comparison this section '
          . 'exercises is between two defined domains, '
          . 'not between a domain and no domain' );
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

# --- Sibling ordering takes a winner per domain ------
#
# Recheck Minor on PR 483 (comment 4953178159), staged
# as holding. The ordering comparator compares a
# same-domain pair by sequence and a cross-domain pair
# by stamps and position, and the two rules compose
# into a cycle: with equal stamps and listing order
# A, B, C - A and C in one domain at sequences 12 and
# 11, B in another - the comparator reads A before B,
# B before C, and C before A, and the sort hands back
# an order the comparator itself contradicts, so the
# capture can settle under the wrong sibling. The
# ordering takes the first eligible write within each
# domain first, then orders those winners by their
# stamps with a stable break.

{
    my $v_dir = File::Spec->catdir( ( $paths->collectors_roots )[0], 'v1' );
    make_path($v_dir);
    my $v_write = sub {
        my ( $file, $text ) = @_;
        open my $fh, '>:raw', $file or die $!;
        print {$fh} $text;
        close $fh or die $!;
    };
    $v_write->( File::Spec->catfile( $v_dir, 'last_run' ),
        "2026-12-16T09:00:00\n" );
    $v_write->( File::Spec->catfile( $v_dir, 'last_run.seq' ),
        "domX:10\n" );
    $v_write->(
        File::Spec->catfile( $v_dir, 'status.json' ),
        JSON::XS->new->canonical->encode(
            {   last_run       => '2026-12-16T09:00:00',
                capture_seq    => 10,
                capture_domain => 'domX',
            }
        )
    );
    $v_write->( File::Spec->catfile( $v_dir, 'combined' ), "V1_RUN\n" );
    $v_write->( File::Spec->catfile( $v_dir, 'stdout' ),   "V1_RUN\n" );
    $v_write->( File::Spec->catfile( $v_dir, 'stderr' ),   '' );
    my %v_rec = (
        'v1a.status' => { seq => 12, domain => 'domX' },
        'v1b.status' => { seq => 5,  domain => 'domY' },
        'v1c.status' => { seq => 11, domain => 'domX' },
    );
    my $ind_root = ( $paths->indicators_roots )[0];
    my %v_file;
    for my $name ( sort keys %v_rec ) {
        my $dir = File::Spec->catdir( $ind_root, $name );
        make_path($dir);
        $v_file{$name} = File::Spec->catfile( $dir, 'status.json' );
        $v_write->(
            $v_file{$name},
            JSON::XS->new->canonical->encode(
                {   name                 => $name,
                    collector_name       => 'v1',
                    managed_by_collector => 1,
                    status               => 'ok',
                    label                => 'V1',
                    write_seq            => $v_rec{$name}{seq},
                    write_domain         => $v_rec{$name}{domain},
                }
            )
        );
    }
    my @v_jobs = map {
        {   name    => 'v1',
            command => 'echo V1_RUN',
            cwd     => $home,
            indicator =>
              { name => $_, macmenu => 1, icon => 'V', label => 'V1' },
        }
    } sort keys %v_rec;
    $collectors->write_job( 'v1', $v_jobs[1] );
    my $v_summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => \@v_jobs },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $v_detail = sub {
        my $wire =
          Developer::Dashboard::SystemMenu->wire_items( [$v_summary] );
        my %e = map { $_->{name} => $_->{detail} } @{ $wire->[0]{menu} };
        return \%e;
    };
    my $t_base = int( time() ) - 3600;
    my $marker_file = File::Spec->catfile( $v_dir, 'last_run' );
    utime $t_base, $t_base, $marker_file or die $!;
    for my $name ( keys %v_file ) {
        utime $t_base + 60, $t_base + 60, $v_file{$name} or die $!;
    }
    my %staged = map {
        my $want = $_;
        my ($r) = grep { $_->{name} eq $want } $store->list_indicators;
        $want => $r;
    } keys %v_rec;
    my @pairs = map {
        "$_:$staged{$_}{write_seq}:$staged{$_}{write_domain}"
    } sort keys %v_rec;
    is( join( ',', @pairs ),
        'v1a.status:12:domX,v1b.status:5:domY,v1c.status:11:domX',
        'ordering premise held: the three sibling '
          . 'writes stand as staged - A and C in one '
          . 'domain at sequences 12 and 11, B in '
          . 'another, all following the capture' );
    my @mtimes = map {
        Developer::Dashboard::SystemMenu::_record_file_mtime(
            $collectors, $_ )
    } sort keys %v_rec;
    ok( $mtimes[0] == $mtimes[1] && $mtimes[1] == $mtimes[2],
        'ordering premise held: the three writes '
          . 'share one stamp, so no stamp order '
          . 'separates them' );
    utime $t_base + 30, $t_base + 30, $v_file{'v1b.status'} or die $!;
    my $control = $v_detail->();
    is( $control->{'v1b.status'}, "V1_RUN\n",
        'ordering control: with B\'s stamp earliest, '
          . 'the capture settles under B on any '
          . 'consistent ordering' );
    utime $t_base + 60, $t_base + 60, $v_file{'v1b.status'} or die $!;
    my $pinned = $v_detail->();
    is( $pinned->{'v1b.status'}, "V1_RUN\n",
        'ordering: at equal stamps the capture '
          . 'settles under B - the winner of its '
          . 'domain, ordered against the other '
          . 'domain\'s winner by the stable break - '
          . 'not under the cyclic sort\'s first name' );
    is( $pinned->{'v1c.status'}, 'No captured result yet.',
        'ordering: the capture settles under exactly '
          . 'one sibling - C, whose write the cyclic '
          . 'sort would have put first, does not take '
          . 'it' );
}

# --- The displayed capture is the validated one ------
#
# Recheck Minor on PR 483 (comment 4953178169), staged
# as holding. The payload's output is read before the
# generation check, and the two are never bound: a run
# completing between the read and the check leaves the
# check validating the new generation while the menu
# displays the previous capture's bytes under it. The
# displayed bytes bind to the validated generation:
# what the entry shows is the capture the check
# judged, or the entry withholds.

{
    my $job_d1a = {
        name    => 'd1',
        command => 'echo D1A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'd1a.status', macmenu => 1, icon => 'D', label => 'D1' },
    };
    my $job_d1b = {
        name    => 'd1',
        command => 'echo D1B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'd1b.status', macmenu => 1, icon => 'D', label => 'D1' },
    };
    $store->sync_collectors( [ $job_d1a, $job_d1b ] );
    $collectors->write_job( 'd1', $job_d1a );
    $runner->run_once($job_d1a);
    $collectors->write_job( 'd1', $job_d1b );
    $runner->run_once($job_d1b);
    $collectors->write_job( 'd1', $job_d1a );
    my $d_summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [ $job_d1a, $job_d1b ] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $d_fired = 0;
    my $orig_cg = \&Developer::Dashboard::SystemMenu::_capture_generation;
    my $d_wire;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::_capture_generation = sub {
            my ( $collector, $filing ) = @_;
            if ( !$d_fired && $filing eq 'd1' ) {
                $d_fired = 1;
                $runner->run_once($job_d1a);
            }
            return $orig_cg->(@_);
        };
        $d_wire =
          Developer::Dashboard::SystemMenu->wire_items( [$d_summary] );
    }
    my ($d_entry) =
      grep { $_->{name} eq 'd1a.status' } @{ $d_wire->[0]{menu} };
    my $d_standing = $collectors->read_output('d1');
    ok( $d_fired && $d_standing->{combined} eq "D1A_RUN\n",
        'display premise held: a new run under A '
          . 'completed between the filed read and the '
          . 'generation check, and its capture stands' );
    is( $d_entry->{detail}, "D1A_RUN\n",
        'display: the entry shows the capture the '
          . 'check validated - A\'s new run - not the '
          . 'previous capture\'s bytes read before it' );
}

# --- The displayed capture, second interleave --------
#
# The display section's completion, ruled after the
# first hostile read of the recheck implementation:
# the settle-time re-read the correction added closes
# the window above but opens the mirror one - a run
# completing between the generation check and the
# re-read leaves the entry displaying the newer run's
# bytes under the generation the check validated,
# because the re-read takes whatever stands and
# compares nothing. The re-read validates against
# the generation the check judged - the same state
# and sequence, or the marker the check validated -
# and withholds on a mismatch, as a torn generation
# withholds.

{
    my $job_e1a = {
        name    => 'e1',
        command => 'echo E1A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'e1a.status', macmenu => 1, icon => 'E', label => 'E1' },
    };
    my $job_e1b = {
        name    => 'e1',
        command => 'echo E1B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'e1b.status', macmenu => 1, icon => 'E', label => 'E1' },
    };
    $store->sync_collectors( [ $job_e1a, $job_e1b ] );
    $collectors->write_job( 'e1', $job_e1b );
    $runner->run_once($job_e1b);
    $collectors->write_job( 'e1', $job_e1a );
    $runner->run_once($job_e1a);
    my $e_summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [ $job_e1a, $job_e1b ] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $e_detail_a = sub {
        my ($wire) = @_;
        my ($e) =
          grep { $_->{name} eq 'e1a.status' } @{ $wire->[0]{menu} };
        return $e->{detail};
    };
    my $e_control =
      Developer::Dashboard::SystemMenu->wire_items( [$e_summary] );
    is( $e_detail_a->($e_control), "E1A_RUN\n",
        'display, second interleave, control: with '
          . 'no run inside the rebuild, A\'s entry '
          . 'settles its own capture' );
    my $e_checked = 0;
    my $e_fired   = 0;
    my $orig_cg2 = \&Developer::Dashboard::SystemMenu::_capture_generation;
    my $orig_ro  = \&Developer::Dashboard::Collector::read_output;
    my $e_wire;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::_capture_generation = sub {
            my @result = $orig_cg2->(@_);
            $e_checked = 1;
            return @result;
        };
        local *Developer::Dashboard::Collector::read_output = sub {
            my ( $self, $name ) = @_;
            if ( $name eq 'e1' && $e_checked && !$e_fired ) {
                $e_fired = 1;
                $collectors->write_job( 'e1', $job_e1b );
                $runner->run_once($job_e1b);
            }
            return $orig_ro->(@_);
        };
        $e_wire =
          Developer::Dashboard::SystemMenu->wire_items( [$e_summary] );
    }
    my $e_standing = $collectors->read_output('e1');
    ok( $e_fired && $e_standing->{combined} eq "E1B_RUN\n",
        'display, second interleave, premise held: '
          . 'a run under B completed between the '
          . 'generation check and the settle-time '
          . 're-read, and its capture stands' );
    is( $e_detail_a->($e_wire), 'No captured result yet.',
        'display, second interleave: the entry '
          . 'withholds - the re-read\'s capture is '
          . 'not the generation the check validated, '
          . 'so B\'s bytes are not displayed under '
          . 'A\'s judgement' );
}

# --- Index freshness is judged in one stamp space ----
#
# Recheck Minor on PR 483 (comment 4953178180), staged
# as holding on the narrowed construction. The build
# stamp is a high-resolution float while the capture's
# stamp is read as a whole second, so a capture
# landing after the refresh, inside the build's
# second, fails the newer-than-index check and is
# judged on the stale list. A candidate already in
# the list is rescued by the revalidation's live
# re-read; the exposure is a sibling record written
# new inside the rebuild, absent from the refreshed
# list. The freshness comparison judges in one space,
# so a capture from the build's own second is not
# read as older than the index. The premise asserts
# what the pin needs, in the gate's own terms: the
# two builds are counted, and the capture's whole
# second is not older than the refreshed build's
# second, both read back from the artefacts - the
# marker's stamp and the index's build stamp - not
# from the wall clock around the whole call. An
# earlier form of this premise held the whole
# rebuild inside one second; that form stands
# retired, because the staging's own wire call
# exceeds the window on the Windows leg - measured
# at 370 to 780 milliseconds in a minimal world on
# a fast disk, the injection inside it alone 100
# to 130 - so containment there is a promise the
# staging cannot keep: build 930 straddled once,
# and build 933 straddled on all eight retries of
# a retry-hardened staging, while the judgement
# itself passed on both. The control block after
# this one stages a capture standing older than
# the refreshed build's second and shows the
# premise's predicate false on it, so the narrowed
# premise remains a judgement, not a weakening.

{
    my $job_r7a = {
        name    => 'r7',
        command => 'echo R7B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'r7a.status', macmenu => 1, icon => 'R', label => 'R7' },
    };
    my $job_r7b = {
        name    => 'r7',
        command => 'echo R7B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'r7b.status', macmenu => 1, icon => 'R', label => 'R7' },
    };
    $store->sync_collectors( [ $job_r7a, $job_r7b ] );
    for my $rec ( 'r7a.status', 'r7b.status' ) {
        my ($r) = grep { $_->{name} eq $rec } $store->list_indicators;
        $store->set_indicator( $rec, %{$r}, status => 'ok' );
    }
    my @r_inds = $store->list_indicators;
    my %r_by = map { $_->{name} => $_ } @r_inds;
    my $r_summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [ $job_r7a, $job_r7b ] },
        indicators => [ $r_by{'r7a.status'}, $r_by{'r7b.status'} ],
        platform   => 'macos',
    )->[0];
    for my $root ( $paths->indicators_roots ) {
        my $f = File::Spec->catfile( $root, 'r7b.status', 'status.json' );
        unlink $f if -e $f;
    }
    $collectors->write_job( 'r7', $job_r7a );
    $collectors->write_result( 'r7',
        exit_code => 0, stdout => "R7A_RUN\n", stderr => '' );
    my ($r_marker);
    for my $root ( $paths->collectors_roots ) {
        my $m = File::Spec->catfile( $root, 'r7', 'last_run' );
        $r_marker = $m if -e $m;
    }
    my $orig_ib = \&Developer::Dashboard::SystemMenu::_index_build;
    my $r_builds        = 0;
    my $r_build_second;
    my $r_wire;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::_index_build = sub {
            my ( $collector, $index ) = @_;
            my $result = $orig_ib->(@_);
            $r_builds++;
            if ( $r_builds == 2 ) {
                $r_build_second = int( $index->{build_time} );
                $collectors->write_job( 'r7', $job_r7b );
                $collectors->write_result( 'r7',
                    exit_code => 0, stdout => "R7B_RUN\n", stderr => '' );
                $store->set_indicator( 'r7b.status',
                    name                 => 'r7b.status',
                    collector_name       => 'r7',
                    managed_by_collector => 1,
                    status               => 'ok',
                    label                => 'R7' );
                utime $r_build_second, $r_build_second, $r_marker
                  or die $!;
            }
            return $result;
        };
        $r_wire =
          Developer::Dashboard::SystemMenu->wire_items( [$r_summary] );
    }
    my $r_capture_second = ( stat $r_marker )[9];
    my %r_entry = map { $_->{name} => $_ } @{ $r_wire->[0]{menu} };
    ok( $r_builds == 2
          && defined $r_build_second
          && defined $r_capture_second
          && $r_capture_second >= $r_build_second,
        'freshness premise held: the refresh was '
          . 'spent by the first entry (two builds), '
          . 'and the capture\'s whole second, read '
          . 'back from its marker, is not older than '
          . 'the refreshed build\'s second, read '
          . 'back from the index' );
    is( $r_entry{'r7b.status'}{detail}, "R7B_RUN\n",
        'freshness: the entry settles the capture '
          . 'that landed inside the rebuild - a '
          . 'capture from the build\'s own second is '
          . 'not judged on the stale list' );
    my $r_wire2 =
      Developer::Dashboard::SystemMenu->wire_items( [$r_summary] );
    my %r_entry2 = map { $_->{name} => $_ } @{ $r_wire2->[0]{menu} };
    is( $r_entry2{'r7b.status'}{detail}, "R7B_RUN\n",
        'freshness control: a fresh rebuild settles '
          . 'the same capture' );
}

# --- The freshness premise's failing control ---------
#
# The same staging with one change: the capture
# injected after the refresh is set back to two
# seconds before the refreshed build's second, so
# the capture stands older than the build. The
# premise's predicate - two builds, and the
# capture's whole second not older than the build's
# - must read false on this world, and the entry
# withholds: the gate does not open for a capture
# that predates the refreshed build. A premise that
# cannot fail on the world it excludes is a
# weakening, not a judgement.

{
    my $job_r8a = {
        name    => 'r8',
        command => 'echo R8B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'r8a.status', macmenu => 1, icon => 'R', label => 'R8' },
    };
    my $job_r8b = {
        name    => 'r8',
        command => 'echo R8B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'r8b.status', macmenu => 1, icon => 'R', label => 'R8' },
    };
    $store->sync_collectors( [ $job_r8a, $job_r8b ] );
    for my $rec ( 'r8a.status', 'r8b.status' ) {
        my ($r) = grep { $_->{name} eq $rec } $store->list_indicators;
        $store->set_indicator( $rec, %{$r}, status => 'ok' );
    }
    my @s_inds = $store->list_indicators;
    my %s_by = map { $_->{name} => $_ } @s_inds;
    my $s_summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [ $job_r8a, $job_r8b ] },
        indicators => [ $s_by{'r8a.status'}, $s_by{'r8b.status'} ],
        platform   => 'macos',
    )->[0];
    for my $root ( $paths->indicators_roots ) {
        my $f = File::Spec->catfile( $root, 'r8b.status', 'status.json' );
        unlink $f if -e $f;
    }
    $collectors->write_job( 'r8', $job_r8a );
    $collectors->write_result( 'r8',
        exit_code => 0, stdout => "R8A_RUN\n", stderr => '' );
    my ($s_marker);
    for my $root ( $paths->collectors_roots ) {
        my $m = File::Spec->catfile( $root, 'r8', 'last_run' );
        $s_marker = $m if -e $m;
    }
    my $orig_ib2 = \&Developer::Dashboard::SystemMenu::_index_build;
    my $s_builds       = 0;
    my $s_build_second;
    my $s_wire;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::_index_build = sub {
            my ( $collector, $index ) = @_;
            my $result = $orig_ib2->(@_);
            $s_builds++;
            if ( $s_builds == 2 ) {
                $s_build_second = int( $index->{build_time} );
                $collectors->write_job( 'r8', $job_r8b );
                $collectors->write_result( 'r8',
                    exit_code => 0, stdout => "R8B_RUN\n", stderr => '' );
                $store->set_indicator( 'r8b.status',
                    name                 => 'r8b.status',
                    collector_name       => 'r8',
                    managed_by_collector => 1,
                    status               => 'ok',
                    label                => 'R8' );
                my $older = $s_build_second - 2;
                utime $older, $older, $s_marker or die $!;
            }
            return $result;
        };
        $s_wire =
          Developer::Dashboard::SystemMenu->wire_items( [$s_summary] );
    }
    my $s_capture_second = ( stat $s_marker )[9];
    my $s_predicate =
      $s_builds == 2
      && defined $s_build_second
      && defined $s_capture_second
      && $s_capture_second >= $s_build_second;
    ok( !$s_predicate,
        'freshness premise control: with the '
          . 'capture standing two seconds older than '
          . 'the refreshed build, the premise\'s '
          . 'predicate reads false - the narrowed '
          . 'premise can still fail' );
    my %s_entry = map { $_->{name} => $_ } @{ $s_wire->[0]{menu} };
    is( $s_entry{'r8b.status'}{detail}, 'No captured result yet.',
        'freshness premise control: the entry '
          . 'withholds - the gate does not open for '
          . 'a capture older than the refreshed '
          . 'build\'s second' );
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

# --- Membership that lands after the build -----------
#
# Recheck Minor on PR 483 (comment 4955693483), staged
# as holding. The refresh fires only on empty
# evidence and the freshness gate only on the
# capture's stamp, so a sibling record written new
# after the build - the capture's true owner - is
# invisible to the judgement when the snapshot's
# evidence is nonempty: the revalidation re-reads
# candidates already in the list and cannot add it,
# while a re-persisted sibling in the list follows
# the capture and takes it. The capture stands
# still; the membership moved. The entry resolves
# as the live judgement resolves: it withholds.

{
    my $job_m2a = {
        name    => 'm2',
        command => 'echo M2A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'm2a.status', macmenu => 1, icon => 'M', label => 'M2' },
    };
    my $job_m2b = {
        name    => 'm2',
        command => 'echo M2B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'm2b.status', macmenu => 1, icon => 'M', label => 'M2' },
    };
    $store->sync_collectors( [ $job_m2a, $job_m2b ] );
    my ($m2_a0) =
      grep { $_->{name} eq 'm2a.status' } $store->list_indicators;
    $store->set_indicator( 'm2a.status', %{$m2_a0}, status => 'ok' );
    $collectors->write_job( 'm2', $job_m2b );
    $runner->run_once($job_m2b);
    my ($m2_b_saved) =
      grep { $_->{name} eq 'm2b.status' } $store->list_indicators;
    for my $root ( $paths->indicators_roots ) {
        my $f = File::Spec->catfile( $root, 'm2b.status', 'status.json' );
        unlink $f if -e $f;
    }
    $collectors->write_job( 'm2', $job_m2a );
    my $m2_summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [ $job_m2a, $job_m2b ] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $m2_builds = 0;
    my $orig_ib3 = \&Developer::Dashboard::SystemMenu::_index_build;
    my $m2_wire;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::_index_build = sub {
            my @result = $orig_ib3->(@_);
            $m2_builds++;
            if ( $m2_builds == 1 ) {
                $store->set_indicator( 'm2b.status', %{$m2_b_saved} );
                my ($a) =
                  grep { $_->{name} eq 'm2a.status' }
                  $store->list_indicators;
                $store->set_indicator( 'm2a.status', %{$a} );
            }
            return @result;
        };
        $m2_wire =
          Developer::Dashboard::SystemMenu->wire_items( [$m2_summary] );
    }
    my ( undef, $m2_capture_seq ) =
      Developer::Dashboard::SystemMenu::_capture_generation( $collectors,
        'm2' );
    my %m2_seq =
      map { $_->{name} => $_->{write_seq} } $store->list_indicators;
    ok( $m2_capture_seq < $m2_seq{'m2b.status'}
          && $m2_seq{'m2b.status'} < $m2_seq{'m2a.status'},
        'membership premise held: the owner\'s '
          . 'record and the sibling\'s re-persist '
          . 'landed after the build, in that order, '
          . 'both following the capture' );
    my %m2_entry = map { $_->{name} => $_ } @{ $m2_wire->[0]{menu} };
    is( $m2_entry{'m2a.status'}{detail}, 'No captured result yet.',
        'membership: the entry withholds - the '
          . 'owner\'s record, landed after the build, '
          . 'precedes the re-persisted sibling in '
          . 'live membership, so the capture is not '
          . 'the sibling\'s to display' );
    my $m2_summary2 = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [ $job_m2a, $job_m2b ] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $m2_fresh =
      Developer::Dashboard::SystemMenu->wire_items( [$m2_summary2] );
    my %m2_entry2 = map { $_->{name} => $_ } @{ $m2_fresh->[0]{menu} };
    is( $m2_entry2{'m2a.status'}{detail}, 'No captured result yet.',
        'membership control: a fresh rebuild '
          . 'withholds the same entry' );
}

# --- A failed settle-time re-read withholds ----------
#
# Recheck Minor on PR 483 (comment 4955693496), staged
# as holding. The settle-time re-read is validated
# only when it returns a capture; when it fails,
# validation is skipped and the earlier read stands -
# the read taken before the generation check, which
# can belong to an earlier generation than the one
# judged. Where a generation was judged, a failed
# re-read withholds, as a mismatched one does.

{
    my $job_m3a = {
        name    => 'm3',
        command => 'echo M3A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'm3a.status', macmenu => 1, icon => 'M', label => 'M3' },
    };
    my $job_m3b = {
        name    => 'm3',
        command => 'echo M3B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'm3b.status', macmenu => 1, icon => 'M', label => 'M3' },
    };
    $store->sync_collectors( [ $job_m3a, $job_m3b ] );
    $collectors->write_job( 'm3', $job_m3a );
    $runner->run_once($job_m3a);
    $collectors->write_job( 'm3', $job_m3b );
    $runner->run_once($job_m3b);
    $collectors->write_job( 'm3', $job_m3a );
    my $m3_summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [ $job_m3a, $job_m3b ] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $m3_checked = 0;
    my $m3_died    = 0;
    my $orig_cg3 = \&Developer::Dashboard::SystemMenu::_capture_generation;
    my $orig_ro3 = \&Developer::Dashboard::Collector::read_output;
    my $m3_wire;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::_capture_generation = sub {
            if ( !$m3_checked ) {
                $collectors->write_job( 'm3', $job_m3a );
                $runner->run_once($job_m3a);
                my @result = $orig_cg3->(@_);
                $m3_checked = 1;
                return @result;
            }
            return $orig_cg3->(@_);
        };
        local *Developer::Dashboard::Collector::read_output = sub {
            my ( $self, $name ) = @_;
            if ( $name eq 'm3' && $m3_checked && !$m3_died ) {
                $m3_died = 1;
                die "staged re-read failure\n";
            }
            return $orig_ro3->(@_);
        };
        $m3_wire =
          Developer::Dashboard::SystemMenu->wire_items( [$m3_summary] );
    }
    my $m3_standing = $collectors->read_output('m3');
    ok( $m3_died && $m3_standing->{combined} eq "M3A_RUN\n",
        'failed re-read, premise held: the '
          . 'settle-time re-read died after the check '
          . 'judged the new run under A, whose '
          . 'capture stands' );
    my %m3_entry = map { $_->{name} => $_ } @{ $m3_wire->[0]{menu} };
    is( $m3_entry{'m3a.status'}{detail}, 'No captured result yet.',
        'failed re-read: the entry withholds - a '
          . 'generation was judged, so the earlier '
          . 'read\'s bytes do not stand in for the '
          . 're-read that failed' );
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

# --- The tie judges against the judged capture's stamp -
#
# Recheck Minor on PR 483 (comment 4956778441), staged
# as holding. The capture's stamp is read before the
# generation check runs, so a capture landing between
# the filed read and the check is judged as a
# generation against its predecessor's stamp: a
# cross-domain record stamped between the two captures
# qualifies against the old stamp where the new stamp
# excludes it, and takes the new capture for the wrong
# entry. The settle-time re-read cannot catch it - the
# generation it validates is the new capture's own,
# consistent throughout; only the stamp the evidence
# compared against was the predecessor's. The entry's
# record and the candidate stand in a layer's counter
# domain, stamped base+20 and base+40; the captures
# stand locally, stamped base+10 and, landing inside
# the check, base+30.

{
    my ( $s1_staged_detail, $s1_control_detail, $s1_cap_stamp,
        $s1_rec_stamps );
    {
        my $layer_root = File::Spec->catdir( $home, 's1-layer' );
        make_path( File::Spec->catdir( $layer_root, '.developer-dashboard' ) );
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = $layer_root;
        my $xpaths = Developer::Dashboard::PathRegistry->new;
        my $xfiles =
          Developer::Dashboard::FileRegistry->new( paths => $xpaths );
        my $xstore = Developer::Dashboard::IndicatorStore->new(
            files => $xfiles, paths => $xpaths );
        my $xcollectors = Developer::Dashboard::Collector->new(
            files => $xfiles, paths => $xpaths );
        my $xrunner = Developer::Dashboard::CollectorRunner->new(
            collectors => $xcollectors,
            files      => $xfiles,
            indicators => $xstore,
            paths      => $xpaths,
        );
        my ( undef, $layer_ind ) = $xpaths->indicators_roots;
        my ($local_col) = $xpaths->collectors_roots;
        my $layer_key = $xpaths->_state_root_key($layer_root);
        my $job_s1_config = {
            name    => 's1',
            command => 'echo S1_CONFIG',
            cwd     => $home,
            indicator => {
                name    => 's1a.status',
                macmenu => 1,
                icon    => 'S',
                label   => 'S1',
            },
        };
        my $job_s1_run1 = {
            name    => 's1',
            command => 'echo S1_OLD_RUN',
            cwd     => $home,
            indicator => {
                name    => 's1c.status',
                macmenu => 1,
                icon    => 'S',
                label   => 'S1',
            },
        };
        my $job_s1_run2 = {
            name    => 's1',
            command => 'echo S1_NEW_RUN',
            cwd     => $home,
            indicator => {
                name    => 's1c.status',
                macmenu => 1,
                icon    => 'S',
                label   => 'S1',
            },
        };
        $xstore->sync_collectors( [$job_s1_run1] );
        $xcollectors->write_job( 's1', $job_s1_config );
        my $write = sub {
            my ( $file, $text ) = @_;
            open my $fh, '>:raw', $file or die $!;
            print {$fh} $text;
            close $fh or die $!;
        };
        my $s1_base = int( time() ) - 1000;
        my $stage_rec = sub {
            my ( $name, $seq, $stamp ) = @_;
            my $dir = File::Spec->catdir( $layer_ind, $name );
            make_path($dir);
            my $file = File::Spec->catfile( $dir, 'status.json' );
            $write->(
                $file,
                JSON::XS->new->canonical->encode(
                    {   name                 => $name,
                        collector_name       => 's1',
                        managed_by_collector => 1,
                        status               => 'ok',
                        label                => 'S1',
                        write_seq            => $seq,
                        write_domain         => $layer_key,
                    }
                )
            );
            utime $stamp, $stamp, $file;
        };
        $stage_rec->( 's1a.status', 5, $s1_base + 20 );
        $stage_rec->( 's1b.status', 6, $s1_base + 40 );
        $xrunner->run_once($job_s1_run1);
        my $s1_marker =
          File::Spec->catfile( $local_col, 's1', 'last_run' );
        utime $s1_base + 10, $s1_base + 10, $s1_marker;
        $s1_cap_stamp =
          Developer::Dashboard::SystemMenu::_capture_file_mtime(
            $xcollectors, 's1' );
        $s1_rec_stamps = [
            map {
                Developer::Dashboard::SystemMenu::_record_file_mtime(
                    $xcollectors, $_ )
            } ( 's1a.status', 's1b.status' )
        ];
        my $s1_summary = sub {
            $xcollectors->write_job( 's1', $job_s1_config );
            return Developer::Dashboard::SystemMenu->items_for_platform(
                config     => { collectors => [$job_s1_config] },
                indicators => [ $xstore->list_indicators ],
                platform   => 'macos',
            )->[0];
        };
        my $orig_cg1 = \&Developer::Dashboard::SystemMenu::_capture_generation;
        my $s1_landed = 0;
        my $s1_wire;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::SystemMenu::_capture_generation =
              sub {
                if ( !$s1_landed ) {
                    $s1_landed = 1;
                    $xrunner->run_once($job_s1_run2);
                    utime $s1_base + 30, $s1_base + 30, $s1_marker;
                }
                return $orig_cg1->(@_);
              };
            $s1_wire = Developer::Dashboard::SystemMenu->wire_items(
                [ $s1_summary->() ] );
        }
        my %s1_entry = map { $_->{name} => $_ } @{ $s1_wire->[0]{menu} };
        $s1_staged_detail = $s1_entry{'s1a.status'}{detail};
        my $s1_wire2 = Developer::Dashboard::SystemMenu->wire_items(
            [ $s1_summary->() ] );
        my %s1_entry2 = map { $_->{name} => $_ } @{ $s1_wire2->[0]{menu} };
        $s1_control_detail = $s1_entry2{'s1a.status'}{detail};
    }
    is( $s1_cap_stamp, $s1_rec_stamps->[0] - 10,
        'stale stamp, premise held: the first capture\'s '
          . 'stamp, read back through the tie\'s own '
          . 'reader, stands ten seconds before the '
          . 'entry record\'s stamp' );
    is( $s1_rec_stamps->[1] - $s1_rec_stamps->[0], 20,
        'stale stamp, premise held: the candidate '
          . 'record\'s stamp stands twenty seconds after '
          . 'the entry record\'s - the second capture, '
          . 'stamped between them, excludes the entry '
          . 'record and admits the candidate' );
    is( $s1_staged_detail, 'No captured result yet.',
        'stale stamp: the entry withholds - the '
          . 'capture that landed inside the check is '
          . 'judged against its own stamp, not its '
          . 'predecessor\'s' );
    is( $s1_control_detail, 'No captured result yet.',
        'stale stamp, control: with the second capture '
          . 'standing from the start, the entry '
          . 'withholds identically' );
}

# --- The tie's evidence closure is released -----------
#
# Recheck Minor on PR 483 (comment 4956778452), staged
# as holding. The membership restart made the evidence
# closure self-referential - it is assigned to a
# variable it captures - so each rebuild that reaches
# the tie leaves one closure and its captured lexicals
# unreclaimed until global destruction, and a
# long-lived menu poller grows without bound (about
# 5.8 KB per tie-reaching rebuild, measured over 3,000
# rebuilds in the investigation). The pin rides a
# sentinel: a collector used for one tie-reaching
# payload call and then dropped by the test must be
# destroyed once the call returns - the leaked closure
# is the only thing that could still hold it.

{
    package T1156SentinelCollector;
    our @ISA = ('Developer::Dashboard::Collector');
    our $DESTROYED = 0;
    sub DESTROY { $DESTROYED++ }
}

{
    my $job_z1a = {
        name    => 'z1',
        command => 'echo Z1A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'z1a.status', macmenu => 1, icon => 'Z', label => 'Z1' },
    };
    my $job_z1b = {
        name    => 'z1',
        command => 'echo Z1B_RUN',
        cwd     => $home,
        indicator =>
          { name => 'z1b.status', macmenu => 1, icon => 'Z', label => 'Z1' },
    };
    $store->sync_collectors( [ $job_z1a, $job_z1b ] );
    $collectors->write_job( 'z1', $job_z1a );
    $runner->run_once($job_z1a);
    $collectors->write_job( 'z1', $job_z1b );
    $runner->run_once($job_z1b);
    $collectors->write_job( 'z1', $job_z1a );
    my $sentinel = Developer::Dashboard::Collector->new(
        files => $files,
        paths => $paths,
    );
    bless $sentinel, 'T1156SentinelCollector';
    my ( undef, $z1_detail ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        { name => 'z1a.status' }, $sentinel );
    is( $z1_detail, 'No captured result yet.',
        'closure release, premise held: the sentinel\'s '
          . 'payload call reached the tie and withheld '
          . 'the sibling\'s capture' );
    undef $sentinel;
    ok( $T1156SentinelCollector::DESTROYED >= 1,
        'closure release: the collector a tie-reaching '
          . 'call used is destroyed when the test drops '
          . 'it - no closure the call created still '
          . 'holds it' );
}

# --- A terminal allocation failure keeps its capture ---
#
# Recheck Minor on PR 483 (comment 4959935677), staged
# as holding. The running indicator takes sequence N,
# the capture commits at a later sequence, and a
# terminal allocation failure leaves the ok record
# carrying N. Same-domain sequence evidence therefore
# rejects the record and the completed split-name
# capture stays invisible after the counter reopens.
# Ryan's ruling: the terminal write carries the
# completed capture's exact identity - sequence,
# domain and marker - and only that exact generation
# is confirmed by it. The standing write sequence is
# never treated as a new write.

{
    my $job_n1_first = {
        name    => 'n1',
        command => 'echo N1_FIRST',
        cwd     => $home,
        indicator =>
          { name => 'n1.status', macmenu => 1, icon => 'N', label => 'N1' },
    };
    my $job_n1_second = {
        %{$job_n1_first},
        command => 'echo N1_SECOND',
    };
    $store->sync_collectors( [$job_n1_first] );
    $collectors->write_job( 'n1', $job_n1_first );
    $runner->run_once($job_n1_first);
    my $n1_detail = sub {
        my ($job) = @_;
        my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
            config     => { collectors => [$job] },
            indicators => [ $store->list_indicators ],
            platform   => 'macos',
        )->[0];
        my $wire =
          Developer::Dashboard::SystemMenu->wire_items( [$summary] );
        my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
        return $entry{'n1.status'}{detail};
    };
    is( $n1_detail->($job_n1_first), "N1_FIRST\n",
        'terminal identity, control: the clean split-name '
          . 'capture displays before the counter failure' );
    $collectors->write_job( 'n1', $job_n1_second );
    my $n1_lock =
      File::Spec->catfile( $paths->state_root, 'write-sequence.lock' );
    my $orig_wr_n1 = \&Developer::Dashboard::Collector::write_result;
    my $n1_raised;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Collector::write_result = sub {
            my $result = $orig_wr_n1->(@_);
            unlink $n1_lock;
            make_path($n1_lock);
            return $result;
        };
        $n1_raised = eval { $runner->run_once($job_n1_second); 1 } ? 0 : 1;
    }
    remove_tree($n1_lock);
    my ($n1_rec) =
      grep { $_->{name} eq 'n1.status' } $store->list_indicators;
    my $n1_status = $collectors->read_status('n1');
    ok( !$n1_raised
          && $n1_rec->{status} eq 'ok'
          && $n1_rec->{write_seq} < $n1_status->{capture_seq}
          && $n1_rec->{write_domain} eq $n1_status->{capture_domain},
        'terminal identity, premise held: the run '
          . 'completed and the ok record retains a '
          . 'same-domain sequence below the capture' );
    is( $n1_detail->($job_n1_second), "N1_SECOND\n",
        'terminal identity: the completed capture '
          . 'displays after the counter reopens, '
          . 'confirmed by its exact terminal identity' );

    my $n1_dir =
      File::Spec->catdir( ( $paths->collectors_roots )[0], 'n1' );
    my $n1_put = sub {
        my ( $file, $text ) = @_;
        open my $fh, '>:raw', $file or die "Unable to stage $file: $!";
        print {$fh} $text;
        close $fh or die "Unable to close $file: $!";
    };
    my $n1_seq    = $n1_status->{capture_seq};
    my $n1_domain = $n1_status->{capture_domain};
    my $n1_marker = $n1_status->{last_run};
    my $n1_mtime  = int(
        Developer::Dashboard::SystemMenu::_capture_file_mtime(
            $collectors, 'n1' ) );
    my $n1_stage_capture = sub {
        my (%value) = @_;
        my $status = $collectors->read_status('n1');
        $status->{capture_seq}    = $value{seq};
        $status->{capture_domain} = $value{domain};
        $status->{last_run}       = $value{marker};
        $n1_put->( File::Spec->catfile( $n1_dir, 'status.json' ),
            JSON::XS->new->canonical->encode($status) );
        $n1_put->( File::Spec->catfile( $n1_dir, 'last_run' ),
            $value{marker} . "\n" );
        $n1_put->( File::Spec->catfile( $n1_dir, 'last_run.seq' ),
            $value{domain} . ':' . $value{seq} . "\n" );
        $n1_put->( File::Spec->catfile( $n1_dir, 'combined' ),
            $value{output} );
        $n1_put->( File::Spec->catfile( $n1_dir, 'stdout' ),
            $value{output} );
        utime $n1_mtime, $n1_mtime,
          File::Spec->catfile( $n1_dir, 'last_run' );
    };
    $n1_stage_capture->(
        seq    => $n1_seq,
        domain => $n1_domain,
        marker => '2000-01-01T00:00:01+0000',
        output => "N1_MARKER_MISMATCH\n",
    );
    is( $n1_detail->($job_n1_second), 'No captured result yet.',
        'terminal identity: the same sequence and '
          . 'domain with a different marker is not '
          . 'the identified capture' );
    $n1_stage_capture->(
        seq    => $n1_seq + 10,
        domain => $n1_domain,
        marker => $n1_marker,
        output => "N1_SEQUENCE_MISMATCH\n",
    );
    is( $n1_detail->($job_n1_second), 'No captured result yet.',
        'terminal identity: the same domain and '
          . 'marker with a different sequence is not '
          . 'the identified capture' );
    my $n1_record_file = File::Spec->catfile(
        ( $paths->indicators_roots )[0], 'n1.status', 'status.json' );
    utime $n1_mtime - 10, $n1_mtime - 10, $n1_record_file;
    $n1_stage_capture->(
        seq    => $n1_seq,
        domain => 'other-domain',
        marker => $n1_marker,
        output => "N1_DOMAIN_MISMATCH\n",
    );
    is( $n1_detail->($job_n1_second), 'No captured result yet.',
        'terminal identity: the same sequence and '
          . 'marker in a different domain is not the '
          . 'identified capture' );
}

# --- Empty cached evidence takes a live lookup --------
#
# Recheck Minor on PR 483 (comment 4959935688), staged
# as holding. After the shared refresh is spent, a
# cached candidate disappearing before revalidation
# leaves no writes and returns not judged. An old
# capture blocks the freshness fallback, so ownership
# is skipped and a sibling capture can display. Empty
# listed evidence must consult live membership: live
# evidence may reject or confirm the entry, and no
# live evidence withholds.

{
    my $job_n2 = {
        name    => 'n2',
        command => 'echo N2_RUN',
        cwd     => $home,
        indicator =>
          { name => 'n2.status', macmenu => 1, icon => 'N', label => 'N2' },
    };
    my $job_n3a = {
        name    => 'n3',
        command => 'echo N3_A_RUN',
        cwd     => $home,
        indicator => {
            name => 'n3a.status', macmenu => 1, icon => 'N', label => 'N3'
        },
    };
    my $job_n3b = {
        %{$job_n3a},
        command   => 'echo N3_B_RUN',
        indicator => {
            name => 'n3b.status', macmenu => 1, icon => 'N', label => 'N3'
        },
    };
    my $job_n6 = {
        name    => 'n6',
        command => 'echo N6_RUN',
        cwd     => $home,
        indicator =>
          { name => 'n6.status', macmenu => 1, icon => 'N', label => 'N6' },
    };
    $store->sync_collectors( [ $job_n2, $job_n3a, $job_n3b, $job_n6 ] );
    $collectors->write_job( 'n2', $job_n2 );
    $runner->run_once($job_n2);
    $collectors->write_job( 'n3', $job_n3a );
    $runner->run_once($job_n3a);
    $collectors->write_job( 'n3', $job_n3b );
    $runner->run_once($job_n3b);
    $collectors->write_job( 'n3', $job_n3a );
    $collectors->write_job( 'n6', $job_n6 );
    $runner->run_once($job_n6);
    my $n3_ind = ( $paths->indicators_roots )[0];
    my %n3_file = map {
        $_ => File::Spec->catfile( $n3_ind, $_, 'status.json' )
    } ( 'n3a.status', 'n3b.status', 'n6.status' );
    my $n3_slurp = sub {
        my ($file) = @_;
        open my $fh, '<:raw', $file or die "Unable to read $file: $!";
        local $/;
        my $bytes = <$fh>;
        close $fh;
        return $bytes;
    };
    my $n3_put = sub {
        my ( $file, $bytes ) = @_;
        open my $fh, '>:raw', $file or die "Unable to stage $file: $!";
        print {$fh} $bytes;
        close $fh or die "Unable to close $file: $!";
    };
    my %n3_bytes =
      map { $_ => $n3_slurp->( $n3_file{$_} ) } keys %n3_file;
    my ($n3_a_rec) =
      grep { $_->{name} eq 'n3a.status' } $store->list_indicators;
    my ($n3_b_rec) =
      grep { $_->{name} eq 'n3b.status' } $store->list_indicators;
    my $n3_status = $collectors->read_status('n3');
    my $n3_col    = ( $paths->collectors_roots )[0];
    my $n3_now    = time();
    utime $n3_now + 3600, $n3_now + 3600,
      File::Spec->catfile( $n3_col, 'n2', 'last_run' );
    utime $n3_now - 1000, $n3_now - 1000,
      File::Spec->catfile( $n3_col, 'n3', 'last_run' );
    utime $n3_now - 1000, $n3_now - 1000,
      File::Spec->catfile( $n3_col, 'n6', 'last_run' );
    my $n3_wire = sub {
        my ( $jobs, $on_refresh, $on_generation ) = @_;
        my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
            config     => { collectors => $jobs },
            indicators => [ $store->list_indicators ],
            platform   => 'macos',
        )->[0];
        my $builds = 0;
        my $orig_build =
          \&Developer::Dashboard::SystemMenu::_index_build;
        my $orig_gen =
          \&Developer::Dashboard::SystemMenu::_capture_generation;
        my $wire;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::SystemMenu::_index_build = sub {
                my $result = $orig_build->(@_);
                $builds++;
                $on_refresh->() if $builds == 2 && $on_refresh;
                return $result;
            };
            local *Developer::Dashboard::SystemMenu::_capture_generation =
              sub {
                $on_generation->( $_[1] ) if $on_generation;
                return $orig_gen->(@_);
              };
            $wire =
              Developer::Dashboard::SystemMenu->wire_items( [$summary] );
        }
        my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
        return ( \%entry, $builds );
    };

    unlink $n3_file{'n3b.status'};
    my $n3_restored = 0;
    my $n3_deleted  = 0;
    my ( $n3_entry, $n3_builds ) = $n3_wire->(
        [ $job_n2, $job_n3a ],
        sub {
            $n3_put->( $n3_file{'n3b.status'},
                $n3_bytes{'n3b.status'} );
            $n3_restored = 1;
        },
        sub {
            my ($filing) = @_;
            if ( $filing eq 'n3' && !$n3_deleted ) {
                unlink $n3_file{'n3a.status'};
                $n3_deleted = 1;
            }
        },
    );
    ok( $n3_builds == 2
          && $n3_restored
          && $n3_deleted
          && $n3_a_rec->{write_seq} < $n3_status->{capture_seq}
          && $n3_status->{capture_seq} < $n3_b_rec->{write_seq},
        'empty evidence, premise held: the refresh '
          . 'was spent, B landed after it, A vanished '
          . 'before revalidation, and B owns the capture' );
    is( $n3_entry->{'n3a.status'}{detail}, 'No captured result yet.',
        'empty evidence: the live lookup finds B '
          . 'and A does not display the sibling capture' );

    $n3_put->( $n3_file{'n3a.status'}, $n3_bytes{'n3a.status'} );
    unlink $n3_file{'n3b.status'};
    my $n3_deleted_again = 0;
    my ( $n3_entry2, $n3_builds2 ) = $n3_wire->(
        [ $job_n2, $job_n3a ],
        undef,
        sub {
            my ($filing) = @_;
            if ( $filing eq 'n3' && !$n3_deleted_again ) {
                unlink $n3_file{'n3a.status'};
                $n3_deleted_again = 1;
            }
        },
    );
    ok( $n3_builds2 == 2 && $n3_deleted_again,
        'empty evidence, premise held: the second '
          . 'rebuild also spends its refresh before '
          . 'the only cached candidate vanishes' );
    is( $n3_entry2->{'n3a.status'}{detail}, 'No captured result yet.',
        'empty evidence: no live ownership evidence '
          . 'withholds instead of settling unjudged' );

    unlink $n3_file{'n6.status'};
    my $n6_restored = 0;
    my ( $n6_entry, $n6_builds ) = $n3_wire->(
        [ $job_n2, $job_n6 ],
        sub {
            $n3_put->( $n3_file{'n6.status'},
                $n3_bytes{'n6.status'} );
            $n6_restored = 1;
        },
        undef,
    );
    ok( $n6_builds == 2 && $n6_restored && $n6_entry->{'n6.status'},
        'empty evidence, premise held: the owner '
          . 'record lands after the spent refresh and '
          . 'its entry stands for the live lookup' );
    is( $n6_entry->{'n6.status'}{detail}, "N6_RUN\n",
        'empty evidence, control: live evidence '
          . 'confirming the entry displays its own capture' );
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

# --- Terminal identity is the run's own capture --------
#
# Hostile read of dd3f2597. The runner reads collector
# status after mark_run_finished returns, so a successor
# capture landing between this run's capture commit and
# that read is written into this run's terminal record.
# Both records then carry the successor's exact
# identity; with the successor record removed, the wrong
# record is uniquely identified. Identity must come
# from the capture this run committed, not a later
# status read.

{
    my $job_n7a = {
        name    => 'n7',
        command => 'echo N7_A_RUN',
        cwd     => $home,
        indicator => {
            name => 'n7a.status', macmenu => 1, icon => 'N', label => 'N7'
        },
    };
    my $job_n7b = {
        %{$job_n7a},
        command   => 'echo N7_B_RUN',
        indicator => {
            name => 'n7b.status', macmenu => 1, icon => 'N', label => 'N7'
        },
    };
    $store->sync_collectors( [ $job_n7a, $job_n7b ] );
    $collectors->write_job( 'n7', $job_n7a );
    my $n7_lock =
      File::Spec->catfile( $paths->state_root, 'write-sequence.lock' );
    my $orig_wr_n7 = \&Developer::Dashboard::Collector::write_result;
    my $n7_landed  = 0;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Collector::write_result = sub {
            my $result = $orig_wr_n7->(@_);
            if ( !$n7_landed ) {
                $n7_landed = 1;
                $collectors->write_job( 'n7', $job_n7b );
                $runner->run_once($job_n7b);
                unlink $n7_lock;
                make_path($n7_lock);
            }
            return $result;
        };
        $runner->run_once($job_n7a);
    }
    remove_tree($n7_lock);
    $collectors->write_job( 'n7', $job_n7a );
    my ($n7_a_rec) =
      grep { $_->{name} eq 'n7a.status' } $store->list_indicators;
    my $n7_status = $collectors->read_status('n7');
    ok( $n7_landed
          && $collectors->read_output('n7')->{combined} eq "N7_B_RUN\n"
          && $n7_a_rec->{write_seq} < $n7_status->{capture_seq},
        'successor identity, premise held: B committed '
          . 'after A capture and before A terminal write, '
          . 'whose allocation then failed' );
    my $n7_detail = sub {
        my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
            config     => { collectors => [$job_n7a] },
            indicators => [ $store->list_indicators ],
            platform   => 'macos',
        )->[0];
        my $wire =
          Developer::Dashboard::SystemMenu->wire_items( [$summary] );
        my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
        return $entry{'n7a.status'}{detail};
    };
    is( $n7_detail->(), 'No captured result yet.',
        'successor identity: A does not claim B capture '
          . 'from an identity read after B committed' );
    unlink File::Spec->catfile(
        ( $paths->indicators_roots )[0], 'n7b.status', 'status.json' );
    is( $n7_detail->(), 'No captured result yet.',
        'successor identity: removing B does not leave '
          . 'A uniquely identified as B generation' );
}

# --- Direct empty evidence withholds too ---------------
#
# Hostile read of dd3f2597. The empty-evidence live
# lookup and withhold were added only for the indexed
# path. A direct per-entry call whose only candidate
# vanishes before evidence still returns not judged and
# displays the sibling capture, so threaded and live
# resolutions differ.

{
    my $job_n8a = {
        name    => 'n8',
        command => 'echo N8_A_RUN',
        cwd     => $home,
        indicator => {
            name => 'n8a.status', macmenu => 1, icon => 'N', label => 'N8'
        },
    };
    my $job_n8b = {
        %{$job_n8a},
        command   => 'echo N8_B_RUN',
        indicator => {
            name => 'n8b.status', macmenu => 1, icon => 'N', label => 'N8'
        },
    };
    $store->sync_collectors( [ $job_n8a, $job_n8b ] );
    $collectors->write_job( 'n8', $job_n8a );
    $runner->run_once($job_n8a);
    $collectors->write_job( 'n8', $job_n8b );
    $runner->run_once($job_n8b);
    $collectors->write_job( 'n8', $job_n8a );
    my $n8_ind = ( $paths->indicators_roots )[0];
    unlink File::Spec->catfile( $n8_ind, 'n8b.status', 'status.json' );
    my $orig_gen_n8 =
      \&Developer::Dashboard::SystemMenu::_capture_generation;
    my $n8_deleted = 0;
    my $n8_direct;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::_capture_generation = sub {
            if ( !$n8_deleted ) {
                unlink File::Spec->catfile(
                    $n8_ind, 'n8a.status', 'status.json' );
                $n8_deleted = 1;
            }
            return $orig_gen_n8->(@_);
        };
        ( undef, $n8_direct ) =
          Developer::Dashboard::SystemMenu::_entry_payloads(
            { name => 'n8a.status' }, $collectors );
    }
    ok( $n8_deleted,
        'direct empty evidence, premise held: the only '
          . 'candidate vanished before the direct evidence pass' );
    is( $n8_direct, 'No captured result yet.',
        'direct empty evidence: no live ownership '
          . 'evidence withholds on the per-entry call too' );
}

# --- CodeRabbit 10:45 round at 0b283a1c ---------------
#
# Allocation-error preservation, committed identity
# delivery, post-commit log failure, an entry record
# disappearing during the index scan, and a stale
# same-owner sync plan erasing terminal identity.

{
    my $detail_for = sub {
        my ( $job, $name ) = @_;
        my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
            config     => { collectors => [$job] },
            indicators => [ $store->list_indicators ],
            platform   => 'macos',
        )->[0];
        my $wire =
          Developer::Dashboard::SystemMenu->wire_items( [$summary] );
        my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
        return $entry{$name}{detail};
    };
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
    is( $detail_for->( $job_r4_second, 'r4.status' ), "R4_SECOND\n",
        'log failure: the committed identity is carried '
          . 'even when terminal allocation then fails' );

    my $job_r5a = {
        name    => 'r5',
        command => 'echo R5_A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'r5a.status', macmenu => 1, icon => 'R', label => 'R5' },
    };
    my $job_r5b = {
        %{$job_r5a},
        command   => 'echo R5_B_RUN',
        indicator =>
          { name => 'r5b.status', macmenu => 1, icon => 'R', label => 'R5' },
    };
    $store->sync_collectors( [ $job_r5a, $job_r5b ] );
    $collectors->write_job( 'r5', $job_r5a );
    $runner->run_once($job_r5a);
    $collectors->write_job( 'r5', $job_r5b );
    $runner->run_once($job_r5b);
    $collectors->write_job( 'r5', $job_r5a );
    my $r5_summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [$job_r5a] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $orig_build_r5 = \&Developer::Dashboard::SystemMenu::_index_build;
    my $r5_deleted = 0;
    my $r5_wire;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::_index_build = sub {
            if ( !$r5_deleted ) {
                $r5_deleted = unlink File::Spec->catfile(
                    ( $paths->indicators_roots )[0],
                    'r5a.status', 'status.json' );
            }
            return $orig_build_r5->(@_);
        };
        $r5_wire =
          Developer::Dashboard::SystemMenu->wire_items( [$r5_summary] );
    }
    my %r5_entry = map { $_->{name} => $_ } @{ $r5_wire->[0]{menu} };
    ok( $r5_deleted
          && ( grep { $_->{name} eq 'r5b.status' }
              $store->list_indicators ),
        'record disappears, premise held: A vanished '
          . 'during the scan while B record stands' );
    is( $r5_entry{'r5a.status'}{detail}, 'No captured result yet.',
        'record disappears: losing the bridge record '
          . 'does not skip ownership and display B capture' );

    my $job_r6a = {
        name    => 'r6',
        command => 'echo R6_A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'r6a.status', macmenu => 1, icon => 'R', label => 'R6' },
    };
    my $job_r6b = {
        %{$job_r6a},
        command   => 'echo R6_B_RUN',
        indicator =>
          { name => 'r6b.status', macmenu => 1, icon => 'R', label => 'R6' },
    };
    $store->sync_collectors( [ $job_r6a, $job_r6b ] );
    $collectors->write_job( 'r6', $job_r6a );
    $runner->run_once($job_r6a);
    my $job_r6b_new = {
        %{$job_r6b},
        indicator => { %{ $job_r6b->{indicator} }, label => 'R6 New' },
    };
    my $orig_set_r6 = \&Developer::Dashboard::IndicatorStore::set_indicator;
    my $r6_landed = 0;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::IndicatorStore::set_indicator = sub {
            my ( $self, $name, %data ) = @_;
            if ( $name eq 'r6b.status' && !$r6_landed ) {
                $r6_landed = 1;
                $collectors->write_job( 'r6', $job_r6b );
                $runner->run_once($job_r6b);
                my ($a_rec) = grep { $_->{name} eq 'r6a.status' }
                  $store->list_indicators;
                $orig_set_r6->( $store, 'r6a.status', %{$a_rec} );
            }
            return $orig_set_r6->(@_);
        };
        $store->sync_collectors( [$job_r6b_new] );
    }
    $collectors->write_job( 'r6', $job_r6a );
    my ($r6_b_rec) =
      grep { $_->{name} eq 'r6b.status' } $store->list_indicators;
    ok( $r6_landed
          && $r6_b_rec->{label} eq 'R6 New'
          && $collectors->read_output('r6')->{combined} eq "R6_B_RUN\n",
        'stale sync, premise held: B ran and A was '
          . 'rewritten between sync plan and label write' );
    is( $detail_for->( $job_r6a, 'r6a.status' ),
        'No captured result yet.',
        'stale sync: a same-owner label update preserves '
          . 'the live terminal identity, so A withholds B' );
}

# --- Bridge record already missing --------------------
#
# Hostile read of 57b4fcce. The scan-time loss is now
# withheld, but a record deleted after the summary and
# before the payload read never stands at the reload
# point: the job scan still bridges, the tie still
# requires a record, and the sibling capture can settle
# unjudged on both threaded and direct calls.

{
    my $job_r7a = {
        name    => 'r7',
        command => 'echo R7_A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'r7a.status', macmenu => 1, icon => 'R', label => 'R7' },
    };
    my $job_r7b = {
        %{$job_r7a},
        command   => 'echo R7_B_RUN',
        indicator =>
          { name => 'r7b.status', macmenu => 1, icon => 'R', label => 'R7' },
    };
    $store->sync_collectors( [ $job_r7a, $job_r7b ] );
    $collectors->write_job( 'r7', $job_r7a );
    $runner->run_once($job_r7a);
    $collectors->write_job( 'r7', $job_r7b );
    $runner->run_once($job_r7b);
    $collectors->write_job( 'r7', $job_r7a );
    my $r7_summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [$job_r7a] },
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $r7_deleted = unlink File::Spec->catfile(
        ( $paths->indicators_roots )[0], 'r7a.status', 'status.json' );
    ok( $r7_deleted
          && ( grep { $_->{name} eq 'r7b.status' }
              $store->list_indicators ),
        'bridge missing, premise held: A record deleted '
          . 'and B record stands' );
    my $r7_wire =
      Developer::Dashboard::SystemMenu->wire_items( [$r7_summary] );
    my %r7_entry = map { $_->{name} => $_ } @{ $r7_wire->[0]{menu} };
    is( $r7_entry{'r7a.status'}{detail}, 'No captured result yet.',
        'bridge missing: a record gone before the wire '
          . 'read does not display the sibling capture' );
    my ( undef, $r7_direct ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        { name => 'r7a.status' }, $collectors );
    is( $r7_direct, 'No captured result yet.',
        'bridge missing: the direct call withholds the '
          . 'sibling capture the same way' );
}

# --- Cross-process sync and counter domain ------------

{
    my $job_r8a = {
        name    => 'r8',
        command => 'echo R8_A_RUN',
        cwd     => $home,
        indicator =>
          { name => 'r8a.status', macmenu => 1, icon => 'R', label => 'R8' },
    };
    my $job_r8b = {
        %{$job_r8a},
        command   => 'echo R8_B_RUN',
        indicator =>
          { name => 'r8b.status', macmenu => 1, icon => 'R', label => 'R8' },
    };
    $store->sync_collectors( [ $job_r8a, $job_r8b ] );
    $collectors->write_job( 'r8', $job_r8a );
    $runner->run_once($job_r8a);
    my $store2 = Developer::Dashboard::IndicatorStore->new(
        files => $files, paths => $paths );
    my $runner2 = Developer::Dashboard::CollectorRunner->new(
        collectors => $collectors,
        files      => $files,
        indicators => $store2,
        paths      => $paths,
    );
    my $job_r8b_new = {
        %{$job_r8b},
        indicator => { %{ $job_r8b->{indicator} }, label => 'R8 New' },
    };
    my $orig_set_r8 = \&Developer::Dashboard::IndicatorStore::set_indicator;
    my $r8_landed = 0;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::IndicatorStore::set_indicator = sub {
            my ( $self, $name, %data ) = @_;
            if ( $self == $store && $name eq 'r8b.status' && !$r8_landed ) {
                $r8_landed = 1;
                $collectors->write_job( 'r8', $job_r8b );
                $runner2->run_once($job_r8b);
                my ($a_rec) = grep { $_->{name} eq 'r8a.status' }
                  $store2->list_indicators;
                $orig_set_r8->( $store2, 'r8a.status', %{$a_rec} );
            }
            return $orig_set_r8->(@_);
        };
        $store->sync_collectors( [$job_r8b_new] );
    }
    $collectors->write_job( 'r8', $job_r8a );
    my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [$job_r8a] },
        indicators => [ $store2->list_indicators ],
        platform   => 'macos',
    )->[0];
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    my ($r8_b) = grep { $_->{name} eq 'r8b.status' }
      $store2->list_indicators;
    ok( $r8_landed && $r8_b->{label} eq 'R8 New'
          && $collectors->read_output('r8')->{combined} eq "R8_B_RUN\n",
        'cross-process sync, premise held: a separate '
          . 'store wrote B identity after the sync plan' );
    is( $entry{'r8a.status'}{detail}, 'No captured result yet.',
        'cross-process sync: the locked write reads the '
          . 'live identity, not the plan-time cache' );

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
