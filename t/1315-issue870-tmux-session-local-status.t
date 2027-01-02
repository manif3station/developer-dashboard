#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use Test::More;

use lib File::Spec->catdir( dirname( abs_path(__FILE__) ), '..', 'lib' );
use lib File::Spec->catdir( dirname( abs_path(__FILE__) ), 'lib' );

use Developer::Dashboard::CLI::Ticket qw(apply_ticket_status apply_workspace_status);

# Issue 870: tmux globals. Amara's master mapping at ddab0eae
# (records/870-investigation.md) proved both named defects stand
# whole, and Ryan's ruling seats both in full with this fix shape:
#
# - D1: the status commands apply_ticket_status issues must target
#   the session the function already requires by name, not the
#   global table. On master every command is set-option -gq (or
#   -guq for the row clear) and no command carries -t.
# - D2: the saved default row @dd_ticket_status_default must be
#   read and written session-locally, like every other option in
#   the same functions, on every path: the Perl path in
#   CLI/Ticket.pm and the shell hook snippets the core script
#   generates for bash, zsh, sh and PowerShell. On master every
#   path reads it with show-options -gqv and writes it with
#   set-option -gq, and the fallback snapshot of status-format[0]
#   is read globally too. (The ruling named bash, zsh and
#   PowerShell; the sh snippet carries the identical shape and is
#   pinned here as the same defect, flagged in the pins record.)
#
# The Perl cells run apply_ticket_status against a recording tmux
# runner: the assertions are structural - every emitted argv must
# carry "-t <session>" and no argv may carry a global flag - so
# they judge the scoping, not one flag spelling. The shell cells
# extract each generated hook function from the core script source
# (the heredocs are the generated snippets verbatim) and assert
# the same scoping on the default row's read, write and fallback
# snapshot, with the session-local status writes in the same body
# as the green control that the extraction staged the real
# function.

my $repo = abs_path( File::Spec->catdir( dirname( abs_path(__FILE__) ), '..' ) );

# _has_global_flag($argv)
# True when any argv element is a flag bundle carrying g
# (-gq, -guq, -gqv and friends).
# Input: argv array reference.
# Output: 1 or 0.
sub _has_global_flag {
    my ($argv) = @_;
    return ( grep { /\A-[A-Za-z]*g/ } @{$argv} ) ? 1 : 0;
}

# _targets_session($argv, $session)
# True when the argv addresses the session by name: a -t element
# immediately followed by the session name.
# Input: argv array reference and session name.
# Output: 1 or 0.
sub _targets_session {
    my ( $argv, $session ) = @_;
    for my $i ( 0 .. $#{$argv} ) {
        return 1 if $argv->[$i] eq '-t' && defined $argv->[ $i + 1 ] && $argv->[ $i + 1 ] eq $session;
    }
    return 0;
}

# _find_call($calls, $verb, $option)
# First recorded argv with the given verb that names the option
# anywhere in the argv (flag order is the fix's own choice).
# Input: recorded calls array reference, verb, option name.
# Output: argv array reference or undef.
sub _find_call {
    my ( $calls, $verb, $option ) = @_;
    my ($hit) = grep { $_->[0] eq $verb && grep { $_ eq $option } @{$_} } @{$calls};
    return $hit;
}

# _recording_tmux(%answers)
# Builds a tmux runner that records every argv and answers
# show-options reads from a map of option name to stdout text.
# Input: option name to stdout map.
# Output: runner coderef and recorded calls array reference.
sub _recording_tmux {
    my (%answers) = @_;
    my @calls;
    my $tmux = sub {
        my (%call) = @_;
        my @argv = @{ $call{args} };
        push @calls, [@argv];
        if ( $argv[0] eq 'show-options' ) {
            for my $option ( keys %answers ) {
                return { exit_code => 0, stdout => $answers{$option}, stderr => '' }
                  if grep { $_ eq $option } @argv;
            }
        }
        return { exit_code => 0, stdout => '', stderr => '' };
    };
    return ( $tmux, \@calls );
}

# _sweep_scoping($calls, $session, $label)
# The D1/D2-Perl sweep: no recorded argv is global and every one
# targets the named session.
# Input: recorded calls, session name, scenario label.
# Output: nothing; emits two assertions.
sub _sweep_scoping {
    my ( $calls, $session, $label ) = @_;
    my @global = grep { _has_global_flag($_) } @{$calls};
    is_deeply( \@global, [], "$label: no tmux command is issued globally" )
      or diag explain \@global;
    my @untargeted = grep { !_targets_session( $_, $session ) } @{$calls};
    is_deeply( \@untargeted, [], "$label: every tmux command targets session $session by name" )
      or diag explain \@untargeted;
    return;
}

