use strict;
use warnings;

# Issue 579, narrowed by Ryan 20 Dec 2026 to the two seats
# still broken at master 01306f37, the rest having been
# closed by 479, 619 and 620 and not pinned again here
# beyond named controls. The config-root and editor-scope
# words of the ticket have no seat on master until 546 and
# are not pinned here; they are the 546 composition gate.
#
# A. Mixed-family IPv6 invisibility. Windows discovery asks
# netstat -p tcp, which is IPv4 only, and any IPv4 listener
# on the port short-circuits the Get-NetTCPConnection
# fallback, so a ::1 listener beside a 127.0.0.1 one is
# never discovered at all: a valid own ::1 start beside a
# foreign 127.0.0.1 neighbour exhausts its polls and tears
# its own working child down. The same pid holding both
# families is judged on the IPv4 row alone, because the
# address read stops once every candidate has some address.
# An IPv6-only listener already works through the fallback
# and stands here as a control, exact and wildcard and
# neighbour judgements beside it.
#
# Unparseable address data fails closed (Ryan, 18 Dec 2026,
# ruling 3). The interpretation pinned here, named plainly:
# a table row carrying an address this code cannot parse
# (999.999.999.999 stands for the shape) is NOT a pid the
# table genuinely names with no address. Genuinely no
# address keeps the narrow port-only judgement 620 pinned;
# unparseable data present must never mint or read ready an
# own listener on port alone, and a foreign unparseable
# listener counts as contending, never waved through as a
# neighbour - including beside a valid own listener, where
# the Windows start and readiness must refuse rather than
# drop it from the judged set (Ryan, 20 Dec 2026: fail
# closed in, not contending-only). At master the address
# is dropped on the floor and the pid reads unread, which
# is port-only by accident. Caller audit, same class: the
# only mint and ready seats are the two starts and
# readiness; the POSIX start already judges the contending
# set, stop, shutdown-wait and discovery seats take only
# gate-proven listeners, so an unparseable stranger is
# never signalled or adopted there, and the one retry loop
# is _restart_web_with_retry, whose three callers (serve,
# restart all, restart web) never eval it and whose
# readiness call stands outside any eval. That loop is
# driven whole below.
#
# B. Generation change refuses loudly (Ryan, 18 Dec 2026,
# ruling 2): a generation change between selection and
# confirmation, or between the gate and the state write,
# refuses loudly naming the old and the new identity, with
# no silent re-run of selection in the same start and no
# readiness confirmed across two generations. Master is
# safe but silent: readiness counts confirmation polls
# across a reissued pid and across two proven pids alike
# and returns ready, and the start re-polls in silence to a
# generic exhaustion that names neither generation. The
# identity is the 479 one - pid plus creation ticks - so a
# loud refusal names the ticks where the pid stands and
# both pids where the holder changed. A foreign successor
# is never ready and never minted, as a control; the same
# generation still starts and reads ready, its approved
# ticks in the record. The restart caller is part of the
# seat: it evals the start and retries the generic
# exhaustion wording, so a refusal that merely adds the
# ticks to that wording would be silently re-run and could
# succeed on the new generation. A generation refusal is
# non-retryable - one spawn, both ticks named - while an
# ordinary transient failure still retries.
#
# Staging, named plainly. The A cells drive the real
# discovery and the real address read whole; only the
# platform commands are shims on PATH, and each shim answers
# faithfully what it was asked, so any correct fix is judged
# on its verdict and none is dictated: netstat -p tcp prints
# IPv4 rows only, -p tcpv6 IPv6 rows only in brackets, no -p
# both families, exactly as the real command; the PowerShell
# shim answers Get-NetTCPConnection whole, JSON with
# LocalAddress where asked, a bare object for one listener,
# plain pids where no address is named. Asking tcpv6,
# dropping -p, or merging the PowerShell table all pass
# here. The sockets are real and every cell asserts its
# wire premise first. Procfs is absent in the Windows cells,
# as it is on a Windows box, never this leg's real tables
# naming the fixture socket. The PowerShell table cache is
# cleared between cells and ports are never shared between
# worlds. Spawn, process listing and teardown are the 479
# seams t/1208 stages. In the B cells the listing rows are
# mutable on purpose: a readiness generation flips at the
# top of the second poll, whole-poll consistent either side,
# so any capture point inside a poll sees the change; the
# start generation flips in a pass-through wrapper on the
# accepting probe - the real probe answers first, its
# verdict is never stubbed, and the world changes between
# the gate and the write, which is the seat itself. Every
# flip is asserted to have happened, so no cell passes on a
# world that never changed.
#
# Platforms, honest per road: the shim cells are Perl scripts
# on PATH, so a real MSWin32 leg skips them named and judges
# instead the deciding real cells at the end - two real
# child listeners, 127.0.0.1 and ::1 at one port under
# distinct pids, real discovery and real judged-host, no
# shim anywhere. A box that will not bind ::1 skips the IPv6
# cells named; a skip is not a pass. The B cells force the
# Windows road and run on every leg. One POSIX judged-host
# control holds the other road against a Windows-only fix
# breaking it.

use File::Temp qw(tempdir);
use File::Spec;
use IO::Socket::INET;
use Test::More;
use Time::HiRes ();

my $have_socket_ip = eval { require IO::Socket::IP; 1 } ? 1 : 0;

use lib 'lib';

use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $home, 'state' );
local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;

my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );

{
    package Local::I579Runner;
    sub new { bless {}, shift }
    sub running_loops { return () }
    sub loop_state    { return undef }
}

my $manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub { die "no real serve is built in this file\n" },
    config      => $config,
    files       => $files,
    paths       => $paths,
    runner      => Local::I579Runner->new,
);

my $staged = 999001;
$staged++ while kill 0, $staged;
my $foreign = $staged + 1000;
$foreign++ while kill 0, $foreign;
my $successor = $foreign + 1000;
$successor++ while kill 0, $successor;

my $old_ticks = 111111111;
my $new_ticks = 222222222;

sub _listen {
    my ( $addr, $port ) = @_;
    return undef if $addr =~ /:/ && !$have_socket_ip;
    my $class = $addr =~ /:/ ? 'IO::Socket::IP' : 'IO::Socket::INET';
    return $class->new(
        LocalAddr => $addr,
        LocalPort => $port || 0,
        Listen    => 512,
        Proto     => 'tcp',
        ReuseAddr => 0,
    );
}

sub _accepts {
    my ( $addr, $port ) = @_;
    return 0 if $addr =~ /:/ && !$have_socket_ip;
    my $class  = $addr =~ /:/ ? 'IO::Socket::IP' : 'IO::Socket::INET';
    my $socket = $class->new(
        PeerAddr => $addr,
        PeerPort => $port,
        Proto    => 'tcp',
        Timeout  => 2,
    );
    return 0 if !$socket;
    close $socket;
    return 1;
}

