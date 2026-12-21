use strict;
use warnings;
use Test::More;

# Issue 803: the system menu is macOS only and this file forces
# platform => 'macos' at every seat, so on Windows it judges no
# shipped Windows behaviour. It still paid uncached icacls ACL
# reads on every roots resolution (about 31 minutes, builds 1579/1586/1593),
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
      . 'cost about 31 minutes a Windows run'
      if $^O eq 'MSWin32';
}

# t/1146-issue443-menu-entry-click.t
#
# Issue 443 (Mac system menu): clicking a collector entry in the
# pull-down runs nothing - the menu closes and no command runs.
#
# This file is layer two of the pair's two-layer plan: the
# in-process pins. Layer one, the separator staging on the Mac
# rig (a driven human-speed click at on-text and off-text
# positions, opening with the installed helper's build identity
# check), is sequenced through Ryan on the one Mac and is not
# claimed here.
#
# Two roads kill the click, and this file pins the one that is
# reachable in-process:
#
# - The name split (staged on the ticket, comment 7739990377):
#   a collector whose indicator carries its own name - the
#   collector is filed as 'builds', its indicator record stands
#   as 'build.status' - has its menu entry named by the record
#   name, and wire_items binds the entry's click to that name.
#   The click handler reads the persisted job under the name it
#   is handed, with no bridge, so under the record name it finds
#   nothing and returns silently: even a perfectly delivered
#   press runs nothing. The status feed already carries the
#   bridge for this split (the item 104 _record_name_for road);
#   the click path does not.
# - The same bridge discipline governs the capture read
#   (ticket comments 7740054589 and 7740302691): records are
#   read under the record name, jobs and captures under the
#   filing name. _entry_payloads reads the capture under the
#   entry's standing name, so a separately-named indicator's
#   entry composes the no-capture statement while its collector
#   captures normally.
#
# The defect pins below are red at master for exactly those
# reasons. The guard pins are green at master and must stay
# green: the t/1102 Perl-side contract stands unchanged - an
# entry for an ordinarily-named collector (record name equal to
# filing name) runs its collector exactly once through the real
# System::Menu dispatch, runs no other collector, carries its
# hint and detail payloads from its last capture, and building
# the wire form runs nothing.
#
# Every pin is built adversarially: the premise state (each
# collector has run exactly once, counted on its own counter
# file) is asserted before any click is driven, a click is
# judged by its own collector's counter moving by exactly one
# and by no other counter moving, and the fresh-capture pin
# changes the value file between the premise run and the click
# so a stale recomposition cannot pass it.
#
# What this file cannot prove, and does not claim: that AppKit
# delivers the press to the entry on a real Mac - the helper
# shapes (view-only delivery, title-width frame) are layer one,
# on the rig.

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);

# Issue 794: a path interpolated unquoted into a collector command
# string must survive the shell that receives it. On Windows with a
# POSIX shell present the product writes the command byte-for-byte
# to a .sh script, and sh eats unquoted backslashes
# (C:\Strawberry\perl\bin\perl.exe becomes
# C:Strawberryperlbinperl.exe, exit 127, diagnostic build 1559).
# Forward slashes name the same file in that shell and in
# PowerShell, the no-POSIX-shell route, where a quoted command
# name would need the call operator instead. POSIX is identity.
# Argument paths are quoted, so a temp directory with a space
# stands; only a space in the $^X command name itself stays the
# named dual-grammar bound, as is a dollar sign or double quote
# in a temp path, which would still expand or break inside
# double-quoted arguments in either grammar; that can occur via
# TMPDIR or a username and is not claimed impossible. POSIX is
# path identity only, not command identity. The value read is
# own perl -pe1,
# never cat: the Git-sh route carries no cat (build 932, 127),
# and -pe1 needs no quoting of code in either grammar.
sub _shell_path {
    my ($path) = @_;
    $path =~ s{\\}{/}g if $^O eq 'MSWin32';
    return $path;
}
my $perl_shell = _shell_path($^X);

use lib 't/lib';

use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();
use Developer::Dashboard::SystemMenu      ();
use Developer::Dashboard::System::Menu    ();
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

sub _write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return;
}

sub _count_lines {
    my ($path) = @_;
    return 0 if !-e $path;
    # Count records by their newline bytes, not by Perl lines.
    # On Windows the collector command runs under PowerShell
    # 5.1, whose >> append writes UTF-16LE: one appended record
    # is 'run' plus CRLF in two-byte units, and the NUL byte
    # after the final LF reads back as a phantom second line -
    # proof 817's Windows leg counted 2 for a single premise
    # run, on both collectors, while the other legs counted 1.
    # Each run appends exactly one newline-terminated record in
    # either encoding, so the newline-byte count is the run
    # count on every platform.
    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $bytes = <$fh>;
    close $fh or die "Unable to close $path: $!";
    return 0 if !defined $bytes;
    return scalar( () = $bytes =~ /\n/g );
}

# Fixture collectors. builds is the separately-named shape: the
# job is filed under 'builds' and its indicator carries its own
# name, 'build.status', so the menu entry stands under the
# record name while the job and its capture stand under the
# filing name. plain.status is the ordinary shape: no indicator
# name, so record name and filing name are the same.
my $split_counter = File::Spec->catfile( $home, 'split.runs' );
my $plain_counter = File::Spec->catfile( $home, 'plain.runs' );
my $split_value   = File::Spec->catfile( $home, 'split-value.txt' );
_write_file( $split_value, "SPLIT_VALUE_ONE\n" );

my $split_job = {
    name    => 'builds',
    command => "echo run >> \"${\ _shell_path($split_counter)}\"; $perl_shell -pe1 \"${\ _shell_path($split_value)}\"",
    cwd     => $home,
    indicator => {
        name    => 'build.status',
        macmenu => 1,
        icon    => 'B',
        label   => 'Builds',
    },
};
my $plain_job = {
    name    => 'plain.status',
    command => "echo run >> \"${\ _shell_path($plain_counter)}\"; echo PLAIN_MARKER",
    cwd     => $home,
    indicator => { macmenu => 1, icon => 'P', label => 'Plain' },
};

# brokensplit is the hostile-read addition (Elif, at Yusuf's
# implementation head): the separately-named shape whose run
# FAILS. The TDD pins covered the split success road only;
# issue 441's mined acceptance requires a failed menu-initiated
# run to leave its failure visible, and the split shape is
# where the recomposition reads through the bridge.
my $broken_counter = File::Spec->catfile( $home, 'broken.runs' );
my $broken_job = {
    name    => 'brokenbuilds',
    # The marker prints on stdout, not stderr: the staged
    # command must parse in both shell grammars the legs run
    # - the POSIX >&2 merge is a PowerShell ParserError
    # (MissingFileSpecification, proof 853's Windows premise
    # pair, staged and probed on the box), which killed the
    # whole script before its first statement. The premise
    # is unchanged: the append, the marker printed, and
    # exit 3 as the script's own exit; no assertion in this
    # file reads the marker off stderr specifically - the
    # failure-visibility pins read it off the payload.
    command => "echo run >> \"${\ _shell_path($broken_counter)}\"; "
      . "echo SPLIT_FAILURE_MARKER; exit 3",
    cwd     => $home,
    indicator => {
        name    => 'broken.status',
        macmenu => 1,
        icon    => 'X',
        label   => 'Broken builds',
    },
};
my $config = { collectors => [ $split_job, $plain_job, $broken_job ] };
$store->sync_collectors( $config->{collectors} );

# Premise captures: each collector has run exactly once through
# the real runner, counted on its own counter file. These
# assertions are the premise every click pin below leans on.
my $split_run = $runner->run_once($split_job);
is( $split_run->{exit_code}, 0,
    'premise: the separately-named collector run succeeds' );
my $plain_run = $runner->run_once($plain_job);
is( $plain_run->{exit_code}, 0,
    'premise: the plain collector run succeeds' );
is( _count_lines($split_counter), 1,
    'premise: the separately-named collector has run exactly once' );
is( _count_lines($plain_counter), 1,
    'premise: the plain collector has run exactly once' );
my $broken_run = $runner->run_once($broken_job);
is( $broken_run->{exit_code}, 3,
    'premise: the separately-named failing collector run fails' );
is( _count_lines($broken_counter), 1,
    'premise: the separately-named failing collector has run '
      . 'exactly once' );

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
    require File::Path;
    my $layer_root = File::Spec->catdir( $home, 'inherited-layer' );
    File::Path::make_path(
        File::Spec->catdir( $layer_root, '.developer-dashboard' ) );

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
            File::Path::make_path($outside_dir);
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
        $estore->sync_collectors( $config->{collectors} );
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
            $gstore->sync_collectors( $config->{collectors} );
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

