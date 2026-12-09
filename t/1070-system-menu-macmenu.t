use strict;
use warnings;

# t/1070-system-menu-macmenu.t
#
# Item 86 (Michael's feature): the System Menu on macOS shows ONE D2
# item in the menu bar, never one per collector. The item carries four
# live counts of the collectors that opted in, and clicking it lists
# every opted-in collector with its icon, label and status.
#
# The switch is per collector and lives in the collector's own
# indicator hash, beside its icon: "indicator": { "macmenu": true,
# "icon": "T" }. The shipped machinery (in since 6.20) reads only a
# top-level indicators array with platform booleans; no macmenu key
# exists anywhere in it, and a collector-side setting never reaches
# the menu - a collector appears only if the user ALSO declares a
# top-level entry with the same name. These pins are written against
# the behaviour Michael specified, so on current master the menu pins
# fail: that failure is the red this file exists to hold.
#
# The pins sit at the seams every surface renders from:
# - Developer::Dashboard::SystemMenu->items_for_platform is the
#   projection the menu Runner consumes. For platform macos and a
#   merged config carrying collectors, it returns either an empty
#   array (no collector opted in, so no D2 item exists at all) or
#   exactly one summary item:
#       { name => 'D2',
#         counts => { good => n, done => n, collecting => n,
#                     not_started => n },
#         menu => [ { name, icon, label, status }, ... ] }
#   The menu list holds the opted-in collectors only, in config
#   order, one entry per collector, so the four counts always sum
#   to the length of the list (criterion I6's agreement, pinned at
#   the data layer).
# - The four buckets read the indicator store's own status words:
#   ok alone is good, error alone is done, running is collecting,
#   missing (a collector that has never run) is not started. The
#   four partition the opted-in collectors: each sits in exactly
#   one bucket and the counts sum to the opted-in total. (The word
#   starting exists in this codebase only as a collector loop
#   state, never as an indicator store status.)
# - The store records come from IndicatorStore->sync_collectors over
#   the real collector declarations, so the records carry exactly
#   the fields production writes, macmenu included.
# - The dashboard and prompt surfaces are pinned through the same
#   store: page_header_items is what the dashboard status renders,
#   and Prompt renders the ps1 fragments. A collector that did not
#   opt in still appears on both, unchanged (I3); a collector with
#   no indicator hash at all has no store record and appears on
#   neither (I4).
# - The Runner's lifecycle is the service's lifecycle seam (I7):
#   start spawns the menu worker exactly when the projection is
#   non-empty, and stop ends it. The desktop truth - the item
#   visible with the terminal and browser closed - is the Mac
#   node's proof, not this file's claim.
# - Windows and Ubuntu keep the shipped behaviour (I8): the
#   collectors route is macOS only, and their top-level projection
#   is unchanged.

use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';

use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SystemMenu;
use Developer::Dashboard::SystemMenu::Runner;
use JSON::XS ();

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new;
my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );

# Michael's example of record (9 Dec 2026): build.status carries an
# indicator with an icon only; tests.status opts in with macmenu
# true beside its icon T. A third collector, ghost.status, carries
# no indicator hash at all.
my @collectors = (
    {
        name      => 'build.status',
        command   => './build-check',
        cwd       => 'home',
        interval  => 60,
        indicator => { icon => 'B' },
    },
    {
        name      => 'tests.status',
        code      => 'print qq(ok); return 0;',
        cwd       => 'home',
        interval  => 300,
        indicator => { macmenu => JSON::XS::true, icon => 'T' },
    },
    {
        name     => 'ghost.status',
        command  => './ghost-check',
        cwd      => 'home',
        interval => 120,
    },
);

my $config = { collectors => \@collectors };

$store->sync_collectors( \@collectors );

# The store holds a record for each collector that carries an
# indicator hash, and no record for the one that does not (I4's
# store half - the behaviour every surface below inherits).
my %record = map { $_->{name} => $_ } $store->list_indicators;
ok( $record{'build.status'}, 'store holds a record for build.status (indicator hash, no macmenu)' );
ok( $record{'tests.status'}, 'store holds a record for tests.status (macmenu true)' );
ok( !$record{'ghost.status'}, 'store holds no record for ghost.status (no indicator hash at all)' );

