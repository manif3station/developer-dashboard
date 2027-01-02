#!/usr/bin/env perl
#
# t/1312-issue673-auth-argv-password.t
#
# Issue 673: d2 auth add-user takes the password on the command line
# (CWE-214). On the master this file was written against, the password
# is handed to every main-gate and per-command hook before dispatch
# (bin/d2 runs _run_main_gate_hooks with the full argv), is copied
# into the process title by share/private-cli/_dashboard-core, and on
# Windows stays in the parent bin/d2 argv for the whole run.
#
# THE RULING PINNED HERE (Ryan, 19 Dec 2026, final for this issue).
# Refuse a password on argv entirely: no compatibility path, no
# scrub-and-continue. The refusal happens in bin/d2 BEFORE the
# main-gate hooks, is loud and non-zero, names the stdin and prompt
# forms, and never echoes the refused value; the core refuses again
# for direct helper entry, and the auth process title carries no
# arguments beyond the action. No environment variable route exists
# or is invented. Interactive use prompts no-echo with confirmation
# on a TTY, prompts to STDERR; mismatch, empty and EOF are loud
# non-zero and echo is restored on every exit path. Automation uses
# --password-stdin: stdin is read, exactly one trailing CRLF or LF is
# stripped, an embedded CR or LF is refused, empty is refused, spaces
# are kept. Without the flag and without a TTY the command refuses
# loudly naming --password-stdin and never hangs. Input is UTF-8
# decoded; invalid UTF-8 is loud non-zero; the Auth minimum of 8
# characters judges characters; a non-ASCII password verifies through
# the real verify_user path.
#
# HOW THE CELLS ARE STAGED. Every cell drives the real command path
# (bin/d2, the staged share/private-cli/auth helper, or the core
# directly) in a scratch HOME. A main-gate hook staged in that HOME
# appends its argv and its environment to capture files; the hook is
# proven to fire (cell A) before any cell believes its silence.
# Passwords are dummy canaries, unique per cell, never real. A cell
# that expects the canary NOWHERE scans the whole scratch HOME tree,
# the hook captures, stdout and stderr for the exact string.
# verify_user is exercised in-process against the very store the CLI
# wrote, through the same PathRegistry/FileRegistry/Auth seats the
# product uses (the t/82 pattern). The TTY cells drive util-linux
# script(1) as a staged pty dialogue: input is only sent after the
# prompt has been seen, so a canary standing in the session output
# can only have got there by being echoed. The I4-I6 cells also read
# back the pty's own stty -a report from inside the same session
# after d2 exits, which is where echo restoration (ruling point 3,
# every exit path including interrupt) is judged.

use strict;
use warnings;
use utf8;

use Test::More;
use Cwd qw(abs_path);
use Encode qw(encode_utf8);
use File::Basename qw(dirname);
use File::Find ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use IO::Select ();
use IPC::Open3 qw(open3);
use POSIX qw(WNOHANG);
use Symbol qw(gensym);
use Time::HiRes qw(time sleep);

use lib abs_path( File::Spec->catdir( dirname(__FILE__), '..', 'lib' ) );
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Auth;
use Developer::Dashboard::SessionStore;

my $repo = abs_path( File::Spec->catdir( dirname(__FILE__), '..' ) );
my $lib  = File::Spec->catdir( $repo, 'lib' );
my $d2   = File::Spec->catfile( $repo, 'bin', 'd2' );
my $core = File::Spec->catfile( $repo, 'share', 'private-cli', '_dashboard-core' );
my $perl = $^X;

my $BOUND = 30;

# run_cmd(%args) - run one command bounded, feeding $args{stdin} as
# raw bytes, with HOME set to $args{home}. Returns stdout, stderr,
# exit, signal and timed_out. Nothing here waits unbounded: a child
# that outlives the bound is killed and timed_out says so.
sub run_cmd {
    my (%args) = @_;
    my $command = $args{command} or die 'run_cmd needs a command';
    my $stdin   = defined $args{stdin} ? $args{stdin} : '';
    my ( $in, $out, $err );
    $err = gensym;
    my $pid;
    {
        local $ENV{HOME} = $args{home} if defined $args{home};
        local $ENV{PERL5LIB} = defined $args{perl5lib}
          ? $args{perl5lib}
          : join( $Config::Config{path_sep} // ':',
            $lib, defined $ENV{PERL5LIB} ? $ENV{PERL5LIB} : () );
        $pid = open3( $in, $out, $err, @{$command} );
    }
    binmode $in;
    binmode $out;
    binmode $err;
    print {$in} $stdin;
    close $in;
    my %buf = ( fileno($out) => '', fileno($err) => '' );
    my $sel = IO::Select->new( $out, $err );
    my $deadline  = time() + $BOUND;
    my $timed_out = 0;
    while ( $sel->count ) {
        if ( time() > $deadline ) {
            $timed_out = 1;
            kill 9, $pid;
            last;
        }
        for my $fh ( $sel->can_read(0.2) ) {
            my $chunk = '';
            my $n     = sysread( $fh, $chunk, 4096 );
            if ( !defined $n || $n == 0 ) { $sel->remove($fh); next; }
            $buf{ fileno($fh) } .= $chunk;
        }
    }
    waitpid( $pid, 0 );
    my $status = $?;
    return {
        stdout    => $buf{ fileno($out) },
        stderr    => $buf{ fileno($err) },
        exit      => $status >> 8,
        signal    => $status & 127,
        timed_out => $timed_out,
    };
}

