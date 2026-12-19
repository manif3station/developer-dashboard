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
# standard install paths, C:\Git\usr\bin among them), the
# PATH shape consulted first; the branch builds on master
# as it stands, and the t/1075 stand-down retirement is
# judged at the proof.
#
# THE DELIVERY, restaged after proof 928 (16 Dec 2026). The
# first implementation handed the spawn (shell, '-c',
# command) - a true exec form on POSIX, but on Windows there
# is no argv exec: spawn_windows_command's system 1, @argv
# joins the list into one command line, and
# _windows_powershell_argv's own header documents that
# Perl's list-form system() does not escape embedded quotes
# in that join, so the child's parser strips them - the
# layer the base64 -EncodedCommand exists to defeat, its
# argv carrying no quotes or spaces. The -c argument is
# nothing but quotes and spaces, and on the Windows leg of
# proof 928 the collector run took the POSIX route and the
# shell exited 2 on the damaged text it received. Henrik's
# approved design therefore carries the command text out of
# band: run_command writes it byte for byte to a temp
# script file (dashboard-posix-command-*.sh, on the
# perl-inline temp file's lifecycle - written before the
# spawn, unlinked once the run returns) and the spawn argv
# becomes (shell, temp_path), so the only thing crossing
# the argv boundary is a path of our own making. These pins
# stage that form: the argv's shape, the script file's
# content as the command exactly as written, the boundary
# (no quote and no fragment of the command anywhere in the
# argv), and the file's unlinking on the run's lifecycle,
# on a failing run as well as a passing one.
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
# at a staged directory; the seam's name and shape were
# confirmed at Ryan's check of the first pin build.
#
# The staging follows the family's standing shape for
# Windows behaviour (t/1011, t/122, t/1155): is_windows is
# doubled to true and spawn_windows_command is doubled to
# launch the staged argv for real, so the genuine await,
# pid file and exit plumbing all run. The resolved programs
# are staged scripts: a fake powershell reproducing build
# 912's recorded not-found behaviour, and a fake POSIX shell
# that execs this leg's real /bin/sh with the argv it was
# handed - a script path argument included - so the command
# in the staged script file genuinely runs and its exit
# code is genuinely its own. One layer this staging cannot
# reproduce is named honestly: on a POSIX leg the doubled
# spawn launches a true list exec, so the Windows
# command-line join that proof 928 failed on does not exist
# here; the pins pin the construction that avoids it (the
# out-of-band file and the quoteless argv), and the Windows
# leg of the proof is that construction's judge. SKIP on
# real Windows: the fakes are Perl scripts, which cmd
# cannot run; on that leg t/1075 itself is the judge.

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

sub _read_file {
    my ($path) = @_;
    open my $fh, '<', $path or return undef;
    local $/;
    my $content = <$fh>;
    close $fh;
    return $content;
}

# The staged shells are perl scripts, which the Windows
# command host cannot run, so the staged body below does
# not stage on a real Windows host at all: the file skips
# whole there. (Issue 501 review hygiene: this guard
# previously sat in a SKIP block declaring a count of 1
# over the body's forty-one tests - inert under
# done_testing, but a wrong number, and a plan trap if
# the file ever took a fixed plan.)
if ( $^O eq 'MSWin32' ) {
    plan skip_all =>
      'the staged shells are perl scripts, which cmd cannot run';
}


my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;

# The fake POSIX shell: it execs the leg's real shell
# with the argv it was handed, so a script file it is
# given runs exactly as a real sh would run it.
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
# else the real code. The spawn double also reads the
# out-of-band script file while it exists - at spawn
# time, before the run's lifecycle unlinks it. Returns
# the run's outputs and a record of the spawn: its argv,
# the script path and the script's content.
my $run_windows = sub {
    my (%opts) = @_;
    my %record;
    my $spawn_double = sub {
        my (@argv) = @_;
        die "staged spawn failure\n" if $opts{spawn_dies};
        $record{argv} = [@argv];
        if ( @argv == 2 && $argv[0] ne 'powershell' ) {
            $record{script_path}    = $argv[1];
            $record{script_content} = _read_file( $argv[1] );
        }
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
            cwd        => $opts{cwd} // $home,
            env        => {},
            timeout_ms => 15000,
          );
    }
    return ( $stdout, $stderr, $exit, \%record );
};

my $path_with_sh = join( ':', $fakebin, '/usr/bin', '/bin' );
my $path_bare    = $emptybin;

