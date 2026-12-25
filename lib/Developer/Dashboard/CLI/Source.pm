package Developer::Dashboard::CLI::Source;

use strict;
use warnings;

our $VERSION = '6.59';

use File::Find ();
use File::Spec;
use Getopt::Long qw(GetOptionsFromArray);
use Developer::Dashboard::PathRegistry ();

# run_source_command(%args)
# Dispatches the lightweight `d2 source` helper command (DD-938).
# Input: command name under "command", remaining argv under "args", optional
# "out" sink (scalar ref/filehandle/undef for STDOUT) and "home" override
# (defaults to $ENV{HOME}) for tests.
# Output: prints a list of installed Developer Dashboard files to the sink
# and returns a process exit code; dies with a usage message when invalid.
sub run_source_command {
    my (%args) = @_;
    my $command = $args{command} || die "Missing command name\n";
    my $argv    = $args{args}    || die "Missing command arguments\n";
    die "Command arguments must be an array reference\n" if ref($argv) ne 'ARRAY';
    die _usage() if $command ne 'source';

    my @argv  = @{$argv};
    my $files = 0;
    GetOptionsFromArray(
        \@argv,
        'files' => \$files,
    ) or die _usage();
    die _usage() if !$files;

    my $home = $args{home} // $ENV{HOME} // die "HOME is not set\n";
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my @roots = grep { -d $_ } map { $paths->home_path( 'perl5', $_ ) } qw(lib bin);

    my @found;
    for my $root (@roots) {
        File::Find::find(
            {
                wanted => sub {
                    push @found, $File::Find::name if -f $_;
                },
                no_chdir => 1,
            },
            $root
        );
    }
    @found = sort @found;

    _emit( $args{out}, join( "\n", @found ) ) if @found;
    return 0;
}

# _usage()
# Input: none.
# Output: usage message string for a d2 source invocation error.
sub _usage {
    return "Usage: d2 source --files\n";
}

# _emit($out, $text)
# Writes text (with a trailing newline) to the given sink.
# Input: sink (scalar ref, filehandle, or undef for STDOUT), text string.
# Output: none.
sub _emit {
    my ( $out, $text ) = @_;
    my $line = $text;
    $line .= "\n" if $line !~ /\n\z/;
    if ( ref($out) eq 'SCALAR' ) {
        ${$out} .= $line;
        return;
    }
    if ( ref($out) ) {
        print {$out} $line;
        return;
    }
    print $line;
    return;
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::CLI::Source - list installed Developer Dashboard files (DD-938)

=head1 SYNOPSIS

  d2 source --files

  my $exit = Developer::Dashboard::CLI::Source::run_source_command(
      command => 'source',
      args    => ['--files'],
  );

=head1 DESCRIPTION

One function, C<run_source_command>, behind one command. It takes the command
name, the remaining arguments as an array reference, an optional C<out> sink - a
scalar reference, a filehandle, or undef for STDOUT - and an optional C<home>
override. With C<--files> it walks the F<lib> and F<bin> directories under the
home F<perl5> tree, prints every file found as one sorted absolute path per line,
and returns C<0>. A missing command name or argument list, arguments that are
not an array reference, a command that is not C<source>, an unknown option, no
C<--files>, or no home directory each die, the usage cases with the usage line. A
tree that is not there is simply not walked, so a machine with nothing installed
prints nothing and still succeeds.

=head1 FUNCTIONS

=head2 run_source_command

  my $code = Developer::Dashboard::CLI::Source::run_source_command(
      command => 'source', args => \@argv );

Runs d2 source --files, the only form there is. Command and an args array
reference are required; a command other than source, unparseable options or
a missing --files all die with the usage text. It walks the perl5 lib and
bin directories that exist under home (the home argument, else HOME, dying
when neither is set) and emits every file found, sorted, one per line, to
the optional out sink - a scalar reference, a filehandle, or STDOUT by
default. Nothing is emitted when nothing is found. Returns 0.

=head1 PURPOSE

Implements C<d2 source --files>, a fallback reference command for an
agent that needs to dig into Developer Dashboard's real, current
implementation beyond what C<d2 ask --docs>'s curated summary covers.

=head1 WHY IT EXISTS

C<d2 ask --docs> (DD-938) is deliberately a short, curated summary -
cheap enough to inject on every call. When an agent needs more than that
summary, C<d2 source --files> answers "what files exist to read?" by
listing every file installed under C<~/perl5/{lib,bin}>, so the agent can
C<grep>/C<Read> the real source directly rather than guess.

=head1 WHEN TO USE

Called via the C<d2 source> switchboard entry, staged the same way as
every other private CLI helper (C<share/private-cli/source>).

=head1 HOW TO USE

  d2 source --files

Run this from anywhere on a machine with Developer Dashboard installed. It
takes no other flags, needs no arguments beyond C<--files>, and prints one
absolute file path per line, sorted, covering everything under
C<~/perl5/lib> and C<~/perl5/bin>. Pipe the output into C<grep> to search
across the whole installed implementation, or read an individual line's
path directly to see the real, current source of any command or module.

=head1 WHAT USES IT

C<share/private-cli/source> dispatches straight into C<run_source_command>.

=head1 EXAMPLES

  $ d2 source --files
  /home/user/perl5/bin/d2
  /home/user/perl5/lib/perl5/Developer/Dashboard.pm
  ...

=cut
