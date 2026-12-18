use strict;
use warnings;

# Issue 617 (479 follow-up): the serve workers starter is
# tokenless pre-helper, and tokenless record writers can
# deadlock a start/stop road. Pins stacked on the 479
# composed head 79ef3224e (18 Dec 2026); implementation
# after 479 merges, every seat re-verified at the merged
# head first. Proven identity stands in full: only recorded
# pid plus ticks/creation plus own scope, rechecked before
# signals; tokenless, legacy or ambiguous processes are
# named, never killed. Nothing here re-widens a sweep:
# 479's shape refusal of 'serve workers' in the late watch
# and sweep (t/09) is not asked to move - the starter must
# prove itself by a record or marker its own road mints,
# and only when it actually starts the web service.
#
# Writer census at 79ef3224e, every identity-record writer:
# 1. Web state, _write_web_state. Identity continuity keeps
#    a same-pid token, but a first write whose
#    _record_identity_fields token read failed, and the
#    error/stopped final writes in _run_web_child when no
#    tokened record stands, publish pid with no token.
# 2. Supervisor state, _write_collector_supervisor_state.
#    Self-writes stamp a token; a spawner write for another
#    pid with a failed token read publishes pid tokenless.
# 3. Collector loop, _write_loop_state. Same shape: self
#    stamps, another pid tokenless stands.
# 4. Ajax rewrite, _write_ajax_spawn_record: prints
#    starttime unconditionally, empty when the record has
#    none. The initial ajax writer in PageRuntime already
#    writes none without a token - the shape to copy.
# 5. System menu instance record, SystemMenu::Runner
#    (missed in the first census, cross-pair attack). On a
#    token platform the claim and completion already refuse
#    a tokenless record, pinned below so 617 cannot regress
#    it. None mode (Windows) writes pid only by 436's
#    design, the menu unsupported there: named for Ryan,
#    not silently claimed complete-or-none.
# 6. Bare pidfiles (web, supervisor, collector .pid) carry
#    a number only. 479 made them discovery, never proof;
#    they are not identity records and are not pinned here,
#    but no road may treat one as a standing generation.
# _record_identity_fields and _loop_identity_fields are the
# common root: a failed token read returns kind and scope
# with no token, and every caller publishes it anyway.
#
# The deadlock, by code and staged below:
# _refuse_start_over_standing_record judges the recorded
# pid's liveness alone - no token, no status. A tokenless
# or stopped record whose pid is live (recycled, or a
# stranger) refuses every start for ever, while a stop
# correctly refuses to signal the unproven holder. Start
# blocked, stop cannot clear it: that is the deadlock.
#
# AC1 staging limit, named: there is no hold seam in the
# workers road. The cell holds the real starter with
# SIGSTOP once the core stands and its config write has
# landed, on an occupied port so the start cannot finish
# first. A product hold seam (an env-named pause before
# serve_all, test-only) would make this exact on every leg;
# without one the cell is Linux-only and Windows/macOS are
# owed named, not passed by skip. If the fix mints the
# record only inside serve_all after staging checks, this
# cell may stop the starter before the mint - the seam is
# the honest close, and the implementer should say so
# rather than weaken the pin.
#
# Unruled, for Ryan: what 'set aside safely' means on disk
# (these pins require only named, not signalled, and the
# road completes), the naming channel (a warning is
# accepted here), whether a starter whose token cannot be
# read may run at all, and which port a workers starter
# record names when it starts on the defaults.

use Cwd qw(getcwd);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use IO::Socket::INET;
use Test::More;
use Time::HiRes qw(sleep time);

use lib 'lib';
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::JSON qw(json_encode);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;
use Developer::Dashboard::SystemMenu::Runner;

my $repo = getcwd();
my @own;
END { kill 9, grep { $_ && $_ != $$ } @own }

sub _manager {
    my ($home) = @_;
    my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $store  = Developer::Dashboard::Collector->new( paths => $paths );
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => $store, files => $files, paths => $paths );
    my $manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "no app in this file\n" },
        config => $config, files => $files, paths => $paths, runner => $runner,
    );
    return ( $manager, $paths, $files, $config, $runner );
}

sub _sleeper {
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'while (1) { sleep 1 }' ], {} );
    push @own, $pid;
    return $pid;
}