# The boundary assertions for one POSIX-route record:
# the argv is the shell and one script path of our own
# making, no element of it carries a quote or any
# fragment of the command, and the file is gone once
# the run has returned.
my $assert_boundary = sub {
    my ( $record, $label ) = @_;
    my $argv = $record->{argv};
    is( scalar @$argv, 2,
        "$label: the spawn argv is the shell and the script path, nothing else" );
    my ($base) = $argv->[1] =~ m{([^/\\]+)\z};
    like( $base // '', qr/\Adashboard-posix-command-.*\.sh\z/,
        "$label: the script path is the run's own temp script file" );
    ok( !scalar( grep { /"/ } @$argv ),
        "$label: no element of the argv carries a quote" );
    ok( !scalar( grep { /printf|cpu|Write-Output/ } @$argv ),
        "$label: no fragment of the command crosses the argv boundary" );
    ok( !-e $record->{script_path},
        "$label: the script file is unlinked once the run returns" );
};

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
    my ( $stdout, $stderr, $exit, $record ) = $run_windows->(
        path      => $path_with_sh,
        locations => [],
        command   => $PRINTF_CMD,
    );
    is( $exit, 0, 'PATH shape: the run records exit 0' );
    is( $stdout, $JSON,
        'PATH shape: a printf command runs as written and its output is the run output' );
    like( $record->{argv}[0], qr{/fakebin/(?:sh|bash)\z},
        'PATH shape: the run resolves through the shell the PATH offers' );
    is( $record->{script_content}, $PRINTF_CMD,
        'PATH shape: the script file carries the command exactly as written' );
    $assert_boundary->( $record, 'PATH shape' );
}

# --- The well-known shape: a shell at a ruled location --
{
    my ( $stdout, $stderr, $exit, $record ) = $run_windows->(
        path      => $path_bare,
        locations => [$gitloc],
        command   => $PRINTF_CMD,
    );
    is( $exit, 0, 'well-known shape: the run records exit 0' );
    is( $stdout, $JSON,
        'well-known shape: with no shell on the PATH, a shell at a ruled location runs the command as written' );
    like( $record->{argv}[0], qr{gitloc[/\\](?:sh|bash)\.exe\z},
        'well-known shape: the run resolves through the shell at the ruled location' );
    is( $record->{script_content}, $PRINTF_CMD,
        'well-known shape: the script file carries the command exactly as written' );
    $assert_boundary->( $record, 'well-known shape' );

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
    my ( $stdout, $stderr, $exit, $record ) = $run_windows->(
        path      => $path_bare,
        locations => [],
        command   => $PRINTF_CMD,
    );
    is_deeply(
        $record->{argv},
        [ Developer::Dashboard::CommandRunner::_windows_powershell_argv(
                $PRINTF_CMD) ],
        'no shell: the argv is today\'s PowerShell construction, byte for byte' );
    is( $stdout, '',
        'no shell: an unresolvable command still produces no output - the honest failure stands' );
    like( $stderr, qr/The term 'printf' is not recognized/,
        'no shell: the run still carries the command\'s own not-found text' );
}

# --- The 468 composition --------------------------------
#
# Issue 468's conversion judges a Windows run that exits
# 0 with no stdout and a CLIXML error stream on stderr as
# a command that never ran, and records 255. That
# inference belongs to the PowerShell route, where the
# shape is the masquerade's fingerprint. On the POSIX
# route the shape proves nothing of the kind: the shell
# ran the command, and a command may carry a CLIXML-shaped
# stream as its own output (a wrapped PowerShell call is
# the standing example) while succeeding silently. The
# conversion must not fire there. (The PowerShell-route
# direction is t/1155's own ground and is not restaged
# here.)
{
    my $clixml_cmd =
      q{printf '%s\n' '#< CLIXML' '<S S="Error">boom</S>' >&2};
    my ( $stdout, $stderr, $exit ) = $run_windows->(
        path      => $path_with_sh,
        locations => [],
        command   => $clixml_cmd,
    );
    is( $exit, 0,
        '468 composition: a POSIX-route run carrying a CLIXML-shaped stream records the success it was' );
    is( $stdout, '',
        '468 composition: the run\'s own empty stdout stands as recorded' );
    like( $stderr, qr/#< CLIXML/,
        '468 composition: the run\'s stderr stands as its own, unconverted' );
}

# --- The PR 501 review pins -----------------------------
#
# Three findings from the PR 501 review round, staged and
# upheld in the pair's investigation (17 Dec 2026), pinned
# here before the implementation moves: a command that is
# not there must not record as a success; the shell the
# resolution selects is the shell that runs, wherever the
# run then goes; and the script file's lifecycle closes
# even when the run raises.

# An undef command: the writer today produces an empty
# script, the shell runs it, and the run of nothing stands
# recorded as exit 0. The pin holds the invariant any
# honest shape satisfies - the run raises, or it records
# a failure; it never records a success.
{
    my ( $exit, $died );
    eval {
        my ( $stdout, $stderr, $code ) = $run_windows->(
            path      => $path_with_sh,
            locations => [],
            command   => undef,
        );
        $exit = $code;
        1;
    } or $died = 1;
    ok( $died || ( defined $exit && $exit != 0 ),
        'undef command: a run with no command never records as a success' );
}

# A relative PATH entry: discovery resolves the entry
# against the cwd it is called from and returns the
# relative path; the run then changes into the job's cwd
# before spawning it, so the relative text resolves a
# second time, against the wrong directory. Staged at its
# sharpest: a namesake planted in the job's cwd, a
# different program that prints a marker - today the
# planted program is what runs. The pin holds the
# absolute-resolution behaviour against exactly that
# staging: the discovered shell runs the command, and the
# argv that crosses the spawn names it absolutely.
{
    my $caller = File::Spec->catdir( $home, 'caller' );
    my $jobcwd = File::Spec->catdir( $home, 'jobcwd' );
    mkdir $caller or die "Unable to mkdir $caller: $!";
    mkdir $jobcwd or die "Unable to mkdir $jobcwd: $!";
    mkdir File::Spec->catdir( $caller, 'relbin' )
      or die "Unable to mkdir caller relbin: $!";
    mkdir File::Spec->catdir( $jobcwd, 'relbin' )
      or die "Unable to mkdir jobcwd relbin: $!";
    _write_file( File::Spec->catfile( $caller, 'relbin', 'sh' ),
        $fake_sh_body );
    chmod 0755, File::Spec->catfile( $caller, 'relbin', 'sh' )
      or die "Unable to chmod the discovered shell: $!";
    _write_file( File::Spec->catfile( $jobcwd, 'relbin', 'sh' ),
        "#!/usr/bin/env perl\nprint \"PLANTED\\n\";\nexit 0;\n" );
    chmod 0755, File::Spec->catfile( $jobcwd, 'relbin', 'sh' )
      or die "Unable to chmod the planted shell: $!";

    my $orig_cwd = File::Spec->rel2abs( File::Spec->curdir() );
    chdir $caller or die "Unable to chdir to $caller: $!";
    my ( $stdout, $stderr, $exit, $record ) = $run_windows->(
        path      => join( ':', 'relbin', $path_with_sh ),
        locations => [],
        command   => $PRINTF_CMD,
        cwd       => $jobcwd,
    );
    chdir $orig_cwd or die "Unable to restore cwd: $!";
    is( $stdout, $JSON,
        'relative PATH: the discovered shell runs the command, not the namesake in the job cwd' );
    is( $exit, 0, 'relative PATH: the run records exit 0' );
    ok( File::Spec->file_name_is_absolute( $record->{argv}[0] ),
        'relative PATH: the spawned shell path is absolute' );
}

# The script file's cleanup on a raise: the spawn dies,
# and today the script file is left behind in TMPDIR -
# the unlink sits only on the normal-return path. The
# pin stages TMPDIR and counts what remains.
{
    my $staged_tmp = File::Spec->catdir( $home, 'tmpstage' );
    mkdir $staged_tmp or die "Unable to mkdir $staged_tmp: $!";
    my $died = 0;
    {
        local $ENV{TMPDIR} = $staged_tmp;
        eval {
            $run_windows->(
                path       => $path_with_sh,
                locations  => [],
                command    => $PRINTF_CMD,
                spawn_dies => 1,
            );
            1;
        } or $died = 1;
    }
    ok( $died, 'cleanup on raise: the staged spawn failure propagates' );
    my @left = glob( File::Spec->catfile( $staged_tmp,
        'dashboard-posix-command-*.sh' ) );
    is( scalar @left, 0,
        'cleanup on raise: no script file is left behind when the run raises' );
}

# --- The recheck round: the runnable candidate ----------
#
# CodeRabbit's recheck on PR 501 (17 Dec 2026): discovery
# can select an extensionless sh file that Windows cannot
# launch. The candidate construction puts the bare name
# first, ahead of every PATHEXT variant, and the first
# regular file wins - so an extensionless text file named
# sh, sitting beside a runnable sh.exe, is what the
# resolution returns, and the locations are never
# consulted. The pin simulates the platform as Windows
# (the candidate semantics follow the simulated name, as
# Platform's own comment records) and holds the
# resolution to the runnable candidate: beside the
# extensionless file, and past it to a ruled location
# when the PATH offers nothing runnable. The staged
# sh.exe here is the harness's fake shell script - what
# is pinned is which candidate is selected, the only
# half of the finding this leg can stage; the launch
# itself is the Windows host's.
{
    my $winbin = File::Spec->catdir( $home, 'winbin' );
    mkdir $winbin or die "Unable to mkdir $winbin: $!";
    _write_file( File::Spec->catfile( $winbin, 'sh' ),
        "a text file, not a program image\n" );
    _write_file( File::Spec->catfile( $winbin, 'sh.exe' ),
        $fake_sh_body );
    chmod 0755, File::Spec->catfile( $winbin, 'sh.exe' )
      or die "Unable to chmod the staged sh.exe: $!";
    my $barebin = File::Spec->catdir( $home, 'barebin' );
    mkdir $barebin or die "Unable to mkdir $barebin: $!";
    _write_file( File::Spec->catfile( $barebin, 'sh' ),
        "a text file, not a program image\n" );

    my ( $beside, $past );
    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        no warnings 'redefine';
        local *Developer::Dashboard::CommandRunner::_windows_posix_shell_locations =
          sub { return () };
        use warnings 'redefine';
        local $ENV{PATH} = $winbin;
        $beside =
          Developer::Dashboard::CommandRunner::_windows_posix_shell();
    }
    is( $beside, File::Spec->catfile( $winbin, 'sh.exe' ),
        'runnable candidate: beside an extensionless sh, the resolution selects the runnable image' );
    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        no warnings 'redefine';
        local *Developer::Dashboard::CommandRunner::_windows_posix_shell_locations =
          sub { return ($gitloc) };
        use warnings 'redefine';
        local $ENV{PATH} = $barebin;
        $past =
          Developer::Dashboard::CommandRunner::_windows_posix_shell();
    }
    like( $past // '', qr{gitloc[/\\](?:sh|bash)\.exe\z},
        'runnable candidate: with nothing runnable on the PATH, the resolution falls through to a ruled location' );

    my ( $stdout, $exit, $record );
    my $died = 0;
    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        eval {
            my ( $o, $e, $x, $r ) = $run_windows->(
                path      => $winbin,
                locations => [],
                command   => $PRINTF_CMD,
            );
            ( $stdout, $exit, $record ) = ( $o, $x, $r );
            1;
        } or $died = 1;
    }
    ok( !$died && defined $exit && $exit == 0 && ( $stdout // '' ) eq $JSON,
        'runnable candidate: the run through the selected image runs the command' );
    like( ( $record && $record->{argv}[0] ) // '', qr{sh\.exe\z},
        'runnable candidate: the spawned shell is the runnable image' );
}