sub run_d2 {
    my (%args) = @_;
    return run_cmd(
        command => [ $perl, "-I$lib", $d2, @{ $args{args} || [] } ],
        stdin   => $args{stdin},
        home    => $args{home},
    );
}

sub slurp_raw {
    my ($path) = @_;
    return undef if !-f $path;
    open my $fh, '<:raw', $path or return undef;
    local $/;
    my $data = <$fh>;
    close $fh;
    return defined $data ? $data : '';
}

sub user_file {
    my ( $home, $username ) = @_;
    return File::Spec->catfile( $home, '.developer-dashboard', 'config',
        'auth', 'users', "$username.json" );
}

# stage_hook($home) - install the main-gate capture hook in a scratch
# HOME and return its argv and environment capture paths.
sub stage_hook {
    my ($home) = @_;
    my $dir = File::Spec->catdir( $home, '.developer-dashboard', 'hooks' );
    make_path($dir);
    my $cap = File::Spec->catfile( $home, 'hook-argv.txt' );
    my $env = File::Spec->catfile( $home, 'hook-env.txt' );
    my $hook = File::Spec->catfile( $dir, '10-capture.sh' );
    open my $fh, '>', $hook or die "Unable to write $hook: $!";
    print {$fh} "#!/bin/sh\n"
      . "printf 'HOOK-RAN\\n' >> '$cap'\n"
      . "for a in \"\$@\"; do printf 'ARGV <%s>\\n' \"\$a\" >> '$cap'; done\n"
      . "env >> '$env'\n";
    close $fh or die "Unable to close $hook: $!";
    chmod 0755, $hook or die "Unable to chmod $hook: $!";
    return ( $cap, $env );
}

sub tree_contains {
    my ( $root, $needle ) = @_;
    my $found = 0;
    File::Find::find(
        {
            no_chdir => 1,
            wanted   => sub {
                return if !-f $_;
                my $data = slurp_raw($_);
                $found = 1 if defined $data && index( $data, $needle ) >= 0;
            },
        },
        $root
    );
    return $found;
}

sub auth_for {
    my ($home) = @_;
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    return Developer::Dashboard::Auth->new( paths => $paths, files => $files );
}

sub verify_ok {
    my ( $home, $username, $password ) = @_;
    my $user = eval {
        auth_for($home)->verify_user(
            username => $username,
            password => $password,
        );
    };
    return $user ? 1 : 0;
}

sub new_home {
    my $home = abs_path( tempdir( CLEANUP => 1 ) );
    my ( $cap, $env ) = stage_hook($home);
    return ( $home, $cap, $env );
}

# -------------------------------------------------------------------
# A. Premises: the staging itself is proven before it is believed.
# -------------------------------------------------------------------
subtest 'A premise: the staged main-gate hook really fires' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $r = run_d2( home => $home, args => ['version'] );
    is( $r->{exit}, 0, 'd2 version exits 0 in the scratch home' );
    my $capture = slurp_raw($cap);
    ok( defined $capture && $capture =~ /^HOOK-RAN$/m,
        'the main-gate hook fired for d2 version' );
    ok( defined $capture && $capture =~ /^ARGV <version>$/m,
        'the hook received the command line as typed' );
    ok( -f $env, 'the hook environment capture was written' );
};

# -------------------------------------------------------------------
# B. A password on argv is refused in bin/d2, before the hooks.
# -------------------------------------------------------------------
subtest 'B argv password refused before hooks, no user, no echo' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $canary = 'canary-673-Bravo-91';
    my $r = run_d2(
        home => $home,
        args => [ 'auth', 'add-user', 'bravo', $canary ],
    );
    isnt( $r->{exit}, 0, 'argv add-user exits non-zero' );
    is( $r->{timed_out}, 0, 'the refusal does not hang' );
    ok( !-e user_file( $home, 'bravo' ), 'no user file was created' );
    ok( !-e $cap,
        'the main-gate hook never ran for the refused attempt (capture file absent)' );
    like( $r->{stderr} . $r->{stdout}, qr/--password-stdin/,
        'the refusal names the --password-stdin form' );
    like( $r->{stderr} . $r->{stdout}, qr/prompt|terminal|tty/i,
        'the refusal names the interactive prompt form' );
    unlike( $r->{stdout}, qr/\Q$canary\E/, 'stdout never echoes the refused password' );
    unlike( $r->{stderr}, qr/\Q$canary\E/, 'stderr never echoes the refused password' );
    ok( !tree_contains( $home, $canary ),
        'the refused password stands nowhere in the scratch home tree' );
};