sub _write_raw {
    my ( $file, $data ) = @_;
    my ($dir) = $file =~ /\A(.*)[\/\\][^\/\\]+\z/;
    make_path($dir) if $dir && !-d $dir;
    open my $fh, '>:raw', $file or die "$file: $!";
    print {$fh} ref $data ? json_encode($data) : $data;
    CORE::close $fh;
}

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
delete $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
my ( $manager, $paths, $files, $config, $runner ) = _manager($home);
my $innocent = _sleeper();
ok( kill( 0, $innocent ), 'premise: the innocent sleeper stands' );

# AC3: tokenless legacy never deadlocks, never signalled.
for my $case (
    [ 'tokenless running', { pid => $innocent, port => 1, status => 'running' } ],
    [ 'stopped, pid recycled', { pid => $innocent, port => 1, status => 'stopped' } ],
    [ 'pid only', { pid => $innocent } ],
  )
{
    my ( $name, $record ) = @$case;
    _write_raw( $files->web_state, $record );
    my @warnings;
    my $started = time();
    my $ok = eval {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $manager->_refuse_start_over_standing_record;
        1;
    };
    my $error = $@;
    ok( $ok, "617 legacy: a $name web record naming a live stranger does not refuse the start" )
      or diag "error: $error";
    ok( time() - $started < 30, "617 legacy: the $name judgement is bounded" );
    like( join( '', @warnings ), qr/tokenless|legacy|unproven|no (?:start )?token/i,
        "617 legacy: the $name record is named, not silently dropped" );
    ok( kill( 0, $innocent ), "617 legacy: the stranger is never signalled ($name)" );
}

# Control: a proven standing record still refuses, so
# refusing nothing cannot pass.
{
    my %identity = $manager->_record_identity_fields( $innocent, 'serve' );
    SKIP: {
        skip 'no identity token readable on this leg; control owed', 2
          if !defined $identity{startticks} && !defined $identity{starttime};
        _write_raw( $files->web_state,
            { pid => $innocent, port => 1, status => 'running', %identity } );
        my $ok = eval { $manager->_refuse_start_over_standing_record; 1 };
        ok( !$ok && $@ =~ /retained|standing/i,
            '617 control: a token-exact standing record still refuses a second serve' );
        ok( kill( 0, $innocent ), '617 control: refusal signals nobody' );
    }
    unlink $files->web_state;
}

# Cross-pair attack: a token standing but mismatched is the
# recycled generation itself, not proof. Liveness alone
# refuses over it exactly as over a tokenless record.
{
    my %identity = $manager->_record_identity_fields( $innocent, 'serve' );
    SKIP: {
        skip 'no identity token readable on this leg; mismatch owed', 3
          if !defined $identity{startticks} && !defined $identity{starttime};
        $identity{startticks} += 999_999 if defined $identity{startticks};
        $identity{starttime}  += 999_999 if defined $identity{starttime};
        _write_raw( $files->web_state,
            { pid => $innocent, port => 1, status => 'running', %identity } );
        my @warnings;
        my $ok = eval {
            local $SIG{__WARN__} = sub { push @warnings, $_[0] };
            $manager->_refuse_start_over_standing_record;
            1;
        };
        ok( $ok, '617 legacy: a mismatched-token record naming a live stranger does not refuse the start' )
          or diag "error: $@";
        like( join( '', @warnings ), qr/tokenless|legacy|unproven|stale|mismatch|does not match|recycled/i,
            '617 legacy: the mismatched record is named' );
        ok( kill( 0, $innocent ), '617 legacy: the mismatched stranger is never signalled' );
    }
    unlink $files->web_state;
}


# AC2: each writer seat. A writer handed a pid with no
# token and no tokened record standing must publish a
# complete proven record or none - never pid tokenless.
# Reading the live token itself is a complete record and
# passes; so is refusing the pid.
sub _tokenless_pid_standing {
    my ($record) = @_;
    return 0 if ref $record ne 'HASH' || !$record->{pid};
    return ( !defined $record->{startticks} && !defined $record->{starttime} ) ? 1 : 0;
}