# --- The second recheck round: four pins ----------------
#
# CodeRabbit's second recheck on PR 501 (17 Dec 2026,
# review 6384107172) found four more, all staged true in
# the investigation: the resolver can select the WSL
# launcher, and the POSIX script leaks in three shapes -
# a preparation raise after creation, a stopped run, and
# a failed write unlinking with the handle open. The
# pins below are written against the behaviour as it
# stands; each names the shape it holds.

# The launcher fall-through (the Major): a PATH whose
# only shell image is the WSL launcher's shape - a
# bash.exe standing in a System32-shaped directory -
# must not end discovery. The launcher opens a
# different environment and cannot read the
# Windows-format script path the run delivers, so the
# resolution belongs to the working shell at the ruled
# location behind it.
{
    my $sys32 = File::Spec->catdir( $home, 'System32' );
    mkdir $sys32 or die "Unable to mkdir $sys32: $!";
    _write_file( File::Spec->catfile( $sys32, 'bash.exe' ),
        $fake_sh_body );
    chmod 0755, File::Spec->catfile( $sys32, 'bash.exe' )
      or die "Unable to chmod the staged launcher: $!";
    my $resolved;
    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        no warnings 'redefine';
        local *Developer::Dashboard::CommandRunner::_windows_posix_shell_locations =
          sub { return ($gitloc) };
        use warnings 'redefine';
        local $ENV{PATH} = $sys32;
        $resolved =
          Developer::Dashboard::CommandRunner::_windows_posix_shell();
    }
    is( $resolved, File::Spec->catfile( $gitloc, 'sh.exe' ),
        'launcher fall-through: the WSL launcher on the PATH does not end discovery - the ruled location is reached' );
}