# _set_status($name, $status)
# Moves one collector's stored status the way production writes it:
# the full record re-saved with the new status, so the record's
# icon, label and macmenu fields survive the move.
# Input: indicator name and new status string.
# Output: the saved record.
sub _set_status {
    my ( $name, $status ) = @_;
    my $record = $store->get_indicator($name) || {};
    return $store->set_indicator( $name, %{$record}, status => $status );
}

# Set the worked example's moment: tests.status is collecting.
_set_status( 'tests.status', 'running' );
_set_status( 'build.status', 'ok' );
my @states = $store->list_indicators;

# I1 and I2: exactly one D2 item; its counts cover tests.status
# only; the click list shows tests.status and nothing else.
my $items = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config,
    indicators => \@states,
    platform   => 'macos',
);
is( scalar( @{$items} ), 1, 'I1: the macOS projection is exactly one item' );
my $summary = $items->[0] || {};
is( $summary->{name}, 'D2', 'I1: the one item is the D2 summary item' );
is_deeply(
    $summary->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'I1: the four counts cover tests.status only (collecting), build.status contributes zero',
);
is( $summary->{title}, 'D2 0 0 1 0',
    'I1: the item title reads D2 then the four counts in bucket order, so the health is visible at a glance without a click' );
is_deeply(
    $summary->{menu},
    [
        {
            name   => 'tests.status',
            icon   => 'T',
            label  => 'tests.status',
            status => 'running',
        }
    ],
    'I2: the click list shows tests.status with icon T, label and status, and nothing for build.status',
);

# I5: with no macmenu true anywhere, there is no D2 item at all -
# neither when macmenu is absent nor when it is present and false.
my @no_optin_collectors = (
    { name => 'build.status', indicator => { icon => 'B' } },
    { name => 'tests.status', indicator => { icon => 'T' } },
);
my $no_optin_items = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => { collectors => \@no_optin_collectors },
    indicators => \@states,
    platform   => 'macos',
);
is_deeply( $no_optin_items, [], 'I5: no macmenu anywhere means no D2 item' );

my @false_optin_collectors = (
    { name => 'tests.status', indicator => { macmenu => JSON::XS::false, icon => 'T' } },
);
my $false_optin_items = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => { collectors => \@false_optin_collectors },
    indicators => \@states,
    platform   => 'macos',
);
is_deeply( $false_optin_items, [], 'I5: macmenu false is the same as absent - no D2 item' );

# A non-boolean macmenu is a configuration error, mirroring the
# shipped platform-selector validation.
my $bad_ok = eval {
    Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [ { name => 'tests.status', indicator => { macmenu => 'yes', icon => 'T' } } ] },
        indicators => \@states,
        platform   => 'macos',
    );
    1;
};
ok( !$bad_ok && $@ =~ /macmenu.*boolean/, 'macmenu with a non-boolean value is rejected as a configuration error' );

# The top-level route no longer feeds the macOS menu on its own:
# a top-level indicators entry with macos true, for a collector
# that has not itself opted in, produces no item. The collector's
# own macmenu is the only switch for the macOS menu.
my $legacy_items = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => {
        collectors => \@no_optin_collectors,
        indicators => [ { name => 'build.status', indicator => { macos => JSON::XS::true } } ],
    },
    indicators => \@states,
    platform   => 'macos',
);
is_deeply( $legacy_items, [], 'a top-level macos entry alone no longer puts a collector in the macOS menu' );

