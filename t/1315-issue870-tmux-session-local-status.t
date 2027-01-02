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
    # Delta correction round four, Nora FAULTS 5: the scan
    # tokenises the script as the shell does, not as text.
    # Comments are resolved while the text is read, before
    # continuations are joined, because a comment ends at
    # its newline and a backslash inside it is comment text,
    # never a continuation (F1). A verb is judged only in
    # command position: at the start of a segment, or as the
    # word a tmux invocation names once its client flags are
    # skipped, with a quoted command name normalised - so an
    # expansion verb behind client flags is reached, and
    # prose in a trailing comment or a quoted argument is
    # never a command (F2, F4). A redirection fused to a
    # flag bundle is split at the metacharacter, the head
    # judged as the token and the tail as a redirection
    # (F3). And the g test is scoped to the flag region -
    # the flag bundles the target walk itself consumes
    # before it reaches the target - so a g-shaped token at
    # or after the target, in the command's value or its
    # trailing prose, is not its flag (F5). Every proven
    # global in rounds one to three carries its g in that
    # region, and the faithful fix carries none, so the
    # narrower, shell-true scan loses no proven catch and
    # cannot false-positive on the faithful shapes.
    # Delta correction round five, Nora FAULTS 5: the next
    # ring of the same class. The reserved words { and } join
    # the command-position skip set, so a command standing
    # first in a one-line brace group is judged (F1). The
    # reading pass models heredocs: a << or <<- redirection
    # and its delimiter word outside quotes make the lines up
    # to the delimiter-alone line data - they enter the
    # scanned text as blank lines, never as commands, and
    # their characters open no quote and join no continuation
    # (F2, both directions: body prose naming the globals is
    # not a command, and a quote inside a body cannot swallow
    # the real commands after the delimiter). The generator's
    # own heredocs are not modelled: an opener whose line
    # ends with the delimiter and a lone ; is a Perl statement
    # returning a generated snippet, and the snippet body is
    # script to this scan, not data. A backquote substitution
    # inside double quotes splits like the $( ) form beside
    # it, with its own stack marker (F3). A value-flag with
    # its value attached (-tdd_sess, -gtdd_sess, and the
    # client-flag forms) is consumed as a flag token in both
    # walks, counting any g among the letters before the
    # value-flag letter (F4). And a path-qualified command
    # name is judged by its final path component, as a quoted
    # name already is (F5).
    # Delta correction round six, Nora FAULTS 5: the next
    # ring, all in the round-five machinery. The generator
    # exemption now judges the opener line's head as well as
    # its tail: a generator statement is a line whose first
    # word is the Perl statement seat (return, print, or a
    # my/our/state assignment the heredoc is the value of)
    # and whose tail is the lone ; with at most a comment
    # after it, so a trailing comment on a generator opener
    # no longer collapses the master count and a semicolon
    # on a shell opener no longer fires the exemption (F1).
    # A backslash-quoted delimiter (<<\DDNOTE) queues its
    # heredoc like the quoted and bare spellings (F2). A
    # heredoc fed to an interpreter (bash, sh, zsh, fish,
    # dash, pwsh, powershell, judged by final path component
    # of the opener's command word) is not data: its body
    # stays script to the scan; the blanking applies only
    # where the body is a sink's input (F3). env joins the
    # command-position treatment, its flag bundles, its
    # value-flags' values and its assignment arguments
    # skipped until the command word it names (F4). And an
    # escaped backquote inside a backquote body opens a
    # nested segment with its own stack marker, closed by
    # the next escaped backquote (F5).
    # Delta correction round seven, Nora FAULTS 8, in Ryan's
    # adjudicated shapes: the generator tail normalises
    # rather than exact-matching - whitespace before the ;
    # and the closing paren of a parenthesised statement
    # both judge as the generator seat (F1); the heredoc
    # consumer extraction skips the prefix family (env with
    # its flags, values and assignments, and the keyword
    # prefixes time, command, builtin, exec, !) to reach
    # the command word the seat names (F2); the consumer is
    # judged by shell family on its final component - any
    # name ending in sh, restricted spellings like rbash
    # included, or powershell - not by a closed list (F3);
    # an env -S or --split-string argument is a command
    # line in one token, re-tokenised and judged as a
    # command, in both the segment walk and the consumer
    # extraction (F4); the delimiter parse joins a
    # backslash anywhere in the delimiter word, stripping
    # each backslash and taking the next character
    # literally (F5); the opener's head, and with it the
    # seat and the consumer, is computed on the
    # continuation-joined line (F6); an interpreter invoked
    # with -c takes its script from the -c string, so its
    # heredoc body is stdin data for that command and is
    # blanked like a sink's input (F7); and the generator
    # exemption fires only at the top level of the scan,
    # never inside a heredoc body the scan has already
    # classified as script (F8).
    # Delta correction round eight, Nora FAULTS 9, in Ryan's
    # adjudicated shapes: the prefix family is skipped whole
    # in both walks - sudo as a command word, with its flag
    # bundles and their values, the applet word after
    # busybox, and a skipped keyword's own flags (time -p,
    # and command's and exec's likewise) (F1, F2). The
    # consumer family names the stdin-script shells whose
    # names break the sh pattern (nu) and keeps non-shells
    # out of it: ssh is judged by its remote command word,
    # the command argument it names, as an interpreter's -c
    # string is (F3, F4). The -c judgement reads the -c
    # string's own command word, on both sides of the
    # heredoc operator, and in the PowerShell -Command
    # spelling: an interpreter there means the body is its
    # script, a sink there means data (F5). The seat's -S
    # string is re-tokenised and walked whole, like the
    # segment walk, so an assignment inside it no longer
    # leads the extraction astray and a -c inside it is
    # seen (F6). The delimiter word joins across its quoted
    # and bare parts, as the shell joins any word (F7). The
    # generator tail accepts the closing brace of the block
    # the statement ends, after the semicolon (F8). And one
    # command's stdin takes its last heredoc only: an
    # earlier heredoc queued on the same command is
    # discarded as data, however it judged alone (F9).
    # Delta correction round nine, Nora FAULTS 9, in Ryan's
    # adjudicated shapes: the launcher family (nice, timeout,
    # nohup) is skipped with its flags and values in the
    # segment walk, as sudo is (F1); sudo's long value-options
    # consume the next word in both walks (F2); ssh's
    # value-flag class carries ssh(1)'s argument letters
    # whole, E and o included (F3); the -c judgement is the
    # full consumer judgement applied recursively, the ssh
    # remote-command rule included, and PowerShell's
    # unambiguous prefixes of -Command join its spelling
    # (F4, F5 - -EncodedCommand's string is not plain text
    # and stays a named limit); env's --split-string=
    # attached form is re-tokenised in both walks (F6); the
    # delimiter parse consumes $'...' as quoting, the $ no
    # part of the word (F7); the generator tail's semicolon
    # is as optional as the statement's own (F8); and pending
    # heredocs activate in the order their bodies stand in
    # the file, across both queues, with script entries
    # closed by any delimiter line a data activation carries
    # (F9). X25, a command substitution between two heredoc
    # operators on one command, was re-checked first: it
    # agreed by cancellation before this round, and the
    # last-heredoc demotion now reaches across the
    # substitution, so it agrees by judgement.
    # Delta correction round ten, Nora FAULTS 5, in Ryan's
    # adjudicated shapes - the classes completed whole from
    # their own sources, not lengthened by the spellings the
    # attack happened to try. The seat cut treats a balanced
    # substitution span as part of the command's words: the
    # cut falls at segment separators and at parentheses
    # that open or close a grouping, never inside a $(...)
    # or backquote span the command carries, so a heredoc
    # operator standing after a substitution keeps its
    # consumer (F1) - and X25's agreement is judgement now
    # in fact, its second heredoc judged a script body with
    # an empty body and its first demoted as data. The
    # launcher class is carried whole, with its value
    # forms, in both walks: stdbuf, ionice and setsid join
    # nice, timeout and nohup (F2). The class is closed by
    # what a launcher is - a word whose documented
    # behaviour is to run the command named after it, from
    # the standard coreutils and util-linux set; an
    # arbitrary wrapper script is not enumerable, so the
    # class cannot be closed beyond that set by
    # construction, and that limit is named here rather
    # than chased spelling by spelling. sudo's value class
    # completes from sudo(8)'s own option set in both
    # walks: -r and -t join the short letters with -R and
    # -U, and --role and --type join the long list with
    # --chroot, --other-user, --timestamp-timeout and
    # --auth-type (F3). ssh's value-flag class completes
    # from ssh(1)'s list whole, -B and -I included (F4).
    # And the consumer extraction walks su as it walks
    # sudo: its value options (-c, -s, -g, -G, -w and the
    # long forms) consumed, the user word shifted, and the
    # shell or -c command it names judged by the same
    # consumer judgement; su naming neither still runs the
    # account's shell on the heredoc, and is judged script
    # on that basis (F5).
    # Delta correction round eleven, Nora FAULTS 7, in
    # Ryan's adjudicated shapes - the classes completed
    # from their own construction, not from the spellings
    # tried. The launcher class is completed from what a
    # launcher is: chroot (its first word after its options
    # is a value, the new root), setpriv (its long value
    # options consumed) and runuser (walked as su is, its
    # user and value options consumed) join it in both
    # walks, and xargs joins it too, ruled in by name
    # because its documented behaviour is the class's own
    # definition - run the command named after it with
    # items from stdin appended (F1). The shell grammar's
    # own dispatchers enter both walks: eval's argument is
    # tokenised and walked as the command it names, a
    # family shell's -c string standing as a plain line is
    # tokenised and walked with the same judgement the
    # heredoc seat's -c string already gets, and coproc
    # joins the keyword set in both walks (F2). The
    # extraction's keyword skip set is the segment walk's
    # keyword set whole - if, then, else, elif, do, while,
    # until, for, in and the brace words join time, command,
    # builtin, exec and ! - so a heredoc standing in a
    # control construct is attributed to the command inside
    # it, not to the keyword (F3). The seat's tokeniser
    # carries the same span stack the seat cut carries: a
    # balanced substitution or backquote span inside a word
    # is part of that word, spaces and all (F4). The seat
    # cut tracks backquote spans on the same stack, so a
    # separator inside backquotes cuts nothing (F5). su's
    # walk carries --session-command, the second name of
    # its own -c, attached and separate, judged by the same
    # consumer judgement (F6). And a heredoc operator
    # standing inside a substitution span in the seat
    # belongs to the command inside the span: the
    # extraction descends into the balanced span that holds
    # the operator and walks that command's words (F7).
    # The boundary after this round is named exactly: the
    # standard enumerable mechanisms - the completed
    # launcher class, the grammar's dispatchers and
    # keywords, the completed sudo, ssh and su classes -
    # are all inside the scan; what stands outside is the
    # arbitrary wrapper script, a name no source enumerates,
    # which cannot be closed by construction, and
    # PowerShell's -EncodedCommand string, whose content
    # is not plain text. Those two, and nothing else tried,
    # are the scan's named limits.
    my $read_command_text = sub {
        my ($text) = @_;
        my $out        = '';
        my $state      = 'normal';
        my $word_start = 1;
        my $i          = 0;
        my $n          = length $text;
        my @hd_queue;
        my $hd_active;
        my $hd_dash = 0;
        my @hd_script_active;
        my $hd_prev;
        my $hd_cmdsub = 0;
        my $sol = 1;
        my $hd_tokens = sub {
            my ($s) = @_;
            my @out;
            my $buf     = '';
            my $started = 0;
            my $st      = 'normal';
            my @span;
            my $i = 0;
            my $n = length $s;
            while ( $i < $n ) {
                my $c = substr( $s, $i, 1 );
                if ( $st eq 'sq' ) {
                    if ( $c eq q{'} ) { $st = 'normal' }
                    else               { $buf .= $c }
                    $i++;
                    next;
                }
                if ( $st eq 'dq' ) {
                    if ( $c eq q{"} ) { $st = 'normal'; $i++; next; }
                    if (   $c eq "\\"
                        && $i + 1 < $n
                        && substr( $s, $i + 1, 1 ) =~ /[\$`"\\\n]/ )
                    {
                        my $x = substr( $s, $i + 1, 1 );
                        $buf .= $x unless $x eq "\n";
                        $i += 2;
                        next;
                    }
                    $buf .= $c;
                    $i++;
                    next;
                }
                if ( $c =~ /\s/ && !@span ) {
                    if ($started) { push @out, $buf; $buf = ''; $started = 0; }
                    $i++;
                    next;
                }
                if (   $c eq '$'
                    && $i + 1 < $n
                    && substr( $s, $i + 1, 1 ) eq '(' )
                {
                    push @span, 'sub';
                    $buf .= '$(';
                    $started = 1;
                    $i += 2;
                    next;
                }
                if ( $c eq '`' ) {
                    if ( @span && $span[-1] eq 'bq' ) { pop @span }
                    else                              { push @span, 'bq' }
                    $buf .= $c;
                    $started = 1;
                    $i++;
                    next;
                }
                if ( $c eq ')' && @span && $span[-1] eq 'sub' ) {
                    pop @span;
                    $buf .= $c;
                    $started = 1;
                    $i++;
                    next;
                }
                if ( $c eq q{'} ) { $st = 'sq'; $started = 1; $i++; next; }
                if ( $c eq q{"} ) { $st = 'dq'; $started = 1; $i++; next; }
                if ( $c eq "\\" && $i + 1 < $n ) {
                    $buf .= substr( $s, $i + 1, 1 );
                    $started = 1;
                    $i += 2;
                    next;
                }
                $buf .= $c;
                $started = 1;
                $i++;
            }
            push @out, $buf if $started;
            return @out;
        };
        my $hd_family = sub {
            my ($w) = @_;
            return 0 unless defined $w && length $w;
            return 1 if $w eq 'nu' || $w eq 'powershell';
            return ( $w =~ /\Ar?[a-z]*sh\z/ && $w ne 'ssh' ) ? 1 : 0;
        };
        my %hd_launch_val = (
            nice    => 'n',
            timeout => 'ks',
            stdbuf  => 'oie',
            ionice  => 'cnpPu',
            setsid  => '',
            nohup   => '',
            chroot  => '',
            setpriv => '',
            xargs   => 'adeEILlnPs',
        );
        my %hd_launch_long = (
            nice    => 'adjustment',
            timeout => 'kill-after|signal',
            stdbuf  => 'output|input|error',
            ionice  => 'class|classdata|pid|pgid|uid',
            setsid  => '',
            nohup   => '',
            chroot  => 'userspec|groups',
            setpriv =>
              'reuid|regid|groups|securebits|ambient-caps|bounding-set|cap',
            xargs =>
              'arg-file|delimiter|eof|replace|max-lines|max-args|max-procs|max-chars',
        );
        my $hd_walk = sub {
            my @w = @_;
            while (@w) {
                my $raw = $w[0];
                if ( $raw =~ /\A[A-Za-z_][A-Za-z0-9_]*=/ ) {
                    shift @w;
                    next;
                }
                my $norm = $raw;
                $norm =~ s/\\//g;
                $norm =~ s/['"]//g;
                $norm =~ s{\A.*/}{};
                if ( $norm eq 'env' ) {
                    shift @w;
                    while (@w) {
                        my $a = $w[0];
                        if ( $a =~ /\A[A-Za-z_][A-Za-z0-9_]*=/ ) {
                            shift @w;
                            next;
                        }
                        if ( $a =~ /\A--/ ) {
                            shift @w;
                            if ( $a =~ /\A--split-string=(.+)\z/s ) {
                                unshift @w, $hd_tokens->($1);
                            }
                            elsif (   @w
                                && $a !~ /=/
                                && $a =~ /\A--(unset|chdir|split-string)\z/ )
                            {
                                my $val = shift @w;
                                if ( $a eq '--split-string' ) {
                                    unshift @w, $hd_tokens->($val);
                                }
                            }
                            next;
                        }
                        if ( $a =~ /\A-/ ) {
                            shift @w;
                            if ( $a =~ /\A-([A-Za-z]*)S(.*)\z/s && length $2 ) {
                                unshift @w, $hd_tokens->($2);
                                next;
                            }
                            if ( @w && $a =~ /\A-[A-Za-z]*[uCS]\z/ ) {
                                my $val = shift @w;
                                if ( $a =~ /S\z/ ) {
                                    unshift @w, $hd_tokens->($val);
                                }
                            }
                            next;
                        }
                        last;
                    }
                    next;
                }
                if ( $norm eq 'sudo' ) {
                    shift @w;
                    while ( @w && $w[0] =~ /\A-/ ) {
                        my $a = shift @w;
                        last if $a eq '--';
                        if ( @w && $a =~ /\A-[A-Za-z]*[CDRTUghprtu]\z/ ) {
                            shift @w;
                        }
                        if (   @w
                            && $a =~ /\A--(?:user|group|host|prompt|chdir|chroot|close-from|command-timeout|role|type|other-user|timestamp-timeout|auth-type)\z/ )
                        {
                            shift @w;
                        }
                    }
                    next;
                }
                if ( $norm eq 'su' ) {
                    shift @w;
                    my ( $su_c, $su_shell );
                    my $su_user = 0;
                    while (@w) {
                        my $a = $w[0];
                        if ( $a eq '--' ) { shift @w; last; }
                        if ( $a =~ /\A--/ ) {
                            shift @w;
                            if ( $a =~ /\A--(command|session-command|shell|group|supp-group|whitelist-environment)=(.+)\z/s )
                            {
                                $su_c     = $2 if $1 eq 'command' || $1 eq 'session-command';
                                $su_shell = $2 if $1 eq 'shell';
                            }
                            elsif ( @w
                                && $a =~ /\A--(?:command|session-command|shell|group|supp-group|whitelist-environment)\z/ )
                            {
                                my $v = shift @w;
                                $su_c     = $v if $a eq '--command' || $a eq '--session-command';
                                $su_shell = $v if $a eq '--shell';
                            }
                            next;
                        }
                        if ( $a =~ /\A-/ ) {
                            shift @w;
                            if ( @w && $a =~ /\A-[A-Za-z]*[csGgw]\z/ ) {
                                my $v = shift @w;
                                $su_c     = $v if $a =~ /c\z/;
                                $su_shell = $v if $a =~ /s\z/;
                            }
                            elsif ( $a =~ /\A-[A-Za-z]*([cs])(.+)\z/s ) {
                                $su_c     = $2 if $1 eq 'c';
                                $su_shell = $2 if $1 eq 's';
                            }
                            next;
                        }
                        last if $su_user;
                        $su_user = 1;
                        shift @w;
                    }
                    if ( defined $su_c ) {
                        unshift @w, $hd_tokens->($su_c);
                        next;
                    }
                    if ( defined $su_shell ) {
                        $su_shell =~ s{\A.*/}{};
                        return ( $su_shell, () );
                    }
                    return ( 'sh', () );
                }
                if ( exists $hd_launch_val{$norm} ) {
                    my $launcher = $norm;
                    shift @w;
                    while ( @w && $w[0] =~ /\A-/ ) {
                        my $a = shift @w;
                        last if $a eq '--';
                        if ( $a =~ /\A--/ ) {
                            if (   @w
                                && length $hd_launch_long{$launcher}
                                && $a !~ /=/
                                && $a =~ /\A--(?:$hd_launch_long{$launcher})\z/ )
                            {
                                shift @w;
                            }
                            next;
                        }
                        if (   @w
                            && length $hd_launch_val{$launcher}
                            && $a =~ /\A-[A-Za-z]*[$hd_launch_val{$launcher}]\z/ )
                        {
                            shift @w;
                        }
                    }
                    if (   $launcher eq 'timeout'
                        && @w
                        && $w[0] !~ /\A-/ )
                    {
                        shift @w;
                    }
                    if ( $launcher eq 'chroot' && @w ) {

                        # chroot's first word is a value: the new root
                        shift @w;
                    }
                    next;
                }
                if ( $norm eq 'runuser' ) {
                    shift @w;
                    my ( $ru_c, $ru_shell );
                    while (@w) {
                        my $a = $w[0];
                        if ( $a eq '--' ) { shift @w; last; }
                        if ( $a =~ /\A--/ ) {
                            shift @w;
                            if ( $a =~ /\A--(command|shell|group|supp-group|whitelist-environment|user)=(.+)\z/s )
                            {
                                $ru_c     = $2 if $1 eq 'command';
                                $ru_shell = $2 if $1 eq 'shell';
                            }
                            elsif ( @w
                                && $a =~ /\A--(?:command|shell|group|supp-group|whitelist-environment|user)\z/ )
                            {
                                my $v = shift @w;
                                $ru_c     = $v if $a eq '--command';
                                $ru_shell = $v if $a eq '--shell';
                            }
                            next;
                        }
                        if ( $a =~ /\A-/ ) {
                            shift @w;
                            if ( @w && $a =~ /\A-[A-Za-z]*[ugGscw]\z/ ) {
                                my $v = shift @w;
                                $ru_c     = $v if $a =~ /c\z/;
                                $ru_shell = $v if $a =~ /s\z/;
                            }
                            elsif ( $a =~ /\A-[A-Za-z]*([cs])(.+)\z/s ) {
                                $ru_c     = $2 if $1 eq 'c';
                                $ru_shell = $2 if $1 eq 's';
                            }
                            next;
                        }
                        last;
                    }
                    if ( defined $ru_c ) {
                        unshift @w, $hd_tokens->($ru_c);
                        next;
                    }
                    if ( defined $ru_shell ) {
                        $ru_shell =~ s{\A.*/}{};
                        return ( $ru_shell, () );
                    }
                    next;
                }
                if ( $norm eq 'eval' ) {
                    shift @w;
                    if ( @w && $w[0] =~ /\s/ ) {
                        my @rest = $hd_tokens->( join ' ', @w );
                        @w = @rest;
                    }
                    next;
                }
                if ( $norm eq 'busybox' ) {
                    shift @w;
                    next;
                }
                if ( $norm =~ /\A(?:if|then|else|elif|do|while|until|for|in|coproc|\{|\}|time|command|builtin|exec|!)\z/ ) {
                    my $kw = $norm;
                    shift @w;
                    if ( $kw eq 'time' || $kw eq 'command' || $kw eq 'exec' ) {
                        while ( @w && $w[0] =~ /\A-/ ) {
                            my $a = shift @w;
                            if (   $kw eq 'time'
                                && @w
                                && $a =~ /\A-[A-Za-z]*[of]\z/ )
                            {
                                shift @w;
                            }
                            if (   $kw eq 'exec'
                                && @w
                                && $a =~ /\A-[A-Za-z]*a\z/ )
                            {
                                shift @w;
                            }
                        }
                    }
                    next;
                }
                my $cmd = shift @w;
                $cmd =~ s/\\//g;
                $cmd =~ s/['"]//g;
                $cmd =~ s{\A.*/}{};
                return ( $cmd, @w );
            }
            return ('');
        };
        my $hd_script_for;
        my $hd_dashc = sub {
            my ( $consumer, @after ) = @_;
            my $is_ps = defined $consumer
              && $consumer =~ /\A(?:pwsh|powershell)\z/;
            for my $idx ( 0 .. $#after ) {
                my $t = $after[$idx];
                next
                  unless $t =~ /\A-[A-Za-z]*c\z/
                  || $t =~ /\A-command\z/i
                  || ( $is_ps
                    && $t =~ /\A-(?:com|comm|comma|comman|command)\z/i );
                my $str = $after[ $idx + 1 ];
                return 0 unless defined $str;
                my ( $sc, @sa ) = $hd_walk->( $hd_tokens->($str) );
                return 0 unless length $sc;
                return $hd_script_for->( $sc, @sa ) ? 1 : 0;
            }
            return 1;
        };
        $hd_script_for = sub {
            my ( $consumer, @after ) = @_;
            return 0 unless defined $consumer && length $consumer;
            if ( $consumer eq 'ssh' ) {
                my @r = @after;
                while ( @r && $r[0] =~ /\A-/ ) {
                    my $a = shift @r;
                    if ( @r && $a =~ /\A-[A-Za-z]*[bBcDEeFiIJlLmOopQRSWw]\z/ ) {
                        shift @r;
                    }
                }
                return 1 unless @r;
                shift @r;
                return 1 unless @r;
                my ( $rc, @ra ) = $hd_walk->(@r);
                return 1 unless length $rc;
                return 0 unless $hd_family->($rc);
                return $hd_dashc->( $rc, @ra );
            }
            return 0 unless $hd_family->($consumer);
            return $hd_dashc->( $consumer, @after );
        };
        while ( $i < $n ) {
            my $ch = substr( $text, $i, 1 );
            if (   $sol
                && $state eq 'normal'
                && @hd_script_active
                && !defined $hd_active )
            {
                my $eol = index( $text, "\n", $i );
                my $line
                  = $eol < 0
                  ? substr( $text, $i )
                  : substr( $text, $i, $eol - $i );
                my $chk = $line;
                $chk =~ s/\A\t+// if $hd_script_active[-1][1];
                pop @hd_script_active
                  if $chk eq $hd_script_active[-1][0];
            }
            $sol = 0;
            if ( defined $hd_active ) {
                my $eol = index( $text, "\n", $i );
                my $line = $eol < 0 ? substr( $text, $i ) : substr( $text, $i, $eol - $i );
                my $check = $line;
                $check =~ s/\A\t+// if $hd_dash;
                if ( $check eq $hd_active ) {
                    $hd_active = undef;
                }
                else {
                    for my $si ( reverse 0 .. $#hd_script_active ) {
                        my $se = $hd_script_active[$si];
                        my $sc = $line;
                        $sc =~ s/\A\t+// if $se->[1];
                        if ( $sc eq $se->[0] ) {
                            splice( @hd_script_active, $si );
                            last;
                        }
                    }
                    $out .= "\n" if $eol >= 0;
                    $i = $eol < 0 ? $n : $eol + 1;
                    next;
                }
            }
            if ( $state eq 'comment' ) {
                if ( $ch eq "\n" ) {
                    $out .= "\n";
                    $state      = 'normal';
                    $word_start = 1;
                    $sol        = 1;
                }
                $i++;
                next;
            }
            if ( $state eq 'sq' ) {
                $out .= $ch;
                $state = 'normal' if $ch eq q{'};
                $i++;
                next;
            }
            if ( $state eq 'dq' ) {
                if (   $ch eq "\\"
                    && $i + 1 < $n
                    && substr( $text, $i + 1, 1 ) eq "\n" )
                {
                    $i += 2;
                    next;
                }
                $out .= $ch;
                $state = 'normal' if $ch eq q{"};
                $i++;
                next;
            }
            if (   $ch eq "\\"
                && $i + 1 < $n
                && substr( $text, $i + 1, 1 ) eq "\n" )
            {
                $i += 2;
                next;
            }
            if ( $ch eq q{'} ) { $state = 'sq'; $out .= $ch; $word_start = 0; $i++; next; }
            if ( $ch eq q{"} ) { $state = 'dq'; $out .= $ch; $word_start = 0; $i++; next; }
            if ( $ch eq '#' && $word_start ) { $state = 'comment'; $i++; next; }
            if (   $ch eq '<'
                && $i + 2 < $n
                && substr( $text, $i + 1, 1 ) eq '<'
                && substr( $text, $i + 2, 1 ) ne '<' )
            {
                my $j    = $i + 2;
                my $dash = 0;
                if ( substr( $text, $j, 1 ) eq '-' ) { $dash = 1; $j++ }
                $j++ while $j < $n && substr( $text, $j, 1 ) =~ /[ \t]/;
                my $delim = '';
                while ( $j < $n ) {
                    my $dc = substr( $text, $j, 1 );
                    if (   $dc eq '$'
                        && $j + 1 < $n
                        && substr( $text, $j + 1, 1 ) =~ /['"]/ )
                    {
                        $j++;
                        next;
                    }
                    if ( $dc eq q{'} || $dc eq q{"} ) {
                        my $q = $dc;
                        $j++;
                        while ( $j < $n && substr( $text, $j, 1 ) ne $q ) {
                            $delim .= substr( $text, $j, 1 );
                            $j++;
                        }
                        $j++ if $j < $n;
                        next;
                    }
                    if ( $dc eq "\\" && $j + 1 < $n ) {
                        $delim .= substr( $text, $j + 1, 1 );
                        $j += 2;
                        next;
                    }
                    last if $dc =~ /[\s;|&()<>]/;
                    $delim .= $dc;
                    $j++;
                }
                if ( length $delim ) {
                    my $eol = index( $text, "\n", $j );
                    my $rest = $eol < 0 ? substr( $text, $j ) : substr( $text, $j, $eol - $j );
                    my $ls   = $i ? rindex( $text, "\n", $i - 1 ) + 1 : 0;
                    while ( $ls > 1 && substr( $text, $ls - 2, 1 ) eq "\\" ) {
                        $ls = rindex( $text, "\n", $ls - 2 ) + 1;
                    }
                    my $head = substr( $text, $ls, $i - $ls );
                    $head =~ s/\\\n//g;
                    my $generator
                      = !@hd_script_active
                      && ( $head =~ /\A\s*(?:return|print)\b/
                          || $head =~ /\A\s*(?:my|our|state)\b[^=]*=/ )
                      && $rest =~ /\A\s*\)?\s*;?\s*\}?\s*(?:#.*)?\z/;
                    my $seat = '';
                    {
                        my $seat_cut = 0;
                        my @seat_span;
                        my $seat_st = 'normal';
                        my $seat_j  = 0;
                        my $seat_n  = length $head;
                        while ( $seat_j < $seat_n ) {
                            my $sc = substr( $head, $seat_j, 1 );
                            if ( $seat_st eq 'sq' ) {
                                $seat_st = 'normal' if $sc eq q{'};
                                $seat_j++;
                                next;
                            }
                            if ( $seat_st eq 'dq' ) {
                                if (   $sc eq "\\"
                                    && $seat_j + 1 < $seat_n )
                                {
                                    $seat_j += 2;
                                    next;
                                }
                                if (   $sc eq '$'
                                    && $seat_j + 1 < $seat_n
                                    && substr( $head, $seat_j + 1, 1 ) eq '(' )
                                {
                                    push @seat_span, 'sub';
                                    $seat_j += 2;
                                    next;
                                }
                                if ( $sc eq ')' && @seat_span ) {
                                    pop @seat_span;
                                    $seat_j++;
                                    next;
                                }
                                $seat_st = 'normal' if $sc eq '"';
                                $seat_j++;
                                next;
                            }
                            if (   $sc eq "\\"
                                && $seat_j + 1 < $seat_n )
                            {
                                $seat_j += 2;
                                next;
                            }
                            if ( @seat_span && $seat_span[-1] eq 'bq' ) {
                                if ( $sc eq '`' ) { pop @seat_span }
                                $seat_j++;
                                next;
                            }
                            if ( $sc eq '`' ) {
                                push @seat_span, 'bq';
                                $seat_j++;
                                next;
                            }
                            if ( $sc eq q{'} ) {
                                $seat_st = 'sq';
                                $seat_j++;
                                next;
                            }
                            if ( $sc eq '"' ) {
                                $seat_st = 'dq';
                                $seat_j++;
                                next;
                            }
                            if (   $sc eq '$'
                                && $seat_j + 1 < $seat_n
                                && substr( $head, $seat_j + 1, 1 ) eq '(' )
                            {
                                push @seat_span, 'sub';
                                $seat_j += 2;
                                next;
                            }
                            if ( $sc eq '(' ) {
                                $seat_cut = $seat_j + 1 if !@seat_span;
                                push @seat_span, 'grp';
                                $seat_j++;
                                next;
                            }
                            if ( $sc eq ')' ) {
                                if (@seat_span) {
                                    my $seat_top = pop @seat_span;
                                    if ( $seat_top eq 'grp' && !@seat_span ) {
                                        $seat_cut = $seat_j + 1;
                                    }
                                }
                                else { $seat_cut = $seat_j + 1 }
                                $seat_j++;
                                next;
                            }
                            if ( $sc =~ /[;|&]/ && !@seat_span ) {
                                $seat_cut = $seat_j + 1;
                                $seat_j++;
                                next;
                            }
                            $seat_j++;
                        }
                        $seat = substr( $head, $seat_cut );
                    }
                    my ( $consumer, @after );
                    my @span_at;
                    {
                        my @st_stack;
                        my $s_st = 'normal';
                        my $s_j  = 0;
                        my $s_n  = length $head;
                        while ( $s_j < $s_n ) {
                            my $sc = substr( $head, $s_j, 1 );
                            if ( $s_st eq 'sq' ) {
                                $s_st = 'normal' if $sc eq q{'}; $s_j++; next;
                            }
                            if ( $s_st eq 'dq' ) {
                                if ( $sc eq "\\" && $s_j + 1 < $s_n ) { $s_j += 2; next; }
                                if (   $sc eq '$'
                                    && $s_j + 1 < $s_n
                                    && substr( $head, $s_j + 1, 1 ) eq '(' )
                                {
                                    push @st_stack, [ 'sub', $s_j ];
                                    $s_j += 2;
                                    next;
                                }
                                if ( $sc eq '`' ) {
                                    if ( @st_stack && $st_stack[-1][0] eq 'bq' ) { pop @st_stack }
                                    else { push @st_stack, [ 'bq', $s_j ] }
                                    $s_j++;
                                    next;
                                }
                                if (   $sc eq ')'
                                    && @st_stack
                                    && $st_stack[-1][0] eq 'sub' )
                                {
                                    pop @st_stack; $s_j++; next;
                                }
                                $s_st = 'normal' if $sc eq '"';
                                $s_j++;
                                next;
                            }
                            if ( $sc eq "\\" && $s_j + 1 < $s_n ) { $s_j += 2; next; }
                            if ( @st_stack && $st_stack[-1][0] eq 'bq' ) {
                                if ( $sc eq '`' ) { pop @st_stack }
                                $s_j++;
                                next;
                            }
                            if ( $sc eq '`' ) { push @st_stack, [ 'bq', $s_j ]; $s_j++; next; }
                            if ( $sc eq q{'} ) { $s_st = 'sq'; $s_j++; next; }
                            if ( $sc eq '"' ) { $s_st = 'dq'; $s_j++; next; }
                            if (   $sc eq '$'
                                && $s_j + 1 < $s_n
                                && substr( $head, $s_j + 1, 1 ) eq '(' )
                            {
                                push @st_stack, [ 'sub', $s_j ];
                                $s_j += 2;
                                next;
                            }
                            if (   $sc eq ')'
                                && @st_stack
                                && $st_stack[-1][0] eq 'sub' )
                            {
                                pop @st_stack; $s_j++; next;
                            }
                            $s_j++;
                        }
                        @span_at = @st_stack;
                    }
                    if (@span_at) {

                        # The operator stands inside a span in the
                        # seat: it feeds the command inside the
                        # span, not the seat's outer command.
                        my ( $sptype, $sppos ) = @{ $span_at[-1] };
                        my $inner = substr( $head,
                            $sppos + ( $sptype eq 'sub' ? 2 : 1 ) );
                        ( $consumer, @after )
                          = $hd_walk->( $hd_tokens->($inner) );
                    }
                    else {
                        my @words = $hd_tokens->($seat);
                        ( $consumer, @after ) = $hd_walk->(@words);
                    }
                    push @after, $hd_tokens->($rest);
                    my $script = $generator
                      || $hd_script_for->( $consumer, @after );
                    my $entry
                      = [ $delim, $dash, scalar @hd_script_active, $script ];
                    if ( $hd_prev && $hd_prev->{script} ) {
                        my $old = $hd_prev->{entry};
                        for my $qe (@hd_queue) {
                            $qe->[3] = 0 if "$qe" eq "$old";
                        }
                    }
                    push @hd_queue, $entry;
                    $hd_prev = { script => $script, entry => $entry };
                }            }
            $out .= $ch;
            if ( $ch eq "\n" && @hd_queue && !defined $hd_active ) {
                for my $qi ( 0 .. $#hd_queue ) {
                    next
                      unless $hd_queue[$qi][2] == scalar @hd_script_active;
                    my $head = splice( @hd_queue, $qi, 1 );
                    if ( $head->[3] ) {
                        push @hd_script_active, [ $head->[0], $head->[1] ];
                    }
                    else {
                        $hd_active = $head->[0];
                        $hd_dash   = $head->[1];
                    }
                    last;
                }
            }
            $hd_prev = undef if $ch eq "\n";
            if (   $state eq 'normal'
                && $ch eq '('
                && $i > 0
                && substr( $text, $i - 1, 1 ) eq '$' )
            {
                $hd_cmdsub++;
            }
            elsif ( $state eq 'normal' && $ch eq ')' && $hd_cmdsub ) {
                $hd_cmdsub--;
            }
            elsif ( $state eq 'normal' && $ch =~ /[;|&()]/ ) {
                $hd_prev = undef;
            }
            $word_start = ( $ch =~ /\s/ || $ch =~ /[;|&()]/ ) ? 1 : 0;
            $sol = 1 if $ch eq "\n";
            $i++;
        }
        return $out;
    };
    my $split_segments = sub {
        my ($text) = @_;
        my @segments;
        my @stack;
        my $cur   = '';
        my $state = 'normal';
        my $i     = 0;
        my $n     = length $text;
        while ( $i < $n ) {
            my $ch = substr( $text, $i, 1 );
            if ( $state eq 'sq' ) {
                $cur .= $ch;
                $state = 'normal' if $ch eq q{'};
                $i++;
                next;
            }
            if ( $state eq 'dq' ) {
                if ( $ch eq '`' ) {
                    push @stack, 'dq-bq';
                    push @segments, $cur;
                    $cur   = '';
                    $state = 'normal';
                    $i++;
                    next;
                }
                if (   $ch eq '$'
                    && $i + 1 < $n
                    && substr( $text, $i + 1, 1 ) eq '(' )
                {
                    push @stack, 'dq';
                    push @segments, $cur;
                    $cur   = '';
                    $state = 'normal';
                    $i += 2;
                    next;
                }
                if (   $ch eq "\\"
                    && $i + 1 < $n
                    && substr( $text, $i + 1, 1 ) =~ /\A[\$`"\\\n]\z/ )
                {
                    $cur .= $ch . substr( $text, $i + 1, 1 );
                    $i += 2;
                    next;
                }
                $cur .= $ch;
                $state = 'normal' if $ch eq q{"};
                $i++;
                next;
            }
            if ( $ch eq q{'} ) { $state = 'sq'; $cur .= $ch; $i++; next; }
            if ( $ch eq q{"} ) { $state = 'dq'; $cur .= $ch; $i++; next; }
            if (   $ch eq "\\"
                && $i + 1 < $n
                && substr( $text, $i + 1, 1 ) eq "`"
                && @stack
                && ( $stack[-1] eq "dq-bq" || $stack[-1] eq "bq-nest" ) )
            {
                if ( $stack[-1] eq "bq-nest" ) { pop @stack }
                else                           { push @stack, "bq-nest" }
                push @segments, $cur;
                $cur = "";
                $i += 2;
                next;
            }
            if ( $ch eq "\\" && $i + 1 < $n ) {
                $cur .= $ch . substr( $text, $i + 1, 1 );
                $i += 2;
                next;
            }
            if ( $ch eq ")" && @stack && $stack[-1] eq "dq" ) {
                pop @stack;
                push @segments, $cur;
                $cur   = '';
                $state = 'dq';
                $i++;
                next;
            }
            if ( $ch eq '`' && @stack && $stack[-1] eq 'dq-bq' ) {
                pop @stack;
                push @segments, $cur;
                $cur   = '';
                $state = 'dq';
                $i++;
                next;
            }
            if ( $ch =~ /[;|&()`\n]/ ) {
                push @segments, $cur;
                $cur = '';
                $i++;
                next;
            }
            $cur .= $ch;
            $i++;
        }
        push @segments, $cur;
        return @segments;
    };
    my $tokenise = sub {
        my ($segment) = @_;
        my @tokens;
        my $buf     = '';
        my $started = 0;
        my $state   = 'normal';
        my $i       = 0;
        my $n       = length $segment;
        my $flush   = sub {
            if ($started) {
                push @tokens, { text => $buf };
                $buf     = '';
                $started = 0;
            }
        };
        while ( $i < $n ) {
            my $ch = substr( $segment, $i, 1 );
            if ( $state eq 'sq' ) {
                if ( $ch eq q{'} ) { $state = 'normal' }
                else               { $buf .= $ch }
                $i++;
                next;
            }
            if ( $state eq 'dq' ) {
                if ( $ch eq q{"} ) { $state = 'normal'; $i++; next; }
                if (   $ch eq "\\"
                    && $i + 1 < $n
                    && substr( $segment, $i + 1, 1 ) =~ /\A[\$`"\\\n]\z/ )
                {
                    my $nx = substr( $segment, $i + 1, 1 );
                    $buf .= $nx unless $nx eq "\n";
                    $i += 2;
                    next;
                }
                $buf .= $ch;
                $i++;
                next;
            }
            if ( $ch =~ /\s/ ) { $flush->(); $i++; next; }
            if ( $ch eq q{'} ) { $state = 'sq'; $started = 1; $i++; next; }
            if ( $ch eq q{"} ) { $state = 'dq'; $started = 1; $i++; next; }
            if ( $ch eq "\\" && $i + 1 < $n ) {
                $buf .= substr( $segment, $i + 1, 1 );
                $started = 1;
                $i += 2;
                next;
            }
            if ( $ch eq '<' || $ch eq '>' ) {
                my $fd = '';
                if ( $started && $buf =~ /\A\d+\z/ ) {
                    $fd      = $buf;
                    $buf     = '';
                    $started = 0;
                }
                else { $flush->(); }
                my $op = $ch;
                $i++;
                if ( $i < $n ) {
                    my $nx = substr( $segment, $i, 1 );
                    if ( $nx eq $ch || $nx eq '&' || ( $ch eq '<' && $nx eq '>' ) ) {
                        $op .= $nx;
                        $i++;
                    }
                }
                if ( $i < $n && substr( $segment, $i, 1 ) !~ /\s/ ) {
                    my $tstate = 'normal';
                    while ( $i < $n ) {
                        my $tc = substr( $segment, $i, 1 );
                        if ( $tstate eq 'sq' ) {
                            $tstate = 'normal' if $tc eq q{'};
                            $i++;
                            next;
                        }
                        if ( $tstate eq 'dq' ) {
                            if ( $tc eq "\\" && $i + 1 < $n ) { $i += 2; next; }
                            $tstate = 'normal' if $tc eq q{"};
                            $i++;
                            next;
                        }
                        last if $tc =~ /\s/ || $tc eq '<' || $tc eq '>';
                        if ( $tc eq q{'} ) { $tstate = 'sq'; $i++; next; }
                        if ( $tc eq q{"} ) { $tstate = 'dq'; $i++; next; }
                        if ( $tc eq "\\" && $i + 1 < $n ) { $i += 2; next; }
                        $i++;
                    }
                    push @tokens, { text => $fd . $op, redir => 1, fused => 1 };
                }
                else {
                    push @tokens, { text => $fd . $op, redir => 1, bare => 1 };
                }
                next;
            }
            $buf .= $ch;
            $started = 1;
            $i++;
        }
        $flush->();
        return @tokens;
    };
    my @global_reads;
    my @global_writes;
    my $judge_command = sub {
        my ( $verb, $rest, $expansion ) = @_;
        my @tokens = @$rest;
        my $g      = 0;
        my $target;
        while (@tokens) {
            my $token = shift @tokens;
            if ( $token->{redir} ) {
                shift @tokens if $token->{bare} && @tokens;
                next;
            }
            my $text = $token->{text};
            if ( $text =~ /\A-([A-Za-z]*)t(.+)\z/s ) {
                $g = 1 if $1 =~ /g/;
                next;
            }
            if ( $text =~ /\A-[A-Za-z]+\z/ ) {
                $g = 1 if $text =~ /\A-[A-Za-z]*g/;
                shift @tokens if $text =~ /t\z/ && @tokens;
                next;
            }
            $target = $text;
            last;
        }
        return unless defined $target;
        return unless $g;
        return unless $target =~ /\@dd_ticket_status/ || $target =~ /\$/;
        if ($expansion) {
            push @global_reads,  "expansion-verb $verb $target";
            push @global_writes, "expansion-verb $verb $target";
        }
        elsif ( $verb =~ /\Ashow/ ) { push @global_reads, "$verb $target" }
        else                        { push @global_writes, "$verb $target" }
        return;
    };
    my %launch_val = (
        nice    => 'n',
        timeout => 'ks',
        stdbuf  => 'oie',
        ionice  => 'cnpPu',
        setsid  => '',
        nohup   => '',
        chroot  => '',
        setpriv => '',
        xargs   => 'adeEILlnPs',
    );
    my %launch_long = (
        nice    => ['adjustment'],
        timeout => [ 'kill-after', 'signal' ],
        stdbuf  => [ 'output', 'input', 'error' ],
        ionice  => [ 'class', 'classdata', 'pid', 'pgid', 'uid' ],
        setsid  => [],
        nohup   => [],
        chroot  => [ 'userspec', 'groups' ],
        setpriv => [
            'reuid', 'regid', 'groups', 'securebits',
            'ambient-caps', 'bounding-set', 'cap'
        ],
        xargs => [
            'arg-file', 'delimiter', 'eof',     'replace',
            'max-lines', 'max-args', 'max-procs', 'max-chars'
        ],
    );
    my %launch_dur  = ( timeout => 1 );
    my %launch_skip = ( chroot => 1 );
    my %verb_alias = map { $_ => 1 } qw(show-options show set-option set);
    my %keyword    = map { $_ => 1 }
      qw(if then else elif do while until for in ! time command builtin exec coproc { });
    for my $segment ( $split_segments->( $read_command_text->($core) ) ) {
        my @tokens = $tokenise->($segment);
        my $command;
        my $env_args     = 0;
        my $sudo_args    = 0;
        my $runuser_args = 0;
        my $launch;
        my $launch_dur  = 0;
        my $launch_skip = 0;
        my $kw_skip;
        while (@tokens) {
            my $token = shift @tokens;
            if ( $token->{redir} ) {
                shift @tokens if $token->{bare} && @tokens;
                next;
            }
            my $text = $token->{text};
            if ($env_args) {
                if ( $text =~ /\A--/ ) {
                    if ( $text =~ /\A--split-string=(.+)\z/s ) {
                        unshift @tokens, $tokenise->($1);
                        $env_args = 0;
                        next;
                    }
                    if (   @tokens
                        && $text !~ /=/
                        && $text =~ /\A--(unset|chdir|split-string)\z/ )
                    {
                        my $val = shift @tokens;
                        if ( $text eq "--split-string" ) {
                            unshift @tokens, $tokenise->( $val->{text} );
                            $env_args = 0;
                        }
                    }
                    next;
                }
                if ( $text =~ /\A-/ ) {
                    if ( $text =~ /\A-[A-Za-z]*S(.+)\z/s ) {
                        unshift @tokens, $tokenise->($1);
                        $env_args = 0;
                        next;
                    }
                    if ( @tokens && $text =~ /\A-[A-Za-z]*[uCS]\z/ ) {
                        my $val = shift @tokens;
                        if ( $text =~ /S\z/ ) {
                            unshift @tokens, $tokenise->( $val->{text} );
                            $env_args = 0;
                        }
                    }
                    next;
                }
                next if $text =~ /\A[A-Za-z_][A-Za-z0-9_]*=/;
                $env_args = 0;
            }
            if ( defined $kw_skip ) {
                if ( $text =~ /\A-/ ) {
                    if (   $kw_skip eq 'time'
                        && @tokens
                        && $text =~ /\A-[A-Za-z]*[of]\z/ )
                    {
                        shift @tokens;
                    }
                    elsif ( $kw_skip eq 'exec'
                        && @tokens
                        && $text =~ /\A-[A-Za-z]*a\z/ )
                    {
                        shift @tokens;
                    }
                    next;
                }
                $kw_skip = undef;
            }
            if ($sudo_args) {
                next if $text =~ /\A[A-Za-z_][A-Za-z0-9_]*=/;
                if ( $text eq '--' ) { $sudo_args = 0; next; }
                if ( $text =~ /\A-/ ) {
                    if (   @tokens
                        && $text =~ /\A--(?:user|group|host|prompt|chdir|chroot|close-from|command-timeout|role|type|other-user|timestamp-timeout|auth-type)\z/ )
                    {
                        shift @tokens;
                    }
                    elsif ( @tokens && $text =~ /\A-[A-Za-z]*[CDRTUghprtu]\z/ ) {
                        shift @tokens;
                    }
                    next;
                }
                $sudo_args = 0;
            }
            if ( defined $launch ) {
                if ( $text eq '--' ) { next; }
                if ( $text =~ /\A-/ ) {
                    if (@tokens) {
                        if ( $text =~ /\A--/ ) {
                            if (   $text !~ /=/
                                && grep { $text eq "--$_" }
                                @{ $launch_long{$launch} } )
                            {
                                shift @tokens;
                            }
                        }
                        elsif ( length $launch_val{$launch}
                            && $text =~ /\A-[A-Za-z]*[$launch_val{$launch}]\z/ )
                        {
                            shift @tokens;
                        }
                    }
                    next;
                }
                if ( $launch_dur{$launch} && !$launch_dur ) {
                    $launch_dur = 1;
                    next;
                }
                if ( $launch_skip{$launch} && !$launch_skip ) {
                    $launch_skip = 1;
                    next;
                }
                $launch = undef;
            }
            if ($runuser_args) {
                next if $text =~ /\A[A-Za-z_][A-Za-z0-9_]*=/;
                if ( $text eq '--' ) { $runuser_args = 0; next; }
                if ( $text =~ /\A-/ ) {
                    if (   @tokens
                        && $text =~ /\A--(?:user|group|supp-group|shell|command|whitelist-environment)\z/ )
                    {
                        shift @tokens;
                    }
                    elsif ( @tokens && $text =~ /\A-[A-Za-z]*[ugGscw]\z/ ) {
                        shift @tokens;
                    }
                    next;
                }
                $runuser_args = 0;
            }
            next if $text =~ /\A[A-Za-z_][A-Za-z0-9_]*=/;
            if ( $keyword{$text} ) {
                $kw_skip = $text
                  if $text eq 'time'
                  || $text eq 'command'
                  || $text eq 'exec';
                next;
            }
            my $candidate = $text;
            $candidate =~ s{\A.*/}{};
            if ( $candidate eq "env" ) { $env_args = 1; next; }
            if ( $candidate eq "sudo" ) { $sudo_args = 1; next; }
            if ( $candidate eq "runuser" ) { $runuser_args = 1; next; }
            if ( $candidate eq "eval" ) {
                my @rest = map { $_->{text} } @tokens;
                @tokens = $tokenise->( join ' ', @rest );
                next;
            }
            if ( exists $launch_val{$candidate} ) {
                $launch      = $candidate;
                $launch_dur  = 0;
                $launch_skip = 0;
                next;
            }
            next if $candidate eq "busybox";
            if (   (   $candidate eq 'nu'
                    || $candidate eq 'powershell'
                    || $candidate eq 'pwsh'
                    || ( $candidate =~ /\Ar?[a-z]*sh\z/ && $candidate ne 'ssh' ) )
                && @tokens )
            {
                my $is_ps = $candidate eq 'pwsh' || $candidate eq 'powershell';
                my @rest  = @tokens;
                my $cstr;
                while (@rest) {
                    my $rt = shift @rest;
                    next if $rt->{redir};
                    my $rtx = $rt->{text};
                    if (   $rtx =~ /\A-[A-Za-z]*c\z/
                        || ( $is_ps
                            && $rtx =~ /\A-(?:com|comm|comma|comman|command)\z/i ) )
                    {
                        my $nx = @rest ? shift @rest : undef;
                        $cstr = $nx->{text} if $nx && !$nx->{redir};
                        last;
                    }
                    last if $rtx !~ /\A-/;
                }
                if ( defined $cstr ) {
                    @tokens = $tokenise->($cstr);
                    next;
                }
            }
            $command = $token;
            last;
        }
        next unless $command;
        my $word = $command->{text};
        $word =~ s{\A.*/}{};
        if ( $word eq 'tmux' ) {
            my $verb_token;
            while (@tokens) {
                my $token = shift @tokens;
                if ( $token->{redir} ) {
                    shift @tokens if $token->{bare} && @tokens;
                    next;
                }
                my $text = $token->{text};
                if ( $text =~ /\A-/ ) {
                    if ( $text =~ /\A-[A-Za-z]*[LSfTc]./s ) {

                        # value attached to its flag: consumed whole
                    }
                    elsif ( $text =~ /\A-[A-Za-z]*[LSfTc]\z/ ) {
                        shift @tokens if @tokens;
                    }
                    next;
                }
                $verb_token = $token;
                last;
            }
            next unless $verb_token;
            my $verb = $verb_token->{text};
            if ( $verb =~ /\$/ ) {
                $judge_command->( $verb, \@tokens, 1 );
            }
            elsif ( $verb_alias{$verb} ) {
                $judge_command->( $verb, \@tokens, 0 );
            }
        }
        elsif ( $verb_alias{$word} ) {
            $judge_command->( $word, \@tokens, 0 );
        }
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
