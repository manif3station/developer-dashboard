#!/usr/bin/env perl

use strict;
use warnings;

use Cwd qw(abs_path);
use Encode qw(decode);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::XS qw(decode_json);
use Test::More;

use lib "$Bin/../lib";

# Issue 867 pins: five CLI defect families mapped against master in
# 867-map.md and ruled on by Ryan, 2 Jan 2027. D1 grep stdin, D2 unknown
# options on the lifecycle roads and version, D3 help fallback, D4 directory
# runner executing once, D5 doctor process exit following its report.
# Ryan's second ruling, 2 Jan 2027 04:43 GMT: the serve road is IN as D2's
# third road - the same defect at a third call site of the same pattern
# (the serve branch's GetOptionsFromArray in _dashboard-core), found inside
# the 867 mapping pass; no follow-on ticket.
# Correction round, Ryan 2 Jan 2027 05:37 GMT, from Iris's pin attack
# (FAULTS 5, all staging gaps; her baseline reproduced the 61/32 shape
# exact): F1 the D3 fallback is now staged on the collector, serve, auth
# and doctor tables as well as files; F2 two further help forms staged
# (help files zzz867; files zzz867 help extra867); F3 collector restart
# staged on the shared collector lifecycle parser; F4 the run.pl/run.sh
# symlink pair staged; F5 the D1 editor cell now judges the identifier on
# the editor's whole logged line. The collector status scope question is
# answered in 867-pins.md: the status branch runs no option parser at
# all, so nothing is staged for it.
# Delta correction round, Ryan 2 Jan 2027 06:28 GMT, from Iris's delta
# re-attack (FAULTS 3, all bounded; her baseline reproduced the 105/56
# shape exact and all five first corrections stand, two of them proven
# against real product mutants): D1 the F2 help-first form
# (help <table> zzz867) is now staged on the collector, serve, auth and
# doctor tables as well as files; D2 one staging of the
# option-token-before-the-action form in a trailing-help invocation
# (files --bogus867 zzz867 help), which on master exits 0 printing the
# files root help and naming nothing; D3 the runner pair is staged
# with a hardlink beside the symlink, since the same file under a
# hardlink pair executes three times on master and escapes a
# symlink-shaped fix. On her wider-die-class observation Ryan ruled:
# stop, log, config, which, init and version die at the same help site
# and are covered by construction - no extra tables staged - and the
# D3 header below is re-trued to name what is staged and what the
# shared site covers.
# Gitar round, 2 Jan 2027 (review of Felix's vehicle PR 920): the
# trailing-help recovery in Help.pm takes the first positional token
# after an unknown option, and that token can be a known option's
# value - files --bogus --output json help names 'json' as the
# unknown action, and with a real positional behind the value it
# names 'json' instead of it. The D3 family gains the two stagings
# at its end: a known option's value is a value, never an action, so
# the first form recovers no action (the standing no-action shape)
# and the second recovers the real positional. Judged against the
# implementation head: the pin stands red there until Felix's
# product fix lands behind it.
# Hugo round, 2 Jan 2027 (delta scan of PR 917 at 27935dfa, one low
# finding inside scope): Felix's fix for the Gitar point skips one
# token after every known option spelling, but the spelling list
# carries no value-taking information. Two arms are pinned at the
# D3 family end. Boolean arm: many commands' options are booleans
# (doctor --fix is 'fix!'), and the flat skip eats the real unknown
# action as the flag's value - doctor --bogus --fix zzz help exits
# 0 naming nothing at 27935dfa, where the certified head recovered
# zzz and exited 1. Abbreviated arm: the real parsers accept
# unambiguous abbreviations (Getopt::Long auto_abbrev), so files
# --bogus --out json zzz867 help still names the abbreviated
# option's value 'json' as the action at 27935dfa. The fix shape
# Hugo names: the skip driven by a per-command value-taking spec,
# exact and unambiguously abbreviated spellings, never a skip
# after a boolean option. Both arms stand red at 27935dfa until
# that fix lands behind these pins.
# CodeRabbit round, 2 Jan 2027 (review of PR 917 at aa391d997, judged by
# Maya at the rebased head a65ac19de): six findings stood on staging and
# are pinned at the end of this file, in their families. D3: the version
# command's own help path in bin/d2 bypasses help_request_text, so an
# unknown action for version dies at exit 255 with no help - the wider
# die class Ryan ruled covered by construction is not covered on this
# path. D3: an unknown action containing an apostrophe (files don't
# help) defeats the fallback's exception-text match and dies the same
# way. D3: the recovery's spelling resolution knows neither the
# parser's case-insensitive spellings (--OUTPUT) nor its single-dash
# long form (-output), both of which the real files parser accepts, so
# their values are taken as the action. D3: the middle-help claim also
# steals data commands (ask, of), whose first positional is data, not
# an action. D4: the runner-identity skip suppresses the single hook
# execution of a run.pl filed under a built-in command (version),
# which dispatch never executes as a custom target. D1: a real file
# named with the stdin label as its first segment, addressed by its
# relative name, is parsed back as the stdin label instead of the
# file. Two further findings from the same review are not pinned:
# the editor receiving the (standard input) label is the ruled D1
# shape itself, and the stale doctor, serve and version help texts
# are prose, judged in Maya's re-verification record. The same round
# localises VISUAL beside EDITOR in the D1 editor staging:
# _default_editor prefers VISUAL, so an inherited VISUAL would have
# silently replaced the fake editor on another seat.
# HeyDeer round (PR 917, 13:16 GMT): ten findings judged in Maya's
# record 867-heydeer-judgements.md. Six restate the CodeRabbit round
# above and are covered by its pins (the middle-help claim on ask/of,
# the built-in hook suppression, the version fallback, the
# apostrophe action, the --OUTPUT/-output spellings, the label-named
# file) and three are the same stale prose (the doctor exit text,
# the permissive-options manual section, the help-routing manual
# section), a fault for the fix round, not pinned. The middle-help
# finding names shapes the CodeRabbit pins did not stage - free-form
# data with help as a middle word (ask please help me, of src help
# text, of rg help src) and data ending in the word help (ask how
# do I help, of src help, of rg help), the second through the
# trailing-help road - and those are pinned at the end of this file
# in the same negative shape (HD-D3). The same round hardens three
# of this file's own fixtures with capability skips, so a seat that
# cannot stage them skips their cells with the reason named instead
# of aborting the file or judging a mangled staging: the /bin/sh
# fake editor (probed once, below), the D4 symlink pair (a seat
# that cannot create a symlink), and the D1 label-named file (a
# filesystem that cannot hold a colon in a directory entry). The
# runner and hook script fixtures are not Unix-bound in that way:
# the dispatch executes directory runners through
# Platform::command_argv_for_path, which carries its own Windows
# road. Windows/Mac unrun, never passes.
# Every run is a real bin/d2 subprocess in a throwaway HOME, following the
# t/1279 staging shape. Controls stand first in each family: a defect cell
# only judges once its premise control is green in the same run.

my $repo_root = abs_path( File::Spec->catdir( $Bin, '..' ) );
my $bin       = File::Spec->catfile( $repo_root, 'bin', 'd2' );
my $lib       = File::Spec->catdir( $repo_root, 'lib' );

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete $ENV{DEVELOPER_DASHBOARD_MAIN_GATE};
delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
delete $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
delete $ENV{RESULT};
chdir $home or die "Unable to chdir to $home: $!";

plan tests => 195;

