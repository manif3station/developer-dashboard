#!/usr/bin/env perl

use strict;
use warnings;

use Cwd qw(getcwd);
use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';

use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Web::App;

my $original_cwd = getcwd();
local $ENV{HOME} = tempdir( CLEANUP => 1 );
chdir $ENV{HOME} or die "Unable to chdir to $ENV{HOME}: $!";

my $paths = Developer::Dashboard::PathRegistry->new( home => $ENV{HOME} );
my $store = Developer::Dashboard::PageStore->new( paths => $paths );
my $user_content = join "\n",
  '<header id="user-header">User heading</header>',
  '<nav id="user-nav"><a href="/kept">User navigation</a></nav>',
  '<nav class="dashboard-nav-items" id="user-nav-collision"><a href="/also-kept">User navigation with product class</a></nav>',
  '<div id="bridge-disconnected" data-user-content="yes">User-authored connection text</div>',
  '<main id="user-main" style="box-shadow: 0 4px 8px #456">User main</main>',
  '<div id="user-shadow" style="box-shadow: 0 4px 8px #123">User card</div>';
my $nav_page = Developer::Dashboard::PageDocument->new(
    id     => 'nav/print-navigation.tt',
    title  => 'Print navigation',
    layout => { body => '<a id="product-nav-link" href="/reports">Reports</a>' },
    meta   => {},
);
$store->save_page($nav_page);
my $page = Developer::Dashboard::PageDocument->new(
    id     => 'print-probe',
    title  => 'Print probe',
    layout => { body => $user_content },
    meta   => {},
);
$store->save_page($page);

my $app = Developer::Dashboard::Web::App->new(
    auth     => bless( {}, 'Local::AuthStub' ),
    pages    => $store,
    sessions => bless( {}, 'Local::SessionsStub' ),
    config   => {},
);

my $render = $app->handle(
    path        => '/app/print-probe',
    method      => 'GET',
    headers     => { host => '127.0.0.1' },
    remote_addr => '127.0.0.1',
);
is( $render->[0], 200, 'saved rendered-page route responds successfully' );
my $html = $render->[2] // '';
like( $html, qr{<header id="user-header">User heading</header>}, 'user header is present in rendered content' );
like( $html, qr{<nav id="user-nav">.*?User navigation.*?</nav>}s, 'user navigation is present in rendered content' );
like( $html, qr{<nav class="dashboard-nav-items" id="user-nav-collision">.*?User navigation with product class.*?</nav>}s, 'user navigation reusing the product class is present in rendered content' );
like( $html, qr{<div id="bridge-disconnected" data-user-content="yes">User-authored connection text</div>}, 'user-authored connection text that reuses the product id remains in rendered content' );
like( $html, qr{<main id="user-main" style="box-shadow: 0 4px 8px #456">User main</main>}, 'user main element and its shadow are present in rendered content' );
like( $html, qr{<div id="user-shadow" style="box-shadow: 0 4px 8px #123">User card</div>}, 'user shadowed content is present in rendered content' );
like( $html, qr{id="bridge-disconnected"[^>]*data-dd-print-owned="live-update-notice"[^>]*role="status"[^>]*hidden}, 'product live-update notice carries its ownership marker and accessible hidden status' );
like( $html, qr{<section class="dashboard-nav-items"[^>]*data-dd-print-owned="navigation">.*?product-nav-link.*?</section>}s, 'product navigation carries its ownership marker' );

my $runtime_page = Developer::Dashboard::PageDocument->new(
    id     => 'runtime-print-probe',
    title  => 'Runtime print probe',
    layout => { body => '<p>Runtime output control</p>' },
    meta   => {
        runtime_outputs => [
            '<nav class="dashboard-nav-items" id="code-nav-collision">CODE navigation remains printable</nav>',
            '<div id="bridge-disconnected" data-user-code="yes">CODE connection text remains printable</div>',
        ],
    },
);
my $runtime_html = $runtime_page->render_html(
    nav_html   => '<section class="dashboard-nav-items" data-dd-print-owned="navigation"><a id="runtime-product-nav-link">Product navigation</a></section>',
    chrome_html => '<div id="bridge-disconnected" data-dd-print-owned="live-update-notice">Product connection notice</div>',
);
like( $runtime_html, qr{</section>\s*<nav class="dashboard-nav-items" id="code-nav-collision">CODE navigation remains printable</nav>}s, 'CODE navigation output remains a direct main child without the product ownership marker' );
like( $runtime_html, qr{<div id="bridge-disconnected" data-user-code="yes">CODE connection text remains printable</div>}, 'CODE output that reuses the product notice id remains authored content' );

