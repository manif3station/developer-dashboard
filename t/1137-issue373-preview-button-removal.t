# Issue 373 pins: the editor top bar carries one render action.
#
# The Editor Workspace top bar offers Preview and Play, two
# controls with byte-identical click handlers: each sets the
# form mode to render, composes the instruction and submits.
# A fresh user faces a choice that does not exist. The ticket
# removes the Preview button - Preview is the chosen design's
# name, Play is the product's own name for the same render -
# and leaves Play and Save page standing exactly as they are.
# The page script's lookup of the Preview button already
# stands null-guarded, so it stays harmless with the button
# gone; these pins hold that shape, hold the bar to Play and
# Save page alone, and hold the conformance specification's
# top bar to the same one render action.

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

# The parse guard: the top bar's actions block is read whole
# before any button is judged, so the absence pins below can
# never pass on a partial read.
my ($actions) = $html =~ /<div class="editor-topbar-actions">(.*?)<\/div>/s;
my @buttons;
if ( defined $actions ) {
    while ( $actions =~ /<button([^>]*)>([^<]*)<\/button>/g ) {
        my ( $attrs, $text ) = ( $1, $2 );
        my ($id) = $attrs =~ /id="([^"]*)"/;
        push @buttons, { attrs => $attrs, text => $text, id => $id };
    }
}
my $ids_missing = grep { !defined $_->{id} } @buttons;
ok( defined $actions && @buttons && !$ids_missing,
    'the parse reads the top bar actions complete, every button with its id' );

ok( $html !~ /id="editor-preview-button"/,
    'no element on the page carries the Preview button id' );

is( join( ', ', map { $_->{text} } @buttons ),
    'Play, Save page',
    'the top bar buttons in order are Play then Save page, and no other' );

my ($play) = grep { ( $_->{id} // '' ) eq 'play-button' } @buttons;
ok( $play && $play->{attrs} =~ /data-play-url="[^"]+"/,
    'Play stands with its render URL in its data-play-url' );

my ($save) = grep { ( $_->{id} // '' ) eq 'editor-save-button' } @buttons;
ok( $save && $save->{text} eq 'Save page',
    'Save page stands under its own id' );

# The script's lookup of the removed button stays, null-guarded,
# so it remains harmless: the lookup finds nothing and the
# guarded block is skipped.
my $lookup_at = index( $html, q{getElementById('editor-preview-button')} );
ok( $lookup_at >= 0,
    'the page script still carries the Preview button lookup' );
my $guard_at = index( $html, 'if (ddPreviewButton) {' );
ok( $guard_at > $lookup_at && $lookup_at >= 0,
    'the lookup stands null-guarded, so the missing button is skipped' );

# The conformance specification's top bar, in both forms, is
# updated in the same change.
my $spec_json_path = "$Bin/../design/issue349/spec-issue349-editor-workspace.json";
open my $jfh, '<', $spec_json_path or die "cannot read $spec_json_path: $!";
my $spec = JSON::PP->new->decode( do { local $/; <$jfh> } );
close $jfh;
my $top_bar = $spec->{regions}{top_bar};

is( join( ', ', @{ $top_bar->{counts}{button_texts_in_order} } ),
    'Save page',
    'the specification top bar counts name Save page alone' );
ok( $top_bar->{counts}{buttons} == 1
      && !( grep { ( $_->{text} // '' ) eq 'Preview' } @{ $top_bar->{elements} } )
      && $top_bar->{role} !~ /preview/i,
    'the specification top bar carries one button and no Preview element or role' );

my $spec_md_path = "$Bin/../design/issue349/spec-issue349-editor-workspace.md";
open my $mfh, '<', $spec_md_path or die "cannot read $spec_md_path: $!";
my $spec_md = do { local $/; <$mfh> };
close $mfh;
my ($buttons_line) = $spec_md =~ /^- Buttons, in order: (.*)$/m;
ok( defined $buttons_line
      && $buttons_line =~ /Save page/
      && $buttons_line !~ /Preview/,
    'the specification text names Save page as the top bar button, with no Preview' );

done_testing();

__END__

=head1 NAME

1137-issue373-preview-button-removal.t - pins for the Editor Workspace top bar carrying one render action

=head1 PURPOSE

Pin the removal of the Preview button from the Editor Workspace top
bar: the bar carries Play and Save page and no Preview control, Play
keeps the render action whole, the page script's lookup of the
removed button stays null-guarded and harmless, and the conformance
specification's top bar is updated in the same change.

=head1 WHY IT EXISTS

Issue 373: Preview and Play were the same action under two names -
byte-identical click handlers setting the form mode to render,
composing the instruction and submitting - so a fresh user faced a
choice that did not exist. Preview is the chosen design's name for
the action and Play is the product's own name, the one the user also
meets on the rendered page. The ticket removes Preview and keeps
Play. Without pins, the button could return in a later top bar edit,
or the script's lookup could lose its guard and throw on every page
load once the button is gone.

=head1 WHEN TO USE

Run it when the editor top bar, the page script's button lookups, or
the conformance specification's top bar region changes.

=head1 HOW TO USE

    prove -lv t/1137-issue373-preview-button-removal.t

It builds the blank editor in a temporary home and reads the served
page and the in-tree specification; it needs no network and no
fixture files beyond the repository.

=head1 WHAT USES IT

The full test suite through the ordinary prove run over t/, and the
issue 373 branch's verification.

=head1 EXAMPLES

The parse guard stands first among the bar judgements, so the
absence pins can never pass on a partial read:

    ok( defined $actions && @buttons && !grep { !defined $_->{id} } @buttons,
        'the parse reads the top bar actions complete, every button with its id' );

=cut
