# Issue 433 pins: the HEAD card field text speaks to the
# user page only.
#
# The HEAD card's field text on the fresh view ends with a
# clause about the design rather than the user page: "Add a
# HEAD block here for the browser title and meta information.
# Most pages can leave it empty, but it should never be
# invisible." The last clause states a design principle; it
# names no action the user can take and no fact about their
# page, and how to add HEAD already stands in the card's
# state line. The ticket removes the clause so the field
# reads exactly: "Add a HEAD block here for the browser
# title and meta information. Most first pages can leave it
# empty." The conformance specification carries the field
# text in both its forms, so both are pinned to the same
# words here and updated in the same change. The sibling
# cards' field texts and the HEAD state line stand as built
# and are pinned as guards.
#
# Issue 883 (Ada pass 46): the opening claim 433 left standing
# is also wrong - the browser title belongs to the TITLE
# block, not HEAD, whose content the app inserts after the
# title it has already emitted. The field now reads exactly:
# "Add a HEAD block here for meta information and search
# settings. Most pages can leave it empty." These pins judge
# that wording on the page and in the specification's two
# forms; 433's clause removal stands untouched.

use strict;
use warnings;

use File::Temp qw(tempdir);
use JSON::PP   ();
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

my $new_text = 'Add a HEAD block here for meta information and search settings.'
  . ' Most pages can leave it empty.';
my $before_text = 'Add a HEAD block here for the browser title and meta information.'
  . ' Most pages can leave it empty.';
my $old_clause = 'but it should never be invisible';

# The parse guard: the HEAD field text is read whole before
# it is judged, so the pins below can never pass on a
# partial read.
my ($field) = $html =~ /data-section="HEAD".*?<p class="editor-block-placeholder">(.*?)<\/p>/s;
ok( defined $field && $field =~ /\.\z/,
    'the parse reads the HEAD field text complete' );

is( $field, $new_text,
    'the HEAD field text stands word for word, the design clause removed' );

ok( index( $html, $old_clause ) < 0,
    'the design clause stands nowhere on the page' );

# Guards: the sibling field texts and the HEAD state line
# stand exactly as built; the ticket changes nothing else.
my ($html_field) = $html =~ /data-section="HTML".*?<p class="editor-block-placeholder">(.*?)<\/p>/s;
is( $html_field,
    'Add an HTML block here and write what visitors will see. Start with a heading and a short paragraph - this is the main content of the page.',
    'the HTML field text stands as built' );
my ($code_field) = $html =~ /data-section="CODE1".*?<p class="editor-block-placeholder">(.*?)<\/p>/s;
is( $code_field,
    'Add code blocks only if this page needs them. Pressing Tab seeds the next block in sequence, as explained under How Tab works.',
    'the CODE1 field text stands as built' );
ok( index( $html, 'Missing - never seeded by Tab, add it from the list' ) >= 0,
    'the HEAD state line stands as built' );

