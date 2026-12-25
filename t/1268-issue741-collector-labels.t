use strict;
use warnings;
use utf8;

# Issue 741: top-bar indicators carry name and server state in title and
# aria-label, visible strip unchanged. Local-only Node driver.

use Capture::Tiny qw(capture);
use Encode ();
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
my $hostile = 'x" onmouseover="pwn()<b>&741';
for my $f ( [ hostile741dir => $hostile, 'ok', 'H', 5 ],
    [ chinese741dir => "\x{4e2d}\x{6587}741", 'ok', '', 6 ],
    [ long741dir => ( 'long741' x 20 ), 'running', 'L', 7 ] ) {
    $store->set_indicator( $f->[0], status => $f->[2], alias => $f->[3], priority => $f->[4] );
    my $file = File::Spec->catfile( $paths->indicator_dir( $f->[0] ), 'status.json' );
    open my $in, '<', $file or die $!; local $/; my $rec = JSON::PP->new->utf8(1)->decode(<$in>); close $in;
    $rec->{name} = $f->[1];
    open my $out, '>', $file or die $!; binmode $out;
    print {$out} JSON::PP->new->utf8(1)->encode($rec); close $out;
}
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
sub unattr { my ($v)=@_; $v//=''; $v =~ s/&(?:quot|#34|#x22);/"/gi; $v =~ s/&(?:lt|#60|#x3c);/</gi; $v =~ s/&(?:gt|#62|#x3e);/>/gi; $v =~ s/&(?:#39|#x27|apos);/'/gi; $v =~ s/&amp;/&/g; return $v }
sub attr_names { my ($x)=@_; return join ',', sort grep { $_ ne 'visible' && $_ ne 'whole' } keys %{$x||{}} }
sub js_id { my ($n)=@_; $n =~ s/([^A-Za-z0-9_.-])/sprintf '%%%02X', ord $1/ge; return $n }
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

{
    my $all = attrs($sbd);
    my $h = $all->{ js_id($hostile) };
    ok( $h && attr_names($h) eq 'aria-label,role,title'
          && unattr( $h->{title} ) eq "$hostile: ok"
          && unattr( $h->{'aria-label'} ) eq "$hostile: ok"
          && $sbd !~ /<b>&741/
          && ( $all->{ js_id("\x{4e2d}\x{6587}741") }{title} // '' ) eq "\x{4e2d}\x{6587}741: ok"
          && ( $all->{ 'long741' x 20 }{title} // '' ) eq ( 'long741' x 20 ) . ': running',
        '741 server: hostile quote angle amp parsed attrs exact, JS percent id, Chinese and long whole' )
      or diag explain $all;
    $main::server_hostile = $h;
    my @mac = $store->page_header_items( platform => 'macos',
        indicators => [ { name => 'menu741', status => 'ok', macmenu => 1 }, { name => 'bar741', status => 'dirty' } ] );
    my @ub = $store->page_header_items( platform => 'ubuntu',
        indicators => [ { name => 'menu741', status => 'ok', macmenu => 1 } ] );
    my $prompt = Developer::Dashboard::Prompt->new( paths => $paths, indicators => $store )
      ->render( cwd => $home, color => 0 );
    ok( @mac == 1 && $mac[0]{prog} eq 'bar741' && ( $mac[0]{state} // '' ) eq 'dirty'
          && @ub == 1 && ( $ub[0]{state} // '' ) eq 'ok'
          && $prompt !~ /title=|aria-label|: dirty/,
        '741 neighbours: macmenu leaves mac bar only, prompt PS1 gains no label' ) or diag $prompt;

    # User-stopped macmenu collector (issue 294): the move never
    # takes it, so its row stands on the mac bar and must carry
    # its state in words like every other row. The stop lives on
    # the collector's own status record, staged through the real
    # collector store; a collector started strictly later than
    # its stop is no longer stopped and leaves with menu741.
    require Developer::Dashboard::Collector;
    my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
    $collectors->write_status( 'halted741',
        { stopped_at => '2026-12-20T10:00:00', last_completed_at => '2026-12-20T09:00:00',
          running => 0, active_runs => 0 } );
    $collectors->write_status( 'restarted741',
        { stopped_at => '2026-12-20T10:00:00', last_started_at => '2026-12-20T11:00:00',
          running => 1, active_runs => 1 } );
    my $halted_rec    = $collectors->read_status('halted741');
    my $restarted_rec = $collectors->read_status('restarted741');
    ok( ( $halted_rec->{stopped_at} // '' ) eq '2026-12-20T10:00:00'
          && ( $halted_rec->{last_completed_at} // '' ) lt '2026-12-20T10:00:00'
          && !defined $halted_rec->{last_started_at}
          && ( $restarted_rec->{last_started_at} // '' ) gt ( $restarted_rec->{stopped_at} // '' )
          && !defined $collectors->read_status('menu741'),
        '741 stopped premise: stop record stands, restarted started later, menu has no record' )
      or diag explain [ $halted_rec, $restarted_rec ];
    my @mac_stopped = $store->page_header_items( platform => 'macos', indicators => [
        { name => 'menu741',      status => 'ok',      macmenu => 1 },
        { name => 'halted741',    status => 'stopped', macmenu => 1, managed_by_collector => 1, alias => 'H' },
        { name => 'restarted741', status => 'ok',      macmenu => 1, managed_by_collector => 1 },
        { name => 'bar741',       status => 'dirty' },
    ] );
    ok( join( ',', map { $_->{prog} } @mac_stopped ) eq 'halted741,bar741'
          && ( $mac_stopped[0]{state} // 'MISSING' ) eq 'stopped'
          && $mac_stopped[0]{status} eq '&#x1F6A8;'
          && $mac_stopped[0]{alias} eq 'H'
          && ( $mac_stopped[1]{state} // '' ) eq 'dirty',
        '741 neighbours: user-stopped macmenu row stands on mac bar with state stopped, menu and restarted leave' )
      or diag explain \@mac_stopped;
}

SKIP: {
    skip 'library or header script not served', 7 if $library !~ /D2WS/ || !defined $header_script;
    BAIL_OUT('DD_REQUIRE_NODE set and node absent') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
    skip 'node is not available', 7 if !command_in_path('node');
    my $dir = tempdir( CLEANUP => 1 );
    my $write = sub { my ( $n, $c ) = @_; my $p = File::Spec->catfile( $dir, $n );
        open my $fh, '>', $p or die $!; binmode $fh; print {$fh} Encode::is_utf8($c) ? Encode::encode_utf8($c) : $c; close $fh; return $p };
    my @rows = (
        { prog => 'git741', status => '&#x1F6A8;', alias => 'git', state => 'dirty' },
        { prog => 'docker741', status => '&#x1F534;', alias => '&#x1F433;', state => 'error' },
        { prog => 'tests741', status => '&#x1F7E0;', alias => 'tests', state => 'running' },
        { prog => 'quiet741', status => '', alias => '', state => '' },
        { prog => $hostile, status => '&#x2705;', alias => 'H', state => 'ok' },
        { prog => 'state741', status => '&#x2705;', alias => '<script>pwn()</script>&', state => 'ok"><svg onload=pwn()>' },
        { prog => "\x{4e2d}\x{6587}741", status => '&#x2705;', alias => '', state => 'ok' },
        { prog => 'samea741', status => '&#x2705;', alias => 'SAME', state => 'ok' },
        { prog => 'explicit741', status => '&#x2603;', alias => 'E', state => 'dirty' },
        { prog => 'sameb741', status => '&#x2705;', alias => 'SAME', state => 'secure' },
    );
    my $spec = $write->( 'spec.json', JSON::PP->new->utf8(1)->encode( { ids => \@ids,
        snapshot => { identity => 'ws:collectors', payload => { array => \@rows } },
        row => { identity => 'ws:collectors', payload =>
            { prog => 'tests741', status => '&#x1F7E2;', alias => 'tests', state => 'ok' } } } ) );
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'header-label-driver.js' );
    my ( $out, $err, $exit ) = capture { system( 'node', $driver,
        $write->( 'w.js', $library ), $write->( 'h.js', $header_script ), $spec ) };
    my $facts = $exit == 0 ? eval { JSON::PP->new->utf8(1)->decode($out) } : undef;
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
        my $ch = $ca->{ js_id($hostile) };
        ok( $ch && attr_names($ch) eq 'aria-label,role,title'
              && unattr( $ch->{title} ) eq "$hostile: ok"
              && attr_names( $ca->{state741} ) eq 'aria-label,role,title'
              && unattr( $ca->{state741}{title} ) eq 'state741: ok"><svg onload=pwn()>'
              && $html !~ /<svg|<script|<b>/
              && $main::server_hostile && $ch->{whole} eq $main::server_hostile->{whole},
            '741 client: hostile parsed attrs exact no handler, server equals client' )
          or diag $html;
        ok( ( $ca->{explicit741}{title} // '' ) eq 'explicit741: dirty'
              && ( $ca->{explicit741}{visible} // '' ) eq '&#x2603;E'
              && $html !~ /title="[^"]*&#[x0-9]/,
            '741 client: explicit icon row labelled exact, reference never in attributes' );
        ok( @{ $facts->{errors} } == 0, '741 client: no console errors' );
    }
}

# Layout gate is Ada eyeball desktop/phone+tooltip; here exact order only.
{
    my $code = $header_script; $code =~ s{//.*$}{}gm; $code =~ s{/\*.*?\*/}{}gs;
    my @pos = map { index $sbd, qq{id="status-$_"} } qw(git741 docker741 tests741 quiet741);
    ok( $code !~ /mouseover|mouseenter|tooltip/i
          && !( grep { $_ < 0 } @pos ) && $pos[0] < $pos[1] && $pos[1] < $pos[2] && $pos[2] < $pos[3]
          && $sbd =~ /status-datetime/ && $sbd =~ /dd-top-chrome/,
        '741: native title only, strip order exact; layout is Ada eyeball gate' );
}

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
