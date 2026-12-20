use strict;
use warnings;

# t/1163-issue498-spec-pair-conformance.t - issue 498 pins.
#
# The issue 349 conformance specification lives in a pair
# of files - design/issue349/spec-issue349-editor-workspace.md
# and its JSON carrier - describing the strings the editor
# page serves. June's revert experiment on issue 372's
# hostile read proved the pair could drift from the served
# strings unobserved: reverting the HTML entry in either
# file left every file she ran green. The master mapping
# (issue 498) narrowed the gap by experiment: t/1124 judges
# the JSON against the served page across every region,
# and six fragment files hold their own slices in both
# forms - but the markdown form of everything outside
# those slices is judged by no test, and t/1124's judging
# needs its render staging for part of its set.
#
# These pins close the pair: each covered entry is read
# from BOTH spec files and judged against the served
# string taken from the product's own output - the fresh
# editor page served in-process through Web::App, as the
# fragment tests serve it. No render staging, so the
# pins run on every leg. A covered entry is one whose
# served string the suite pins elsewhere (the mapping's
# covered set); entries with no served-string pin are out
# of the ticket's scope. The rail entries are judged by
# equality against the parsed serve; the remaining
# entries by presence in the served output, each spec
# form judged separately, so a drift in either file
# fails its own cell.
#
# Two slices are deliberately NOT judged here, on the
# visiting check's evidence and Ryan's ruling: the rail
# intro paragraph, which t/1132 already pins in both
# forms against the same serve, and the TITLE and STASH
# missing-state lines, which t/1142 Part C already pins
# in both forms. A duplicated cell would add maintenance
# surface and no judgement; the pin's ground is the
# uncovered set only.

use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::XS ();
use Test::More;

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

my $repo = "$Bin/..";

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

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "Unable to read $path: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    return $text;
}

my ( $status, $html ) = _get('/');
is( $status, 200, 'premise: the editor page serves' );

# The served page's text content: tags stripped and
# whitespace collapsed, for the entries the serve splits
# across elements (the guidance summary and warning).
my $page_text = $html;
$page_text =~ s/<[^>]+>/ /g;
$page_text =~ s/\s+/ /g;

# --- The spec pair ------------------------------------
my $spec = JSON::XS->new->decode(
    _slurp("$repo/design/issue349/spec-issue349-editor-workspace.json") );
my $md = _slurp("$repo/design/issue349/spec-issue349-editor-workspace.md");
ok( $spec && $spec->{regions}, 'premise: the JSON carrier reads' );
ok( length $md, 'premise: the markdown specification reads' );

# The judged arrays stand at their spec counts, so an
# emptied or truncated array fails here instead of
# passing by running no cells (the PR 503 hardening).
is( scalar @{ $spec->{regions}{left_rail}{entries} }, 8,
    'premise: the spec carries the eight rail entries' );
is( scalar @{ $spec->{regions}{centre_column}{blocks} }, 5,
    'premise: the spec carries the five centre blocks' );
is( scalar @{ $spec->{regions}{right_guidance_panel}{elements} }, 9,
    'premise: the spec carries the nine guidance elements' );

# The markdown rail table's rows, keyed by name and tag:
# the fresh-form row and, for TITLE and STASH, the
# missing-state row the issue 403 update added.
my %md_row;
while ( $md =~ /^\| \d+ \| (\w+) \| ([^|]+?) \| ([^|]+?) \|$/mg ) {
    $md_row{"$1/$2"} = $3;
}

# --- The served rail, parsed --------------------------
my %served_rail;
while ( $html =~ /editor-rail-name">(\w+)<\/span>\s*<span class="editor-rail-state">([^<]+)<\/span>.*?<span class="editor-rail-purpose">(.*?)<\/span>/gs ) {
    $served_rail{$1} = { tag => $2, purpose => $3 };
}
is( scalar keys %served_rail, 8,
    'premise: the served rail carries the eight entries' );

my $rail = $spec->{regions}{left_rail};

# --- Rail heading and intro ---------------------------
{
    my ($md_heading) = $md =~ /One heading \(h2\): the text "([^"]+)"/;
    is( $md_heading, $rail->{heading}{text},
        'rail heading: the two spec forms agree' );
    ok( index( $html, $rail->{heading}{text} ) >= 0,
        'rail heading: the JSON form stands in the served page' );
    # The rail intro paragraph is t/1132's ground, in both
    # forms; it is not re-judged here (see the header).
}

# --- The eight rail entries, fresh form ---------------
for my $entry ( @{ $rail->{entries} } ) {
    my $name   = $entry->{name};
    my $served = $served_rail{$name} || {};
    is( $served->{tag}, $entry->{tag},
        "rail $name: the served state tag is the JSON form's" );
    is( $md_row{"$name/$entry->{tag}"}, $entry->{description},
        "rail $name: the markdown row carries the JSON form's line" );
    is( $served->{purpose}, $entry->{description},
        "rail $name: the served purpose line is the JSON form's" );
}

# The TITLE and STASH missing-state lines are t/1142
# Part C's ground, in both forms; they are not re-judged
# here (see the header).

