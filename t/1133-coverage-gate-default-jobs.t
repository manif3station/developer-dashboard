# Issue 388 pins: the coverage gate's own prove runs with -j 8 by default.
#
# Michael's standing setting (14 Dec 2026) is that every leg runs its
# prove with -j 8. The Jenkins suite jobs carry the flag, but the
# coverage gate is invoked bare by the cover job, and its jobs default
# stood at 1, so the gate's prove carried no -j at all and the coverage
# suite ran its files serially. These pins hold the gate to a default
# of 8 on both of its prove suites, hold an explicit --jobs to still
# override that default, and hold the help text to name the same
# default the code carries - nothing else about the gate moves: the
# threshold, the file set and the verdict shape are t/148's pins.

use strict;
use warnings;

use Capture::Tiny qw(capture);
use Config ();
use Cwd qw(abs_path);
use Fcntl qw(:flock);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use lib File::Spec->catdir( abs_path('.'), 't', 'lib' );
use Local::CoverageGate ();

my $clean = "File              stmt   bran   cond    sub  total\nTotal            100.0  100.0  100.0  100.0  100.0\n";

# Devel::Cover is an optional development tool, not a declared runtime
# dependency. Without it the gate correctly refuses, so this file's
# subject cannot be measured at all. The guard sits BEFORE any plan is
# declared, in the same shape t/148 carries, so an environmental gap is
# never reported as a defect.
plan skip_all => 'Devel::Cover is not installed, so the coverage gate cannot be exercised'
  if !eval { require Devel::Cover::DB::IO; 1 };

# Purpose: serialise this file against t/148 and t/149, which share the
# gate's fingerprint window over t/ and lib/.
# Input: none. Output: an exclusive flock held for the life of this process.
# The lock file lives in the system temp dir, never under t/ or lib/,
# so creating it cannot itself change the fingerprint.
my $serial_lock_dir = File::Spec->tmpdir();
$serial_lock_dir = '.' if !defined $serial_lock_dir || !-d $serial_lock_dir;
my $serial_lock_path
  = File::Spec->catfile( $serial_lock_dir, 'developer-dashboard-coverage-gate-148-149.lock' );
open my $serial_lock_fh, '>>', $serial_lock_path
  or die "cannot open serial lock $serial_lock_path: $!";
flock $serial_lock_fh, LOCK_EX
  or die "cannot lock $serial_lock_path: $!";

# The scripted stand-in used for both cover and prove, in the shape
# t/148 uses: it logs the arguments it was actually invoked with.
my $STUB_TEMPLATE = <<'PERL';
#!/usr/bin/env perl
use strict;
use warnings;

my $root = '__STUB_ROOT__';
my $name = '__STUB_NAME__';

open my $log, '>>', "$root/invocations.log" or die "stub cannot log: $!";
printf {$log} "%s\t%s\n", $name, join ' ', @ARGV;
close $log or die "stub cannot close its log: $!";

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path or die "stub cannot read $path: $!";
    my $body = do { local $/; <$handle> };
    close $handle or die "stub cannot close $path: $!";
    return $body;
}

if ( $name eq 'prove' ) {
    print "stub prove ran the suite\n";
    my $native_thread_suite = grep { /(?:^|\/)t\/231-goroutine-integration\.t\z/ } @ARGV;
    my $exit_file = $native_thread_suite ? 'native-prove.exit' : 'prove.exit';
    exit slurp("$root/$exit_file") + 0;
}

exit 0 if grep { $_ eq '-delete' } @ARGV;

print slurp("$root/report.out");
print STDERR slurp("$root/report.err");
exit slurp("$root/report.exit") + 0;
PERL

# Purpose: write a file in one call and fail loudly when it cannot be written.
# Input: an absolute path and the content to write.
# Output: nothing; dies on any failure.
sub write_file {
    my ( $path, $content ) = @_;
    open my $handle, '>', $path or die "cannot write $path: $!";
    print {$handle} $content;
    close $handle or die "cannot close $path: $!";
    return;
}

# Purpose: read a whole file, returning the empty string when it is absent.
# Input: an absolute path.
# Output: the file content as one string.
sub slurp_file {
    my ($path) = @_;
    return '' if !-e $path;
    open my $handle, '<', $path or die "cannot read $path: $!";
    my $body = do { local $/; <$handle> };
    close $handle or die "cannot close $path: $!";
    return $body;
}

