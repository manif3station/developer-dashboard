# Issue 624 pins: the editor wording tells the truth twice over.
#
# Two small wording faults, bundled (Ada passes 25 and 26).
# First, the "How Tab works" ordered list ends with a bare
# CODE2, but Tab seeds CODE3 upward: the panel that explains
# Tab implies a ceiling the code does not have, while the rail
# and the CODE1 card already say upward. The last item reads
# "CODE2, then CODE3 upward", in both views - the list is one
# literal in one function, but each view is proven on its own
# heading first, so neither view can pass on the other's page.
# Second, a present single-line TITLE says "Present - first
# line labels the block", yet it renders as an input with the
# directive prefix stripped: no label line exists to point at.
# A filled single-line TITLE reads "Present - the title of the
# page" and an empty one "Present - empty, the title of the
# page". Multi-line TITLE, which keeps its textarea and its
# visible first line, and every other block stand unchanged.
#
# Single-line means what the widget choice already means: the
# trimmed block body carries no newline. So trailing blank
# lines and a title standing on the line after the directive
# are single-line, a blank line between two title lines is
# not, and the directive is read the way the page reads it -
# case-insensitively, anchored at the start of the first line,
# so TITLE2, TITLE.foo, a leading space and a missing colon
# are not TITLE. The state function sees text, not the widget,
# so a multi-line TITLE edited down to one line takes the
# single-line wording in the same pass that re-reads its text;
# Ada's pack does not name that edge, and the ticket's one
# conditional in the state function implies it.
#
# The state functions are lifted from the page as served, not
# from the module beside it, and the call site is driven too:
# ddCreateEditorBlock builds the block, its head and its input
# listener over a minimal document, so a correct state function
# that nothing calls, or a head written some other way, still
# goes red. One stated limit: the assembled page is not rendered
# here - the conformance specification moves in the same change,
# so the rendered conformance gate holds it to both strings
# wherever its script-executing read is staged.

use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Spec;
use File::Temp qw(tempdir);
use JSON::XS ();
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

my $ROOT = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

my $LAST_ITEM   = 'CODE2, then CODE3 upward';
my @TAB_ITEMS   = (qw(TITLE BOOKMARK NOTE STASH HTML CODE1), $LAST_ITEM);
my $TITLE_FULL  = 'Present - the title of the page';
my $TITLE_EMPTY = 'Present - empty, the title of the page';
my $FIRST_LINE  = 'Present - first line labels the block';
my $EMPTY_FIRST = 'Present - empty, first line labels the block';

sub slurp {
    my ($path) = @_;
    open( my $fh, '<', $path ) or die "read $path: $!";
    local $/;
    my $text = <$fh>;
    close($fh);
    return defined $text ? $text : '';
}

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

