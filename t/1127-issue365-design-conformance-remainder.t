# Issue 365 pins: the remaining design-conformance differences
# in the Editor Workspace rail, layout and guidance panel.
#
# The issue 349 conformance harness reads 25 pre-existing
# differences between the built page and Ada's specification;
# issue 350 left them standing deliberately, and the tester's
# investigation at master 4fd9c3a8 confirmed all 25 still stand.
# This ticket carries 23 of them - the served-page construction
# group and the ruled Play divergence stay on issue 349 - and
# these pins are their TDD floor. Each pin judges what the
# harness judges, from the served page and its stylesheet, so
# the pins and the harness cannot drift apart: the harness
# remains the acceptance judge beside this file.
#
# The 23, in the ticket's four requirements: at 900px and
# under, the rail and the guidance panel stack into the single
# column instead of being hidden (2); the rail entries are
# links displayed as blocks, the rail declares border-box,
# every entry carries margin-bottom 3px, and the entry name's
# font stack reads as the design declares it (18); the
# workspace declares min-height 640px (1); the guidance
# panel's check box and alert box stand at line-height 1.5,
# judged as the effective value the elements carry (2).

use File::Spec;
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

# Stylesheet rules as [selector, {prop => value}] pairs.
sub _rules {
    my ($css) = @_;
    my @rules;
    while ( $css =~ /([^{}]+)\{([^{}]*)\}/gs ) {
        my ( $selector, $body ) = ( $1, $2 );
        $selector =~ s/^\s+|\s+$//g;
        my %decl;
        for my $pair ( split /;/, $body ) {
            $decl{$1} = $2 if $pair =~ /^\s*([a-z-]+)\s*:\s*(.*?)\s*$/;
        }
        push @rules, [ $selector, \%decl ];
    }
    return \@rules;
}

