# Issue 781 pins: bound icacls reads, PowerShell ACL updates, and whoami spawns.
#
# Mapped on master faa010c41a19, not done in any part: the
# icacls read (Platform.pm _windows_icacls_aces), the icacls
# set (windows_acl_set_owner_only) and the whoami fallback
# (_windows_current_user) are synchronous _capture(system)
# calls with no deadline, the read paid per path in every
# ensure_dir chain, output swallowed so a dead UNC share is
# a silent hang with no path named. The degrading wrappers
# in PathRegistry catch a failure, never a hang.
#
# Scope holds exactly as ticketed: those three seats only.
# Taskkill and stop bounds are issue 618 and are not touched
# or staged here; the CIM, Move-Item, netstat and git seats
# named in the ticket are out of scope and unpinned.
#
# The contract these pins name, because a deadline nobody
# can stage is a deadline nobody can prove:
#
# - One shared timeout, the package variable
#   $Developer::Dashboard::Platform::WINDOWS_ACL_TIMEOUT_MS,
#   defaulting between 1000 and 10000 milliseconds (short
#   enough that a serial chain on a dead share is a delay,
#   long enough for a healthy icacls), localizable so a test
#   can state the timeout it judges. The diagnostic names
#   that value in milliseconds.
# - The argv seam
#   $Developer::Dashboard::Platform::WINDOWS_ACL_COMMAND, a
#   code reference mapping the seat's argv to the argv
#   actually spawned, identity by default, in the standing
#   $SYSTEM_LAUNCHER / $OS_NAME pattern. It exists because a
#   PATH fake cannot shadow System32 icacls.exe under
#   CreateProcess search order, so without it the Windows
#   leg could never stage an unanswering icacls at all. It
#   is a package variable, never an environment road: no
#   environment value may choose the ACL executable.
# - The bound applies wherever a seat is invoked, not only
#   behind is_real_windows: the seats are called directly
#   below on every leg, and a helper that bounds only on
#   Windows leaves these cells hanging on POSIX. Alarm may
#   guard the POSIX road; it must not be the Windows guard,
#   where it cannot interrupt system() (the CommandRunner
#   comment). That mechanism split is the hostile read's
#   to verify in code; these pins judge the outcome.
# - On timeout the read answers undef, exactly an icacls
#   failure, so no path is verified owner-only on a read
#   that never answered; the set keeps its fail-closed
#   death; whoami answers no user. Each diagnostic names
#   the path concerned, the spawn and the timeout. The
#   spawned subtree is terminated, nothing left behind.
# - The happy path is unchanged and silent: same ACL parse,
#   verified PowerShell update, same whoami identity, no new output.
#
# Every seat call runs in its own driver child under
# Local::BoundedCommand, so on master a hanging seat reds
# its own cells at the harness bound instead of hanging
# the file, and a crash reds cells, never the plan. The
# driver sets BOTH seams - $SYSTEM_LAUNCHER, which master
# calls, and $WINDOWS_ACL_COMMAND, which the bounded
# helper calls - to the same fake, so the fake really is
# the spawn on master and on the fix alike, testified by
# the marker it writes before it hangs. Public
# windows_acl_is_owner_only is real-Windows gated, so its
# cells skip by name off Windows; a skip is never a pass.

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Capture::Tiny qw(capture);
use Test::More;
use Time::HiRes ();

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/lib";

use Developer::Dashboard::Platform ();
use Local::BoundedCommand qw(run_bounded);

my $native_system_root = $ENV{SystemRoot};
local $ENV{SystemRoot} = 'C:\\Windows';
is( Developer::Dashboard::Platform::_windows_system32_whoami(),
    'C:\\Windows\\System32\\whoami.exe',
    'the whoami fallback resolves the operating-system executable absolutely' );
my $whoami_without_system_root;
{
    local $ENV{SystemRoot};
    $whoami_without_system_root = eval {
        Developer::Dashboard::Platform::_windows_system32_whoami();
        1;
    };
}
ok( !$whoami_without_system_root && $@ =~ /Missing Windows SystemRoot for whoami/,
    'the whoami fallback fails closed when SystemRoot is missing' );

