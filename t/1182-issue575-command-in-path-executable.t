#!/usr/bin/env perl

use strict;
use warnings;

use Config ();
use Cwd qw(cwd);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';

use Developer::Dashboard::Platform qw(command_in_path command_in_path_direct);
use Developer::Dashboard::CLI::OpenFileRg qw(rg_matching_files);

# Issue 575: Platform command_in_path promises an absolute executable
# path but accepts the first regular file (-f only), so a non-executable
# file earlier in PATH shadows the real tool for every Unix caller, and
# a presence check reports a tool present when nothing runnable stands.
#
# Ruled shape (ticket): on Unix the first executable regular file wins,
# non-executable candidates are skipped, none executable returns undef;
# separator-bearing names judged the same way; Windows PATHEXT and
# command_in_path_direct behaviour preserved (executability there is
# extension and ACL, not a mode bit - -x is not applied blindly); the
# DD-765 cwd and dot guards untouched.
#
# Staging notes. Every PATH here is controlled tempdirs, never the box
# PATH. The Unix cells judge mode bits, so they skip by name on real
# MSWin32, where a mode bit is not the rule. The Windows cells run on
# every leg: on a Unix leg the platform is simulated through the
# standing $OS_NAME seam, and their files are made executable on
# purpose, so the simulation judges PATHEXT order and the direct filter
# without locking in which Windows predicate the fix gates on. The real
# Windows leg is the judge of the true Windows rule (AC2); a skip there
# is not a pass. Unstaged plainly: an effective-uid difference (a file
# executable by its owner but not by this process) cannot be staged
# from one account, and Windows ACL denial is not claimed by the
# ticket at all.

my $root = tempdir( CLEANUP => 1 );
my $sep  = $Config::Config{path_sep};
my $orig = cwd();

sub dir {
    my ($name) = @_;
    my $path = File::Spec->catdir( $root, $name );
    make_path($path);
    return $path;
}

sub stage {
    my ( $dir, $name, $mode, $body ) = @_;
    my $path = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} ( $body // "# stub\n" );
    close $fh or die "close $path: $!";
    chmod $mode, $path or die "chmod $path: $!";
    return $path;
}

my $real_windows = $^O eq 'MSWin32';

