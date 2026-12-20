use strict;
use warnings;
use utf8;

# Issue 741: top-bar indicators carry name and server state in title and
# aria-label, visible strip unchanged. Local-only Node driver.

use Capture::Tiny qw(capture);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $JSON = JSON::PP->new->allow_nonref;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user(
    username => 'ws-helper',
    password => 'ws-helper-password',
    role     => 'helper',
);
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $session  = $sessions->create(
    username    => 'ws-helper',
    role        => 'helper',
    remote_addr => '127.0.0.1',
);
my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $app = Developer::Dashboard::Web::App->new(
    auth   => $auth,
    config => $config,
    pages  => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt => Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => $store,
    ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => $sessions,
);

my $lib_response = $app->handle(
    path        => '/js/websocket.js',
    query       => '',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1:7890' },
);
my ( $lstatus, undef, $lbody ) = $lib_response ? @{$lib_response} : ();
my $library = ( $lstatus // 0 ) == 200 ? ( $lbody // '' ) : '';
ok( $library =~ /D2WS/, 'setup: the bridge library is served' );

my $page_response = $app->handle(
    path        => '/',
    query       => '',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1:7890' },
);
my ( $pstatus, undef, $pbody ) = $page_response ? @{$page_response} : ();
my $page = ( $pstatus // 0 ) == 200 ? ( $pbody // '' ) : '';
ok( $page ne '', 'setup: the dashboard home page renders' );

my ($header_script) = $page =~
  m{<script src="/js/websocket\.js"></script>\s*<script>(.*?)</script>}s;
ok( defined $header_script && $header_script =~ /D2WS\.connect/,
    'setup: the header script is extracted from the rendered page' );


my %ids;
while ( $page =~ /id="([\w-]+)"/g ) { $ids{$1} = 1 }
my @ids = sort keys %ids;

# Payload vocabulary whole. State is the one new field; icon status,
# prog and alias keep standing values. Unknown/empty state is empty,
# never guessed. Explicit icon wins icon only.
{
    my @states = qw(yes running secure ok clean wrong stopped paused insecure reloading missing error dirty down none);
    my @records = map { { name => "s741-$_", status => $_, alias => 'A' } } @states;
    push @records,
      ( map { { name => "c741-$_", status => $_, alias => 'C', managed_by_collector => 1 } }
          qw(running ok error paused missing stopped) ),
      { name => 'explicit741', status => 'dirty', alias => 'E', page_status_icon => '&#x2603;' },
      { name => 'unknown741', status => 'frobnicate', alias => 'U', icon => 'U' },
      { name => 'empty741', status => '', alias => '' },
      { name => 'upper741', status => 'OK', alias => 'P' },
      { name => 'whale741', status => 'error', alias => '&#x1F433;' },
      { name => 'samea741', status => 'ok', alias => 'SAME' },
      { name => 'sameb741', status => 'error', alias => 'SAME' },
      { name => "\x{4e2d}\x{6587}741", status => 'ok', alias => '' },
      { name => ( 'long741' x 20 ), status => 'running', label => ( 'long741' x 20 ) };
    my @rows = $store->page_header_items( indicators => \@records );
    my %r = map { $_->{prog} => $_ } @rows;
    ok( !( grep { ( $r{"s741-$_"}{state} // 'MISSING' ) ne $_ } @states ),
        '741 payload: every table state in words, dirty is dirty and none is none' )
      or diag explain \%r;
    ok( !( grep { ( $r{"c741-$_"}{state} // 'MISSING' ) ne $_ } qw(running ok error paused missing stopped) )
          && $r{'c741-running'}{status} eq '&#x1F7E0;'
          && $r{'c741-ok'}{status} eq '&#x1F7E2;'
          && $r{'c741-error'}{status} eq '&#x1F534;',
        '741 payload: collector states in words, circles unchanged' );
    ok( ( $r{explicit741}{state} // '' ) eq 'dirty' && $r{explicit741}{status} eq '&#x2603;',
        '741 payload: explicit icon wins icon, never invents state' );
    ok( defined $r{unknown741}{state} && $r{unknown741}{state} eq ''
          && defined $r{empty741}{state} && $r{empty741}{state} eq ''
          && ( $r{upper741}{state} // '' ) eq 'ok',
        '741 payload: unknown and empty have no guessed state, known is lower case' );
    ok( !( grep { join( ',', sort keys %$_ ) ne 'alias,prog,state,status' } @rows )
          && $r{whale741}{alias} eq '&#x1F433;'
          && $r{samea741}{alias} eq $r{sameb741}{alias}
          && ( $r{samea741}{state} // '' ) ne ( $r{sameb741}{state} // 'x' )
          && $r{"\x{4e2d}\x{6587}741"}{alias} eq ''
          && $r{ 'long741' x 20 }{alias} eq '',
        '741 payload: exactly one new field, item 99 aliases and identity whole' );
    my $payload = $store->page_header_payload( indicators => \@records );
    ok( ( $payload->{hash}{'s741-dirty'}{state} // '' ) eq 'dirty'
          && ( $payload->{array}[0]{state} // '' ) eq 'yes',
        '741 payload: snapshot array and single-row hash both carry state' );
}

# Server first paint from real records.
$store->set_indicator( 'git741', status => 'dirty', alias => 'git', priority => 1 );
$store->set_indicator( 'docker741', status => 'error', alias => '&#x1F433;', priority => 2, managed_by_collector => 1 );
$store->set_indicator( 'tests741', status => 'running', alias => 'tests', priority => 3, managed_by_collector => 1 );
$store->set_indicator( 'quiet741', status => 'frobnicate', icon => '', priority => 4 );
my $fetch = sub {
    my ($path) = @_;
    my $r = $app->handle( path => $path, query => '', remote_addr => '127.0.0.1',
        headers => { host => '127.0.0.1:7890' } );
    return $r ? @{$r} : ();
};
my ( $sst, undef, $sbd ) = $fetch->('/');
$sbd //= '';
my @server_spans = $sbd =~ m{(<span id="status-(?:git741|docker741|tests741|quiet741)"[^>]*>.*?</span>)}gs;
sub attrs {
    my ($html) = @_;
    my %a;
    while ( $html =~ /<span id="status-([^"]+)"([^>]*)>(.*?)<\/span>/gs ) {
        my ( $id, $rest, $visible ) = ( $1, $2, $3 );
        my %x = ( visible => $visible, whole => $& );
        $x{$1} = $2 while $rest =~ /([\w-]+)="([^"]*)"/g;
        $a{$id} = \%x;
    }
    return \%a;
}
my $sa = attrs( join ' ', @server_spans );
ok( $sst == 200 && @server_spans == 4, '741 server premise: one element per indicator' )
  or diag $sbd =~ /(<span id="status-on-top">.{0,600})/s ? $1 : 'no strip';
ok( ( $sa->{git741}{role} // '' ) eq 'img'
      && ( $sa->{git741}{title} // '' ) eq 'git741: dirty'
      && ( $sa->{git741}{'aria-label'} // '' ) eq 'git741: dirty'
      && ( $sa->{docker741}{title} // '' ) eq 'docker741: error'
      && ( $sa->{tests741}{title} // '' ) eq 'tests741: running'
      && ( $sa->{quiet741}{title} // '' ) eq 'quiet741'
      && ( $sa->{quiet741}{'aria-label'} // '' ) eq 'quiet741',
    '741 server: role img, title equals aria-label, unknown is name alone' );
ok( ( $sa->{git741}{visible} // '' ) eq '&#x1F6A8;git'
      && ( $sa->{docker741}{visible} // '' ) eq '&#x1F534;&#x1F433;'
      && ( $sa->{tests741}{visible} // '' ) eq '&#x1F7E0;tests',
    '741 server: visible icons and aliases byte for byte, name not visible' );
{
    my ( $st, undef, $bd ) = $fetch->('/system/status');
    my $p = eval { $JSON->decode( $bd // '' ) };
    ok( $st == 200 && $p && ( $p->{hash}{git741}{state} // '' ) eq 'dirty',
        '741 route: /system/status carries server state' ) or diag $bd // '';
    # Cache cannot serve a moved state.
    my $rec = $store->get_indicator('git741');
    $store->set_indicator( 'git741', %$rec, status => 'clean' );
    my ( undef, undef, $again ) = $fetch->('/');
    ok( ( $again // '' ) =~ /title="git741: clean"/ && ( $again // '' ) !~ /title="git741: dirty"/,
        '741 server: summary cache never serves a moved state label' );
    $store->set_indicator( 'git741', %$rec, status => 'dirty' );
    $fetch->('/');
}

SKIP: {
    skip 'library or header script not served', 7 if $library !~ /D2WS/ || !defined $header_script;
    BAIL_OUT('DD_REQUIRE_NODE set and node absent') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
    skip 'node is not available', 7 if !command_in_path('node');
    my $dir = tempdir( CLEANUP => 1 );
    my $write = sub { my ( $n, $c ) = @_; my $p = File::Spec->catfile( $dir, $n );
        open my $fh, '>', $p or die $!; print {$fh} $c; close $fh; return $p };
    my @rows = (
        { prog => 'git741', status => '&#x1F6A8;', alias => 'git', state => 'dirty' },
        { prog => 'docker741', status => '&#x1F534;', alias => '&#x1F433;', state => 'error' },
        { prog => 'tests741', status => '&#x1F7E0;', alias => 'tests', state => 'running' },
        { prog => 'quiet741', status => '', alias => '', state => '' },
        { prog => 'x" onmouseover="pwn()<b>&', status => '&#x2705;', alias => '<script>pwn()</script>&', state => 'ok"><svg onload=pwn()>' },
        { prog => "\x{4e2d}\x{6587}741", status => '&#x2705;', alias => '', state => 'ok' },
        { prog => 'samea741', status => '&#x2705;', alias => 'SAME', state => 'ok' },
        { prog => 'sameb741', status => '&#x2705;', alias => 'SAME', state => 'secure' },
    );
    my $spec = $write->( 'spec.json', $JSON->encode( { ids => \@ids,
        snapshot => { identity => 'ws:collectors', payload => { array => \@rows } },
        row => { identity => 'ws:collectors', payload =>
            { prog => 'tests741', status => '&#x1F7E2;', alias => 'tests', state => 'ok' } } } ) );
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'header-label-driver.js' );
    my ( $out, $err, $exit ) = capture { system( 'node', $driver,
        $write->( 'w.js', $library ), $write->( 'h.js', $header_script ), $spec ) };
    my $facts = $exit == 0 ? eval { $JSON->decode($out) } : undef;
    ok( $facts, '741 client: real header script ran' ) or diag $err;
    SKIP: {
        skip 'no facts', 6 if !$facts;
        my $html = $facts->{top_html} // '';
        my $ca = attrs($html);
        # Snapshot paint is in writes; final has row update.
        my ($snap) = map { $_->{value} } grep { $_->{id} eq 'status-on-top' && $_->{value} =~ /tests741/ } @{ $facts->{writes} };
        my $na = attrs( $snap // '' );
        ok( ( $na->{git741}{whole} // 'x' ) eq ( $sa->{git741}{whole} // 'y' )
              && ( $na->{docker741}{whole} // 'x' ) eq ( $sa->{docker741}{whole} // 'y' )
              && ( $na->{quiet741}{title} // '' ) eq 'quiet741',
            '741 client: first paint and snapshot repaint identical element' )
          or diag "snap=$snap\nserver=@server_spans";
        ok( ( $ca->{tests741}{title} // '' ) eq 'tests741: ok'
              && ( $ca->{tests741}{'aria-label'} // '' ) eq 'tests741: ok'
              && ( $ca->{tests741}{visible} // '' ) eq '&#x1F7E2;tests',
            '741 client: pushed row relabels in same repaint' );
        ok( ( $ca->{samea741}{title} // '' ) eq 'samea741: ok'
              && ( $ca->{sameb741}{title} // '' ) eq 'sameb741: secure'
              && $html =~ /title="\x{4e2d}\x{6587}741: ok"/,
            '741 client: same icon and alias never reverse-mapped or shared label' );
        ok( $html !~ /<svg\b|<script\b|<b>/
              && $html !~ /<[a-z][^>]*\bon(?:load|mouseover)\s*=/i
              && $html =~ /&quot;|&#34;|&amp;quot;/,
            '741 client: hostile name and state attribute-escaped, no breakout' )
          or diag $html;
        ok( $html !~ /title="[^"]*&#[x0-9]/,
            '741 client: icon reference restoration does not leak into attributes' );
        ok( @{ $facts->{errors} } == 0, '741 client: no console errors' );
    }
}

# No custom tooltip machinery; phone composition is same strip (accessible
# names above), address and clock standing.
ok( $header_script !~ /mouseover|mouseenter|tooltip/i
      && $sbd =~ /status-datetime/ && $sbd =~ /dd-top-chrome/,
    '741: native title only, chrome address clock and layout seats standing' );

done_testing();

__END__

=head1 NAME

1268-issue741-collector-labels - top-bar indicator name and state labels

=head1 PURPOSE

Pin issue 741 server state, accessible labels and unchanged visible strip.

=head1 WHY IT EXISTS

Colour alone gives no name or state to hover, colour-blind users or
assistive technology.

=head1 WHEN TO USE

Run when page-header payload or header script changes.

=head1 HOW TO USE

prove -Ilib t/1268-issue741-collector-labels.t

=head1 WHAT USES IT

Issue 741 branch; local-only Node driver.

=head1 EXAMPLES

Docker error renders whale visibly and docker: error accessibly.

=head1 SEE ALSO

t/1170, t/1105.

=head1 RUN RECORD

Master 8f50df56b74e pins red for missing state and labels.

=cut