my $work = tempdir( CLEANUP => 1 );
# Windows constructed, not guessed (June attack, 20 Dec):
# the staged timeout is 5000ms so a Perl fake's spawn on a
# loaded leg is a small fraction of it - happy cells get the
# whole 5s, hang markers and the second Perl grandchild
# testify inside it, and the slow-answering control sleeps
# half of it (2.5s) leaving 2.5s for spawn. A hang must
# return no earlier than the timeout (0.25s clock slack)
# and no later than timeout plus a named 2.5s termination
# grace for killing and reaping the subtree on a loaded
# leg, so deadline/10 and a substantially over-long bound
# both red.
my $TIMEOUT_MS = 5000;
my $TIMEOUT    = $TIMEOUT_MS / 1000;
my $GRACE      = 2.5;
my $SLOW       = $TIMEOUT / 2;

sub write_file {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text;
    close $fh or die "close $path: $!";
    return $path;
}

sub slurp {
    my ($path) = @_;
    return '' if !-f $path;
    open my $fh, '<:raw', $path or return '';
    my $text = do { local $/; <$fh> };
    close $fh;
    return defined $text ? $text : '';
}

# Harness files (marker, result, err, grandchild) are raw:
# proof 1557 Windows tests 3/10 were text-mode Perl turning
# the DRIVER's and marker's LF into CRLF, not product
# capture. Raw makes harness LF exact on every leg, never a
# loose optional-CR regex. Product capture is byte-exact by
# design (_capture raw handles, _slurp_raw_file) and is
# judged directly below with explicit CRLF/LF/CR bytes;
# the parser's standing split handles real icacls CRLF.
# The fake icacls/whoami. First argument is the seat's own
# command name, the rest its real argv. It testifies in the
# marker before doing anything else, so a cell can never
# green on a spawn that did not run.
my $fake = write_file(
    File::Spec->catfile( $work, 'fake-acl-command.pl' ),
    <<'FAKE'
use strict;
use warnings;
use Encode qw(encode decode FB_CROAK);

# code_page_encoding($api_name)
# Resolves an ANSI or OEM Windows code-page API to an Encode name. Input: the
# kernel32 query name. Output: a supported Encode name, or a clear error.
sub code_page_encoding {
    my ($api_name) = @_;
    return 'UTF-8' if $^O ne 'MSWin32';
    require Win32::API;
    my $api = Win32::API->new( 'kernel32', $api_name, '', 'N' )
      or die "Unable to resolve $api_name for fake ACL output\n";
    my $code_page = $api->Call();
    die "$api_name returned an unreadable code page for fake ACL output\n"
      if !defined $code_page || $code_page !~ /\A\d+\z/ || $code_page < 1;
    return 'UTF-8' if $code_page == 65001;
    my $name = "cp$code_page";
    die "$api_name code page $code_page has no Encode mapping for fake ACL output\n"
      if !Encode::find_encoding($name);
    return $name;
}

my $ansi_encoding = code_page_encoding('GetACP');
my $oem_encoding = code_page_encoding('GetOEMCP');
# output_oem($text)
# Writes fake command output as redirected console bytes. Input: Unicode text.
# Output: encoded bytes on stdout using the active OEM code page.
sub output_oem {
    my ($text) = @_;
    binmode STDOUT;
    print encode( $oem_encoding, $text, FB_CROAK );
}

my ( $command, @argv ) = @ARGV;
my $mode = $ENV{DD781_MODE} || 'ok';
if ( my $marker = $ENV{DD781_MARKER} ) {
    open my $fh, '>>:raw', $marker or die $!;
    print {$fh} join( "\t", $$, $command, @argv ) . "\n";
    close $fh;
}
if ( $mode eq 'hang' || $mode eq 'hang_tree' ) {
    if ( $mode eq 'hang_tree' ) {
        my $sleeper = $ENV{DD781_SLEEPER};
        if ( $^O eq 'MSWin32' ) { system 1, $^X, $sleeper; }
        else {
            my $pid = open my $pipe, '-|', $^X, $sleeper;
            die "sleeper: $!" if !$pid;
        }
        # Wait until the grandchild has testified, so the
        # tree really stands when the deadline fires.
        for ( 1 .. 100 ) {
            last if -f $ENV{DD781_GRANDCHILD} && -s $ENV{DD781_GRANDCHILD};
            select undef, undef, undef, 0.05;
        }
    }
    sleep 45;
    exit 0;
}
if ( $mode eq 'slow' ) { select undef, undef, undef, $ENV{DD781_SLOW} || 0 }
if ( $mode eq 'bytes' ) {
    binmode STDOUT; binmode STDERR;
    print "781\r\nLF\nCR\rend";
    print STDERR "err\r\nonly\n";
    exit 0;
}
if ( $mode eq 'crlf' ) {
    my ($path) = @argv;
    my $path_text = decode( $ansi_encoding, $path, FB_CROAK );
    output_oem("$path_text DOM\\user:(OI)(CI)(F)\r\nSuccessfully processed 1 files\r\n");
    exit 0;
}
if ( $command =~ /(?:\A|[\\\/])whoami\.exe\z/i ) {
    output_oem("dom\\user\n");
    exit 0;
}
if ( $command =~ /(?:\A|[\\\/])powershell\.exe\z/i ) {
    if ( $mode eq 'fail' ) {
        print STDERR "powershell781 refused\n";
        exit 3;
    }
    print "owner-only ACL applied\n";
    exit 0;
}
if ( $mode eq 'fail' ) {
    print STDERR "icacls781 refused\n";
    exit 3;
}
my ( $path, @acl_args ) = @argv;
if (@acl_args) {
    print STDERR "icacls781 refuses unexpected setter arguments\n";
    exit 87;
}
my $path_text = decode( $ansi_encoding, $path, FB_CROAK );
my $output = "$path_text DOM\\user:(OI)(CI)(F)\n";
$output .= "    DOM\\other:(F)\n" if $mode eq 'other';
$output .= "Successfully processed 1 files; Failed processing 0 files\n";
output_oem($output);
exit 0;
FAKE
);