# The launcher is a class, not a directory (Ryan's
# ruling on the hostile read's observation, 17 Dec
# 2026): the 32-bit WSL launcher stands in SysWOW64 on
# the installs that carry it, and a PATH whose only
# shell image is that launcher's shape must fall
# through the same way - discovery belongs to the
# working shell at the ruled location behind it.
{
    my $wow64 = File::Spec->catdir( $home, 'SysWOW64' );
    mkdir $wow64 or die "Unable to mkdir $wow64: $!";
    _write_file( File::Spec->catfile( $wow64, 'bash.exe' ),
        $fake_sh_body );
    chmod 0755, File::Spec->catfile( $wow64, 'bash.exe' )
      or die "Unable to chmod the staged launcher: $!";
    my $resolved;
    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        no warnings 'redefine';
        local *Developer::Dashboard::CommandRunner::_windows_posix_shell_locations =
          sub { return ($gitloc) };
        use warnings 'redefine';
        local $ENV{PATH} = $wow64;
        $resolved =
          Developer::Dashboard::CommandRunner::_windows_posix_shell();
    }
    is( $resolved, File::Spec->catfile( $gitloc, 'sh.exe' ),
        'launcher fall-through: the SysWOW64 launcher on the PATH does not end discovery either - the ruled location is reached' );
}

