# t/1280-issue776-nested-clone-crash.t
#
# Issue 776: on Windows x64 t/1076 dies silently between test 2
# and test 3 (exit 5, no die text, no END diagnostic, 3 of 3 on
# master in build 1525) in the nested go-routine spawn. A crash
# in-process kills the suite and names nothing, so every shape
# here runs in its own child process: a native crash reds exactly
# that cell, and the stage markers the child wrote (one file per
# stage, closed as written, so a crash cannot lose a buffered
# line) name the last seat reached. The ladder bounds the seam:
# plain spawn, channels, nested spawn with no JSON loaded at all,
# JSON loaded but no boolean, a boolean encoded before with no
# encode after, and the full t/1076 shape with the house encode
# after. The nearest living shape beside the first dying shape
# is the seam, on evidence from the leg that crashes.
#
# No Windows skip, no retry, no sleep masking: each child gets
# one run and a hard bound, and a hang reds as a hang.
#
# HOW TO USE: prove -Iblib/lib -Iblib/arch t/1280-issue776-nested-clone-crash.t

use strict;
use warnings;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IPC::Open3 qw(open3);
use POSIX qw(WNOHANG);
use Symbol qw(gensym);
use Test::More;

plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

my $root = tempdir( CLEANUP => 1 );

# The child program. One program, shape named in argv, so the
# shapes differ only in the named step. JSON is required at run
# time only for the shapes that name it: a shape that says no
# JSON loaded must truly never load it (the engine's encoder
# repair is guarded on JSON::XS::bootstrap standing).
my $child = File::Spec->catfile( $root, 'child.pl' );
{
    open my $fh, '>', $child or die $!;
    print {$fh} <<'CHILD';
use strict;
use warnings;
use File::Spec;
my ( $shape, $dir ) = @ARGV;
sub mark {
    my ( $name, $value ) = @_;
    my $p = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $p or die "$p: $!";
    print {$fh} ( $value // '1' );
    close $fh or die $!;
}
use Developer::Dashboard::GoRoutine qw(go wait_all channel);
my $bool;
if ( $shape =~ /json|bool|full/ ) {
    require Developer::Dashboard::JSON;
    Developer::Dashboard::JSON->import(qw(json_encode json_decode));
    mark('json-loaded');
}
if ( $shape =~ /bool|full/ ) {
    $bool = json_decode('{"flag":true}')->{flag};
    my $before = json_encode( { flag => $bool } );
    die "boolean did not encode before\n" if $before !~ /"flag"\s*:\s*true/;
    mark('bool-before');
}
mark('start');

if ( $shape eq 'plain' || $shape eq 'plain-bool' ) {
    go sub { mark('outer-ran') };
    mark('spawned');
    wait_all();
    mark('waited');
}
elsif ( $shape eq 'channels' ) {
    channel( slot => 'i776a', 1 );
    go sub { mark('outer-ran'); channel( send => 'i776a', 'plain-value' ); mark('outer-sent') };
    my $v = channel( receive => 'i776a' );
    die "wrong value $v\n" if $v ne 'plain-value';
    mark( 'received', $v );
    wait_all();
    mark('waited');
}
elsif ( $shape eq 'nested-bare' ) {
    go sub {
        mark('outer-ran');
        go sub { mark('inner-ran') };
        mark('outer-spawned-inner');
    };
    mark('spawned');
    wait_all();
    mark('waited');
}
else {
    # Every remaining shape is the t/1076 topology exactly:
    # two slots, a routine that spawns a nested routine, the
    # inner send, the outer receive and re-send, the main
    # receive. Shapes differ only in what was loaded or encoded
    # before, whether wait_all runs, and what runs after.
    channel( slot => 'i776inner', 1 );
    channel( slot => 'i776outer', 1 );
    mark('slots');
    go sub {
        mark('outer-ran');
        go sub { mark('inner-ran'); channel( send => 'i776inner', 'inner-ran' ); mark('inner-sent') };
        mark('outer-spawned-inner');
        my $inner = channel( receive => 'i776inner' );
        mark( 'outer-received', $inner );
        channel( send => 'i776outer', $inner );
        mark('outer-sent');
    };
    mark('spawned');
    my $note = channel( receive => 'i776outer' );
    die "wrong nested value $note\n" if $note ne 'inner-ran';
    mark( 'received', $note );
    if ( $shape ne 'full-nowait' ) { wait_all(); mark('waited'); }
}
if ( $shape eq 'full' || $shape eq 'full-nowait' || $shape eq 'plain-bool' ) {
    require JSON::XS;
    my $raw_ok = eval { JSON::XS->new->utf8->canonical->encode( { flag => $bool } ); 1 } ? 1 : 0;
    mark( 'raw-witness', $raw_ok ? 'raw-encodes' : 'raw-refuses' );
    my $after = json_encode( { flag => $bool } );
    die "house boolean not true after: $after\n" if $after !~ /"flag"\s*:\s*true/;
    mark('encoded-after');
}
mark('done');
CHILD
    close $fh or die $!;
}

sub run_shape {
    my ($shape) = @_;
    my $dir = File::Spec->catdir( $root, $shape );
    make_path($dir);
    my $out = File::Spec->catfile( $dir, 'stdout.txt' );
    my $err = File::Spec->catfile( $dir, 'stderr.txt' );
    open my $ofh, '>', $out or die $!;
    open my $efh, '>', $err or die $!;
    my $pid = open3( my $in, $ofh, $efh,
        $^X, ( map { "-I$_" } grep { !ref && length } @INC ), $child, $shape, $dir );
    close $in;
    my $deadline = time + 60;
    my $status;
    while ( time < $deadline ) {
        my $r = waitpid( $pid, WNOHANG );
        if ( $r == $pid ) { $status = $?; last; }
        select undef, undef, undef, 0.05;
    }
    if ( !defined $status ) {
        kill 9, $pid;
        waitpid( $pid, 0 );
        $status = 'HANG';
    }
    close $ofh;
    close $efh;
    opendir my $dh, $dir or die $!;
    my %marks = map { $_ => 1 } grep { !/^\./ && !/\.txt\z/ } readdir $dh;
    closedir $dh;
    my $stderr = '';
    if ( open my $sfh, '<', $err ) { local $/; $stderr = <$sfh> // ''; }
    return ( $status, \%marks, $stderr );
}

my @ladder = (
    [ 'plain',        [qw(start outer-ran spawned waited done)],
      'a plain go routine alone, no JSON loaded' ],
    [ 'channels',     [qw(start outer-ran outer-sent received waited done)],
      'a plain routine with a channel slot, send, receive and wait_all, no JSON' ],
    [ 'nested-bare',  [qw(start outer-ran inner-ran outer-spawned-inner spawned waited done)],
      'a nested spawn alone: no channels, no JSON loaded' ],
    [ 'nested',       [qw(start slots outer-ran inner-ran inner-sent outer-spawned-inner outer-received outer-sent spawned received waited done)],
      'the t/1076 nested channel topology with no JSON loaded at all' ],
    [ 'nested-json',  [qw(json-loaded start slots inner-ran received waited done)],
      'the same topology with the house JSON loaded but no boolean made' ],
    [ 'nested-bool',  [qw(json-loaded bool-before start slots inner-ran received waited done)],
      'a house boolean encoded before the nested spawn, nothing encoded after' ],
    [ 'full',         [qw(json-loaded bool-before start slots inner-ran received waited raw-witness encoded-after done)],
      'the full t/1076 shape: boolean before, nested spawn, house encode after returns JSON true' ],
    [ 'full-nowait',  [qw(bool-before inner-ran received raw-witness encoded-after done)],
      'the full shape without wait_all, so exit-time destruct is judged too' ],
    [ 'plain-bool',   [qw(bool-before outer-ran waited raw-witness encoded-after done)],
      'control: a plain spawn with a boolean before still encodes true after' ],
);

plan tests => scalar @ladder;

for my $cell (@ladder) {
    my ( $shape, $want, $name ) = @$cell;
    my ( $status, $marks, $stderr ) = run_shape($shape);
    my @missing = grep { !$marks->{$_} } @$want;
    my $ok = $status ne 'HANG' && $status == 0 && !@missing;
    ok( $ok, "776 $shape: $name" )
      or diag "shape=$shape status=$status (exit "
      . ( $status eq 'HANG' ? 'hang' : ( $status >> 8 ) . ' signal ' . ( $status & 127 ) )
      . ") markers=[" . join( ',', sort keys %$marks )
      . "] missing=[" . join( ',', @missing ) . "] stderr=$stderr";
}

__END__

=head1 NAME

t/1280-issue776-nested-clone-crash.t - child-process ladder for the Windows nested go-routine clone crash

=head1 PURPOSE

Bounds and pins issue 776: t/1076 dies silently on Windows in its nested go-routine spawn (exit 5, no die text, 3 of 3 on master). Each shape runs in its own child process with one closed marker file per stage, so a native crash reds exactly one cell and names the last seat reached instead of killing the suite. The ladder separates a plain spawn, channels, a nested spawn with no JSON loaded, JSON loaded with no boolean, a boolean encoded before with nothing after, and the full t/1076 shape encoding a house boolean true after the nested spawn.

=head1 WHY IT EXISTS

A silent native termination in-process names no seam and leaves every later test unjudged. The engine clones the calling interpreter per plain routine and re-runs the XS JSON encoder's boot registration in the spawning interpreter when that module stands loaded, so nested clone, channel crossing, encoder state carried across the clone, and destruct are distinct candidate seats that only a bounded ladder on the crashing leg can tell apart.

=head1 WHEN TO USE

Run it when changing the GoRoutine engine's clone, repair, channel or destruct paths, the house JSON encoder's boolean handling, or t/1076 and t/1078.

=head1 HOW TO USE

prove -Iblib/lib -Iblib/arch t/1280-issue776-nested-clone-crash.t - needs an ithreads Perl and the built XS; a threadless Perl skips whole by name, never a pass. No Windows skip stands here on purpose.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. Its child uses Developer::Dashboard::GoRoutine and, for the named shapes only, Developer::Dashboard::JSON and JSON::XS.

=head1 EXAMPLES

prove -Iblib/lib -Iblib/arch t/1280-issue776-nested-clone-crash.t

=cut
