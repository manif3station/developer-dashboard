#!/usr/bin/env perl
#
# t/1314-issue837-stale-header.t
#
# Issue 837: stale collector indicators remain green in the
# browser header. Ryan's ruling on the ticket (comment
# 8297095838, 2 Jan 2027) on Elif's master mapping at ddab0eae
# (~/workspace/d2/elif/837-mapping-vs-master-ddab0eae.md):
#
#   - The header path takes the same
#     IndicatorStore::is_stale the prompt uses, with the
#     store's own max_age - one definition of stale, no
#     header-specific threshold.
#   - The header takes the prompt's staleness treatment whole
#     for every state is_stale covers: in the prompt a stale
#     record renders in the stale colour whatever its status;
#     in the header a stale record presents the stale state
#     and never its fresh status icon, whatever its status.
#   - The header item carries the record's updated_at in its
#     shape, for the last-update criterion.
#   - Rendering stale never changes the stored record
#     (ticket requirement 2).
#
# One judgement is named for Ryan's check: is_stale covers
# every record with an updated_at, collector-managed or not,
# and the prompt applies it to all of them, so the manual
# stale cell below pins the header treating a stale manual
# record as stale too.
#
# Every state cell stages its record first and asserts the
# premise (the stored status and age, and is_stale's own
# verdict) before judging the header item. Windows/Mac legs
# are unrun by this file and are never claimed as passes.

use strict;
use warnings;
use utf8;

use FindBin qw($Bin);
use File::Temp qw(tempdir);
use Test::More;

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/../t/lib";

use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;

my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store  = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $prompt = Developer::Dashboard::Prompt->new(
    paths => $paths, indicators => $store, files => $files );

my $GREEN  = '&#x1F7E2;';
my $RED    = '&#x1F534;';
my $ORANGE = '&#x1F7E0;';
my $SIREN  = '&#x1F6A8;';
my $CHECK  = '&#x2705;';   # a manual record's fresh ok glyph

sub stage {
    my ( $name, %fields ) = @_;
    $store->set_indicator( $name, label => $name, %fields );
    my ($record) = grep { $_->{name} eq $name } $store->list_indicators;
    return $record;
}

sub header_item {
    my ($record) = @_;
    my ($item) = $store->page_header_items( indicators => [$record] );
    return $item || {};
}

my $now = time();

# ------------------------------------------------------------------
# Fresh controls: the standing presentations stand.
# ------------------------------------------------------------------
{
    my $rec = stage( 'freshok837',
        status => 'ok', managed_by_collector => 1, updated_at => $now );
    my $item = header_item($rec);
    ok( !$store->is_stale($rec) && $item->{status} eq $GREEN && $item->{state} eq 'ok',
        '837 control: a fresh ok collector indicator is not stale and stays green with state ok in the header' )
      or diag "icon $item->{status} state $item->{state}";
}
{
    my $rec = stage( 'fresherr837',
        status => 'error', managed_by_collector => 1, updated_at => $now );
    my $item = header_item($rec);
    ok( !$store->is_stale($rec) && $item->{status} eq $RED && $item->{state} eq 'error',
        '837 control: a fresh error collector indicator stays red with state error in the header' )
      or diag "icon $item->{status} state $item->{state}";
}
{
    my $rec = stage( 'freshrun837',
        status => 'running', managed_by_collector => 1, updated_at => $now );
    my $item = header_item($rec);
    ok( !$store->is_stale($rec) && $item->{status} eq $ORANGE && $item->{state} eq 'running',
        '837 control: a fresh running collector indicator stays orange with state running in the header' )
      or diag "icon $item->{status} state $item->{state}";
}
{
    my $rec = stage( 'freshmiss837',
        status => 'missing', managed_by_collector => 1, updated_at => $now );
    my $item = header_item($rec);
    ok( !$store->is_stale($rec) && $item->{status} eq $SIREN && $item->{state} eq 'missing',
        '837 control: a fresh missing collector indicator keeps its fresh presentation in the header' )
      or diag "icon $item->{status} state $item->{state}";
}
{
    # The freshness edge is judged at its true age: this
    # cell captures a fresh time() at its own staging, not
    # the file-scope $now, so a slow run cannot age the
    # record past the boundary before it is judged (the
    # flicker Sana recorded in her round-1 attack, and
    # the machinery claim Elif's staging closed as a
    # timing artefact on 2 Jan 2027).
    my $rec = stage( 'edgeok837',
        status => 'ok', managed_by_collector => 1, updated_at => time() - 299 );
    my $item = header_item($rec);
    ok( !$store->is_stale($rec) && $item->{status} eq $GREEN && $item->{state} eq 'ok',
        '837 control: an ok indicator just inside the freshness window is not stale and stays green' )
      or diag "icon $item->{status} state $item->{state}";
}