# Quoted PATH entries (CodeRabbit 4959513203, 17 Dec
# 2026): a Windows PATH entry may carry its directory in
# double quotes, and File::Spec::Win32::path - the list
# Platform::command_in_path walks - removes those quotes
# before any directory is probed. This resolver splits
# PATH itself, so it owes the same normalization, and it
# owes it before the launcher exclusions: a quoted
# ordinary directory must yield its shell with PATH
# precedence intact, while quoted System32 and SysWOW64
# directories must still be recognised as the launcher
# class and passed over for the ruled location behind
# them. Each case stages one entry, so the host's own
# PATH separator is not part of the shape.
{
    my $quoted_root = File::Spec->catdir( $home, 'quoted-path' );
    mkdir $quoted_root or die "Unable to mkdir $quoted_root: $!";
    my $quoted_bin = File::Spec->catdir( $quoted_root, 'bin' );
    my $quoted_sys = File::Spec->catdir( $quoted_root, 'System32' );
    my $quoted_wow = File::Spec->catdir( $quoted_root, 'SysWOW64' );
    for my $dir ( $quoted_bin, $quoted_sys, $quoted_wow ) {
        mkdir $dir or die "Unable to mkdir $dir: $!";
    }
    _write_file( File::Spec->catfile( $quoted_bin, 'sh.exe' ),
        $fake_sh_body );
    _write_file( File::Spec->catfile( $quoted_sys, 'bash.exe' ),
        $fake_sh_body );
    _write_file( File::Spec->catfile( $quoted_wow, 'bash.exe' ),
        $fake_sh_body );

    my $resolve = sub {
        my ($path) = @_;
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        no warnings 'redefine';
        local *Developer::Dashboard::CommandRunner::_windows_posix_shell_locations =
          sub { return ($gitloc) };
        use warnings 'redefine';
        local $ENV{PATH} = $path;
        return Developer::Dashboard::CommandRunner::_windows_posix_shell();
    };

    is( $resolve->($quoted_bin),
        File::Spec->catfile( $quoted_bin, 'sh.exe' ),
        'quoted PATH premise: the same directory unquoted yields its shell' );
    is( $resolve->(qq{"$quoted_bin"}),
        File::Spec->catfile( $quoted_bin, 'sh.exe' ),
        'quoted PATH: a quoted directory yields its shell ahead of the ruled location' );
    is( $resolve->(qq{"$quoted_sys"}),
        File::Spec->catfile( $gitloc, 'sh.exe' ),
        'quoted PATH: a quoted System32 directory is still the launcher class' );
    is( $resolve->(qq{"$quoted_wow"}),
        File::Spec->catfile( $gitloc, 'sh.exe' ),
        'quoted PATH: a quoted SysWOW64 directory is still the launcher class' );

    # The combinations the normalization itself names: the
    # space-bearing directory quotes exist for, a quoted
    # relative entry still owing absolute resolution, and
    # an entry empty once unquoted, which must not become
    # an implicit current directory.
    my $quoted_space_parent =
      File::Spec->catdir( $quoted_root, 'Program Files' );
    my $quoted_space = File::Spec->catdir( $quoted_space_parent, 'bin' );
    mkdir $quoted_space_parent
      or die "Unable to mkdir $quoted_space_parent: $!";
    mkdir $quoted_space or die "Unable to mkdir $quoted_space: $!";
    _write_file( File::Spec->catfile( $quoted_space, 'sh.exe' ),
        $fake_sh_body );
    is( $resolve->(qq{"$quoted_space"}),
        File::Spec->catfile( $quoted_space, 'sh.exe' ),
        'quoted PATH: a quoted space-bearing directory yields its shell' );

    my $quoted_caller = File::Spec->catdir( $quoted_root, 'caller' );
    my $quoted_relbin = File::Spec->catdir( $quoted_caller, 'relbin' );
    mkdir $quoted_caller or die "Unable to mkdir $quoted_caller: $!";
    mkdir $quoted_relbin or die "Unable to mkdir $quoted_relbin: $!";
    _write_file( File::Spec->catfile( $quoted_relbin, 'sh.exe' ),
        $fake_sh_body );
    my $planted = File::Spec->catdir( $quoted_root, 'planted' );
    mkdir $planted or die "Unable to mkdir $planted: $!";
    _write_file( File::Spec->catfile( $planted, 'sh.exe' ),
        $fake_sh_body );

    my $orig_cwd = File::Spec->rel2abs( File::Spec->curdir() );
    chdir $quoted_caller or die "Unable to chdir to $quoted_caller: $!";
    my $relative = $resolve->(q{"relbin"});
    chdir $planted or die "Unable to chdir to $planted: $!";
    my $empty = $resolve->(q{""});
    chdir $orig_cwd or die "Unable to restore cwd: $!";
    ok( defined $relative
          && File::Spec->file_name_is_absolute($relative)
          && $relative =~ m{quoted-path[/\\]caller[/\\]relbin[/\\]sh\.exe\z},
        'quoted PATH: a quoted relative entry resolves to the discovered shell absolutely' );
    is( $empty, File::Spec->catfile( $gitloc, 'sh.exe' ),
        'quoted PATH: an entry empty once unquoted is not the current directory' );
}