my $sleeper = write_file(
    File::Spec->catfile( $work, 'sleeper781.pl' ),
    <<'SLEEPER'
use strict;
use warnings;
open my $fh, '>:raw', $ENV{DD781_GRANDCHILD} or die $!;
print {$fh} "$$\n";
close $fh;
sleep 45;
SLEEPER
);

# The driver: one seat call (or the serial chain), both
# seams on the fake, stderr to its own file so a warning
# diagnostic is read exactly as a user would see it, the
# verdict and the elapsed seconds to the result file.
my $driver = write_file(
    File::Spec->catfile( $work, 'driver781.pl' ),
    <<'DRIVER'
use strict;
use warnings;
use Time::HiRes ();
my ( $seat, @paths ) = @ARGV;
delete $ENV{DD_TEST_MODE};
open STDERR, '>:raw', $ENV{DD781_ERR} or die $!;
require Developer::Dashboard::Platform;
if ( $^O ne 'MSWin32' ) {
    no warnings 'redefine';
    *Developer::Dashboard::Platform::_windows_native_encoding = sub { return 'UTF-8' };
    *Developer::Dashboard::Platform::_windows_oem_encoding = sub { return 'UTF-8' };
}
my $fake = $ENV{DD781_FAKE};
no warnings 'once';
$Developer::Dashboard::Platform::WINDOWS_ACL_TIMEOUT_MS = $ENV{DD781_TIMEOUT_MS};
$Developer::Dashboard::Platform::WINDOWS_ACL_COMMAND    = sub { ( $^X, $fake, @_ ) };
$Developer::Dashboard::Platform::SYSTEM_LAUNCHER        = sub { system { $^X } $^X, $fake, @_ };
use warnings 'once';
if ( $ENV{DD781_NO_USER} ) { delete @ENV{qw(USERNAME USERDOMAIN)} }
else { @ENV{qw(USERNAME USERDOMAIN)} = qw(user DOM) }
my $started = Time::HiRes::time();
my @answers;
my $ok = eval {
    if ( $seat eq 'read' || $seat eq 'chain' ) {
        for my $path (@paths) {
            my $aces = Developer::Dashboard::Platform::_windows_icacls_aces($path);
            push @answers,
              defined $aces
              ? 'aces=' . join( ',', map { "$_->[0]$_->[1]" } @$aces )
              : 'undef';
        }
    }
    elsif ( $seat eq 'public' ) {
        my $verdict = Developer::Dashboard::Platform::windows_acl_is_owner_only( $paths[0] );
        push @answers, defined $verdict ? "verdict=$verdict" : 'undef';
    }
    elsif ( $seat eq 'whoami' ) {
        my $user = Developer::Dashboard::Platform::_windows_current_user();
        push @answers, defined $user ? "user=$user" : 'undef';
    }
    elsif ( $seat eq 'set' ) {
        push @answers, 'set=' . Developer::Dashboard::Platform::windows_acl_set_owner_only( $paths[0] );
    }
    else { die "unknown seat $seat\n" }
    1;
};
my $error   = $ok ? '' : $@;
my $elapsed = Time::HiRes::time() - $started;
open my $fh, '>:raw', $ENV{DD781_RESULT} or die $!;
printf {$fh} "elapsed=%.3f\n", $elapsed;
print {$fh} "answer=$_\n" for @answers;
print {$fh} "error=$error" if $error ne '';
close $fh;
DRIVER
);

