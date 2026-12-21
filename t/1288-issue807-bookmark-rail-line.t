# Issue 807 pins: the missing BOOKMARK rail line teaches its
# real job. Ada pass 43: "A saved link that appears on the
# page." becomes "The name this page is saved under." exact,
# one wording line only. Present and empty states, every other
# rail line, the saving guidance and the save-failed message
# stand as master. The after line deliberately claims neither
# that BOOKMARK is always required before saving nor that it
# is always the route id (issue 672: a saved or named page
# saves whatever its BOOKMARK says); the exact-string cells
# are that guard. The issue349 spec current entry carries the
# after line; its issue 370 history notes stay history.
# Desktop and phone serve this one document (viewport meta
# pinned); the rendered eyeball at least 99 percent against
# Ada's after mock, desktop and phone, is the later gate
# through Ryan, never claimed here.

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use JSON::XS ();
use Test::More tests => 24;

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

my $AFTER = 'The name this page is saved under.';
my $BEFORE = 'A saved link that appears on the page.';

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

my $r = $app->handle(
    path        => '/',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1' },
);
my ( $status, $html ) = ( $r->[0], _drain( $r->[2] ) );
$html = defined $html ? $html : '';

is( $status, 200, 'premise: the blank editor serves at the root route' );

my ($rail) = $html =~ /(<nav class="editor-rail".*?<\/nav>)/s;
$rail = defined $rail ? $rail : '';
my ( %purpose, %chip );
while ( $rail =~ /<a class="editor-rail-entry[^"]*"[^>]*>(.*?)<\/a>/gs ) {
    my $entry = $1;
    next unless $entry =~ /editor-rail-name">\s*([A-Z0-9]+)\s*<\/span>\s*<span class="editor-rail-state[^"]*">(.*?)<\/span><span class="editor-rail-purpose">(.*?)<\/span>/s;
    ( $chip{$1}, $purpose{$1} ) = ( $2, $3 );
}

is( join( ' ', sort keys %purpose ),
    'BOOKMARK CODE1 HEAD HTML ICON NOTE STASH TITLE',
    'premise: the purpose parse reads all eight sections' );
is( $chip{BOOKMARK} // '', 'missing',
    'premise: the fresh page BOOKMARK really is missing' );

is( $purpose{BOOKMARK} // '', $AFTER,
    'missing BOOKMARK reads exact: The name this page is saved under.' );
is( index( $html, $BEFORE ), -1,
    'the old line stands nowhere in the served page' );

is( $purpose{ICON} // '', 'An icon for the page - click to add it, Tab never creates it',
    'guard: ICON line unchanged' );
is( $purpose{HEAD} // '', 'Browser and search settings - click to add it, Tab never creates it',
    'guard: HEAD line unchanged' );
