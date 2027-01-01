use strict;
use warnings;
use utf8;

use FindBin;
use File::Spec;

# Issue 862 - Serve bind/persistence (588 group 2). Pins for the four
# defects mapped on master c337db07 by Lena's investigation of
# 1 Jan 2027 (~/workspace/d2/lena/862-investigation.md):
#   D1 serve workers N defaults to 0.0.0.0:7890 and ignores the saved
#      host, port and SSL settings when it starts a stopped server
#      (share/private-cli/_dashboard-core serve workers branch).
#   D2 every plain serve saves the effective host/port/workers/ssl/
#      editor/indicators back to the global saved settings, so a
#      one-off flagged serve rebinds permanently
#      (_dashboard-core plain serve, save_global_web_settings).
#   D3 the values saved back are the merged settings, so a project
#      .developer-dashboard.json web.host/web.port/web.workers leaks
#      into the global store (Config merged() repo-over-global).
#   D4 on Windows the configured worker count is never passed to the
#      server runner (Web/Server.pm _build_runner: '--workers' only
#      when !is_windows(), server 'Standalone').
# Each block asserts its premises before its verdicts, so a block
# cannot pass vacuously: the serve under test must demonstrably have
# taken effect (web record and listener) before any saved-settings
# assertion is read.

use lib File::Spec->catdir( $FindBin::Bin, '..', 'lib' );

use Capture::Tiny qw(capture);
use Cwd qw(getcwd);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use IO::Socket::INET;
use Test::More;

use Developer::Dashboard::JSON qw(json_decode json_encode);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Config;
use Developer::Dashboard::Web::Server;

my $repo      = dirname( File::Spec->rel2abs($FindBin::Bin) );
my $lib       = File::Spec->catdir( $repo, 'lib' );
my $dashboard = File::Spec->catfile( $repo, 'bin', 'd2' );
my $perl      = $^X;

local $ENV{HOME} = tempdir( CLEANUP => 1 );
local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
my @built_perl_libs = grep { -d $_ } map { File::Spec->catdir( $repo, 'blib', $_ ) } qw(arch lib);
local $ENV{PERL5LIB} = join( ':', grep { defined && $_ ne '' } ( @built_perl_libs, $lib, $ENV{PERL5LIB} || () ) );

my $paths  = Developer::Dashboard::PathRegistry->new;
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $global_config_file = $config->_global_config_file;
my $web_state_file     = $files->web_state;

my $home_cwd = $ENV{HOME};

sub _run_cli {
    my ( $cwd, @args ) = @_;
    my $old = getcwd();
    chdir $cwd or die "Unable to chdir to $cwd: $!";
    my ( $out, $err, $rc ) = capture {
        system $perl, '-I' . $lib, $dashboard, @args;
        return $? >> 8;
    };
    chdir $old or die "Unable to chdir back to $old: $!";
    return ( $out, $err, $rc );
}

sub _free_port {
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Proto     => 'tcp',
        Listen    => 1,
    ) or die "Unable to reserve a free port: $!";
    my $port = $sock->sockport;
    close $sock or die "Unable to close free-port probe: $!";
    return $port;
}

sub _connectable {
    my ( $host, $port ) = @_;
    my $sock = IO::Socket::INET->new(
        PeerAddr => $host,
        PeerPort => $port,
        Proto    => 'tcp',
        Timeout  => 2,
    );
    return 0 if !$sock;
    close $sock;
    return 1;
}

sub _read_json_file {
    my ($file) = @_;
    return undef if !-f $file;
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    my $text = do { local $/; <$fh> };
    close $fh or die "Unable to close $file: $!";
    return eval { json_decode($text) };
}

sub _seed_global_web {
    my (%web) = @_;
    my $data = _read_json_file($global_config_file) || {};
    $data->{web} = { %{ $data->{web} || {} }, %web };
    make_path( dirname($global_config_file) );
    open my $fh, '>:raw', $global_config_file or die "Unable to write $global_config_file: $!";
    print {$fh} json_encode($data);
    close $fh or die "Unable to close $global_config_file: $!";
    return;
}