# The faithful platform shims. Rows ride the environment as
# pid|address pairs; what each command prints is decided by
# what it was asked, never by the cell.
my $perl_bin = $^X =~ m{^/} ? $^X : '/usr/bin/perl';
my $shim_dir = File::Spec->catdir( $home, 'shim-windows' );
mkdir $shim_dir or die "cannot mkdir $shim_dir: $!";

sub _write_shim {
    my ( $name, $body ) = @_;
    my $path = File::Spec->catfile( $shim_dir, $name );
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} "#!$perl_bin\n$body";
    close $fh;
    chmod 0755, $path or die "cannot chmod $path: $!";
    return $path;
}

_write_shim( 'netstat', <<'SHIM' );
use strict;
use warnings;
my $port = $ENV{DD579_PORT} || 0;
my $proto;
for my $i ( 0 .. $#ARGV ) {
    $proto = lc $ARGV[ $i + 1 ] if $ARGV[$i] eq '-p' && defined $ARGV[ $i + 1 ];
}
print "\nActive Connections\n\n  Proto  Local Address          Foreign Address        State           PID\n";
exit 0 if $ENV{DD579_NOBODY};
for my $row ( map { [ split /\|/, $_, 2 ] } split /;/, ( $ENV{DD579_ROWS} || '' ) ) {
    my ( $pid, $addr ) = @{$row};
    my $v6 = $addr =~ /:/ ? 1 : 0;
    # The real command: -p tcp is IPv4 only, -p tcpv6 IPv6
    # only, no -p both. This is the whole fault, staged
    # faithfully so no fix shape is dictated.
    next if defined $proto && $proto eq 'tcp'   && $v6;
    next if defined $proto && $proto eq 'tcpv6' && !$v6;
    my $local   = $v6 ? "[$addr]:$port" : "$addr:$port";
    my $foreign = $v6 ? '[::]:0'        : '0.0.0.0:0';
    print "  TCP    $local           $foreign              LISTENING       $pid\n";
}
SHIM

