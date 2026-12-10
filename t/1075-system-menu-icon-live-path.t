use strict;
use warnings;

# t/1075-system-menu-icon-live-path.t - item 90 fix pins. Two defects
# the desktop proof found in the shipped rendering, pinned through
# the live arrival path and against ps1's own output:
#
# 1. A templated collector's entry carried the raw template. The
#    projection fell back to the collector's configured icon when the
#    record held none, and at serve start no run has materialized the
#    record yet, so the fallback fired in the normal state; and the
#    refresh re-derived statuses alone, freezing the entry's icon for
#    the life of the service. ps1 does the opposite at both points:
#    it reads the record live, with no configured fallback.
#
# 2. Michael's amendment: a macmenu-true collector is MOVED to the
#    menu on macOS - it no longer appears in the d2 ps1 prompt line.
#    Off macOS ps1 keeps it, and the dashboard is untouched.

use Test::More;
use File::Temp qw(tempdir);
use File::Spec ();
use FindBin qw($Bin);
use lib "$Bin/../lib";
use lib "$Bin/lib";

use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();
use Developer::Dashboard::Prompt          ();
use Developer::Dashboard::SystemMenu      ();

my $TEMPLATE = '[% cpu.load %] CPU';

# -------------------------------------------------------------------
# Cases 1-3: the templated icon through the live arrival path.
# -------------------------------------------------------------------
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    workspace_roots => [ File::Spec->catdir( $home, 'workspace' ) ],
);
my $files     = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $collector_store = Developer::Dashboard::Collector->new( paths => $paths );
my $store     = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner    = Developer::Dashboard::CollectorRunner->new(
    collectors => $collector_store,
    files      => $files,
    indicators => $store,
    paths      => $paths,
);

my $cpu_job = {
    name    => 'cpu.status',
    command => q{printf '{"cpu":{"load":7}}'},
    cwd     => $home,
    indicator => { macmenu => 1, icon => $TEMPLATE },
};
my $plain_job = {
    name      => 'plain.status',
    indicator => { macmenu => 1, icon => 'P', label => 'Plain' },
};
my $config = { collectors => [ $cpu_job, $plain_job ] };

sub _project {
    my ($indicators) = @_;
    return Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => $indicators,
        platform   => 'macos',
    )->[0];
}