# ------------------------------------------------------------------
# Stale cells: the prompt's treatment, whole, in the header.
# ------------------------------------------------------------------
my $stale_rec = stage( 'staleok837',
    status => 'ok', managed_by_collector => 1, updated_at => $now - 3600 );
{
    my $item = header_item($stale_rec);
    ok( $store->is_stale($stale_rec) && $item->{state} eq 'stale',
        '837: a stale ok collector indicator presents the stale state in the header, not ok' )
      or diag "state $item->{state}";
}
{
    my $item = header_item($stale_rec);
    ok( defined $item->{status} && $item->{status} ne '' && $item->{status} ne $GREEN,
        '837: a stale ok collector indicator never shows the fresh green icon in the header' )
      or diag "icon $item->{status}";
}
{
    my $item = header_item($stale_rec);
    ok( defined $item->{updated_at} && $item->{updated_at} == $stale_rec->{updated_at},
        '837: the header item for a stale record carries the record updated_at for the last-update criterion' )
      or diag 'updated_at ' . ( defined $item->{updated_at} ? $item->{updated_at} : 'undef' );
}
{
    my $rec  = stage( 'freshstamp837',
        status => 'ok', managed_by_collector => 1, updated_at => $now );
    my $item = header_item($rec);
    ok( defined $item->{updated_at} && $item->{updated_at} == $rec->{updated_at},
        '837: the header item for a fresh record carries the record updated_at too' )
      or diag 'updated_at ' . ( defined $item->{updated_at} ? $item->{updated_at} : 'undef' );
}
{
    my $rec  = stage( 'staleerr837',
        status => 'error', managed_by_collector => 1, updated_at => $now - 3600 );
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne $RED,
        '837: a stale error collector indicator presents the stale state and never the fresh red icon' )
      or diag "icon $item->{status} state $item->{state}";
}
{
    my $rec  = stage( 'stalerun837',
        status => 'running', managed_by_collector => 1, updated_at => $now - 3600 );
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne $ORANGE,
        '837: a stale running collector indicator presents the stale state and never the fresh orange icon' )
      or diag "icon $item->{status} state $item->{state}";
}
{
    my $rec  = stage( 'stalemiss837',
        status => 'missing', managed_by_collector => 1, updated_at => $now - 3600 );
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale',
        '837: a stale missing collector indicator presents the stale state in the header' )
      or diag "state $item->{state}";
}
{
    $store->set_indicator( 'flagged837',
        status => 'ok', label => 'flagged837',
        managed_by_collector => 1, updated_at => $now );
    $store->mark_stale('flagged837');
    my ($rec) = grep { $_->{name} eq 'flagged837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale',
        '837: a record flagged stale presents the stale state in the header even with a fresh timestamp' )
      or diag "state $item->{state}";
}
{
    my $rec  = stage( 'manualok837',
        status => 'ok', managed_by_collector => 0, updated_at => $now - 3600 );
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale',
        '837: a stale manually configured indicator presents the stale state too - is_stale covers it and the prompt treats it so' )
      or diag "state $item->{state}";
}

