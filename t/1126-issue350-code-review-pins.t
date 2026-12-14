# Issue 350 pins: the corrections accepted from the code
# review of PR 364 (CodeRabbit findings 4904592810 and
# 4904592818 and the Tab-seed Minor, adjudicated by Ryan,
# 13 Dec 2026).
#
# The first: the editor stylesheet lowers the block editor's
# minimum height to 48px in the shared rule Felix's change
# touched, but a later standalone rule for the same selector
# sets 220px, and under equal specificity the later rule wins -
# so an empty block editor (the empty STASH block is the
# standing case) still renders at the tall height instead of
# the content height the Proposal 1 design shows. The pin reads
# the served sheet as the browser's cascade does: the effective
# minimum height is the last one the sheet declares for the
# selector.
#
# The second: the TITLE block's body stands in a single-line
# input, which is right for ordinary titles, but the builder
# assigns the whole body to that input's value, and an input's
# value cannot hold a newline - a page whose TITLE body runs
# over two lines is folded at load and saved back folded. The
# pin holds the load path to the adjudicated shape: a body
# containing a newline is told apart from an ordinary one-line
# body inside the block builder's TITLE branch and given a
# field that can hold it, while the single-line input stays
# for ordinary titles.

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

# The stylesheet's rules as [selector, body] pairs, in source
# order - the order the cascade reads them in.
sub _rules {
    my ($style) = @_;
    my @rules;
    while ( $style =~ /([^{}]+)\{([^{}]*)\}/gs ) {
        push @rules, [ $1, $2 ];
    }
    return \@rules;
}

my ( $fresh_status, $fresh ) = _get('/');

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

is( $fresh_status, 200, 'the blank editor serves at the root route' );
my ($style) = $fresh =~ /<style[^>]*>(.*?)<\/style>/s;
my $rules = _rules( defined $style ? $style : '' );

# Pin one: the block editor's effective minimum height. Every
# min-height the sheet declares for the block editor selector,
# in source order; the last one is the one the browser applies.
my @min_heights;
for my $rule (@$rules) {
    my ( $selector, $body ) = @$rule;
    next unless $selector =~ /\.instruction-block-editor\b/;
    next unless $body =~ /\bmin-height\s*:\s*([0-9]+)px/;
    push @min_heights, $1;
}
ok( scalar @min_heights >= 1,
    'the sheet declares a minimum height for the block editor' );
is( $min_heights[-1], '48',
    'the effective minimum height of the block editor is the lowered 48px, not the later 220px rule' );

# Pin two: a two-line TITLE body and the load path. The fixture
# page's title itself runs over two lines, so the source the
# store saves for it carries a TITLE body over two lines.
my $doc = Developer::Dashboard::PageDocument->new(
    id          => 'twolinetitle',
    title       => "First line of the title\nSecond line of the title",
    description => 'A page whose TITLE body runs over two lines',
    layout      => { body => '<p>body</p>' },
    state       => { project => 'demo' },
    meta        => {},
);
$store->save_page($doc);
my ( $page_status, $page ) = _get('/app/twolinetitle/edit');
is( $page_status, 200, 'the two-line TITLE page opens in the editor' );
ok( index( $page, "TITLE: First line of the title\nSecond line of the title" ) >= 0,
    'the editor page carries the two-line TITLE body intact in its source' );

# The block builder's TITLE branch: the text from its condition
# to the early return that ends it.
my $branch = '';
if ( $fresh =~ /(if\s*\(\s*directive\s*===\s*'TITLE'\s*\).*?return wrapper;)/s ) {
    $branch = $1;
}
ok( $branch ne '', 'the block builder carries a TITLE branch' );
like( $branch, qr/\\n/,
    'the TITLE branch tells a body containing a newline apart from an ordinary one-line body' );
ok( $branch =~ /createElement\(\s*'textarea'\s*\)/ || $branch =~ /instruction-block-editor/,
    'the TITLE branch gives a multi-line body a field that can hold it' );
like( $branch, qr/editor-title-input/,
    'the single-line input stays in the TITLE branch for ordinary titles' );

# The composition side of the round trip: when the page is
# composed back into source, the block text reader must read
# the multi-line TITLE field back, or the body the load path
# preserved is dropped at save. (Added under the PR 364
# review, 13 Dec 2026: the pin's verdict is the round trip,
# and the composition half was untested.)
my $reader = '';
if ( $fresh =~ /(function ddBlockText\(block\).*?)\nfunction /s ) {
    $reader = $1;
}
ok( $reader =~ /querySelector\(\s*'\.editor-title-area'\s*\)/ && $reader =~ /return\s+area\.value/,
    'the block text reader reads the multi-line TITLE field back when composing the page' );