# The Tab list of one view, judged only inside the ordered list
# that stands in that view's guidance panel after its How Tab
# works heading. The rail, the cards and any comment also name
# CODE blocks upward, so nothing outside the extracted list may
# satisfy these pins, and the view is proven by its own headings
# before its list is read.
sub _pin_tab_list {
    my ( $view, $status, $html, $h1, $h2 ) = @_;
    is( $status, 200, "$view: the editor serves" );
    my ($got_h1) = $html =~ /<h1>(.*?)<\/h1>/s;
    is( $got_h1 // '', $h1, "$view: the page heading proves the view" );

    my ($guide) = $html =~ /(<aside class="editor-guide">.*?<\/aside>)/s;
    $guide = defined $guide ? $guide : '';
    my ($got_h2) = $guide =~ /<h2>(.*?)<\/h2>/s;
    is( $got_h2 // '', $h2, "$view: the guidance heading proves the view" );

    my ($ol) = $guide =~ /<h3>How Tab works<\/h3>.*?<ol class="editor-guide-tab">(.*?)<\/ol>/s;
    ok( defined $ol, "$view: the How Tab works ordered list stands in the panel" );
    $ol = defined $ol ? $ol : '';
    my @items = $ol =~ /<li>(.*?)<\/li>/gs;
    s/<[^>]+>//g for @items;

    is( scalar(@items), 7, "$view: the Tab sequence carries seven items" );
    is_deeply( \@items, \@TAB_ITEMS,
        "$view: the whole Tab sequence, item for item, ending CODE2, then CODE3 upward" );
    is( scalar( grep { $_ eq 'CODE2' } @items ), 0,
        "$view: no bare CODE2 item implies a ceiling" );
    return;
}

# ----------------------------------------------------------------
# Group A: the Tab sequence, both views, server-side.
# ----------------------------------------------------------------
my ( $status, $html ) = _get('/');
_pin_tab_list(
    'fresh page', $status, $html,
    'Start your first page - here is what you actually have',
    'Getting started',
);

my $page = Developer::Dashboard::PageDocument->new(
    id          => 'wordingpage',
    title       => 'Wording Page',
    description => 'A note body',
    layout      => { body => '<p>body</p>' },
    state       => { project => 'demo' },
    meta        => { codes => [
        { id => 'CODE1', body => 'print 1' },
        { id => 'CODE2', body => 'print 2' },
    ] },
);
$store->save_page($page);

my ( $status_b, $html_b ) = _get('/app/wordingpage/edit');
_pin_tab_list(
    'existing page', $status_b, $html_b,
    'Editing this page',
    'This page',
);

# ----------------------------------------------------------------
# Group B: the state text the page runs, lifted as it ships.
# ----------------------------------------------------------------
my @cases = (
    # Single-line TITLE, the new wording.
    [ "TITLE: My Page",            $TITLE_FULL,  'a filled single-line TITLE is the title of the page' ],
    [ "TITLE:",                    $TITLE_EMPTY, 'an empty TITLE seed is empty, the title of the page' ],
    [ "TITLE: ",                   $TITLE_EMPTY, 'the emptied TITLE input, prefix and space, is empty, the title of the page' ],
    [ "TITLE: My Page\n\n  \n",    $TITLE_FULL,  'trailing blank lines leave a TITLE single-line' ],
    [ "TITLE:\nMy Page\n",         $TITLE_FULL,  'a title on the line after the directive is single-line' ],
    [ "title: My Page",            $TITLE_FULL,  'a lowercase title directive is TITLE' ],
    [ "TITLE : My Page",           $TITLE_FULL,  'a space before the colon is still TITLE, as the page reads it' ],
    [ "TITLE: My: Page",           $TITLE_FULL,  'a colon inside the title changes nothing' ],
    [ "TITLE: My Page\n",          $TITLE_FULL,  'a multi-line TITLE edited down to one line takes the single-line wording' ],
    [ "TITLE:\n\n",                $TITLE_EMPTY, 'a TITLE edited down to nothing takes the empty title wording' ],

    # Multi-line TITLE, unchanged: its first line is visible.
    [ "TITLE: My\nPage",           $FIRST_LINE, 'a multi-line TITLE keeps the first-line wording' ],
    [ "TITLE:\nMy\nPage",          $FIRST_LINE, 'a TITLE with two lines under the directive keeps the first-line wording' ],
    [ "TITLE: My\n\nPage",         $FIRST_LINE, 'a blank line between title lines is still multi-line' ],

    # Not TITLE, however close the spelling.
    [ "TITLE2: My Page",           $FIRST_LINE, 'TITLE2 is not TITLE' ],
    [ "TITLE.foo: My Page",        $FIRST_LINE, 'TITLE.foo is not TITLE' ],
    [ " TITLE: My Page",           $FIRST_LINE, 'a leading space takes the directive off the anchor' ],
    [ "TITLE",                     $FIRST_LINE, 'TITLE without its colon is no directive' ],
    [ "\nTITLE: My Page",          $FIRST_LINE, 'a directive under a blank first line labels nothing' ],

    # Every other block, unchanged, filled and empty.
    [ "STASH: kept data",          $FIRST_LINE,  'a filled STASH stands unchanged' ],
    [ "STASH: \n",                 $EMPTY_FIRST, 'an empty STASH stands unchanged' ],
    [ "HTML: <p>words</p>",        $FIRST_LINE,  'a single-line HTML block stands unchanged' ],
    [ "CODE1: print 1",            $FIRST_LINE,  'a single-line CODE1 block stands unchanged' ],
    [ "NOTE:",                     $EMPTY_FIRST, 'an empty NOTE stands unchanged' ],
    [ "BOOKMARK: /saved/page",     $FIRST_LINE,  'a filled single-line BOOKMARK stands unchanged' ],
    [ "BOOKMARK: ",                $EMPTY_FIRST, 'an empty BOOKMARK seed stands unchanged' ],
    [ "HEAD: <meta charset=utf-8>", $FIRST_LINE, 'a filled single-line HEAD stands unchanged' ],
    [ "HEAD:",                     $EMPTY_FIRST, 'an empty HEAD stands unchanged' ],
    [ "ICON: star",                $FIRST_LINE,  'a filled ICON stands unchanged' ],
    [ "WIDGET: words",             $FIRST_LINE,  'an unknown directive stands unchanged' ],
    [ "just words, no directive",  $FIRST_LINE,  'a directive-less block stands unchanged' ],
    [ "",                          $EMPTY_FIRST, 'an empty block stands unchanged' ],
    [ "   \n  ",                   $EMPTY_FIRST, 'a whitespace-only block stands unchanged' ],
);

# Node discovery the way t/1124 does it, never through a shell:
# the suite also runs natively on Windows, where there is no
# command builtin and no /dev/null, the executable is node.exe,
# and a POSIX shell probe would skip this whole group in silence
# on a leg that has node standing on its PATH. Both names are
# sought, node first; a candidate must be a regular executable
# file. The driver likewise runs list-form with its streams
# captured, so no shell, quoting or redirection spelling stands
# between the pin and the leg.
sub _find_node {
    for my $dir ( File::Spec->path ) {
        for my $name ( 'node', 'node.exe' ) {
            my $candidate = File::Spec->catfile( $dir, $name );
            return $candidate if -f $candidate && -x $candidate;
        }
    }
    return undef;
}

my $NODE = _find_node();
my @required = qw(ddTrimSectionText ddBlockBody ddDirectiveName
  ddBlockStateText ddBlockText ddSetBlockHead ddCreateEditorBlock);
my $call_site_pins = 12;
my $node_pins = scalar(@required) + 1 + scalar(@cases) + 2 + $call_site_pins;
SKIP: {
    skip 'node is not available, so the shipped state functions cannot be run', $node_pins
      unless $NODE;

    # Lifted from the existing page as served above, so the
    # script under test is the script the browser is handed,
    # never a module copy that might not be the one emitted.
    my $app_pm = $html_b;

    # The state function and everything it is built from, then
    # any further page function a lifted body calls, so a helper
    # standing behind the conditional is run as it ships rather
    # than dying undefined in the driver. ddCreateEditorBlock is
    # lifted apart below without chasing its calls: composition,
    # insertion, overlay rendering and directive assist are the
    # seats beside the call site, not the call site, and the
    # driver stands named no-ops in for them.
    my %fn;
    my @queue = grep { $_ ne 'ddCreateEditorBlock' } @required;
    while ( my $name = shift @queue ) {
        next if exists $fn{$name};
        my ($body) = $app_pm =~ /(function \Q$name\E\b.*?\n\})/s;
        $fn{$name} = $body;
        next unless $body;
        push @queue, grep { !exists $fn{$_} } $body =~ /\b(dd[A-Z][A-Za-z0-9]*)\s*\(/g;
    }
    my ($create) = $app_pm =~ /(function ddCreateEditorBlock\b.*?\n\})/s;
    $fn{ddCreateEditorBlock} = $create;
    my $found = 1;
    for my $name (@required) {
        ok( $fn{$name}, "the served page carries $name" ) or $found = 0;
    }
    skip 'the state functions were not all found', $node_pins - scalar(@required)
      unless $found;

    my $dir = tempdir( CLEANUP => 1 );
    my $cases_path = File::Spec->catfile( $dir, 'cases.json' );
    open( my $cfh, '>', $cases_path ) or die "write $cases_path: $!";
    print {$cfh} JSON::XS->new->encode( [ map { $_->[0] } @cases ] );
    close($cfh);

    my $driver = File::Spec->catfile( $dir, 'state.js' );
    open( my $fh, '>', $driver ) or die "write $driver: $!";
    print {$fh} "$fn{$_}\n" for grep { $fn{$_} } sort keys %fn;
    print {$fh} <<'JS';
const fs = require('fs');
const cases = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));