# ------------------------------------------------------------------
# Prompt and header agree, judged on the same records.
# ------------------------------------------------------------------
{
    my $solo_home = tempdir( CLEANUP => 1 );
    my $solo_paths = Developer::Dashboard::PathRegistry->new( home => $solo_home );
    my $solo_files = Developer::Dashboard::FileRegistry->new( paths => $solo_paths );
    my $solo_store = Developer::Dashboard::IndicatorStore->new( paths => $solo_paths );
    my $solo_prompt = Developer::Dashboard::Prompt->new(
        paths => $solo_paths, indicators => $solo_store, files => $solo_files );
    $solo_store->set_indicator( 'agree837',
        status => 'ok', label => 'AgreeStale', managed_by_collector => 1,
        updated_at => time() - 3600 );
    my ($parts) = $solo_prompt->_indicator_parts( color => 1 );
    my ($rec) = $solo_store->list_indicators;
    my ($item) = $solo_store->page_header_items( indicators => [$rec] );
    ok( defined $parts && $parts =~ /\e\[33m/ && $item && $item->{state} eq 'stale',
        '837 agreement: the record the prompt renders in its stale colour is the record the header presents as stale' )
      or diag 'prompt part ' . ( defined $parts ? $parts : 'undef' )
      . ' header state ' . ( $item ? $item->{state} : 'undef' );
}

# ------------------------------------------------------------------
# Agreement at the boundary and under a moved definition
# (Sana's attack fault 1, 2 Jan 2027): the header must take
# its verdict from is_stale itself, not from a copy of its
# rule - a copy with a doubled threshold presents a
# 400-second-old stale record green while passing cells
# staged only deep inside and deep outside the window.
# ------------------------------------------------------------------
{
    my $rec  = stage( 'edgeout837',
        status => 'ok', managed_by_collector => 1, updated_at => $now - 400 );
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale',
        '837 boundary: an ok indicator just outside the freshness window (400 seconds) presents the stale state in the header' )
      or diag "state $item->{state}";
}
{
    my $rec = stage( 'movedef837',
        status => 'ok', managed_by_collector => 1, updated_at => $now - 200 );
    ok( !$store->is_stale($rec),
        '837 definition-move premise: a 200-second-old ok indicator is fresh under the standing definition' );
    my $item;
    {
        local *Developer::Dashboard::IndicatorStore::is_stale = sub {
            my ( $self, $item, %opts ) = @_;
            return if ref($item) ne 'HASH';
            return 1 if $item->{stale};
            my $max_age = defined $opts{max_age} ? $opts{max_age} : 120;
            return if !$item->{updated_at};
            return ( time - $item->{updated_at} ) > $max_age ? 1 : 0;
        };
        my $verdict = $store->is_stale($rec);
        $item = header_item($rec);
        ok( $verdict && $item->{state} eq 'stale',
            '837 definition-move: with is_stale redefined in-process to a 120-second window, the header verdict follows the redefined definition - a header carrying its own copy of the rule cannot' )
          or diag "state $item->{state}";
    }
}

# The icon gets the same two treatments (Sana's delta
# attack fault 1, 2 Jan 2027): a hybrid header taking its
# state from is_stale and its icon from its own copied age
# rule passed 19 of 19, because the boundary and
# definition-move cells judged state only. One definition
# for the whole stale presentation, state and icon alike.
{
    my $rec  = stage( 'edgeicon837',
        status => 'ok', managed_by_collector => 1, updated_at => $now - 400 );
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $GREEN,
        '837 boundary: the icon of a just-stale ok indicator (400 seconds) is the stale presentation, not the green circle' )
      or diag "icon $item->{status}";
}
{
    my $rec = stage( 'moveicon837',
        status => 'ok', managed_by_collector => 1, updated_at => $now - 200 );
    my $item;
    {
        local *Developer::Dashboard::IndicatorStore::is_stale = sub {
            my ( $self, $item, %opts ) = @_;
            return if ref($item) ne 'HASH';
            return 1 if $item->{stale};
            my $max_age = defined $opts{max_age} ? $opts{max_age} : 120;
            return if !$item->{updated_at};
            return ( time - $item->{updated_at} ) > $max_age ? 1 : 0;
        };
        my $verdict = $store->is_stale($rec);
        $item = header_item($rec);
        ok( $verdict && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $GREEN,
            '837 definition-move: with is_stale redefined in-process, the header icon follows the redefined definition beside the state - an icon carrying its own copied rule stays green and reds' )
          or diag "icon $item->{status}";
    }
}