# Purpose: build a throwaway PATH directory holding scripted cover and
#          prove stand-ins, so the chain can be exercised without a real
#          multi-minute Devel::Cover slot.
# Input: none.
# Output: a hash reference carrying the stub directory and its log.
sub build_stub_path {
    my $dir = tempdir( CLEANUP => 1 );

    write_file( File::Spec->catfile( $dir, 'report.out' ),        $clean );
    write_file( File::Spec->catfile( $dir, 'report.err' ),        '' );
    write_file( File::Spec->catfile( $dir, 'report.exit' ),       0 );
    write_file( File::Spec->catfile( $dir, 'prove.exit' ),        0 );
    write_file( File::Spec->catfile( $dir, 'native-prove.exit' ), 0 );

    for my $name (qw(cover prove)) {
        my $body = $STUB_TEMPLATE;
        $body =~ s/__STUB_ROOT__/$dir/g;
        $body =~ s/__STUB_NAME__/$name/g;
        my $path = File::Spec->catfile( $dir, $name );
        write_file( $path, $body );
        chmod 0755, $path or die "cannot make $path executable: $!";

        # A native Windows launch cannot run an extensionless script by
        # bare name, so on MSWin32 each stub also gets a launchable .bat
        # twin that runs the same Perl stub with the same arguments.
        if ( $^O eq 'MSWin32' ) {
            write_file( "$path.bat",
                "\@echo off\n\"$^X\" \"$path\" %*\nexit /b %ERRORLEVEL%\n" );
        }
    }

    return { dir => $dir, log => File::Spec->catfile( $dir, 'invocations.log' ) };
}

# Purpose: run the canonical coverage-gate entrypoint against a stub PATH,
#          with a private coverage database for the same reason t/148
#          gives: these runs drive stubbed commands and must never
#          contend for the repository's real cover_db.
# Input: the stub hash reference, then the argument list.
# Output: the exit status, standard output and standard error.
sub run_entry {
    my ( $stub, @args ) = @_;

    unshift @args, '--database', File::Spec->catdir( $stub->{dir}, 'cover_db' )
      if !grep { $_ eq '--database' } @args;

    my ( $stdout, $stderr, $status ) = capture {
        local $ENV{PATH} = $stub->{dir} . $Config::Config{path_sep} . $ENV{PATH};
        local $ENV{PERL5OPT};
        local $ENV{HARNESS_PERL_SWITCHES};
        delete $ENV{PERL5OPT};
        delete $ENV{HARNESS_PERL_SWITCHES};
        return Local::CoverageGate::main(@args);
    };

    return ( $status, $stdout, $stderr );
}

# Purpose: read back every command the chain actually ran.
# Input: the stub hash reference.
# Output: a list of hash references with name and argument string.
sub invocations {
    my ($stub) = @_;
    my @rows;
    for my $line ( grep { length } split /\n/, slurp_file( $stub->{log} ) ) {
        my ( $name, $arguments ) = split /\t/, $line, 2;
        push @rows, { name => $name, arguments => defined $arguments ? $arguments : '' };
    }
    return @rows;
}

# Scenario: a bare invocation runs both prove suites with -j 8.
# Given no --jobs argument, when the gate runs the chain, then both the
# instrumented suite and the native-thread suite carry -j 8 with the
# parallel rules the gate already builds for any count above 1, and the
# clean verdict is unchanged.
{
    my $stub = build_stub_path();
    my ( $exit, $stdout, $stderr ) = run_entry($stub);

    is( $exit, 0, 'a bare gate run passes on a clean four-metric report' );

    my @ran = invocations($stub);
    is( scalar @ran, 4, 'a bare run still runs database drop, both suites, and report' );
    is_deeply(
        [ map { $_->{name} } @ran ],
        [qw(cover prove prove cover)],
        'the chain order is unchanged under the new default'
    );
    like(
        $ran[1]{arguments},
        qr/\A-j 8 --rules=seq=t\/05-cli-smoke\.t .*--rules=par=\*\* -l\b/,
        'the instrumented suite runs with -j 8 by default'
    );
    like(
        $ran[2]{arguments},
        qr/\A-j 8 --rules=seq=t\/05-cli-smoke\.t .*--rules=par=\*\* -l\b/,
        'the native-thread suite runs with -j 8 by default'
    );
    like( $stdout, qr/\Q100.0\E/, 'the bare run prints the coverage report it collected' );
    is( $stderr, '', 'a passing bare run emits no error output' );
}