sub _global_web {
    my $data = _read_json_file($global_config_file) || {};
    return $data->{web} || {};
}

sub _web_record {
    return _read_json_file($web_state_file);
}

# Poll until the web record reports running with every wanted field,
# or the budget runs out. Returns the last record seen.
sub _wait_record {
    my ( $want, $budget_seconds ) = @_;
    my $deadline = time + $budget_seconds;
    my $record;
    while ( time <= $deadline ) {
        $record = _web_record();
        if ( $record && ( $record->{status} || '' ) eq 'running' ) {
            my $match = 1;
            for my $key ( keys %{$want} ) {
                if ( !defined $record->{$key} || $record->{$key} ne $want->{$key} ) {
                    $match = 0;
                    last;
                }
            }
            return $record if $match;
        }
        sleep 1;
    }
    return $record;
}

sub _stop_and_wait_down {
    my ($port) = @_;
    _run_cli( $home_cwd, 'stop', '-o', 'json' );
    my $deadline = time + 60;
    while ( time <= $deadline ) {
        return 1 if !_connectable( '127.0.0.1', $port );
        sleep 1;
    }
    return 0;
}

my ( $init_out, $init_err, $init_rc ) = _run_cli( $home_cwd, 'init' );
is( $init_rc, 0, 'premise: d2 init succeeds in the staged home' )
  or diag "init output: $init_out $init_err";

# ---------------------------------------------------------------- D1a
# serve workers must start a stopped server on the saved host/port.
{
    my $saved_port = _free_port();
    _seed_global_web( host => '127.0.0.1', port => $saved_port, workers => 2, ssl => 0 );
    is( _global_web()->{port}, $saved_port, 'D1 premise: saved port is seeded in the global config' );
    ok( !_connectable( '127.0.0.1', $saved_port ), 'D1 premise: nothing listens on the saved port before serve workers' );
    ok( !_connectable( '127.0.0.1', 7890 ), 'D1 premise: nothing listens on the hardcoded 7890 before serve workers' );

    my ( $out, $err, $rc ) = _run_cli( $home_cwd, 'serve', 'workers', '3' );
    is( $rc, 0, 'D1: serve workers 3 exits 0' ) or diag "serve workers output: $out $err";
    my $record = _wait_record( { workers => 3 }, 90 );
    ok( $record && ( $record->{status} || '' ) eq 'running', 'D1 premise: the serve workers server reaches a running web record' )
      or diag 'last web record: ' . json_encode( $record || {} );
    is( $record->{workers}, 3, 'D1 control: the running record carries the requested worker count 3' );
    is( $record->{host}, '127.0.0.1', 'D1: serve workers binds the saved host, not the hardcoded 0.0.0.0' );
    is( $record->{port}, $saved_port, 'D1: serve workers binds the saved port, not the hardcoded 7890' );
    ok( _connectable( '127.0.0.1', $saved_port ), 'D1: a listener answers on the saved host and port' );
    ok( !_connectable( '127.0.0.1', 7890 ), 'D1: no listener is started on the hardcoded 7890' );
    ok( _stop_and_wait_down($saved_port), 'D1 cleanup: d2 stop brings the serve workers server down' );
}