# The same two treatments on a non-ok road (Sana's delta
# attack round 2 fault 1, 2 Jan 2027): the icon cells
# staged the ok road only, so a per-state split - icon
# from is_stale for ok, a copied age rule for error,
# running and missing - passed whole. One non-ok road
# staged at both treatments closes the class; the error
# road is the one the ticket's own stale cells stand on.
{
    my $rec  = stage( 'edgeerr837',
        status => 'error', managed_by_collector => 1, updated_at => $now - 400 );
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $RED,
        '837 boundary: the icon of a just-stale error indicator (400 seconds) follows the definition beside the state, not the fresh red' )
      or diag "icon $item->{status} state $item->{state}";
}
{
    my $rec = stage( 'moveerr837',
        status => 'error', managed_by_collector => 1, updated_at => $now - 200 );
    my $item;
    {
        local *Developer::Dashboard::IndicatorStore::is_stale = sub {
            my ( $self, $item, %opts ) = @_;
            return if ref($item) ne 'HASH';
            return 1 if $item->{stale};
            my $max_age = defined $opts{max_age} ? $opts{max_age} : 120;
            return if !$item->{updated_at};
            return ( time - $item->{updated_at} ) > $max_age ? 1 : 0;
        };
        my $verdict = $store->is_stale($rec);
        $item = header_item($rec);
        ok( $verdict && $item->{state} eq 'stale'
              && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $RED,
            '837 definition-move: with is_stale redefined in-process, the error icon follows the redefined definition beside the state - an icon split by status keeps its copied rule here and reds' )
          or diag "icon $item->{status} state $item->{state}";
    }
}

# The class closes (Sana's delta attack round 3, 2 Jan
# 2027): the treatments stood on the ok and error roads
# only, and the same per-state split survived whole on
# the running and missing roads. Every status is_stale
# covers now carries its icon judged under both
# treatments - boundary and moved definition - so no
# copy in any per-state shape can follow.
{
    my $rec  = stage( 'edgerun837',
        status => 'running', managed_by_collector => 1, updated_at => $now - 400 );
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $ORANGE,
        '837 boundary: the icon of a just-stale running indicator (400 seconds) follows the definition beside the state, not the fresh orange' )
      or diag "icon $item->{status} state $item->{state}";
}
{
    my $rec = stage( 'moverun837',
        status => 'running', managed_by_collector => 1, updated_at => $now - 200 );
    my $item;
    {
        local *Developer::Dashboard::IndicatorStore::is_stale = sub {
            my ( $self, $item, %opts ) = @_;
            return if ref($item) ne 'HASH';
            return 1 if $item->{stale};
            my $max_age = defined $opts{max_age} ? $opts{max_age} : 120;
            return if !$item->{updated_at};
            return ( time - $item->{updated_at} ) > $max_age ? 1 : 0;
        };
        my $verdict = $store->is_stale($rec);
        $item = header_item($rec);
        ok( $verdict && $item->{state} eq 'stale'
              && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $ORANGE,
            '837 definition-move: with is_stale redefined in-process, the running icon follows the redefined definition beside the state - a copy keyed to this road keeps its own rule here and reds' )
          or diag "icon $item->{status} state $item->{state}";
    }
}

{
    my $rec  = stage( 'edgemiss837',
        status => 'missing', managed_by_collector => 1, updated_at => $now - 400 );
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $SIREN,
        '837 boundary: the icon of a just-stale missing indicator (400 seconds) follows the definition beside the state, not the fresh siren' )
      or diag "icon $item->{status} state $item->{state}";
}
{
    my $rec = stage( 'movemiss837',
        status => 'missing', managed_by_collector => 1, updated_at => $now - 200 );
    my $item;
    {
        local *Developer::Dashboard::IndicatorStore::is_stale = sub {
            my ( $self, $item, %opts ) = @_;
            return if ref($item) ne 'HASH';
            return 1 if $item->{stale};
            my $max_age = defined $opts{max_age} ? $opts{max_age} : 120;
            return if !$item->{updated_at};
            return ( time - $item->{updated_at} ) > $max_age ? 1 : 0;
        };
        my $verdict = $store->is_stale($rec);
        $item = header_item($rec);
        ok( $verdict && $item->{state} eq 'stale'
              && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $SIREN,
            '837 definition-move: with is_stale redefined in-process, the missing icon follows the redefined definition beside the state - a copy keyed to this road keeps its own rule here and reds' )
          or diag "icon $item->{status} state $item->{state}";
    }
}

{
    my $rec  = stage( 'edgeman837',
        status => 'ok', managed_by_collector => 0, updated_at => $now - 400 );
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $CHECK,
        '837 boundary: the icon of a just-stale manual indicator (400 seconds) follows the definition beside the state, not the fresh green' )
      or diag "icon $item->{status} state $item->{state}";
}
{
    my $rec = stage( 'moveman837',
        status => 'ok', managed_by_collector => 0, updated_at => $now - 200 );
    my $item;
    {
        local *Developer::Dashboard::IndicatorStore::is_stale = sub {
            my ( $self, $item, %opts ) = @_;
            return if ref($item) ne 'HASH';
            return 1 if $item->{stale};
            my $max_age = defined $opts{max_age} ? $opts{max_age} : 120;
            return if !$item->{updated_at};
            return ( time - $item->{updated_at} ) > $max_age ? 1 : 0;
        };
        my $verdict = $store->is_stale($rec);
        $item = header_item($rec);
        ok( $verdict && $item->{state} eq 'stale'
              && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $CHECK,
            '837 definition-move: with is_stale redefined in-process, the manual icon follows the redefined definition beside the state - a copy keyed to this road keeps its own rule here and reds' )
          or diag "icon $item->{status} state $item->{state}";
    }
}

