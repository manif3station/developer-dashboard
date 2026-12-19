use strict;
use warnings;

# Issue 510 pins: the guidance panel claims a purpose line
# only for the sections that carry one.
#
# The panel closed "How Tab works" with "Every section in the
# list on the left carries its own purpose line, so you can
# see what each one is for before you add it." Present sections
# carry no purpose line: on the fresh page TITLE and STASH say
# "Already on this page", and on an existing page seven of nine
# rail entries say only that, with only the missing entries
# carrying purposes (design autopilot pass 15, at master
# 3f0a1b81). The after design's sentence, in both views, is
# "Each section that is not on this page yet carries its own
# purpose line in the section list, so you can see what it
# is for before you add it."
#
# These pins judge more than the string: in each view the claim
# is held true against the rail itself - every missing entry
# carries a purpose that is neither the present line nor the
# bare state restatement, and every present entry reads
# "Already on this page" - so the sentence cannot go stale in
# either direction without a red here. The shipped guide
# carried the same overclaim and is judged too. HTML's missing
# wording itself is issue 372's ground and is not pinned here;
# only that a purpose stands beyond the bare state.

use FindBin qw($Bin);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => $store,
    sessions => $sessions,
);

sub _drain {
    my ($body) = @_;
    return $body if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

sub _get {
    my ($path) = @_;
    my $r = $app->handle(
        path        => $path,
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1' },
    );
    return ( $r->[0], _drain( $r->[2] ) );
}

# The rail as served: one [name, state, purpose] triple per
# entry, in served order. The parse is judged complete by the
# entry count before any entry is judged, so a markup change
# reds the premise rather than passing the cells vacuously.
sub _rail {
    my ($html) = @_;
    my ($rail) = $html =~ /(<nav class="editor-rail".*?<\/nav>)/s;
    return () if !defined $rail;
    my @entries;
    while (
        $rail =~ /<span class="editor-rail-name">(\w+)<\/span> <span class="editor-rail-state">([^<]+)<\/span><span class="editor-rail-purpose">([^<]*)<\/span>/g
      )
    {
        push @entries, [ $1, $2, $3 ];
    }
    return @entries;
}

# The How Tab works closing paragraph: the last paragraph of
# that section, whole, so the sentence is judged where the
# design stands it and not merely somewhere on the page.
# Issue 672 repin: How saving works stands after How Tab
# works as the guide's final section (t/1222), so the purpose
# line is no longer the aside's last paragraph; it is judged
# as its own section's close instead, intent unweakened - a
# moved, reworded or dropped sentence still reds here.
sub _guide_close {
    my ($html) = @_;
    my ($guide) = $html =~ /<aside class="editor-guide">(.*?)<\/aside>/s;
    return undef if !defined $guide;
    my ($tab) = $guide =~ /<h3>How Tab works<\/h3>(.*?)(?:<h3>|\z)/s;
    return undef if !defined $tab;
    my @paras = $tab =~ /<p[^>]*>(.*?)<\/p>/gs;
    return @paras ? $paras[-1] : undef;
}

my $new_sentence =
    'Each section that is not on this page yet carries a '
  . 'purpose line in the section list; long runs of code blocks '
  . 'share one.';
my $old_sentence =
    'Every section in the list on the left carries its own purpose '
  . 'line, so you can see what each one is for before you add it.';

# Fixture: the saved page at the pass 15 state - seven blocks
# present, ICON and HEAD not created yet - beside the fresh
# editor at the root route.
my $doc = Developer::Dashboard::PageDocument->new(
    id          => 'workspacepage',
    title       => 'Workspace Page',
    description => 'A note body',
    layout      => { body => '<p>body</p>' },
    state       => { project => 'demo' },
    meta        => { codes => [
        { id => 'CODE1', body => 'print 1' },
        { id => 'CODE2', body => 'print 2' },
    ] },
);
$store->save_page($doc);

ok( !exists $ENV{DEVELOPER_DASHBOARD_BOOKMARKS},
    'the fixture environment carries no inherited bookmarks directory' );
ok( !exists $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS},
    'the fixture environment carries no inherited runtime layers' );

my @views = (
    {
        name            => 'fresh',
        path            => '/',
        heading         => '<h2>Getting started</h2>',
        entries         => 8,
        present         => [qw(TITLE STASH)],
        missing         => [qw(ICON HEAD BOOKMARK NOTE HTML CODE1)],
    },
    {
        name            => 'existing',
        path            => '/app/workspacepage/edit',
        heading         => '<h2>This page</h2>',
        entries         => 9,
        present         => [qw(TITLE BOOKMARK NOTE STASH HTML CODE1 CODE2)],
        missing         => [qw(ICON HEAD)],
    },
);