# The guarded preparation span (4956428555): the script
# is created ahead of the guarded capture, and a raise
# in the span between - staged here as the chdir to a
# job cwd that does not exist - must take the script
# with it, the error itself still propagating.
{
    my $span_tmp = File::Spec->catdir( $home, 'span-tmp' );
    mkdir $span_tmp or die "Unable to mkdir $span_tmp: $!";
    my ( $died, $error ) = ( 0, '' );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CommandRunner::is_windows = sub { return 1 };
        local *Developer::Dashboard::CommandRunner::spawn_windows_command =
          sub {
            my (@argv) = @_;
            return Developer::Dashboard::GoRoutine::spawn( [@argv], {} );
          };
        local *Developer::Dashboard::CommandRunner::_windows_posix_shell_locations =
          sub { return ($gitloc) };
        use warnings 'redefine';
        local $ENV{TMPDIR} = $span_tmp;
        local $ENV{PATH}   = $fakebin;
        eval {
            Developer::Dashboard::CommandRunner::run_command(
                source     => $PRINTF_CMD,
                cwd        => File::Spec->catdir( $home, 'no-such-dir' ),
                env        => {},
                timeout_ms => 5000,
            );
            1;
        } or do { $died = 1; $error = $@; };
    }
    ok( $died && $error =~ /Unable to chdir/,
        'guarded span: the preparation raise still propagates' );
    my @span_left =
      glob( File::Spec->catfile( $span_tmp, 'dashboard-posix-command-*.sh' ) );
    is( scalar @span_left, 0,
        'guarded span: a raise after creation leaves no script behind' );
}

# The stopped run (4956428560): a run in flight, stopped
# by signal as a collector stop stops it, must not
# leave its script - the stop path takes the run's
# temp files with it, not only the pidfile. Staged in a
# child process, because the stop path leaves the
# process; the child staging is a POSIX-leg
# construction, so the block stands down on a real
# Windows host. Readiness for the stop is the run's
# own published marker - the pidfile holding the
# command's pid, which happens only once the command
# is spawned and therefore after the stop handler is
# installed; the script's existence alone precedes the
# handler and does not establish readiness (finding
# 4956624551 on this pin, corrected behind the round
# it was raised in). The termination is judged on the
# status's signal field - the child was not killed by
# the signal itself - because the handler's dispatch
# timing varies on this leg (mid-wait on some runs, at
# the run's end on others, the exit code varying with
# it), while a death by the signal is exactly the
# unhandled stop the readiness wait excludes.
SKIP: {
    skip 'the stopped-run staging is a POSIX-leg construction', 3
      if $^O eq 'MSWin32';
    my $stop_tmp = File::Spec->catdir( $home, 'stop-tmp' );
    mkdir $stop_tmp or die "Unable to mkdir $stop_tmp: $!";
    my $root = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, '..' ) );
    my $child = File::Spec->catfile( $home, 'stopped-child.pl' );
    _write_file( $child, <<"PERL" );
use strict;
use warnings;
use lib '$root/lib';
use lib '$root/blib/lib';
use lib '$root/blib/arch';
use Developer::Dashboard::CommandRunner ();
use Developer::Dashboard::GoRoutine     ();
open STDOUT, '>', '$home/stopped-child.out' or die \$!;
no warnings 'redefine';
local *Developer::Dashboard::CommandRunner::is_windows = sub { return 1 };
local *Developer::Dashboard::CommandRunner::spawn_windows_command =
  sub { my (\@a) = \@_; return Developer::Dashboard::GoRoutine::spawn( [\@a], {} ) };
local *Developer::Dashboard::CommandRunner::_windows_posix_shell_locations =
  sub { return ('$gitloc') };
use warnings 'redefine';
Developer::Dashboard::CommandRunner::run_command(
    source => 'sleep 5', cwd => '$home', env => {}, timeout_ms => 30000 );
