use strict;
use warnings;

# Issue 343 pins, child-process modes. This file re-executes
# itself as its own drivers, the t/1103 shape: a websocket
# driver that holds a subscription against the real serve, an
# HTTP driver that holds an Ajax request open, and a plain
# sleeper for decoys. The modes run before Test::More is
# loaded and exit before the pin body begins.
$SIG{PIPE} = 'IGNORE';

sub _env { my ($k) = @_; return defined $ENV{$k} ? $ENV{$k} : q{} }

if ( _env('DD1123_CHILD') eq 'wsdrive' ) {
    require FindBin;
    require File::Spec;
    my $tlib = File::Spec->catdir( $FindBin::Bin, 'lib' );
    require lib;
    lib->import($tlib);
    require Local::WebSocketProbe;
    require Developer::Dashboard::FileRegistry;
    my $home     = _env('DD1123_HOME');
    my $port     = _env('DD1123_PORT');
    my $identity = _env('DD1123_IDENTITY');
    my $census   = _env('DD1123_CENSUS');
    my $user     = _env('DD1123_USER') || 'ws-helper';
    my $hold     = _env('DD1123_HOLD') || 600;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    eval { $auth->add_user( username => $user, password => 'ws-helper-password' ) };
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => $user, remote_addr => '127.0.0.1' );
    my $cookie   = 'dashboard_session=' . $session->{session_id};
    # The companion binds its port after the serve's web
    # port answers, and under load the gap runs to minutes;
    # the handshake is retried inside the driver until the
    # companion accepts, so a section's staging never races
    # the companion's start.
    my ( $sock, $status );
    my $hs_deadline = time() + ( $hold > 300 ? 280 : $hold - 10 );
    while (1) {
        ( $sock, $status ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $cookie );
        last if $sock && $status =~ /101/;
        if ( time() >= $hs_deadline ) {
            print STDERR "wsdrive: handshake failed: " . ( defined $status ? $status : 'no socket' ) . "\n";
            exit 2;
        }
        sleep 2;
    }
    Local::WebSocketProbe::ws_send_text( $sock, $identity );
    open my $cf, '>', $census or exit 3;
    $cf->autoflush(1);
    my %seen;
    my $frames   = 0;
    my $deadline = time() + $hold;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        if ( !defined $opcode ) {
            # A read timeout and a closed socket both come
            # back from the probe as an empty result, and
            # only the close ends the hold: treating a
            # one-second scheduling pause as the close
            # would detach a live subscription and turn its
            # producer into a no-listener one before the
            # form under judgement ever runs. A one-byte
            # peek tells them apart - it returns 0 at end
            # of file and would-block on a live socket.
            # The peek carries MSG_DONTWAIT (64) beside
            # MSG_PEEK (2): a blocking peek on a silent
            # live socket could wait past the hold's own
            # deadline. And recv returns the sender
            # address, not a byte count - the EOF test is
            # the payload: a defined return with zero
            # payload bytes is the closed socket
            # (CodeRabbit finding 4915495094).
            my $peek = q{};
            my $n = recv( $sock, $peek, 1, 2 | 64 );
            last if defined $n && length($peek) == 0;
            next;
        }
        last if $opcode == 8;
        next if $opcode != 1 || !defined $payload;
        $frames++;
        if ( $frames == 1 ) {
            my $s = substr( $payload, 0, 90 );
            $s =~ s/\n/ /g;
            print {$cf} "frame1: $s\n";
        }
        if ( $payload =~ /Subscription refused/ && !$seen{refused}++ ) {
            my $s = substr( $payload, 0, 90 );
            $s =~ s/\n/ /g;
            print {$cf} "refused: $s\n";
        }
        if ( $payload =~ /"identity"\s*:\s*"([^"]+)"/ && $1 ne $identity ) { next; }
        if ( $payload =~ /tree tick parent=(\d+) child=(\d+)/ && !$seen{$1}++ ) {
            print {$cf} "family $1 $2\n";
        }
        if ( $payload =~ /short tick parent=(\d+)/ && !$seen{$1}++ ) {
            print {$cf} "family $1 $1\n";
        }
    }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'foreign-ear' ) {
    # A same-user listener that is not the dashboard: a
    # plain socket under a foreign title, counting the
    # signals it receives in a file (the foreign-listener
    # cell of issue 384).
    my $fp = _env('DD1123_PORT') or exit 2;
    $0 = 'foreign-service';
    require IO::Socket::INET;
    my $listener = IO::Socket::INET->new(
        LocalAddr => _env('DD1123_ADDR') || '127.0.0.1',
        LocalPort => $fp, Proto => 'tcp',
        Listen => 5, ReuseAddr => 0 );
    exit 3 if !$listener;
    my $count_file = _env('DD1123_COUNT') or exit 2;
    $SIG{TERM} = sub {
        if ( open my $cf, '>>', $count_file ) { print {$cf} "TERM\n"; close $cf; }
    };
    if ( open my $rf, '>', _env('DD1123_READY') ) { print {$rf} "ready\n"; close $rf; }
    while (1) { sleep 5; }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'httpdrive' ) {
    require IO::Socket::INET;
    my $url = _env('DD1123_URL');
    my $out = _env('DD1123_OUT');
    my ( $host, $port, $path ) = $url =~ m{^http://([^:/]+):(\d+)(/.*)$};
    exit 2 if !$host;
    my $sock = IO::Socket::INET->new( PeerHost => $host, PeerPort => $port, Proto => 'tcp', Timeout => 30 );
    exit 3 if !$sock;
    $sock->autoflush(1);
    print {$sock} "GET $path HTTP/1.1\r\nHost: $host:$port\r\nConnection: close\r\n\r\n";
    open my $of, '>', $out or exit 4;
    $of->autoflush(1);
    my $buf;
    while (1) {
        my $n = sysread( $sock, $buf, 4096 );
        last if !defined $n || $n == 0;
        print {$of} $buf;
    }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'fakemaster' ) {
    my $fm_port = _env('DD1123_PORT') or exit 2;
    $0 = "d2 web: 127.0.0.1:$fm_port";
    require IO::Socket::INET;
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => $fm_port, Proto => 'tcp',
        Listen => 5, ReuseAddr => 0 );
    exit 3 if !$listener;
    my $count_file = _env('DD1123_COUNT') or exit 2;
    $SIG{TERM} = sub {
        if ( open my $cf, '>>', $count_file ) { print {$cf} "TERM\n"; close $cf; }
    };
    if ( open my $rf, '>', _env('DD1123_READY') ) { print {$rf} "ready\n"; close $rf; }
    while (1) { sleep 5; }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'sleeper' ) {
    $0 = _env('DD1123_TITLE') if _env('DD1123_TITLE');
    my $hold = _env('DD1123_HOLD') || 600;
    my $end  = time() + $hold;
    while ( time() < $end ) { select undef, undef, undef, 0.5; }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'ajaxstaged' ) {
    # The token-source staging driver: builds the web
    # app on its fixture home in this process with every
    # procfs root the token path may consult pointed at
    # an empty directory, then serves one saved-Ajax
    # request in-process. The request's worker is
    # spawned from this process and its spawn record is
    # written from this process, under the staged root;
    # the driver then stands until the parent kills it,
    # leaving the recorded tree standing for the
    # cash-out half of the cell.
    my $home  = _env('DD1123_HOME');
    my $root  = _env('DD1123_PROCFS_ROOT');
    my $apath = _env('DD1123_AJAX');
    $ENV{HOME} = $home;
    if ( my $tz = _env('DD1123_TZ') ) {
        # The zone-shifted token staging: this process,
        # and the ps it consults for the token, run under
        # the shifted zone from before the app is built.
        $ENV{TZ} = $tz;
        require POSIX;
        POSIX::tzset();
    }
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::RuntimeManager;
    require Developer::Dashboard::ActionRunner;
    require Developer::Dashboard::ProcessSupervision;
    $Developer::Dashboard::CollectorRunner::PROCFS_ROOT   = $root;
    $Developer::Dashboard::RuntimeManager::PROCFS_ROOT     = $root;
    $Developer::Dashboard::ActionRunner::PROCFS_ROOT       = $root;
    $Developer::Dashboard::ProcessSupervision::PROCFS_ROOT = $root;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::PageStore;
    require Developer::Dashboard::Config;
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::Web::App;
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );
    my $config =
      Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $auth =
      Developer::Dashboard::Auth->new( files => $files, paths => $paths );
    eval { $auth->add_user( username => 'ajax-helper', password => 'ajax-helper-password' ) };
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ajax-helper', remote_addr => '127.0.0.1' );
    my $cookie   = 'dashboard_session=' . $session->{session_id};
    my $app      = Developer::Dashboard::Web::App->new(
        auth     => $auth,
        config   => $config,
        pages    => $store,
        sessions => $sessions,
    );
    my $r = $app->handle(
        path        => "/ajax/$apath",
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1', cookie => $cookie },
    );
    if ( ref $r eq 'ARRAY' && ref $r->[2] eq 'HASH' && ref $r->[2]{stream} eq 'CODE' ) {
        $r->[2]{stream}->( sub { } );
    }
    my $end = time() + 600;
    while ( time() < $end ) { select undef, undef, undef, 0.5; }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'ajaxthrow' ) {
    # The token-lookup-throw staging driver. A throwing
    # lookup cannot be staged inside a whole request:
    # the spawn's open3 peaks at seven free descriptors
    # and holds two, while the fallback's capture throws
    # only at three free or fewer, so no single limit
    # lets the spawn succeed and the lookup fail; and
    # the temporary-directory route is closed because
    # the temp-file machinery validates its directory
    # and falls back to a sound one. The throw is
    # therefore staged at the seam the finding names -
    # the record call in the serving process, the
    # failed-listing cell's in-process precedent - with
    # the descriptor limit set for the lookup alone,
    # and a whole request served beside it as the
    # guard that this driver streams and ends its
    # worker normally. The driver builds the web app on
    # its fixture home with the procfs roots pointed at
    # an empty directory, so the token lookup takes the
    # ps fallback; serves one saved-Ajax request; then
    # spawns a standing worker of its own, lowers its
    # descriptor limit to two above its open count, and
    # calls the record seam on that worker, recording
    # whether the call returned or threw.
    my $home  = _env('DD1123_HOME');
    my $root  = _env('DD1123_PROCFS_ROOT');
    my $apath = _env('DD1123_AJAX');
    my $out   = _env('DD1123_OUT');
    $ENV{HOME} = $home;
    require File::Spec;
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::RuntimeManager;
    require Developer::Dashboard::ActionRunner;
    require Developer::Dashboard::ProcessSupervision;
    $Developer::Dashboard::CollectorRunner::PROCFS_ROOT   = $root;
    $Developer::Dashboard::RuntimeManager::PROCFS_ROOT     = $root;
    $Developer::Dashboard::ActionRunner::PROCFS_ROOT       = $root;
    $Developer::Dashboard::ProcessSupervision::PROCFS_ROOT = $root;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::PageStore;
    require Developer::Dashboard::Config;
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::Web::App;
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );
    my $config =
      Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $auth =
      Developer::Dashboard::Auth->new( files => $files, paths => $paths );
    eval { $auth->add_user( username => 'ajax-helper', password => 'ajax-helper-password' ) };
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ajax-helper', remote_addr => '127.0.0.1' );
    my $cookie   = 'dashboard_session=' . $session->{session_id};
    my $app      = Developer::Dashboard::Web::App->new(
        auth     => $auth,
        config   => $config,
        pages    => $store,
        sessions => $sessions,
    );
    my $body = '';
    my $status = 0;
    my $error = eval {
        my $r = $app->handle(
            path        => "/ajax/$apath",
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1', cookie => $cookie },
        );
        $status = ( ref $r eq 'ARRAY' && $r->[0] ) ? $r->[0] : 0;
        if ( ref $r eq 'ARRAY' && ref $r->[2] eq 'HASH' && ref $r->[2]{stream} eq 'CODE' ) {
            $r->[2]{stream}->( sub { $body .= $_[0] if defined $_[0]; } );
        }
        elsif ( ref $r eq 'ARRAY' && ref $r->[2] eq 'ARRAY' ) {
            $body .= $_ for grep { defined } @{ $r->[2] };
        }
        1;
    } ? '' : ( $@ || 'unknown error' );
    chomp $error;
    my ($worker) = $apath =~ /^(.*)\.pl\z/;
    my $census = File::Spec->catfile( $home, 'census', "$worker.txt" );
    my $wpid;
    if ( open my $cf, '<', $census ) {
        while ( my $line = <$cf> ) { $wpid = $1 if $line =~ /^[A-Z] (\d+)$/; }
        close $cf;
    }
    my $standing = 0;
    if ($wpid) {
        if ( open my $sf, '<', "/proc/$wpid/stat" ) {
            my $stat = do { local $/; <$sf> };
            close $sf;
            if ( defined $stat ) {
                my $rp = rindex( $stat, ')' );
                my @f = $rp >= 0 ? split( ' ', substr( $stat, $rp + 2 ) ) : ();
                $standing = 1 if @f && $f[0] ne 'Z';
            }
        }
    }
    # The seam staging: a standing worker of this
    # driver's own, the descriptor limit lowered to two
    # above the open count so the fallback's capture
    # throws, and the record call made on the worker.
    my $record_died  = 'no';
    my $record_error = '';
    my $record_file  = 'unknown';
    my $limit_set    = 'no';
    {
        require Developer::Dashboard::GoRoutine;
        my $sw = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'sleep 600;' ], { process_group => 1 } );
        if ($sw) {
            Time::HiRes::sleep(0.5);
            my @fds = glob("/proc/$$/fd/*");
            my $limit = scalar(@fds) + 2;
            # setrlimit by number: 160 on x86-64, 164 on
            # ARM64 - the wrong number selects another call
            # and the limit silently never lands (CodeRabbit
            # finding 4909684048). The lowered limit is read
            # back from /proc/self/limits and reported in
            # the out file, so the parent judges the staging
            # itself, not the intention.
            require Config;
            my $setrlimit_nr = $Config::Config{archname} =~ /aarch64|arm64/ ? 164 : 160;
            syscall( $setrlimit_nr, 7, pack( 'Q< Q<', $limit, $limit ) );
            if ( open my $lf, '<', '/proc/self/limits' ) {
                while ( my $line = <$lf> ) {
                    if ( $line =~ /^Max open files\s+(\d+)\s/ ) {
                        $limit_set = ( $1 == $limit ) ? 'yes' : 'no';
                    }
                }
                close $lf;
            }
            require Developer::Dashboard::PageRuntime;
            my $pr = bless { paths => $paths }, 'Developer::Dashboard::PageRuntime';
            my $ok = eval {
                $pr->_record_saved_ajax_spawn(
                    pid           => $sw,
                    process_group => $sw,
                    singleton     => '',
                );
                1;
            };
            if ( !$ok ) {
                $record_died  = 'yes';
                $record_error = $@ || 'unknown error';
                chomp $record_error;
            }
            # The throw's trace (CodeRabbit finding
            # 4915495111, the surviving limb): the record
            # call is one eval - a token lookup that
            # throws is contained with no record written,
            # while a lookup that never reached the
            # fallback leaves the record standing. Read
            # before any later record call can sweep.
            require Developer::Dashboard::FileRegistry;
            my $rdir = Developer::Dashboard::FileRegistry->new( paths => $paths )
              ->ajax_spawn_records_dir;
            $record_file
              = ( grep { -f $_ } glob("$rdir/$sw.record"), glob("$rdir/$sw-*.record") )
              ? 'yes'
              : 'no';
            kill 'KILL', $sw;
            Developer::Dashboard::GoRoutine::wait_process($sw);
        }
    }
    if ( open my $of, '>', $out ) {
        print {$of} "status=$status\n";
        print {$of} "error=" . ( $error =~ /\S/ ? 'yes' : 'no' ) . "\n";
        print {$of} "error_text=$error\n";
        print {$of} "worker=" . ( $wpid || 'none' ) . "\n";
        print {$of} "worker_standing=" . ( $standing ? 'yes' : 'no' ) . "\n";
        print {$of} "record_died=$record_died\n";
        print {$of} "record_file=$record_file\n";
        print {$of} "limit_set=$limit_set\n";
        print {$of} "record_error=$record_error\n";
        print {$of} "body=$body\n";
        close $of;
    }
    my $end = time() + 600;
    while ( time() < $end ) { select undef, undef, undef, 0.5; }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'watchpair' ) {
    # The wait-loop admission cell's death clock:
    # waits for the start file the parent writes at
    # the cash-out's start, then polls the two given
    # pids and records the elapsed second at which
    # each is first seen dead, so the parent can
    # judge which step of the escalation felled each.
    require Time::HiRes;
    my $wpid_c = _env('DD1123_WATCH_C');
    my $wpid_d = _env('DD1123_WATCH_D');
    my $wout   = _env('DD1123_WATCH_OUT');
    my $wstart = _env('DD1123_WATCH_START');
    my $wguard = time() + 180;
    while ( !-e $wstart && time() < $wguard ) {
        select undef, undef, undef, 0.1;
    }
    my $t0 = 0;
    if ( open my $sf, '<', $wstart ) {
        my $line = <$sf>;
        close $sf;
        $t0 = $line + 0 if defined $line;
    }
    my %seen;
    my $walive = sub {
        my ($pid) = @_;
        open my $fh, '<', "/proc/$pid/stat" or return 0;
        my $s = do { local $/; <$fh> };
        close $fh;
        return 0 if !defined $s;
        my $i = rindex( $s, ')' );
        return 0 if $i < 0;
        my @f = split ' ', substr( $s, $i + 2 );
        return $f[0] ne 'Z' ? 1 : 0;
    };
    my $wend = Time::HiRes::time() + 60;
    while ( Time::HiRes::time() < $wend && keys %seen < 2 ) {
        for my $wpair ( [ C => $wpid_c ], [ D => $wpid_d ] ) {
            next if $seen{ $wpair->[0] } || !$wpair->[1];
            if ( !$walive->( $wpair->[1] ) ) {
                $seen{ $wpair->[0] } = 1;
                if ( open my $of, '>>', $wout ) {
                    printf {$of} "%s %.2f\n", $wpair->[0],
                      Time::HiRes::time() - $t0;
                    close $of;
                }
            }
        }
        select undef, undef, undef, 0.1;
    }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'webendescape' ) {
    # The escape cash-out pin's child (finding
    # 4923131945): runs the web-end sequence in this
    # process on the escape probe, whose termination
    # call raises TERM against its own process
    # mid-call. The escape's exit is a real POSIX
    # exit, so the sequence can only be taken
    # honestly in a child; the events file the probe
    # appends to is the parent's evidence.
    $D2WebEndEscapeProbe::EVENTS = _env('DD1123_EVENTS');
    my $probe = bless { websocket_server => undef },
      'D2WebEndEscapeProbe';
    $probe->_stop_companion_before_web_end;
    D2WebEndEscapeProbe::_note('OUTER-RETURNED');
    exit 0;
}

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use Test::More;
use Config ();
plan skip_all => 'the stop and restart census cells are staged on Linux in this file; the other platforms carry their own cells in their own chains'
  if $^O ne 'linux';
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process terminate_process);

# Issue 343 pins: on every stop and restart form, everything
# the serve spawned terminates with it, and a restart starts
# clean. The census behind these pins (102 staged cases,
# Faye's staging, accepted on the ticket) found the serve's
# own processes terminating on every form and every spawned
# set surviving every form: an ordinary Ajax call's tree and
# a live subscription's producer tree alike stand outside
# every set the stop path enumerates today.
#
# The ruled shape the pins judge, from the ticket: at the web
# end, the web child's signal handler stops the companion
# first, so the serve loop unwinds through its teardown over
# every live producer before the process writes state and
# exits, on the natural endings as well; a second signal
# during the teardown takes the immediate exit; the control
# side waits for the web pid's exit against a ten-second
# teardown bound before any kill. At the Ajax end, the spawn
# writes a record (pid, process group, start token) the
# control process reads; at stop, each recorded pid is
# start-token-validated before anything is signalled, then
# TERM to the worker's process group, the interval, the
# group KILL, and beside it the validated descendants census
# for the descendants that left the group. The title and
# marker scans stay as finders for unrecorded workers.
#
# Every survival cell is judged by pid and start token, so a
# recycled pid counts as dead. Every form section stages the
# full standing set against one real serve, through the real
# CLI, exactly as the census staged it.

my $REPO = File::Spec->catdir( $Bin, '..' );
$REPO = File::Spec->rel2abs($REPO);
my $PERL = $Config::Config{perlpath} || $^X;

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} $content;
    close $fh;
    return 1;
}

# The fixture Ajax handlers and websocket skills, written
# into a fixture home. Each handler records its tree's pids,
# one line per process, in the home's census directory, in
# the shapes the census staged.
my %AJAX_BODY;
$AJAX_BODY{'tree.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    my $g = fork(); die if !defined $g;',
    '    if ($g == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/tree.txt" or die $!; print {$fh} "C $$\\n"; close $fh; sleep 600; exit 0; }',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/tree.txt" or die $!; print {$fh} "B $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/tree.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "tree standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'leaf.pl'} = join( "\n",
    'open my $fh, \'>>\', "$ENV{HOME}/census/leaf.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "leaf standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'two.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/two.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'open my $fh, \'>>\', "$ENV{HOME}/census/two.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "two standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'deep.pl'} = join( "\n",
    'my $depth = 6;',
    'for my $i (1 .. $depth) {',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/deep.txt" or die $!; print {$fh} "L$i $$\\n"; close $fh;',
    '    last if $i == $depth;',
    '    my $c = fork(); die if !defined $c;',
    '    if ($c) { sleep 600; exit 0; }',
    '}',
    'sleep 600;',
    '' );
$AJAX_BODY{'wide.pl'} = join( "\n",
    'for my $i (1 .. 8) {',
    '    my $c = fork(); die if !defined $c;',
    '    if ($c == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/wide.txt" or die $!; print {$fh} "K$i $$\\n"; close $fh; sleep 600; exit 0; }',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/wide.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "wide standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'stubborn-root.pl'} = join( "\n",
    '$SIG{TERM} = \'IGNORE\';',
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { $SIG{TERM} = \'DEFAULT\'; open my $fh, \'>>\', "$ENV{HOME}/census/stubborn-root.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'open my $fh, \'>>\', "$ENV{HOME}/census/stubborn-root.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "stubborn root standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'stubborn-child.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { $SIG{TERM} = \'IGNORE\'; open my $fh, \'>>\', "$ENV{HOME}/census/stubborn-child.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'open my $fh, \'>>\', "$ENV{HOME}/census/stubborn-child.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "stubborn child standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'escapee.pl'} = join( "\n",
    'use POSIX qw(setpgid);',
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    setpgid(0, 0);',
    '    my $g = fork(); die if !defined $g;',
    '    if ($g == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/escapee.txt" or die $!; print {$fh} "C $$\\n"; close $fh; sleep 600; exit 0; }',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/escapee.txt" or die $!; print {$fh} "B $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/escapee.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "escapee standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'daemon.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    my $g = fork(); die if !defined $g;',
    '    if ($g) { exit 0; }',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/daemon.txt" or die $!; print {$fh} "C $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/daemon.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "daemon standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'orphan.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    my $g = fork(); die if !defined $g;',
    '    if ($g == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/orphan.txt" or die $!; print {$fh} "C $$\\n"; close $fh; sleep 600; exit 0; }',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/orphan.txt" or die $!; print {$fh} "B $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'print "orphan root leaving\\n";',
    'exit 0;',
    '' );
$AJAX_BODY{'detached.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/detached.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'print "detached child left, request done\\n";',
    'exit 0;',
    '' );
$AJAX_BODY{'slowterm.pl'} = join( "\n",
    '$SIG{TERM} = sub { sleep 3; exit 0 };',
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/slowterm.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'open my $fh, \'>>\', "$ENV{HOME}/census/slowterm.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "slowterm standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'escslow.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { setpgrp(0, 0); $SIG{TERM} = sub { sleep 120; exit 0 }; open my $fh, \'>>\', "$ENV{HOME}/census/escslow.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'open my $fh, \'>>\', "$ENV{HOME}/census/escslow.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "escslow standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'escord.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    setpgrp(0, 0);',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/escord.txt" or die $!; print {$fh} "B $$\\n"; close $fh;',
    '    delete $ENV{DEVELOPER_DASHBOARD_AJAX_SINGLETON};',
    '    exec { $^X } $^X, \'-e\', \'sleep 600;\' or exit 1;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/escord.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "escord standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'escnl.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    setpgrp(0, 0);',
    '    my $nm = "esc\\nnl";',
    '    require Config; my $prctl_nr = $Config::Config{archname} =~ /aarch64|arm64/ ? 167 : 157;',
    '    syscall($prctl_nr, 15, $nm);',
    '    my $back = q{}; if ( open my $cf2, q{<}, q{/proc/self/comm} ) { local $/; $back = <$cf2>; close $cf2; }',
    '    exit 3 if !defined $back || $back ne "esc\\nnl\\n";',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/escnl.txt" or die $!; print {$fh} "B $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/escnl.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "escnl standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'recyc.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    setpgrp(0, 0);',
    '    $SIG{TERM} = q{IGNORE};',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/recyc.txt" or die $!; print {$fh} "D $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/recyc.txt" or die $!; print {$fh} "W $$\\n"; close $fh;',
    'print "recyc standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'leaflet.pl'} = join( "\n",
    'open my $fh, \'>>\', "$ENV{HOME}/census/leaflet.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "leaflet streamed\\n";',
    'sleep 3;',
    'exit 0;',
    '' );
$AJAX_BODY{'spawn-late.pl'} = join( "\n",
    '$SIG{TERM} = sub { my $c = fork(); if (defined $c && $c == 0) { $SIG{TERM} = \'DEFAULT\'; open my $fh, \'>>\', "$ENV{HOME}/census/spawn-late.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; } };',
    'open my $fh, \'>>\', "$ENV{HOME}/census/spawn-late.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "late root standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'single.pl'} = $AJAX_BODY{'tree.pl'};
$AJAX_BODY{'single.pl'} =~ s/census\/tree\.txt/census\/single.txt/g;

my %WSK_BODY;
my $WSK_TICKS = join( "\n",
    'my $child = fork();',
    'die "fork failed" if !defined $child;',
    'if ($child == 0) { open STDOUT, \'>\', \'/dev/null\' or exit 1; open STDERR, \'>\', \'/dev/null\' or exit 1; while (1) { sleep 1; } exit 0; }',
    'my $n = 0;',
    'while (1) { $n++; print "tree tick parent=$$ child=$child n=$n\\n"; select undef, undef, undef, 0.4; }',
    '' );
$WSK_BODY{wsstub} = join( "\n",
    '$SIG{TERM} = \'IGNORE\';',
    'my $child = fork();',
    'die "fork failed" if !defined $child;',
    'if ($child == 0) { open STDOUT, \'>\', \'/dev/null\' or exit 1; open STDERR, \'>\', \'/dev/null\' or exit 1; while (1) { sleep 1; } exit 0; }',
    'my $n = 0;',
    'while (1) { $n++; print "tree tick parent=$$ child=$child n=$n\\n"; select undef, undef, undef, 0.4; }',
    '' );
$WSK_BODY{wsk1} = $WSK_TICKS;
$WSK_BODY{wsk2} = $WSK_TICKS;
$WSK_BODY{wsk3} = $WSK_TICKS;
$WSK_BODY{wsk4} = $WSK_TICKS;
$WSK_BODY{wsk5} = join( "\n",
    'my $child = fork();',
    'die "fork failed" if !defined $child;',
    'if ($child == 0) {',
    '    my $g = fork();',
    '    if (defined $g && $g == 0) { open STDOUT, \'>\', \'/dev/null\' or exit 1; open STDERR, \'>\', \'/dev/null\' or exit 1; while (1) { sleep 1; } exit 0; }',
    '    open STDOUT, \'>\', \'/dev/null\' or exit 1; open STDERR, \'>\', \'/dev/null\' or exit 1;',
    '    while (1) { sleep 1; }',
    '    exit 0;',
    '}',
    'my $n = 0;',
    'while (1) { $n++; print "tree tick parent=$$ child=$child n=$n\\n"; select undef, undef, undef, 0.4; }',
    '' );

sub _write_fixtures {
    my ($home) = @_;
    my $ajax_dir = File::Spec->catdir( $home, '.developer-dashboard', 'dashboards', 'ajax' );
    make_path($ajax_dir);
    make_path( File::Spec->catdir( $home, 'census' ) );
    make_path( File::Spec->catdir( $home, 'wscratch' ) );
    for my $file ( sort keys %AJAX_BODY ) {
        _write( File::Spec->catfile( $ajax_dir, $file ),
            "use strict;\nuse warnings;\n" . $AJAX_BODY{$file} );
    }
    for my $skill ( sort keys %WSK_BODY ) {
        my $dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', $skill, 'cli' );
        make_path($dir);
        _write( File::Spec->catfile( $dir, '..', 'SKILL.md' ), "# $skill\n" );
        my $cli = File::Spec->catfile( $dir, 'parent' );
        _write( $cli, "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n" . $WSK_BODY{$skill} );
        chmod 0755, $cli;
    }
    return 1;
}



# ----------------------------------------------------------------
# Parent helpers
# ----------------------------------------------------------------

my @known_pairs;
END {
    for my $p (@known_pairs) {
        eval { kill 'KILL', $p->[0] } if _alive( $p->[0], $p->[1] );
    }
}

# Every process this file spawns or adopts is remembered
# as a pid and start-token pair at first observation, and
# the END cleanup signals only identities that still
# verify: a fixture process that exited and whose pid was
# recycled is never signalled in its replacement's place.
# A caller holding a token captured in the same process
# table read that proved the pid this run's passes it as
# the second argument, and it is recorded as given, never
# refreshed: a fresh read after the census names whoever
# holds the number then, so a descendant that exited and
# whose pid was recycled in the gap would be noted under
# its replacement's generation and KILLed in END (issue
# 479). An explicit undef is a tokenless census row and
# notes nobody, rather than falling back to that fresh
# read.
sub _note_pid {
    my ($pid) = @_;
    return $pid if !$pid;
    my $token = @_ > 1 ? $_[1] : _start_token($pid);
    push @known_pairs, [ $pid, $token ] if defined $token;
    return $pid;
}

sub _family_program {
    return <<'EOF';
use strict;
use warnings;
use IO::Socket::INET;
my ( $port, $wsport, $countbase, $ready ) = @ARGV;
$0 = 'foreign-family';
my $s1 = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => $port, Proto => 'tcp',
    Listen => 5, ReuseAddr => 0 ) or exit 3;
my $s2 = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => $wsport, Proto => 'tcp',
    Listen => 5, ReuseAddr => 0 ) or exit 3;
my $arm = sub {
    $SIG{TERM} = sub {
        if ( open my $cf, '>>', "$countbase-$$" ) {
            print {$cf} "TERM\n";
            close $cf;
        }
    };
};
$arm->();
for ( 1 .. 2 ) {
    my $kid = fork
      ();
    exit 4 if !defined $kid;
    if ( $kid == 0 ) {
        $arm->();
        if ( open my $rf, '>', "$ready.kid-$$" ) {
            print {$rf} "ready\n";
            close $rf;
        }
        sleep 600;
        exit 0;
    }
}
if ( open my $rf, '>', $ready ) { print {$rf} "ready\n"; close $rf; }
sleep 600;
exit 0;
EOF
}

sub _worker_program {
    return <<'PERLEOF';
use strict;
use warnings;
use POSIX ();
my ($out) = @ARGV;
my $kid = fork
  ();
exit 4 if !defined $kid;
if ( $kid == 0 ) {
    POSIX::setsid();
    if ( open my $of, '>', $out ) {
        print {$of} "$$\n";
        close $of;
    }
    sleep 600;
    exit 0;
}
sleep 600;
exit 0;
PERLEOF
}

sub _start_token {
    my ($pid) = @_;
    open my $fh, '<', "/proc/$pid/stat" or return undef;
    my $stat = do { local $/; <$fh> };
    close $fh;
    return undef if !$stat;
    my $rp = rindex( $stat, ')' );
    return undef if $rp < 0;
    my @f = split ' ', substr( $stat, $rp + 2 );
    return $f[19];
}

sub _alive {
    my ( $pid, $token ) = @_;
    return 0 if !$pid;
    open my $fh, '<', "/proc/$pid/stat" or return 0;
    my $stat = do { local $/; <$fh> };
    close $fh;
    return 0 if !$stat;
    my $rp = rindex( $stat, ')' );
    return 0 if $rp < 0;
    my @f = split ' ', substr( $stat, $rp + 2 );
    # A zombie is a dead process: it keeps its stat and
    # its start token until its parent reaps it, and a
    # serve spawned by this file is this process's own
    # child, so an exited master would otherwise read as
    # standing for as long as the file runs.
    return 0 if $f[0] eq 'Z';
    return 0 if !defined $f[19];
    return 1 if !defined $token;
    return $f[19] eq $token ? 1 : 0;
}

sub _pair {
    my ( $pid, $name ) = @_;
    my $token = _start_token($pid);
    push @known_pairs, [ $pid, $token ] if defined $token;
    return [ $pid, $token, $name ];
}

# Issue 732: one file-global heartbeat clock for every long
# silent wait. The proof harness kills after 180 seconds
# without output, so no wait may stay silent anywhere near
# that: every poll loop calls _heartbeat in its body and the
# global clock diags only when due, never reset per wait, so
# stacked waits each just under the interval still beat.
# Diag only; no bound, judgement, poll or scale seat moves.
my $heartbeat_last_beat;

sub _heartbeat_seconds {
    my $v = $ENV{DD1123_HEARTBEAT_SECONDS};
    return 20 if !defined $v || $v !~ /\A(?:\d+(?:\.\d+)?|\.\d+)\z/;
    return ( $v > 0 && $v <= 60 ) ? $v + 0 : 20;
}

sub _heartbeat {
    my ( $label, $started, $bound ) = @_;
    my $now = Time::HiRes::time();
    return
      if defined $heartbeat_last_beat
      && $now - $heartbeat_last_beat < _heartbeat_seconds();
    $heartbeat_last_beat = $now;
    my $elapsed = $now - $started;
    $elapsed = 0 if $elapsed < 0;
    diag( sprintf
          'issue 732 heartbeat: %s waiting %.1fs of a %ss bound at %.3f',
        $label, $elapsed, $bound, $now );
    return;
}

sub _heartbeat_sleep {
    my ( $seconds, $label ) = @_;
    my $started = Time::HiRes::time();
    my $remain  = $seconds;
    while ( $remain > 0 ) {
        _heartbeat( $label, $started, $seconds );
        my $slice = $remain < 0.25 ? $remain : 0.25;
        Time::HiRes::sleep($slice);
        $remain = $seconds - ( Time::HiRes::time() - $started );
    }
    _heartbeat( $label, $started, $seconds );
    return;
}

sub _wait_dead {
    my ( $pairs, $bound ) = @_;
    my $deadline = time() + $bound;
    while ( time() < $deadline ) {
        _heartbeat( '_wait_dead', $deadline - $bound, $bound );
        my @alive = grep { _alive( $_->[0], $_->[1] ) } @$pairs;
        return if !@alive;
        Time::HiRes::sleep(0.25);
    }
    return;
}

sub _judge_dead {
    my ( $label, $pairs, $bound ) = @_;
    _wait_dead( $pairs, $bound || 10 );
    my @alive = grep { _alive( $_->[0], $_->[1] ) } @$pairs;
    ok( !@alive, $label )
      or diag( 'still standing: ' . join( ', ', map { $_->[2] . ' (pid ' . $_->[0] . ')' } @alive ) );
    return !@alive;
}

sub _judge_alive {
    my ( $label, $pairs ) = @_;
    my @gone = grep { !_alive( $_->[0], $_->[1] ) } @$pairs;
    ok( !@gone, $label )
      or diag( 'missing: ' . join( ', ', map { $_->[2] . ' (pid ' . $_->[0] . ')' } @gone ) );
    return !@gone;
}

sub _perl5lib {
    my @dirs;
    for my $d ( File::Spec->catdir( $REPO, 'lib' ),
        File::Spec->catdir( $REPO, 'blib', 'lib' ),
        File::Spec->catdir( $REPO, 'blib', 'arch' ),
        File::Spec->catdir( $REPO, 'local', 'lib', 'perl5' ) )
    {
        push @dirs, $d if -d $d;
    }
    push @dirs, split( /:/, $ENV{PERL5LIB} || q{} );
    return join( ':', @dirs );
}

sub _child_env {
    my ( $home, %extra ) = @_;
    return {
        HOME     => $home,
        PERL5LIB => _perl5lib(),
        PATH     => $ENV{PATH} || '/usr/bin:/bin',
        %extra,
    };
}

sub _spawn_cli {
    my ( $home, $log, @args ) = @_;
    my $pid = spawn(
        [ $PERL, '-I' . File::Spec->catdir( $REPO, 'lib' ),
          '-I' . File::Spec->catdir( $REPO, 'blib', 'lib' ),
          '-I' . File::Spec->catdir( $REPO, 'blib', 'arch' ),
          File::Spec->catfile( $REPO, 'bin', 'd2' ), @args ],
        { env => _child_env($home), stdout => $log, stderr => $log, process_group => 1 }
    );
    _note_pid($pid);
    return $pid;
}

sub _spawn_self {
    my ( $home, $log, %mode_env ) = @_;
    my $pid = spawn(
        [ $PERL, '-I' . File::Spec->catdir( $REPO, 'lib' ),
          '-I' . File::Spec->catdir( $REPO, 'blib', 'lib' ),
          '-I' . File::Spec->catdir( $REPO, 'blib', 'arch' ),
          File::Spec->rel2abs( File::Spec->catfile( $Bin, '1123-serve-stop-spawned-trees.t' ) ) ],
        { env => _child_env( $home, %mode_env ), stdout => $log, stderr => $log, process_group => 1 }
    );
    _note_pid($pid);
    return $pid;
}

sub _await_exit {
    my ( $pid, $bound ) = @_;
    my $deadline = time() + $bound;
    while ( time() < $deadline ) {
        _heartbeat( '_await_exit', $deadline - $bound, $bound );
        return 1 if process_exited($pid);
        Time::HiRes::sleep(0.25);
    }
    return process_exited($pid) ? 1 : 0;
}

sub _run_form {
    my ( $home, $tag, @args ) = @_;
    my $log = File::Spec->catfile( $home, 'wscratch', "form-$tag.log" );
    my $pid = _spawn_cli( $home, $log, @args );
    my $done = _await_exit( $pid, 180 );
    my $status;
    if ($done) {
        # The exit status is part of the form's evidence: a
        # CLI form that returns having rejected the request
        # is not the same event as one that carried it out,
        # so the status is reaped and returned beside the
        # completion flag for callers that judge the form.
        $status = eval { wait_process($pid) };
    }
    else {
        eval { terminate_process( $pid, 'KILL' ) };
        diag("form @args did not return inside 180 seconds");
    }
    return wantarray ? ( $done, $status ) : $done;
}

sub _http_status {
    my ( $port, $cap_deadline ) = @_;
    return 0 if $cap_deadline && Time::HiRes::time() >= $cap_deadline;
    require IO::Socket::INET;
    require IO::Select;
    # The connect stands inside the caller's deadline too:
    # a probe begun a breath before it must not spend its
    # whole connect timeout past it.
    my $timeout = 3;
    if ($cap_deadline) {
        my $remain = $cap_deadline - Time::HiRes::time();
        return 0 if $remain <= 0;
        $timeout = $remain if $remain < $timeout;
    }
    my $sock = IO::Socket::INET->new(
        PeerHost => '127.0.0.1', PeerPort => $port, Proto => 'tcp',
        Timeout  => $timeout );
    return 0 if !$sock;
    $sock->autoflush(1);
    print {$sock} "GET / HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nConnection: close\r\n\r\n";
    # The socket timeout covers the connect only, so the
    # status line is read under its own deadline: a peer
    # that accepts and stays silent must not block the
    # readiness polls past the bound their callers set.
    my $sel      = IO::Select->new($sock);
    # Ten seconds (issue 479): under the cover pool a live
    # serve can take seconds to answer, and a short deadline
    # reads it as dead every poll. The clocks above the read,
    # not the read, bound the wait.
    my $deadline = Time::HiRes::time() + 10;
    $deadline = $cap_deadline if $cap_deadline && $cap_deadline < $deadline;
    my $line     = q{};
    while ( $line !~ /\n/ ) {
        _heartbeat( '_http_status', $deadline - 10, 10 );
        my $remain = $deadline - Time::HiRes::time();
        last if $remain <= 0;
        last if !$sel->can_read($remain);
        my $buf;
        my $n = sysread( $sock, $buf, 1024 );
        last if !defined $n || $n == 0;
        $line .= $buf;
    }
    close $sock;
    return $line =~ /200/ ? 1 : 0;
}

sub _await_http {
    my ( $port, $bound ) = @_;
    my $deadline = time() + $bound;
    while ( time() < $deadline ) {
        _heartbeat( '_await_http', $deadline - $bound, $bound );
        my $answered = _http_status($port);
        _heartbeat( '_await_http', $deadline - $bound, $bound );
        return 1 if $answered;
        Time::HiRes::sleep(0.5);
    }
    return 0;
}

sub _masters {
    my %found;
    for my $dir ( glob('/proc/[0-9]*') ) {
        open my $fh, '<', "$dir/cmdline" or next;
        my $cmd = <$fh>;
        close $fh;
        next if !$cmd;
        $cmd =~ s/\0/ /g;
        if ( $cmd =~ /^starman master/ ) {
            my ($pid) = $dir =~ m{/(\d+)$};
            $found{$pid} = 1;
        }
    }
    return \%found;
}

# One parent's children as pid and start-token pairs, the
# token taken from the same /proc stat read that proved
# the parentage (field 22, index 19 past the comm, as
# _start_token reads it): the census and the generation
# it proved can then never be separated by an exit and a
# pid reuse between two reads (issue 479). A row whose
# token does not read as digits carries undef; callers
# that note or signal refuse it.
sub _children_census_of {
    my ($ppid) = @_;
    my @kids;
    for my $dir ( glob('/proc/[0-9]*') ) {
        open my $fh, '<', "$dir/stat" or next;
        my $stat = do { local $/; <$fh> };
        close $fh;
        next if !$stat;
        my $rp = rindex( $stat, ')' );
        next if $rp < 0;
        my @f = split ' ', substr( $stat, $rp + 2 );
        if ( $f[1] == $ppid && $dir =~ m{/(\d+)$} ) {
            my $kid = $1;
            my $token = defined $f[19] && $f[19] =~ /\A\d+\z/ ? $f[19] : undef;
            push @kids, [ $kid, $token ];
        }
    }
    return @kids;
}

sub _children_of {
    my ($ppid) = @_;
    return map { $_->[0] } _children_census_of($ppid);
}

# The pids holding a listening socket on a port, read from
# /proc: the table gives the socket inodes of every listener,
# and the descriptor scan gives their owners. This is the
# listener identity the issue 384 pins judge by - a serve's
# staging is only its own when these pids are its own.
sub _listener_pids {
    my ($port) = @_;
    my %inode;
    for my $table ( '/proc/net/tcp', '/proc/net/tcp6' ) {
        open my $fh, '<', $table or next;
        while ( my $line = <$fh> ) {
            my @f = split ' ', $line;
            next if @f < 10 || $f[3] ne '0A';
            my ($p) = $f[1] =~ /:([0-9A-Fa-f]+)$/;
            next if !defined $p || hex($p) != $port;
            $inode{ $f[9] } = 1 if defined $f[9];
        }
        close $fh;
    }
    return () if !%inode;
    my %pids;
    for my $fd ( glob('/proc/[0-9]*/fd/*') ) {
        my $target = readlink $fd;
        next if !defined $target;
        next if $target !~ /\Asocket:\[(\d+)\]\z/;
        my $ino = $1;
        next if !$inode{$ino};
        next if $fd !~ m{/proc/(\d+)/fd/};
        $pids{$1} = 1;
    }
    # Returned as an array variable, never a bare sort: a sort
    # in scalar context is undef, and the boolean call sites
    # would read every holder list as empty.
    my @out = sort { $a <=> $b } keys %pids;
    return @out;
}

# Ends whatever this run's earlier sections left holding the
# two serve ports, so an issue 384 cell's own stop is the only
# stop under judgement in it. A staging step, not a judgement:
# in the fixed world nothing stands and it does nothing.
# Waits out a port's TIME_WAIT entries on the kernel table.
# A bind with ReuseAddr 0 fails for the whole TIME_WAIT with
# no listener standing (issue 251, on Owen's controlled
# experiment), so a premise that takes a bind on a port this
# file reuses across sections first waits until the table
# holds no TIME_WAIT for the port: the premise then measures
# a genuinely free port, not the kernel's timer.
sub _await_port_timewait_clear {
    my ( $port, $bound ) = @_;
    my $deadline = time() + ( $bound || 90 );
    while (1) {
        _heartbeat( '_await_port_timewait_clear',
            $deadline - ( $bound || 90 ), $bound || 90 );
        my $waiting = 0;
        for my $table ( '/proc/net/tcp', '/proc/net/tcp6' ) {
            open my $fh, '<', $table or next;
            while ( my $line = <$fh> ) {
                my @f = split ' ', $line;
                next if @f < 4 || $f[3] ne '06';
                my ($p) = $f[1] =~ /:([0-9A-Fa-f]+)$/;
                next if !defined $p || hex($p) != $port;
                $waiting = 1;
                last;
            }
            close $fh;
            last if $waiting;
        }
        return 1 if !$waiting;
        return 0 if time() >= $deadline;
        Time::HiRes::sleep(0.5);
    }
}

# Issue 479, PR 582 review: ownership is a generation,
# never a number. This helper used to discard the start
# tokens @known_pairs was saved with and accept a bare pid
# or numeric ancestry match, so a fixture pid recycled to
# an unrelated port holder - or an unrelated holder whose
# ancestry passed through a recycled fixture number - was
# classified as this run's and sent KILL. Every noted pair
# carries a token by construction (_note_pid and _pair
# record a pid only where its token was read, from the same
# /proc stat field _start_token reads now), so requiring
# the proving root to still stand under a saved token costs
# no legitimate cleanup: a live fixture root, and a live
# descendant of one, match exactly as before. A noted
# number standing under another generation proves nothing
# and the walk carries on above it, since the kernel's ppid
# chain is genuine ancestry and a token-exact root higher
# up is still proof. No readable holder token, or no
# token-exact root inside the bound, is unproven.
# Input: holder pid. Output: the holder's own start token
# where ownership is proven, undef otherwise, so the caller
# can revalidate that exact generation before it signals.
sub _fixture_owned_token {
    my ($pid) = @_;
    my $holder_token = _start_token($pid);
    return undef if !defined $holder_token;
    my %known;
    push @{ $known{ $_->[0] } }, $_->[1]
      for grep { defined $_->[1] } @known_pairs;
    my $cur = $pid;
    for ( 1 .. 8 ) {
        if ( $known{$cur} ) {
            my $cur_token = $cur == $pid ? $holder_token : _start_token($cur);
            return $holder_token
              if defined $cur_token
              && ( grep { $_ eq $cur_token } @{ $known{$cur} } )
              && _alive( $cur, $cur_token );
        }
        my $parent = _ppid_of($cur);
        return undef if !$parent || $parent == $cur;
        $cur = $parent;
    }
    return undef;
}

# Notes a standing master's whole descendant set, each
# under its own start token, while the ancestry that
# proves them this run's still stands. A serve's workers
# inherit both listeners from the master, and once the
# master is gone they are reparented away: a worker never
# noted in its own right is then unrecognizable to the
# port clearing below, however plainly this run spawned
# it (build 1274, Muse VM leg: the fg-int master 64600
# closed at 01:16:22 and holders 64611 and 64613, born
# with it and gone within seconds, stood unrecognized
# because the foreground cells noted the master alone).
# Input: master pid. Output: the descendant pids noted.
sub _note_serve_descendants {
    my ($master) = @_;
    return () if !$master;
    my $desc = _descendants_of($master);
    my @pids = sort { $a <=> $b } keys %$desc;
    # The census token itself, never a refreshed read:
    # see _note_pid.
    _note_pid( $_, $desc->{$_} ) for @pids;
    return @pids;
}

sub _clear_port_holders {
    my ( $p1, $p2, $bound ) = @_;
    $bound = 20 if !defined $bound;
    # Only fixture-owned holders are signalled - a pid
    # this run noted, or a descendant of one, in either
    # case with the proving generation still standing
    # under its saved start token (CodeRabbit finding
    # 4910254195, and the PR 582 review above). An
    # unrecognized holder is never signalled. It is,
    # though, waited out inside one bound before it
    # convicts the calling cell's premise: a serve's own
    # ending is not synchronous with its ports, since
    # Net::Server's close_children sends each worker a
    # TERM, reaps once without waiting, and the master
    # exits - so workers that were told to end, and do
    # end, can hold both inherited listeners for seconds
    # past the master on a loaded box, reparented and, if
    # a respawn was never noted, unrecognizable (build
    # 1274 above: the next serve bound the same two ports
    # seconds later). One snapshot taken inside that gap
    # failed a staging premise at once, with no wait at
    # all. The wait masks nothing a cell judges: the
    # cells that end a serve judge their recorded workers
    # and trees dead in their own right first, and a
    # holder still standing at the bound - wedged worker
    # or true foreigner alike - is left standing, named
    # with its parent and title, and the premise fails on
    # the held port, which is the honest outcome, rather
    # than a foreign process being killed by a test's
    # housekeeping. Every poll classifies the holders as
    # they stand then, in one pass, so a holder is never
    # judged own in one list and foreign in the other, a
    # recycled number is judged as its new generation,
    # and a holder that simply ended clears honestly.
    my $deadline = Time::HiRes::time() + $bound;
    my %named;
    while (1) {
        _heartbeat( '_clear_port_holders', $deadline - $bound, $bound );
        my %seen;
        my @pids = grep { !$seen{$_}++ }
          ( _listener_pids($p1), _listener_pids($p2) );
        return 1 if !@pids;
        my ( @own, @foreign );
        for my $pid (@pids) {
            my $token = _fixture_owned_token($pid);
            if ( defined $token ) { push @own, [ $pid, $token ] }
            else                  { push @foreign, $pid }
        }
        # Each own holder's generation is revalidated
        # immediately before its signal, pid by pid: a
        # holder that ended and whose number was recycled
        # since the classification, or whose token can no
        # longer be read, takes no KILL, and the next poll
        # judges the port as it stands.
        for my $pair (@own) {
            next if !_alive( $pair->[0], $pair->[1] );
            diag( 'clearing leftover port holder before the port cell: '
                  . $pair->[0] )
              if !$named{ $pair->[0] }++;
            kill 'KILL', $pair->[0];
        }
        if ( Time::HiRes::time() >= $deadline ) {
            for my $pid (@foreign) {
                my $cmd = _cmdline_of($pid);
                $cmd =~ s/\s+\z//;
                diag( "leaving unrecognized port holder standing past the ${bound}s self-exit wait: "
                      . "pid $pid ppid " . ( _ppid_of($pid) // q{?} )
                      . " title [$cmd]" );
            }
            diag( 'fixture-owned port holders still standing past the wait: '
                  . join( ' ', map { $_->[0] } @own ) )
              if @own && !@foreign;
            return 0;
        }
        Time::HiRes::sleep(0.25);
    }
}

sub _ppid_of {
    my ($pid) = @_;
    open my $fh, '<', "/proc/$pid/stat" or return undef;
    my $stat = do { local $/; <$fh> };
    close $fh;
    return undef if !$stat;
    my $rp = rindex( $stat, ')' );
    return undef if $rp < 0;
    my @f = split ' ', substr( $stat, $rp + 2 );
    return $f[1];
}

sub _cmdline_of {
    my ($pid) = @_;
    open my $fh, '<', "/proc/$pid/cmdline" or return q{};
    my $cmd = <$fh>;
    close $fh;
    return q{} if !$cmd;
    $cmd =~ s/\0/ /g;
    return $cmd;
}

sub _collectors {
    my ($home) = @_;
    my @found;
    for my $dir ( glob('/proc/[0-9]*') ) {
        open my $fh, '<', "$dir/cmdline" or next;
        my $cmd = <$fh>;
        close $fh;
        next if !$cmd;
        $cmd =~ s/\0/ /g;
        next if $cmd !~ /^d2 collector/;
        if ($home) {
            open my $ef, '<', "$dir/environ" or next;
            my $env = do { local $/; <$ef> };
            close $ef;
            next if !$env;
            $env =~ s/\0/\n/g;
            next if $env !~ /^HOME=\Q$home\E$/m;
        }
        my ($pid) = $dir =~ m{/(\d+)$};
        push @found, $pid;
    }
    return @found;
}

# Issue 479: the staging's readiness is judged against the
# startup's observed progress, not the wall clock. Under the
# cover pool's instrumented concurrency a serve's startup is
# starved, not stopped: its processes keep burning CPU, its
# log grows, its listener and its state record arrive, all of
# it stretched past the fixed bounds the staging used to poll
# against (the old fixed 120-second HTTP bound, the 30-second
# identification window; the ticket's numbered bounds now
# stand at 40 seconds with a 120-second cap for HTTP, so
# the maximum never shrinks below the flat bound replaced,
# and 30 seconds with a 90-second cap for identification,
# both phases inside the one shared 180-second serve
# deadline _start_serve sets), while a launch that is truly
# dead shows none of it. The fingerprint below is that
# progress, sampled from the serve's own signals only: the
# serve log's size and mtime, the home's web state record
# (pid, port and the record file's size and mtime), and the
# own staging tree - its pid set, the listeners among it,
# and its CPU ticks. A master new anywhere on the box and a
# foreign listener on the port are neighbours, never this
# staging's progress: pattern, novelty and port are
# candidacy, not identity. The
# waits in _start_serve fail only when a whole bound passes
# with no change in the fingerprint - the bounds keep their
# numbers, but they measure time without progress now, so a
# starved startup is given exactly the time its own progress
# earns and a dead one fails inside the original bound.
sub _cpu_ticks {
    my ($pid) = @_;
    open my $fh, '<', "/proc/$pid/stat" or return 0;
    my $stat = do { local $/; <$fh> };
    close $fh;
    return 0 if !$stat;
    my $rp = rindex( $stat, ')' );
    return 0 if $rp < 0;
    my @f = split ' ', substr( $stat, $rp + 2 );
    my $ticks = 0;
    $ticks += $_ for grep { defined } @f[ 11, 12, 13, 14 ];
    return $ticks;
}

# The own staging tree, the only processes whose activity
# or liveness may speak for this launch. Two ties, the ones
# _identified_master already accepts: descent from the CLI
# this staging spawned (the CLI itself and its descendants,
# recursively), and the detached master this home's own
# state record corroborates - the record names its pid on
# this port, that pid was not a master standing before the
# launch, and it either holds the port or stands among the
# masters new since the launch - with that
# master's descendants. Nothing is adopted by ascending:
# a detached master's parent can be init, whose tree is the
# whole box. A neighbour master, however new, and a foreign
# listener, however busy, meet neither tie and never enter.
# Without a home and port the tree is the CLI's descent
# alone. One /proc table per sample serves the tree, the
# states and the children, so the readings agree.
sub _staging_tree {
    my ( $cli, $before, $home, $port ) = @_;
    my ( %table, %children );
    for my $dir ( glob('/proc/[0-9]*') ) {
        my ($pid) = $dir =~ m{/(\d+)$};
        next if !$pid;
        open my $fh, '<', "$dir/stat" or next;
        my $stat = do { local $/; <$fh> };
        close $fh;
        next if !$stat;
        my $rp = rindex( $stat, ')' );
        next if $rp < 0;
        my @f = split ' ', substr( $stat, $rp + 2 );
        next if @f < 2;
        $table{$pid} = { state => $f[0], ppid => $f[1] };
        push @{ $children{ $f[1] } }, $pid;
    }
    my @roots     = $cli ? ($cli) : ();
    my @listeners = defined $port ? _listener_pids($port) : ();
    if ( $home && defined $port ) {
        my $state = _web_state($home);
        if (   $state && $state->{pid} && $state->{port}
            && $state->{port} == $port && $table{ $state->{pid} } )
        {
            my $spid = $state->{pid};
            my $tied = !( $before || {} )->{$spid}
              && grep { $_ == $spid } @listeners;
            if ( !$tied ) {
                my $masters = _masters();
                $tied = $masters->{$spid} && !( $before || {} )->{$spid};
            }
            push @roots, $spid if $tied;
        }
    }
    my %tree;
    my @queue = @roots;
    while (@queue) {
        my $pid = shift @queue;
        next if !$pid || $tree{$pid} || !$table{$pid};
        $tree{$pid} = 1;
        push @queue, @{ $children{$pid} || [] };
    }
    return {
        tree      => \%tree,
        table     => \%table,
        children  => \%children,
        listeners => [ grep { $tree{$_} } @listeners ],
    };
}

sub _staging_fingerprint {
    my ( $home, $log, $port, $cli, $before ) = @_;
    my @parts;
    my @lst = stat $log;
    push @parts, 'log=' . ( @lst ? "$lst[7]:$lst[9]" : 'none' );
    my $state = _web_state($home);
    push @parts,
      'state='
      . ( $state && $state->{pid}
          ? $state->{pid} . ':' . ( defined $state->{port} ? $state->{port} : 'unset' )
          : 'none' );
    my $paths = eval { Developer::Dashboard::PathRegistry->new( home => $home ) };
    if ($paths) {
        my $file = File::Spec->catfile( $paths->state_root, 'web.json' );
        my @sst = stat $file;
        push @parts, 'sfile=' . ( @sst ? "$sst[7]:$sst[9]" : 'none' );
    }
    # Own tree only: a neighbour master arriving, burning
    # ticks or binding this port moves no part of this
    # fingerprint, so somebody else's serve can neither
    # reset the activity clock nor hold a dead staging to
    # its cap.
    my $own = _staging_tree( $cli, $before, $home, $port );
    push @parts, 'listen=' . join( ',', @{ $own->{listeners} } );
    my @pids = sort { $a <=> $b } keys %{ $own->{tree} };
    push @parts, 'own=' . join( ',', @pids );
    my $ticks = 0;
    $ticks += _cpu_ticks($_) for @pids;
    push @parts, "ticks=$ticks";
    return join( '|', @parts );
}

# Issue 479, second design round: the liveness ground.
# Activity alone cannot tell a dead staging from one parked
# in its startup's own wait - alive, holding its descriptors,
# no log growth, no record, no ticks - and cover build 42
# convicted the companion-start staging in exactly that
# phase. The liveness arm therefore samples the own staged
# tree from /proc, recomputed at each sample: the CLI and
# its descendants, and the detached master this home's
# state record corroborates on this port with its
# descendants (_staging_tree, never a neighbour master or
# a foreign listener), because a parked parent is only
# explained by
# the descendant it waits on. A member is explained-alive
# when it is runnable or in uninterruptible sleep, or when
# it sleeps in a wait the staging itself explains. A zombie
# explains nothing, and neither does a stopped process or a
# tree whose members are all gone. A process that vanishes
# mid-scan counts as no liveness for that process, never a
# die. This file skips whole off Linux, so the arm never runs
# where there is no /proc.
sub _staging_liveness {
    my ( $cli, $before, $home, $port ) = @_;
    my $own      = _staging_tree( $cli, $before, $home, $port );
    my %tree     = %{ $own->{tree} };
    my %table    = %{ $own->{table} };
    my %children = %{ $own->{children} };
    for my $pid ( keys %tree ) {
        my $state = $table{$pid}{state};
        return 1 if $state eq 'R' || $state eq 'D';
        next if $state ne 'S';
        my $wchan = q{};
        if ( open my $fh, '<', "/proc/$pid/wchan" ) {
            $wchan = do { local $/; <$fh> } || q{};
            close $fh;
            $wchan =~ s/\s+\z//;
        }
        # A kernel that withholds the wait channel does not
        # make a sleeping member dead: the cap, not this arm,
        # is what bounds a park whose shape cannot be read.
        return 1 if $wchan eq q{} || $wchan eq '0' || $wchan eq '-';
        if ( $wchan =~ /do_wait|kernel_wait|wait_task/ ) {
            # Waiting on a child explains the parent only
            # while that child stands in the staged tree.
            return 1 if grep { $tree{$_} && $table{$_}{state} ne 'Z' && $table{$_}{state} ne 'T' } @{ $children{$pid} || [] };
            next;
        }
        # The staging's own sleeping shapes: its sleeps and
        # retries (a nanosleep, and the poll a select-sleep
        # parks in - the wait channel cannot tell that poll
        # from a listener's, which is the honesty limit the
        # cap exists for), a futex or condition wait inside a
        # threaded member, a poll, select or epoll on the
        # listener and the pipes and sockets the startup
        # drives, the blocking reads and writes on those same
        # descriptors, an accept, and a file lock. A pause or
        # a signal wait is none of these and explains nothing.
        return 1
          if $wchan =~ /nanosleep|hrtimer|futex|poll|select|epoll|accept|locks_|flock|file_lock|pipe_|skb_|sock_|tcp_|unix_|inet_/;
    }
    return 0;
}

# The one two-clock judgement both staging phases call, so
# the pins that drive it cover what both phases run and no
# second copy can drift. Each phase supplies its own
# readiness test and its own bound; this helper owns the
# clocks. The activity clock keeps the first round's
# judgement: a whole bound with no change in the staging
# fingerprint and no explained liveness convicts, so a dead
# launch still fails inside the original bound. The cap
# clock bounds what liveness alone may hold: three times
# the bound in total, never reset by activity or liveness,
# so a wedged-but-alive staging is closed at the cap and
# the wait is never open-ended. Neither clock convicts on a
# stale reading: when either closes, readiness is rechecked
# first, and a serve that answers at the recheck is ready
# whatever the scan that crossed the clock saw. A caller may
# also hand the wait a hard deadline shared with the phases
# around it (_start_serve's one 180 seconds for HTTP plus
# identification): the cap is then whichever closes first,
# no poll, sleep or conviction recheck is given time past
# the hard deadline, and a later phase gets only the
# remainder. That ceiling is hard, not a time a reading may
# be begun by: an HTTP probe is clamped to the deadline it
# is handed, but nothing clamps a process-table scan, so a
# scan begun inside the budget can return well past it
# naming a master. Acceptance therefore rechecks the clock
# every reading returned under - a result returning past
# the hard deadline is convicted, however true, and no
# poll or conviction recheck is even begun at or after it.
# Inside the ceiling nothing is shrunk: own progress still
# holds the wait to its cap, and a cap closing before the
# ceiling still earns its recheck inside the remainder.
# Without a hard deadline the wait keeps its own clocks
# alone, the recheck a fresh probe under its own bound, so
# readiness answering exactly at the cap is still seen.
# Returns the
# readiness test's true value, or undef when a clock closes
# over a staging that still does not answer.
sub _await_staging {
    my ( $home, $log, $port, $cli, $before, $bound, $sample_every,
        $ready_test, $hard_deadline ) = @_;
    my $started     = Time::HiRes::time();
    my $cap_seconds = 3 * $bound;
    my $cap_deadline = $started + $cap_seconds;
    if ( defined $hard_deadline && $hard_deadline < $cap_deadline ) {
        $cap_deadline = $hard_deadline;
        $cap_seconds  = $hard_deadline - $started;
        $cap_seconds  = 0 if $cap_seconds < 0;
    }
    return undef if defined $hard_deadline && $started >= $hard_deadline;
    # The one road every poll and every conviction recheck
    # below asks through, so no arm can accept a reading
    # another arm would convict. At the ceiling itself the
    # budget is spent, so nothing new is begun; a reading
    # returning exactly on it spent no more than the budget
    # and stands, one returning past it does not. With no
    # hard deadline this is the readiness test unchanged.
    my $ask = sub {
        my ($deadline) = @_;
        return undef
          if defined $hard_deadline && Time::HiRes::time() >= $hard_deadline;
        my $ready = $ready_test->($deadline);
        return undef
          if defined $hard_deadline && Time::HiRes::time() > $hard_deadline;
        return $ready;
    };
    my $last        = _staging_fingerprint( $home, $log, $port, $cli, $before );
    my $quiet_since = $started;
    my $last_beat   = $started;
    my $poll        = 0;
    while (1) {
        my $ready = $ask->($cap_deadline);
        return $ready if $ready;
        if ( Time::HiRes::time() >= $cap_deadline ) {
            # The conviction recheck never carries the cap
            # deadline: the HTTP road refuses unread at or
            # after the cap, so the expired deadline would
            # refuse the very serve this recheck promises to
            # ask. One fresh probe instead, clamped to the
            # shared hard deadline when the caller set one -
            # inside the budget, never past it - and under
            # its own ten-second bound when none stands.
            $ready = $ask->($hard_deadline);
            return $ready if $ready;
            return undef;
        }
        # No sleep crosses the cap either: the poll interval
        # is clamped to what the clocks have left, so a wait
        # whose remainder is not a whole interval still ends
        # on its deadline, not an interval past it.
        my $sleep  = 0.5;
        my $remain = $cap_deadline - Time::HiRes::time();
        $sleep = $remain if $remain < $sleep;
        Time::HiRes::sleep($sleep) if $sleep > 0;
        $poll++;
        # A heartbeat at least once per bound, never rarer than
        # sixty seconds (issue 479, visiting hostile read),
        # checked on EVERY poll, never only on fingerprint
        # samples: a silent listener holds a status read up to
        # ten seconds, so a fourth-poll check first spoke near
        # 42 seconds against a 30-second bound. The interval
        # is half the owed cadence, so one slow probe cannot
        # push a beat past the bound or the sixty seconds.
        my $beat_now = Time::HiRes::time();
        if ( $beat_now - $last_beat >= ( $bound < 60 ? $bound : 60 ) / 2 ) {
            $last_beat = $beat_now;
            diag( sprintf
                  'issue 479 staging heartbeat: port %d waiting %.0fs of a %ds bound, cap %.0fs',
                $port, $beat_now - $started, $bound, $cap_seconds );
        }
        next if $poll % $sample_every;
        my $fp  = _staging_fingerprint( $home, $log, $port, $cli, $before );
        my $now = Time::HiRes::time();
        # Dead is dead (issue 479, visiting hostile read):
        # the CLI exited and nothing stands on its port, so
        # no neighbour master's liveness may hold the wait to
        # the cap. A background CLI exits only on its staging
        # verdict, and a foreground CLI is the serve itself,
        # so an exited CLI over a clear port has nothing
        # still starting. Readiness is rechecked first.
        if ( process_exited($cli) && !_listener_pids($port) ) {
            $ready = $ask->($hard_deadline);
            return $ready if $ready;
            return undef;
        }
        if ( $fp ne $last ) {
            $last        = $fp;
            $quiet_since = $now;
        }
        my $cap_closed      = $now >= $cap_deadline;
        my $activity_closed = $now - $quiet_since >= $bound;
        next if !$cap_closed && !$activity_closed;
        next if !$cap_closed
          && _staging_liveness( $cli, $before, $home, $port );
        $ready = $ask->($hard_deadline);
        return $ready if $ready;
        return undef;
    }
}

# The HTTP readiness wait for a serve this staging launched:
# _http_status is polled as _await_http polls it, under the
# shared two-clock judgement, the fingerprint sampled every
# fourth poll. Returns 1 when the serve answers, 0 when a
# clock closes over a staging that still does not.
sub _await_serve_ready {
    my ( $home, $log, $port, $cli, $before, $bound, $hard_deadline ) = @_;
    my $ready = _await_staging(
        $home, $log, $port, $cli, $before, $bound, 4,
        sub { _http_status( $port, $_[0] ) ? 1 : undef }, $hard_deadline );
    return $ready ? 1 : 0;
}

# One settle reading for a serve start racing a stop, the
# ready arms the default-port loop and the issue 479 pins
# both call. Left when a new master holds the web port, or
# the CLI has exited with a listener
# surviving on either port - the CLI's exit settles the
# attempt only when nothing of the start survives on
# either port (CodeRabbit finding 4915493076): a worker
# can outlive its master on the web port, and a survivor
# on the realtime port is a leftover of the start all the
# same. Clean when the CLI has exited and both ports
# clear: a neighbour master off both ports is box-wide
# noise and never blocks clean (issue 479, visiting
# hostile read). Unsettled otherwise - a CLI standing
# has settled nothing yet.
sub _serve_settle_state {
    my ( $web_port, $ws_port, $before, $cli ) = @_;
    my $after = _masters();
    my @new = grep { !$before->{$_} } keys %$after;
    my %held = map { ( $_ => 1 ) } _listener_pids($web_port);
    return 'left' if grep { $held{$_} } @new;
    if ( process_exited($cli) ) {
        %held = map { ( $_ => 1 ) } _listener_pids($web_port);
        my %held_ws = map { ( $_ => 1 ) } _listener_pids($ws_port);
        return ( %held || %held_ws ) ? 'left' : 'clean';
    }
    return 'unsettled';
}

# One identification reading: the master this launch can be
# tied to at this moment, or undef while the process-table
# scan and the serve's own state record are still settling.
# The tie rules are the window's own and unchanged by issue
# 479; only the clock that judges the window is shared.
sub _identified_master {
    my ( $home, $port, $cli, $before ) = @_;
    my $after = _masters();
    my @new = grep { !$before->{$_} } keys %$after;
    my %held = map { ( $_ => 1 ) } _listener_pids($port);
    my @own = grep { $held{$_} } @new;
    # The candidate must also be tied to this launch
    # (CodeRabbit finding 4909684058's round, 4910254163):
    # the CLI process itself (the foreground form), its child
    # while it stands, or the master this home's own state
    # record corroborates - the record is written by the
    # serve this CLI launched, into the home only that serve
    # uses, and survives the detached serve's reparenting. A
    # foreign master that binds the port inside the window
    # meets none of the three.
    my $state0 = _web_state($home);
    my @tied = grep {
        my $cand = $_;
        $cand == $cli
          || ( _ppid_of($cand) || 0 ) == $cli
          || ( $state0 && $state0->{pid} && $state0->{port}
            && $state0->{port} == $port
            && $state0->{pid} == $cand )
    } @own;
    return $tied[0] if @tied == 1;
    # The serve's own record: the pid the fixture home's web
    # state names IS the serve's master - the state writer
    # records the master pid itself - and the state is this
    # home's, keyed to its own runtime, with its port the
    # port this serve was started on. Accept the recorded
    # pid itself when it stands among the new masters or
    # holds this port; its parent is not the master, and
    # after the CLI exits that parent can be the init
    # process (CodeRabbit finding 4911214255).
    my $state = _web_state($home);
    if ( $state && $state->{pid} && $state->{port} && $state->{port} == $port ) {
        my $spid = $state->{pid};
        return $spid if grep { $_ == $spid } @new;
        return $spid if $held{$spid} && _alive( $spid, _start_token($spid) );
    }
    return undef;
}

# Issue 479, cover 47: a staging failure names the death.
# Two foreground serves died before listening and the
# console held nothing but the red cell, in every cover to
# date: the serve log and the CLI exit were never read. The
# tail and the exit go to the console through this one
# helper, so the next death is evidence, not a guess.
sub _diag_staging_failure {
    my ( $log, $cli, $tag ) = @_;
    my $exit = 'still standing';
    if ( $cli && process_exited($cli) ) {
        my $status = eval { wait_process($cli) };
        $exit = defined $status ? "exit status $status" : 'exit status unreaped';
    }
    my @lines = split /\n/, _slurp($log);
    @lines = @lines > 20 ? @lines[ -20 .. -1 ] : @lines;
    diag( "serve $tag staging failure: CLI $exit; log tail: "
          . ( @lines ? join( ' | ', @lines ) : '(empty log)' ) );
    return 1;
}

# Issue 479, cover 48: a separate home gets its own
# realtime port. Unconfigured, every companion bound the
# box-wide default 7531 and collided across the cover pool
# - t/05's real serves included. Explicit registry, never
# the singleton, and the port is returned for the caller.
{ my %assigned;
  sub _unique_free_port {
    for ( 1 .. 100 ) { my $p = Local::WebSocketProbe::free_port(); return $p if !$assigned{$p}++; }
    die 'no unassigned free port';
  } }
sub _configure_home_ws {
    my ($home) = @_;
    require Developer::Dashboard::Config;
    require Developer::Dashboard::PathRegistry;
    my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
    my $config = Developer::Dashboard::Config->for_paths($paths);
    my $port   = _unique_free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    return $port;
}

sub _start_serve {
    my ( $home, $port, $workers, $tag, %opts ) = @_;
    # One shared serve deadline, set before anything is
    # scanned or spawned: 180 seconds at most for the HTTP
    # staging and the identification together. The HTTP wait
    # keeps its 120-second cap inside it - never shrunk to
    # meet the sum - its conviction recheck is clamped to
    # the deadline, and identification gets only the
    # remainder, so two phases each honouring their own
    # clocks can no longer spend about 210 between them.
    # Cleanup after a failed identification stands outside
    # this budget; the deadline bounds the staging waits.
    my $deadline = Time::HiRes::time() + 180;
    my $before   = _masters();
    my $log = File::Spec->catfile( $home, 'wscratch', "serve-$tag.log" );
    my @args = ( 'serve', '--host', '127.0.0.1', '--port', $port, '--workers', $workers );
    push @args, '--foreground' if $opts{foreground};
    my $cli = _spawn_cli( $home, $log, @args );
    my $ready =
      _await_serve_ready( $home, $log, $port, $cli, $before, 40, $deadline );
    my $master;
    if ($ready) {
        # Identification polls briefly: the process-table
        # scan and the serve's own state record settle at
        # different moments, and either can lag the HTTP
        # readiness by seconds under load. Another master
        # starting anywhere on the box inside the window
        # must not be adopted as this serve's, and descent
        # from the CLI process cannot settle it - a detached
        # serve is reparented away from its CLI before
        # identification runs. Issue 479: the window is
        # judged by the same two clocks as the HTTP wait, the
        # one shared judgement both phases call - 30 seconds
        # with no activity and no explained liveness, or 90
        # seconds in total, and never past the remainder of
        # the one 180-second serve deadline - sampled every
        # iteration, with the tie rechecked before either
        # clock convicts.
        $master = _await_staging(
            $home, $log, $port, $cli, $before, 30, 1,
            sub { _identified_master( $home, $port, $cli, $before ) },
            $deadline );
        if ( defined $master ) {
            _note_pid($master);
            # The workers too, while the master stands to
            # prove them: they inherit both listeners and
            # outlive the master by seconds on its own
            # ending, reparented, so a worker noted only
            # through its master is unrecognizable exactly
            # when the next cell's port clearing meets it.
            _note_serve_descendants($master);
        }
        else {
            # Identification failed: the serve is stopped
            # again through its own CLI form rather than
            # left standing to answer the next section's
            # readiness on the shared port, and the staging
            # is reported not ready.
            diag("serve $tag: master identification unverifiable inside the two-clock staging judgement");
            _run_form( $home, "$tag-ident-stop", 'stop' );
            $ready = 0;
        }
    }
    _diag_staging_failure( $log, $cli, $tag ) if !$ready;
    return ( $ready, $master, $cli );
}

sub _slurp {
    my ($file) = @_;
    open my $fh, '<', $file or return q{};
    my $text = do { local $/; <$fh> };
    close $fh;
    return $text || q{};
}

sub _web_state {
    my ($home) = @_;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::JSON;
    my $paths = eval { Developer::Dashboard::PathRegistry->new( home => $home ) };
    return undef if !$paths;
    my $file = File::Spec->catfile( $paths->state_root, 'web.json' );
    open my $fh, '<', $file or return undef;
    my $text = do { local $/; <$fh> };
    close $fh;
    my $state = eval { Developer::Dashboard::JSON::json_decode( $text || q{} ) };
    return ( $state && ref $state eq 'HASH' ) ? $state : undef;
}

# _record_own_serve($home, $pid, $port)
# Issue 479: the record a real serve's spawner writes for
# its own generation - pid, endpoint, kind, runtime/home
# scope and the live start token read now - plus its
# pidfile. A fixture standing under a title alone is a
# neighbour until this proof stands beside it.
# Input: fixture home, live pid, port. Output: true when a
# token could be read and recorded.
sub _record_own_serve {
    my ( $home, $pid, $port ) = @_;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    make_path( $paths->state_root );
    my $rm = bless { paths => $paths, files => $files },
      'Developer::Dashboard::RuntimeManager';
    my %identity = $rm->_record_identity_fields( $pid, 'serve' );
    return 0 if !defined $identity{startticks} && !defined $identity{starttime};
    $files->write( 'web_pid', "$pid\n" );
    $rm->_write_web_state( {
        pid => $pid + 0, port => $port + 0, host => '127.0.0.1',
        status => 'running', %identity } );
    return 1;
}

# A root's descendants as pid to start token, each token
# captured in the census read that proved its parentage,
# never a bare pid a caller re-reads a generation for
# afterwards (issue 479: that gap noted a recycled pid
# under its replacement's token, and END then KILLed the
# replacement). The walk carries generations, not
# numbers: a parent is expanded only where the token the
# census bound for it still stands before its children
# scan and again after it, since the scan is many table
# reads and a parent that exited and was recycled inside
# it would otherwise lend the replacement's children to
# this tree. The root's token is read as the census
# opens and held to the same before-and-after rule. A
# tokenless row, a root already gone, and a scan whose
# parent generation did not stand through it admit
# nobody - a leftover is visible, a stranger killed is
# gone. Input: root pid. Output: pid-to-token hash
# reference.
sub _descendants_of {
    my ($root) = @_;
    my $root_token = $root ? _start_token($root) : undef;
    return {} if !defined $root_token;
    my %seen;
    my @queue = ( [ $root, $root_token ] );
    while (@queue) {
        my ( $p, $token ) = @{ shift @queue };
        my $before = _start_token($p);
        next if !defined $before || $before ne $token;
        my @kids = _children_census_of($p);
        my $after = _start_token($p);
        next if !defined $after || $after ne $token;
        for my $kid (@kids) {
            next if !defined $kid->[1] || exists $seen{ $kid->[0] };
            $seen{ $kid->[0] } = $kid->[1];
            push @queue, $kid;
        }
    }
    return \%seen;
}

sub _census_pairs {
    my ( $home, $case ) = @_;
    my $file = File::Spec->catfile( $home, 'census', "$case.txt" );
    my @pairs;
    if ( open my $fh, '<', $file ) {
        while ( my $line = <$fh> ) {
            if ( $line =~ /^(\S+) (\d+)\s*$/ ) {
                push @pairs, _pair( $2, "$case:$1" );
            }
        }
        close $fh;
    }
    return \@pairs;
}

sub _await_census {
    my ( $home, $case, $want, $bound ) = @_;
    my $deadline = time() + ( $bound || 30 );
    while ( time() < $deadline ) {
        _heartbeat( '_await_census', $deadline - ( $bound || 30 ),
            $bound || 30 );
        my $pairs = _census_pairs( $home, $case );
        return $pairs if @$pairs >= $want;
        Time::HiRes::sleep(0.25);
    }
    return _census_pairs( $home, $case );
}

# The census's pid list without the pair registration:
# _census_pairs registers every row it reads into the
# file's known-pairs registry, which the port clearing
# and the cleanup treat as fixture-owned - a baseline
# snapshot must not register pairs it does not judge
# (CodeRabbit finding 4915495155).
sub _census_pids {
    my ( $home, $case ) = @_;
    my $file = File::Spec->catfile( $home, 'census', "$case.txt" );
    my @pids;
    if ( open my $fh, '<', $file ) {
        while ( my $line = <$fh> ) {
            push @pids, $2 if $line =~ /^(\S+) (\d+)\s*$/;
        }
        close $fh;
    }
    return \@pids;
}

sub _drive_ajax {
    my ( $home, $port, $file, $query, $case, $want, $census_bound, $record_bound ) = @_;
    $census_bound = 60 if !defined $census_bound;
    $record_bound = 10 if !defined $record_bound;
    # The handlers write to one census file per case for
    # the whole run, so a drive reads only the pids that
    # are new since its own snapshot: pairs from an earlier
    # section are dead or another section's, and judging
    # them would judge the wrong set. The snapshot reads
    # pids only, through _census_pids: registering the
    # baseline's rows as known pairs would hand the port
    # clearing and the cleanup pairs this drive never
    # staged.
    my $prior = _census_pids( $home, $case );
    my %seen = map { $_ => 1 } @$prior;
    my $out = File::Spec->catfile( $home, 'wscratch', "ajax-$case.out" );
    my $log = File::Spec->catfile( $home, 'wscratch', "ajax-$case.log" );
    my $url = "http://127.0.0.1:$port/ajax/$file" . ( $query ? "?$query" : q{} );
    # The bounded record wait (CodeRabbit finding
    # 4915495237): a worker can write its census before
    # the spawning parent publishes the spawn record,
    # and a cell that proceeds from the census to a stop
    # or a kill can act before the record stands. The
    # records standing at entry are snapshotted here and
    # the drive returns only once a new record stands,
    # or the bound runs out - the wait removes the race;
    # the downstream judgements judge the outcomes.
    require Developer::Dashboard::PathRegistry;
    my $rdir = File::Spec->catdir(
        Developer::Dashboard::PathRegistry->new( home => $home )->state_root,
        'ajax-spawns' );
    my %rbefore = map { $_ => 1 } glob("$rdir/*.record");
    my $pid = _spawn_self( $home, $log,
        DD1123_CHILD => 'httpdrive', DD1123_URL => $url, DD1123_OUT => $out );
    my $pairs    = [];
    my $deadline = time() + $census_bound;
    while ( time() < $deadline ) {
        _heartbeat( '_drive_ajax census', $deadline - $census_bound,
            $census_bound );
        my $all = _census_pairs( $home, $case );
        $pairs = [ grep { !$seen{ $_->[0] } } @$all ];
        last if @$pairs >= $want;
        Time::HiRes::sleep(0.25);
    }
    my $rdeadline = time() + $record_bound;
    while ( time() < $rdeadline ) {
        _heartbeat( '_drive_ajax record', $rdeadline - $record_bound,
            $record_bound );
        my @rnow = grep { !$rbefore{$_} } glob("$rdir/*.record");
        last if @rnow;
        Time::HiRes::sleep(0.25);
    }
    return ( $pid, $pairs );
}

sub _ws_pairs {
    my ( $file, $case ) = @_;
    my @pairs;
    if ( open my $fh, '<', $file ) {
        while ( my $line = <$fh> ) {
            if ( $line =~ /^family (\d+) (\d+)/ ) {
                push @pairs, _pair( $1, "$case:P" ), _pair( $2, "$case:C" );
            }
        }
        close $fh;
    }
    return \@pairs;
}

sub _drive_ws {
    my ( $home, $wsport, $identity, $case, $user, $tag, $bound ) = @_;
    $bound = 150 if !defined $bound;
    # The driver's census file is named for the section as
    # well as the case, so one section's family lines can
    # never satisfy another section's staging.
    my $name   = $tag ? "$tag-$case" : $case;
    my $census = File::Spec->catfile( $home, 'wscratch', "ws-$name.txt" );
    my $log    = File::Spec->catfile( $home, 'wscratch', "ws-$name.log" );
    my $pid    = _spawn_self(
        $home, $log,
        DD1123_CHILD    => 'wsdrive',
        DD1123_HOME     => $home,
        DD1123_PORT     => $wsport,
        DD1123_IDENTITY => $identity,
        DD1123_CENSUS   => $census,
        DD1123_USER     => $user || 'ws-helper',
        DD1123_HOLD     => 900,
    );
    my $deadline = time() + $bound;
    my $pairs    = [];
    while ( time() < $deadline ) {
        _heartbeat( '_drive_ws', $deadline - $bound, $bound );
        $pairs = _ws_pairs( $census, $case );
        last if @$pairs >= 2;
        Time::HiRes::sleep(0.25);
    }
    return ( $pid, $pairs, $census );
}

sub _stop_quietly {
    my ($home) = @_;
    _run_form( $home, 'cleanup', 'stop' );
    return 1;
}

# The companion warm-up: a throwaway status subscription
# driven until its first frame lands, so every section
# stages against a companion that is already streaming -
# the condition the census staged under. The serve's own
# readiness is its web port; the companion binds its port
# after that, and under load the gap runs to minutes, so
# the driver retries its handshake from inside and the
# warm-up waits for the one driver's first frame.
my $warmup_seq = 0;

sub _await_companion {
    my ( $home, $wsport ) = @_;
    # Every warm-up invocation gets its own census path:
    # a shared one lets a later warm-up read the previous
    # driver's first-frame line as its own readiness and
    # kill the new driver before it has even connected.
    $warmup_seq++;
    my $census = File::Spec->catfile( $home, 'wscratch', "ws-warmup-$warmup_seq.txt" );
    my $log    = File::Spec->catfile( $home, 'wscratch', "ws-warmup-$warmup_seq.log" );
    my $pid    = _spawn_self(
        $home, $log,
        DD1123_CHILD    => 'wsdrive',
        DD1123_HOME     => $home,
        DD1123_PORT     => $wsport,
        DD1123_IDENTITY => 'ws:cmd@d2.ws.status',
        DD1123_CENSUS   => $census,
        DD1123_USER     => 'warmup',
        DD1123_HOLD     => 900,
    );
    # The wait is bounded and it speaks while it waits.
    # The proof harness kills a file after 180 seconds
    # without output, and the companion's start can lag
    # minutes behind the serve's staging (the driver's own
    # handshake retry runs to 280 seconds for exactly that
    # reason), so a silent wait of any length near the lag
    # either trips the harness on a healthy run or fails
    # the premise on a slow one - proof 664 hung the first
    # way, and this file's first cured run failed the
    # second way at a flat 120 seconds. The shape that
    # holds both: the poll runs in slices under a 240
    # second bound (inside the driver's retry horizon, so
    # the driver is still trying when the wait gives up),
    # and each slice prints a heartbeat, so the harness
    # sees a live file making a live wait, never silence.
    my $frame;
    my $waited = 0;
    while ( $waited < 240 ) {
        $frame = _await_frame1( $census, 20 );
        last if defined $frame;
        $waited += 20;
        diag("warm-up: the status frame has not arrived after $waited seconds; the driver is still retrying")
          if $waited < 240;
    }
    eval { kill 'KILL', $pid };
    if ( !defined $frame ) {
        # The driver's log is the evidence for why no
        # frame arrived: it is named and carried into the
        # failure output, so the stall reports itself
        # instead of repeating as a hang.
        diag("the warm-up driver produced no frame within the bound; its log stands at $log");
        if ( open my $lfh, '<', $log ) {
            my @lines = <$lfh>;
            close $lfh;
            diag("warm-up driver log line: $_") for @lines;
        }
        else {
            diag("the warm-up driver log could not be read: $!");
        }
    }
    return defined $frame ? 1 : 0;
}

sub _kill_pairs {
    my ($pairs) = @_;
    for my $p (@$pairs) {
        kill 'KILL', $p->[0] if _alive( $p->[0], $p->[1] );
    }
    return 1;
}

# ----------------------------------------------------------------
# The form sections: the full standing set against one serve,
# judged after one form, exactly as the census staged it.
# ----------------------------------------------------------------

my @AJAX_SET = (
    [ 'tree.pl',          q{}, 'tree',          3 ],
    [ 'leaf.pl',          q{}, 'leaf',          1 ],
    [ 'two.pl',           q{}, 'two',           2 ],
    [ 'deep.pl',          q{}, 'deep',          6 ],
    [ 'wide.pl',          q{}, 'wide',          9 ],
    [ 'stubborn-root.pl', q{}, 'stubborn-root', 2 ],
    [ 'stubborn-child.pl', q{}, 'stubborn-child', 2 ],
    [ 'escapee.pl',       q{}, 'escapee',       3 ],
    [ 'daemon.pl',        q{}, 'daemon',        2 ],
    [ 'orphan.pl',        q{}, 'orphan',        2 ],
    [ 'detached.pl',      q{}, 'detached',      1 ],
    [ 'slowterm.pl',      q{}, 'slowterm',      2 ],
);

sub _form_section {
    my (%a) = @_;
    my ( $home, $port, $wsport ) = @a{ 'home', 'port', 'wsport' };
    my $tag = $a{tag};
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 14, $tag );
    ok( $ready, "$tag: the serve starts" );
    return if !$ready;
    ok( _await_companion( $home, $wsport ),
        "$tag: the companion answered the warm-up subscription" );
    my @workers = $master ? _children_of($master) : ();
    my $serve_pairs = [
        ( $master ? _pair( $master, "$tag:master" ) : () ),
        map { _pair( $_, "$tag:worker" ) } @workers
    ];
    my $collector_pairs = [ map { _pair( $_, "$tag:collector" ) } _collectors($home) ];

    if ( $a{pre} ) { $a{pre}->( $home, $port, $wsport, $master ); }

    my %case_pairs;
    my @drivers;
    for my $row (@AJAX_SET) {
        my ( $file, $query, $case, $want ) = @$row;
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, $file, $query, $case, $want );
        push @drivers, $dpid;
        $case_pairs{$case} = $pairs;
        ok( @$pairs >= $want, "$tag: the $case Ajax set is staged" )
          or diag( "staged " . scalar(@$pairs) . " of $want pids for $case" );
    }
    {
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'single.pl',
            "singleton=cs-$tag", 'single', 3 );
        push @drivers, $dpid;
        $case_pairs{single} = $pairs;
        ok( @$pairs >= 3, "$tag: the singleton Ajax set is staged" );
    }
    my %ws_case;
    for my $spec ( [ 'wsk1', 'fam1', 'u1' ], [ 'wsk3', 'prod3', 'u3' ], [ 'wsk4', 'prod4', 'u4' ] ) {
        my ( $skill, $case, $user ) = @$spec;
        my ( $dpid, $pairs ) = _drive_ws( $home, $wsport, "ws:cmd\@$skill.parent", $case, $user, $tag );
        push @drivers, $dpid;
        $ws_case{$case} = $pairs;
        ok( @$pairs >= 2, "$tag: the $case producer family is staged" );
    }
    {
        my ( $d1, $pairs, $census ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk2.parent', 'shared', 'u2a', $tag );
        my ( $d2, $pairs2 ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk2.parent', 'shared2', 'u2b', $tag );
        push @drivers, $d1, $d2;
        $ws_case{shared} = $pairs;
        ok( @$pairs >= 2, "$tag: the shared producer family is staged" );
        # The second subscription is the cell's premise,
        # not a bystander: both drivers must report the
        # SAME producer family before the form judges it,
        # or a refused or separately-spawned second
        # subscription would pass unseen.
        my ($root1) = map { $_->[0] } grep { $_->[2] =~ /:P$/ } @$pairs;
        my ($root2) = map { $_->[0] } grep { $_->[2] =~ /:P$/ } @$pairs2;
        ok( defined $root1 && defined $root2 && $root1 == $root2,
            "$tag: both subscriptions report the same producer family" );
    }
    {
        my ( $dpid, $pairs ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk5.parent', 'gen5', 'u5', $tag );
        push @drivers, $dpid;
        my @all = @$pairs;
        if ( @$pairs >= 2 ) {
            my @gc;
            my $dl = time() + 15;
            while ( time() < $dl ) {
                _heartbeat( 'inline $dl wait', $dl - 15, 15 );
                @gc = _children_of( $pairs->[1][0] );
                last if @gc;
                Time::HiRes::sleep(0.25);
            }
            push @all, map { _pair( $_, 'gen5:G' ) } @gc;
        }
        $ws_case{gen5} = \@all;
        ok( @all >= 3, "$tag: the three-generation producer family is staged" );
    }

    my $fresh_pairs;
    if ( $a{fresh} ) {
        my $before = _census_pairs( $home, 'leaf' );
        my %seen = map { $_->[0] => 1 } @$before;
        _drive_ajax( $home, $port, 'leaf.pl', q{}, 'leaf', 1 );
        Time::HiRes::sleep(1);
        my $after = _census_pairs( $home, 'leaf' );
        $fresh_pairs = [ grep { !$seen{ $_->[0] } } @$after ];
        ok( @$fresh_pairs >= 1, "$tag: a fresh leaf is staged by the drive" );
    }

    my $extra = $a{extra} ? $a{extra}->( $home, $port, $wsport ) : undef;

    _judge_alive( "$tag: the collector loops stand before $a{label}", $collector_pairs );
    _run_form( $home, $tag, @{ $a{args} } );
    if ( $a{restart} ) {
        my $back = _await_http( $port, 60 );
        ok( $back, "$tag: the restarted serve answers" );
    }

    my @all_dead = (
        ( map { @{ $case_pairs{$_} } } keys %case_pairs ),
        ( map { @{ $ws_case{$_} } } keys %ws_case ),
        @{ $fresh_pairs || [] },
    );
    _wait_dead( \@all_dead, 10 );
    for my $case ( sort keys %case_pairs ) {
        _judge_dead( "$tag: the $case Ajax set is terminated by $a{label}",
            $case_pairs{$case}, 0 );
    }
    for my $case ( sort keys %ws_case ) {
        _judge_dead( "$tag: the $case producer family is terminated by $a{label}",
            $ws_case{$case}, 0 );
    }
    if ($fresh_pairs) {
        _judge_dead( "$tag: a one-second-old Ajax process is terminated by $a{label}",
            $fresh_pairs, 0 );
    }
    _judge_dead( "$tag: the serve's own processes are terminated by $a{label}",
        $serve_pairs, 10 );
    if ( $a{web} ) {
        _judge_alive( "$tag: the collectors stand untouched by $a{label}", $collector_pairs );
    }
    else {
        _judge_dead( "$tag: the collector loops are terminated by $a{label}",
            $collector_pairs, 10 );
    }
    if ($extra) { $extra->(); }
    if ( $a{post} ) { $a{post}->( $home, $port, $wsport ); }

    for my $dpid (@drivers) { eval { kill 'KILL', $dpid }; }
    _kill_pairs( \@all_dead );
    _kill_pairs($serve_pairs) if !$a{restart};
    _stop_quietly($home) if _http_status($port);
    return 1;
}

# ----------------------------------------------------------------
# Main body
# ----------------------------------------------------------------

$WSK_BODY{wsk6} = $WSK_TICKS;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
_write_fixtures($home);
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port   = _unique_free_port();
my $wsport = _unique_free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $wsport } );

sub _descendants {
    my ($root) = @_;
    my %seen;
    my @queue = ($root);
    while (@queue) {
        my $p = shift @queue;
        next if $seen{$p}++;
        push @queue, _children_of($p);
    }
    delete $seen{$root};
    return \%seen;
}

my $raw_seq = 0;

sub _spawn_ws_raw {
    my ( $h, $wp, $identity, $case, $user ) = @_;
    # Per-invocation census paths, as in _await_companion:
    # a case name repeats across sections, and a later
    # driver must never be judged on an earlier one's
    # lines.
    $raw_seq++;
    my $census = File::Spec->catfile( $h, 'wscratch', "ws-$case-$raw_seq.txt" );
    my $log    = File::Spec->catfile( $h, 'wscratch', "ws-$case-$raw_seq.log" );
    my $pid    = _spawn_self(
        $h, $log,
        DD1123_CHILD    => 'wsdrive',
        DD1123_HOME     => $h,
        DD1123_PORT     => $wp,
        DD1123_IDENTITY => $identity,
        DD1123_CENSUS   => $census,
        DD1123_USER     => $user,
        DD1123_HOLD     => 900,
    );
    return ( $pid, $census );
}

sub _await_frame1 {
    my ( $census, $bound ) = @_;
    my $deadline = time() + ( $bound || 40 );
    while ( time() < $deadline ) {
        _heartbeat( '_await_frame1', $deadline - ( $bound || 40 ),
            $bound || 40 );
        if ( open my $fh, '<', $census ) {
            while ( my $line = <$fh> ) {
                if ( $line =~ /^frame1: (.*)$/ ) { close $fh; return $1; }
            }
            close $fh;
        }
        Time::HiRes::sleep(0.25);
    }
    return undef;
}

# ----------------------------------------------------------------
# Issue 732 pins begin. Heartbeats in every long silent wait.
# Michael's option 1 (20 Dec 2026): heartbeats plus one
# dedicated-leg whole run in 6.59 before build 34 - no split,
# no parallel staging, no scale cut. The census found the
# silence wider than the ticket's two helpers: TIME_WAIT pairs
# at 180s exactly, a 120s settle, stacked websocket drives at
# 300s, census/http/frame/driver/window waits and inline
# sleeps. The confirmed shape these pins judge:
#   _heartbeat_seconds() - 20 default; DD1123_HEARTBEAT_SECONDS
#     honoured only when a plain number in (0,60], anything
#     else (invalid, zero, negative, huge, empty) answers 20,
#     so the override can never silence the file.
#   _heartbeat($label,$started,$bound) - ONE file-global clock,
#     never reset per wait, so stacked waits each just under
#     the interval still beat; diag only, in the shape
#     "issue 732 heartbeat: <label> waiting <n>s of a <n>s
#     bound at <epoch>", labels naming their helper.
#   _heartbeat_sleep($seconds,$label) - inline sleeps sliced
#     (no slice past 0.25s) through the same clock.
#   Bound parameters on _drive_ws (7th $bound, written
#     $bound = 150 if !defined $bound) and _drive_ajax
#     (7th/8th $census_bound/$record_bound, likewise 60/10),
#     ajax phases labelled '_drive_ajax census' and
#     '_drive_ajax record'; every default, judgement, poll
#     deadline, scale seat and return byte-unchanged. Every
#     parent poll loop calls _heartbeat in its body (the
#     global clock diags only when due); _await_staging keeps
#     its own 479 beat.
# Beats are diag only: no bound, scale or premise moves.
# DD1123_HEARTBEAT_PINS_ONLY=1 is a direct-run section aid
# only: it refuses under prove/harness, never a whole.
{
    my $hb_capture = sub {
        my ($code) = @_;
        my $buf = q{};
        open my $fh, '>', \$buf or die $!;
        my $b   = Test::More->builder;
        my $old = $b->failure_output;
        $b->failure_output($fh);
        my @r;
        my $lived = eval { @r = $code->(); 1 };
        my $err   = $lived ? q{} : ( $@ || 'died' );
        $b->failure_output($old);
        close $fh;
        return ( $buf, \@r, $err );
    };
    my $hb_beats = sub {
        my ( $buf, $label ) = @_;
        my @beats;
        while ( $buf =~ /issue 732 heartbeat: (\S.*?) waiting ([\d.]+)s of a ([\d.]+)s bound at (\d+(?:\.\d+)?)/g ) {
            push @beats, [ $1, $2, $3, $4 ] if index( $1, $label ) >= 0;
        }
        return @beats;
    };

    # Interval: default and every silencing spelling.
    {
        my @cases = (
            [ undef, 20 ], [ q{}, 20 ], [ '0', 20 ], [ '-5', 20 ],
            [ 'abc', 20 ], [ '9999', 20 ], [ '61', 20 ],
            [ '0.4', 0.4 ], [ '20', 20 ], [ '60', 60 ],
        );
        my @bad;
        for my $c (@cases) {
            local %ENV = %ENV;
            if ( defined $c->[0] ) { $ENV{DD1123_HEARTBEAT_SECONDS} = $c->[0] }
            else                   { delete $ENV{DD1123_HEARTBEAT_SECONDS} }
            my $got = eval { _heartbeat_seconds() };
            push @bad, ( defined $c->[0] ? $c->[0] : 'absent' ) . '=>'
              . ( defined $got ? $got : 'undef/died' )
              if !defined $got || $got != $c->[1];
        }
        ok( !@bad,
            '732: heartbeat interval 20 by default and for every invalid, zero, negative or huge override, plain (0,60] honoured' )
          or diag( 'bad intervals: ' . join( ', ', @bad ) );
    }

    local $ENV{DD1123_HEARTBEAT_SECONDS} = '0.4';
    make_path( File::Spec->catdir( $home, 'wscratch' ) );
    make_path( File::Spec->catdir( $home, 'census' ) );
    my $hb_sleeper = spawn( [ $PERL, '-e', 'sleep 120;' ], {} );
    _note_pid($hb_sleeper);
    my $hb_pair = _pair( $hb_sleeper, '732:sleeper' );
    ok( _alive( $hb_pair->[0], $hb_pair->[1] ),
        '732 premise: the standing sleeper the exit and dead waits judge is alive' );

    # Cadence whole on _await_exit: first beat promptly, gaps
    # inside interval plus poll plus margin, return unchanged.
    {
        my $t0 = Time::HiRes::time();
        my ( $buf, $r, $err ) = $hb_capture->( sub { _await_exit( $hb_sleeper, 4 ) } );
        my @b = $hb_beats->( $buf, '_await_exit' );
        my $gaps_ok = @b >= 4;
        $gaps_ok = 0 if @b && $b[0][3] - $t0 > 2.0;
        for my $i ( 1 .. $#b ) { $gaps_ok = 0 if $b[$i][3] - $b[ $i - 1 ][3] > 2.5 }
        ok( !$err && $r->[0] == 0 && $gaps_ok
              && ( grep { $_->[2] == 4 } @b ) == @b,
            '732: _await_exit beats on the global clock with label, elapsed, bound and timestamp, first beat prompt, return 0 unchanged' )
          or diag("err=$err beats=" . scalar(@b) . " buf=$buf");
        my $gone = spawn( [ $PERL, '-e', 'exit 0;' ], {} );
        my ( $b2, $r2 ) = $hb_capture->( sub { _await_exit( $gone, 10 ) } );
        ok( $r2->[0] == 1, '732 control: an exited pid still answers 1 at once' );
    }

    # Every other helper road, small bounds, returns unchanged.
    my $hb_dead_port = _unique_free_port();
    my @hb_roads = (
        [ '_wait_dead',    sub { _wait_dead( [$hb_pair], 3 ); return 'returned' }, 'returned' ],
        [ '_await_http',   sub { _await_http( $hb_dead_port, 3 ) },                  0 ],
        [ '_await_census', sub { my $p = _await_census( $home, 'hb732none', 1, 3 ); return scalar @$p }, 0 ],
        [ '_await_frame1', sub { my $f = _await_frame1( File::Spec->catfile( $home, 'wscratch', 'hb732-none.txt' ), 3 ); return defined $f ? $f : 'undef' }, 'undef' ],
    );
    for my $road (@hb_roads) {
        my ( $buf, $r, $err ) = $hb_capture->( $road->[1] );
        my @b = $hb_beats->( $buf, $road->[0] );
        ok( !$err && defined $r->[0] && $r->[0] eq $road->[2] && @b >= 2
              && ( grep { $_->[2] == 3 && $_->[1] >= 0 && $_->[1] <= 6 } @b ) == @b,
            "732: $road->[0] beats through a silent wait and answers unchanged" )
          or diag("err=$err beats=" . scalar(@b) . " buf=$buf");
    }

    # TIME_WAIT for real: the client closes first, so its own
    # local port stands in TIME_WAIT in /proc/net/tcp.
    {
        require IO::Socket::INET;
        my $srv = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp', Listen => 5 );
        my $local = _unique_free_port();
        my $cli   = $srv && IO::Socket::INET->new(
            PeerHost => '127.0.0.1', PeerPort => $srv->sockport,
            LocalAddr => '127.0.0.1', LocalPort => $local, Proto => 'tcp' );
        my $acc = $cli && $srv->accept;
        close $cli if $cli;
        Time::HiRes::sleep(0.3);
        close $acc if $acc;
        close $srv if $srv;
        Time::HiRes::sleep(0.3);
        my $waiting = 0;
        for my $table ( '/proc/net/tcp', '/proc/net/tcp6' ) {
            open my $fh, '<', $table or next;
            while ( my $line = <$fh> ) {
                my @f = split ' ', $line;
                next if @f < 4 || $f[3] ne '06';
                my ($p) = $f[1] =~ /:([0-9A-Fa-f]+)$/;
                $waiting = 1 if defined $p && hex($p) == $local;
            }
            close $fh;
        }
        ok( $waiting, '732 premise: a real TIME_WAIT stands on the staged port' );
        my ( $buf, $r, $err ) =
          $hb_capture->( sub { _await_port_timewait_clear( $local, 3 ) } );
        my @b = $hb_beats->( $buf, '_await_port_timewait_clear' );
        ok( !$err && $r->[0] == 0 && @b >= 2,
            '732: _await_port_timewait_clear beats (the 180s stacked pairs) and answers 0 unchanged' )
          or diag("err=$err beats=" . scalar(@b) . " buf=$buf");
        ok( _await_port_timewait_clear( _unique_free_port(), 3 ) == 1,
            '732 control: a free port still clears at once' );
    }

    # Foreign holder: waited out, never signalled, beating.
    {
        my $fp    = _unique_free_port();
        my $ready = File::Spec->catfile( $home, 'wscratch', 'hb732-ear.ready' );
        my $ear   = spawn(
            [ $PERL, '-MIO::Socket::INET', '-e',
              'my $s=IO::Socket::INET->new(LocalAddr=>q{127.0.0.1},LocalPort=>$ARGV[0],Proto=>q{tcp},Listen=>5) or exit 3;'
              . 'open my $f,q{>},$ARGV[1]; print {$f} q{r}; close $f; sleep 60;',
              $fp, $ready ], {} );
        my $dl = time() + 15;
        Time::HiRes::sleep(0.1) while time() < $dl && !-e $ready;
        ok( -e $ready && _listener_pids($fp),
            '732 premise: the foreign listener stands before the clearing wait' );
        my ( $buf, $r, $err ) =
          $hb_capture->( sub { _clear_port_holders( $fp, _unique_free_port(), 3 ) } );
        my @b = $hb_beats->( $buf, '_clear_port_holders' );
        ok( !$err && $r->[0] == 0 && @b >= 2 && _listener_pids($fp),
            '732: _clear_port_holders beats, answers 0, foreign holder unsignalled' )
          or diag("err=$err beats=" . scalar(@b) . " buf=$buf");
        kill 'KILL', $ear;
    }

    # The drives, bound parameters small. The alarm keeps a
    # branch without the parameters red in seconds, never a
    # 150s hang: it is the pin's guard, not the product bound.
    {
        my $known_before = scalar @known_pairs;
        my ( $buf, $r, $err ) = $hb_capture->(
            sub {
                local $SIG{ALRM} = sub { die "732 alarm\n" };
                alarm 10;
                my @out = _drive_ws( $home, _unique_free_port(),
                    'ws:cmd@d2.ws.status', 'hb732ws', 'hb732', 'hb732', 3 );
                alarm 0;
                return @out;
            } );
        alarm 0;
        my @b = $hb_beats->( $buf, '_drive_ws' );
        ok( !$err && $r->[1] && !@{ $r->[1] } && @b >= 2,
            '732: _drive_ws takes a bound, beats through it, empty pairs unchanged' )
          or diag("err=$err beats=" . scalar(@b) . " buf=$buf");
        kill 'KILL', $r->[0] if $r->[0];
        kill 'KILL', $_->[0] for @known_pairs[ $known_before .. $#known_pairs ];
    }
    {
        my $known_before = scalar @known_pairs;
        my ( $buf, $r, $err ) = $hb_capture->(
            sub {
                local $SIG{ALRM} = sub { die "732 alarm\n" };
                alarm 12;
                my @out = _drive_ajax( $home, _unique_free_port(),
                    'tree.pl', q{}, 'hb732ajax', 1, 3, 2 );
                alarm 0;
                return @out;
            } );
        alarm 0;
        my @c = $hb_beats->( $buf, '_drive_ajax census' );
        my @w = $hb_beats->( $buf, '_drive_ajax record' );
        ok( !$err && $r->[1] && !@{ $r->[1] } && @c >= 2 && @w >= 2
              && ( grep { $_->[2] == 3 } @c ) == @c
              && ( grep { $_->[2] == 2 } @w ) == @w
              && $w[0][3] >= $c[-1][3],
            '732: _drive_ajax beats each phase separately, census bound 3 then record bound 2, empty pairs unchanged' )
          or diag("err=$err census=" . scalar(@c) . " record=" . scalar(@w) . " buf=$buf");
        kill 'KILL', $_->[0] for @known_pairs[ $known_before .. $#known_pairs ];
    }

    # One global clock: three sleeps each just under the
    # interval. A per-wait reset beats never; the global
    # clock beats at least twice across the stack.
    {
        local $ENV{DD1123_HEARTBEAT_SECONDS} = '0.8';
        my $t0 = Time::HiRes::time();
        my ( $buf, $r, $err ) = $hb_capture->(
            sub {
                _heartbeat_sleep( 0.6, '732 stack one' );
                _heartbeat_sleep( 0.6, '732 stack two' );
                _heartbeat_sleep( 0.6, '732 stack three' );
                return 1;
            } );
        my $took = Time::HiRes::time() - $t0;
        my @b = $hb_beats->( $buf, '732 stack' );
        ok( !$err && @b >= 2 && $took >= 1.7 && $took < 4,
            '732: stacked sub-interval waits still beat - one file-global clock, sleep length honoured' )
          or diag("err=$err beats=" . scalar(@b) . " took=$took buf=$buf");
    }
    kill 'KILL', $hb_sleeper;

    # Source guard (Marta attack): comments and quoted
    # child programs stripped, loop bodies extracted by
    # brace balance, and the beat judged INSIDE the body -
    # a beat in a comment, before the loop or after it
    # reds. Every parent while/until/for loop that sleeps
    # or reads time() must beat in its body, every deadline
    # of 10s or more (any variable name, literal or variable
    # bound) must reach a beating loop or a beating helper,
    # no sleep of 6s or more or of a variable outside
    # _heartbeat_sleep/_await_staging, no modifier sleep
    # loop. Short for-loops whose literal count times
    # literal sleep is under 10s are the one exemption.
    # Honest limit, named: this is a brace/comment/string
    # lexer, not a Perl parser - a wait spelled through
    # eval, a computed sub name or select() as sleep would
    # escape it; no such road stands in the file today and
    # hostile diff review owns that class.
    my $hb_strip = sub {
        my ($src) = @_;
        my @lines;
        my $tag;
        for my $line ( split /\n/, $src ) {
            if ( defined $tag ) { $tag = undef if $line =~ /^\Q$tag\E\s*$/; push @lines, q{}; next }
            if ( $line =~ /<<'(\w+)'/ ) { $tag = $1 }
            $line =~ s/^\s*#.*$//;
            # A comment may sit tight after ; { } as well as
            # after space ({#_heartbeat(1) escaped a spaced
            # strip); $#array and q#..# are not comments,
            # the hash there follows $ or q, never a seat here.
            $line =~ s/(^|[;{}]|\s)#.*$/$1/;
            $line =~ s/\bq[qw]?\{[^{}]*\}//g;
            $line =~ s/\bq[qw]?\([^()]*\)//g;
            $line =~ s/\bq[qw]?\[[^\[\]]*\]//g;
            $line =~ s/\bq[qw]?<[^<>]*>//g;
            $line =~ s/\bq[qw]?([^\w\s{(\[<]).*?\1//g;
            $line =~ s/'(?:\\.|[^'\\])*'//g;
            $line =~ s/"(?:\\.|[^"\\])*"//g;
            push @lines, $line;
        }
        return join "\n", @lines;
    };
    my $hb_guard = sub {
        my ($src) = @_;
        my $t = $hb_strip->($src);
        $t =~ s/^sub (?:_heartbeat\w*|_await_staging) \{.*?^\}//gms;
        my @loops;
        while ( $t =~ /\b(?:while|until|for|foreach)\b\s*(?:my\s+\$\w+\s*)?(?:\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\))?\s*\{/g ) {
            my ( $start, $head, $brace ) = ( $-[0], $&, pos($t) - 1 );
            my $depth = 0;
            my $end   = length $t;
            for my $i ( $brace .. length($t) - 1 ) {
                my $c = substr( $t, $i, 1 );
                $depth++ if $c eq '{';
                $depth-- if $c eq '}';
                if ( $depth == 0 ) { $end = $i; last }
            }
            push @loops, [ $start, $head, substr( $t, $brace, $end - $brace + 1 ) ];
            pos($t) = $brace + 1;
        }
        # do { ... } while (...) is an ordinary loop whose
        # body precedes its head; a plain do block is not.
        while ( $t =~ /\bdo\s*\{/g ) {
            my ( $start, $brace ) = ( $-[0], pos($t) - 1 );
            my $depth = 0;
            my $end   = length $t;
            for my $i ( $brace .. length($t) - 1 ) {
                my $c = substr( $t, $i, 1 );
                $depth++ if $c eq '{';
                $depth-- if $c eq '}';
                if ( $depth == 0 ) { $end = $i; last }
            }
            my $after = substr( $t, $end + 1 );
            if ( $after =~ /\A\s*((?:while|until)\b\s*\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\))/ ) {
                push @loops, [ $start, "do $1", substr( $t, $brace, $end - $brace + 1 ) ];
            }
            pos($t) = $brace + 1;
        }
        my @bad;
        for my $l (@loops) {
            my ( $start, $head, $body ) = @$l;
            next if $body =~ /_heartbeat\(/;
            my $sleeps = $body =~ /(?:Time::HiRes::)?\bsleep\s*[\(\d\$]/;
            next if !$sleeps && $head !~ /\btime\(\)/;
            if ( $head =~ /\(\s*1\s*\.\.\s*(\d+)\s*\)/ ) {
                my $n = $1;
                my @s = $body =~ /(?:Time::HiRes::)?\bsleep\s*\(?\s*(\d+(?:\.\d+)?)/g;
                next if @s && $n * ( sort { $b <=> $a } @s )[0] < 10
                  && $body !~ /\bsleep\s*\(?\s*\$/;
            }
            my $line = 1 + ( () = substr( $t, 0, $start ) =~ /\n/g );
            push @bad, "silent loop near line $line: $head";
        }
        my @lines = split /\n/, $t;
        for my $i ( 0 .. $#lines ) {
            my $l = $lines[$i];
            push @bad, "modifier sleep loop line " . ( $i + 1 ) . ": $l"
              if $l =~ /\bsleep\s*\(?[^\n;]*\b(?:while|until|for)\b/
              && $l !~ /^\s*(?:while|until|for)\b/;
            while ( $l =~ /(?:^|[;{}])\s*(?:Time::HiRes::)?sleep\s*\(?\s*(\$\w+|\d+(?:\.\d+)?)/g ) {
                my $v = $1;
                push @bad, "long or variable sleep line " . ( $i + 1 ) . ": $l"
                  if $v =~ /^\$/ || $v >= 6;
            }
        }
        while ( $t =~ /\$(\w+)\s*=\s*(?:Time::HiRes::)?time\(\)\s*\+\s*(\(\s*\$\w+\s*(?:\|\||\/\/)\s*\d+\s*\)|\$\w+|\d+(?:\.\d+)?)/g ) {
            my ( $var, $bound, $pos ) = ( $1, $2, $-[0] );
            next if $bound =~ /^\d/ && $bound < 10;
            my $after = substr( $t, $pos, 4000 );
            next if $after =~ /(?:_await_staging|_await_serve_ready)\([^;]*\$\Q$var\E\b/s;
            my @cand = grep {
                $_->[0] > $pos && $_->[0] < $pos + 4000
                  && ( $_->[1] . $_->[2] ) =~ /\$\Q$var\E\b/
            } @loops;
            push @bad, "deadline \$$var + $bound reaches no beating loop"
              if !grep { $_->[2] =~ /_heartbeat\(/ } @cand;
        }
        return @bad;
    };
    {
        my $loop = "while (time() < \$x) { Time::HiRes::sleep(0.5); }\n";
        my @mutants = (
            [ 'comment beat',  "my \$x = time() + 120;\nwhile (time() < \$x) { # _heartbeat(1)\n Time::HiRes::sleep(0.5); }\n" ],
            [ 'beat before',   "_heartbeat(1);\nmy \$x = time() + 120;\n$loop" ],
            [ 'beat after',    "my \$x = time() + 120;\n$loop" . "_heartbeat(1);\n" ],
            [ 'end name',      "my \$end = time() + 120;\nwhile (time() < \$end) { sleep 1; }\n" ],
            [ 'settle name',   "my \$settle = time() + 45;\nwhile (time() < \$settle) { sleep 1; }\n" ],
            [ 'bare sleep',    "sleep 120;\n" ],
            [ 'variable sleep',"sleep(\$n);\n" ],
            [ 'variable bound',"my \$x = time() + \$bound;\n$loop" ],
            [ 'waited loop',   "while (\$waited < 240) { Time::HiRes::sleep(1); \$waited++; }\n" ],
            [ 'for sleeps',    "for (1 .. 100) { Time::HiRes::sleep(0.5); }\n" ],
            [ 'stacked 30s',   join( q{}, map { "my \$d$_ = time() + 30;\nwhile (time() < \$d$_) { sleep 1; }\n" } 1 .. 7 ) ],
            [ 'stacked sleep9', "Time::HiRes::sleep(9);\n" x 21 ],
            [ 'modifier',      "Time::HiRes::sleep(0.05) while !-e \$gate;\n" ],
            [ 'busy deadline', "my \$x = time() + 60;\nwhile (time() < \$x) { poll(); }\n" ],
            [ 'tight comment', "while (time() < \$x) { #_heartbeat(1)\n sleep 1; }\n" ],
            [ 'word comment',  "while (time() < \$x) { #x _heartbeat(1)\n sleep 1; }\n" ],
            [ 'q string beat', "while (time() < \$x) { my \$s = q{_heartbeat(1)}; sleep 1; }\n" ],
            [ 'for my',        "for my \$i (1 .. 240) { Time::HiRes::sleep(0.5); }\n" ],
            [ 'c for',         "for (my \$i = 0; \$i < 240; \$i++) { Time::HiRes::sleep(0.5); }\n" ],
            [ 'tight brace comment', "while (time() < \$x) {#_heartbeat(1)\n sleep 1; }\n" ],
            [ 'tight semi comment', "while (time() < \$x) { poll();#_heartbeat(1)\n sleep 1; }\n" ],
            [ 'hash array silent', "while (\$i <= \$#array) { sleep 1; \$i++; }\n" ],
            [ 'q hash beat', "while (time() < \$x) { my \$s = q#_heartbeat(1)#; sleep 1; }\n" ],
            [ 'do while', "do { sleep 1; \$w++ } while (\$w < 240);\n" ],
            [ 'do while deep parens', "do { sleep 1; } while ((time() < \$x));\n" ],
            [ 'do until', "do { Time::HiRes::sleep(0.5); } until (time() >= \$x);\n" ],
            [ 'multiline while', "while (\n \$waited < 240\n) {\n Time::HiRes::sleep(1); \$waited++; }\n" ],
        );
        my @escaped = grep { !$hb_guard->( $_->[1] ) } @mutants;
        my @good = $hb_guard->(
            "my \$x = time() + 120;\nwhile (time() < \$x) { _heartbeat(1); Time::HiRes::sleep(0.5); }\n"
              . "_heartbeat_sleep(40, 1);\nfor (1 .. 20) { Time::HiRes::sleep(0.1); }\n"
              . "do { _heartbeat(1); sleep 1; } while (\$w < 240);\nmy \$c = do { local \$/; <\$fh> };\nwhile (\$i <= \$#array) { _heartbeat(1); sleep 1; \$i++; }\ndo { _heartbeat(1); sleep 1; } while ((time() < \$x));\n" );
        ok( !@escaped && !@good,
            '732: the guard reds comment/before/after beats and every named silent shape, and passes a beating loop (mutants)' )
          or diag( 'escaped: ' . join( ', ', map { $_->[0] } @escaped )
              . ' good flagged: ' . join( '; ', @good ) );

        my $path = File::Spec->catfile( $Bin, '1123-serve-stop-spawned-trees.t' );
        open my $sfh, '<', $path or die $!;
        my $raw = do { local $/; <$sfh> };
        close $sfh;
        my $src = $raw;
        $src =~ s/\A.*?(?=^plan skip_all)//ms;    # child modes are not parent waits
        $src =~ s/# Issue 732 pins begin\..*?# Issue 732 pins end\.//s;
        $src =~ s/^__END__.*//ms;
        my @bad = $hb_guard->($src);
        ok( !@bad,
            '732: every parent poll loop beats in its body, no long or variable inline sleep, no silent deadline' )
          or diag( join( "\n", @bad ) );

        # Exact seats, comments and strings stripped: a
        # bound or scale cut in this same file reds here.
        my $t = $hb_strip->($src);
        my %body;
        for my $sub (qw(_wait_dead _await_exit _await_http _http_status
            _await_port_timewait_clear _clear_port_holders _await_census
            _drive_ajax _drive_ws _await_frame1 _run_form _await_companion
            _start_serve))
        {
            ($body{$sub}) = $t =~ /^sub \Q$sub\E \{(.*?)^\}/ms;
        }
        my @missing;
        push @missing, "$_ absent" for grep { !defined $body{$_} } keys %body;
        my %exact = (
            _run_form => [ qr/_await_exit\(\s*\$pid,\s*180\s*\)/ ],
            _await_port_timewait_clear =>
              [ qr/time\(\)\s*\+\s*\(\s*\$bound\s*\|\|\s*90\s*\)/, qr/sleep\(0\.5\)/ ],
            _clear_port_holders =>
              [ qr/\$bound\s*=\s*20\s+if\s+!defined\s+\$bound/, qr/sleep\(0\.25\)/ ],
            _await_census  => [ qr/\(\s*\$bound\s*\|\|\s*30\s*\)/, qr/sleep\(0\.25\)/ ],
            _await_frame1  => [ qr/\(\s*\$bound\s*\|\|\s*40\s*\)/, qr/sleep\(0\.25\)/ ],
            _await_exit    => [ qr/time\(\)\s*\+\s*\$bound\b/,     qr/sleep\(0\.25\)/ ],
            _wait_dead     => [ qr/time\(\)\s*\+\s*\$bound\b/,     qr/sleep\(0\.25\)/ ],
            _await_http    => [ qr/time\(\)\s*\+\s*\$bound\b/,     qr/sleep\(0\.5\)/ ],
            _http_status   => [ qr/Time::HiRes::time\(\)\s*\+\s*10\b/ ],
            _drive_ws      => [ qr/\$bound\s*=\s*150\s+if\s+!defined\s+\$bound/,
                                qr/time\(\)\s*\+\s*\$bound\b/, qr/sleep\(0\.25\)/ ],
            _drive_ajax    => [ qr/\$census_bound\s*=\s*60\s+if\s+!defined\s+\$census_bound/,
                                qr/\$record_bound\s*=\s*10\s+if\s+!defined\s+\$record_bound/,
                                qr/time\(\)\s*\+\s*\$census_bound\b/,
                                qr/time\(\)\s*\+\s*\$record_bound\b/ ],
            _await_companion => [ qr/while\s*\(\s*\$waited\s*<\s*240\s*\)/,
                                  qr/_await_frame1\(\s*\$census,\s*20\s*\)/,
                                  qr/my \$waited = 0;/, qr/\$waited \+= 20;/ ],
            _start_serve     => [ qr/Time::HiRes::time\(\)\s*\+\s*180\b/ ],
        );
        for my $sub ( sort keys %exact ) {
            next if !defined $body{$sub};
            push @missing, "$sub exact seat $_ moved"
              for grep { $body{$sub} !~ $_ } @{ $exact{$sub} };
        }
        # _await_http beats both sides of the probe itself,
        # in order, comments already stripped.
        if ( defined $body{_await_http} ) {
            my $b = $body{_await_http};
            $b = substr( $b, index( $b, 'while' ) ) if index( $b, 'while' ) >= 0;
            my $probe = index( $b, '_http_status(' );
            push @missing, '_await_http no beat before its probe'
              if $probe < 0 || substr( $b, 0, $probe ) !~ /_heartbeat\(/;
            push @missing, '_await_http no beat after its probe'
              if $probe < 0 || substr( $b, $probe ) !~ /_heartbeat\(/;
        }
        # Scale: 14 workers at every form seat, 12 ajax
        # trees with their census counts, inline long bounds.
        push @missing, 'form section no longer starts 14 workers'
          if $t !~ /_start_serve\(\s*\$home,\s*\$port,\s*14,\s*\$tag\s*\)/;
        my $w14 = () = $raw =~ /--workers',\s*14\b/g;
        push @missing, "workers-14 CLI seats $w14, not 3" if $w14 != 3;
        my ($set) = $raw =~ /my \@AJAX_SET = \((.*?)\n\);/s;
        my @rows = defined $set ? ( $set =~ /^\s*\[ '([\w.-]+)',\s*q\{\},\s*'[\w-]+',\s*(\d+) \]/gm ) : ();
        my %trees = @rows;
        push @missing, 'ajax set is not the 12 trees at their counts'
          if join( q{,}, map { "$_=$trees{$_}" } sort keys %trees ) ne
          'daemon.pl=2,deep.pl=6,detached.pl=1,escapee.pl=3,leaf.pl=1,orphan.pl=2,slowterm.pl=2,stubborn-child.pl=2,stubborn-root.pl=2,tree.pl=3,two.pl=2,wide.pl=9';
        # Inline seats exact (Marta re-attack): every
        # deadline assignment by variable and bound, counted,
        # outside the drive helpers (their bounds pinned
        # above as parameters) and the heartbeat helpers;
        # cutting load 60 to 6 or settle 120 to 12 reds.
        # Long sleep durations likewise, _heartbeat_sleep
        # counting at its stated duration, so 20/40 cannot
        # become 2/4.
        my $census_src = $t;
        $census_src =~ s/^sub (?:_drive_ajax|_drive_ws|_heartbeat\w*) \{.*?^\}//gms;
        my %dl;
        while ( $census_src =~ /\$(\w+)\s*=\s*(?:Time::HiRes::)?time\(\)\s*\+\s*([^;]+);/g ) {
            my ( $v, $b ) = ( $1, $2 ); $b =~ s/\s+//g; $dl{"$v+$b"}++;
        }
        my $dl_got = join( q{,}, map { "$_=$dl{$_}" } sort keys %dl );
        push @missing, "deadline seats moved: $dl_got" if $dl_got ne 'adl+20=1,bdl+20=1,deadline+$bound=4,deadline+($bound||30)=1,deadline+($bound||40)=1,deadline+($bound||90)=1,deadline+10=1,deadline+180=1,deadline+20=1,deadline+30=2,deadline+40=1,dl+15=1,dl+20=3,dl+30=1,dl+5=1,dl+90=1,f_dl+20=1,hold_window+3=1,load_deadline+60=1,rdl+15=1,rdl+5=1,sdeadline+120=1,settle+10=2,settle+2=1,settle_deadline+120=1,settle_deadline+45=1,stand+20=1,title_deadline+30=1,udl+5=1,wdl+20=1,window_deadline+30=1,window_deadline+60=1,zdeadline+10=1';
        my %sl;
        while ( $census_src =~ /(?:_heartbeat_sleep|Time::HiRes::sleep|\bsleep)\s*\(?\s*(\d+(?:\.\d+)?)/g ) {
            $sl{$1}++ if $1 >= 2;
        }
        my $sl_got = join( q{,}, map { "$_=$sl{$_}" } sort { $a <=> $b } keys %sl );
        push @missing, "long sleep durations moved: $sl_got" if $sl_got ne '2=2,3=1,5=1,20=1,40=1';
        push @missing, 'bystander 20s is not a heartbeat sleep'
          if $census_src !~ /_heartbeat_sleep\(\s*20\b/;
        push @missing, 'past-grace 40s is not a heartbeat sleep'
          if $census_src !~ /_heartbeat_sleep\(\s*40\b/;
        # _await_staging whole seat in order (Marta rounds
        # two and three): the init the clock depends on -
        # started from time, cap 3x, cap_deadline started
        # plus cap (hard clamp only), quiet_since and
        # last_beat at started (a future last_beat silencing
        # the 479 beat reds), poll 0, straight into the
        # loop - then poll sleep 0.5 clamped,
        # then the 479 clock itself - beat_now read from
        # time (a frozen $beat_now = $started reds), the
        # half-cadence comparison, last_beat updated, the
        # diag, all before the sample skip. Comments and
        # strings stripped for the code; the diag words
        # judged on the raw body.
        my ($staging) = $raw =~ /^sub _await_staging \{(.*?)^\}/ms;
        my $staging_code = defined $staging ? $hb_strip->($staging) : q{};
        if ( !defined $staging
            || $staging !~ /issue 479 staging heartbeat: port %d waiting %\.0fs of a %ds bound, cap %\.0fs/
            || $staging_code !~ /my \$started\s+= Time::HiRes::time\(\);\s*my \$cap_seconds = 3 \* \$bound;\s*my \$cap_deadline = \$started \+ \$cap_seconds;\s*if \( defined \$hard_deadline && \$hard_deadline < \$cap_deadline \) \{\s*\$cap_deadline = \$hard_deadline;\s*\$cap_seconds\s+= \$hard_deadline - \$started;\s*\$cap_seconds\s+= 0 if \$cap_seconds < 0;\s*\}.*?my \$quiet_since = \$started;\s*my \$last_beat\s+= \$started;\s*my \$poll\s+= 0;\s*while \(1\) \{.*?my \$sleep\s+= 0\.5;.*?\$sleep = \$remain if \$remain < \$sleep;.*?Time::HiRes::sleep\(\$sleep\) if \$sleep > 0;\s*\$poll\+\+;\s*my \$beat_now = Time::HiRes::time\(\);\s*if \( \$beat_now - \$last_beat >= \( \$bound < 60 \? \$bound : 60 \) \/ 2 \) \{\s*\$last_beat = \$beat_now;\s*diag\( sprintf.*?\$port, \$beat_now - \$started, \$bound, \$cap_seconds \);\s*\}\s*next if \$poll % \$sample_every;/s )
        { push @missing, '_await_staging cap, poll or 479 heartbeat clock seat moved or gone' }
        # Assignment census (Marta round four): the seat
        # gaps (the $ask closure, the loop head) must not
        # admit an overwrite one line later - cap_deadline
        # reset to bound cutting 3x to 1x, last_beat at
        # loop top silencing the 479 beat, started/poll/
        # quiet_since reset. Exact counts in the stripped
        # sub, compound assignments included, $poll++ not
        # an assignment; any overwrite anywhere reds.
        my %hb_assign = ( started => 1, cap_deadline => 2,
            cap_seconds => 3, last_beat => 2, poll => 1,
            quiet_since => 2 );
        for my $var ( sort keys %hb_assign ) {
            my $n = () = $staging_code =~ /\$\Q$var\E\b\s*(?:\+=|-=|\*=|\/=|%=|\.=|\|\|=|&&=|\/\/=|=(?![=~>]))/g;
            push @missing, "_await_staging \$$var assigned $n times, want $hb_assign{$var}"
              if $n != $hb_assign{$var};
        }
        # Mention census (Marta round five), the one census
        # that ends this seat: direct-assignment counts
        # alone admit list assignment, a my shadow, the
        # closure form, unlisted compounds (**= &= >>= x=
        # |= ^= <<=), $poll--, for/map $_ aliasing, =~ s///
        # and ${var}. Exact mentions of each name in the
        # stripped sub instead - comments and strings
        # stripped, standing comparisons in the baseline,
        # similar names ($poll_count, $started_at) outside
        # the word boundary - so the standing seat greens
        # and any added mention, any form, reds. The 479
        # beat already stands, so no lawful round needs a
        # new staging mention; a deliberate new use updates
        # this pin in the open. Named limit, hostile diff
        # owned: nested-brace string, dead branch,
        # eval/select/goto, triple-paren parity, indirect
        # refs.
        my %hb_mentions = ( started => 7, cap_deadline => 7,
            cap_seconds => 6, last_beat => 3, poll => 3,
            quiet_since => 3 );
        for my $var ( sort keys %hb_mentions ) {
            my $n = () = $staging_code =~ /\b\Q$var\E\b/g;
            push @missing, "_await_staging $var mentioned $n times, want $hb_mentions{$var}"
              if $n != $hb_mentions{$var};
        }
        ok( !@missing,
            '732: exact call, default, poll and scale seats unmoved, http beats both sides of its probe' )
          or diag( join( '; ', @missing ) );
    }
}
# Issue 732 pins end.
if ( $ENV{DD1123_HEARTBEAT_PINS_ONLY} ) {
    die "DD1123_HEARTBEAT_PINS_ONLY refuses under prove/harness: a section is never the whole file\n"
      if $ENV{HARNESS_ACTIVE};
    diag('732 SECTION ONLY: heartbeat pins alone, NOT the whole t/1123, never a whole-file verdict');
    done_testing();
    exit 0;
}

# The bystander runtime: a second home with its own serve,
# standing across the first form section. It is created in
# this process, not in a child: a fixture home is registered
# with the harness steward against its creator's life, so a
# home made by a short-lived child would be released when
# that child exits, before the parent ever serves from it.
my $by_port = _unique_free_port();
my $by_home = Local::WebSocketProbe::make_home();
_write_fixtures($by_home);
    _configure_home_ws($by_home);
# The bystander home is deliberately NOT configured in
# this process: the paths registry is a per-process
# singleton bound to the first home it reads, so a second
# paths_and_config here would return the first home's
# paths and a config write meant for the bystander would
# land in the first home's file - including its websocket
# port, which the first home's serve and drivers would
# then disagree on. The bystander needs no websocket
# staging, so its companion keeps the port its own init
# gave it.
my $by_pairs;
if ($by_home) {
    my ( $ready, $bymaster, $bycli ) = _start_serve( $by_home, $by_port, 2, 'bystander' );
    # The bystander serve is left to settle before the
    # first form section starts its own serve: two serves
    # booting their workers at the same moment starve each
    # other on a small box, and the companion of a starved
    # serve answers its first handshake minutes late, which
    # is a staging artefact, not the behaviour under pin.
    _heartbeat_sleep( 20, 'bystander settle' ) if $ready;
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ajax( $by_home, $by_port, 'tree.pl', q{}, 'tree', 3 );
        $by_pairs = $pairs;
        _judge_alive( 'bystander: the other runtime\'s Ajax tree stands before this home\'s forms',
            $by_pairs );
    }
}

my $premise = sub {
    my ( $h, $p, $wp, $master ) = @_;
    my $before = _descendants($master);
    my ( $d1, $c1 ) = _spawn_ws_raw( $h, $wp, 'ws:cmd@d2.ws.status', 'prem-status', 'pu1' );
    my ( $d2, $c2 ) = _spawn_ws_raw( $h, $wp, 'ws:collectors', 'prem-collectors', 'pu2' );
    my $frame1 = _await_frame1($c1);
    my $frame2 = _await_frame1($c2);
    ok( defined $frame1 && defined $frame2,
        'premise: both internal subscriptions are answered' );
    Time::HiRes::sleep(2);
    my $after = _descendants($master);
    my @new = grep { !$before->{$_} } keys %$after;
    ok( !@new, 'premise: the internal status and collectors producers spawn no process' )
      or diag( 'new descendants: ' . join( ', ', @new ) );
    my $refused;
    for my $attempt ( 1, 2 ) {
        my ( $d3, $c3 ) = _spawn_ws_raw( $h, $wp, 'ws:cmd@nosuch.parent',
            "prem-nosuch$attempt", "pu3$attempt" );
        my $deadline = time() + 20;
        while ( time() < $deadline && !$refused ) {
            _heartbeat( 'inline $deadline wait', $deadline - 20, 20 );
            if ( open my $fh, '<', $c3 ) {
                while ( my $line = <$fh> ) { $refused = $1 if $line =~ /^refused: (.*)$/; }
                close $fh;
            }
            Time::HiRes::sleep(0.25) if !$refused;
        }
        eval { kill 'KILL', $d3 };
        last if $refused;
    }
    ok( defined $refused,
        'premise: an unknown command subscription is refused and spawns nothing' );
    eval { kill 'KILL', $d1, $d2 };
    return 1;
};

my $bystander_post = sub {
    _judge_alive( 'bystander: the other runtime\'s Ajax tree stands untouched through this home\'s stop',
        $by_pairs ) if $by_pairs;
    ok( _http_status($by_port), 'bystander: the other runtime\'s serve still answers' );
    return 1;
};

_form_section(
    home => $home, port => $port, wsport => $wsport,
    tag => 'stop', label => 'd2 stop', args => ['stop'],
    restart => 0, web => 0, fresh => 1, pre => $premise, post => $bystander_post,
);
if ($by_home) {
    _stop_quietly($by_home);
    _kill_pairs($by_pairs) if $by_pairs;
}

# After the stop: a restart with nothing running starts
# clean, and that serve carries the grace and stale-record
# cells.
{
    my $done = _run_form( $home, 'a2-restart', 'restart',
        '--host', '127.0.0.1', '--port', $port, '--workers', 14 );
    ok( $done && _await_http( $port, 60 ),
        'a restart with nothing running starts a clean serve' );
    ok( _await_companion( $home, $wsport ),
        'grace: the companion answered the warm-up subscription' );
    my ( $dpid, $pairs ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk1.parent', 'grace', 'gu1', 'grace' );
    ok( @$pairs >= 2, 'grace: the producer family is staged' );
    my $grace_t0 = time();
    eval { kill 'KILL', $dpid };
    Time::HiRes::sleep(5);
    # The cell's claim is that the STOP, not the grace,
    # terminates the family, so the family is re-asserted
    # alive immediately before the form and the whole
    # judgement is bounded inside the thirty-second
    # no-listener grace: a stop that returns after the
    # grace has expired proves nothing, and the cell says
    # so instead of passing on the idle cleanup's work.
    _judge_alive( 'grace: the producer family still stands immediately before the stop', $pairs );
    _run_form( $home, 'a2-stop', 'stop' );
    ok( time() - $grace_t0 < 30,
        'grace: the stop completed inside the no-listener grace window' );
    my $grace_left = 30 - ( time() - $grace_t0 );
    _judge_dead( 'a producer inside its no-listener grace is terminated by d2 stop, not left to the grace',
        $pairs, $grace_left > 1 ? $grace_left : 1 );
}
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'stale' );
    ok( $ready, 'stale record: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'tree.pl', q{}, 'tree', 3 );
        _kill_pairs($pairs);
        Time::HiRes::sleep(1);
        my $decoy_log = File::Spec->catfile( $home, 'wscratch', 'decoy.log' );
        my $decoy = _spawn_self( $home, $decoy_log,
            DD1123_CHILD => 'sleeper', DD1123_HOLD => 300, DD1123_TITLE => 'd2 ajax: decoy' );
        my $decoy_pair = _pair( $decoy, 'stale:decoy' );
        _run_form( $home, 'stale-stop', 'stop' );
        _judge_alive( 'a standing decoy is not signalled by a stop acting on a stale spawn record',
            [$decoy_pair] );
        eval { kill 'KILL', $decoy };
    }
}

my $orphan_pairs;
my $restart_extra = sub {
    my ( $h, $p, $wp ) = @_;
    my ( $dpid, $pairs ) = _drive_ws( $h, $wp, 'ws:cmd@wsk6.parent', 'orphanfam', 'ou1', 'restartx' );
    ok( @$pairs >= 2, 'restart: the subscription family is staged before the restart' );
    _judge_alive( 'restart: the subscription family stands before the restart', $pairs );
    $orphan_pairs = $pairs;
    return sub {
        _judge_dead( 'restart: the subscription family is terminated by the restart itself, never orphaned to the new serve',
            $orphan_pairs, 0 );
    };
};
my $restart_post = sub {
    my ( $h, $p, $wp ) = @_;
    # Exactly one new leaf is requested and the drive's
    # own new pairs are the identity judged afterwards:
    # asking for the historical count plus one could
    # never be satisfied by one leaf and burned the
    # drive's whole bound on every run, and re-reading
    # the census afterwards could hand the alive
    # judgement an empty list to pass on.
    my ( undef, $leaf_pair ) = _drive_ajax( $h, $p, 'leaf.pl', q{}, 'leaf', 1 );
    ok( @$leaf_pair == 1, 'collector scope: the leaf process is staged' );
    my $col_pairs = [ map { _pair( $_, 'scope:collector' ) } _collectors($h) ];
    _judge_alive( 'collector scope: the collector loops stand before the collector stop',
        $col_pairs );
    _run_form( $h, 'b-collector-stop', 'collector', 'stop' );
    _judge_dead( 'collector scope: d2 collector stop terminates the collectors', $col_pairs, 10 );
    _judge_alive( 'collector scope: the web serve\'s Ajax process stands untouched', $leaf_pair );
    ok( _http_status($p), 'collector scope: the web serve still answers' );
    _kill_pairs($leaf_pair);
    if ($orphan_pairs) {
        _heartbeat_sleep( 40, 'past grace' );
        _judge_dead( 'restart: forty seconds on, past the grace and a margin, the restarted-away family stays terminated',
            $orphan_pairs, 0 );
    }
    return 1;
};

_form_section(
    home => $home, port => $port, wsport => $wsport,
    tag => 'restart', label => 'd2 restart',
    args => [ 'restart', '--host', '127.0.0.1', '--port', $port, '--workers', 14 ],
    restart => 1, web => 0, fresh => 1, extra => $restart_extra, post => $restart_post,
);

my $stopweb_post = sub {
    my ( $h, $p, $wp ) = @_;
    my $decoy_log = File::Spec->catfile( $h, 'wscratch', 'decoy2.log' );
    my $decoy = _spawn_self( $h, $decoy_log, DD1123_CHILD => 'sleeper', DD1123_HOLD => 300 );
    my $decoy_pair = _pair( $decoy, 'noop:decoy' );
    my ( $done, $status ) = _run_form( $h, 'c-stopweb-again', 'stop', 'web' );
    ok( $done && defined $status && $status == 0,
        'a second d2 stop web returns as a clean no-op' );
    _judge_alive( 'a second d2 stop web signals nothing', [$decoy_pair] );
    eval { kill 'KILL', $decoy };
    return 1;
};

_form_section(
    home => $home, port => $port, wsport => $wsport,
    tag => 'stopweb', label => 'd2 stop web', args => [ 'stop', 'web' ],
    restart => 0, web => 1, post => $stopweb_post,
);

_form_section(
    home => $home, port => $port, wsport => $wsport,
    tag => 'restartweb', label => 'd2 restart web',
    args => [ 'restart', 'web', '--host', '127.0.0.1', '--port', $port, '--workers', 14 ],
    restart => 1, web => 1,
);

# A stop issued during a restart.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'overlap' );
    ok( $ready, 'overlap: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'tree.pl', q{}, 'tree', 3 );
        # A stubborn tree stands beside the judged one so
        # the restart's own stop phase has a kill ladder
        # to climb and stays pending for a measurable
        # window: a bare sleep before issuing the stop
        # proved nothing, since a restart that completed
        # inside it leaves the stop running against the
        # replacement serve and the old tree's death is
        # then the restart's own work, not the overlap's.
        my ( undef, $stub_pairs ) = _drive_ajax( $home, $port, 'stubborn-root.pl', q{}, 'stubborn-root', 2 );
        my $rlog = File::Spec->catfile( $home, 'wscratch', 'overlap-restart.log' );
        my $rpid = _spawn_cli( $home, $rlog, 'restart',
            '--host', '127.0.0.1', '--port', $port, '--workers', 4 );
        Time::HiRes::sleep(0.5);
        ok( !process_exited($rpid),
            'overlap: the restart is still in flight when the stop is issued' );
        _run_form( $home, 'overlap-stop', 'stop' );
        _await_exit( $rpid, 60 );
        _judge_dead( 'a stop issued during a restart still terminates the Ajax tree',
            $pairs, 10 );
        _stop_quietly($home) if _http_status($port);
        _kill_pairs($pairs);
        _kill_pairs($stub_pairs);
    }
}

# A tree whose child is born inside the stop window:
# the root acknowledges readiness with its census line
# first, and the child is created by the root's own TERM
# handler, so the birth is caused by the stop itself and
# cannot be missed by it. The earlier shape - a child
# forked on a timer - could be pre-empted by the stop
# killing the root before the fork, leaving an empty
# census for the death judgement to pass on.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'late' );
    ok( $ready, 'late child: the serve staged' );
    if ($ready) {
        my $out = File::Spec->catfile( $home, 'wscratch', 'ajax-late.out' );
        my $log = File::Spec->catfile( $home, 'wscratch', 'ajax-late.log' );
        my $dpid = _spawn_self( $home, $log,
            DD1123_CHILD => 'httpdrive',
            DD1123_URL   => "http://127.0.0.1:$port/ajax/spawn-late.pl",
            DD1123_OUT   => $out );
        my $root_pairs = _await_census( $home, 'spawn-late', 1, 30 );
        ok( @$root_pairs >= 1, 'late child: the root acknowledges readiness before the stop' );
        _run_form( $home, 'late-stop', 'stop' );
        my $pairs = _await_census( $home, 'spawn-late', 2, 30 );
        ok( @$pairs >= 2, 'late child: the child was born inside the stop window' );
        _judge_dead( 'a child born inside the stop window is terminated with its root',
            $pairs, 10 );
        _kill_pairs($pairs);
    }
}

# The natural endings: a direct signal to a foreground
# serve's master, where no control side runs - arm one's
# handler path alone.
for my $sig_spec ( [ 'TERM', 'term' ], [ 'INT', 'int' ] ) {
    my ( $sig, $tag ) = @$sig_spec;
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, "fg-$tag", foreground => 1 );
    ok( $ready && $master, "fg-$tag: the foreground serve staged" );
    if ( $ready && $master ) {
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'tree.pl', q{}, 'tree', 3 );
        my ( $wdpid, $wfam ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk1.parent',
            "fg$tag", "fu-$tag", "fg-$tag" );
        ok( @$wfam >= 2, "fg-$tag: the producer family is staged" );
        ok( @$pairs >= 3, "fg-$tag: the Ajax tree is staged" );
        _judge_alive( "fg-$tag: the Ajax tree stands before the signal", $pairs );
        _judge_alive( "fg-$tag: the producer family stands before the signal", $wfam );
        my $master_pair = _pair( $master, "fg-$tag:master" );
        # The worker set as it stands at the signal, late
        # respawns included, each under its own token.
        # The master exits without waiting for them
        # (close_children TERMs and reaps once), so their
        # ending is judged in its own right below rather
        # than left for the next cell's port clearing to
        # meet unrecognized, as build 1274 met it.
        _note_serve_descendants($master);
        my @worker_pairs = map { _pair( $_, "fg-$tag:worker:$_" ) }
          grep { _cmdline_of($_) =~ /^starman worker/ } _children_of($master);
        ok( @worker_pairs >= 1, "fg-$tag: the serve workers stand before the signal (premise)" );
        kill $sig, $master;
        _judge_dead( "a direct $sig ends the foreground serve", [$master_pair], 10 );
        _judge_dead( "a direct $sig terminates the Ajax tree through the serve's own teardown",
            $pairs, 10 );
        _judge_dead( "a direct $sig terminates the producer family through the serve's own teardown",
            $wfam, 10 );
        _judge_dead( "a direct $sig terminates the serve workers, not only the master",
            \@worker_pairs, 30 );
        _kill_pairs($pairs);
        _kill_pairs($wfam);
        _stop_quietly($home) if _http_status($port);
    }
}

# The second signal: the cell judges only the serve's
# immediate exit. The trees' survival on a direct second
# signal is the documented cost of the escape hatch,
# recorded on the ticket and in this file's POD: requiring
# the teardown on the very path that exists for a wedged
# teardown would defeat it.
{
    # The 439 precondition (issue 479, cover 47): the shared
    # port carries the previous cell's teardown, and a
    # foreground bind has no address-in-use retry.
    my $pre = _clear_port_holders( $port, $wsport )
      && _await_port_timewait_clear($port)
      && _await_port_timewait_clear($wsport);
    diag('fg-second: the shared-port precondition did not settle') if !$pre;
    my ( $ready, $master, $cli ) = $pre ? _start_serve( $home, $port, 4, 'fg-second', foreground => 1 ) : ( 0, undef, undef );
    ok( $ready && $master, 'second signal: the foreground serve staged' );
    if ( $ready && $master ) {
        # The staged tree is a stubborn one, whose root
        # ignores TERM: the web-end cash-out then polls
        # its full TERM window before the KILL step, so
        # the teardown is measurably still pending one
        # second into the first signal. With an ordinary
        # tree the teardown can complete inside the sleep
        # and the second signal is never sent at all,
        # leaving the escape hatch it exists to judge
        # unexercised and unrecorded.
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'stubborn-root.pl', q{}, 'stubborn-root', 2 );
        my $master_pair = _pair( $master, 'fg-second:master' );
        kill 'TERM', $master;
        Time::HiRes::sleep(1);
        ok( _alive( $master, $master_pair->[1] ),
            'second signal: the teardown is still pending one second into the first signal' );
        kill 'TERM', $master if _alive( $master, $master_pair->[1] );
        # The attribution bound (CodeRabbit finding
        # 4915495195): the cash-out's TERM window is five
        # seconds, so the first TERM's escalation cannot
        # complete before five seconds from that signal.
        # The exit is required within three seconds of
        # the second - four from the first - so an exit
        # inside the bound is the second signal's own
        # work, not the first's KILL step landing.
        _judge_dead( 'a second signal during the teardown takes the immediate exit',
            [$master_pair], 3 );
        diag('the tree on the second-signal path is not judged: its survival there is the documented cost of the escape hatch');
        _kill_pairs($pairs);
        _stop_quietly($home) if _http_status($port);
    }
}

# The singleton re-engagement, ruled in as the spawn
# record's own discipline: a fresh drive of a name whose
# recorded worker fails start-token validation respawns.
# Staged as the census staged it - the recorded worker is
# killed out of band, and the same name is driven again.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'reengage' );
    ok( $ready, 're-engagement: the serve staged' );
    if ($ready) {
        ok( _await_companion( $home, $wsport ),
            're-engagement: the companion answered the warm-up subscription' );
        my $prior = _census_pairs( $home, 'single' );
        my %prior = map { $_->[0] => 1 } @$prior;
        my $out1 = File::Spec->catfile( $home, 'wscratch', 'ajax-reengage1.out' );
        my $log1 = File::Spec->catfile( $home, 'wscratch', 'ajax-reengage1.log' );
        my $d1 = _spawn_self( $home, $log1,
            DD1123_CHILD => 'httpdrive',
            DD1123_URL   => "http://127.0.0.1:$port/ajax/single.pl?singleton=cs-reengage",
            DD1123_OUT   => $out1 );
        my $set1 = [];
        {
            my $deadline = time() + 40;
            while ( time() < $deadline ) {
                _heartbeat( 'inline $deadline wait', $deadline - 40, 40 );
                my $all = _census_pairs( $home, 'single' );
                $set1 = [ grep { !$prior{ $_->[0] } } @$all ];
                last if @$set1 >= 3;
                Time::HiRes::sleep(0.25);
            }
        }
        ok( @$set1 >= 3, 're-engagement: the singleton tree is staged' );
        my ($root) = grep { $_->[2] eq 'single:A' } @$set1;
        ok( $root, 're-engagement: the singleton root is identified' );
        if ($root) {
            # The recorded worker is the titled process the
            # serve spawned for the name: it runs the file
            # itself, so the census's first line is the
            # worker's own pid, and it is the worker's
            # death the record must survive.
            my $target = $root;
            if ( _cmdline_of( $root->[0] ) !~ /^d2 ajax:/ ) {
                my $worker = _ppid_of( $root->[0] );
                if ( $worker && _cmdline_of($worker) =~ /^d2 ajax:/ ) {
                    $target = [ $worker, _start_token($worker), 'single:W' ];
                }
            }
            kill 'KILL', $target->[0] if _alive( $target->[0], $target->[1] );
            Time::HiRes::sleep(1);
            _judge_dead( 're-engagement: the recorded worker is dead before the re-drive',
                [$target], 5 );
            require Developer::Dashboard::PathRegistry;
            my $re_paths = Developer::Dashboard::PathRegistry->new( home => $home );
            my $re_record = File::Spec->catfile( $re_paths->state_root, 'ajax-spawns',
                "$target->[0].record" );
            ok( -f $re_record,
                're-engagement: the spawn record stands after the worker is killed' );
            # The baseline for the re-drive is the whole
            # census as it stands immediately before the
            # second request - the earlier sections' rows
            # included. Filtering against only the first
            # drive's own set let those historical rows
            # satisfy the count before the re-drive had
            # spawned anything.
            my $base_all = _census_pairs( $home, 'single' );
            my %base = map { $_->[0] => 1 } @$base_all;
            my $out2 = File::Spec->catfile( $home, 'wscratch', 'ajax-reengage2.out' );
            my $log2 = File::Spec->catfile( $home, 'wscratch', 'ajax-reengage2.log' );
            my $d2 = _spawn_self( $home, $log2,
                DD1123_CHILD => 'httpdrive',
                DD1123_URL   => "http://127.0.0.1:$port/ajax/single.pl?singleton=cs-reengage",
                DD1123_OUT   => $out2 );
            my $deadline = time() + 30;
            my @new;
            while ( time() < $deadline ) {
                _heartbeat( 'inline $deadline wait', $deadline - 30, 30 );
                my $all = _census_pairs( $home, 'single' );
                @new = grep { !$base{ $_->[0] } } @$all;
                last if @new >= 3;
                Time::HiRes::sleep(0.25);
            }
            ok( @new >= 3,
                'a fresh drive of a singleton name whose recorded worker is gone respawns its worker' )
              or diag( 'new pids after the re-drive: ' . scalar(@new) );
            _kill_pairs( \@new );
        }
        _stop_quietly($home);
        _kill_pairs($set1);
    }
}

# The cross-generation singleton shape, ruled in as one
# more cell on the delivery adjudication: the first serve
# spawns the singleton, its recorded worker is killed out
# of band, the first serve ends with the record
# unnoticed, and a second serve on the same home drives
# the same name. The spawn record's discipline is judged
# across the generation boundary.
#
# The record is staged stale in fact, not in name: the
# worker and its whole tree are killed out of band, and
# the first serve is then ended hard, with a KILL, so no
# stop path runs and nothing cashes the record out - the
# earlier shape stopped the first serve normally, and
# that stop consumed the record, leaving the second
# drive facing no stale record at all. The record's
# survival is asserted before the second serve starts
# and again immediately before its drive. Staged this
# way at master the shape respawns, as do the
# kill-after-boot and adopt-then-kill orderings tried
# against it, so the cell stands as the guard for that
# discipline; the census staging's one stall observation
# did not reproduce under any of them.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'xgen1' );
    ok( $ready, 'cross-generation: the first serve staged' );
    if ($ready) {
        ok( _await_companion( $home, $wsport ),
            'cross-generation: the companion answered the warm-up subscription' );
        my ( undef, $set1 ) = _drive_ajax( $home, $port, 'single.pl',
            'singleton=cs-xgen', 'single', 3 );
        ok( @$set1 >= 3, 'cross-generation: the first serve singleton tree is staged' );
        my ($root) = grep { $_->[2] eq 'single:A' } @$set1;
        ok( $root, 'cross-generation: the singleton root is identified' );
        if ($root) {
            # The recorded worker runs the file itself: the
            # census's first line is the worker's own pid
            # and it carries the ajax title; the spawn
            # record is filed under that pid.
            ok( _cmdline_of( $root->[0] ) =~ /^d2 ajax:/,
                'cross-generation: the recorded worker is identified' )
              or diag( 'file process cmdline: ' . _cmdline_of( $root->[0] ) );
            my $worker_pair = $root;
            require Developer::Dashboard::PathRegistry;
            my $xg_paths = Developer::Dashboard::PathRegistry->new( home => $home );
            my $record_file = File::Spec->catfile( $xg_paths->state_root, 'ajax-spawns',
                "$worker_pair->[0].record" );
            ok( defined $record_file && -f $record_file,
                'cross-generation: the spawn record stands under the first serve' );
            # The worker and its whole tree die out of band:
            # the worker is the set's own first line.
            _kill_pairs($set1);
            Time::HiRes::sleep(1);
            # The first serve ends hard: its descendants
            # are gathered first so nothing of it lingers,
            # then the master takes a KILL and no stop
            # path runs on the record.
            my $desc = _descendants_of($master);
            my @desc_pairs = map { [ $_, $desc->{$_}, 'xgen:desc' ] } keys %$desc;
            kill 'KILL', $master if _alive( $master, _start_token($master) );
            _kill_pairs( \@desc_pairs );
            _await_exit( $cli, 10 );
            ok( defined $record_file && -f $record_file,
                'cross-generation: the stale record survives the first serve ending unnoticed' );
            my $port2 = _unique_free_port();
            my ( $ready2, $master2, $cli2 ) = _start_serve( $home, $port2, 4, 'xgen2' );
            ok( $ready2, 'cross-generation: the second serve staged' );
            if ($ready2) {
                ok( defined $record_file && -f $record_file,
                    'cross-generation: the stale record stands immediately before the second drive' );
                my ( undef, $set2 ) = _drive_ajax( $home, $port2, 'single.pl',
                    'singleton=cs-xgen', 'single', 3 );
                ok( @$set2 >= 3,
                    'cross-generation: a name whose recorded worker died under a previous serve respawns under the next' )
                  or diag( 'new pids under the second serve: ' . scalar(@$set2) );
                _kill_pairs($set2);
            }
            _stop_quietly($home) if _http_status($port2);
        }
        _kill_pairs($set1);
    }
}

# The token-source cell, from Q's finding on the record
# arm: the record's start token was read from the Linux
# process table only, so where that source is absent the
# arm wrote no record and was silently inactive. The
# adjudicated fix routes the token through the
# collector's portable creation-epoch source - the
# source that reads the process table through its
# configurable root and falls back to the start time ps
# reports where the table does not exist - honouring
# that root, and the record keeps its starttime field
# carrying the epoch. The cell stages the primary
# source absent by pointing every procfs root at an
# empty directory for the process that serves the Ajax
# request, on its own fixture home so the record
# directory holds only this drive's records. As the
# branch stands, the token path reads the literal
# process table and is deaf to the staging: a record is
# written, but its starttime is the raw start-time
# ticks, which the token judgement below exposes. On
# the fix the same staging must produce a record whose
# starttime is the worker's creation epoch from the
# fallback, and that record must still validate at a
# cash-out run with the root standing at its real
# place.
{
    my $tk_home = Local::WebSocketProbe::make_home();
    _write_fixtures($tk_home);
    _configure_home_ws($tk_home);
    my $tk_port = _unique_free_port();
    my $empty   = File::Spec->catdir( $tk_home, 'wscratch', 'empty-procfs' );
    make_path($empty);
    my $log = File::Spec->catfile( $tk_home, 'wscratch', 'ajaxstaged.log' );
    my $driver = _spawn_self( $tk_home, $log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $tk_home,
        DD1123_PROCFS_ROOT => $empty,
        DD1123_AJAX        => 'tree.pl' );
    my $pairs = _await_census( $tk_home, 'tree', 3, 90 );
    ok( @$pairs >= 3, 'token source: the staged Ajax tree stands' );
    require Developer::Dashboard::PathRegistry;
    my $tk_paths = Developer::Dashboard::PathRegistry->new( home => $tk_home );
    my $dir = File::Spec->catdir( $tk_paths->state_root, 'ajax-spawns' );
    my @records;
    if ( opendir my $dh, $dir ) {
        @records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @records == 1,
        'token source: a spawn record is written for the staged worker with the primary source absent' )
      or diag( 'records standing: ' . scalar(@records) );
    my %rec;
    if ( @records == 1 ) {
        my $file = File::Spec->catfile( $dir, $records[0] );
        if ( open my $fh, '<', $file ) {
            while ( my $line = <$fh> ) {
                chomp $line;
                $rec{$1} = $2 if $line =~ /\A(pid|pgid|starttime|root|singleton)=(.*)\z/;
            }
            close $fh;
        }
    }
    my $epoch;
    if ( $rec{pid} ) {
        require Developer::Dashboard::CollectorRunner;
        my $oracle = bless {}, 'Developer::Dashboard::CollectorRunner';
        local $Developer::Dashboard::CollectorRunner::PROCFS_ROOT = $empty;
        $epoch = $oracle->_process_creation_epoch_posix( $rec{pid} );
    }
    ok( defined $rec{starttime}
          && $rec{starttime} =~ /\A\d+\z/
          && defined $epoch
          && $rec{starttime} eq int($epoch),
        'token source: the record starttime is the standing worker creation epoch from the portable source' )
      or diag( 'record starttime: '
          . ( defined $rec{starttime} ? $rec{starttime} : 'none' )
          . '; portable creation epoch: '
          . ( defined $epoch ? $epoch : 'none' ) );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    _judge_alive( 'token source: the staged tree survives its spawner', $pairs );
    my ( $ready, $master, $cli ) = _start_serve( $tk_home, $tk_port, 2, 'token' );
    ok( $ready, 'token source: the cash-out serve staged' );
    if ($ready) {
        _run_form( $tk_home, 'token-stop', 'stop' );
        _judge_dead( 'token source: the recorded tree is terminated at the cash-out',
            $pairs, 30 );
        _stop_quietly($tk_home) if _http_status($tk_port);
    }
    _kill_pairs($pairs);
}

# The failed-listing cell, from the blocking concern on
# the token delta: the cash-out's no-table guard covers
# the root's absence, but a root that stands while its
# stat cannot be read, or carries no boot-time line,
# yields an empty listing the cash-out cannot tell from
# a true one. Against that empty listing every record
# classifies as gone, the group signal goes out
# unvalidated, and the record is consumed - the outcome
# the boundary exists to prevent. The cell stages a
# recorded tree standing, then drives the cash-out
# in-process under a staged root whose stat carries no
# boot-time line (the unreadable-stat shape follows the
# same path: no boot time can be established, so the
# listing comes back empty), and judges that nothing is
# signalled and no record is consumed. The in-process
# drive is the same staging the token cell uses for the
# write side: the root is a package variable with no
# external hook, so it cannot be staged for a separate
# CLI process.
{
    my $fl_home = Local::WebSocketProbe::make_home();
    _write_fixtures($fl_home);
    my $fl_log = File::Spec->catfile( $fl_home, 'wscratch', 'ajaxstaged-fl.log' );
    my $driver = _spawn_self( $fl_home, $fl_log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $fl_home,
        DD1123_PROCFS_ROOT => '/proc',
        DD1123_AJAX        => 'tree.pl' );
    my $pairs = _await_census( $fl_home, 'tree', 3, 90 );
    ok( @$pairs >= 3, 'failed listing: the recorded tree is staged' );
    require Developer::Dashboard::PathRegistry;
    my $fl_paths = Developer::Dashboard::PathRegistry->new( home => $fl_home );
    my $dir = File::Spec->catdir( $fl_paths->state_root, 'ajax-spawns' );
    my @records;
    if ( opendir my $dh, $dir ) {
        @records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @records == 1, 'failed listing: the spawn record stands before the cash-out' )
      or diag( 'records standing: ' . scalar(@records) );
    my $record_file = @records == 1 ? File::Spec->catfile( $dir, $records[0] ) : undef;
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    my $badroot = File::Spec->catdir( $fl_home, 'wscratch', 'bad-procfs' );
    make_path($badroot);
    _write( File::Spec->catfile( $badroot, 'stat' ),
        "cpu  1 0 1 1 0 0 0 0 0 0\nintr 0\nctxt 0\nprocesses 1\nprocs_running 1\n" );
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $fl_paths );
    my $rm = bless { files => $files }, 'Developer::Dashboard::RuntimeManager';
    {
        local $Developer::Dashboard::RuntimeManager::PROCFS_ROOT = $badroot;
        $rm->_terminate_recorded_ajax_trees;
    }
    # A signal the cash-out did send needs its moment to
    # land before survival is judged: the cash-out's own
    # wait reads the same failed listing and returns at
    # once, so judging immediately would read a signalled
    # tree as standing.
    Time::HiRes::sleep(3);
    _judge_alive( 'failed listing: nothing is signalled against a listing that failed',
        $pairs );
    ok( defined $record_file && -f $record_file,
        'failed listing: no record is consumed against a listing that failed' );
    _kill_pairs($pairs);
}

# The escapee-plus-slow-exit cell, from CodeRabbit
# finding 4903465775, accepted on staged evidence: the
# cash-out's standing check and KILL gate read only the
# fresh process walks, never the pid and start-token
# pairs the initial census retained. A child that moves
# itself into its own process group at birth and then
# survives the TERM on a slow exit - its handler sleeps
# two minutes, far past every window in the cash-out -
# reparents to init when the root dies at the TERM step,
# and from that moment no fresh walk rooted at the
# worker, its group or its children can reach it: the
# standing check turns false, the KILL step is skipped,
# and the record is unlinked while the child runs. The
# cell stages exactly that combination through a real
# serve and a real stop, and judges the child terminated
# at the KILL step from the retained pair, and the
# record consumed only when nothing of its set stands.
{
    my $es_home = Local::WebSocketProbe::make_home();
    _write_fixtures($es_home);
    _configure_home_ws($es_home);
    my $es_port = _unique_free_port();
    my ( $ready, $master, $cli ) = _start_serve( $es_home, $es_port, 2, 'escslow' );
    ok( $ready, 'escapee plus slow exit: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ajax( $es_home, $es_port, 'escslow.pl', q{}, 'escslow', 2 );
        ok( @$pairs >= 2, 'escapee plus slow exit: the escaped child set is staged' );
        my ($root_pair)  = grep { $_->[2] eq 'escslow:A' } @$pairs;
        my ($child_pair) = grep { $_->[2] eq 'escslow:B' } @$pairs;
        require Developer::Dashboard::PathRegistry;
        my $es_paths = Developer::Dashboard::PathRegistry->new( home => $es_home );
        my $record_file = $root_pair
          ? File::Spec->catfile( $es_paths->state_root, 'ajax-spawns',
            "$root_pair->[0].record" )
          : undef;
        my $record_seen = 0;
        if ( defined $record_file ) {
            my $rdl = time() + 15;
            while ( time() < $rdl ) {
                _heartbeat( 'inline $rdl wait', $rdl - 15, 15 );
                if ( -f $record_file ) { $record_seen = 1; last; }
                Time::HiRes::sleep(0.25);
            }
        }
        ok( $record_seen,
            'escapee plus slow exit: the spawn record stands before the stop' );
        my $es_started = time();
        _run_form( $es_home, 'escslow-stop', 'stop' );
        _judge_dead( 'escapee plus slow exit: the root dies at the TERM step',
            $root_pair ? [$root_pair] : [], 10 );
        my $es_left = 30 - ( time() - $es_started );
        $es_left = 1 if $es_left < 1;
        _judge_dead(
            'escapee plus slow exit: the child that escaped the group and outlasts the TERM window is terminated at the KILL step',
            $child_pair ? [$child_pair] : [], $es_left );
        my $child_alive = $child_pair && _alive( $child_pair->[0], $child_pair->[1] );
        ok( $child_alive
              ? ( defined $record_file && -f $record_file )
              : ( defined $record_file && !-f $record_file ),
            'escapee plus slow exit: the record is consumed only when nothing of its set stands'
        );
        _kill_pairs($pairs);
        _stop_quietly($es_home) if _http_status($es_port);
    }
}

# The companion-start-failure cell, adjudicated accepted
# on staged evidence: the web process registers its
# companion teardown as the server's close hook only
# after the companion has started, so when the
# companion's start throws - here its port is occupied
# before the serve starts - the hook is never
# registered, and a signal-driven close of a foreground
# serve runs no teardown at all: the recorded saved-page
# trees the web-end sequence exists to terminate are
# left standing. The cell occupies the companion's port,
# starts a foreground serve, stages a recorded tree over
# the web side (which never needed the companion), sends
# the master a direct TERM, and judges the recorded
# trees terminated by the close.
{
    require IO::Socket::INET;
    _await_port_timewait_clear($wsport);
    my $ear = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => $wsport, Proto => 'tcp',
        Listen => 5, ReuseAddr => 0 );
    ok( $ear, 'companion-start failure: the companion port is occupied before the serve starts' );
    if ($ear) {
        # Web port only: the companion port is occupied on
        # purpose, by this cell's own ear.
        my $pre = _clear_port_holders( $port, $port )
          && _await_port_timewait_clear($port);
        diag('compfail: the web-port precondition did not settle') if !$pre;
        my ( $ready, $master, $cli ) = $pre ? _start_serve( $home, $port, 4, 'compfail', foreground => 1 ) : ( 0, undef, undef );
        ok( $ready && $master, 'companion-start failure: the foreground serve staged' );
        if ( $ready && $master ) {
            my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'tree.pl', q{}, 'tree', 3 );
            ok( @$pairs >= 3, 'companion-start failure: the recorded Ajax tree is staged' );
            my $master_pair = _pair( $master, 'compfail:master' );
            kill 'TERM', $master;
            _judge_dead( 'companion-start failure: a direct TERM ends the foreground serve',
                [$master_pair], 15 );
            _judge_dead(
                'companion-start failure: the recorded saved-page trees are terminated by the close even though the companion never started',
                $pairs, 30 );
            _kill_pairs($pairs);
            _stop_quietly($home) if _http_status($port);
        }
        close $ear;
    }
}

# The duplicate-TERM cell, adjudicated accepted on
# staged evidence: one stop can reach the same master by
# three sends in sequence - the saved pid, the listener
# list for the serve's port, and the title-pattern send
# - and nothing dedupes them, so the master is delivered
# the TERM once per route. The cell stages a fixture
# master that satisfies all three routes at once: it
# stands under the web process title, listens on the
# serve's port, and is the pid the fixture home's web
# state records; its TERM handler counts each delivery
# in a file and it otherwise stands until the stop's
# kill ladder ends it. One stop must deliver exactly one
# TERM.
{
    my $fm_home = Local::WebSocketProbe::make_home();
    _write_fixtures($fm_home);
    my $fm_port = _unique_free_port();
    my $count_file = File::Spec->catfile( $fm_home, 'wscratch', 'fakemaster-count.txt' );
    my $ready_file = File::Spec->catfile( $fm_home, 'wscratch', 'fakemaster-ready.txt' );
    my $fm_log     = File::Spec->catfile( $fm_home, 'wscratch', 'fakemaster.log' );
    my $fm_pid     = _spawn_self( $fm_home, $fm_log,
        DD1123_CHILD => 'fakemaster',
        DD1123_PORT  => $fm_port,
        DD1123_COUNT => $count_file,
        DD1123_READY => $ready_file );
    my $fm_ready = 0;
    {
        my $dl = time() + 30;
        while ( time() < $dl ) {
            _heartbeat( 'inline $dl wait', $dl - 30, 30 );
            if ( -f $ready_file ) { $fm_ready = 1; last; }
            Time::HiRes::sleep(0.25);
        }
    }
    ok( $fm_ready, 'duplicate TERM: the fixture master stands listening under the web title' );
    if ($fm_ready) {
        require Developer::Dashboard::PathRegistry;
        require Developer::Dashboard::JSON;
        my $fm_paths = Developer::Dashboard::PathRegistry->new( home => $fm_home );
        make_path( $fm_paths->state_root );
        _write(
            File::Spec->catfile( $fm_paths->state_root, 'web.json' ),
            Developer::Dashboard::JSON::json_encode(
                { pid => $fm_pid + 0, port => $fm_port + 0, host => '127.0.0.1' } ) );
        # Issue 479: title, listener and a tokenless record
        # prove nobody - that stop signals nothing. The same
        # master under its token-exact record is the control
        # the one-TERM judgement needs.
        _run_form( $fm_home, 'dupterm-unproven', 'stop' );
        my $unproven_deliveries = 0;
        if ( open my $ucf, '<', $count_file ) { $unproven_deliveries++ while <$ucf>; close $ucf; }
        ok( $unproven_deliveries == 0 && !process_exited($fm_pid),
            'duplicate TERM: the unproven titled listener under a tokenless record is never signalled' );
        ok( _record_own_serve( $fm_home, $fm_pid, $fm_port ),
            'duplicate TERM premise: the master token record stands' );
        _run_form( $fm_home, 'dupterm-stop', 'stop' );
        my $deliveries = 0;
        if ( open my $cf, '<', $count_file ) { $deliveries++ while <$cf>; close $cf; }
        is( $deliveries, 1,
            'duplicate TERM: one stop delivers exactly one TERM to the master across the saved pid, the listener list and the title-pattern send' )
          or diag("TERM deliveries recorded: $deliveries");
    }
    eval { kill 'KILL', $fm_pid };
}

# The zone-shifted token cell, ahead of the fix for
# CodeRabbit finding 4903789157 on PageRuntime: with the
# primary source absent, the token comes from the ps
# fallback, whose lstart the reader parses as UTC while
# ps prints it in the local zone - so a spawn under a
# shifted zone writes a token off by exactly the zone
# offset, and at a cash-out whose rows come from the
# primary source the record classifies recycled and the
# tree is left standing. The cell stages the token
# write under a zone thirteen hours east, through the
# token cell's own driver with a zone added, and judges
# the recorded tree terminated at a cash-out run with
# the root and the zone in their real places.
{
    my $zn_home = Local::WebSocketProbe::make_home();
    _write_fixtures($zn_home);
    _configure_home_ws($zn_home);
    my $zn_empty = File::Spec->catdir( $zn_home, 'wscratch', 'empty-procfs' );
    make_path($zn_empty);
    my $zn_log = File::Spec->catfile( $zn_home, 'wscratch', 'ajaxstaged-zn.log' );
    my $driver = _spawn_self( $zn_home, $zn_log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $zn_home,
        DD1123_PROCFS_ROOT => $zn_empty,
        DD1123_AJAX        => 'tree.pl',
        DD1123_TZ          => 'Pacific/Auckland' );
    my $pairs = _await_census( $zn_home, 'tree', 3, 90 );
    ok( @$pairs >= 3, 'zone token: the recorded tree is staged' );
    require Developer::Dashboard::PathRegistry;
    my $zn_paths = Developer::Dashboard::PathRegistry->new( home => $zn_home );
    my $zn_dir = File::Spec->catdir( $zn_paths->state_root, 'ajax-spawns' );
    my @zn_records;
    if ( opendir my $dh, $zn_dir ) {
        @zn_records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @zn_records == 1, 'zone token: a spawn record is written for the staged worker' )
      or diag( 'records standing: ' . scalar(@zn_records) );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    _judge_alive( 'zone token: the staged tree survives its spawner', $pairs );
    my $zn_port = _unique_free_port();
    my ( $ready, $master, $cli ) = _start_serve( $zn_home, $zn_port, 2, 'zone' );
    ok( $ready, 'zone token: the cash-out serve staged' );
    if ($ready) {
        _run_form( $zn_home, 'zone-stop', 'stop' );
        _judge_dead( 'zone token: the recorded tree is terminated at the cash-out',
            $pairs, 30 );
        _stop_quietly($zn_home) if _http_status($zn_port);
    }
    _kill_pairs($pairs);
}

# The boot-time-shift cell, ahead of the fix for
# CodeRabbit finding 4903789162 on PageRuntime: a
# record's token and a stop's rows both ride on the
# boot time - the token from the portable source, the
# rows from the process table's own stat - so a boot
# time that shifts between the spawn and the stop (a
# settimeofday moves it, as the finding's kernel note
# records) shifts every row's start by the same amount
# and the record classifies recycled against its own
# standing worker. The cell stages a recorded tree
# under the real root, then drives the cash-out
# in-process under a staged root whose stat carries a
# boot time one hour later, its per-pid stats copied
# from the real table, and judges the recorded tree
# validated and terminated. The in-process drive is
# the failed-listing cell's staging: the root is a
# package variable with no external hook.
{
    my $bt_home = Local::WebSocketProbe::make_home();
    _write_fixtures($bt_home);
    my $bt_log = File::Spec->catfile( $bt_home, 'wscratch', 'ajaxstaged-bt.log' );
    my $driver = _spawn_self( $bt_home, $bt_log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $bt_home,
        DD1123_PROCFS_ROOT => '/proc',
        DD1123_AJAX        => 'tree.pl' );
    my $pairs = _await_census( $bt_home, 'tree', 3, 90 );
    ok( @$pairs >= 3, 'boot-time shift: the recorded tree is staged' );
    require Developer::Dashboard::PathRegistry;
    my $bt_paths = Developer::Dashboard::PathRegistry->new( home => $bt_home );
    my $bt_dir = File::Spec->catdir( $bt_paths->state_root, 'ajax-spawns' );
    my @bt_records;
    if ( opendir my $dh, $bt_dir ) {
        @bt_records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @bt_records == 1, 'boot-time shift: the spawn record stands before the cash-out' )
      or diag( 'records standing: ' . scalar(@bt_records) );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    my $sroot = File::Spec->catdir( $bt_home, 'wscratch', 'shifted-procfs' );
    make_path($sroot);
    my $boot_text = '';
    if ( open my $bf, '<', '/proc/stat' ) {
        $boot_text = do { local $/; <$bf> };
        close $bf;
    }
    $boot_text =~ s/^btime (\d+)$/ 'btime ' . ( $1 + 3600 ) /me;
    _write( File::Spec->catfile( $sroot, 'stat' ), $boot_text );
    for my $pair (@$pairs) {
        my $pdir = File::Spec->catdir( $sroot, $pair->[0] );
        make_path($pdir);
        my $stat_text = '';
        if ( open my $sf, '<', "/proc/$pair->[0]/stat" ) {
            $stat_text = do { local $/; <$sf> };
            close $sf;
        }
        _write( File::Spec->catfile( $pdir, 'stat' ), $stat_text );
    }
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    my $bt_files = Developer::Dashboard::FileRegistry->new( paths => $bt_paths );
    my $bt_rm = bless { files => $bt_files }, 'Developer::Dashboard::RuntimeManager';
    {
        local $Developer::Dashboard::RuntimeManager::PROCFS_ROOT = $sroot;
        $bt_rm->_terminate_recorded_ajax_trees;
    }
    _judge_dead( 'boot-time shift: the recorded tree is still validated and terminated',
        $pairs, 10 );
    _kill_pairs($pairs);
}

# The token-lookup-throw cell, ahead of the fix for
# CodeRabbit finding 4903789164 on PageRuntime: the
# record's token lookup runs outside the record
# write's protection, so a lookup that throws kills
# the request after the spawn and before the
# streaming, and the worker is left to no one's
# cleanup. The throw cannot be staged inside a whole
# request - the spawn's open3 peaks at seven free
# descriptors and holds two, while the fallback's
# capture throws only at three free or fewer, and the
# temp-file machinery validates its directory and
# falls back to a sound one - so the cell stages it
# at the record seam in the driver process, with the
# descriptor limit set for the lookup alone, and
# judges that the call returns normally; a whole
# request served in the same driver stands as the
# guard that the driver streams and ends its worker
# normally, so the seam's red cannot be read as the
# driver's own failure.
{
    my $th_home = Local::WebSocketProbe::make_home();
    _write_fixtures($th_home);
    my $th_empty = File::Spec->catdir( $th_home, 'wscratch', 'empty-procfs' );
    make_path($th_empty);
    my $th_out = File::Spec->catfile( $th_home, 'wscratch', 'ajaxthrow.out' );
    my $th_log = File::Spec->catfile( $th_home, 'wscratch', 'ajaxthrow.log' );
    my $driver = _spawn_self( $th_home, $th_log,
        DD1123_CHILD       => 'ajaxthrow',
        DD1123_HOME        => $th_home,
        DD1123_PROCFS_ROOT => $th_empty,
        DD1123_AJAX        => 'leaflet.pl',
        DD1123_OUT         => $th_out );
    my %th;
    {
        my $dl = time() + 90;
        while ( time() < $dl ) {
            _heartbeat( 'inline $dl wait', $dl - 90, 90 );
            if ( -f $th_out && open my $of, '<', $th_out ) {
                while ( my $line = <$of> ) {
                    chomp $line;
                    $th{$1} = $2 if $line =~ /^(status|error|worker|worker_standing|record_died|record_file|limit_set|body)=(.*)$/;
                }
                close $of;
                last if defined $th{record_died};
            }
            Time::HiRes::sleep(0.25);
        }
    }
    ok( defined $th{worker}, 'token lookup throw: the staged driver ran' )
      or diag( 'driver log: ' . $th_log );
    ok( ( $th{status} || 0 ) == 200 && ( $th{error} || 'yes' ) eq 'no'
          && ( $th{body} || '' ) =~ /leaflet streamed/
          && ( $th{worker_standing} || 'yes' ) eq 'no',
        'token lookup throw: the guard request streams and its worker terminates normally in this driver' )
      or diag( 'status: ' . ( $th{status} || 'none' ) . ', error: ' . ( $th{error} || 'none' )
          . ', worker standing: ' . ( $th{worker_standing} || 'none' ) );
    ok( ( $th{limit_set} || 'no' ) eq 'yes',
        'token lookup throw: the descriptor limit was lowered as staged' );
    ok( ( $th{record_died} || 'yes' ) eq 'no',
        'token lookup throw: a token lookup that throws does not escape the record call' )
      or diag( 'the record call threw under descriptor exhaustion staged for the lookup' );
    ok( ( $th{record_file} || 'yes' ) eq 'no',
        'token lookup throw: the contained throw left no record for the staged worker, so the lookup was reached (evidence)' )
      or diag( 'a record stands for the staged worker: the lookup never reached the fallback throw' );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
}

# Issue 384, the spawn-record sweep: a record that
# carries retained pairs is the only link to a child an
# earlier stop retained, and PageRuntime's spawn sweep -
# run at every record call - reads only the worker's pid,
# group and start time, so a record whose worker and
# group are gone is unlinked with its pairs unread
# (CodeRabbit finding 4909683972). The block stages such
# a record by hand: a dead worker, its group gone, and a
# pair naming a live child standing in its own group. A
# fresh record call runs the sweep; the staged record
# must survive it.
{
    require Developer::Dashboard::GoRoutine;
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::PageRuntime;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $dir   = $files->ajax_spawn_records_dir;
    make_path($dir) if !-d $dir;
    my $rpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $rpair = _pair( $rpid, 'sweep:retained' );
    my $repoch = int( Developer::Dashboard::CollectorRunner->_process_creation_epoch_posix($rpid) );
    my $wpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'exit 0;' ], { process_group => 1 } );
    my $wepoch = int( Developer::Dashboard::CollectorRunner->_process_creation_epoch_posix($wpid) );
    Developer::Dashboard::GoRoutine::wait_process($wpid);
    my $recfile = File::Spec->catfile( $dir, "$wpid.record" );
    if ( open my $rf, '>', $recfile ) {
        print {$rf} "pid=$wpid\npgid=$wpid\nstarttime=$wepoch\nroot=$wpid\nsingleton=\npair=$rpid:$repoch\n";
        close $rf;
    }
    my $wpid2 = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'exit 0;' ], { process_group => 1 } );
    my $wepoch2 = int( Developer::Dashboard::CollectorRunner->_process_creation_epoch_posix($wpid2) );
    Developer::Dashboard::GoRoutine::wait_process($wpid2);
    my $controlfile = File::Spec->catfile( $dir, "$wpid2.record" );
    if ( open my $cf2, '>', $controlfile ) {
        print {$cf2} "pid=$wpid2\npgid=$wpid2\nstarttime=$wepoch2\nroot=$wpid2\nsingleton=\n";
        close $cf2;
    }
    my $spid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $pr = bless { paths => $paths }, 'Developer::Dashboard::PageRuntime';
    my $ok_call = eval {
        $pr->_record_saved_ajax_spawn(
            pid => $spid, process_group => $spid, singleton => '' );
        1;
    };
    ok( $ok_call, 'spawn-record sweep: the fresh record call returns' );
    ok( !-e $controlfile,
        'spawn-record sweep: a record without retained pairs is swept by the same call' );
    ok( -e $recfile,
        'spawn-record sweep: a record carrying retained pairs survives the spawn sweep' );
    ok( _alive( $rpair->[0], $rpair->[1] ),
        'spawn-record sweep: the retained child still stands' );
    unlink $recfile;
    unlink $controlfile;
    _kill_pairs( [ $rpair, _pair( $spid, 'sweep:fresh' ) ] );
}

# Issue 384, the recycled record: when the record pass's
# first scan finds the recorded worker's pid recycled,
# the record is unlinked at once, pair lines and all,
# before the retained-only path - which signals retained
# pairs under their own tokens for exactly this state -
# can reach it (CodeRabbit finding 4909684032). The
# block stages the state directly: a live unrelated
# process holding the recorded pid under a different
# token, and a pair naming a live retained child under
# its true token. The record pass must signal the child,
# and must not touch the unrelated process.
{
    require Developer::Dashboard::GoRoutine;
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $dir   = $files->ajax_spawn_records_dir;
    make_path($dir) if !-d $dir;
    my $rpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $rpair = _pair( $rpid, 'recycled:retained' );
    my $repoch = int( Developer::Dashboard::CollectorRunner->_process_creation_epoch_posix($rpid) );
    my $upid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $upair  = _pair( $upid, 'recycled:unrelated' );
    my $uepoch = int( Developer::Dashboard::CollectorRunner->_process_creation_epoch_posix($upid) );
    my $recfile = File::Spec->catfile( $dir, "$upid.record" );
    if ( open my $rf, '>', $recfile ) {
        # Issue 479: the recorded worker is the EARLIER
        # generation of the pid, standing before its own
        # retained child - a tree holds nobody older than
        # its worker, so a record stamped after the child
        # names no tree the child could belong to. The
        # record carries its runtime, home and ajax kind,
        # as the spawner wrote it.
        my $earlier = $repoch - 100000;
        print {$rf} "pid=$upid\npgid=$upid\nstarttime=$earlier\nroot=$upid\nsingleton=\n"
          . 'runtime=' . $paths->state_root . "\n"
          . 'home=' . $paths->home . "\nkind=ajax\npair=$rpid:$repoch\n";
        close $rf;
    }
    my $rm = bless { files => $files }, 'Developer::Dashboard::RuntimeManager';
    my $ok_call = eval { $rm->_terminate_recorded_ajax_trees; 1 };
    ok( $ok_call, 'recycled record: the record pass returns' );
    _judge_dead( 'recycled record: the retained child is signalled under its own token',
        [ $rpair ], 20 );
    ok( _alive( $upair->[0], $upair->[1] ),
        'recycled record: the unrelated process holding the recycled pid is not signalled' );
    unlink $recfile;
    _kill_pairs( [ $rpair, $upair ] );
}

# The legacy-ordering cell, ahead of the fix for
# CodeRabbit finding 4903789167 on RuntimeManager: a
# CLI stop's own sweeps can signal a recorded worker
# before any recorded census has run - the control
# side holds no companion, so its first census is the
# cash-out at the very end of its stop, and the web
# process's own census waits behind its companion
# teardown - and a worker killed in that window takes
# the only links to its out-of-group child with it:
# the child reparents, matches no group and carries
# no marker, and every later census walks past it.
# The cell stages a singleton worker with an
# out-of-group child that re-execs itself
# marker-less, holds a live producer family open
# beside it, stops through the real CLI form, and
# judges the child terminated. The recorded limit of
# this staging, measured on this platform: the sweep
# does not in fact select the titled worker here -
# once the worker takes its title, its spawn-time
# environment markers no longer read back from its
# process entry, and the finder's title scan passes
# over a worker whose markers do not read - so the
# worker falls only to a cash-out, whose census
# still finds the child through it. The race the
# finding names is therefore judged by this cell as
# a guard on its outcome - the recorded tree's
# out-of-group child terminated by the control-form
# stop - and by the finding's own staged evidence
# for the ordering itself. The sharper staging was
# also attempted, by the route of ending the web
# first: a serve's master and workers killed hard
# with the recorded worker, its out-of-group child
# and the spawn record all standing, then the
# control stop run against that state - the worker
# and the child died together inside the stop's
# first second, felled by the control stop's own
# cash-out census through the still-standing
# worker, and the record was consumed; the sweep
# still did not select the worker. Both routes
# measure the same wall, so the guard stands.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'escord' );
    ok( $ready, 'legacy ordering: the serve staged' );
    if ($ready) {
        ok( _await_companion( $home, $wsport ),
            'legacy ordering: the companion answered the warm-up subscription' );
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'escord.pl',
            'singleton=cs-escord', 'escord', 2 );
        ok( @$pairs >= 2, 'legacy ordering: the singleton worker and its out-of-group child are staged' );
        my ( $wdpid, $fam ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk1.parent',
            'ordfam', 'uo1', 'escord' );
        ok( @$fam >= 2, 'legacy ordering: the producer family is staged' );
        my ($child_pair) = grep { $_->[2] eq 'escord:B' } @$pairs;
        _run_form( $home, 'escord-stop', 'stop' );
        _judge_dead( 'legacy ordering: the out-of-group child is terminated by the stop',
            $child_pair ? [$child_pair] : [], 30 );
        _judge_dead( 'legacy ordering: the recorded worker is terminated by the stop',
            $pairs, 10 );
        _judge_dead( 'legacy ordering: the producer family is terminated by the stop',
            $fam, 10 );
        _kill_pairs($pairs);
        _kill_pairs($fam);
        _stop_quietly($home) if _http_status($port);
    }
}

# The newline-census cell, ahead of the fix for
# CodeRabbit finding 4903789174 on RuntimeManager: the
# process table's read takes the first line of a
# process's stat, and a process name carrying a
# newline ends that line before the name's closing
# parenthesis, so the row is dropped whole - a child
# in its own group, reachable only through the census,
# is invisible to every walk the cash-out makes. The
# cell stages a recorded tree whose out-of-group
# child renames itself with a newline, stops through
# the real CLI form, and judges the child terminated.
# The file's own stat readers read the whole stat for
# the same reason; with a first-line read the cell
# could not judge its own child.
{
    my $nl_home = Local::WebSocketProbe::make_home();
    _write_fixtures($nl_home);
    _configure_home_ws($nl_home);
    my $nl_port = _unique_free_port();
    my ( $ready, $master, $cli ) = _start_serve( $nl_home, $nl_port, 2, 'escnl' );
    ok( $ready, 'newline census: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ajax( $nl_home, $nl_port, 'escnl.pl', q{}, 'escnl', 2 );
        ok( @$pairs >= 2, 'newline census: the tree and its renamed child are staged' );
        my ($child_pair) = grep { $_->[2] eq 'escnl:B' } @$pairs;
        _run_form( $nl_home, 'escnl-stop', 'stop' );
        _judge_dead( 'newline census: the child with a newline in its name is terminated by the stop',
            $child_pair ? [$child_pair] : [], 30 );
        _judge_dead( 'newline census: the recorded worker is terminated by the stop',
            $pairs, 10 );
        _kill_pairs($pairs);
        _stop_quietly($nl_home) if _http_status($nl_port);
    }
}

# The recycled cells' table hand, as a rendezvous
# rather than a timed helper process. The first shape
# spawned a helper that slept two seconds and then
# rewrote the staged root, and judged the cash-out
# outlasted its done marker by a second; on a loaded
# Muse VM (proof 1270) the helper was starved past
# the whole cash-out - the swap landed at the
# cash-out's own closing second - so the evidence
# premise went red on scheduling luck, and even green
# it only inferred consumption from two whole-second
# clocks. This probe, on the record-reread probe's
# precedent below, holds no clock at all: the real
# cash-out runs whole, its real listing read and its
# real signal send are wrapped and otherwise
# untouched, and the swap is keyed to the cash-out's
# own steps. A TERM the cash-out actually sends to
# the recorded tree arms the swap; the very next
# listing the cash-out takes first rewrites the
# staged root synchronously, in this process, and
# only then reads it - so that listing cannot return
# the old table, and every later pass (the wait
# loop's re-walks, the KILL step's own listing, the
# settle) reads the recycled world. The wrapper also
# records what each listing in fact carried: the
# recorded worker under its own token with no
# presented child before the swap, and after it the
# worker's pid under the unrelated process's token
# with the child presented as its descendant. The
# evidence the cells judge is those records, never a
# time: a cash-out that sends the tree no TERM, or
# takes no listing after it, or is handed a listing
# the swap did not reach, leaves the evidence red -
# the premise stays load-bearing, it is only no
# longer a race. The cash-out does list again by its
# own shape (the wait loop while anything stands,
# and the KILL step's listing unconditionally), so
# the rendezvous is achievable without the cell
# driving any pass itself.
package D2RecycledTableProbe;
use parent 'Developer::Dashboard::RuntimeManager';

sub _gated_kill {
    my ( $self, $sig, $proof, @pids ) = @_;
    my $sent = $self->SUPER::_gated_kill( $sig, $proof, @pids );
    my $swap = $self->{_probe_swap};
    if ( $swap
        && $sig eq 'TERM'
        && $sent
        && !defined $self->{_probe_term_after_listings}
        && grep { $_ == $swap->{worker} || $_ == $swap->{descendant} } @pids )
    {
        $self->{_probe_term_after_listings} = $self->{_probe_listings} || 0;
    }
    return $sent;
}

sub _probe_rewrite_table {
    my ($self) = @_;
    my $swap = $self->{_probe_swap} or return 0;
    opendir my $dh, $swap->{from} or return 0;
    my @entries = grep {/^\d+\z/} readdir $dh;
    closedir $dh;
    return 0 if !@entries;
    for my $entry (@entries) {
        my $sfile = File::Spec->catfile( $swap->{from}, $entry, 'stat' );
        open my $sf, '<', $sfile or return 0;
        my $text = do { local $/; <$sf> };
        close $sf;
        return 0 if !defined $text || $text eq q{};
        my $ddir = File::Spec->catdir( $swap->{to}, $entry );
        File::Path::make_path($ddir);
        open my $df, '>', File::Spec->catfile( $ddir, 'stat' ) or return 0;
        print {$df} $text;
        close $df or return 0;
    }
    return 1;
}

sub _proc_tree_rows {
    my $self = shift;
    $self->{_probe_listings} = ( $self->{_probe_listings} || 0 ) + 1;
    if ( defined $self->{_probe_term_after_listings}
        && !defined $self->{_probe_swapped_at}
        && $self->_probe_rewrite_table )
    {
        $self->{_probe_swapped_at} = $self->{_probe_listings};
    }
    my $rows = $self->SUPER::_proc_tree_rows;
    my $swap = $self->{_probe_swap};
    if ( $swap && $rows ) {
        my %by_pid = map { $_->{pid} => $_ } @$rows;
        my $worker = $by_pid{ $swap->{worker} };
        my $child  = $by_pid{ $swap->{child} };
        if ( !defined $self->{_probe_swapped_at} ) {
            $self->{_probe_pre_swap} = 1
              if $worker
              && defined $worker->{ticks}
              && $worker->{ticks} == $swap->{worker_ticks}
              && !$child;
        }
        elsif ( $worker
            && defined $worker->{ticks}
            && $worker->{ticks} == $swap->{recycled_ticks}
            && $child
            && $child->{ppid} == $swap->{worker}
            && defined $child->{ticks}
            && $child->{ticks} == $swap->{child_ticks} )
        {
            $self->{_probe_consumed} = ( $self->{_probe_consumed} || 0 ) + 1;
            $self->{_probe_first_consumed} = $self->{_probe_listings}
              if !defined $self->{_probe_first_consumed};
        }
    }
    return $rows;
}

package main;

# Whether a recycled cell's rendezvous in fact ran:
# a pre-swap listing carrying the recorded worker,
# the cash-out's own TERM to that tree, and the first
# listing after that TERM - not some later one, so
# no pass after the TERM judged the old table -
# carrying the recycled pid and its presented child.
# Returns the verdict and, for the diagnostic, the
# probe's records in one line.
sub _recycled_swap_evidence {
    my ($rm) = @_;
    my $term  = $rm->{_probe_term_after_listings};
    my $first = $rm->{_probe_first_consumed};
    my $ok    = ( $rm->{_probe_pre_swap}
          && defined $term
          && defined $first
          && $first == $term + 1 ) ? 1 : 0;
    my $line = join( ', ',
        'listings=' . ( $rm->{_probe_listings} || 0 ),
        'pre-swap=' . ( $rm->{_probe_pre_swap} ? 'yes' : 'no' ),
        'term-after-listing=' . ( defined $term ? $term : 'never' ),
        'swapped-at='
          . ( defined $rm->{_probe_swapped_at} ? $rm->{_probe_swapped_at} : 'never' ),
        'first-consumed=' . ( defined $first ? $first : 'never' ),
        'consumed=' . ( $rm->{_probe_consumed} || 0 ) );
    return ( $ok, $line );
}

# The recycled-pid cell, ahead of the fix for the
# review body's additional finding on the record
# cash-out: the passes after the first re-census and
# signal on pids alone, without revalidating the
# record's token, so a worker pid recycled inside
# the signal window admits the replacement's
# children as roots by the parent rule, and the
# record's group id can be signalled into a group
# that no longer belongs to the tree. A real
# recycling cannot be forced on this platform - the
# next-pid control is read-only here and the pid
# space is far too large to cycle - so the cell
# stages the cash-out in-process against the
# configurable process-table root, on the
# failed-listing cell's precedent: a recorded tree
# staged under the real root, the cash-out driven
# under a staged root that first copies the real
# table for the recorded pids, and the rendezvous
# probe above, which rewrites the staged root at
# the first listing after the cash-out's own TERM
# so the worker's pid stands there under an
# unrelated process's own start token, with that
# process's child presented as the recycled pid's
# descendant. The worker itself exits at the first
# pass's signal, which was validated and is not
# judged; the cell judges the unrelated child and
# the unrelated process never signalled, and a
# validated out-of-group descendant of the real
# tree still signalled in the same cash-out.
{
    my $rc_home = Local::WebSocketProbe::make_home();
    _write_fixtures($rc_home);
    my $rc_log = File::Spec->catfile( $rc_home, 'wscratch', 'ajaxstaged-rc.log' );
    my $driver = _spawn_self( $rc_home, $rc_log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $rc_home,
        DD1123_PROCFS_ROOT => '/proc',
        DD1123_AJAX        => 'recyc.pl' );
    my $pairs = _await_census( $rc_home, 'recyc', 2, 90 );
    ok( @$pairs >= 2, 'recycled pid: the recorded tree is staged' );
    my ($w_pair) = grep { $_->[2] eq 'recyc:W' } @$pairs;
    my ($d_pair) = grep { $_->[2] eq 'recyc:D' } @$pairs;
    require Developer::Dashboard::PathRegistry;
    my $rc_paths = Developer::Dashboard::PathRegistry->new( home => $rc_home );
    my $rc_dir = File::Spec->catdir( $rc_paths->state_root, 'ajax-spawns' );
    my @rc_records;
    if ( opendir my $dh, $rc_dir ) {
        @rc_records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @rc_records == 1, 'recycled pid: the spawn record stands before the cash-out' )
      or diag( 'records standing: ' . scalar(@rc_records) );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    my $u_pid = Developer::Dashboard::GoRoutine::spawn( [ $PERL, '-e', 'sleep 600;' ], {} );
    my $c_pid = Developer::Dashboard::GoRoutine::spawn( [ $PERL, '-e', 'sleep 600;' ], {} );
    my $u_pair = [ $u_pid, _start_token($u_pid), 'recyc:U' ];
    my $c_pair = [ $c_pid, _start_token($c_pid), 'recyc:C' ];
    ok( $u_pair->[1] && $c_pair->[1],
        'recycled pid: the unrelated process and its child are staged' );
    my $sroot = File::Spec->catdir( $rc_home, 'wscratch', 'recyc-procfs' );
    make_path($sroot);
    my $boot_text = '';
    if ( open my $bf, '<', '/proc/stat' ) {
        $boot_text = do { local $/; <$bf> };
        close $bf;
    }
    _write( File::Spec->catfile( $sroot, 'stat' ), $boot_text );
    my %real_stat;
    for my $pid ( $w_pair->[0], $d_pair->[0], $u_pid, $c_pid ) {
        if ( open my $sf, '<', "/proc/$pid/stat" ) {
            $real_stat{$pid} = do { local $/; <$sf> };
            close $sf;
        }
    }
    for my $pair ( $w_pair, $d_pair ) {
        my $pdir = File::Spec->catdir( $sroot, $pair->[0] );
        make_path($pdir);
        _write( File::Spec->catfile( $pdir, 'stat' ), $real_stat{ $pair->[0] } );
    }
    my $payload = File::Spec->catdir( $rc_home, 'wscratch', 'recyc-payload' );
    {
        my $wdir = File::Spec->catdir( $payload, $w_pair->[0] );
        make_path($wdir);
        my $wstat = $real_stat{$u_pid};
        $wstat =~ s/^\d+/$w_pair->[0]/;
        _write( File::Spec->catfile( $wdir, 'stat' ), $wstat );
        my $cdir = File::Spec->catdir( $payload, $c_pid );
        make_path($cdir);
        my $cstat = $real_stat{$c_pid};
        my $rp = rindex( $cstat, ')' );
        my @f = split ' ', substr( $cstat, $rp + 2 );
        $f[1] = $w_pair->[0];
        $cstat = substr( $cstat, 0, $rp + 2 ) . join( ' ', @f ) . "\n";
        _write( File::Spec->catfile( $cdir, 'stat' ), $cstat );
    }
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    my $rc_files = Developer::Dashboard::FileRegistry->new( paths => $rc_paths );
    my $rc_rm = bless { files => $rc_files, _probe_swap => {
            from           => $payload,
            to             => $sroot,
            worker         => $w_pair->[0],
            descendant     => $d_pair->[0],
            child          => $c_pid,
            worker_ticks   => $w_pair->[1],
            recycled_ticks => $u_pair->[1],
            child_ticks    => $c_pair->[1],
        } },
      'D2RecycledTableProbe';
    {
        local $Developer::Dashboard::RuntimeManager::PROCFS_ROOT = $sroot;
        $rc_rm->_terminate_recorded_ajax_trees;
    }
    my ( $swap_seen, $swap_line ) = _recycled_swap_evidence($rc_rm);
    ok( $swap_seen,
        'recycled pid: a later listing consumed the swapped table before the judgements (evidence)' )
      or diag("swap rendezvous: $swap_line");
    _judge_alive( 'recycled pid: the child presented under the recycled pid is not signalled',
        [$c_pair], 5 );
    _judge_alive( 'recycled pid: the unrelated process is not signalled',
        [$u_pair], 5 );
    _judge_dead( 'recycled pid: the validated out-of-group descendant is still signalled',
        $d_pair ? [$d_pair] : [], 10 );
    _kill_pairs( [ $w_pair, $d_pair ] );
    _kill_pairs( [ $u_pair, $c_pair ] );
}

# The wait loop's own admission, judged by timing,
# ahead of the fix for the same finding's first
# clause: inside the cash-out's five-second window
# the re-walk admits fresh roots and targets and
# TERMs them on admission, by pid alone - so a pid
# presented to the re-walk under a recycled identity
# is signalled at the TERM step, long before the
# KILL step the revalidation belongs to. The cell
# stages the recycled cell's world (a recorded tree
# under a staged root, the table swapped inside the
# window so the worker's pid stands under an
# unrelated token with that process's child
# presented as its descendant) and adds a death
# clock: a watcher records when the presented child
# dies and when the validated TERM-ignoring
# descendant dies, the descendant's death marking
# the KILL step. A child felled well before that
# mark was felled at the TERM step, on admission.
{
    my $rc_home = Local::WebSocketProbe::make_home();
    _write_fixtures($rc_home);
    my $rc_log = File::Spec->catfile( $rc_home, 'wscratch', 'ajaxstaged-rc7.log' );
    my $driver = _spawn_self( $rc_home, $rc_log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $rc_home,
        DD1123_PROCFS_ROOT => '/proc',
        DD1123_AJAX        => 'recyc.pl' );
    my $pairs = _await_census( $rc_home, 'recyc', 2, 90 );
    ok( @$pairs >= 2, 'wait-loop admission: the recorded tree is staged' );
    my ($w_pair) = grep { $_->[2] eq 'recyc:W' } @$pairs;
    my ($d_pair) = grep { $_->[2] eq 'recyc:D' } @$pairs;
    require Developer::Dashboard::PathRegistry;
    my $rc_paths = Developer::Dashboard::PathRegistry->new( home => $rc_home );
    my $rc_dir = File::Spec->catdir( $rc_paths->state_root, 'ajax-spawns' );
    my @rc_records;
    if ( opendir my $dh, $rc_dir ) {
        @rc_records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @rc_records == 1, 'wait-loop admission: the spawn record stands before the cash-out' )
      or diag( 'records standing: ' . scalar(@rc_records) );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    my $u_pid = Developer::Dashboard::GoRoutine::spawn( [ $PERL, '-e', 'sleep 600;' ], {} );
    my $c_pid = Developer::Dashboard::GoRoutine::spawn( [ $PERL, '-e', 'sleep 600;' ], {} );
    my $u_pair = [ $u_pid, _start_token($u_pid), 'recyc:U' ];
    my $c_pair = [ $c_pid, _start_token($c_pid), 'recyc:C' ];
    ok( $u_pair->[1] && $c_pair->[1],
        'wait-loop admission: the unrelated process and its child are staged' );
    my $sroot = File::Spec->catdir( $rc_home, 'wscratch', 'recyc7-procfs' );
    make_path($sroot);
    my $boot_text = '';
    if ( open my $bf, '<', '/proc/stat' ) {
        $boot_text = do { local $/; <$bf> };
        close $bf;
    }
    _write( File::Spec->catfile( $sroot, 'stat' ), $boot_text );
    my %real_stat;
    for my $pid ( $w_pair->[0], $d_pair->[0], $u_pid, $c_pid ) {
        if ( open my $sf, '<', "/proc/$pid/stat" ) {
            $real_stat{$pid} = do { local $/; <$sf> };
            close $sf;
        }
    }
    for my $pair ( $w_pair, $d_pair ) {
        my $pdir = File::Spec->catdir( $sroot, $pair->[0] );
        make_path($pdir);
        _write( File::Spec->catfile( $pdir, 'stat' ), $real_stat{ $pair->[0] } );
    }
    my $payload = File::Spec->catdir( $rc_home, 'wscratch', 'recyc7-payload' );
    {
        my $wdir = File::Spec->catdir( $payload, $w_pair->[0] );
        make_path($wdir);
        my $wstat = $real_stat{$u_pid};
        $wstat =~ s/^\d+/$w_pair->[0]/;
        _write( File::Spec->catfile( $wdir, 'stat' ), $wstat );
        my $cdir = File::Spec->catdir( $payload, $c_pid );
        make_path($cdir);
        my $cstat = $real_stat{$c_pid};
        my $rp = rindex( $cstat, ')' );
        my @f = split ' ', substr( $cstat, $rp + 2 );
        $f[1] = $w_pair->[0];
        $cstat = substr( $cstat, 0, $rp + 2 ) . join( ' ', @f ) . "\n";
        _write( File::Spec->catfile( $cdir, 'stat' ), $cstat );
    }
    my $watch_out = File::Spec->catfile( $rc_home, 'wscratch', 'watchpair.out' );
    my $watch_start = File::Spec->catfile( $rc_home, 'wscratch', 'watchpair.start' );
    my $watch_log = File::Spec->catfile( $rc_home, 'wscratch', 'watchpair.log' );
    my $watcher = _spawn_self( $rc_home, $watch_log,
        DD1123_CHILD       => 'watchpair',
        DD1123_WATCH_C     => $c_pid,
        DD1123_WATCH_D     => $d_pair ? $d_pair->[0] : 0,
        DD1123_WATCH_OUT   => $watch_out,
        DD1123_WATCH_START => $watch_start );
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    require Time::HiRes;
    my $rc_files = Developer::Dashboard::FileRegistry->new( paths => $rc_paths );
    my $rc_rm = bless { files => $rc_files, _probe_swap => {
            from           => $payload,
            to             => $sroot,
            worker         => $w_pair->[0],
            descendant     => $d_pair->[0],
            child          => $c_pid,
            worker_ticks   => $w_pair->[1],
            recycled_ticks => $u_pair->[1],
            child_ticks    => $c_pair->[1],
        } },
      'D2RecycledTableProbe';
    _write( $watch_start, sprintf( "%.3f\n", Time::HiRes::time() ) );
    {
        local $Developer::Dashboard::RuntimeManager::PROCFS_ROOT = $sroot;
        $rc_rm->_terminate_recorded_ajax_trees;
    }
    my ( $swap_seen, $swap_line ) = _recycled_swap_evidence($rc_rm);
    ok( $swap_seen,
        'wait-loop admission: a later listing consumed the swapped table before the judgements (evidence)' )
      or diag("swap rendezvous: $swap_line");
    _await_exit( $watcher, 30 );
    my %death;
    if ( open my $wf, '<', $watch_out ) {
        while ( my $line = <$wf> ) {
            $death{$1} = $2 + 0 if $line =~ /^([CD]) ([0-9.]+)/;
        }
        close $wf;
    }
    ok( defined $death{D},
        'wait-loop admission: the validated descendant was felled, marking the KILL step' )
      or diag( 'death clock: ' . join( ', ', map { "$_=$death{$_}" } keys %death ) );
    my $mark = defined $death{D} ? $death{D} : 5.0;
    ok( !defined $death{C} || $death{C} >= $mark - 1,
        'wait-loop admission: the presented child is not felled at the TERM step, before the KILL step' )
      or diag( "death clock: C at $death{C}s against the KILL mark at ${mark}s" );
    _judge_alive( 'wait-loop admission: the unrelated process is not signalled',
        [$u_pair] );
    _kill_pairs( [ $w_pair, $d_pair ] );
    _kill_pairs( [ $u_pair, $c_pair ] );
}

# The signal step's own revalidation, at unit level,
# ahead of the fix for the same review finding in its
# precise form: _signal_ajax_record checks its
# retained pairs against the listing it is given, but
# the target pairs passed in from an earlier census
# are signalled by pid alone, with no token check
# against that final listing - so a target admitted
# for a process that has since died, its pid now held
# by an unrelated process, takes the signal meant for
# the dead one. The function takes its listing as an
# argument, so the cell stages exactly that: two live
# processes admitted as targets under one token, and
# a final listing in which the first pid stands
# under a different token (the pid recycled inside
# the window) and the second still stands under the
# admitted token. The cell judges the recycled pid's
# holder never signalled, and the still-validated
# target signalled in the same call.
{
    require Developer::Dashboard::RuntimeManager;
    my $p_pid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $q_pid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $p_pair = [ $p_pid, _start_token($p_pid), 'signal:P' ];
    my $q_pair = [ $q_pid, _start_token($q_pid), 'signal:Q' ];
    ok( $p_pair->[1] && $q_pair->[1],
        'signal revalidation: the two target processes are staged' );
    my $admitted = $q_pair->[1];
    my $rows = [
        { pid => $p_pid, ppid => 1, pgid => $p_pid, state => 'S',
          started => $p_pair->[1] },
        { pid => $q_pid, ppid => 1, pgid => $q_pid, state => 'S',
          started => $admitted },
    ];
    # The record's own pid and group name a dead
    # generation staged for the purpose (CodeRabbit
    # finding 4915495273): the signal step fires a real
    # KILL at the record's group when its state reads
    # gone, and a fabricated number could be a live
    # group's - a reaped pid's group has no members by
    # construction.
    my $gone_pid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    kill 'KILL', $gone_pid;
    eval { Developer::Dashboard::GoRoutine::wait_process($gone_pid) };
    my $rec = { pid => $gone_pid, pgid => $gone_pid, starttime => $admitted - 100 };
    my $targets = [ [ $p_pid, $admitted - 100 ], [ $q_pid, $admitted ] ];
    my $rm = bless {}, 'Developer::Dashboard::RuntimeManager';
    $rm->_signal_ajax_record( $rows, $rec, $targets, 'KILL', getpgrp() );

    # A signal in flight needs its window before a
    # survival judgement means anything: without the
    # settle, the judgement can read a process the
    # signal has already claimed but not yet felled,
    # and pass on a death already delivered.
    sleep 2;
    _judge_alive(
        'signal revalidation: a target pid recycled inside the window is not signalled on its old token',
        [$p_pair] );
    _judge_dead(
        'signal revalidation: a target still standing under its admitted token is signalled',
        [$q_pair], 5 );
    _kill_pairs( [ $p_pair, $q_pair ] );
}

# The composed round's product pins (CodeRabbit
# review 6333737492, the surviving findings staged
# against the composed tree): four behaviours the
# composed product still owes, each pinned ahead of
# its fix.

package D2WebEndProbe;
use parent 'Developer::Dashboard::RuntimeManager';

sub _terminate_recorded_ajax_trees {
    my $self = shift;
    $self->{_probe_escape}
      = ( $SIG{TERM} && ref $SIG{TERM} eq 'CODE' ) ? 1 : 0;
    return 1;
}

sub _stop_websocket_companion { return 1; }

package D2WebEndEscapeProbe;
use parent 'Developer::Dashboard::RuntimeManager';

# The escape cash-out probe (finding 4923131945):
# the termination call appends its events, raises
# TERM against its own process on the first call
# only, and the shutdown path's pre-exit steps are
# recorders, so the events file shows whether the
# escape cashed the recorded trees out before the
# real _shutdown_web reaches its POSIX exit.
our $EVENTS;
our $CALLS = 0;

sub _note {
    my ($what) = @_;
    if ( $EVENTS && open my $fh, '>>', $EVENTS ) {
        print {$fh} "$what\n";
        close $fh;
    }
}

sub _terminate_recorded_ajax_trees {
    _note('TERM-CALL');
    $CALLS++;
    if ( $CALLS == 1 ) { kill 'TERM', $$; }
    _note('TERM-RETURNED');
    return 1;
}

sub _stop_websocket_companion { return 1; }

sub _terminate_serve_children_before_exit {
    _note('SERVE-CHILDREN');
    return 1;
}

sub _write_web_state { _note('STATE-WRITE'); return 1; }

sub web_state { return {}; }

package D2RecordRereadProbe;
use parent 'Developer::Dashboard::RuntimeManager';

sub _proc_tree_rows {
    my $self = shift;
    $self->{_probe_listings} = ( $self->{_probe_listings} || 0 ) + 1;
    if ( $self->{_probe_listings} == 2 && $self->{_probe_record_b} ) {
        my $rec = delete $self->{_probe_record_b};
        if ( open my $rf, '>', $rec->{file} ) {
            print {$rf} $rec->{text};
            close $rf;
        }
    }
    return $self->SUPER::_proc_tree_rows;
}

package main;

{
    # Finding 4915494862: the companion branch of the
    # web end installs its signal escape before the
    # tree termination; the no-companion branch runs
    # the same termination with no escape installed,
    # so a TERM landing inside it takes the default
    # disposition instead of the graceful shutdown.
    my $nc = bless {}, 'D2WebEndProbe';
    $nc->_stop_companion_before_web_end;
    ok( $nc->{_probe_escape},
        'web end escape: the no-companion branch runs the tree termination under the signal escape' );
    my $wc = bless { websocket_server => 1 }, 'D2WebEndProbe';
    $wc->_stop_companion_before_web_end;
    ok( $wc->{_probe_escape},
        'web end escape: the companion branch runs under the signal escape (control)' );
}

{
    # Finding 4923131945 (Q, review 6343004255): the
    # escape installed for the fix above routes a
    # second signal through _shutdown_web, which
    # terminates the serve children and exits without
    # ever cashing out the recorded Ajax trees - so a
    # signal landing inside the no-companion branch's
    # termination abandons the records it had not
    # reached. The staging runs in a child, because
    # the escape's exit is a real POSIX exit: the
    # child's probe termination raises TERM against
    # its own process mid-call, and the events file
    # shows the order the escape took.
    my $ehome   = File::Temp::tempdir( CLEANUP => 1 );
    my $eevents = File::Spec->catfile( $ehome, 'escape-events.txt' );
    my $elog    = File::Spec->catfile( $ehome, 'escape-child.log' );
    my $epid    = _spawn_self( $ehome, $elog,
        DD1123_CHILD => 'webendescape', DD1123_EVENTS => $eevents );
    my $edone = _await_exit( $epid, 60 );
    my $estatus = $edone ? eval { wait_process($epid) } : undef;
    my @eevents;
    if ( open my $ef, '<', $eevents ) {
        @eevents = map { my $l = $_; $l =~ s/\s+\z//; $l } <$ef>;
        close $ef;
    }
    ok( $edone && defined $estatus && $estatus == 0,
        'web end escape cash-out: the child took the escape exit (control)' );
    ok( ( grep { $_ eq 'SERVE-CHILDREN' } @eevents ) == 1,
        'web end escape cash-out: the mid-termination signal reached the escape (premise)' );
    is( scalar( grep { $_ eq 'TERM-CALL' } @eevents ), 2,
        'web end escape cash-out: the escape cashes out the recorded trees before exiting' );
}

{
    # Finding 4915494921: the tree termination reads
    # the record directory once at entry. A record
    # published after entry - a spawn inside the stop
    # window - is never acted on by the call, however
    # long the escalation runs. Worker A ignores TERM
    # so the escalation runs its full window with the
    # listing re-read inside it; the probe publishes
    # record B on the second listing.
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::FileRegistry;
    my $pdir = Developer::Dashboard::FileRegistry->new( paths => $paths )
      ->ajax_spawn_records_dir;
    File::Path::make_path($pdir) if !-d $pdir;
    my $apid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', '$SIG{TERM} = q{IGNORE}; sleep 600;' ],
        { process_group => 1 } );
    my $apair = _pair( $apid, 'reread:A' );
    my $aepoch = int( Developer::Dashboard::CollectorRunner
          ->_process_creation_epoch_posix($apid) );
    my $afile = File::Spec->catfile( $pdir, "$apid.record" );
    if ( open my $af, '>', $afile ) {
        print {$af} "pid=$apid\npgid=$apid\nstarttime=$aepoch\nroot=$apid\nsingleton=\n";
        close $af;
    }
    my $bpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $bpair = _pair( $bpid, 'reread:B' );
    my $bepoch = int( Developer::Dashboard::CollectorRunner
          ->_process_creation_epoch_posix($bpid) );
    my $bfile = File::Spec->catfile( $pdir, "$bpid.record" );
    my $prm = bless {
        paths => $paths,
        files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
        _probe_record_b => {
            file => $bfile,
            text => "pid=$bpid\npgid=$bpid\nstarttime=$bepoch\nroot=$bpid\nsingleton=\n",
        },
      },
      'D2RecordRereadProbe';
    $prm->_terminate_recorded_ajax_trees;
    _judge_dead(
        'record re-read: the tree standing at entry is terminated (control)',
        [$apair], 10 );
    _judge_dead(
        'record re-read: a record published after the termination began is acted on in the same call',
        [$bpair], 10 );
    _kill_pairs( [ $apair, $bpair ] );
    unlink $afile;
    unlink $bfile;
}

{
    # Finding 4915495003: the record state reads a
    # zombie row as gone with no token comparison, so
    # a record whose pid was recycled - the zombie
    # standing there being a later generation that
    # already exited - is consumed as gone and its
    # retained pairs are never reached.
    my $zpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    require Developer::Dashboard::CollectorRunner;
    my $zepoch = int( Developer::Dashboard::CollectorRunner
          ->_process_creation_epoch_posix($zpid) );
    kill 'KILL', $zpid;
    # The bounded wait for the zombie state (CodeRabbit
    # finding 4921651417): a fixed sleep establishes
    # nothing about when the kill lands, and on a loaded
    # box the listing can still show the child live,
    # failing the premise below and inverting the two
    # assertions' evidence. Poll the listing until the
    # row shows Z; the child stays unreaped until both
    # assertions finish, and the reap stands after them.
    my $zrm = bless {}, 'Developer::Dashboard::RuntimeManager';
    my $zrows;
    my ($zrow);
    my $zdeadline = time() + 10;
    while ( time() < $zdeadline ) {
        _heartbeat( 'inline $zdeadline wait', $zdeadline - 10, 10 );
        $zrows = $zrm->_proc_tree_rows;
        ($zrow) = grep { $_->{pid} == $zpid } @$zrows;
        last if $zrow && ( $zrow->{state} || q{} ) eq 'Z';
        Time::HiRes::sleep(0.25);
    }
    ok( $zrow && ( $zrow->{state} || q{} ) eq 'Z',
        'zombie state: the killed worker stands as a zombie in the listing (premise)' );
    ok( $zrm->_ajax_record_state( $zrows,
            { pid => $zpid, starttime => $zepoch } ) eq 'gone',
        'zombie state: a zombie of the recorded generation reads gone (control)' );
    ok( $zrm->_ajax_record_state( $zrows,
            { pid => $zpid, starttime => $zepoch + 5000 } ) ne 'gone',
        'zombie state: a zombie whose token fails the record does not read gone' );
    eval { Developer::Dashboard::GoRoutine::wait_process($zpid) };
}

{
    # Finding 4915494939: on Windows every signal the
    # product sends runs the forced taskkill, TERM
    # included, so no Windows tree ever sees the
    # graceful step. The platform is faked at the
    # product's own seam and the command is a planted
    # recorder on the path, so the pin judges the
    # arguments each signal is sent with.
    my $tkdir = File::Temp::tempdir( CLEANUP => 1 );
    my $tklog = File::Spec->catfile( $tkdir, 'taskkill.args' );
    my $tkbin = File::Spec->catfile( $tkdir, 'taskkill' );
    if ( open my $tf, '>', $tkbin ) {
        print {$tf} "#!/bin/sh\necho \"\$@\" >> \"$tklog\"\nexit 0\n";
        close $tf;
    }
    chmod 0755, $tkbin;
    my $wpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $wpair = _pair( $wpid, 'winsig:target' );
    my $wrm = bless {}, 'Developer::Dashboard::RuntimeManager';
    {
        local $ENV{PATH} = "$tkdir:$ENV{PATH}";
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
        $wrm->_send_signal( 'TERM', $wpid );
        $wrm->_send_signal( 'KILL', $wpid );
    }
    my @tklines = split /\n/, ( _slurp($tklog) || q{} );
    ok( @tklines == 2,
        'windows signal: both sends reached the taskkill path (premise)' );
    ok( ( $tklines[0] || q{} ) !~ /\/F/,
        'windows signal: a TERM is not sent as a forced taskkill' );
    ok( ( $tklines[1] || q{} ) =~ /\/F/,
        'windows signal: a KILL is sent as a forced taskkill (control)' );
    _kill_pairs( [$wpair] );
}

{
    # The refused-TERM pin (CodeRabbit review 6342170682,
    # third Major): on the Windows path a graceful TERM
    # the target refuses - taskkill exits non-zero and
    # the target still stands after the bounded wait -
    # dies out of the send, so the caller's own liveness
    # check and KILL escalation never run; on POSIX the
    # TERM send cannot die that way. The planted taskkill
    # refuses every send; the TERM send must return. Issue
    # 618 restated the KILL half: it must return too, with
    # a truthful zero and one warning naming the survivor,
    # never a die that ends the whole stop over one
    # survivor before the caller's own false verdict.
    my $rfdir = File::Temp::tempdir( CLEANUP => 1 );
    my $rflog = File::Spec->catfile( $rfdir, 'taskkill.args' );
    my $rfbin = File::Spec->catfile( $rfdir, 'taskkill' );
    if ( open my $tf, '>', $rfbin ) {
        print {$tf} "#!/bin/sh\n"
          . "echo \"\$@\" >> \"$rflog\"\n"
          . "echo 'ERROR: the process refused the request' >&2\n"
          . "exit 1\n";
        close $tf;
    }
    chmod 0755, $rfbin;
    my $rpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $rpair = _pair( $rpid, 'winrefuse:target' );
    my $rrm = bless {}, 'Developer::Dashboard::RuntimeManager';
    my ( $term_ret, $kill_ret, $term_error, $kill_error, @warnings );
    {
        local $ENV{PATH} = "$rfdir:$ENV{PATH}";
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        my $term_ok = eval { $term_ret = $rrm->_send_signal( 'TERM', $rpid ); 1 };
        $term_error = $term_ok ? '' : $@;
        my $kill_ok = eval { $kill_ret = $rrm->_send_signal( 'KILL', $rpid ); 1 };
        $kill_error = $kill_ok ? '' : $@;
    }
    my @rflines = split /\n/, ( _slurp($rflog) || q{} );
    ok( @rflines == 2 && ( $rflines[0] || q{} ) !~ /\/F/
          && ( $rflines[1] || q{} ) =~ /\/F/,
        'windows refusal: both sends reached the refusing taskkill, the TERM graceful, the KILL forced (premise)' );
    is( $term_error, '',
        'windows refusal: a TERM the target refuses returns, so the caller can escalate' );
    is( $term_ret, 0,
        'windows refusal: a refused TERM stops nothing on paper' );
    is( $kill_error, '',
        'windows refusal: a KILL the target refuses does not die (issue 618) - the caller verdict still runs' );
    is( $kill_ret, 0,
        'windows refusal: a refused KILL returns zero, never a false success' );
    my @named = grep { /Failed to stop Windows process ids/ } @warnings;
    is( scalar @named, 1,
        'windows refusal: the two refused sends warn exactly once, at the KILL step' );
    like( $named[0] || '',
        qr/\AFailed to stop Windows process ids $rpid: ERROR: the process refused the request/,
        'windows refusal: the warning names the surviving pid and taskkill refusal' );
    is( $rrm->_pid_is_running($rpid), 1,
        'windows refusal: the target really is still standing, so the zero is the truth (premise)' );
    _kill_pairs( [$rpair] );
}

# The TERM-ignoring producer family under the
# control-side stop, ahead of the fix for the shape
# the TERM investigation staged: a producer family
# whose parent ignores TERM, with a child on the
# default disposition, subscribed live against a
# detached serve. The cooperative families in the
# form sections die on the stop; this cell judges
# the same outcome for a family no TERM can fell,
# whose only road down is the companion teardown's
# escalation running inside the web process's own
# ending. The child is judged on its own first: a
# landed TERM fells it at once, so its survival past
# the form's return shows no step of the escalation
# reached the family at all. The counterweight cell
# below it sends the serve master a direct TERM and
# judges the same family terminated - green on both
# sides of the fix, so the pair localises the defect
# to the control-side route.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 2, 'termstop' );
    ok( $ready, 'term-ignoring family: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ws( $home, $wsport,
            'ws:cmd@wsstub.parent', 'termstop', 'uterm', 'termstop' );
        ok( @$pairs >= 2, 'term-ignoring family: the producer family is staged' );
        _run_form( $home, 'termstop-stop', 'stop' );
        _judge_dead(
            'term-ignoring family: the default-TERM child is terminated by the control-side stop',
            [ $pairs->[1] ], 30 );
        _judge_dead(
            'term-ignoring family: the TERM-ignoring parent is terminated by the control-side stop',
            [ $pairs->[0] ], 30 );
        _kill_pairs($pairs);
        _stop_quietly($home) if _http_status($port);
    }
}
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 2, 'termsig' );
    ok( $ready, 'term-ignoring family, direct signal: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ws( $home, $wsport,
            'ws:cmd@wsstub.parent', 'termsig', 'uterm2', 'termsig' );
        ok( @$pairs >= 2,
            'term-ignoring family, direct signal: the producer family is staged' );
        my $master_pair = [ $master, _start_token($master) ];
        kill 'TERM', $master;
        _judge_dead(
            'term-ignoring family, direct signal: the family is terminated through the serve ending',
            $pairs, 30 );
        _judge_dead(
            'term-ignoring family, direct signal: the serve master is terminated',
            [$master_pair], 15 );
        _kill_pairs($pairs);
        _stop_quietly($home) if _http_status($port);
    }
}

# Issue 384, cell one: the worker survival. A serve stopped
# by the immediate-exit path - a first TERM whose teardown is
# cut short by a second TERM - must leave no process of that
# serve holding either of its listening ports. Staged on the
# second-signal shape, with a spawned tree live so the
# teardown is genuinely in flight when the second signal
# cuts it - an idle teardown finishes inside the first
# signal and takes the workers with it, as the file's own
# runs show - and the ports judged directly: the recorded
# worker set dead, and no listener standing on the web port
# or the realtime port once the master is gone.
{
    _clear_port_holders($port, $wsport);
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'ports1', foreground => 1 );
    ok( $ready, 'port survival: the serve staged' );
    if ($ready) {
        ok( _await_companion( $home, $wsport ),
            'port survival: the companion answered the warm-up subscription' );
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'stubborn-root.pl', q{}, 'stubborn-root', 2 );
        ok( @$pairs >= 2, 'port survival: the stubborn tree is live before the stop' );
        my @worker_pairs = map { _pair( $_, "ports1:worker:$_" ) } _children_of($master);
        my $master_pair = _pair( $master, 'ports1:master' );
        kill 'TERM', $master;
        Time::HiRes::sleep(1);
        my $second_sent = 0;
        if ( _alive( $master, $master_pair->[1] ) ) { kill 'TERM', $master; $second_sent = 1; }
        ok( $second_sent, 'port survival: the second signal interrupts the teardown' );
        _judge_dead( 'port survival: the master takes the immediate exit',
            [$master_pair], 5 );
        ok( !_listener_pids($port),
            'port survival: no process of the stopped serve holds the web port' );
        ok( !_listener_pids($wsport),
            'port survival: no process of the stopped serve holds the realtime port' );
        _judge_dead( 'port survival: the serve workers are terminated with the master',
            \@worker_pairs, 10 );
        _kill_pairs($pairs);
        _kill_pairs( \@worker_pairs );
    }
}

# Issue 384, cell two: the false staging. A previous serve's
# workers are left holding both ports with their master gone
# - the survival staged directly, by a hard kill of the
# master alone - and a second serve is started on the same
# ports. The first serve is a foreground serve, the shape
# whose workers inherit both listeners from the master; a
# background serve's realtime listener is the master's alone
# and dies with it, which is not the survival under pin. Its
# staging counts only if the ports' holders are its own
# processes; reporting staged on the survivors' answers,
# with the realtime port never its own, is the defect this
# cell pins.
{
    _clear_port_holders($port, $wsport);
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'ports2', foreground => 1 );
    ok( $ready, 'false staging: the first serve staged' );
    if ($ready) {
        my @s1_pairs;
        my $settle = time() + 10;
        while (1) {
            _heartbeat( 'inline $settle wait', $settle - 10, 10 );
            @s1_pairs = map { _pair( $_, "ports2:worker:$_" ) } _children_of($master);
            last if @s1_pairs && _listener_pids($port) && _listener_pids($wsport);
            last if time() >= $settle;
            Time::HiRes::sleep(0.25);
        }
        diag( 'false staging premise legs: children=' . scalar(@s1_pairs)
              . ' web holders=' . scalar( _listener_pids($port) )
              . ' realtime holders=' . scalar( _listener_pids($wsport) ) )
          if !( @s1_pairs && _listener_pids($port) && _listener_pids($wsport) );
        ok( @s1_pairs && _listener_pids($port) && _listener_pids($wsport),
            'false staging: the first serve workers hold both ports' );
        my $master_pair = _pair( $master, 'ports2:master' );
        kill 'KILL', $master;
        _judge_dead( 'false staging: the first serve master is gone',
            [$master_pair], 5 );
        my $held = 0;
        my $hold_window = time() + 3;
        while ( time() < $hold_window ) {
            _heartbeat( 'inline $hold_window wait', $hold_window - 3, 3 );
            if ( _listener_pids($port) && _listener_pids($wsport) ) { $held = 1; last; }
            Time::HiRes::sleep(0.1);
        }
        ok( $held,
            'false staging: the workers still hold both ports with the master gone' );
        # The second serve's staging is judged on its own
        # outcome, not on inference (the adjudicated
        # correction of this probe): an HTTP answer can come
        # from the survivors, and the state record's parent
        # hop can adopt an unrelated supervisor, so neither
        # settles whose staging it was. The serve CLI's own
        # exit is its staging verdict - a loud failure on
        # held ports, or a clean return when it staged - and
        # where the CLI is still resident, the state it wrote
        # is read against the masters its own launch raised.
        my $before2 = _masters();
        my $log2 = File::Spec->catfile( $home, 'wscratch', 'serve-ports2b.log' );
        my $cli2 = _spawn_cli( $home, $log2, 'serve', '--host', '127.0.0.1',
            '--port', $port, '--workers', 4 );
        my $exited = _await_exit( $cli2, 60 );
        my $status = $exited ? eval { wait_process($cli2) } : undef;
        my $after2 = _masters();
        my @new2 = grep { !$before2->{$_} } keys %$after2;
        my $claims_staged
          = ( $exited && defined $status && $status == 0 ) ? 1 : 0;
        if ( !$exited ) {
            my $state = _web_state($home);
            if ( $state && $state->{pid} ) {
                my $parent = _ppid_of( $state->{pid} );
                $claims_staged = 1
                  if $parent && grep { $_ == $parent } @new2;
            }
        }
        my %family;
        for my $m (@new2) {
            $family{$m} = 1;
            $family{$_} = 1 for _children_of($m);
        }
        my $foreign = grep { !$family{$_} }
          ( _listener_pids($port), _listener_pids($wsport) );
        ok( !( $claims_staged && $foreign ),
            'false staging: a serve started on held ports does not report staged on the survivors answers' );
        if ( $claims_staged && !$foreign ) {
            ok( _await_companion( $home, $wsport ),
                'false staging: the second serve companion answered the warm-up subscription' );
        }
        else {
            ok( $exited && defined $status && $status != 0,
                'false staging: the second serve staging fails loudly on the held ports' );
        }
        _kill_pairs( \@s1_pairs );
        _stop_quietly($home) if $claims_staged && !$foreign;
        _clear_port_holders($port, $wsport);
    }
}

# Issue 384, cell three: the acceptance sequence whole.
# Serve, immediate-exit stop, second serve on the same ports:
# the second serve's own workers hold both ports and its
# realtime warm-up is answered by its own companion - the
# ownership judged before the warm-up is attempted, so a
# false staging fails on the ownership line at once rather
# than at the end of a long wait.
{
    _clear_port_holders($port, $wsport);
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'ports3', foreground => 1 );
    ok( $ready, 'acceptance sequence: the first serve staged' );
    if ($ready) {
        ok( _await_companion( $home, $wsport ),
            'acceptance sequence: the first serve companion answered the warm-up subscription' );
        my ( $dpid3, $pairs3 ) = _drive_ajax( $home, $port, 'stubborn-root.pl', q{}, 'stubborn-root', 2 );
        ok( @$pairs3 >= 2, 'acceptance sequence: the stubborn tree is live before the stop' );
        my $master_pair = _pair( $master, 'ports3:master' );
        kill 'TERM', $master;
        Time::HiRes::sleep(1);
        my $second_sent3 = 0;
        if ( _alive( $master, $master_pair->[1] ) ) { kill 'TERM', $master; $second_sent3 = 1; }
        ok( $second_sent3, 'acceptance sequence: the second signal interrupts the teardown' );
        _judge_dead( 'acceptance sequence: the first serve takes the immediate exit',
            [$master_pair], 5 );
        my ( $ready2, $master2, $cli2 ) = _start_serve( $home, $port, 4, 'ports3b' );
        ok( $ready2, 'acceptance sequence: the second serve staged' );
        my %family;
        if ( defined $master2 ) {
            $family{$master2} = 1;
            $family{$_} = 1 for _children_of($master2);
        }
        my @holders = ( _listener_pids($port), _listener_pids($wsport) );
        my $own = @holders && !grep { !$family{$_} } @holders;
        ok( $own,
            'acceptance sequence: the second serve own workers hold both ports' );
        ok( $own && _await_companion( $home, $wsport ),
            'acceptance sequence: the second serve warm-up is answered by its own companion' );
        _kill_pairs($pairs3);
        _stop_quietly($home) if $ready2;
        _clear_port_holders($port, $wsport);
    }
}

# Issue 479: the first-serve staging under manufactured
# pool concurrency. Six cover builds died on this file's
# staging cells with no figure printed: in the cover pool
# the serve's startup is starved against _start_serve's
# fixed readiness bounds by the pool's own instrumented
# concurrency, while every cell passes alone, instrumented
# or not - the bound failure was reproduced in staging
# with test 352's cell as the casualty, its 120-second
# HTTP readiness bound exhausted and the identification
# window never reached. This cell manufactures the pool's
# shape itself: instrumented load children that burn CPU
# and churn the module stack for the staging's duration,
# then a serve staged through the same helper in the
# file's most load-sensitive form - two workers, detached,
# the form of the token, escapee, zone and census
# casualties - on this file's own home and ports, where
# the reproduced casualty staged, after the same port
# clearing every shared-port cell performs, judging only
# that it staged.
# The load's cover directories are made before the
# spawns (Devel::Cover dies at BEGIN on a missing -dir),
# every load pid is noted at spawn as this file notes
# every spawn, and a liveness premise judges the load
# standing before the staging is attempted - standing
# judged by process_exited, not kill 0, since an
# unreaped dead child answers kill 0 as a zombie - so
# the load stood at launch. Standing at launch is not
# saturation and this cell does not claim it: six children
# on an unknown core count cannot be said to reproduce the
# cover pool, the churn grandchildren and the serve itself
# are uninstrumented (_child_env carries no PERL5OPT and
# _spawn_cli adds no cover - faithful to the pool, where
# the serve is uninstrumented for the same reason), and no
# load average is judged. What is claimed is measured
# below: the six instrumented children stood at launch,
# still stood after the staging, and the spinners' CPU
# ticks moved during it - a serve staged beside load proven
# burning for its duration, no more. The load is
# reaped before the cell ends, whatever the verdict, and
# a serve left unstaged is stopped through its own form,
# as the identification-failure path does.
{
    my $pc_home = $home;
    my $pc_port = $port;
    _clear_port_holders( $port, $wsport );
    my $load_script =
      File::Spec->catfile( $pc_home, 'wscratch', 'pool479-load.pl' );
    if ( open my $lfh, '>', $load_script ) {
        print {$lfh} <<'LOAD' or die "Unable to write load script: $!";
use strict;
use warnings;
my ( $mode, $lib, $marker ) = @ARGV;
my $mark = sub { if ( open my $m, '>', $marker ) { print {$m} "working\n"; close $m; } };
if ( $mode eq 'spin' ) {
    my $x = 0;
    $x += sin($_) for 1 .. 200; $mark->();
    while (1) { $x += sin($_) for 1 .. 200; }
}
while (1) {
    my $rc = system( $^X, "-I$lib", '-MDeveloper::Dashboard::Platform', '-e', 'exit 0' );
    $mark->() if $rc == 0;
}
LOAD
        close $lfh or die "Unable to close load script: $!";
    }
    my $lib = File::Spec->catdir( $REPO, 'lib' );
    my @cover_dirs;
    for my $n ( 1 .. 4 ) {
        push @cover_dirs,
          File::Spec->catdir( $pc_home, 'wscratch', "cover$n" );
    }
    for my $n ( 1 .. 2 ) {
        push @cover_dirs,
          File::Spec->catdir( $pc_home, 'wscratch', "churn$n" );
    }
    make_path(@cover_dirs);
    my @load;
    for my $n ( 1 .. 4 ) {
        my $log =
          File::Spec->catfile( $pc_home, 'wscratch', "pool479-spin$n.log" );
        my $pid = spawn(
            [ $PERL, "-MDevel::Cover=-silent,1,-dir," . $cover_dirs[ $n - 1 ],
              $load_script, 'spin', $lib, $log . '.working' ],
            { env => _child_env($pc_home), stdout => $log, stderr => $log,
              process_group => 1 } );
        _note_pid($pid);
        push @load, $pid;
    }
    for my $n ( 1 .. 2 ) {
        my $log =
          File::Spec->catfile( $pc_home, 'wscratch', "pool479-churn$n.log" );
        my $pid = spawn(
            [ $PERL, "-MDevel::Cover=-silent,1,-dir," . $cover_dirs[ 4 + $n - 1 ],
              $load_script, 'churn', $lib, $log . '.working' ],
            { env => _child_env($pc_home), stdout => $log, stderr => $log,
              process_group => 1 } );
        _note_pid($pid);
        push @load, $pid;
    }
    my $load_deadline = time() + 60;
    while ( time() < $load_deadline ) {
        _heartbeat( 'inline $load_deadline wait', $load_deadline - 60, 60 );
        my @working = glob( File::Spec->catfile( $pc_home, 'wscratch', 'pool479-*.working' ) );
        last if @working >= @load;
        Time::HiRes::sleep(0.25);
    }
    my @working = glob( File::Spec->catfile( $pc_home, 'wscratch', 'pool479-*.working' ) );
    my $load_alive = @working >= @load ? grep { !process_exited($_) } @load : 0;
    ok( $load_alive == @load,
        'issue 479: the manufactured load stands for the staging' );
    # The spinners are the first four; their ticks are their
    # own (the churn parents' ticks arrive only as children
    # are reaped). No saturation fraction is asserted - a
    # fixed share of an unknown core count, inside a pool
    # already competing for it, would be unpassable on a
    # wide box and a flake on a narrow one. Ticks moving at
    # all, with every child still standing after, is what
    # separates load burning during the staging from markers
    # left by children that then stopped.
    my %pool_ticks0 = map { $_ => _cpu_ticks($_) } @load[ 0 .. 3 ];
    my $pool_t0     = Time::HiRes::time();
    my ( $ready, $master, $cli ) =
      _start_serve( $pc_home, $pc_port, 2, 'pool479' );
    my $pool_elapsed = Time::HiRes::time() - $pool_t0;
    my $pool_ticks   = 0;
    $pool_ticks += _cpu_ticks($_) - $pool_ticks0{$_} for @load[ 0 .. 3 ];
    my $pool_standing = grep { !process_exited($_) } @load;
    diag( sprintf
          'issue 479 pool: staging %.1fs, spinner ticks +%d, load standing %d of %d',
        $pool_elapsed, $pool_ticks, $pool_standing, scalar @load );
    ok( $pool_standing == @load,
        'issue 479 pool: every load child still stood after the staging, not only at its launch' );
    ok( $pool_ticks > 0,
        'issue 479 pool: the instrumented spinners burned CPU during the staging (saturation and cover-pool equivalence are not claimed)' );
    ok( $ready,
        'issue 479: the serve staged beside six instrumented load children proven burning for its duration' );
    kill 9, @load;
    wait_process($_) for @load;
    if ($ready) {
        _stop_quietly($pc_home);
    }
    else {
        _run_form( $pc_home, 'pool479-stop', 'stop' );
    }
    _clear_port_holders( $port, $wsport );
}

# Issue 479, second design round: the liveness ground.
# The first round's fingerprint reads activity only, and
# cover build 42 convicted the compfail staging anyway:
# the companion port occupied, the foreground serve
# parked pre-bind in its startup's own wait - alive,
# holding its descriptors, no log growth, no record, no
# ticks - so a whole no-progress window closed over a
# live staging. The second design gives the waits a
# liveness arm beside the activity arm: the whole staged
# tree sampled from /proc, a member explained-alive when
# runnable, in uninterruptible sleep, or parked in a wait
# the staging itself explains (a child of the tree, a
# poll or select holding the listener or the lock, a
# futex, a nanosleep); a zombie explains nothing. Two
# clocks judge the wait: the activity clock, a whole
# bound with no activity and no explained liveness, and
# the cap clock, three times the bound in total whatever
# the liveness, never reset. These cells manufacture the
# three trees the contract names and drive the HTTP
# readiness wait itself at a small bound, so the phases
# are of known length: a quiet-but-alive tree parked in
# a nanosleep longer than twice the bound, then binding
# and answering; a genuinely dead tree, its CLI an
# unreaped zombie; and a wedged-but-alive tree that parks
# and never binds, which the cap must close. The park is
# gated on the tree's own marker, written as it parks,
# so the quiet phase inside the wait is the manufactured
# length, not the child's startup.
# The activity arm counts masters new anywhere on the
# box and their ticks, so a neighbour suite's serve can
# reset the activity clock inside these cells: a watcher
# records every master new since the attempt's launch,
# and the clock judgements are made only on an attempt
# the watcher saw clean, retried as the default-port
# cell retries its race. The readiness outcomes are
# judged on every attempt; a judgement no attempt could
# make cleanly is skipped with its reason, never passed
# in silence. The cap cell needs no clean box: the cap
# never resets, whatever the neighbours burn.
{
    my $lv_home = Local::WebSocketProbe::make_home();
    make_path( File::Spec->catdir( $lv_home, 'wscratch' ) );
    my $tree_script =
      File::Spec->catfile( $lv_home, 'wscratch', 'liveness479-tree.pl' );
    _write( $tree_script, <<'TREE' );
use strict;
use warnings;
use IO::Socket::INET;
use Time::HiRes ();
my ( $mode, $port, $seconds, $marker, $gate ) = @ARGV;
$SIG{PIPE} = 'IGNORE';
exit 0 if $mode eq 'dead';
my $mark = sub {
    if ( open my $mfh, '>', $marker ) {
        print {$mfh} "standing\n";
        close $mfh;
    }
};
my $bind = sub {
    my $srv = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => $port,
        Listen    => 5,
        Proto     => 'tcp',
        ReuseAddr => 1,
    ) or exit 1;
    return $srv;
};
my $serve = sub {
    my ($srv) = @_;
    while ( my $c = $srv->accept ) {
        my $buf;
        sysread( $c, $buf, 4096 );
        print {$c}
          "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        close $c;
    }
};
if ( $mode eq 'master' || $mode eq 'listen' ) {
    $0 = 'starman master 479-settle-pin' if $mode eq 'master';
    my $srv = $bind->();
    $mark->();
    $serve->($srv);
    exit 0;
}
if ( $mode eq 'master-park' ) {
    $0 = 'starman master 479-settle-pin';
    $mark->();
    Time::HiRes::sleep($seconds);
    exit 0;
}
$mark->();
if ($gate) { Time::HiRes::sleep(0.05) while !-e $gate; }
if ( $mode =~ /\Acycle/ ) {
    my $until = Time::HiRes::time() + $seconds;
    my $x     = 0;
    while ( Time::HiRes::time() < $until ) {
        Time::HiRes::sleep(0.3);
        $x += sin($_) for 1 .. 20000;
    }
    exit 0 if $mode eq 'cycle-exit';
    $0 = 'starman master 479-settle-pin';
}
else {
    Time::HiRes::sleep($seconds);
    exit 0 if $mode eq 'wedge';
}
$serve->( $bind->() );
TREE
    my $watch_script =
      File::Spec->catfile( $lv_home, 'wscratch', 'liveness479-watch.pl' );
    _write( $watch_script, <<'WATCH' );
use strict;
use warnings;
use Time::HiRes ();
my ( $record, $marker, $before ) = @ARGV;
my %before = map { $_ => 1 } grep { length } split /,/, ( $before // q{} );
my %seen;
my $first = 1;
while (1) {
    for my $dir ( glob('/proc/[0-9]*') ) {
        open my $fh, '<', "$dir/cmdline" or next;
        my $cmd = <$fh>;
        close $fh;
        next if !$cmd;
        $cmd =~ s/\0/ /g;
        next if $cmd !~ /^starman master/;
        my ($pid) = $dir =~ m{/(\d+)$};
        next if !$pid || $before{$pid} || $seen{$pid}++;
        if ( open my $rfh, '>>', $record ) {
            print {$rfh} "$pid\n";
            close $rfh;
        }
    }
    if ($first) {
        $first = 0;
        if ( open my $mfh, '>', $marker ) {
            print {$mfh} "watching\n";
            close $mfh;
        }
    }
    Time::HiRes::sleep(0.5);
}
WATCH
    my $bound = 10;
    my $await_marker = sub {
        my ($file) = @_;
        my $deadline = time() + 30;
        while ( time() < $deadline ) {
            _heartbeat( 'inline $deadline wait', $deadline - 30, 30 );
            return 1 if -e $file;
            Time::HiRes::sleep(0.1);
        }
        return -e $file ? 1 : 0;
    };
    my $run_attempt = sub {
        my ( $mode, $seconds, $tag ) = @_;
        my $lv_port = _unique_free_port();
        my $before  = _masters();
        my $record =
          File::Spec->catfile( $lv_home, 'wscratch', "liveness479-$tag.foreign" );
        my $watch_marker =
          File::Spec->catfile( $lv_home, 'wscratch', "liveness479-$tag.watching" );
        my $watch_log =
          File::Spec->catfile( $lv_home, 'wscratch', "liveness479-$tag-watch.log" );
        my $watcher = spawn(
            [ $PERL, $watch_script, $record, $watch_marker,
              join( ',', sort keys %$before ) ],
            { env => _child_env($lv_home), stdout => $watch_log,
              stderr => $watch_log, process_group => 1 } );
        _note_pid($watcher);
        my $premises = $await_marker->($watch_marker);
        my $log =
          File::Spec->catfile( $lv_home, 'wscratch', "liveness479-$tag.log" );
        my $marker =
          File::Spec->catfile( $lv_home, 'wscratch', "liveness479-$tag.parked" );
        my $gate = $marker . '.gate';
        my $cli = spawn(
            [ $PERL, $tree_script, $mode, $lv_port, $seconds, $marker, $gate ],
            { env => _child_env($lv_home), stdout => $log, stderr => $log,
              process_group => 1 } );
        _note_pid($cli);
        my $zombie = 0;
        if ( $mode eq 'dead' ) {
            $premises = 0 if !_await_exit( $cli, 30 );
            if ( open my $sfh, '<', "/proc/$cli/stat" ) {
                my $stat = do { local $/; <$sfh> };
                close $sfh;
                my $rp = defined $stat ? rindex( $stat, ')' ) : -1;
                if ( $rp >= 0 ) {
                    my @f = split ' ', substr( $stat, $rp + 2 );
                    $zombie = 1 if @f && $f[0] eq 'Z';
                }
            }
        }
        else {
            $premises = 0 if !$await_marker->($marker);
            $premises = 0 if process_exited($cli);
        }
        $premises = 0 if _http_status($lv_port);
        my $t0      = Time::HiRes::time();
        _write( $gate, "go\n" );
        my $ready   = _await_serve_ready( $lv_home, $log, $lv_port, $cli,
            $before, $bound );
        my $elapsed = Time::HiRes::time() - $t0;
        kill 'KILL', $watcher;
        eval { wait_process($watcher) };
        my $clean = _slurp($record) !~ /\S/ ? 1 : 0;
        kill 'KILL', $cli;
        eval { wait_process($cli) };
        diag( sprintf
              'issue 479 liveness: %s ready=%d elapsed=%.1fs clean=%d',
            $tag, $ready, $elapsed, $clean );
        return {
            ready    => $ready,
            elapsed  => $elapsed,
            clean    => $clean,
            premises => $premises,
            zombie   => $zombie,
        };
    };

    # Quiet but alive: parked in a nanosleep of 24 seconds
    # against a bound of 10, then binding and answering,
    # inside the 30-second cap. Activity alone convicts it
    # at the bound; explained liveness holds the wait.
    my ( $quiet, $quiet_ready, $quiet_premises ) = ( undef, 1, 1 );
    for my $try ( 1 .. 3 ) {
        $quiet = $run_attempt->( 'quiet', 24, "quiet$try" );
        $quiet_ready    = 0 if !$quiet->{ready};
        $quiet_premises = 0 if !$quiet->{premises};
        last if $quiet->{clean};
    }
    ok( $quiet_premises,
        'issue 479 liveness: the quiet tree parked standing on a silent port in every attempt' );
    ok( $quiet_ready,
        'issue 479 liveness: a quiet-but-alive staging reached readiness in every attempt' );
    SKIP: {
        skip 'no attempt ran on a box clean of neighbour masters', 1
          if !$quiet->{clean};
        ok( $quiet->{elapsed} > 2 * $bound,
            'issue 479 liveness: on a clean box the quiet phase outlasted twice the activity bound, so liveness alone held the wait' );
    }

    # Genuinely dead: the CLI an unreaped zombie, nothing
    # bound. A zombie explains nothing, so the activity
    # clock convicts inside the original bound - the dead
    # control the cap must never become the judge of.
    my ( $dead, $dead_ready, $dead_premises ) = ( undef, 0, 1 );
    for my $try ( 1 .. 3 ) {
        $dead = $run_attempt->( 'dead', 0, "dead$try" );
        $dead_ready    = 1 if $dead->{ready};
        $dead_premises = 0 if !$dead->{premises} || !$dead->{zombie};
        last if $dead->{clean};
    }
    ok( $dead_premises,
        'issue 479 liveness: the dead tree stood as a zombie on a silent port in every attempt' );
    ok( !$dead_ready,
        'issue 479 liveness: a genuinely dead staging never reported ready' );
    SKIP: {
        skip 'no attempt ran on a box clean of neighbour masters', 1
          if !$dead->{clean};
        ok( $dead->{elapsed} < 2 * $bound,
            q{issue 479 liveness: the dead staging was convicted well before the cap} );
    }

    # Wedged but alive: parked in the same explained shape
    # and never binding. Liveness holds the wait past the
    # activity bound and the cap closes it at three times
    # the bound, so the arm is never an open-ended wait.
    my $wedge = $run_attempt->( 'wedge', 300, 'wedge1' );
    ok( $wedge->{premises},
        'issue 479 liveness: the wedged tree parked standing on a silent port' );
    ok( !$wedge->{ready},
        'issue 479 liveness: a wedged-but-alive staging never reported ready' );
    ok( $wedge->{elapsed} >= 3 * $bound - 2,
        'issue 479 liveness: explained liveness held the wedged staging past the activity bound to the cap' );
    ok( $wedge->{elapsed} < 3 * $bound + $bound,
        'issue 479 liveness: the cap closed the wedged staging, so the wait is never open-ended' );

    # The default-port settle, judged by its evidence test:
    # under load the plain serve's startup in the stop's
    # race is neither one long park nor CPU-bound burning -
    # it cycles nanosleep retries and child waits, runnable
    # between them, ticks moving, explained-alive at
    # essentially every sample and never parked longer than
    # a second, while its wall time stretches past the
    # settle loop's flat 20 seconds, unsettled 64 to 67
    # seconds after the stop's exit in the manufacture,
    # right at the kernel's TIME_WAIT. Same misread in kind:
    # a flat bound against a live, progressing staging. The
    # ruling removes the mechanism and shares the judgement:
    # each attempt clears the holders, waits out TIME_WAIT
    # on both ports with the returns checked, snapshots the
    # masters only after those waits, and judges the settle
    # by the shared two clocks at a bound of 20 sampled
    # every iteration, the numbers written as literals at
    # the call site so these pins can judge them. The ready
    # arms are one named helper the loop and these pins both
    # call, _serve_settle_state($web_port, $ws_port,
    # $before_masters, $cli_pid), returning left when a new
    # master holds the web port or the CLI has exited with
    # no new masters and a listener surviving on either
    # port, clean when the CLI has exited with no new
    # masters and both ports clear, and unsettled otherwise.
    # Neighbour honesty: new masters are box-wide, so a
    # reading a neighbour suite's master could have moved
    # is judged only on an attempt seen clean of foreign
    # masters, retried, and skipped with its reason when no
    # attempt stands clean.
    my $spawn_tree = sub {
        my ( $mode, $tree_port, $seconds, $tag ) = @_;
        my $log =
          File::Spec->catfile( $lv_home, 'wscratch', "liveness479-$tag.log" );
        my $marker =
          File::Spec->catfile( $lv_home, 'wscratch', "liveness479-$tag.parked" );
        my $pid = spawn(
            [ $PERL, $tree_script, $mode, $tree_port, $seconds, $marker ],
            { env => _child_env($lv_home), stdout => $log, stderr => $log,
              process_group => 1 } );
        _note_pid($pid);
        my $standing = $mode eq 'dead'
          ? _await_exit( $pid, 30 )
          : $await_marker->($marker);
        return ( $pid, $standing );
    };
    my $run_arm = sub {
        my ( $tag, $make ) = @_;
        my $result;
        for my $try ( 1 .. 3 ) {
            my $web    = _unique_free_port();
            my $ws     = _unique_free_port();
            my $before = _masters();
            my $made   = $make->( $web, $ws, "$tag$try" );
            my $state  = eval {
                _serve_settle_state( $web, $ws, $before, $made->{cli} );
            };
            my $after = _masters();
            my %known = map { $_ => 1 } @{ $made->{masters} };
            my @foreign =
              grep { !$before->{$_} && !$known{$_} } keys %$after;
            $result = {
                state    => $state,
                premises => $made->{premises},
                clean    => @foreign ? 0 : 1,
            };
            kill 'KILL', $_ for @{ $made->{children} };
            eval { wait_process($_) } for @{ $made->{children} };
            last if $result->{clean};
        }
        return $result;
    };
    my @arms = (
        [ 'masterweb', 'left',
          'a new master holding the web port is left standing',
          sub {
              my ( $web, $ws, $tag ) = @_;
              my ( $cli, $p1 ) = $spawn_tree->( 'wedge', $web, 300, "$tag-cli" );
              my ( $m,   $p2 ) = $spawn_tree->( 'master', $web, 0, "$tag-m" );
              return { cli => $cli, children => [ $cli, $m ],
                  masters => [$m],
                  premises => ( $p1 && $p2 && _listener_pids($web) ) ? 1 : 0 };
          } ],
        [ 'exitws', 'left',
          'a survivor on the realtime port after the CLI exit is left standing',
          sub {
              my ( $web, $ws, $tag ) = @_;
              my ( $cli, $p1 ) = $spawn_tree->( 'dead', $web, 0, "$tag-cli" );
              my ( $l,   $p2 ) = $spawn_tree->( 'listen', $ws, 0, "$tag-l" );
              return { cli => $cli, children => [ $cli, $l ],
                  masters => [],
                  premises => ( $p1 && $p2 && _listener_pids($ws) ) ? 1 : 0 };
          } ],
        [ 'exitweb', 'left',
          'a survivor on the web port after the CLI exit is left standing',
          sub {
              my ( $web, $ws, $tag ) = @_;
              my ( $cli, $p1 ) = $spawn_tree->( 'dead', $web, 0, "$tag-cli" );
              my ( $l,   $p2 ) = $spawn_tree->( 'listen', $web, 0, "$tag-l" );
              return { cli => $cli, children => [ $cli, $l ],
                  masters => [],
                  premises => ( $p1 && $p2 && _listener_pids($web) ) ? 1 : 0 };
          } ],
        [ 'exitclear', 'clean',
          'the CLI exited with no new masters and both ports clear is clean',
          sub {
              my ( $web, $ws, $tag ) = @_;
              my ( $cli, $p1 ) = $spawn_tree->( 'dead', $web, 0, "$tag-cli" );
              return { cli => $cli, children => [$cli],
                  masters => [],
                  premises => ( $p1 && !_listener_pids($web)
                      && !_listener_pids($ws) ) ? 1 : 0 };
          } ],
        [ 'standing', 'unsettled',
          'the CLI standing with nothing bound is unsettled',
          sub {
              my ( $web, $ws, $tag ) = @_;
              my ( $cli, $p1 ) = $spawn_tree->( 'wedge', $web, 300, "$tag-cli" );
              return { cli => $cli, children => [$cli],
                  masters => [],
                  premises => ( $p1 && !process_exited($cli) ) ? 1 : 0 };
          } ],
        [ q{exitmaster}, q{clean},
          q{a neighbour master off both ports never blocks clean},
          sub {
              my ( $web, $ws, $tag ) = @_;
              my ( $cli, $p1 ) = $spawn_tree->( 'dead', $web, 0, "$tag-cli" );
              my ( $m, $p2 ) =
                $spawn_tree->( 'master-park', $web, 300, "$tag-m" );
              return { cli => $cli, children => [ $cli, $m ],
                  masters => [$m],
                  premises => ( $p1 && $p2 ) ? 1 : 0 };
          } ],
        [ 'foreign', 'unsettled',
          'a foreign listener on the web port with the CLI standing is unsettled, never left',
          sub {
              my ( $web, $ws, $tag ) = @_;
              my ( $cli, $p1 ) = $spawn_tree->( 'wedge', $web, 300, "$tag-cli" );
              my ( $l,   $p2 ) = $spawn_tree->( 'listen', $web, 0, "$tag-l" );
              return { cli => $cli, children => [ $cli, $l ],
                  masters => [],
                  premises => ( $p1 && $p2 && _listener_pids($web) ) ? 1 : 0 };
          } ],
    );
    for my $arm (@arms) {
        my ( $tag, $want, $name, $make ) = @$arm;
        my $got = $run_arm->( $tag, $make );
        ok( $got->{premises}, "issue 479 settle arms: the $tag tree stood as manufactured" );
        SKIP: {
            skip 'no attempt ran clean of neighbour masters', 1
              if !$got->{clean};
            ok( defined $got->{state} && $got->{state} eq $want,
                "issue 479 settle arms: $name" );
        }
    }

    # The cycling trees through the shared judgement and
    # the real helper: a retry-cycling startup held past
    # the bound to its bind and to its exit, and a wedged
    # settle closed at the cap, so the loop's judgement is
    # never a flat clock and never open-ended.
    my $run_settle = sub {
        my ( $mode, $seconds, $tag, $watched ) = @_;
        my $result;
        for my $try ( 1 .. 3 ) {
            my $web    = _unique_free_port();
            my $ws     = _unique_free_port();
            my $before = _masters();
            my ( $watcher, $record );
            if ($watched) {
                $record = File::Spec->catfile( $lv_home, 'wscratch',
                    "liveness479-$tag$try.foreign" );
                my $watch_marker = File::Spec->catfile( $lv_home, 'wscratch',
                    "liveness479-$tag$try.watching" );
                my $watch_log = File::Spec->catfile( $lv_home, 'wscratch',
                    "liveness479-$tag$try-watch.log" );
                $watcher = spawn(
                    [ $PERL, $watch_script, $record, $watch_marker,
                      join( ',', sort keys %$before ) ],
                    { env => _child_env($lv_home), stdout => $watch_log,
                      stderr => $watch_log, process_group => 1 } );
                _note_pid($watcher);
                $await_marker->($watch_marker);
            }
            my ( $cli, $premises ) =
              $spawn_tree->( $mode, $web, $seconds, "$tag$try" );
            $premises = 0 if _listener_pids($web);
            my $log = File::Spec->catfile( $lv_home, 'wscratch',
                "liveness479-$tag$try.log" );
            my $t0      = Time::HiRes::time();
            my $settled = eval {
                _await_staging(
                    $lv_home, $log, $web, $cli, $before, $bound, 1,
                    sub {
                        my $s =
                          _serve_settle_state( $web, $ws, $before, $cli );
                        return $s eq 'unsettled' ? undef : $s;
                    } );
            };
            my $elapsed = Time::HiRes::time() - $t0;
            my $clean = 1;
            if ($watcher) {
                kill 'KILL', $watcher;
                eval { wait_process($watcher) };
                $clean = _slurp($record) !~ /\S/ ? 1 : 0;
            }
            kill 'KILL', $cli;
            eval { wait_process($cli) };
            diag( sprintf 'issue 479 settle: %s settled=%s elapsed=%.1fs clean=%d',
                "$tag$try", $settled // 'undef', $elapsed, $clean );
            $result = {
                settled  => $settled,
                elapsed  => $elapsed,
                premises => $premises,
                clean    => $clean,
            };
            last if $clean;
        }
        return $result;
    };
    my $cycle = $run_settle->( 'cycle', 24, 'cycle', 0 );
    ok( $cycle->{premises},
        'issue 479 settle: the cycling tree stood on an unbound port' );
    ok( defined $cycle->{settled} && $cycle->{settled} eq 'left',
        'issue 479 settle: a retry-cycling staging was held to its bind and judged left' );
    ok( $cycle->{elapsed} > 2 * $bound,
        'issue 479 settle: the cycling phase outlasted twice the bound a flat clock would have convicted at' );
    my $cycle_exit = $run_settle->( 'cycle-exit', 14, 'cycleexit', 1 );
    ok( $cycle_exit->{premises},
        'issue 479 settle: the cycling-then-exiting tree stood on an unbound port' );
    SKIP: {
        skip 'no attempt ran clean of neighbour masters', 2
          if !$cycle_exit->{clean};
        ok( defined $cycle_exit->{settled}
              && $cycle_exit->{settled} eq 'clean',
            'issue 479 settle: a retry-cycling staging that exits was judged clean on its exit' );
        ok( $cycle_exit->{elapsed} > $bound,
            'issue 479 settle: the exit landed past the bound a flat clock would have convicted at' );
    }
    my $wedge_settle = $run_settle->( 'wedge', 300, 'wedgesettle', 0 );
    ok( $wedge_settle->{premises},
        'issue 479 settle: the wedged tree stood on an unbound port' );
    ok( !defined $wedge_settle->{settled}
          && $wedge_settle->{elapsed} >= 3 * $bound - 2,
        'issue 479 settle: explained liveness held the wedged settle past the bound to the cap' );
    ok( $wedge_settle->{elapsed} < 3 * $bound + $bound,
        'issue 479 settle: the cap closed the wedged settle, so the loop judgement is never open-ended' );


    # Issue 479, visiting hostile read: box-wide masters
    # held dead staging to the 3x cap in silence, and a
    # silent peer ate three seconds a status read. A dead
    # staging - CLI exited, nothing of its own on its
    # port - is convicted promptly whatever neighbours
    # stand; a long wait diags a heartbeat at least once
    # per bound, so silence never kills it without a
    # verdict; a slow answer still reads ready.
    {
        my $web    = _unique_free_port();
        my $before = _masters();
        my ( $n, $p1 ) = $spawn_tree->( 'master-park', $web, 300, 'dead479-n' );
        my ( $cli, $p2 ) = $spawn_tree->( 'dead', $web, 0, 'dead479-cli' );
        my $log = File::Spec->catfile( $lv_home, 'wscratch', 'dead479.log' );
        my $t0  = Time::HiRes::time();
        my $got = _await_staging( $lv_home, $log, $web, $cli, $before,
            10, 1, sub { undef } );
        my $elapsed = Time::HiRes::time() - $t0;
        diag( sprintf 'issue 479 dead: elapsed=%.1fs', $elapsed );
        ok( $p1 && $p2, 'issue 479 dead: the neighbour stood and the CLI exited' );
        ok( !defined $got && $elapsed < 6,
            'issue 479 dead: a dead staging is convicted promptly, not at the cap' );
        kill 'KILL', $n;
        eval { wait_process($n) };
    }
    {
        my $web    = _unique_free_port();
        my $before = _masters();
        my ( $cli, $p1 ) = $spawn_tree->( 'wedge', $web, 300, 'beat479-cli' );
        my $log = File::Spec->catfile( $lv_home, 'wscratch', 'beat479.log' );
        my @beats;
        {
            no warnings 'redefine';
            local *main::diag = sub { push @beats, $_[0] };
            _await_staging( $lv_home, $log, $web, $cli, $before,
                4, 1, sub { undef } );
        }
        ok( $p1 && @beats >= 2,
            'issue 479 heartbeat: a long wait diags its standing at least once per bound' );
        kill 'KILL', $cli;
        eval { wait_process($cli) };
    }
    {
        # A slow serve is not a silent peer: under the cover
        # pool an answer can take seconds, and a one-second
        # status deadline reads a live serve as dead every
        # poll. The read stands to ten seconds; the clocks
        # above it, not the read, bound the wait.
        my $slow_script =
          File::Spec->catfile( $lv_home, 'wscratch', 'slow479.pl' );
        _write( $slow_script, <<'SLOW' );
use strict;
use warnings;
use IO::Socket::INET;
use Time::HiRes ();
my ( $port, $marker ) = @ARGV;
my $srv = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => $port,
    Listen => 5, Proto => 'tcp', ReuseAddr => 1 ) or exit 1;
if ( open my $mfh, '>', $marker ) { print {$mfh} "standing\n"; close $mfh; }
while ( my $c = $srv->accept ) {
    my $buf;
    sysread( $c, $buf, 4096 );
    Time::HiRes::sleep(4);
    print {$c} "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
    close $c;
}
SLOW
        my $web    = _unique_free_port();
        my $marker = File::Spec->catfile( $lv_home, 'wscratch', 'slow479.parked' );
        my $log    = File::Spec->catfile( $lv_home, 'wscratch', 'slow479.log' );
        my $pid    = spawn( [ $PERL, $slow_script, $web, $marker ],
            { env => _child_env($lv_home), stdout => $log, stderr => $log } );
        _note_pid($pid);
        my $stood   = $await_marker->($marker);
        my $t0      = Time::HiRes::time();
        my $status  = _http_status($web);
        my $elapsed = Time::HiRes::time() - $t0;
        ok( $stood && $status && $elapsed >= 3.5,
            'issue 479 status: a serve answering in four seconds reads ready' );
        kill 'KILL', $pid;
        eval { wait_process($pid) };
    }

    {
        require IO::Socket::INET;
        my $srv = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0,
            Listen => 5, Proto => 'tcp' );
        my $t0      = Time::HiRes::time();
        my $status  = $srv ? _http_status( $srv->sockport ) : undef;
        my $elapsed = Time::HiRes::time() - $t0;
        ok( defined $status && !$status && $elapsed < 12,
            'issue 479 status: a silent peer still returns bounded' );
        close $srv if $srv;
    }


    # Issue 479, cover 47: two foreground serves died and
    # the console never said why - the log tail and exit
    # status were unrecorded in every cover to date. The
    # staging failure diags both through one named helper,
    # and the shared-port foreground cells take the same
    # precondition the 439 cells do: holders cleared and
    # TIME_WAIT waited out on the web port before the start.
    {
        my $log = File::Spec->catfile( $lv_home, 'wscratch', 'death479.log' );
        _write( $log, "starting\nAddress already in use death479\n" );
        my $cli = spawn( [ $PERL, '-e', 'exit 7' ],
            { env => _child_env($lv_home), stdout => $log, stderr => $log } );
        _note_pid($cli);
        _await_exit( $cli, 30 );
        my @diags;
        my $ran = eval {
            no warnings 'redefine';
            local *main::diag = sub { push @diags, $_[0] };
            _diag_staging_failure( $log, $cli, 'death479' );
            1;
        };
        my $text = join q{ }, @diags;
        ok( $ran && $text =~ /death479/ && $text =~ /Address already in use/,
            'issue 479 death: the staging failure diags the serve log tail' );
        ok( $text =~ /CLI exit status 7/,
            'issue 479 death: the staging failure diags the CLI exit' );
        my $src = _slurp(__FILE__);
        my ($helper) = $src =~ /(sub _start_serve \{.*?^\})/ms;
        ok( defined $helper && $helper =~ /_diag_staging_failure\(/,
            'issue 479 death: _start_serve diags its failure through the named helper' );
        for my $tag ( 'fg-' . 'second', 'comp' . 'fail' ) {
            my ($block) = $src =~ /((?:(?!_start_serve).){0,1200}_start_serve\([^)]*'\Q$tag\E')/s;
            $block = q{} if !defined $block;
            ok( $block =~ /_clear_port_holders\(/ && $block =~ /_await_port_timewait_clear\(\s*\$port\b/,
                "issue 479 death: $tag clears holders and waits TIME_WAIT on the web port first" );
        }
    }


    # Issue 479, cover 48: separate homes were never
    # configured, so every companion bound the box-wide
    # default 7531 and collided across the cover pool.
    # _configure_home_ws gives each home its own free port
    # through an explicit registry, never the singleton.
    {
        require Developer::Dashboard::Config;
        require Developer::Dashboard::PathRegistry;
        my @homes = map { Local::WebSocketProbe::make_home() } 1 .. 2;
        my @ports = map { eval { _configure_home_ws($_) } } @homes;
        ok( $ports[0] && $ports[1] && $ports[0] != $ports[1]
              && $ports[0] != 7531 && $ports[1] != 7531,
            'issue 479 ws: separate homes get different ports, neither the default' );
        my @read = map {
            my $paths = Developer::Dashboard::PathRegistry->new( home => $_ );
            Developer::Dashboard::Config->for_paths($paths)->web_settings->{websocket_port};
        } @homes;
        ok( $ports[0] && $read[0] == $ports[0] && $read[1] == $ports[1],
            'issue 479 ws: each home config carries its own port read back' );
        my $src = _slurp(__FILE__);
        for my $home (qw(by_home tk_home es_home zn_home nl_home)) {
            ok( $src =~ /_configure_home_ws\(\s*\$$home\s*\)/,
                "issue 479 ws: $home is configured before its serve" );
        }
    }


    # Issue 479, cover 49: a stop swept box-wide - every
    # titled web and every legacy starter, any home, any
    # port - and four fresh serves died 143 inside seconds.
    # A stop ends its own serve only: another home's titled
    # web and starter stand, its own titled web ends.
    {
        my $b_home = Local::WebSocketProbe::make_home();
        make_path( File::Spec->catdir( $b_home, 'wscratch' ) );
        _configure_home_ws($b_home);
        my $a_port = _unique_free_port();
        my $b_port = _unique_free_port();
        {
            my $paths = Developer::Dashboard::PathRegistry->new( home => $b_home );
            Local::WebSocketProbe::set_web_config(
                Developer::Dashboard::Config->for_paths($paths),
                { port => $b_port } );
        }
        my $log = File::Spec->catfile( $b_home, 'wscratch', 'sweep479.log' );
        my $titled = sub {
            my ($p) = @_;
            my $pid = spawn(
                [ $PERL, '-e', "\$0 = 'd2 web: 127.0.0.1:$p'; sleep 120" ],
                { env => _child_env($b_home), stdout => $log, stderr => $log } );
            _note_pid($pid);
            return $pid;
        };
        my $core = File::Spec->catfile( $b_home, 'wscratch', '_dashboard-core' );
        _write( $core, "sleep 120;\n" );
        my $a_titled  = $titled->($a_port);
        my $b_titled  = $titled->($b_port);
        my $a_starter = spawn(
            [ $PERL, $core, 'serve', '--host', '127.0.0.1', '--port', $a_port ],
            { env => _child_env($b_home), stdout => $log, stderr => $log } );
        _note_pid($a_starter);
        my $title_deadline = time() + 30;
        my $titled_ok = 0;
        while ( time() < $title_deadline ) {
            _heartbeat( 'inline $title_deadline wait', $title_deadline - 30, 30 );
            $titled_ok = _cmdline_of($a_titled) =~ /d2 web: 127\.0\.0\.1:$a_port/
              && _cmdline_of($b_titled) =~ /d2 web: 127\.0\.0\.1:$b_port/ ? 1 : 0;
            last if $titled_ok;
            Time::HiRes::sleep(0.1);
        }
        ok( $titled_ok && !process_exited($a_titled) && !process_exited($a_starter)
              && !process_exited($b_titled),
            'issue 479 sweep: both homes shapes stand before the stop (premise)' );
        # Issue 479: own is proven, not titled - the own
        # web stands under the token record its spawner
        # would write; the other home's shapes carry no
        # proof in this runtime at all.
        ok( _record_own_serve( $b_home, $b_titled, $b_port ),
            'issue 479 sweep premise: the own web token record stands' );
        _run_form( $b_home, 'sweep479-stop', 'stop', 'web' );
        Time::HiRes::sleep(1);
        ok( !process_exited($a_titled),
            'issue 479 sweep: another home titled web survives a stop' );
        ok( !process_exited($a_starter),
            'issue 479 sweep: another home starter survives a stop' );
        ok( process_exited($b_titled),
            'issue 479 sweep: the own token-proven titled web still ends' );
        kill 'KILL', $_ for $a_titled, $a_starter, $b_titled;
        eval { wait_process($_) } for $a_titled, $a_starter, $b_titled;
    }

    # The loop's own construction, judged from this file:
    # the mechanism removed before each attempt, both ports,
    # returns checked, the snapshot after the waits, the
    # shared judgement at its literals, the named helper,
    # and the evidenced guard on the unsettled conviction.
    # A wiring that omits a wait, drops a port, reorders
    # the snapshot, ignores a return, keeps a flat clock or
    # convicts the unevidenced reds here, whatever the
    # manufactured trees do.
    {
        my $src = _slurp(__FILE__);
        # The anchors are built by concatenation so this
        # cell's own text can never be the block it judges.
        my $open  = '# Issue 384, third CodeRabbit round, finding 49112141' . '59:';
        my $close = '# Issue 384, third CodeRabbit round, finding 49112141' . '93:';
        my ($block) = $src =~ /(\Q$open\E.*?)(?=\Q$close\E)/s;
        $block = q{} if !defined $block;
        ok( $block =~ /_clear_port_holders\(\s*\$port,\s*\$wsport\s*\)/,
            'issue 479 settle loop: the holders are cleared on both ports' );
        ok( $block =~ /_await_port_timewait_clear\(\s*\$port\b/,
            'issue 479 settle loop: TIME_WAIT is waited out on the web port' );
        ok( $block =~ /_await_port_timewait_clear\(\s*\$wsport\b/,
            'issue 479 settle loop: TIME_WAIT is waited out on the realtime port' );
        ok( $block !~ /^\s*_await_port_timewait_clear\([^)]*\);\s*$/m,
            'issue 479 settle loop: no TIME_WAIT return is ignored' );
        my $clear_at    = index( $block, '_clear_port_holders' );
        my $web_wait_at = $block =~ /_await_port_timewait_clear\(\s*\$port\b/
          ? $-[0] : -1;
        my $ws_wait_at = $block =~ /_await_port_timewait_clear\(\s*\$wsport\b/
          ? $-[0] : -1;
        my $snapshot_at = $block =~ /=\s*_masters\(\)/ ? $-[0] : -1;
        my $stop_at     = $block =~ /_spawn_cli\([^)]*'stop'/ ? $-[0] : -1;
        ok( $clear_at >= 0 && $web_wait_at > $clear_at
              && $ws_wait_at > $clear_at
              && $snapshot_at > $web_wait_at
              && $snapshot_at > $ws_wait_at
              && $stop_at > $snapshot_at,
            'issue 479 settle loop: holders cleared, both waits, then the snapshot, then the stop' );
        ok( $block =~ /_await_staging\([^;]*?\b20\s*,\s*1\s*,/s,
            'issue 479 settle loop: the settle takes the shared judgement at a bound of 20 sampled every iteration' );
        ok( $block !~ /time\(\)\s*\+\s*20\b/,
            'issue 479 settle loop: no flat 20-second deadline stands' );
        ok( $block =~ /_serve_settle_state\(/,
            'issue 479 settle loop: the ready arms are the named helper' );
        ok( $block =~ /evidenced_attempt[^;]*settled|settled[^;]*evidenced_attempt/s,
            'issue 479 settle loop: the unsettled conviction is guarded by the attempt evidence' );
    }

    # Issue 479, hostile read, the arms judged alone. The
    # manufactured trees above are held by explained
    # liveness in every cell, so the headline progress arm
    # could be deleted whole - the fingerprint reset and
    # all - and every cell would still pass; the dead tree
    # is convicted by the exited-CLI fast path and never
    # reaches the liveness judgement at all; the recheck
    # the cap promises is refused by the HTTP road itself,
    # which returns not-ready at or after the cap deadline
    # without asking the serve; and the maximum the two
    # clocks allow is shorter than the flat bound they
    # replaced. These cells drive the shared judgement
    # through its own seams at a bound of one or two
    # seconds - the fingerprint, the liveness arm and the
    # box-wide master scan stood at known values, so no
    # neighbour suite can hold or convict a cell and none
    # of them needs a clean box - with a guard in every
    # readiness test that turns a wait with no cap into a
    # red cell inside seconds, never a hang: a real cap
    # ends the wait within two readiness calls of closing,
    # so only a wait still polling well past every cap
    # these bounds allow can trip it.
    {
        my $log = File::Spec->catfile( $lv_home, 'wscratch', 'arms479.log' );
        my $web = _unique_free_port();

        # Progress alone, and progress for ever. The
        # fingerprint moves at every sample and the
        # liveness arm explains nothing, so the activity
        # clock is the only thing that can hold the first
        # wait and the cap is the only thing that can end
        # the second.
        my $progress_run = sub {
            my ($ready_after) = @_;
            my ( $samples, $over ) = ( 0, 0 );
            my $t0 = Time::HiRes::time();
            my $got;
            {
                no warnings 'redefine';
                local *main::_staging_fingerprint =
                  sub { 'progress-' . ++$samples };
                local *main::_staging_liveness = sub { 0 };
                local *main::process_exited    = sub { 0 };
                local *main::diag              = sub { };
                $got = _await_staging(
                    $lv_home, $log, $web, $$, {}, 1, 1,
                    sub {
                        my $elapsed = Time::HiRes::time() - $t0;
                        return 'ready'
                          if defined $ready_after
                          && $elapsed >= $ready_after;
                        return 'guard' if $elapsed > 12 && ++$over > 3;
                        return undef;
                    } );
            }
            return ( $got, Time::HiRes::time() - $t0, $samples );
        };
        my ( $held, $held_seconds, $held_samples ) =
          $progress_run->(2.2);
        ok( $held_samples >= 2,
            'issue 479 progress: the fingerprint moved at every sample while liveness explained nothing (premise)' );
        ok( defined $held && $held eq 'ready' && $held_seconds > 2,
            'issue 479 progress: progress alone holds the wait past twice the activity bound to readiness' );
        my ( $forever, $forever_seconds, $forever_samples ) =
          $progress_run->(undef);
        ok( $forever_samples >= 2 && !defined $forever,
            'issue 479 progress: a staging progressing for ever and never binding is still convicted, never held open-ended' );
        ok( $forever_seconds >= 2.5,
            'issue 479 progress: the cap, not the activity clock, closed the progressing staging' );

        # Readiness exactly at the cap, through the HTTP
        # road itself. A real listener answers not-ready
        # until the cap the wait's own heartbeat names,
        # then answers 200: the recheck the judgement
        # promises when a clock closes must ask the serve
        # and see it. A request landing just before the
        # cap is answered only after it, past the deadline
        # that request carries, so no pre-cap poll can be
        # the one that reads ready. The cap is learned
        # from the heartbeat, never assumed, so the cell
        # stands whatever multiple the cap is ruled to.
        my $cap_script =
          File::Spec->catfile( $lv_home, 'wscratch', 'cap479.pl' );
        _write( $cap_script, <<'CAP479' );
use strict;
use warnings;
use IO::Socket::INET;
use Time::HiRes ();
my ( $port, $marker, $flip_file ) = @ARGV;
$SIG{PIPE} = 'IGNORE';
my $srv = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => $port,
    Listen => 5, Proto => 'tcp', ReuseAddr => 1 ) or exit 1;
if ( open my $mfh, '>', $marker ) { print {$mfh} "standing\n"; close $mfh; }
while ( my $c = $srv->accept ) {
    my $buf;
    sysread( $c, $buf, 4096 );
    my $flip;
    if ( open my $ffh, '<', $flip_file ) {
        $flip = <$ffh>;
        close $ffh;
    }
    my $ready = 0;
    if ( defined $flip && $flip =~ /([\d.]+)/ ) {
        my $at  = $1;
        my $now = Time::HiRes::time();
        if ( $now >= $at - 0.45 ) {
            Time::HiRes::sleep( $at + 0.05 - $now ) if $now < $at + 0.05;
            $ready = 1;
        }
    }
    print {$c} $ready
      ? "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
      : "HTTP/1.1 503 Busy\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
    close $c;
}
CAP479
        my $cap_web    = _unique_free_port();
        my $cap_marker = File::Spec->catfile( $lv_home, 'wscratch', 'cap479.parked' );
        my $cap_flip   = File::Spec->catfile( $lv_home, 'wscratch', 'cap479.flip' );
        my $cap_pid    = spawn(
            [ $PERL, $cap_script, $cap_web, $cap_marker, $cap_flip ],
            { env => _child_env($lv_home), stdout => $log, stderr => $log } );
        _note_pid($cap_pid);
        my $cap_stood = $await_marker->($cap_marker);
        my $cap_silent = $cap_stood && !_http_status($cap_web);
        my ( $cap_started, $cap_seconds, $cap_samples );
        $cap_samples = 0;
        my $cap_t0 = Time::HiRes::time();
        my $cap_ready;
        {
            no warnings 'redefine';
            local *main::_staging_fingerprint = sub {
                $cap_started = Time::HiRes::time() if !defined $cap_started;
                return 'progress-' . ++$cap_samples;
            };
            local *main::_staging_liveness = sub { 0 };
            local *main::process_exited    = sub { 0 };
            local *main::diag              = sub {
                if ( !defined $cap_seconds && $_[0] =~ /cap (\d+)s/ ) {
                    $cap_seconds = $1;
                    _write( $cap_flip,
                        sprintf "%.6f\n", $cap_started + $cap_seconds );
                }
            };
            $cap_ready = _await_serve_ready( $lv_home, $log, $cap_web,
                $$, {}, 1 );
        }
        my $cap_elapsed = Time::HiRes::time() - $cap_t0;
        kill 'KILL', $cap_pid;
        eval { wait_process($cap_pid) };
        ok( $cap_silent,
            'issue 479 cap recheck: the listener stood answering not-ready before the cap (premise)' );
        SKIP: {
            skip 'the wait named no cap in its heartbeat, so the flip could not be timed to it',
              2
              if !defined $cap_seconds;
            ok( $cap_ready,
                'issue 479 cap recheck: a serve answering exactly at the cap is seen by the recheck, never refused unread' );
            ok( $cap_elapsed >= $cap_seconds - 0.2,
                'issue 479 cap recheck: readiness landed at the cap, not on a pre-cap poll' );
        }

        # A zombie through the liveness judgement itself.
        # The CLI is a real unreaped zombie and a listener
        # stands on its port, so the exited-CLI fast path
        # cannot fire; the fingerprint stands constant and
        # the master scan empty, so the tree under
        # judgement is the zombie alone. A zombie explains
        # nothing: the arm reads it dead and the activity
        # clock convicts well before the cap a live park
        # would be held to.
        my $z_web = _unique_free_port();
        my ( $z_cli, $z_p1 ) = $spawn_tree->( 'dead', $z_web, 0, 'zombie479-cli' );
        my ( $z_l, $z_p2 ) = $spawn_tree->( 'listen', $z_web, 0, 'zombie479-l' );
        my $z_state = q{};
        if ( open my $sfh, '<', "/proc/$z_cli/stat" ) {
            my $stat = do { local $/; <$sfh> };
            close $sfh;
            my $rp = defined $stat ? rindex( $stat, ')' ) : -1;
            if ( $rp >= 0 ) {
                my @f = split ' ', substr( $stat, $rp + 2 );
                $z_state = @f ? $f[0] : q{};
            }
        }
        my $z_premise = $z_p1 && $z_p2 && $z_state eq 'Z'
          && process_exited($z_cli) && _listener_pids($z_web);
        my ( $z_live, $z_got, $z_over );
        $z_over = 0;
        my $z_t0 = Time::HiRes::time();
        {
            no warnings 'redefine';
            local *main::_staging_fingerprint = sub { 'constant' };
            local *main::_masters             = sub { {} };
            local *main::diag                 = sub { };
            $z_live = _staging_liveness( $z_cli, {} );
            $z_got  = _await_staging(
                $lv_home, $log, $z_web, $z_cli, {}, 2, 1,
                sub {
                    my $elapsed = Time::HiRes::time() - $z_t0;
                    return 'guard' if $elapsed > 12 && ++$z_over > 3;
                    return undef;
                } );
        }
        my $z_elapsed = Time::HiRes::time() - $z_t0;
        kill 'KILL', $z_l;
        eval { wait_process($z_l) };
        eval { wait_process($z_cli) };
        ok( $z_premise,
            'issue 479 zombie: the CLI stood a zombie with a listener on its port, past the fast path (premise)' );
        ok( !$z_live,
            'issue 479 zombie: a zombie tree explains no liveness' );
        ok( !defined $z_got && $z_elapsed < 5,
            'issue 479 zombie: the activity clock convicted the zombie staging well before the cap' );

        # The maximum, measured through the roads
        # themselves and never read from their text: the
        # bound _start_serve hands the HTTP wait is
        # captured at its seam, and the deadline that
        # wait hands its readiness test at that bound is
        # captured the same way, so the whole wait returns
        # at once and no constant is assumed. The two
        # clocks replaced a flat 120 seconds; a staging
        # still progressing at 100 seconds passed before
        # them, so their maximum must never be shorter.
        # The start is read at the first fingerprint, a
        # breath after the wait's own, hence the half
        # second of tolerance and no more.
        my $http_bound;
        {
            no warnings 'redefine';
            local *main::_masters   = sub { {} };
            local *main::_spawn_cli = sub { $$ };
            local *main::_note_pid  = sub { };
            local *main::_await_serve_ready =
              sub { $http_bound = $_[5]; return 1 };
            local *main::_await_staging = sub { $$ };
            _start_serve( $lv_home, $web, 1, 'max479' );
        }
        my ( $max_started, $max_deadline );
        if ($http_bound) {
            no warnings 'redefine';
            local *main::_staging_fingerprint = sub {
                $max_started = Time::HiRes::time() if !defined $max_started;
                return 'constant';
            };
            local *main::_http_status =
              sub { $max_deadline = $_[1]; return 1 };
            _await_serve_ready( $lv_home, $log, $web, $$, {}, $http_bound );
        }
        my $maximum =
          defined $max_deadline && defined $max_started
          ? $max_deadline - $max_started
          : undef;
        diag( sprintf 'issue 479 maximum: bound=%s maximum=%s',
            $http_bound // 'uncaptured',
            defined $maximum ? sprintf( '%.1fs', $maximum ) : 'uncaptured' );
        ok( $http_bound && defined $maximum,
            'issue 479 maximum: the HTTP bound and its deadline were captured at their seams (premise)' );
        ok( defined $maximum && $maximum >= 119.5,
            'issue 479 maximum: the staging maximum is at least the flat 120 seconds the clocks replaced, never a shrunk cap' );


        # Issue 479, Ryan ruling 18 Dec 2026: one shared
        # serve deadline, 180 seconds at most for HTTP
        # staging plus identification together. The phases
        # judged alone above cannot see the sum: a 120-second
        # HTTP cap and a 90-second identification cap, each
        # honouring its own clocks, spend about 210 between
        # them. _start_serve is driven whole on a fake clock
        # - Time::HiRes::time and ::sleep are called fully
        # qualified by the judgement, so the globs are the
        # seam, and a fix that reads a different clock from
        # the judgement it bounds has no seam here. Only the
        # spawn and the probes are stood at known values,
        # never the clocks' logic; liveness holds to every
        # cap, the shape that spends the most. Honesty limit:
        # the fake clock charges sleeps and, in the silent
        # run, status probes at their ten-second bound
        # clamped to any deadline they are handed - /proc
        # scans are free here, so this proves the clocks
        # share one budget, not 180 seconds of wall under
        # load. Cleanup after a failed identification is
        # stood instant: whether it stands inside the 180
        # is not ruled, and no identification residue is
        # pinned either - only the hard upper bound, and
        # that a late HTTP readiness is still attempted
        # rather than the bound met by shrinking the HTTP cap
        # the maximum cell above holds at 119.5.
        my $budget_run = sub {
            my ( $http_at, $ident_at, $charge_probe, $ident_cost ) = @_;
            my $now         = 1_000_000;
            my $t0          = $now;
            my $ident_calls = 0;
            my @result;
            {
                no warnings 'redefine';
                local *Time::HiRes::time  = sub { $now };
                local *Time::HiRes::sleep = sub { $now += $_[0] // 0 };
                local *main::_masters             = sub { {} };
                local *main::_spawn_cli           = sub { $$ };
                local *main::_note_pid            = sub { };
                local *main::_staging_fingerprint = sub { 'constant' };
                local *main::_staging_liveness    = sub { 1 };
                local *main::process_exited       = sub { 0 };
                local *main::_http_status         = sub {
                    my ( $port, $deadline ) = @_;
                    return 1 if $now - $t0 > 400;    # guard: red, never hang
                    if ($charge_probe) {
                        my $cost = defined $deadline
                          ? ( $deadline - $now < 10 ? $deadline - $now : 10 )
                          : 10;
                        $now += $cost if $cost > 0;
                    }
                    return defined $http_at && $now - $t0 >= $http_at ? 1 : 0;
                };
                local *main::_identified_master = sub {
                    $ident_calls++;
                    $now += $ident_cost if $ident_cost;
                    return $$ if $now - $t0 > 400;    # guard: red, never hang
                    return defined $ident_at && $now - $t0 >= $ident_at
                      ? $$ : undef;
                };
                local *main::_run_form             = sub { 1 };
                local *main::_diag_staging_failure = sub { 1 };
                local *main::diag                  = sub { };
                @result = _start_serve( $lv_home, $web, 1, 'budget479' );
            }
            return ( \@result, $now - $t0, $ident_calls );
        };
        my ( $late, $late_s, $late_ident ) = $budget_run->( 119, undef );
        diag("issue 479 budget: HTTP at 119s, unidentified, spent ${late_s}s");
        ok( $late_ident > 0,
            'issue 479 budget premise: a serve answering at 119s still reached identification, so the bound is not met by shrinking the HTTP cap' );
        ok( !$late->[0],
            'issue 479 budget premise: an unidentified serve is not ready' );
        cmp_ok( $late_s, '<=', 180,
            'issue 479 budget: HTTP at 119s plus identification never exceeds one shared 180s serve deadline' );
        my ( $silent, $silent_s ) = $budget_run->( undef, undef, 1 );
        diag("issue 479 budget: silent peer, probes charged, spent ${silent_s}s");
        ok( !$silent->[0],
            'issue 479 budget premise: a silent peer never stages' );
        cmp_ok( $silent_s, '<=', 180,
            'issue 479 budget: charged status probes and the conviction recheck stand inside the shared 180s, never past it' );
        my ( $early, $early_s ) = $budget_run->( 5, 10 );
        ok( $early->[0] && $early->[1] == $$,
            'issue 479 budget control: a serve ready and identified early still stages' );
        # A scan is not free: one identification reading that
        # itself crosses the shared 180s and only then names a
        # master was not identification inside the budget,
        # however true its answer. The charged-probe run above
        # clamps HTTP probes to their deadline; nothing clamps
        # a process-table scan, so acceptance must recheck the
        # clock the scan returned under.
        my ( $scan_late, $scan_late_s ) = $budget_run->( 119, 0, undef, 70 );
        diag("issue 479 budget: identification scan crossing 180s, spent ${scan_late_s}s");
        ok( $scan_late_s > 180 && !$scan_late->[0],
            'issue 479 budget: an identification scan returning past the shared 180s is not accepted' );
        my ( $scan_ok, $scan_ok_s ) = $budget_run->( 5, 0, undef, 70 );
        ok( $scan_ok_s <= 180 && $scan_ok->[0] && $scan_ok->[1] == $$,
            'issue 479 budget control: the same slow identification scan inside the 180s still stages' );

        # Issue 479, same ruling: neighbours are never this
        # staging's progress or liveness. The fingerprint
        # below the judgement counts every master new
        # anywhere on the box, their ticks and their
        # children's, and any listener on the port; the
        # liveness arm queues the CLI plus every new master.
        # A dead staging beside a busy neighbour is held to
        # its caps by somebody else's serve. Real trees, one
        # neighbour at a time so each red names its shape.
        # The liveness calls carry the home and the port:
        # at the old two-argument signature the only
        # neighbour-safe tree is the CLI and its descendants,
        # which loses the detached, reparented master the
        # last control stages - tying that master needs this
        # home's state record and the port, as
        # _identified_master already ties it. Perl ignores
        # the extra arguments today, so the cells red cleanly
        # rather than dying on a missing seam. After the fix
        # box noise is excluded by construction, so no clean
        # box is needed; before it, a foreign master can only
        # deepen a red. The dead CLI is an unreaped zombie,
        # so its ticks stand still.
        {
            my $nbr_web    = _unique_free_port();
            my $nbr_before = _masters();
            my ( $nbr_cli, $nbr_p_cli ) =
              $spawn_tree->( 'dead', $nbr_web, 0, 'nbr479-cli' );
            my $nbr_log =
              File::Spec->catfile( $lv_home, 'wscratch', 'nbr479.log' );
            my $nbr_fp0 = _staging_fingerprint( $lv_home, $nbr_log,
                $nbr_web, $nbr_cli, $nbr_before );
            my ( $nbr, $nbr_p ) =
              $spawn_tree->( 'master-park', $nbr_web, 300, 'nbr479-n' );
            ok( $nbr_p_cli && $nbr_p && _masters()->{$nbr},
                'issue 479 neighbours premise: the CLI exited and the neighbour master stands in the master scan' );
            is( _staging_fingerprint( $lv_home, $nbr_log, $nbr_web,
                    $nbr_cli, $nbr_before ),
                $nbr_fp0,
                'issue 479 neighbours: a new master anywhere on the box, and its ticks, are not this staging progress' );
            ok( !_staging_liveness( $nbr_cli, $nbr_before, $lv_home, $nbr_web ),
                'issue 479 neighbours: a neighbour master explains no liveness for a dead staging' );
            kill 'KILL', $nbr;
            eval { wait_process($nbr) };

            my $nbr_fp1 = _staging_fingerprint( $lv_home, $nbr_log,
                $nbr_web, $nbr_cli, $nbr_before );
            my ( $nbr_lst, $nbr_p_lst ) =
              $spawn_tree->( 'listen', $nbr_web, 300, 'nbr479-l' );
            ok( $nbr_p_lst && _listener_pids($nbr_web),
                'issue 479 neighbours premise: the foreign listener holds the port' );
            is( _staging_fingerprint( $lv_home, $nbr_log, $nbr_web,
                    $nbr_cli, $nbr_before ),
                $nbr_fp1,
                'issue 479 neighbours: a foreign listener on the port is not progress' );
            ok( !_staging_liveness( $nbr_cli, $nbr_before, $lv_home, $nbr_web ),
                'issue 479 neighbours: a foreign listener explains no liveness' );

            # Controls, without which a constant fingerprint
            # and a liveness arm that explains nothing pass
            # every cell above: the own parked CLI, the own
            # log growing, and the own detached master - CLI
            # dead, master holding the port, this home's state
            # record naming its pid and port.
            my ( $nbr_own, $nbr_p_own ) =
              $spawn_tree->( 'wedge', $nbr_web, 300, 'nbr479-own' );
            ok( $nbr_p_own
                  && _staging_liveness( $nbr_own, $nbr_before, $lv_home, $nbr_web ),
                'issue 479 neighbours control: the own parked CLI explains liveness' );
            my $nbr_fp2 = _staging_fingerprint( $lv_home, $nbr_log,
                $nbr_web, $nbr_cli, $nbr_before );
            _write( $nbr_log, "own progress\n" );
            isnt( _staging_fingerprint( $lv_home, $nbr_log, $nbr_web,
                    $nbr_cli, $nbr_before ),
                $nbr_fp2,
                'issue 479 neighbours control: the own log growing is progress' );
            kill 'KILL', $nbr_lst;
            eval { wait_process($nbr_lst) };
            my ( $nbr_det, $nbr_p_det ) =
              $spawn_tree->( 'master', $nbr_web, 300, 'nbr479-det' );
            require Developer::Dashboard::PathRegistry;
            require Developer::Dashboard::JSON;
            my $nbr_paths =
              Developer::Dashboard::PathRegistry->new( home => $lv_home );
            make_path( $nbr_paths->state_root );
            my $nbr_state =
              File::Spec->catfile( $nbr_paths->state_root, 'web.json' );
            _write(
                $nbr_state,
                Developer::Dashboard::JSON::json_encode(
                    {   pid    => $nbr_det + 0,
                        port   => $nbr_web + 0,
                        host   => '127.0.0.1',
                        status => 'running'
                    } ) );
            ok( $nbr_p_det && _listener_pids($nbr_web)
                  && _staging_liveness( $nbr_cli, $nbr_before, $lv_home, $nbr_web ),
                'issue 479 neighbours control: the own detached master, corroborated by this home state record, explains liveness with the CLI dead' );
            unlink $nbr_state;
            kill 'KILL', $_ for $nbr_own, $nbr_det;
            eval { wait_process($_) } for $nbr_own, $nbr_det, $nbr_cli;
        }

        # Two limits, recorded rather than staged in
        # disguise. A worker binding after the issue 515
        # gate and inside the teardown cannot be a premise
        # here: a correct teardown may freeze the family
        # before any post-gate worker binds, and waiting
        # for the bind first puts the worker inside the
        # census, the very shape the cell must not judge -
        # that evidence needs a product seam in the
        # teardown, not a longer race. The ownership
        # marker end to end needs a real serve staged and
        # stopped whole, which no small bound can promise
        # under the cover pool; it belongs with the real
        # serve cells, not these seam cells.
    }
}

# Issue 384, cell four: the stop inside the staging window.
# A stop fired while the serve is still staging - its first
# generation's master standing, its staging not yet complete
# - kills that generation and reports success, and the
# serve's restart loop stages a second generation behind
# the stop that survives holding both ports. The pin fires
# the stop inside the window, judged as a premise on the
# window's own markers. Issue 479 moved the window: a
# foreground serve now records itself, pid and start token,
# before it serves, so state names the port seconds before
# any starman master stands - master-without-state can no
# longer happen, and the old premise red on every leg while
# outcomes stayed green. The staging window today is the
# record standing with no new master yet (probed: state at
# 7.7s, master and accept at 10.4s), and the cell judges the
# settled outcome: whichever generations the stop and the
# loop between them produced, no process of this serve is
# left standing on either port.
{
    _clear_port_holders($port, $wsport);
    my $before = _masters();
    my $log = File::Spec->catfile( $home, 'wscratch', 'serve-ports4.log' );
    my $cli = _spawn_cli( $home, $log, 'serve', '--host', '127.0.0.1',
        '--port', $port, '--workers', 4, '--foreground' );
    my $in_window = 0;
    my $window_deadline = time() + 60;
    while ( time() < $window_deadline ) {
        _heartbeat( 'inline $window_deadline wait', $window_deadline - 60, 60 );
        my $after = _masters();
        my @new = grep { !$before->{$_} } keys %$after;
        my $state = _web_state($home);
        my $staged = $state && $state->{pid} && $state->{port}
          && $state->{port} == $port;
        if ( $staged && !@new ) { $in_window = 1; last; }
        last if @new;
        Time::HiRes::sleep(0.02);
    }
    ok( $in_window,
        'staging window: the stop is fired while the first generation is still staging' );
    my ( $done, $status ) = _run_form( $home, 'ports4-stop', 'stop' );
    ok( $done && defined $status && $status == 0,
        'staging window: the stop reports success' );
    my $gen2_seen = 0;
    my $settle_deadline = time() + 45;
    while ( time() < $settle_deadline ) {
        _heartbeat( 'inline $settle_deadline wait', $settle_deadline - 45, 45 );
        my $now = _masters();
        my @new = grep { !$before->{$_} } keys %$now;
        $gen2_seen = 1
          if @new || _listener_pids($port) || _listener_pids($wsport);
        Time::HiRes::sleep(0.5);
    }
    diag('staging window: a generation stood on the ports after the stop')
      if $gen2_seen;
    ok( !_listener_pids($port),
        'staging window: no generation of the stopped serve holds the web port' );
    ok( !_listener_pids($wsport),
        'staging window: no generation of the stopped serve holds the realtime port' );
    my $after = _masters();
    my @standing = grep { !$before->{$_} } keys %$after;
    ok( !@standing, 'staging window: no serve generation is left standing' );
    _stop_quietly($home);
    _kill_pairs( [ _pair( $cli, 'ports4:cli' ) ] );
    _clear_port_holders($port, $wsport);
}


# Issue 384, third CodeRabbit round, finding 4911214128:
# without procfs rows the foreign-listener read behind
# the realtime staging check returns an empty list, so
# the check can never fire on such a host. The cell
# judges the read directly with the procfs root pointed
# at an empty directory: a listener that is no relation
# of the staged child must still be detected, by the
# fallback the platform offers.
{
    my $eport = _unique_free_port();
    my $elog  = File::Spec->catfile( $home, 'wscratch', 'noprocs-ear.log' );
    my $eready = File::Spec->catfile( $home, 'wscratch', 'noprocs-ear.ready' );
    my $epid  = _spawn_self( $home, $elog,
        DD1123_CHILD => 'foreign-ear', DD1123_PORT => $eport,
        DD1123_COUNT => File::Spec->catfile( $home, 'wscratch', 'noprocs-count.txt' ),
        DD1123_READY => $eready );
    my $erpair = _pair( $epid, 'noprocs:ear' );
    my $hb_start_6848 = Time::HiRes::time();
    for ( 1 .. 100 ) { _heartbeat( 'inline staging poll', $hb_start_6848, 20 ); last if -e $eready; Time::HiRes::sleep(0.2); }
    my $spid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $rm = bless {}, 'Developer::Dashboard::RuntimeManager';
    my @foreign;
    {
        my $empty = File::Temp::tempdir( CLEANUP => 1 );
        local $Developer::Dashboard::RuntimeManager::PROCFS_ROOT = $empty;
        @foreign = $rm->_foreign_listener_pids( $spid, $epid );
    }
    ok( ( grep { $_ == $epid } @foreign ),
        'no procfs: a foreign listener is still detected for the realtime staging check' );
    _kill_pairs( [ $erpair, _pair( $spid, 'noprocs:staged' ) ] );
}

# Issue 384, third CodeRabbit round, finding 4911214097:
# a retained descendant is validated by the creation
# epoch its pair line carries, and the epoch rides on
# the boot time: a boot time that shifts between the
# census and a later sweep makes a standing descendant
# read as gone, and the record is deleted under it. The
# cell stages a worker with an out-of-group child, has
# the product census publish the pair, kills the
# worker, and sweeps under a procfs whose boot time is
# an hour later.
{
    require Developer::Dashboard::FileRegistry;
    my $dir = Developer::Dashboard::FileRegistry->new( paths => $paths )
      ->ajax_spawn_records_dir;
    File::Path::make_path($dir);
    my $out  = File::Spec->catfile( $home, 'wscratch', 'shifted-out.txt' );
    my $wlog = File::Spec->catfile( $home, 'wscratch', 'shifted-parent.log' );
    unlink $out;
    # The worker is a fixture program staged in the home:
    # it forks its retained child into its own session
    # and stands, so the worker's own process group holds
    # the worker alone.
    my $wprog = File::Spec->catfile( $home, 'wscratch', 'shifted-worker.pl' );
    if ( open my $pf, '>', $wprog ) {
        print {$pf} _worker_program();
        close $pf;
    }
    my $wpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, $wprog, $out ],
        { env => _child_env($home), stdout => $wlog, stderr => $wlog,
          process_group => 1 } );
    _note_pid($wpid);
    my $cpid;
    my $hb_start_6896 = Time::HiRes::time();
    for ( 1 .. 100 ) {
        _heartbeat( 'inline staging poll', $hb_start_6896, 20 );
        if ( -e $out ) { $cpid = _slurp($out); $cpid =~ s/\s+//g; last if $cpid; }
        Time::HiRes::sleep(0.2);
    }
    ok( $cpid && _alive( $cpid, _start_token($cpid) ),
        'shifted boot: the retained child stands' );
    my $wepoch = int( Developer::Dashboard::CollectorRunner
        ->_process_creation_epoch_posix($wpid) );
    my $recfile = File::Spec->catfile( $dir, "$wpid.record" );
    if ( open my $rf, '>', $recfile ) {
        print {$rf} "pid=$wpid\npgid=$wpid\nstarttime=$wepoch\nroot=$wpid\nsingleton=\n";
        close $rf;
    }
    my $rm = bless { paths => $paths,
        files => Developer::Dashboard::FileRegistry->new( paths => $paths ) },
      'Developer::Dashboard::RuntimeManager';
    eval { $rm->_census_recorded_ajax_trees };
    ok( ( _slurp($recfile) =~ /^pair=$cpid:/m ),
        'shifted boot: the census publishes the retained pair' );
    kill 'TERM', $wpid;
    eval { Developer::Dashboard::GoRoutine::wait_process($wpid) };
    _judge_dead( 'shifted boot: the worker exits',
        [ _pair( $wpid, 'shifted:worker' ) ], 10 );
    my $fpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $fakeproc = File::Temp::tempdir( CLEANUP => 1 );
    my $btime;
    if ( open my $sf, '<', '/proc/stat' ) {
        while ( my $line = <$sf> ) {
            if ( $line =~ /^btime (\d+)/ ) { $btime = $1; last; }
        }
        close $sf;
    }
    if ( open my $bf, '>', File::Spec->catfile( $fakeproc, 'stat' ) ) {
        print {$bf} "btime " . ( $btime + 3600 ) . "\n";
        close $bf;
    }
    for my $pid ( $cpid, $fpid ) {
        my $pdir = File::Spec->catdir( $fakeproc, $pid );
        File::Path::make_path($pdir);
        if ( open my $in, '<', "/proc/$pid/stat" ) {
            my $stat = do { local $/; <$in> };
            close $in;
            if ( open my $of, '>', File::Spec->catfile( $pdir, 'stat' ) ) {
                print {$of} $stat;
                close $of;
            }
        }
    }
    # A stale control record with no retained pairs,
    # staged so the same call must sweep it: the
    # survival judgement below is only worth anything
    # if the sweep demonstrably ran under the shifted
    # boot time (CodeRabbit finding 4912607836).
    my $dpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $depoch = int( Developer::Dashboard::CollectorRunner
        ->_process_creation_epoch_posix($dpid) );
    kill 'KILL', $dpid;
    eval { Developer::Dashboard::GoRoutine::wait_process($dpid) };
    my $ctlfile = File::Spec->catfile( $dir, "$dpid.record" );
    my $ctl_written = 0;
    if ( open my $cf, '>', $ctlfile ) {
        print {$cf} "pid=$dpid\npgid=$dpid\nstarttime=$depoch\nroot=$dpid\nsingleton=\n";
        $ctl_written = close $cf ? 1 : 0;
    }
    ok( $ctl_written,
        'shifted boot: the stale control record stands written before the sweep (premise)' );
    my $survived;
    {
        local $Developer::Dashboard::CollectorRunner::PROCFS_ROOT = $fakeproc;
        my $pr = bless { paths => $paths }, 'Developer::Dashboard::PageRuntime';
        eval {
            $pr->_record_saved_ajax_spawn(
                pid => $fpid, process_group => $fpid, singleton => '' );
        };
        $survived = -e $recfile ? 1 : 0;
    }
    ok( !-e $ctlfile,
        'shifted boot: the same call sweeps a stale control record under the shifted boot time' );
    ok( $survived,
        'shifted boot: the record carrying the retained pair survives a sweep under a shifted boot time' );
    unlink $recfile;
    _kill_pairs( [ _pair( $cpid, 'shifted:retained' ), _pair( $fpid, 'shifted:fresh' ) ] );
}

# Issue 384, third CodeRabbit round, finding 4911214087:
# spawn records are keyed by pid alone, so when a new
# worker reuses a dead worker's pid, its fresh record
# is written over the old generation's file and the
# retained pairs that file carried are lost. The cell
# stages the old generation's record under a live
# sleeper's pid with an earlier start time, then makes
# the product's own record call for that pid.
{
    require Developer::Dashboard::FileRegistry;
    my $dir = Developer::Dashboard::FileRegistry->new( paths => $paths )
      ->ajax_spawn_records_dir;
    File::Path::make_path($dir);
    my $spid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $rpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $sepoch = int( Developer::Dashboard::CollectorRunner
        ->_process_creation_epoch_posix($spid) );
    my $repoch = int( Developer::Dashboard::CollectorRunner
        ->_process_creation_epoch_posix($rpid) );
    my $recfile = File::Spec->catfile( $dir, "$spid.record" );
    if ( open my $rf, '>', $recfile ) {
        print {$rf} "pid=$spid\npgid=$spid\nstarttime=" . ( $sepoch - 100000 )
          . "\nroot=$spid\nsingleton=\npair=$rpid:$repoch\n";
        close $rf;
    }
    # The retained child's own start token, captured
    # before the write (CodeRabbit finding 4916516888):
    # a pair stored under any other ticks would be
    # rejected at cash-out, so the assertion may not
    # accept an arbitrary suffix.
    my $rticks = _start_token($rpid);
    my $pr = bless { paths => $paths }, 'Developer::Dashboard::PageRuntime';
    eval {
        $pr->_record_saved_ajax_spawn(
            pid => $spid, process_group => $spid, singleton => '' );
    };
    my $kept = 0;
    my $committed = 0;
    for my $f ( glob( File::Spec->catfile( $dir, '*.record' ) ) ) {
        my $text = _slurp($f);
        if ( $text =~ /^pair=$rpid:$repoch(?::$rticks)?$/m ) { $kept = 1; }
        if ( $text =~ /^pid=$spid$/m && $text =~ /^starttime=$sepoch$/m ) {
            $committed = 1;
        }
    }
    ok( $committed,
        'pid reuse: the current generation record was committed by the same call' );
    ok( $kept,
        'pid reuse: the earlier generation record keeps its retained pair when the pid is reused' );
    _kill_pairs( [ _pair( $spid, 'reuse:current' ), _pair( $rpid, 'reuse:retained' ) ] );
}


# A scripted subclass for the late watch's admission
# discipline (finding 4912894325): the listener list and
# the proof read are scripted poll by poll, and every
# signal the watch sends is captured, so the watch's own
# bookkeeping is what is judged.
package D2LateWatchProbe;
use parent 'Developer::Dashboard::RuntimeManager';

sub _runtime_poll_interval { return 0.01 }
sub _listener_pids_for_port {
    my ( $self, $port ) = @_;
    $self->{_probe_poll}++;
    return @{ $self->{_probe_listeners} || [] };
}
sub _proven_serve_listeners {
    my ( $self, $port, $listeners ) = @_;
    if ( my $script = $self->{_probe_proof_script} ) {
        return () if !$script->( $self->{_probe_poll} || 0 );
    }
    return @{$listeners};
}
sub _web_start_processes_for_port {
    my ( $self, $port ) = @_;
    if ( my $script = $self->{_probe_starters_script} ) {
        return $script->( $self->{_probe_poll} || 0 );
    }
    return ();
}
sub _proc_tree_rows {
    my ($self) = @_;
    my $script = $self->{_probe_rows} or return [];
    return $script->( $self->{_probe_poll} || 0 );
}
sub _pid_is_running { return 1 }
sub _reap_child_processes { return 1 }
sub _send_signal {
    my ( $self, $sig, @pids ) = @_;
    push @{ $self->{_probe_signals} },
      [ $sig, $self->{_probe_poll} || 0, @pids ];
    return 1;
}

package main;

# The fifth round's unit and fixture pins: the starter
# matcher's anchoring and option forms, the companion
# bind record's publication, the census target's ticks,
# and the late watch's admission.
{
    Local::WebSocketProbe::set_web_config( $config, { port => $port } );
    my $mm = bless { paths => $paths, config => $config,
        files => Developer::Dashboard::FileRegistry->new( paths => $paths ) },
      'Developer::Dashboard::RuntimeManager';
    my @sleepers;
    my %matched;
    my $titled = 1;
    # The plain serve is a real script named d2, never a
    # $0 rewrite: assigning $0 overwrites the argv and
    # environ area, destroying the runtime-root marker the
    # tokenless judgement reads (test 440). A real tokenless
    # starter is pre-title, so its marker stands intact;
    # the fixture must stand the same way.
    my $plain_d2 = File::Spec->catfile( $home, 'wscratch', 'd2' );
    _write( $plain_d2, "sleep 120;\n" );
    # Issue 479: every own starter is a real script with a
    # real argv, as the plain serve already was - a $0
    # rewrite destroys the runtime-root marker, so a titled
    # space/equals fixture was an unproven neighbour and
    # rightly refused. Only the editor negative keeps the
    # rewrite, having no proof to lose.
    my %starter_argv = (
        'd2 serve'              => [ $PERL, $plain_d2, 'serve' ],
        "d2 serve --port=$port" => [ $PERL, $plain_d2, 'serve', "--port=$port" ],
        "d2 serve --port $port" => [ $PERL, $plain_d2, 'serve', '--port', $port ],
    );
    # Issue 479, the kind gate: the runtime root names the
    # runtime, never the kind, so an own starter carries the
    # serve word beside it, as the launcher sets both before
    # exec - and no other kind's word, so the fixture is one
    # kind only.
    my %serve_env = %ENV;
    delete @serve_env{qw(
        DEVELOPER_DASHBOARD_AJAX_FILE DEVELOPER_DASHBOARD_LOOP_NAME
        DEVELOPER_DASHBOARD_WORKER_RUNTIME
        DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR )};
    $serve_env{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $paths->state_root;
    $serve_env{DEVELOPER_DASHBOARD_WEB_SERVICE}  = 1;
    for my $title (
        'vim d2 serve', "d2 serve --port=$port",
        "d2 serve --port $port", 'd2 serve' )
    {
        # Issue 479: own starters carry the runtime-root
        # marker and the serve word in their initial environ,
        # as the launcher marks a real serve before exec. The
        # editor negative is handed the same environ: its $0
        # rewrite destroys the area either way, and what it
        # judges is the command line's anchoring.
        my $spid = Developer::Dashboard::GoRoutine::spawn(
            $starter_argv{$title}
              || [ $PERL, '-e', '$0 = $ARGV[0]; sleep 120;', $title ],
            { process_group => 1, env => \%serve_env } );
        push @sleepers, _pair( $spid, "matcher:$title" );
        # Each fixture must publish its command line
        # before it is judged (CodeRabbit finding
        # 4915493017): read against the Perl launcher's
        # own line, the editor's negative would pass
        # without the editor ever being staged.
        my $dl = time() + 5;
        my $seen_title = 0;
        while ( time() < $dl ) {
            _heartbeat( 'inline $dl wait', $dl - 5, 5 );
            # The launcher's arguments carry the title
            # from exec, so a substring match can pass
            # before the child assigns $0 (CodeRabbit
            # finding 4916516900): readiness is the whole
            # command line equalling the title, allowing
            # only the trailing padding the rewrite
            # leaves behind.
            my $cmd = _cmdline_of($spid);
            $cmd =~ s/\s+$//;
            # The plain serve carries its real command line
            # from exec, perl and script path included, so
            # its readiness is that whole line, not a title.
            my $want = $starter_argv{$title}
              ? join( q{ }, @{ $starter_argv{$title} } ) : $title;
            if ( $cmd eq $want ) {
                $seen_title = 1;
                last;
            }
            Time::HiRes::sleep(0.1);
        }
        $titled = 0 if !$seen_title;
        my @found = map { $_->{pid} }
          $mm->_web_start_processes_for_port($port);
        $matched{$title} = ( grep { $_ == $spid } @found ) ? 1 : 0;
    }
    ok( $titled,
        'starter matcher: every fixture published its command line (premise)' );
    ok( $matched{'d2 serve'},
        'starter matcher: a plain serve on the configured port is a starter (premise)' );
    ok( $matched{"d2 serve --port $port"},
        'starter matcher: the space form of the port option is a starter (premise)' );
    ok( !$matched{'vim d2 serve'},
        'starter matcher: an editor command line carrying the serve words is not a starter' );
    ok( $matched{"d2 serve --port=$port"},
        'starter matcher: the equals form of the port option is a starter' );

    # The effective port (CodeRabbit finding
    # 4915492876): the CLI's option resolution takes the
    # LAST of a repeated option, so a starter naming two
    # ports is a starter for the second, not the first.
    my $other = $port + 7;
    my $rtitle = "d2 serve --port $other --port $port";
    my @rargv = ( $PERL, $plain_d2, 'serve', '--port', $other, '--port', $port );
    my $rpid = Developer::Dashboard::GoRoutine::spawn(
        \@rargv,
        { process_group => 1, env => \%serve_env } );
    push @sleepers, _pair( $rpid, 'matcher:repeated' );
    my $rdl = time() + 5;
    my $rseen = 0;
    while ( time() < $rdl ) {
        _heartbeat( 'inline $rdl wait', $rdl - 5, 5 );
        my $cmd = _cmdline_of($rpid);
        $cmd =~ s/\s+$//;
        if ( $cmd eq join( q{ }, @rargv ) ) {
            $rseen = 1;
            last;
        }
        Time::HiRes::sleep(0.1);
    }
    ok( $rseen,
        'starter matcher: the repeated-port fixture published its command line (premise)' );
    my @found_last = map { $_->{pid} }
      $mm->_web_start_processes_for_port($port);
    ok( ( grep { $_ == $rpid } @found_last ),
        'starter matcher: a repeated port option is a starter for its last value' );
    my @found_first = map { $_->{pid} }
      $mm->_web_start_processes_for_port($other);
    ok( !( grep { $_ == $rpid } @found_first ),
        'starter matcher: a repeated port option is not a starter for its first value' );
    # Issue 479: the same real shape with no root and no
    # record is a neighbour, claimed by no port. It keeps
    # the serve word, so it is refused for naming no
    # runtime, never for a missing kind word.
    my %unmarked_env = %serve_env;
    delete $unmarked_env{DEVELOPER_DASHBOARD_RUNTIME_ROOT};
    my $upid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, $plain_d2, 'serve', '--port', $port ],
        { process_group => 1, env => \%unmarked_env } );
    push @sleepers, _pair( $upid, 'matcher:unmarked' );
    {
        my $udl = time() + 5;
        while ( time() < $udl ) {
            _heartbeat( 'inline $udl wait', $udl - 5, 5 );
            last if _cmdline_of($upid) =~ /serve --port $port/;
            Time::HiRes::sleep(0.1);
        }
    }
    my @found_unmarked = map { $_->{pid} }
      $mm->_web_start_processes_for_port($port);
    ok( !( grep { $_ == $upid } @found_unmarked ) && !process_exited($upid),
        'starter matcher: an unmarked starter on this port is never claimed and never signalled' );
    _kill_pairs( \@sleepers );

    # The companion bind record (finding 4912894275):
    # publishable, the record reads back; unpublishable,
    # the staging read must still not report success.
    my $files0 = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $bm = bless { files => $files0 },
      'Developer::Dashboard::RuntimeManager';
    my $sidecar = $bm->_companion_bind_failure_file;
    $bm->_record_companion_bind_failure( $wsport );
    ok( $bm->_companion_bind_failure_for($wsport),
        'bind record: a published companion bind failure reads back (premise)' );
    unlink $sidecar;
    unlink "$sidecar.fallback";
    mkdir $sidecar;
    $bm->_record_companion_bind_failure( $wsport );
    ok( $bm->_companion_bind_failure_for($wsport)
          && -f "$sidecar.fallback",
        'bind record: with the primary path blocked the record publishes on the fallback path' );
    rmdir $sidecar;
    unlink "$sidecar.fallback";

    # Failure to publish at all (CodeRabbit finding
    # 4915493031): with both paths blocked, a background
    # start whose companion cannot bind must fail its
    # staging, not report a serve standing with no
    # companion - the staging has no word, and a start
    # that reads as staged on silence is the original
    # finding's shape in its remaining residue.
    mkdir $sidecar;
    mkdir "$sidecar.fallback";
    ok( -d $sidecar && -d "$sidecar.fallback",
        'bind record: both publication paths stand blocked by directories (premise)' );
    _clear_port_holders( $port, $wsport );
    _await_port_timewait_clear($wsport);
    ok( !_listener_pids($port),
        'bind record: the web port stands clear before the unpublishable start (premise)' );
    my $bcount = File::Spec->catfile( $home, 'wscratch', 'bindblocked-count.txt' );
    my $bready = File::Spec->catfile( $home, 'wscratch', 'bindblocked-ready.txt' );
    my $belog  = File::Spec->catfile( $home, 'wscratch', 'bindblocked-ear.log' );
    my $bepid  = _spawn_self( $home, $belog,
        DD1123_CHILD => 'foreign-ear', DD1123_PORT => $wsport,
        DD1123_COUNT => $bcount,     DD1123_READY => $bready );
    my $bready_ok = 0;
    my $bdl       = time() + 20;
    while ( time() < $bdl ) {
        _heartbeat( 'inline $bdl wait', $bdl - 20, 20 );
        if ( -e $bready ) { $bready_ok = 1; last; }
        Time::HiRes::sleep(0.25);
    }
    ok( $bready_ok && _listener_pids($wsport),
        'bind record: the realtime port is occupied before the unpublishable start (premise)' );
    if ($bready_ok) {
        my $blog = File::Spec->catfile( $home, 'wscratch', 'serve-bindblocked.log' );
        my $bcli = _spawn_cli( $home, $blog, 'serve', '--host', '127.0.0.1',
            '--port', $port, '--workers', 2 );
        my $bpair   = _pair( $bcli, 'bindblocked:cli' );
        my $bexited = _await_exit( $bcli, 120 );
        my $bstatus = $bexited ? eval { wait_process($bcli) } : undef;
        ok( $bexited && defined $bstatus && $bstatus != 0,
            'bind record: with both publication paths blocked the start does not report staged' );
        my $blogtext = _slurp($blog) || '';
        ok( $blogtext =~ /realtime port $wsport/,
            'bind record: the failed start names the realtime port in its staging failure (evidence)' );
        _kill_pairs( [$bpair] ) if !$bexited;
        _stop_quietly($home) if _listener_pids($port);
        _kill_pairs( [ _pair( $bepid, 'bindblocked:ear' ) ] );
        _clear_port_holders( $port, $wsport );
    }
    rmdir "$sidecar.fallback";
    rmdir $sidecar;

    # The wildcard host (CodeRabbit finding
    # 4918258357): the residue reading above filters
    # the realtime listeners by the configured host,
    # and a listener bound to a specific address is
    # read as not contending a different specific
    # address. But where the configured host is the
    # wildcard, a specific-address listener DOES
    # contend it: the wildcard bind fails while any
    # listener stands on the port. The cell stages
    # that shape with both record paths blocked - a
    # wildcard-configured start, a foreign listener on
    # 127.0.0.1 holding the realtime port - and the
    # start must fail its staging, not report a serve
    # standing with no companion.
    mkdir $sidecar;
    mkdir "$sidecar.fallback";
    ok( -d $sidecar && -d "$sidecar.fallback",
        'wildcard residue: both publication paths stand blocked by directories (premise)' );
    _clear_port_holders( $port, $wsport );
    _await_port_timewait_clear($wsport);
    ok( !_listener_pids($port),
        'wildcard residue: the web port stands clear before the start (premise)' );
    my $wcount = File::Spec->catfile( $home, 'wscratch', 'wildcard-count.txt' );
    my $wready = File::Spec->catfile( $home, 'wscratch', 'wildcard-ready.txt' );
    my $welog  = File::Spec->catfile( $home, 'wscratch', 'wildcard-ear.log' );
    my $wepid  = _spawn_self( $home, $welog,
        DD1123_CHILD => 'foreign-ear', DD1123_ADDR => '127.0.0.1',
        DD1123_PORT => $wsport, DD1123_COUNT => $wcount,
        DD1123_READY => $wready );
    my $wready_ok = 0;
    my $wdl       = time() + 20;
    while ( time() < $wdl ) {
        _heartbeat( 'inline $wdl wait', $wdl - 20, 20 );
        if ( -e $wready ) { $wready_ok = 1; last; }
        Time::HiRes::sleep(0.25);
    }
    ok( $wready_ok && _listener_pids($wsport),
        'wildcard residue: a specific-address listener holds the realtime port (premise)' );
    if ($wready_ok) {
        my $wlog = File::Spec->catfile( $home, 'wscratch', 'serve-wildcard.log' );
        my $wcli = _spawn_cli( $home, $wlog, 'serve', '--host', '0.0.0.0',
            '--port', $port, '--workers', 2 );
        my $wpair2  = _pair( $wcli, 'wildcard:cli' );
        my $wexited = _await_exit( $wcli, 120 );
        my $wstatus = $wexited ? eval { wait_process($wcli) } : undef;
        ok( $wexited && defined $wstatus && $wstatus != 0,
            'wildcard residue: a wildcard start whose companion is blocked by a specific-address listener does not report staged' );
        my $wlogtext = _slurp($wlog) || '';
        ok( $wlogtext =~ /realtime port $wsport/,
            'wildcard residue: the failed start names the realtime port in its staging failure (evidence)' );
        _kill_pairs( [$wpair2] ) if !$wexited;
        _stop_quietly($home) if _listener_pids($port);
        _kill_pairs( [ _pair( $wepid, 'wildcard:ear' ) ] );
        _clear_port_holders( $port, $wsport );
    }
    rmdir "$sidecar.fallback";
    rmdir $sidecar;

    # The census target's ticks (finding 4912894340): a
    # target admitted under one generation's ticks must
    # take no signal when the pid stands under another
    # generation with the same epoch second.
    my $tslp = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 120;' ], { process_group => 1 } );
    my $tpair = _pair( $tslp, 'ticks:target' );
    my $rows = $mm->_proc_tree_rows;
    my ($trow) = grep { $_->{pid} == $tslp } @$rows;
    my $wpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 120;' ], { process_group => 1 } );
    kill 'KILL', $wpid;
    eval { Developer::Dashboard::GoRoutine::wait_process($wpid) };
    my $trec = {
        pid => $wpid, pgid => $wpid, file => 'ticks.record',
        roots => {}, targets => [], stored_pairs => [],
        _pair_ticks => { $tslp => ( $trow->{ticks} || 0 ) + 999999 },
    };
    $mm->_signal_ajax_record( $rows, $trec,
        [ [ $tslp, $trow->{started}, ( $trow->{ticks} || 0 ) + 999999 ] ],
        'KILL', getpgrp() );
    # A delivered KILL needs a moment to land on a
    # loaded box: the survival judgement waits out a
    # short window before it reads the target's state.
    for ( 1 .. 20 ) {
        last if !_alive( $tslp, $tpair->[1] );
        Time::HiRes::sleep(0.1);
    }
    ok( _alive( $tslp, $tpair->[1] ),
        'census target: a target standing under different start ticks takes no signal' );

    # The positive control (CodeRabbit finding
    # 4915493054): a target whose ticks MATCH its row
    # must take the signal - a guard that refused every
    # ticked target would pass the mismatch case above.
    my $mslp = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 120;' ], { process_group => 1 } );
    my $mpair = _pair( $mslp, 'ticks:match' );
    my $mrows = $mm->_proc_tree_rows;
    my ($mrow) = grep { $_->{pid} == $mslp } @$mrows;
    $mm->_signal_ajax_record( $mrows, $trec,
        [ [ $mslp, $mrow->{started}, $mrow->{ticks} ] ],
        'KILL', getpgrp() );
    _judge_dead(
        'census target: a target standing under matching start ticks takes the signal (control)',
        [$mpair], 5 );
    _kill_pairs( [$tpair] );

    # The census merge's emission (CodeRabbit finding
    # 4915492925): the write merges the current file's
    # retained pairs over the writer's, but the pairs
    # actually emitted come from roots, targets and
    # stored pairs in that order, deduplicated by pid -
    # so a newer retained pair for a pid the writer
    # holds as an older target is merged in and then
    # discarded at emission. The emitted line for the
    # pid must be the newer pair.
    my $xpid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 120;' ], { process_group => 1 } );
    kill 'KILL', $xpid;
    eval { Developer::Dashboard::GoRoutine::wait_process($xpid) };
    my $wpid2 = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 120;' ], { process_group => 1 } );
    kill 'KILL', $wpid2;
    eval { Developer::Dashboard::GoRoutine::wait_process($wpid2) };
    my $mdir = $files0->ajax_spawn_records_dir;
    my $mfile = File::Spec->catfile( $mdir, "$wpid2.record" );
    my $mepoch = 1700000000;
    if ( open my $mf, '>', $mfile ) {
        print {$mf} "pid=$wpid2\npgid=$wpid2\nstarttime=$mepoch\n"
          . "pair=$xpid:1700005000:555001\n";
        close $mf;
    }
    my $mrec = {
        pid => $wpid2, pgid => $wpid2, starttime => $mepoch,
        file => $mfile, roots => {},
        targets => [ [ $xpid, 1700001000, 555000 ] ],
        stored_pairs => [], _pair_ticks => {},
    };
    my $mwrote = $mm->_write_ajax_spawn_record($mrec);
    ok( $mwrote,
        'census merge: the writer reports the record published (premise)' );
    my $mtext = _slurp($mfile) || '';
    my @mpairs = grep { /^pair=$xpid:/ } split /\n/, $mtext;
    ok( @mpairs == 1 && $mpairs[0] eq 'pair=' . $xpid . ':1700005000:555001',
        'census merge: the emitted pair for a pid is the newer retained pair, not the older target' );
    unlink $mfile;

    # The selector's ordering (CodeRabbit finding
    # 4916794787): newness reads the epoch first and the
    # ticks only within an epoch, but the epoch is
    # boot-carried - a backward clock adjustment can
    # give a newer generation a lower epoch than an
    # older one while its ticks run higher. Where both
    # pairs carry ticks, the higher ticks are the newer
    # generation, and the pair retained must be that
    # one, or a later stop rejects the standing process
    # on the older pair's ticks.
    my $xfile = File::Spec->catfile( $mdir, "$wpid2.record" );
    my $xwritten = 0;
    if ( open my $xf, '>', $xfile ) {
        print {$xf} "pid=$wpid2\npgid=$wpid2\nstarttime=$mepoch\n"
          . "pair=$xpid:1700009002:100\n";
        $xwritten = close $xf ? 1 : 0;
    }
    ok( $xwritten
          && ( _slurp($xfile) || '' ) =~ /^pair=$xpid:1700009002:100$/m,
        'census selector: the conflicting stored pair stands written before the crossed write (premise)' );
    my $xrec = {
        pid => $wpid2, pgid => $wpid2, starttime => $mepoch,
        file => $xfile, roots => {},
        targets => [ [ $xpid, 1700009001, 150 ] ],
        stored_pairs => [], _pair_ticks => {},
    };
    my $xwrote = $mm->_write_ajax_spawn_record($xrec);
    ok( $xwrote,
        'census selector: the writer reports the crossed record published (premise)' );
    my $xtext = _slurp($xfile) || '';
    my @xpairs = grep { /^pair=$xpid:/ } split /\n/, $xtext;
    ok( @xpairs == 1 && $xpairs[0] eq 'pair=' . $xpid . ':1700009001:150',
        'census selector: where both pairs carry ticks the higher ticks win over the higher epoch' );
    unlink $xfile;

    # The pair-ticks map (CodeRabbit finding
    # 4915492936): a target tuple carrying no ticks of
    # its own is validated through the record's
    # _pair_ticks map, which a later census rewrites -
    # so a tuple admitted for one generation can be
    # validated against a replacement's ticks written
    # into the map since. Stage a standing sleeper as
    # the replacement: its epoch does not match the
    # tuple's, but the map carries its ticks.
    my $rslp  = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 120;' ], { process_group => 1 } );
    my $rpair = _pair( $rslp, 'pairticks:replacement' );
    my $rrows = $mm->_proc_tree_rows;
    my ($rrow) = grep { $_->{pid} == $rslp } @$rrows;
    my $grec = {
        pid => $wpid2, pgid => $wpid2, file => 'pairticks.record',
        roots => {}, targets => [], stored_pairs => [],
        _pair_ticks => { $rslp => $rrow->{ticks} },
    };
    $mm->_signal_ajax_record( $rrows, $grec,
        [ [ $rslp, $rrow->{started} + 500000 ] ],
        'KILL', getpgrp() );
    for ( 1 .. 20 ) {
        last if !_alive( $rslp, $rpair->[1] );
        Time::HiRes::sleep(0.1);
    }
    ok( _alive( $rslp, $rpair->[1] ),
        'census guard: a target whose epoch fails takes no signal on a later census ticks entry' );
    _kill_pairs( [$rpair] );

    # The late watch's admission (finding 4912894325):
    # a listener proven in one poll and replaced, under
    # the same pid, by a process the fresh proof rejects
    # must take no KILL from the watch's history.
    # The watch judged by generation (CodeRabbit
    # findings 4912894325, 4915492892, 4915492907 and
    # 4915492996): the probe presents process rows poll
    # by poll, so a generation can be held standing, a
    # replacement can arrive under the same pid, and a
    # census can lose the pid's ticks mid-watch - the
    # shapes the first probe never presented.
    my $wp = 999999;
    my $wrow = sub {
        my ($ticks) = @_;
        return [ { pid => $wp, ppid => 1, pgid => $wp, state => 'S',
            started => 1700000000, ticks => $ticks } ];
    };
    my $wfake = sub {
        my ($rows_script, $seed) = @_;
        return bless { paths => $paths, config => $config,
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            _probe_listeners => [$wp], _probe_rows => $rows_script },
          'D2LateWatchProbe';
    };
    # Control: one generation standing throughout takes
    # one TERM and then its KILL when the window runs
    # out - the escalation itself works.
    my $fa = $wfake->( sub { $wrow->(111111) } );
    $fa->_stop_web_late_generations( $port, [], 0 );
    my @fa_term = grep { $_->[0] eq 'TERM' } @{ $fa->{_probe_signals} || [] };
    my @fa_kill = grep { $_->[0] eq 'KILL' } @{ $fa->{_probe_signals} || [] };
    ok( @fa_term == 1 && @fa_kill >= 1,
        'late watch generations: a standing generation takes one TERM and then its KILL (control)' );
    # The seed: the main stop TERMed a generation that
    # has since been replaced under the same pid. The
    # replacement is proven on its own rows from the
    # first poll; it must take its own TERM first and
    # its KILL only after its own window, never the
    # inherited overdue mark.
    my $fb = $wfake->( sub { $wrow->(222222) } );
    $fb->_stop_web_late_generations( $port, [ [ $wp, 111111 ] ], 0 );
    my @fb_term = grep { $_->[0] eq 'TERM' } @{ $fb->{_probe_signals} || [] };
    my @fb_kill = grep { $_->[0] eq 'KILL' } @{ $fb->{_probe_signals} || [] };
    ok( @fb_term >= 1 && @fb_kill >= 1
          && $fb_kill[0][1] >= $fb_term[0][1] + 20,
        'late watch generations: a replacement under a seeded pid takes its own TERM before any KILL' );
    # The matching-generation control (CodeRabbit
    # finding 4917512565): the same seed against rows
    # carrying the seeded generation's own ticks. The
    # main stop's TERM already stands for that
    # generation, so the watch sends no second TERM -
    # an implementation that ignored every seed would
    # send one - while the generation still takes its
    # KILL when the window runs out. Together with the
    # replacement case above, which a pid-only seed
    # fails, the pair closes the seed in both
    # directions.
    my $ff = $wfake->( sub { $wrow->(111111) } );
    $ff->_stop_web_late_generations( $port, [ [ $wp, 111111 ] ], 0 );
    my @ff_term = grep { $_->[0] eq 'TERM' } @{ $ff->{_probe_signals} || [] };
    my @ff_kill = grep { $_->[0] eq 'KILL' } @{ $ff->{_probe_signals} || [] };
    ok( !@ff_term && @ff_kill >= 1,
        'late watch generations: a seed naming the standing generation suppresses its second TERM (control)' );
    # The flapping census: the pid's ticks vanish from
    # the rows mid-watch while the generation stands.
    # The same generation must not take a second TERM
    # under a degraded key.
    my $fc = $wfake->(
        sub { my ($poll) = @_; return $poll <= 5 ? $wrow->(111111) : [] } );
    $fc->_stop_web_late_generations( $port, [], 0 );
    my @fc_term = grep { $_->[0] eq 'TERM' } @{ $fc->{_probe_signals} || [] };
    ok( @fc_term == 1,
        'late watch generations: a census that loses the ticks sends no second TERM to the same generation' );
    # Proof withdrawn (CodeRabbit finding 4916516949):
    # the generation is admitted under its first ticks;
    # then the listing's ticks change and fresh proof
    # stops arriving. The replacement is re-presented
    # only through the listener set, where the admission
    # revalidation must refuse it under the admitted
    # generation's ticks - without that check the
    # replacement takes a TERM as a fresh generation.
    my $fd = bless { paths => $paths, config => $config,
        files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
        _probe_listeners => [$wp],
        _probe_proof_script => sub { $_[0] < 6 },
        _probe_rows => sub {
            my ($poll) = @_;
            return $wrow->( $poll < 6 ? 111111 : 222222 );
        },
      },
      'D2LateWatchProbe';
    $fd->_stop_web_late_generations( $port, [], 0 );
    my @fd_term = grep { $_->[0] eq 'TERM' } @{ $fd->{_probe_signals} || [] };
    my @fd_kill = grep { $_->[0] eq 'KILL' } @{ $fd->{_probe_signals} || [] };
    ok( @fd_term == 1 && !@fd_kill,
        'late watch generations: a replacement whose proof is withdrawn takes no signal' );
    # The renamed successor (CodeRabbit finding
    # 4916794773, under the admission ruling): a
    # generation is admitted, then proved gone - the
    # census empties and proof stops. A successor under
    # the same pid is first seen in its pre-rename
    # window, where the starter evidence proves it and
    # it takes a TERM under its own generation; then
    # its title changes, the starter evidence stops,
    # and it presents as a listener only. Admission is
    # per-generation and ticks are never carried across
    # generations, so the successor stays presented
    # under its own ticks and its escalation completes
    # with its own window's KILL. The watch is called
    # in transition, so the clear polls in the gap do
    # not end it before the successor binds.
    my $fe = bless { paths => $paths, config => $config,
        files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
        _probe_listeners => [$wp],
        _probe_proof_script => sub { $_[0] < 4 },
        _probe_starters_script => sub {
            my ($poll) = @_;
            return () if $poll < 9 || $poll > 11;
            return ( { pid => $wp, ppid => 1, pgid => $wp,
                state => 'S', started => 1700000000, ticks => 222222 } );
        },
        _probe_rows => sub {
            my ($poll) = @_;
            return $poll < 4 ? $wrow->(111111)
              : $poll < 9 ? []
              : $wrow->(222222);
        },
      },
      'D2LateWatchProbe';
    $fe->_stop_web_late_generations( $port, [], 1 );
    my @fe_term = grep { $_->[0] eq 'TERM' } @{ $fe->{_probe_signals} || [] };
    my @fe_kill = grep { $_->[0] eq 'KILL' } @{ $fe->{_probe_signals} || [] };
    ok( @fe_term == 2 && @fe_kill >= 1,
        'late watch generations: a renamed successor keeps its own admission and takes its own KILL' );
    # The KILL's timing (CodeRabbit finding 4918129914):
    # the successor's first KILL may land no earlier
    # than its own TERM plus the escalation window - a
    # regression handing it the predecessor's deadline
    # would satisfy the counts above.
    my $fe_sterm = @fe_term ? $fe_term[-1][1] : 0;
    my ($fe_skill) = grep { $_->[1] >= $fe_sterm } @fe_kill;
    ok( $fe_skill && $fe_skill->[1] >= $fe_sterm + 21,
        'late watch generations: the successor takes its KILL on its own window, not its predecessor\'s' );
}

# Issue 384, the realtime-held staging: the realtime
# port is held by another process before the serve
# starts and the web port is free. The companion's bind
# fails in the child with a warning, and a staging that
# reads only the web port reports success - the serve
# stands with no companion of its own on the realtime
# port, the ticket's third requirement failed in its
# other half (CodeRabbit finding 4909683983). The cell
# holds the realtime port with the test process's own
# listener, starts a background serve, and judges the
# serve's own staging outcome.
{
    _clear_port_holders($port, $wsport);
    _await_port_timewait_clear($wsport);
    my $ecount = File::Spec->catfile( $home, 'wscratch', 'realtimeheld-count.txt' );
    my $eready = File::Spec->catfile( $home, 'wscratch', 'realtimeheld-ready.txt' );
    my $elog   = File::Spec->catfile( $home, 'wscratch', 'realtimeheld-ear.log' );
    my $epid   = _spawn_self( $home, $elog,
        DD1123_CHILD => 'foreign-ear', DD1123_PORT => $wsport,
        DD1123_COUNT => $ecount,     DD1123_READY => $eready );
    my $ready = 0;
    my $dl    = time() + 20;
    while ( time() < $dl ) {
        _heartbeat( 'inline $dl wait', $dl - 20, 20 );
        if ( -e $eready ) { $ready = 1; last; }
        Time::HiRes::sleep(0.25);
    }
    ok( $ready && _listener_pids($wsport),
        'realtime-held staging: the realtime port is occupied before the serve starts' );
    if ($ready) {
        my $log = File::Spec->catfile( $home, 'wscratch', 'serve-realtimeheld.log' );
        my $cli = _spawn_cli( $home, $log, 'serve', '--host', '127.0.0.1',
            '--port', $port, '--workers', 4 );
        my $cli_pair = _pair( $cli, 'realtimeheld:cli' );
        my $exited = _await_exit( $cli, 120 );
        my $status = $exited ? eval { wait_process($cli) } : undef;
        ok( $exited && defined $status && $status != 0,
            'realtime-held staging: the serve does not report staged while its companion cannot take the realtime port' );
        _kill_pairs( [$cli_pair] ) if !$exited;
        my $settle = time() + 10;
        while ( _listener_pids($port) && time() < $settle ) { _heartbeat( 'inline $settle wait', $settle - 10, 10 ); Time::HiRes::sleep(0.25); }
        # Build 962, test 455: a survivor here must name
        # itself, or the red cannot separate the serve's
        # own orphaned workers from a foreign listener.
        for my $holder ( _listener_pids($port) ) {
            my $comm = _slurp("/proc/$holder/comm");
            $comm =~ s/\s+\z//;
            diag( sprintf q{realtime-held settle: holder pid=%d ppid=%s comm=[%s]},
                $holder, _ppid_of($holder) // q{?}, $comm );
        }
        ok( !_listener_pids($port),
            'realtime-held staging: no serve is left standing on the web port' );
        _stop_quietly($home) if _listener_pids($port);
        _kill_pairs( [ _pair( $epid, 'realtimeheld:ear' ) ] );
        _clear_port_holders($port, $wsport);
    }
}

# Issue 515: the abandoned staging's teardown orphans
# workers forked inside its own census. Build 962 test
# 455 red on a quiet ARM64 box, and the manufacture
# replicated it bare: two starman workers ppid 1 in
# accept, holding the web port through a 90-second watch.
# _terminate_spawned_web_child censuses the family once,
# KILLs in reverse with the master last, waits only the
# child and verifies nothing, so a worker forked during
# or after the census - starman still starting its
# workers, or respawning one while the master stands -
# is invisible to it and holds the port forever. The
# cell manufactures that window deterministically: a
# master holding the listen socket whose spawners start
# workers continuously through GoRoutine spawn, each
# binding the same port with ReusePort.
# The teardown must leave no orphan in any attempt, must
# not touch a foreign listener, and must return bounded.
{
    require Developer::Dashboard::RuntimeManager;
    my $o_home = Local::WebSocketProbe::make_home();
    File::Path::make_path( File::Spec->catdir( $o_home, 'wscratch' ) );
    my $master_script =
      File::Spec->catfile( $o_home, 'wscratch', 'orphan515-master.pl' );
    _write( $master_script, <<'MASTER' );
use strict;
use warnings;
use IO::Socket::INET;
use Time::HiRes ();
use POSIX ();
my ( $mode, $port, $marker ) = @ARGV;
my $srv = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1',
    LocalPort => $port,
    Listen    => 5,
    Proto     => 'tcp',
    ReuseAddr => 1,
    ReusePort => 1,
) or POSIX::_exit(1);
if ( $mode eq 'worker' ) { Time::HiRes::sleep(60); POSIX::_exit(0); }
require Developer::Dashboard::GoRoutine;
Developer::Dashboard::GoRoutine->import('spawn');
my $until = Time::HiRes::time() + 60;
if ( $mode eq 'spawner' ) {
    for ( 1 .. 5 ) {
        eval { spawn( [ $^X, $0, q{worker}, $port ], {} ) };
        Time::HiRes::sleep(0.01);
    }
    # The rest fork only when the parent releases the gate
    # at teardown, so the family is never static by census.
    my $gate = $marker . '.gate';
    Time::HiRes::sleep(0.02) while !-e $gate;
    for ( 1 .. 25 ) {
        eval { spawn( [ $^X, $0, q{worker}, $port ], {} ) };
        Time::HiRes::sleep(0.02);
    }
    Time::HiRes::sleep(60);
    POSIX::_exit(0);
}
if ( open my $mfh, '>', $marker ) { print {$mfh} "bound\n"; close $mfh; }
spawn( [ $^X, $0, 'spawner', $port, $marker ], {} ) for 1 .. 8;
Time::HiRes::sleep(60);
POSIX::_exit(0);
MASTER
    # A foreign listener standing through every attempt.
    my $f_port  = _unique_free_port();
    my $f_count = File::Spec->catfile( $o_home, 'wscratch', 'orphan515-count.txt' );
    my $f_ready = File::Spec->catfile( $o_home, 'wscratch', 'orphan515-ready.txt' );
    my $f_log   = File::Spec->catfile( $o_home, 'wscratch', 'orphan515-ear.log' );
    my $f_pid   = _spawn_self( $o_home, $f_log,
        DD1123_CHILD => 'foreign-ear', DD1123_PORT => $f_port,
        DD1123_COUNT => $f_count,     DD1123_READY => $f_ready );
    my $f_dl = time() + 20;
    while ( time() < $f_dl && !-e $f_ready ) { _heartbeat( 'inline $f_dl wait', $f_dl - 20, 20 ); Time::HiRes::sleep(0.25); }
    ok( -e $f_ready && _listener_pids($f_port),
        'issue 515: the foreign listener stood before the teardowns (premise)' );
    my $rm = bless {}, 'Developer::Dashboard::RuntimeManager';
    my ( $orphaned, $premises, $slowest ) = ( 0, 0, 0 );
    for my $try ( 1 .. 6 ) {
        my $o_port = _unique_free_port();
        my $marker =
          File::Spec->catfile( $o_home, 'wscratch', "orphan515-$try.bound" );
        my $log =
          File::Spec->catfile( $o_home, 'wscratch', "orphan515-$try.log" );
        # No process group of its own, the real shape:
        # _start_web_background spawns the web child in
        # the caller's group, so a group kill is no road
        # the teardown has and the pin must not offer it.
        my $master = spawn(
            [ $PERL, $master_script, 'master', $o_port, $marker ],
            { env => _child_env($o_home), stdout => $log, stderr => $log } );
        _note_pid($master);
        my $dl = time() + 20;
        while ( time() < $dl && !-e $marker ) { _heartbeat( 'inline $dl wait', $dl - 20, 20 ); Time::HiRes::sleep(0.05); }
        my $stand = time() + 20;
        my @before;
        while ( time() < $stand ) {
            _heartbeat( 'inline $stand wait', $stand - 20, 20 );
            @before = _listener_pids($o_port);
            last if @before >= 10;
            Time::HiRes::sleep(0.05);
        }
        $premises++ if @before >= 10;
        my $t0 = Time::HiRes::time();
        _write( $marker . '.gate', "go\n" );
        $rm->_terminate_spawned_web_child($master);
        my $elapsed = Time::HiRes::time() - $t0;
        $slowest = $elapsed if $elapsed > $slowest;
        my $settle = time() + 2;
        while ( _listener_pids($o_port) && time() < $settle ) {
            _heartbeat( 'inline $settle wait', $settle - 2, 2 );
            Time::HiRes::sleep(0.1);
        }
        my @after = _listener_pids($o_port);
        if (@after) {
            $orphaned++;
            diag( sprintf 'issue 515: attempt %d left %d orphan(s): %s',
                $try, scalar @after,
                join( ', ',
                    map { "pid=$_ ppid=" . ( _ppid_of($_) // '?' ) } @after ) );
            kill q{KILL}, grep { _cmdline_of($_) =~ /orphan515-master/ } @after;
        }
    }
    ok( $premises == 6,
        'issue 515: every manufactured family stood whole before its teardown (premise)' );
    ok( $orphaned == 0,
        'issue 515: no worker forked inside the census was orphaned on the port' );
    ok( $slowest < 30,
        'issue 515: the teardown returned bounded in every attempt' );
    ok( !process_exited($f_pid) && _listener_pids($f_port),
        'issue 515: the foreign listener was never touched' );
    ok( _slurp($f_count) !~ /TERM/,
        q{issue 515: no signal reached the foreign listener} );
    _kill_pairs( [ _pair( $f_pid, 'orphan515:ear' ) ] );

# Issue 515, the recycled pid (security scan L1): the
# teardown overwrote each member's start ticks on every
# census, killed the family by bare pid, and counted a
# member with no ticks as standing - so a pid recycled
# inside the teardown window was adopted under its new
# ticks and killed, an innocent process taken by a
# staging abort. Ticks are captured once, a pid standing
# under different ticks is gone, every KILL is gated on
# the captured ticks, and undefined ticks never stand.
# The rows are scripted through a probe, because a pid
# reuse cannot be forced; the processes are real.
{
    package D2Ticks515Probe;
    use parent 'Developer::Dashboard::RuntimeManager';
    sub _procfs_available { 1 }
    sub _proc_tree_rows {
        my ($self) = @_;
        $self->{_calls}++;
        my $kid_ticks =
          $self->{_calls} == 1 ? $self->{_first} : $self->{_later};
        # Issue 732 whole run (build 1479, test 546): the
        # rows stood scripted forever, so after issue 619
        # added the verify listing a really closed family
        # warned "still standing after KILL" and the 515
        # control could never green. State and ticks stay
        # scripted while a process lives; a real death
        # (gone, or a zombie awaiting its parent) leaves
        # the listing, as procfs itself answers.
        my $gone = sub {
            my ($p) = @_;
            return 1 if !kill 0, $p;
            if ( open my $st, '<', "/proc/$p/stat" ) {
                my $line = <$st>;
                close $st;
                return 1 if defined $line && $line =~ /\) [ZX] /;
            }
            return 0;
        };
        return [
            ( $gone->( $self->{_master} ) ? () :
              { pid => $self->{_master}, ppid => 1, pgid => 1,
                state => 'T', started => 1, ticks => 100 } ),
            ( $gone->( $self->{_kid} ) ? () :
              { pid => $self->{_kid}, ppid => $self->{_master}, pgid => 1,
                state => $self->{_state} || 'T', started => 1, ticks => $kid_ticks } ),
        ];
    }
    package main;

    my $run_ticks = sub {
        my ( $first, $later ) = @_;
        my $log = File::Spec->catfile( $o_home, 'wscratch', 'ticks515.log' );
        my $master = spawn( [ $PERL, '-e', 'sleep 60' ],
            { env => _child_env($o_home), stdout => $log, stderr => $log } );
        my $kid = spawn( [ $PERL, '-e', 'sleep 60' ],
            { env => _child_env($o_home), stdout => $log, stderr => $log } );
        _note_pid($master);
        _note_pid($kid);
        my $probe = bless {
            _master => $master, _kid => $kid,
            _first  => $first,  _later => $later, _calls => 0,
        }, 'D2Ticks515Probe';
        $probe->_terminate_spawned_web_child($master);
        kill 'CONT', $kid;
        my $alive = !process_exited($kid);
        kill 'KILL', $kid;
        eval { wait_process($kid) };
        return $alive;
    };
    ok( $run_ticks->( 200, 999 ),
        'issue 515 ticks: a pid standing under different start ticks is gone, never killed' );
    ok( !$run_ticks->( 200, 200 ),
        'issue 515 ticks: the same member under its captured ticks is still killed (control)' );
    ok( $run_ticks->( undef, undef ),
        'issue 515 ticks: a member with no start ticks never stands and is never killed' );

    # Issue 515, census expiry (review Major): a member
    # that never reaches stopped inside the census bound -
    # wedged in the kernel - means the family never closed,
    # and a worker forked after the last census would be
    # untracked. The teardown must not treat the collected
    # family as complete in silence: expiry warns that
    # cleanup is incomplete, and a closed family warns
    # nothing. Bounded either way.
    my $run_expiry = sub {
        my ($state) = @_;
        my $log = File::Spec->catfile( $o_home, 'wscratch', 'expiry515.log' );
        my $master = spawn( [ $PERL, '-e', 'sleep 60' ],
            { env => _child_env($o_home), stdout => $log, stderr => $log } );
        my $kid = spawn( [ $PERL, '-e', 'sleep 60' ],
            { env => _child_env($o_home), stdout => $log, stderr => $log } );
        _note_pid($master);
        _note_pid($kid);
        my $probe = bless {
            _master => $master, _kid => $kid, _state => $state,
            _first  => 200,     _later => 200, _calls => 0,
        }, 'D2Ticks515Probe';
        my @warnings;
        my $t0 = Time::HiRes::time();
        {
            local $SIG{__WARN__} = sub { push @warnings, $_[0] };
            $probe->_terminate_spawned_web_child($master);
        }
        my $elapsed = Time::HiRes::time() - $t0;
        kill 'KILL', $kid;
        eval { wait_process($kid) };
        return ( join( q{}, @warnings ), $elapsed );
    };
    my ( $expired, $expired_seconds ) = $run_expiry->('D');
    ok( $expired =~ /incomplete|did not close|not closed/i,
        'issue 515 expiry: a family that never closed warns cleanup is incomplete' );
    ok( $expired_seconds < 30,
        'issue 515 expiry: the expired teardown still returned bounded' );
    my ($closed) = $run_expiry->('T');
    ok( $closed !~ /incomplete|did not close|not closed/i,
        'issue 515 expiry: a closed family warns nothing (control)' )
      or diag("closed family warnings: $closed");
}
}

# Issue 384, the residue reading (CodeRabbit finding
# 4916794763): where the bind record could not be
# published, the staging reads the port table and
# calls the start a conflict when every realtime
# listener is foreign to the child. That shape is
# also a companion that bound its address, failed its
# setup, closed its listener and served through as a
# warning - with a foreign listener standing on
# another loopback address of the realtime port. The
# cell stages exactly that: the setup-fail seam in
# the sessions root, and a foreign ear on 127.0.0.2.
{
    _clear_port_holders($port, $wsport);
    _await_port_timewait_clear($wsport);
    my $sroot = $paths->sessions_root;
    File::Path::make_path($sroot);
    my $seam = File::Spec->catfile( $sroot, 'ws-setup-fail' );
    my $seam_written = 0;
    if ( open my $sf, '>', $seam ) {
        print {$sf} "1\n";
        $seam_written = close $sf ? 1 : 0;
    }
    ok( $seam_written,
        'residue reading: the setup-fail seam stands written before the start (premise)' );
    my $acount = File::Spec->catfile( $home, 'wscratch', 'setupfail-count.txt' );
    my $aready = File::Spec->catfile( $home, 'wscratch', 'setupfail-ready.txt' );
    my $aelog  = File::Spec->catfile( $home, 'wscratch', 'setupfail-ear.log' );
    my $apid   = _spawn_self( $home, $aelog,
        DD1123_CHILD => 'foreign-ear', DD1123_ADDR => '127.0.0.2',
        DD1123_PORT => $wsport, DD1123_COUNT => $acount,
        DD1123_READY => $aready );
    my $aready_ok = 0;
    my $adl       = time() + 20;
    while ( time() < $adl ) {
        _heartbeat( 'inline $adl wait', $adl - 20, 20 );
        if ( -e $aready ) { $aready_ok = 1; last; }
        Time::HiRes::sleep(0.25);
    }
    ok( $aready_ok && _listener_pids($wsport),
        'residue reading: the foreign listener stands on the second loopback address (premise)' );
    if ($aready_ok) {
        my $alog = File::Spec->catfile( $home, 'wscratch', 'serve-setupfail.log' );
        my $acli = _spawn_cli( $home, $alog, 'serve', '--host', '127.0.0.1',
            '--port', $port, '--workers', 2 );
        my $apair   = _pair( $acli, 'setupfail:cli' );
        my $aexited = _await_exit( $acli, 120 );
        my $astatus = $aexited ? eval { wait_process($acli) } : undef;
        ok( $aexited && defined $astatus && $astatus == 0,
            'residue reading: a serve whose companion failed its setup is not killed as a realtime conflict' );
        ok( _listener_pids($port),
            'residue reading: the serve stands on its web port' );
        # The companion's warning is written by the web
        # child, whose stderr the start sends to the
        # dashboard log's stderr sidecar - not to the
        # CLI's own log, which carries only the CLI's
        # words. Both are read.
        my $derr = Developer::Dashboard::FileRegistry->new( paths => $paths )
          ->dashboard_log . '.stderr';
        my $alogtext = ( _slurp($derr) || '' ) . ( _slurp($alog) || '' );
        ok( $alogtext =~ /ws-setup-fail/,
            'residue reading: the serve log carries the companion setup-failure warning (evidence)' );
        my @ws_now = _listener_pids($wsport);
        ok( @ws_now == 1 && $ws_now[0] == $apid,
            'residue reading: no companion listener stands on the realtime port, only the foreign ear (evidence)' );
        _kill_pairs( [$apair] ) if !$aexited;
        _stop_quietly($home) if _listener_pids($port);
        _kill_pairs( [ _pair( $apid, 'setupfail:ear' ) ] );
        _clear_port_holders($port, $wsport);
    }
    unlink $seam;
}

# Issue 384, the foreign listener: the configured-port
# adoption in stop_web takes a port's listeners as the
# serve's family with no evidence that they belong to
# the dashboard, and the late watch signals a port's
# listeners the same way; the build's command-shape
# matching guards only the in-flight starts (CodeRabbit
# finding 4909684017). The cell configures this home's
# web port, stands a same-user listener on it that is
# not the dashboard - a plain listener under a foreign
# title, counting the signals it receives - with no
# serve running, and judges a plain stop against it.
{
    Local::WebSocketProbe::set_web_config( $config, { port => $port } );
    _clear_port_holders($port, $wsport);
    _await_port_timewait_clear($port);
    my $fcount = File::Spec->catfile( $home, 'wscratch', 'foreign-count.txt' );
    my $fready = File::Spec->catfile( $home, 'wscratch', 'foreign-ready.txt' );
    my $flog   = File::Spec->catfile( $home, 'wscratch', 'foreign.log' );
    my $fpid   = _spawn_self( $home, $flog,
        DD1123_CHILD => 'foreign-ear', DD1123_PORT => $port,
        DD1123_COUNT => $fcount,     DD1123_READY => $fready );
    my $ready = 0;
    my $dl    = time() + 20;
    while ( time() < $dl ) {
        _heartbeat( 'inline $dl wait', $dl - 20, 20 );
        if ( -e $fready ) { $ready = 1; last; }
        Time::HiRes::sleep(0.25);
    }
    ok( $ready && _listener_pids($port),
        'foreign listener: the foreign listener stands on the configured port' );
    if ($ready) {
        my $fpair = _pair( $fpid, 'foreign:ear' );
        my ( $done, $status ) = _run_form( $home, 'stop', 'stop' );
        ok( $done && defined $status && $status == 0,
            'foreign listener: the stop reports success' );
        my $terms = 0;
        if ( open my $cf, '<', $fcount ) {
            while ( my $line = <$cf> ) { $terms++ if $line =~ /^TERM/; }
            close $cf;
        }
        ok( $terms == 0,
            'foreign listener: the stop does not signal a listener that is not the dashboard' );
        ok( _alive( $fpair->[0], $fpair->[1] ),
            'foreign listener: the foreign listener is left standing' );
        _kill_pairs( [$fpair] );
    }
}

# Issue 384, the background staging window: the stop
# fired while a background serve is still staging - the
# form whose start runs through the retry loop, which
# the foreground staging-window cell cannot reach
# (CodeRabbit finding 4909684078), and the window in
# which a stop that reads only the state record finds
# nothing to stop (finding 4909683988). The stop is
# synchronized on the start itself: the start's child
# standing in the process table while the serve's state
# does not yet name the port as staged. The settled
# outcome is judged after both processes finish: no
# generation of the start - first or retried - stands
# on either port.
{
    _clear_port_holders($port, $wsport);
    my $before = _masters();
    my $log = File::Spec->catfile( $home, 'wscratch', 'serve-bgwindow.log' );
    my $cli = _spawn_cli( $home, $log, 'serve', '--host', '127.0.0.1',
        '--port', $port, '--workers', 4 );
    my $in_window = 0;
    my $window_deadline = time() + 30;
    while ( time() < $window_deadline ) {
        _heartbeat( 'inline $window_deadline wait', $window_deadline - 30, 30 );
        # The marker is the web launch itself: a child of
        # the start CLI running the dashboard core serve
        # form. A transient process-read child (a ps the
        # start shells out to) is not the launch and does
        # not satisfy the premise (CodeRabbit finding
        # 4910254214).
        my $launched = 0;
        my $desc = _descendants($cli);
        for my $kid ( keys %$desc ) {
            my $cmd = _cmdline_of($kid);
            if ( $cmd =~ /(?:_dashboard-core|developer-dashboard|\bd2)\s+(?:serve|web-foreground|web-ssl-backend-foreground)(?:\s|$)/
                && $cmd =~ /--port $port(?:\s|$)/ ) { $launched = 1; last; }
        }
        my $state = _web_state($home);
        my $staged = $state && $state->{port} && $state->{port} == $port
          && ( $state->{status} || q{} ) eq 'running';
        if ( $launched && !$staged ) { $in_window = 1; last; }
        last if $staged || process_exited($cli);
        Time::HiRes::sleep(0.05);
    }
    ok( $in_window,
        'background staging window: the stop is fired while the background start is still staging' );
    my ( $done, $status ) = _run_form( $home, 'stop', 'stop' );
    ok( $done && defined $status && $status == 0,
        'background staging window: the stop reports success' );
    my $cli_done = _await_exit( $cli, 120 );
    ok( $cli_done, 'background staging window: the start process settled' );
    _kill_pairs( [ _pair( $cli, 'bgwindow:cli' ) ] ) if !$cli_done;
    # Issue 479 proof 1225, ARM64: the first clear poll is
    # not settled. This cell read clear whole, and within
    # seconds a master and its four workers held both ports
    # - the staging helper, titled before it bound the web
    # port and so invisible to a watch that presents only
    # starters and web listeners once its starter is gone -
    # and the red landed on the next cell's doomed bind.
    # Clear must stand continuous before it is believed,
    # so a late generation reds here, where it belongs.
    my $settle_deadline = time() + 120;
    my $clear_since;
    while ( time() < $settle_deadline ) {
        _heartbeat( 'inline $settle_deadline wait', $settle_deadline - 120, 120 );
        my $after = _masters();
        my @new = grep { !$before->{$_} } keys %$after;
        if ( !_listener_pids($port) && !_listener_pids($wsport) && !@new ) {
            $clear_since = time() if !defined $clear_since;
            last if time() - $clear_since >= 20;
        }
        else {
            $clear_since = undef;
        }
        Time::HiRes::sleep(0.5);
    }
    my @holders = ( _listener_pids($port), _listener_pids($wsport) );
    diag( 'background staging window holders: '
          . join( '; ', map { "$_ " . _cmdline_of($_) } @holders ) )
      if @holders;
    ok( !_listener_pids($port),
        'background staging window: no generation of the stopped start holds the web port' );
    ok( !_listener_pids($wsport),
        'background staging window: no generation of the stopped start holds the realtime port' );
    my $after = _masters();
    my @new = grep { !$before->{$_} } keys %$after;
    ok( !@new, 'background staging window: no serve generation is left standing' );
    _stop_quietly($home);
    _clear_port_holders($port, $wsport);
}


# Issue 384, third CodeRabbit round, finding 4911214245:
# the stop's family proof is structural - a master whose
# family holds the realtime port proves the whole family,
# and two co-holders prove each other - so a foreign
# prefork service holding both configured ports is
# adopted and signalled with no dashboard identity
# anywhere. The cell stages such a family (a parent and
# two children holding both ports, counting their
# signals) and judges a plain stop against it: the
# ruling the fix carries is that adoption requires a
# dashboard identity (the exec marker or the serve
# title) or a start-token-validated record naming the
# family; shared ports alone never adopt.
{
    Local::WebSocketProbe::set_web_config( $config,
        { port => $port, websocket_port => $wsport } );
    _clear_port_holders( $port, $wsport );
    _await_port_timewait_clear($port);
    _await_port_timewait_clear($wsport);
    my $fdir = File::Spec->catdir( $home, 'wscratch', 'family' );
    File::Path::make_path($fdir);
    my $fcount = File::Spec->catfile( $fdir, 'count' );
    my $fready = File::Spec->catfile( $fdir, 'ready' );
    my $flog   = File::Spec->catfile( $fdir, 'family.log' );
    # The family is a fixture program staged in the home
    # (as the Ajax handlers are): it binds both ports,
    # forks two children that inherit the sockets, and
    # every member counts its signals into its own file.
    my $fprog = File::Spec->catfile( $fdir, 'family.pl' );
    if ( open my $pf, '>', $fprog ) {
        print {$pf} _family_program();
        close $pf;
    }
    my $fam = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, $fprog, $port, $wsport, $fcount, $fready ],
        { env => _child_env($home), stdout => $flog, stderr => $flog,
          process_group => 1 } );
    _note_pid($fam);
    my $fpair = _pair( $fam, 'family:parent' );
    my $stood = 0;
    my $hb_start_8197 = Time::HiRes::time();
    for ( 1 .. 100 ) {
        _heartbeat( 'inline staging poll', $hb_start_8197, 20 );
        if ( -e $fready && 2 == grep { -e $_ } glob("$fready.kid-*") ) { $stood = 1; last; }
        # A family that exited - its bind refused by holders
        # an earlier cell left standing, proof 1225 - will
        # never stand; say so at once, with the holders.
        last if process_exited($fam);
        Time::HiRes::sleep(0.2);
    }
    if ( !$stood ) {
        my @holders = ( _listener_pids($port), _listener_pids($wsport) );
        diag( 'foreign family did not stand: exited='
              . ( process_exited($fam) ? 1 : 0 )
              . ' holders: '
              . join( '; ', map { "$_ " . _cmdline_of($_) } @holders ) );
    }
    ok( $stood, 'foreign family: the family stands' );
    ok( _listener_pids($port) && _listener_pids($wsport),
        'foreign family: the family holds both configured ports' );
    my @kidpids = map { /kid-(\d+)$/ ? $1 : () } glob("$fready.kid-*");
    my @fampairs = ( $fpair, map { _pair( $_, "family:kid:$_" ) } @kidpids );
    my ( $done, $status ) = _run_form( $home, 'stopfamily', 'stop' );
    ok( $done && defined $status && $status == 0,
        'foreign family: the plain stop reports success' );
    my $terms = 0;
    for my $f ( glob("$fcount-*") ) {
        my $c = _slurp($f);
        $terms += () = $c =~ /TERM/g;
    }
    ok( $terms == 0,
        'foreign family: the stop signals no member of a family with no dashboard identity' );
    _judge_alive( 'foreign family: every member of the family is left standing',
        \@fampairs );
    _kill_pairs( \@fampairs );
}

# Issue 384, third CodeRabbit round, finding 4911214115:
# the realtime staging check scans the port across all
# addresses while the companion binds the configured
# host, so a listener on another address of the same
# port kills a start it does not conflict with. The
# cell holds the realtime port on 127.0.0.2 only and
# judges a serve start on 127.0.0.1.
{
    _clear_port_holders( $port, $wsport );
    _await_port_timewait_clear($wsport);
    my $elog   = File::Spec->catfile( $home, 'wscratch', 'addr-ear.log' );
    my $eready = File::Spec->catfile( $home, 'wscratch', 'addr-ear.ready' );
    my $epid   = _spawn_self( $home, $elog,
        DD1123_CHILD => 'foreign-ear', DD1123_ADDR => '127.0.0.2',
        DD1123_PORT => $wsport,
        DD1123_COUNT => File::Spec->catfile( $home, 'wscratch', 'addr-count.txt' ),
        DD1123_READY => $eready );
    my $erpair = _pair( $epid, 'addr:ear' );
    my $hb_start_8250 = Time::HiRes::time();
    for ( 1 .. 100 ) { _heartbeat( 'inline staging poll', $hb_start_8250, 20 ); last if -e $eready; Time::HiRes::sleep(0.2); }
    ok( -e $eready, 'other-address realtime: the other-address listener stands' );
    my $log = File::Spec->catfile( $home, 'wscratch', 'serve-addr.log' );
    my $cli = _spawn_cli( $home, $log, 'serve', '--host', '127.0.0.1',
        '--port', $port, '--workers', 2 );
    my $exited = _await_exit( $cli, 120 );
    my $status = $exited ? eval { wait_process($cli) } : undef;
    ok( $exited && defined $status && $status == 0,
        'other-address realtime: the serve stages when only another address holds the realtime port' );
    if ( $exited && defined $status && $status == 0 ) {
        ok( _await_companion( $home, $wsport ),
            'other-address realtime: the companion answered the warm-up subscription' );
        _stop_quietly($home);
    }
    else {
        _kill_pairs( [ _pair( $cli, 'addr:cli' ) ] );
    }
    _kill_pairs( [$erpair] );
}

# Issue 384, third CodeRabbit round, finding 4911214159:
# a plain d2 serve on the configured default port
# carries no --port token in its title during the
# interval before its helper spawns, so the stop's
# starter scan cannot recognize it, and with no
# listener yet the stop's late watch can end on its
# first clear poll - the starter then binds after the
# stop has reported success. The cell races a stop
# against plain serves started inside its watch, over
# several attempts, and judges that no attempt leaves
# a generation standing on the configured port. The
# ruling the fix carries is that the scan recognizes a
# starter matching the serve's own published settings
# record during that window.
{
    Local::WebSocketProbe::set_web_config( $config,
        { port => $port, websocket_port => $wsport } );
    my $left      = 0;
    my $evidenced = 0;
    for my $try ( 1 .. 6 ) {
        _clear_port_holders( $port, $wsport );
        # Issue 479: the mechanism removed before the
        # attempt measures the race. The previous attempt's
        # cleanup leaves TIME_WAIT on the reused ports, and
        # a start whose bind waits out the kernel's timer
        # stood unsettled 64 to 67 seconds after the stop's
        # exit in the manufacture - the kernel's clock, not
        # the stop's window. Both ports are waited out, the
        # web port the serve binds and the realtime port its
        # companion binds, the returns checked: an attempt
        # whose ports never cleared is not run, because it
        # would judge the timer again. The masters are
        # snapshotted only after the waits, so nothing that
        # arrived during them is read as this start's.
        my $web_clear = _await_port_timewait_clear($port);
        my $ws_clear  = _await_port_timewait_clear($wsport);
        if ( !$web_clear || !$ws_clear ) {
            diag "default-port start window: attempt $try not run, TIME_WAIT never cleared";
            next;
        }
        my $before = _masters();
        my ( $sdone, $sstatus ) = ( 0, undef );
        my $stoplog = File::Spec->catfile( $home, 'wscratch', "defstop$try.log" );
        my $stopcli = _spawn_cli( $home, $stoplog, 'stop' );
        Time::HiRes::sleep(1.0);
        my $servelog = File::Spec->catfile( $home, 'wscratch', "defserve$try.log" );
        my $servecli = _spawn_cli( $home, $servelog, 'serve',
            '--host', '127.0.0.1', '--workers', '2' );
        # Per-attempt evidence (CodeRabbit finding
        # 4912607883, redefined after proof 727): the
        # attempt counts only when the start was in
        # flight against the stop - its CLI standing at
        # some sample across the stop's run, so the
        # stop's scans ran against a live pre-helper
        # start. Judged only at the stop's exit instant,
        # the premise measures the two CLIs' relative
        # lifetimes once the fixed watch outlasts the
        # start, not the race itself.
        my $inflight = 0;
        my $sdeadline = time() + 120;
        while ( time() < $sdeadline ) {
            _heartbeat( 'inline $sdeadline wait', $sdeadline - 120, 120 );
            $inflight = 1 if !process_exited($servecli);
            if ( process_exited($stopcli) ) { $sdone = 1; last; }
            Time::HiRes::sleep(0.25);
        }
        $sstatus = $sdone ? eval { wait_process($stopcli) } : undef;
        $inflight = 1 if $sdone && !process_exited($servecli);
        my $evidenced_attempt = $inflight && $sdone
          && defined $sstatus && $sstatus == 0;
        $evidenced++ if $evidenced_attempt;
        # The start must settle within the bound and be
        # judged on its listeners before any cleanup runs
        # (CodeRabbit finding 4912607892): a start still
        # pending at the bound is a failed attempt, not a
        # clear port. Issue 479: the bound is the shared
        # two-clock judgement, not a flat clock - under load
        # this startup cycles nanosleep retries and child
        # waits, explained-alive and progressing while its
        # wall time stretches past a flat bound, the same
        # misread in kind as the staging waits. Twenty
        # seconds with no activity and no explained liveness
        # convicts, sixty in total closes a wedged settle,
        # and the settle state is rechecked before either
        # clock convicts.
        my $settled_state = _await_staging(
            $home, $servelog, $port, $servecli, $before, 20, 1,
            sub {
                my $state =
                  _serve_settle_state( $port, $wsport, $before, $servecli );
                return $state eq 'unsettled' ? undef : $state;
            } );
        my $settled = defined $settled_state ? 1 : 0;
        $left = 1 if defined $settled_state && $settled_state eq 'left';
        if ( $evidenced_attempt && !$settled ) {
            diag "default-port start window: attempt $try did not settle within its bound";
            $left = 1;
        }
        _stop_quietly($home);
        _clear_port_holders( $port, $wsport );
        _await_exit( $servecli, 30 );
        last if $left;
    }
    ok( $evidenced >= 1,
        'default-port start window: at least one attempt ran with the start in flight against the stop' );
    ok( !$left,
        'default-port start window: no start binds after a stop reports success in its pre-helper window' );
}

# Issue 384, third CodeRabbit round, finding 4911214193:
# the listener proof's title arm reads a field the
# process rows never carry, so it is dead: a foreground
# master whose companion never bound (so no family arm
# proves it either) is TERMed by the title sweep but
# dropped from the kill escalation and the late watch,
# and the stop reports success with the master still
# holding the web port. The cell stages that shape - a
# foreground serve with its realtime port held by a
# foreign listener and a driven tree keeping its
# teardown busy - and judges the master and the port
# once the stop web form has reported.
{
    _clear_port_holders( $port, $wsport );
    _await_port_timewait_clear($wsport);
    my $elog   = File::Spec->catfile( $home, 'wscratch', 'fg-ear.log' );
    my $eready = File::Spec->catfile( $home, 'wscratch', 'fg-ear.ready' );
    my $epid   = _spawn_self( $home, $elog,
        DD1123_CHILD => 'foreign-ear', DD1123_PORT => $wsport,
        DD1123_COUNT => File::Spec->catfile( $home, 'wscratch', 'fg-count.txt' ),
        DD1123_READY => $eready );
    my $erpair = _pair( $epid, 'fg:ear' );
    my $hb_start_8400 = Time::HiRes::time();
    for ( 1 .. 100 ) { _heartbeat( 'inline staging poll', $hb_start_8400, 20 ); last if -e $eready; Time::HiRes::sleep(0.2); }
    my $ear_ok = -e $eready
      && ( grep { $_ == $epid } _listener_pids($wsport) );
    ok( $ear_ok,
        'foreground escalation: the foreign listener holds the realtime port before the serve starts' );
    my ( $ready, $master, $cli ) = $ear_ok
      ? _start_serve( $home, $port, 2, 'fg', foreground => 1 )
      : ( 0, undef, undef );
    ok( $ready, 'foreground escalation: the foreground serve staged' )
      if $ear_ok;
    if ($ready) {
        my $mpair = _pair( $master, 'fg:master' );
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'stubborn-root.pl',
            q{}, 'stubborn-root', 2 );
        ok( @$pairs >= 2, 'foreground escalation: the stubborn tree is live before the stop' );
        my ( $done, $status ) = _run_form( $home, 'stopwebfg', 'stop', 'web' );
        ok( $done && defined $status && $status == 0,
            'foreground escalation: the stop web form reports success' );
        ok( !_alive( $master, $mpair->[1] ) && !_listener_pids($port),
            'foreground escalation: the foreground master is terminated and its port released before the stop reports success' );
        _kill_pairs($pairs);
        _stop_quietly($home);
    }
    _kill_pairs( [$erpair] );
    _clear_port_holders( $port, $wsport );
}

done_testing();

__END__

=head1 NAME

t/1123-serve-stop-spawned-trees.t - the stop and restart forms terminate everything the serve spawned

=head1 PURPOSE

This file pins the behaviour of issue 343: on every stop and restart form (d2 stop, d2 restart, d2 stop web, d2 restart web, and the natural endings of a foreground serve), every process the serve spawned - the web workers, the Ajax-spawned subprocess trees, the websocket command producers and their descendants - is terminated with the serve, and a restart starts from a clean set with nothing of the old set left running. Each census case behind the ticket closes here on a judged cell, staged the way the census staged it: real serves through the real CLI against a fixture home, trees and producer families held live across the form, and survival judged by pid and start token so a recycled pid counts as terminated.

=head1 WHY IT EXISTS

The investigation behind the ticket staged 102 cases against the product as built and found one uniform gap: the stop and restart forms terminate the serve's own processes (and the collectors, on the plain forms) and nothing else the serve spawned, because no spawned set stands in any set the stop path enumerates - the Ajax spawn is registered nowhere the stop reads, and the websocket producers' teardown belongs to the companion's own shutdown paths, which the control side's stop does not drive. These pins exist so the ruled fix - the shutdown connected to the companion's teardown at the web end, and a validated spawn record with a group-plus-census reach at the Ajax end - is judged on the staged shapes themselves, including the hard ones: descendants that leave the process group, grandchildren daemonised to pid 1 before the form lands, trees whose root or request already ended, producers inside their no-listener grace, and children born inside the stop window. Two limits are recorded with the pins. On the second-signal path, the cell judges only the serve's immediate exit: the trees' survival on a direct second signal is the documented cost of the escape hatch, because requiring the teardown on the very path that exists for a wedged teardown would defeat it. And the spawn record's start-token validation cannot be staged from outside the record's own format - a pid reuse cannot be forced - so its cell judges the observable consequence, that a stop acting on a stale record signals no standing process, while the token-mismatch bite itself belongs to the record mechanism's own coverage. The token's source is pinned separately, by the token-source cell: staged with the primary source absent, the record must carry the standing worker's creation epoch from the collector's portable source in its starttime field, and that record must validate at a cash-out run with the root standing in its real place. The singleton re-engagement shape the census found is pinned here as the spawn record's own discipline, on the ticket's ruling: a fresh drive of a name whose recorded worker fails start-token validation respawns, rather than stalling on the stale record. The same discipline is judged across a serve generation: a name whose worker died under a previous serve, the death unnoticed at that serve's stop, respawns under the next serve that drives it. Six further cells pin the record's edges ahead of their fixes: a token written by the portable source's ps fallback under a shifted time zone must still validate at the stop; a boot time that shifts between the spawn and the stop must not orphan the recorded tree; a token lookup that throws must leave the spawn unharmed, the worker streamed and terminated normally; a stop's own sweeps must not orphan a recorded worker's out-of-group child by signalling the worker before any census has run; a process whose name carries a newline must stand inside the census and be terminated with its tree; and a pid recycled inside the cash-out's signal window must admit neither the replacement process nor its children to the later passes, while a validated descendant of the real tree is still reached in the same cash-out. The signal step's own half of that discipline is pinned at unit level: a target admitted from an earlier census is revalidated against the final listing before it is signalled, judged by the survival of the live process that now holds the pid. The wait window's own admissions are pinned by their timing: a presented child felled before the validated descendant's KILL-step death was signalled at the window's TERM step, on admission, without revalidation. A producer family that ignores TERM is pinned against the control-side stop on the same expectation as the cooperative families, with a direct signal to the serve master as its counterweight, so a failure names the route that bypassed the companion teardown. Three further cells, for issue 384, judge the serve's own ports: a serve stopped by the immediate-exit path must leave no worker holding either of its listening ports, a serve started on ports a previous serve's workers still hold must not report staged on their answers, and the acceptance sequence whole - serve, immediate-exit stop, second serve on the same ports - must show the second serve's own workers holding both ports with its realtime warm-up answered by its own companion, the listener identity read from the process table rather than inferred from the answers. A fourth cell judges the stop fired inside the staging window: it must leave no generation standing on either port, however many generations the serve's restart loop stages behind the stop. Three further cells judge the staging and the stop from the other side: a serve whose realtime port is already held must not report staged on its web port alone; a stop must not signal a listener on the configured port that is not the dashboard's, however it came to stand there; and the staging-window judgement is repeated for the background form, whose start runs through the retry loop, synchronized on the start's own child standing before its state names the port. Two unit-level blocks judge the spawn record's lifecycle: a record carrying retained pairs must survive the spawn sweep that runs at every record call, and a record whose worker's pid has been recycled must still deliver its retained pairs to the record pass's signals, without the unrelated process holding the pid being touched. The third round's cells judge the shapes the composed build left: a foreign prefork family holding both ports, which shared ports alone must never adopt; a realtime listener on another address, which is no conflict; a default-port start inside a stop's watch; a retained descendant under a shifted boot time; a spawn record under a reused pid; a foreign listener read without procfs; and a foreground master the escalation must not drop.
The fifth round adds the rebuilt lifecycle's own claims:
a companion bind failure whose record cannot be
published must still fail the staging read; a starter
matcher must anchor on the dashboard executable and know
the port option's equals form; the late watch must key
its admission and its signal history to a process
generation, not a bare pid; and a census target carrying
raw start ticks must be judged on them, not on the
boot-carried epoch alone.

=head1 WHEN TO USE

Run this file when changing the serve lifecycle: the stop and restart paths in the runtime manager, the web child's signal handling, the websocket companion's teardown, the saved-Ajax spawn and its record, or the CLI's stop and restart forms. It is also the file to extend when a new spawned set is added to the serve: the new set's tree or family belongs in the form sections' standing set.

=head1 HOW TO USE

Run it with prove from the repository root in the usual way: prove -Ilib -Iblib/lib -Iblib/arch t/1123-serve-stop-spawned-trees.t. The file builds its own fixture homes, writes its fixture Ajax handlers and websocket skills into them, starts real serves on free ports, drives real subscriptions and Ajax calls with child copies of itself, applies each form through the real CLI, and censuses the staged pids and their start tokens before and after. It is staged on Linux in this file; the other platforms carry their own cells in their own chains. A full run takes several minutes, because each form section starts a real serve.

=head1 WHAT USES IT

Nothing in the product uses this file. The release and merge proofs run it as part of the suite, and the issue 343 branch carries it as the ticket's pin set.

=head1 EXAMPLES

A form section, in outline:

    # the standing set is driven against one serve
    # the form is applied through the CLI
    # every staged pid is judged dead by pid and start token

The timing cells keep the census's staged bounds:

    # stop issued four seconds into the request
    # the child is born at eight seconds
    # both are judged dead once the stop and its bound complete

The scope guards judge the other direction:

    # a collector-scope stop leaves the web serve and its trees standing
    # a bystander runtime's serve and tree stand untouched

=cut