subtest 'B2 extra arguments are refused the same way' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $canary = 'canary-673-Extra-47';
    my $r = run_d2(
        home => $home,
        args => [ 'auth', 'add-user', 'extra', $canary, 'one-more' ],
    );
    isnt( $r->{exit}, 0, 'add-user with an extra argument exits non-zero' );
    ok( !-e user_file( $home, 'extra' ), 'no user file was created' );
    ok( !-e $cap, 'the main-gate hook never ran for the extra-argument attempt' );
    unlike( $r->{stdout} . $r->{stderr}, qr/\Q$canary\E/,
        'the refused password is not echoed' );
};

subtest 'B3 a refused argv attempt does not replace an existing user' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $first = 'first-673-Charlie-55';
    my $setup = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'charlie', '--password-stdin' ],
        stdin => "$first\n",
    );
    is( $setup->{exit}, 0, 'premise: the stdin road created the user' );
    ok( verify_ok( $home, 'charlie', $first ),
        'premise: the first password verifies' );
    my $before = slurp_raw( user_file( $home, 'charlie' ) );
    ok( defined $before && length $before, 'premise: the user record stands' );
    my $canary = 'canary-673-Charlie-99';
    my $r = run_d2(
        home => $home,
        args => [ 'auth', 'add-user', 'charlie', $canary ],
    );
    isnt( $r->{exit}, 0, 'the argv attempt on an existing user exits non-zero' );
    is( slurp_raw( user_file( $home, 'charlie' ) ), $before,
        'the stored record is byte-for-byte unchanged by the refused attempt' );
    ok( !verify_ok( $home, 'charlie', $canary ),
        'the refused password does not verify afterwards' );
    ok( verify_ok( $home, 'charlie', $first ),
        'the original password still verifies afterwards' );
};

# -------------------------------------------------------------------
# C. Direct entry through the staged helper and the core refuses too.
# -------------------------------------------------------------------
subtest 'C direct helper and core entry refuse an argv password' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $stage = run_d2( home => $home, args => [ 'auth', 'list-users' ] );
    is( $stage->{exit}, 0, 'premise: d2 auth list-users runs in the scratch home' );
    my $helper = File::Spec->catfile( $home, '.developer-dashboard',
        'cli', 'dd', 'auth' );
    ok( -f $helper, 'premise: the auth helper was staged under the home' );

    # A direct entry runs under the library environment the product
    # itself bootstraps; that environment is what the main-gate hook
    # captured when the premise command ran. Without it the staged
    # core dies at compile time on the XS bundle check and this cell
    # would judge nothing.
    my $hook_env = slurp_raw($env);
    my ($product_perl5lib) = defined $hook_env
      ? $hook_env =~ /^PERL5LIB=(.+)$/m
      : ();
    ok( defined $product_perl5lib && length $product_perl5lib,
        'premise: the product-bootstrapped PERL5LIB was captured from the hook environment' );

    my $canary_h = 'canary-673-Helper-31';
    my $rh = run_cmd(
        home     => $home,
        perl5lib => $product_perl5lib,
        command  => [ $perl, $helper, 'add-user', 'helperx', $canary_h ],
    );
    isnt( $rh->{exit}, 0, 'direct helper entry exits non-zero' );
    ok( !-e user_file( $home, 'helperx' ), 'direct helper entry created no user' );
    unlike( $rh->{stdout} . $rh->{stderr}, qr/\Q$canary_h\E/,
        'direct helper entry does not echo the password' );

    my $canary_c = 'canary-673-Core-77';
    my $rc = run_cmd(
        home     => $home,
        perl5lib => $product_perl5lib,
        command  => [ $perl, $core, 'auth', 'add-user', 'corex', $canary_c ],
    );
    isnt( $rc->{exit}, 0, 'direct core entry exits non-zero' );
    ok( !-e user_file( $home, 'corex' ), 'direct core entry created no user' );
    unlike( $rc->{stdout} . $rc->{stderr}, qr/\Q$canary_c\E/,
        'direct core entry does not echo the password' );
};

# -------------------------------------------------------------------
# D. The --password-stdin road works and leaks nothing.
# -------------------------------------------------------------------
subtest 'D --password-stdin creates a verifiable user, canary nowhere' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $canary = 'canary-673-Delta-63';
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'delta', '--password-stdin' ],
        stdin => "$canary\n",
    );
    is( $r->{exit}, 0, '--password-stdin add-user exits 0' );
    like( $r->{stdout}, qr/"username"\s*:\s*"delta"/,
        'stdout reports the created user' );
    unlike( $r->{stdout}, qr/\Q$canary\E/, 'stdout carries no password' );
    unlike( $r->{stderr}, qr/\Q$canary\E/, 'stderr carries no password' );
    ok( -f user_file( $home, 'delta' ), 'the user record was written' );
    ok( verify_ok( $home, 'delta', $canary ),
        'verify_user accepts the stdin password' );
    ok( !verify_ok( $home, 'delta', 'wrong-673-delta-00' ),
        'verify_user refuses a wrong password' );
    my $capture = slurp_raw($cap);
    ok( defined $capture && $capture =~ /^ARGV <--password-stdin>$/m,
        'premise: the hook fired on the stdin road and saw the flag, so its silence about the password is believed' );
    ok( !tree_contains( $home, $canary ),
        'the password stands nowhere in the scratch home tree (record, hook argv, hook env included)' );
};

