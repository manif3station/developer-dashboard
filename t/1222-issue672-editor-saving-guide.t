# Issue 672 pins, server half: the editor guide teaches saving,
# truthfully, in every state saving itself can stand in.
#
# Ryan rulings 19 Dec 2026 (issue comment 7871896871), applied
# whole. State is judged the way saving judges it, never by
# block presence alone: a saved or named page saves whatever
# its BOOKMARK says, because the route fills an empty id, so
# missing, empty and whitespace BOOKMARK on a named page all
# read the can-save paragraph and never "cannot save yet". A
# root or transient page with no id cannot save yet; empty and
# whitespace BOOKMARK are no id (AC3 wins over a literal R5).
# A transient page carrying a non-empty BOOKMARK, and the root
# post that saves one, read the can-save paragraph. A skill
# page is read only and carries its own paragraph, never
# either saving state. The guide is static and server
# rendered: "added then removed" means renders, so a render
# with the BOOKMARK removed stands beside the one with it.
# An invalid-id BOOKMARK is a named residual out of this
# ticket: no second validator is demanded of the guide here,
# and its failure words are pinned in the alert file.
#
# Each cell proves its view by the guide's own h2, then judges
# only inside the extracted aside: the h3 list whole, so How
# saving works is final and after How Tab works; the one
# paragraph of the saving section word for word; exactly one
# of the three state paragraphs anywhere in the guide; the
# purpose line still standing in the How Tab works section
# (R9, and t/1164 is repinned to judge it there, not as the
# guide's last paragraph); and the saving paragraph as the
# guide's last paragraph. Nothing outside the aside - a
# script string, a comment, the rail - can satisfy a pin.
#
# Neighbours swept for the old ending (R10): t/1164 claimed
# the purpose line as the last paragraph and is repinned in
# this branch. t/1128, t/1143, t/1187, t/1190, t/1196 and
# t/1204 quote the purpose line or How Tab works in place,
# none claims the guide ends there, so none is changed. The
# issue 349 conformance specification did claim the old
# ending, seven guidance elements in both forms, so both
# forms move to nine in this branch and t/1163 judges the
# new pair; t/1124 reads the JSON form and counts the panel
# from it, so it reds until the section lands and greens
# with it, styling judged there.
# Guide/Pages.pod and docs/images/editor-phone-session.txt
# quote the guide and are Tim's paper, reported not edited.
#
# The alert words, including the default install where a
# root no-id autosave meets the 403 transient refusal before
# any 409, stand in t/1223-issue672-editor-saving-alerts.t.
# This file is CPAN-safe: no node, no browser.
#
# Run record, master cd054387009f, before implementation:
# 98 tests, 48 red, 50 green. Every red is the missing
# section, four per cell across all twelve cells (final
# section, saving paragraph, exactly one state, guide ends
# with it); every premise, view heading and purpose line
# control green, the transient query render saving nothing
# and the root post standing on disk included.

use strict;
use warnings;

use File::Basename qw(dirname);
use File::Path qw(make_path);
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

plan tests => 98;

my $CANNOT =
    'This page cannot save yet. Add a BOOKMARK first - it names '
  . 'the page and where it is saved. After that, edits save '
  . 'automatically when you move out of the editor, and Save '
  . 'page saves straight away.';
my $CAN =
    'Edits save automatically when you move out of the editor, '
  . 'and Save page saves straight away.';
my $SKILL =
    'This is a skill page. Skill pages are read only, so edits '
  . 'here are not saved.';
my $PURPOSE =
    'Each section that is not on this page yet carries a '
  . 'purpose line in the section list; long runs of code blocks '
  . 'share one.';
my $SEP = ':' . ( '-' x 80 ) . ':';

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

