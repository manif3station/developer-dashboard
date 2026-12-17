use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Collector    ();
use Developer::Dashboard::FileRegistry ();
use Developer::Dashboard::PathRegistry ();
use Developer::Dashboard::GoRoutine    ();
use Developer::Dashboard::SystemMenu   ();
use JSON::XS ();

# Issue 551 pins: the optional system menu can never stop the
# dashboard, and its loss is never silent or permanent.
#
# From investigation 536, live at master: a menu instance lock
# failure dies in Runner start, before run_with ever calls the
# serving callback, so an optional surface stops the whole
# dashboard; a worker killed under a live service is never
# re-watched, so the menu is gone for ever with no message; a
# collector named D2 collides with the hardcoded summary root
# and System::Menu dies on the duplicate name, taking the whole
# menu; and hover hint and detail are unbounded, recomposed
# every poll from however much a collector captured.
#
# Rulings (Ryan, 17 Dec 2026): a dead worker is restarted with
# bounded backoff, so restart cannot spin; the hint is capped
# at 500 bytes and the detail at 64 KB, head and tail behind a
# named marker carrying the true byte count; the root carries
# a reserved internal identity no collector can take, and a
# collector named D2 keeps its name. Menu failure is isolated
# and loudly surfaced: the dashboard always serves.
#
# The menu caps its own read on purpose. Issue 552 caps
# collector output at the command runner, but captures can
# predate that cap or arrive by another writer, so these pins
# stage the capture through the collector store directly,
# behind the runner, and judge the wire payloads.
#
# Runner cells are POSIX: they kill a real fake worker process
# and stage a directory where the lock record must land. The
# Windows menu routes carry their own lifecycle; the D2 and
# payload cells run everywhere.

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

sub _write {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text or die "write $path: $!";
    close $fh or die "close $path: $!";
    return $path;
}

# Each entry line is "pid epoch": the worker publishes when it
# entered, so restart gaps are read from the artefacts, never
# from the test's own polling clock.
sub _entry_rows {
    my ($file) = @_;
    return () if !open my $fh, '<', $file;
    my @rows;
    while ( my $line = <$fh> ) {
        push @rows, [ $1 + 0, $2 + 0 ]
          if $line =~ /\A([0-9]+) ([0-9]+(?:\.[0-9]+)?)/;
    }
    close $fh;
    return @rows;
}

sub _entries {
    my ($file) = @_;
    return map { $_->[0] } _entry_rows($file);
}

# No worker of these pids stands, inside a bounded wait. The
# judgement is the product's own process_running, which reads
# a zombie as ended, not a bare kill 0.
sub _all_gone {
    my (@pids) = @_;
    my $until = Time::HiRes::time() + 10;
    while ( Time::HiRes::time() < $until ) {
        return 1
          if !grep { Developer::Dashboard::GoRoutine::process_running($_) } @pids;
        select undef, undef, undef, 0.1;
    }
    return !grep { Developer::Dashboard::GoRoutine::process_running($_) } @pids;
}

# The instance record claims nobody: missing or empty.
sub _record_clear {
    my ($lock) = @_;
    return 1 if !-f $lock;
    open my $fh, '<', $lock or return 0;
    local $/;
    my $text = <$fh>;
    close $fh;
    return !defined $text || $text !~ /[0-9]/ ? 1 : 0;
}

sub _wait_entries {
    my ( $file, $want, $seconds ) = @_;
    my $until = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $until ) {
        return 1 if _entries($file) >= $want;
        select undef, undef, undef, 0.1;
    }
    return _entries($file) >= $want ? 1 : 0;
}

{ package Local::Menu551Store;
  sub new { bless {}, shift }
  sub list_indicators { return ( { name => 'build', icon => 'B', status => 'ok' } ) }
}

# A fake menu worker in t/1144's shape: it reads the items JSON
# from stdin, records its own pid as one entry line, then either
# stands until killed or, in the dying shape, stands just long
# enough for the start to complete and then ends, every time.
sub _worker_command {
    my ( $dir, $mode ) = @_;
    my $entries = File::Spec->catfile( $dir, 'entries' );
    my $worker  = _write( File::Spec->catfile( $dir, 'worker.pl' ), <<'WORKER' );
use strict;
use warnings;
my ( $entries, $mode ) = @ARGV;
local $/;
my $json = <STDIN>;
open my $fh, '>>', $entries or die "entries: $!";
require Time::HiRes;
print {$fh} "$$ ", Time::HiRes::time(), "\n";
close $fh;
if ( $mode eq 'dying' ) { sleep 2; exit 1; }
while (1) { sleep 1; }
WORKER
    return ( [ $^X, $worker, $entries, $mode ], $entries );
}

