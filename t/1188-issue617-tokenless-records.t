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
# 5. Bare pidfiles (web, supervisor, collector .pid) carry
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

# A token read that fails is the common root. Staged at the
# token seam: the writers above may legitimately read the
# live token, so this cell takes that road away.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_identity_token = sub { return undef };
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

done_testing();
