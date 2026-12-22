# Issue 671 pins: the blank editor card claims only what it
# knows. Ada pass 31: the card said "Start your first page" on
# "a fresh install" even at the root of an established install
# with saved pages and no index, which reads as if the saved
# work were gone. The card now says this editor is blank, in
# Ada's exact strings, in every blank state, and nothing else
# moves: same blocks, rail, placeholders, guidance, and the
# existing-page card word for word.
#
# Scope boundary (ticket Requirement 9, Ryan ruling): the HTML
# placeholder state line "Missing - needed for a first page"
# stands outside the card, as mocked. These pins judge the
# card only, so the no-first-page assertions are scoped to the
# extracted card section, never the whole page, and the
# placeholder is neither required nor forbidden here.
#
# Every pin and spec quoting the old card moves in the same
# change. The test quoters (t/1107, t/1124, t/1141, t/1190,
# t/1196) are moved with these pins; the design specification
# (design/issue349, both forms) and the product string are the
# implementation side, judged here by current entry, with old
# words allowed in the specification only on a history or
# update line. Eyeball at least 99 percent, desktop and phone,
# is Ada's gate, not claimed here.

use strict;
use warnings;

use File::Basename qw(dirname);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;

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

my $HEADING = 'Start a new page - here is what you actually have';
my $PARA =
    'This blank editor contains only two blocks: a TITLE block and '
  . 'an empty STASH block. There is no HEAD, HTML or CODE1 block yet. '
  . 'HEAD, HTML and CODE1 are shown below in place, so you can add '
  . 'them in order. ICON, BOOKMARK and NOTE are in the section list.';
my $CARD =
    '<section class="editor-intro"><h1>' . $HEADING . '</h1><p>'
  . $PARA . '</p></section>';
my $EXISTING =
    '<section class="editor-intro"><h1>Editing this page</h1><p>'
  . 'This page already holds its own blocks. They stand below in the '
  . 'order they are emitted, and the section list carries the state '
  . 'of every section it lists, on the page or not.</p></section>';
my @OLD = (
    'Start your first page - here is what you actually have',
    'On a fresh install the blank editor contains',
);

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
chdir $home or die "chdir $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth => $auth, config => $config, pages => $store, sessions => $sessions );