SKIP: {
    skip 'Unix mode-bit cells: executability on real MSWin32 is extension and ACL, judged by the Windows cells below', 20
      if $real_windows;

    my $a = dir('a');
    my $b = dir('b');
    my $a_tool = stage( $a, 'tool', 0644 );
    my $b_tool = stage( $b, 'tool', 0755 );

    ok( -f $a_tool && !-x $a_tool, 'premise: the early candidate is a regular file this process cannot execute' );
    ok( -f $b_tool && -x $b_tool,  'premise: the late candidate is executable' );

    {
        local $ENV{PATH} = join $sep, $a, $b;
        is( command_in_path('tool'), $b_tool,
            'a non-executable file earlier in PATH does not shadow the real tool' );
        is( command_in_path_direct('tool'), $b_tool,
            'command_in_path_direct skips the same shadow on Unix' );
    }
    {
        local $ENV{PATH} = $a;
        ok( !defined command_in_path('tool'),
            'only a non-executable candidate standing returns undef, never a path that cannot run' );
        ok( !defined command_in_path_direct('tool'),
            'command_in_path_direct returns undef for the same only-non-executable PATH' );
    }

    # Order guard: executability filters, it does not reorder.
    my $c = dir('c');
    my $c_tool = stage( $c, 'tool', 0755 );
    {
        local $ENV{PATH} = join $sep, $c, $b;
        is( command_in_path('tool'), $c_tool, 'with two executables the first in PATH still wins' );
    }

    # A directory namesake is not a regular file and never counted.
    my $d = dir('d');
    make_path( File::Spec->catdir( $d, 'tool' ) );
    {
        local $ENV{PATH} = join $sep, $d, $b;
        is( command_in_path('tool'), $b_tool, 'a directory namesake earlier in PATH is passed over' );
    }

    # Symlinks are judged by what they point at, as exec would judge them.
    my $e = dir('e');
    my $e_link = File::Spec->catfile( $e, 'tool' );
    symlink $b_tool, $e_link or die "symlink $e_link: $!";
    {
        local $ENV{PATH} = join $sep, $a, $e;
        is( command_in_path('tool'), $e_link,
            'past a non-executable shadow, a symlink to an executable resolves as the link path' );
    }
    my $f = dir('f');
    symlink $a_tool, File::Spec->catfile( $f, 'tool' ) or die "symlink in $f: $!";
    {
        local $ENV{PATH} = $f;
        ok( !defined command_in_path('tool'),
            'a symlink to a non-executable file is not runnable and returns undef' );
    }
    my $g = dir('g');
    symlink File::Spec->catfile( $g, 'gone' ), File::Spec->catfile( $g, 'tool' )
      or die "symlink in $g: $!";
    {
        local $ENV{PATH} = join $sep, $g, $b;
        is( command_in_path('tool'), $b_tool, 'a broken symlink earlier in PATH is passed over' );
    }

    # Execute without read is still executable; -x is the rule, not 0755.
    my $h = dir('h');
    my $h_tool = stage( $h, 'tool', 0111 );
    {
        local $ENV{PATH} = $h;
        is( command_in_path('tool'), $h_tool, 'an execute-only file resolves' );
    }

    # Separator-bearing names judged the same way (requirement 2). PATH
    # holds an empty directory so the fallthrough search can find nothing
    # and fabricate no hit.
    my $empty = dir('empty');
    {
        local $ENV{PATH} = $empty;
        ok( !defined command_in_path($a_tool),
            'a separator-bearing non-executable path returns undef' );
        is( command_in_path($b_tool), $b_tool,
            'a separator-bearing executable path still resolves as itself' );
    }
    {
        my $home = dir('home');
        my $sub  = File::Spec->catdir( $home, 'sub' );
        make_path($sub);
        stage( $sub, 'tool', 0644 );
        chdir $home or die "chdir $home: $!";
        local $ENV{PATH} = $empty;
        ok( !defined command_in_path( File::Spec->catfile( 'sub', 'tool' ) ),
            'a relative separator-bearing non-executable path returns undef' );
        chdir $orig or die "chdir $orig: $!";
    }

    # DD-765 joined with 575: the cwd and dot guards stand, and they do
    # not rescue a PATH whose only candidate cannot run.
    {
        my $home = dir('cwdhome');
        stage( $home, 'tool', 0755 );
        chdir $home or die "chdir $home: $!";
        local $ENV{PATH} = join $sep, '', '.', $b;
        is( command_in_path('tool'), $b_tool,
            'empty and dot PATH entries never resolve the cwd executable (DD-765)' );
        local $ENV{PATH} = join $sep, '', '.', $a;
        ok( !defined command_in_path('tool'),
            'a cwd executable does not rescue a PATH whose only candidate is non-executable' );
        chdir $orig or die "chdir $orig: $!";
    }

    # Presence, not only paths (ticket): only a non-executable rg standing
    # must die with the not-installed message, not proceed to an exec
    # failure. The executable control is a real script answering the
    # no-match exit, so the road itself is proven open.
    my $r = dir('rg-nonexec');
    stage( $r, 'rg', 0644 );
    {
        local $ENV{PATH} = $r;
        my $lived = eval { rg_matching_files( args => [ 'needle', $root ] ); 1 };
        my $error = $@;
        ok( !$lived, 'premise: the rg call does not succeed with nothing runnable standing' );
        like( $error, qr/ripgrep is not installed/,
            'only a non-executable rg dies with the not-installed message' );
    }
    my $r2 = dir('rg-exec');
    stage( $r2, 'rg', 0755, "#!/bin/sh\nexit 1\n" );
    {
        local $ENV{PATH} = join $sep, $r, $r2;
        my @files = rg_matching_files( args => [ 'needle', $root ] );
        is_deeply( \@files, [],
            'past the non-executable shadow the executable rg runs and its no-match stands' );
    }
}

