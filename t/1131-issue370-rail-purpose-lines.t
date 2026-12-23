# Issue 370 pins: three rail purpose lines teach their sections.
#
# The purpose lines for ICON, BOOKMARK and NOTE in the Editor
# Workspace rail read "Not on this page yet" - the bare
# fall-through in the rail's state-line builder - which only
# repeats what their missing chips already say. These three
# sections exist only in the rail, so the line is the only
# teacher they have. The ticket gives each a purpose line of
# its own, carried as named cases beside HEAD, HTML and CODE1,
# with the fall-through untouched and every other line as it
# stands. These pins hold the served rail to the three lines,
# to no purpose line merely restating its section's state,
# and to the neighbouring lines standing unchanged.

use strict;
use warnings;

use File::Temp qw(tempdir);
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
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

my ( $status, $html ) = _get('/');

# The fixture's own hygiene (issue 394): an inherited bookmarks
# directory would stand in for the temporary home's page store,
# and a saved index there would turn the blank editor into a
# redirect. The setup deletes the variable; this pin keeps the
# deletion load-bearing wherever the variable is inherited.
ok( !exists $ENV{DEVELOPER_DASHBOARD_BOOKMARKS},
    'the fixture environment carries no inherited bookmarks directory' );
# The same hygiene for the runtime layers (PR 397): a layer's
# saved dashboards/index stands in the page lookup path, so an
# inherited layer turns the blank editor into the same
# redirect. The setup deletes this variable too.
ok( !exists $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS},
    'the fixture environment carries no inherited runtime layers' );

is( $status, 200, 'the blank editor serves at the root route' );

my ($rail) = $html =~ /(<nav class="editor-rail".*?<\/nav>)/s;
$rail = defined $rail ? $rail : '';

# Each rail entry's purpose line: name -> line.
my %purpose;
while ( $rail =~ /<a class="editor-rail-entry[^"]*"[^>]*>(.*?)<\/a>/gs ) {
    my $entry = $1;
    next unless $entry =~ /editor-rail-name">\s*([A-Z0-9]+)\s*<\/span>.*?editor-rail-purpose">(.*?)<\/span>/s;
    $purpose{$1} = $2;
}

# The guard: the line pins below judge what this parse found,
# so the parse itself is pinned complete first.
is( join( ' ', sort keys %purpose ),
    'BOOKMARK CODE1 HEAD HTML ICON NOTE STASH TITLE',
    'the purpose parse reads all eight sections with their lines' );

is( $purpose{ICON} // '', 'An icon for the page - click to add it, Tab never creates it',
    'ICON\'s purpose line is the issue 687 click wording' );
is( $purpose{BOOKMARK} // '', 'The name this page is saved under.',
    'BOOKMARK\'s purpose line teaches the section, issue 807: The name this page is saved under.' );
is( $purpose{NOTE} // '', 'A note kept with the page.',
    'NOTE\'s purpose line teaches the section: A note kept with the page.' );

my @restating = grep { ( $purpose{$_} // '' ) eq 'Not on this page yet' }
  sort keys %purpose;
is( scalar(@restating), 0,
    'no rail purpose line merely restates its section\'s state' );

is( $purpose{HEAD} // '',
    'Browser and search settings - click to add it, Tab never creates it',
    'HEAD\'s purpose line stands unchanged' );
is( $purpose{HTML} // '', 'The visible page content.',
    'HTML\'s purpose line reads as ruled on issue 372' );
is( $purpose{CODE1} // '', 'First code block, then CODE2, CODE3, CODE4 upward',
    'CODE1\'s purpose line stands unchanged' );
is( $purpose{STASH} // '', 'Already on this page, empty',
    'STASH\'s purpose line stands unchanged' );

done_testing();

__END__

=head1 NAME

t/1131-issue370-rail-purpose-lines.t - pins for the three rail purpose lines that teach their sections

=head1 PURPOSE

Pin that the Editor Workspace rail's purpose lines for ICON,
BOOKMARK and NOTE read as the ticket specifies them, that no
rail purpose line merely restates its section's state, and
that the neighbouring purpose lines stand unchanged.

=head1 WHY IT EXISTS

The three lines read the state-line builder's bare
fall-through, "Not on this page yet", which repeats the
missing chip and teaches nothing about sections a new user
meets only in the rail. Without a pin, a later change to the
builder could return any of the three to the fall-through,
or move a neighbouring line, with no test naming it; the
conformance specification is updated in the same change, and
this file holds the page side of it.

=head1 WHEN TO USE

Run this file when the rail's state-line builder or the rail
markup changes.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1131-issue370-rail-purpose-lines.t

The file boots the web application against a fixture home,
serves the blank editor, and asserts against the served
rail's purpose lines.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/. The issue
370 verification cites its results beside the conformance
harness.

=head1 EXAMPLES

A builder that returns the fall-through for NOTE fails the
NOTE pin and the no-restatement pin; one that carries the
three named cases beside HEAD, HTML and CODE1 passes them,
and any change to a neighbouring line fails its standing pin.

=cut
