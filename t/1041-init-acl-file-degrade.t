use strict;
use warnings;

# t/1041-init-acl-file-degrade.t
#
# Task 3 (Michael, through Ryan): the CPAN Testers reports for 6.38
# (guids ebb9966a-f313-11f1-8ab1-a0f4811e8511 on Perl 5.42.3 and
# f1f4958e-f313-11f1-8ab1-a0f4811e8511 on Perl 5.40.5, both
# MSWin32-x64) carry the Windows init ACL shape on the live release:
# icacls exits 13312 ("No mapping between account names and security
# IDs was done"), and d2 init fails in the wild - t/1012's own
# assertions in those reports read "d2 init exits 0 without
# DD_TEST_MODE: got 255, expected 0" and the config is never created.
#
# THE FATAL STEP, named from the reports and the code. The directory
# securing path already degrades (R566): secure_dir_permissions goes
# through _apply_dir_mode_degrading, so each folder failure is the
# loud warning the reports show thousands of times and init carries
# on. The FILE securing path never got the wrapper:
# secure_file_permissions, secure_path_permissions and
# atomic_write_secure (through _chmod_pending) all reach
# _apply_file_mode, which calls windows_acl_set_owner_only with no
# eval around it, so the setter's fail-closed death propagates. In
# the reports the bare death is visible on the state file
# (state\<hash>\runtime.json), printed with no warning wrapper; and
# init's config write (Config::_write_json_atomic) secures its temp
# file through secure_file_permissions BEFORE the rename, so the
# death lands first and the config never exists - exactly the
# t/1012 lines 174-175 failures. The doctor's repair entry,
# secure_path_permissions, lacks the wrapper on BOTH branches: it
# calls _apply_dir_mode directly for directories, not the degrading
# wrapper, as well as _apply_file_mode for files.
#
# THE BEHAVIOUR PINNED: when an owner-only ACL update fails on a
# real Windows machine, securing paths continues only if a fresh ACL
# read proves the file or directory is already owner-only. That safe
# case keeps a loud warning naming the path. Broad or unreadable ACLs
# still fail closed before the path is accepted. A working setter
# applies the lock without a warning, and the POSIX branches retain
# their existing chmod failure behaviour.
#
# THE SEAM: the Windows branch is driven the way t/1012 drives it -
# the Platform helpers PathRegistry imported are replaced
# (is_real_windows true, the DACL never reads owner-only, the setter
# dies with the CPAN death in the reports' own words), because
# is_real_windows is simulation-proof and Linux has no icacls.

use FindBin qw($Bin);
use lib "$Bin/../lib";

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

plan tests => 20;

require Developer::Dashboard::PathRegistry;

# _die_like_the_reports($path)
# The setter stub: the 6.38 reports' death, in their own words.
sub _die_like_the_reports {
    my ($path) = @_;
    die "Unable to set owner-only ACL on $path: icacls exited 13312: Successfully processed 0 files; Failed processing 1 files\n"
      . "WORKGROUP\\lab: No mapping between account names and security IDs was done.\n";
}

# _registry_with_leaf($home)
# A registry over a temp home with the runtime state leaf created,
# and the lazy Platform helper load warmed on the unstubbed code.
sub _registry_with_leaf {
    my ($home) = @_;
    my $reg  = Developer::Dashboard::PathRegistry->new( home => $home );
    my $root = File::Spec->catdir( $home, '.developer-dashboard' );
    my $leaf = File::Spec->catdir( $root, 'state' );
    make_path($leaf);
    $reg->secure_dir_permissions($leaf);
    return ( $reg, $root, $leaf );
}

# _write_file($path, $content)
sub _write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>:raw', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return $path;
}

# _slurp($path)
sub _slurp {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return undef;
    local $/;
    my $content = <$fh>;
    close $fh;
    return $content;
}

