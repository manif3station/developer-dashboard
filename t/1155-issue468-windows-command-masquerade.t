use strict;
use warnings;

# t/1155-issue468-windows-command-masquerade.t - issue 468 pins.
#
# On Windows a command-mode collector's command string is handed to
# PowerShell as an encoded command ending in '; exit $LASTEXITCODE'.
# A command PowerShell cannot resolve (a POSIX shell builtin such as
# printf, which no Windows shell provides) fails there as a statement
# error, not a terminating one: the script runs on to the exit, the
# exit variable was never set, and the process exits 0 with the
# command-not-found text on stderr and nothing on stdout. run_once
# then materializes the indicator, its template step dies on the
# empty stdout ("indicator icon template requires collector stdout
# JSON"), and the materialize guard upgrades the run's exit code
# from 0 to 255 - so the recorded failure speaks of JSON templates,
# never of the missing command, and a failed run first reads as a
# success. Established by investigation from builds 869 and 874
# (t/1075 tests 7-9 on the Windows leg) and confirmed by the probe
# in build 912, whose stderr carried exactly the two predicted
# texts: PowerShell's CommandNotFoundException stream for printf
# and the materialize line.
#
# The pins stage that path end to end on a POSIX leg, in the
# family's standing shape for Windows behaviour (t/1011, t/122):
# CommandRunner's is_windows is doubled to true and its
# spawn_windows_command is doubled to launch the staged argv
# through GoRoutine, so the real await poll, pid file and exit
# plumbing all run. The argv's program is a fake powershell, a
# Perl script in PATH that decodes the -EncodedCommand it is
# handed and emulates the real PowerShell's behaviour for the
# scenario the case declares, selected by DD_FAKE_PS_MODE:
#
#   notfound - the command cannot be resolved: the recorded
#              build-912 CLIXML error stream on stderr, nothing
#              on stdout, exit 0 (the masquerade's first half).
#   ok       - the command resolves and prints the cpu JSON.
#   fail     - the command resolves to a native program that
#              runs and fails on its own terms: its own plain
#              error text on stderr, exit 3.
#   silent   - the command resolves and succeeds producing no
#              output at all: nothing anywhere, exit 0.
#   clixmlinfo - a CLIXML stream carrying no error record:
#              informational entries only, no output, exit 0.
#   badjson  - the command resolves and produces output that
#              is not JSON: the output on stdout, exit 0.
#   okwarn   - the command resolves, produces the cpu JSON,
#              and leaves a CLIXML error record on stderr,
#              exit 0.
#
# SKIP on real Windows: the fake is a Perl script, which cmd
# cannot run; on that leg t/1075 itself is the judge.

use Test::More;
use File::Temp qw(tempdir);
use File::Spec ();
use FindBin qw($Bin);
use lib "$Bin/../lib";
use lib "$Bin/lib";

use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::CommandRunner   ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::GoRoutine       ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();

my $TEMPLATE = '[% cpu.load %] CPU';
my $PRINTF_CMD = q{printf '{"cpu":{"load":7}}'};

sub _write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    chmod 0755, $path or die "Unable to chmod $path: $!";
    return;
}

