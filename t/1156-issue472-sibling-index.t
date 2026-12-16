use strict;
use warnings;

# t/1156-issue472-sibling-index.t
#
# Issue 472 (SystemMenu): build the sibling-record index once
# per wire rebuild. _entry_payloads is called per entry from
# wire_items, and inside it _sibling_records called
# list_indicators afresh each time, so a wire rebuild with S
# split-name entries reaching the capture-ownership tie
# scanned and parsed the whole indicator store S times, where
# one scan plus per-entry filtering suffices. Raised as a
# Nitpick by CodeRabbit on PR 456 (review 6368508626),
# verified on the code by the 443 pair's tester, and ruled a
# follow-up on a fresh head after 443 and 444 merged.
#
# The pins: a counting wrapper around
# IndicatorStore::list_indicators, proven live on a direct
# call before it judges anything; one wire rebuild over three
# staged rename-back collectors, each of whose entries
# reaches the ownership tie, plus one plain split entry whose
# capture the same consultation settles as its own (premises
# assert the tie's decision in each entry's payload, so the
# four listings the old shape performs in one rebuild are
# sibling consultations, not accidents); the
# scan-once pin, which stands red against the per-entry shape
# and green only when the rebuild lists the store once; and
# identity pins holding the threaded rebuild's payloads
# string-equal to the per-entry two-argument calls across
# every staged shape, so the optimisation cannot change a
# single resolution. The two-argument call the 444 statement
# layer rides on, and the three-argument call carrying the
# held record, are pinned as composing unchanged.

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

sub _count_lines {
    my ($path) = @_;
    return 0 if !-e $path;
    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $bytes = <$fh>;
    close $fh or die "Unable to close $path: $!";
    return 0 if !defined $bytes;
    return scalar( () = $bytes =~ /\n/g );
}

# The counting wrapper: every list_indicators call in the
# process is counted, and the pins read the count across a
# single call or a single rebuild, so what is judged is the
# delta one operation performs.
my $listings = 0;
my $real_list_indicators =
  \&Developer::Dashboard::IndicatorStore::list_indicators;
no warnings 'redefine';
*Developer::Dashboard::IndicatorStore::list_indicators = sub {
    $listings++;
    return $real_list_indicators->(@_);
};
use warnings;

my $before_direct = $listings;
$store->list_indicators;
is( $listings - $before_direct, 1,
    'counting premise: the wrapper counts a direct '
      . 'list_indicators call exactly once - the scan counts '
      . 'below cannot pass vacuously' );

# Fixtures. Three rename-back collectors (the shape that
# reaches the ownership tie): each runs under its a name,
# runs under its b name, and its job is then restored to the
# a name, so the a entry's standing capture is the b run's
# and the payload read must judge its ownership through the
# sibling records. One plain split collector, whose capture
# the same consultation judges and settles as its own, as
# the control.
my @tie_jobs;
my %counter_of;
for my $i ( 1 .. 3 ) {
    my $counter = File::Spec->catfile( $home, "col$i.runs" );
    $counter_of{"s$i-a.status"} = $counter;
    my $mk = sub {
        my ( $rec, $marker ) = @_;
        return {
            name    => "col$i",
            command => "echo run >> $counter; echo $marker",
            cwd     => $home,
            indicator =>
              { name => $rec, macmenu => 1, icon => "C$i", label => "Col $i" },
        };
    };
    push @tie_jobs,
      { a => $mk->( "s$i-a.status", "A_MARKER_$i" ),
        b => $mk->( "s$i-b.status", "B_MARKER_$i" ) };
}
my $plain_counter = File::Spec->catfile( $home, 'plain.runs' );
my $plain_job = {
    name    => 'plainbuilds',
    command => "echo run >> $plain_counter; echo PLAIN_MARKER",
    cwd     => $home,
    indicator => {
        name    => 'plain.status',
        macmenu => 1,
        icon    => 'P',
        label   => 'Plain'
    },
};
my $config = {
    collectors => [ ( map { $_->{a} } @tie_jobs ), $plain_job ] };
$store->sync_collectors( $config->{collectors} );
for my $pair (@tie_jobs) {
    my $run_a = $runner->run_once( $pair->{a} );
    is( $run_a->{exit_code}, 0, 'tie premise: the a run succeeds' );
    $collectors->write_job( $pair->{a}{name}, $pair->{b} );
    my $run_b = $runner->run_once( $pair->{b} );
    is( $run_b->{exit_code}, 0, 'tie premise: the b run succeeds' );
    $collectors->write_job( $pair->{a}{name}, $pair->{a} );
    is( _count_lines( $counter_of{ $pair->{a}{indicator}{name} } ),
        2, 'tie premise: the collector has run exactly twice' );
}
my $plain_run = $runner->run_once($plain_job);
is( $plain_run->{exit_code}, 0,
    'control premise: the plain split run succeeds' );
