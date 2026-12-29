#!/usr/bin/env perl

use strict;
use warnings FATAL => 'all';

use FindBin qw($Bin);
use Test::More tests => 1;

use lib "$Bin/../lib";

BEGIN {
    require Exporter;
    package Developer::Dashboard::GoRoutine;
    our @ISA = ('Exporter');
    our @EXPORT = qw(
      channel choose close_stdin context go process_exited spawn terminate_process
      wait_process waitgroup write_stdin
    );
    our @EXPORT_OK = @EXPORT;
    $INC{'Developer/Dashboard/GoRoutine.pm'} = __FILE__;
}

my $loaded = eval {
    require Developer::Dashboard::WebSocket::Companion;
    require Developer::Dashboard::WebSocket;
    1;
};
my $load_error = $@;
ok( $loaded, 'WebSocket runtime modules load without requiring stdin_eof as an exported name' )
  or diag($load_error);

__END__

=head1 NAME

t/1271-issue595-goroutine-export-compat.t - verify WebSocket export compatibility

=head1 PURPOSE

Proves that the WebSocket companion and runtime modules compile when GoRoutine
dependency provides the methods it uses but does not list C<stdin_eof> as an
importable export. The focused fake marks GoRoutine as loaded and exposes only
the other names used by Companion and WebSocket, matching the lightweight API
seam used by both modules without starting a child.

=head1 WHY IT EXISTS

Companion reads stdin EOF only in its child loop. Importing that helper at
module load made a lightweight caller fail during compilation when its
GoRoutine facade did not advertise the newer helper. A direct fully qualified
call keeps runtime behaviour while avoiding an unnecessary import-time API
requirement.

=head1 WHEN TO USE

Run this pin when changing either WebSocket module's GoRoutine dependency or
its child stdin EOF handling. It is a compile-time compatibility check and
does not start a companion process or alter the stop lifecycle.

=head1 HOW TO USE

  d2 exec prove -lv t/1271-issue595-goroutine-export-compat.t

The test installs a minimal fake GoRoutine package in C<%INC>, loads the
worktree's Companion and WebSocket modules, and passes when both compile
without requesting C<stdin_eof> as an exported import.

=head1 WHAT USES IT

The pin protects C<Developer::Dashboard::WebSocket::Companion> and
C<Developer::Dashboard::WebSocket> from unnecessary import-time coupling to
the optional name in C<Developer::Dashboard::GoRoutine>.

=head1 EXAMPLES

Run the single compatibility check from the CODE checkout root:

  d2 exec prove -lv t/1271-issue595-goroutine-export-compat.t

=cut
