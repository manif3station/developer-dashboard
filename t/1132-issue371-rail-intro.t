# Issue 371 pins: the rail intro claims no mark the page lacks.
#
# The Editor Workspace rail's intro paragraph ends by telling
# a new user that the sections they need are marked. Nothing
# on the page marks need - the chips carry state words and the
# one highlighted entry marks the section in hand - so the
# sentence sends the reader looking for a mark that is not
# there. The ticket removes that sentence and replaces it
# with nothing: the intro stands as the one order sentence
# the approved design carries. These pins hold the served
# intro to that one sentence word for word, hold the marked
# claim off the page whole, and hold the conformance
# specification's two forms to the same one sentence.

use strict;
use warnings;

use File::Temp qw(tempdir);
use JSON::PP ();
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

my $ORDER_SENTENCE =
  'Sections are emitted in this order: TITLE, ICON, HEAD, BOOKMARK, NOTE, STASH, HTML, then CODE1 upward.';
my $MARKED_SENTENCE = 'The ones a new user needs are marked.';

my ( $status, $html ) = _get('/');

# The fixture's own hygiene: an inherited bookmarks directory
# would stand in for the temporary home's page store, and a
# saved index there would turn the blank editor into a
# redirect. The setup deletes the variable; this pin keeps
# the deletion load-bearing wherever the variable is
# inherited.
ok( !exists $ENV{DEVELOPER_DASHBOARD_BOOKMARKS},
    'the fixture environment carries no inherited bookmarks directory' );
# The same hygiene for the runtime layers (issue 394, on the
# PR 397 evidence): a layer's saved dashboards/index stands in
# the page lookup path, so an inherited layer turns the blank
# editor into the same redirect. The setup deletes this
# variable too.
ok( !exists $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS},
    'the fixture environment carries no inherited runtime layers' );

is( $status, 200, 'the editor page serves' );

# The parse guard: the intro paragraph is read out of the
# served page before anything is judged on it, so no pin
# below can pass on a failed read.
my ($intro) = $html =~ /<p class="editor-rail-intro">(.*?)<\/p>/s;
ok( defined $intro && length $intro, 'the rail intro paragraph is read from the served page' );

is( $intro, $ORDER_SENTENCE, 'the intro reads exactly the one order sentence, word for word' );
ok( defined $intro && $intro !~ /marked/, 'the intro carries no claim of a mark' );
ok( $html !~ /\Q$MARKED_SENTENCE\E/, 'the marked sentence stands nowhere on the served page' );

like( $html, qr/<h2>Page sections - in page order<\/h2>/, 'the rail heading stands' );
my @entries = $html =~ /<a class="editor-rail-entry/g;
is( scalar @entries, 8, 'the rail still carries its eight section entries' );

# The conformance specification's two forms carry the same
# paragraph; both are pinned to the same one sentence.
my $spec = JSON::PP->new->decode( _slurp("$repo/design/issue349/spec-issue349-editor-workspace.json") );
is( $spec->{regions}{left_rail}{intro_paragraph}{text}, $ORDER_SENTENCE,
    'the specification JSON intro text is the one order sentence' );
my $spec_md = _slurp("$repo/design/issue349/spec-issue349-editor-workspace.md");
ok( $spec_md =~ /\Q"$ORDER_SENTENCE"\E/, 'the specification MD carries the one order sentence' );
ok( $spec_md !~ /\Q$MARKED_SENTENCE\E/, 'the specification MD carries no marked sentence' );

done_testing();

__END__

=head1 NAME

t/1132-issue371-rail-intro.t - pins for issue 371: the rail intro claims no mark the page lacks

=head1 PURPOSE

Hold the Editor Workspace rail's intro paragraph to the one
order sentence the approved design carries, with the sentence
claiming the needed sections are marked removed and nothing
in its place, on the served page and in the conformance
specification's two forms.

=head1 WHY IT EXISTS

The intro told a new user the sections they need are marked,
and nothing on the page marks need. A reader who trusts the
intro goes looking for the mark and finds none. The pin set
keeps the claim from returning to either surface.

=head1 WHEN TO USE

Run it whenever the rail intro, the rail builder or the
conformance specification changes, and as part of the
neighbouring editor workspace set.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1132-issue371-rail-intro.t

=head1 WHAT USES IT

Nothing in the product uses it; it is a test. The ticket for
issue 371 and the design loop's fourth-pass after mock are
its authority.

=head1 EXAMPLES

The intro as served at master read "...then CODE1 upward.
The ones a new user needs are marked." and the intro and
specification tests failed; at the built head the paragraph
is the order sentence alone and the file is whole. With an
inherited DEVELOPER_DASHBOARD_BOOKMARKS directory holding a
saved index, the page answered a redirect instead of the
blank editor until the fixture setup deleted the variable.

=cut