# I6: the counts move as the opted-in collector changes state, and
# after every move the counts still sum to the click list's length
# and the list entry carries the store's new status.
my %bucket_for = (
    missing => 'not_started',
    running => 'collecting',
    ok      => 'good',
    error   => 'done',
);
for my $status (qw(missing running ok error)) {
    _set_status( 'tests.status', $status );
    my @moved_states = $store->list_indicators;
    my $moved = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => \@moved_states,
        platform   => 'macos',
    );
    my $moved_summary = $moved->[0] || {};
    my %expected_counts = ( good => 0, done => 0, collecting => 0, not_started => 0 );
    $expected_counts{ $bucket_for{$status} } = 1;
    is_deeply(
        $moved_summary->{counts},
        \%expected_counts,
        "I6: with tests.status $status, the counts read one $bucket_for{$status} and zero elsewhere",
    );
    my $menu = $moved_summary->{menu} || [];
    my $sum  = 0;
    $sum += $_ for values %{ $moved_summary->{counts} || {} };
    ok( defined $moved_summary->{counts} && $sum == scalar( @{$menu} ),
        "I6: with tests.status $status, the title counts sum to the click list length" );
    is( $menu->[0]{status}, $status, "I6: with tests.status $status, the click list carries the same status" );
}

# I3: build.status, which did not opt in, still appears in the
# browser dashboard status and in d2 ps1, unchanged.
my @header_items = $store->page_header_items;
ok( ( grep { $_->{prog} eq 'build.status' } @header_items ), 'I3: build.status appears in the dashboard status items' );
ok( ( grep { $_->{prog} eq 'tests.status' } @header_items ), 'I3: tests.status appears in the dashboard status items as today' );

my $prompt = Developer::Dashboard::Prompt->new( indicators => $store, paths => $paths );
my $ps1 = $prompt->render( jobs => 0, cwd => $home, mode => 'extended', color => 0 );
like( $ps1, qr/build\.status/, 'I3: build.status appears in the d2 ps1 prompt' );
like( $ps1, qr/tests\.status/, 'I3: tests.status appears in the d2 ps1 prompt as today' );

# I4: the collector with no indicator hash appears on neither
# surface, as the store half above already showed for the menu.
ok( !( grep { $_->{prog} eq 'ghost.status' } @header_items ), 'I4: ghost.status appears nowhere in the dashboard status items' );
unlike( $ps1, qr/ghost\.status/, 'I4: ghost.status appears nowhere in the d2 ps1 prompt' );

# I8: the collectors route is macOS only. Windows and Ubuntu
# project nothing from a collectors config, and their shipped
# top-level projection is unchanged.
for my $platform (qw(windows ubuntu)) {
    my $other = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => \@states,
        platform   => $platform,
    );
    is_deeply( $other, [], "I8: the $platform projection takes nothing from the collectors route" );
}
my $windows_legacy = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => { indicators => [ { name => 'build.status', indicator => { windows => JSON::XS::true } } ] },
    indicators => \@states,
    platform   => 'windows',
);
is_deeply(
    $windows_legacy,
    [ { name => 'build.status', icon => 'B' } ],
    'I8: the windows top-level projection is unchanged',
);

# I7, at the lifecycle seam: the Runner starts the menu worker
# exactly when the projection is non-empty, hands the worker the
# one summary item as JSON, and stop ends the worker. When d2
# stops, run_with's stop is what takes the item away.
my $worker_dir = tempdir( CLEANUP => 1 );
my $worker     = File::Spec->catfile( $worker_dir, 'fake-menu-worker.pl' );
my $items_seen = File::Spec->catfile( $worker_dir, 'items.json' );
{
    open my $fh, '>', $worker or die "Unable to write fake menu worker '$worker': $!";
    print {$fh} "use strict;\nuse warnings;\nmy (\$out) = \@ARGV;\nlocal \$/;\nmy \$json = <STDIN>;\nopen my \$ofh, '>', \$out or die \$!;\nprint {\$ofh} \$json;\nclose \$ofh;\nwhile (1) { sleep 5 }\n"
      or die "Unable to write fake menu worker '$worker': $!";
    close $fh or die "Unable to close fake menu worker '$worker': $!";
}

