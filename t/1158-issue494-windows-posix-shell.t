use strict;
use warnings;

# t/1158-issue494-windows-posix-shell.t - issue 494 pins.
#
# On Windows the collector run path hands every command-mode
# command to PowerShell: CommandRunner::run_command chooses
# _windows_powershell_argv whenever is_windows holds, with no
# shell selection at all. A command written for a POSIX shell -
# the language the product's collectors are written in, the
# premise issue 468 established - cannot run there: printf is
# a POSIX builtin, PowerShell cannot resolve it, and since
# issue 468 the run records the honest failure and nothing
# more. Issue 494, on Michael's ruling, takes the shell
# question itself: where a POSIX-capable shell is present on
# the machine, command-mode runs resolve through it, so a
# command written for a POSIX shell runs as written; where
# none is present, today's PowerShell route and its honest
# failure stand unchanged. The rerouting is total: on a
# present machine every command-mode run takes the POSIX
# shell, and a command written in PowerShell grammar fails
# there as a POSIX failure.
#
# Ryan's rulings on the mapping (16 Dec 2026): the presence
# test grows at the run path's branch, not in
# native_shell_name; "present" means resolvable through the
# run's PATH - the PATH in force when run_command is called -
# or at the well-known Git-for-Windows locations (the
# standard install paths, C:\Git\usr\bin among them); the
# branch builds on master as it stands, and the t/1075
# stand-down retirement is judged at the proof.
#
# THE SEAM CONTRACT these pins stage against. The
# implementation provides, in CommandRunner:
#   - a presence resolution consulted by run_command's
#     Windows branch before the PowerShell construction:
#     command_in_path for the PATH shape, and the locations
#     list below for the well-known shape;
#   - _windows_posix_shell_locations(), returning the
#     candidate directories for the well-known shape, each
#     joined with File::Spec and the program name sh.exe
#     (bash.exe its twin) when probed, so the join follows
#     the running platform as the rest of the codebase's
#     path code does.
# The pins double that one sub to point the locations shape
# at a staged directory; if the implementation consults a
# differently shaped seam, the locations cells stay red and
# the seam is renamed at Ryan's check, before Henrik builds.
#
# The staging follows the family's standing shape for
# Windows behaviour (t/1011, t/122, t/1155): is_windows is
# doubled to true and spawn_windows_command is doubled to
# launch the staged argv for real, so the genuine await,
# pid file and exit plumbing all run. The resolved programs
# are staged scripts: a fake powershell reproducing build
# 912's recorded not-found behaviour, and a fake POSIX shell
# that execs this leg's real /bin/sh, so a builtin command
# genuinely runs and its exit code is genuinely its own.
# SKIP on real Windows: the fakes are Perl scripts, which
# cmd cannot run; on that leg t/1075 itself is the judge.

use Test::More;
use File::Temp qw(tempdir);
use File::Spec ();
use FindBin qw($Bin);
use lib "$Bin/../lib";
use lib "$Bin/lib";

use Developer::Dashboard::CommandRunner ();
use Developer::Dashboard::GoRoutine     ();

my $PRINTF_CMD = q{printf '{"cpu":{"load":7}}'};
my $JSON       = q{{"cpu":{"load":7}}};
my $PERL_CMD   = q{perl -e "print '{"cpu":{"load":7}}'"};
my $PERL_CMD_POSIX = q{perl -e 'print "{\"cpu\":{\"load\":7}}"'};

sub _write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    chmod 0755, $path or die "Unable to chmod $path: $!";
    return;
}

