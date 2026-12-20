# Issue 686 pins: root editor identity once, in the topbar.
# Counts per response, never presence: a presence assertion is
# how the duplicate user span and duplicate id="logout-url"
# shipped. Ada after mock: design/issue686-after-mock
# 9eb221d3, picture on the issue. Eyeball 99 percent desktop
# and phone is Ada's gate, not claimed here. Test number 1227
# assigned by Ryan. No coverage gate.
use strict;
use warnings;
use Config ();
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use URI::Escape qw(uri_escape);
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

$ENV{PERL5LIB} = join $Config::Config{path_sep}, "$Bin/../lib",
  "$Bin/../blib/lib", "$Bin/../blib/arch",
  grep { length } ( $ENV{PERL5LIB} // '' );
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{USER} = 'admin686';
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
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

# Fixtures raw: text mode puts CRLF on disk on Windows and
# the product reader is raw, so byte-exact cells false-red.
my $sep  = ':' . ( '-' x 80 ) . ':';
my $file = $store->page_file('page686');
make_path( dirname($file) );
open my $fh, '>:raw', $file or die $!;
my $staged686 = "BOOKMARK: page686\n$sep\nHTML: <p>MARK686</p>\n";
print $fh $staged686;
close $fh or die $!;

$auth->add_user( username => 'helper686', password => 'helper-pass-123' );
my $session = $sessions->create(
    username => 'helper686', role => 'helper', remote_addr => '10.0.0.2' );
my $cookie = 'dashboard_session=' . $session->{session_id};

sub req {
    my (%args) = @_;
    my $r = $app->handle(%args);
    my $body = $r->[2] // '';
    $body = '' if ref $body;
    return ( $r->[0], $body, $r->[3] || {} );
}
sub admin  { req( remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' }, @_ ) }
sub helper { req( remote_addr => '10.0.0.2',
    headers => { host => '10.0.0.3:7890', cookie => $cookie }, @_ ) }
sub count { my ( $h, $n ) = @_; my $c = 0; $c++ while $h =~ /\Q$n\E/g; $c }
sub topbar { $_[0] =~ m{(<header class="editor-topbar">.*?</header>)}s ? $1 : '' }
# Strip plus its wiring script, up to the workspace: identity
# anywhere in that span is the defect, script included.
sub strip {
    my ($b) = @_;
    return '' unless $b =~ /class="dd-top-chrome"/;
    my $s = substr( $b, index( $b, 'class="dd-top-chrome"' ) );
    my $e = index( $s, 'class="editor-workspace"' );
    return $e >= 0 ? substr( $s, 0, $e ) : $s;
}
my $USER   = 'class="user-name-and-icon"';
my $LOGOUT = 'id="logout-url"';

# Helper root editor.
{
    my ( $code, $b ) = helper( path => '/', query => '' );
    is( $code, 200, 'helper root editor answers 200' );
    ok( topbar($b) ne '' && strip($b) ne ''
          && count( $b, 'class="editor-workspace"' ) == 1
          && index( $b, 'class="editor-workspace"' )
             > index( $b, 'class="dd-top-chrome"' ),
        'premise: topbar, strip and editor-workspace sentinel stand in order' );
    is( count( $b, $USER ), 1, 'helper root: user span exactly once' );
    ok( count( topbar($b), $USER ) == 1 && topbar($b) =~ /helper686/,
        'helper root: the one user span is the helper, in the topbar' );
    is( count( $b, $LOGOUT ), 1, 'helper root: id logout-url exactly once' );
    like( topbar($b),
        qr{<a href="/logout" id="logout-url" class="editor-topbar-logout">Logout</a>},
        'helper root: Logout keeps topbar shape and href' );
    ok( count( strip($b), $USER ) == 0 && strip($b) !~ /Logout|helper686/,
        'helper root: strip carries no identity at all' );
    ok( count( strip($b), 'id="status-server"' ) == 1
          && count( strip($b), 'id="status-datetime"' ) == 1
          && count( strip($b), 'id="status-on-top"' ) == 1
          && strip($b) =~ /websocket\.js/,
        'helper root: strip machine status and wiring intact' );
    is( count( $b, 'id="play-button"' ), 1, 'helper root: Play exactly once' );
}

# Admin root editor.
{
    my ( $code, $b ) = admin( path => '/', query => '' );
    is( $code, 200, 'admin root editor answers 200' );
    ok( topbar($b) ne '' && strip($b) ne ''
          && count( $b, 'class="editor-workspace"' ) == 1
          && index( $b, 'class="editor-workspace"' )
             > index( $b, 'class="dd-top-chrome"' ),
        'premise: admin topbar, strip and editor-workspace sentinel in order' );
    is( count( $b, $USER ), 1, 'admin root: user span exactly once' );
    ok( count( topbar($b), $USER ) == 1 && topbar($b) =~ /admin686/,
        'admin root: the one user span is the admin, in the topbar' );
    ok( count( $b, $LOGOUT ) == 0 && $b !~ />Logout</,
        'admin root: no Logout anywhere' );
    ok( count( strip($b), $USER ) == 0 && strip($b) !~ /admin686|Logout/
          && count( strip($b), 'id="status-server"' ) == 1
          && count( strip($b), 'id="status-on-top"' ) == 1,
        'admin root: strip status only' );
}

# Root save response: share link stands, identity still once.
{
    my $src = "BOOKMARK: saved686\n$sep\nHTML: <p>SAVED686</p>\n";
    my ( $code, $b ) = helper( path => '/', method => 'POST',
        body => 'mode=edit&instruction=' . uri_escape($src) );
    is( $code, 200, 'helper root save answers 200' );
    ok( count( $b, 'id="share-url"' ) == 1
          && $b =~ m{<a href="/app/saved686/edit" id="share-url">},
        'save: share link once, encoded editor URL' );
    ok( count( $b, $USER ) == 1 && count( $b, $LOGOUT ) == 1
          && count( topbar($b), $LOGOUT ) == 1,
        'save: identity once, in the topbar' );
    is( count( $b, 'id="play-button"' ), 1, 'save: Play exactly once' );
}

# Transient share guard, both ways.
{
    my $tr = "HTML: <p>TRANS686</p>\n";
    {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my ( $code, $b ) = admin( path => '/', method => 'POST',
            body => 'mode=edit&instruction=' . uri_escape($tr) );
        ok( $code == 200 && count( $b, 'id="share-url"' ) == 1
              && $b =~ /token=/,
            'transient allowed: token share link stands once' );
        is( count( $b, $USER ), 1, 'transient allowed: user span once' );
    }
    {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 0;
        my ( $code, $b ) = admin( path => '/', method => 'POST',
            body => 'mode=edit&instruction=' . uri_escape($tr) );
        # Issue 651: a refused unnamed transient stands in the
        # editor at the 403 it earned, typed whole. Identity is
        # still judged on that editor, so this reds unpatched
        # for the duplicate user span, never for the status.
        ok( $code == 403 && topbar($b) ne ''
              && count( $b, 'class="dd-top-chrome"' ) == 1
              && count( $b, 'class="editor-workspace"' ) == 1
              && $b =~ /TRANS686/
              && count( $b, $USER ) == 1
              && count( topbar($b), $USER ) == 1
              && count( $b, 'id="share-url"' ) == 0,
            'transient denied: 403 editor typed whole, user once, no token share' )
          or diag "code=$code user=" . count( $b, $USER )
            . ' chrome=' . count( $b, 'class="dd-top-chrome"' )
            . ' share=' . count( $b, 'id="share-url"' );
    }
}

# Indicators disabled: Logout was never gated by that switch.
{
    $config->save_global_web_settings( no_indicators => 1 );
    my ( $code, $b ) = helper( path => '/', query => '' );
    is( $code, 200, 'no-indicators helper root answers 200' );
    ok( count( $b, $LOGOUT ) == 1 && count( topbar($b), $LOGOUT ) == 1,
        'no-indicators: exactly one Logout, in the topbar' );
    is( count( $b, $USER ), 1, 'no-indicators: user span once' );
    # Blank root, no share, no status, no nav left: an empty
    # bordered strip is orphan furniture.
    is( count( $b, 'class="dd-top-chrome"' ), 0,
        'no-indicators: no empty strip furniture left behind' );
    my $src = "BOOKMARK: saved686\n$sep\nHTML: <p>SAVED686</p>\n";
    my ( $scode, $sb ) = helper( path => '/', method => 'POST',
        body => 'mode=edit&instruction=' . uri_escape($src) );
    ok( $scode == 200 && count( $sb, 'id="share-url"' ) == 1
          && count( $sb, $LOGOUT ) == 1 && count( $sb, $USER ) == 1,
        'no-indicators save: share stands, identity once' );
    ok( strip($sb) eq ''
          || ( count( strip($sb), $USER ) == 0
               && strip($sb) !~ /helper686|Logout/ ),
        'no-indicators save: strip, if it stands, carries no identity' );
    $config->save_global_web_settings( no_indicators => 0 );
}

# Rendered pages unchanged: no editor topbar, chrome owns it.
{
    my ( $code, $b ) = helper( path => '/app/page686', query => '' );
    ok( $code == 200 && $b =~ /MARK686/ && topbar($b) eq '',
        'rendered helper premise: page, no editor topbar' );
    ok( count( $b, $USER ) == 1 && $b =~ /helper686/
          && count( $b, $LOGOUT ) == 1
          && count( $b, 'id="share-url"' ) == 1,
        'rendered helper: identity, Logout and share once each' );
    my ( $acode, $ab ) = admin( path => '/app/page686', query => '' );
    ok( $acode == 200 && count( $ab, $USER ) == 1
          && count( $ab, $LOGOUT ) == 0
          && count( $ab, 'id="share-url"' ) == 1,
        'rendered admin: user and share once, no Logout' );
}

# Named editor unchanged.
{
    my ( $code, $b ) = helper( path => '/app/page686/edit', query => '' );
    ok( $code == 200 && count( $b, 'class="dd-top-chrome"' ) == 0,
        'named editor: no strip, as today' );
    ok( count( $b, $USER ) == 1 && count( $b, $LOGOUT ) == 1
          && count( topbar($b), $LOGOUT ) == 1
          && count( $b, 'id="play-button"' ) == 1,
        'named editor: identity and Play once in topbar' );
}


# Issue 658 combination: inert edit/source and judged mode.
# 658 removed prepare_page from these roads and refuses bad
# mode before any editor; identity must hold exactly once on
# editors, and never leak onto source or the 400.
{
    my ( $code, $b ) = helper( path => '/app/page686/source', query => '' );
    my ( $rcode, $rb ) = helper( path => '/app/page686/source', query => 'mode=render' );
    ok( $code == 200 && $b eq $staged686,
        '658 source: byte-exact staged source, nothing appended' );
    ok( $rcode == 200 && $rb eq $b,
        '658 source: mode=render governs nothing, same source whole' );
    my ( $ecode, $eb ) = helper( path => '/app/page686/edit', query => 'mode=render' );
    ok( $ecode == 200 && count( $eb, 'class="editor-workspace"' ) == 1
          && count( $eb, $USER ) == 1 && count( $eb, $LOGOUT ) == 1
          && count( topbar($eb), $LOGOUT ) == 1 && count( $eb, 'id="play-button"' ) == 1,
        '658 named editor mode=render: editor, identity once in topbar' );
    my ( $pcode, $pb ) = helper( path => '/app/page686/edit', method => 'POST',
        body => 'mode=edit&instruction=' . uri_escape("BOOKMARK: page686\n$sep\nHTML: <p>MARK686</p>\n") );
    ok( $pcode == 200 && count( $pb, 'class="editor-workspace"' ) == 1
          && count( $pb, $USER ) == 1 && count( $pb, $LOGOUT ) == 1,
        '658 named edit POST: editor, identity once' );
    for my $face ( [ root => '/' ], [ named => '/app/page686/edit' ] ) {
        my ( $bcode, $bb ) = helper( path => $face->[1], method => 'POST',
            body => 'mode=bogus686&instruction=' . uri_escape("HTML: <p>X686</p>\n") );
        ok( $bcode == 400 && $bb eq "Invalid mode\n"
              && count( $bb, $USER ) == 0 && count( $bb, 'class="editor-workspace"' ) == 0,
            "658 $face->[0] bad mode: plain 400, no editor or identity" );
    }
    my ( $lcode, $lb ) = helper( path => '/app/page686', query => 'mode=edit' );
    ok( $lcode == 200 && $lb =~ /MARK686/ && topbar($lb) eq ''
          && count( $lb, $USER ) == 1 && count( $lb, $LOGOUT ) == 1
          && count( $lb, 'class="dd-top-chrome"' ) == 1,
        '658 legacy road mode=edit: rendered chrome identity once' );
}

# Faye spot-check: identity-like source, staged inertness,
# governing POST modes. Source is byte-exact even when the
# page itself spells identity; a stripper or an appender reds.
{
    my $like = "BOOKMARK: like686\n$sep\n"
      . 'HTML: <p>helper686 Logout class="user-name-and-icon" id="logout-url"</p>' . "\n";
    my $lf = $store->page_file('like686');
    make_path( dirname($lf) );
    open my $lh, '>:raw', $lf or die $!; print $lh $like; close $lh or die $!;
    my ( $code, $b ) = helper( path => '/app/like686/source', query => '' );
    ok( $code == 200 && $b eq $like,
        'source identity-like text: byte-exact, neither stripped nor appended' );

    # CODE counter staged for real: edit roads +0, render +1.
    my $counter = "$home/counter686.txt";
    ( my $spelled = $counter ) =~ s{\\}{/}g;
    $spelled =~ s{([\\'])}{\\$1}g;  # O'Brien temp path must parse
    my $csrc = "BOOKMARK: count686\n$sep\nHTML: <p>COUNT686</p>\n$sep\n"
      . "CODE1: open my \$c686, '>>:raw', '$spelled'; print \$c686 'A'; close \$c686;\n";
    my $cf = $store->page_file('count686');
    open my $ch, '>:raw', $cf or die $!; print $ch $csrc; close $ch or die $!;
    my $runs = sub { open my $r, '<:raw', $counter or return 0;
        local $/; my $t = <$r> // ''; close $r; return length $t };
    my ( $ecode, $eb ) = helper( path => '/app/count686/edit', query => 'mode=render' );
    ok( $ecode == 200 && $runs->() == 0 && count( $eb, $USER ) == 1
          && count( $eb, $LOGOUT ) == 1,
        '658 edit GET: CODE counter +0 inert, identity once' )
      or diag "code=$ecode runs=" . $runs->();
    my ( $pcode, $pb ) = helper( path => '/app/count686/edit', method => 'POST',
        body => 'mode=edit&instruction=' . uri_escape($csrc) );
    ok( $pcode == 200 && $runs->() == 0 && count( $pb, $USER ) == 1,
        '658 edit POST: CODE counter +0 inert, identity once' )
      or diag "code=$pcode runs=" . $runs->();

    # Governing POST modes, identity counted. Named render
    # prepares, so it is the counter +1 control, last on this page.
    my ( $scode, $sb ) = helper( path => '/app/count686/edit', method => 'POST',
        body => 'mode=source&instruction=' . uri_escape($csrc) );
    ok( $scode == 200 && $sb eq $csrc && $runs->() == 0,
        'named POST source: byte-exact, counter +0' )
      or diag "code=$scode runs=" . $runs->() . " body=[$sb]";
    my ( $rcode, $rb ) = helper( path => '/app/count686/edit', method => 'POST',
        body => 'mode=render&instruction=' . uri_escape($csrc) );
    ok( $rcode == 200 && $runs->() == 1 && $rb =~ /COUNT686/
          && count( $rb, 'class="dd-top-chrome"' ) == 1
          && count( $rb, $USER ) == 1 && count( $rb, $LOGOUT ) == 1
          && count( $rb, 'id="share-url"' ) == 1 && topbar($rb) eq '',
        'named POST render: counter +1 control, chrome identity once' )
      or diag "code=$rcode runs=" . $runs->() . ' user=' . count($rb,$USER)
        . ' logout=' . count($rb,$LOGOUT) . ' chrome=' . count($rb,'class="dd-top-chrome"')
        . ' share=' . count($rb,'id="share-url"');

    my ( $xcode, $xb ) = helper( path => '/', method => 'POST',
        body => 'mode=source&instruction=' . uri_escape($staged686) );
    ok( $xcode == 200 && count( $xb, $USER ) == 0 && count( $xb, $LOGOUT ) == 0
          && $xb =~ /MARK686/,
        'root POST source: source, zero identity' )
      or diag "code=$xcode body=[$xb]";
    my ( $ycode, $yb, $yh ) = helper( path => '/', method => 'POST',
        body => 'mode=render&instruction=' . uri_escape($staged686) );
    ok( $ycode == 303 && ( $yh->{Location} // '' ) =~ m{/app/page686}
          && count( $yb, $USER ) == 0,
        'root POST render: 303 landing, no identity in redirect' )
      or diag "code=$ycode loc=" . ( $yh->{Location} // '' );
}

# Logout behaviour untouched (573 is not this ticket).
{
    my ( $code, undef, $headers ) = helper( path => '/logout', query => '' );
    ok( $code == 302 && ( $headers->{Location} // '' ) eq '/login',
        'logout still redirects to login' );
}

done_testing();

__END__

=head1 NAME

t/1227-issue686-editor-identity.t - root editor identity counts

=head1 PURPOSE

Exactly one user span and one logout id on root editor faces,
strip machine status only, rendered and named controls whole.

=head1 WHY IT EXISTS

The root editor served the user name twice and two Logout
links sharing one id, once in the editor topbar and once in
the chrome strip below it. Presence assertions cannot see a
duplicate, so every cell here counts occurrences in the
whole response and in extracted topbar and strip spans.

=head1 WHEN TO USE

Run it when editor chrome, the topbar, the dd-top-chrome
strip, share links or the indicators switch change, and in
the proof legs for issue 686.

=head1 HOW TO USE

Run the file directly with the project Perl and a built
blib on the library path, for example prove -b on this file
alone. It stages its own temporary home, an admin on
loopback and a helper session, drives the real web app
in process, and needs no server, browser or network. Reds
name the face and the count that broke; a skip is never a
pass, and the editor-workspace sentinel is asserted before
any strip span is judged.

=head1 WHAT USES IT

The issue 686 branch proof, the cross-pair pin attack and
the original tester hostile read. Neighbouring editor and
chrome suites run beside it in proof.

=head1 EXAMPLES

    prove -b t/1227-issue686-editor-identity.t

    perl -Ilib -Iblib/arch -Iblib/lib t/1227-issue686-editor-identity.t

=cut