# Fully normalised claim judging (issue 883 correction
# rounds three to five, on June's delta re-attacks):
# the claim is judged on text as a reader reads it.
# _normalised folds every typographic dress the claim
# has been caught in to its plain form - in both the
# decoded character form the JSON values arrive in and
# the UTF-8 byte form the MD is read in: the apostrophe
# class (the curly apostrophe, the modifier letter
# apostrophe) to the ASCII apostrophe; the dash class
# (the typographic dashes, the minus sign) to the ASCII
# hyphen; the space class (the no-break space, the
# ogham and ideographic spaces, the U+2000 family with
# the thin space, the narrow no-break and medium
# spaces, and the invisible format characters -
# zero-width space, word joiner, byte order mark) to a
# plain space. Any run of separators - whitespace,
# hyphens or slashes - then collapses to one
# separator. The MD form is rendered before it is
# read, so _md_carries_claim first resolves its HTML
# entities, as the JSON decode resolves that form's
# escapes. _carries_claim then judges sentence by
# sentence, so a full stop severs the claim -
# "browser. Title" is two sentences, not the claim
# (June's G6, ruled out) - while a claim wrapped
# across the lines of one sentence is judged whole.
# An optional "tab" between the words is the same
# claim in these files (June's G7, ruled in): every
# such phrase here is guidance about this field. The
# underscore, dot and comma forms, and the plural
# "browsers title", stay out (ruled by Ryan on the
# round-three delta re-attack): they change the
# phrase's grammar into an identifier, a property
# path or a list, or change the claim's first word.
# JSON values reach these helpers decoded, their
# escapes already resolved by the decode, and each
# value is judged on its own: fragments split across
# nodes state the claim to no reader and are not
# judged.
# Round five (June's round-four delta re-attack,
# FAULTS 3): the modifier letter apostrophe's byte
# form in the fold named the wrong character's bytes
# and is corrected to U+02BC's real UTF-8; the
# apostrophe class gains the backtick and the acute
# accent; the combining acute accent and the soft
# hyphen are folded with the invisible characters
# into the space class, as Ryan ruled them in with
# the zero-width space; and the entity map gains the
# named whitespace entities &Tab; and &NewLine;. The
# &colon; entity stays out with the dot and comma
# family (Ryan's ruling): it decodes to a character
# already ruled out as a separator.
# Round six (June's round-five delta re-attack,
# FAULTS 2): the soft hyphen's named entity &shy; was
# missing from the entity map while the character and
# its numeric forms red - a character ruled into a
# class carries all its written forms, and the map
# now carries every HTML5 named entity that decodes
# to a folded character (the entity name pattern
# itself also gains digits, so the digit-bearing
# names emsp13 and emsp14 can resolve at all): shy
# for the soft hyphen;
# acute, closecurlyquote, diacriticalacute,
# diacriticalgrave, grave and rsquor for the
# apostrophe class; dash, hyphen, horbar and minus
# for the dash class; emsp, emsp13, emsp14, ensp,
# hairsp, mediumspace, the four negative-space
# names, nobreak, nonbreakingspace, numsp, puncsp,
# thinsp, thinspace, verythinspace and
# zerowidthspace for the space class; and sol for
# the slash. The apostrophe fold gains the
# modifier-letter twins of marks already folded -
# U+02FC, twin of U+02BC, and U+02CB, twin of the
# backtick - in character and byte form, as Ryan
# ruled the fold covers the family, not the single
# codepoint; U+02FC's bytes are the CB BC the
# round-four fold wrongly named for U+02BC, folding
# again now as their own character.
sub _normalised {
    my ($text) = @_;
    $text = defined $text ? $text : '';
    $text =~ s/(?:\x{2019}|\xe2\x80\x99|\x{2bc}|\xca\xbc|\x{2fc}|\xcb\xbc|\x{2cb}|\xcb\x8b|\x{b4}|\xc2\xb4|\x{60})/'/g;
    $text =~ s/(?:[\x{2010}-\x{2015}\x{2212}]|\xe2\x80[\x90-\x95]|\xe2\x88\x92)/-/g;
    $text =~ s/(?:[\x{a0}\x{1680}\x{2000}-\x{200b}\x{202f}\x{205f}\x{2060}\x{3000}\x{feff}\x{301}\x{ad}]|\xc2\xa0|\xe1\x9a\x80|\xe2\x80[\x80-\x8b\xaf]|\xe2\x81[\x9f\xa0]|\xe3\x80\x80|\xef\xbb\xbf|\xcc\x81|\xc2\xad)/ /g;
    $text =~ s/[\s\-\/]+/ /g;
    return $text;
}