# ---------------------------------------------------------------- D1b
# serve workers must honour the saved SSL setting.
{
    my $saved_port = _free_port();
    _seed_global_web( host => '127.0.0.1', port => $saved_port, workers => 2, ssl => 1 );
    is( _global_web()->{ssl}, 1, 'D1-SSL premise: saved ssl is seeded on in the global config' );
    ok( !_connectable( '127.0.0.1', $saved_port ), 'D1-SSL premise: nothing listens on the saved port before serve workers' );

    my ( $out, $err, $rc ) = _run_cli( $home_cwd, 'serve', 'workers', '2' );
    is( $rc, 0, 'D1-SSL: serve workers 2 exits 0' ) or diag "serve workers output: $out $err";
    my $record = _wait_record( { workers => 2 }, 90 );
    ok( $record && ( $record->{status} || '' ) eq 'running', 'D1-SSL premise: the serve workers server reaches a running web record' )
      or diag 'last web record: ' . json_encode( $record || {} );
    is( $record->{ssl}, 1, 'D1-SSL: serve workers starts the server with the saved SSL setting on' );
    is( $record->{host}, '127.0.0.1', 'D1-SSL: serve workers binds the saved host when SSL is saved on' );
    is( $record->{port}, $saved_port, 'D1-SSL: serve workers binds the saved port when SSL is saved on' );
    ok( _stop_and_wait_down($saved_port), 'D1-SSL cleanup: d2 stop brings the serve workers server down' );
}

# ---------------------------------------------------------------- D2
# A one-off flagged serve must not save its flags back.
{
    my $saved_port   = _free_port();
    my $oneoff_port  = _free_port();
    _seed_global_web( host => '127.0.0.1', port => $saved_port, workers => 2, ssl => 0 );
    is( _global_web()->{workers}, 2, 'D2 premise: saved workers seeded as 2' );

    my ( $out, $err, $rc ) = _run_cli( $home_cwd, 'serve', '--host', '127.0.0.2', '--port', $oneoff_port, '--workers', '4' );
    is( $rc, 0, 'D2: one-off serve exits 0' ) or diag "serve output: $out $err";
    my $record = _wait_record( { host => '127.0.0.2', port => $oneoff_port, workers => 4 }, 90 );
    ok( $record && ( $record->{port} || 0 ) == $oneoff_port && ( $record->{host} || '' ) eq '127.0.0.2',
        'D2 premise: the one-off flags did take effect for this serve session' )
      or diag 'last web record: ' . json_encode( $record || {} );
    ok( _stop_and_wait_down($oneoff_port), 'D2 cleanup: d2 stop brings the one-off serve down' );

    my $saved = _global_web();
    is( $saved->{host}, '127.0.0.1', 'D2: the one-off --host is not saved back to the global settings' );
    is( $saved->{port}, $saved_port, 'D2: the one-off --port is not saved back to the global settings' );
    is( $saved->{workers}, 2, 'D2: the one-off --workers is not saved back to the global settings' );
}

# ---------------------------------------------------------------- D2b
# The same save-back carries ssl, no_editor and no_indicators: a
# one-off serve carrying those flags must not persist them either.
{
    my $saved_port  = _free_port();
    my $oneoff_port = _free_port();
    _seed_global_web( host => '127.0.0.1', port => $saved_port, workers => 2, ssl => 0, no_editor => 0, no_indicators => 0 );
    is( _global_web()->{no_editor}, 0, 'D2b premise: saved no_editor seeded as 0' );
    is( _global_web()->{no_indicators}, 0, 'D2b premise: saved no_indicators seeded as 0' );

    my ( $out, $err, $rc ) = _run_cli( $home_cwd, 'serve', '--port', $oneoff_port, '--ssl', '--no-editor', '--no-indicators' );
    is( $rc, 0, 'D2b: one-off serve with --ssl --no-editor --no-indicators exits 0' ) or diag "serve output: $out $err";
    my $record = _wait_record( { port => $oneoff_port, ssl => 1 }, 90 );
    ok( $record && ( $record->{port} || 0 ) == $oneoff_port && ( $record->{ssl} || 0 ) == 1,
        'D2b premise: the one-off --ssl flag did take effect for this serve session' )
      or diag 'last web record: ' . json_encode( $record || {} );
    ok( _stop_and_wait_down($oneoff_port), 'D2b cleanup: d2 stop brings the one-off serve down' );

    my $saved = _global_web();
    is( $saved->{ssl}, 0, 'D2b: the one-off --ssl is not saved back to the global settings' );
    is( $saved->{no_editor}, 0, 'D2b: the one-off --no-editor is not saved back to the global settings' );
    is( $saved->{no_indicators}, 0, 'D2b: the one-off --no-indicators is not saved back to the global settings' );
}