// The call site, driven: a minimal document carrying only what
// ddCreateEditorBlock touches - elements with a class, children,
// attributes, listeners and a class query - plus named no-ops for
// the seats beside it. The block, its head spans, its widget and
// its input listener are all the shipped code's own, so the state
// line read back is the one the page writes.
let ddBlockSeq = 0;
function ddComposeInstruction() {}
function ddInsertBlockAfter() {}
function ddRenderEditor() {}
function ddApplyDirectiveAssist() {}
function makeEl(tag) {
  const el = { tag: tag, className: '', children: [], listeners: {},
               attributes: {}, textContent: '', value: '' };
  el.appendChild = function(child) { el.children.push(child); return child; };
  el.setAttribute = function(name, value) { el.attributes[name] = value; };
  el.addEventListener = function(type, fn) { el.listeners[type] = fn; };
  el.querySelector = function(selector) {
    const wanted = selector.replace(/^\./, '');
    for (const child of el.children) {
      if (String(child.className).split(/\s+/).indexOf(wanted) >= 0) return child;
      const deep = child.querySelector(selector);
      if (deep) return deep;
    }
    return null;
  };
  return el;
}
const document = { createElement: makeEl };
function stateOf(block) { return block.querySelector('.editor-block-state').textContent; }
function fire(el, type) { el.listeners[type](); }

