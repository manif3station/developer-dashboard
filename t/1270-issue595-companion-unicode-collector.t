#!/usr/bin/env perl

use strict;
use warnings FATAL => 'all';

use Encode qw(encode_utf8);
use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use JSON::XS ();
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Collector;
use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::WebSocket;
use Local::WebSocketProbe;

plan tests => 9;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $home, 'issue595-state-root' );
local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = File::Spec->catdir( $home, 'issue595-config-root' );
local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY} = File::Spec->catdir( $home, 'issue595-config-overlay' );
local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = File::Spec->catdir( $home, 'issue595-bookmarks' );
local $ENV{TMPDIR} = File::Spec->catdir( $home, 'issue595-tmp' );
make_path( $ENV{TMPDIR} ) or die "cannot create the parent temporary directory: $!";
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

my $ascii_name = 'ws.unicode';
my $collector = Developer::Dashboard::Collector->new( paths => $paths );
my $ascii_job_path = $collector->write_job(
    $ascii_name,
    { name => $ascii_name, command => 'true', cwd => 'home', interval => 60 },
);
ok( -f $ascii_job_path, 'ASCII collector job is stored before the companion starts' );
my $name = "ws.caf\x{00E9}\x{2713}\x{1F7E2}\x{00A3}\x{4E2D}\x{6587}\x{1F600}";
my $disk_name = encode_utf8($name);
my $job_path = $collector->write_job(
    $disk_name,
    { name => $disk_name, command => 'true', cwd => 'home', interval => 60 },
);
ok( -f $job_path, 'Unicode collector job is stored under its UTF-8 filesystem name' );

my $line = "caf\x{00E9} tick \x{2713} green \x{1F7E2} pound \x{00A3} cjk \x{4E2D}\x{6587} emoji \x{1F600}";
for my $collector_name ( $ascii_name, $disk_name ) {
    my $combined = File::Spec->catfile(
        $paths->collector_dir($collector_name), 'combined' );
    open my $combined_fh, '>:raw', $combined
      or die "cannot create collector output '$combined': $!";
    print {$combined_fh} encode_utf8($line) . "\n"
      or die "cannot write collector output '$combined': $!";
    if ( $collector_name eq $ascii_name ) {
        print {$combined_fh} "invalid \xFF\xFE here\ntruncated \xC3 end\n"
          . "overlong \xC0\xAF end\nlone \x80 end\n"
          or die "cannot write malformed UTF-8 fixtures '$combined': $!";
    }
    close $combined_fh
      or die "cannot close collector output '$combined': $!";
}

my $server = Developer::Dashboard::WebSocket->new(
    paths => $paths, idle_seconds => 2, liveness_seconds => 6 );
my $started = eval { $server->start; 1 };
ok( $started, 'the Issue 595 companion starts with the configured runtime roots' )
  or diag $@ || 'unknown companion startup error';

if ($started) {
    my $companion_pid = $server->{companion}->pid;
    my $listener_owners = Local::WebSocketProbe::listener_owners($server->port);
    is_deeply( $listener_owners, [$companion_pid],
        'the selected WebSocket port is owned only by this Issue 595 companion' );
}
else {
    fail('the selected WebSocket port is owned only by this Issue 595 companion');
}

my ( $socket, $status ) = $started
  ? Local::WebSocketProbe::ws_handshake( $server->port )
  : ( undef, undef );
is( $status, 'HTTP/1.1 101 Switching Protocols',
    'the test client reaches the child-owned WebSocket listener' );

if ($socket) {
    for my $collector_name ( $ascii_name, $name ) {
        my $wire_name = encode_utf8("ws:collector:$collector_name");
        Local::WebSocketProbe::ws_send_text( $socket, $wire_name );
        my @frames = Local::WebSocketProbe::ws_collect_text( $socket, 2 );
        my @payloads;
        for my $frame (@frames) {
            my $decoded = eval { JSON::XS->new->utf8(1)->decode($frame) };
            push @payloads, $decoded->{payload}
              if ref($decoded) eq 'HASH' && defined $decoded->{payload};
        }
        my $label = $collector_name eq $ascii_name
          ? 'the companion resolves ASCII ws.unicode and streams its Unicode log'
          : 'the companion resolves the Unicode collector name and streams its Unicode log';
        ok( ( grep { $_ eq $line } @payloads ), $label );
        if ( $collector_name eq $ascii_name ) {
            ok( ( grep { /\Ainvalid \x{FFFD}+ here\z/ } @payloads ),
                'the companion replaces malformed UTF-8 in the collector log' );
        }
    }
    is( $server->producer_count("ws:collector:$name"), 1,
        'the parent registry counts the Unicode collector under its character identity' );
    close $socket or die "cannot close WebSocket test client: $!";
}
else {
    fail('the companion resolves the ASCII ws.unicode collector and streams its Unicode log');
    fail('the companion replaces malformed UTF-8 in the collector log');
    fail('the companion resolves the Unicode collector name and streams its Unicode log');
    fail('the parent registry counts the Unicode collector under its character identity');
}

END {
    local $?;
    if ( $server && $server->{running} ) {
        $server->stop;
    }
}

__END__

=head1 NAME

t/1270-issue595-companion-unicode-collector.t - Unicode collector path across the WebSocket companion

=head1 PURPOSE

This focused Issue 595 regression pin verifies that collector job and log paths
created by the parent remain addressable after WebSocket serving moves into its
separate companion process. It verifies that the selected WebSocket port is
owned only by that companion before connecting, so a response from another
test's listener cannot masquerade as a collector-path result. It uses a
collector name containing accented,
CJK, and supplementary-plane characters and verifies that the corresponding
UTF-8 log text reaches a real RFC 6455 client.

=head1 WHY IT EXISTS

The WebSocket parent and serving companion are separate processes. Their
configuration and filesystem names cross a framed startup boundary, so a
Unicode collector that works in an in-process test can still fail when the
child reconstructs its PathRegistry. This pin keeps that boundary covered by
the Issue 595 test set without changing the adjacent Issue 549 liveness test.

=head1 WHEN TO USE

Run this pin when changing companion startup configuration, PathRegistry
serialization, collector path handling, or WebSocket collector subscription
routing.

=head1 HOW TO USE

Run from the repository checkout with its built library paths available:

  prove -blv t/1270-issue595-companion-unicode-collector.t

The test creates an isolated dashboard home, stores both collector jobs and
logs, starts a child-owned WebSocket listener, confirms that its owner is the
spawned companion PID, subscribes with the UTF-8 encoded collector identity,
checks the streamed JSON envelopes and registry identity, and stops the
companion in END cleanup. A startup, ownership, handshake, stream, or teardown
error is reported as a test failure.

=head1 EXAMPLES

To run the pin through the project command wrapper:

  d2 exec prove -blv t/1270-issue595-companion-unicode-collector.t

To inspect the focused TAP output while retaining the production child process
path, use the same command with C<-v> as shown above.

=head1 WHAT USES IT

The Issue 595 native workflow runs this test on Linux, macOS, and Windows
alongside the ticket's companion lifecycle pins. It does not replace or modify
the Issue 549 Unicode liveness acceptance test.

=cut