SKIP: {
    skip 'the staged shells are perl scripts, which cmd cannot run', 1
      if $^O eq 'MSWin32';

    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;

    # The fake POSIX shell: record nothing itself (the spawn
    # double records argv centrally); it execs the leg's real
    # shell with the argv it was handed, so the command runs
    # exactly as a real sh would run it.
    my $fake_sh_body =
        "#!/usr/bin/env perl\n"
      . "use strict;\nuse warnings;\n"
      . "exec { '/bin/sh' } '/bin/sh', \@ARGV;\n";

    my $fakebin = File::Spec->catdir( $home, 'fakebin' );
    mkdir $fakebin or die "Unable to mkdir $fakebin: $!";
    for my $name ( 'sh', 'bash' ) {
        _write_file( File::Spec->catfile( $fakebin, $name ),
            $fake_sh_body );
    }
    my $perl_link = File::Spec->catfile( $fakebin, 'perl' );
    symlink $^X, $perl_link or die "Unable to link perl: $!";

    my $gitloc = File::Spec->catdir( $home, 'gitloc' );
    mkdir $gitloc or die "Unable to mkdir $gitloc: $!";
    for my $name ( 'sh.exe', 'bash.exe' ) {
        _write_file( File::Spec->catfile( $gitloc, $name ),
            $fake_sh_body );
    }

    my $emptybin = File::Spec->catdir( $home, 'emptybin' );
    mkdir $emptybin or die "Unable to mkdir $emptybin: $!";

    # The fake powershell: decodes the -EncodedCommand it is
    # handed and reproduces the recorded build-912 behaviour
    # for an unresolvable command - the CLIXML not-found
    # stream on stderr, nothing on stdout, exit 0.
    my $fake_ps = File::Spec->catfile( $fakebin, 'powershell' );
    _write_file(
        $fake_ps,
        "#!/usr/bin/env perl\n"
          . "use strict;\nuse warnings;\nuse MIME::Base64 ();\nuse Encode ();\n"
          . "my \$encoded;\n"
          . "for ( my \$i = 0; \$i < \@ARGV; \$i++ ) { if ( \$ARGV[\$i] eq '-EncodedCommand' ) { \$encoded = \$ARGV[\$i + 1]; } }\n"
          . "exit 0 if !defined \$encoded;\n"
          . "my \$script = Encode::decode( 'UTF-16LE', MIME::Base64::decode_base64(\$encoded) );\n"
          . "my (\$term) = \$script =~ /;\\s*(\\S+)/;\n"
          . "\$term = 'printf' if !defined \$term;\n"
          . "print STDERR \"#< CLIXML\\n\";\n"
          . "print STDERR '<Objs Version=\"1.1.0.1\" xmlns=\"http://schemas.microsoft.com/powershell/2004/04\">'\n"
          . "  . '<S S=\"Error\">' . \$term . \" : The term '\" . \$term . \"' is not recognized as the name of a cmdlet, function, script file, or operable program. </S>\"\n"
          . "  . '<S S=\"Error\">    + CategoryInfo          : ObjectNotFound: (' . \$term . ':String) [], CommandNotFoundException</S>'\n"
          . "  . '</Objs>' . \"\\n\";\n"
          . "exit 0;\n"
    );

    # Run one command through the staged Windows path: the
    # platform, spawn and locations seams doubled, everything
    # else the real code. Returns the run's outputs and the
    # argv the spawn was handed.
    my $run_windows = sub {
        my (%opts) = @_;
        my @recorded;
        my $spawn_double = sub {
            my (@argv) = @_;
            @recorded = @argv;
            if ( $argv[0] eq 'powershell' ) {
                return Developer::Dashboard::GoRoutine::spawn(
                    [ $fake_ps, @argv[ 1 .. $#argv ] ], {} );
            }
            return Developer::Dashboard::GoRoutine::spawn(
                [ @argv ], {} );
        };
        my ( $stdout, $stderr, $exit );
        {
            local $ENV{PATH} = $opts{path};
            no warnings 'redefine';
            local *Developer::Dashboard::CommandRunner::is_windows =
              sub { return 1 };
            local *Developer::Dashboard::CommandRunner::spawn_windows_command =
              $spawn_double;
            local *Developer::Dashboard::CommandRunner::_windows_posix_shell_locations =
              sub { return @{ $opts{locations} } };
            use warnings 'redefine';
            ( $stdout, $stderr, $exit ) =
              Developer::Dashboard::CommandRunner::run_command(
                source     => $opts{command},
                cwd        => $home,
                env        => {},
                timeout_ms => 15000,
              );
        }
        return ( $stdout, $stderr, $exit, \@recorded );
    };

    my $path_with_sh = join( ':', $fakebin, '/usr/bin', '/bin' );
    my $path_bare    = $emptybin;

    # --- Premises: the staged shells behave as their reals --
    {
        my $fake_sh = File::Spec->catfile( $fakebin, 'sh' );
        open my $sh_fh, '-|', $fake_sh, '-c', $PRINTF_CMD
          or die "Unable to run the staged shell: $!";
        my $out = do { local $/; <$sh_fh> };
        close $sh_fh;
        is( $out, $JSON,
            'premise: the staged shell runs a POSIX builtin for real' );
        my @argv =
          Developer::Dashboard::CommandRunner::_windows_powershell_argv(
            $PRINTF_CMD);
        my $err = qx{$fake_ps -EncodedCommand $argv[-1] 2>&1 1>/dev/null};
        like( $err, qr/The term 'printf' is not recognized/,
            'premise: the staged powershell carries the recorded not-found text for printf' );
    }

    # --- The PATH shape: a shell on the run's PATH ----------
    {
        my ( $stdout, $stderr, $exit, $argv ) = $run_windows->(
            path      => $path_with_sh,
            locations => [],
            command   => $PRINTF_CMD,
        );
        is( $exit, 0, 'PATH shape: the run records exit 0' );
        is( $stdout, $JSON,
            'PATH shape: a printf command runs as written and its output is the run output' );
        like( $argv->[0], qr{/fakebin/(?:sh|bash)\z},
            'PATH shape: the run resolves through the shell the PATH offers' );
        is_deeply(
            [ $argv->[1], $argv->[2] ],
            [ '-c', $PRINTF_CMD ],
            'PATH shape: the shell is handed -c and the command exactly as written' );
    }

    # --- The well-known shape: a shell at a ruled location --
    {
        my ( $stdout, $stderr, $exit, $argv ) = $run_windows->(
            path      => $path_bare,
            locations => [$gitloc],
            command   => $PRINTF_CMD,
        );
        is( $exit, 0, 'well-known shape: the run records exit 0' );
        is( $stdout, $JSON,
            'well-known shape: with no shell on the PATH, a shell at a ruled location runs the command as written' );
        like( $argv->[0], qr{gitloc[/\\](?:sh|bash)\.exe\z},
            'well-known shape: the run resolves through the shell at the ruled location' );

        my @defaults = eval {
            no warnings 'redefine';
            my $sub = Developer::Dashboard::CommandRunner->can(
                '_windows_posix_shell_locations');
            $sub ? $sub->() : ();
        };
        my $joined = join( "\n", @defaults );
        like( $joined, qr{C:\\Git\\usr\\bin},
            'well-known shape: the ruled locations include the box path the ticket names, C:\Git\usr\bin' );
        like( $joined, qr{Program Files\\Git\\usr\\bin},
            'well-known shape: the ruled locations include the standard Git for Windows install path' );
        like( $joined, qr{Program Files \(x86\)\\Git\\usr\\bin},
            'well-known shape: the ruled locations include the 32-bit Git for Windows install path' );
    }

    # --- No shell anywhere: the PowerShell route stands -----
    {
        my ( $stdout, $stderr, $exit, $argv ) = $run_windows->(
            path      => $path_bare,
            locations => [],
            command   => $PRINTF_CMD,
        );
        is_deeply(
            $argv,
            [ Developer::Dashboard::CommandRunner::_windows_powershell_argv(
                    $PRINTF_CMD) ],
            'no shell: the argv is today\'s PowerShell construction, byte for byte' );
        is( $stdout, '',
            'no shell: an unresolvable command still produces no output - the honest failure stands' );
        like( $stderr, qr/The term 'printf' is not recognized/,
            'no shell: the run still carries the command\'s own not-found text' );
    }

    # --- The perl-inline composition ------------------------
    #
    # Two spellings, two fates, corrected in the pair loop
    # (16 Dec 2026): the double-quoted spelling is the
    # PowerShell route's form, the one the temp-file rewrite
    # exists for; through a shell -c route its inner double
    # quotes are the shell's own syntax (dash and bash alike
    # consume them, and the printed text loses its quotes),
    # so no POSIX run of that spelling can return the quoted
    # output. The arrival assertion therefore uses that
    # spelling - what run_command hands the shell is the
    # question - and the runs-as-written assertion uses the
    # POSIX spelling of the same command, single-quoted,
    # which is how the POSIX route's commands are written.
    {
        my ( $stdout, $stderr, $exit, $argv ) = $run_windows->(
            path      => $path_with_sh,
            locations => [],
            command   => $PERL_CMD,
        );
        is( $argv->[2], $PERL_CMD,
            'perl-inline: under a POSIX resolution the command reaches the shell exactly as written, unrewritten' );

        my ( $out_posix, $err_posix, $exit_posix ) = $run_windows->(
            path      => $path_with_sh,
            locations => [],
            command   => $PERL_CMD_POSIX,
        );
        is( $exit_posix, 0,
            'perl-inline: the POSIX-spelled perl command records exit 0 under the POSIX shell' );
        is( $out_posix, $JSON,
            'perl-inline: the perl command runs as written under the POSIX shell' );

        my ( undef, undef, undef, $argv_ps ) = $run_windows->(
            path      => $path_bare,
            locations => [],
            command   => $PERL_CMD,
        );
        require MIME::Base64;
        require Encode;
        my $script = Encode::decode( 'UTF-16LE',
            MIME::Base64::decode_base64( $argv_ps->[-1] ) );
        like( $script, qr/dashboard-perl-inline-.*\.pl/,
            'perl-inline: on the PowerShell route the temp-file rewrite still applies, as today' );
    }

    # --- The total rerouting, and exit honesty --------------
    {
        my ( $stdout, $stderr, $exit, $argv ) = $run_windows->(
            path      => $path_with_sh,
            locations => [],
            command   => q{Write-Output 'x'},
        );
        like( $argv->[0], qr{/fakebin/(?:sh|bash)\z},
            'total rerouting: on a present machine even a PowerShell-grammar command takes the POSIX shell' );
        is( $exit, 127,
            'total rerouting: it fails there as a POSIX failure, exit 127' );

        my ( undef, undef, $exit3 ) = $run_windows->(
            path      => $path_with_sh,
            locations => [],
            command   => q{printf 'x'; exit 3},
        );
        is( $exit3, 3,
            'exit honesty: a command\'s own exit code comes back exactly through the POSIX route' );
    }

    # --- Guard: off Windows nothing moves -------------------
    {
        my ( $stdout, $stderr, $exit ) =
          Developer::Dashboard::CommandRunner::run_command(
            source     => $PRINTF_CMD,
            cwd        => $home,
            env        => {},
            timeout_ms => 15000,
          );
        is( $exit, 0, 'guard: the ordinary POSIX path still records exit 0' );
        is( $stdout, $JSON,
            'guard: the ordinary POSIX path still runs the command as written' );
    }
}

done_testing();

__END__

=head1 NAME

t/1158-issue494-windows-posix-shell.t - pins for the Windows run path resolving command-mode collectors through a POSIX-capable shell where one is present

=head1 PURPOSE

Pin that on Windows a command-mode run resolves through a
POSIX-capable shell where one is present - through the run's
PATH or at the well-known Git-for-Windows locations - so a
command written for a POSIX shell runs as written; that
where none is present the PowerShell construction and its
honest failure stand byte for byte; that the rerouting is
total, a PowerShell-grammar command failing as a POSIX
failure on a present machine; that a perl -e command reaches
a POSIX shell unrewritten while the PowerShell route keeps
its temp-file rewrite; and that the ordinary POSIX path is
untouched.

=cut