is( _count_lines($plain_counter), 1,
    'control premise: the plain split collector has run '
      . 'exactly once' );

sub _summary {
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    );
    return $items->[0];
}

sub _wire_entries {
    my ($summary) = @_;
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    return \%entry;
}

# Tie premises on the wire output itself: each a entry's
# payload withholds the b run's capture - the ownership tie
# decided against it - so each of those entries' reads
# consulted the sibling records on the per-entry shape.
my $entries = _wire_entries( _summary() );
for my $i ( 1 .. 3 ) {
    my $entry = $entries->{"s$i-a.status"};
    ok( $entry, "tie premise: the s$i-a entry stands in the menu" );
    is( $entry->{detail}, 'No captured result yet.',
        "tie premise: the s$i-a payload withholds the b run's "
          . 'capture - the ownership tie decided for this entry' );
}
like( $entries->{'plain.status'}{detail}, qr/\APLAIN_MARKER\b/,
    'control premise: the plain entry carries its own '
      . 'capture, judged by the same sibling consultation '
      . 'and settled as its own' );

# The scan-once pin: one wire rebuild lists the store
# exactly once for the sibling path, however many entries
# reach the tie. The summary is projected before the count
# opens, so the delta is the rebuild's alone.
my $rebuild_summary = _summary();
my $before_rebuild  = $listings;
my $rebuilt         = _wire_entries($rebuild_summary);
is( $listings - $before_rebuild, 1,
    'scan-once: one wire rebuild lists the indicator store '
      . 'exactly once, with four bridged entries consulting '
      . 'the sibling records' );

# Identity: the threaded rebuild's payloads equal the
# per-entry two-argument calls', string for string, on every
# staged entry - the optimisation changes no resolution.
my $summary = _summary();
my %projected = map { $_->{name} => $_ } @{ $summary->{menu} };
for my $name ( sort keys %projected ) {
    my ( $hint, $detail ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        $projected{$name}, $collectors );
    is( $rebuilt->{$name}{hint}, $hint,
        "identity: the rebuilt $name hint equals the "
          . 'two-argument call\'s' );
    is( $rebuilt->{$name}{detail}, $detail,
        "identity: the rebuilt $name detail equals the "
          . 'two-argument call\'s' );
}

# Composition: the three-argument call, carrying the entry's
# held record as the live-entry path passes it, resolves
# exactly as the two-argument call does.
for my $name ( 's1-a.status', 'plain.status' ) {
    my ($record) = grep { ( $_->{name} // '' ) eq $name }
      $store->list_indicators;
    ok( $record && ( $record->{name} // '' ) eq $name,
        "composition premise: the $name record stands" );
    my ( $hint2, $detail2 ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        $projected{$name}, $collectors );
    my ( $hint3, $detail3 ) =
      Developer::Dashboard::SystemMenu::_entry_payloads(
        $projected{$name}, $collectors, $record );
    is( $hint3, $hint2,
        "composition: the three-argument $name hint equals "
          . 'the two-argument call\'s' );
    is( $detail3, $detail2,
        "composition: the three-argument $name detail "
          . 'equals the two-argument call\'s' );
}

done_testing();

__END__

=head1 NAME

t/1156-issue472-sibling-index.t - pins for building the
sibling-record index once per wire rebuild

=head1 PURPOSE

Pins issue 472's contract: one wire rebuild lists the
indicator store exactly once for the capture-ownership
sibling path however many entries reach the tie, and every
entry's payloads are identical to the per-entry calls', so
the optimisation changes no resolution.

=head1 WHY IT EXISTS

The ownership tie inside _entry_payloads consulted the
sibling records per entry, and each consultation scanned
and parsed the whole indicator store afresh, so a wire
rebuild listed the store once per bridged entry where one
scan plus per-entry filtering suffices. CodeRabbit raised
the waste as a Nitpick on PR 456; these pins are the TDD
evidence that the threaded rebuild performs the one scan
and that no entry's resolution moved under it.

=head1 WHEN TO USE

Run when SystemMenu's wire rebuild, _entry_payloads or the
sibling-record path changes, and as part of the issue 472
branch proof beside t/1146 and t/1147.

=head1 HOW TO USE

Run with prove from the repository root:

  prove -Iblib/lib -Iblib/arch -Ilib \
    t/1156-issue472-sibling-index.t

after building with make. The file stages its own home,
collectors and captures, and counts the store's listings
through a wrapper around IndicatorStore::list_indicators.

=head1 WHAT USES IT

The issue 472 branch proof, and the hostile read of the
threaded rebuild on that branch.

=head1 EXAMPLES

One wire rebuild over three rename-back collectors and one
plain split collector performs four sibling consultations
on the per-entry shape and lists the store four times; the
pins require the threaded rebuild to list it exactly once
while every entry's hint and detail stay string-equal to
the per-entry calls'.

=cut