const heads = {};
const title = ddCreateEditorBlock('TITLE: My Page', 0);
const input = title.querySelector('.editor-title-input');
heads.title_input_value = input ? input.value : null;
heads.title_name = title.querySelector('.editor-block-name').textContent;
heads.title_state = stateOf(title);
input.value = '';
fire(input, 'input');
heads.title_emptied_state = stateOf(title);
input.value = 'Typed Again';
fire(input, 'input');
heads.title_retyped_state = stateOf(title);
heads.seed_state = stateOf(ddCreateEditorBlock('TITLE:', 0));
const multi = ddCreateEditorBlock('TITLE: My\nPage', 0);
const area = multi.querySelector('.editor-title-area');
heads.multi_area = area ? 1 : 0;
heads.multi_state = stateOf(multi);
area.value = 'TITLE: My Page\n';
fire(area, 'input');
heads.edited_down_state = stateOf(multi);
heads.stash_state = stateOf(ddCreateEditorBlock('STASH: kept data', 0));
heads.bookmark_state = stateOf(ddCreateEditorBlock('BOOKMARK: /saved/page', 0));
heads.head_state = stateOf(ddCreateEditorBlock('HEAD: <meta charset=utf-8>', 0));

console.log(JSON.stringify({
  states: cases.map((c) => ddBlockStateText(c)),
  heads: heads,
}));
JS
    close($fh);

    my ( $out, $err, $node_status ) = capture { system( $NODE, $driver, $cases_path ) };
    diag("node driver status $node_status: $err") if $node_status;
    my $answer = eval { JSON::XS->new->decode($out) };
    $answer = {} if ref($answer) ne 'HASH';
    my $got = $answer->{states};
    is( ref($got) eq 'ARRAY' ? scalar(@$got) : -1, scalar(@cases),
        'the shipped state functions answer every case under node' );
    $got = [] if ref($got) ne 'ARRAY';

    for my $i ( 0 .. $#cases ) {
        is( $got->[$i], $cases[$i][1], $cases[$i][2] );
    }
    unlike( $got->[0] // '', qr/first line/,
        'the filled TITLE input never carries first-line text' );
    unlike( $got->[1] // '', qr/first line/,
        'the empty TITLE input never carries first-line text' );

    # The call site: the head ddCreateEditorBlock writes, and
    # rewrites from its own listeners, never the function alone.
    my $heads = ref( $answer->{heads} ) eq 'HASH' ? $answer->{heads} : {};
    is( $heads->{title_input_value}, 'My Page',
        'call site: the single-line TITLE builds its stripped input' );
    is( $heads->{title_name}, 'TITLE',
        'call site: the head names the TITLE block' );
    is( $heads->{title_state}, $TITLE_FULL,
        'call site: the built TITLE head reads the title of the page' );
    is( $heads->{title_emptied_state}, $TITLE_EMPTY,
        'call site: emptying the TITLE input rewrites the head empty' );
    is( $heads->{title_retyped_state}, $TITLE_FULL,
        'call site: typing the TITLE again rewrites the head filled' );
    is( $heads->{seed_state}, $TITLE_EMPTY,
        'call site: a seeded empty TITLE head reads empty, the title of the page' );
    is( $heads->{multi_area}, 1,
        'call site: the multi-line TITLE keeps its textarea' );
    is( $heads->{multi_state}, $FIRST_LINE,
        'call site: the multi-line TITLE head keeps the first-line wording' );
    is( $heads->{edited_down_state}, $TITLE_FULL,
        'call site: a TITLE edited down to one line takes the single-line wording' );
    is( $heads->{stash_state}, $FIRST_LINE,
        'call site: a STASH head stands unchanged' );
    is( $heads->{bookmark_state}, $FIRST_LINE,
        'call site: a BOOKMARK head stands unchanged, never the TITLE wording' );
    is( $heads->{head_state}, $FIRST_LINE,
        'call site: a HEAD head stands unchanged, never the TITLE wording' );
}

