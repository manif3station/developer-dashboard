use strict;
use warnings;

use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/../lib";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete @ENV{ grep { /^DEVELOPER_DASHBOARD_/ } keys %ENV };
chdir $home or die "chdir $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $app   = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);

my $response = $app->handle(
    path        => '/',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1' },
);
is( $response->[0], 200, 'the editor page is served' );
my $html = $response->[2];
if ( ref($html) eq 'HASH' && ref( $html->{stream} ) eq 'CODE' ) {
    my $body = '';
    $html->{stream}->( sub { $body .= $_[0] if defined $_[0] } );
    $html = $body;
}
ok( defined $html && !ref $html, 'the editor response body is available' );

my ($css) = $html =~ m{<style>(.*?)</style>}s;
ok( defined $css, 'the served editor stylesheet is available' );
like( $css // '', qr/\.editor-topbar\s*\{[^}]*position:\s*sticky\s*;[^}]*top:\s*0\s*;[^}]*z-index:\s*20\s*;/s,
    'the unchanged editor top bar sticks at the top above editor content' );
like( $css // '', qr/\.instruction-block-editor\s*\{[^}]*scroll-margin-top:\s*calc\(var\(--editor-topbar-height\)\s*\+\s*8px\)\s*;/s,
    'focused instruction fields leave room below the measured sticky bar' );
like( $css // '', qr/\.editor-title-area\s*\{[^}]*scroll-margin-top:\s*calc\(var\(--editor-topbar-height\)\s*\+\s*8px\)\s*;/s,
    'the focused title field leaves room below the measured sticky bar' );
like( $css // '', qr/\.editor-title-input\s*\{[^}]*scroll-margin-top:\s*calc\(var\(--editor-topbar-height\)\s*\+\s*8px\)\s*;/s,
    'the focused single-line title leaves room below the measured sticky bar' );
like( $css // '', qr/--editor-topbar-height:\s*59px\s*;/,
    'desktop rail and focus offsets use the measured top-bar height' );
like( $css // '', qr/--editor-topbar-height:\s*90px\s*;/,
    'phone focus offset uses the measured phone top-bar height' );
like( $css // '', qr/\@media\s*\(min-width:\s*901px\)\s*\{[^}]*\.editor-rail\s*\{[^}]*position:\s*sticky\s*;[^}]*top:\s*var\(--editor-topbar-height\)\s*;[^}]*max-height:\s*calc\(100vh\s*-\s*var\(--editor-topbar-height\)\)\s*;[^}]*overflow-y:\s*auto\s*;/s,
    'desktop rail sticks below the bar and scrolls within the remaining viewport' );
unlike( $css // '', qr/\@media\s*\(max-width:\s*900px\)[^{]*\{[^}]*\.editor-rail[^}]*position:\s*sticky/s,
    'phone rail keeps its existing non-sticky layout' );
like( $css // '', qr/\@media\s+print\s*\{[^}]*\.editor-topbar\s*\{[^}]*position:\s*static\s*;/s,
    'printing keeps the top bar in normal document flow' );
like( $css // '', qr/\.editor-rail\s*\{[^}]*position:\s*static\s*;[^}]*max-height:\s*none\s*;[^}]*overflow:\s*visible\s*;/s,
    'printing keeps the rail in normal flow without its viewport scroll box' );

done_testing();

__END__

=head1 NAME

1291-issue743-sticky-editor.t - pin sticky editor chrome and rail layout

=head1 PURPOSE

This test exercises the editor page served by the dashboard and checks the
responsive sticky behaviour requested for issue 743. It exists to keep the
Play and Save page bar available while a long editor page scrolls, and to
keep the desktop page-sections rail independently reachable below that bar.

=head1 WHEN TO USE

Run this test when changing the editor top bar, page-sections rail, editor
focus scrolling, or the inline stylesheet that renders those controls. It is
scoped to the served editor page and does not replace browser
proof of the long-rail, keyboard, touch, short-page, and phone cases.

=head1 HOW TO USE

Run the test from the project root with C<prove -lv t/1291-issue743-sticky-editor.t>.
The test builds a temporary dashboard home, requests the root editor page,
and inspects the CSS and script actually returned by the application.

=head1 EXAMPLES

Run only this ticket's pin:

  prove -lv t/1291-issue743-sticky-editor.t

Run it with the repository's built library paths when a local build is
present:

  prove -Ilib -Iblib/lib -Iblib/arch -lv t/1291-issue743-sticky-editor.t

=head1 RUNTIME RELATIONSHIPS

The test constructs L<Developer::Dashboard::Web::App> with temporary path,
file, page, configuration, authentication, and session stores. The root
editor route supplies the stylesheet being pinned. The test does
not mutate stored pages, invoke save or play actions, or contact remote
services.

=cut
