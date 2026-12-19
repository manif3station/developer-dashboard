use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET;
use JSON::PP ();
use Test::More tests => 33;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

# Issue 595, family I (status rows and producer_count), under
# Ryan's ruling 4 of 19 Dec 2026: a status row must never
# silently report the companion pid as the web process, rows
# name which process they mean (web pid and companion pid
# distinctly), producer children are the companion's, and
# producer_count is kept with today's semantics (the newest
# registry snapshot) unless Ryan retires it in writing. Grep
# at this head finds no production caller of producer_count
# outside WebSocket.pm itself, tests only; that is recorded
# for Ryan, and the cells below stand until he retires it.
#
# The wording half of I is NOT repeated here. t/1230 already
# judges install.sh, install.ps1, Makefile.PL, README.md and
# the shipped POD for any claim that realtime needs ithreads,
# installer gates and installer wording included. The one
# wording ground t/1230 does not hold is the status row's own
# meaning: Guide/WebSocket.pod today says the internal
# producers' rows "carry the hosting web process's pid, CPU
# and memory", which becomes false the moment the loop is a
# companion. Two cells at the end hold that, and only that.
# Docs are Tim's in the same workflow; the pin is the truth
# condition his paper must meet, not his wording.
#
# THE ACTUAL ROWS, read from WebSocket.pm at this head, not
# invented: _status_snapshot_values sends one summary
# (server_uptime_seconds, live_subscriptions, total_receivers,
# server_cpu_percent, server_memory_percent - no pid at all,
# its figures measured on $$) and _status_row sends one row
# per identity whose only pid field is producer_pid. Today
# $$ is the web process for the two internal kinds
# (ws:collectors and d2.ws.status), a collector row reads its
# loop pid from loop.json, and a command row carries the
# producer record's pid. In a companion $$ changes meaning
# under the same field names, which is exactly the silent
# lie ruling 4 forbids.
#
# CONTRACT QUESTIONS FOR RYAN, named rather than decided
# blind, with the shape these pins take meanwhile:
# 1. Exact new field spellings and placement. No name is
#    invented here: the snapshot must carry the web pid in a
#    field whose name says web, hosting or http, and the
#    companion pid in a field whose name says companion,
#    websocket, realtime or ws, nested or flat, in the
#    summary or the rows. Any honest spelling passes; a bare
#    server_pid or producer_pid does not, because it does
#    not say which process it means.
# 2. The internal rows' producer_pid. Pinned as the
#    companion, because producer_pid is documented as "the
#    producer process's pid" and the internal producers run
#    in the companion. Preserving the web pid there instead
#    would need Ryan to rule the field means the host, not
#    the producer, and this cell to be re-pinned on his word.
# 3. Which pid is "the web pid" when start() is called
#    directly. Pinned as the start() caller, the process the
#    companion was spawned by and whose frozen config it
#    took (ruling 1), not a web_state file read: a direct
#    start has no web_state of its own, and a stale one from
#    another serve would name the wrong process.
# 4. Whose CPU and memory server_cpu_percent and
#    server_memory_percent are. Values cannot prove identity
#    (two idle processes read alike), so the pin is that the
#    summary names the measured process with a labelled pid
#    whose label matches its value; which of the two it
#    measures is Ryan's and Tim's to state.
# 5. producer_count kept or retired (above).
#
# THERE IS NO THREAD GUARD IN THIS FILE, BY DESIGN, as in
# t/1231 and t/1232: the threadless Mac leg is deciding and a
# skip is never a pass. The companion is identified from the
# ground, as the one process the operating system says owns
# the listening socket (/proc socket inodes on Linux, lsof on
# macOS, netstat -ano on Windows, read independently so the
# product never judges itself); where a platform offers no
# census this file can read, the identity cells skip by name.
# This process stands as the web process: it calls start().
#
# producer_count is judged on convergence to the NEWEST state
# in both directions, up and down, never on a single sample:
# a parent that drains only the first snapshot, caches the
# first answer, or never applies a removal reds here, and a
# coalescing latest-wins channel (ruling 2) passes. The
# dropped-publish staging of t/1119 is not repeated: it fills
# $server->{chan_registry} by hand, a private seam the
# control channel retires, and its re-staging is named in the
# neighbour-guards record, not smuggled in here.
#
# Every wait is bounded and reds a cell rather than hanging a
# leg, the fixture collector loop is reaped on every path,
# and the plan is exact: a failed start still emits every
# later cell as a failure or a named skip.
#
# RED RECORD, threaded Linux at 22f6a5a2e, 33 cells, 11 red,
# 0 skip, two runs 21 and 32 seconds, same cells: 6 (listener owner is the web
# process itself), 7 and 8 (status and collectors producer_pid
# are the web pid), 11 (the command producer descends from the
# web, there is no companion), 12, 13 and 15 (the snapshot's
# only pid fields are four producer_pid values; nothing says
# web, nothing says companion, the summary names no process),
# 29 and 30 (the fresh generation is the same process again),
# 32 and 33 (the guide still says hosting web pid and names no
# companion there). Green today and load-bearing: 9 (collector
# loop pid), 10 (command row pid is the fixture's own), 16 and
# 17 (today's fields), 18 to 25 (producer_count converges 4,
# up to 5, down to 4, freed identity zero, process dead), 27
# (zero after stop). Cell 14 greens vacuously today because no
# labelled field exists at all; 12 and 13 are what force them
# into being, and 14 then forbids the crossed values. On a
# threadless perl the start itself fails today and the serving
# cells red with it.