_set_status( 'tests.status', 'running' );
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config         => $config,
    store          => $store,
    platform       => 'macos',
    worker_command => [ $^X, $worker, $items_seen ],
);
my $pid = $runner->start;
ok( $pid, 'I7: with an opted-in collector, the runner starts the menu worker while d2 runs' );
my $worker_items;
for my $attempt ( 1 .. 50 ) {
    if ( -f $items_seen ) {
        open my $fh, '<', $items_seen or die "Unable to read worker items '$items_seen': $!";
        local $/;
        my $json = <$fh>;
        close $fh;
        $worker_items = JSON::XS->new->utf8->decode($json) if defined $json && $json ne '';
        last if $worker_items;
    }
    select( undef, undef, undef, 0.1 );
}
is( scalar( @{ $worker_items || [] } ), 1, 'I7: the menu worker receives exactly one item' );
is( ( $worker_items->[0] || {} )->{name}, 'D2', 'I7: the item the worker receives is the D2 summary' );
ok( $runner->stop, 'I7: stop ends the menu worker, as d2 stopping takes the item away' );

my $idle_runner = Developer::Dashboard::SystemMenu::Runner->new(
    config         => { collectors => \@no_optin_collectors },
    store          => $store,
    platform       => 'macos',
    worker_command => [ $^X, $worker, $items_seen ],
);
is( $idle_runner->start, undef, 'I7: with no opt-in, the runner starts no menu worker at all' );

# The click list follows the collectors' configuration order, so
# the menu is stable between opens rather than reshuffling: two
# opted-in collectors appear in the order the config declares
# them, and the counts cover both.
my @ordered_collectors = (
    { name => 'zeta.status',  indicator => { macmenu => JSON::XS::true, icon => 'Z' } },
    { name => 'alpha.status', indicator => { macmenu => JSON::XS::true, icon => 'A' } },
);
# sync_collectors treats its list as the whole collector set and
# retires records for collectors it no longer names, so every
# later sync in this file passes the full set declared so far.
$store->sync_collectors( [ @collectors, @ordered_collectors ] );
_set_status( 'zeta.status',  'ok' );
_set_status( 'alpha.status', 'error' );
my @ordered_states = $store->list_indicators;
my $ordered = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => { collectors => \@ordered_collectors },
    indicators => \@ordered_states,
    platform   => 'macos',
);
my $ordered_summary = $ordered->[0] || {};
is_deeply(
    [ map { $_->{name} } @{ $ordered_summary->{menu} || [] } ],
    [ 'zeta.status', 'alpha.status' ],
    'the click list follows configuration order, not name order',
);
is_deeply(
    $ordered_summary->{counts},
    { good => 1, done => 1, collecting => 0, not_started => 0 },
    'the counts cover both opted-in collectors in their buckets (ok is good, error is done)',
);
is( $ordered_summary->{title}, 'D2 1 1 0 0',
    'the title moves with the counts: D2 then good, done, collecting, not started' );

# Collision settlements (ruled with the buckets): the top-level
# array governs the macOS menu in neither direction.
# Case 1: macmenu true with a top-level macos false for the same
# collector - the collector is in the menu; the false neither
# admits nor excludes.
_set_status( 'tests.status', 'running' );
my @collision_states = $store->list_indicators;
my $collision_one = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => {
        collectors => \@collectors,
        indicators => [ { name => 'tests.status', indicator => { macos => JSON::XS::false } } ],
    },
    indicators => \@collision_states,
    platform   => 'macos',
);
is( scalar( @{ $collision_one || [] } ), 1, 'collision 1: macmenu true with a top-level macos false still yields the D2 item' );
is_deeply(
    ( $collision_one->[0] || {} )->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'collision 1: the counts cover tests.status; the top-level false excludes nothing',
);

# Case 3: a top-level entry naming a state no collector owns
# contributes nothing. The projection is built from collector
# records, so a store record with no collector behind it never
# enters the menu, whatever any declaration says.
$store->set_indicator( 'stray.status', status => 'ok', icon => 'S', label => 'stray.status' );
my @stray_states = $store->list_indicators;
my $collision_three = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => {
        collectors => \@collectors,
        indicators => [ { name => 'stray.status', indicator => { macos => JSON::XS::true } } ],
    },
    indicators => \@stray_states,
    platform   => 'macos',
);
is_deeply(
    [ map { $_->{name} } @{ ( $collision_three->[0] || {} )->{menu} || [] } ],
    ['tests.status'],
    'collision 3: a store record no collector owns never enters the menu, top-level declaration or not',
);
is_deeply(
    ( $collision_three->[0] || {} )->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'collision 3: the stray record contributes nothing to the counts',
);

