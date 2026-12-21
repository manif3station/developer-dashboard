# Issue 372 pins: the HTML rail purpose line leads with its purpose.
#
# The HTML entry in the Editor Workspace left rail reads
# "Not on this page yet - the visible page content": its first
# half repeats the missing chip beside it, and the section's
# purpose arrives as an afterthought. Every other missing
# section's line is purpose-first since issue 370, so this is
# the last purpose line that restates its section's state.
# The ticket, ruled by Ryan on 14 Dec 2026, gives the line as
# "The visible page content." - with the full stop, as the
# after mock carries it and as the shipped purpose-line family
# from issue 370 reads. These pins hold the served rail to
# that exact line, to no purpose line restating its state in
# whole or in part, to the HTML state staying in its chip,
# and to the section order, the chips and every neighbouring
# purpose line standing unchanged.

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

# Fixture hygiene, as t/1131 carries it: an inherited bookmarks
# directory or runtime layer would stand in for the temporary
# home's page store, and a saved index there would turn the blank
# editor into a redirect. The setup deletes both variables; these
# pins keep the deletions load-bearing wherever they are inherited.
ok( !exists $ENV{DEVELOPER_DASHBOARD_BOOKMARKS},
    'the fixture environment carries no inherited bookmarks directory' );
ok( !exists $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS},
    'the fixture environment carries no inherited runtime layers' );

my ( $status, $html ) = _get('/');
is( $status, 200, 'the blank editor serves at the root route' );

my ($rail) = $html =~ /(<nav class="editor-rail".*?<\/nav>)/s;
$rail = defined $rail ? $rail : '';

# Each rail entry in served order: name, chip and purpose line.
my @order;
my %chip;
my %purpose;
while ( $rail =~ /<a class="editor-rail-entry[^"]*"[^>]*>(.*?)<\/a>/gs ) {
    my $entry = $1;
    next unless $entry =~ /editor-rail-name">\s*([A-Z0-9]+)\s*<\/span>\s*<span class="editor-rail-state[^"]*">(.*?)<\/span><span class="editor-rail-purpose">(.*?)<\/span>/s;
    push @order, $1;
    $chip{$1}    = $2;
    $purpose{$1} = $3;
}

# The guard: the pins below judge what this parse found, so
# the parse itself is pinned complete and in order first.
is( join( ' ', @order ),
    'TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1',
    'the rail parse reads all eight sections in page order' );

is( $purpose{HTML} // '', 'The visible page content.',
    'HTML\'s purpose line reads exactly: The visible page content.' );

my @restating = grep { ( $purpose{$_} // '' ) =~ /\ANot on this page yet/ }
  sort keys %purpose;
is( scalar(@restating), 0,
    'no rail purpose line restates its section\'s state, in whole or in part' );

is( $chip{HTML} // '', 'missing',
    'HTML\'s state stays where it belongs, in its chip: missing' );

is( join( ' ', map { $chip{$_} // '' } @order ),
    'present missing missing missing missing present and empty missing missing',
    'every section\'s chip stands unchanged' );

is( $purpose{ICON} // '', 'An icon for the page - click to add it, Tab never creates it',
    'ICON\'s purpose line stands at the issue 687 click wording' );
is( $purpose{HEAD} // '',
    'Browser and search settings - click to add it, Tab never creates it',
    'HEAD\'s purpose line stands at the issue 598 click wording' );
is( $purpose{BOOKMARK} // '', 'The name this page is saved under.',
    'BOOKMARK\'s purpose line stands at the issue 807 wording' );
is( $purpose{NOTE} // '', 'A note kept with the page.',
    'NOTE\'s purpose line stands unchanged' );
is( $purpose{STASH} // '', 'Already on this page, empty',
    'STASH\'s purpose line stands unchanged' );
is( $purpose{CODE1} // '', 'First code block, then CODE2, CODE3, CODE4 upward',
    'CODE1\'s purpose line stands unchanged' );
like( $purpose{TITLE} // '', qr/\AAlready on this page: /,
    'TITLE\'s present line stands unchanged in shape' );

done_testing();

__END__

=head1 NAME

t/1135-issue372-html-purpose-line.t - pins for the HTML rail purpose line leading with its purpose

=head1 PURPOSE

Pin that the Editor Workspace rail's purpose line for HTML
reads exactly "The visible page content.", that no rail
purpose line restates its section's state in whole or in
part, that HTML's state stays in its chip, and that the
section order, the chips and the neighbouring purpose lines
stand unchanged.

=head1 WHY IT EXISTS

The HTML line read "Not on this page yet - the visible page
content", repeating the missing chip in its first half and
arriving at the purpose second. It was the last purpose line
still restating a state after issue 370 made the other
missing sections purpose-first. Without a pin, a later change
to the state-line builder could return HTML to a state-first
line, or move a neighbouring line or chip, with no test
naming it; the conformance specification is updated in the
same change, and this file holds the page side of it.

=head1 WHEN TO USE

Run this file when the rail's state-line builder, the rail
markup or the conformance specification's rail descriptions
change.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1135-issue372-html-purpose-line.t

The file boots the web application against a fixture home,
serves the blank editor, and asserts against the served
rail's entries, chips and purpose lines.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/. The issue
372 verification cites its results beside the conformance
harness.

=head1 EXAMPLES

A builder that returns the old state-first line for HTML
fails the HTML pin and the no-restatement pin; one that
carries the ruled line passes them, and any change to a
neighbouring line, a chip or the section order fails its
standing pin.

=cut