my $JSON = JSON::PP->new->allow_nonref;

require Developer::Dashboard::WebSocket;
require Developer::Dashboard::Collector;
require Developer::Dashboard::CollectorRunner;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::IndicatorStore;

my @SERVERS;
my @LOOPS;
my $RUNNER;

END {
    for my $server (@SERVERS) { eval { $server->stop } }
    if ($RUNNER) { for my $name (@LOOPS) { eval { $RUNNER->stop_loop($name) } } }
}

sub skip_cell {
    my ($reason) = @_;
    Test::More->builder->skip($reason);
    return;
}

# listener_owners($port), parent_pid($pid), descends_from():
# the t/1231 ground census, same shapes, read independently
# of the product. listener_owners returns an array reference,
# or undef when this platform offers no census this file can
# read honestly.
sub listener_owners {
    my ($port) = @_;
    return undef if !defined $port || $port !~ /\A\d+\z/ || !$port;
    $port += 0;
    local $?;

    if ( $^O eq 'linux' ) {
        return undef if !-r '/proc/net/tcp';
        my $hex_port = sprintf '%04X', $port;
        my %inode;
        for my $file ( '/proc/net/tcp', '/proc/net/tcp6' ) {
            next if !-r $file;
            open my $fh, '<', $file or next;
            while ( my $line = <$fh> ) {
                my @fields = split ' ', $line;
                next if @fields < 10;
                my ( undef, $local_port ) = split /:/, $fields[1], 2;
                next if !defined $local_port || uc($local_port) ne $hex_port;
                next if $fields[3] ne '0A';    # TCP_LISTEN
                $inode{ $fields[9] + 0 } = 1 if $fields[9];
            }
            close $fh;
        }
        return [] if !%inode;
        my %pids;
        for my $proc ( glob('/proc/[0-9]*') ) {
            my ($pid) = $proc =~ m{/proc/(\d+)\z} or next;
            opendir my $dh, "$proc/fd" or next;
            my @fds = readdir $dh;
            closedir $dh;
            for my $fd (@fds) {
                my $target = readlink "$proc/fd/$fd";
                next if !defined $target || $target !~ /\Asocket:\[(\d+)\]\z/;
                $pids{ $pid + 0 } = 1 if $inode{ $1 + 0 };
            }
        }
        return [ sort { $a <=> $b } keys %pids ];
    }

    if ( $^O eq 'MSWin32' ) {
        my $out = qx{netstat -ano -p tcp 2>NUL};
        return undef if !defined $out || $out eq '';
        my %pids;
        for my $line ( split /\n/, $out ) {
            next if $line !~ /^\s*TCP\s+\S+:$port\s+\S+\s+LISTENING\s+(\d+)\s*$/i;
            $pids{ $1 + 0 } = 1;
        }
        return [ sort { $a <=> $b } keys %pids ];
    }

    my ($lsof) = grep { -x $_ } ( '/usr/sbin/lsof', '/usr/bin/lsof', '/opt/homebrew/bin/lsof' );
    return undef if !$lsof;
    my $out = qx{$lsof -nP -iTCP:$port -sTCP:LISTEN -Fp 2>/dev/null};
    my %pids;
    for my $line ( split /\n/, $out // '' ) {
        $pids{ $1 + 0 } = 1 if $line =~ /^p(\d+)$/;
    }
    return [ sort { $a <=> $b } keys %pids ];
}

