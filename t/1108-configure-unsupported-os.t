#!/usr/bin/env perl

use strict;
use warnings;

use Capture::Tiny qw(capture);
use Config;
use Cwd qw(getcwd);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

my $repo_root = File::Spec->rel2abs( File::Spec->curdir );
require File::ShareDir::Install;
my $configure_lib = $INC{'File/ShareDir/Install.pm'};
$configure_lib =~ s{[/\\]File[/\\]ShareDir[/\\]Install\.pm\z}{};

# A preload module that makes the child configure run believe it is on an
# operating system Makefile.PL does not support. $^O is assigned when the
# module loads, which -M guarantees happens before Makefile.PL's body runs,
# so the postamble dispatch sees the simulated value exactly as a real
# unsupported machine would present its own.
my $FAKE_OS = 'netbsd';

sub _write_file {
    my ( $path, $content ) = @_;
    open my $handle, '>', $path or die "Unable to write $path: $!";
    print {$handle} $content or die "Unable to write $path: $!";
    close $handle or die "Unable to close $path: $!";
    return;
}

sub _slurp {
    my ($path) = @_;
    open my $handle, '<', $path or die "Unable to read $path: $!";
    my $content = do { local $/; <$handle> };
    close $handle;
    return defined $content ? $content : q{};
}