sub _request {
    my (%args) = @_;
    my $r = $app->handle(
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1' },
        %args,
    );
    return ( $r->[0], _drain( $r->[2] ) // '' );
}

sub _get { return _request( path => $_[0] ) }

sub _escape {
    my ($text) = @_;
    $text =~ s/([^A-Za-z0-9\-._~])/sprintf '%%%02X', ord $1/ge;
    return $text;
}

sub _post_edit {
    my ( $path, $instruction ) = @_;
    return _request(
        path   => $path,
        method => 'POST',
        body   => 'mode=edit&instruction=' . _escape($instruction),
    );
}

# One render, judged whole inside its guide aside. Eight
# assertions, the same eight for every cell.
sub _pin_guide {
    my ( $label, $status, $html, $h2, $expected ) = @_;
    is( $status, 200, "$label: premise, the editor serves" );

    my ($guide) = $html =~ /(<aside class="editor-guide">.*?<\/aside>)/s;
    ok( defined $guide, "$label: premise, the guide aside stands" );
    $guide = defined $guide ? $guide : '';

    my ($got_h2) = $guide =~ /<h2>(.*?)<\/h2>/s;
    is( $got_h2 // '', $h2, "$label: the guide heading proves the view" );

    my @h3 = $guide =~ /<h3>(.*?)<\/h3>/gs;
    is_deeply( \@h3, [ 'How Tab works', 'How saving works' ],
        "$label: How saving works is the final section, after How Tab works" );

    my ($saving) = $guide =~ /<h3>How saving works<\/h3>(.*?)<\/aside>/s;
    my @saving_paras = defined $saving ? $saving =~ /<p[^>]*>(.*?)<\/p>/gs : ();
    is_deeply( \@saving_paras, [$expected],
        "$label: the saving section is one paragraph, word for word" );

    my @states = grep { index( $guide, $_ ) >= 0 } ( $CANNOT, $CAN, $SKILL );
    is_deeply( \@states, [$expected],
        "$label: exactly one saving state in the guide, never both" );

    my ($tab) = $guide =~ /<h3>How Tab works<\/h3>(.*?)(?:<h3>How saving works<\/h3>|<\/aside>)/s;
    ok( defined $tab && index( $tab, $PURPOSE ) >= 0,
        "$label: the purpose line still stands in How Tab works, unchanged" );

    my @paras = $guide =~ /<p[^>]*>(.*?)<\/p>/gs;
    is( @paras ? $paras[-1] : '', $expected,
        "$label: the guide ends with the saving paragraph" );
    return;
}

# Fresh root, default install, before anything is saved.
_pin_guide( 'fresh root, no BOOKMARK', _get('/'),
    'Getting started', $CANNOT );

# A saved page with its BOOKMARK, the ordinary existing page.
$store->save_page(
    Developer::Dashboard::PageDocument->new(
        id          => 'saved672',
        title       => 'Saved 672',
        description => 'A note body',
        layout      => { body => '<p>saved-672</p>' },
        state       => { project => 'demo' },
    )
);
_pin_guide( 'saved page with BOOKMARK', _get('/app/saved672/edit'),
    'This page', $CAN );

# Named pages whose BOOKMARK is missing, empty or whitespace,
# raw on disk as a user removing or clearing the block leaves
# them. The route fills the id and saving accepts, so the
# guide must never deny the save.
for my $case (
    [ 'named672none',  undef,            'named page, BOOKMARK removed' ],
    [ 'named672empty', 'BOOKMARK:',      'named page, BOOKMARK empty' ],
    [ 'named672space', 'BOOKMARK:    ',  'named page, BOOKMARK whitespace' ],
  )
{
    my ( $id, $bookmark, $label ) = @$case;
    my $file = $store->page_file($id);
    make_path( dirname($file) );
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} "TITLE: Named 672\n$SEP\n"
      . ( defined $bookmark ? "$bookmark\n$SEP\n" : '' )
      . "HTML: <p>$id</p>\n"
      or die "write $file: $!";
    close $fh or die "close $file: $!";
    _pin_guide( $label, _get("/app/$id/edit"), 'This page', $CAN );
}

# A skill page, staged as an installed skill shipping its own
# dashboards folder (the t/1191 shape). Read only, so neither
# saving paragraph may stand.
{
    my $dir = File::Spec->catdir( $home, '.developer-dashboard',
        'skills', 'skill672', 'dashboards' );
    make_path($dir);
    my $file = File::Spec->catfile( $dir, 'page672' );
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh}
        "TITLE: Skill 672\n$SEP\nBOOKMARK: skill672/page672\n$SEP\n"
      . "HTML: <p>skill-672</p>\n"
      or die "write $file: $!";
    close $fh or die "close $file: $!";
    _pin_guide( 'skill page', _get('/app/skill672/page672/edit'),
        'This page', $SKILL );
}

