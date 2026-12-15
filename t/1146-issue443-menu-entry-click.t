use strict;
use warnings;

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
use Test::More;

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
    open my $fh, '<', $path or die "Unable to read $path: $!";
    my $n = 0;
    $n++ while <$fh>;
    close $fh or die "Unable to close $path: $!";
    return $n;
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
    command => "echo run >> $split_counter; cat $split_value",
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
    command => "echo run >> $plain_counter; echo PLAIN_MARKER",
    cwd     => $home,
    indicator => { macmenu => 1, icon => 'P', label => 'Plain' },
};
my $config = { collectors => [ $split_job, $plain_job ] };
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

done_testing();