# Issue 796: the layer guard above must sync the whole fixture
# configuration, never one collector. Sync cleanup deletes every
# managed record whose collector is not in the synced set, so a
# plain-only sync deleted the split and failing records in this
# home too. Their captures still stood, but a bridged capture
# settles only while the entry's own record proves ownership
# (issue 472), and a record recreated by a later sync stands
# missing until its collector runs again - so the payloads read
# as no capture until a click ran the collector. That was the
# fixture destroying its own premise, not the capture read: in
# the synced state the split payload carries its capture.
# These premises make any such destruction red here, by name,
# before the capture cells judge - all three records, the plain
# one included: its payload is direct, with no bridge or
# ownership tie, so no capture or click cell can see its record
# deleted; only a premise by name can.
{
    my %record = map { $_->{name} => $_ } $store->list_indicators;
    ok( $record{'build.status'}
          && ( $record{'build.status'}{collector_name} // '' ) eq 'builds'
          && ( $record{'build.status'}{status} // '' ) ne 'missing'
          && ( $record{'build.status'}{status} // '' ) ne '',
        'premise: the split record still stands for its run '
          . 'after the layer guard - builds, not missing' );
    ok( $record{'broken.status'}
          && ( $record{'broken.status'}{collector_name} // '' )
          eq 'brokenbuilds'
          && ( $record{'broken.status'}{status} // '' ) ne 'missing'
          && ( $record{'broken.status'}{status} // '' ) ne '',
        'premise: the failing split record still stands for '
          . 'its run after the layer guard - brokenbuilds, not '
          . 'missing' );
    ok( $record{'plain.status'}
          && ( $record{'plain.status'}{collector_name} // '' )
          eq 'plain.status'
          && ( $record{'plain.status'}{status} // '' ) ne 'missing'
          && ( $record{'plain.status'}{status} // '' ) ne '',
        'premise: the plain record still stands for its run '
          . 'after the layer guard - plain.status, not missing' );
}

sub _wire {
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    );
    my $summary = $items->[0];
    die "premise failure: no macOS summary item was projected\n"
      if !defined $summary;
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    return ( $wire, \%entry );
}

# An entry's payload: every string it carries outside the name,
# icon and click fields - where the hint and detail travel.
sub _payload {
    my ($entry) = @_;
    return join "\n",
      grep { defined && !ref }
      map  { $entry->{$_} }
      grep { $_ ne 'name' && $_ ne 'icon' && $_ ne 'click' }
      keys %{$entry};
}

# Drive one click event for $name through the real System::Menu
# dispatch, with the native side stubbed at the XS seams, in the
# shape t/1102 established.
sub _drive_click {
    my ( $wire, $name ) = @_;
    my $menu  = Developer::Dashboard::System::Menu->menu();
    my $reads = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::System::Menu::_start = sub { 1 };
    local *Developer::Dashboard::System::Menu::_command_json = sub { 1 };
    local *Developer::Dashboard::System::Menu::_read_events = sub {
        $reads++;
        return q{} if $reads == 1;
        return JSON::XS->new->utf8->encode(
            { event => 'click', name => $name } ) . "\n";
    };
    my $checks = 0;
    local *Developer::Dashboard::System::Menu::_running = sub {
        return ++$checks <= 2 ? 1 : 0;
    };
    $menu->run($wire);
    return;
}

my ( $wire, $entry ) = _wire();

# --- Guards: the standing wire shape (t/1102 contract) --------

ok( $entry->{'build.status'},
    'guard: the separately-named entry is present in the wire form '
      . 'under its record name' );
ok( $entry->{'plain.status'},
    'guard: the plain entry is present in the wire form' );
is( ref( $entry->{'build.status'}{click} ), 'CODE',
    'guard: the separately-named entry click is a code reference, '
      . 'as shipped' );
like( _payload( $entry->{'plain.status'} ), qr/PLAIN_MARKER/,
    'guard: the plain entry carries its last captured output in '
      . 'its payloads' );
is( _count_lines($split_counter), 1,
    'guard: building the wire form ran the separately-named '
      . 'collector no further' );
is( _count_lines($plain_counter), 1,
    'guard: building the wire form ran the plain collector no '
      . 'further' );

# --- Guard: the filing-name road already runs exactly once ----
#
# The same entry shape under the filing name is the acceptance
# addition's second half (ticket comment 7739990377): it works
# today and the bridge must not break it.

my ( $wire_plain, undef ) = _wire();
_drive_click( $wire_plain, 'plain.status' );
is( _count_lines($plain_counter), 2,
    'guard: a click on the plain entry ran its collector exactly '
      . 'once more' );
is( _count_lines($split_counter), 1,
    'guard: the plain click ran no other collector' );

# --- Defect: the name split kills the click and the capture ---
#
# Red at master for the staged reason: the click handler and
# the payload build both read under the record name, where
# neither the job nor the capture is filed.

like( _payload( $entry->{'build.status'} ), qr/SPLIT_VALUE_ONE/,
    'defect: the separately-named entry payload carries its '
      . 'collector\'s last captured output, read under the filing '
      . 'name' );

_write_file( $split_value, "SPLIT_VALUE_TWO\n" );
my ( $wire_split, undef ) = _wire();
_drive_click( $wire_split, 'build.status' );
is( _count_lines($split_counter), 2,
    'defect: a click on the separately-named entry, driven '
      . 'exactly as the menu builds it, ran its collector exactly '
      . 'once more' );
is( _count_lines($plain_counter), 2,
    'guard: the separately-named click ran no other collector' );

my ( undef, $entry_after ) = _wire();
like( _payload( $entry_after->{'build.status'} ), qr/SPLIT_VALUE_TWO/,
    'defect: after the click, the rebuilt separately-named entry '
      . 'payload carries the fresh capture, not the stale one' );

# --- Hostile read: the failed split run (Elif, at the --------
# --- implementation head) -------------------------------------
#
# Staged first in the hostile read, as named in my record: a
# separately-named collector whose click-run fails must leave
# its failure visible - the marker in the payload and the
# error named - never reading as a successful no-op (issue
# 441's mined acceptance, ticket comment 7741008575).

my ( undef, $entry_broken ) = _wire();
like( _payload( $entry_broken->{'broken.status'} ),
    qr/SPLIT_FAILURE_MARKER/,
    'hostile: the failing split entry payload carries its '
      . 'captured failure before any click' );
my ( $wire_broken, undef ) = _wire();
_drive_click( $wire_broken, 'broken.status' );
is( _count_lines($broken_counter), 2,
    'hostile: a click on the failing split entry ran its '
      . 'collector exactly once more' );
my ( undef, $entry_broken_after ) = _wire();
like( _payload( $entry_broken_after->{'broken.status'} ),
    qr/SPLIT_FAILURE_MARKER/,
    'hostile: after the failed click-run, the rebuilt entry '
      . 'payload still carries the failure marker' );
like( _payload( $entry_broken_after->{'broken.status'} ),
    qr/\berror\b/,
    'hostile: after the failed click-run, the rebuilt entry '
      . 'payload names the error status - the failure is '
      . 'visible, not a silent no-op' );

# --- Hostile read: combination and guard passes ---------------
#
# Combination: a second click on the split entry, after the
# first has already run it, must run it exactly once more -
# the joined shape of two clicks on one bridged entry, each
# judged on its own counter. Guard: the bridge must not have
# renamed the entry - it still stands under its record name,
# and no entry stands under the filing name. Guard: a click
# event naming no entry runs nothing at all.

my ( $wire_second, undef ) = _wire();
_drive_click( $wire_second, 'build.status' );
is( _count_lines($split_counter), 3,
    'hostile: a second click on the split entry ran its '
      . 'collector exactly once more, no double run' );
is( _count_lines($plain_counter), 2,
    'hostile: the second split click ran no other collector' );
ok( $entry_after->{'build.status'},
    'hostile: the split entry still stands under its record '
      . 'name - the bridge resolved the read, it did not '
      . 'rename the entry' );
ok( !$entry_after->{'builds'},
    'hostile: no entry stands under the filing name' );
my ( $wire_ghost, undef ) = _wire();
_drive_click( $wire_ghost, 'ghost.status' );
is( _count_lines($split_counter), 3,
    'hostile: a click naming no entry ran nothing' );

# --- Review loop-back: the truthy-but-wrong record (Q, via ---
# --- Ryan, staged by Elif on the PR 456 head) -----------------
#
# Q's staging question: _entry_click consults the bridge only
# when read_job under the record name returns falsy, and
# _entry_payloads only when that read has no capture. A job
# filed under the record name itself, whose own indicator
# renames it elsewhere, is truthy on both reads - so the
# bridge is skipped and the wrong collector's job and capture
# are used for the split entry. Staged here with a decoy: the
# decoy job is filed as 'build.status', carries the indicator
# name 'decoy.status', and is never in the menu configuration.
# The correct judgement for the split entry is the builds
# collector's own run and capture, and the decoy never runs.

my $decoy_counter = File::Spec->catfile( $home, 'decoy.runs' );
my $decoy_job = {
    name    => 'build.status',
    command => "echo run >> \"${\ _shell_path($decoy_counter)}\"; echo DECOY_MARKER",
    cwd     => $home,
    indicator =>
      { name => 'decoy.status', macmenu => 0, icon => 'D', label => 'Decoy' },
};
my $decoy_run = $runner->run_once($decoy_job);
is( $decoy_run->{exit_code}, 0,
    'loop-back premise: the decoy collector run succeeds' );
is( _count_lines($decoy_counter), 1,
    'loop-back premise: the decoy has run exactly once' );
my $standing = $collectors->read_job('build.status');
ok( ref($standing) eq 'HASH' && $standing->{command} =~ /decoy/,
    'loop-back premise: a job stands filed under the record '
      . 'name, and it is the decoy - its command carries the '
      . 'decoy counter, not the builds command' );

my ( undef, $entry_decoy ) = _wire();
like( _payload( $entry_decoy->{'build.status'} ), qr/SPLIT_VALUE_TWO/,
    'loop-back defect: the split entry payload still carries '
      . 'its own collector\'s capture, not the decoy\'s, while '
      . 'a wrong job stands under the record name' );
unlike( _payload( $entry_decoy->{'build.status'} ), qr/DECOY_MARKER/,
    'loop-back defect: the split entry payload carries no '
      . 'decoy output' );
my ( $wire_decoy, undef ) = _wire();
_drive_click( $wire_decoy, 'build.status' );
is( _count_lines($split_counter), 4,
    'loop-back defect: the split click still ran the builds '
      . 'collector exactly once more, past the wrong record' );
is( _count_lines($decoy_counter), 1,
    'loop-back defect: the split click did not run the decoy' );

# --- Review loop-back: the clickStay double emission --------
# --- (Q's accepted defect, staged for the rig by Elif) -------
#
# Judgement: the in-process layer cannot hold the defect pin.
# The double emission lives entirely in the helper's native
# construction - at the implementation head the helper wires
# the standard target/action for any entry whose click is a
# string, and separately carries the custom view, whose
# mouseDown forwards the click, on the clickStay shape - and
# no Perl seam executes that construction. A static pin over
# the helper source is outside the pair's plan. What the
# in-process layer CAN prove is the premise: one item reaches
# the helper carrying both flags at once, click as a callback
# and click_stay true, in the single spec the helper builds
# from. That premise is pinned here; the defect itself is
# named for layer one on the rig: a clickStay entry clicked
# once must emit exactly one click and run its collector
# exactly once, judged by the fixture counter, where the
# head as built predicts two emissions.

my @stay_ops;
my $stay_menu = Developer::Dashboard::System::Menu->menu();
{
    no warnings 'redefine';
    local *Developer::Dashboard::System::Menu::_start = sub { 1 };
    local *Developer::Dashboard::System::Menu::_command_json = sub {
        push @stay_ops, JSON::XS->new->utf8->decode( $_[0] );
        return 1;
    };
    local *Developer::Dashboard::System::Menu::_read_events = sub { q{} };
    my $checks = 0;
    local *Developer::Dashboard::System::Menu::_running = sub {
        return ++$checks <= 1 ? 1 : 0;
    };
    $stay_menu->run(
        [
            {
                name => 'D2',
                icon => 'x',
                menu => [
                    {
                        name       => 'stay.status',
                        icon       => 'S',
                        click      => sub { 1 },
                        click_stay => 1,
                    },
                ],
            },
        ]
    );
}
my ($stay_run_op) = grep { ( $_->{op} // '' ) eq 'run' } @stay_ops;
ok( $stay_run_op,
    'rig premise: the stay menu run command reached the '
      . 'helper seam' );
my ($stay_child) = @{ $stay_run_op->{items}[0]{menu} // [] };
is( $stay_child->{click} // '', 'callback',
    'rig premise: the clickStay entry reaches the helper '
      . 'with its click as a callback' );
ok( $stay_child->{click_stay},
    'rig premise: the same entry reaches the helper with '
      . 'click_stay true - both emission flags on one item' );

# --- Hostile read of the loop-back head (953a9605): ---------
# --- guard pass on the new direct-hit test, and the ---------
# --- combinations the fix names as unstaged -----------------

# H1: the decoy standing under build.status must not disturb
# an ordinary entry whose own job records under its own name.
my ( $wire_h1, undef ) = _wire();
_drive_click( $wire_h1, 'plain.status' );
is( _count_lines($plain_counter), 3,
    'hostile loop-back: the plain click still ran the plain '
      . 'collector exactly once more, with the decoy standing' );
is( _count_lines($decoy_counter), 1,
    'hostile loop-back: the plain click did not run the decoy' );
is( _count_lines($split_counter), 4,
    'hostile loop-back: the plain click did not run builds' );

# H2: the bridge consults and finds nothing. A collector
# whose job was never persisted (record standing, no filing
# job on disk), with an impostor job filed under its record
# name and renamed elsewhere: the click must run nothing -
# the final guard turns the impostor away rather than
# settling on it - and the payload must read as no capture,
# never the impostor's.
my $gone_counter     = File::Spec->catfile( $home, 'gone.runs' );
my $impostor_counter = File::Spec->catfile( $home, 'impostor.runs' );
my $gone_job         = {
    name    => 'gone',
    command => "echo run >> \"${\ _shell_path($gone_counter)}\"; echo GONE_MARKER",
    cwd     => $home,
    indicator =>
      { name => 'gone.status', macmenu => 1, icon => 'G', label => 'Gone' },
};
push @{ $config->{collectors} }, $gone_job;
$store->sync_collectors( $config->{collectors} );
my $impostor_job = {
    name    => 'gone.status',
    command => "echo run >> \"${\ _shell_path($impostor_counter)}\"; echo IMPOSTOR_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'impostor.status',
        macmenu => 0,
        icon    => 'I',
        label   => 'Impostor'
    },
};
my $impostor_run = $runner->run_once($impostor_job);
is( $impostor_run->{exit_code}, 0,
    'hostile loop-back premise: the impostor run succeeds' );
is( _count_lines($impostor_counter), 1,
    'hostile loop-back premise: the impostor has run once' );
ok( !$collectors->read_job('gone'),
    'hostile loop-back premise: no job stands filed under '
      . 'the gone collector\'s filing name' );
my ( undef, $entry_h2 ) = _wire();
ok( $entry_h2->{'gone.status'},
    'hostile loop-back premise: the gone entry stands in '
      . 'the wire form under its record name' );
like( _payload( $entry_h2->{'gone.status'} ),
    qr/No captured result yet/,
    'hostile loop-back: the gone entry payload reads as no '
      . 'capture - the impostor capture does not settle it' );
unlike( _payload( $entry_h2->{'gone.status'} ), qr/IMPOSTOR_MARKER/,
    'hostile loop-back: the gone entry payload carries no '
      . 'impostor output' );
my ( $wire_h2, undef ) = _wire();
_drive_click( $wire_h2, 'gone.status' );
is( _count_lines($impostor_counter), 1,
    'hostile loop-back: the gone click did not run the '
      . 'impostor - the bridge found no filing job and the '
      . 'final guard turned the wrong job away' );
is( _count_lines($gone_counter), 0,
    'hostile loop-back: the gone click ran nothing at all' );

# H3: the double claimant, judged. A job that both files and
# records under build.status replaces the decoy on disk: by
# the store's own identity the record name is its name, so
# the reads settle on it consistently - its capture in the
# payload, its run on the click, and no mixing of two
# collectors across the reads. (Two collectors claiming one
# record name is a configuration collision the indicator
# store itself cannot represent either; the bridge contract
# judged here is consistency, not arbitration.)
my $claimant_counter = File::Spec->catfile( $home, 'claimant.runs' );
my $claimant_job     = {
    name    => 'build.status',
    command => "echo run >> \"${\ _shell_path($claimant_counter)}\"; echo CLAIMANT_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'build.status',
        macmenu => 1,
        icon    => 'C',
        label   => 'Claimant'
    },
};
my $claimant_run = $runner->run_once($claimant_job);
is( $claimant_run->{exit_code}, 0,
    'hostile loop-back premise: the claimant run succeeds' );
is( _count_lines($claimant_counter), 1,
    'hostile loop-back premise: the claimant has run once' );
my ( undef, $entry_h3 ) = _wire();
like( _payload( $entry_h3->{'build.status'} ), qr/CLAIMANT_MARKER/,
    'hostile loop-back: with a claimant standing under the '
      . 'record name, the payload carries the claimant '
      . 'capture - the reads settle on one collector' );
my ( $wire_h3, undef ) = _wire();
_drive_click( $wire_h3, 'build.status' );
is( _count_lines($claimant_counter), 2,
    'hostile loop-back: the click ran the claimant exactly '
      . 'once more' );
is( _count_lines($split_counter), 4,
    'hostile loop-back: the click did not run builds behind '
      . 'the claimant' );
is( _count_lines($decoy_counter), 1,
    'hostile loop-back: the click did not run the decoy' );

# --- CodeRabbit staging, via Ryan: the renamed collector ---
# --- (Minor, written against 967e6733; staged here against --
# --- the current head) ---------------------------------------
#
# A collector is renamed: the predecessor was filed 'alpha'
# and recorded 'shared.status'; the current collector is
# filed 'beta' and records the same 'shared.status'. Both
# job files persist on disk - the stale predecessor is never
# removed - and only the current collector stands in the
# configuration. The direct-hit test at 953a9605 does not
# reach this shape: no job stands under the record name, so
# the bridge scan walks the collectors roots in sorted order
# and returns the first job recording under the record name,
# which is the stale predecessor. Judged here on evidence:
# the entry's click and payload belong to the current
# collector, and the predecessor must not run.

my $alpha_counter = File::Spec->catfile( $home, 'alpha.runs' );
my $beta_counter  = File::Spec->catfile( $home, 'beta.runs' );
my $alpha_job     = {
    name    => 'alpha',
    command => "echo run >> \"${\ _shell_path($alpha_counter)}\"; echo ALPHA_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'shared.status',
        macmenu => 1,
        icon    => 'A',
        label   => 'Shared'
    },
};
my $beta_job = {
    name    => 'beta',
    command => "echo run >> \"${\ _shell_path($beta_counter)}\"; echo BETA_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'shared.status',
        macmenu => 1,
        icon    => 'B',
        label   => 'Shared'
    },
};
my $alpha_run = $runner->run_once($alpha_job);
is( $alpha_run->{exit_code}, 0,
    'renamed premise: the predecessor run succeeds' );
my $beta_run = $runner->run_once($beta_job);
is( $beta_run->{exit_code}, 0,
    'renamed premise: the current collector run succeeds' );
is( _count_lines($alpha_counter), 1,
    'renamed premise: the predecessor has run exactly once' );
is( _count_lines($beta_counter), 1,
    'renamed premise: the current collector has run once' );
push @{ $config->{collectors} }, $beta_job;
$store->sync_collectors( $config->{collectors} );
my ( undef, $entry_renamed ) = _wire();
ok( $entry_renamed->{'shared.status'},
    'renamed premise: the shared entry stands in the wire '
      . 'form under its record name' );
like( _payload( $entry_renamed->{'shared.status'} ), qr/BETA_MARKER/,
    'renamed defect: the shared entry payload carries the '
      . 'current collector\'s capture, not its stale '
      . 'predecessor\'s' );
unlike( _payload( $entry_renamed->{'shared.status'} ), qr/ALPHA_MARKER/,
    'renamed defect: the shared entry payload carries no '
      . 'predecessor output' );
my ( $wire_renamed, undef ) = _wire();
_drive_click( $wire_renamed, 'shared.status' );
is( _count_lines($beta_counter), 2,
    'renamed defect: the shared click ran the current '
      . 'collector exactly once more' );
is( _count_lines($alpha_counter), 1,
    'renamed defect: the shared click did not run the stale '
      . 'predecessor' );

# --- Re-verification of the renamed fix (0af27645): ---------
# --- guard pass on the configured preference, and the -------
# --- combinations it names as unstaged ----------------------
#
# The preference reads the collector_name the indicator
# record itself carries. Two combinations attack it:
#
# Shape A: three jobs record under one name - a stale file
# sorting first, the configured collector in the middle, a
# stale file sorting last. A scan in either direction picks
# a stale file; only the configured preference picks the
# collector the record names.
#
# Shape B: the record names a configured collector whose
# job was never persisted (synced, never run), while a stale
# predecessor's job file stands recording under the same
# name. The preference's own test fails - no configured job
# on disk - and the question is what the fallthrough scan
# may settle on: the renamed defect's principle, as staged,
# is never a job the configuration no longer holds.

my $aaa_counter = File::Spec->catfile( $home, 'aaa.runs' );
my $mmm_counter = File::Spec->catfile( $home, 'mmm.runs' );
my $zzz_counter = File::Spec->catfile( $home, 'zzz.runs' );
my %dual_jobs = (
    aaa => {
        name    => 'aaa',
        command => "echo run >> \"${\ _shell_path($aaa_counter)}\"; echo AAA_MARKER",
        cwd     => $home,
        indicator => {
            name    => 'dual.status',
            macmenu => 1,
            icon    => 'a',
            label   => 'Dual'
        },
    },
    mmm => {
        name    => 'mmm',
        command => "echo run >> \"${\ _shell_path($mmm_counter)}\"; echo MMM_MARKER",
        cwd     => $home,
        indicator => {
            name    => 'dual.status',
            macmenu => 1,
            icon    => 'm',
            label   => 'Dual'
        },
    },
    zzz => {
        name    => 'zzz',
        command => "echo run >> \"${\ _shell_path($zzz_counter)}\"; echo ZZZ_MARKER",
        cwd     => $home,
        indicator => {
            name    => 'dual.status',
            macmenu => 1,
            icon    => 'z',
            label   => 'Dual'
        },
    },
);
for my $key (qw(aaa zzz mmm)) {
    my $run = $runner->run_once( $dual_jobs{$key} );
    is( $run->{exit_code}, 0,
        "preference premise: the $key run succeeds" );
}
is( _count_lines($aaa_counter), 1,
    'preference premise: the first stale file has run once' );
is( _count_lines($mmm_counter), 1,
    'preference premise: the configured collector ran once' );
is( _count_lines($zzz_counter), 1,
    'preference premise: the last stale file has run once' );
push @{ $config->{collectors} }, $dual_jobs{mmm};
$store->sync_collectors( $config->{collectors} );
my ($dual_record) = grep { ( $_->{name} // '' ) eq 'dual.status' }
  $store->list_indicators;
is( $dual_record->{collector_name} // '', 'mmm',
    'preference premise: the dual record names the '
      . 'configured collector as its own collector' );
my ( undef, $entry_dual ) = _wire();
like( _payload( $entry_dual->{'dual.status'} ), qr/MMM_MARKER/,
    'preference: the dual entry payload carries the '
      . 'configured collector\'s capture, past stale files '
      . 'sorting on both sides of it' );
my ( $wire_dual, undef ) = _wire();
_drive_click( $wire_dual, 'dual.status' );
is( _count_lines($mmm_counter), 2,
    'preference: the dual click ran the configured '
      . 'collector exactly once more' );
is( _count_lines($aaa_counter), 1,
    'preference: the dual click did not run the stale file '
      . 'sorting first' );
is( _count_lines($zzz_counter), 1,
    'preference: the dual click did not run the stale file '
      . 'sorting last' );

my $bbb_counter = File::Spec->catfile( $home, 'bbb.runs' );
my $qqq_counter = File::Spec->catfile( $home, 'qqq.runs' );
my $bbb_job     = {
    name    => 'bbb',
    command => "echo run >> \"${\ _shell_path($bbb_counter)}\"; echo BBB_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'solo.status',
        macmenu => 1,
        icon    => 'b',
        label   => 'Solo'
    },
};
my $qqq_job = {
    name    => 'qqq',
    command => "echo run >> \"${\ _shell_path($qqq_counter)}\"; echo QQQ_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'solo.status',
        macmenu => 1,
        icon    => 'q',
        label   => 'Solo'
    },
};
my $bbb_run = $runner->run_once($bbb_job);
is( $bbb_run->{exit_code}, 0,
    'fallthrough premise: the stale predecessor run '
      . 'succeeds' );
is( _count_lines($bbb_counter), 1,
    'fallthrough premise: the stale predecessor has run '
      . 'exactly once' );
push @{ $config->{collectors} }, $qqq_job;
$store->sync_collectors( $config->{collectors} );
my ($solo_record) = grep { ( $_->{name} // '' ) eq 'solo.status' }
  $store->list_indicators;
is( $solo_record->{collector_name} // '', 'qqq',
    'fallthrough premise: the solo record names the '
      . 'configured collector as its own collector' );
ok( !$collectors->read_job('qqq'),
    'fallthrough premise: the configured collector\'s job '
      . 'was never persisted' );
my ( undef, $entry_solo ) = _wire();
like( _payload( $entry_solo->{'solo.status'} ),
    qr/No captured result yet/,
    'fallthrough defect: the solo entry payload reads as '
      . 'no capture - the stale predecessor\'s capture does '
      . 'not settle it once the record names a configured '
      . 'collector whose job is absent' );
unlike( _payload( $entry_solo->{'solo.status'} ), qr/BBB_MARKER/,
    'fallthrough defect: the solo entry payload carries no '
      . 'predecessor output' );
my ( $wire_solo, undef ) = _wire();
_drive_click( $wire_solo, 'solo.status' );
is( _count_lines($bbb_counter), 1,
    'fallthrough defect: the solo click did not run the '
      . 'stale predecessor' );
is( _count_lines($qqq_counter), 0,
    'fallthrough defect: the solo click ran nothing at all' );

# --- Re-verification of the fallthrough fix (fe5c58ee): -----
# --- shape C, the owner renamed again ------------------------
#
# The naming now settles the resolution on its own. The
# combination it names as unstaged: the record's owner is
# itself renamed again - ccc first records trio.status, then
# its job is rewritten recording moved.status, so the trio
# record still names ccc while ccc's job and its latest
# capture belong to the moved record. The click path has a
# final guard for exactly this (a job that records elsewhere
# never runs); the question staged here is whether the
# payload path re-tests the bridged capture the same way, or
# carries the moved run's output into the stale entry.

my $ccc_counter  = File::Spec->catfile( $home, 'ccc.runs' );
my $ccc2_counter = File::Spec->catfile( $home, 'ccc2.runs' );
my $ccc_job_v1   = {
    name    => 'ccc',
    command => "echo run >> \"${\ _shell_path($ccc_counter)}\"; echo CCC_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'trio.status',
        macmenu => 1,
        icon    => 'c',
        label   => 'Trio'
    },
};
my $ccc_run_v1 = $runner->run_once($ccc_job_v1);
is( $ccc_run_v1->{exit_code}, 0,
    'renamed-again premise: the owner\'s first run succeeds' );
push @{ $config->{collectors} }, $ccc_job_v1;
$store->sync_collectors( $config->{collectors} );
my $ccc_job_v2 = {
    name    => 'ccc',
    command => "echo run >> \"${\ _shell_path($ccc2_counter)}\"; echo MOVED_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'moved.status',
        macmenu => 1,
        icon    => 'c',
        label   => 'Moved'
    },
};
my $ccc_run_v2 = $runner->run_once($ccc_job_v2);
is( $ccc_run_v2->{exit_code}, 0,
    'renamed-again premise: the owner\'s moved run succeeds' );
is( _count_lines($ccc_counter), 1,
    'renamed-again premise: the trio run happened once' );
is( _count_lines($ccc2_counter), 1,
    'renamed-again premise: the moved run happened once' );
my ($trio_record) = grep { ( $_->{name} // '' ) eq 'trio.status' }
  $store->list_indicators;
is( $trio_record->{collector_name} // '', 'ccc',
    'renamed-again premise: the trio record still names '
      . 'ccc as its configured owner' );
my $ccc_job_now = $collectors->read_job('ccc');
is( $ccc_job_now->{indicator}{name} // '', 'moved.status',
    'renamed-again premise: the owner\'s job now records '
      . 'under the moved name, not the trio name' );
my ( undef, $entry_trio ) = _wire();
ok( $entry_trio->{'trio.status'},
    'renamed-again premise: the trio entry still stands in '
      . 'the wire form' );
like( _payload( $entry_trio->{'trio.status'} ),
    qr/No captured result yet/,
    'renamed-again: the trio payload reads as no capture - '
      . 'the bridged capture is re-tested against the record '
      . 'name, as the click path re-tests the bridged job' );
unlike( _payload( $entry_trio->{'trio.status'} ), qr/MOVED_MARKER/,
    'renamed-again: the trio payload carries no output from '
      . 'the moved run' );
my ( $wire_trio, undef ) = _wire();
_drive_click( $wire_trio, 'trio.status' );
is( _count_lines($ccc_counter), 1,
    'renamed-again: the trio click did not re-run the trio '
      . 'command' );
is( _count_lines($ccc2_counter), 1,
    'renamed-again: the trio click did not run the moved '
      . 'collector either - the final guard holds' );

# --- Re-verification of the shape C fix (de4b02f0): ---------
# --- shape E, the filing job removed, its capture standing ---
#
# The payload re-test reads the filing job before settling
# its capture. The combination it names as unstaged: the
# filing job's definition is removed after its run, while
# its capture directory stands untouched - a partial cleanup
# or a hand-removed job. The re-test then finds no job at
# all; the pins judge that the standing capture does not
# settle the entry, on either read point.

my $eee_counter = File::Spec->catfile( $home, 'eee.runs' );
my $eee_job     = {
    name    => 'eee',
    command => "echo run >> \"${\ _shell_path($eee_counter)}\"; echo EEE_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'gone2.status',
        macmenu => 1,
        icon    => 'e',
        label   => 'Gone2'
    },
};
my $eee_run = $runner->run_once($eee_job);
is( $eee_run->{exit_code}, 0,
    'removed-job premise: the filing run succeeds' );
is( _count_lines($eee_counter), 1,
    'removed-job premise: the filing collector has run '
      . 'exactly once' );
push @{ $config->{collectors} }, $eee_job;
$store->sync_collectors( $config->{collectors} );
my ($gone2_record) = grep { ( $_->{name} // '' ) eq 'gone2.status' }
  $store->list_indicators;
is( $gone2_record->{collector_name} // '', 'eee',
    'removed-job premise: the gone2 record names eee as '
      . 'its configured owner' );
like( $collectors->read_output('eee')->{combined} // '',
    qr/EEE_MARKER/,
    'removed-job premise: the capture stands under the '
      . 'filing name before the job is removed' );
my $eee_job_file = $collectors->collector_paths('eee')->{job};
ok( unlink($eee_job_file),
    'removed-job premise: the filing job definition is '
      . 'removed while its capture stands' );
ok( !$collectors->read_job('eee'),
    'removed-job premise: no job stands under the filing '
      . 'name after the removal' );
like( $collectors->read_output('eee')->{combined} // '',
    qr/EEE_MARKER/,
    'removed-job premise: the capture still stands after '
      . 'the removal' );
my ( undef, $entry_gone2 ) = _wire();
like( _payload( $entry_gone2->{'gone2.status'} ),
    qr/No captured result yet/,
    'removed-job: the gone2 payload reads as no capture - '
      . 'a standing capture does not settle an entry whose '
      . 'filing job is gone' );
unlike( _payload( $entry_gone2->{'gone2.status'} ), qr/EEE_MARKER/,
    'removed-job: the gone2 payload carries no output from '
      . 'the removed job' );
my ( $wire_gone2, undef ) = _wire();
_drive_click( $wire_gone2, 'gone2.status' );
is( _count_lines($eee_counter), 1,
    'removed-job: the gone2 click ran nothing' );

# --- CodeRabbit review 6361519692, via Ryan: the capture's --
# --- own record identity (Minor) -----------------------------
#
# The shape C re-test validates the current job's record
# name. This finding names the other side of the read: the
# capture's own identity. A collector whose indicator is
# renamed - fff first records old.status and runs, then its
# job is rewritten recording new.status (the runner's own
# first step on the next run) while the old run's capture
# still stands under the filing name - passes the re-test,
# because the current job does record new.status. The pins
# judge whether the new entry may show the old name's
# output before any run under the new name completes: the
# staged expectation is that it may not, while the click,
# which runs the current job, stays correct.

my $fff_counter = File::Spec->catfile( $home, 'fff.runs' );
my $fff_job_v1  = {
    name    => 'fff',
    command => "echo run >> \"${\ _shell_path($fff_counter)}\"; echo OLD_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'old.status',
        macmenu => 1,
        icon    => 'f',
        label   => 'Eff'
    },
};
my $fff_run_v1 = $runner->run_once($fff_job_v1);
is( $fff_run_v1->{exit_code}, 0,
    'capture-identity premise: the old-name run succeeds' );
is( _count_lines($fff_counter), 1,
    'capture-identity premise: the collector has run '
      . 'exactly once, under the old name' );
like( $collectors->read_output('fff')->{combined} // '',
    qr/OLD_MARKER/,
    'capture-identity premise: the capture standing under '
      . 'the filing name is the old name\'s output' );
my $fff_job_v2 = {
    name    => 'fff',
    command => "echo run >> \"${\ _shell_path($fff_counter)}\"; echo NEW_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'new.status',
        macmenu => 1,
        icon    => 'f',
        label   => 'Eff'
    },
};
$collectors->write_job( 'fff', $fff_job_v2 );
push @{ $config->{collectors} }, $fff_job_v2;
$store->sync_collectors( $config->{collectors} );
my ($new_record) = grep { ( $_->{name} // '' ) eq 'new.status' }
  $store->list_indicators;
is( $new_record->{collector_name} // '', 'fff',
    'capture-identity premise: the new record names fff '
      . 'as its configured owner' );
my $fff_job_now = $collectors->read_job('fff');
is( $fff_job_now->{indicator}{name} // '', 'new.status',
    'capture-identity premise: the current job records '
      . 'under the new name, so the job-side re-test passes' );
is( _count_lines($fff_counter), 1,
    'capture-identity premise: no run under the new name '
      . 'has happened - the standing capture is the old '
      . 'name\'s' );
my ( undef, $entry_new ) = _wire();
like( _payload( $entry_new->{'new.status'} ),
    qr/No captured result yet/,
    'capture-identity defect: the new entry payload reads '
      . 'as no capture until a run under the new name '
      . 'completes' );
unlike( _payload( $entry_new->{'new.status'} ), qr/OLD_MARKER/,
    'capture-identity defect: the new entry payload '
      . 'carries no output from the old name\'s run' );
my ( $wire_new, undef ) = _wire();
_drive_click( $wire_new, 'new.status' );
is( _count_lines($fff_counter), 2,
    'capture-identity guard: the new entry click still '
      . 'runs the current collector exactly once - the '
      . 'defect is on the capture side only' );

# --- Re-verification of the capture-identity fix ------------
# --- (367ac695): shape G, the rename-back --------------------
#
# The identity test asks whether the record standing under
# the entry's name shows a run. The combination it names as
# unstaged: the collector is renamed back. ggg runs under
# first.status, is renamed and runs under second.status,
# then its job is rewritten back to first.status with no
# further run. The first record does show a run - its own,
# from before the rename - but the capture standing under
# the filing name is now the second name's run. The pins
# judge whether the first entry may show it.

my $ggg_counter = File::Spec->catfile( $home, 'ggg.runs' );
my $ggg_job_v1  = {
    name    => 'ggg',
    command => "echo run >> \"${\ _shell_path($ggg_counter)}\"; echo FIRST_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'first.status',
        macmenu => 1,
        icon    => 'g',
        label   => 'Gee'
    },
};
my $ggg_run_v1 = $runner->run_once($ggg_job_v1);
is( $ggg_run_v1->{exit_code}, 0,
    'rename-back premise: the first-name run succeeds' );
push @{ $config->{collectors} }, $ggg_job_v1;
$store->sync_collectors( $config->{collectors} );
my $ggg_job_v2 = {
    name    => 'ggg',
    command => "echo run >> \"${\ _shell_path($ggg_counter)}\"; echo SECOND_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'second.status',
        macmenu => 1,
        icon    => 'g',
        label   => 'Gee'
    },
};
$collectors->write_job( 'ggg', $ggg_job_v2 );
my $ggg_run_v2 = $runner->run_once($ggg_job_v2);
is( $ggg_run_v2->{exit_code}, 0,
    'rename-back premise: the second-name run succeeds' );
is( _count_lines($ggg_counter), 2,
    'rename-back premise: the collector has run once '
      . 'under each name' );
like( $collectors->read_output('ggg')->{combined} // '',
    qr/SECOND_MARKER/,
    'rename-back premise: the capture standing under the '
      . 'filing name is now the second name\'s output' );
$collectors->write_job( 'ggg', $ggg_job_v1 );
$store->sync_collectors( $config->{collectors} );
my ($first_record) = grep { ( $_->{name} // '' ) eq 'first.status' }
  $store->list_indicators;
is( $first_record->{collector_name} // '', 'ggg',
    'rename-back premise: the first record still names '
      . 'ggg as its configured owner' );
my $ggg_job_now = $collectors->read_job('ggg');
is( $ggg_job_now->{indicator}{name} // '', 'first.status',
    'rename-back premise: the current job records under '
      . 'the first name again, so the job-side re-test '
      . 'passes' );
my ( undef, $entry_first ) = _wire();
like( _payload( $entry_first->{'first.status'} ),
    qr/No captured result yet/,
    'rename-back defect: the first entry payload reads '
      . 'as no capture - its own run\'s output was '
      . 'superseded under another name, and the standing '
      . 'capture is that name\'s' );
unlike( _payload( $entry_first->{'first.status'} ), qr/SECOND_MARKER/,
    'rename-back defect: the first entry payload carries '
      . 'no output from the second name\'s run' );
my ( $wire_first, undef ) = _wire();
_drive_click( $wire_first, 'first.status' );
is( _count_lines($ggg_counter), 3,
    'rename-back guard: the first entry click still runs '
      . 'the current collector exactly once - the defect '
      . 'is on the capture side only' );

# --- Re-verification of the shape G fix (a944a9ff): ---------
# --- shape H, the record rewritten after the alien capture --
#
# The time test reads the record file's last write as the
# moment the record last stood for a run. The combination
# it names as unstaged: the rename-back state of shape G,
# followed by a content-preserving rewrite of the first
# record - a refresh of the kind any status write performs -
# which moves the record file's write time past the alien
# capture's without the record standing for any new run.
# The premises assert the file times themselves, so the
# dangerous ordering is proven staged, not assumed.

require Time::HiRes;
my $hhh_counter = File::Spec->catfile( $home, 'hhh.runs' );
my $hhh_job_v1  = {
    name    => 'hhh',
    command => "echo run >> \"${\ _shell_path($hhh_counter)}\"; echo UNO_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'uno.status',
        macmenu => 1,
        icon    => 'h',
        label   => 'Aitch'
    },
};
my $hhh_run_v1 = $runner->run_once($hhh_job_v1);
is( $hhh_run_v1->{exit_code}, 0,
    'record-rewrite premise: the first-name run succeeds' );
push @{ $config->{collectors} }, $hhh_job_v1;
$store->sync_collectors( $config->{collectors} );
my $hhh_job_v2 = {
    name    => 'hhh',
    command => "echo run >> \"${\ _shell_path($hhh_counter)}\"; echo DOS_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'dos.status',
        macmenu => 1,
        icon    => 'h',
        label   => 'Aitch'
    },
};
$collectors->write_job( 'hhh', $hhh_job_v2 );
my $hhh_run_v2 = $runner->run_once($hhh_job_v2);
is( $hhh_run_v2->{exit_code}, 0,
    'record-rewrite premise: the second-name run '
      . 'succeeds' );
$collectors->write_job( 'hhh', $hhh_job_v1 );
$store->sync_collectors( $config->{collectors} );
is( _count_lines($hhh_counter), 2,
    'record-rewrite premise: the collector has run once '
      . 'under each name and not again since' );
my ($uno_record_file) = grep { -f $_ }
  map { File::Spec->catfile( $_, 'uno.status', 'status.json' ) }
  $paths->indicators_roots;
ok( $uno_record_file,
    'record-rewrite premise: the uno record file stands' );
my $hhh_capture_file = $collectors->collector_paths('hhh')->{last_run};
my $uno_mtime_before = ( Time::HiRes::stat($uno_record_file) )[9];
my $hhh_capture_mtime = ( Time::HiRes::stat($hhh_capture_file) )[9];
ok( $hhh_capture_mtime > $uno_mtime_before,
    'record-rewrite premise: before the rewrite, the '
      . 'standing capture is newer than the uno record '
      . 'file - the shape G ordering' );
my ($uno_record) = grep { ( $_->{name} // '' ) eq 'uno.status' }
  $store->list_indicators;
$store->set_indicator( 'uno.status', %{$uno_record},
    status => 'ok' );
my $uno_mtime_after = ( Time::HiRes::stat($uno_record_file) )[9];
ok( $uno_mtime_after > $hhh_capture_mtime,
    'record-rewrite premise: the content-preserving '
      . 'rewrite moved the record file\'s write time past '
      . 'the capture\'s, with no new run' );
is( _count_lines($hhh_counter), 2,
    'record-rewrite premise: the rewrite was not a run - '
      . 'the counter stands at two' );
my ( undef, $entry_uno ) = _wire();
like( _payload( $entry_uno->{'uno.status'} ),
    qr/No captured result yet/,
    'record-rewrite defect: the uno payload reads as no '
      . 'capture - a record rewrite is not a run, and the '
      . 'standing capture is still the second name\'s' );
unlike( _payload( $entry_uno->{'uno.status'} ), qr/DOS_MARKER/,
    'record-rewrite defect: the uno payload carries no '
      . 'output from the second name\'s run' );
my ( $wire_uno, undef ) = _wire();
_drive_click( $wire_uno, 'uno.status' );
is( _count_lines($hhh_counter), 3,
    'record-rewrite guard: the uno click still runs the '
      . 'current collector exactly once' );

# --- Re-verification of the shape H fix (50fd6cfc): ---------
# --- shape J, interleaved runs (guard), and shape I, the -----
# --- owner record removed (the fallback's guess) ------------
#
# Shape J guards against overreach: jjj runs under j1.status,
# then j2.status, then j1.status again - the standing capture
# is j1's own latest run, taken after a rename away and back,
# and it must still settle for the j1 entry.
#
# Shape I attacks the tie's fallback: when no sibling
# record's write follows the capture's stamp, the tie names
# the latest-written sibling as the owner. Staged: kkk runs
# under k1.status, then k2.status, its job is rewritten back
# to k1.status, and then the k2 record - the capture's true
# owner - is removed, as a cleanup of a renamed-away record
# removes it. The only sibling left standing is k1's record,
# written before the capture. The pins judge whether a
# guessed owner may settle an alien capture.

my $jjj_counter = File::Spec->catfile( $home, 'jjj.runs' );
my $jjj_job_v1  = {
    name    => 'jjj',
    command => "echo run >> \"${\ _shell_path($jjj_counter)}\"; echo J_UNO1_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'j1.status',
        macmenu => 1,
        icon    => 'j',
        label   => 'Jay'
    },
};
my $jjj_run_v1 = $runner->run_once($jjj_job_v1);
is( $jjj_run_v1->{exit_code}, 0,
    'interleave premise: the first j1 run succeeds' );
push @{ $config->{collectors} }, $jjj_job_v1;
$store->sync_collectors( $config->{collectors} );
my $jjj_job_v2 = {
    name    => 'jjj',
    command => "echo run >> \"${\ _shell_path($jjj_counter)}\"; echo J_DOS_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'j2.status',
        macmenu => 1,
        icon    => 'j',
        label   => 'Jay'
    },
};
$collectors->write_job( 'jjj', $jjj_job_v2 );
my $jjj_run_v2 = $runner->run_once($jjj_job_v2);
is( $jjj_run_v2->{exit_code}, 0,
    'interleave premise: the j2 run succeeds' );
my $jjj_job_v3 = {
    name    => 'jjj',
    command => "echo run >> \"${\ _shell_path($jjj_counter)}\"; echo J_UNO2_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'j1.status',
        macmenu => 1,
        icon    => 'j',
        label   => 'Jay'
    },
};
$collectors->write_job( 'jjj', $jjj_job_v3 );
my $jjj_run_v3 = $runner->run_once($jjj_job_v3);
is( $jjj_run_v3->{exit_code}, 0,
    'interleave premise: the second j1 run succeeds' );
is( _count_lines($jjj_counter), 3,
    'interleave premise: three runs, the last under j1' );
my ( undef, $entry_j1 ) = _wire();
like( _payload( $entry_j1->{'j1.status'} ), qr/J_UNO2_MARKER/,
    'interleave guard: the j1 payload carries its own '
      . 'latest capture, taken after a rename away and '
      . 'back - the tie does not overreach' );

my $kkk_counter = File::Spec->catfile( $home, 'kkk.runs' );
my $kkk_job_v1  = {
    name    => 'kkk',
    command => "echo run >> \"${\ _shell_path($kkk_counter)}\"; echo K_UNO_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'k1.status',
        macmenu => 1,
        icon    => 'k',
        label   => 'Kay'
    },
};
my $kkk_run_v1 = $runner->run_once($kkk_job_v1);
is( $kkk_run_v1->{exit_code}, 0,
    'removed-owner premise: the k1 run succeeds' );
push @{ $config->{collectors} }, $kkk_job_v1;
$store->sync_collectors( $config->{collectors} );
my $kkk_job_v2 = {
    name    => 'kkk',
    command => "echo run >> \"${\ _shell_path($kkk_counter)}\"; echo K_DOS_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'k2.status',
        macmenu => 1,
        icon    => 'k',
        label   => 'Kay'
    },
};
$collectors->write_job( 'kkk', $kkk_job_v2 );
my $kkk_run_v2 = $runner->run_once($kkk_job_v2);
is( $kkk_run_v2->{exit_code}, 0,
    'removed-owner premise: the k2 run succeeds' );
$collectors->write_job( 'kkk', $kkk_job_v1 );
$store->sync_collectors( $config->{collectors} );
is( _count_lines($kkk_counter), 2,
    'removed-owner premise: two runs, and the job records '
      . 'k1 again' );
like( $collectors->read_output('kkk')->{combined} // '',
    qr/K_DOS_MARKER/,
    'removed-owner premise: the standing capture is the '
      . 'k2 run\'s output' );
my ($k2_record_dir) = grep { -d $_ }
  map { File::Spec->catdir( $_, 'k2.status' ) }
  $paths->indicators_roots;
ok( $k2_record_dir, 'removed-owner premise: the k2 record '
      . 'directory stands before the removal' );
require File::Path;
File::Path::remove_tree($k2_record_dir);
my @k2_listed = grep { ( $_->{name} // '' ) eq 'k2.status' }
  $store->list_indicators;
is( scalar(@k2_listed), 0,
    'removed-owner premise: the k2 record no longer '
      . 'stands in the store' );
my ( undef, $entry_k1 ) = _wire();
like( _payload( $entry_k1->{'k1.status'} ),
    qr/No captured result yet/,
    'removed-owner defect: the k1 payload reads as no '
      . 'capture - with the capture\'s owner record gone, '
      . 'ownership is unproven and no sibling may be '
      . 'guessed into its place' );
unlike( _payload( $entry_k1->{'k1.status'} ), qr/K_DOS_MARKER/,
    'removed-owner defect: the k1 payload carries no '
      . 'output from the removed record\'s run' );
my ( $wire_k1, undef ) = _wire();
_drive_click( $wire_k1, 'k1.status' );
is( _count_lines($kkk_counter), 3,
    'removed-owner guard: the k1 click still runs the '
      . 'current collector exactly once' );

# --- Re-verification of the shape I fix (38bf7241): ---------
# --- shape K, shapes I and H composed - the owner record ----
# --- removed and the entry record rewritten ------------------
#
# The tie now requires a following write. The composition it
# names as unstaged: shape I's state (the owner record
# removed, so no genuine following write stands) with shape
# H's move added - a content-preserving rewrite of the entry
# record, which manufactures a following write that is not
# a run's write. The premises assert each fact: the owner
# record gone, the standing capture the second name's, and
# the entry record's file write standing after the capture
# solely because of the rewrite.
#
# NAMED RESIDUAL (Ryan's ruling, 15 Dec 2026): this state
# ships named, not fixed. The one test that caught it -
# requiring the standing job to predate the capture - also
# refused shape L's ordinary case, a job re-persisted
# unchanged by any configuration re-save, orphaning every
# re-saved collector's own standing capture until its next
# run. As file events the restoration and the re-save are
# the same event, and a test that breaks the product's
# ordinary life to catch a state reached only by three
# administrative acts in sequence (a rename-back, the
# owner record's removal, and the entry record's rewrite)
# has the trade backwards, so the job-predates test was
# dropped and the re-save stands protected. The two
# assertions below are carried under a TODO marker as the
# residual's record: they fail at the shipped head, and
# the failure is the named residual, not an open defect.

my $lll_counter = File::Spec->catfile( $home, 'lll.runs' );
my $lll_job_v1  = {
    name    => 'lll',
    command => "echo run >> \"${\ _shell_path($lll_counter)}\"; echo L_UNO_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'l1.status',
        macmenu => 1,
        icon    => 'l',
        label   => 'Ell'
    },
};
my $lll_run_v1 = $runner->run_once($lll_job_v1);
is( $lll_run_v1->{exit_code}, 0,
    'manufactured-write premise: the l1 run succeeds' );
push @{ $config->{collectors} }, $lll_job_v1;
$store->sync_collectors( $config->{collectors} );
my $lll_job_v2 = {
    name    => 'lll',
    command => "echo run >> \"${\ _shell_path($lll_counter)}\"; echo L_DOS_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'l2.status',
        macmenu => 1,
        icon    => 'l',
        label   => 'Ell'
    },
};
$collectors->write_job( 'lll', $lll_job_v2 );
my $lll_run_v2 = $runner->run_once($lll_job_v2);
is( $lll_run_v2->{exit_code}, 0,
    'manufactured-write premise: the l2 run succeeds' );
$collectors->write_job( 'lll', $lll_job_v1 );
$store->sync_collectors( $config->{collectors} );
like( $collectors->read_output('lll')->{combined} // '',
    qr/L_DOS_MARKER/,
    'manufactured-write premise: the standing capture is '
      . 'the l2 run\'s output' );
my ($l2_record_dir) = grep { -d $_ }
  map { File::Spec->catdir( $_, 'l2.status' ) }
  $paths->indicators_roots;
ok( $l2_record_dir, 'manufactured-write premise: the l2 '
      . 'record directory stands before the removal' );
require File::Path;
File::Path::remove_tree($l2_record_dir);
my @l2_listed = grep { ( $_->{name} // '' ) eq 'l2.status' }
  $store->list_indicators;
is( scalar(@l2_listed), 0,
    'manufactured-write premise: the owner record no '
      . 'longer stands - no genuine following write '
      . 'remains' );
my ($l1_record) = grep { ( $_->{name} // '' ) eq 'l1.status' }
  $store->list_indicators;
ok( $l1_record && ( $l1_record->{name} // '' ) eq 'l1.status',
    'manufactured-write premise: the l1 record stands '
      . 'before the rewrite - the rewrite acts on the '
      . 'standing record, not a created one' );
$store->set_indicator( 'l1.status', %{$l1_record},
    status => 'ok' );
my ($l1_record_file) = grep { -f $_ }
  map { File::Spec->catfile( $_, 'l1.status', 'status.json' ) }
  $paths->indicators_roots;
my $lll_capture_file = $collectors->collector_paths('lll')->{last_run};
require Time::HiRes;
ok( ( Time::HiRes::stat($l1_record_file) )[9]
      > ( Time::HiRes::stat($lll_capture_file) )[9],
    'manufactured-write premise: the entry record\'s '
      . 'write stands after the capture, moved there by '
      . 'the rewrite' );
is( _count_lines($lll_counter), 2,
    'manufactured-write premise: the rewrite was not a '
      . 'run - the counter stands at two' );
my ( undef, $entry_l1 ) = _wire();
TODO: {
    local $TODO = 'named residual: shape K ships named '
      . 'under Ryan\'s ruling of 15 Dec 2026 - see the '
      . 'block header';
    like( _payload( $entry_l1->{'l1.status'} ),
        qr/No captured result yet/,
        'manufactured-write residual: the l1 payload reads '
          . 'as no capture - a following write manufactured '
          . 'by a rewrite is not the evidence of a run' );
    unlike( _payload( $entry_l1->{'l1.status'} ),
        qr/L_DOS_MARKER/,
        'manufactured-write residual: the l1 payload '
          . 'carries no output from the removed record\'s '
          . 'run' );
}
my ( $wire_l1, undef ) = _wire();
_drive_click( $wire_l1, 'l1.status' );
is( _count_lines($lll_counter), 3,
    'manufactured-write guard: the l1 click still runs '
      . 'the current collector exactly once' );

# --- Re-verification of the shape K fix (1278c3fd): ---------
# --- shape L, the job re-persisted unchanged (guard) --------
#
# The combined test now also requires the standing job to
# predate the capture. The guard it names as unstaged: the
# job re-persisted with its content unchanged after its own
# run - a configuration re-save of the kind any edit makes -
# which moves the job file's write after the capture's
# without any rename and without another run. The standing
# capture is the entry's own latest; the pins judge that it
# still settles.

my $nnn_counter = File::Spec->catfile( $home, 'nnn.runs' );
my $nnn_job     = {
    name    => 'nnn',
    command => "echo run >> \"${\ _shell_path($nnn_counter)}\"; echo N_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'n1.status',
        macmenu => 1,
        icon    => 'n',
        label   => 'Enn'
    },
};
my $nnn_run = $runner->run_once($nnn_job);
is( $nnn_run->{exit_code}, 0, 're-save premise: the run '
      . 'succeeds' );
push @{ $config->{collectors} }, $nnn_job;
$store->sync_collectors( $config->{collectors} );
is( _count_lines($nnn_counter), 1,
    're-save premise: the collector has run exactly once' );
my ( undef, $entry_n1_before ) = _wire();
like( _payload( $entry_n1_before->{'n1.status'} ), qr/N_MARKER/,
    're-save premise: the n1 payload carries its own '
      . 'capture before the re-save' );
$collectors->write_job( 'nnn', $nnn_job );
my $nnn_job_after = $collectors->read_job('nnn');
is( $nnn_job_after->{indicator}{name} // '', 'n1.status',
    're-save premise: the re-persisted job is unchanged - '
      . 'same name, same indicator, no rename' );
is( $nnn_job_after->{command} // '', $nnn_job->{command},
    're-save premise: the re-persisted job carries the '
      . 'same command' );
my $nnn_job_file = $collectors->collector_paths('nnn')->{job};
my $nnn_capture_file = $collectors->collector_paths('nnn')->{last_run};
require Time::HiRes;
ok( ( Time::HiRes::stat($nnn_job_file) )[9]
      > ( Time::HiRes::stat($nnn_capture_file) )[9],
    're-save premise: the job file now stands written '
      . 'after the capture - the ordering the new test '
      . 'reads' );
is( _count_lines($nnn_counter), 1,
    're-save premise: the re-save was not a run' );
my ( undef, $entry_n1 ) = _wire();
like( _payload( $entry_n1->{'n1.status'} ), qr/N_MARKER/,
    're-save guard: the n1 payload still carries its own '
      . 'capture after the job is re-persisted unchanged - '
      . 'a re-save is not a rename, and the capture is the '
      . 'standing job\'s own run\'s output' );

# --- CodeRabbit staging, via Ryan: the payload entry with --
# --- a submenu (Major, written against 967e6733) -------------
#
# Judgement, as with the clickStay shape: the in-process
# layer cannot hold the defect pin. The claim is about the
# helper's native construction - buildMenu sets the standard
# target/action on an entry and then assigns the hint
# submenu to the same item, and AppKit does not fire a
# submenu item's own action on click; the click opens the
# submenu instead. No Perl seam executes that construction.
# What the in-process layer can prove is the premise: one
# item reaches the helper carrying its click as a callback
# and its hint and detail together, in the single spec the
# helper builds from - every payload-carrying entry arrives
# in exactly that shape. That premise is pinned here; the
# defect itself is named for layer one on the rig: a payload
# entry clicked once must run its collector exactly once,
# while hover still opens the hint submenu and the hint
# item's click still opens the detail window (the issue 444
# protection riding the same drive).

my @payload_ops;
my $payload_menu = Developer::Dashboard::System::Menu->menu();
{
    no warnings 'redefine';
    local *Developer::Dashboard::System::Menu::_start = sub { 1 };
    local *Developer::Dashboard::System::Menu::_command_json = sub {
        push @payload_ops, JSON::XS->new->utf8->decode( $_[0] );
        return 1;
    };
    local *Developer::Dashboard::System::Menu::_read_events = sub { q{} };
    my $checks = 0;
    local *Developer::Dashboard::System::Menu::_running = sub {
        return ++$checks <= 1 ? 1 : 0;
    };
    $payload_menu->run(
        [
            {
                name => 'D2',
                icon => 'x',
                menu => [
                    {
                        name   => 'pay.status',
                        icon   => 'P',
                        click  => sub { 1 },
                        hint   => 'PAYLOAD_HINT',
                        detail => 'PAYLOAD_DETAIL',
                    },
                ],
            },
        ]
    );
}
my ($payload_run_op) = grep { ( $_->{op} // '' ) eq 'run' } @payload_ops;
ok( $payload_run_op,
    'submenu premise: the payload menu run command reached '
      . 'the helper seam' );
my ($payload_child) = @{ $payload_run_op->{items}[0]{menu} // [] };
is( $payload_child->{click} // '', 'callback',
    'submenu premise: the payload entry reaches the helper '
      . 'with its click as a callback' );
is( $payload_child->{hint} // '', 'PAYLOAD_HINT',
    'submenu premise: the same item reaches the helper with '
      . 'its hint - the submenu precondition on one item' );
is( $payload_child->{detail} // '', 'PAYLOAD_DETAIL',
    'submenu premise: the same item reaches the helper with '
      . 'its detail' );

# Issue 796: the count is fixed - no skip, no platform
# conditional, one fixed three-key loop, the two shape K
# TODOs included - so a dropped cell, a premise above
# included, reds the plan instead of vanishing silently.
done_testing(177);

__END__

=head1 NAME

t/1146-issue443-menu-entry-click.t - pins for the Mac menu entry click that runs nothing, and for the record-name / filing-name bridge that settles it

=head1 PURPOSE

Pin the in-process half of issue 443: a menu entry for a
collector whose indicator carries its own name - the job filed
as builds, the entry standing as build.status - must run its
collector exactly once when clicked, exactly as the menu
builds it, and its payloads must carry the collector's last
captured output, read under the filing name. The guards pin
the standing t/1102 contract beside it: the ordinarily-named
entry's click already runs exactly once and no other
collector, building the wire form runs nothing, and a failed
click-run on the separately-named shape leaves its failure
visible in the entry's payloads.

=head1 WHY IT EXISTS

Issue 443: on a Mac, clicking a collector entry in the D2
system menu pull-down ran nothing - the menu closed and no
command ran. Two roads kill the click; the one reachable
in-process is the name split, where the click handler and
the capture read both read under the entry's record name,
while the job and its captures are filed under the
collector's own name, so each read found nothing and
returned silently. These pins are the TDD branch's evidence
for that road and the hostile read's evidence that the
bridge settling it renames nothing and hides no failure.

=head1 WHEN TO USE

Run when SystemMenu's entry click, payload build or name
resolution changes, when the t/1102 mac menu interactivity
contract changes, and as part of the issue 443 branch proof.

=head1 HOW TO USE

Run it with prove from the repository root, against the
built tree. It stages its fixture collectors in a temporary
home, runs each once through the real CollectorRunner as its
premise, builds the real wire form, and drives click events
through the real System::Menu dispatch with the native side
stubbed at its seams, judging every click by the fixture
counters and the rebuilt entries' payloads.

=head1 WHAT USES IT

The issue 443 test branch, the pair's hostile read at the
implementation head, and the branch proofs that run the t/
suite, including t/15, which requires this POD.

=head1 EXAMPLES

    prove -Iblib/lib -Iblib/arch -Ilib t/1146-issue443-menu-entry-click.t

    prove -Iblib/lib -Iblib/arch -Ilib t/1102-mac-menu-interactivity.t t/1146-issue443-menu-entry-click.t

=cut