# The partition, whole: four opted-in collectors, one in each
# state, give one in each bucket, and the counts sum to the
# opted-in total, which is the click list's length.
my @partition_collectors = (
    { name => 'p-good.status',    indicator => { macmenu => JSON::XS::true, icon => 'G' } },
    { name => 'p-done.status',    indicator => { macmenu => JSON::XS::true, icon => 'D' } },
    { name => 'p-working.status', indicator => { macmenu => JSON::XS::true, icon => 'W' } },
    { name => 'p-waiting.status', indicator => { macmenu => JSON::XS::true, icon => 'P' } },
);
$store->sync_collectors( [ @collectors, @ordered_collectors, @partition_collectors ] );
_set_status( 'p-good.status',    'ok' );
_set_status( 'p-done.status',    'error' );
_set_status( 'p-working.status', 'running' );
my @partition_states = $store->list_indicators;
my $partition = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => { collectors => \@partition_collectors },
    indicators => \@partition_states,
    platform   => 'macos',
);
my $partition_summary = $partition->[0] || {};
is_deeply(
    $partition_summary->{counts},
    { good => 1, done => 1, collecting => 1, not_started => 1 },
    'partition: one collector in each state gives one in each bucket, a finished-well collector green only and never also red',
);
my $partition_sum = 0;
$partition_sum += $_ for values %{ $partition_summary->{counts} || {} };
is( $partition_sum, 4, 'partition: the four counts sum to the opted-in total' );
is( scalar( @{ $partition_summary->{menu} || [] } ), 4, 'partition: the click list holds all four opted-in collectors' );
is( $partition_summary->{title}, 'D2 1 1 1 1', 'partition: the title reads the same four counts' );

# Live updating (I7's second half): the shipped Runner projects
# once at start and never again. The behaviour pinned here is
# that the running menu's data changes as collectors change
# state, with the service never restarting: after a state move
# and a refresh of the runner, the worker's latest items carry
# the new counts. The refresh call is the seam this pin drives;
# the channel underneath it is the implementation's choice.
my $live_dir    = tempdir( CLEANUP => 1 );
my $live_worker = File::Spec->catfile( $live_dir, 'fake-live-worker.pl' );
my $live_seen   = File::Spec->catfile( $live_dir, 'items.log' );
{
    open my $fh, '>', $live_worker or die "Unable to write fake live worker '$live_worker': $!";
    print {$fh} "use strict;\nuse warnings;\nmy (\$out) = \@ARGV;\nlocal \$/;\nmy \$json = <STDIN>;\nopen my \$ofh, '>>', \$out or die \$!;\nprint {\$ofh} \$json, \"\\n\";\nclose \$ofh;\nwhile (1) { sleep 5 }\n"
      or die "Unable to write fake live worker '$live_worker': $!";
    close $fh or die "Unable to close fake live worker '$live_worker': $!";
}

sub _last_worker_summary {
    return undef if !-f $live_seen;
    open my $fh, '<', $live_seen or return undef;
    my @lines = <$fh>;
    close $fh;
    my $last = pop @lines;
    return undef if !defined $last || $last eq '';
    my $items = eval { JSON::XS->new->utf8->decode($last) } or return undef;
    return $items->[0];
}

sub _wait_for_worker_counts {
    my ( $good, $collecting ) = @_;
    for my $attempt ( 1 .. 50 ) {
        my $seen = _last_worker_summary();
        if ( $seen && $seen->{counts} && $seen->{counts}{good} == $good && $seen->{counts}{collecting} == $collecting ) {
            return $seen;
        }
        select( undef, undef, undef, 0.1 );
    }
    return undef;
}