# --- Presence judgements for the remaining entries ----
# Each: the markdown form's string and the JSON form's
# string are the same string, and that string stands in
# the served output (the raw serve, or the page text
# where the serve splits the string across elements).
sub _judge_pair {
    my ( $label, $md_value, $json_value, $in_text ) = @_;
    is( $md_value, $json_value, "$label: the two spec forms agree" );
    my $haystack = $in_text ? $page_text : $html;
    ok( defined $json_value && index( $haystack, $json_value ) >= 0,
        "$label: the spec's string stands in the served page" );
}

# Top bar.
{
    my $tb = $spec->{regions}{top_bar};
    my ($md_strong) = $md =~ /a strong text "([^"]+)"/;
    _judge_pair( 'top bar product text', $md_strong, $tb->{elements}[0]{text}, 0 );
    my ($md_span) = $md =~ /a span "([^"]+)"/;
    _judge_pair( 'top bar page state', $md_span, $tb->{elements}[1]{text}, 0 );
    my ($md_buttons) = $md =~ /^- Buttons, in order: (.+?)\. /m;
    _judge_pair( 'top bar buttons', $md_buttons, $tb->{elements}[2]{text}, 0 );
}

# The welcome card.
{
    my $card = $spec->{regions}{centre_column}{introduction_card};
    my ($md_heading) = $md =~ /Its heading \(h1[^)]*\) reads "([^"]+)"/;
    _judge_pair( 'welcome heading', $md_heading, $card->{heading}{text}, 0 );
    my ($md_para) = $md =~ /Its paragraph \([^)]*\) reads: "([^"]+)"/;
    _judge_pair( 'welcome paragraph', $md_para, $card->{paragraph}{text}, 0 );
}

# The five blocks: head state text and field text.
{
    my %md_block;
    while ( $md =~ /^  - (\w+), head state text "([^"]+)"/mg ) {
        $md_block{$1}{head} = $2;
    }
    while ( $md =~ /^  - (\w+), head state text "[^"]+"\.(?: Field: an input with the value| Field: placeholder text| Field: a textarea of 2 rows with the placeholder) "([^"]+)"/mg ) {
        $md_block{$1}{field} = $2;
    }
    for my $block ( @{ $spec->{regions}{centre_column}{blocks} } ) {
        my $name = $block->{name};
        _judge_pair( "block $name head state", $md_block{$name}{head},
            $block->{head_state_text}, 0 );
        # A malformed field (present but not a hash) fails
        # this entry's own cells instead of killing the
        # file under strict refs (PR 503's recheck).
        my $field = ref $block->{field} eq 'HASH' ? $block->{field} : {};
        my $json_field = $field->{text} // $field->{placeholder} // $field->{value};
        _judge_pair( "block $name field text", $md_block{$name}{field},
            $json_field, 0 );
    }
}