sub get {
    my ( $path, $query ) = @_;
    my $r = $app->handle(
        path => $path, query => $query // '',
        remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
    my $body = $r->[2] // '';
    if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return ( $r->[0], ref $body ? '' : $body );
}
sub card { $_[0] =~ m{(<section class="editor-intro">.*?</section>)}s ? $1 : '' }
sub count { my ( $h, $n ) = @_; my $c = 0; $c++ while $h =~ /\Q$n\E/g; $c }

sub pin_blank {
    my ( $label, $status, $html ) = @_;
    is( $status, 200, "$label: the editor serves" );
    my @placeholders =
      $html =~ /editor-block-missing" data-section="([A-Z0-9]+)"/g;
    is_deeply( \@placeholders, [qw(HEAD HTML CODE1)],
        "$label: premise, HEAD HTML CODE1 placeholders in place, in order" );
    is( count( $html, '<section class="editor-intro">' ), 1,
        "$label: exactly one intro card stands" );
    is( card($html), $CARD,
        "$label: the intro card whole, exact heading and paragraph" );
    ok( card($html) !~ /first page|fresh install/i,
        "$label: the card claims neither first page nor fresh install" );
    is( count( $html, $OLD[0] ) + count( $html, $OLD[1] ), 0,
        "$label: the old card stands nowhere on the page" );
    return;
}

# Fresh install: no page saved anywhere in this home yet.
ok( !-e $store->page_file('index'), 'premise: no index page stands' );
my ( $s1, $fresh ) = get('/');
pin_blank( 'fresh root', $s1, $fresh );
ok( index( $fresh, '<h2>Getting started</h2>' ) >= 0
      && index( $fresh,
        '<strong>Your starting point:</strong> 2 blocks present (TITLE and STASH). ICON, HEAD, BOOKMARK, NOTE, HTML and CODE1 are not created yet.' ) >= 0
      && index( $fresh, '<h3>How Tab works</h3>' ) >= 0,
    'fresh root: guidance unchanged, Getting started, starting point, How Tab works' );

# Established install, no index: the defect state itself. The
# saved page is proven saved and served before the root is read,
# so the root cell cannot pass on a fresh home in disguise.
my $sep  = ':' . ( '-' x 80 ) . ':';
my $file = $store->page_file('workspacepage');
make_path( dirname($file) );
open my $fh, '>:raw', $file or die $!;
print $fh "BOOKMARK: workspacepage\n$sep\nTITLE: Workspace Page\n$sep\nHTML: <p>SAVED671</p>\n";
close $fh or die $!;
my ( $s2, $existing ) = get('/app/workspacepage/edit');
is( $s2, 200, 'premise: the saved page serves' );
ok( index( $existing, 'SAVED671' ) >= 0,
    'premise: the saved work stands in its editor' );
is( count( $existing, '<section class="editor-intro">' ), 1,
    'existing page: exactly one intro card stands' );
is( card($existing), $EXISTING,
    'existing page: intro card unchanged, word for word' );
ok( !-e $store->page_file('index'), 'premise: still no index page' );
my ( $s3, $root ) = get('/');
pin_blank( 'root with saved page, no index', $s3, $root );
is( card($root), card($fresh),
    'the blank card is one card, fresh or established' );

# A named new editor is issue 698 scope, not the blank root:
# nothing stands at that address, so it takes the exact 698
# missing card, never the existing or blank card, and the GET
# creates nothing.
ok( !-e $store->page_file('other671'),
    'premise: no page stands at the named address' );
my ( $s4, $named ) = get('/app/other671/edit');
is( $s4, 200, 'named new editor serves' );
is( count( $named, '<section class="editor-intro">' ), 1,
    'named new editor: exactly one intro card stands' );
is( card($named),
    '<section class="editor-intro"><h1>This page does not exist yet</h1>'
      . '<p>No page is saved at /app/other671. This is a blank starting point for that address. '
      . 'Check the address if you expected an existing page; save this page to create it here.</p></section>',
    'named new editor: exact whole 698 missing card' );
ok( !-e $store->page_file('other671'),
    'named new editor: the GET created nothing in the store' );

# The card function over its whole reachable state space, so
# any other blank editor is judged and the blank condition
# itself cannot widen or narrow under a wording change. Every
# named section is judged present, present and empty, and
# missing beside the blank shape; CODE01 canonicalises to
# CODE1; and CODE2 and above are judged as they stand today.
my $intro = Developer::Dashboard::Web::App->can('_editor_intro_html');
ok( $intro, 'premise: the intro card function stands' );
my %blank = ( TITLE => 'present', STASH => 'present and empty' );
is( $intro->( {%blank} ), $CARD, 'blank states: the new card exact' );
is( $intro->( { %blank, map { $_ => 'missing' } qw(ICON HEAD BOOKMARK NOTE HTML CODE1) } ),
    $CARD, 'blank states spelled missing: the same card' );
for my $section (qw(ICON HEAD BOOKMARK NOTE HTML CODE1)) {
    is( $intro->( { %blank, $section => 'present' } ), $EXISTING,
        "$section present: not blank, existing card" );
    is( $intro->( { %blank, $section => 'present and empty' } ), $EXISTING,
        "$section present and empty: not blank, existing card" );
}
is( $intro->( { %blank, STASH => 'present' } ), $EXISTING,
    'STASH filled: not blank' );
is( $intro->( { %blank, TITLE => 'present and empty' } ), $EXISTING,
    'TITLE empty: not the seeded blank' );
# Each seeded block missing on its own, absent and spelled
# missing: the other requirement standing cannot answer for
# it, so treating a missing TITLE or STASH as blank reds here.
is( $intro->( { TITLE => 'present' } ), $EXISTING,
    'TITLE present, STASH absent: not blank' );
is( $intro->( { TITLE => 'present', STASH => 'missing' } ), $EXISTING,
    'TITLE present, STASH missing: not blank' );
is( $intro->( { STASH => 'present and empty' } ), $EXISTING,
    'STASH present and empty, TITLE absent: not blank' );
is( $intro->( { TITLE => 'missing', STASH => 'present and empty' } ),
    $EXISTING, 'STASH present and empty, TITLE missing: not blank' );
is( $intro->( {} ), $EXISTING, 'no states: existing card, no claim' );
is( $intro->( { %blank, CODE01 => 'present' } ), $EXISTING,
    'CODE01 present: canonical CODE1, not blank' );
# CODE2 and above, today and unchanged (Requirement 4, no
# behaviour change): the blank condition has never read them,
# so a blank shape carrying CODE2 still takes the blank card.
# That means "only two blocks" is pre-existing and untrue in
# that state, before this ticket and after it; the ticket does
# not fix the condition and these pins do not widen it either
# way. They hold the wording change to wording: a fix that
# quietly moves CODE2 to the existing card reds here.
is( $intro->( { %blank, CODE2 => 'present' } ), $CARD,
    'CODE2 present: blank card today, condition unchanged' );
is( $intro->( { %blank, CODE2 => 'present and empty' } ), $CARD,
    'CODE2 present and empty: blank card today, condition unchanged' );
is( $intro->( { %blank, CODE9999 => 'present' } ), $CARD,
    'CODE9999 present: blank card today, condition unchanged' );

# Requirement 6 census. Product and tests: the old card nowhere,
# this file excepted because it names the forbidden strings.
# The surface is asserted, and a staged offender proves the
# detector bites before its clean answer is believed.
sub offenders {
    my ($text) = @_;
    return grep { index( $text, $_ ) >= 0 } @OLD;
}
is_deeply( [ offenders("x $OLD[0] y") ], [ $OLD[0] ],
    'census detector reds a staged old heading' );
is_deeply( [ offenders("x $OLD[1] y") ], [ $OLD[1] ],
    'census detector reds a staged old paragraph' );
my ( @files, @bad );
for my $dir ( "$Bin/../lib", "$Bin" ) {
    find( { no_chdir => 1, wanted => sub {
        return unless -f $_ && /\.(?:pm|t)\z/;
        return if $_ eq "$Bin/1252-issue671-blank-card-wording.t";
        push @files, $_;
        open my $in, '<:raw', $_ or die "$_: $!";
        local $/;
        my $text = <$in> // '';
        close $in;
        push @bad, $_ if offenders($text);
    } }, $dir );
}
cmp_ok( scalar(@files), '>', 300, 'census surface: product and tests whole' );
is_deeply( \@bad, [], 'no product or test file quotes the old card' )
  or diag explain \@bad;

# The specification, both forms, current entry exact. Old words
# may stand only on a history or update line, never as the
# specified card.
my $spec_dir = "$Bin/../design/issue349";
sub slurp {
    open my $in, '<:raw', $_[0] or die "$_[0]: $!";
    local $/;
    my $t = <$in>;
    close $in;
    return $t // '';
}
my $json_text = slurp("$spec_dir/spec-issue349-editor-workspace.json");
my $spec = JSON::PP->new->decode($json_text);
my $current = $spec->{regions}{centre_column}{introduction_card};
is( $current->{heading}{text},   $HEADING, 'spec JSON current heading exact' );
is( $current->{paragraph}{text}, $PARA,    'spec JSON current paragraph exact' );
my $md_text = slurp("$spec_dir/spec-issue349-editor-workspace.md");
my ($md_current) = grep { /introduction card/ } split /\n/, $md_text;
ok( defined $md_current
      && index( $md_current, $HEADING ) >= 0
      && index( $md_current, $PARA ) >= 0,
    'spec MD current entry carries heading and paragraph exact' );
for my $pair ( [ JSON => $json_text ], [ MD => $md_text ] ) {
    my @stray = grep { offenders($_) && !/issue_\d+_update|Update, issue|history/i }
      split /\n/, $pair->[1];
    is_deeply( \@stray, [],
        "spec $pair->[0]: old card on no line outside history" )
      or diag explain \@stray;
}

# Issue 827: the spec note is carried forward. The issue 611
# update note (history in both forms) recorded that the
# existing-page intro bounds its every-section claim at
# CODE9999; the current word is the issue 827 update note,
# carrying the after sentence exact, and the bounded claim
# stands on no other line as delivered behaviour.
my $after827 =
  'the section list carries the state of every section it lists, on the page or not.';
my $note827 = $spec->{check_notes}{issue_827_update};
ok( defined $note827 && index( $note827, $after827 ) >= 0,
    'spec JSON: issue 827 update note carries the after sentence exact' );
my ($md827) = grep { /Update, issue 827/ } split /\n/, $md_text;
ok( defined $md827 && index( $md827, $after827 ) >= 0,
    'spec MD: issue 827 update line carries the after sentence exact' );
for my $pair ( [ JSON => $json_text ], [ MD => $md_text ] ) {
    my @bound = grep {
        /bounds its every-section claim at CODE9999/
          && !/issue_611_update|Update, issues 598 and 611/
    } split /\n/, $pair->[1];
    is_deeply( \@bound, [],
        "spec $pair->[0]: CODE9999 bound claim only in the 611 history note" )
      or diag explain \@bound;
}

done_testing();

__END__

=head1 NAME

t/1252-issue671-blank-card-wording.t - the blank editor card claims only what it knows

=head1 PURPOSE

Pins issue 671: the blank editor introduction card reads "Start
a new page - here is what you actually have" and "This blank
editor contains only two blocks", exact, at a fresh root and at
the root of an established install with saved pages and no
index, claiming neither first page nor fresh install, with the
existing-page card, guidance and blank condition unchanged, a
named missing editor taking the exact issue 698 missing card,
and no product, test or specification current entry quoting the
old card.

=head1 WHY IT EXISTS

Ada pass 31 captured the root with a saved page still telling
the user they were starting their first page on a fresh
install, which reads as if their pages are gone. The card had
checked only that the editor was blank. These pins hold the
wording to that fact in every blank state, and hold the
boundary: the HTML placeholder line outside the card stands as
mocked and is not judged here.

=head1 WHEN TO USE

Run this file when changing the editor introduction card, the
blank starting point, the root editor route, or the design
specification for the editor workspace.

=head1 HOW TO USE

Run with prove from the repository root, beside t/1107, t/1124,
t/1141, t/1190 and t/1196, which quote the same card.

=head1 WHAT USES IT

The issue 671 branch gates: pin attack, hostile read and the
proof pack. Ada's eyeball at least 99 percent, desktop and
phone, stands separately.

=head1 EXAMPLES

    prove -Ilib t/1252-issue671-blank-card-wording.t

A root with a saved page and no index serves the same card as
a fresh root, and the saved page itself still says "Editing
this page".

=cut