my $powershell = _write_shim( 'powershell-table', <<'SHIM' );
use strict;
use warnings;
my $port    = $ENV{DD579_PORT} || 0;
my $command = join ' ', @ARGV;
my @rows = map { [ split /\|/, $_, 2 ] } split /;/, ( $ENV{DD579_ROWS} || '' );
if ( $ENV{DD579_PS_PLAIN} || $command !~ /LocalAddress/ ) {
    print "$_->[0]\n" for @rows;
}
elsif ( $command =~ /ConvertTo-Json/ ) {
    my @json = map { qq{{"LocalAddress":"$_->[1]","LocalPort":$port,"State":"Listen","OwningProcess":$_->[0]}} } @rows;
    if ( @json == 1 && $command !~ /-AsArray|\@\s*\(/ ) { print "$json[0]\n" }
    else { print '[' . join( ',', @json ) . "]\n" }
}
elsif ( $command =~ /ConvertTo-Csv/ ) {
    print qq{"LocalAddress","LocalPort","State","OwningProcess"\n};
    print qq{"$_->[1]","$port","Listen","$_->[0]"\n} for @rows;
}
else {
    print "LocalAddress LocalPort State  OwningProcess\n";
    print "------------ --------- -----  -------------\n";
    print "$_->[1] $port Listen $_->[0]\n" for @rows;
}
SHIM

sub _rows { return join ';', map { join '|', @{$_} } @_ }

# _staged(\%opts, $code)
# The 479 ground staged for one cell: the road forced, the
# spawn the staged pid, the listing the cell's own rows (a
# coderef where the world must change mid-cell), no marker,
# three stability polls, two confirmation polls, no sleep.
# Real-table cells get the shims on PATH, no procfs, and the
# real discovery and address read whole; the rest get the
# discovery and address seams the cell names. The accepting
# probe is never stubbed in any shape; the one wrapper, in
# the start generation cell, calls the real probe and flips
# the world after its answer.
# Input: options and a coderef. Output: answer and terminated.
sub _staged {
    my ( $opts, $code ) = @_;
    no warnings 'redefine';
    delete $manager->{_powershell_listener_table};
    my @terminated;
    local $ENV{PATH}         = $opts->{real_table} ? $shim_dir : $ENV{PATH};
    local $ENV{DD579_ROWS}   = $opts->{rows} // '';
    local $ENV{DD579_PORT}   = $opts->{port} // 0;
    local $ENV{DD579_NOBODY} = $opts->{nobody}   ? 1 : '';
    local $ENV{DD579_PS_PLAIN} = $opts->{ps_plain} ? 1 : '';
    local *Developer::Dashboard::RuntimeManager::is_windows =
      sub { return exists $opts->{windows} ? ( $opts->{windows} ? 1 : 0 ) : 1 };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command =
      sub { return ('perl.exe') };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
      sub { return $staged };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls    = sub { $opts->{polls} // 3 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { 2 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval      = sub { $opts->{interval} // 0 };
    local *Developer::Dashboard::RuntimeManager::_configured_websocket_port  = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host =
      sub { return $opts->{config_host} };
    my $rows = $opts->{rows_cb} || sub {
        return [ { pid => $staged, ppid => 1, ticks => $old_ticks, started => 1000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows            = $rows;
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = $rows;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_ps_processes            = sub { return () };
    my $real_running = \&Developer::Dashboard::RuntimeManager::_pid_is_running;
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
        # Every staged pid reads alive, the foreign one
        # included: it was chosen dead, so a liveness read
        # dropping it would green a foreign cell on its
        # absence, and a later real reuse of the number
        # must not change the world either.
        return 1 if $_[1] && ( $_[1] == $staged || $_[1] == $successor || $_[1] == $foreign );
        return $_[0]->$real_running( $_[1] );
    };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child = sub {
        push @terminated, $_[1];
        return 9;
    };
    my $answer;
    if ( $opts->{real_table} ) {
        local *Developer::Dashboard::RuntimeManager::_powershell_command =
          sub { return $powershell };
        local *Developer::Dashboard::RuntimeManager::_listener_socket_table_paths =
          sub { return () };
        local *Developer::Dashboard::RuntimeManager::_process_fd_paths =
          sub { return () };
        use warnings 'redefine';
        $answer = $code->();
    }
    else {
        my $listeners = $opts->{listeners_cb} || sub { return @{ $opts->{listeners} || [] } };
        my $addrs     = $opts->{addrs} || {};
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub { return $listeners->() };
        local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
          sub { return { map { $_ => [ @{ $addrs->{$_} } ] } keys %{$addrs} } };
        use warnings 'redefine';
        $answer = $code->();
    }
    delete $manager->{_powershell_listener_table};
    return ( $answer, \@terminated );
}

# _start($host, $port, \%opts)
# One Windows start, the record read back before cleanup.
# Output: hash of pid, error, state, pidfile, terminated.
sub _start {
    my ( $host, $port, $opts ) = @_;
    $manager->_cleanup_web_files;
    my ( $result, $terminated ) = _staged(
        { config_host => $host, port => $port, %{ $opts || {} } },
        sub {
            my $pid = eval {
                $manager->_start_web_windows_background(
                    host => $host, port => $port, workers => 1 );
            };
            my $error   = $@ || '';
            my $pidfile = $files->read('web_pid');
            chomp $pidfile if defined $pidfile;
            return {
                pid     => $pid,
                error   => $error,
                state   => scalar $manager->web_state,
                pidfile => $pidfile,
            };
        },
    );
    $result->{terminated} = $terminated;
    $manager->_cleanup_web_files;
    return $result;
}

# _table($port, $rows, $code, \%extra)
# One real-discovery judgement over the shims.
sub _table {
    my ( $port, $rows, $code, $extra ) = @_;
    my ($answer) = _staged(
        { real_table => 1, port => $port, rows => $rows, %{ $extra || {} } },
        $code,
    );
    return $answer;
}

# _ready_table($host, $port, $rows)
# Readiness over the real tables, the running record naming
# the staged pid, adoption counted.
# Output: (ready boolean or undef on death, error, adoptions).
sub _ready_table {
    my ( $host, $port, $rows ) = @_;
    my $adoptions = 0;
    my $answer = _table(
        $port, $rows,
        sub {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::running_web = sub {
                return { pid => $staged, port => $port, host => $host, status => 'running' };
            };
            local *Developer::Dashboard::RuntimeManager::_adopt_ready_listener =
              sub { $adoptions++; return };
            use warnings 'redefine';
            my $ready = eval { $manager->_web_runtime_ready( $staged, $port ) ? 1 : 0 };
            return [ $ready, $@ || '' ];
        },
        { config_host => $host },
    );
    return ( @{$answer}, $adoptions );
}

my $v6_probe = $have_socket_ip ? _listen('::1') : undef;
my $v6_bindable = $v6_probe ? 1 : 0;
close $v6_probe if $v6_probe;
my $v6_skip = !$have_socket_ip
  ? 'IO::Socket::IP does not load on this box, so the IPv6 seat is judged on the legs where it does, never passed here'
  : 'this box will not bind ::1, so the IPv6 seat is judged on the legs that do, never passed here';

sub _both_families {
    for ( 1 .. 10 ) {
        my $v4 = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
        my $port = $v4->sockport;
        my $v6 = _listen( '::1', $port );
        return ( $v4, $v6, $port ) if $v6;
        close $v4;
    }
    die "no one port stood on both families\n";
}

SKIP: {
    skip 'the table shims are Perl scripts on PATH, so the forced legs judge the Windows tables, the real MSWin32 leg judges the real commands at the end of this file', 15
      if $^O eq 'MSWin32';
    skip $v6_skip, 15 if !$v6_bindable;

    # The mixed port: a foreign 127.0.0.1 listener and the
    # own ::1 listener, both real, one port. At master
    # netstat -p tcp names the foreign pid alone and the
    # fallback never runs.
    my ( $v4, $v6, $port ) = _both_families();
    ok( _accepts( '127.0.0.1', $port ) && _accepts( '::1', $port ),
        "premise (mixed): real listeners accept on 127.0.0.1 and ::1 at one port $port" );
    my $mixed = _rows( [ $foreign, '127.0.0.1' ], [ $staged, '::1' ] );
    my $found = _table( $port, $mixed,
        sub { return [ sort { $a <=> $b } $manager->_listener_pids_for_port( $port, 1, '::1' ) ] } );
    is_deeply( $found, [ sort { $a <=> $b } ( $staged, $foreign ) ],
        '579 (mixed): discovery names both listeners on a mixed-family port, the IPv4 row never short-circuits the IPv6 one' );
    my $judged6 = _table( $port, $mixed,
        sub { return [ $manager->_listeners_on_judged_host( $port, '::1', $manager->_listener_pids_for_port( $port, 1, '::1' ) ) ] } );
    is_deeply( $judged6, [$staged],
        '579 (mixed): judged on ::1 the own listener stands and the 127.0.0.1 stranger does not' );
    my $judged4 = _table( $port, $mixed,
        sub { return [ $manager->_listeners_on_judged_host( $port, '127.0.0.1', $manager->_listener_pids_for_port( $port, 1, '127.0.0.1' ) ) ] } );
    is_deeply( $judged4, [$foreign],
        'control (mixed reverse): judged on 127.0.0.1 the foreign listener stands and the ::1 one does not, family strict either way' );
    my ($ready) = _ready_table( '::1', $port, $mixed );
    is( $ready, 1,
        '579 (mixed): the own ::1 serve reads ready beside a foreign 127.0.0.1 neighbour' );
    my $result = _start( '::1', $port, { real_table => 1, rows => $mixed } );
    is( $result->{pid}, $staged,
        '579 (mixed): a valid own ::1 start beside a foreign 127.0.0.1 neighbour starts, never exhausts undiscovered' )
      or diag( 'error: ' . $result->{error} );
    is( ref $result->{state} eq 'HASH' ? $result->{state}{host} : undef, '::1',
        '579 (mixed): and the record written names the ::1 host it was configured to' );
    is_deeply( $result->{terminated}, [],
        '579 (mixed): and its working child is never torn down for discovery asking one family' );

    # One pid, both families: the address read stops at
    # master once the candidate has the IPv4 row, so the
    # ::1 judgement drops the own serve whole.
    my $dual = _rows( [ $staged, '127.0.0.1' ], [ $staged, '::1' ] );
    my $dual_judged = _table( $port, $dual,
        sub { return [ $manager->_listeners_on_judged_host( $port, '::1', $manager->_listener_pids_for_port( $port, 1, '::1' ) ) ] } );
    is_deeply( $dual_judged, [$staged],
        '579 (dual): an own pid holding both families stands judged on ::1, the first family read never ends the address read' );
    my $dual_start = _start( '::1', $port, { real_table => 1, rows => $dual } );
    is( $dual_start->{pid}, $staged,
        '579 (dual): and its ::1 start starts' )
      or diag( 'error: ' . $dual_start->{error} );
    close $v4;
    close $v6;

    # Controls the fallback already carries: refusing or
    # losing IPv6 whole reds here.
    my $only6 = _listen('::1') or die "cannot bind ::1: $!";
    my $port6 = $only6->sockport;
    ok( _accepts( '::1', $port6 ), 'premise (v6 only): the ::1 listener accepts' );
    my $found6 = _table( $port6, _rows( [ $staged, '::1' ] ),
        sub { return [ $manager->_listener_pids_for_port( $port6, 1, '::1' ) ] } );
    is_deeply( $found6, [$staged],
        'control (v6 only): an IPv6-only listener is still discovered' );
    my ($ready6) = _ready_table( '::1', $port6, _rows( [ $staged, '::1' ] ) );
    is( $ready6, 1, 'control (v6 only): and still reads ready' );
    my $wild6 = _table( $port6, _rows( [ $staged, '::' ] ),
        sub { return [ $manager->_listeners_on_judged_host( $port6, '::1', $staged ) ] } );
    is_deeply( $wild6, [$staged],
        'control (v6 wildcard): a :: listener stands judged on ::1' );
    my $wild4 = _table( $port6, _rows( [ $staged, '0.0.0.0' ] ),
        sub { return [ $manager->_listeners_on_judged_host( $port6, '::1', $staged ) ] } );
    is_deeply( $wild4, [],
        'control (family strict): a 0.0.0.0 listener never proves ::1 without dual-stack evidence in the table' );
    close $only6;
}

SKIP: {
    skip 'the table shims are Perl scripts on PATH, so the forced legs judge the Windows tables, never a real MSWin32 leg', 20
      if $^O eq 'MSWin32';

    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ), 'premise (IPv4 tables): the listener accepts on 127.0.0.1' );
    my $wild = _table( $port, _rows( [ $staged, '0.0.0.0' ] ),
        sub { return [ $manager->_listeners_on_judged_host( $port, '127.0.0.1', $staged ) ] } );
    is_deeply( $wild, [$staged],
        'control (IPv4 wildcard): a 0.0.0.0 listener stands judged on 127.0.0.1' );
    my $neighbour = _table( $port, _rows( [ $foreign, '127.0.0.2' ] ),
        sub { return [ $manager->_listeners_on_judged_host( $port, '127.0.0.1', $foreign ) ] } );
    is_deeply( $neighbour, [],
        'control (neighbour): a 127.0.0.2 listener is no contention on 127.0.0.1' );
    my $contending = _table( $port, _rows( [ $foreign, '127.0.0.1' ] ),
        sub { return [ $manager->_port_listeners_contending( $port, '127.0.0.1', $foreign ) ] } );
    is_deeply( $contending, [$foreign],
        'control (contending): a foreign listener on the exact judged address contends' );

    # Unparseable address data, own side. Discovery names
    # the pid - the row is a real listening row - and a real
    # socket accepts, so only the unparseable address stands
    # between master and a minted record.
    my $bad = _rows( [ $staged, '999.999.999.999' ] );
    my $found_bad = _table( $port, $bad,
        sub { return [ $manager->_listener_pids_for_port( $port, 1, '127.0.0.1' ) ] } );
    is_deeply( $found_bad, [$staged],
        'premise (unparseable): discovery names the pid, the row stands in the table whole' );
    my ($bad_ready) = _ready_table( '127.0.0.1', $port, $bad );
    ok( !$bad_ready,
        '579 (unparseable): an own listener whose only table address cannot be parsed never reads ready on port alone' );
    my $bad_start = _start( '127.0.0.1', $port, { real_table => 1, rows => $bad } );
    ok( !defined $bad_start->{pid} && $bad_start->{error} ne '',
        '579 (unparseable): and its start refuses loudly, unparseable data is not genuinely no address' )
      or diag( 'pid: ' . ( $bad_start->{pid} // 'undef' ) . ' error: ' . $bad_start->{error} );
    ok( !defined $bad_start->{state} && !defined $bad_start->{pidfile},
        '579 (unparseable): and no web state or pidfile is minted from an address nobody could read' );
    is_deeply( $bad_start->{terminated}, [$staged],
        '579 (unparseable): and the bounded refusal tears the spawned family down' );

    # Unparseable, foreign side: never a neighbour. A fix
    # that drops the pid whole to pass the cells above reds
    # here.
    my $bad_foreign = _table( $port, _rows( [ $foreign, '999.999.999.999' ] ),
        sub { return [ $manager->_port_listeners_contending( $port, '127.0.0.1', $foreign ) ] } );
    is_deeply( $bad_foreign, [$foreign],
        '579 (unparseable foreign): a foreign listener with an unparseable address counts as contending, never waved through' );

    # Unparseable foreign beside a valid own listener, the
    # seat a contending unit cell cannot decide: the Windows
    # start judges the judged-host set, so a fix dropping
    # the unparseable stranger from that set starts and
    # mints beside a contender nobody could read, and
    # readiness confirms on the same dropped set. Fail
    # closed is in, not contending-only.
    my $own_bad = _rows( [ $staged, '127.0.0.1' ], [ $foreign, '999.999.999.999' ] );
    my $found_both = _table( $port, $own_bad,
        sub { return [ sort { $a <=> $b } $manager->_listener_pids_for_port( $port, 1, '127.0.0.1' ) ] } );
    is_deeply( $found_both, [ sort { $a <=> $b } ( $staged, $foreign ) ],
        'premise (unparseable beside own): discovery names the valid own listener and the unparseable stranger whole' );
    my ( $bad_beside_ready, undef, $bad_adoptions ) =
      _ready_table( '127.0.0.1', $port, $own_bad );
    ok( !$bad_beside_ready,
        '579 (unparseable beside own): readiness never confirms beside a contender whose address nobody could parse' );
    is( $bad_adoptions, 0,
        '579 (unparseable beside own): and nothing is adopted behind that refusal' );
    my $bad_beside = _start( '127.0.0.1', $port, { real_table => 1, rows => $own_bad } );
    ok( !defined $bad_beside->{pid} && $bad_beside->{error} ne '',
        '579 (unparseable beside own): a Windows start with a valid own listener and a foreign unparseable one refuses loudly' )
      or diag( 'pid: ' . ( $bad_beside->{pid} // 'undef' ) . ' error: ' . $bad_beside->{error} );
    ok( !defined $bad_beside->{state} && !defined $bad_beside->{pidfile},
        '579 (unparseable beside own): and no web state or pidfile is minted beside the unread contender' );
    is_deeply( $bad_beside->{terminated}, [$staged],
        '579 (unparseable beside own): and the bounded refusal tears the spawned family down, the stranger never touched' );
    my $neighbour_start = _start( '127.0.0.1', $port,
        { real_table => 1,
          rows => _rows( [ $staged, '127.0.0.1' ], [ $foreign, '127.0.0.2' ] ) } );
    is( $neighbour_start->{pid}, $staged,
        'control (valid neighbour): the same start beside a foreign listener proven on 127.0.0.2 still starts, fail closed is for unread data only' )
      or diag( 'error: ' . $neighbour_start->{error} );
    is( ref $neighbour_start->{state} eq 'HASH' ? $neighbour_start->{state}{pid} : undef, $staged,
        'control (valid neighbour): and its record names its own pid' );

    # The narrow case that stands: the table genuinely
    # carries no address at all - netstat names nobody and
    # the fallback answers the bare pid - so port-only is
    # still the judgement, and a fix refusing it reds here.
    my $plain = _start( '127.0.0.1', $port,
        { real_table => 1, rows => _rows( [ $staged, '127.0.0.1' ] ),
          nobody => 1, ps_plain => 1 } );
    is( $plain->{pid}, $staged,
        'control (no address): a pid the tables name with no address at all keeps the narrow port-only judgement and starts' )
      or diag( 'error: ' . $plain->{error} );
    is( ref $plain->{state} eq 'HASH' ? $plain->{state}{pid} : undef, $staged,
        'control (no address): and its record names its pid' );
    close $socket;
}

# One POSIX control: the judged-host judgement the other
# road shares, neighbour dropped and exact standing, so a
# Windows fix cannot break it in silence.
{
    my ($judged) = _staged(
        { windows => 0,
          addrs => { $staged => ['127.0.0.1'], $foreign => ['127.0.0.2'] } },
        sub { return [ $manager->_listeners_on_judged_host( 7890, '127.0.0.1', $staged, $foreign ) ] },
    );
    is_deeply( $judged, [$staged],
        'control (POSIX): the exact listener stands and the 127.0.0.2 neighbour does not, on the POSIX road too' );
}

# B. Generation change. _ready_world drives readiness over a
# mutable world: the running record is consulted once at the
# top of every poll, so the flip the cell names lands whole
# between poll one and poll two, and the listing, the
# listeners and the record agree either side of it.
# Input: port, a world hash the flip mutates, the flip.
# Output: (ready or undef, error, polls seen).
sub _ready_world {
    my ( $port, $world, $flip ) = @_;
    $manager->_cleanup_web_files;
    my $polls = 0;
    my ($answer) = _staged(
        {
            config_host  => '127.0.0.1',
            listeners_cb => sub { return ( $world->{listener} ) },
            addrs        => { $staged => ['127.0.0.1'], $successor => ['127.0.0.1'],
                              $foreign => ['127.0.0.1'] },
            rows_cb => sub {
                return [
                    { pid => $staged,    ppid => 1, ticks => $world->{ticks}, started => 1000 },
                    { pid => $successor, ppid => 1, ticks => $new_ticks,      started => 2000 },
                ];
            },
        },
        sub {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::running_web = sub {
                $polls++;
                $flip->() if $polls == 2 && $flip;
                return { pid => $world->{running}, port => $port,
                    host => '127.0.0.1', status => 'running' };
            };
            use warnings 'redefine';
            my $ready = eval { $manager->_web_runtime_ready( $staged, $port ) ? 1 : 0 };
            return [ $ready, $@ || '' ];
        },
    );
    return ( @{$answer}, $polls );
}

{
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ),
        'premise (generation readiness): the listener accepts throughout, only its generation changes' );

    # Same pid, reissued between confirmation polls. Two
    # confirmation polls stand, so master counts one poll of
    # each generation and returns ready.
    my $world = { listener => $staged, running => $staged, ticks => $old_ticks };
    my ( $ready, $error, $polls ) = _ready_world( $port, $world,
        sub { $world->{ticks} = $new_ticks } );
    ok( $polls >= 2 && $world->{ticks} == $new_ticks,
        'premise (generation readiness): the second poll ran and the ticks had changed under the same pid' );
    ok( !defined $ready && $error ne '',
        '579 (generation readiness): a pid reissued between confirmation polls refuses loudly, never ready across generations and never a silent zero' )
      or diag( 'ready: ' . ( $ready // 'undef' ) . ' error: ' . $error );
    like( $error, qr/$old_ticks/,
        '579 (generation readiness): and the refusal names the old generation ticks' );
    like( $error, qr/$new_ticks/,
        '579 (generation readiness): and the new generation ticks' );
    ok( !defined scalar $manager->web_state,
        '579 (generation readiness): and nothing is adopted or written under the new generation' );
    $manager->_cleanup_web_files;

    # Two proven holders: poll one the staged serve, poll
    # two another proven own pid in the record and the
    # listing alike. Combined counting satisfies the two
    # confirmation polls at master; the ruling is a loud
    # refusal naming both, no silent re-run.
    my $world2 = { listener => $staged, running => $staged, ticks => $old_ticks };
    my ( $ready2, $error2, $polls2 ) = _ready_world( $port, $world2,
        sub { $world2->{listener} = $successor; $world2->{running} = $successor } );
    my $two_holders_stood = $polls2 >= 2 && $world2->{listener} == $successor;
    ok( $two_holders_stood,
        'premise (two holders): the second poll ran with the successor holding the port' );
    SKIP: {
        skip 'the two-holders premise never stood, so its verdicts are not judged on a world that never changed', 3
          if !$two_holders_stood;
        ok( !defined $ready2 && $error2 ne '',
            '579 (two holders): readiness never confirms on one poll each of two proven generations, it refuses loudly' )
          or diag( 'ready: ' . ( $ready2 // 'undef' ) . ' error: ' . $error2 );
        ok( $error2 =~ /\b$staged\b/ && $error2 =~ /\b$successor\b/,
            '579 (two holders): and the refusal names the old and the new pid' )
          or diag( 'error: ' . $error2 );
        ok( !defined scalar $manager->web_state,
            '579 (two holders): and no record is written under either generation by the refused confirmation' );
    }
    $manager->_cleanup_web_files;

    # Controls: the same generation confirms, and a foreign
    # successor is never ready however the refusal is shaped.
    my $world3 = { listener => $staged, running => $staged, ticks => $old_ticks };
    my ( $ready3, $error3 ) = _ready_world( $port, $world3, undef );
    is( $ready3, 1,
        'control (same generation): one generation standing through both polls still reads ready' )
      or diag( 'error: ' . $error3 );
    my $world4 = { listener => $staged, running => $staged, ticks => $old_ticks };
    my ( $ready4, $error4, $polls4 ) = _ready_world( $port, $world4,
        sub { $world4->{listener} = $foreign } );
    ok( $polls4 >= 2 && $world4->{listener} == $foreign,
        'premise (foreign successor): the second poll ran with a stranger holding the port' );
    ok( !$ready4,
        'control (foreign successor): a stranger taking the port mid-confirmation is never ready, bounded or loud' );
    ok( !defined scalar $manager->web_state,
        'control (foreign successor): and the predecessor state is never written under it' );
    $manager->_cleanup_web_files;
    close $socket;
}

{
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ),
        'premise (generation start): the listener accepts, so the gate and the probe both stand before the change' );

    # The generation changes after the gate approved it and
    # after the real probe accepted, before the write: a
    # pass-through wrapper, the real verdict first. Master
    # re-polls in silence to a generic exhaustion.
    my $ticks  = $old_ticks;
    my $flips  = 0;
    my $result;
    {
        no warnings 'redefine';
        my $real_probe =
          \&Developer::Dashboard::RuntimeManager::_port_accepting_connections;
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub {
            my $answer = $_[0]->$real_probe( $_[1], $_[2] );
            if ( $answer && !$flips ) { $flips++; $ticks = $new_ticks }
            return $answer;
        };
        use warnings 'redefine';
        $result = _start( '127.0.0.1', $port,
            { listeners => [$staged],
              addrs     => { $staged => ['127.0.0.1'] },
              rows_cb   => sub {
                  return [ { pid => $staged, ppid => 1, ticks => $ticks, started => 1000 } ];
              } } );
    }
    ok( $flips == 1 && $ticks == $new_ticks,
        'premise (generation start): the probe accepted once and the generation changed behind it' );
    ok( !defined $result->{pid} && $result->{error} ne '',
        '579 (generation start): a generation changed between the gate and the write refuses, never mints' );
    like( $result->{error}, qr/$old_ticks/,
        '579 (generation start): and the refusal names the approved old ticks, no silent re-poll to a generic exhaustion' );
    like( $result->{error}, qr/$new_ticks/,
        '579 (generation start): and the live new ticks' );
    ok( !defined $result->{state} && !defined $result->{pidfile},
        '579 (generation start): and no state or pidfile stands behind the refusal' );
    is_deeply( $result->{terminated}, [$staged],
        '579 (generation start): and the spawned family is torn down, never left behind a refused start' );

    # The same world unflipped: the start the cells above
    # refuse must still stand, approved ticks in the record.
    my $control = _start( '127.0.0.1', $port,
        { listeners => [$staged], addrs => { $staged => ['127.0.0.1'] } } );
    is( $control->{pid}, $staged,
        'control (same generation start): one generation from spawn to write still starts' )
      or diag( 'error: ' . $control->{error} );
    is( ref $control->{state} eq 'HASH' ? $control->{state}{startticks} : undef,
        "$old_ticks",
        'control (same generation start): and the record carries the approved ticks whole' );
    close $socket;
}

# The restart caller whole. _restart_web_with_retry evals
# the start and retries the generic exhaustion wording, so
# the start cell above alone cannot decide ruling 2: a
# refusal that merely adds both ticks to that wording greens
# it and is then silently re-run here, and the second spawn
# can succeed on the new generation. Spawn count is the
# judge. An ordinary transient failure - nobody listening
# on the first attempt, the serve standing on the second -
# must still retry, so a fix refusing every retry reds.
{
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ),
        'premise (restart): the listener accepts, only the generation and the attempt change' );

    my $restart = sub {
        my (%opts) = @_;
        $manager->_cleanup_web_files;
        my $spawns = $opts{spawns};
        my ( $result, $terminated ) = _staged(
            { config_host => '127.0.0.1', port => $port, %{ $opts{staged} } },
            sub {
                no warnings 'redefine';
                local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
                  sub { ${$spawns}++; return $staged };
                use warnings 'redefine';
                my $pid = eval {
                    $manager->_restart_web_with_retry(
                        host => '127.0.0.1', port => $port, workers => 1 );
                };
                my $error   = $@ || '';
                my $pidfile = $files->read('web_pid');
                chomp $pidfile if defined $pidfile;
                return { pid => $pid, error => $error,
                    state => scalar $manager->web_state, pidfile => $pidfile };
            },
        );
        $result->{terminated} = $terminated;
        $manager->_cleanup_web_files;
        return $result;
    };

    my $ticks  = $old_ticks;
    my $flips  = 0;
    my $spawns = 0;
    my $result;
    {
        no warnings 'redefine';
        my $real_probe =
          \&Developer::Dashboard::RuntimeManager::_port_accepting_connections;
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub {
            my $answer = $_[0]->$real_probe( $_[1], $_[2] );
            if ( $answer && !$flips ) { $flips++; $ticks = $new_ticks }
            return $answer;
        };
        use warnings 'redefine';
        $result = $restart->(
            spawns => \$spawns,
            staged => { listeners => [$staged],
                addrs   => { $staged => ['127.0.0.1'] },
                rows_cb => sub {
                    return [ { pid => $staged, ppid => 1, ticks => $ticks, started => 1000 } ];
                } } );
    }
    ok( $flips == 1 && $ticks == $new_ticks,
        'premise (restart generation): the probe accepted once and the generation changed behind it' );
    ok( !defined $result->{pid} && $result->{error} ne '',
        '579 (restart generation): the restart refuses a generation changed between the gate and the write' )
      or diag( 'pid: ' . ( $result->{pid} // 'undef' ) . ' error: ' . $result->{error} );
    is( $spawns, 1,
        '579 (restart generation): and the refusal is non-retryable, exactly one spawn, no silent re-run onto the new generation' );
    like( $result->{error}, qr/$old_ticks/,
        '579 (restart generation): and the refusal reaching the caller names the old ticks' );
    like( $result->{error}, qr/$new_ticks/,
        '579 (restart generation): and the new ticks' );
    ok( !defined $result->{state} && !defined $result->{pidfile},
        '579 (restart generation): and no state or pidfile stands behind the refused restart' );
    is_deeply( $result->{terminated}, [$staged],
        '579 (restart generation): and the one spawned family is torn down once' );

    my $control_spawns = 0;
    my $control = $restart->(
        spawns => \$control_spawns,
        staged => {
            listeners_cb => sub { return $control_spawns >= 2 ? ($staged) : () },
            addrs        => { $staged => ['127.0.0.1'] },
        } );
    is( $control->{pid}, $staged,
        'control (ordinary retry): a transient first attempt with nobody listening still retries and the restart succeeds' )
      or diag( 'error: ' . $control->{error} . ' spawns: ' . $control_spawns );
    is( $control_spawns, 2,
        'control (ordinary retry): on exactly the second spawn, retry standing for ordinary failures only' );
    is( ref $control->{state} eq 'HASH' ? $control->{state}{pid} : undef, $staged,
        'control (ordinary retry): and the record names the serve the retry started' );
    close $socket;
}

# The 734 join (20 Dec 2026, recomposed tree). 734 put a
# 33 second wall deadline at the top of this same Windows
# loop, checked before a poll begins and never inside one.
# That order is the whole safety of the composition, and
# neither file pinned it: t/1255 slow cells stand an
# unproven listener only, the cells above are fast. Here
# discovery is empty on every cheap poll, so nothing is
# carried over from an earlier poll, and the listener
# appears for the first time inside one slow poll that
# begins well before the deadline and is held until well
# after it - one loaded netstat pair plus a PowerShell
# refresh, priced as t/1255 prices it. A begun poll is
# judged whole: the unparseable contender it first sees
# is named in the refusal inside the 50 second budget,
# and a generation changed behind its probe dies naming
# both ticks through the restart caller, one spawn, never
# a generic exhaustion the restart silently re-runs onto
# the new generation. A deadline rechecked after discovery
# or before the judgement reds both cells, because the
# empty polls before it named nobody. The poll count is
# raised so only the wall deadline can end these cells;
# t/1255 pins the real count and budget. Discovery and
# addresses are seams here, the socket and the accepting
# probe are real, as the generation cells above.
#
# The judged limit, named and not claimed away: a change
# that lands during the sleep after the deadline, or a
# cleanup and spawn that eat the whole 33 seconds before
# poll one (the deadline is set before both), is seen by
# no poll at all. That road is the generic exhaustion -
# no listener named, because none was ever read - with no
# mint and the spawn torn down, which is safe but is NOT
# the named 579 refusal. Named always is not pinned and
# must not be claimed; a poll that began is judged whole,
# a poll that never began names nobody.
{
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ),
        'premise (734 join): the listener accepts throughout, only discovery timing changes' );

    # One slow-poll world: empty until 27 seconds after the
    # first discovery call, then that call is held until
    # 36.5 seconds - begun at least two seconds before the
    # 33 second deadline however the seams before poll one
    # were priced, ended at least three seconds after it,
    # and far inside the 50 second refusal budget. Times
    # are wall-based, so load moves which poll is slow, not
    # the shape; a box suspended long enough to miss the
    # window skips named below, never passes.
    my $slow_world = sub {
        my (@listeners) = @_;
        my $world = { calls => 0, empty => 0 };
        $world->{cb} = sub {
            my $now = Time::HiRes::time();
            $world->{t0} //= $now;
            $world->{calls}++;
            if ( !$world->{slow_began} && $now - $world->{t0} < 27 ) {
                $world->{empty}++;
                return ();
            }
            if ( !$world->{slow_began} ) {
                $world->{slow_began} = $now - $world->{t0};
                my $hold = $world->{t0} + 36.5 - Time::HiRes::time();
                select undef, undef, undef, $hold if $hold > 0;
                $world->{slow_ended} = Time::HiRes::time() - $world->{t0};
            }
            return @listeners;
        };
        return $world;
    };
    my $stood = sub {
        my ($world) = @_;
        return $world->{empty} >= 50
          && defined $world->{slow_began}
          && $world->{slow_began} >= 26 && $world->{slow_began} <= 31
          && $world->{slow_ended} >= 35.5 ? 1 : 0;
    };

    # Slow poll, unparseable contender first seen inside it
    # beside a valid own listener.
    my $world = $slow_world->( $staged, $foreign );
    my $began = Time::HiRes::time();
    my $result = _start( '127.0.0.1', $port,
        { listeners_cb => $world->{cb}, polls => 1000, interval => 0.1,
          addrs => { $staged => ['127.0.0.1'], $foreign => ['999.999.999.999'] } } );
    my $elapsed = Time::HiRes::time() - $began;
    SKIP: {
        skip 'this box was suspended out of the slow-poll window, so the 734 unparseable join is judged on a leg that stood it, never passed here', 6
          if !$stood->($world);
        ok( $stood->($world),
            "premise (734 unparseable): $world->{empty} empty polls, then one poll begun $world->{slow_began}s in and held to $world->{slow_ended}s, across the 33s deadline" );
        ok( !defined $result->{pid} && $result->{error} ne '',
            '579/734 (slow unparseable): a contender first seen in a poll begun before the deadline still refuses the start' )
          or diag( 'pid: ' . ( $result->{pid} // 'undef' ) . ' error: ' . $result->{error} );
        like( $result->{error},
            qr/listener\(s\) $foreign carry an address this code cannot parse/,
            '579/734 (slow unparseable): and the refusal names the unparseable listener, the deadline never discards a begun poll into a generic exhaustion' );
        ok( $elapsed < 50,
            "579/734 (slow unparseable): and it lands inside the 50s budget (${elapsed}s, $world->{calls} discovery calls)" );
        ok( !defined $result->{state} && !defined $result->{pidfile},
            '579/734 (slow unparseable): and nothing is minted beside the unread contender' );
        is_deeply( $result->{terminated}, [$staged],
            '579/734 (slow unparseable): and the spawned family alone is torn down' );
    }

    # Slow poll, generation changed behind its real probe,
    # through the restart caller: a generic exhaustion here
    # is retryable, and the second spawn would succeed on
    # the new generation, so the spawn count decides.
    my $gworld = $slow_world->($staged);
    my $ticks  = $old_ticks;
    my $flips  = 0;
    my $spawns = 0;
    $manager->_cleanup_web_files;
    my $gbegan = Time::HiRes::time();
    my ( $gresult, $gterminated );
    {
        no warnings 'redefine';
        my $real_probe =
          \&Developer::Dashboard::RuntimeManager::_port_accepting_connections;
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub {
            my $answer = $_[0]->$real_probe( $_[1], $_[2] );
            if ( $answer && !$flips ) { $flips++; $ticks = $new_ticks }
            return $answer;
        };
        use warnings 'redefine';
        ( $gresult, $gterminated ) = _staged(
            { config_host => '127.0.0.1', port => $port,
              listeners_cb => $gworld->{cb}, polls => 1000, interval => 0.1,
              addrs   => { $staged => ['127.0.0.1'] },
              rows_cb => sub {
                  return [ { pid => $staged, ppid => 1, ticks => $ticks, started => 1000 } ];
              } },
            sub {
                no warnings 'redefine';
                local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
                  sub { $spawns++; return $staged };
                use warnings 'redefine';
                my $pid = eval {
                    $manager->_restart_web_with_retry(
                        host => '127.0.0.1', port => $port, workers => 1 );
                };
                my $error   = $@ || '';
                my $pidfile = $files->read('web_pid');
                chomp $pidfile if defined $pidfile;
                return { pid => $pid, error => $error,
                    state => scalar $manager->web_state, pidfile => $pidfile };
            },
        );
    }
    my $gelapsed = Time::HiRes::time() - $gbegan;
    $manager->_cleanup_web_files;
    SKIP: {
        skip 'this box was suspended out of the slow-poll window, so the 734 generation join is judged on a leg that stood it, never passed here', 8
          if !$stood->($gworld) || $flips != 1;
        ok( $stood->($gworld) && $flips == 1,
            "premise (734 generation): $gworld->{empty} empty polls, one poll begun $gworld->{slow_began}s in and held to $gworld->{slow_ended}s, its real probe accepted and the generation changed behind it" );
        ok( !defined $gresult->{pid} && $gresult->{error} ne '',
            '579/734 (slow generation): a generation changed in a poll begun before the deadline refuses, never mints' )
          or diag( 'pid: ' . ( $gresult->{pid} // 'undef' ) . ' error: ' . $gresult->{error} );
        is( $spawns, 1,
            '579/734 (slow generation): on exactly one spawn, the deadline never turns the refusal into a retryable exhaustion re-run onto the new generation' );
        like( $gresult->{error}, qr/$old_ticks/,
            '579/734 (slow generation): and the refusal names the approved old ticks' );
        like( $gresult->{error}, qr/$new_ticks/,
            '579/734 (slow generation): and the live new ticks' );
        ok( $gelapsed < 50,
            "579/734 (slow generation): and it lands inside the 50s budget (${gelapsed}s, $gworld->{calls} discovery calls)" );
        ok( !defined $gresult->{state} && !defined $gresult->{pidfile},
            '579/734 (slow generation): and no state or pidfile stands behind it' );
        is_deeply( $gterminated, [$staged],
            '579/734 (slow generation): and the one spawned family is torn down once' );
    }
    close $socket;
}

# The deciding real Windows cells: no shim, no forced road,
# two real child listeners at one port. Only this file's own
# children are ever signalled, by the pid the spawn returned
# and the marker proved, every wait bounded.
SKIP: {
    skip 'the real netstat and Get-NetTCPConnection commands stand on MSWin32 only, so the Windows leg decides these cells, never a forced one', 4
      if $^O ne 'MSWin32';
    skip $v6_skip, 4 if !$v6_bindable;

    my $child = File::Spec->catfile( $home, 'listener-child.pl' );
    open my $cfh, '>', $child or die "cannot write $child: $!";
    print {$cfh} <<'CHILD';
use strict;
use warnings;
my ( $addr, $port, $marker ) = @ARGV;
my $socket;
if ( $addr =~ /:/ ) {
    require IO::Socket::IP;
    $socket = IO::Socket::IP->new(
        LocalAddr => $addr, LocalPort => $port,
        Listen => 512, Proto => 'tcp', ReuseAddr => 0 );
}
else {
    require IO::Socket::INET;
    $socket = IO::Socket::INET->new(
        LocalAddr => $addr, LocalPort => $port,
        Listen => 512, Proto => 'tcp', ReuseAddr => 0 );
}
open my $fh, '>', $marker or exit 1;
print {$fh} $socket ? "$$\n" : "failed $!\n";
close $fh;
exit 1 if !$socket;
sleep 120;
CHILD
    close $cfh;

    my ( @children, $port, %marker_pid );
    my $cleanup = sub {
        for my $pid (@children) {
            kill 'TERM', $pid;
        }
        my $deadline = time + 5;
        for my $pid (@children) {
            while ( kill( 0, $pid ) && time < $deadline ) { select undef, undef, undef, 0.1 }
            kill 'KILL', $pid if kill 0, $pid;
        }
        @children = ();
    };
    my $stood = 0;
    for my $attempt ( 1 .. 5 ) {
        my $probe = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
        $port = $probe->sockport;
        close $probe;
        %marker_pid = ();
        for my $addr ( '127.0.0.1', '::1' ) {
            my $marker = File::Spec->catfile( $home, "marker-$attempt-" . ( $addr =~ /:/ ? 'v6' : 'v4' ) );
            my $pid = system( 1, $^X, $child, $addr, $port, $marker );
            push @children, $pid if $pid && $pid > 0;
            my $deadline = time + 10;
            while ( !-f $marker && time < $deadline ) { select undef, undef, undef, 0.1 }
            if ( open my $mfh, '<', $marker ) {
                my $line = <$mfh> // '';
                close $mfh;
                $marker_pid{$addr} = $1 if $line =~ /\A(\d+)/;
            }
        }
        $stood = $marker_pid{'127.0.0.1'} && $marker_pid{'::1'}
          && $marker_pid{'127.0.0.1'} != $marker_pid{'::1'}
          && _accepts( '127.0.0.1', $port ) && _accepts( '::1', $port ) ? 1 : 0;
        last if $stood;
        $cleanup->();
    }
    ok( $stood,
        'premise (real Windows): two real child listeners, distinct pids, accept on 127.0.0.1 and ::1 at one port' );
    my @found = $stood ? $manager->_listener_pids_for_port( $port, 1, '::1' ) : ();
    my %found = map { $_ => 1 } @found;
    ok( $stood && $found{ $marker_pid{'127.0.0.1'} } && $found{ $marker_pid{'::1'} },
        '579 (real Windows): real discovery names both families on the mixed port' )
      or diag( 'found: ' . join( ',', @found ) );
    my %judged6 = map { $_ => 1 }
      ( $stood ? $manager->_listeners_on_judged_host( $port, '::1', @found ) : () );
    ok( $stood && $judged6{ $marker_pid{'::1'} } && !$judged6{ $marker_pid{'127.0.0.1'} },
        '579 (real Windows): judged on ::1 the IPv6 child stands and the IPv4 child does not' );
    my %judged4 = map { $_ => 1 }
      ( $stood ? $manager->_listeners_on_judged_host( $port, '127.0.0.1', @found ) : () );
    ok( $stood && $judged4{ $marker_pid{'127.0.0.1'} } && !$judged4{ $marker_pid{'::1'} },
        'control (real Windows): judged on 127.0.0.1 the IPv4 child stands and the IPv6 child does not' );
    $cleanup->();
}

done_testing();

__END__

=head1 NAME

t/1253-issue579-windows-listener.t - Windows mixed-family discovery, unparseable addresses and generation change

=head1 SYNOPSIS

prove -Ilib -Iblib/lib -Iblib/arch t/1253-issue579-windows-listener.t

=head1 DESCRIPTION

A foreign 127.0.0.1 listener beside an own ::1 listener at
one port, discovery, judged host either way, readiness and
the start; one pid holding both families; IPv6-only, ::
and 0.0.0.0 wildcard, neighbour and contending controls; an
unparseable table address on the own side and the foreign
side, against the genuinely addressless narrow case; a pid
reissued between confirmation polls, two proven holders
across one confirmation, a foreign successor, and a
generation changed between the gate and the state write,
the same generation standing as control throughout, the
restart caller refusing a generation change on exactly
one spawn while an ordinary transient failure still
retries, and a foreign unparseable listener beside a
valid own one refused by start and readiness alike; and,
on a real MSWin32 leg, two real child listeners at one port
judged by the real commands with no shim anywhere. The
platform shims answer faithfully what they were asked -
netstat -p tcp IPv4 only, -p tcpv6 IPv6 only, no -p both,
Get-NetTCPConnection whole - so any correct fix is judged
on its verdict and none is dictated.

=head1 PURPOSE

Pin issue 579 as narrowed: mixed-family Windows discovery
never loses the IPv6 listener, unparseable address data
fails closed, and a generation change refuses loudly naming
the old and the new identity, with no silent re-run and no
readiness across generations.

=head1 WHY IT EXISTS

At master netstat -p tcp is IPv4 only and any IPv4 listener
short-circuits the fallback, so a valid own ::1 start beside
a foreign 127.0.0.1 neighbour tears its own working child
down undiscovered; an unparseable address is dropped and
the pid mints on port alone; and a generation change is met
in silence - readiness counts polls across generations and
the start re-polls to a generic exhaustion naming neither.

=head1 WHEN TO USE

When changing Windows listener discovery, the address read,
the judged-host judgement, readiness confirmation or the
identity gate seats of the starts.

=head1 HOW TO USE

Run with prove as above. The shim cells run on the forced
legs and skip named on MSWin32, where the real child
listener cells decide instead; a box that will not bind ::1
skips the IPv6 cells named, and a skip is not a pass. The
config-root and editor-scope words of the ticket wait for
the 546 composition and are not judged here. The 734 join
cells spend real seconds on purpose: one slow poll begun
before the 33 second wall deadline and held past it must
still name an unparseable contender, and die naming both
ticks on a generation change, inside the 50 second budget.
The judged limit stands in the file: a change no poll ever
read - during the sleep after the deadline, or a spawn
eating the whole window - is a safe generic exhaustion
with no mint and the spawn torn down, never the named
refusal, and named always must not be claimed.

=head1 WHAT USES IT

The issue 579 TDD cycle.

=head1 EXAMPLES

An own ::1 serve beside a foreign 127.0.0.1 neighbour starts
and is recorded; a pid reissued between confirmation polls
dies naming both ticks and writes nothing.

=cut