# Transient renders. Transient URLs are allowed only inside
# this block, so a no-id instruction renders its editor
# instead of meeting the default 403; the default refusal
# itself is the alert file's cell, in both environment states.
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $base = "TITLE: Transient 672\n$SEP\n";
    my $tail = "HTML: <p>transient-672</p>\n";
    _pin_guide( 'transient, no BOOKMARK',
        _post_edit( '/', $base . $tail ), 'This page', $CANNOT );
    _pin_guide( 'transient, BOOKMARK empty',
        _post_edit( '/', $base . "BOOKMARK:\n$SEP\n" . $tail ),
        'This page', $CANNOT );
    _pin_guide( 'transient, BOOKMARK whitespace',
        _post_edit( '/', $base . "BOOKMARK:    \n$SEP\n" . $tail ),
        'This page', $CANNOT );

    # A transient page carrying a non-empty BOOKMARK, truly
    # transient: the instruction rides the query, so no post
    # saves it. The server would save that post, so the guide
    # reads can-save.
    my $with = $base . "BOOKMARK: transient672\n$SEP\n" . $tail;
    _pin_guide(
        'transient, non-empty BOOKMARK',
        _request(
            path  => '/',
            query => 'mode=edit&instruction=' . _escape($with),
        ),
        'This page', $CAN
    );
    ok( !-e $store->page_file('transient672'),
        'transient, non-empty BOOKMARK: premise, the query render saved nothing' );

    # Added then removed, as renders (the guide is static): the
    # same page without its BOOKMARK cannot save yet again.
    _pin_guide( 'transient, BOOKMARK added then removed',
        _post_edit( '/', $base . $tail ), 'This page', $CANNOT );
}

# The root post with a BOOKMARK saves and renders the saved
# page; noted as its own cell because it is the render a user
# adding a BOOKMARK and saving actually meets.
{
    my $instruction =
        "TITLE: Root 672\n$SEP\nBOOKMARK: root672\n$SEP\n"
      . "HTML: <p>root-672</p>\n";
    _pin_guide( 'root post with BOOKMARK, saved render',
        _post_edit( '/', $instruction ), 'This page', $CAN );
    my $file = $store->page_file('root672');
    my $disk = '';
    if ( open my $fh, '<', $file ) { local $/; $disk = <$fh> // ''; close $fh }
    ok( index( $disk, 'root-672' ) >= 0,
        'root post with BOOKMARK: premise, the page stands saved on disk' );
}

__END__

=head1 NAME

t/1222-issue672-editor-saving-guide.t - pins for the How saving works guide section in every saving state

=head1 PURPOSE

Pin that the editor guide ends with "How saving works" after
How Tab works, carrying exactly one truthful paragraph: cannot
save yet for a fresh or transient page with no id, empty and
whitespace BOOKMARK included; the can-save paragraph for saved,
named and BOOKMARK-carrying pages, a named page whatever its
BOOKMARK says; and the read-only paragraph for a skill page,
never either saving state.

=head1 WHY IT EXISTS

Issue 672: the guide taught blocks and Tab and never mentioned
saving, so a fresh page's first autosave failed unexplained.
Ryan's rulings of 19 Dec 2026 judged the state the way saving
judges it, after the gap check showed the two-state model false
on named and skill pages.

=head1 WHEN TO USE

Run when the editor guide, its section states, or what saving
accepts changes, and as part of the issue 672 branch proof.

=head1 HOW TO USE

Run it with prove from the repository root. It serves fresh,
saved, named, skill and transient editors from a temporary
home, in process, with no node and no browser.

=head1 WHAT USES IT

The issue 672 test branch, and the branch proofs that run the
t/ suite. The alert half stands in
t/1223-issue672-editor-saving-alerts.t.

=head1 EXAMPLES

    prove -Ilib t/1222-issue672-editor-saving-guide.t

=cut