sub _carries_claim {
    my ($text) = @_;
    $text = _normalised($text);
    for my $sentence ( split /(?<=[.!?]) /, $text ) {
        return 1 if $sentence =~ /browser(?:'s)? (?:tab )?title/i;
    }
    return 0;
}

sub _json_carries_claim {
    my ($node) = @_;
    if ( ref $node eq "HASH" ) {
        for my $key ( keys %{$node} ) {
            return 1 if _carries_claim($key);
            return 1 if _json_carries_claim( $node->{$key} );
        }
    }
    elsif ( ref $node eq "ARRAY" ) {
        for my $item ( @{$node} ) {
            return 1 if _json_carries_claim($item);
        }
    }
    elsif ( defined $node && !ref $node ) {
        return 1 if _carries_claim($node);
    }
    return 0;
}

# The MD is rendered before it is read - on GitHub, in
# any preview - so its HTML entities are resolved
# before judging, as the JSON decode resolves that
# form's escapes: numeric entities to their characters
# (carried as UTF-8 bytes, the form the MD text is read
# in), and the named entities a claim could hide
# behind to theirs.
sub _entity_bytes {
    my ($code) = @_;
    return chr $code if $code < 128;
    my $char = chr $code;
    utf8::encode($char);
    return $char;
}

sub _md_entities {
    my ($text) = @_;
    my %named = (
        nbsp  => "\xc2\xa0",
        tab   => "\x09",
        newline => "\x0a",
        rsquo => "\xe2\x80\x99",
        lsquo => "\xe2\x80\x98",
        ndash => "\xe2\x80\x93",
        mdash => "\xe2\x80\x94",
        apos  => "'",
        quot  => '"',
        amp   => '&',
        lt    => '<',
        gt    => '>',
        shy   => "\xc2\xad",
        acute => "\xc2\xb4",
        closecurlyquote => "\xe2\x80\x99",
        diacriticalacute => "\xc2\xb4",
        diacriticalgrave => "`",
        grave => "`",
        rsquor => "\xe2\x80\x99",
        dash  => "\xe2\x80\x90",
        hyphen => "\xe2\x80\x90",
        horbar => "\xe2\x80\x95",
        minus => "\xe2\x88\x92",
        emsp  => "\xe2\x80\x83",
        emsp13 => "\xe2\x80\x84",
        emsp14 => "\xe2\x80\x85",
        ensp  => "\xe2\x80\x82",
        hairsp => "\xe2\x80\x8a",
        mediumspace => "\xe2\x81\x9f",
        negativemediumspace => "\xe2\x80\x8b",
        negativethickspace => "\xe2\x80\x8b",
        negativethinspace => "\xe2\x80\x8b",
        negativeverythinspace => "\xe2\x80\x8b",
        nobreak => "\xe2\x81\xa0",
        nonbreakingspace => "\xc2\xa0",
        numsp => "\xe2\x80\x87",
        puncsp => "\xe2\x80\x88",
        thinsp => "\xe2\x80\x89",
        thinspace => "\xe2\x80\x89",
        verythinspace => "\xe2\x80\x8a",
        zerowidthspace => "\xe2\x80\x8b",
        sol   => "/",
    );
    $text =~ s/&(?:#(\d+)|#x([0-9a-fA-F]+)|([a-zA-Z][a-zA-Z0-9]*));/
        do { my ( $dec, $hex, $name ) = ( $1, $2, $3 );
             my $hit = defined $name ? $named{ lc $name } : undef;
             defined $dec ? _entity_bytes($dec)
           : defined $hex ? _entity_bytes( hex $hex )
           : defined $hit ? $hit
           :                "&$name;" }/ge;
    return $text;
}

sub _md_carries_claim {
    my ($text) = @_;
    $text = _md_entities($text);
    # Lines within a paragraph are one text to a reader,
    # so the paragraph is judged whole; paragraphs and
    # sections stay apart, so scattered fragments are
    # never combined into the claim.
    for my $paragraph ( split /\n[ \t]*\n/, $text ) {
        return 1 if _carries_claim($paragraph);
    }
    return 0;
}

# The specification: both forms carry the field text, and
# both are pinned to the same words.
my $spec_dir = "$Bin/../design/issue349";
my $json_text = do {
    open my $fh, '<', "$spec_dir/spec-issue349-editor-workspace.json"
      or die "Unable to read the specification JSON: $!";
    local $/;
    <$fh>;
};
my $spec = JSON::PP->new->decode($json_text);
is( $spec->{regions}{centre_column}{blocks}[1]{field}{text},
    $new_text,
    'the specification JSON carries the field text in its shortened form' );
ok( index( $json_text, $old_clause ) < 0,
    'the specification JSON carries the design clause nowhere' );
# The nowhere guards judge the claim itself, not one
# verbatim string (issue 883 correction, on June's pin
# attack), on fully normalised text (correction rounds
# two to four, on June's delta re-attacks): escapes
# resolved, separators and apostrophes folded to their
# plain forms, paragraphs and sentences judged as a
# reader meets them - see _normalised and
# _carries_claim above. The boundary is named both
# ways: a claim split by a full stop into two sentences
# is not the claim and never reds (G6, ruled out); a
# claim wrapped inside one sentence, or carrying the
# word "tab" between its words, is the claim and reds
# (G7, ruled in); the underscore, dot and comma forms
# and the plural "browsers title" are not the claim
# either (ruled out on the round-three delta
# re-attack) and never red. After the true fix the
# claim stands
# nowhere in either form - it occurs only in the two
# before texts - so no corrected line can false-red:
# the after texts and the "Browser and search settings"
# lines never put "browser" beside "title", and TITLE's
# own entries never use the phrase in these files.
ok( !_json_carries_claim($spec),
    'the specification JSON carries the browser-title claim nowhere' );

my $md_text = do {
    open my $fh, '<', "$spec_dir/spec-issue349-editor-workspace.md"
      or die "Unable to read the specification MD: $!";
    local $/;
    <$fh>;
};
# The MD field cell judges the field's own line, not a
# string found anywhere in the file (same correction):
# the HEAD bullet's placeholder text is extracted from
# that line alone and judged word for word, as the JSON
# node is judged above. A moved or missing line extracts
# undef and fails the is().
my ($md_field) = $md_text =~ /- HEAD, head state text [^\n]*Field: placeholder text "([^"]*)"/;
is( $md_field, $new_text,
    'the specification MD carries the shortened field text on the HEAD field line' );