# Scenario: a dry run names the same default before anything runs.
# Given the dry-run flag and no --jobs argument, when the gate describes
# the chain, then both suite commands it prints carry -j 8 and nothing
# is executed.
{
    my $stub = build_stub_path();
    my ( $exit, $stdout, $stderr ) = run_entry( $stub, '--dry-run' );

    is( $exit, 0, 'a dry run succeeds' );
    like( $stdout, qr/instrumented suite.*prove -j 8\b/s,  'the dry run shows the instrumented suite with -j 8' );
    like( $stdout, qr/native-thread suite.*prove -j 8\b/s, 'the dry run shows the native-thread suite with -j 8' );
    is( slurp_file( $stub->{log} ), '', 'a dry run executes none of the chain' );
}

# Scenario: an explicit --jobs still overrides the default.
# Given --jobs 3, when the gate runs, then both suites carry -j 3 and
# neither carries the default.
{
    my $stub = build_stub_path();
    my ( $exit, $stdout, $stderr ) = run_entry( $stub, '--jobs', '3' );

    is( $exit, 0, 'an explicit --jobs run passes on a clean report' );

    my @ran = invocations($stub);
    like( $ran[1]{arguments}, qr/\A-j 3\b/, 'the instrumented suite uses the explicit worker count' );
    like( $ran[2]{arguments}, qr/\A-j 3\b/, 'the native-thread suite uses the explicit worker count' );
    unlike( $ran[1]{arguments}, qr/-j 8\b/, 'the explicit count replaces the default on the instrumented suite' );
    unlike( $ran[2]{arguments}, qr/-j 8\b/, 'the explicit count replaces the default on the native-thread suite' );
}

# Scenario: the help text names the default the code carries.
# Given the help flag, when the gate explains --jobs, then the stated
# default is 8, so the documentation cannot drift behind the code.
{
    my $stub = build_stub_path();
    my ( $exit, $stdout, $stderr ) = run_entry( $stub, '--help' );

    is( $exit, 0, 'help succeeds' );
    like(
        $stdout,
        qr/--jobs N\s+run both prove suites with N parallel workers \(default: 8\)/,
        'help states the --jobs default as 8'
    );
    is( slurp_file( $stub->{log} ), '', 'help runs none of the chain' );
}

done_testing();

__END__

=head1 NAME

t/1133-coverage-gate-default-jobs.t - pins for the coverage gate running its prove with -j 8 by default

=head1 PURPOSE

Pin that the canonical coverage gate, invoked with no --jobs argument,
runs both of its prove suites with -j 8, that a dry run shows the same
default, that an explicit --jobs value still overrides it on both
suites, and that the help text states the default as 8.

=head1 WHY IT EXISTS

Every other leg runs its prove with -j 8 under Michael's standing
setting of 14 Dec 2026, but the cover job invokes the gate bare and
the gate's jobs default stood at 1, which builds no -j flag at all, so
the longest suite in the chain ran serially while appearing to be
covered by the setting. Without a pin, a later change to the default
could return the gate to serial running, or let the help text drift
from the code, with no test naming it.

=head1 WHEN TO USE

Run this file when the coverage gate's jobs default, its prove
invocation, its parallel rules or its help text changes.

=head1 HOW TO USE

Run it with prove from the repository root, with Devel::Cover
available on PERL5LIB:

  PERL5LIB="$HOME/perl5/lib/perl5" prove -lv t/1133-coverage-gate-default-jobs.t

The file runs the real entrypoint against scripted cover and prove
stand-ins on PATH, then reads back the arguments each stand-in
actually observed.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/. The issue 388
verification cites its results beside t/148, which pins the rest of
the gate's contract.

=head1 EXAMPLES

A gate whose default stands at 1 fails the bare-run, dry-run and help
pins and passes the explicit-override pins; a gate whose default
stands at 8 passes every pin in this file.

=cut