# The file path: secure_file_permissions on a runtime file whose
# lock call fails must live, return the file, and warn loudly naming
# the file - the degrade the directory path already has.
{
    my $home = tempdir( CLEANUP => 1 );
    my ( $reg, $root, $leaf ) = _registry_with_leaf($home);
    my $file = _write_file( File::Spec->catfile( $leaf, 'runtime.json' ), "{\"ok\":1}\n" );

    my @warnings;
    my $setter_calls = 0;
    my ( $lived, $returned );
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        local *Developer::Dashboard::PathRegistry::is_real_windows = sub { return 1 };
        my $acl_reads = 0;
        local *Developer::Dashboard::PathRegistry::windows_acl_is_owner_only = sub { return ++$acl_reads == 1 ? 0 : 1 };
        local *Developer::Dashboard::PathRegistry::windows_acl_set_owner_only = sub {
            $setter_calls++;
            _die_like_the_reports( $_[0] );
        };
        $lived = eval { $returned = $reg->secure_file_permissions($file); 1 };
    }
    ok( $lived, 'file degrade: securing a runtime file lives when the lock call fails (icacls 13312 shape)' );
    is( $returned, $file, 'file degrade: securing returns the file, so the write that secured it completes' );
    ok( $setter_calls >= 1, 'file degrade: the Windows lock was really attempted (the branch was driven)' );
    my $warning_text = join( "\n", @warnings );
    like( $warning_text, qr/owner-only access was verified/i, 'file degrade: the warning records the verified safe ACL after setter failure' );
    like( $warning_text, qr/\Q$file\E/, 'file degrade: the warning names the file that could not be locked' );
}

# The state-write path: atomic_write_secure secures its staging file
# before the rename; with the lock failing, the write must still land
# at its destination with its content intact.
{
    my $home = tempdir( CLEANUP => 1 );
    my ( $reg, $root, $leaf ) = _registry_with_leaf($home);
    my $tmp  = File::Spec->catfile( $leaf, 'runtime.json.tmp.1' );
    my $dest = File::Spec->catfile( $leaf, 'runtime.json' );

    my @warnings;
    my ( $lived, $returned );
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        local *Developer::Dashboard::PathRegistry::is_real_windows = sub { return 1 };
        my $acl_reads = 0;
        local *Developer::Dashboard::PathRegistry::windows_acl_is_owner_only = sub { return ++$acl_reads == 1 ? 0 : 1 };
        local *Developer::Dashboard::PathRegistry::windows_acl_set_owner_only = sub {
            _die_like_the_reports( $_[0] );
        };
        $lived = eval { $returned = $reg->atomic_write_secure( $tmp, $dest, "{\"state\":1}\n" ); 1 };
    }
    ok( $lived, 'state-write degrade: an atomic secure write lives when the lock call fails' );
    is( $returned, $dest, 'state-write degrade: the write returns its destination' );
    is( _slurp($dest), "{\"state\":1}\n", 'state-write degrade: the destination lands with its content intact' );
    my $warning_text = join( "\n", @warnings );
    like( $warning_text, qr/owner-only access was verified/i, 'state-write degrade: the warning records the verified safe ACL' );
}

# The doctor path: secure_path_permissions takes the raw mechanisms
# on both branches. Both must degrade the same way.
{
    my $home = tempdir( CLEANUP => 1 );
    my ( $reg, $root, $leaf ) = _registry_with_leaf($home);
    my $file = _write_file( File::Spec->catfile( $leaf, 'doctor-target.txt' ), "x\n" );

    my @warnings;
    my ( $file_lived, $dir_lived );
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        local *Developer::Dashboard::PathRegistry::is_real_windows = sub { return 1 };
        my $acl_reads = 0;
        local *Developer::Dashboard::PathRegistry::windows_acl_is_owner_only = sub { return ++$acl_reads % 2 ? 0 : 1 };
        local *Developer::Dashboard::PathRegistry::windows_acl_set_owner_only = sub {
            _die_like_the_reports( $_[0] );
        };
        $file_lived = eval { $reg->secure_path_permissions($file); 1 };
        $dir_lived  = eval { $reg->secure_path_permissions($leaf); 1 };
    }
    ok( $file_lived, 'doctor degrade: securing a file through the doctor path lives when the lock call fails' );
    ok( $dir_lived, 'doctor degrade: securing a directory through the doctor path lives when the lock call fails' );
    my $warning_text = join( "\n", @warnings );
    like( $warning_text, qr/owner-only access was verified/i, 'doctor degrade: each warning records a verified safe ACL' );
}