sub _entry {
    my ( $summary, $name ) = @_;
    my ($entry) = grep { $_->{name} eq $name } @{ $summary->{menu} // [] };
    return $entry // {};
}

# --- Case 1: the before state ---------------------------------------
my $at_start = _project( [] );
is( _entry( $at_start, 'cpu.status' )->{icon}, q{},
    'before: with no record at projection time the entry icon is empty, as the record will hold it' );
unlike( _entry( $at_start, 'cpu.status' )->{icon} // q{}, qr/\[%/,
    'before: the entry icon is never the raw template' );
is( _entry( $at_start, 'plain.status' )->{icon}, 'P',
    'before: a plain configured icon keeps its standing with no record' );

my $iconless = _project( [ { name => 'cpu.status', status => 'missing', label => 'CPU' } ] );
is( _entry( $iconless, 'cpu.status' )->{icon}, q{},
    'before: a record with no defined icon projects an empty entry icon, not the configured template' );

my $wire_start = eval { Developer::Dashboard::SystemMenu->wire_items( [$at_start] ) };
my ($wire_cpu) = grep { $_->{name} eq 'cpu.status' } @{ $wire_start->[0]{menu} // [] };
unlike( $wire_cpu->{icon} // q{}, qr/\[%/,
    'before: the text handed to the helper carries no raw template' );

# --- Case 2: the after state, through sync and a real run -----------
$store->sync_collectors( $config->{collectors} );
my $synced = $store->get_indicator('cpu.status');
is( $synced->{icon_template}, $TEMPLATE,
    'after: sync holds the template as icon_template (premise)' );
my $run = $runner->run_once($cpu_job);
is( $run->{exit_code}, 0, 'after: the collector run succeeds (premise)' );
my $live_record = $store->get_indicator('cpu.status');
is( $live_record->{icon}, '7 CPU',
    'after: the run materializes the rendered icon into the record (premise)' );

my $after = _project( [ $store->list_indicators ] );
is( _entry( $after, 'cpu.status' )->{icon}, '7 CPU',
    'after: the projected entry icon is the rendered value from the record' );

my $prompt = Developer::Dashboard::Prompt->new( indicators => $store, paths => $paths );
my $ps1_line = $prompt->render( mode => 'extended' );
my $wire_after = eval { Developer::Dashboard::SystemMenu->wire_items( [$after] ) };
my ($wire_cpu_after) = grep { $_->{name} eq 'cpu.status' } @{ $wire_after->[0]{menu} // [] };
ok( defined $wire_cpu_after->{icon} && index( $ps1_line, $wire_cpu_after->{icon} ) >= 0,
    'after: the entry text handed to the helper is found in what d2 ps1 itself renders for that collector' );

# --- Case 3: refresh follows successive change, no restart ----------
# Michael's live-update standard: if anything changes, the menu items
# change too. The refresh must follow the record at every cycle, not
# land one update: serve-start entry, first refresh after the first
# run, second refresh after a second run renders a different figure.
# The refresh has two feeds per entry, because the fields live on
# two records: the derived status comes from the collector record
# (running, last_exit_code), as in the standing pins, while the icon
# and label ps1 renders sit on the indicator record and are re-read
# from it each cycle.
sub _status_sources {
    return [
        { name => 'cpu.status',   running => 0, last_exit_code => 0 },
        { name => 'plain.status', running => 0, last_exit_code => undef },
    ];
}

my $refreshed = Developer::Dashboard::SystemMenu->refresh_summary(
    $at_start, _status_sources(), [ $store->list_indicators ] );
is( _entry( $refreshed, 'cpu.status' )->{icon}, '7 CPU',
    'refresh: the entry icon is re-derived from the current record on the refresh cycle' );

my $second_job = {
    %$cpu_job,
    command   => q{printf '{"cpu":{"load":42}}'},
    indicator => { macmenu => 1, icon => $TEMPLATE, label => 'CPU load' },
};
$runner->run_once($second_job);
$live_record = $store->get_indicator('cpu.status');
is( $live_record->{icon}, '42 CPU',
    'refresh: the second run renders a different figure into the record (premise)' );
is( $live_record->{label}, 'CPU load',
    'refresh: the second run moves the record label (premise)' );
$ps1_line = $prompt->render( mode => 'extended' );

my $refreshed2 = Developer::Dashboard::SystemMenu->refresh_summary(
    $refreshed, _status_sources(), [ $store->list_indicators ] );
is( _entry( $refreshed2, 'cpu.status' )->{icon}, '42 CPU',
    'refresh: a successive change moves the entry to the new figure on the next cycle, without a restart' );
is( _entry( $refreshed2, 'cpu.status' )->{label}, 'CPU load',
    'refresh: the entry label is re-derived from the current record on the refresh cycle' );
my $wire_refreshed = eval { Developer::Dashboard::SystemMenu->wire_items( [$refreshed2] ) };
my ($wire_cpu_refreshed) = grep { $_->{name} eq 'cpu.status' } @{ $wire_refreshed->[0]{menu} // [] };
ok( defined $wire_cpu_refreshed->{icon} && index( $ps1_line, $wire_cpu_refreshed->{icon} ) >= 0,
    'refresh: the refreshed entry text matches what d2 ps1 renders for that collector' );

# -------------------------------------------------------------------
# Case 4: the ps1 move - macmenu-true leaves ps1 on macOS only.
# -------------------------------------------------------------------
my $home2 = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home2;
chdir $home2 or die "Unable to chdir to $home2: $!";
my $paths2 = Developer::Dashboard::PathRegistry->new(
    home            => $home2,
    workspace_roots => [ File::Spec->catdir( $home2, 'workspace' ) ],
);
my $store2 = Developer::Dashboard::IndicatorStore->new( paths => $paths2 );
my @collectors2 = (
    { name => 'mv.status',   indicator => { macmenu => 1, icon => 'M', label => 'Moved' } },
    { name => 'stay.status', indicator => { macmenu => 0, icon => 'S', label => 'Stay' } },
    { name => 'bare.status', indicator => { icon => 'N', label => 'Bare' } },
);
$store2->sync_collectors( \@collectors2 );
for my $name (qw(mv.status stay.status bare.status)) {
    my $record = $store2->get_indicator($name) || {};
    $store2->set_indicator( $name, %$record, status => 'ok' );
}
my $prompt2 = Developer::Dashboard::Prompt->new( indicators => $store2, paths => $paths2 );

my @mac_parts = $prompt2->_indicator_parts( mode => 'extended', platform => 'macos' );
ok( !grep { index( $_, 'Moved' ) >= 0 } @mac_parts,
    'ps1 move: on macOS the prompt parts omit the macmenu-true collector' );
ok( scalar grep { index( $_, 'Stay' ) >= 0 } @mac_parts,
    'ps1 move: on macOS a macmenu-false collector stays in the prompt' );
ok( scalar grep { index( $_, 'Bare' ) >= 0 } @mac_parts,
    'ps1 move: on macOS a collector with no macmenu key stays in the prompt' );

# The move reaches the terminal prompt only: the browser-shell
# status (the page header payload the WebSocket host serves) is
# built from the same store and is NOT filtered, on any platform.
my @header_items = $store2->page_header_items;
ok( ( grep { $_->{prog} eq 'mv.status' } @header_items ),
    'ps1 move: the browser-shell status still carries the macmenu-true collector while ps1 omits it on macOS' );

my @win_parts = $prompt2->_indicator_parts( mode => 'extended', platform => 'windows' );
ok( scalar grep { index( $_, 'Moved' ) >= 0 } @win_parts,
    'ps1 move: off macOS the macmenu-true collector still renders in the prompt' );
ok( scalar grep { index( $_, 'Stay' ) >= 0 } @win_parts,
    'ps1 move: off macOS the macmenu-false collector renders as today' );
ok( scalar grep { index( $_, 'Bare' ) >= 0 } @win_parts,
    'ps1 move: off macOS the collector with no macmenu key renders as today' );

done_testing();

__END__

=head1 NAME

t/1075-system-menu-icon-live-path.t - item 90 fix pins for the templated icon and the ps1 move

=head1 PURPOSE

Pin the two fixes the item 90 desktop proof called for: a templated
collector's menu entry follows the record ps1 reads (never the raw
template, and refreshed live), and a macmenu-true collector leaves
the ps1 prompt line on macOS only.

=head1 WHY IT EXISTS

The shipped projection fell back to the configured icon, which for a
templated collector is the template text, and the refresh froze the
entry's icon for the life of the service; Michael's amendment then
moved opted-in collectors out of ps1 on macOS. Both behaviours are
pinned here through the live arrival path.

=head1 WHEN TO USE

Run when the macOS menu projection, the summary refresh, the icon
materialization or the prompt indicator parts change.

=head1 HOW TO USE

Run with prove from the repository root:

    prove -Ilib t/1075-system-menu-icon-live-path.t

=head1 WHAT USES IT

The item 90 fix branch; Owen's implementation of the projection,
refresh and prompt fixes is measured against it.

=head1 EXAMPLES

The cpu collector configured with the template "[% cpu.load %] CPU"
projects an empty entry icon before any run, and the rendered
"7 CPU" after a run, in the projection and on the refresh cycle.

=cut