sub parent_pid {
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /\A\d+\z/;
    if ( $^O eq 'linux' ) {
        open my $fh, '<', "/proc/$pid/stat" or return undef;
        my $stat = do { local $/; <$fh> };
        close $fh;
        return undef if !defined $stat || $stat !~ /\)\s+\S+\s+(\d+)/;
        return $1 + 0;
    }
    return undef if $^O eq 'MSWin32';
    local $?;
    my $out = qx{ps -p $pid -o ppid= 2>/dev/null};
    return ( defined $out && $out =~ /(\d+)/ ) ? $1 + 0 : undef;
}

sub descends_from {
    my ( $pid, $ancestor ) = @_;
    return 0 if !defined $pid || !defined $ancestor;
    my %seen;
    my $at = $pid;
    for ( 1 .. 8 ) {
        last if $seen{$at}++;
        my $parent = parent_pid($at);
        last if !defined $parent || $parent <= 1;
        return 1 if $parent == $ancestor;
        $at = $parent;
    }
    return 0;
}

# pid_fields($where, $value, $keys)
# Every numeric pid-bearing field in a summary or a row, flat
# or nested, as { where, key, value }. The key is the dotted
# field path alone, never an identity string, so a row keyed
# ws:collectors cannot make its web_pid read as a ws field.
sub pid_fields {
    my ( $where, $value, $keys ) = @_;
    return () if ref $value ne 'HASH';
    my @out;
    for my $key ( sort keys %{$value} ) {
        my $path = [ @{$keys}, $key ];
        my $v    = $value->{$key};
        if ( ref $v eq 'HASH' ) { push @out, pid_fields( $where, $v, $path ) }
        elsif ( $key =~ /pid/i && defined $v && !ref $v && $v =~ /\A\d+\z/ && $v > 0 ) {
            push @out, { where => $where, key => join( '.', @{$path} ), value => $v + 0 };
        }
    }
    return @out;
}

sub snapshot_pid_fields {
    my ($snapshot) = @_;
    return () if !$snapshot;
    my @out = pid_fields( 'summary', $snapshot->{summary}, [] );
    for my $identity ( sort keys %{ $snapshot->{rows} } ) {
        push @out, pid_fields( "row $identity", $snapshot->{rows}{$identity}, [] );
    }
    return @out;
}

# A field says which process it means only when its name does.
# producer_pid and a bare server_pid say neither, by design.
sub web_labelled       { return $_[0]{key} =~ /web|hosting|http/i ? 1 : 0 }
sub companion_labelled {
    return $_[0]{key} =~ /companion|websocket|realtime|(?:\A|\.)ws(?:_|\.|\z)/i ? 1 : 0;
}

