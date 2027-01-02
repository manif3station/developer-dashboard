# Issue 368 pins: the design-proposal commentary comes off the
# shipped Editor Workspace page.
#
# The page was built to the chosen design's mock, and the mock
# carried the proposal's own commentary as page text: a note
# strip arguing what the proposal changes, keeps and risks; a
# guidance section explaining the proposal's implementation
# choice; an alert written in the proposal's voice and stale
# against the built page; and a paragraph comparing the page
# against the previous editor. The approved after mock from
# the design loop's first pass (design/issue368/after.html)
# carries the page without that voice, and these pins hold
# the shipped page to it: the two removals, the two rewrites
# in the mock's exact words, and the guidance fact the alert
# rewrite must keep true.

use strict;
use warnings;

use File::Spec;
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

sub _text {
    my ($html) = @_;
    $html =~ s/<style[^>]*>.*?<\/style>//gs;
    $html =~ s/<script[^>]*>.*?<\/script>//gs;
    $html =~ s/<[^>]+>/ /g;
    $html =~ s/\s+/ /g;
    return $html;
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
my $text = _text($html);

# The removals. The note strip's assertions state this
# file's heading position: the design-proposal commentary
# is off the shipped page. The strip returned once as
# merge residue (the issue 349 harness merge carried it
# in though neither parent had it) and the composed form
# of this file blessed the return; issue 473 re-applies
# the removal and realigns this file to its heading.
ok( $html !~ /<section class="editor-note">/,
    'the note strip stands nowhere on the shipped page' );
ok( $text !~ /Note - Proposal 1: Editor Workspace \(final draft, aligned to the investigation\)/
      && $text !~ /What it changes:/
      && $text !~ /What it keeps:/
      && $text !~ /Cost or risk:/,
    'the note strip passages stand nowhere in the page text' );
ok( $html !~ /<h3>Self-contained<\/h3>/ && $text !~ /matching how the editor is built today/,
    'the proposal-implementation section is removed from the guidance panel' );
ok( $text !~ /In this proposal/,
    'the proposal voice stands nowhere in the page text' );
ok( $text !~ /replaces the single hint line|the only guidance on the page today/,
    'the comparison against the previous editor is removed' );

# The alert rewrite, in the after mock's words. Issue 883
# (Ada pass 46) corrects the alert's own claim in the same
# ticket as the HEAD card: the browser title is TITLE's, so
# the alert names meta tags and search settings only, in the
# card's after terms.
my ($alert) = $html =~ /<p class="editor-guide-alert">(.*?)<\/p>/s;
$alert = defined $alert ? _text($alert) : '';
$alert =~ s/^\s+|\s+$//g;
is( $alert,
    'HEAD is easy to miss. The Tab key never creates a HEAD block. If your page needs meta tags or search settings, add HEAD from the section list.',
    'the guidance alert reads in user voice, in the after design words' );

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

# The specification carries the alert in both its forms,
# pinned to the same corrected words (issue 883, as the HEAD
# card is pinned in t/1143).
my $spec_dir = "$Bin/../design/issue349";
my $json_text = do {
    open my $fh, '<', "$spec_dir/spec-issue349-editor-workspace.json"
      or die "Unable to read the specification JSON: $!";
    local $/;
    <$fh>;
};
my $spec = JSON::PP->new->decode($json_text);
is( $spec->{regions}{right_guidance_panel}{elements}[2]{text},
    'HEAD is easy to miss. The Tab key never creates a HEAD block. If your page needs meta tags or search settings, add HEAD from the section list.',
    'the specification JSON carries the corrected alert' );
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
# nowhere in either form, so no corrected line can
# false-red: the after texts and the "Browser and search
# settings" lines never put "browser" beside "title",
# and TITLE's own entries never use the phrase in these
# files.
ok( !_json_carries_claim($spec),
    'the specification JSON carries the browser-title alert claim nowhere' );
my $md_text = do {
    open my $fh, '<', "$spec_dir/spec-issue349-editor-workspace.md"
      or die "Unable to read the specification MD: $!";
    local $/;
    <$fh>;
};
# The MD alert cell judges the alert's own line, not a
# string found anywhere in the file (same correction):
# the warning box line's Text is extracted from that line
# alone and judged word for word, as the JSON node is
# judged above. A moved or missing line extracts undef
# and fails the is().
my ($md_alert) = $md_text =~ /The warning box \(\.alert\):[^\n]*Text: "([^"]*)"/;
is( $md_alert,
    'HEAD is easy to miss. The Tab key never creates a HEAD block. If your page needs meta tags or search settings, add HEAD from the section list.',
    'the specification MD carries the corrected alert on the warning box line' );