my $cell = 0;
sub drive {
    my (%args) = @_;
    $cell++;
    my $dir = File::Spec->catdir( $work, "cell$cell" );
    make_path($dir);
    my %file = map { $_ => File::Spec->catfile( $dir, $_ ) } qw(marker result err grandchild);
    local %ENV = %ENV;
    $ENV{DD781_MODE}       = $args{mode} || 'ok';
    $ENV{DD781_MARKER}     = $file{marker};
    $ENV{DD781_RESULT}     = $file{result};
    $ENV{DD781_ERR}        = $file{err};
    $ENV{DD781_GRANDCHILD} = $file{grandchild};
    $ENV{DD781_FAKE}       = $fake;
    $ENV{DD781_SLEEPER}    = $sleeper;
    $ENV{DD781_TIMEOUT_MS} = $TIMEOUT_MS;
    $ENV{DD781_SLOW}       = $SLOW;
    $ENV{DD781_NO_USER}    = $args{no_user} ? 1 : 0;
    my $run = run_bounded(
        command => [ $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
            $driver, $args{seat}, @{ $args{paths} } ],
        seconds => $args{bound} || 15,
        label   => "781 $args{seat}",
    );
    my $result = slurp( $file{result} );
    my ($elapsed) = $result =~ /^elapsed=([0-9.]+)/m;
    return {
        %file,
        harness_timed_out => $run->{timed_out} ? 1 : 0,
        result            => $result,
        err_text          => slurp( $file{err} ),
        marker_text       => slurp( $file{marker} ),
        elapsed           => defined $elapsed ? $elapsed + 0 : undef,
    };
}

sub diag_run {
    my ($run) = @_;
    return "harness_timed_out=$run->{harness_timed_out} elapsed="
      . ( defined $run->{elapsed} ? $run->{elapsed} : 'none' )
      . " result=[$run->{result}] err=[$run->{err_text}] marker=[$run->{marker_text}]";
}

# A diagnostic names the path, the spawn, the timeout value
# and that it was a timeout - all in ONE diagnostic line, in
# the warning or the death wherever the seat's own road puts
# it. The result file's elapsed and answer lines are never
# diagnostic text: an elapsed line must never supply the value,
# and a path in one line with the timeout in another is not
# a named diagnostic. The whoami road is no exception: the
# set road plumbs the path concerned into its diagnostic.
sub names_timeout {
    my ( $run, $path, $spawn ) = @_;
    my @lines = (
        split( /\n/, $run->{err_text} ),
        grep { !/\A(?:elapsed|answer)=/ } split( /\n/, $run->{result} ),
    );
    return scalar grep {
        index( $_, $path ) >= 0
          && /\b\Q$spawn\E\b/
          && /\b\Q$TIMEOUT_MS\E\b/
          && /timed?[ -]?out|timeout|deadline/i
    } @lines;
}

# $count unanswering spawns returned at the named timeout:
# not before it, not beyond it plus the termination grace.
sub at_timeout {
    my ( $run, $count ) = @_;
    $count ||= 1;
    return !$run->{harness_timed_out}
      && defined $run->{elapsed}
      && $run->{elapsed} >= $count * ( $TIMEOUT - 0.25 )
      && $run->{elapsed} <= $count * ( $TIMEOUT + $GRACE );
}

my $dir = File::Spec->catdir( $work, 'secured' );
make_path($dir);
my $file = write_file( File::Spec->catfile( $work, 'secured.txt' ), "x\n" );