# -------------------------------------------------------------------
# E. The stdin contract, cell by cell.
# -------------------------------------------------------------------
subtest 'E1 one trailing CRLF is stripped' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $canary = 'canary-673-CRLF-12';
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'crlf', '--password-stdin' ],
        stdin => "$canary\r\n",
    );
    is( $r->{exit}, 0, 'CRLF-terminated stdin is accepted' );
    ok( verify_ok( $home, 'crlf', $canary ),
        'the password verifies without the CRLF' );
    ok( !verify_ok( $home, 'crlf', "$canary\r" ),
        'the CR is not part of the password' );
};

subtest 'E2 a second line is refused' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'twoline', '--password-stdin' ],
        stdin => "canary-673-Two-34\nsecond-line-673\n",
    );
    isnt( $r->{exit}, 0, 'two lines on stdin exit non-zero' );
    ok( !-e user_file( $home, 'twoline' ), 'no user file was created' );
};

subtest 'E3 an embedded CR is refused' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'midcr', '--password-stdin' ],
        stdin => "cana\rcary-673-Mid-5\n",
    );
    isnt( $r->{exit}, 0, 'an embedded CR exits non-zero' );
    ok( !-e user_file( $home, 'midcr' ), 'no user file was created' );
};

subtest 'E4 a final line without a terminator is accepted' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $canary = 'canary-673-NoLF-28';
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'nolf', '--password-stdin' ],
        stdin => $canary,
    );
    is( $r->{exit}, 0, 'unterminated single-line stdin is accepted' );
    ok( verify_ok( $home, 'nolf', $canary ), 'the password verifies' );
};

subtest 'E5 empty stdin is refused' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $r1 = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'emptya', '--password-stdin' ],
        stdin => '',
    );
    isnt( $r1->{exit}, 0, 'empty stdin exits non-zero' );
    ok( !-e user_file( $home, 'emptya' ), 'no user file for empty stdin' );
    my $r2 = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'emptyb', '--password-stdin' ],
        stdin => "\n",
    );
    isnt( $r2->{exit}, 0, 'a lone newline exits non-zero' );
    ok( !-e user_file( $home, 'emptyb' ), 'no user file for a lone newline' );
};

subtest 'E6 the 8-character minimum judges the password' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $short = 'sh0rt-6';
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'shorty', '--password-stdin' ],
        stdin => "$short\n",
    );
    isnt( $r->{exit}, 0, 'a 7-character password exits non-zero' );
    ok( !-e user_file( $home, 'shorty' ), 'no user file for a short password' );
    unlike( $r->{stdout} . $r->{stderr}, qr/\Q$short\E/,
        'the short password is not echoed in the refusal' );
    my $exact = 'exact-8c';
    my $r2 = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'exact8', '--password-stdin' ],
        stdin => "$exact\n",
    );
    is( $r2->{exit}, 0, 'an 8-character password is accepted' );
    ok( verify_ok( $home, 'exact8', $exact ), 'the 8-character password verifies' );
};

subtest 'E7 spaces inside the password are kept exactly' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $canary = ' space pass 673 ';
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'spacey', '--password-stdin' ],
        stdin => "$canary\n",
    );
    is( $r->{exit}, 0, 'a password with leading and trailing spaces is accepted' );
    ok( verify_ok( $home, 'spacey', $canary ),
        'the password verifies with its spaces intact' );
    ok( !verify_ok( $home, 'spacey', 'space pass 673' ),
        'the trimmed password does not verify' );
};

subtest 'E8 invalid UTF-8 on stdin is refused loudly' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $bytes = "canary-\xff\xfe-673-bad\n";
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'badutf', '--password-stdin' ],
        stdin => $bytes,
    );
    isnt( $r->{exit}, 0, 'invalid UTF-8 exits non-zero' );
    ok( !-e user_file( $home, 'badutf' ), 'no user file was created' );
};

subtest 'E9 a non-ASCII password verifies through verify_user' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $canary = 'pässwörd-673-ü';
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'unicode', '--password-stdin' ],
        stdin => encode_utf8("$canary\n"),
    );
    is( $r->{exit}, 0, 'a non-ASCII password is accepted' );
    ok( verify_ok( $home, 'unicode', $canary ),
        'verify_user accepts the non-ASCII password as characters' );
    ok( !tree_contains( $home, encode_utf8($canary) ),
        'the non-ASCII password stands nowhere in the home tree' );
};

subtest 'E10 an extra argument beside --password-stdin is refused' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'extraflag', '--password-stdin', 'one-more' ],
        stdin => "canary-673-XFlag-8\n",
    );
    isnt( $r->{exit}, 0, 'an extra argument beside the flag exits non-zero' );
    ok( !-e user_file( $home, 'extraflag' ), 'no user file was created' );
};