# ---------------------------------------------------------------- D3
# Project-layer web values must not be written into the global store.
{
    my $saved_port   = _free_port();
    my $project_port = _free_port();
    _seed_global_web( host => '127.0.0.1', port => $saved_port, workers => 2, ssl => 0, no_editor => 0, no_indicators => 0 );

    my $project = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $project, '.git' ) );
    my $project_config = File::Spec->catfile( $project, '.developer-dashboard.json' );
    open my $pfh, '>:raw', $project_config or die "Unable to write $project_config: $!";
    print {$pfh} json_encode( { web => { host => '0.0.0.0', port => $project_port, workers => 5, ssl => 1, no_editor => 1, no_indicators => 1 } } );
    close $pfh or die "Unable to close $project_config: $!";

    my ( $out, $err, $rc ) = _run_cli( $project, 'serve' );
    is( $rc, 0, 'D3: plain serve inside the project exits 0' ) or diag "serve output: $out $err";
    my $record = _wait_record( { port => $project_port, ssl => 1 }, 90 );
    ok( $record && ( $record->{port} || 0 ) == $project_port && ( $record->{ssl} || 0 ) == 1,
        'D3 premise: the project layer did steer this serve session (project port bound, project SSL on)' )
      or diag 'last web record: ' . json_encode( $record || {} );
    ok( _stop_and_wait_down($project_port), 'D3 cleanup: d2 stop brings the project serve down' );

    my $saved = _global_web();
    is( $saved->{host}, '127.0.0.1', 'D3: the project web.host 0.0.0.0 is not written into the global settings' );
    is( $saved->{port}, $saved_port, 'D3: the project web.port is not written into the global settings' );
    is( $saved->{workers}, 2, 'D3: the project web.workers is not written into the global settings' );
    is( $saved->{ssl}, 0, 'D3: the project web.ssl is not written into the global settings' );
    is( $saved->{no_editor}, 0, 'D3: the project web.no_editor is not written into the global settings' );
    is( $saved->{no_indicators}, 0, 'D3: the project web.no_indicators is not written into the global settings' );
}

# ---------------------------------------------------------------- D4
# On Windows the configured workers must take real effect or be
# refused loudly. The Windows runner is Plack's Standalone server,
# which accepts a --workers option and silently ignores it (probed
# against the installed Plack in the hostile read of Daniel's first
# implementation head): passing the option alone would move the
# silence one seat downstream. The contract, strengthened on the
# Gitar finding upheld by Ryan: with the platform stubbed to
# Windows, a worker count above 1 dies in _build_runner with a
# message naming the count and the platform limit, before any
# listener stands; a count of 1 is honourable on Standalone and
# reaches the runner; off Windows the count reaches the runner.
{
    package Issue862FakeDaemon;
    sub new { my ( $class, %args ) = @_; return bless \%args, $class }
    sub sockhost { return '127.0.0.1' }
    sub sockport { return 7899 }
}

sub _d4_options {
    my ( $server, $daemon, $windows ) = @_;
    my @captured;
    my $err = do {
        local $@;
        eval {
            no warnings 'redefine';
            local *Plack::Runner::parse_options = sub { my ( $self, @options ) = @_; @captured = @options; return };
            local *Developer::Dashboard::Web::Server::is_windows = sub { return $windows };
            $server->_build_runner($daemon);
            1;
        } ? '' : $@;
    };
    my %opt;
    while (@captured) {
        my $key = shift @captured;
        $opt{$key} = @captured ? shift @captured : 1;
    }
    return ( \%opt, $err );
}