{
    eval { $manager->_write_web_state( { pid => $innocent, status => 'running', port => 1 } ) };
    ok( !_tokenless_pid_standing( eval { $manager->web_state } ),
        '617 writer: the web state writer never publishes a tokenless pid' );
    unlink $files->web_state;

    eval {
        $manager->_write_collector_supervisor_state(
            { pid => $innocent, status => 'running', watched_names => [] } );
    };
    ok( !_tokenless_pid_standing( eval { $manager->_collector_supervisor_state } ),
        '617 writer: the supervisor writer never publishes a tokenless pid' );

    my $loop_dir = $paths->collector_dir('i617.collector');
    make_path($loop_dir) if !-d $loop_dir;
    eval { $runner->_write_loop_state( 'i617.collector', { pid => $innocent, status => 'running' } ) };
    ok( !_tokenless_pid_standing( eval { $runner->loop_state('i617.collector') } ),
        '617 writer: the collector loop writer never publishes a tokenless pid' );

    my $ajax = File::Spec->catfile( $home, 'i617-ajax.record' );
    my $wrote = eval {
        $manager->_write_ajax_spawn_record(
            { file => $ajax, pid => $innocent, pgid => $innocent } );
    };
    my $body = '';
    if ( open my $fh, '<', $ajax ) { local $/; $body = <$fh> // ''; CORE::close $fh }
    ok( $body eq '' || $body =~ /^start(?:time|ticks)=\d+/m,
        '617 writer: the ajax rewrite never publishes a record with an empty token' )
      or diag "ajax record: $body";
}

# A token read that fails is the common root, at EVERY
# writer (cross-pair attack: web alone was pinned). The
# token seams return undef, so no writer can legitimately
# read the live token; complete-or-none then means none.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_identity_token = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub { return undef };
    unlink $files->web_state;
    eval {
        $manager->_write_web_state( {
            pid => $innocent, status => 'running', port => 1,
            $manager->_record_identity_fields( $innocent, 'serve' ),
        } );
    };
    ok( !_tokenless_pid_standing( eval { $manager->web_state } ),
        '617 writer: a failed token read leaves no tokenless web record' );
    unlink $files->web_state;

    eval {
        $manager->_write_collector_supervisor_state( {
            pid => $innocent, status => 'running', watched_names => [],
            $manager->_record_identity_fields( $innocent, 'collector-supervisor' ),
        } );
    };
    ok( !_tokenless_pid_standing( eval { $manager->_collector_supervisor_state } ),
        '617 writer: a failed token read leaves no tokenless supervisor record' );

    my $dir = $paths->collector_dir('i617.failed');
    make_path($dir) if !-d $dir;
    eval {
        $runner->_write_loop_state( 'i617.failed',
            { pid => $innocent, status => 'running', $runner->_loop_identity_fields($innocent) } );
    };
    ok( !_tokenless_pid_standing( eval { $runner->loop_state('i617.failed') } ),
        '617 writer: a failed token read leaves no tokenless loop record' );

    # Self-stamp shape: a loop writing its own state whose
    # token read fails must not publish itself tokenless.
    my $self_dir = $paths->collector_dir('i617.self');
    make_path($self_dir) if !-d $self_dir;
    eval { $runner->_write_loop_state( 'i617.self', { pid => $$, status => 'running' } ) };
    ok( !_tokenless_pid_standing( eval { $runner->loop_state('i617.self') } ),
        '617 writer: a failed self token read leaves no tokenless loop record' );

    my $ajax = File::Spec->catfile( $home, 'i617-ajax-failed.record' );
    my %fields = $manager->_record_identity_fields( $innocent, 'ajax' );
    eval {
        $manager->_write_ajax_spawn_record(
            { file => $ajax, pid => $innocent, pgid => $innocent, %fields } );
    };
    my $body = '';
    if ( open my $fh, '<', $ajax ) { local $/; $body = <$fh> // ''; CORE::close $fh }
    ok( $body eq '' || $body =~ /^start(?:time|ticks)=\d+/m,
        '617 writer: a failed token read leaves no tokenless ajax record' )
      or diag "ajax record: $body";
}

# Positive controls (cross-pair attack): complete-or-none
# must not be met by writing nothing ever. With a readable
# token every writer publishes pid, token, kind and scope.
sub _complete_record {
    my ( $record, $pid, $kind ) = @_;
    return 0 if ref $record ne 'HASH';
    return ( ( $record->{pid} // 0 ) == $pid
          && ( defined $record->{startticks} || defined $record->{starttime} )
          && ( $record->{kind} // '' ) eq $kind
          && defined $record->{runtime} && defined $record->{home} ) ? 1 : 0;
}
{
    my %probe = $manager->_record_identity_fields( $innocent, 'serve' );
    SKIP: {
        skip 'no identity token readable on this leg; positives owed', 4
          if !defined $probe{startticks} && !defined $probe{starttime};
        $manager->_write_web_state( { pid => $innocent, status => 'running', port => 1, %probe } );
        ok( _complete_record( $manager->web_state, $innocent, 'serve' ),
            '617 writer: the web writer publishes a complete proven record' );
        unlink $files->web_state;
        $manager->_write_collector_supervisor_state( {
            pid => $innocent, status => 'running', watched_names => [],
            $manager->_record_identity_fields( $innocent, 'collector-supervisor' ) } );
        ok( _complete_record( $manager->_collector_supervisor_state, $innocent, 'collector-supervisor' ),
            '617 writer: the supervisor writer publishes a complete proven record' );
        my $dir = $paths->collector_dir('i617.positive');
        make_path($dir) if !-d $dir;
        $runner->_write_loop_state( 'i617.positive',
            { pid => $innocent, status => 'running', $runner->_loop_identity_fields($innocent) } );
        ok( _complete_record( $runner->loop_state('i617.positive'), $innocent, 'collector' ),
            '617 writer: the loop writer publishes a complete proven record' );
        my $ajax = File::Spec->catfile( $home, 'i617-ajax-positive.record' );
        my %f = $manager->_record_identity_fields( $innocent, 'ajax' );
        $f{starttime} //= $f{startticks};
        $manager->_write_ajax_spawn_record(
            { file => $ajax, pid => $innocent, pgid => $innocent, %f } );
        my $body = '';
        if ( open my $fh, '<', $ajax ) { local $/; $body = <$fh> // ''; CORE::close $fh }
        ok( $body =~ /^pid=$innocent$/m && $body =~ /^start(?:time|ticks)=\d+/m
              && $body =~ /^kind=ajax$/m && $body =~ /^runtime=\S/m,
            '617 writer: the ajax writer publishes a complete proven record' )
          or diag "ajax record: $body";
    }
}

# System menu writer, token platform: completion lands the
# token, and a failed token read completes nothing.
{
    package I617Store;
    sub list_indicators { return () }
    package main;
    my $lock = File::Spec->catfile( $home, 'i617-menu.lock' );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    my $menu = Developer::Dashboard::SystemMenu::Runner->new(
        config => {}, store => bless( {}, 'I617Store' ), platform => 'linux' );
    my $mode = $menu->_token_mode;
    SKIP: {
        skip 'none-token platform; menu record named in header, not passed', 3
          if $mode eq 'none';
        _write_raw( $lock, "spawning $$\n" );
        my ($status) = $menu->_complete_instance_record( $innocent, $mode );
        my $record = '';
        if ( open my $fh, '<', $lock ) { local $/; $record = <$fh> // ''; CORE::close $fh }
        ok( $status eq 'done' && $record =~ /\A$innocent \S+\n\z/,
            '617 writer: the menu completion publishes pid with its token' )
          or diag "status=$status record=$record";
        _write_raw( $lock, "spawning $$\n" );
        my ($failed) = do {
            no warnings 'redefine';
            local *Developer::Dashboard::SystemMenu::Runner::_table_row =
              sub { return { state => 'S', start_token => undef } };
            local *Developer::Dashboard::SystemMenu::Runner::_start_ticks = sub { return undef };
            $menu->_complete_instance_record( $innocent, $mode );
        };
        $record = '';
        if ( open my $fh, '<', $lock ) { local $/; $record = <$fh> // ''; CORE::close $fh }
        is( $failed, 'error', '617 writer: a failed menu token read is an error, not a record' );
        unlike( $record, qr/\A$innocent\s*\z/,
            '617 writer: no tokenless menu worker record stands' );
    }
}

# AC1: the real workers starter, held mid-startup.
SKIP: {
    skip 'workers starter staging is Linux-only without a hold seam; Windows and macOS owed named', 4
      if $^O ne 'linux';
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, Proto => 'tcp' )
      or die "cannot hold a port: $!";
    my $port  = $sock->sockport;
    my $home2 = tempdir( CLEANUP => 1 );
    my $starter;
    {
        local $ENV{HOME} = $home2;
        local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
        local $ENV{PERL5LIB} = join ':',
          grep { defined && $_ ne '' }
          ( File::Spec->catdir( $repo, 'blib', 'arch' ),
            File::Spec->catdir( $repo, 'blib', 'lib' ), $ENV{PERL5LIB} );
        $starter = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/lib", "$repo/bin/d2", 'serve', 'workers', '2',
              '--host', '127.0.0.1', '--port', $port ],
            { stdout => "$home2/out", stderr => "$home2/err" } );
    }
    push @own, $starter;
    my $core = 0;
    my $deadline = time() + 30;
    while ( time() < $deadline ) {
        my $cmd = '';
        if ( open my $fh, '<', "/proc/$starter/cmdline" ) {
            local $/; $cmd = <$fh> // ''; CORE::close $fh; $cmd =~ s/\0/ /g;
        }
        if ( $cmd =~ /_dashboard-core serve workers/ ) { $core = 1; last }
        last if !kill( 0, $starter );
        sleep 0.05;
    }
    # Let its config write land, then hold it where it stands.
    sleep 0.5;
    kill 'STOP', $starter;
    ok( $core && kill( 0, $starter ),
        '617 premise: the real serve workers starter stands mid-startup on an occupied port' );
    my ($m2) = _manager($home2);
    my $verdict = eval { $m2->_identity_gate( [ $starter, $innocent ], kind => 'serve' ) } || {};
    ok( $verdict->{$starter},
        '617 AC1: the workers starter that starts the web service is provable pre-helper by its own instance' );
    ok( !$verdict->{$innocent},
        '617 AC1: an innocent beside it proves nobody' );
    my ($m3) = _manager( tempdir( CLEANUP => 1 ) );
    my $foreign = eval { $m3->_identity_gate( [$starter], kind => 'serve' ) } || {};
    ok( !$foreign->{$starter},
        '617 AC1: a neighbour instance cannot prove this starter' );
    kill 'KILL', $starter;
}

# Real roads (cross-pair attack: the private guard alone
# cannot prove a user start or stop). A tokenless record
# naming a live stranger stands in an isolated home; the
# real foreground serve must serve beside it, and the real
# d2 stop must end that serve bounded, stranger untouched.
SKIP: {
    skip 'real serve road is POSIX here; Windows owed named', 5 if $^O eq 'MSWin32';
    my $home4 = tempdir( CLEANUP => 1 );
    my ( undef, undef, $files4 ) = _manager($home4);
    my $probe = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, Proto => 'tcp' )
      or die "cannot find a port: $!";
    my $port4 = $probe->sockport;
    CORE::close $probe;
    _write_raw( $files4->web_state, { pid => $innocent, port => $port4, status => 'running' } );
    my %env = (
        HOME => $home4,
        DEVELOPER_DASHBOARD_LIFETIME_PID => $$,
        PERL5LIB => join( ':',
            grep { defined && $_ ne '' }
            ( File::Spec->catdir( $repo, 'blib', 'arch' ),
              File::Spec->catdir( $repo, 'blib', 'lib' ), $ENV{PERL5LIB} ) ),
    );
    my $serve;
    {
        local @ENV{ keys %env } = values %env;
        $serve = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/lib", "$repo/bin/d2", 'serve', '--foreground',
              '--host', '127.0.0.1', '--port', $port4 ],
            { stdout => "$home4/out", stderr => "$home4/err" } );
    }
    push @own, $serve;
    my $served = 0;
    my $deadline = time() + 90;
    while ( time() < $deadline ) {
        my $sock = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $port4, Proto => 'tcp', Timeout => 2 );
        if ($sock) { $served = 1; CORE::close $sock; last }
        last if Developer::Dashboard::GoRoutine::process_exited($serve);
        sleep 0.25;
    }
    my $err = '';
    if ( open my $fh, '<', "$home4/err" ) { local $/; $err = <$fh> // ''; CORE::close $fh }
    ok( $served, '617 road: the real serve starts over a tokenless record naming a stranger' )
      or diag "serve stderr: $err";
    ok( kill( 0, $innocent ), '617 road: the start signals no stranger' );
    my $stop;
    {
        local @ENV{ keys %env } = values %env;
        $stop = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/lib", "$repo/bin/d2", 'stop', '-o', 'json' ],
            { stdout => "$home4/stop-out", stderr => "$home4/stop-err" } );
    }
    push @own, $stop;
    my $stop_deadline = time() + 120;
    sleep 0.25 while time() < $stop_deadline
      && !Developer::Dashboard::GoRoutine::process_exited($stop);
    ok( Developer::Dashboard::GoRoutine::process_exited($stop),
        '617 road: the real d2 stop completes bounded' );
    my $gone_deadline = time() + 30;
    sleep 0.25 while time() < $gone_deadline
      && !Developer::Dashboard::GoRoutine::process_exited($serve);
    ok( $served && Developer::Dashboard::GoRoutine::process_exited($serve),
        '617 road: the stop ends the serve it proved' );
    ok( kill( 0, $innocent ), '617 road: the stranger stands through start and stop' );
    kill 'KILL', $serve, $stop;
}


done_testing();