ok( index( $md_text, $old_clause ) < 0,
    'the specification MD carries the design clause nowhere' );
ok( !_md_carries_claim($md_text),
    'the specification MD carries the browser-title claim nowhere' );

done_testing();

__END__

=head1 NAME

t/1143-issue433-head-card-field-text.t - the HEAD card field text speaks to the user page only

=head1 PURPOSE

Pin issue 433's one change: the HEAD card's field text loses
its closing design clause and reads exactly "Add a HEAD
block here for the browser title and meta information. Most
first pages can leave it empty.", on the served page and in
the conformance specification's two forms. Issue 883 later
corrected the opening claim that text carried: the field now
reads exactly "Add a HEAD block here for meta information
and search settings. Most pages can leave it empty.", and
these pins judge that wording.

=head1 WHY IT EXISTS

The clause the ticket removes stated a design principle -
that the block should never be invisible - in text addressed
to the user about their own page, where it names no action
they can take and no fact about the page. A text-only drift
like this is invisible to the structural suites; these pins
hold the field text, the specification's two forms, and the
sibling texts the ticket leaves alone.

=head1 WHEN TO USE

Run it when the HEAD card's field text or the specification's
HEAD block placeholder changes, and beside the editor
workspace suites in any branch proof that touches them.

=head1 HOW TO USE

Run it with prove in the usual way:

  prove -Ilib -Iblib/lib -Iblib/arch t/1143-issue433-head-card-field-text.t

It serves the blank editor from a temporary home and reads
the specification from the repository's design directory.

=head1 WHAT USES IT

Nothing in the product uses it; it is a test-suite instrument
for the issue 433 change, in the family of the editor
workspace pin files.

=head1 EXAMPLES

The field text, as the corrected page carries it:

  Add a HEAD block here for meta information and search settings.
  Most pages can leave it empty.

And the state line above it, unchanged:

  Missing - never seeded by Tab, add it from the list

=cut