{
    my $daemon = Issue862FakeDaemon->new;
    my $server3 = Developer::Dashboard::Web::Server->new(
        app     => sub { return [ 200, [], [] ] },
        host    => '127.0.0.1',
        port    => 7899,
        workers => 3,
        ssl     => 0,
    );
    my ( $opt3, $err3 ) = _d4_options( $server3, $daemon, 1 );
    ok( $err3 ne '', 'D4: on Windows a worker count above 1 is refused, not silently served' );
    like( $err3, qr/worker/i, 'D4: the Windows refusal names the worker count' );
    like( $err3, qr/3/, 'D4: the Windows refusal names the refused count 3' );
    like( $err3, qr/windows/i, 'D4: the Windows refusal names the platform limit' );

    my $server1 = Developer::Dashboard::Web::Server->new(
        app     => sub { return [ 200, [], [] ] },
        host    => '127.0.0.1',
        port    => 7899,
        workers => 1,
        ssl     => 0,
    );
    my ( $opt1, $err1 ) = _d4_options( $server1, $daemon, 1 );
    is( $err1, '', 'D4 control: on Windows a single worker is not refused' );
    is( $opt1->{'--workers'}, 1, 'D4 control: on Windows the single worker count reaches the runner' );

    my ( $opt_off, $err_off ) = _d4_options( $server3, $daemon, 0 );
    is( $err_off, '', 'D4 control: off Windows a worker count above 1 is not refused' );
    is( $opt_off->{'--workers'}, 3, 'D4 control: off Windows the configured worker count is passed to the server runner' );
}

done_testing();

__END__

=head1 NAME

t/1304-issue862-serve-bind-persistence.t - serve bind and settings persistence pins for issue 862

=head1 PURPOSE

Pins the four serve bind/persistence defects of issue 862 (the 588
group 2 ticket): serve workers starting a stopped server on the
hardcoded 0.0.0.0:7890 instead of the saved host, port and SSL
settings; every plain serve saving its effective settings back to
the global store, so one-off flags persist; project-layer web values
from a .developer-dashboard.json leaking into the global store
through that same save; and the configured worker count never being
passed to the server runner on Windows.

=head1 WHY IT EXISTS

The saved web settings are the operator's standing choice of where
the dashboard listens. A command that silently binds the wildcard
address on a fixed port, or that turns a one-off flagged serve or a
project-local override into the permanent global setting, rebinds
every later serve without the operator ever choosing it. These pins
hold each of the four shapes separately, with the serve under test
proven live (web record and listener) before any saved-store
assertion is read, so no pin can pass vacuously.

=head1 WHEN TO USE

Run this test when changing the serve or serve workers commands in
the private CLI core, the web settings read and save paths in
Config, the layered config merge, or the server runner options in
the web server.

=head1 HOW TO USE

From the CODE checkout, run:

  prove -b -j 10 -lv t/1304-issue862-serve-bind-persistence.t

=head1 WHAT USES IT

The issue 862 TDD cycle and the Perl test harness use this test to
prove the four defects before implementation and to hold the fixed
behaviour afterwards: the original tester's hostile read and the
release proofs run it against the implementation head.

=head1 EXAMPLES

The D1 blocks seed a saved loopback host, a free saved port and a
saved SSL flag, run serve workers with no steering flags, and read
the product's own web record and listeners back: the record must
name the saved host, port and SSL, and no listener may stand on the
hardcoded 7890. The D2 blocks run one-off serves carrying flagged
host, port, workers, SSL, editor and indicator values, prove from
the web record that the flags took effect for the session, stop,
and require the global store to still hold the seeded values. The
D3 block serves inside a staged project whose config carries a
wildcard host and its own port, workers, SSL, editor and indicator
values, proves the project layer steered the session, and requires
none of the six values in the global store afterwards. The D4 block
stubs the platform to Windows and requires a worker count above 1
to be refused in the runner build with a message naming the count
and the platform limit - the Windows Standalone runner accepts a
workers option and silently ignores it, so passing the option
alone would not fix anything - while a single worker reaches the
runner, with the off-Windows capture as its control.

=cut