# Build a fresh minimal distribution fixture (the t/24 shape) and run its
# Makefile.PL as a child process, optionally under the simulated OS and
# optionally with the helper marked required. Returns the combined output,
# the child exit code, and the fixture directory.
sub _run_configure {
    my (%options) = @_;
    my $fixture = tempdir( CLEANUP => 1 );
    my $home    = File::Spec->catdir( $fixture, 'absolute-home' );
    make_path(
        File::Spec->catdir( $fixture, 'lib', 'Developer', 'Dashboard' ),
        File::Spec->catdir( $fixture, 'share' ),
        File::Spec->catdir( $fixture, 'blib', 'lib' ),
        File::Spec->catdir( $fixture, 'blib', 'arch' ),
        File::Spec->catdir( $fixture, 'xlib' ),
        $home,
    );
    copy( File::Spec->catfile( $repo_root, 'Makefile.PL' ),
        File::Spec->catfile( $fixture, 'Makefile.PL' ) )
      or die "Unable to copy Makefile.PL into fixture: $!";
    copy( File::Spec->catfile( $repo_root, 'xlib', 'HtmlEscape.xs' ),
        File::Spec->catfile( $fixture, 'xlib', 'HtmlEscape.xs' ) )
      or die "Unable to copy HtmlEscape.xs into fixture: $!";
    copy(
        File::Spec->catfile(
            $repo_root, 'lib', 'Developer', 'Dashboard', 'Version.pm'
        ),
        File::Spec->catfile(
            $fixture, 'lib', 'Developer', 'Dashboard', 'Version.pm'
        )
    ) or die "Unable to copy the version module into fixture: $!";
    _write_file(
        File::Spec->catfile( $fixture, 'lib', 'Developer', 'Dashboard.pm' ),
        "package Developer::Dashboard;\nour \$VERSION = '9.99';\n1;\n",
    );
    _write_file(
        File::Spec->catfile( $fixture, 'DDFakeOS.pm' ),
        "package DDFakeOS;\n\$^O = '$FAKE_OS';\n1;\n",
    );

    my @command = ( $^X, "-I$configure_lib", "-I$fixture" );
    push @command, '-MDDFakeOS' if $options{simulate_unsupported};
    push @command, 'Makefile.PL';

    my $original_cwd = getcwd();
    my ( $stdout, $stderr, $status );
    {
        local $ENV{HOME} = $home;
        local $ENV{PERL5LIB};
        local $ENV{DD_REQUIRE_SYSTEM_MENU_HELPER} =
          $options{require_helper} ? '1' : $ENV{DD_REQUIRE_SYSTEM_MENU_HELPER};
        delete $ENV{DD_REQUIRE_SYSTEM_MENU_HELPER}
          if !$options{require_helper};
        chdir $fixture or die "Unable to chdir to fixture: $!";
        ( $stdout, $stderr ) = capture { $status = system(@command) };
        chdir $original_cwd or die "Unable to restore cwd: $!";
    }
    die "Unable to execute the fixture configure run: $!" if $status == -1;
    die 'Fixture configure run terminated by signal ' . ( $status & 127 )
      if $status & 127;
    my $exit = $status >> 8;
    return ( ( $stdout // q{} ) . ( $stderr // q{} ), $exit, $fixture );
}

# Whether this leg's pkg-config probe finds the Linux helper toolchain, the
# same probe t/242 uses: the supported-OS control's expectation depends on
# it, because today's Linux behaviour differs by toolchain presence.
sub _linux_toolchain_present {
    my ($pkg_config) = grep { -f $_ && -x $_ }
      map { File::Spec->catfile( $_, 'pkg-config' ) }
      grep { defined $_ && $_ ne q{} } File::Spec->path;
    return 0 if !defined $pkg_config;
    my $status = system { $pkg_config } $pkg_config, '--exists',
      'ayatana-appindicator3-0.1', 'gtk+-3.0';
    return 0 if $status == -1 || ( $status & 127 );
    return ( $status >> 8 ) == 0;
}

# Pin 1: an unsupported OS, default case - configure proceeds, the helper is
# skipped with a notice, and no helper rules reach the Makefile. The notice
# assertions read the notice line itself, and the run must not have taken
# the Linux branch (which would mean the $^O simulation never landed).
{
    my ( $output, $exit, $fixture ) =
      _run_configure( simulate_unsupported => 1 );
    is( $exit, 0, 'unsupported OS: configure exits 0' );
    my $makefile = File::Spec->catfile( $fixture, 'Makefile' );
    ok( -f $makefile, 'unsupported OS: a Makefile is generated' );
    my ($notice_line) = grep { /Optional/ } split /\n/, $output;
    ok( defined $notice_line,
        'unsupported OS: the notice is the optional form' );
    like( $notice_line // q{}, qr/System Menu (?:native )?helper/,
        'unsupported OS: the notice names the System Menu helper' );
    like( $notice_line // q{}, qr/not built|unsupported/i,
        'unsupported OS: the notice states the helper is not built there' );
    unlike( $output, qr/Linux System Menu helper/,
        'unsupported OS: the run did not take the Linux branch' );
    my $generated = -f $makefile ? _slurp($makefile) : q{};
    unlike( $generated, qr/build-system-menu-helper/,
        'unsupported OS: the generated Makefile carries no helper rules' );
}

# Pin 2: an unsupported OS with the helper required - configure still fails,
# and the message names that the helper is required but unsupported there.
# The elements are matched separately, as the ruling fixes the content the
# message must name, not one exact sentence - but they are matched on the
# helper's own message lines only: the whole configure output also carries
# MakeMaker's perl-version warning, which uses the word "required" for an
# unrelated floor and would let the requirement element pass at master.
{
    my ( $output, $exit, $fixture ) =
      _run_configure( simulate_unsupported => 1, require_helper => 1 );
    isnt( $exit, 0, 'unsupported OS, helper required: configure fails' );
    my @helper_lines = grep { /helper/i } split /\n/, $output;
    ok( @helper_lines,
        'unsupported OS, helper required: a helper message line is present' );
    my $helper_lines = join "\n", @helper_lines;
    like( $helper_lines, qr/required/i,
        'unsupported OS, helper required: the message names the requirement' );
    like( $helper_lines, qr/unsupported/i,
        'unsupported OS, helper required: the message names the lack of support' );
    like( $helper_lines, qr/\Q$FAKE_OS\E/,
        'unsupported OS, helper required: the message names the operating system' );
}

# Pin 3: supported-OS control - today's Linux behaviour is unchanged:
# configure proceeds, and the helper rules or the existing optional notice
# appear exactly as the toolchain probe dictates today.
SKIP: {
    skip 'supported-OS control is staged for the Linux leg', 4
      if $^O ne 'linux';
    my ( $output, $exit, $fixture ) = _run_configure();
    is( $exit, 0, 'supported OS control: configure exits 0' );
    my $makefile = File::Spec->catfile( $fixture, 'Makefile' );
    ok( -f $makefile, 'supported OS control: a Makefile is generated' );
    my $generated = -f $makefile ? _slurp($makefile) : q{};
    if ( _linux_toolchain_present() ) {
        like( $generated, qr/build-system-menu-helper/,
            'supported OS control: helper rules present when the toolchain is' );
        unlike( $output, qr/Optional Linux System Menu helper was not built/,
            'supported OS control: no optional notice when the toolchain is' );
    }
    else {
        like( $output, qr/Optional Linux System Menu helper was not built/,
            'supported OS control: the existing Linux optional notice stands' );
        unlike( $generated, qr/build-system-menu-helper/,
            'supported OS control: no helper rules without the toolchain' );
    }
}

done_testing;

__END__

=head1 NAME

t/1108-configure-unsupported-os.t - configure behaviour where the System Menu helper is unsupported

=head1 PURPOSE

Pins issue 312: on an operating system where the System Menu native helper
is unsupported (anything outside linux, darwin and MSWin32), installing the
distribution must not stop at the configure step. Configure skips the
helper with an optional notice and installs the rest of the distribution;
when the installer explicitly requires the helper there, configure still
fails, with a message naming that the helper is required but unsupported
on that OS. On a supported OS, configure behaves exactly as today.

=head1 WHY IT EXISTS

CPAN Testers reports on release 6.58 were NA across whole platform
families (NetBSD, Solaris, GNU and others) from this one cause:
Makefile.PL's postamble died on any $^O outside the supported set, so no
test ever ran on those machines. The same sub already degrades gracefully
when the Linux toolchain is missing - notice, no helper rules, configure
proceeds - and the fix routes the unsupported-OS case through that same
form. These pins hold the configure seam to that ruling.

=head1 WHEN TO USE

Run this test after changing Makefile.PL's postamble, the helper support
dispatch, or the DD_REQUIRE_SYSTEM_MENU_HELPER handling. The unsupported
cases are staged by simulating $^O in the child configure run (a preload
module in the fixture), because the AMD64 leg's own platform is supported;
a real unsupported machine remains the field evidence, through CPAN
Testers.

=head1 HOW TO USE

Run it with prove from the repository root:

    prove -Ilib -Iblib/lib -Iblib/arch t/1108-configure-unsupported-os.t

Each scenario builds a fresh minimal fixture distribution (the t/24
shape), runs its Makefile.PL as a child process, and asserts on the exit
code, the combined configure output, and the generated Makefile. The
supported-OS control computes its expectation from the same pkg-config
probe t/242 uses, so it holds with or without the GTK/Ayatana toolchain.

=head1 WHAT USES IT

Nothing in the product reads this file; it is a test. The release
metadata suite (t/15) requires the full POD heads this file carries.
The neighbouring configure and bundle suites cover the adjacent ground:
t/24 pins the generated Makefile's portability shape through the same
fixture harness, and t/242 pins the helper's presence beside the XS
bundle, including the unsupported-OS skip this issue adds there.

=head1 EXAMPLES

Example: a fixture configure run under a simulated $^O of netbsd exits 0,
prints the optional-helper notice, and generates a Makefile with no
build-system-menu-helper rules. The same run with
DD_REQUIRE_SYSTEM_MENU_HELPER=1 in the environment exits non-zero, its
message naming the helper as required but unsupported on netbsd. A run
with no simulation on this Linux leg prints the existing "Optional Linux
System Menu helper was not built" notice when the GTK/Ayatana toolchain
is absent, exactly as configure does today.
