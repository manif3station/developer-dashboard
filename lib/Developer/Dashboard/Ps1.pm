package Developer::Dashboard::Ps1;

use strict;
use warnings;

our $VERSION = '6.51';

# The prompt engine lives entirely in the compiled Developer::Dashboard
# extension (xlib/Ps1.xs over xlib/Ps1Engine.h).  There is deliberately
# no Perl fallback: a machine without the compiled piece is a broken
# install, the same stance the GoRoutine engine takes, so a load
# failure here is fatal rather than degraded.  When another loader in
# the same process has already booted the extension, the run_ps1 XSUB
# is already installed and the boot is not repeated.
{
    if ( !__PACKAGE__->can('run_ps1') ) {
        my $loaded = eval {
            require XSLoader;
            XSLoader::load( 'Developer::Dashboard', $VERSION );
            1;
        };
        if ( !$loaded ) {
            die $@ || 'Unable to load the Developer::Dashboard XS extension';
        }
    }
}

1;

__END__

=head1 NAME

Developer::Dashboard::Ps1 - native prompt engine loader for d2 ps1

=head1 SYNOPSIS

  use Developer::Dashboard::Ps1 ();
  my $exit_code = Developer::Dashboard::Ps1::run_ps1( \@ARGV );

=head1 DESCRIPTION

This module is the thin Perl face of the C<d2 ps1> prompt engine.  The
whole underneath function and logic flow of the prompt helper - option
parsing, layered state reads, the collector sync decision and write,
core indicator refresh, tmux ticket priming and the prompt render
itself - lives in the compiled C engine in F<xlib/Ps1Engine.h>, reached
through the C<run_ps1> XSUB in F<xlib/Ps1.xs>, so the shell prompt
loads without compiling the Perl module graph the flow used to need.

There is one engine for every indicator count and one system only:
this loader has no Perl reimplementation to fall back to, and it dies
when the compiled extension cannot be loaded.

=head1 FUNCTIONS

=head2 run_ps1

  my $exit_code = Developer::Dashboard::Ps1::run_ps1( \@argv );

Runs the prompt flow for the given argument list (the same spellings
the staged F<ps1> helper accepts: C<--jobs>, C<--cwd>, C<--mode>,
C<--color>, C<--max-age>, C<--width>, C<--no-indicators> and their
negations).  The engine writes the rendered prompt bytes to stdout
itself and returns the process exit code the helper should exit with.

Input: an array reference of command-line argument strings.

Output: an integer exit code; the rendered prompt is written to
stdout as a side effect.

=head1 SEE ALSO

L<Developer::Dashboard::Prompt> documents the prompt format the engine
renders byte for byte.

=cut