sub parse_snapshots {
    my (@frames) = @_;
    my @snapshots;
    my $current;
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        next if !$env || ref $env ne 'HASH' || !exists $env->{identity};
        my $obj = $env->{payload};
        next if !$obj || ref $obj ne 'HASH';
        if ( !exists $obj->{identity}
            && ( exists $obj->{server_uptime_seconds} || exists $obj->{live_subscriptions} ) )
        {
            $current = { summary => $obj, rows => {} };
            push @snapshots, $current;
        }
        elsif ( $current && defined $obj->{identity} ) {
            $current->{rows}{ $obj->{identity} } = $obj;
        }
    }
    return @snapshots;
}

sub await_snapshot {
    my ( $sock, $seconds, $accept ) = @_;
    return undef if !$sock;
    my @frames;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        my ( undef, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        push @frames, $payload if defined $payload;
        for my $snapshot ( parse_snapshots(@frames) ) {
            return $snapshot if $accept->($snapshot);
        }
    }
    return undef;
}

sub cmd_row {
    my ($snapshot) = @_;
    return undef if !$snapshot;
    my ($row) = grep { ( $_->{service} // '' ) eq 'wsfixture.lines' }
      values %{ $snapshot->{rows} };
    return $row;
}

# read_pid_line($sock): the fixture command's own pid line,
# bounded, or undef.
sub read_pid_line {
    my ($sock) = @_;
    return undef if !$sock;
    my $deadline = Time::HiRes::time() + 10;
    while ( Time::HiRes::time() < $deadline ) {
        my ( $opcode, $frame ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $frame || ( $opcode // 0 ) != 1;
        my $env = eval { $JSON->decode($frame) };
        my $payload = $env && ref $env eq 'HASH' ? $env->{payload} : undef;
        return $1 + 0 if defined $payload && !ref $payload && $payload =~ /\Apid (\d+)\z/;
    }
    return undef;
}

sub count_reaches {
    my ( $server, $want, $seconds ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    my $count    = -1;
    while (1) {
        $count = $server->producer_count;
        return ( 1, $count ) if $count == $want;
        return ( 0, $count ) if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep(0.05);
    }
}

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

# The fixture collector loop, the t/1060 shape: a real loop
# process of its own, so the collector row has a fourth pid
# that is neither web, companion nor command.
my $store = Developer::Dashboard::Collector->new( paths => $paths );
$RUNNER = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
my $job = {
    name     => 'indrun',
    command  => q{perl -e "print qq(indrun tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($job);
my $loop_pid;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $loop_pid = $RUNNER->start_loop($job);
}
push @LOOPS, 'indrun';
ok( $loop_pid, 'I: premise, the fixture collector loop starts as its own process' );

# The fixture skill command, the t/1231 shape, slower lines so
# an unread client never fills a queue while identity is judged.
{
    my $cli_dir = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, 'lines' );
    open my $fh, '>', $script or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n";
    print {$fh} "print 'pid ', \$\$, \"\\n\";\n";
    print {$fh} "print 'args: ', join( ' ', \@ARGV ), \"\\n\";\n";
    print {$fh} "for my \$i ( 1 .. 400 ) { print \"line \$i\\n\"; select( undef, undef, undef, 0.5 ); }\n";
    close $fh;
    chmod 0755, $script;
}

my $COOKIE;
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $STATUS_ID = 'ws:cmd@d2.ws.status';
my $SUB_A     = 'ws:cmd:demo:wsfixture.lines?alpha';
my $SUB_B     = 'ws:cmd:demo2:wsfixture.lines?gamma';
my @ROW_FIELDS = qw(identity owner service activity subscribed uptime_seconds
  receivers cpu_percent memory_percent last_output producer_state producer_pid);
my @SUMMARY_FIELDS = qw(server_uptime_seconds live_subscriptions total_receivers
  server_cpu_percent server_memory_percent);

my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config,
    { host => '127.0.0.1', websocket_port => $port } );
my $server = Developer::Dashboard::WebSocket->new(
    paths => $paths, idle_seconds => 2, setup_seconds => 30 );
push @SERVERS, $server;

sub try_start {
    my ($s) = @_;
    my $ok = eval { $s->start; 1 };
    return ( $ok ? 1 : 0, $ok ? '' : ( $@ // 'unknown start failure' ) );
}

sub subscribe {
    my ( $subscription, %opts ) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, %opts );
    return undef if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    return $sock;
}

my ( $started, $start_error ) = try_start($server);
ok( $started, 'I: start succeeds with no thread guard anywhere' )
  or diag "start failed: $start_error";

my ( $cmd_sock, $collectors_sock, $collector_sock, $status_sock, $cmd_pid, $snapshot );
if ($started) {
    $cmd_sock        = subscribe( $SUB_A, cookie => $COOKIE );
    $cmd_pid         = read_pid_line($cmd_sock);
    $collectors_sock = subscribe('ws:collectors');
    $collector_sock  = subscribe('ws:collector:indrun');
    $status_sock     = subscribe( $STATUS_ID, cookie => $COOKIE );
    $snapshot        = await_snapshot(
        $status_sock, 15,
        sub {
            $_[0]{rows}{$STATUS_ID}
              && $_[0]{rows}{'ws:collectors'}
              && $_[0]{rows}{'ws:collector:indrun'}
              && cmd_row( $_[0] );
        }
    );
}
ok( $snapshot,
    'I: premise, one snapshot carries the status, collectors, collector and command rows' );
ok( $cmd_pid, 'I: premise, the command stream names its own process pid' );

my $owners = $started ? listener_owners($port) : undef;
my $owner  = $owners && @{$owners} == 1 ? $owners->[0] : undef;
my $rows   = $snapshot ? $snapshot->{rows} : {};
my @fields = snapshot_pid_fields($snapshot);

# Identity cells: a failed start reds them, only a platform
# with no census may skip them. A skip is never a pass.
my $identity = sub {
    my ( $holds, $name, $diag ) = @_;
    if ( !$started ) { ok( 0, "$name (the server never started)" ) }
    elsif ( !defined $owners ) { skip_cell("I: no listener census this file can read on $^O") }
    else { ok( $holds, $name ) or diag $diag }
    return;
};

$identity->(
    $owners && @{$owners} == 1,
    'I: exactly one process owns the listening socket',
    'owners: ' . join( ',', @{ $owners // [] } )
);
$identity->(
    defined $owner && $owner != $$,
    'I: premise, the listener owner is the companion, a different pid from the web process',
    "owner=" . ( $owner // 'none' ) . " web=$$"
);

for my $case (
    [ $STATUS_ID,      'the status row' ],
    [ 'ws:collectors', 'the collectors row' ],
  )
{
    my ( $id, $what ) = @{$case};
    my $pid = $rows->{$id} ? $rows->{$id}{producer_pid} : undef;
    $identity->(
        defined $owner && $owner != $$ && defined $pid && $pid == $owner,
        "I: $what producer_pid is the companion that runs it, never the web process",
        "$what producer_pid=" . ( $pid // 'none' )
          . " companion=" . ( $owner // 'none' ) . " web=$$"
    );
}

{
    my $pid = $rows->{'ws:collector:indrun'}
      ? $rows->{'ws:collector:indrun'}{producer_pid} : undef;
    $identity->(
        defined $pid && defined $loop_pid && $pid == $loop_pid
          && $pid != $$ && ( !defined $owner || $pid != $owner ),
        'I: the collector row still names its own loop pid, neither web nor companion',
        "collector producer_pid=" . ( $pid // 'none' ) . " loop=" . ( $loop_pid // 'none' )
          . " companion=" . ( $owner // 'none' ) . " web=$$"
    );
}

my $cmd_row_pid = cmd_row($snapshot) ? cmd_row($snapshot)->{producer_pid} : undef;
$identity->(
    defined $cmd_row_pid && $cmd_row_pid != $$
      && ( !defined $owner || $cmd_row_pid != $owner )
      && kill( 0, $cmd_row_pid ),
    'I: the command row names a live producer pid of its own, neither web nor companion',
    "command producer_pid=" . ( $cmd_row_pid // 'none' )
      . " fixture=" . ( $cmd_pid // 'none' ) . " companion=" . ( $owner // 'none' ) . " web=$$"
);

if ( $started && defined $owners && $^O eq 'MSWin32' ) {
    skip_cell("I: producer parentage shape not proven in this file on $^O");
}
else {
    $identity->(
        defined $owner && $owner != $$ && defined $cmd_row_pid
          && descends_from( $cmd_row_pid, $owner )
          && defined $cmd_pid
          && ( $cmd_pid == $cmd_row_pid || descends_from( $cmd_pid, $cmd_row_pid ) ),
        'I: the command producer descends from the companion, and the fixture from the row pid',
        "row=" . ( $cmd_row_pid // 'none' ) . " fixture=" . ( $cmd_pid // 'none' )
          . " companion=" . ( $owner // 'none' ) . " web=$$"
    );
}

my @web_fields       = grep { web_labelled($_) } @fields;
my @companion_fields = grep { companion_labelled($_) } @fields;
my $field_list = join( ' | ', map { "$_->{where}.$_->{key}=$_->{value}" } @fields )
  || 'no pid fields at all';

$identity->(
    ( grep { $_->{value} == $$ } @web_fields ) ? 1 : 0,
    'I: the snapshot names the web pid in a field that says web, the start caller',
    "web=$$ fields: $field_list"
);
$identity->(
    defined $owner && $owner != $$
      && ( grep { $_->{value} == $owner } @companion_fields ),
    'I: the snapshot names the companion pid in a field that says companion, distinctly',
    "companion=" . ( $owner // 'none' ) . " web=$$ fields: $field_list"
);
$identity->(
    defined $owner
      && !( grep { $_->{value} == $owner } @web_fields )
      && !( grep { $_->{value} == $$ } @companion_fields ),
    'I: no web-labelled field carries the companion and no companion field the web',
    "companion=" . ( $owner // 'none' ) . " web=$$ fields: $field_list"
);
{
    my @summary_fields = grep { $_->{where} eq 'summary' } @fields;
    $identity->(
        defined $owner && $owner != $$
          && ( grep {
                ( web_labelled($_)       && $_->{value} == $$ )
                  || ( companion_labelled($_) && $_->{value} == $owner )
            } @summary_fields ),
        'I: the summary names which process its server figures measure, label matching value',
        "companion=" . ( $owner // 'none' ) . " web=$$ fields: $field_list"
    );
}

{
    my @missing;
    for my $row ( values %{$rows} ) {
        push @missing, grep { !exists $row->{$_} } @ROW_FIELDS;
    }
    ok( $snapshot && !@missing,
        'I: every row keeps every field it carries today, the new pids are an addition' )
      or diag "missing: @missing";
    my @summary_missing = $snapshot
      ? grep { !exists $snapshot->{summary}{$_} } @SUMMARY_FIELDS
      : @SUMMARY_FIELDS;
    ok( $snapshot && !@summary_missing,
        'I: the summary keeps every field it carries today' )
      or diag "missing: @summary_missing";
}

# producer_count, newest snapshot, both directions.
{
    my ( $reached, $count ) = $started ? count_reaches( $server, 4, 10 ) : ( 0, -1 );
    ok( $reached, 'I: producer_count converges on the four live producers' )
      or diag "count=$count";
}
is( $started ? $server->producer_count($STATUS_ID) : -1, 1,
    'I: producer_count by identity answers one for the status producer' );

my $b_sock = $started ? subscribe( $SUB_B, cookie => $COOKIE ) : undef;
my $b_pid  = read_pid_line($b_sock);
ok( $b_pid, 'I: premise, a second command producer demonstrably runs' );
{
    my ( $reached, $count ) = $started ? count_reaches( $server, 5, 10 ) : ( 0, -1 );
    ok( $reached,
        'I: producer_count answers the newest snapshot upward, never the first it drained' )
      or diag "count=$count";
}
ok( $started
      && $server->producer_count($SUB_B) == 1
      && $server->producer_count('ws:cmd:never:wsfixture.lines?never') == 0,
    'I: by identity the new producer is one and a never-subscribed identity is zero' );

close $b_sock if $b_sock;
my $freed = 0;
if ($started) {
    my $deadline = Time::HiRes::time() + 20;
    while ( Time::HiRes::time() < $deadline ) {
        if ( $server->producer_count($SUB_B) == 0 ) { $freed = 1; last }
        Time::HiRes::sleep(0.25);
    }
}
ok( $freed, 'I: after the idle window the freed identity answers zero, no stale record' );
{
    my ( $reached, $count ) = $started ? count_reaches( $server, 4, 10 ) : ( 0, -1 );
    ok( $reached,
        'I: producer_count answers the newest snapshot downward, a removal is never lost' )
      or diag "count=$count";
}
ok( $b_pid && !kill( 0, $b_pid ),
    'I: the freed command process itself is terminated, not just unregistered' );

close $_ for grep { $_ } ( $cmd_sock, $collectors_sock, $collector_sock, $status_sock );
my $stopped = $started && eval { $server->stop; 1 };
ok( $stopped, 'I: stop succeeds' ) or diag "stop failed: " . ( $@ // '' );
is( $stopped ? $server->producer_count : -1, 0,
    'I: producer_count answers zero after a clean stop, no last snapshot standing' );

# A fresh generation must name its own companion, not a pid
# cached from the generation before it.
my ( $restarted, $restart_error ) = $stopped ? try_start($server) : ( 0, 'never stopped' );
ok( $restarted, 'I: the same server starts a fresh generation' )
  or diag "restart failed: $restart_error";
my ( $fresh, $fresh_owners, $fresh_sock );
if ($restarted) {
    $fresh_sock = subscribe( $STATUS_ID, cookie => $COOKIE );
    $fresh = await_snapshot( $fresh_sock, 15, sub { $_[0]{rows}{$STATUS_ID} } );
    $fresh_owners = listener_owners($port);
}
my $fresh_owner = $fresh_owners && @{$fresh_owners} == 1 ? $fresh_owners->[0] : undef;
if ( !$restarted ) {
    ok( 0, 'I: fresh-generation row identity cannot stand, the restart never started' ) for 1 .. 2;
}
elsif ( !defined $fresh_owners ) {
    skip_cell("I: no listener census this file can read on $^O") for 1 .. 2;
}
else {
    my $pid = $fresh && $fresh->{rows}{$STATUS_ID}
      ? $fresh->{rows}{$STATUS_ID}{producer_pid} : undef;
    ok( defined $fresh_owner && $fresh_owner != $$ && defined $pid && $pid == $fresh_owner,
        'I: the fresh status row names the companion standing now, never a cached pid' )
      or diag "row=" . ( $pid // 'none' ) . " companion now=" . ( $fresh_owner // 'none' )
      . " companion before=" . ( $owner // 'none' ) . " web=$$";
    my @fresh_web = grep { web_labelled($_) } snapshot_pid_fields($fresh);
    ok( ( grep { $_->{value} == $$ } @fresh_web ) ? 1 : 0,
        'I: the fresh snapshot still names this web process, unchanged across generations' )
      or diag 'fields: '
      . ( join( ' | ', map { "$_->{where}.$_->{key}=$_->{value}" } snapshot_pid_fields($fresh) )
          || 'none' );
}
close $fresh_sock if $fresh_sock;
ok( $restarted && eval { $server->stop; 1 }, 'I: the fresh generation stops' );

# The status row's own wording, the ground t/1230 does not hold.
{
    my $guide_path = File::Spec->catfile(
        $Bin, File::Spec->updir, 'lib', 'Developer', 'Dashboard', 'Guide', 'WebSocket.pod' );
    my $guide = '';
    if ( open my $fh, '<', $guide_path ) { local $/; $guide = <$fh> // ''; close $fh }
    ok( length $guide && $guide !~ /hosting web process's pid/,
        'I: the shipped guide no longer says the internal rows carry the hosting web pid' );
    # Every internal-producers passage, not the first: the
    # no-input list names them too, and the status passage is
    # the one that talks about their pid.
    my @passages = $guide =~ /(internal producers.{0,350})/sg;
    ok( ( grep {
                /pid/i && /companion|realtime process|websocket server process/i
            } @passages ) ? 1 : 0,
        'I: the guide names the companion where it explains the internal producers pid' )
      or diag 'internal producers passages: ' . ( join( ' || ', @passages ) || 'not found' );
}

__END__

=head1 NAME

t/1235-issue595-status-rows.t - issue 595 family I: status rows name web and companion distinctly, producer_count newest

=head1 PURPOSE

Pins ruling 4 of issue 595: no status row silently reports the
companion pid as the web process, the snapshot names the web pid
and the companion pid in fields that say which process they mean,
the internal producers' producer_pid is the companion that runs
them, a collector row keeps its loop pid and a command row its own
producer under the companion, the summary names which process its
server figures measure, producer_count answers the newest registry
snapshot upward and downward and zero after a clean stop, a fresh
generation names its own companion, and the shipped guide stops
calling the internal rows the hosting web process's.

=head1 WHY IT EXISTS

The serving loop moves from a plain go() routine in the web
process to a companion process. Every $$ in the status road
changes meaning under the same field names: the summary figures,
the ws:collectors row and the d2.ws.status row would report the
companion where the documentation says the hosting web process,
with nothing on the wire to tell a reader. producer_count crosses
the same boundary, from an in-process channel to the control
channel, and a parent that drains only the first snapshot or
loses a removal would answer a stale world while the producers
demonstrably run or demonstrably do not.

=head1 WHEN TO USE

Run it when the status snapshot, its rows, producer_count, the
registry snapshot road or the guide's status passage changes, and
on the threadless Mac leg, which judges this file with no thread
guard. The ithreads wording of the installers, Makefile.PL,
README and shipped prose is t/1230's ground, not this file's.

=head1 HOW TO USE

  prove -lv t/1235-issue595-status-rows.t

The fixture home, collector loop, skill command and clients are
real; the port is probed free, never the default. Every wait is
bounded. Contract questions for Ryan stand in the header: exact
field spellings, the internal producer_pid meaning, the web pid
on a direct start, whose figures the summary measures, and
producer_count kept or retired.

=head1 WHAT USES IT

The issue 595 workflow: Maya pins, a cross-pair tester attacks the
pins, Felix implements the companion without changing tests, Tim
papers the row meanings, Maya hostile-reads, and the proofs run it
on every leg with the threadless Mac deciding.

=head1 EXAMPLES

A snapshot whose only pid fields are producer_pid reds the
distinctness cells however true those pids are, because nothing
says which process is the web and which the companion; a summary
carrying web_pid and companion_pid, or processes.web.pid and
processes.companion.pid, passes on either spelling.

=head1 EXPECTED STATE

On master, threaded: the companion premise and every cell that
needs two processes fail, the guide cells fail, and the row-shape
and producer_count cells pass. On master, threadless: the start
itself fails and the serving cells red with it. After the
companion and Tim's paper land: all 33 pass, with only the named
platform skips where a census or parentage shape is not proven.
The exact run stands in the header red record.

=cut