# run_d2(%args)
# Runs bin/d2 once with the given argv and optional stdin text, capturing
# stdout, stderr and the process exit code separately. Uses IPC::Open3
# exactly as t/05's interactive runner does: Capture::Tiny's stdin
# redirection leaves a child that actually reads its stdin (the grep
# road) blocked, which the 867 pin run proved on this seat.
# Input: args array reference, optional stdin string, optional home override.
# Output: hash reference with stdout, stderr and exit (exit code, not raw $?).
sub run_d2 {
    my (%args) = @_;
    my $input = defined $args{stdin} ? $args{stdin} : '';
    require IPC::Open3;
    require Symbol;
    my $stderr_fh = Symbol::gensym();
    my ( $stdout, $stderr, $status );
    {
        local $ENV{HOME} = $args{home} if defined $args{home};
        my $pid = IPC::Open3::open3( my $child_stdin, my $child_stdout, $stderr_fh,
            $^X, '-I', $lib, $bin, @{ $args{args} } );
        print {$child_stdin} $input;
        close $child_stdin;
        $stdout = do { local $/; <$child_stdout> };
        $stderr = do { local $/; <$stderr_fh> };
        waitpid( $pid, 0 );
        $status = $?;
    }
    return {
        stdout => decode( 'UTF-8', $stdout // '' ),
        stderr => decode( 'UTF-8', $stderr // '' ),
        exit   => $status >> 8,
    };
}

# write_file($path, $body, $mode)
# Writes one fixture file, making parent directories, with an optional mode.
# Input: absolute path, body text, optional octal mode.
# Output: the path written.
sub write_file {
    my ( $path, $body, $mode ) = @_;
    my ( undef, $directory ) = File::Spec->splitpath($path);
    make_path($directory) if !-d $directory;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $body or die "Unable to write $path: $!";
    close $fh or die "Unable to close $path: $!";
    chmod $mode, $path or die "Unable to chmod $path: $!" if defined $mode;
    return $path;
}

# count_lines($path)
# Counts lines in a counter fixture, treating a missing file as zero.
# Input: absolute path. Output: line count.
sub count_lines {
    my ($path) = @_;
    return 0 if !-e $path;
    open my $fh, '<', $path or die "Unable to read $path: $!";
    my $count = 0;
    $count++ while <$fh>;
    close $fh;
    return $count;
}

# count_occurrences($text, $marker)
# Counts non-overlapping occurrences of a literal marker in captured output.
# Input: text and marker string. Output: occurrence count.
sub count_occurrences {
    my ( $text, $marker ) = @_;
    my $count = () = $text =~ /\Q$marker\E/g;
    return $count;
}

my $fixtures = File::Spec->catdir( $home, 'fixtures867' );
make_path($fixtures);
my $hay = write_file(
    File::Spec->catfile( $fixtures, 'hay.txt' ),
    "alpha needle one\nbeta line\nneedle two\n",
);
my $stdin_text = "alpha needle one\nbeta line\nneedle two\n";

my $editor_log = File::Spec->catfile( $home, 'fake-editor.log' );
my $fake_editor = write_file(
    File::Spec->catfile( $home, 'fake-editor-bin', 'fake-editor' ),
    "#!/bin/sh\nprintf '%s\\n' \"\$*\" > '$editor_log'\n",
    0755,
);

# The fake editor is a /bin/sh script. A seat whose command runner
# cannot execute a shell script (native Windows) cannot stage the
# D1 open-road cells; probe the fixture itself once, and let those
# cells skip there with the reason named (HeyDeer round).
my $editor_runnable = 0;
{
    my $probe_status = system( $fake_editor, 'probe867' );
    if ( $probe_status == 0 && -e $editor_log ) {
        open my $probe_fh, '<', $editor_log
          or die "Unable to read $editor_log: $!";
        my $probe_line = <$probe_fh> // '';
        close $probe_fh;
        $editor_runnable = $probe_line =~ /^probe867/ ? 1 : 0;
    }
    unlink $editor_log;
}

# ---------------------------------------------------------------------------
# D1 - grep over stdin: the parser must identify the stdin-labelled output
# as stdin and return it, exit 0, in the piped and the dash forms. The file
# control stands first (premise: the grep road itself works on master).
# ---------------------------------------------------------------------------
{
    my $control = run_d2( args => [ 'of', '--print', 'grep', 'needle', $hay ] );
    is( $control->{exit}, 0, 'D1 control: of --print grep on a real file exits 0' );
    is( $control->{stdout}, "$hay\n", 'D1 control: of --print grep prints the matching file' );

    my $piped = run_d2( args => [ 'of', '--print', 'grep', 'needle' ], stdin => $stdin_text );
    is( $piped->{exit}, 0, 'D1: piped stdin grep exits 0' );
    like( $piped->{stdout}, qr/standard input|stdin/i, 'D1: piped stdin grep identifies stdin in the returned matches' );
    unlike( $piped->{stderr}, qr/Unable to identify file in grep output/, 'D1: piped stdin grep does not die in the result parser' );

    my $dash = run_d2( args => [ 'of', '--print', 'grep', 'needle', '-' ], stdin => $stdin_text );
    is( $dash->{exit}, 0, 'D1: dash-form stdin grep exits 0' );
    like( $dash->{stdout}, qr/standard input|stdin/i, 'D1: dash-form stdin grep identifies stdin in the returned matches' );

  SKIP: {
        skip 'the fake-editor fixture is a shell script this seat cannot execute', 2
          if !$editor_runnable;
        my $opened;
        {
            local $ENV{EDITOR} = $fake_editor;
            local $ENV{VISUAL} = $fake_editor;
            $opened = run_d2( args => [ 'of', 'grep', 'needle' ], stdin => $stdin_text );
        }
        is( $opened->{exit}, 0, 'D1: piped stdin grep on the open road exits 0' );
        my $editor_args = '';
        if ( -e $editor_log ) {
            open my $log_fh, '<', $editor_log or die "Unable to read $editor_log: $!";
            $editor_args = do { local $/; <$log_fh> } // '';
            close $log_fh;
        }
    # The identifier is judged on the editor's whole logged line, never on
    # whitespace-split tokens: the ruled "(standard input)" label is one
    # argv element containing a space, and tokenising the line would make
    # that form unsatisfiable (Iris attack F5).
        my $editor_names_stdin =
          $editor_args =~ /\(standard input\)|\bstdin\b/i
          || ( grep { $_ eq '-' } split /\s+/, $editor_args );
        ok( $editor_names_stdin,
            'D1: the open road hands a stdin identifier to the editor' );
    }
}

# ---------------------------------------------------------------------------
# D2 - unknown options on the lifecycle roads refuse with usage instead of
# proceeding: RuntimeControl (stop), the core collector parser (collector
# stop), and the version form (an option to a command that takes none).
# Ryan's second ruling adds the serve road as the third road of the same
# defect: the serve branch's option parse in _dashboard-core discards the
# parser result the same way. Clean controls stand first for each road.
# ---------------------------------------------------------------------------
{
    my $stop_clean = run_d2( args => ['stop'] );
    is( $stop_clean->{exit}, 0, 'D2 control: d2 stop with no options exits 0' );
    like( $stop_clean->{stdout}, qr/Component/, 'D2 control: d2 stop prints its status table' );

    my $collector_clean = run_d2( args => [ 'collector', 'stop' ] );
    is( $collector_clean->{exit}, 0, 'D2 control: d2 collector stop with no options exits 0' );

    my $version_clean = run_d2( args => ['version'] );
    is( $version_clean->{exit}, 0, 'D2 control: d2 version exits 0' );
    like( $version_clean->{stdout}, qr/^\d+\.\d+/m, 'D2 control: d2 version prints the version' );

    my $stop_bogus = run_d2( args => [ 'stop', '--bogus867' ] );
    ok( $stop_bogus->{exit} != 0, 'D2: d2 stop --bogus867 refuses with a non-zero exit' );
    like( $stop_bogus->{stdout} . $stop_bogus->{stderr}, qr/Usage: d2 stop /, 'D2: d2 stop --bogus867 prints the stop usage' );
    unlike( $stop_bogus->{stdout}, qr/Component/, 'D2: d2 stop --bogus867 does not proceed to the status table' );

    my $collector_bogus = run_d2( args => [ 'collector', 'stop', '--bogus867' ] );
    ok( $collector_bogus->{exit} != 0, 'D2: d2 collector stop --bogus867 refuses with a non-zero exit' );
    like( $collector_bogus->{stdout} . $collector_bogus->{stderr}, qr/Usage: d2 collector stop /, 'D2: d2 collector stop --bogus867 prints the collector stop usage' );

    my $version_bogus = run_d2( args => [ 'version', '--bogus867' ] );
    ok( $version_bogus->{exit} != 0, 'D2: d2 version --bogus867 refuses with a non-zero exit' );
    like( $version_bogus->{stdout} . $version_bogus->{stderr}, qr/usage/i, 'D2: d2 version --bogus867 prints usage' );
    unlike( $version_bogus->{stdout}, qr/^\d+\.\d+\s*$/m, 'D2: d2 version --bogus867 does not print the version as if the option were ignored' );

    # The serve road, staged so it can really start in this throwaway
    # HOME: unique web and companion (websocket) ports derived from this
    # process, written into the home's own config before any serve runs.
    # The default companion port is a box-wide rendezvous, so an
    # unstaged serve can fail at staging for a reason that is not this
    # family's defect; the staged ports make the road's own behaviour
    # the only variable. Every serve run below is followed by a stop in
    # the same home, so no started service outlives its run.
    my $serve_port = 22000 + ( $$ % 3000 ) * 2;
    my $serve_ws_port = $serve_port + 1;
    write_file(
        File::Spec->catfile( $home, '.developer-dashboard', 'config', 'config.json' ),
        "{\n   \"web\" : {\n      \"host\" : \"127.0.0.1\",\n      \"port\" : $serve_port,\n      \"websocket_port\" : $serve_ws_port,\n      \"workers\" : 1\n   }\n}\n",
    );

    my $serve_clean = run_d2( args => [ 'serve', '--port', $serve_port ] );
    my $serve_clean_stop = run_d2( args => ['stop'] );
    is( $serve_clean->{exit}, 0, 'D2 control: d2 serve with a clean option set exits 0' );
    like( $serve_clean->{stdout}, qr/"pid"\s*:/, 'D2 control: d2 serve prints the started service pid' );
    is( $serve_clean_stop->{exit}, 0, 'D2 control: d2 stop stops the service the clean serve started' );

    my $serve_bogus = run_d2( args => [ 'serve', '--bogus867', '--port', $serve_port ] );
    run_d2( args => ['stop'] );    # hygiene: stop anything the bogus run started
    ok( $serve_bogus->{exit} != 0, 'D2: d2 serve --bogus867 refuses with a non-zero exit' );
    like( $serve_bogus->{stdout} . $serve_bogus->{stderr}, qr/Usage: d2 serve /, 'D2: d2 serve --bogus867 prints the serve usage' );
    unlike( $serve_bogus->{stdout}, qr/"pid"\s*:/, 'D2: d2 serve --bogus867 does not proceed to start the service' );

    # Collector restart rides the same collector lifecycle parser as
    # collector stop: _parse_collector_lifecycle_options is defined once
    # in _dashboard-core and called from both the stop and the restart
    # branches, so the strict pattern governs restart too (Iris attack
    # F3). The staged form hands the road an unknown collector name: the
    # road stops on the name after the parse, so no restart can proceed,
    # and on master the bogus option is consumed with a warning only -
    # the defect cell reds on the missing usage text.
    my $restart_clean = run_d2( args => [ 'collector', 'restart', 'zzz867' ] );
    like( $restart_clean->{stderr}, qr/Unknown collector 'zzz867'/,
        'D2 control: d2 collector restart with an unknown name reaches the name check and names it' );

    my $restart_bogus = run_d2( args => [ 'collector', 'restart', 'zzz867', '--bogus867' ] );
    ok( $restart_bogus->{exit} != 0, 'D2: d2 collector restart with a bogus option does not proceed' );
    like( $restart_bogus->{stdout} . $restart_bogus->{stderr}, qr/Usage: d2 collector restart /, 'D2: d2 collector restart with a bogus option prints the collector restart usage' );
}

# ---------------------------------------------------------------------------
# D3 - the help road falls back instead of dying: an unknown action before
# or after help prints the command's root help, names the unknown action,
# and exits 1, matching the top-level road's softened behaviour (control).
# The fallback is staged on the five subcommand tables the ticket's
# families name - files, collector, serve, auth and doctor: the
# before/after form on all five (Iris attack F1), and the help-first
# form on all five (delta attack D1). The other tables that die at the
# same help site - stop, log, config, which, init and version - are
# NOT staged: the die is one site in the help module and a fix there is
# generic, so those tables are covered by construction, not by cells
# (Ryan's ruling on Iris's observation, delta round). Two further
# staged forms carry help and an unknown action (F2): help before a
# known command with an unknown action, and help with a trailing extra
# token after it; and one staging carries an option token before the
# unknown action in a trailing-help invocation (delta attack D2), a
# form that never reaches either die site on master.
# ---------------------------------------------------------------------------
{
    my $files_help = run_d2( args => [ 'files', 'help' ] );
    is( $files_help->{exit}, 0, 'D3 control: d2 files help exits 0' );
    like( $files_help->{stdout}, qr/^Usage: d2 files /m, 'D3 control: d2 files help prints the files root help' );

    my $top = run_d2( args => [ 'zzz867', 'help' ] );
    is( $top->{exit}, 1, 'D3 control: d2 zzz867 help exits 1 on the softened top-level road' );
    like( $top->{stdout} . $top->{stderr}, qr/zzz867/, 'D3 control: d2 zzz867 help names the unknown command' );
    like( $top->{stdout}, qr/d2 help \[command/, 'D3 control: d2 zzz867 help prints the general help' );

    my $before = run_d2( args => [ 'files', 'zzz867', 'help' ] );
    is( $before->{exit}, 1, 'D3: d2 files zzz867 help exits 1 instead of dying' );
    like( $before->{stdout}, qr/^Usage: d2 files /m, 'D3: d2 files zzz867 help prints the files root help' );
    like( $before->{stdout} . $before->{stderr}, qr/zzz867/, 'D3: d2 files zzz867 help names the unknown action' );

    my $after = run_d2( args => [ 'files', 'help', 'zzz867' ] );
    is( $after->{exit}, 1, 'D3: d2 files help zzz867 exits 1 instead of dying' );
    like( $after->{stdout}, qr/^Usage: d2 files /m, 'D3: d2 files help zzz867 prints the files root help' );
    like( $after->{stdout} . $after->{stderr}, qr/zzz867/, 'D3: d2 files help zzz867 names the unknown action' );

    my $top_help = run_d2( args => [ 'help', 'zzz867' ] );
    is( $top_help->{exit}, 1, 'D3: d2 help zzz867 exits 1 instead of dying' );
    like( $top_help->{stdout}, qr/d2 help \[command/, 'D3: d2 help zzz867 prints the general help' );
    like( $top_help->{stdout} . $top_help->{stderr}, qr/zzz867/, 'D3: d2 help zzz867 names the unknown command' );

    # F1: the same fallback on the other subcommand tables. Each table's
    # plain help stands first as its premise (exit 0, its own root help),
    # then the unknown action in both positions, judged in the ruled
    # shape: root help on stdout, the unknown action named, exit 1.
    my @subcommand_roads = (
        [ 'collector', qr/^Usage: d2 collector /m ],
        [ 'serve',     qr/^Usage: d2 serve /m ],
        [ 'auth',      qr/^Usage: d2 auth /m ],
        [ 'doctor',    qr/^Usage: d2 doctor /m ],
    );
    for my $road (@subcommand_roads) {
        my ( $command, $root_help ) = @$road;

        my $plain = run_d2( args => [ $command, 'help' ] );
        is( $plain->{exit}, 0, "D3 control: d2 $command help exits 0" );
        like( $plain->{stdout}, $root_help, "D3 control: d2 $command help prints the $command root help" );

        my $sub_before = run_d2( args => [ $command, 'zzz867', 'help' ] );
        is( $sub_before->{exit}, 1, "D3: d2 $command zzz867 help exits 1 instead of dying" );
        like( $sub_before->{stdout}, $root_help, "D3: d2 $command zzz867 help prints the $command root help" );
        like( $sub_before->{stdout} . $sub_before->{stderr}, qr/zzz867/, "D3: d2 $command zzz867 help names the unknown action" );

        my $sub_after = run_d2( args => [ $command, 'help', 'zzz867' ] );
        is( $sub_after->{exit}, 1, "D3: d2 $command help zzz867 exits 1 instead of dying" );
        like( $sub_after->{stdout}, $root_help, "D3: d2 $command help zzz867 prints the $command root help" );
        like( $sub_after->{stdout} . $sub_after->{stderr}, qr/zzz867/, "D3: d2 $command help zzz867 names the unknown action" );
    }

    # F2, first form: help leading, a known command, an unknown action.
    # On master this dies as an unknown help target; the ruled shape is
    # the general help, the unknown action named, exit 1.
    my $help_first = run_d2( args => [ 'help', 'files', 'zzz867' ] );
    is( $help_first->{exit}, 1, 'D3: d2 help files zzz867 exits 1 instead of dying' );
    like( $help_first->{stdout}, qr/d2 help \[command/, 'D3: d2 help files zzz867 prints the general help' );
    like( $help_first->{stdout} . $help_first->{stderr}, qr/zzz867/, 'D3: d2 help files zzz867 names the unknown action' );

    # F2, second form: an unknown action, then help, then a trailing
    # extra token. On master the invocation leaves the help road
    # entirely (exit 2, the short files usage on stderr only, the
    # unknown action named nowhere), so the root help is judged on
    # stdout, where the short usage never lands. The naming cell accepts
    # either unknown token: zzz867 sits in the action slot and extra867
    # trails it, and naming either names the invocation's unknown part.
    my $trailing = run_d2( args => [ 'files', 'zzz867', 'help', 'extra867' ] );
    is( $trailing->{exit}, 1, 'D3: d2 files zzz867 help extra867 exits 1 instead of dying' );
    like( $trailing->{stdout}, qr/^Usage: d2 files /m, 'D3: d2 files zzz867 help extra867 prints the files root help' );
    like( $trailing->{stdout} . $trailing->{stderr}, qr/zzz867|extra867/, 'D3: d2 files zzz867 help extra867 names the unknown action' );

    # Delta D1: the F2 help-first form staged on the other four
    # tables. On master each dies as an unknown help target (exit
    # 255, nothing on stdout); the ruled shape is the one the files
    # form already pins - the general help, the unknown action named,
    # exit 1. Each table's help-first premise stands first: help
    # <table> exits 0 and prints that table's own root help, so the
    # road the form rides is proven standing before its defect cells
    # judge it.
    my @help_first_roads = (
        [ 'collector', qr/^Usage: d2 collector /m ],
        [ 'serve',     qr/^Usage: d2 serve /m ],
        [ 'auth',      qr/^Usage: d2 auth /m ],
        [ 'doctor',    qr/^Usage: d2 doctor /m ],
    );
    for my $road (@help_first_roads) {
        my ( $command, $root_help ) = @$road;

        my $known = run_d2( args => [ 'help', $command ] );
        is( $known->{exit}, 0, "D3 control: d2 help $command exits 0" );
        like( $known->{stdout}, $root_help, "D3 control: d2 help $command prints the $command root help" );

        my $help_first_table = run_d2( args => [ 'help', $command, 'zzz867' ] );
        is( $help_first_table->{exit}, 1, "D3: d2 help $command zzz867 exits 1 instead of dying" );
        like( $help_first_table->{stdout}, qr/d2 help \[command/, "D3: d2 help $command zzz867 prints the general help" );
        like( $help_first_table->{stdout} . $help_first_table->{stderr}, qr/zzz867/, "D3: d2 help $command zzz867 names the unknown action" );
    }

    # Delta D2: an option token before the unknown action in a
    # trailing-help invocation. On master this form never reaches a
    # die site: the leading-action path stops at the option token, the
    # path comes back empty, and the invocation exits 0 printing the
    # files root help and naming nothing (the collector mirror of the
    # form behaves identically on master; files is the staged road).
    # The ruled shape is the trailing-help shape: the command's root
    # help on stdout, the unknown action named, exit 1 - so on master
    # the root-help cell stands green and the exit and naming cells
    # carry the red.
    my $option_first = run_d2( args => [ 'files', '--bogus867', 'zzz867', 'help' ] );
    is( $option_first->{exit}, 1, 'D3: d2 files --bogus867 zzz867 help exits 1 instead of dropping the action' );
    like( $option_first->{stdout}, qr/^Usage: d2 files /m, 'D3: d2 files --bogus867 zzz867 help prints the files root help' );
    like( $option_first->{stdout} . $option_first->{stderr}, qr/zzz867/, 'D3: d2 files --bogus867 zzz867 help names the unknown action' );

    # Gitar round: the recovery must not take a known option's value
    # as the action. The value token after a known option is a value,
    # never an action (the --opt=value spelling carries its value on
    # the same token). With no positional behind the value, the
    # invocation recovers no action and takes the standing no-action
    # trailing-help shape the controls prove (files root help, exit
    # 0, nothing named); with a real positional behind the value, the
    # recovery names that positional, with exit 1. On the
    # implementation head both forms name 'json' instead.
    my $value_first = run_d2( args => [ 'files', '--bogus', '--output', 'json', 'help' ] );
    is( $value_first->{exit}, 0, 'D3: d2 files --bogus --output json help exits 0 - no action stands in the invocation to name' );
    like( $value_first->{stdout}, qr/^Usage: d2 files /m, 'D3: d2 files --bogus --output json help prints the files root help' );
    unlike( $value_first->{stdout} . $value_first->{stderr}, qr/Unknown action 'json'/, 'D3: d2 files --bogus --output json help does not name the option value as the action' );

    my $value_then_action = run_d2( args => [ 'files', '--bogus', '--output', 'json', 'zzz867', 'help' ] );
    is( $value_then_action->{exit}, 1, 'D3: d2 files --bogus --output json zzz867 help exits 1' );
    like( $value_then_action->{stdout}, qr/^Usage: d2 files /m, 'D3: d2 files --bogus --output json zzz867 help prints the files root help' );
    like( $value_then_action->{stdout} . $value_then_action->{stderr}, qr/zzz867/, 'D3: d2 files --bogus --output json zzz867 help names the unknown action zzz867, not the option value' );

    my $eq_value = run_d2( args => [ 'files', '--bogus', '--output=json', 'help' ] );
    is( $eq_value->{exit}, 0, 'D3 control: d2 files --bogus --output=json help exits 0' );
    unlike( $eq_value->{stdout} . $eq_value->{stderr}, qr/Unknown action/, 'D3 control: d2 files --bogus --output=json help names no unknown action' );

    # Hugo round, arm 1 - a known boolean option takes no value, so
    # the token after it is a positional, never a value to skip.
    # Doctor's --fix is a boolean ('fix!' in the doctor branch's own
    # spec) and stands in the flat known-spelling list Felix's skip
    # walks: at 27935dfa the walk eats zzz as the flag's value and
    # the invocation exits 0 naming nothing, weakening the certified
    # D3 ground (at the certified head the walk recovered zzz and
    # exited 1 naming it). The ruled shape is the trailing-help
    # shape: the doctor root help, the unknown action named, exit 1.
    # The no-positional control stands first in the same shape the
    # files controls prove: no action in the invocation, exit 0,
    # nothing named - a fix that skips nothing after a boolean must
    # still not invent an action there.
    my $bool_no_action = run_d2( args => [ 'doctor', '--bogus', '--fix', 'help' ] );
    is( $bool_no_action->{exit}, 0, 'D3 control: d2 doctor --bogus --fix help exits 0 - no action stands in the invocation to name' );
    unlike( $bool_no_action->{stdout} . $bool_no_action->{stderr}, qr/Unknown action/, 'D3 control: d2 doctor --bogus --fix help names no unknown action' );

    my $bool_flag = run_d2( args => [ 'doctor', '--bogus', '--fix', 'zzz', 'help' ] );
    is( $bool_flag->{exit}, 1, 'D3: d2 doctor --bogus --fix zzz help exits 1 - the token after a boolean flag is the unknown action, not its value' );
    like( $bool_flag->{stdout}, qr/^Usage: d2 doctor /m, 'D3: d2 doctor --bogus --fix zzz help prints the doctor root help' );
    like( $bool_flag->{stdout} . $bool_flag->{stderr}, qr/zzz/, 'D3: d2 doctor --bogus --fix zzz help names the unknown action zzz' );

    # Hugo round, arm 2 - the parsers accept unambiguous
    # abbreviations of known options (Getopt::Long auto_abbrev is
    # in force), so the recovery's skip must know the abbreviated
    # spelling too: --out is --output abbreviated, its value is a
    # value, never an action. At 27935dfa the walk does not know
    # --out, skips nothing, and names 'json' in both forms below.
    # The attached --out=json control proves the abbreviation
    # itself is accepted with its value on the same token.
    my $abbrev_eq = run_d2( args => [ 'files', '--bogus', '--out=json', 'zzz867', 'help' ] );
    is( $abbrev_eq->{exit}, 1, 'D3 control: d2 files --bogus --out=json zzz867 help exits 1' );
    like( $abbrev_eq->{stdout} . $abbrev_eq->{stderr}, qr/zzz867/, 'D3 control: d2 files --bogus --out=json zzz867 help names the unknown action zzz867' );

    my $abbrev_value = run_d2( args => [ 'files', '--bogus', '--out', 'json', 'help' ] );
    is( $abbrev_value->{exit}, 0, 'D3: d2 files --bogus --out json help exits 0 - the abbreviated option value is a value, no action stands to name' );
    like( $abbrev_value->{stdout}, qr/^Usage: d2 files /m, 'D3: d2 files --bogus --out json help prints the files root help' );
    unlike( $abbrev_value->{stdout} . $abbrev_value->{stderr}, qr/Unknown action 'json'/, 'D3: d2 files --bogus --out json help does not name the abbreviated option value as the action' );

    my $abbrev_then_action = run_d2( args => [ 'files', '--bogus', '--out', 'json', 'zzz867', 'help' ] );
    is( $abbrev_then_action->{exit}, 1, 'D3: d2 files --bogus --out json zzz867 help exits 1' );
    like( $abbrev_then_action->{stdout}, qr/^Usage: d2 files /m, 'D3: d2 files --bogus --out json zzz867 help prints the files root help' );
    like( $abbrev_then_action->{stdout} . $abbrev_then_action->{stderr}, qr/zzz867/, 'D3: d2 files --bogus --out json zzz867 help names the unknown action zzz867, not the abbreviated option value' );
}

# ---------------------------------------------------------------------------
# D4 - a directory command's own runner executes once, as the command: the
# hook chain skips the runner file whatever its name (run.pl and run.sh
# pinned), the plain run name is the standing control, and a separate hook
# in the same directory still runs exactly once. The last stagings are
# the runner pairs: run.sh as a symlink to run.pl (Iris attack F4) and
# run.sh as a hardlink to run.pl (delta attack D3) each give one file
# two runner names, and on master the file executes three times under
# either link type - the defect is the runner file answering to two
# names in its directory, not the link type.
# ---------------------------------------------------------------------------
{
    my $cli_root = File::Spec->catdir( $home, '.developer-dashboard', 'cli' );

    my $pl_counter = File::Spec->catfile( $home, 'd4-pl.count' );
    write_file(
        File::Spec->catfile( $cli_root, 'probe867pl', 'run.pl' ),
        "#!$^X\nuse strict;\nuse warnings;\nopen my \$f, '>>', '$pl_counter' or die;\nprint \$f \"ran\\n\";\nclose \$f;\nprint \"PLMARK867\\n\";\n",
        0755,
    );
    my $pl = run_d2( args => [ 'probe867pl', 'hello' ] );
    is( $pl->{exit}, 0, 'D4: the run.pl directory command exits 0' );
    is( count_lines($pl_counter), 1, 'D4: run.pl executes exactly once' );
    is( count_occurrences( $pl->{stdout}, 'PLMARK867' ), 1, 'D4: run.pl output prints exactly once' );

    my $sh_counter = File::Spec->catfile( $home, 'd4-sh.count' );
    write_file(
        File::Spec->catfile( $cli_root, 'probe867sh', 'run.sh' ),
        "#!/bin/sh\necho ran >> '$sh_counter'\necho SHMARK867\n",
        0755,
    );
    my $sh = run_d2( args => [ 'probe867sh', 'hello' ] );
    is( count_lines($sh_counter), 1, 'D4: run.sh executes exactly once' );
    is( count_occurrences( $sh->{stdout}, 'SHMARK867' ), 1, 'D4: run.sh output prints exactly once' );

    my $run_counter = File::Spec->catfile( $home, 'd4-run.count' );
    write_file(
        File::Spec->catfile( $cli_root, 'probe867run', 'run' ),
        "#!$^X\nuse strict;\nuse warnings;\nopen my \$f, '>>', '$run_counter' or die;\nprint \$f \"ran\\n\";\nclose \$f;\nprint \"RUNMARK867\\n\";\n",
        0755,
    );
    my $run = run_d2( args => [ 'probe867run', 'hello' ] );
    is( count_lines($run_counter), 1, 'D4 control: the runner named run executes exactly once' );

    my $hook_runner_counter = File::Spec->catfile( $home, 'd4-hookrun.count' );
    my $hook_counter        = File::Spec->catfile( $home, 'd4-hook.count' );
    write_file(
        File::Spec->catfile( $cli_root, 'probe867hook', 'run.pl' ),
        "#!$^X\nuse strict;\nuse warnings;\nopen my \$f, '>>', '$hook_runner_counter' or die;\nprint \$f \"ran\\n\";\nclose \$f;\nprint \"HKMARK867\\n\";\n",
        0755,
    );
    write_file(
        File::Spec->catfile( $cli_root, 'probe867hook', 'zz-hook.pl' ),
        "#!$^X\nuse strict;\nuse warnings;\nopen my \$f, '>>', '$hook_counter' or die;\nprint \$f \"ran\\n\";\nclose \$f;\nprint \"ZZMARK867\\n\";\n",
        0755,
    );
    my $hooked = run_d2( args => [ 'probe867hook', 'hello' ] );
    is( $hooked->{exit}, 0, 'D4: the directory command with a separate hook exits 0' );
    is( count_lines($hook_counter), 1, 'D4: a separate hook in the command directory still runs exactly once' );
    is( count_lines($hook_runner_counter), 1, 'D4: run.pl beside a separate hook executes exactly once, as the command' );

    my $pair_counter = File::Spec->catfile( $home, 'd4-pair.count' );
    my $pair_runner  = File::Spec->catfile( $cli_root, 'probe867pair', 'run.pl' );
    write_file(
        $pair_runner,
        "#!$^X\nuse strict;\nuse warnings;\nopen my \$f, '>>', '$pair_counter' or die;\nprint \$f \"ran\\n\";\nclose \$f;\nprint \"PAIRMARK867\\n\";\n",
        0755,
    );
    my $pair_linked = eval {
        symlink( $pair_runner, File::Spec->catfile( $cli_root, 'probe867pair', 'run.sh' ) );
    } ? 1 : 0;
  SKIP: {
        skip 'this seat cannot create a symlink fixture', 3 if !$pair_linked;
        my $pair = run_d2( args => [ 'probe867pair', 'hello' ] );
        is( $pair->{exit}, 0, 'D4: the symlink-pair directory command exits 0' );
        is( count_lines($pair_counter), 1, 'D4: run.pl with a run.sh symlink to it executes exactly once' );
        is( count_occurrences( $pair->{stdout}, 'PAIRMARK867' ), 1, 'D4: the symlink pair output prints exactly once' );
    }

    my $hard_counter = File::Spec->catfile( $home, 'd4-hard.count' );
    my $hard_runner  = File::Spec->catfile( $cli_root, 'probe867hard', 'run.pl' );
    write_file(
        $hard_runner,
        "#!$^X\nuse strict;\nuse warnings;\nopen my \$f, '>>', '$hard_counter' or die;\nprint \$f \"ran\\n\";\nclose \$f;\nprint \"HARDMARK867\\n\";\n",
        0755,
    );
    link( $hard_runner, File::Spec->catfile( $cli_root, 'probe867hard', 'run.sh' ) )
      or die "Unable to hardlink the runner pair: $!";
    my $hard = run_d2( args => [ 'probe867hard', 'hello' ] );
    is( $hard->{exit}, 0, 'D4: the hardlink-pair directory command exits 0' );
    is( count_lines($hard_counter), 1, 'D4: run.pl with a run.sh hardlink to it executes exactly once' );
    is( count_occurrences( $hard->{stdout}, 'HARDMARK867' ), 1, 'D4: the hardlink pair output prints exactly once' );
}

# ---------------------------------------------------------------------------
# D5 residual - the doctor branch's process exit follows its report:
# non-zero when the report's ok is 0, zero when ok is 1. The report content
# itself is pinned by t/07 and t/78 and is used here only as the premise
# each exit cell judges against. A fresh home reports ok 0 (helpers
# unstaged); after a --fix run the same home reports ok 1.
# ---------------------------------------------------------------------------
{
    my $home2 = tempdir( CLEANUP => 1 );
    chdir $home2 or die "Unable to chdir to $home2: $!";

    my $fresh = run_d2( home => $home2, args => ['doctor'] );
    my $fresh_report = eval { decode_json( $fresh->{stdout} ) };
    ok( $fresh_report && defined $fresh_report->{ok}, 'D5 premise: the fresh-home doctor run prints a JSON report with an ok flag' );
    is( $fresh_report ? $fresh_report->{ok} : undef, 0, 'D5 premise: the fresh-home doctor report is ok 0 while helpers are unstaged' );
    ok( $fresh->{exit} != 0, 'D5: the doctor process exit is non-zero when the report is ok 0' );

    my $fix = run_d2( home => $home2, args => [ 'doctor', '--fix' ] );
    my $fix_report = eval { decode_json( $fix->{stdout} ) };
    is( $fix_report ? $fix_report->{ok} : undef, 0, 'D5 premise: the --fix run still reports the ok 0 findings it repaired' );
    ok( $fix->{exit} != 0, 'D5: the --fix doctor process exit is non-zero when its report is ok 0' );

    my $clean = run_d2( home => $home2, args => ['doctor'] );
    my $clean_report = eval { decode_json( $clean->{stdout} ) };
    is( $clean_report ? $clean_report->{ok} : undef, 1, 'D5 premise: after the --fix run the doctor report is ok 1' );
    is( $clean->{exit}, 0, 'D5: the doctor process exit is zero when the report is ok 1' );

    my $hook_root = File::Spec->catdir( $home2, '.developer-dashboard', 'cli', 'doctor.d' );
    make_path($hook_root);
    chmod 0700, $hook_root;
    write_file(
        File::Spec->catfile( $hook_root, '00-fail867.pl' ),
        "#!$^X\nuse strict;\nuse warnings;\nexit 3;\n",
        0700,
    );
    my $hooked = run_d2( home => $home2, args => ['doctor'] );
    my $hooked_report = eval { decode_json( $hooked->{stdout} ) };
    ok( $hooked_report && ( $hooked_report->{hook_failures} || 0 ) >= 1, 'D5 premise: the failing doctor hook is counted in the report hook_failures' );
    is( $hooked_report ? $hooked_report->{ok} : undef, 0, 'D5 premise: the failing doctor hook makes the report ok 0' );
    ok( $hooked->{exit} != 0, 'D5: the doctor process exit is non-zero when a hook failure makes the report ok 0' );

    chdir $home or die "Unable to chdir back to $home: $!";
}
# ---------------------------------------------------------------------------
# CodeRabbit round - six standing findings from the PR 917 review, pinned
# in their families against the rebased implementation head a65ac19de.
# Felix's product fixes land behind these pins. Controls stand first in
# each staging.
# ---------------------------------------------------------------------------
{
    # D3, version table: the clean help forms stand first (premise: the
    # version help road itself works at this head).
    my $version_help = run_d2( args => [ 'version', 'help' ] );
    is( $version_help->{exit}, 0, 'CR-D3 control: d2 version help exits 0' );
    like( $version_help->{stdout}, qr/^Usage: d2 version$/m, 'CR-D3 control: d2 version help prints the version root help' );

    my $version_mid = run_d2( args => [ 'version', 'zzz867', 'help' ] );
    is( $version_mid->{exit}, 1, 'CR-D3: d2 version zzz867 help falls back with exit 1, not a die' );
    like( $version_mid->{stdout}, qr/^Usage: d2 version$/m, 'CR-D3: d2 version zzz867 help prints the version root help' );
    like( $version_mid->{stderr}, qr/Unknown action 'zzz867' for d2 command 'version'/, 'CR-D3: d2 version zzz867 help names the unknown action' );

    my $version_flag = run_d2( args => [ 'version', 'zzz867', '--help' ] );
    is( $version_flag->{exit}, 1, 'CR-D3: d2 version zzz867 --help falls back with exit 1, not a die' );
    like( $version_flag->{stdout}, qr/^Usage: d2 version$/m, 'CR-D3: d2 version zzz867 --help prints the version root help' );
    like( $version_flag->{stderr}, qr/Unknown action 'zzz867' for d2 command 'version'/, 'CR-D3: d2 version zzz867 --help names the unknown action' );

    # D3, apostrophe action: the fallback must judge the action unknown
    # without parsing its name out of the exception text.
    my $apos = run_d2( args => [ 'files', "don't", 'help' ] );
    is( $apos->{exit}, 1, "CR-D3: d2 files don't help falls back with exit 1, not a die" );
    like( $apos->{stdout}, qr/^Usage: d2 files /m, "CR-D3: d2 files don't help prints the files root help" );
    like( $apos->{stderr}, qr/Unknown action 'don't' for d2 command 'files'/, "CR-D3: d2 files don't help names the unknown action" );

    # D3, parser spellings: --OUTPUT and -output are spellings the real
    # files parser accepts for --output (probed on the real road in
    # Maya's re-verification record), so their values are values.
    my $upper = run_d2( args => [ 'files', '--bogus', '--OUTPUT', 'json', 'help' ] );
    is( $upper->{exit}, 0, 'CR-D3: files --bogus --OUTPUT json help recovers no action and exits 0' );
    like( $upper->{stdout}, qr/^Usage: d2 files /m, 'CR-D3: files --bogus --OUTPUT json help prints the files root help' );
    unlike( $upper->{stderr}, qr/Unknown action 'json'/, 'CR-D3: files --bogus --OUTPUT json help does not name the value as the action' );

    my $single = run_d2( args => [ 'files', '--bogus', '-output', 'json', 'help' ] );
    is( $single->{exit}, 0, 'CR-D3: files --bogus -output json help recovers no action and exits 0' );
    like( $single->{stdout}, qr/^Usage: d2 files /m, 'CR-D3: files --bogus -output json help prints the files root help' );
    unlike( $single->{stderr}, qr/Unknown action 'json'/, 'CR-D3: files --bogus -output json help does not name the value as the action' );

    my $upper_action = run_d2( args => [ 'files', '--bogus', '--OUTPUT', 'json', 'zzz867', 'help' ] );
    is( $upper_action->{exit}, 1, 'CR-D3: files --bogus --OUTPUT json zzz867 help falls back with exit 1' );
    like( $upper_action->{stdout}, qr/^Usage: d2 files /m, 'CR-D3: files --bogus --OUTPUT json zzz867 help prints the files root help' );
    like( $upper_action->{stderr}, qr/Unknown action 'zzz867' for d2 command 'files'/, 'CR-D3: files --bogus --OUTPUT json zzz867 help names the real positional' );
    unlike( $upper_action->{stderr}, qr/Unknown action 'json'/, 'CR-D3: files --bogus --OUTPUT json zzz867 help does not name the value as the action' );

    # D3, data commands: the middle-help claim must not steal a command
    # whose first positional is data. The cells judge the negative
    # shape - the fallback's own sentence and rendered root help stay
    # out of the run; what the command itself then does is its own
    # road's business.
    my $ask_mid = run_d2( args => [ 'ask', 'zzz867', 'help', 'extra867' ] );
    unlike( $ask_mid->{stderr}, qr/Unknown action 'zzz867' for d2 command 'ask'/, 'CR-D3: d2 ask zzz867 help extra867 is not claimed by the help fallback' );
    ok( !( $ask_mid->{exit} == 1 && $ask_mid->{stdout} =~ /^Usage: d2 ask /m ), 'CR-D3: d2 ask zzz867 help extra867 does not render the ask root help as a fallback' );

    my $of_mid = run_d2( args => [ 'of', 'zzz867', 'help', 'extra867' ] );
    unlike( $of_mid->{stderr}, qr/Unknown action 'zzz867' for d2 command 'of'/, 'CR-D3: d2 of zzz867 help extra867 is not claimed by the help fallback' );
    ok( !( $of_mid->{exit} == 1 && $of_mid->{stdout} =~ /^Usage: d2 of /m ), 'CR-D3: d2 of zzz867 help extra867 does not render the of root help as a fallback' );

    # D4, built-in command: a run.pl filed under a built-in command's
    # directory is a hook, never the command's runner - dispatch owns
    # version and never executes it as a custom target - so the hook
    # chain must not skip it.
    my $version_counter = File::Spec->catfile( $home, 'cr-version.count' );
    write_file(
        File::Spec->catfile( $home, '.developer-dashboard', 'cli', 'version', 'run.pl' ),
        "#!$^X\nuse strict;\nuse warnings;\nopen my \$f, '>>', '$version_counter' or die;\nprint \$f \"ran\\n\";\nclose \$f;\n",
        0755,
    );
    my $version_run = run_d2( args => ['version'] );
    is( $version_run->{exit}, 0, 'CR-D4: d2 version with a run.pl in its cli directory exits 0' );
    like( $version_run->{stdout}, qr/^\d+\.\d+/m, 'CR-D4: d2 version still prints the version' );
    is( count_lines($version_counter), 1, 'CR-D4: the run.pl under a built-in command executes exactly once, as a hook' );

    # D1, label-named file: a real file whose relative name begins with
    # the stdin label segment parses to the full filename, not the
    # label. Staged from inside the fixture directory so grep's output
    # line begins with the label segment itself.
    my $label_dir  = File::Spec->catdir( $home, 'cr-label' );
    my $label_name = '(standard input):12:file';
    make_path($label_dir);
    my $label_staged = eval {
        write_file( File::Spec->catfile( $label_dir, $label_name ), "needle here\n" );
        1;
    } // 0;
    if ($label_staged) {
        opendir my $label_dh, $label_dir
          or die "Unable to read $label_dir: $!";
        my @label_entries = readdir $label_dh;
        closedir $label_dh;
        $label_staged = ( grep { $_ eq $label_name } @label_entries ) ? 1 : 0;
    }
  SKIP: {
        skip 'this filesystem cannot hold a colon in a filename', 3 if !$label_staged;
        chdir $label_dir or die "Unable to chdir to $label_dir: $!";
        my $labelled = run_d2( args => [ 'of', '--print', 'grep', 'needle', $label_name ] );
        chdir $home or die "Unable to chdir back to $home: $!";
        is( $labelled->{exit}, 0, 'CR-D1: grep on the label-named file by its relative name exits 0' );
        is( $labelled->{stdout}, "(standard input):12:file\n", 'CR-D1: the returned match is the full filename, not the stdin label' );
        unlike( $labelled->{stdout}, qr/\A\(standard input\)\n?\z/, 'CR-D1: the stdin label alone is not returned for a real file' );
    }

    # D3, data commands, HeyDeer shapes: the claim also fires on
    # free-form data carrying the word help - as a middle word with
    # data after it (ask please help me, of src help text, of rg
    # help src), through the middle-help branch, and as the final
    # word of a multi-word question or search (ask how do I help,
    # of src help, of rg help), through the trailing-help road.
    # Same negative shape as the CodeRabbit cells above: the
    # fallback's sentence and rendered root help stay out of the run.
    my $ask_words = run_d2( args => [ 'ask', 'please', 'help', 'me' ] );
    unlike( $ask_words->{stderr}, qr/Unknown action 'please' for d2 command 'ask'/, 'HD-D3: d2 ask please help me is not claimed by the help fallback' );
    ok( !( $ask_words->{exit} == 1 && $ask_words->{stdout} =~ /^Usage: d2 ask /m ), 'HD-D3: d2 ask please help me does not render the ask root help as a fallback' );

    my $of_words = run_d2( args => [ 'of', 'src', 'help', 'text' ] );
    unlike( $of_words->{stderr}, qr/Unknown action 'src' for d2 command 'of'/, 'HD-D3: d2 of src help text is not claimed by the help fallback' );
    ok( !( $of_words->{exit} == 1 && $of_words->{stdout} =~ /^Usage: d2 of /m ), 'HD-D3: d2 of src help text does not render the of root help as a fallback' );

    my $of_rg_words = run_d2( args => [ 'of', 'rg', 'help', 'src' ] );
    unlike( $of_rg_words->{stderr}, qr/Unknown action 'rg' for d2 command 'of'/, 'HD-D3: d2 of rg help src is not claimed by the help fallback' );
    ok( !( $of_rg_words->{exit} == 1 && $of_rg_words->{stdout} =~ /^Usage: d2 of /m ), 'HD-D3: d2 of rg help src does not render the of root help as a fallback' );

    my $ask_tail = run_d2( args => [ 'ask', 'how', 'do', 'I', 'help' ] );
    unlike( $ask_tail->{stderr}, qr/Unknown action 'how' for d2 command 'ask'/, 'HD-D3: d2 ask how do I help is not claimed by the help fallback' );
    ok( !( $ask_tail->{exit} == 1 && $ask_tail->{stdout} =~ /^Usage: d2 ask /m ), 'HD-D3: d2 ask how do I help does not render the ask root help as a fallback' );

    my $of_tail = run_d2( args => [ 'of', 'src', 'help' ] );
    unlike( $of_tail->{stderr}, qr/Unknown action 'src' for d2 command 'of'/, 'HD-D3: d2 of src help is not claimed by the help fallback' );
    ok( !( $of_tail->{exit} == 1 && $of_tail->{stdout} =~ /^Usage: d2 of /m ), 'HD-D3: d2 of src help does not render the of root help as a fallback' );

    my $of_rg_tail = run_d2( args => [ 'of', 'rg', 'help' ] );
    unlike( $of_rg_tail->{stderr}, qr/Unknown action 'rg' for d2 command 'of'/, 'HD-D3: d2 of rg help is not claimed by the help fallback' );
    ok( !( $of_rg_tail->{exit} == 1 && $of_rg_tail->{stdout} =~ /^Usage: d2 of /m ), 'HD-D3: d2 of rg help does not render the of root help as a fallback' );
}

__END__

=head1 NAME

t/1318-issue867-cli-defects.t - Issue 867 CLI defect pins: grep stdin, strict lifecycle options, help fallback, directory runner once, doctor exit

=head1 PURPOSE

This test pins the five CLI defect families of Issue 867 as ruled by Ryan
on 2 Jan 2027, each judged by behaviour at the real bin/d2 boundary in a
throwaway HOME. D1: grep output labelled as standard input is identified
as stdin and returned with exit 0, in the piped and dash forms, file
controls unchanged. D2: an unrecognised option on the lifecycle roads
(RuntimeControl stop, the core collector parser) refuses with usage
instead of proceeding, an option handed to version, which takes none,
is not silently ignored, the serve road - ruled in as the third
road of the same defect - refuses with the serve usage instead of
starting the service, and collector restart, which shares the
collector lifecycle parser with collector stop, refuses the same way.
D3: an unknown action before or after help
prints the command's root help, names the unknown action and exits 1,
matching the top-level road, on the five subcommand tables the
ticket's families name (files, collector, serve, auth and doctor), in
the help-first form on all five, in the two further help forms
(help files zzz867; files zzz867 help extra867), and in the
option-token trailing-help form (files --bogus867 zzz867 help), and
the recovery-value form (files --bogus --output json help), where the
recovery must not take a known option's value as the action, and the
two Hugo-round arms of that same form: the boolean arm
(doctor --bogus --fix zzz help), where the token after a known
boolean option is the unknown action and must be named, never
skipped as the flag's value, and the abbreviated arm
(files --bogus --out json zzz867 help), where an unambiguously
abbreviated known option's value is likewise a value, never the
action. The
remaining tables that die at the same help site (stop, log, config,
which, init, version) are covered by construction - the die is one
site and a fix there is generic - and are not staged. D4: a directory command's own runner
executes once, as the command, whatever its name, including when a
second runner name is a symlink or a hardlink to it. D5 residual: the
doctor process exit follows its report, non-zero when ok is 0.

=head1 WHY IT EXISTS

Each family was proven standing on master ddab0eaee by the 867
investigation (867-map.md): grep died in its result parser on stdin
output, unknown lifecycle options warned and proceeded with exit 0 (the
serve instance of that defect was proven live in the same pass: a bogus
option warned and the server started), help
after a bad positional died at exit 255, a run.pl directory runner
executed twice (once as a hook, once as the command), and the doctor
process exited 0 even when its own report said ok 0. Without pins, a fix
for any of these could regress silently, and a partial fix could leave
the warned-and-proceeded or died roads standing behind a green suite.

=head1 WHEN TO USE

Run this test when changing the open-file grep adapter, lifecycle or
collector option parsing, the serve branch's option parsing, the
version command's argument handling, the
help request road, the bin/d2 hook chain or directory runner resolution,
or the doctor branch's exit handling.

=head1 HOW TO USE

Run C<prove -Ilib t/1318-issue867-cli-defects.t> from the repository
root. The test builds no state outside its throwaway HOMEs: directory
commands, hooks, a fake editor and doctor fixtures are all staged under
File::Temp directories and removed on cleanup. On master ddab0eaee the
designed shape is 68 red cells (the defect cells) against 63 green
controls and premises; after the ruled fixes every cell is green. The
serve cells stage unique web and companion ports in the throwaway
home's config and stop every service they start in the same home.
The eight recovery-value cells added in the Gitar round are judged
against the implementation head, not master: 3 of them stand red
there (the no-action exit cell and both naming cells) until the
product fix for the recovery lands behind the pin.
The thirteen cells added in the Hugo round are judged against the
implementation head 27935dfa, not master: Felix's flat-spelling
skip fix already greens the Gitar round's three reds there, and 5
of the new cells stand red at that head - the boolean arm's exit
and naming cells, the abbreviated value form's exit and naming
cells, and the abbreviated value-then-action naming cell - until
the value-taking-spec fix lands behind them.
The thirty-one cells added in the CodeRabbit round are judged
against the rebased implementation head a65ac19de, not master:
19 of them stand red at that head - the version fallback's exit
and help cells in both forms, the apostrophe action's exit and
help cells, the two parser-spelling forms' exit and naming cells
and the value-then-action form's naming cells, both data-command
claims, the built-in hook counter cell, and the label-named
file's filename cells - until Felix's product fixes land behind
them.

=head1 WHAT USES IT

The Perl test harness uses this test as the Issue 867 regression check.
It drives bin/d2 as a subprocess with IPC::Open3, staging fixtures
through Developer::Dashboard::PathRegistry's home-based roots
(C<~/.developer-dashboard/cli>) exactly as a user's own commands and
hooks are staged.

=head1 EXAMPLES

The piped form C<printf 'needle\n' | d2 of --print grep needle> must
return the stdin match with exit 0 instead of dying with "Unable to
identify file in grep output". C<d2 stop --bogus867> must refuse with
the stop usage and no status table. C<d2 serve --bogus867> must refuse
with the serve usage and print no service pid. C<d2 files zzz867 help> must print
the files root help, name zzz867 and exit 1. A directory command whose
runner is run.pl must append exactly one line to its counter per
invocation. A doctor run whose JSON report carries ok 0 must exit
non-zero, and the same home after C<d2 doctor --fix> must report ok 1
and exit 0.

=cut