# Scenario A: a saved default already exists on the session.
{
    my ( $tmux, $calls ) = _recording_tmux(
        '@dd_ticket_status_default' => "SAVED-ROW\n",
        'status-format[0]'          => "UNUSED-ROW\n",
    );
    is(
        apply_ticket_status( session => 'DD-870A', dashboard => '/opt/dd/bin/d2', tmux => $tmux ),
        1,
        'A: apply_ticket_status succeeds with a saved default present',
    );
    ok( _find_call( $calls, 'show-options', '@dd_ticket_status_default' ),
        'A: premise - the saved default is read before any status write' );
    _sweep_scoping( $calls, 'DD-870A', 'A' );
    ok( !_find_call( $calls, 'set-option', '@dd_ticket_status_default' ),
        'A: a default that is already recorded is not rewritten' );
    my $restored = _find_call( $calls, 'set-option', 'status-format[1]' );
    ok( $restored && $restored->[-1] eq 'SAVED-ROW',
        'A: the saved default is restored on the second status row' );
    my $indicator = _find_call( $calls, 'set-option', 'status-format[0]' );
    ok( $indicator && $indicator->[-1] =~ /ps1 --mode tmux-status-top/,
        'A: the indicator renders on the first status row' );
    for my $shape ( [ 'status-position', 'bottom' ], [ 'status', '2' ], [ 'status-interval', '15' ] ) {
        my ( $option, $value ) = @{$shape};
        my $call = _find_call( $calls, 'set-option', $option );
        ok( $call && $call->[-1] eq $value && _targets_session( $call, 'DD-870A' ),
            "A: $option is set to $value on the named session" );
    }
    my $cleared = _find_call( $calls, 'set-option', 'status-format[2]' );
    ok( $cleared
          && ( grep { /\A-[A-Za-z]*u/ } @{$cleared} )
          && $cleared->[-1] eq 'status-format[2]'
          && _targets_session( $cleared, 'DD-870A' ),
        'A: the stale third status row is unset on the named session' );
}

# Scenario B: no saved default; the live first row is captured.
{
    my ( $tmux, $calls ) = _recording_tmux(
        '@dd_ticket_status_default' => '',
        'status-format[0]'          => "LIVE-ROW\n",
    );
    is(
        apply_ticket_status( session => 'DD-870B', dashboard => '/opt/dd/bin/d2', tmux => $tmux ),
        1,
        'B: apply_ticket_status succeeds when the default must be captured',
    );
    ok( _find_call( $calls, 'show-options', 'status-format[0]' ),
        'B: premise - the live first row is snapshotted when no default is saved' );
    _sweep_scoping( $calls, 'DD-870B', 'B' );
    my $saved = _find_call( $calls, 'set-option', '@dd_ticket_status_default' );
    ok( $saved && $saved->[-1] eq 'LIVE-ROW' && _targets_session( $saved, 'DD-870B' ),
        'B: the captured row is recorded as the default on the named session, not globally' );
    my $restored = _find_call( $calls, 'set-option', 'status-format[1]' );
    ok( $restored && $restored->[-1] eq 'LIVE-ROW',
        'B: the captured row is restored on the second status row' );
}

# Scenario C: neither a saved default nor a live row exists.
{
    my ( $tmux, $calls ) = _recording_tmux(
        '@dd_ticket_status_default' => '',
        'status-format[0]'          => '',
    );
    is(
        apply_ticket_status( session => 'DD-870C', dashboard => '/opt/dd/bin/d2', tmux => $tmux ),
        1,
        'C: apply_ticket_status succeeds when there is nothing to preserve',
    );
    _sweep_scoping( $calls, 'DD-870C', 'C' );
    ok( !_find_call( $calls, 'set-option', '@dd_ticket_status_default' ),
        'C: no default is recorded when there is no row to record' );
    ok( !_find_call( $calls, 'set-option', 'status-format[1]' ),
        'C: no second row is written when there is nothing to restore' );
    my $cleared = _find_call( $calls, 'set-option', 'status-format[2]' );
    ok( $cleared && _targets_session( $cleared, 'DD-870C' ),
        'C: the stale third row is still cleared, on the named session' );
}

# Scenario D: the workspace alias shares the same scoping.
{
    my ( $tmux, $calls ) = _recording_tmux(
        '@dd_ticket_status_default' => "SAVED-ROW\n",
        'status-format[0]'          => "UNUSED-ROW\n",
    );
    is(
        apply_workspace_status( session => 'DD-870D', dashboard => '/opt/dd/bin/d2', tmux => $tmux ),
        1,
        'D: apply_workspace_status succeeds through the shared configurator',
    );
    _sweep_scoping( $calls, 'DD-870D', 'D' );
}