sub _runner {
    my ($command) = @_;
    require Developer::Dashboard::SystemMenu::Runner;
    return Developer::Dashboard::SystemMenu::Runner->new(
        config => { collectors => [
            { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
        ] },
        platform       => 'macos',
        store          => Local::Menu551Store->new,
        worker_command => $command,
    );
}

SKIP: {
    skip 'runner lifecycle cells stage POSIX processes', 23
      if $^O eq 'MSWin32';

    # --- Lock failure: the dashboard always serves ------------
    # A directory stands where the instance record must be
    # written, so the record write fails for any account,
    # root included, where a chmod staging would not. The
    # callback stands the serving result as JSON, the shape
    # the foreground service answers in; it is the callback's
    # own payload, not a real web route, and the pin is that
    # it arrives whole and decodes alive over the menu loss.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        make_path($lock);
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        ok( -d $lock, 'lock premise: a directory stands at the lock record path' );
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $served = 0;
        my ( $result, $error );
        my ( undef, $stderr ) = capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    $served = 1;
                    return JSON::XS->new->canonical->encode(
                        { alive => 1, service => 'dashboard' } );
                } );
            };
            $error = $@;
        };
        ok( $served,
            'lock failure: the serving callback still runs, an optional '
              . 'menu never blocks serving' )
          or diag "error: $error";
        my $payload = defined $result
          ? eval { JSON::XS->new->decode($result) } : undef;
        ok( $payload && $payload->{alive} && $payload->{service} eq 'dashboard',
            'lock failure: the serving JSON arrives whole and decodes '
              . 'alive over the menu loss' );
        like( $stderr, qr/menu/i,
            'lock failure: the menu loss is surfaced loudly on stderr, '
              . 'never silent' );
        is( scalar( _entries($entries) ), 0,
            'lock cleanup: no worker was left standing by the failed start' );
    }

    # --- Normal ending: cleanup whole -------------------------
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $runner = _runner($command);
        my ( $stood, $items_file );
        my $result = eval {
            $runner->run_with( sub {
                $stood = _wait_entries( $entries, 1, 20 );
                $items_file = $runner->{items_file};
                return 'served';
            } );
        };
        my $error = $@;
        ok( $stood, 'normal premise: the worker entered and stood' );
        is( $result, 'served', 'normal: the service result stands' )
          or diag "error: $error";
        ok( _all_gone( _entries($entries) ),
            'normal cleanup: no worker stands after the service ends' );
        ok( _record_clear($lock),
            'normal cleanup: no instance record claims a worker' );
        ok( $items_file && !-e $items_file,
            'normal cleanup: the items file is removed' );
    }

    # --- Worker death: restarted twice, gaps growing ----------
    # Backoff is judged by its shape, not its numbers: the
    # second death-to-entry gap must be plainly greater than
    # the first. Plain greater, no margin, so a loaded leg
    # that stretches both gaps still judges the growth the
    # watcher chose; a fixed-interval watcher fails it.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $runner = _runner($command);
        my ( $stood, $restarted, $again, $items_file );
        my @deaths;
        my $result = eval {
            $runner->run_with( sub {
                $stood = _wait_entries( $entries, 1, 20 );
                my ($first) = _entries($entries);
                push @deaths, Time::HiRes::time();
                kill 'KILL', $first if $first;
                $restarted = _wait_entries( $entries, 2, 30 );
                if ($restarted) {
                    my ( undef, $second ) = _entries($entries);
                    push @deaths, Time::HiRes::time();
                    kill 'KILL', $second if $second;
                    $again = _wait_entries( $entries, 3, 40 );
                }
                $items_file = $runner->{items_file};
                return 'served';
            } );
        };
        my $error = $@;
        my @rows = _entry_rows($entries);
        my %distinct = map { $_->[0] => 1 } @rows;
        ok( $stood, 'restart premise: the first worker entered and stood' );
        ok( $restarted,
            'worker killed under a live service: a new worker enters '
              . 'inside 30 seconds, the loss is not permanent' );
        ok( $again && @rows >= 3 && keys(%distinct) >= 3,
            'restart twice: the second death is restarted too, every '
              . 'worker a new process' );
        my $growing = 0;
        my ( $gap1, $gap2 );
        if ( @rows >= 3 && @deaths >= 2 ) {
            $gap1 = $rows[1][1] - $deaths[0];
            $gap2 = $rows[2][1] - $deaths[1];
            $growing = $gap2 > $gap1 ? 1 : 0;
        }
        ok( $growing,
            'backoff grows: the second restart gap is greater than '
              . 'the first, read from the published entry times' )
          or diag 'gaps: ' . ( defined $gap1 ? "$gap1 then $gap2" : 'no restarts' );
        is( $result, 'served',
            'restart: the service completes and its result stands' )
          or diag "error: $error";
        ok( _all_gone( map { $_->[0] } @rows ),
            'restart cleanup: no worker of any generation stands after' );
        ok( _record_clear($lock),
            'restart cleanup: no instance record claims a worker' );
        ok( !$items_file || !-e $items_file,
            'restart cleanup: the items file is removed' );
    }

    # --- Restart cannot spin ----------------------------------
    # The worker ends two seconds after every entry. A watcher
    # with no backoff or cap would stand a process every few
    # seconds for the life of the service; bounded, growing
    # backoff keeps the entries in this window small, and the
    # service completes either way.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'dying' );
        my $result = eval {
            _runner($command)->run_with( sub {
                _wait_entries( $entries, 1, 20 );
                sleep 18;
                return 'served';
            } );
        };
        my $error = $@;
        my @pids = _entries($entries);
        ok( @pids >= 1, 'spin premise: the dying worker entered at least once' );
        cmp_ok( scalar(@pids), '<=', 6,
            'spin: a worker that ends every time is restarted with '
              . 'bounded backoff, at most six entries in the window' )
          or diag 'entries: ' . scalar(@pids);
        is( $result, 'served',
            'spin: the service still completes over a dying menu' )
          or diag "error: $error";
        ok( _all_gone(@pids),
            'spin cleanup: no dying worker stands after the service' );
        ok( _record_clear($lock),
            'spin cleanup: no instance record claims a worker' );
    }
}