# --- The named timeout itself ---
{
    require Developer::Dashboard::Platform;
    no warnings 'once';
    my $default = $Developer::Dashboard::Platform::WINDOWS_ACL_TIMEOUT_MS;
    ok( defined $default && $default =~ /\A\d+\z/ && $default >= 1000 && $default <= 10000,
        'one named ACL timeout stands, 1000 to 10000 milliseconds by default' )
      or diag 'WINDOWS_ACL_TIMEOUT_MS=' . ( defined $default ? $default : 'undef' );
    my $seam = $Developer::Dashboard::Platform::WINDOWS_ACL_COMMAND;
    ok( ref $seam eq 'CODE' && join( "\t", $seam->( 'icacls', $dir ) ) eq "icacls\t$dir",
        'the ACL argv seam stands and is the identity by default' );
    use warnings 'once';
}

# --- Happy path, unchanged and silent (controls) ---
{
    my $run = drive( seat => 'read', paths => [$dir], mode => 'ok' );
    like( $run->{result}, qr/answer=aces=DOM\\user\(OI\)\(CI\)\(F\)\n/,
        'control: an owner-only read parses exactly the one ACE' ) or diag diag_run($run);
    is( $run->{err_text}, '', 'control: the happy read adds no output' );
}
{
    my $run = drive( seat => 'read', paths => [$dir], mode => 'other' );
    like( $run->{result}, qr/DOM\\user\(OI\)\(CI\)\(F\),DOM\\other\(F\)/,
        'control: a non-owner-only read still shows the other identity whole' ) or diag diag_run($run);
}
{
    my $run = drive( seat => 'read', paths => [$dir], mode => 'fail' );
    like( $run->{result}, qr/answer=undef/, 'control: an icacls failure is undef, the road a timeout must degrade by' )
      or diag diag_run($run);
}
{
    my $run = drive( seat => 'whoami', paths => [$dir], mode => 'ok', no_user => 1 );
    like( $run->{result}, qr/answer=user=dom\\user/, 'control: the whoami fallback still answers the identity' )
      or diag diag_run($run);
    like( $run->{marker_text}, qr/\t\Q$ENV{SystemRoot}\E\\System32\\whoami\.exe(?:\t|\n)/,
        'the whoami fallback spawns the absolute System32 executable' ) or diag diag_run($run);
    is( $run->{err_text}, '', 'control: the happy whoami adds no output' );
}
{
    my $run = drive( seat => 'set', paths => [$dir], mode => 'ok' );
    like( $run->{result}, qr/answer=set=\Q$dir\E/, 'control: the set succeeds and answers the path' )
      or diag diag_run($run);
    like( $run->{marker_text}, qr/\t\Q$ENV{SystemRoot}\E\\System32\\WindowsPowerShell\\v1\.0\\powershell\.exe\t-NoLogo\t-NoProfile\t-NonInteractive\t-EncodedCommand\t[A-Za-z0-9+\/=]+\n/,
        'control: owner-only grant uses one bounded noninteractive PowerShell operation' ) or diag diag_run($run);
    is( $run->{err_text}, '', 'control: the happy set adds no output' );
}
{
    my $run = drive( seat => 'set', paths => [$file], mode => 'fail' );
    like( $run->{result}, qr/error=.*\Q$file\E/s, 'control: a set failure still dies naming the path' )
      or diag diag_run($run);
}

# --- Slow but answering: half the timeout must succeed ---
{
    my $run = drive( seat => 'read', paths => [$dir], mode => 'slow' );
    like( $run->{result}, qr/answer=aces=DOM\\user\(OI\)\(CI\)\(F\)\n/,
        'control: an icacls answering after half the timeout still parses whole' )
      or diag diag_run($run);
    ok( defined $run->{elapsed} && $run->{elapsed} >= $SLOW - 0.1 && $run->{err_text} eq '',
        'control: the slow answer really took its half timeout and stayed silent' )
      or diag diag_run($run);
}