# Pin three: Tab seeding after a TITLE block whose body runs
# over two lines, the second line directive-shaped. The seed
# scanner builds its context from the composed text before the
# current block; if it ranges over every line, it takes the
# TITLE body's second line as the context directive and Tab
# falls back to the unlabelled seed instead of seeding
# BOOKMARK:. The context must be built from block first lines
# only - the first-line directive of each block. (The
# Tab-seed Minor, accepted on a DOM run, 13 Dec 2026.)
my $shaped_doc = Developer::Dashboard::PageDocument->new(
    id          => 'directiveshapedtitle',
    title       => "First line of the title\nAppendix: a directive-shaped second line",
    description => 'A page whose TITLE body has a directive-shaped second line',
    layout      => { body => '<p>body</p>' },
    state       => { project => 'demo' },
    meta        => {},
);
$store->save_page($shaped_doc);
my ( $shaped_status, $shaped_page ) = _get('/app/directiveshapedtitle/edit');
is( $shaped_status, 200, 'the directive-shaped TITLE page opens in the editor' );
ok( index( $shaped_page, "TITLE: First line of the title\nAppendix: a directive-shaped second line" ) >= 0,
    'the editor page carries the directive-shaped second line intact in its source' );
# The seed builder alone, judged sharply (sharpened under the
# PR 364 review, 13 Dec 2026): the loose form of this pin -
# a first-line extraction anywhere in the seed path - went
# green on a partial fix that built fullText from first lines
# while the before-context still carried block bodies. The
# sharp form follows the actual variable: the texts the
# before-context is sliced from must be the first-line-mapped
# ones, and no full-text block derivation may stand in the
# builder. Named limitation, recorded on the ticket: this is
# still a source judgement - the suite has no DOM harness to
# execute the seed builder, so the behavioural check stands
# as a known gap beside it.
my $seed_fn = '';
$seed_fn = $1 if $fresh =~ /(function ddNextBlockSeed\(.*?)\nfunction /s;
my ($context_var) = $seed_fn =~ /textBefore\s*=\s*([A-Za-z_\$][A-Za-z0-9_\$]*)\.slice\(/;
my $context_derivation = '';
if ( defined $context_var
    && $seed_fn =~ /\b\Q$context_var\E\s*=\s*blocks\.map\(function\(block\)\s*\{\s*return\s+(.*?);\s*\}\)/s )
{
    $context_derivation = $1;
}
ok( $context_derivation =~ /ddBlockText\(block\)/ && $context_derivation =~ /split\('\\n'\)\[0\]/,
    'the seed before-context is sliced from the first-line-mapped block texts' );
my @derivations = $seed_fn =~ /blocks\.map\(function\(block\)\s*\{\s*return\s+(.*?);\s*\}\)/gs;
my @full_text = grep { $_ !~ /split\('\\n'\)\[0\]/ } @derivations;
ok( @derivations >= 1 && @full_text == 0,
    'no full-text block derivation stands in the seed builder to feed the context' );

done_testing();

__END__

=head1 NAME

t/1125-issue350-code-review-pins.t - pins for the two corrections accepted from the PR 364 code review

=head1 PURPOSE

Pin the behaviours the PR 364 code review found wanting and
the team lead accepted: the block editor's effective minimum
height under the stylesheet cascade, the editor load path's
treatment of a TITLE body that runs over two lines, and the
Tab seed context's use of block first lines only.

=head1 WHY IT EXISTS

Issue 350's restyle lowered the block editor's minimum height in
one rule while a later rule for the same selector quietly kept
the old height, and it put the TITLE body in a single-line input
that folds any second line at load. Both defects survived the
region-by-region verification because each reads correctly in
isolation; these pins hold the composed behaviour - the cascade
as applied, and the round trip of a real two-line title.

=head1 WHEN TO USE

Run this file when the editor stylesheet's block-editor rules
change, when the block builder's TITLE branch changes, or when
either accepted correction is revisited. It is part of the
standing suite beside t/1106 and t/1107.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1125-issue350-code-review-pins.t

The file boots the web application against a fixture home,
serves the blank editor and a saved page whose TITLE body runs
over two lines, and asserts against the served page itself.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/. The issue
350 verification and the PR 364 review chain cite its results.

=head1 EXAMPLES

A stylesheet that lowers the later standalone block-editor rule
to 48px passes the first pin; one that leaves any later rule
above 48px fails it. A block builder whose TITLE branch tests
the body for a newline and builds a multi-line field on that
path passes the second pin; one that assigns every TITLE body
to the single-line input fails it.

=cut
