use strict;
use warnings;

use Test::More;
use Cwd ();
use File::Spec;
use File::Temp qw(tempdir);
use IPC::Open3 ();
use Symbol ();

# Issue 898: `d2 collector status` silently ignores
# unrecognised options. The road has no parser: it shifts
# one argument as the name and prints, so an option in
# the name position is consumed as the name ({} and exit
# 0) and a trailing option is ignored entirely. Ryan's
# ruling (the strict 867 pattern): an option-shaped name
# argument or any trailing argument dies with the status
# usage - warning plus non-zero exit plus the road's own
# usage text. The sibling no-parser roads (job, output,
# inspect) are context, not scope.
#
# The CLI is staged the t/05 way: every child runs with
# its working directory and HOME both the temp home, so
# the state root the core resolves is the same one the
# staging write landed in.

my $root = File::Spec->rel2abs( File::Spec->curdir() );
my $core = File::Spec->catfile( $root, 'share', 'private-cli', '_dashboard-core' );
my $lib  = File::Spec->catdir( $root, 'blib', 'lib' );
my $arch = File::Spec->catdir( $root, 'blib', 'arch' );
$lib = File::Spec->catdir( $root, 'lib' ) if !-d $lib;

my $home = tempdir( CLEANUP => 1 );

sub run_cli {
    my ( $stdin, @args ) = @_;
    my $cwd = Cwd::getcwd();
    chdir $home or die "chdir $home: $!";
    my $err = Symbol::gensym();
    my $pid = IPC::Open3::open3(
        my $in, my $out, $err,
        $^X, "-I$lib", "-I$arch", $core, @args,
    );
    print {$in} $stdin;
    close $in;
    my $stdout = do { local $/; <$out> } // '';
    my $stderr = do { local $/; <$err> } // '';
    waitpid( $pid, 0 );
    my $exit = $? >> 8;
    chdir $cwd or die "chdir back: $!";
    return ( $stdout, $stderr, $exit );
}

sub run_status {
    my (@args) = @_;
    local $ENV{HOME} = $home;
    return run_cli( '', 'collector', 'status', @args );
}

# Stage one real collector status through the CLI's own
# write-result road, so the lawful control judges a real
# record.
{
    local $ENV{HOME} = $home;
    my ( $stdout, $stderr, $exit ) = run_cli(
        'pin898-out',
        'collector', 'write-result', 'pin898.collector', '0',
    );
    die "staging write-result failed: exit=$exit stderr=[$stderr]"
      if $exit != 0;
}

# Premise: no argument at all dies with the standing usage.
{
    my ( $stdout, $stderr, $exit ) = run_status();
    ok( $exit != 0 && $stderr =~ /Usage: d2 collector status <name>/,
        '898 premise: status with no name dies with its usage, non-zero' )
      or diag "exit=$exit stderr=[$stderr]";
}

# Control: an unknown plain name is a lawful empty result.
{
    my ( $stdout, $stderr, $exit ) = run_status('nosuch898.collector');
    ok( $exit == 0 && $stdout =~ /\{\}/,
        '898 control: an unknown plain name prints the empty result and exits 0' )
      or diag "exit=$exit stdout=[$stdout] stderr=[$stderr]";
}

# Control: a real staged name prints its status JSON.
{
    my ( $stdout, $stderr, $exit ) = run_status('pin898.collector');
    ok( $exit == 0 && $stdout =~ /"name"\s*:\s*"pin898\.collector"/
          && $stdout =~ /"last_exit_code"\s*:\s*"0"/,
        '898 control: a real collector name prints its status JSON and exits 0' )
      or diag "exit=$exit stdout=[$stdout] stderr=[$stderr]";
}

# Defect shape 1: an option in the name position.
{
    my ( $stdout, $stderr, $exit ) = run_status('--bogus898');
    ok( $exit != 0 && $stderr =~ /Unknown option: bogus898/
          && $stderr =~ /Usage: d2 collector status <name>/ && $stdout !~ /\{\}/,
        '898 defect: an option-shaped name argument is refused - the warning names it, the status usage follows, the exit is non-zero and no empty result is printed' )
      or diag "exit=$exit stdout=[$stdout] stderr=[$stderr]";
}

# Defect shape 2: a trailing option after a real name.
{
    my ( $stdout, $stderr, $exit ) = run_status( 'pin898.collector', '--bogus898' );
    ok( $exit != 0 && $stderr =~ /Unknown option: bogus898/
          && $stderr =~ /Usage: d2 collector status <name>/ && $stdout !~ /pin898\.collector/
          && $stdout !~ /\{\}/,
        '898 defect: a trailing unrecognised option is refused the same way, and neither the status JSON nor an empty result is printed' )
      or diag "exit=$exit stdout=[$stdout] stderr=[$stderr]";
}

# Defect shape 2b: any trailing argument, option-shaped or not.
{
    my ( $stdout, $stderr, $exit ) = run_status( 'pin898.collector', 'extra898' );
    ok( $exit != 0 && $stderr =~ /Usage: d2 collector status <name>/ && $stdout !~ /pin898\.collector/
          && $stdout !~ /\{\}/,
        '898 defect: a trailing positional argument dies with the status usage, non-zero, and neither the status JSON nor an empty result is printed' )
      or diag "exit=$exit stdout=[$stdout] stderr=[$stderr]";
}

done_testing();