ok( !_md_carries_claim($md_text),
    'the specification MD carries the browser-title alert claim nowhere' );

# The alert's guidance fact still holds against the built page:
# HEAD is named in the section list, and Tab never creates it.
my ($rail) = $html =~ /(<nav class="editor-rail".*?<\/nav>)/s;
ok( defined $rail && $rail =~ /editor-rail-name">\s*HEAD\s*</,
    'the fact holds: HEAD is named in the section list' );
my ($tab_list) = $html =~ /<ol class="editor-guide-tab">(.*?)<\/ol>/s;
ok( defined $tab_list && $tab_list !~ /HEAD/,
    'the fact holds: the Tab sequence never creates a HEAD block' );

# The Tab paragraph rewrite, in the after mock's words: its
# guidance kept, its comparison gone (judged above).
ok( $text =~ /\QEvery section named in the section list that is not on this page yet carries a purpose line there.\E/,
    'the Tab paragraph limits its purpose-line claim to named sections' );
# Issue 836: the pass 12 sentence claimed a purpose line for
# every section, present sections included, and present
# sections say only "Already on this page". The pass 15
# sentence also reached beyond the sections the list names;
# t/1164 judges the new bound in both views and against the rail.
ok( $text !~ /\QEvery section in the list on the left carries its own purpose line, so you can see what each one is for before you add it.\E/,
    'the purpose line overclaim stands nowhere in the page text' );

# The workspace itself stands, untouched by the removals.
ok( $html =~ /class="editor-workspace"/ && $html =~ /id="instruction-blocks"/,
    'the workspace stands as built, the removals taken out of it' );

done_testing();

__END__

=head1 NAME

t/1128-issue368-proposal-commentary.t - pins for the Editor Workspace proposal commentary

=head1 PURPOSE

Pin the shipped Editor Workspace page's text: the
proposal-implementation section removed from the guidance
panel, the HEAD alert and the Tab paragraph rewritten in
user voice in the approved after design's words, the
alert's guidance fact still holding against the built
page - and the note strip off the page, its heading and
its three labelled passages standing nowhere in the page
text. The strip returned once as merge residue and this
file's composed form blessed the return; issue 473
re-applies the removal, and the assertions in this file
state the removal position its heading carries.

=head1 WHY IT EXISTS

The page was built faithfully to a mock that carried its own
sales argument as page text, so the shipped editor argued
for its design in front of the user and one passage had gone
stale against the page itself. The design loop's first pass
produced an approved after mock without that voice; without
pins in the suite, the commentary could return with any
later copy change and no test would name it.

=head1 WHEN TO USE

Run this file when the editor page's static text changes -
the note area, the guidance panel's sections, the HEAD
alert, or the Tab guidance - or when the workspace's opening
markup changes.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1128-issue368-proposal-commentary.t

The file boots the web application against a fixture home,
serves the blank editor, and asserts against the served
page's markup and text.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/. The issue
368 verification cites its results beside t/1106 and t/1107.

=head1 EXAMPLES

A page carrying the note strip fails the strip pins; one
carrying the proposal-implementation section in its
guidance panel fails the removal pins. An alert reading
"HEAD is hidden today" fails the rewrite pin;
the after design's user-voice wording passes it, and the two
fact pins beside it fail if HEAD ever leaves the section
list or enters the Tab sequence.

=cut
