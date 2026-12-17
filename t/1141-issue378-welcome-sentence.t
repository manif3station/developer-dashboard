# Issue 378 pins: the welcome card names the missing sections
# truly.
#
# The welcome card's paragraph tells a fresh user which
# sections the blank editor does not yet hold. As built it
# names them in the wrong order and under a wrong name -
# "There is no HTML, HEAD or CODE block yet." - where the
# sections stand in emit order HEAD, HTML, CODE1 and the code
# section's name is CODE1. The ticket corrects that one
# sentence to "There is no HEAD, HTML or CODE1 block yet."
# and nothing else: the paragraph's other sentences, and
# everything else on the page, stand exactly as built. The
# conformance specification carries the paragraph, so its two
# forms are pinned to the same words here and updated in the
# same change.
#
# Issue 526 (design pass 16) corrects the closing the same
# way. As built it reads "The missing sections are shown
# below in place, so you can add them in order." - but the
# centre stages placeholders for HEAD, HTML and CODE1 only,
# and ICON, BOOKMARK and NOTE are missing too and stand in
# the rail only. The ruled closing names what is below and
# what is in the list: "HEAD, HTML and CODE1 are shown below
# in place, so you can add them in order. ICON, BOOKMARK and
# NOTE are in the list on the left." The structural premises
# below judge the words against the page they describe, so
# the sentence can never pass on a page that has stopped
# staging it truly. The specification's issue 375 history
# notes keep the old closing, so absence is judged on the
# served page and the current entries only.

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

my $new_sentence = 'There is no HEAD, HTML or CODE1 block yet.';
my $old_sentence = 'There is no HTML, HEAD or CODE block yet.';
my $closing =
    'HEAD, HTML and CODE1 are shown below in place, so you can '
  . 'add them in order. ICON, BOOKMARK and NOTE are in the list '
  . 'on the left.';
my $old_closing =
  'The missing sections are shown below in place, so you can add them in order.';
my $paragraph_text =
    'On a fresh install the blank editor contains only two blocks: '
  . 'a TITLE block and an empty STASH block. '
  . $new_sentence . ' '
  . $closing;

# Issue 526 premises, judged before the words: the centre
# placeholders and the rail as the blank page actually stages
# them. The placeholder list is exact and in order, and the
# rail parse is complete before any state is read from it, so
# neither premise can pass on a partial read.
my @placeholders =
  $html =~ /editor-block-missing" data-section="([A-Z0-9]+)"/g;
is_deeply( \@placeholders, [qw(HEAD HTML CODE1)],
    'premise: the centre placeholders are exactly HEAD, HTML and CODE1, in order' );

my @rail_pairs = $html =~
  /editor-rail-name">([A-Z0-9]+)<\/span> <span class="editor-rail-state">([^<]+)<\/span>/g;
my ( @rail_names, %rail_state );
while (@rail_pairs) {
    my ( $name, $state ) = splice( @rail_pairs, 0, 2 );
    push @rail_names, $name;
    $rail_state{$name} = $state;
}
is_deeply(
    \@rail_names,
    [qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1)],
    'premise: the rail parse reads every section, in page order'
);
is_deeply(
    [ @rail_state{qw(ICON BOOKMARK NOTE)} ],
    [ ('missing') x 3 ],
    'premise: ICON, BOOKMARK and NOTE stand missing in the rail'
);
ok( !( grep { my $n = $_; grep { $_ eq $n } qw(ICON BOOKMARK NOTE) } @placeholders ),
    'premise: none of ICON, BOOKMARK or NOTE holds a centre placeholder' );

# The parse guard: the welcome paragraph is read whole before
# any sentence in it is judged, so the pins below can never
# pass on a partial read.
my ($paragraph) = $html =~ /<p>(On a fresh install.*?)<\/p>/s;
ok( defined $paragraph
      && index( $paragraph, 'an empty STASH block.' ) >= 0
      && $paragraph =~ /\.\z/,
    'the parse reads the welcome paragraph complete' );

