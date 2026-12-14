# Issue 369 pins: HEAD's missing chip takes the standard style.
#
# In the Editor Workspace rail, every missing section's chip
# wears the standard style except HEAD's: the rail builder
# adds an alert class to HEAD's chip when HEAD is missing, and
# that class's rule is bright red - the only red element on
# the page, reading as a fault against an absent, optional
# section. The colour came from the proposal mock and stood
# in the conformance specification as an explicit exception.
# The approved after mock from the design loop's second pass
# (design/issue369/after.html) wears HEAD's chip exactly like
# the other missing sections', and these pins hold the shipped
# page to it: no alert class anywhere in the rail, every
# missing chip carrying one identical class, and the word
# still the state word.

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
# The same hygiene for the runtime layers (issue 394, on the
# PR 397 evidence): a layer's saved dashboards/index stands in
# the page lookup path, so an inherited layer turns the blank
# editor into the same redirect. The setup deletes this
# variable too.
ok( !exists $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS},
    'the fixture environment carries no inherited runtime layers' );

is( $status, 200, 'the blank editor serves at the root route' );

my ($rail) = $html =~ /(<nav class="editor-rail".*?<\/nav>)/s;
$rail = defined $rail ? $rail : '';

# Each rail entry's chip: name -> [class, word].
my %chip;
while ( $rail =~ /<a class="editor-rail-entry[^"]*"[^>]*>(.*?)<\/a>/gs ) {
    my $entry = $1;
    next unless $entry =~ /editor-rail-name">\s*([A-Z0-9]+)\s*<\/span>\s*<span class="([^"]*)">\s*([^<]*?)\s*<\/span>/;
    $chip{$1} = [ $2, $3 ];
}

# The guard: the class pins below judge what this parse
# found, so the parse itself is pinned complete first - all
# eight sections read with their chips, or the file fails
# here rather than passing on a partial read.
is( join( ' ', sort keys %chip ),
    'BOOKMARK CODE1 HEAD HTML ICON NOTE STASH TITLE',
    'the chip parse reads all eight sections with their chips' );

ok( $rail !~ /editor-rail-state-alert/,
    'no chip in the rail carries the alert class' );
my @missing = grep { ( $chip{$_}[1] // '' ) eq 'missing' } sort keys %chip;
is( scalar(@missing), 6, 'six sections stand missing on the blank page' );
my %classes = map { $chip{$_}[0] => 1 } @missing;
is( scalar( keys %classes ), 1,
    'every missing chip carries one identical class - HEAD presents like the rest' );
is( ( $chip{HEAD}[0] // '' ), ( $chip{ICON}[0] // 'none' ),
    'HEAD\'s chip class is the standard chip class, the same as ICON\'s' );
is( ( $chip{HEAD}[1] // '' ), 'missing',
    'HEAD\'s chip word is still the state word: missing' );

# The standard style itself stands in the sheet, so the class
# the chips share is the quiet one.
my ($css) = $html =~ /<style[^>]*>(.*?)<\/style>/s;
$css = defined $css ? $css : '';
my ($state_rule) = $css =~ /(\.editor-rail-state\s*\{[^}]*\})/s;
ok( defined $state_rule && $state_rule =~ /background:\s*#31465c/i,
    'the standard chip style stands in the stylesheet' );

done_testing();

__END__

=head1 NAME

t/1129-issue369-head-chip-standard-style.t - pins for HEAD's missing chip taking the standard style

=head1 PURPOSE

Pin that every missing section's chip in the Editor Workspace
rail presents identically: no alert class anywhere in the
rail, one shared chip class across all six missing sections,
HEAD's chip in the standard class with the state word
"missing", and the standard chip style standing in the
stylesheet.

=head1 WHY IT EXISTS

HEAD's chip alone wore alert red, carried in from the
proposal mock and specified as an exception, so an absent
optional section read as a fault on an otherwise quiet page.
Without a pin, a special case in the rail builder could
return with any later change and no test would name it; the
conformance specification's exception is removed in the same
change, and this file holds the page side of it.

=head1 WHEN TO USE

Run this file when the rail builder's entry or chip markup
changes, or when the rail stylesheet's chip rules change.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1129-issue369-head-chip-standard-style.t

The file boots the web application against a fixture home,
serves the blank editor, and asserts against the served
rail's markup and the stylesheet.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/. The issue
369 verification cites its results beside the conformance
harness.

=head1 EXAMPLES

A rail builder that adds an alert class to HEAD's chip fails
the first and third pins; one that builds every missing chip
from the standard class passes them. A chip word changed
away from the state word fails the word pin even in the
standard class.

=cut
