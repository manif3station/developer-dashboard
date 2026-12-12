# t/1121-product-temp-registration.t
#
# Issue 333 pins: the product's own temporary directories,
# created in the platform layer, are registered with the
# steward registry the issue 324 harness change established,
# so an abnormally ended product run releases them on the
# same terms as the harness's directories.
#
# The children drive the real platform functions. The Java
# sites are staged through the platform layer's own launcher
# seams (the SYSTEM_LAUNCHER and EXEC_LAUNCHER package
# variables), so no Java or Maven toolchain is needed: a
# launcher that holds stands in for a long compile, with the
# site's directories standing exactly as they would during
# the real launch.
#
# Site coverage:
# - _exec_java_source (the build and source roots): the kill
#   shape and the normal path.
# - _exec_java_source_via_mvn (the classpath directory): the
#   kill shape.
# - windows_acl_can_set_owner_only: NOT staged for release.
#   On every platform except real Windows the function
#   returns before its tempdir line runs, so no directory is
#   ever created there for the leg to judge; a premise pin
#   below holds that platform fact, and the investigation
#   record closes the site on it.
use strict;
use warnings;
use Test::More;
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/../lib";
use lib "$Bin/lib";

use Developer::Dashboard::GoRoutine ();

my $SCRATCH = tempdir( CLEANUP => 1 );
my @child_pids;
my @leaked_dirs;

END {
    for my $pid (@child_pids) {
        kill 'KILL', $pid if $pid && _alive($pid);
    }
}

sub _alive {
    my ($pid) = @_;
    return 0 if !$pid;
    my $stat = _slurp("/proc/$pid/stat");
    return 0 if !defined $stat;
    my $rparen = rindex( $stat, ')' );
    return 0 if $rparen < 0;
    my @fields = split ' ', substr( $stat, $rparen + 2 );
    return $fields[0] ne 'Z';
}

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or return undef;
    local $/;
    my $text = <$fh>;
    close $fh;
    return $text;
}

sub _wait_until {
    my ( $seconds, $check ) = @_;
    my $deadline = time() + $seconds;
    while ( time() <= $deadline ) {
        return 1 if $check->();
        select( undef, undef, undef, 0.1 );
    }
    return $check->() ? 1 : 0;
}

sub _reap {
    my ($pid) = @_;
    _wait_until( 10, sub { !_alive($pid) } );
    eval { Developer::Dashboard::GoRoutine::wait_process($pid) };
    return;
}

# Spawns a product child in an isolated TMPDIR of its own.
# The child loads only product code; whatever registration
# the product does, it does itself.
sub _spawn_product_child {
    my ( $name, $code ) = @_;
    my $stage  = File::Spec->catdir( $SCRATCH, "$name-stage" );
    my $tmp    = File::Spec->catdir( $stage, 'tmp' );
    make_path($tmp);
    my $rdv    = File::Spec->catfile( $stage, "$name.rdv" );
    my $stdout = File::Spec->catfile( $stage, "$name.out" );
    my $stderr = File::Spec->catfile( $stage, "$name.err" );
    my $pid    = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/lib", "-I$Bin/../lib", "-I$Bin/../blib/lib",
          "-I$Bin/../blib/arch", '-MDeveloper::Dashboard::Platform', '-e', $code ],
        {   cwd    => $Bin,
            env    => { %ENV, TMPDIR => $tmp, STAGE => $stage, RDV => $rdv },
            stdout => $stdout,
            stderr => $stderr,
        } );
    push @child_pids, $pid;
    return ( $pid, $stage, $tmp, $rdv );
}

sub _registry_root {
    my ($tmp) = @_;
    return File::Spec->catdir( $tmp, 'dd-harness-temp-registry' );
}

# The product directories standing under a child's TMPDIR:
# everything except the registry itself.
sub _product_dirs {
    my ($tmp) = @_;
    my $registry = _registry_root($tmp);
    return grep { -d $_ && $_ ne $registry }
      glob( File::Spec->catfile( $tmp, '*' ) );
}

# The paths named by the registry entries under a child's
# TMPDIR, read in the established entry format.
sub _registered_paths {
    my ($tmp) = @_;
    my @paths;
    for my $file ( glob( File::Spec->catfile( _registry_root($tmp), 'e-*' ) ) ) {
        my $text = _slurp($file);
        next if !defined $text;
        push @paths, $1 if $text =~ /^path=(.+)$/m;
    }
    return @paths;
}