_set_status( 'tests.status', 'running' );
my $live_runner = Developer::Dashboard::SystemMenu::Runner->new(
    config         => $config,
    store          => $store,
    platform       => 'macos',
    worker_command => [ $^X, $live_worker, $live_seen ],
);
ok( $live_runner->start, 'live: the menu worker starts with tests.status collecting' );
ok( _wait_for_worker_counts( 0, 1 ), 'live: the worker holds the collecting count before any move' );
_set_status( 'tests.status', 'ok' );
my $refresh_ok = eval { $live_runner->refresh; 1 };
ok( $refresh_ok, 'live: the runner refreshes the running menu from the store' );
ok( _wait_for_worker_counts( 1, 0 ), 'live: after the move to ok and a refresh, the worker holds good 1 and collecting 0, with no restart' );
ok( $live_runner->stop, 'live: stop still ends the menu worker cleanly' );

# Stale store record (ruled with the live settlements): the
# projection intersects the opted-in collectors with their store
# states, so a store record left behind by a since-removed
# collector - no collector in the config owns it - counts nothing
# and lists nothing.
my $stale = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config,
    indicators => [
        { name => 'tests.status',   icon => 'T', label => 'tests.status',   status => 'running' },
        { name => 'removed.status', icon => 'R', label => 'removed.status', status => 'ok' },
    ],
    platform => 'macos',
);
is_deeply(
    ( $stale->[0] || {} )->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'stale record: a store record for a removed collector counts nothing',
);
is_deeply(
    [ map { $_->{name} } @{ ( $stale->[0] || {} )->{menu} || [] } ],
    ['tests.status'],
    'stale record: a store record for a removed collector lists nothing',
);

# Membership is fixed at service start (ruled): the click list
# holds the opted-in set as the service starts. What updates
# live is the title counts and each listed collector's status.
# A mid-service change to the opt-in set - build.status gaining
# macmenu in the config the runner holds - does not alter the
# list until the service restarts; a fresh runner over the
# changed config lists it.
my $frozen_dir    = tempdir( CLEANUP => 1 );
my $frozen_worker = File::Spec->catfile( $frozen_dir, 'fake-frozen-worker.pl' );
my $frozen_seen   = File::Spec->catfile( $frozen_dir, 'items.log' );
{
    open my $fh, '>', $frozen_worker or die "Unable to write fake frozen worker '$frozen_worker': $!";
    print {$fh} "use strict;\nuse warnings;\nmy (\$out) = \@ARGV;\nlocal \$/;\nmy \$json = <STDIN>;\nopen my \$ofh, '>>', \$out or die \$!;\nprint {\$ofh} \$json, \"\\n\";\nclose \$ofh;\nwhile (1) { sleep 5 }\n"
      or die "Unable to write fake frozen worker '$frozen_worker': $!";
    close $fh or die "Unable to close fake frozen worker '$frozen_worker': $!";
}

sub _last_frozen_summary {
    return undef if !-f $frozen_seen;
    open my $fh, '<', $frozen_seen or return undef;
    my @lines = <$fh>;
    close $fh;
    my $last = pop @lines;
    return undef if !defined $last || $last eq '';
    my $items = eval { JSON::XS->new->utf8->decode($last) } or return undef;
    return $items->[0];
}

sub _wait_for_frozen {
    my ($check) = @_;
    for my $attempt ( 1 .. 50 ) {
        my $seen = _last_frozen_summary();
        return $seen if $seen && $check->($seen);
        select( undef, undef, undef, 0.1 );
    }
    return undef;
}

my @frozen_collectors = (
    { name => 'build.status', indicator => { icon => 'B' } },
    { name => 'tests.status', indicator => { macmenu => JSON::XS::true, icon => 'T' } },
);
my $frozen_config = { collectors => \@frozen_collectors };
_set_status( 'tests.status', 'running' );
_set_status( 'build.status', 'ok' );
my $frozen_runner = Developer::Dashboard::SystemMenu::Runner->new(
    config         => $frozen_config,
    store          => $store,
    platform       => 'macos',
    worker_command => [ $^X, $frozen_worker, $frozen_seen ],
);
ok( $frozen_runner->start, 'frozen membership: the menu worker starts over the starting opt-in set' );
my $at_start = _wait_for_frozen( sub { $_[0]->{counts} && $_[0]->{counts}{collecting} == 1 } );
is_deeply(
    [ map { $_->{name} } @{ ( $at_start || {} )->{menu} || [] } ],
    ['tests.status'],
    'frozen membership: at start the list holds tests.status only',
);