# Windows rule preserved: PATHEXT candidates in PATHEXT order inside a
# directory, directory order across PATH, the extensionless namesake
# still command_in_path's first candidate, and command_in_path_direct
# still refusing everything CreateProcess cannot run directly.
{
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    local $ENV{PATHEXT} = '.BAT;.EXE;.PS1';

    my $a = dir('wa');
    my $b = dir('wb');
    my $a_bat = stage( $a, 'tool.bat', 0755 );
    my $a_exe = stage( $a, 'tool.exe', 0755 );
    {
        local $ENV{PATH} = $a;
        is( command_in_path('tool'), $a_bat,
            'inside one directory PATHEXT order decides: .BAT before .EXE' );
    }
    my $b_bat = stage( $b, 'tool.bat', 0755 );
    unlink $a_bat or die "unlink $a_bat: $!";
    {
        local $ENV{PATH} = join $sep, $a, $b;
        is( command_in_path('tool'), $a_exe,
            'directory order beats extension order across PATH' );
    }

    my $c = dir('wc');
    my $c_bare = stage( $c, 'tool',     0755 );
    my $c_exe  = stage( $c, 'tool.exe', 0755 );
    {
        local $ENV{PATH} = $c;
        is( command_in_path('tool'), $c_bare,
            'command_in_path still takes the extensionless namesake first on Windows' );
        is( command_in_path_direct('tool'), $c_exe,
            'command_in_path_direct skips the extensionless script and returns the .exe' );
    }
    unlink $c_exe or die "unlink $c_exe: $!";
    {
        local $ENV{PATH} = $c;
        ok( !defined command_in_path_direct('tool'),
            'command_in_path_direct returns undef when only the extensionless script stands' );
    }

    my $d = dir('wd');
    my $d_ps1 = stage( $d, 'tool.ps1', 0755 );
    {
        local $ENV{PATH} = $d;
        is( command_in_path('tool'), $d_ps1, 'a PATHEXT .PS1 candidate resolves through command_in_path' );
        ok( !defined command_in_path_direct('tool'),
            'command_in_path_direct still refuses a .PS1 CreateProcess cannot run directly' );
    }

    my $empty = dir('wempty');
    {
        local $ENV{PATH} = $empty;
        is( command_in_path( File::Spec->catfile( $a, 'tool' ) ), $a_exe,
            'a separator-bearing Windows name still expands through PATHEXT' );
        ok( !defined command_in_path( File::Spec->catfile( $b, 'tool.exe' ) ),
            'a name already carrying an extension is not cross-expanded to a sibling extension' );
    }

    {
        my $home = dir('wcwd');
        stage( $home, 'tool.exe', 0755 );
        chdir $home or die "chdir $home: $!";
        local $ENV{PATH} = $empty;
        ok( !defined command_in_path('tool'),
            'the cwd is never searched on Windows either (DD-765)' );
        chdir $orig or die "chdir $orig: $!";
    }
}

# The simulation repair, hostile read: Platform's own rule is that a
# branch touching the real filesystem keys off the real OS, never the
# simulated one. On real Windows with $OS_NAME localized to linux -
# t/84's standing shape - -x is extension-based, so applying the Unix
# mode judgement there loses extensionless and .ps1 candidates that
# _path_candidates deliberately still offers.
SKIP: {
    skip 'simulated-Linux-on-real-Windows cells: only a real MSWin32 leg can judge them', 2
      if !$real_windows;
    local $Developer::Dashboard::Platform::OS_NAME = 'linux';
    my $d    = dir('sim');
    my $stub = stage( $d, 'python', 0755 );
    my $ps1  = stage( $d, 'tool.ps1', 0755 );
    local $ENV{PATH} = $d;
    is( command_in_path('python'), $stub,
        'real Windows under a linux simulation still resolves an extensionless PATH stub' );
    is( command_in_path('tool'), $ps1,
        'real Windows under a linux simulation still resolves a PATHEXT .ps1 candidate' );
}

done_testing();

__END__

=head1 NAME

t/1182-issue575-command-in-path-executable.t - command_in_path rejects non-executable files

=head1 PURPOSE

Pins issue 575: on Unix, Platform command resolution returns the first
executable regular file in PATH, skips non-executable candidates,
directories and broken links, judges symlinks by their target, returns
undef when nothing runnable stands, and judges separator-bearing names
the same way. It also pins the preserved Windows rule - PATHEXT order,
directory order, the extensionless namesake, and the direct-spawn
filter - and the DD-765 cwd and dot guards joined with the new rule.

=head1 WHY IT EXISTS

command_in_path promised an executable path but accepted the first
regular file, so a non-executable file earlier in PATH shadowed the
real tool for every Unix caller and presence checks reported tools
installed when nothing runnable stood. CodeRabbit found it on the 545
pull request; this file is the ticket's own judgement, including the
rg presence road end to end.

=head1 WHEN TO USE

Use this file when changing command_in_path, command_in_path_direct,
the PATHEXT candidate expansion, or any caller that trusts a resolved
path to be runnable.

=head1 HOW TO USE

Run C<prove -lv t/1182-issue575-command-in-path-executable.t>. The
Unix mode-bit cells skip by name on real MSWin32; the Windows cells run
on every leg, simulated through the standing OS_NAME seam off Windows,
and the real Windows leg judges the true Windows rule.

=head1 WHAT USES IT

The repository test suite and the issue 575 proof on every leg.

=head1 EXAMPLES

Example 1:

  prove -lv t/1182-issue575-command-in-path-executable.t

Run the executable-resolution pins by themselves.

=cut