# Scenario D-capture: the workspace alias with no saved default;
# the live first row is captured through the workspace road.
# (Delta correction, Nora F2: D was staged only with a saved
# default present, where no capture write fires; a workspace
# configurator keeping the global capture write passed whole.)
{
    my ( $tmux, $calls ) = _recording_tmux(
        '@dd_ticket_status_default' => '',
        'status-format[0]'          => "LIVE-ROW\n",
    );
    is(
        apply_workspace_status( session => 'DD-870D2', dashboard => '/opt/dd/bin/d2', tmux => $tmux ),
        1,
        'D-capture: apply_workspace_status succeeds when the default must be captured',
    );
    ok( _find_call( $calls, 'show-options', 'status-format[0]' ),
        'D-capture: premise - the live first row is snapshotted when no default is saved' );
    _sweep_scoping( $calls, 'DD-870D2', 'D-capture' );
    my $saved = _find_call( $calls, 'set-option', '@dd_ticket_status_default' );
    ok( $saved && $saved->[-1] eq 'LIVE-ROW' && _targets_session( $saved, 'DD-870D2' ),
        'D-capture: the captured row is recorded as the default on the named session, not globally' );
}

# Scenario D-empty: the workspace alias with nothing to preserve.
{
    my ( $tmux, $calls ) = _recording_tmux(
        '@dd_ticket_status_default' => '',
        'status-format[0]'          => '',
    );
    is(
        apply_workspace_status( session => 'DD-870D3', dashboard => '/opt/dd/bin/d2', tmux => $tmux ),
        1,
        'D-empty: apply_workspace_status succeeds when there is nothing to preserve',
    );
    _sweep_scoping( $calls, 'DD-870D3', 'D-empty' );
    ok( !_find_call( $calls, 'set-option', '@dd_ticket_status_default' ),
        'D-empty: no default is recorded when there is no row to record' );
    ok( !_find_call( $calls, 'set-option', 'status-format[1]' ),
        'D-empty: no second row is written when there is nothing to restore' );
}