# The guidance panel.
{
    my @g = @{ $spec->{regions}{right_guidance_panel}{elements} };
    my ($md_h2) = $md =~ /^  1\. h2: "([^"]+)"/m;
    _judge_pair( 'guidance heading', $md_h2, $g[0]{text}, 0 );
    my ($md_summary) = $md =~ /^  2\. .*? Text: "([^"]+)"/m;
    _judge_pair( 'guidance summary', $md_summary, $g[1]{text}, 1 );
    my ($md_warning) = $md =~ /^  3\. .*? Text: "([^"]+)"/m;
    _judge_pair( 'guidance warning', $md_warning, $g[2]{text}, 1 );
    my ($md_h3) = $md =~ /^  4\. h3: "([^"]+)"/m;
    _judge_pair( 'guidance Tab heading', $md_h3, $g[3]{text}, 0 );
    my ($md_tab) = $md =~ /^  5\. A paragraph: "([^"]+)"/m;
    _judge_pair( 'guidance Tab paragraph', $md_tab, $g[4]{text}, 0 );
    # The Tab-sequence list carries items, not a text;
    # both spec forms are judged against the served
    # list's entries as arrays, in order - joined
    # strings would let a merged item pass with the
    # boundaries removed (PR 503's recheck).
    my ($md_items_line) = $md =~ /^  6\. An ordered list of seven items: (.+)\.$/m;
    # Issue 694: the ruled final item is quoted and
    # contains a comma, joined with "and" (624). Parse
    # quoted items whole; boundaries stay an array.
    my $parse_items = sub {
        my ($line) = @_;
        return () if !defined $line;
        my @items;
        while ( $line =~ /\G\s*(?:,\s*|and\s+)?(?:"([^"]*)"|([^,"]+?)(?=\s*(?:,|and\s+")|\z))/gc ) {
            if ( defined $1 ) {
                # Quoted items verbatim, empty included
                # (Faye 694 attack): trimming or dropping
                # let a padded or extra empty item read
                # as the spec.
                push @items, $1;
            }
            else {
                my $item = $2;
                $item =~ s/\A\s+|\s+\z//g;
                push @items, $item if length $item;
            }
            last if pos($line) >= length $line;
        }
        return @items;
    };
    my @md_items = $parse_items->($md_items_line);
    # Mutation controls (694): the parser must not let a
    # changed, dropped, reordered, extra or merged item
    # read as the spec list.
    {
        my $same = sub { join( "\x00", @_ ) eq join( "\x00", @{ $g[5]{items} } ) };
        ok( !$same->( $parse_items->('TITLE, BOOKMARK, NOTE, STASH, HTML, CODE1 and "CODE2, then CODE4 upward"') ),
            '694 control: a changed quoted final item does not read as the spec' );
        ok( !$same->( $parse_items->('TITLE, BOOKMARK, STASH, HTML, CODE1 and "CODE2, then CODE3 upward"') ),
            '694 control: a dropped item does not read as the spec' );
        ok( !$same->( $parse_items->('BOOKMARK, TITLE, NOTE, STASH, HTML, CODE1 and "CODE2, then CODE3 upward"') ),
            '694 control: reordered items do not read as the spec' );
        ok( !$same->( $parse_items->('TITLE, BOOKMARK, NOTE, STASH, HTML, CODE1, EXTRA and "CODE2, then CODE3 upward"') ),
            '694 control: an extra item does not read as the spec' );
        ok( !$same->( $parse_items->('TITLE, BOOKMARK, NOTE, STASH, HTML CODE1 and "CODE2, then CODE3 upward"') ),
            '694 control: merged items do not read as the spec' );
        ok( !$same->( $parse_items->('TITLE, "", BOOKMARK, NOTE, STASH, HTML, CODE1 and "CODE2, then CODE3 upward"') ),
            '694 control: an extra empty quoted item does not read as the spec' );
        ok( !$same->( $parse_items->('TITLE, BOOKMARK, NOTE, STASH, HTML, CODE1 and " CODE2, then CODE3 upward "') ),
            '694 control: a space-padded quoted final item does not read as the spec' );
    }
    is_deeply( \@md_items, $g[5]{items},
        'guidance Tab sequence: the two spec forms agree' );
    my ($served_ol) = $html =~ /<ol\b[^>]*>(.*?)<\/ol>/s;
    my @served_items =
      defined $served_ol ? ( $served_ol =~ /<li[^>]*>(.*?)<\/li>/gs ) : ();
    is_deeply( \@served_items, $g[5]{items},
        "guidance Tab sequence: the served list carries the spec's items" );
    my ($md_close) = $md =~ /^  7\. A paragraph: "([^"]+)"/m;
    _judge_pair( 'guidance Tab closing paragraph', $md_close, $g[6]{text}, 0 );
    # Issue 672: the final section. The fresh serve above
    # carries the cannot-save-yet form; the other forms are
    # t/1222's cells.
    my ($md_saving_h3) = $md =~ /^  8\. h3: "([^"]+)"/m;
    _judge_pair( 'guidance saving heading', $md_saving_h3, $g[7]{text}, 0 );
    my ($md_saving) = $md =~ /^  9\. A paragraph: "([^"]+)"/m;
    _judge_pair( 'guidance saving paragraph', $md_saving, $g[8]{text}, 0 );
}

done_testing();

__END__

=head1 NAME

t/1163-issue498-spec-pair-conformance.t - pins the issue 349 spec pair's conformance to the served editor page (issue 498)

=head1 PURPOSE

Pins that the editor workspace's conformance
specification - the markdown specification and its
JSON carrier - agrees, entry by entry, with the
strings the product actually serves, for every
entry whose served string the suite pins elsewhere.

=head1 WHY IT EXISTS

Issue 498, from June's revert experiment on issue
372's hostile read: altering a covered entry in
either spec file failed no test, so the pair could
drift from the served strings unobserved and
conformance was held only by a manual read. The
master mapping narrowed the gap - t/1124 judges the
JSON against the served page, and six fragment
files hold their slices in both forms - but the
markdown form outside those slices was judged by
no test. This file judges both forms against the
product's own served output, with no render
staging, so the judgement runs on every leg.

=head1 WHEN TO USE

Run when the spec pair, the editor page's served
strings, or the rail builder changes, beside
t/1124 and the fragment files named in the header
comment.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1163-issue498-spec-pair-conformance.t

The file serves the fresh editor page in-process
through Web::App in an isolated home, parses the
served rail's entries, and judges each covered
entry from both spec files against that output.
Two slices are left to the files that already hold
them: the rail intro paragraph to t/1132 and the
TITLE and STASH missing-state lines to t/1142.

=head1 WHAT USES IT

The issue 498 TDD cycle: these pins, their revert
proofs on both spec files, the neighbour set
(t/1106, t/1107, t/1124, t/1131, t/1132, t/1137,
t/1140, t/1141, t/1142, t/1143) and the branch
proof.

=head1 EXAMPLES

The HTML rail entry: the markdown table's row, the
JSON entry's description and the served rail's
purpose span all read "The visible page content."
(issue 372); altering any one of the
three fails this file's cells for that entry.

The guidance summary: the serve splits the text
across elements, so the pin judges it against the
page's text content - the same string standing
whole once the serve's tags are stripped and its
whitespace collapsed.

=cut