# --- Byte-exact capture and real CRLF icacls shape ---
{
    my $run = drive( seat => 'read', paths => [$dir], mode => 'crlf' );
    like( $run->{result}, qr/answer=aces=DOM\\user\(OI\)\(CI\)\(F\)\n/,
        'explicit CRLF icacls output parses exactly the one ACE on every leg' ) or diag diag_run($run);
}
{
    require Developer::Dashboard::Platform;
    local $ENV{DD781_MODE} = 'bytes';
    local $ENV{DD781_MARKER}; delete $ENV{DD781_MARKER};
    no warnings 'once';
    local $Developer::Dashboard::Platform::WINDOWS_ACL_COMMAND = sub { ( $^X, $fake, @_ ) };
    # Generous, like the t/1011 parse blocks: this cell judges
    # bytes, not the bound (the driver cells judge the bound at
    # the staged 5000ms), and the 3000ms product default could
    # false-red a correct capture on a loaded Windows spawn.
    local $Developer::Dashboard::Platform::WINDOWS_ACL_TIMEOUT_MS = 30000;
    use warnings 'once';
    my ( $out, $err, $rc, $timed_out ) =
      Developer::Dashboard::Platform::_bounded_acl_capture( 'icacls', $dir );
    is( $out, "781\r\nLF\nCR\rend",
        'capture is byte-exact: CRLF, LF and bare CR preserved, none stripped or doubled' );
    is( $err, "err\r\nonly\n", 'stderr capture is byte-exact too' );
    ok( $rc == 0 && !$timed_out, 'premise: byte-exact spawn succeeded inside the bound' );
}

# --- The read that never answers ---
{
    my $run = drive( seat => 'read', paths => [$dir], mode => 'hang' );
    ok( $run->{marker_text} =~ /icacls(?:\.exe)?\t\Q$dir\E/, 'premise: the unanswering icacls really was spawned' )
      or diag diag_run($run);
    ok( at_timeout($run),
        'an unanswering icacls read returns at the named timeout, not the redirector' )
      or diag diag_run($run);
    like( $run->{result}, qr/answer=undef/,
        'a timed-out read is undef: never verified owner-only on a read that never answered' )
      or diag diag_run($run);
    ok( names_timeout( $run, $dir, 'icacls' ),
        'the read timeout diagnostic names the path, icacls and the timeout' )
      or diag diag_run($run);
}

# --- The set that never answers ---
{
    my $run = drive( seat => 'set', paths => [$dir], mode => 'hang' );
    ok( $run->{marker_text} =~ /powershell\.exe\t-NoLogo\t-NoProfile\t-NonInteractive\t-EncodedCommand\t[A-Za-z0-9+\/=]+/i,
        'premise: the unanswering PowerShell ACL command really was spawned' )
      or diag diag_run($run);
    ok( at_timeout($run),
        'an unanswering PowerShell ACL update stops at the named timeout' )
      or diag diag_run($run);
    like( $run->{result}, qr/error=/, 'a timed-out set keeps the fail-closed death, never a silent success' )
      or diag diag_run($run);
    ok( names_timeout( $run, $dir, 'PowerShell' ),
        'the set timeout diagnostic names the path, PowerShell and the timeout' )
      or diag diag_run($run);
}

# --- The whoami fallback that never answers, on the set road
# so the path concerned is a real one ---
{
    my $run = drive( seat => 'set', paths => [$dir], mode => 'hang', no_user => 1 );
    ok( $run->{marker_text} =~ /\t(?:[^\r\n]*[\\\/])?whoami\.exe(?:\t|\r?\n)/i, 'premise: the unanswering whoami really was spawned' )
      or diag diag_run($run);
    ok( at_timeout($run),
        'an unanswering whoami stops at the named timeout' )
      or diag diag_run($run);
    like( $run->{result}, qr/error=/, 'no user on a whoami timeout: the set refuses, never invents an identity' )
      or diag diag_run($run);
    ok( names_timeout( $run, $dir, 'whoami' ),
        'the whoami timeout diagnostic names the path concerned, whoami and the timeout' )
      or diag diag_run($run);
}