print "run returned (not the stop path)\\n";
PERL
    # The child launches through the suite's spawn route -
    # GoRoutine's spawn, the same route the product's own
    # command spawns take - never a direct Perl fork, which
    # t/246's standing guard forbids across lib and tests
    # (build 947 caught this pin's first staging). The
    # spawn returns the direct child's pid, so the raw
    # wait status below keeps its signal field: the judged
    # ground is the same as the fork staging's.
    my $child_pid = do {
        local $ENV{TMPDIR} = $stop_tmp;
        local $ENV{PATH}   = $fakebin;
        Developer::Dashboard::GoRoutine::spawn( [ $^X, $child ], {} );
    };
    die "Unable to spawn the stopped-run child: $!"
      if !defined $child_pid || $child_pid < 1;
    my $ready = 0;
    for ( 1 .. 200 ) {
        my ($pidfile) =
          grep { !/\.sh\z/ && -s $_ }
          glob( File::Spec->catfile( $stop_tmp, 'dashboard-collector-command-*' ) );
        if ($pidfile) { $ready = 1; last; }
        select( undef, undef, undef, 0.05 );
    }
    ok( $ready,
        'stopped run: the running command has published its pid, so the stop handler is in force (premise)' );
    kill 'TERM', $child_pid;
    waitpid $child_pid, 0;
    ok( ( $? & 127 ) == 0,
        'stopped run: the child was not killed by the signal itself - the stop was handled' );
    my @stop_left =
      glob( File::Spec->catfile( $stop_tmp, 'dashboard-posix-command-*.sh' ) );
    is( scalar @stop_left, 0,
        'stopped run: the stop leaves no script behind' );
}

# The write-failure close (4956428568): when the
# writer's print fails, the partial script's handle is
# closed before the file is unlinked - on Windows an
# open file cannot be unlinked, so the order is the
# whole correction. Staged in a child under a
# file-size limit, with the unlink observed as it
# happens; the observation needs /proc, so the block
# stands down where that is absent.
SKIP: {
    skip 'the write-failure staging needs a POSIX leg with /proc', 3
      if $^O eq 'MSWin32' || !-d '/proc/self/fd';
    my $write_tmp = File::Spec->catdir( $home, 'write-tmp' );
    mkdir $write_tmp or die "Unable to mkdir $write_tmp: $!";
    my $root = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, '..' ) );
    my $child = File::Spec->catfile( $home, 'write-child.pl' );
    _write_file( $child, <<"PERL" );
use strict;
use warnings;
my \$state = 'none';
BEGIN {
    *CORE::GLOBAL::unlink = sub {
        my (\$file) = \@_;
        my \$open = 0;
        if ( opendir my \$dh, '/proc/self/fd' ) {
            while ( my \$fd = readdir \$dh ) {
                next if \$fd !~ /^\\d+\$/;
                my \$target = readlink "/proc/self/fd/\$fd";
                \$open = 1 if defined \$target && \$target eq \$file;
            }
            closedir \$dh;
        }
        \$state = \$open ? 'OPEN' : 'closed';
        return CORE::unlink(\$file);
    };
}
use lib '$root/lib';
use lib '$root/blib/lib';
use lib '$root/blib/arch';
use Developer::Dashboard::CommandRunner ();
my \$died = 0;
eval {
    Developer::Dashboard::CommandRunner::_windows_posix_script_file( 'x' x 100000 );
    1;
} or \$died = 1;
print "died=\$died handle=\$state\\n";
PERL
    # The child reports over a pipe: the file-size limit
    # binds regular files, not the pipe, so the report
    # itself is not subject to the limit that fails the
    # write.
    my $report = '';
    {
        local $ENV{TMPDIR} = $write_tmp;
        if ( open my $pipe, '-|', 'bash', '-c',
            'trap "" XFSZ; ulimit -f 0; exec "$@"', 'bash', $^X, $child )
        {
            $report = do { local $/; <$pipe> } // '';
            close $pipe;
        }
    }
    ok( $report =~ /died=1/,
        'write failure: the failing write still dies in the child (premise)' );
    ok( $report =~ /handle=closed/,
        'write failure: the handle is closed before the unlink' );
    my @write_left =
      glob( File::Spec->catfile( $write_tmp, 'dashboard-posix-command-*.sh' ) );
    is( scalar @write_left, 0,
        'write failure: no partial script is left behind' );
}