subtest 'E11 a doubled terminator is refused (exactly one is stripped)' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'dblf', '--password-stdin' ],
        stdin => "canary-673-Dbl-16\n\n",
    );
    isnt( $r->{exit}, 0, 'a doubled LF terminator exits non-zero' );
    ok( !-e user_file( $home, 'dblf' ), 'no user file for a doubled LF' );
    my $r2 = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'dbcrlf', '--password-stdin' ],
        stdin => "canary-673-DbCRLF-9\r\n\r\n",
    );
    isnt( $r2->{exit}, 0, 'a doubled CRLF terminator exits non-zero' );
    ok( !-e user_file( $home, 'dbcrlf' ), 'no user file for a doubled CRLF' );
};

# -------------------------------------------------------------------
# F. No flag and no TTY: loud refusal, never a hang.
# -------------------------------------------------------------------
subtest 'F no flag and no TTY refuses naming --password-stdin' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $r = run_d2(
        home  => $home,
        args  => [ 'auth', 'add-user', 'noflag' ],
        stdin => '',
    );
    is( $r->{timed_out}, 0, 'the command does not hang waiting on a pipe' );
    isnt( $r->{exit}, 0, 'username-only on a pipe exits non-zero' );
    like( $r->{stderr} . $r->{stdout}, qr/--password-stdin/,
        'the refusal names --password-stdin' );
    ok( !-e user_file( $home, 'noflag' ), 'no user file was created' );
};

# -------------------------------------------------------------------
# G. Neighbours that must stay green: replace and 573 revocation.
# -------------------------------------------------------------------
subtest 'G1 module-level replace: new password cuts the old one' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $auth = auth_for($home);
    $auth->add_user( username => 'neigh', password => 'neigh-first-673' );
    ok( verify_ok( $home, 'neigh', 'neigh-first-673' ),
        'premise: the first password verifies' );
    $auth->add_user( username => 'neigh', password => 'neigh-second-673' );
    ok( !verify_ok( $home, 'neigh', 'neigh-first-673' ),
        'after replace the old password no longer verifies' );
    ok( verify_ok( $home, 'neigh', 'neigh-second-673' ),
        'after replace the new password verifies' );
};

subtest 'G2 573 neighbour: revoke-sessions cuts a standing session' => sub {
    my ( $home, $cap, $env ) = new_home();
    my $auth = auth_for($home);
    $auth->add_user( username => 'revokee', password => 'revokee-673-pass' );
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session = $sessions->create(
        username    => 'revokee',
        role        => 'helper',
        remote_addr => '127.0.0.1',
    );
    ok( $auth->session_stands( $session, strict => 1 ),
        'premise: the minted session stands before the revoke' );
    my $r = run_d2(
        home => $home,
        args => [ 'auth', 'revoke-sessions', 'revokee' ],
    );
    is( $r->{exit}, 0, 'd2 auth revoke-sessions exits 0' );
    ok( !$auth->session_stands( $session, strict => 1 ),
        'the session no longer stands after the revoke' );
    ok( verify_ok( $home, 'revokee', 'revokee-673-pass' ),
        'the account itself survives the revoke and still verifies' );
};

subtest 'G3 list-users shows the account without password material' => sub {
    my ( $home, $cap, $env ) = new_home();
    auth_for($home)->add_user( username => 'listed', password => 'listed-673-pass' );
    my $r = run_d2( home => $home, args => [ 'auth', 'list-users' ] );
    is( $r->{exit}, 0, 'list-users exits 0' );
    like( $r->{stdout}, qr/"username"\s*:\s*"listed"/, 'the user is listed' );
    unlike( $r->{stdout}, qr/password_hash|salt/,
        'no password material is printed (573 public shape stands)' );
};

