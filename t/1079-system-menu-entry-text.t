use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

use lib 't/lib';

use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();
use Developer::Dashboard::Prompt          ();
use Developer::Dashboard::SystemMenu      ();

# Item 95: a menu entry presents only its ps1-shaped text - before,
# during and after a click. Michael's standard: what d2 ps1 shows,
# the menu shows the same. The helper never draws an entry's name
# field: the name is the entry's identity and the dispatch key for
# its clicks, and every visible text comes from the entry's icon
# field, which already carries the ps1-shaped text at rest. The
# bare name reaches the screen by one path only - the click.
# System::Menu's event loop treats a scalar click value as the
# item's replacement icon, and wire_items sets each entry's click
# to its own bare name, so clicking an entry replaces its ps1 text
# with the bare collector name, where it stays until the entry's
# state next changes. The click value must be the entry's own
# presented text, so a click replaces the text with itself. And
# the presented text itself carries no name in any slot: where a
# record has no label, nothing follows the rendered icon - the
# name never fills the label slot.

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new;
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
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

my $TEMPLATE   = '[% cpu.load %] CPU';
my $value_file = File::Spec->catfile( $home, 'value.json' );
_write_file( $value_file, '{"cpu":{"load":7}}' );
my $cpu_job = {
    name      => 'cpu.status',
    command   => "cat $value_file",
    cwd       => $home,
    indicator => { macmenu => 1, icon => $TEMPLATE, label => 'CPU load' },
};
my $plain_job = {
    name      => 'plain.status',
    indicator => { macmenu => 1, icon => 'P', label => 'Plain' },
};
my $bare_job = {
    name      => 'bare.status',
    indicator => { macmenu => 1, icon => 'B' },
};
my $config = { collectors => [ $cpu_job, $plain_job, $bare_job ] };
my %job_for = map { $_->{name} => $_ } @{ $config->{collectors} };
$store->sync_collectors( $config->{collectors} );
my $run = $runner->run_once($cpu_job);
is( $run->{exit_code}, 0, 'the collector run succeeds (premise)' );

sub _wire {
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    );
    my $summary = $items->[0];
    die "premise failure: no macOS summary item was projected "
      . "for the opted-in collectors\n"
      if !defined $summary;
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    my %source = map { $_->{name} => $_ } @{ $summary->{menu} };
    return ( $summary, $wire, \%entry, \%source );
}

my ( $summary, $wire, $wire_entry, $summary_entry ) = _wire();
ok( $summary, 'the summary item stands (premise)' );
is( $wire->[0]{name}, 'D2', 'the root item keeps its identity (guard)' );
is( $wire->[0]{icon}, $summary->{title},
    'the root item presents the title, unchanged (guard)' );
is( scalar keys %{$wire_entry}, 3, 'the wire form lists all three collectors' );

my $prompt = Developer::Dashboard::Prompt->new(
    indicators => $store, paths => $paths );
my $ps1_line = $prompt->render( mode => 'extended' );

for my $name (qw(cpu.status plain.status bare.status)) {
    my $entry  = $wire_entry->{$name};
    my $source = $summary_entry->{$name};
    # The presented text is the status icon, the rendered icon,
    # and the label the collector actually carries - here, the
    # one its config declares - and nothing after the icon when
    # it carries none. The expectation is built from the declared
    # label, never from the summary entry's label: the projection
    # fills that slot with the record name when no label exists,
    # so an expectation read from the entry would inherit the
    # very fill this item removes. The collector's name appears
    # nowhere in the presented text, in any slot (item 95,
    # widened).
    my $declared = $job_for{$name}{indicator}{label};
    my $ps1_text = join q{},
      grep { defined && $_ ne q{} }
      Developer::Dashboard::IndicatorStore->prompt_status_icon($source),
      $source->{icon}, $declared;

    is( $entry->{icon}, $ps1_text,
        "entry text: $name presents exactly its ps1-shaped text (status icon, rendered icon, label)" );
    ok( index( $ps1_line, $entry->{icon} ) >= 0,
        "entry text: what $name presents is found in what d2 ps1 itself renders" );
    ok( index( $entry->{icon}, $name ) < 0,
        "entry text: the collector's name appears nowhere in ${name}'s presented text, in any slot" );
    is( $entry->{click}, $entry->{icon},
        "click: ${name}'s click value is its own presented text, so a click replaces the text with itself" );
    my @name_fields = sort grep { defined $entry->{$_} && $entry->{$_} eq $name }
      keys %{$entry};
    is_deeply( \@name_fields, ['name'],
        "entry text: the collector's name survives in exactly one field of ${name}'s entry - the name field, its identity" );
    is( $entry->{name}, $name,
        "click: dispatch still reads ${name}'s name field, which carries the collector's name untouched" );
}

# The click tracks the current text: after the collector's value
# changes and the entry's presented text moves with it, the click
# value is the new text, not a frozen copy and never the bare name.
_write_file( $value_file, '{"cpu":{"load":42}}' );
my $run2 = $runner->run_once($cpu_job);
is( $run2->{exit_code}, 0, 'the second run succeeds (premise)' );
my ( undef, undef, $wire_entry2, undef ) = _wire();
my $moved = $wire_entry2->{'cpu.status'};
isnt( $moved->{icon}, $wire_entry->{'cpu.status'}{icon},
    'successive: the presented text moved with the new value (premise)' );
is( $moved->{click}, $moved->{icon},
    'successive: the click value is the current presented text after the change' );

done_testing();

__END__

=head1 NAME

t/1079-system-menu-entry-text.t - a macOS menu entry presents only its ps1-shaped text, clicks included

=head1 PURPOSE

Pin item 95: a menu entry's visible text is its ps1-shaped text
before, during and after a click, and the bare collector name
never reaches the screen.

=head1 WHY IT EXISTS

Michael's standard is that the menu shows the same information as
d2 ps1, in a second place. The helper never draws an entry's name
field - the name is the entry's identity and click dispatch key -
and the visible text comes from the entry's icon field, which is
correct at rest. But the menu event loop treats a scalar click
value as the item's replacement icon, and the wire form set each
entry's click to its bare name, so one click replaced the entry's
ps1 text with the bare collector name until the next state change.

=head1 WHEN TO USE

Run it whenever SystemMenu's wire translation or the menu event
loop's click handling changes, and as part of the standing menu
set.

=head1 HOW TO USE

Run it with prove from the repository root, like the rest of the
menu set: prove -Ilib t/1079-system-menu-entry-text.t

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. The menu set
(t/1070, t/1072, t/1075 and this file) is run together on menu
changes.

=head1 EXAMPLES

The cpu.status entry presents its ps1-shaped text; its click
value is that same text, so clicking it changes nothing on
screen, while its name field still carries cpu.status for
dispatch.

=cut