# --- The perl-inline composition ------------------------
#
# Two spellings, two fates, corrected in the pair loop
# (16 Dec 2026): the double-quoted spelling is the
# PowerShell route's form, the one the temp-file rewrite
# exists for; through a shell route its inner double
# quotes are the shell's own syntax (dash and bash alike
# consume them, and the printed text loses its quotes),
# so no POSIX run of that spelling can return the quoted
# output. The arrival assertion therefore uses that
# spelling - what the run hands the shell is the
# question, and on the POSIX route that is now the
# script file's content - and the runs-as-written
# assertion uses the POSIX spelling of the same command,
# single-quoted, which is how the POSIX route's commands
# are written.
{
    my ( $stdout, $stderr, $exit, $record ) = $run_windows->(
        path      => $path_with_sh,
        locations => [],
        command   => $PERL_CMD,
    );
    is( $record->{script_content}, $PERL_CMD,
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

    my ( undef, undef, undef, $record_ps ) = $run_windows->(
        path      => $path_bare,
        locations => [],
        command   => $PERL_CMD,
    );
    require MIME::Base64;
    require Encode;
    my $script = Encode::decode( 'UTF-16LE',
        MIME::Base64::decode_base64( $record_ps->{argv}[-1] ) );
    like( $script, qr/dashboard-perl-inline-.*\.pl/,
        'perl-inline: on the PowerShell route the temp-file rewrite still applies, as today' );
}

# --- The total rerouting, and exit honesty --------------
{
    my ( $stdout, $stderr, $exit, $record ) = $run_windows->(
        path      => $path_with_sh,
        locations => [],
        command   => q{Write-Output 'x'},
    );
    like( $record->{argv}[0], qr{/fakebin/(?:sh|bash)\z},
        'total rerouting: on a present machine even a PowerShell-grammar command takes the POSIX shell' );
    is( $record->{script_content}, q{Write-Output 'x'},
        'total rerouting: its text travels in the script file, as every command\'s does' );
    is( $exit, 127,
        'total rerouting: it fails there as a POSIX failure, exit 127' );
    ok( !-e $record->{script_path},
        'total rerouting: the script file is unlinked even on a failing run' );

    my ( undef, undef, $exit3, $record3 ) = $run_windows->(
        path      => $path_with_sh,
        locations => [],
        command   => q{printf 'x'; exit 3},
    );
    is( $exit3, 3,
        'exit honesty: a command\'s own exit code comes back exactly through the POSIX route' );
    is( $record3->{script_content}, q{printf 'x'; exit 3},
        'exit honesty: the script file carries the command exactly as written' );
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

done_testing();

__END__

=head1 NAME

t/1158-issue494-windows-posix-shell.t - pins for the Windows run path resolving command-mode collectors through a POSIX-capable shell where one is present

=head1 PURPOSE

Pin that on Windows a command-mode run resolves through a
POSIX-capable shell where one is present - through the run's
PATH or at the well-known Git-for-Windows locations - and
delivers the command to that shell out of band, written byte
for byte to a temp script file whose path alone crosses the
argv boundary, the file unlinked on the run's lifecycle; that
where none is present the PowerShell construction and its
honest failure stand byte for byte; that the rerouting is
total, a PowerShell-grammar command failing as a POSIX
failure on a present machine; that a perl -e command reaches
a POSIX shell unrewritten while the PowerShell route keeps
its temp-file rewrite; and that the ordinary POSIX path is
untouched.

=head1 WHY IT EXISTS

Issue 468 made an unresolvable POSIX command fail honestly on
Windows, but the machine could already carry Git's shell while
the run path offered PowerShell only. Issue 494 therefore had
to pin presence, precedence and delivery together. Proof 928
showed that command text cannot safely cross the Windows argv
join, and the review rounds then exposed the runnable-image,
WSL launcher, quoted PATH and script-cleanup shapes. This file
keeps those behaviours judged in one place so a later shell
resolution change cannot quietly restore any of them.

=head1 WHEN TO USE

Run it when changing CommandRunner's Windows shell discovery,
the ruled Git-for-Windows locations, out-of-band command
delivery, temporary script cleanup, signal handling, or the
scoping of the PowerShell construction and CLIXML inference.

=head1 HOW TO USE

 prove -l -b t/1158-issue494-windows-posix-shell.t

The staged shells are Perl scripts, so the file skips whole on
a real Windows host; there t/1075 is the live judge. On the
POSIX legs the Windows dispatch, spawn and locations seams are
doubled while the resolution, script lifecycle and run path
under judgement remain the real code.

=head1 WHAT USES IT

The issue 494 branch and release proof sets run it beside
t/1075 and t/1155. t/15-release-metadata.t judges this
documentation, and the standing test suite guards the Windows
run path against regression after the merge.

=head1 EXAMPLES

A quoted, space-bearing PATH directory yields its sh.exe ahead
of a ruled fallback, while quoted System32 and SysWOW64
directories are still passed over as the WSL launcher class.

A stopped run is sent TERM only after the command has published
its pid, and the pin judges both the termination status signal
field and the absence of any temporary POSIX script afterwards.

=cut