# --- A collector named D2 -------------------------------------
{
    my $config = { collectors => [
        { name => 'D2',    indicator => { macmenu => 1, icon => 'D' } },
        { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
    ] };
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [
            { name => 'D2',    icon => 'D', status => 'ok' },
            { name => 'build', icon => 'B', status => 'ok' },
        ],
        platform => 'macos',
    );
    ok( $items && @{$items} == 1, 'D2 premise: one summary item is projected' );
    my $wire = Developer::Dashboard::SystemMenu->wire_items($items);
    my @names = ( $wire->[0]{name}, map { $_->{name} } @{ $wire->[0]{menu} } );
    my %seen;
    my @duplicates = grep { $seen{$_}++ } @names;
    is( scalar(@duplicates), 0,
        'D2: every wire name is unique, root included, so the menu '
          . 'validation has no duplicate to die on' )
      or diag 'names: ' . join( ', ', @names );
    ok( ( grep { $_->{name} eq 'D2' } @{ $wire->[0]{menu} } ),
        'D2: the collector keeps its own name in the menu' );
    ok( ( grep { $_->{name} eq 'build' } @{ $wire->[0]{menu} } ),
        'D2: the ordinary collector stands beside it, whole menu intact' );
    isnt( $wire->[0]{name}, 'D2',
        'D2: the root carries a reserved internal identity, not a '
          . 'name a collector can take' );

    my $refreshed = Developer::Dashboard::SystemMenu->refresh_summary(
        $items->[0],
        [ { name => 'D2', last_exit_code => 0 },
          { name => 'build', last_exit_code => 0 } ],
    );
    isnt( $refreshed->{name}, 'D2',
        'D2: the refreshed summary keeps the reserved root identity, '
          . 'the poll never rebuilds the collision' );
    ok( $items->[0]{name} eq $wire->[0]{name}
          && $wire->[0]{name} eq $refreshed->{name}
          && $wire->[0]{name} ne 'D2',
        'D2: one reserved identity across projection, wire and '
          . 'refresh, so every lookup finds the same root' )
      or diag 'names: ' . join( ', ',
        $items->[0]{name}, $wire->[0]{name}, $refreshed->{name} );

    SKIP: {
        my $loaded = eval { require Developer::Dashboard::System::Menu; 1 };
        skip 'System::Menu XS bundle not loadable on this leg', 1 if !$loaded;
        my ( %seen_names, %built );
        my $ok = eval {
            Developer::Dashboard::System::Menu::menu()
              ->_build_item( $wire->[0], undef, \%seen_names, \%built, 0 );
            1;
        };
        ok( $ok,
            'D2: the real System::Menu item build accepts the wire whole' )
          or diag $@;
    }
}

