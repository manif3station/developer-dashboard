#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

use Test::More;
use POSIX ();
use File::Temp qw(tempdir);
use File::Spec;
use File::Path qw(make_path);

use lib 'lib';

# t/1321 - issue 916: the system menu helper standing
# judgement validates the record's start token against pid
# reuse.
#
# The seat (mapped by Ruth at master 28d1a964a, record
# ~/workspace/d2/ruth/916-investigation-28d1a964.md):
# system_menu_helper_standing in Platform.pm reads the
# instance record, takes the named pid, and returns
# kill(0, pid) alone. The record's second field is the
# helper's start token (Runner.pm writes it; the runner's
# own claim judgement validates it in
# _standing_instance_alive) - the display judgement never
# reads it, so a stale record whose pid has been recycled
# by an unrelated live process reads as a standing helper,
# and the prompt and top bar hide the macmenu collectors
# for a helper that does not stand.
#
# The fix contract (the ticket's acceptance criteria):
# validate the token where one exists, in the shape of
# _standing_instance_alive - mismatch reads 0, match reads
# 1, the zombie state reads 0 in the token modes, a record
# with no token keeps the liveness judgement, a platform
# with no token source stays liveness-only, an unanswered
# token source falls back to liveness, and every existing
# guard (no record, unparseable, pid 0, oversized pid)
# stands unchanged.
#
# AC8 (the unknown-source fallback) is not run as a cell
# here: its staging depends on which token seam the
# implementation reads through, so it is judged on the
# implementation at the hostile read against the model's
# own undef contract. AC5 (the 'none' token source) is
# likewise judged by shape - this seat's source is procfs
# and the table, never 'none'.
#
# At master the file runs 15 tests with exactly 4 reds:
# A1, A3, C1, C2 - the token-mismatch and zombie cells.
# Every other cell is a control that must stay green.

require Developer::Dashboard::Platform;

my $home = tempdir( CLEANUP => 1 );
my $lock = File::Spec->catfile( $home, 'instance.lock' );
local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;

sub judge_record {
    my ($record) = @_;
    if ( defined $record ) {
        open my $fh, '>', $lock or die "write record: $!";
        print {$fh} $record or die "write record: $!";
        close $fh or die "write record: $!";
    }
    else {
        unlink $lock;
    }
    return Developer::Dashboard::Platform::system_menu_helper_standing();
}

# A live, unrelated process: a sleeper that is not a helper.
# The fork children leave by POSIX::_exit, never exit: an
# exiting child would run this file's END block with the
# parent's $sleeper in scope and kill the live sleeper
# before the live-pid cells judge it (Iris's attack, F1).
my $sleeper = fork();
if ( defined $sleeper && $sleeper == 0 ) { sleep 60; POSIX::_exit(0); }
die 'fork failed' if !defined $sleeper;
END { local $?; kill 9, $sleeper if $sleeper; waitpid $sleeper, 0 if $sleeper; }

# Its real start token, from the table the claim judgement
# reads, cross-checked against the procfs source.
require Developer::Dashboard::GoRoutine;
my $row = eval { Developer::Dashboard::GoRoutine::process_row($sleeper) };
my $table_token = $row ? $row->{start_token} : undef;
require Developer::Dashboard::CollectorRunner;
my $ticks_token =
  Developer::Dashboard::CollectorRunner->_process_start_ticks_posix($sleeper);
ok( defined $table_token && defined $ticks_token && $table_token eq $ticks_token,
    'premise: the table and procfs agree on the sleeper start token' );
my $real_token = $table_token // $ticks_token;
my $wrong_token = defined $real_token ? $real_token + 111111 : 999999999;

# A dead pid: a child lived and was reaped.
my $dead = fork();
if ( defined $dead && $dead == 0 ) { POSIX::_exit(0); }
die 'fork failed' if !defined $dead;
waitpid $dead, 0;

# --- A: the token is judged (AC1-AC3) ---

is( judge_record("$sleeper $wrong_token\n"), 0,
    'A1: a completed record naming a live pid with a mismatched token reads no helper standing' );
