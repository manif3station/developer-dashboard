package Developer::Dashboard::WebSocket::Companion::Environment;

use strict;
use warnings FATAL => 'all';

use Exporter qw(import);
use File::Spec::Win32 ();

our @EXPORT_OK = qw(windows_child_environment);
our $VERSION = '6.59';

# windows_child_environment($perl_bin, $system_root, $strawberry_c_bin)
# Builds the small environment needed by the isolated Windows companion to
# load Perl, Strawberry runtime and Windows system DLLs.
# Inputs are the Perl binary directory, Windows system root and optional
# Strawberry C runtime directory. Output is an environment hash reference.
sub windows_child_environment {
    my ( $perl_bin, $system_root, $strawberry_c_bin ) = @_;
    die "Windows companion Perl binary directory is required\n"
      if !defined $perl_bin || ref $perl_bin || !File::Spec::Win32->file_name_is_absolute($perl_bin);
    die "Windows companion Perl binary directory must not contain a semicolon\n"
      if index( $perl_bin, ';' ) >= 0;
    die "Windows companion system root is required\n"
      if !defined $system_root || ref $system_root || !File::Spec::Win32->file_name_is_absolute($system_root);
    die "Windows companion system root must not contain a semicolon\n"
      if index( $system_root, ';' ) >= 0;
    die "Windows companion Strawberry C runtime directory must be absolute\n"
      if defined $strawberry_c_bin
      && ( ref $strawberry_c_bin || !File::Spec::Win32->file_name_is_absolute($strawberry_c_bin) );
    die "Windows companion Strawberry C runtime directory must not contain a semicolon\n"
      if defined $strawberry_c_bin && index( $strawberry_c_bin, ';' ) >= 0;

    my @directories = (
        $perl_bin,
        $strawberry_c_bin,
        File::Spec::Win32->catdir( $system_root, 'System32' ),
    );
    my %seen;
    @directories = grep {
        defined $_ && length $_ && !$seen{ lc File::Spec::Win32->canonpath($_) }++
    } @directories;
    return {
        PATH       => join( ';', @directories ),
        SystemRoot => $system_root,
        WINDIR     => $system_root,
    };
}

1;

__END__

=head1 NAME

Developer::Dashboard::WebSocket::Companion::Environment - build the isolated Windows companion environment

=head1 PURPOSE

This module builds the small child environment used to start the dedicated WebSocket companion on Windows. It supplies only the runtime DLL search directories required for Perl, Strawberry's C runtime and Windows system libraries.

=head1 WHY IT EXISTS

The companion process starts with C<clear_env> so it does not inherit application credentials, arbitrary caller variables or the caller's full C<PATH>. Windows still needs a controlled DLL search path to load the Perl executable's native modules and the operating-system socket provider. This helper constructs that path from explicit runtime locations.

=head1 WHEN TO USE

Use C<windows_child_environment> when starting the isolated WebSocket companion on Windows. Unix companion launches do not need this environment builder.

=head1 HOW TO USE

Pass the Perl binary directory and Windows system root. Pass the Strawberry C runtime directory when the active Perl distribution provides it:

  my $environment = windows_child_environment(
      'C:\\Strawberry\\perl\\bin',
      'C:\\Windows',
      'C:\\Strawberry\\c\\bin',
  );

The returned hash contains C<PATH>, C<SystemRoot> and C<WINDIR>. Give it to the child-process launcher together with C<clear_env>:

  spawn( $argv, { stdin_pipe => 1, clear_env => 1, env => $environment } );

=head1 INPUTS AND OUTPUTS

C<windows_child_environment> accepts absolute Perl and Windows system directories, plus an optional absolute Strawberry C runtime directory. None may contain a semicolon, which is the Windows C<PATH> separator. It returns a fresh hash reference with a semicolon-separated C<PATH> containing those directories and the system C<System32> directory. Duplicate paths are removed case-insensitively. It does not read or inherit a parent C<PATH>.

=head1 EXAMPLES

For Strawberry Perl, the environment includes C<perl\\bin>, C<c\\bin> and C<Windows\\System32>:

  my $environment = windows_child_environment(
      'C:\\Strawberry\\perl\\bin',
      'C:\\Windows',
      'C:\\Strawberry\\c\\bin',
  );

For another Perl distribution, omit the optional C runtime directory:

  my $environment = windows_child_environment(
      'C:\\Perl\\bin',
      'C:\\Windows',
      undef,
  );

=head1 USED BY

C<Developer::Dashboard::WebSocket::Companion> uses this module only on Windows before spawning the child process. The Issue 595 Windows socket bootstrap pin checks the exact environment contract.

=head1 LIMITS

This module does not choose a Perl executable, install a runtime, or accept arbitrary inherited environment variables. Callers must provide trusted runtime paths discovered from the current Perl executable and the Windows system root.

=cut