# --- Hint and detail capped -----------------------------------
{
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $collectors = Developer::Dashboard::Collector->new(
        files => $files, paths => $paths );

    my $huge = 'HEADMARK ' . ( 'x' x 2000 ) . "\n"
      . ( 'y' x 300_000 ) . "\nTAILMARK\n";
    my $total = length $huge;
    my $small = "SMALL_ONE\nSMALL_TWO\n";
    for my $case ( [ huge => $huge ], [ small => $small ] ) {
        my ( $name, $text ) = @{$case};
        $collectors->write_job( $name, {
            name => $name, command => 'true', cwd => $home,
            indicator => { macmenu => 1, icon => 'H' },
        } );
        $collectors->write_result( $name,
            exit_code => 0, stdout => $text, stderr => '' );
    }
    is( length( $collectors->read_output('huge')->{stdout} ), $total,
        'cap premise: the huge capture stands whole in the store, '
          . 'behind any runner cap' );

    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config => { collectors => [
            { name => 'huge',  indicator => { macmenu => 1, icon => 'H' } },
            { name => 'small', indicator => { macmenu => 1, icon => 'S' } },
        ] },
        indicators => [
            { name => 'huge',  icon => 'H', status => 'ok' },
            { name => 'small', icon => 'S', status => 'ok' },
        ],
        platform => 'macos',
    );
    my $wire = Developer::Dashboard::SystemMenu->wire_items($items);
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    my $detail = $entry{huge}{detail};
    my $hint   = $entry{huge}{hint};

    cmp_ok( length($detail), '<=', 65_536 + 500,
        'detail: capped at the 64 KB order, marker included' )
      or diag 'detail bytes: ' . length($detail);
    cmp_ok( length($detail), '>=', 60_000,
        'detail: the kept head and tail are substantial, not tokens' );
    like( $detail, qr/\AHEADMARK /, 'detail: the head stands' );
    like( $detail, qr/TAILMARK\n\z/,
        'detail: the tail stands, where the error usually is' );
    like( $detail, qr/elided|truncated/i,
        'detail: the elision is named, never silent' );
    like( $detail, qr/$total/,
        'detail: the marker carries the true byte count' );

    cmp_ok( length($hint), '<=', 500 + 200,
        'hint: capped at the 500 byte order, marker included' )
      or diag 'hint bytes: ' . length($hint);
    like( $hint, qr/\Aok - captured /,
        'hint: the status and capture time still lead' );
    like( $hint, qr/HEADMARK/, 'hint: the first captured text still shows' );

    is( $entry{small}{detail}, $small,
        'under the caps: the detail is byte exact, no marker invented' );
    like( $entry{small}{hint}, qr/SMALL_ONE/,
        'under the caps: the hint keeps its standing shape' );
}

done_testing();

__END__

=head1 NAME

t/1176-issue551-menu-isolation.t - issue 551 pins: menu failure isolated, worker restarted with bounded backoff, reserved root identity, hint and detail capped

=head1 PURPOSE

Pins the optional system menu against investigation 536: a lock
failure that stopped the dashboard before serving, a killed
worker never re-watched, a collector named D2 colliding with
the hardcoded root and taking the whole menu, and unbounded
hover hint and detail recomposed every poll.

=head1 WHY IT EXISTS

Live at master: Runner start dies on the instance record write
inside run_with, so the serving callback never runs; nothing
watches the worker after the start, so its death is permanent
and silent; the summary root is named D2 in the projection and
the refresh, and System::Menu dies on a duplicate menu name;
and _entry_payloads hands the wire the whole capture and a
first line of any length.

=head1 WHEN TO USE

Run it when changing the system menu runner lifecycle, the
summary projection or refresh, the wire payloads, or the menu
item validation.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1176-issue551-menu-isolation.t

The runner cells stage a real fake worker on the lock-path seam
in their own temp directories: a directory at the lock record
path, a worker killed under a live callback, and a worker that
ends two seconds after every entry. The D2 cell projects and
wires a collector named D2 beside an ordinary one and runs the
real System::Menu item build where the XS bundle loads. The
payload cells stage a capture through the collector store
directly, behind any command runner cap, and judge the wire
hint and detail beside an under-cap control.

=head1 WHAT USES IT

The issue 551 TDD cycle: these pins first, then menu failure
isolation, bounded restart, the reserved root identity and
the payload caps, the neighbour set and the branch proof.

=head1 EXAMPLES

The lock record path is a directory: the serving callback
still runs, its result stands, and the menu loss is named on
stderr, where at master the start died and nothing served.

A collector named D2 stands in the menu under its own name,
the root under a reserved identity, and the real item build
accepts the wire whole.

A 302 KB capture wires a detail at the 64 KB order with head,
tail and the true byte count, and a hint at the 500 byte order.

Expected state: on the master this file was written against,
the lock, restart, D2 and cap cells fail and every premise,
spin bound and under-cap control passes.

=cut