sub _cleanup_leaks {
    for my $dir (@leaked_dirs) {
        remove_tree($dir) if -d $dir;
    }
    @leaked_dirs = ();
    return;
}

# Pin 1: the direct Java site under the kill shape. The child
# holds inside the compile launch with both roots standing;
# killed with KILL, both directories are released and their
# registry entries go with them.
{
    my $code = join( "\n",
        'use File::Path qw(make_path);',
        'my $srcdir = "$ENV{STAGE}/src"; make_path($srcdir);',
        'open my $sf, ">", "$srcdir/Hold.java" or die $!;',
        'print {$sf} "public class Hold { public static void main(String[] a) {} }\n"; close $sf;',
        'local $Developer::Dashboard::Platform::SYSTEM_LAUNCHER = sub {',
        '    open my $rf, ">", $ENV{RDV} or die $!; print {$rf} "holding"; close $rf;',
        '    sleep 300;',
        '};',
        'local $Developer::Dashboard::Platform::EXEC_LAUNCHER = sub { 1 };',
        'Developer::Dashboard::Platform::_exec_java_source("$srcdir/Hold.java");',
    );
    my ( $pid, $stage, $tmp, $rdv ) = _spawn_product_child( 'direct', $code );
    my $holding = _wait_until( 30, sub { -f $rdv } );
    ok( $holding, 'direct site: the child is holding inside the compile launch' );
    my @dirs = _product_dirs($tmp);
    is( scalar @dirs, 2, 'direct site: the build root and the source root both stand' );
    my ($source_root) = grep { -f File::Spec->catfile( $_, 'Hold.java' ) } @dirs;
    ok( $source_root, 'direct site: the source root holds the staged source' );
    my @registered = _registered_paths($tmp);
    is( scalar( grep { my $d = $_; grep { $_ eq $d } @registered } @dirs ),
        scalar @dirs,
        'direct site: every standing directory is registered while its owner lives' );
    kill 'KILL', $pid;
    _reap($pid);
    my $released = _wait_until( 15, sub { !grep { -d $_ } @dirs } );
    ok( $released, 'direct site: both directories are released after the owner is killed' );
    my $entries_gone = _wait_until( 5, sub { !_registered_paths($tmp) } );
    ok( $entries_gone, 'direct site: the registry entries go with the release' );
    push @leaked_dirs, grep { -d $_ } @dirs;
    _cleanup_leaks();
}

# Pin 2: the Maven Java site under the kill shape. The child
# holds inside the classpath resolution launch with the
# classpath directory standing; killed with KILL, the
# directory is released.
{
    my $code = join( "\n",
        'use File::Path qw(make_path);',
        'make_path("$ENV{STAGE}/layer/config");',
        'open my $pf, ">", "$ENV{STAGE}/layer/config/pom.xml" or die $!;',
        'print {$pf} "<project/>\n"; close $pf;',
        'my $calls = 0;',
        'local $Developer::Dashboard::Platform::SYSTEM_LAUNCHER = sub {',
        '    $calls++;',
        '    if ( $calls == 1 ) { $? = 0; return; }',
        '    my ($out) = grep { /^-Dmdep\.outputFile=/ } @_;',
        '    $out =~ s/^-Dmdep\.outputFile=//;',
        '    open my $cf, ">", $out or die $!; print {$cf} "dummy"; close $cf;',
        '    open my $rf, ">", $ENV{RDV} or die $!; print {$rf} "holding"; close $rf;',
        '    sleep 300;',
        '};',
        'local $Developer::Dashboard::Platform::EXEC_LAUNCHER = sub { 1 };',
        'Developer::Dashboard::Platform::_exec_java_source_via_mvn("$ENV{STAGE}/layer/config/pom.xml", "Hold");',
    );
    my ( $pid, $stage, $tmp, $rdv ) = _spawn_product_child( 'mvn', $code );
    my $holding = _wait_until( 30, sub { -f $rdv } );
    ok( $holding, 'maven site: the child is holding inside the classpath resolution' );
    my @dirs = _product_dirs($tmp);
    is( scalar @dirs, 1, 'maven site: the classpath directory stands' );
    my ($cp_dir) = grep { -f File::Spec->catfile( $_, 'classpath.txt' ) } @dirs;
    ok( $cp_dir, 'maven site: the standing directory holds the classpath file' );
    my @registered = _registered_paths($tmp);
    ok( ( grep { $_ eq $cp_dir } @registered ),
        'maven site: the classpath directory is registered while its owner lives' );
    kill 'KILL', $pid;
    _reap($pid);
    my $released = _wait_until( 15, sub { !grep { -d $_ } @dirs } );
    ok( $released, 'maven site: the directory is released after the owner is killed' );
    my $entries_gone = _wait_until( 5, sub { !_registered_paths($tmp) } );
    ok( $entries_gone, 'maven site: the registry entry goes with the release' );
    push @leaked_dirs, grep { -d $_ } @dirs;
    _cleanup_leaks();
}

