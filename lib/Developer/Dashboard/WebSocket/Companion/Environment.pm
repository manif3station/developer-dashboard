package Developer::Dashboard::WebSocket::Companion::Environment;

use strict;
use warnings FATAL => 'all';

use Exporter qw(import);
use File::Spec::Win32 ();

our @EXPORT_OK = qw(windows_child_environment);
our $VERSION = '6.59';

# windows_child_environment($perl_bin, $system_root, $strawberry_c_bin, $site_arch, $site_lib)
# Builds the small environment needed by the isolated Windows companion to
# load Perl, installed Perl modules, Strawberry runtime and Windows system DLLs.
# Inputs are the Perl binary directory, Windows system root, optional
# Strawberry C runtime directory, and optional Perl site architecture and
# library directories. Output is an environment hash reference.
sub windows_child_environment {
    my ( $perl_bin, $system_root, $strawberry_c_bin, $site_arch, $site_lib ) = @_;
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

    my @perl_library_dirs = grep { defined $_ && $_ ne '' } ( $site_arch, $site_lib );
    for my $directory (@perl_library_dirs) {
        die "Windows companion Perl library directory must be absolute\n"
          if ref $directory || !File::Spec::Win32->file_name_is_absolute($directory);
        die "Windows companion Perl library directory must not contain a semicolon\n"
          if index( $directory, ';' ) >= 0;
    }
    my %seen_library;
    @perl_library_dirs = grep {
        !$seen_library{ lc File::Spec::Win32->canonpath($_) }++
    } @perl_library_dirs;

    my @directories = (
        $perl_bin,
        $strawberry_c_bin,
        File::Spec::Win32->catdir( $system_root, 'System32' ),
    );
    my %seen;
    @directories = grep {
        defined $_ && length $_ && !$seen{ lc File::Spec::Win32->canonpath($_) }++
    } @directories;
    my $environment = {
        PATH       => join( ';', @directories ),
        SystemRoot => $system_root,
        WINDIR     => $system_root,
    };
    $environment->{PERL5LIB} = join ';', @perl_library_dirs if @perl_library_dirs;
    return $environment;
}

1;

__END__

=head1 NAME

Developer::Dashboard::WebSocket::Companion::Environment - build the isolated Windows companion environment

=head1 PURPOSE

This module builds the small child environment used to start the dedicated WebSocket companion on Windows. It supplies controlled runtime DLL search directories for Perl, Strawberry's C runtime and Windows system libraries, plus the configured Perl site library paths needed to load installed modules and their matching native objects.

=head1 WHY IT EXISTS

The companion process starts with C<clear_env> so it does not inherit application credentials, arbitrary caller variables or the caller's full C<PATH> or C<PERL5LIB>. Windows still needs a controlled DLL search path and Perl module path to load installed modules with their matching native objects. This helper constructs both from explicit runtime locations.

=head1 WHEN TO USE

Use C<windows_child_environment> when starting the isolated WebSocket companion on Windows. Unix companion launches do not need this environment builder.

=head1 HOW TO USE

Pass the Perl binary directory and Windows system root. Pass the Strawberry C runtime directory when the active Perl distribution provides it, followed by the active Perl's site architecture and site library directories:

  my $environment = windows_child_environment(
      'C:\\Strawberry\\perl\\bin',
      'C:\\Windows',
      'C:\\Strawberry\\c\\bin',
      $Config::Config{sitearchexp},
      $Config::Config{sitelib},
  );

The returned hash contains C<PATH>, C<SystemRoot> and C<WINDIR>, plus C<PERL5LIB> when site directories are present. Give it to the child-process launcher together with C<clear_env>:

  spawn( $argv, { stdin_pipe => 1, clear_env => 1, env => $environment } );

=head1 INPUTS AND OUTPUTS

C<windows_child_environment> accepts absolute Perl and Windows system directories, plus an optional absolute Strawberry C runtime directory and optional Perl site architecture and library directories. None may contain a semicolon, which is the Windows C<PATH> and C<PERL5LIB> separator. It returns a fresh hash reference with a semicolon-separated C<PATH> containing the runtime directories and system C<System32>, plus C<PERL5LIB> when site directories are supplied. Duplicate paths are removed case-insensitively. It does not read or inherit a parent C<PATH> or C<PERL5LIB>.

=head1 EXAMPLES

For Strawberry Perl, the environment includes C<perl\\bin>, C<c\\bin> and C<Windows\\System32> in C<PATH>, and the configured site directories in C<PERL5LIB>:

  my $environment = windows_child_environment(
      'C:\\Strawberry\\perl\\bin',
      'C:\\Windows',
      'C:\\Strawberry\\c\\bin',
      'C:\\Strawberry\\perl\\site\\lib\\MSWin32-x64-multi-thread',
      'C:\\Strawberry\\perl\\site\\lib',
  );

For another Perl distribution, omit the optional C runtime directory and use the directories reported by its Perl configuration:

  my $environment = windows_child_environment(
      'C:\\Perl\\bin',
      'C:\\Windows',
      undef,
      'C:\\Perl\\site\\lib\\MSWin32-x64-multi-thread',
      'C:\\Perl\\site\\lib',
  );

=head1 WHAT USES IT

C<Developer::Dashboard::WebSocket::Companion> uses this module only on Windows before spawning the child process. The Issue 595 Windows socket bootstrap pin checks the exact environment contract.

=head1 LIMITS

This module does not choose a Perl executable, install a runtime, or accept arbitrary inherited environment variables. Callers must provide trusted runtime paths discovered from the current Perl executable and the Windows system root.

=cut
