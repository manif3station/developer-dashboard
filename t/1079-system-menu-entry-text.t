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

# Item 95: a menu entry's visible text is exactly its ps1-shaped
# text. Michael's standard: what d2 ps1 shows, the menu shows the
# same. ps1 never shows a collector's name as a name - a collector's
# piece of the line is its prompt status icon plus its rendered
# icon and label. The wire entry today also carries the record's
# name as a presented field, and the helper displays that field as
# the item's text, so the menu shows the name on top of the ps1
# content. The name may survive only where the click needs it.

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

my $TEMPLATE = '[% cpu.load %] CPU';
my $cpu_job  = {
    name      => 'cpu.status',
    command   => q{printf '{"cpu":{"load":7}}'},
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
$store->sync_collectors( $config->{collectors} );
my $run = $runner->run_once($cpu_job);
is( $run->{exit_code}, 0, 'the collector run succeeds (premise)' );

my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config,
    indicators => [ $store->list_indicators ],
    platform   => 'macos',
)->[0];
ok( $summary, 'the summary item stands (premise)' );
my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
is( $wire->[0]{name}, 'D2', 'the root item keeps its identity (guard)' );
is( $wire->[0]{icon}, $summary->{title},
    'the root item presents the title, unchanged (guard)' );

my $prompt = Developer::Dashboard::Prompt->new(
    indicators => $store, paths => $paths );
my $ps1_line = $prompt->render( mode => 'extended' );

my %summary_entry = map { $_->{name} => $_ } @{ $summary->{menu} };
my %wire_entry = map { $_->{click} => $_ } @{ $wire->[0]{menu} };
is( scalar keys %wire_entry, 3, 'the wire form lists all three collectors' );

for my $name (qw(cpu.status plain.status bare.status)) {
    my $entry   = $wire_entry{$name};
    my $source  = $summary_entry{$name};
    my $label   = defined $source->{label} ? $source->{label} : $source->{name};
    my $ps1_text = join q{},
      grep { defined && $_ ne q{} }
      Developer::Dashboard::IndicatorStore->prompt_status_icon($source),
      $source->{icon}, $label;

    is( $entry->{icon}, $ps1_text,
        "entry text: $name presents exactly its ps1-shaped text (status icon, rendered icon, label)" );
    ok( index( $ps1_line, $entry->{icon} ) >= 0,
        "entry text: what $name presents is found in what d2 ps1 itself renders" );

    my @name_fields = sort grep { defined $entry->{$_} && $entry->{$_} eq $name }
      keys %{$entry};
    is_deeply( \@name_fields, ['click'],
        "entry text: the collector's name survives in exactly one field of ${name}'s entry - the click" );
    ok( !defined $entry->{name} || $entry->{name} eq $entry->{icon},
        "entry text: ${name}'s entry carries no name as display text - its name field, where one exists, is the presented text itself" );
    is( $entry->{click}, $name,
        "click: clicking ${name}'s entry still targets its collector" );
}

done_testing();

__END__

=head1 NAME

t/1079-system-menu-entry-text.t - the macOS menu entry presents only its ps1-shaped text

=head1 PURPOSE

Pin item 95: a menu entry's visible text is exactly the text d2 ps1
shows for that collector, and the collector's name is displayed
nowhere in the entry.

=head1 WHY IT EXISTS

Michael's standard is that the menu shows the same information as
d2 ps1, in a second place - not a richer version of it. The wire
entry carried the record's name as a presented field and the
helper displayed that field, so the menu showed each collector's
name on top of the ps1 content ps1 itself never shows.

=head1 WHEN TO USE

Run it whenever SystemMenu's wire translation or the helper's
entry shape changes, and as part of the standing menu set.

=head1 HOW TO USE

Run it with prove from the repository root, like the rest of the
menu set: prove -Ilib t/1079-system-menu-entry-text.t

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. The menu set
(t/1070, t/1072, t/1075 and this file) is run together on menu
changes.

=head1 EXAMPLES

The cpu.status entry, after a run rendering 7 CPU, presents the
ps1-shaped text for that collector; the string cpu.status appears
in exactly one field of its wire entry, the click.

=cut