for my $view (@views) {
    my ( $status, $html ) = _get( $view->{path} );
    is( $status, 200, "$view->{name}: the editor serves" );
    ok( index( $html, $view->{heading} ) >= 0,
        "$view->{name}: premise, the guidance heading is this view's own" );

    my @rail = _rail($html);
    is( scalar @rail, $view->{entries},
        "$view->{name}: premise, the rail parse is complete" );
    my @present = map { $_->[0] } grep { $_->[1] ne 'missing' } @rail;
    my @missing = map { $_->[0] } grep { $_->[1] eq 'missing' } @rail;
    is_deeply( \@present, $view->{present},
        "$view->{name}: premise, the present sections are the staged ones" );
    is_deeply( \@missing, $view->{missing},
        "$view->{name}: premise, the missing sections are the staged ones" );

    is( _guide_close($html), $new_sentence,
        "$view->{name}: How Tab works closes with the after design sentence, word for word" );
    ok( index( $html, $old_sentence ) < 0,
        "$view->{name}: the overclaim stands nowhere on the page" );

    # The claim true against the rail itself, both directions.
    my @missing_without_purpose =
      map { "$_->[0]: $_->[2]" }
      grep {
             $_->[1] eq 'missing'
          && ( $_->[2] eq ''
            || $_->[2] =~ /\AAlready on this page/
            || $_->[2] eq 'Not on this page yet' )
      } @rail;
    is_deeply( \@missing_without_purpose, [],
        "$view->{name}: every section not on this page yet carries a purpose line" );
    my @present_with_purpose =
      map { "$_->[0]: $_->[2]" }
      grep { $_->[1] ne 'missing' && $_->[2] !~ /\AAlready on this page/ } @rail;
    is_deeply( \@present_with_purpose, [],
        "$view->{name}: every present section says only that it is already on this page" );
}

# The shipped guide carried the same overclaim ("every section
# in the rail carries its own purpose line"). It is judged on
# whitespace-normalised text, the pod being wrapped prose: the
# overclaim gone, and the corrected claim standing in its
# place, so deleting the guidance cannot pass either.
{
    my $pod_path = File::Spec->catfile( $Bin, '..', 'lib', 'Developer',
        'Dashboard', 'Guide', 'Pages.pod' );
    open my $fh, '<', $pod_path or die "read $pod_path: $!";
    my $pod = do { local $/; <$fh> };
    close $fh;
    $pod =~ s/\s+/ /g;
    ok( index( $pod, 'every section in the rail carries its own purpose line' ) < 0,
        'guide: the overclaim stands nowhere in Pages.pod' );
    ok( index( $pod, 'not on this page yet carries a purpose line' ) >= 0,
        'guide: the corrected claim stands in its place' );
}

done_testing();

__END__

=head1 NAME

t/1164-issue510-guidance-purpose-line.t - pins the guidance panel purpose line claim in both editor views (issue 510)

=head1 PURPOSE

Pin that the Editor Workspace guidance panel claims a purpose
line only for the sections that carry one. In the fresh view
and on an existing page the panel closes "How Tab works" with
the design autopilot pass 15 after sentence - "Each section
that is not on this page yet carries its own purpose line in
the list on the left, so you can see what it is for before you
add it." - the earlier "Every section" overclaim stands
nowhere on either page or in the shipped guide, and the claim
is held true against the rail itself in both directions.

=head1 WHY IT EXISTS

Pass 15 found the overclaim at master 3f0a1b81: present
sections say only "Already on this page", so on an existing
page seven of nine rail entries carried no purpose while the
panel promised one for every section. The sentence came from
issue 393, whose pass removed a wider example-or-placeholder
promise and left this one standing. t/1128 pinned the string
on the fresh view only; this file stages both views and judges
the rail, so the wording cannot go stale against the page in
either direction without a red.

=head1 WHEN TO USE

Run it whenever the guidance panel, the rail state lines or
the guide's editor passage change, and in the branch proof for
issue 510 and its follow-ups.

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch t/1164-issue510-guidance-purpose-line.t

The file serves the editor in process on a temporary home; it
needs no network, no Jenkins and no browser.

=head1 WHAT USES IT

The issue 510 branch proof and the standing suite. Issue 372
owns HTML's missing wording itself; this file pins only that a
purpose stands beyond the bare state, so 372's change passes
here untouched.

=head1 EXAMPLES

A rail change that gave a present section a purpose line, or
dropped a missing section's purpose to the bare state, reds
the matching direction cell by name, and the guidance sentence
must be re-ruled with it.

=cut
