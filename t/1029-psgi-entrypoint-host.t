#!/usr/bin/env perl

# Pins for Hugo finding B1 (last-minute scan on PR 172, verified by Ryan):
# the PSGI entrypoint app.psgi works out its own bind host at line 64,
# $ENV{DEVELOPER_DASHBOARD_WEB_HOST} || '0.0.0.0', and passes it into
# Web::Server->new explicitly, so the loopback constructor default never
# engages on the documented plackup route. The ruled shape: with the
# environment variable unset the entrypoint's default host settles on
# 127.0.0.1; with the variable set it is honoured exactly as given.
#
# Fixture shape: each case runs app.psgi itself as the subprocess script
# (so its FindBin lib path resolves as in production) under a temp HOME,
# with a preload module that replaces Web::Server::new with a capture
# stub. Nothing binds, nothing is served; the stub records the host and
# port it was constructed with into a capture file the test then reads.

use strict;
use warnings;

use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

my $root   = "$Bin/..";
my $psgi   = "$root/app.psgi";
my $libdir = "$root/lib";

# The preload stub, written once and reused by both cases. It loads the
# real Web::Server first (so app.psgi's own use line is satisfied), then
# replaces new() with a capture that writes host and port to the file
# named by DD_TEST_CAPTURE_FILE and returns a stand-in whose psgi_app
# hands back a harmless coderef.
my $stub_dir  = tempdir( CLEANUP => 1 );
my $stub_file = "$stub_dir/CaptureServer.pm";
open my $sf, '>', $stub_file or die "cannot write stub: $!";
print {$sf} <<'STUB';
package CaptureServer;
use strict;
use warnings;
use Developer::Dashboard::Web::Server ();

no warnings 'redefine';
*Developer::Dashboard::Web::Server::new = sub {
    my ( $class, %args ) = @_;
    if ( my $cap = $ENV{DD_TEST_CAPTURE_FILE} ) {
        open my $fh, '>', $cap or die "cannot write capture file: $!";
        print {$fh} 'host=' . ( defined $args{host} ? $args{host} : '<undef>' ) . "\n";
        print {$fh} 'port=' . ( defined $args{port} ? $args{port} : '<undef>' ) . "\n";
        close $fh;
    }
    return bless {}, 'CaptureServer::StandIn';
};

package CaptureServer::StandIn;
use strict;
use warnings;
sub psgi_app { return sub { [ 200, [ 'Content-Type' => 'text/plain' ], ['ok'] ] } }

1;
STUB
close $sf;

sub run_entrypoint {
    my (%case) = @_;
    my $home    = tempdir( CLEANUP => 1 );
    my $capture = "$home/capture.txt";

    # Portable launch: the environment is set in this process (the child
    # inherits it) and system() is called in list form, so no shell is
    # involved on either platform - the first version built a Unix shell
    # VAR=value prefix, which cmd.exe cannot parse, and the subprocess
    # died at launch on the Windows proof leg (build 394).
    local %ENV = %ENV;
    $ENV{HOME}                 = $home;
    $ENV{DD_TEST_CAPTURE_FILE} = $capture;
    $ENV{PERL5OPT}             = "-I$stub_dir -MCaptureServer";
    if ( defined $case{host_env} ) {
        $ENV{DEVELOPER_DASHBOARD_WEB_HOST} = $case{host_env};
    }
    else {
        delete $ENV{DEVELOPER_DASHBOARD_WEB_HOST};
    }
    delete $ENV{DEVELOPER_DASHBOARD_WEB_PORT};

    open my $out_fh, '>', "$home/stdout.txt" or die "cannot open stdout capture: $!";
    open my $err_fh, '>', "$home/stderr.txt" or die "cannot open stderr capture: $!";
    my $rc;
    {
        local *STDOUT = $out_fh;
        local *STDERR = $err_fh;
        $rc = system( $^X, "-I$libdir", $psgi );
    }
    close $out_fh;
    close $err_fh;
    return ( $rc, $capture, "$home/stderr.txt" );
}

sub captured_host {
    my ($capture) = @_;
    open my $fh, '<', $capture or return undef;
    my %kv = map { chomp; split /=/, $_, 2 } <$fh>;
    close $fh;
    return $kv{host};
}

{
    my ( $rc, $capture, $stderr ) = run_entrypoint();
    is( $rc, 0, 'app.psgi loads cleanly with the host variable unset' )
      or diag "stderr: ", do { open my $e, '<', $stderr; local $/; <$e> };
    is( captured_host($capture), '127.0.0.1',
        'entrypoint default host is loopback when DEVELOPER_DASHBOARD_WEB_HOST is unset' );
}

{
    my ( $rc, $capture, $stderr ) = run_entrypoint( host_env => '192.0.2.44' );
    is( $rc, 0, 'app.psgi loads cleanly with the host variable set' )
      or diag "stderr: ", do { open my $e, '<', $stderr; local $/; <$e> };
    is( captured_host($capture), '192.0.2.44',
        'an explicitly set DEVELOPER_DASHBOARD_WEB_HOST is honoured exactly' );
}

done_testing();

__END__

=head1 NAME

t/1029-psgi-entrypoint-host.t - pins for the app.psgi bind host default

=head1 DESCRIPTION

Finding B1 of Hugo's last-minute scan on PR 172: app.psgi computed its
own host fallback of 0.0.0.0 and passed it explicitly to
Web::Server->new, bypassing the loopback constructor default on the
PSGI startup path. These pins hold the entrypoint to the same ruling as
every other launch path: loopback by default, an explicitly configured
host honoured exactly.

=cut