# --- Nothing left behind: the spawned subtree ---
{
    my $run = drive( seat => 'read', paths => [$dir], mode => 'hang_tree' );
    my ($fake_pid)  = $run->{marker_text} =~ /\A(\d+)\t/;
    my ($grand_pid) = slurp( $run->{grandchild} ) =~ /(\d+)/;
    ok( $fake_pid && $grand_pid, 'premise: the unanswering spawn and its grandchild both testified' )
      or diag diag_run($run);
    my $alive = sub {
        my ($pid) = @_;
        return 0 if !$pid || !kill( 0, $pid );
        # A zombie is terminated, only unreaped: a container
        # PID 1 that never waits keeps the slot for ever, and
        # kill 0 alone would call that a survivor.
        my $stat = slurp("/proc/$pid/stat");
        return 0 if $stat =~ /\) Z /;
        if ( $stat eq '' && $^O ne 'MSWin32' ) {
            # macOS has no /proc: ps state Z is the same zombie.
            if ( open my $ps, '-|', 'ps', '-o', 'stat=', '-p', $pid ) {
                my $state = <$ps>;
                close $ps;
                return 0 if defined $state && $state =~ /\A\s*Z/;
            }
        }
        return 1;
    };
    my $deadline = Time::HiRes::time() + 5;
    Time::HiRes::sleep(0.1)
      while ( $alive->($fake_pid) || $alive->($grand_pid) ) && Time::HiRes::time() < $deadline;
    ok( at_timeout($run) && !$alive->($fake_pid) && !$alive->($grand_pid),
        'the spawned subtree is terminated on expiry: no icacls or grandchild left behind' )
      or diag diag_run($run) . " fake=$fake_pid grandchild=$grand_pid";
}

# --- The serial chain on a dead share ---
{
    my @chain = map { my $d = File::Spec->catdir( $work, "chain$_" ); make_path($d); $d } 1 .. 3;
    my $run = drive( seat => 'chain', paths => \@chain, mode => 'hang', bound => 40 );
    ok( at_timeout( $run, 3 ),
        'three directories against an unanswering icacls finish in bounded time' )
      or diag diag_run($run);
    is( scalar( () = $run->{result} =~ /answer=undef/g ), 3,
        'every chain path degrades undef, none verified' )
      or diag diag_run($run);
    ok( !( grep { !names_timeout( $run, $_, 'icacls' ) } @chain ),
        'each timed-out chain path is named in its diagnostic' )
      or diag diag_run($run);
}

# --- Spawn failure and the caller's $? (Q round, t/159) ---
{
    require Developer::Dashboard::Platform;
    no warnings 'once';
    local $Developer::Dashboard::Platform::WINDOWS_ACL_COMMAND =
      sub { ( File::Spec->catfile( $work, 'no-such-781-command' ), @_ ) };
    # Same census as the byte-exact cell: spawn failure and $?
    # are judged here, not the bound, so no 3000ms default.
    local $Developer::Dashboard::Platform::WINDOWS_ACL_TIMEOUT_MS = 30000;
    use warnings 'once';
    $? = 12345;
    my ( $out, $err, $rc, $timed_out ) =
      Developer::Dashboard::Platform::_bounded_acl_capture( 'icacls', $dir );
    my $after = $?;
    ok( defined $rc && $rc == -1 && !$timed_out && $err ne '',
        'a spawn that cannot start answers defined raw -1 with the reason, never undef' )
      or diag 'rc=' . ( defined $rc ? $rc : 'undef' ) . " err=[$err]";
    is( $after, 12345,
        'the bounded capture never leaves the caller $? mutated' );
}

# --- The public road, real Windows only ---
SKIP: {
    skip 'windows_acl_is_owner_only is real-Windows gated; this leg does not judge it', 3
      if $^O ne 'MSWin32';
    my $owner = drive( seat => 'public', paths => [$dir], mode => 'ok' );
    like( $owner->{result}, qr/answer=verdict=1/, 'Windows: an owner-only path verifies exactly as before' )
      or diag diag_run($owner);
    my $other = drive( seat => 'public', paths => [$dir], mode => 'other' );
    like( $other->{result}, qr/answer=verdict=0/, 'Windows: a non-owner-only path still fails the check' )
      or diag diag_run($other);
    my $hung = drive( seat => 'public', paths => [$dir], mode => 'hang' );
    ok( at_timeout($hung) && $hung->{result} =~ /answer=undef/
          && names_timeout( $hung, $dir, 'icacls' ),
        'Windows: a timed-out public check is undef with the path named, never verified' )
      or diag diag_run($hung);
}