is( judge_record("$sleeper $real_token\n"), 1,
    'A2: a completed record naming a live pid with its real token reads standing' );
is( judge_record("spawning $sleeper $wrong_token\n"), 0,
    'A3: a spawning marker naming a live pid with a mismatched token reads no helper standing' );
is( judge_record("spawning $sleeper $real_token\n"), 1,
    'A4: a spawning marker naming a live pid with its real token reads standing' );

# --- B: the boundaries the ticket preserves (AC4) ---

is( judge_record("$sleeper\n"), 1,
    'B1: a record with no token field keeps the liveness judgement - live reads standing' );
is( judge_record("$dead\n"), 0,
    'B2: a record with no token field naming a dead pid reads no helper standing' );
is( judge_record("$dead $wrong_token\n"), 0,
    'B3: a dead pid reads no helper standing whatever token the record carries' );

# --- C: the zombie state (AC6) ---

my $zombie = fork();
if ( defined $zombie && $zombie == 0 ) { POSIX::_exit(0); }
die 'fork failed' if !defined $zombie;
my $zombie_token =
  Developer::Dashboard::CollectorRunner->_process_start_ticks_posix($zombie);
my $zombie_state = '';
for ( 1 .. 50 ) {
    if ( open my $sf, '<', "/proc/$zombie/stat" ) {
        my $stat = do { local $/; <$sf> };
        close $sf;
        ($zombie_state) = $stat =~ /\A\d+ \(.*\) (\S)/s if defined $stat;
        last if $zombie_state eq 'Z';
    }
    select undef, undef, undef, 0.1;
}
ok( $zombie_state eq 'Z', 'premise: the exited unreaped child stands as a zombie' );
is( judge_record("$zombie $zombie_token\n"), 0,
    'C1: a record naming a zombie pid reads no helper standing, its token matching or not' );
is( judge_record("$zombie 999999999\n"), 0,
    'C2: a record naming a zombie pid with a wrong token reads no helper standing' );
waitpid $zombie, 0;

# --- D: the standing guards (AC7) ---

is( judge_record(undef), 0, 'D1: no record reads no helper standing' );
is( judge_record("not a record at all\n"), 0,
    'D2: an unparseable record reads no helper standing' );
is( judge_record("0 $wrong_token\n"), 0,
    'D3: a record naming pid 0 reads no helper standing' );
is( judge_record("9999999999 $wrong_token\n"), 0,
    'D4: a record naming a pid past INT_MAX reads no helper standing' );
is( judge_record("$sleeper $real_token trailing-junk\n"), 1,
    'D5: fields after the token do not disturb the judgement' );

done_testing;

__END__

=head1 NAME

t/1321-issue916-helper-standing-token.t - the issue 916 pins: the system menu helper standing judgement validates the record start token

=head1 PURPOSE

Pins the fix contract for issue 916: a stale instance record
whose pid has been recycled by an unrelated live process must
no longer read as a standing system menu helper.

=head1 WHY IT EXISTS

system_menu_helper_standing judged the record's pid by
liveness alone and never read the start token the record
carries, so pid reuse defeated the judgement the prompt and
the top bar rely on to hide the macmenu collectors.

=head1 WHEN TO USE

Run when Platform.pm's standing judgement, the instance
record format, or the start-token sources change.

=head1 HOW TO USE

prove -Iblib/lib -Iblib/arch t/1321-issue916-helper-standing-token.t
At the pre-fix master exactly four cells are red: A1, A3,
C1, C2. After the fix the whole file is green.

=head1 WHAT USES IT

Nothing in the product; it is a test. The judgement it pins
is consumed by IndicatorStore.pm and Web/App.pm.

=head1 EXAMPLES

A record "<live-pid> 999999999" staged through the
DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK seam reads standing 1
before the fix and 0 after it, when 999999999 is not the
named process's start token.

=head1 EXPECTED STATE

Green in full once issue 916 is implemented; the four named
cells are red at master 28d1a964a by design.

=cut
