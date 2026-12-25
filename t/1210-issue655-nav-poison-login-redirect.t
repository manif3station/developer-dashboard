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
use IO::Select;
use IO::Socket::INET;
use IPC::Open3 qw(open3);
use Symbol qw(gensym);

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

# --- Issue 661 ruling (Ryan, 19 Dec 2026): standing NFD nav -----
# Not served under its NFD name, not renamed, migrated or mutated,
# bytes whole - and not silent: named in the log with its reason,
# same shape as the 655 invalid nav above. NFC of the same word
# serves normally; both standing, NFC serves and NFD is whole and
# named. A filesystem that cannot hold the NFC and NFD spellings
# as distinct exact names (APFS folding, Windows ANSI Perl) skips
# by name; that skip is not a pass and the POSIX leg decides.
{
    my $nfc_word = decode( 'UTF-8', "th\xC3\xA9661" );          # the-acute 661, NFC
    my $nfd_name = "the\xCC\x81661.tt";                          # e + U+0301, UTF-8 bytes
    my $nfc_name = encode( 'UTF-8', "$nfc_word.tt" );
    my $nav_dir  = $paths->dashboards_root . '/nav';
    my $content  = "<div>NFDNAV-661</div>\n";
    my $distinct = 0;
    if ( $^O ne 'MSWin32' ) {
        my $probe = tempdir( CLEANUP => 1 );
        for my $n ( $nfd_name, $nfc_name ) {
            open my $fh, '>', "$probe/$n" or last;
            print {$fh} "x\n"; close $fh;
        }
        if ( opendir my $dh, $probe ) {
            my %seen = map { $_ => 1 } readdir $dh; closedir $dh;
            $distinct = $seen{$nfd_name} && $seen{$nfc_name} ? 1 : 0;
        }
    }
    SKIP: {
        skip 'this filesystem cannot hold NFC and NFD nav names distinctly byte-exact; owed on a leg that can, not a pass', 18
          if !$distinct;
        my $stage_nfd = sub {
            open my $fh, '>', "$nav_dir/$nfd_name" or die "stage NFD nav: $!";
            print {$fh} $content; close $fh;
        };
        my $slurp = sub { open my $fh, '<', $_[0] or return undef; local $/; <$fh> };
        my $nfd_log_lines = sub {
            grep { /661/ && /NFC/i } split /\n/, join '', @{ $_[0] };
        };

        $stage_nfd->();
        my ( $r, $w ) = _request( path => '/app/index' );
        is( $r->[0], 200, '661 NFD nav: the render beside it answers 200, no death or 500' )
          or diag substr( $r->[2] // '', 0, 300 );
        like( $r->[2], qr/HOME-MARK-655/, '661 NFD nav: the page itself renders' );
        like( $r->[2], qr/GOODNAV-655/,   '661 NFD nav: the good nav beside it renders' );
        unlike( $r->[2], qr/NFDNAV-661/,  '661 NFD nav: not served under its NFD name' );
        my @lines = $nfd_log_lines->($w);
        ok( @lines >= 1, '661 NFD nav: named in the log with the NFC reason, never silently swallowed' )
          or diag 'warnings were: ' . join( '', @{$w} );
        ok( @lines <= 1, '661 NFD nav: logged once per render discovery at most' )
          or diag join "\n", @lines;
        is( $slurp->("$nav_dir/$nfd_name"), $content,
            '661 NFD nav: bytes whole and unchanged on disk' );
        ok( !-e "$nav_dir/$nfc_name", '661 NFD nav: not renamed or migrated to the NFC name' );
        ok( !grep( { /661/ } $store->list_saved_pages ),
            '661 NFD nav: the listing never offers it' );

        unlink "$nav_dir/$nfd_name";
        _save( "nav/$nfc_word.tt", 'NFCNAV-661' );
        my ( $c, $cw ) = _request( path => '/app/index' );
        ok( $c->[0] eq '200' && ( $c->[2] // '' ) =~ /NFCNAV-661/,
            '661 NFD nav control: the NFC nav of the same word serves normally' )
          or diag "status $c->[0]";
        is( scalar $nfd_log_lines->($cw), 0,
            '661 NFD nav control: a standing NFC nav earns no non-NFC log line' );

        $stage_nfd->();
        my ( $b, $bw ) = _request( path => '/app/index' );
        is( $b->[0], 200, '661 both standing: the render answers 200' );
        like( $b->[2], qr/NFCNAV-661/,  '661 both standing: the NFC nav serves' );
        unlike( $b->[2], qr/NFDNAV-661/, '661 both standing: the NFD nav is not served beside it' );
        is( $slurp->("$nav_dir/$nfd_name"), $content,
            '661 both standing: the NFD bytes stand whole' );
        ok( scalar $nfd_log_lines->($bw) >= 1,
            '661 both standing: the NFD entry is still named in the log with its reason' )
          or diag 'warnings were: ' . join( '', @{$bw} );
        my @ids661 = ( $b->[2] // '' ) =~ /data-nav-id="([^"]*)"/g;
        is( scalar( grep { $_ eq "nav/$nfc_word.tt" } @ids661 ), 1,
            '661x659 both standing: NFC data-nav-id exact once, never mojibake' )
          or diag 'nav ids: ' . join( ' | ', @ids661 );
        ok( !grep( { /the\x{0301}661/ } @ids661 ),
            '661x659 both standing: no NFD data-nav-id reaches the DOM' );
        unlink "$nav_dir/$nfd_name", "$nav_dir/$nfc_name";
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
    my ( $id, $marker, $label, $want_query ) = @_;
    $want_query = $QUERY if !defined $want_query;
    my ($challenge) = _request(
        path  => '/app/' . encode( 'UTF-8', $id ),
        query => $want_query,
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
    is( $query, $want_query, "$label: the query the browser carries back is exact" )
      or diag "Location was [$location]";

    my ($cookie) = ( $login->[3]{'Set-Cookie'} // '' ) =~ /\A([^;]+)/;
    my ($back) = _request( path => $path, query => $query, cookie => $cookie, %helper );
    ok( $back->[0] eq '200' && ( $back->[2] // '' ) =~ /\Q$marker\E/,
        "$label: following the redirect lands on the same page" )
      or diag "followed [$location] to status $back->[0]: " . substr( $back->[2] // '', 0, 200 );
    return $location;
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

# Issue 661 retired the question-mark login cell: ? is refused
# in a page id on every platform, in words, so no such page can
# stand to log in to. The refusal is judged where the round
# trip stood, same count, no leg skipped.
{
    my $saved = eval { _save( 'a?b', 'QUERY-MARK-655' ); 1 };
    my $save_error = $@;
    ok( !$saved && $save_error =~ /Invalid page id/,
        'question-mark id: retired by 661 - saving a?b is refused in words on every leg' )
      or diag "saved=[$saved] error=[$save_error]";
    ok( !-e $paths->dashboards_root . '/a?b',
        'question-mark id: nothing stands on disk under the refused name' );
    my $loaded = eval { $store->load_saved_page('a?b'); 1 };
    ok( !$loaded && $@ =~ /Invalid page id/,
        'question-mark id: loading it is the same refusal, not not-found' );
    ok( !grep( { $_ eq 'a?b' } $store->list_saved_pages ),
        'question-mark id: the listing never offers it' );
    my ($r) = _request( path => '/app/a?b' );
    is( $r->[0], 400, 'question-mark id: the route answers exactly 400, never a death, 500, 401 or 200' )
      or diag "status $r->[0]: " . substr( $r->[2] // '', 0, 200 );
    like( $r->[2] // '', qr/Invalid page id/,
        'question-mark id: the 400 refuses in words' );
    unlike( $r->[2] // '', qr/QUERY-MARK-655/,
        'question-mark id: no page marker is served under it' );
    my ($home_r) = _request( path => '/app/index' );
    ok( $home_r->[0] eq '200' && ( $home_r->[2] // '' ) =~ /HOME-MARK-655/,
        'question-mark id: the ordinary page beside it still renders' );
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

# --- Pin attack holes: nested, query shapes, encoded evil --------
# A whole-path encoder turns the separators into %2F; the handle()
# simulation decodes them straight back, so only the literal
# Location can judge segment encoding. The ticket says segments.
{
    _save( 'sub/a#b', 'NESTED-MARK-655' );
    my $location = _login_round_trip( 'sub/a#b', 'NESTED-MARK-655', 'nested hash id' );
    my ($path_part) = split /\?/, $location, 2;
    ok( $path_part =~ m{\A/app/sub/} && $path_part !~ /%2f/i,
        'nested hash id: separators stay literal slashes, never %2F' )
      or diag "Location was [$location]";
}

# Plus, semicolon and a literal percent in the query are data, not
# syntax for the redirect to rewrite.
_login_round_trip( 'index', 'HOME-MARK-655', 'query plus semicolon percent',
    'a=b+c;d=e%25f&g=%3B&h=100%25' );

# Encoded evil: verbatim %2f, %5c or %09 at the authority seat is
# one decode away from //evil, a folded backslash, or a stripped
# control. Judged by outcome, not shape: rejecting home and
# encoding the percent both pass; emitting it verbatim reds.
for my $evil (
    [ '/%2fevil.example/steal',  'an encoded-slash target' ],
    [ '/%5cevil.example/steal',  'an encoded-backslash target' ],
    [ '/%09/evil.example/steal', 'an encoded-tab target' ],
    [ '/%2F%2Fevil.example/',    'a double encoded-slash target' ],
    [ '/%0a/evil.example/steal', 'an encoded-newline target' ],
) {
    my ($login) = _request(
        path   => '/login',
        method => 'POST',
        body   => 'username=helper655&password=helper-pass-123&redirect_to='
          . uri_escape( $evil->[0] ),
        %helper,
    );
    my $location = $login->[3]{Location} // '';
    my $decoded  = uri_unescape($location);
    ok( $location =~ m{\A/} && $decoded !~ m{\A//} && $decoded !~ /\\/ && $decoded !~ /[\x00-\x1f\x7f]/,
        "encoded evil: $evil->[1] cannot decode into an authority, backslash or control" )
      or diag "Location was [$location]";
}

# A control-byte nav filename is valid UTF-8 but no valid page id:
# the skip must cover any invalid nav entry, not only undecodable.
{
    my $nav_dir  = $paths->dashboards_root . '/nav';
    my $bad_name = "ctl\x01.tt";
    my $bad_path = "$nav_dir/$bad_name";
    my $staged   = 0;
    if ( $^O ne 'MSWin32' && open my $fh, '>', $bad_path ) {
        print {$fh} "<div>CTL-655</div>\n";
        close $fh;
        if ( opendir my $dh, $nav_dir ) {
            $staged = grep { $_ eq $bad_name } readdir $dh;
            closedir $dh;
        }
    }
    SKIP: {
        skip 'this filesystem cannot hold a control-byte nav filename; this skip is not a pass', 2
          if !$staged;
        my ($r) = _request( path => '/app/index' );
        is( $r->[0], 200, 'a control-byte nav file does not take down a render' )
          or diag "render answered $r->[0]: " . substr( $r->[2] // '', 0, 300 );
        like( $r->[2], qr/HOME-MARK-655/, 'the page renders beside the control-byte nav file' );
        unlink $bad_path;
    }
}

# --- The wire: real server, real socket, raw header bytes --------
# The ticket orders the wire where the AC claims it. A child runs
# the real Web::Server on a probed port; requests are raw HTTP,
# the Location is read as bytes off the socket and followed the
# way a browser follows it (fragment never sent).
{
    my $nav_dir  = $paths->dashboards_root . '/nav';
    my $bad_name = "caf\xE9.tt";
    my $bad_path = "$nav_dir/$bad_name";
    my $poison   = 0;
    if ( $^O ne 'MSWin32' && open my $fh, '>', $bad_path ) {
        print {$fh} "<div>LEGACY-655</div>\n";
        close $fh;
        if ( opendir my $dh, $nav_dir ) {
            $poison = grep { $_ eq $bad_name } readdir $dh;
            closedir $dh;
        }
    }

    my $script = "$home/wire-server-655.pl";
    open my $sfh, '>', $script or die "wire script: $!";
    print {$sfh} <<'CHILD';
use strict;
use warnings;
$| = 1;
my ( $home, $port ) = @ARGV;
$ENV{HOME} = $home;
open STDERR, '>', "$home/wire-server-655.log" or die $!;
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::Web::Server;
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $app   = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
Developer::Dashboard::Web::Server->new(
    app => $app, paths => $paths, host => '127.0.0.1', port => $port, workers => 1,
)->run;
CHILD
    close $sfh;

    # Proof 1323 fixture fault: the port was read from the child's
    # stdout pipe with IO::Select, and Windows select works on
    # sockets only, never pipes, so a healthy server was never
    # found there. The parent probes a free port, hands it to the
    # child, and polls the socket itself. A child that dies before
    # listening (the probed port taken in the gap) is retried on a
    # fresh port, bounded.
    my ( $pid, $port );
    for my $attempt ( 1 .. 3 ) {
        my $probe = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp', Listen => 1,
        ) or last;
        my $candidate = $probe->sockport;
        close $probe;
        my $err = gensym;
        $pid = open3( my $in, my $out, $err, $^X,
            "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
            $script, $home, $candidate );
        close $in;
        my $deadline = time + 90;
        while ( time < $deadline ) {
            last if waitpid( $pid, 1 ) == $pid;
            if ( my $sock = IO::Socket::INET->new(
                PeerAddr => '127.0.0.1', PeerPort => $candidate,
                Proto => 'tcp', Timeout => 2 ) ) {
                close $sock;
                $port = $candidate;
                last;
            }
            sleep 1;
        }
        last if $port;
        kill 'KILL', $pid;
        waitpid( $pid, 0 );
        $pid = undef;
    }

    my $wire = sub {
        my ( $method, $target, %opt ) = @_;
        my $sock = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 30,
        ) or return ( 0, {}, "connect failed: $!" );
        my $body = $opt{body} // '';
        my $req  = "$method $target HTTP/1.1\r\nHost: " . ( $opt{host} || '127.0.0.1' )
          . "\r\nConnection: close\r\n"
          . ( $opt{cookie} ? "Cookie: $opt{cookie}\r\n" : '' )
          . ( length $body
            ? "Content-Type: application/x-www-form-urlencoded\r\nContent-Length: " . length($body) . "\r\n"
            : '' )
          . "\r\n$body";
        print {$sock} $req;
        my $sel      = IO::Select->new($sock);
        my $raw      = '';
        my $deadline = time + 60;
        while ( time < $deadline ) {
            last if !$sel->can_read(10);
            my $n = sysread( $sock, my $chunk, 65536 );
            last if !$n;
            $raw .= $chunk;
        }
        close $sock;
        my ( $head, $content ) = split /\r\n\r\n/, $raw, 2;
        my ($status) = ( $head // '' ) =~ m{\AHTTP/[\d.]+ (\d+)};
        my %headers;
        for my $line ( split /\r\n/, $head // '' ) {
            $headers{ lc $1 } = $2 if $line =~ /\A([^:]+):\s*(.*)\z/;
        }
        if ( ( $headers{'transfer-encoding'} // '' ) =~ /chunked/i ) {
            my $decoded = '';
            my $rest    = $content // '';
            while ( $rest =~ s/\A([0-9a-fA-F]+)[^\r\n]*\r\n// ) {
                my $size = hex $1;
                last if !$size;
                $decoded .= substr( $rest, 0, $size );
                $rest = substr( $rest, $size + 2 );
            }
            $content = $decoded;
        }
        return ( $status // 0, \%headers, $content // '' );
    };

    SKIP: {
        if ( !$port ) {
            fail('wire: the real server starts and listens on the probed port');
            diag 'wire child alive: ' . ( $pid ? 'yes' : 'no' );
            if ( open my $lfh, '<', "$home/wire-server-655.log" ) {
                local $/;
                diag 'wire server log: ' . substr( <$lfh> // '', 0, 800 );
            }
            skip 'no wire server, cells unjudged', 7;
        }
        pass('wire: the real server starts and listens on the probed port');

        # Readiness: a listening socket can precede the worker.
        my $ready = 0;
        for ( 1 .. 30 ) {
            my ($status) = $wire->( 'GET', '/app/index' );
            if ($status) { $ready = $status; last }
            sleep 2;
        }

        SKIP: {
            skip 'this filesystem cannot hold the poison nav file; wire poison owed elsewhere, not a pass', 2
              if !$poison;
            my ( $status, undef, $content ) = $wire->( 'GET', '/app/index' );
            is( $status, 200, 'wire: a Latin-1 nav file does not 500 a real render' )
              or diag "wire render status $status: " . substr( $content, 0, 300 );
            ok( $content =~ /HOME-MARK-655/ && $content =~ /GOODNAV-655/,
                'wire: page and valid nav arrive over the socket' );
        }
        unlink $bad_path if $poison;

        my $helper_host = 'dashboard-helper.example:17890';
        my ( $c_status, undef, $form ) = $wire->(
            'GET', '/app/sub/a%23b?' . $QUERY, host => $helper_host );
        is( $c_status, 401, 'wire: logged out nested hash page challenges' )
          or diag "challenge status $c_status: " . substr( $form, 0, 300 );
        my ($redirect_to) = $form =~ /name="redirect_to"[^>]*value="([^"]*)"/;
        $redirect_to //= '';
        $redirect_to =~ s/&quot;/"/g; $redirect_to =~ s/&lt;/</g;
        $redirect_to =~ s/&gt;/>/g;   $redirect_to =~ s/&amp;/&/g;

        my ( $l_status, $l_headers ) = $wire->(
            'POST', '/login', host => $helper_host,
            body => 'username=helper655&password=helper-pass-123&redirect_to='
              . uri_escape($redirect_to) );
        is( $l_status, 302, 'wire: login answers a redirect over the socket' );
        my $location = $l_headers->{location} // '';
        my ($wire_path) = split /[?#]/, $location, 2;
        ok( $location ne '' && $location !~ /[^\x21-\x7e]/ && $wire_path =~ m{\A/app/sub/}
              && $wire_path !~ /%2f/i,
            'wire: Location bytes are ASCII with literal separators' )
          or diag "wire Location was [$location]";
        my ($wire_query) = $location =~ /\?(.*)\z/s;
        $wire_query = '' if $location =~ /#/;
        is( $wire_query // '', $QUERY, 'wire: the query a browser carries back is exact' )
          or diag "wire Location was [$location]";

        my ($cookie) = ( $l_headers->{'set-cookie'} // '' ) =~ /\A([^;]+)/;
        my $target = $location;
        $target =~ s/#.*\z//s;    # a browser never sends the fragment
        my ( $b_status, undef, $back ) = $wire->(
            'GET', $target || '/', host => $helper_host, cookie => $cookie );
        ok( $b_status eq '200' && $back =~ /NESTED-MARK-655/,
            'wire: following the redirect lands on the nested page itself' )
          or diag "followed [$location] to $b_status: " . substr( $back, 0, 300 );
    }

    # Own child only, bounded.
    if ($pid) {
    kill 'TERM', $pid;
    my $deadline = time + 20;
    my $reaped   = 0;
    while ( time < $deadline ) {
        if ( waitpid( $pid, 1 ) == $pid ) { $reaped = 1; last }
        sleep 1;
    }
    if ( !$reaped ) { kill 'KILL', $pid; waitpid( $pid, 0 ) }
    }
}

# --- Hostile: the skill nav twin -----------------------------------
# Saved nav was the ticket evidence; a skill's dashboards/nav is
# discovered into the same renders, nested included. Invalid
# names there must skip by name exactly as saved ones do, valid
# ASCII, nested and UTF-8 skill fragments unchanged.
{
    my $sk = $paths->skills_root . '/skill655/dashboards/nav';
    make_path("$sk/sub");
    my $staged = 0;
    for my $f (
        [ 'good.tt',          'SKILLGOOD-655' ],
        [ 'sub/ok.tt',        'SKILLNESTOK-655' ],
        [ "caf\xC3\xA9.tt",   'SKILLUTF8-655' ],
        [ "caf\xE9.tt",       'SKILLLEGACY-655' ],
        [ "ctl\x01.tt",       'SKILLCTL-655' ],
        [ "sub/caf\xE9.tt",   'SKILLNESTBAD-655' ],
    ) {
        if ( $^O ne 'MSWin32' && open my $fh, '>', "$sk/$f->[0]" ) {
            print {$fh} "<div>$f->[1]</div>\n";
            close $fh;
        }
    }
    if ( opendir my $dh, $sk ) {
        $staged = grep { $_ eq "caf\xE9.tt" } readdir $dh;
        closedir $dh;
    }
    SKIP: {
        skip 'this filesystem cannot hold an invalid-UTF-8 skill nav filename; this skip is not a pass', 5
          if !$staged;
        my ( $r, $warnings ) = _request( path => '/app/index' );
        is( $r->[0], 200, 'skill twin: invalid skill nav names do not take down a render' )
          or diag "render answered $r->[0]: " . substr( $r->[2] // '', 0, 300 );
        ok( $r->[2] =~ /SKILLGOOD-655/ && $r->[2] =~ /SKILLNESTOK-655/ && $r->[2] =~ /SKILLUTF8-655/,
            'skill twin: valid ASCII, nested and UTF-8 skill nav render unchanged' );
        ok( $r->[2] !~ /SKILLLEGACY-655|SKILLCTL-655|SKILLNESTBAD-655/,
            'skill twin: no invalid skill fragment reaches the page' );
        my $log = join '', @{$warnings};
        ok( $log =~ /caf/ && $log =~ /skill655/,
            'skill twin: the invalid skill entry is named with its skill, not swallowed' )
          or diag "warnings were: $log";
        ok( -f "$sk/caf\xE9.tt", 'skill twin: disk truth preserved' );
    }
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
trip for hash, literal percent-NUL, space and non-ASCII ids
emits valid header ASCII and lands back on the same page with
the query exact. The question-mark cell was retired by issue
661, which refuses ? in a page id everywhere; the refusal is
judged where the round trip stood.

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

The issue 655 TDD cycle. Handle() cells judge the whole id and
sanitiser seam; wire cells run the real Web::Server in a child
and judge raw socket bytes for the poison render and the nested
login round trip. HTTPS redirect is a named follow-up, not this
ticket.

=head1 EXAMPLES

Logged out, /app/a%23b with a query challenges; after login the
Location is ASCII, a browser following it keeps the query exact
and renders the a#b page, not the a page with a fragment. A
nav directory holding caf\xE9.tt beside valid fragments renders
the page and the valid fragments, names the legacy entry, and
leaves its bytes alone.

=cut