SKIP: {
    skip 'native owner-only ACL validation runs on Windows CI', 4 if $^O ne 'MSWin32';
    local $ENV{SystemRoot} = $native_system_root;
    local $ENV{DD_TEST_MODE};
    my $icacls = Developer::Dashboard::Platform::_windows_system32_icacls();
    my ( $help, $help_error, $help_exit ) = capture {
        system {$icacls} $icacls, '/?';
    };
    diag "native icacls help (exit $help_exit):\n$help$help_error";
    my $native_dir = File::Spec->catdir( $work, 'native-owner-only-dir' );
    make_path($native_dir);
    my $native_file = write_file( File::Spec->catfile( $work, 'native-owner-only-file.txt' ), "acl check\n" );

    my $file_set = eval {
        Developer::Dashboard::Platform::windows_acl_set_owner_only($native_file);
        1;
    };
    my $file_set_error = $@;
    ok( $file_set, 'the bounded PowerShell operation sets an owner-only file DACL' ) or diag $file_set_error;
    my ( $file_owner_only, $file_reason ) = Developer::Dashboard::Platform::windows_acl_is_owner_only($native_file);
    is( $file_owner_only, 1, 'the native file DACL is owner-only after the combined operation' )
      or diag $file_reason // 'the native file DACL was not proven owner-only';

    my $dir_set = eval {
        Developer::Dashboard::Platform::windows_acl_set_owner_only($native_dir);
        1;
    };
    my $dir_set_error = $@;
    ok( $dir_set, 'the bounded PowerShell operation sets an owner-only directory DACL' ) or diag $dir_set_error;
    my ( $dir_owner_only, $dir_reason ) = Developer::Dashboard::Platform::windows_acl_is_owner_only($native_dir);
    is( $dir_owner_only, 1, 'the native directory DACL is owner-only after the combined operation' )
      or diag $dir_reason // 'the native directory DACL was not proven owner-only';
}

done_testing();

__END__

=head1 NAME

t/1283-issue781-icacls-timeout.t - icacls and whoami spawns are bounded

=head1 PURPOSE

Pins issue 781 on master faa010c41a19: the icacls read, the
PowerShell ACL update and the whoami fallback in Platform.pm each stop
at one named timeout when the spawn never answers, the
diagnostic names the path, the spawn and the timeout, a
timed-out read degrades undef exactly as an icacls failure
and never verifies a path owner-only, the PowerShell setter keeps
its fail-closed death, the spawned subtree is terminated, a
serial chain of three directories finishes bounded with
each path named, and the happy path parses, grants and
identifies exactly as before with no new output. The named
timeout and argv seam contract, and why a PATH fake cannot
stage this on Windows, stand in the file header. Taskkill
and stop bounds stay with issue 618; the CIM, Move-Item,
netstat and git seats are out of scope.

=head1 WHY IT EXISTS

The ACL reader runs first for every directory in every ensure_dir
chain and every secured file, synchronously and unbounded,
so a home on a dead UNC share was a silent hang per path
with nothing named and Ctrl-C the only way out. The ACL
setter and identity fallback had the same unbounded process
risk. The timeout now bounds all three spawns, while failed
ACL reads degrade to unverifiable and failed setters remain
fatal.

=head1 WHEN TO USE

Run it when changing the Windows ACL seats in Platform.pm,
the bounded spawn helper behind them, the timeout, or the
degrading securing wrappers in PathRegistry.

=head1 HOW TO USE

Run it with prove from the checkout root, built first, as in
the examples. Each seat call runs in its own bounded driver
child against a fake command that testifies before it hangs,
so no share, server or network is needed and a hanging seat
reds its cells instead of the file. The public
windows_acl_is_owner_only cells skip by name off real
Windows; a skip is never a pass. The generated driver uses a UTF-8
native-code-page stub so cross-platform ACL seats do not load the
Windows-only C<Win32::API> lookup. The fake decodes native path arguments with
the active ANSI page, then emits both LF and CRLF ACL output shapes with the
OEM page to match redirected Windows tool output.

=head1 WHAT USES IT

The issue 781 pair, the pin attack and hostile read on the
fix, and every later proof leg that runs the ordinary test
list.

=head1 EXAMPLES

  prove -Iblib/lib -Iblib/arch -Ilib t/1283-issue781-icacls-timeout.t
  prove -v -Iblib/lib -Iblib/arch -Ilib t/1283-issue781-icacls-timeout.t

=cut