SKIP: {
    skip 'the fake powershell is a perl script, which cmd cannot run', 1
      if $^O eq 'MSWin32';

    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;

    my $fakebin = File::Spec->catdir( $home, 'fakebin' );
    mkdir $fakebin or die "Unable to mkdir $fakebin: $!";
    my $fake_ps = File::Spec->catfile( $fakebin, 'powershell' );
    _write_file(
        $fake_ps,
        "#!/usr/bin/env perl\n"
          . "use strict;\nuse warnings;\nuse MIME::Base64 ();\nuse Encode ();\n"
          . "my \$encoded;\n"
          . "for ( my \$i = 0; \$i < \@ARGV; \$i++ ) { if ( \$ARGV[\$i] eq '-EncodedCommand' ) { \$encoded = \$ARGV[ \$i + 1 ]; } }\n"
          . "exit 0 if !defined \$encoded;\n"
          . "my \$script = Encode::decode( 'UTF-16LE', MIME::Base64::decode_base64(\$encoded) );\n"
          . "my \$mode = \$ENV{DD_FAKE_PS_MODE} || q{};\n"
          . "if ( \$mode eq 'notfound' ) {\n"
          . "    my (\$term) = \$script =~ /;\\s*(\\S+)/;\n"
          . "    \$term = 'printf' if !defined \$term;\n"
          . "    print STDERR \"#< CLIXML\\n\";\n"
          . "    print STDERR '<Objs Version=\"1.1.0.1\" xmlns=\"http://schemas.microsoft.com/powershell/2004/04\">'\n"
          . "      . '<S S=\"Error\">' . \$term . \" : The term '\" . \$term . \"' is not recognized as the name of a cmdlet, function, script file, or operable program. _x000D__x000A_</S>\"\n"
          . "      . '<S S=\"Error\">Check the spelling of the name, or if a path was included, verify that the path is correct and try again._x000D__x000A_</S>'\n"
          . "      . '<S S=\"Error\">    + CategoryInfo          : ObjectNotFound: (' . \$term . ':String) [], CommandNotFoundException_x000D__x000A_</S>'\n"
          . "      . '<S S=\"Error\">    + FullyQualifiedErrorId : CommandNotFoundException_x000D__x000A_</S>'\n"
          . "      . '<S S=\"Error\"> _x000D__x000A_</S></Objs>' . \"\\n\";\n"
          . "    exit 0;\n"
          . "}\n"
          . "if ( \$mode eq 'ok' ) { print '{\"cpu\":{\"load\":7}}'; exit 0; }\n"
          . "if ( \$mode eq 'badjson' ) { print 'this is not json'; exit 0; }\n"
          . "if ( \$mode eq 'okwarn' ) {\n"
          . "    print '{\"cpu\":{\"load\":7}}';\n"
          . "    print STDERR \"#< CLIXML\\n\";\n"
          . "    print STDERR '<Objs Version=\"1.1.0.1\" xmlns=\"http://schemas.microsoft.com/powershell/2004/04\">'\n"
          . "      . '<S S=\"Error\">printf : a warning record from a command that ran. _x000D__x000A_</S>'\n"
          . "      . '<S S=\"Error\"> _x000D__x000A_</S></Objs>' . \"\\n\";\n"
          . "    exit 0;\n"
          . "}\n"
          . "if ( \$mode eq 'clixmlinfo' ) {\n"
          . "    print STDERR \"#< CLIXML\\n\";\n"
          . "    print STDERR '<Objs Version=\"1.1.0.1\" xmlns=\"http://schemas.microsoft.com/powershell/2004/04\">'\n"
          . "      . '<S S=\"Information\">d2-info-tool : completed with notes. _x000D__x000A_</S>'\n"
          . "      . '<S S=\"Information\"> _x000D__x000A_</S></Objs>' . \"\\n\";\n"
          . "    exit 0;\n"
          . "}\n"
          . "if ( \$mode eq 'fail' ) { print STDERR \"d2fake-native: the command failed on its own terms\\n\"; exit 3; }\n"
          . "exit 0;\n"
    );
    local $ENV{PATH} = join( ':', $fakebin, $ENV{PATH} );

    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $collector_store = Developer::Dashboard::Collector->new( paths => $paths );
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => $collector_store,
        files      => $files,
        indicators => $store,
        paths      => $paths,
    );

    my %jobs = (
        notfound => {
            name      => 'cpu.status',
            command   => $PRINTF_CMD,
            cwd       => $home,
            indicator => { macmenu => 1, icon => $TEMPLATE },
        },
        ok => {
            name      => 'ok.status',
            command   => $PRINTF_CMD,
            cwd       => $home,
            indicator => { macmenu => 1, icon => $TEMPLATE },
        },
        fail => {
            name      => 'fail.status',
            command   => q{d2-native-tool --run},
            cwd       => $home,
            indicator => { macmenu => 1, icon => $TEMPLATE },
        },
        silent => {
            name      => 'silent.status',
            command   => q{d2-quiet-tool},
            cwd       => $home,
            indicator => { macmenu => 1, icon => $TEMPLATE },
        },
        clixmlinfo => {
            name      => 'info.status',
            command   => q{d2-info-tool},
            cwd       => $home,
            indicator => { macmenu => 1, icon => $TEMPLATE },
        },
        badjson => {
            name      => 'badjson.status',
            command   => q{d2-badjson-tool},
            cwd       => $home,
            indicator => { macmenu => 1, icon => $TEMPLATE },
        },
        okwarn => {
            name      => 'warn.status',
            command   => $PRINTF_CMD,
            cwd       => $home,
            indicator => { macmenu => 1, icon => $TEMPLATE },
        },
    );
    $store->sync_collectors( [ values %jobs ] );

    # Run one job through the staged Windows path: the platform
    # and spawn seams doubled, everything else the real code.
    my $run_windows = sub {
        my ( $mode, $job ) = @_;
        local $ENV{DD_FAKE_PS_MODE} = $mode;
        no warnings 'redefine';
        local *Developer::Dashboard::CommandRunner::is_windows = sub { return 1 };
        local *Developer::Dashboard::CommandRunner::spawn_windows_command = sub {
            my (@argv) = @_;
            return Developer::Dashboard::GoRoutine::spawn(
                [ $fake_ps, @argv[ 1 .. $#argv ] ], {} );
        };
        use warnings 'redefine';
        return $runner->run_once($job);
    };

    # --- Premise: the fake reproduces the recorded stream -------
    {
        my @argv = Developer::Dashboard::CommandRunner::_windows_powershell_argv($PRINTF_CMD);
        my $encoded = $argv[-1];
        local $ENV{DD_FAKE_PS_MODE} = 'notfound';
        my $err = qx{$fake_ps -EncodedCommand $encoded 2>&1 1>/dev/null};
        my $code = $? >> 8;
        like( $err, qr/#< CLIXML/, 'premise: the fake emits the CLIXML error stream shape recorded in build 912' );
        like( $err, qr/The term 'printf' is not recognized as the name of a cmdlet/,
            'premise: the fake carries the command-not-found text for printf' );
        like( $err, qr/CommandNotFoundException/,
            'premise: the fake names the CommandNotFoundException' );
        is( $code, 0, 'premise: the fake exits 0 for an unresolvable command, as real PowerShell does' );
    }

    # --- Control: a resolvable command's run is unchanged -------
    {
        my $run = $run_windows->( 'ok', $jobs{ok} );
        is( $run->{exit_code}, 0, 'control: a resolvable command records exit 0' );
        is( $store->get_indicator('ok.status')->{icon}, '7 CPU',
            'control: the rendered icon materializes from the run output' );
        is( $store->get_indicator('ok.status')->{status}, 'ok',
            'control: the indicator record stands ok' );
        unlike( $run->{stderr}, qr/not recognized|requires collector stdout JSON/,
            'control: the run record carries no error text' );
    }

    # --- The masquerade: an unresolvable command fails as itself -
    {
        my $run = $run_windows->( 'notfound', $jobs{notfound} );
        isnt( $run->{exit_code}, 0,
            'masquerade: an unresolvable command does not record as a success' );
        like( $run->{stderr}, qr/The term 'printf' is not recognized as the name of a cmdlet/,
            'masquerade: the recorded error is the command its own failure text' );
        unlike( $run->{stderr}, qr/requires collector stdout JSON/,
            'masquerade: the failure is not converted into a template complaint' );
        is( $store->get_indicator('cpu.status')->{status}, 'error',
            'masquerade: the indicator record stands at error' );
        is( $store->get_indicator('cpu.status')->{icon}, q{},
            'masquerade: no icon is materialized from a run that produced nothing' );
    }

    # --- A command that fails on its own terms keeps its failure -
    {
        my $run = $run_windows->( 'fail', $jobs{fail} );
        is( $run->{exit_code}, 3,
            'own failure: a command exiting 3 keeps its own exit code' );
        like( $run->{stderr}, qr/d2fake-native: the command failed on its own terms/,
            'own failure: the recorded error is the command its own text' );
        unlike( $run->{stderr}, qr/requires collector stdout JSON/,
            'own failure: the materialize step does not overwrite a failed run error' );
        is( $store->get_indicator('fail.status')->{status}, 'error',
            'own failure: the indicator record stands at error' );
    }

    # --- A silent success stands as its own result ---------------
    {
        my $run = $run_windows->( 'silent', $jobs{silent} );
        is( $run->{exit_code}, 0,
            'silent success: a resolvable command with no output records exit 0' );
        unlike( $run->{stderr}, qr/requires collector stdout JSON/,
            'silent success: no template failure is recorded against it' );
        is( $store->get_indicator('silent.status')->{status}, 'ok',
            'silent success: the indicator record stands ok' );
        is( $store->get_indicator('silent.status')->{icon}, q{},
            'silent success: the icon is left unmaterialized' );
    }

    # --- A CLIXML stream with no error record is not the masquerade -
    {
        my $run = $run_windows->( 'clixmlinfo', $jobs{clixmlinfo} );
        is( $run->{exit_code}, 0,
            'clixml without error: an informational CLIXML stream does not convert the run' );
        unlike( $run->{stderr}, qr/requires collector stdout JSON/,
            'clixml without error: no template failure is recorded against it' );
        is( $store->get_indicator('info.status')->{status}, 'ok',
            'clixml without error: the indicator record stands ok' );
        is( $store->get_indicator('info.status')->{icon}, q{},
            'clixml without error: the icon is left unmaterialized' );
    }

    # --- A run with output is judged on it, exactly as before -----
    {
        my $run = $run_windows->( 'badjson', $jobs{badjson} );
        is( $run->{exit_code}, 255,
            'bad json: a run that produced unusable output keeps the standing template judgement' );
        like( $run->{stderr}, qr/requires collector stdout JSON/,
            'bad json: the template failure is the recorded failure for a run with output' );
        is( $store->get_indicator('badjson.status')->{status}, 'error',
            'bad json: the indicator record stands at error' );
        is( $store->get_indicator('badjson.status')->{icon}, q{},
            'bad json: no icon is materialized from unusable output' );
    }

    # --- Output standing is untouched by an error stream ---------
    {
        my $run = $run_windows->( 'okwarn', $jobs{okwarn} );
        is( $run->{exit_code}, 0,
            'output with an error stream: the run records exit 0' );
        is( $store->get_indicator('warn.status')->{icon}, '7 CPU',
            'output with an error stream: the rendered icon materializes from the output' );
        is( $store->get_indicator('warn.status')->{status}, 'ok',
            'output with an error stream: the indicator record stands ok' );
    }
}

done_testing();

__END__

=head1 NAME

t/1155-issue468-windows-command-masquerade.t - pins for issue 468: a Windows command-mode collector whose command cannot be resolved must fail as itself, not as a template error.

=head1 PURPOSE

Pins the Windows collector run path against the masquerade in
which an unresolvable command exits 0 silently and the indicator
materialize step converts the run into a 255 template failure.

=head1 WHY IT EXISTS

Builds 869, 874 and 878 each stopped on the Windows leg at
t/1075 tests 7-9 in this shape, and the build 912 probe recorded
the masquerading stderr whole: PowerShell's
CommandNotFoundException stream for the fixture's printf
command, followed by the materialize line about requiring
collector stdout JSON. The defect is deterministic on the
Windows path, so it is pinned end to end rather than left to
neighbour files to keep finding.

=head1 WHEN TO USE

Run when changing CommandRunner's Windows command construction
or await path, or CollectorRunner's run_once indicator
materialize step.

=head1 HOW TO USE

 prove -l -b t/1155-issue468-windows-command-masquerade.t

The file skips on real Windows, where the fake powershell (a
Perl script) cannot run; there t/1075 is the judge.

=head1 WHAT USES IT

The issue 468 branch proof runs it as part of the standard set;
t/15-release-metadata.t judges its documentation.

=head1 EXAMPLES

The notfound case stages the t/1075 cpu job under the doubled
Windows seams with the fake in notfound mode and asserts the
recorded failure is the command's own: a non-zero exit, the
command-not-found text in the run record, and no template
complaint anywhere in it.

=cut