# Pin 3: the normal path is unchanged. A child whose launches
# succeed at once returns from the direct site and exits
# normally; no directory and no registry entry is left
# behind, exactly as ordinary cleanup leaves it today.
{
    my $code = join( "\n",
        'use File::Path qw(make_path);',
        'my $srcdir = "$ENV{STAGE}/src"; make_path($srcdir);',
        'open my $sf, ">", "$srcdir/Hold.java" or die $!;',
        'print {$sf} "public class Hold { public static void main(String[] a) {} }\n"; close $sf;',
        'local $Developer::Dashboard::Platform::SYSTEM_LAUNCHER = sub { $? = 0; return; };',
        'local $Developer::Dashboard::Platform::EXEC_LAUNCHER = sub { 1 };',
        'Developer::Dashboard::Platform::_exec_java_source("$srcdir/Hold.java");',
        'open my $rf, ">", $ENV{RDV} or die $!; print {$rf} "returned"; close $rf;',
    );
    my ( $pid, $stage, $tmp, $rdv ) = _spawn_product_child( 'normal', $code );
    my $returned = _wait_until( 30, sub { -f $rdv } );
    ok( $returned, 'normal path: the call returns when the launches succeed' );
    _reap($pid);
    my @dirs = _product_dirs($tmp);
    is( scalar @dirs, 0, 'normal path: no product directory is left behind' );
    is( scalar _registered_paths($tmp), 0, 'normal path: no registry entry is left behind' );
    _cleanup_leaks();
}

# Pin 4 (premise): on this platform the Windows ACL probe
# creates no directory at all - its tempdir line runs only
# on real Windows - which is why no release pin stages that
# site on the leg.
{
    my $code = join( "\n",
        'Developer::Dashboard::Platform::windows_acl_can_set_owner_only();',
        'open my $rf, ">", $ENV{RDV} or die $!; print {$rf} "returned"; close $rf;',
    );
    my ( $pid, $stage, $tmp, $rdv ) = _spawn_product_child( 'acl', $code );
    my $returned = _wait_until( 30, sub { -f $rdv } );
    ok( $returned, 'acl site premise: the probe returns on this platform' );
    _reap($pid);
    is( scalar _product_dirs($tmp), 0, 'acl site premise: the probe created no directory here' );
    _cleanup_leaks();
}

done_testing;

__END__

=head1 NAME

t/1121-product-temp-registration.t - pins for registering the product's temporary directories with the steward

=head1 PURPOSE

To prove that the platform layer's own temporary directories
are released when a product run ends abnormally, on the same
terms the harness directories earned in issue 324, and that
the normal path is unchanged.

=head1 WHY IT EXISTS

Issue 324's steward covered the test harness's directories,
but the product creates its own in the platform layer, at
four sites the harness cannot hook. Until those sites are
registered, a killed product run leaks its build, source and
classpath directories exactly as the harness's leaked before.

=head1 WHEN TO USE

Run it when the platform layer's temporary-directory
creation or the product-side registration changes, and in
the proof set for issue 333.

=head1 HOW TO USE

Run it with prove like any other test file. The children it
spawns load only product code and drive the real platform
functions through the layer's own launcher seams.

=head1 WHAT USES IT

Nothing calls this file; it is a test. The proof jobs and
local prove runs execute it.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1121-product-temp-registration.t

=cut