# Shell hook snippets: the default row on every generated path.
{
    my $core_path = File::Spec->catfile( $repo, 'share', 'private-cli', '_dashboard-core' );
    open my $core_fh, '<', $core_path or die "Unable to read $core_path: $!";
    my $core = do { local $/; <$core_fh> };
    close $core_fh;

    my @posix_bodies = $core =~ /_dd_apply_tmux_ticket_status\(\) \{\n(.*?)\n\}/gs;
    is( scalar @posix_bodies, 3,
        'shell: premise - the core script generates the tmux status hook for bash, zsh and sh' );
    my @ps_bodies = $core =~ /function Set-DashboardTmuxTicketStatus\s*\{(.*?)\n\}/gs;
    ok( scalar @ps_bodies, 'shell: premise - the core script generates the tmux status hook for PowerShell' );

    my $dialect = 0;
    for my $body ( @posix_bodies, @ps_bodies ) {
        $dialect++;
        my $label = "shell dialect $dialect";
        ok( $body =~ /set-option -q status-position bottom/,
            "$label: control - the same function sets its other status options session-locally" );
        ok( $body =~ /show-options -qv '?\@dd_ticket_status_default'?/
              && $body !~ /show-options -gqv/,
            "$label: the saved default is read session-locally, never with show-options -gqv" );
        ok( $body =~ /set-option -q \@dd_ticket_status_default/
              && $body !~ /set-option -gq \@dd_ticket_status_default/,
            "$label: the saved default is written session-locally, never with set-option -gq" );
        ok( $body =~ /show-options -qv '?status-format\[0\]'?/
              && $body !~ /show-options -gqv/,
            "$label: the fallback snapshot of the first status row is read session-locally" );
    }

    # Delta correction, Nora F1: the absence is judged
    # structurally over the whole core script, not by two
    # exact-spelling index() checks - any show-options or
    # set-option naming the default whose flag tokens carry g,
    # under any quoting or flag spelling (bundled or split),
    # anywhere in the script, is a global access.
    #
    # Delta correction round two, Nora FAULTS 3: the scan now
    # reads the script the way the shell reads it, in her
    # bounded shapes. Backslash-newline continuations are
    # joined before scanning, so a name split over two lines
    # still meets its verb (D1). The verb alternation carries
    # tmux's documented short aliases as well as the long
    # spellings (show for show-options, set for set-option),
    # and the absence is judged on the whole script, so a
    # PowerShell body the extraction cannot collect is still
    # judged here (D2). And the target is judged assembled as
    # well as literal: a g-carrying option command counts
    # when its target token carries the @dd_ticket_status
    # fragment (the literal name, or a name built by quote
    # concatenation) or a variable expansion as its target
    # (D3). The faithful fix carries no g-flagged option
    # command for any option at all, so the wider net cannot
    # false-positive on it.
    # Delta correction round three, Nora FAULTS 6: the scan
    # judges the command as the shell joins it. Tokens and
    # targets are normalised the way the shell joins a word -
    # backslash escapes removed, quote characters stripped -
    # before the g test, the walk and the fragment test, so a
    # quoted flag bundle, an escaped character inside the
    # name and a quote splice inside the fragment all present
    # whole (E2, E4, E5). The target walk skips redirection
    # tokens the way it skips flag bundles (E1). A verb that
    # arrives by variable expansion after tmux is judged with
    # the same walk and counts as a global command on both
    # lists, read or write unknowable from the text (E3).
    # Comment lines are excluded from the scanned text: prose
    # naming the old global commands is not a command (E6).
    my $scanned = $core;
    $scanned =~ s/\\\r?\n//g;
    $scanned =~ s/^[ \t]*#[^\n]*(?:\n|\z)//mg;
    my @global_reads;
    my @global_writes;
    my $norm_token = sub {
        my $token = shift;
        $token =~ s/\\(.)/$1/g;
        $token =~ s/['"]//g;
        return $token;
    };
    my $judge_segment = sub {
        my ( $verb, $segment, $expansion ) = @_;
        my @tokens = grep { length } split /\s+/, $segment;
        return unless grep { $norm_token->($_) =~ /\A-[A-Za-z]*g/ } @tokens;
        my $target;
        while (@tokens) {
            my $token = $norm_token->( shift @tokens );
            if ( $token =~ /\A-[A-Za-z]+\z/ ) {
                shift @tokens if $token =~ /t\z/;
                next;
            }
            if ( $token =~ /\A\d*[<>]/ ) {
                shift @tokens
                  if $token =~ /\A\d*(?:>>?|<<<?|>&|<&)\z/;
                next;
            }
            $target = $token;
            last;
        }
        return unless defined $target;
        return unless $target =~ /\@dd_ticket_status/ || $target =~ /\$/;
        if ($expansion) {
            push @global_reads,  "expansion-verb$segment";
            push @global_writes, "expansion-verb$segment";
        }
        elsif ( $verb =~ /\Ashow/ ) { push @global_reads,  "$verb$segment" }
        else                        { push @global_writes, "$verb$segment" }
        return;
    };
    my $literal_scan = $scanned;
    while ( $literal_scan =~ /\b(show-options|show|set-option|set)\b([^;|&\n]*)/g ) {
        $judge_segment->( $1, $2, 0 );
    }
    my $expansion_scan = $scanned;
    while ( $expansion_scan =~ /\btmux\s+(\S+)\s+([^;|&\n]*)/g ) {
        my ( $raw_verb, $segment ) = ( $1, $2 );
        next unless $norm_token->($raw_verb) =~ /\$/;
        $judge_segment->( undef, $segment, 1 );
    }
    is_deeply( \@global_reads, [],
        'shell: no path in the core script reads the saved default globally, under any verb, flag or name spelling' )
      or diag explain \@global_reads;
    is_deeply( \@global_writes, [],
        'shell: no path in the core script writes the saved default globally, under any verb, flag or name spelling' )
      or diag explain \@global_writes;
}

done_testing();

__END__

=head1 NAME

t/1315-issue870-tmux-session-local-status.t - pins that tmux status options and the saved default row are scoped to the named session, never global

=head1 PURPOSE

Hold the issue 870 fix to its ruled shape: apply_ticket_status
targets every tmux status command at the session it names, and
the saved default status row is read and written session-locally
on the Perl path and in every generated shell hook.

=head1 WHY IT EXISTS

On master both defects stand whole (mapping at ddab0eae): one
workspace or hook run writes the server-global status table and
captures one server-wide default row, so every later session on
the same tmux server inherits another session's status rows.
The existing coverage pinned the global argv as the contract;
this file pins the session-local contract instead, and the
codifying cells in t/05, t/21 and t/91 were updated alongside it.

=head1 WHEN TO USE

Run it whenever CLI/Ticket.pm's tmux status code or the shell
prompt bootstrap in share/private-cli/_dashboard-core changes.

=head1 HOW TO USE

prove -Ilib t/1315-issue870-tmux-session-local-status.t

=head1 WHAT USES IT

The issue 870 TDD branch (Amara/Victor): red on master in exactly
the scoping cells, green only when both defects are fixed at
full strength on all five paths.

=head1 EXAMPLES

A recording tmux runner answers the saved-default read with
SAVED-ROW; the pins then require the restore of SAVED-ROW onto
status-format[1] to carry "-t DD-870A" and no global flag.

=head1 EXPECTED STATE

On unpatched master the scoping sweeps, the session-targeted
value cells and every shell default-row cell fail; the premises
and controls pass. After the fix the whole file passes.

=cut
