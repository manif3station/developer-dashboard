use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

use lib "$Bin/../blib/arch";
use lib "$Bin/../blib/lib";
use lib "$Bin/../lib";

use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::SystemMenu::Runner ();

plan skip_all => 'final worker-family shutdown needs POSIX process control'
  if $^O eq 'MSWin32';

my $dir = tempdir( CLEANUP => 1 );
my $tmp = tempdir( CLEANUP => 1 );
local $ENV{TMPDIR} = $tmp;
my $lock = File::Spec->catfile( $dir, 'menu.lock' );
local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;

my $entries = File::Spec->catfile( $dir, 'entries' );
my $helpers = File::Spec->catfile( $dir, 'helpers' );
my $helper = _write( File::Spec->catfile( $dir, 'helper.pl' ), <<'HELPER' );
use strict;
use warnings;
my ($path) = @ARGV;
open my $fh, '>>', $path or die $!;
print {$fh} "$$\n";
close $fh or die $!;
sleep 1 while 1;
HELPER
my $worker = _write( File::Spec->catfile( $dir, 'worker.pl' ), <<'WORKER' );
use strict;
use warnings;
use Developer::Dashboard::GoRoutine qw(spawn);
my ( $entries, $helpers, $helper ) = @ARGV;
local $/;
my $json = <STDIN>;
$SIG{TERM} = 'IGNORE';
spawn( [ $^X, $helper, $helpers ], {} );
open my $fh, '>>', $entries or die $!;
print {$fh} "$$ ", Time::HiRes::time(), " ", getppid(), "\n";
close $fh or die $!;
sleep 1 while 1;
WORKER

my $repo = File::Spec->catdir( $Bin, '..' );
my $command = [ $^X, "-I$repo/blib/arch", "-I$repo/blib/lib", "-I$repo/lib",
    $worker, $entries, $helpers, $helper ];
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
    ] },
    platform       => 'macos',
    store          => Local::Issue551FamilyStore->new,
    worker_command => $command,
);

my ( $stood, $first_helper, $result, $run_error );
eval {
    $result = $runner->run_with( sub {
        $stood = _wait_file_count( $entries, 1, 20 )
          && _wait_file_count( $helpers, 1, 20 );
        ($first_helper) = _numbers($helpers);
        my $until = Time::HiRes::time() + 10;
        my $family;
        while ( Time::HiRes::time() < $until ) {
            ($family) = grep { /worker\.family\z/ } _watch_files($tmp);
            last if $family && -s $family;
            select undef, undef, undef, 0.05;
        }
        $stood &&= $family && _file_has_pid( $family, $first_helper );
        my ($watcher) = _entry_parents($entries);
        my $table = Developer::Dashboard::GoRoutine::process_table();
        my ($monitor) = map { $_->{pid} }
          grep { $_->{ppid} == $$ && $_->{pid} != $watcher }
          @{ $table->{rows} || [] };
        kill 'KILL', $monitor if $monitor;
        kill 'STOP', $watcher if $watcher && $watcher != $$;
        my ($worker_pid) = _numbers($entries);
        kill 'KILL', $worker_pid if $worker_pid && $worker_pid != $$;
        kill 'TERM', $watcher if $watcher && $watcher != $$;
        kill 'CONT', $watcher if $watcher && $watcher != $$;
        Time::HiRes::sleep(2);
        return 'served';
    } );
    1;
} or $run_error = $@;
ok( $stood, 'the worker and its helper were censused before shutdown' );
ok( $first_helper && !_running($first_helper),
    'the worker helper ends during the final shutdown family cleanup' );
is( $result, 'served', 'final-family shutdown preserves the service result' )
  or diag "run error: $run_error";
kill 'KILL', grep { $_ && $_ != $$ } ( _numbers($entries), _entry_parents($entries), _numbers($helpers) );
done_testing();

sub _write {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text or die "write $path: $!";
    close $fh or die "close $path: $!";
    return $path;
}

sub _numbers {
    my ($path) = @_;
    return () if !$path || !open my $fh, '<', $path;
    my @numbers = $path eq $entries
      ? map { /^([0-9]+)/ ? $1 + 0 : () } <$fh>
      : map { /^([0-9]+)/ ? $1 + 0 : () } <$fh>;
    close $fh;
    return @numbers;
}

sub _entry_parents {
    my ($path) = @_;
    return () if !open my $fh, '<', $path;
    my @parents;
    while ( my $line = <$fh> ) {
        push @parents, $1 + 0
          if $line =~ /\A[0-9]+ [0-9]+(?:\.[0-9]+)? ([0-9]+)/;
    }
    close $fh;
    return @parents;
}

sub _wait_file_count {
    my ( $path, $want, $seconds ) = @_;
    my $until = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $until ) {
        my @numbers = _numbers($path);
        return 1 if @numbers >= $want;
        select undef, undef, undef, 0.05;
    }
    my @numbers = _numbers($path);
    return @numbers >= $want;
}

sub _watch_files {
    my ($path) = @_;
    opendir my $dh, $path or return ();
    my @files = map { File::Spec->catfile( $path, $_ ) }
      grep { /\Ad2-menu-watch-/ } readdir $dh;
    closedir $dh;
    my @children;
    for my $dir (@files) {
        opendir my $child, $dir or next;
        push @children, map { File::Spec->catfile( $dir, $_ ) }
          grep { $_ eq 'worker.family' } readdir $child;
        closedir $child;
    }
    return @children;
}

sub _file_has_pid {
    my ( $path, $pid ) = @_;
    open my $fh, '<', $path or return 0;
    my $text = do { local $/; <$fh> } // '';
    close $fh;
    return $text =~ /^\Q$pid\E\s/m ? 1 : 0;
}

sub _running {
    my ($pid) = @_;
    return Developer::Dashboard::GoRoutine::process_running($pid)
      && ( ( eval { Developer::Dashboard::GoRoutine::process_row($pid) } || {} )->{state} || '' ) !~ /\AZ/;
}

{
    package Local::Issue551FamilyStore;
    sub new { return bless {}, shift }
    sub list_indicators { return ( { name => 'build', icon => 'B', status => 'ok' } ) }
}

__END__

=head1 NAME

t/1176-issue551-final-family-stop.t - verify final system menu family shutdown

=head1 PURPOSE

Pins issue 551's final shutdown path when the monitor is gone, the worker has
ended, and its known helper must be cleaned before the service result returns.

=head1 USAGE

Run C<prove -b -lv t/1176-issue551-final-family-stop.t> after building blib.

=head1 EXAMPLES

The test starts one worker and a helper, waits for the watcher's family census,
then kills the monitor and worker while asking the watcher to stop. It checks
that the helper ends and the foreground callback still returns C<served>.

=head1 OUTPUT

The test reports whether the family was recorded, cleaned, and reflected in the
service result.

=cut