# The flag axis (Sana's delta attack round 4, fault 2):
# every icon cell above stages age-based staleness, and
# is_stale's flag leg is half its definition. A record
# made stale by mark_stale alone, timestamp fresh, owes
# the stale icon beside its stale state.
{
    $store->set_indicator( 'flagicon837',
        status => 'ok', label => 'flagicon837',
        managed_by_collector => 1, updated_at => $now );
    $store->mark_stale('flagicon837');
    my ($rec) = grep { $_->{name} eq 'flagicon837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $GREEN,
        '837 flag axis: a flag-stale record with a fresh timestamp presents the stale icon beside its stale state, not the fresh green - an icon rule that drops the flag leg reds here' )
      or diag "icon $item->{status} state $item->{state}";
}

# The crossing (Sana's delta attack round 5): the flag
# axis was pinned on a collector record and the manual
# road on age - an icon rule dropping the flag leg for
# manual records only passed whole. A flag-stale manual
# record carries the stale icon too.
{
    $store->set_indicator( 'flagman837',
        status => 'ok', label => 'flagman837',
        managed_by_collector => 0, updated_at => $now );
    $store->mark_stale('flagman837');
    my ($rec) = grep { $_->{name} eq 'flagman837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $CHECK,
        '837 crossing: a flag-stale manual record with a fresh timestamp presents the stale icon beside its stale state, not the fresh check mark - an icon rule dropping the flag leg on the manual road reds here' )
      or diag "icon $item->{status} state $item->{state}";
}

# The flag axis crosses every road (Sana's delta
# attack round 6): the flag icon stood pinned on the
# collector ok road and the manual road; an icon rule
# dropping the flag leg on the error, running or
# missing road passed whole. One flag icon cell per
# remaining road.
{
    $store->set_indicator( 'flagerr837',
        status => 'error', label => 'flagerr837',
        managed_by_collector => 1, updated_at => $now );
    $store->mark_stale('flagerr837');
    my ($rec) = grep { $_->{name} eq 'flagerr837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $RED,
        '837 flag axis on the error road: a flag-stale record with a fresh timestamp presents the stale icon beside its stale state, not the fresh red - an icon rule dropping the flag leg on this road reds here' )
      or diag "icon $item->{status} state $item->{state}";
}

{
    $store->set_indicator( 'flagrun837',
        status => 'running', label => 'flagrun837',
        managed_by_collector => 1, updated_at => $now );
    $store->mark_stale('flagrun837');
    my ($rec) = grep { $_->{name} eq 'flagrun837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $ORANGE,
        '837 flag axis on the running road: a flag-stale record with a fresh timestamp presents the stale icon beside its stale state, not the fresh orange - an icon rule dropping the flag leg on this road reds here' )
      or diag "icon $item->{status} state $item->{state}";
}

{
    $store->set_indicator( 'flagmiss837',
        status => 'missing', label => 'flagmiss837',
        managed_by_collector => 1, updated_at => $now );
    $store->mark_stale('flagmiss837');
    my ($rec) = grep { $_->{name} eq 'flagmiss837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $SIREN,
        '837 flag axis on the missing road: a flag-stale record with a fresh timestamp presents the stale icon beside its stale state, not the fresh siren - an icon rule dropping the flag leg on this road reds here' )
      or diag "icon $item->{status} state $item->{state}";
}

# The two legs together (Sana's delta attack round 7):
# every cell so far stages the flag alone or age alone,
# so a combination-blind verdict - one that stands down
# exactly when a record carries the flag AND an old
# timestamp - passed whole. One combined cell per road,
# a mark_stale record with an old timestamp, state and
# icon judged beside the conjoined verdict.
{
    $store->set_indicator( 'bothok837',
        status => 'ok', label => 'bothok837',
        managed_by_collector => 1, updated_at => $now - 3600 );
    $store->mark_stale('bothok837');
    my ($rec) = grep { $_->{name} eq 'bothok837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $GREEN,
        '837 both legs on the ok road: a record stale by the flag and by age together presents the stale state and icon, not the fresh green - a combination-blind verdict that stands down when both legs hold reds here' )
      or diag "icon $item->{status} state $item->{state}";
}