# ----------------------------------------------------------------
# Group D: the conformance specification, both forms. The
# old-string checks are scoped to the TITLE bullet and block:
# the first-line wording legitimately remains for STASH and the
# rest, and a bare CODE2 legitimately stands in examples and
# history, so no blanket zero-hits rule is pinned.
# ----------------------------------------------------------------
{
    my $spec = JSON::XS->new->decode( slurp( File::Spec->catfile(
        $ROOT, 'design', 'issue349', 'spec-issue349-editor-workspace.json' ) ) );
    my %block = map { $_->{name} => $_ }
      @{ $spec->{regions}{centre_column}{blocks} };
    is( $block{TITLE}{head_state_text}, $TITLE_FULL,
        'specification JSON: the TITLE head state text is the title of the page' );
    is( $block{STASH}{head_state_text}, $EMPTY_FIRST,
        'specification JSON: the STASH head state text stands unchanged' );
    is( $block{HEAD}{head_state_text},
        'Missing - never seeded by Tab, add it from the list',
        'specification JSON: the HEAD head state text stands unchanged' );

    my @ols = grep { ( $_->{element} || '' ) eq 'ol' }
      @{ $spec->{regions}{right_guidance_panel}{elements} };
    is( scalar(@ols), 1, 'specification JSON: one ordered list stands in the panel' );
    is_deeply( $ols[0] ? $ols[0]{items} : [], \@TAB_ITEMS,
        'specification JSON: the Tab items end CODE2, then CODE3 upward' );

    my $note = $spec->{check_notes}{issue_624_update} // '';
    ok( index( $note, $TITLE_EMPTY ) >= 0 && $note =~ /multi-line TITLE[^.]*unchanged/,
        'specification JSON: the issue 624 note carries the empty form and multi-line TITLE unchanged' );
}