# The declarations of every rule whose selector list names the
# given class selector exactly, merged in source order.
sub _decl_for {
    my ( $rules, $class ) = @_;
    my %merged;
    for my $rule (@$rules) {
        my @selectors = map { my $s = $_; $s =~ s/^\s+|\s+$//g; $s } split /,/, $rule->[0];
        next unless grep { $_ eq $class } @selectors;
        $merged{$_} = $rule->[1]{$_} for keys %{ $rule->[1] };
    }
    return \%merged;
}

my ( $status, $page_html ) = _get('/');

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
my ($css) = $page_html =~ /<style[^>]*>(.*?)<\/style>/s;
$css = defined $css ? $css : '';

# The 900px media block, brace-matched out of the sheet.
my $media_css = '';
if ( $css =~ /\@media\s*\(\s*max-width:\s*900px\s*\)\s*\{/ ) {
    my $start = $-[0];
    my $depth = 0;
    my $i     = index( $css, '{', $start );
    my $from  = $i;
    while ( $i < length $css ) {
        my $ch = substr( $css, $i, 1 );
        $depth++ if $ch eq '{';
        $depth-- if $ch eq '}';
        last if $depth == 0;
        $i++;
    }
    $media_css = substr( $css, $from + 1, $i - $from - 1 );
}
my $top_rules   = _rules($css);
my $media_rules = _rules($media_css);

# Requirement 1: narrow-width stacking.
my $media_ws = _decl_for( $media_rules, '.editor-workspace' );
ok( ( $media_ws->{'grid-template-columns'} // '' ) =~ /1fr/,
    'at 900px the workspace takes the single-column template' );
my $media_rail = _decl_for( $media_rules, '.editor-rail' );
isnt( $media_rail->{display} // '', 'none',
    'at 900px the rail is not hidden - it stacks in the single column' );
my $media_guide = _decl_for( $media_rules, '.editor-guide' );
isnt( $media_guide->{display} // '', 'none',
    'at 900px the guidance panel is not hidden - it stacks in the single column' );

# Requirement 2: rail construction and entry styling.
my ($rail_html) = $page_html =~ /(<nav class="editor-rail".*?<\/nav>)/s;
$rail_html = defined $rail_html ? $rail_html : '';
my %entry_tag;
while ( $rail_html =~ /<(a|li|div|span)\b[^>]*class="[^"]*editor-rail-entry[^"]*"[^>]*>(.*?)<\/\1>/gs ) {
    my ( $tag, $inner ) = ( $1, $2 );
    $entry_tag{$1} = $tag if $inner =~ /editor-rail-name">\s*([A-Z0-9]+)\s*</;
}
my @names = qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1);
ok( ( grep { ( $entry_tag{$_} // '' ) eq 'a' } @names ) == 8,
    'every rail entry is built as a link, as the design carries it' );
my $entry_decl = _decl_for( $top_rules, '.editor-rail-entry' );
is( $entry_decl->{display} // '', 'block',
    'the rail entries are displayed as blocks' );
my $rail_decl = _decl_for( $top_rules, '.editor-rail' );
is( $rail_decl->{'box-sizing'} // '', 'border-box',
    'the rail declares box-sizing: border-box' );
my $margin_bottom = $entry_decl->{'margin-bottom'};
if ( !defined $margin_bottom && defined $entry_decl->{margin} ) {
    my @parts = split /\s+/, $entry_decl->{margin};
    $margin_bottom = @parts == 1 ? $parts[0] : @parts == 2 ? $parts[0] : $parts[2];
}
is( $margin_bottom // '', '3px',
    'every rail entry carries margin-bottom 3px' );
my $name_decl = _decl_for( $top_rules, '.editor-rail-name' );
my $family = $name_decl->{'font-family'};
if ( !defined $family && defined $name_decl->{font} ) {
    $family = $1 if $name_decl->{font} =~ /^[0-9.]+(?:px|em|rem|%)\s+(?:[0-9.]+\s+)?(.+)$/;
}
$family = defined $family ? $family : '';
$family =~ s/["']//g;
$family =~ s/\s+/ /g;
is( lc $family, 'consolas, monospace',
    'the entry name font stack reads as the design declares it' );

# Requirement 3: the workspace min-height.
my $ws_decl = _decl_for( $top_rules, '.editor-workspace' );
is( $ws_decl->{'min-height'} // '', '640px',
    'the workspace declares min-height 640px' );

# Requirement 4: the panel boxes' effective line-height - the
# element's own declaration where it stands, else the panel's.
my $guide_decl = _decl_for( $top_rules, '.editor-guide' );
for my $box ( [ 'check', '.editor-guide-check' ], [ 'alert', '.editor-guide-alert' ] ) {
    my $decl = _decl_for( $top_rules, $box->[1] );
    my $lh = $decl->{'line-height'} // $guide_decl->{'line-height'} // '';
    is( $lh, '1.5', "the guidance panel's $box->[0] box stands at line-height 1.5" );
}

done_testing();

__END__

=head1 NAME

t/1127-issue365-design-conformance-remainder.t - pins for the Editor Workspace design-conformance remainder

=head1 PURPOSE

Pin the 23 design-conformance differences issue 365 carries:
the narrow-width stacking of the rail and guidance panel, the
rail's construction and entry styling, the workspace
min-height, and the guidance panel boxes' line-height - each
judged from the served page and its stylesheet, as the issue
349 conformance harness judges them.

=head1 WHY IT EXISTS

Issue 350 brought the Editor Workspace to the chosen design
region by region and left the harness's finer readings
standing deliberately. Without pins in the suite, those 23
readings live only in the harness's own branch; this file
holds them in the standing suite, in the same terms the
harness reads, so the correction lands test-first and the
readings cannot silently return.

=head1 WHEN TO USE

Run this file when the editor stylesheet's rail, layout,
guidance panel or narrow-width rules change, or when the
Editor Workspace markup for the rail changes. It stands
beside t/1106, t/1107 and t/1126 in the suite.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1127-issue365-design-conformance-remainder.t

The file boots the web application against a fixture home,
serves the blank editor, and asserts against the served
page's markup and stylesheet.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/. The issue
365 verification and the issue 349 harness readings cite its
results.

=head1 EXAMPLES

A stylesheet whose 900px media block hides the rail fails the
stacking pins; one that stacks the regions passes them. A
rail entry built as a list item fails the entry pin; a link
displayed as a block passes it. A guidance check box whose
effective line-height is the panel's 1.55 fails its pin; one
standing at 1.5 passes.

=cut