{
    $store->set_indicator( 'botherr837',
        status => 'error', label => 'botherr837',
        managed_by_collector => 1, updated_at => $now - 3600 );
    $store->mark_stale('botherr837');
    my ($rec) = grep { $_->{name} eq 'botherr837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $RED,
        '837 both legs on the error road: a record stale by the flag and by age together presents the stale state and icon, not the fresh red - a combination-blind verdict that stands down when both legs hold reds here' )
      or diag "icon $item->{status} state $item->{state}";
}

{
    $store->set_indicator( 'bothrun837',
        status => 'running', label => 'bothrun837',
        managed_by_collector => 1, updated_at => $now - 3600 );
    $store->mark_stale('bothrun837');
    my ($rec) = grep { $_->{name} eq 'bothrun837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $ORANGE,
        '837 both legs on the running road: a record stale by the flag and by age together presents the stale state and icon, not the fresh orange - a combination-blind verdict that stands down when both legs hold reds here' )
      or diag "icon $item->{status} state $item->{state}";
}

{
    $store->set_indicator( 'bothmiss837',
        status => 'missing', label => 'bothmiss837',
        managed_by_collector => 1, updated_at => $now - 3600 );
    $store->mark_stale('bothmiss837');
    my ($rec) = grep { $_->{name} eq 'bothmiss837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $SIREN,
        '837 both legs on the missing road: a record stale by the flag and by age together presents the stale state and icon, not the fresh siren - a combination-blind verdict that stands down when both legs hold reds here' )
      or diag "icon $item->{status} state $item->{state}";
}

{
    $store->set_indicator( 'bothman837',
        status => 'ok', label => 'bothman837',
        managed_by_collector => 0, updated_at => $now - 3600 );
    $store->mark_stale('bothman837');
    my ($rec) = grep { $_->{name} eq 'bothman837' } $store->list_indicators;
    my $item = header_item($rec);
    ok( $store->is_stale($rec) && $item->{state} eq 'stale'
          && defined $item->{status} && $item->{status} ne '' && $item->{status} ne $CHECK,
        '837 both legs on the manual road: a record stale by the flag and by age together presents the stale state and icon, not the fresh check mark - a combination-blind verdict that stands down when both legs hold reds here' )
      or diag "icon $item->{status} state $item->{state}";
}

# ------------------------------------------------------------------
# Requirement 2: rendering stale changes nothing stored.
# ------------------------------------------------------------------
{
    my ($before) = grep { $_->{name} eq 'staleok837' } $store->list_indicators;
    $store->page_header_items( indicators => [$before] );
    my ($after) = grep { $_->{name} eq 'staleok837' } $store->list_indicators;
    ok( $after->{status} eq 'ok' && $after->{updated_at} == $before->{updated_at}
          && !$after->{stale},
        '837: building the header item leaves the stored record exactly as it stood (status, updated_at, no stale flag written)' )
      or diag "after status $after->{status}";
}

done_testing();

__END__

=head1 NAME

t/1314-issue837-stale-header.t - stale indicator freshness in the browser page header for issue 837

=head1 PURPOSE

Pins Ryan's ruling on issue 837: the browser page header
applies the same IndicatorStore freshness policy the prompt
uses, presents a stale record with a distinct stale state
instead of its fresh status icon for every status the policy
covers, carries the record's updated_at in the header item,
and never changes the stored record by rendering it.

=head1 WHY IT EXISTS

On master the header path derived its icon from the stored
status alone, so a collector whose last successful update
was an hour old still rendered green in the browser header
while the prompt rendered the same record stale. These pins
keep the two surfaces in agreement.

=head1 WHEN TO USE

Run it whenever the indicator store, the page-header item
building, or the prompt indicator rendering changes.

=head1 HOW TO USE

  prove -lv t/1314-issue837-stale-header.t

=head1 WHAT USES IT

The repository test suite, through C<prove -lr t>.

=head1 EXAMPLES

Run it together with the neighbouring indicator contracts:

  prove -lv t/1314-issue837-stale-header.t

=cut