is( $paragraph, $paragraph_text,
    'the welcome paragraph stands word for word, the corrected sentence in place' );

ok( defined $paragraph && index( $paragraph, $new_sentence ) >= 0,
    'the welcome paragraph names HEAD, HTML and CODE1 in emit order' );

ok( index( $html, $old_sentence ) < 0,
    'the old sentence stands nowhere on the page' );

ok( index( $html, $old_closing ) < 0,
    'the overclaiming closing stands nowhere on the page' );

# The specification: both forms carry the paragraph, and both
# are pinned to the same words.
my $spec_dir = "$Bin/../design/issue349";
my $json_text = do {
    open my $fh, '<', "$spec_dir/spec-issue349-editor-workspace.json"
      or die "Unable to read the specification JSON: $!";
    local $/;
    <$fh>;
};
my $spec = JSON::PP->new->decode($json_text);
is( $spec->{regions}{centre_column}{introduction_card}{paragraph}{text},
    $paragraph_text,
    'the specification JSON carries the paragraph with the corrected sentence' );
ok( index( $json_text, $old_sentence ) < 0,
    'the specification JSON carries the old sentence nowhere' );

my $md_text = do {
    open my $fh, '<', "$spec_dir/spec-issue349-editor-workspace.md"
      or die "Unable to read the specification MD: $!";
    local $/;
    <$fh>;
};
ok( index( $md_text, $new_sentence ) >= 0,
    'the specification MD carries the corrected sentence' );
ok( index( $md_text, $old_sentence ) < 0,
    'the specification MD carries the old sentence nowhere' );

# Issue 526 in the specification: the current welcome entry
# carries the ruled closing and not the overclaim, judged on
# that entry alone - the issue 375 history notes in both
# forms keep the old closing as history, and these pins hold
# them there.
my ($md_current) = grep { /introduction card/ } split /\n/, $md_text;
ok( defined $md_current && index( $md_current, $closing ) >= 0,
    'the specification MD current welcome entry carries the ruled closing' );
ok( defined $md_current && index( $md_current, $old_closing ) < 0,
    'the specification MD current welcome entry carries no overclaim' );
my ($md_history) = grep { /Update, issue 375/ } split /\n/, $md_text;
ok( defined $md_history && index( $md_history, $old_closing ) >= 0,
    'the specification MD issue 375 history note stays' );
my ($json_history) = grep { /issue_375_update/ } split /\n/, $json_text;
ok( defined $json_history && index( $json_history, $old_closing ) >= 0,
    'the specification JSON issue 375 history note stays' );

done_testing();

__END__

=head1 NAME

t/1141-issue378-welcome-sentence.t - the welcome card names the missing sections truly

=head1 PURPOSE

Pin issue 378's one change: the welcome card's middle sentence
names the missing sections in emit order under their true
names - HEAD, HTML and CODE1 - and the conformance
specification carries the same words in both its forms. Issue
526 adds the closing: HEAD, HTML and CODE1 shown below in
place, ICON, BOOKMARK and NOTE in the list on the left, judged
against the placeholders and rail the blank page stages.

=head1 WHY IT EXISTS

As built, the sentence named the sections out of order and
called CODE1 by the name CODE, teaching a fresh user a
section name the product does not carry. A text-only drift
like this is invisible to the structural suites; these pins
hold the sentence, the whole paragraph around it, and the
specification's two forms to the corrected words.

=head1 WHEN TO USE

Run it when the welcome card's text or the specification's
introduction card changes, and beside the editor workspace
suites in any branch proof that touches them.

=head1 HOW TO USE

Run it with prove in the usual way:

  prove -Ilib -Iblib/lib -Iblib/arch t/1141-issue378-welcome-sentence.t

It serves the blank editor from a temporary home and reads
the specification from the repository's design directory.

=head1 WHAT USES IT

Nothing in the product uses it; it is a test-suite instrument
for the issue 378 change, in the family of the editor
workspace pin files.

=head1 EXAMPLES

The corrected sentence, as the built paragraph carries it:

  There is no HEAD, HTML or CODE1 block yet.

=cut
