# Issue 655 pins: a Latin-1 nav file must not take down every
# render, and the login redirect must not emit the decoded path
# verbatim.
#
# Evidence (629 investigation, re-probed at this head): one
# nav/caf\xE9.tt is discovered, load dies "Invalid page id" and
# _nav_items_html re-dies it, so a render of an unrelated page
# dies whole. The login flow carries the decoded PATH_INFO into
# the form and then into Location untouched: a#b becomes a
# fragment (query lost with it), a?b becomes a query, the literal
# a%00b comes back as a real NUL, and a space or non-ASCII id
# makes a header no browser should be handed.
#
# These pins drive the real app handle() in a temp home, PATH_INFO
# as percent-decoded-once bytes exactly as the server hands it
# over, and judge outcomes only: the render answers with its own
# page and the valid nav, the legacy file stands untouched on
# disk and is named in the log rather than silently swallowed,
# and a browser following the login Location (fragment dropped,
# query split, path percent-decoded once) lands on the same page
# with the query exact. Where the encoding is done - building the
# login target, the form, or the redirect - is the developer's;
# double-encoding reds the same round trip a missing encoding
# does. The standing redirect sanitiser controls (authority,
# backslash, controls) stay green so the fix cannot widen it.
#
# Honest legs: an invalid-UTF-8 filename cannot be staged on
# every filesystem (Windows ANSI names, APFS), and a question
# mark is not a Windows filename at all. Those cells skip by
# name where the premise cannot stand; a skip is not a pass.

use strict;
use warnings;

use Encode qw(decode encode);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use URI::Escape qw(uri_escape uri_unescape);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $CAFE = decode( 'UTF-8', "caf\xC3\xA9" );

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => $store,
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => $sessions,
);

sub _save {
    my ( $id, $marker ) = @_;
    $store->save_page(
        Developer::Dashboard::PageDocument->new(
            id     => $id,
            title  => 'Issue 655 fixture',
            layout => { body => "<div>$marker</div>" },
        )
    );
}

# One request through the real handle(). A death is reported as a
# status, never hidden: today the poisoned render dies, and the
# pin must red on that, not abort the file.
sub _request {
    my (%args) = @_;
    my @warnings;
    my $result = do {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        eval {
            $app->handle(
                method      => $args{method} || 'GET',
                path        => $args{path},
                query       => defined $args{query} ? $args{query} : '',
                body        => defined $args{body}  ? $args{body}  : '',
                remote_addr => $args{remote} || '127.0.0.1',
                headers     => {
                    host => $args{host} || '127.0.0.1',
                    ( $args{cookie} ? ( cookie => $args{cookie} ) : () ),
                },
            );
        };
    };
    $result = [ 'DIED', '', "$@", {} ] if !$result;
    return ( $result, \@warnings );
}

_save( 'index',        'HOME-MARK-655' );
_save( 'nav/good.tt',  'GOODNAV-655' );
_save( "nav/$CAFE.tt", 'UTF8NAV-655' );

# --- AC4 control: normal and valid UTF-8 nav render --------------
{
    my ($r) = _request( path => '/app/index' );
    is( $r->[0], 200, 'control: a page renders beside normal and valid UTF-8 nav' );
    like( $r->[2], qr/HOME-MARK-655/, 'control: the page body is its own' );
    like( $r->[2], qr/GOODNAV-655/,   'control: the ASCII nav fragment renders' );
    like( $r->[2], qr/UTF8NAV-655/,   'control: the valid UTF-8 nav fragment renders' );
}