{
    my $md = slurp( File::Spec->catfile( $ROOT, 'design', 'issue349',
        'spec-issue349-editor-workspace.md' ) );
    my @lines = split /\n/, $md;
    my ($title) = grep { /TITLE, head state text/ } @lines;
    ok( $title && index( $title, qq{"$TITLE_FULL"} ) >= 0,
        'specification MD: the TITLE bullet carries the title of the page' );
    ok( $title && index( $title, 'first line labels the block' ) < 0,
        'specification MD: the TITLE bullet carries no first-line text' );
    my ($stash) = grep { /STASH, head state text/ } @lines;
    ok( $stash && index( $stash, qq{"$EMPTY_FIRST"} ) >= 0,
        'specification MD: the STASH bullet stands unchanged' );
    my ($list) = grep { /An ordered list of seven items/ } @lines;
    ok( $list && index( $list, qq{"$LAST_ITEM"} ) >= 0,
        'specification MD: the ordered list ends CODE2, then CODE3 upward' );
    my ($head) = grep { /HEAD, head state text/ } @lines;
    ok( $head && index( $head, '"Missing - never seeded by Tab, add it from the list"' ) >= 0,
        'specification MD: the HEAD bullet stands unchanged' );
    ok( $list && $list =~ /TITLE, BOOKMARK, NOTE, STASH, HTML, CODE1 and/,
        'specification MD: the ordered list keeps BOOKMARK and the whole sequence before the last item' );
    my ($update) = grep { /\AUpdate, issue 624 / } @lines;
    ok( $update && index( $update, $TITLE_EMPTY ) >= 0,
        'specification MD: the issue 624 update note carries the empty form' );
    ok( $update && $update =~ /multi-line TITLE and every other block keep the first-line wording unchanged/,
        'specification MD: the issue 624 note keeps multi-line TITLE and every other block unchanged' );
}

# ----------------------------------------------------------------
# Group E: the shipped Guide carrier (Ryan ruling, 19 Dec 2026:
# Pages.pod rides this change). The guide repeats the Tab
# sequence in prose, so the same ceiling must not stand there
# the week the panel stops implying it. Whitespace is normalised
# because POD wraps where it likes; the words are exact. A bare
# CODE2 legitimately stands elsewhere in the guide (examples),
# so only the sequence sentence is judged.
# ----------------------------------------------------------------
{
    my $pod = slurp( File::Spec->catfile(
        $ROOT, 'lib', 'Developer', 'Dashboard', 'Guide', 'Pages.pod' ) );
    ( my $flat = $pod ) =~ s/\s+/ /g;
    ok( index( $flat, 'pressing Tab seeds the next section in the sequence' ) >= 0,
        'Guide Pages.pod: the Tab sequence sentence stands to be judged' );
    ok( index( $flat,
            'in the sequence TITLE, BOOKMARK, NOTE, STASH, HTML, CODE1, CODE2, then CODE3 upward, and Tab never creates a HEAD block' ) >= 0,
        'Guide Pages.pod: the sequence ends CODE2, then CODE3 upward, Tab never creating HEAD' );
    ok( index( $flat, 'CODE1, CODE2, and Tab never creates' ) < 0,
        'Guide Pages.pod: no bare CODE2 ceiling stands in the sequence' );
}

done_testing();

__END__

=head1 NAME

t/1196-issue624-editor-wording.t - pins for the Tab sequence ending upward and the single-line TITLE state line

=head1 PURPOSE

Pin that the Editor Workspace "How Tab works" list ends
"CODE2, then CODE3 upward" in both the fresh and the existing
view, that a present single-line TITLE reads "Present - the
title of the page" filled and "Present - empty, the title of
the page" empty, that multi-line TITLE and every other block
keep the first-line wording, and that the conformance
specification carries the same wording in both its forms, and that the shipped Guide Pages.pod sequence ends upward too (Ryan ruling, 19 Dec 2026).

=head1 WHY IT EXISTS

Issue 624, Ada passes 25 and 26: the panel explaining Tab
stopped at a bare CODE2 while Tab seeds CODE3 upward, and the
single-line TITLE pointed at a label line its stripped input
does not have. The pins hold the exact strings where the
ticket puts them, with the near-miss directives and the
unchanged blocks pinned beside them so the conditional cannot
widen.

=head1 WHEN TO USE

Run when the Editor Workspace guidance panel, the block state
text or the issue 349 conformance specification changes, and
as part of the issue 624 branch proof.

=head1 HOW TO USE

Run it with prove from the repository root. It serves the
blank editor and a saved page from a temporary home, reads
App.pm and the specification files from the checkout beside
it, and evaluates the shipped state functions and their block-building
call site under node, found on the PATH as node or node.exe
without a shell, skipping that group, by name, when no node
stands there.

=head1 WHAT USES IT

The issue 624 test branch, and the branch proofs that run
the t/ suite.

=head1 EXAMPLES

    prove -Ilib t/1196-issue624-editor-wording.t

=cut