# Mid-service: build.status gains macmenu in the very config the
# runner holds, and tests.status finishes well. A refresh must
# move the counts and the listed status, and must not admit
# build.status to the list.
$frozen_collectors[0]{indicator}{macmenu} = JSON::XS::true;
_set_status( 'tests.status', 'ok' );
my $frozen_refresh_ok = eval { $frozen_runner->refresh; 1 };
ok( $frozen_refresh_ok, 'frozen membership: the runner refreshes after the mid-service opt-in change' );
my $after_change = _wait_for_frozen( sub { $_[0]->{counts} && $_[0]->{counts}{good} == 1 } );
ok( $after_change, 'frozen membership: the title counts still update live (good 1 after tests.status finishes well)' );
is_deeply(
    [ map { $_->{name} } @{ ( $after_change || {} )->{menu} || [] } ],
    ['tests.status'],
    'frozen membership: build.status, opted in mid-service, does not join the list until a restart',
);
is( ( ( $after_change || {} )->{menu} || [] )->[0]{status}, 'ok',
    'frozen membership: the listed collector status updates live to ok' );
ok( $frozen_runner->stop, 'frozen membership: stop ends the worker' );

my $restarted_runner = Developer::Dashboard::SystemMenu::Runner->new(
    config         => $frozen_config,
    store          => $store,
    platform       => 'macos',
    worker_command => [ $^X, $frozen_worker, $frozen_seen ],
);
ok( $restarted_runner->start, 'frozen membership: a restarted service starts over the changed opt-in set' );
my $after_restart = _wait_for_frozen(
    sub {
        my @names = map { $_->{name} } @{ $_[0]->{menu} || [] };
        return @names == 2 && $_[0]->{counts} && $_[0]->{counts}{good} == 2;
    }
);
is_deeply(
    [ map { $_->{name} } @{ ( $after_restart || {} )->{menu} || [] } ],
    [ 'build.status', 'tests.status' ],
    'frozen membership: after the restart the list holds both opted-in collectors in configuration order',
);
ok( $restarted_runner->stop, 'frozen membership: the restarted worker stops cleanly' );

done_testing();

__END__

=head1 NAME

t/1070-system-menu-macmenu.t - pins for the macOS system menu opt-in and its D2 summary item

=head1 PURPOSE

Pins item 86's behaviour: one D2 item in the macOS menu bar carrying
four live counts of the collectors that opted in through a macmenu
true key in their own indicator hash, with a click list of those
collectors, and no item at all when nothing opts in.

=head1 WHY IT EXISTS

The shipped system menu machinery reads a top-level indicators
array with platform booleans, so a collector-side setting never
reaches the menu and a collector can appear there only through a
second, separate declaration. These pins hold the specified
behaviour before the implementation moves, so the fix is judged
against them.

=head1 WHEN TO USE

Run when changing the system menu projection, the runner's
lifecycle, the indicator store's collector sync, or the macmenu
opt-in. The deciding desktop proof is separate: it runs on a Mac
with the terminal and browser closed.

=head1 HOW TO USE

Run the file directly with prove from the repository root. It
builds a throwaway indicator store under a temporary home, syncs
Michael's example collectors into it, and drives the projection,
the dashboard and prompt surfaces, and the runner with a fake menu
worker. No native menu is started.

=head1 WHAT USES IT

The item 86 TDD branch carries this file; the implementation is
judged against it on the Linux AMD64 proof leg, and the Mac node
proof covers the desktop visibility this file cannot.

=head1 EXAMPLES

    prove -Ilib t/1070-system-menu-macmenu.t

On current master the macOS menu pins fail, because the projection
ignores the collectors' macmenu keys entirely; the surface pins for
the dashboard and prompt pass, because those surfaces already read
the store the way the criteria require.

=cut