is( $purpose{NOTE} // '', 'A note kept with the page.', 'guard: NOTE line unchanged' );
is( $purpose{STASH} // '', 'Already on this page, empty', 'guard: STASH line unchanged' );
is( $purpose{HTML} // '', 'The visible page content.', 'guard: HTML line unchanged' );
is( $purpose{CODE1} // '', 'First code block, then CODE2, CODE3, CODE4 upward',
    'guard: CODE1 line unchanged' );
like( $purpose{TITLE} // '', qr/\AAlready on this page: /,
    'guard: present TITLE still quotes its first line' );

like( $html,
    qr/\QThis page cannot save yet. Add a BOOKMARK first - it names the page and where it is saved. After that, edits save automatically when you move out of the editor, and Save page saves straight away.\E/,
    'guard: How saving works guidance exact as master' );
like( $html,
    qr/\QSave failed: this page has no BOOKMARK yet. Add a BOOKMARK first - it names the page and where it is saved - then save again. The edit is still here.\E/,
    'guard: save-failed message exact as master' );
like( $html, qr/<meta name="viewport" content="width=device-width, initial-scale=1">/,
    'one served document for desktop and phone: viewport meta stands' );

# Any missing-BOOKMARK page, and the present states, through
# the real section reader and rail renderer.
sub rail_purposes {
    my ($source) = @_;
    my ( $states, $first, $bodies ) =
      Developer::Dashboard::Web::App::_editor_section_states($source);
    my $out =
      Developer::Dashboard::Web::App::_editor_rail_html( $states, $first, $bodies );
    my %p;
    while ( $out =~ /<span class="editor-rail-name">(\w+)<\/span>.*?<span class="editor-rail-purpose">(.*?)<\/span>/gs ) {
        $p{$1} = $2;
    }
    return \%p;
}

my $missing = rail_purposes("TITLE: My Page\n:-----:\nHTML:\n<p>x</p>\n");
is( $missing->{BOOKMARK} // '', $AFTER,
    'any missing-BOOKMARK page reads the after line exact' );
is( $missing->{NOTE} // '', 'A note kept with the page.',
    'guard: neighbouring missing NOTE unchanged on that page' );

my $present = rail_purposes(
    "TITLE: My Page\n:-----:\nBOOKMARK:\nmy-page\n:-----:\nHTML:\n<p>x</p>\n");
is( $present->{BOOKMARK} // '', 'Already on this page',
    'present BOOKMARK still reads Already on this page' );

my $empty = rail_purposes(
    "TITLE: My Page\n:-----:\nBOOKMARK:\n:-----:\nHTML:\n<p>x</p>\n");
is( $empty->{BOOKMARK} // '', 'Already on this page, empty',
    'present and empty BOOKMARK unchanged' );

# Spec current truth, history preserved. Current cells read
# the entry table itself, never the whole document, so the
# history note cannot green them.
my $root = File::Spec->catdir( $Bin, '..' );
my $slurp = sub {
    open my $fh, '<', $_[0] or die "read $_[0]: $!";
    my $t = do { local $/; <$fh> };
    close $fh;
    return defined $t ? $t : '';
};
my $spec = JSON::XS->new->decode( $slurp->( File::Spec->catfile(
    $root, 'design', 'issue349', 'spec-issue349-editor-workspace.json' ) ) );
my $md = $slurp->( File::Spec->catfile(
    $root, 'design', 'issue349', 'spec-issue349-editor-workspace.md' ) );

my ($entry) = grep { ( $_->{name} // '' ) eq 'BOOKMARK' }
  @{ $spec->{regions}{left_rail}{entries} || [] };
is( $entry ? ( $entry->{description} // '' ) : '', $AFTER,
    'spec: JSON current BOOKMARK entry carries the after line exact' );
is( index( JSON::XS->new->canonical->encode( $spec->{regions}{left_rail} || {} ), $BEFORE ),
    -1, 'spec: old line stands nowhere in the JSON current rail' );
like( $md, qr/^\| 4 \| BOOKMARK \| missing \| \Q$AFTER\E \|$/m,
    'spec: markdown entry table row 4 carries the after line exact' );
like( $spec->{check_notes}{issue_370_update} // '', qr/\Q$BEFORE\E/,
    'history: JSON issue 370 update note keeps the old line as history' );
like( $md, qr/^Update, issue 370 .*\Q$BEFORE\E/m,
    'history: markdown issue 370 update note keeps the old line as history' );

__END__

=head1 NAME

t/1288-issue807-bookmark-rail-line.t - pins for the missing BOOKMARK rail line teaching its real job

=head1 PURPOSE

Pin that a missing BOOKMARK reads "The name this page is
saved under." exact, fresh and on any missing-BOOKMARK page,
that present and empty states, every other rail line, the
saving guidance and the save-failed message stand as master,
and that the issue349 spec current entry carries the after
line while its issue 370 history notes stay history.

=head1 WHY IT EXISTS

Ada pass 43: the rail taught BOOKMARK the wrong job, a saved
link shown on the page, while How saving works on the same
screen said it names the page and where it is saved. Without
a pin the line could drift back, or a fix could move a
neighbouring line, the guidance, or the spec history, with
no test naming it. The exact string also guards against a
claim that BOOKMARK is always required before saving or
always the route id, which issue 672 shows is not true.

=head1 WHEN TO USE

Run this file when the rail state-line builder, the saving
guidance, or the issue349 editor workspace spec changes.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1288-issue807-bookmark-rail-line.t

It serves the blank editor from a fixture home, renders
missing, present and empty BOOKMARK rails through the real
section reader, and reads the spec pair. Desktop and phone
serve the one document; the rendered eyeball against Ada's
after mock is a separate gate, not this file.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/, beside
t/1131, t/1135 and t/1142, whose BOOKMARK cells move to the
same after line in this change.

=head1 EXAMPLES

Master at b257856deafc fails the after-line, old-line-absent
and spec-current cells and passes every guard; the one-string
change plus the spec current entry passes all 24. A fix that
also rewrote the issue 370 history notes fails the history
cells.

=cut
