use strict;
use warnings;

use Test::More;
use JSON::XS ();

use Developer::Dashboard::SystemMenu;
use Developer::Dashboard::CronSchedule;

# Issue 446, clause 2: a cron collector that has not yet
# had its first run - its source record carries neither
# a last-started nor a last-completed stamp - reads
# paused inside its window. The refresh settles the
# pause judgement before the run state derives, and
# _job_paused_by_window's second return pauses any
# cron-scheduled collector whose record carries no
# stamps, inside the window as much as out of it. Under
# that limb the derived status is never reached, and the
# derived status for such a record is 'missing' - the
# store's own word for a collector that has never run,
# counted in the summary's not_started bucket wherever
# it is allowed to show.
#
# Michael's ruling (16 Dec 2026): a cron collector that
# has not yet had its first run shows its own
# not-started state inside the window; the pause icon
# alternative is refused. The pause treatment stands
# for a collector outside its window, unchanged. These
# pins judge the refresh layer, driving refresh_summary
# in its four-argument form as the live menu worker
# calls it, in Faye's and Maya's staged shapes.
#
# The clock discipline is t/1157's: expressions built
# relative to the run moment from one snapshot, and
# each clock-built phase re-reads the clock after
# computing its values, emitting visible skips where a
# boundary demonstrably crossed mid-phase. Every
# assertion stands at full strength wherever no
# crossing occurred.

my @now  = localtime();
my $hour = $now[2];
my $min  = $now[1];
my $wday = $now[6];

my %snapshot = ( min => $min, hour => $hour, wday => $wday );

sub _crossed {
    my (@fields) = @_;
    my @t = localtime();
    my %live = ( min => $t[1], hour => $t[2], wday => $t[6] );
    for my $f (@fields) {
        return 1 if $live{$f} != $snapshot{$f};
    }
    return 0;
}

sub _guarded {
    my ( $label, $fields, $code ) = @_;
    my @triples = $code->();
    my $crossed = _crossed( @{$fields} );
    for my $triple (@triples) {
        my ( $got, $exp, $name ) = @{$triple};
        if ($crossed) {
            SKIP: {
                skip "clock crossed a boundary during $label - the phase ran against a moved clock", 1;
                if ( defined $exp ) { is( $got, $exp, $name ) }
                else                { ok( $got, $name ) }
            }
        }
        elsif ( defined $exp ) { is( $got, $exp, $name ) }
        else                   { ok( $got, $name ) }
    }
}

my ( $m1, $m2 );
for my $pair ( [ 0, 30 ], [ 15, 45 ], [ 5, 35 ], [ 20, 50 ], [ 10, 40 ] ) {
    next if $min == $pair->[0] || $min == $pair->[1];
    ( $m1, $m2 ) = @{$pair};
    last;
}
my $sparse       = "$m1,$m2 $hour * * *";
my $outside_hour = ( $hour + 2 ) % 24;
my $outside      = "$m1,$m2 $outside_hour * * *";

my $stamp = '2026-12-16T10:00:00Z';

sub _refresh_for {
    my (%args) = @_;
    my $name = $args{name};
    my $collector = {
        name      => $name,
        cron      => $args{cron},
        indicator => { macmenu => JSON::XS::true, icon => 'W' },
    };
    my $config = { collectors => [$collector] };
    my $base   = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [],
        platform   => 'macos',
    )->[0];
    my $source = { name => $name, %{ $args{source} || {} } };
    return Developer::Dashboard::SystemMenu->refresh_summary(
        $base, [$source], [], $config );
}

sub _status_for {
    my (%args) = @_;
    my $refreshed = _refresh_for(%args);
    my ($entry) = grep { $_->{name} eq $args{name} } @{ $refreshed->{menu} || [] };
    return $entry ? $entry->{status} : undef;
}

# Pin 1: a sparse schedule inside its window at a
# non-firing minute, the record carrying neither stamp:
# the not-started state shows, not the pause. The
# stamped control on the same expression (pin 5) is
# what attributes this verdict to the stamps' absence
# rather than to the schedule.
_guarded( 'pin 1', [ 'min', 'hour' ], sub {
    return (
        [ Developer::Dashboard::CronSchedule::cron_expression_within_window_now($sparse), undef,
            'pin 1 premise: the sparse expression is inside its window now' ],
        [ !Developer::Dashboard::CronSchedule::cron_expression_matches_now($sparse), undef,
            'pin 1 premise: the sparse expression does not match the current minute' ],
        [ _status_for(
                name   => 'clause2.sparse.fresh',
                cron   => $sparse,
                source => { running => 0 },
            ),
            'missing',
            'pin 1: inside its window with no run yet, the collector reads missing, its not-started state, not paused' ],
    );
} );

# Pin 2: Maya's staged shape - an every-minute schedule,
# an empty record. The matcher passing at any moment
# puts the window beyond argument. Built from no clock
# field, so it stands outside the guard.
is(
    _status_for(
        name   => 'clause2.everyminute.fresh',
        cron   => '* * * * *',
        source => { running => 0 },
    ),
    'missing',
    'pin 2: an every-minute collector with no run yet reads missing, not paused'
);