# A setter failure with a still-broad or unreadable ACL must remain
# fatal, including before a secret-bearing file is accepted for use.
{
    my $home = tempdir( CLEANUP => 1 );
    my ( $reg, $root, $leaf ) = _registry_with_leaf($home);
    my $file = _write_file( File::Spec->catfile( $leaf, 'unsafe.json' ), "secret\n" );
    my @warnings;
    my $acl_reads = 0;
    my $error;
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        local *Developer::Dashboard::PathRegistry::is_real_windows = sub { return 1 };
        local *Developer::Dashboard::PathRegistry::windows_acl_is_owner_only = sub { ++$acl_reads; return 0 };
        local *Developer::Dashboard::PathRegistry::windows_acl_set_owner_only = sub { _die_like_the_reports( $_[0] ) };
        eval { $reg->secure_file_permissions($file); 1 };
        $error = $@;
    }
    like( $error, qr/icacls exited 13312/, 'unsafe ACL: failed owner-only update remains fatal' );
    is( $acl_reads, 2, 'unsafe ACL: permissions are checked again after setter failure' );
    is( scalar @warnings, 0, 'unsafe ACL: no warning claims success for an unverified DACL' );

    my $dir_acl_reads = 0;
    {
        local *Developer::Dashboard::PathRegistry::is_real_windows = sub { return 1 };
        local *Developer::Dashboard::PathRegistry::windows_acl_is_owner_only = sub { ++$dir_acl_reads; return 0 };
        local *Developer::Dashboard::PathRegistry::windows_acl_set_owner_only = sub { _die_like_the_reports( $_[0] ) };
        eval { $reg->secure_dir_permissions($leaf); 1 };
        $error = $@;
    }
    like( $error, qr/icacls exited 13312/, 'unsafe directory ACL: failed owner-only update remains fatal' );
    is( $dir_acl_reads, 2, 'unsafe directory ACL: permissions are checked again before children can be created' );
}

# The control: where the lock CAN be set, the file path applies it
# as today and no warning sounds.
{
    my $home = tempdir( CLEANUP => 1 );
    my ( $reg, $root, $leaf ) = _registry_with_leaf($home);
    my $file = _write_file( File::Spec->catfile( $leaf, 'runtime.json' ), "{\"ok\":1}\n" );

    my @warnings;
    my $setter_calls = 0;
    my $locked       = 0;
    my ( $lived, $returned );
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        local *Developer::Dashboard::PathRegistry::is_real_windows = sub { return 1 };
        local *Developer::Dashboard::PathRegistry::windows_acl_is_owner_only = sub { return $locked };
        local *Developer::Dashboard::PathRegistry::windows_acl_set_owner_only = sub {
            my ($path) = @_;
            $setter_calls++;
            $locked = 1;
            return $path;
        };
        $lived = eval { $returned = $reg->secure_file_permissions($file); 1 };
    }
    ok( $lived, 'file control: securing a runtime file lives when the lock can be set' );
    ok( $setter_calls >= 1, 'file control: the lock is actually applied when it can be set' );
    my $warning_text = join( "\n", @warnings );
    unlike( $warning_text, qr/could not be locked/i, 'file control: no could-not-be-locked warning when the lock is applied' );
}

__END__

=head1 NAME

t/1041-init-acl-file-degrade.t - the file-securing degrade for the
Windows owner-only ACL lock failure (Task 3).

=head1 PURPOSE

Pin that a failed owner-only ACL update is tolerated only when a
fresh ACL read confirms the path is already owner-only. Secure file,
atomic write and doctor paths retain a visible warning for that safe
case; a broad or unverifiable DACL remains fatal. A successful lock
still applies normally without a warning.

=head1 WHY IT EXISTS

The 6.38 CPAN reports show icacls failing while init secures runtime
paths. A warning alone cannot establish that a file holding secrets
is safe. This test preserves startup only when the resulting ACL is
independently verified as owner-only, and pins a fatal result when
the ACL remains broad or cannot be verified.

=head1 WHEN TO USE

When changing the securing paths in PathRegistry (the _apply_*
mechanisms, the secure_* entries, atomic_write_secure), when a new
CPAN report shows the ACL death on a file path, or when the
doctor's repair path changes how it secures paths.

=head1 HOW TO USE

  prove -Ilib t/1041-init-acl-file-degrade.t

The file drives the Windows branch through the same seam t/1012
uses: the Platform helpers PathRegistry imported are replaced, the
setter dies with the reports' own death text, and each securing
path is exercised with a post-failure ACL check. It pins both the
verified-owner-only warning case and the fatal unverified case. A
control block pins that a working lock is still applied silently.

=head1 WHAT USES IT

Developer::Dashboard::PathRegistry's file-securing paths are
implemented against this file under Task 3; Robin implements the
degrade behind it, and the Jenkins proof runs it beside t/1012.

=head1 EXAMPLES

Example 1:

  prove -lv t/1041-init-acl-file-degrade.t

Run the file-securing degrade contract by itself while changing
the securing paths.

Example 2:

  prove -Ilib t/1012-test-mode-acl-gate.t t/1041-init-acl-file-degrade.t

Run the ACL gate and file-security contract together: direct setter
failures and unverified DACLs stay fail-closed.

=head1 EXPECTED STATE

GREEN on the tested branch: verified owner-only ACLs remain usable
with a warning after setter failure, unverified ACLs fail closed,
and a successful setter remains warning-free.

=cut