# -------------------------------------------------------------------
# H. The documented form: no <password> argv form left standing.
# -------------------------------------------------------------------
subtest 'H help and documentation carry no argv password form' => sub {
    for my $rel (
        'bin/d2',
        'lib/Developer/Dashboard/CLI/Help.pm',
        'lib/Developer/Dashboard.pm',
        'lib/Developer/Dashboard/Guide/Errors.pod',
        'README.md',
      )
    {
        my $text = slurp_raw( File::Spec->catfile( $repo, split( m{/}, $rel ) ) );
        ok( defined $text, "premise: $rel is readable" );
        unlike( $text, qr/auth add-user <username> <password>/,
            "$rel no longer documents the argv password form" );
    }
    my $ps1_rel = 'integration/windows/run-strawberry-smoke.ps1';
    my $ps1 = slurp_raw( File::Spec->catfile( $repo, split( m{/}, $ps1_rel ) ) );
    ok( defined $ps1, "premise: $ps1_rel is readable" );
    my @adduser_lines = grep { /add-user/ } split( /\n/, $ps1 // '' );
    ok( scalar @adduser_lines >= 1,
        'premise: the Windows smoke script really carries an add-user invocation to judge' );
    for my $line (@adduser_lines) {
        like( $line, qr/--password-stdin/,
            'the Windows smoke add-user line uses --password-stdin, not an argv password' );
        unlike( $line, qr/smoke-pass-123/,
            'the Windows smoke add-user line carries no password in its logged label or its command' );
    }
    my ( $home, $cap, $env ) = new_home();
    my $r = run_d2( home => $home, args => [ 'help', 'auth', 'add-user' ] );
    like( $r->{stdout} . $r->{stderr}, qr/--password-stdin/,
        'd2 help auth add-user names --password-stdin' );
    unlike( $r->{stdout} . $r->{stderr}, qr/<password>/,
        'd2 help auth add-user shows no <password> argument' );
};

# -------------------------------------------------------------------
# I. The TTY road, driven through a staged pty dialogue (script(1)).
# A named skip here is never a pass: where no pty staging exists,
# these cells do not judge, and the record says so.
# -------------------------------------------------------------------
my $script_bin;
for my $dir ( File::Spec->path ) {
    my $candidate = File::Spec->catfile( $dir, 'script' );
    if ( -x $candidate ) { $script_bin = $candidate; last; }
}
my $pty_ok = 0;
if ( $script_bin && $^O ne 'MSWin32' ) {
    my $probe = run_cmd(
        command => [ $script_bin, '-qec', 'true', '/dev/null' ],
        home    => abs_path( tempdir( CLEANUP => 1 ) ),
    );
    $pty_ok = ( $probe->{exit} == 0 && !$probe->{timed_out} ) ? 1 : 0;
}

# run_tty_dialogue(%args) - drive d2 under script(1). Each step waits
# until $step->{wait_for} has appeared in the session output SINCE
# the previous step's match (a scan offset is kept across steps), then
# sends $step->{send}. The offset matters: two steps waiting for the
# same prompt shape (password, then confirmation) must each be
# satisfied by a fresh printing of the prompt - text already in the
# buffer from the first prompt cannot satisfy the second step.
# With close_after_prompt, the input is closed
# as soon as the first prompt appears (the EOF cell). A caller may
# pass command_line to run a wrapped command in the pty instead of
# the bare d2 invocation (the echo cells do, see below).
sub run_tty_dialogue {
    my (%args) = @_;
    my $cmdline = $args{command_line}
      // join ' ', map { "'$_'" } ( $perl, "-I$lib", $d2, @{ $args{args} } );
    my ( $in, $out, $err );
    $err = gensym;
    my $pid;
    {
        local $ENV{HOME} = $args{home};
        local $ENV{PERL5LIB} = join( $Config::Config{path_sep} // ':',
            $lib, defined $ENV{PERL5LIB} ? $ENV{PERL5LIB} : () );
        $pid = open3( $in, $out, $err,
            $script_bin, '-qec', $cmdline, '/dev/null' );
    }
    binmode $in;
    binmode $out;
    binmode $err;
    my $output    = '';
    my $errbuf    = '';
    my $timed_out = 0;
    my $deadline  = time() + $BOUND;
    my $sel = IO::Select->new( $out, $err );
    my @steps = @{ $args{steps} || [] };
    my $closed = 0;
    my $scan_from = 0;
    while (1) {
        if ( time() > $deadline ) { $timed_out = 1; kill 9, $pid; last; }
        my @ready = $sel->can_read(0.2);
        for my $fh (@ready) {
            my $chunk = '';
            my $n = sysread( $fh, $chunk, 4096 );
            if ( !defined $n || $n == 0 ) { $sel->remove($fh); next; }
            if ( fileno($fh) == fileno($out) ) { $output .= $chunk; }
            else                              { $errbuf .= $chunk; }
        }
        if ( !$closed && @steps
            && substr( $output, $scan_from ) =~ $steps[0]{wait_for} )
        {
            $scan_from += $+[0];
            my $step = shift @steps;
            if ( $step->{send} ) {
                print {$in} $step->{send};
            }
            if ( $step->{close} ) {
                close $in;
                $closed = 1;
            }
        }
        if ( !$closed && !@steps && $args{close_when_idle} ) {
            close $in;
            $closed = 1;
        }
        last if !$sel->count && !@steps;
        if ( !$sel->count && @steps ) {
            # Output ended while a step is still waiting: the dialogue
            # is over and the step's premise failed; stop waiting.
            $timed_out = 0;
            last;
        }
    }
    close $in if !$closed;
    waitpid( $pid, 0 );
    my $status = $?;
    return {
        output     => $output,
        stderr     => $errbuf,
        exit       => $status >> 8,
        timed_out  => $timed_out,
        steps_left => scalar @steps,
    };
}

# run_tty_echo_dialogue(%args) - like run_tty_dialogue, but d2 runs
# inside a shell wrapper in the same pty session: the wrapper traps
# INT (so an interrupt that kills d2 does not take the wrapper down
# with it; the trap is reset in the child, so d2 still sees the
# signal with its own disposition), and when d2 exits it writes
# d2's exit code and the pty's own stty -a report to a capture file
# in the scratch HOME. stty reads the terminal settings from its
# stdin, which is still that pty, so the capture reads back the
# echo state the dialogue left behind in the very terminal the
# user typed into - the only place echo restoration can be judged.
# Returns run_tty_dialogue's result plus d2_exit (d2's own exit
# code from the capture, not the wrapper's) and echo_on (1, 0, or
# undef when the capture holds no readable stty report).
sub run_tty_echo_dialogue {
    my (%args) = @_;
    my $echo_file = File::Spec->catfile( $args{home}, 'echo-state-673.txt' );
    my $d2cmd = join ' ', map { "'$_'" } ( $perl, "-I$lib", $d2, @{ $args{args} } );
    my $wrapper = "trap ':' INT; $d2cmd; rc=\$?; { echo \"d2exit=\$rc\"; stty -a; } > '$echo_file' 2>&1";
    my $r = run_tty_dialogue( %args, command_line => $wrapper );
    my $capture = slurp_raw($echo_file);
    my ( $d2_exit, $echo_on );
    if ( defined $capture && $capture =~ /^d2exit=(\d+)$/m ) {
        $d2_exit = $1 + 0;
        if    ( $capture =~ /(?:^|[\s;])-echo(?:[\s;]|$)/ ) { $echo_on = 0; }
        elsif ( $capture =~ /(?:^|[\s;])echo(?:[\s;]|$)/ )  { $echo_on = 1; }
    }
    return { %$r, d2_exit => $d2_exit, echo_on => $echo_on };
}

SKIP: {
    skip 'no working util-linux script(1) pty staging on this seat - TTY cells named, not judged, and this skip is not a pass', 6
      if !$pty_ok;

    subtest 'I1 TTY prompt with confirmation creates the user, no echo' => sub {
        my ( $home, $cap, $env ) = new_home();
        my $canary = 'tty-pass-673-Ione';
        my $r = run_tty_dialogue(
            home => $home,
            args => [ 'auth', 'add-user', 'ttyone' ],
            steps => [
                { wait_for => qr/password\s*:/i, send => "$canary\n" },
                { wait_for => qr/password\s*:/i, send => "$canary\n" },
            ],
            close_when_idle => 1,
        );
        is( $r->{timed_out}, 0, 'the TTY dialogue does not hang' );
        is( $r->{exit}, 0, 'TTY add-user exits 0' );
        like( $r->{output}, qr/password\s*:/i,
            'premise: a password prompt was really shown (the usage line names <password> but is not a prompt, so the prompt shape is pinned with its colon)' );
        is( $r->{steps_left}, 0,
            'premise: both prompt steps were consumed by real prompts' );
        unlike( $r->{output}, qr/\Q$canary\E/,
            'the typed password is never echoed to the terminal' );
        ok( -f user_file( $home, 'ttyone' ), 'the user was created' );
        ok( verify_ok( $home, 'ttyone', $canary ),
            'the prompted password verifies' );
    };

    subtest 'I2 TTY confirmation mismatch is refused' => sub {
        my ( $home, $cap, $env ) = new_home();
        my $r = run_tty_dialogue(
            home => $home,
            args => [ 'auth', 'add-user', 'ttytwo' ],
            steps => [
                { wait_for => qr/password\s*:/i, send => "tty-pass-673-Itwo\n" },
                { wait_for => qr/password\s*:/i, send => "tty-pass-673-DIFF\n" },
            ],
            close_when_idle => 1,
        );
        is( $r->{steps_left}, 0,
            'premise: both prompt steps were consumed by real prompts (without a prompt this cell judges nothing)' );
        is( $r->{timed_out}, 0, 'the mismatch dialogue does not hang' );
        isnt( $r->{exit}, 0, 'a mismatched confirmation exits non-zero' );
        ok( !-e user_file( $home, 'ttytwo' ), 'no user file was created' );
    };

    subtest 'I3 TTY EOF at the prompt is refused, no hang' => sub {
        my ( $home, $cap, $env ) = new_home();
        my $r = run_tty_dialogue(
            home => $home,
            args => [ 'auth', 'add-user', 'ttythree' ],
            steps => [
                { wait_for => qr/password\s*:/i, close => 1 },
            ],
        );
        is( $r->{steps_left}, 0,
            'premise: the prompt step was consumed by a real prompt (without a prompt this cell judges nothing)' );
        is( $r->{timed_out}, 0, 'EOF at the prompt does not hang' );
        isnt( $r->{exit}, 0, 'EOF at the prompt exits non-zero' );
        ok( !-e user_file( $home, 'ttythree' ), 'no user file was created' );
    };

    subtest 'I4 TTY success restores terminal echo afterwards' => sub {
        my ( $home, $cap, $env ) = new_home();
        my $canary = 'tty-pass-673-I4echo';
        my $r = run_tty_echo_dialogue(
            home => $home,
            args => [ 'auth', 'add-user', 'ttyfour' ],
            steps => [
                { wait_for => qr/password\s*:/i, send => "$canary\n" },
                { wait_for => qr/password\s*:/i, send => "$canary\n" },
            ],
            close_when_idle => 1,
        );
        is( $r->{steps_left}, 0,
            'premise: both prompt steps were consumed by real prompts (without a prompt this cell judges nothing)' );
        ok( defined $r->{d2_exit} && defined $r->{echo_on},
            'premise: the wrapper read back the exit code and the pty echo state in the same session' );
        is( $r->{timed_out}, 0, 'the success dialogue does not hang' );
        is( $r->{d2_exit}, 0, 'TTY add-user exits 0' );
        ok( -f user_file( $home, 'ttyfour' ), 'the user was created' );
        ok( verify_ok( $home, 'ttyfour', $canary ),
            'the prompted password verifies' );
        unlike( $r->{output}, qr/\Q$canary\E/,
            'the typed password is never echoed to the terminal' );
        is( $r->{echo_on}, 1,
            'echo is back on in the pty after the success dialogue (ruling point 3: restored on every exit path)' );
    };

    subtest 'I5 TTY mismatch restores terminal echo afterwards' => sub {
        my ( $home, $cap, $env ) = new_home();
        my $r = run_tty_echo_dialogue(
            home => $home,
            args => [ 'auth', 'add-user', 'ttyfive' ],
            steps => [
                { wait_for => qr/password\s*:/i, send => "tty-pass-673-I5one\n" },
                { wait_for => qr/password\s*:/i, send => "tty-pass-673-I5two\n" },
            ],
            close_when_idle => 1,
        );
        is( $r->{steps_left}, 0,
            'premise: both prompt steps were consumed by real prompts (without a prompt this cell judges nothing)' );
        ok( defined $r->{d2_exit} && defined $r->{echo_on},
            'premise: the wrapper read back the exit code and the pty echo state in the same session' );
        is( $r->{timed_out}, 0, 'the mismatch dialogue does not hang' );
        ok( defined $r->{d2_exit} && $r->{d2_exit} != 0,
            'a mismatched confirmation exits non-zero' );
        ok( !-e user_file( $home, 'ttyfive' ), 'no user file was created' );
        is( $r->{echo_on}, 1,
            'echo is back on in the pty after the mismatch dialogue (ruling point 3: restored on every exit path)' );
    };

    subtest 'I6 SIGINT at the prompt restores terminal echo' => sub {
        my ( $home, $cap, $env ) = new_home();
        my $r = run_tty_echo_dialogue(
            home => $home,
            args => [ 'auth', 'add-user', 'ttysix' ],
            steps => [
                { wait_for => qr/password\s*:/i, send => "\x03" },
            ],
        );
        is( $r->{steps_left}, 0,
            'premise: the prompt step was consumed by a real prompt (without a prompt this cell judges nothing)' );
        ok( defined $r->{d2_exit} && defined $r->{echo_on},
            'premise: the wrapper read back the exit code and the pty echo state in the same session' );
        is( $r->{timed_out}, 0, 'the interrupt dialogue does not hang' );
        ok( defined $r->{d2_exit} && $r->{d2_exit} != 0,
            'an interrupted add-user exits non-zero' );
        ok( !-e user_file( $home, 'ttysix' ), 'no user file was created' );
        is( $r->{echo_on}, 1,
            'echo is back on in the pty after SIGINT at the prompt (ruling point 3: restored on every exit path, interrupt included)' );
    };
}

done_testing;

__END__

=pod

=head1 NAME

t/1312-issue673-auth-argv-password.t - issue 673 pins: no password on argv for d2 auth add-user

=head1 PURPOSE

Pin the ruled contract for issue 673 (CWE-214): a password is never
accepted on the d2 auth add-user command line, never reaches a hook,
and never stands in a process title, a stored record or any file in
the user's home; the password arrives only by a no-echo TTY prompt
with confirmation or by --password-stdin under an exact stdin
contract, and existing replace and session-revocation behaviour is
unchanged.

=head1 WHY IT EXISTS

The argv form handed the password to every main-gate and per-command
hook before dispatch and copied it into the process title, so any
local process or hook could read a live credential. These pins exist
so the ruled refusal and the two safe roads are judged by behaviour
at the real command path, not by reading the implementation.

=head1 WHEN TO USE

Run this file when changing bin/d2's pre-hook argument handling, the
auth helper or core add-user grammar, the stdin or prompt password
roads, or the auth help text. Run it before and after such a change:
on the unfixed code the 673 cells are red for the reasons named in
each cell, and the premise and neighbour cells stay green.

=head1 HOW TO USE

  prove -l t/1312-issue673-auth-argv-password.t

Each cell stages a scratch HOME with a capture hook, drives the real
command, and asserts on exit codes, files, hook captures and the real
verify_user path. The TTY cells need util-linux script(1); where it
is absent they skip by name and judge nothing.

=head1 WHAT USES IT

The issue 673 TDD branch uses it as the pin set Faye attacks and
Owen implements against; the auth coverage in t/1037 and the CLI
smoke in t/05 use the same --password-stdin road for their own
add-user callers.

=head1 EXAMPLES

Example 1:

  prove -lv t/1312-issue673-auth-argv-password.t

Run the pins verbosely to see each cell's verdict and reasons.

Example 2:

  prove -l t/1312-issue673-auth-argv-password.t t/1037-auth-load-path.t t/05-cli-smoke.t

Run the pins together with the updated in-tree callers.

=cut