my @styles = $html =~ m{<style\b[^>]*>(.*?)</style>}sg;
is( scalar @styles, 1, 'rendered page has one product stylesheet to judge' );
my $css = $styles[0] // '';
my ($print_block) = $css =~ /(\@media\s+print\s*\{[^\n]*\})/;
ok( defined $print_block, 'served rendered-page CSS contains one single-line print block' );
like(
    $print_block // '',
    qr/\A\@media\s+print\s*\{\s*body\s*\{\s*background\s*:\s*#fff\s*!important\s*;\s*font-size\s*:\s*16px\s*!important\s*;\s*\}\.dd-top-chrome\s*\{\s*display\s*:\s*none\s*!important\s*;\s*\}body\s*>\s*main\s*>\s*\[data-dd-print-owned\s*=\s*"navigation"\]\s*\{\s*display\s*:\s*none\s*!important\s*;\s*\}body\s*>\s*main\s*>\s*\[data-dd-print-owned\s*=\s*"live-update-notice"\]\s*\{\s*display\s*:\s*none\s*!important\s*;\s*\}body\s*>\s*main\s*\{\s*margin\s*:\s*69px\s+auto\s*!important\s*;\s*max-width\s*:\s*684px\s*!important\s*;\s*padding\s*:\s*28px\s*!important\s*;\s*box-shadow\s*:\s*none\s*!important\s*;\s*\}\s*\}\z/s,
    'print rules whiten the product body, hide only product chrome, and remove only the product card shadow',
);
like(
    $print_block // '',
    qr/body\s*>\s*main\s*>\s*\[data-dd-print-owned\s*=\s*"navigation"\]\s*\{\s*display\s*:\s*none\s*!important\s*;\s*\}/,
    'print rules hide only ownership-marked product navigation and preserve body and CODE output',
);
like(
    $print_block // '',
    qr/body\s*>\s*main\s*>\s*\[data-dd-print-owned\s*=\s*"live-update-notice"\]\s*\{\s*display\s*:\s*none\s*!important\s*;\s*\}/,
    'print rules hide only the ownership-marked product live-update notice',
);
like(
    $css,
    qr/\@page\s*\{\s*size\s*:\s*letter\s*;\s*margin\s*:\s*0\s*;\s*\}/i,
    'rendered-page print output uses an un-margined Letter sheet',
);
like(
    $print_block // '',
    qr/\bbody\s*\{[^}]*\bfont-size\s*:\s*16px\s*!important\s*;/i,
    'print typography starts at 16 CSS pixels for the 110-DPI Letter layout',
);
like(
    $print_block // '',
    qr/body\s*>\s*main\s*\{[^}]*\bmargin\s*:\s*69px\s+auto\s*!important\s*;[^}]*\bmax-width\s*:\s*684px\s*!important\s*;[^}]*\bpadding\s*:\s*28px\s*!important\s*;/i,
    'print card geometry matches the measured Letter reference',
);
unlike( $print_block // '', qr/(?:^|[,\s{])(?:header|nav|\*)\s*\{/s,
    'print rules do not hide or restyle user header, navigation, or all elements',
);
unlike( $print_block // '', qr{(?:height|min-height|max-height|overflow)\s*:}i,
    'print rules do not clip long page content',
);

my $edit = $app->handle(
    path        => '/app/print-probe/edit',
    method      => 'GET',
    headers     => { host => '127.0.0.1' },
    remote_addr => '127.0.0.1',
);
is( $edit->[0], 200, 'editor route remains available as the route control' );
my $editor_html = $edit->[2] // '';
unlike( $editor_html, qr/\Q$print_block\E/i, 'editor route does not receive the rendered-page print block' );
unlike( $editor_html, qr/\@page\s*\{[^}]*\bsize\s*:\s*letter\b/i, 'editor route does not receive rendered-page Letter sizing' );
unlike( $editor_html, qr/\.dd-top-chrome\s*\{\s*display\s*:\s*none\s*!important/i, 'editor route does not receive the rendered-page chrome hide rule' );
unlike( $editor_html, qr/\[data-dd-print-owned\s*=\s*"navigation"\]\s*\{\s*display\s*:\s*none\s*!important/i, 'editor route does not receive the rendered-page navigation hide rule' );
unlike( $editor_html, qr/\[data-dd-print-owned\s*=\s*"live-update-notice"\]\s*\{\s*display\s*:\s*none\s*!important/i, 'editor route does not receive the rendered-page connection notice hide rule' );

chdir $original_cwd or die "Unable to return to $original_cwd: $!";
done_testing();

package Local::AuthStub;
sub trust_tier { return 'admin' }
sub helper_users_enabled { return 1 }

package Local::SessionsStub;

__END__

=head1 NAME

t/1269-issue742-rendered-print.t - scoped print styling for rendered pages

=head1 PURPOSE

Pins the print CSS served on a saved rendered page. It requires an un-margined
Letter page, the measured print typography and card geometry, a white product
page background, hidden dashboard chrome, product navigation, and the
live-update disconnect notice, and no product card shadow, while retaining
user header, navigation, and shadowed content. It also checks that the editor
route does not receive the rendered-page print block.

=head1 WHY IT EXISTS

Rendered dashboard pages previously printed their screen chrome, connection
warning, gradient, and card shadow. A generic header, navigation, or universal
selector would also remove or restyle content authored by the user, so this
test requires product-owned selectors only. Product navigation and the
connection notice carry explicit ownership markers. The test covers authored
navigation from both body HTML and direct CODE output, plus user content that
reuses the connection notice ID.

=head1 WHEN TO USE

Use this test when changing the shared rendered-page stylesheet, page chrome,
or the boundary between product styling and user-authored HTML.

=head1 HOW TO USE

From the CODE checkout, run:

  prove -j 10 -lv t/1269-issue742-rendered-print.t

=head1 WHAT USES IT

The issue 742 TDD cycle and the repository's Perl test harness use this file
to guard rendered-page print styling and the editor route boundary.

=head1 EXAMPLES

The test fails if the print block is absent, if marked product navigation or
its connection warning remain visible, if unmarked user or CODE output with
colliding class/ID values is targeted, if it hides generic C<header> or C<nav>
elements, if it resets a user-authored nested C<main> shadow, if it applies a
universal shadow reset, if it clips long content, or if the editor route
receives the rendered-page print block, Letter page sizing, or any of its
product-specific chrome, navigation, and connection-notice hide rules.

=cut