# Pin 3: the running shape with no stamps - a run in
# flight on a record that carries no stamp yet. Its
# run state shows; pins 1 and 2 differ from it only in
# the running flag, which is what carries the verdict.
_guarded( 'pin 3', [ 'min', 'hour' ], sub {
    return (
        [ Developer::Dashboard::CronSchedule::cron_expression_within_window_now($sparse), undef,
            'pin 3 premise: the sparse expression is inside its window now' ],
        [ _status_for(
                name   => 'clause2.sparse.running',
                cron   => $sparse,
                source => { running => 1 },
            ),
            'running',
            'pin 3: a run in flight with no stamps yet reads running inside its window, not paused' ],
    );
} );

# Pin 4: the guard - the same empty record outside its
# window still reads paused, exactly as today. Pins 2
# and 4 share the record and differ only in the window
# position, which is what discriminates the two limbs.
_guarded( 'pin 4', ['hour'], sub {
    return (
        [ !Developer::Dashboard::CronSchedule::cron_expression_within_window_now($outside), undef,
            'pin 4 premise: the outside expression is outside its window now' ],
        [ _status_for(
                name   => 'clause2.outside.fresh',
                cron   => $outside,
                source => { running => 0 },
            ),
            'paused',
            'pin 4: outside its window with no run yet, the collector still reads paused' ],
    );
} );

# Pin 5: the stamped guards inside the window - the
# shapes clause 1 settled, which this clause must not
# move: a clean last run reads ok, a run in flight with
# its stamp reads running.
_guarded( 'pin 5', [ 'min', 'hour' ], sub {
    return (
        [ _status_for(
                name   => 'clause2.sparse.clean',
                cron   => $sparse,
                source => {
                    running           => 0,
                    last_exit_code    => 0,
                    last_started_at   => $stamp,
                    last_completed_at => $stamp,
                },
            ),
            'ok',
            'pin 5: inside its window with a clean last run, the collector reads ok, as clause 1 left it' ],
        [ _status_for(
                name   => 'clause2.sparse.flight',
                cron   => $sparse,
                source => {
                    running         => 1,
                    last_started_at => $stamp,
                },
            ),
            'running',
            'pin 5: inside its window with a run in flight, the collector reads running, as clause 1 left it' ],
    );
} );

# Pin 6: the guard on the counts - the summary counts
# carry the not-started entry in the not_started
# bucket, and in no other. (The bucket routing already
# counts any non-run status as not started, 'paused'
# included; what the ruling changes is the status the
# entry itself presents, which is what the detail
# window reads. This pin keeps the fix from moving
# the counts while it moves the status.)
{
    my $refreshed = _refresh_for(
        name   => 'clause2.counts.fresh',
        cron   => '* * * * *',
        source => { running => 0 },
    );
    my $counts = $refreshed->{counts} || {};
    is( $counts->{not_started} || 0, 1, 'pin 6: the not-started entry counts in the not_started bucket' );
    is( ( $counts->{good} || 0 ) + ( $counts->{done} || 0 ) + ( $counts->{collecting} || 0 ),
        0, 'pin 6: the not-started entry counts in no other bucket' );
}

done_testing();

__END__

=head1 NAME

t/1162-issue446-not-started-window.t - pins the not-started state for a cron collector inside its window (issue 446, clause 2)

=head1 PURPOSE

Pins Michael's ruling that a cron collector which has
not yet had its first run shows its own not-started
state inside its window, while the pause treatment
stands outside the window unchanged. The not-started
state is the derived status 'missing' - the store's
own word for a collector that has never run - which
the pause judgement's no-stamps limb pre-empts today.

=head1 WHY IT EXISTS

Clause 1 of issue 446 settled window membership
against due-ness; clause 2 was left as Michael's
product call, with the not-started shape pinned as it
stood (paused) in t/1157's phase 6. The ruling landed
on 16 Dec 2026: the distinct not-started state inside
the window, the pause icon refused. This file is the
ruling as pins, and t/1157's phase 6 is re-pinned to
the same expectation on the same branch.

=head1 WHEN TO USE

Run it when changing SystemMenu's refresh or the pause
judgement, alongside t/1157.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1162-issue446-not-started-window.t

The file drives refresh_summary in its four-argument
form, as the live menu worker calls it, with cron
expressions built relative to the run moment from one
clock snapshot and t/1157's skip-on-crossing guard on
the clock-built phases.

=head1 WHAT USES IT

The issue 446 clause 2 TDD cycle: these pins first,
then the pause judgement's no-stamps limb, then the
neighbour set (t/1018, t/1085, t/1157 and the
system-menu files) and the branch proof.

=head1 EXAMPLES

A newly added collector on the expression
"0,30 9 * * *" that has never run reads missing when
the menu refreshes at 09:41 - inside its window, in
its not-started state.

The same collector read at 11:41, outside its window,
reads paused, and the same collector after its first
clean run reads ok at either position inside the
window.

Expected state: on the master this file was written
against, pins 1, 2 and 3 fail (the entry reads paused)
and pins 4, 5 and 6 pass. Once the no-stamps limb
stops pre-empting the derived state inside the
window, the file passes in full.

=cut