# --- AC1: one legacy Latin-1 nav file -----------------------------
{
    my $nav_dir = $paths->dashboards_root . '/nav';
    make_path($nav_dir);
    my $bad_name = "caf\xE9.tt";    # Latin-1 bytes, not UTF-8
    my $bad_path = "$nav_dir/$bad_name";
    my $staged   = 0;
    if ( $^O ne 'MSWin32' && open my $fh, '>', $bad_path ) {
        print {$fh} "<div>LEGACY-655</div>\n";
        close $fh;
        # The premise is the bytes on disk, not the open() answer:
        # a filesystem that transcodes or refuses invalid UTF-8
        # names never holds the poison this cell judges.
        if ( opendir my $dh, $nav_dir ) {
            $staged = grep { $_ eq $bad_name } readdir $dh;
            closedir $dh;
        }
    }

    SKIP: {
        skip 'this filesystem cannot hold an invalid-UTF-8 nav filename; the poison cell is owed on a leg that can, and this skip is not a pass', 6
          if !$staged;

        my ( $r, $warnings ) = _request( path => '/app/index' );
        is( $r->[0], 200, 'a Latin-1 nav file does not take down an unrelated render' )
          or diag "render answered $r->[0]: " . substr( $r->[2] // '', 0, 300 );
        like( $r->[2], qr/HOME-MARK-655/, 'the unrelated page still renders its own body' );
        like( $r->[2], qr/GOODNAV-655/,   'the valid nav beside the legacy file still renders' );
        like( $r->[2], qr/UTF8NAV-655/,   'the valid UTF-8 nav is unchanged by the skip' );

        my $log = join '', @{$warnings};
        ok(
            $log =~ /caf/ && $log =~ /nav|invalid|undecodable|UTF-8|skip/i,
            'the undecodable nav entry is named in the log with its reason, not silently swallowed'
        ) or diag "warnings were: $log";

        my $disk = do {
            open my $fh, '<', $bad_path or die "legacy file vanished: $!";
            local $/;
            <$fh>;
        };
        is( $disk, "<div>LEGACY-655</div>\n",
            'disk truth preserved: the legacy file is neither deleted, renamed nor rewritten' );
        unlink $bad_path;
    }
}

# --- AC2/AC3: the login round trip --------------------------------
# A browser following a Location: the fragment never leaves the
# browser, the first question mark opens the query, and the
# server percent-decodes the path once into PATH_INFO bytes.
sub _browser_split {
    my ($location) = @_;
    $location = encode( 'UTF-8', $location ) if utf8::is_utf8($location);
    $location =~ s/#.*\z//s;
    my ( $path, $query ) = split /\?/, $location, 2;
    return ( uri_unescape( $path // '' ), defined $query ? $query : '' );
}

$auth->add_user( username => 'helper655', password => 'helper-pass-123', role => 'helper' );
my %helper = ( remote => '203.0.113.5', host => 'dashboard-helper.example:17890' );
my $QUERY  = 'x=1%202&y=%2F&z=a%26b';

sub _login_round_trip {
    my ( $id, $marker, $label ) = @_;
    my ($challenge) = _request(
        path  => '/app/' . encode( 'UTF-8', $id ),
        query => $QUERY,
        %helper,
    );
    is( $challenge->[0], 401, "$label: logged out, the page answers the login challenge" );
    my ($redirect_to) = ( $challenge->[2] // '' ) =~ /name="redirect_to"[^>]*value="([^"]*)"/;
    ok( defined $redirect_to && $redirect_to ne '', "$label: the form carries a return target" );
    $redirect_to //= '';
    $redirect_to =~ s/&quot;/"/g;
    $redirect_to =~ s/&lt;/</g;
    $redirect_to =~ s/&gt;/>/g;
    $redirect_to =~ s/&amp;/&/g;

    my ($login) = _request(
        path   => '/login',
        method => 'POST',
        body   => 'username=helper655&password=helper-pass-123&redirect_to='
          . uri_escape( encode( 'UTF-8', $redirect_to ) ),
        %helper,
    );
    is( $login->[0], 302, "$label: login answers a redirect" );
    my $location = $login->[3]{Location} // '';
    ok( $location ne '' && $location !~ /[^\x21-\x7e]/,
        "$label: Location is valid header ASCII, no raw space, control or non-ASCII" )
      or diag "Location was [$location]";

    my ( $path, $query ) = _browser_split($location);
    is( $query, $QUERY, "$label: the query the browser carries back is exact" )
      or diag "Location was [$location]";

    my ($cookie) = ( $login->[3]{'Set-Cookie'} // '' ) =~ /\A([^;]+)/;
    my ($back) = _request( path => $path, query => $query, cookie => $cookie, %helper );
    ok( $back->[0] eq '200' && ( $back->[2] // '' ) =~ /\Q$marker\E/,
        "$label: following the redirect lands on the same page" )
      or diag "followed [$location] to status $back->[0]: " . substr( $back->[2] // '', 0, 200 );
}

my @cases = (
    [ 'a#b',   'HASH-MARK-655',  'hash id' ],
    [ 'a%00b', 'NUL-MARK-655',   'literal percent-NUL id' ],
    [ 'a b',   'SPACE-MARK-655', 'space id' ],
    [ $CAFE,   'CAFE-MARK-655',  'non-ASCII id' ],
);
for my $case (@cases) {
    _save( $case->[0], $case->[1] );
    _login_round_trip( @{$case} );
}

SKIP: {
    skip 'a question mark is not a Windows filename; the a?b login cell is owed on POSIX and this skip is not a pass', 6
      if $^O eq 'MSWin32';
    _save( 'a?b', 'QUERY-MARK-655' );
    _login_round_trip( 'a?b', 'QUERY-MARK-655', 'question-mark id' );
}

# --- AC4 controls: plain login, and the sanitiser un-widened -----
_login_round_trip( 'index', 'HOME-MARK-655', 'control plain id' );

for my $evil (
    [ '//evil.example/steal',   'an authority target' ],
    [ '/\\evil.example/steal',  'a backslash target' ],
    [ "/\t/evil.example/steal", 'a control-byte target' ],
    [ 'https://evil.example/',  'an absolute target' ],
) {
    my ($login) = _request(
        path   => '/login',
        method => 'POST',
        body   => 'username=helper655&password=helper-pass-123&redirect_to='
          . uri_escape( $evil->[0] ),
        %helper,
    );
    is( $login->[3]{Location}, '/', "control: $evil->[1] still falls back home, never out" );
}

done_testing;

__END__

=head1 NAME

t/1210-issue655-nav-poison-login-redirect.t - a Latin-1 nav file
never downs a render, and login returns to the same page

=head1 PURPOSE

Pin issue 655: a render beside one invalid-UTF-8 nav filename
answers its own page and the valid nav, names the entry in the
log, and leaves the file untouched; and the helper login round
trip for hash, question-mark, literal percent-NUL, space and
non-ASCII ids emits valid header ASCII and lands back on the
same page with the query exact.

=head1 WHY IT EXISTS

The 629 investigation proved one legacy nav file re-died into
every render, and the decoded path emitted verbatim into the
login Location, where a fragment, a query split, a real NUL or
a raw space breaks the return journey. Substring pins on the
header would pass a double encoding, so the redirect is
followed the way a browser follows it and judged by where it
lands.

=head1 WHEN TO USE

When changing nav discovery or loading, the login target, the
login form, the redirect sanitiser, or path encoding on the
way out.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1210-issue655-nav-poison-login-redirect.t

=head1 WHAT USES IT

The issue 655 TDD cycle. The wire itself (a real server handing
over PATH_INFO and writing the header) is the proof's leg; this
file drives handle() with the same decoded-once bytes and reads
the header value the server would write.

=head1 EXAMPLES

Logged out, /app/a%23b with a query challenges; after login the
Location is ASCII, a browser following it keeps the query exact
and renders the a#b page, not the a page with a fragment. A
nav directory holding caf\xE9.tt beside valid fragments renders
the page and the valid fragments, names the legacy entry, and
leaves its bytes alone.

=cut
