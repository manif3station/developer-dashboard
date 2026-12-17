use strict;
use warnings;

use Test::More;
use JSON::XS ();

use Developer::Dashboard::SystemMenu;
use Developer::Dashboard::CronSchedule;

# Issue 446, clause 1: a cron collector inside its window
# shows the pause icon at non-firing minutes. The menu
# refresh settles each entry's status through
# _job_paused_by_window, which returns true whenever
# CronSchedule::cron_expression_matches_now is false -
# and that matcher answers whether a firing is due THIS
# MINUTE, not whether now is inside the schedule's
# window. Due-ness is not window membership: for a
# schedule firing at :00 and :30 the entry reads paused
# at every other minute of its active hour, with a clean
# last run and with a run in flight, and the derived run
# state is never reached.
#
# The pins drive refresh_summary in its four-argument
# form, as the live menu worker calls it, so the status
# judged is the refresh layer's - the sole live judge of
# the pause face (the sync layer's identical question is
# neutralised by the store's preserve machinery, staged
# in the ticket's investigation and not re-pinned here).
#
# The window is read from the wall clock and there is no
# clock injection seam, so the expressions are built
# relative to the run moment, as t/1018 builds them: the
# sparse pair fires twice in the current hour at minutes
# that are not the current minute (the premise asserts
# the matcher itself says so), the firing control fires
# this very minute, and '* * * * *' fires every minute.
# Clause 2 - the not-started limb, no run stamps - was
# Michael's open product call when clause 1 was built,
# and phase 6 pinned the shape as it stood then. His
# ruling landed on 16 Dec 2026 (a not-yet-started cron
# collector shows its own not-started state inside the
# window; the pause icon is refused), superseding
# clause 1's criterion 3 for that shape: phase 6 is
# re-pinned to the ruling on the clause 2 branch, and
# t/1162 carries the clause's own pins.
#
# The clock guard (CodeRabbit finding on PR 489, staged
# and upheld): the expressions are built from one
# snapshot while the library reads the live clock at
# every call, so a minute or hour boundary crossed
# mid-run leaves a phase judging a different minute than
# its construction - every such crossing is a false red,
# never a false green. Each guarded phase therefore
# computes its values first, then re-reads the clock:
# where a field the phase's expressions are built from
# has moved since the snapshot, the phase's assertions
# are emitted as visible skips naming the crossing, and
# everywhere else they stand at full strength.

my @now  = localtime();
my $hour = $now[2];
my $min  = $now[1];
my $wday = $now[6];    # 0 is Sunday, as cron counts it.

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

# _guarded($label, \@fields, $code)
# $code returns assertion triples [got, expected, name],
# expected undef meaning a plain ok on got. The triples
# are asserted at full strength, unless a clock field
# named in \@fields moved between the snapshot and the
# phase's own calls - then each is emitted as a skip
# naming the crossing, visible in the output.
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
my $sparse        = "$m1,$m2 $hour * * *";
my $firing        = "$min $hour * * *";
my $outside_hour  = ( $hour + 2 ) % 24;
my $outside       = "$m1,$m2 $outside_hour * * *";
my $other_weekday = ( $wday + 2 ) % 7;
my $wrong_day     = "$m1,$m2 $hour * * $other_weekday";

my $stamp = '2026-12-16T10:00:00Z';

sub _status_for {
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
    my $refreshed = Developer::Dashboard::SystemMenu->refresh_summary(
        $base, [$source], [], $config );
    my ($entry) = grep { $_->{name} eq $name } @{ $refreshed->{menu} || [] };
    return $entry ? $entry->{status} : undef;
}

# Phase 1: a sparse schedule, last run clean, read at a
# non-firing minute inside its window: the derived
# status shows, not the pause.
_guarded( 'phase 1', [ 'min', 'hour' ], sub {
    return (
        [ !Developer::Dashboard::CronSchedule::cron_expression_matches_now($sparse), undef,
            'phase 1 premise: the sparse expression does not match the current minute' ],
        [ _status_for(
                name   => 'sparse.clean',
                cron   => $sparse,
                source => {
                    running           => 0,
                    last_exit_code    => 0,
                    last_started_at   => $stamp,
                    last_completed_at => $stamp,
                },
            ),
            'ok',
            'phase 1: inside its window at a non-firing minute, a clean last run reads ok, not paused' ],
    );
} );

# Phase 2: the same schedule with a run in flight at a
# non-firing minute: running - the pause judgement must
# not override a live run.
_guarded( 'phase 2', [ 'min', 'hour' ], sub {
    return (
        [ _status_for(
                name   => 'sparse.flight',
                cron   => $sparse,
                source => {
                    running         => 1,
                    last_started_at => $stamp,
                },
            ),
            'running',
            'phase 2: inside its window at a non-firing minute, a run in flight reads running, not paused' ],
    );
} );

# Phase 3: the same schedule, last run failed, at a
# non-firing minute inside its window: error.
_guarded( 'phase 3', [ 'min', 'hour' ], sub {
    return (
        [ _status_for(
                name   => 'sparse.failed',
                cron   => $sparse,
                source => {
                    running           => 0,
                    last_exit_code    => 3,
                    last_started_at   => $stamp,
                    last_completed_at => $stamp,
                },
            ),
            'error',
            'phase 3: inside its window at a non-firing minute, a failed last run reads error, not paused' ],
    );
} );

# Phase 4: controls. At a firing minute the derived
# status already shows today; an every-minute schedule
# shows it at any minute. Both must stand unchanged.
# The every-minute control is built from no clock field
# and stands outside the guard.
_guarded( 'phase 4', [ 'min', 'hour' ], sub {
    return (
        [ Developer::Dashboard::CronSchedule::cron_expression_matches_now($firing), undef,
            'phase 4 premise: the control expression matches the current minute' ],
        [ _status_for(
                name   => 'control.firing',
                cron   => $firing,
                source => {
                    running           => 0,
                    last_exit_code    => 0,
                    last_started_at   => $stamp,
                    last_completed_at => $stamp,
                },
            ),
            'ok',
            'phase 4: at a firing minute the clean run reads ok, as today' ],
    );
} );
is(
    _status_for(
        name   => 'control.everyminute',
        cron   => '* * * * *',
        source => {
            running           => 0,
            last_exit_code    => 0,
            last_started_at   => $stamp,
            last_completed_at => $stamp,
        },
    ),
    'ok',
    'phase 4: an every-minute schedule reads ok, as today'
);

# Phase 5: outside its window - the firing hour is two
# hours away - the same collector with the same clean
# record still reads paused, exactly as today. Only the
# hour field can move this phase's verdicts.
_guarded( 'phase 5', ['hour'], sub {
    return (
        [ !Developer::Dashboard::CronSchedule::cron_expression_matches_now($outside), undef,
            'phase 5 premise: the outside-window expression does not match the current minute' ],
        [ _status_for(
                name   => 'sparse.outside',
                cron   => $outside,
                source => {
                    running           => 0,
                    last_exit_code    => 0,
                    last_started_at   => $stamp,
                    last_completed_at => $stamp,
                },
            ),
            'paused',
            'phase 5: outside its window the collector still reads paused' ],
    );
} );

# Phase 6: the not-started shape - matching now, no run
# stamps at all. As built for clause 1 this pin held
# the shape at paused, a guard under criterion 3;
# Michael's clause 2 ruling (16 Dec 2026) supersedes
# that criterion, and the pin is re-pinned to the
# ruling: inside the window the shape reads missing,
# its own not-started state. Its expression is built
# from no clock field and stands outside the guard.
is(
    _status_for(
        name   => 'fresh.unstarted',
        cron   => '* * * * *',
        source => { running => 0 },
    ),
    'missing',
    'phase 6: the not-started shape reads missing inside its window (clause 2, as ruled)'
);

# Phase 7: a weekday-restricted schedule read on a
# non-firing day, inside its firing hour, at a
# non-firing minute: outside its window by the day
# limb, whatever the hour says, and paused.
_guarded( 'phase 7', [ 'hour', 'wday' ], sub {
    return (
        [ !Developer::Dashboard::CronSchedule::cron_expression_matches_now($wrong_day), undef,
            'phase 7 premise: the weekday-restricted expression does not match today' ],
        [ _status_for(
                name   => 'sparse.wrongday',
                cron   => $wrong_day,
                source => {
                    running           => 0,
                    last_exit_code    => 0,
                    last_started_at   => $stamp,
                    last_completed_at => $stamp,
                },
            ),
            'paused',
            'phase 7: on a non-firing day the collector reads paused, outside its window by the day limb' ],
    );
} );

done_testing();

__END__

=head1 NAME

t/1157-system-menu-cron-window-membership.t - pins the cron window membership judgement behind the menu pause face (issue 446, clause 1)

=head1 PURPOSE

Pins the requirement that inside its window a cron
collector's menu status derives from its run state at
every minute of the window, not only at firing minutes,
while outside its window the pause judgement behaves
exactly as today. Phase 6 also carries the not-started
shape, re-pinned to Michael's clause 2 ruling of
16 Dec 2026.

=head1 WHY IT EXISTS

The refresh layer's pause judgement asks the cron
matcher whether a firing is due this minute and treats
a no as outside the window, so a sparse schedule wears
the pause face at most minutes of its own active
window. Faye's and June's staging reproduced it against
the live refresh path; this file is that staging as
pins, with the weekday cell Tomas's design read added.

=head1 WHEN TO USE

Run it when changing SystemMenu's refresh, the pause
judgement, or CronSchedule's window and matching
questions.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1157-system-menu-cron-window-membership.t

The file drives refresh_summary in its four-argument
form, as the live menu worker calls it, with cron
expressions built relative to the run moment from one
clock snapshot. A phase whose clock boundary was
crossed mid-run reports its assertions as visible
skips naming the crossing rather than failing.

=head1 WHAT USES IT

The issue 446 TDD cycle: these pins first, the window
question on CronSchedule as the settled design reads,
then the neighbour set (t/1018, t/1085 and the
system-menu files) and the branch proof.

=head1 EXAMPLES

A collector on the expression "0,30 9 * * *" whose last
run finished clean at 09:30 reads ok when the menu
refreshes at 09:41 - inside its window, at a minute
when nothing fires.

The same collector read at 09:41 with a run in flight
reads running, and the same collector read on a day
its weekday field excludes reads paused whatever the
hour says.

Expected state: on the master clause 1 was written
against, phases 1 to 3 fail (the entry reads paused)
and phases 4 to 7 pass; once the refresh asks window
membership instead of due-ness, those phases pass. On
the clause 2 branch, phase 6 - re-pinned to the
ruling - fails until the no-stamps limb stops
pre-empting the derived state inside the window, and
then the file passes in full again.

=cut
