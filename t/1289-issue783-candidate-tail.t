use strict;
use warnings;

# Issue 783: runtime_layer_root_for in xlib/Ps1Engine.h leaks every
# candidate string after an early match. P3 hygiene, no user-visible
# effect (per-prompt short-lived process); P3 hygiene ruled into
# 6.59 before build 34 by Michael about 13:41 GMT 21 Dec 2026.
#
# Deciding instrument, named with its limits (AC1/AC3): the real C
# header is compiled into a harness whose malloc/calloc/realloc/free
# are tracked exactly (every allocation the header makes goes through
# those four; verified by read). Live-allocation delta across one call,
# after the caller frees the result it owns, must be zero on every
# road. A double free or a free of a pointer the tracker never handed
# out is counted, not passed to the CRT; freed memory is poisoned and
# the result is re-read after allocation churn, so a result the fix
# freed under the caller does not green. This is the valgrind /
# sanitiser equivalent for this function and it runs where neither is
# installed; its limit is that it judges the header's own allocations
# only, not libc internals, and a use after free that neither poisons
# the result nor double-frees is outside it. The harness compiles the
# header against the plain CRT, never perl.h: proof 1604 showed
# perl.h on Windows retargeting printf, getenv, stat and the rest to
# interpreter win32_* symbols a standalone harness cannot link, so
# all 62 leak cells skipped there. The header's only Perl name is
# Stat_t, supplied here as the CRT's own struct stat so buffer and
# stat call are one type on every leg (production's perl.h Stat_t
# pairing is judged by the XS build and the 585 pins, not here), and
# the two-argument mkdir perl.h gives Windows is shimmed to _mkdir,
# with lstat, geteuid and flock shimmed likewise for roads no cell
# here exercises (no link is staged, no metadata or lock road runs;
# production's win32 forms are judged by the XS proofs).
# Where the harness still cannot build, the cells are named skips,
# never passes. Repeated calls in one process stand in for the
# embedder check: 200 matching calls, delta zero.
#
# The check is at the function, not over a whole ps1 run: a run's
# exit report cannot separate this tail from every other allocation
# the short-lived process lawfully leaves to exit, while the delta
# across the call names this function exactly.
#
# Candidate counts are premises printed by the harness from the real
# builder functions, so a staging collapse (no tail to leak) reds the
# premise instead of greening the leak cell vacuously.

use Config ();
use Cwd ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp ();
use Test::More;
use FindBin qw($Bin);

my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

# Requirement 4: the comment admitting the leak goes with the leak.
my $header = do {
    open my $fh, '<', File::Spec->catfile( $repo, 'xlib', 'Ps1Engine.h' ) or die $!;
    local $/;
    <$fh>;
};

# Scenarios: [name, path-key, expected-key-or-empty, repeats,
#             optional home-key, cwd-key, env,home,ancestor counts,
#             optional env layer keys in order]
# Keys resolved after staging below.
my @scenarios = (
    [ 'env first match, whole tail behind it',      'env1x',    'env1',    1 ],
    [ 'exact strcmp match on second env layer',     'env2',     'env2',    1 ],
    [ 'home alias match',                           'd2x',      'd2',      1 ],
    [ 'home primary match, duplicate and ancestors behind it', 'homex', 'homedd', 1 ],
    [ 'shallow ancestor match, deep ancestor behind it',       'ancax', 'anca',   1 ],
    [ 'last candidate match, empty tail control',   'ancbx',    'ancb',    1 ],
    [ 'no match',                                   'elsex',    '',        1 ],
    [ 'sibling prefix is no match',                 'evilx',    '',        1 ],
    [ 'empty path early return',                    'empty',    '',        1 ],
    [ 'NULL path early return',                     'null',     '',        1 ],
    [ '200 matching calls in one process',          'homex',    'homedd',  200 ],
    # Nora attack fault 1: no existing home layer at all (nh=0 in the
    # premise), so only the home_runtime_path push can match a path
    # under the not-yet-created home .developer-dashboard. Dropping
    # that push greens every cell above and reds this result cell.
    # Two ancestors stand behind it, so the tail leak is judged too.
    [ 'nonexistent home runtime match, ancestors behind it',
      'home2x', 'home2dd', 1, 'home2', 'cwd2', '2,0,2' ],
    # CodeRabbit, PR813: every cell above has at most one DISTINCT
    # candidate root matching the path (the home duplicate is the
    # same string), so a last-match-wins road - match branch keeping
    # free(result) but losing its break - greens them all while
    # choosing a different layer. Here two distinct roots both
    # contain the path, the second nested inside the first, so the
    # first must win; and in the reverse order the nested root,
    # standing first, must win too, so order is judged, never depth.
    # Each carries its own env layers, since the loop otherwise
    # fixes one env value for every scenario.
    [ 'nested env layer behind its outer, first distinct match wins',
      'nestedx', 'env1', 1, undef, undef, '2,2,2', [ 'env1', 'nested' ] ],
    [ 'nested env layer before its outer, first distinct match wins',
      'nestedx', 'nested', 1, undef, undef, '2,2,2', [ 'nested', 'env1' ] ],
    # Nora attack: those two judge only the inside branch, since
    # nested/x is a descendant of both roots. The function has a
    # second match branch with its own break, the strcmp exact one,
    # and an exact-only last-match road greened every cell above
    # because no later candidate contains the only exact root. So
    # the path is the nested root itself, both orders: exact first
    # must win over the distinct outer root that contains it, and
    # the containing outer standing first must win too. Path and
    # env entry are the same string, so strcmp is exact on every leg.
    [ 'exact nested root before its containing outer, first match wins',
      'nested', 'nested', 1, undef, undef, '2,2,2', [ 'nested', 'env1' ] ],
    [ 'containing outer before the exact nested root, first match wins',
      'nested', 'env1', 1, undef, undef, '2,2,2', [ 'env1', 'nested' ] ],
);

# Plan: 1 comment + 2 tracker selftest + 2 harness argv guards + per scenario 5
# (counts premise, exit, result, delta zero, no tracker errors).
plan tests => 1 + 2 + 2 + 5 * scalar @scenarios;

ok( $header !~ /leak for the process lifetime/,
    'the comment admitting the candidate-tail leak is gone' );

my $tmp = File::Temp->newdir;
my $base = Cwd::abs_path("$tmp") // "$tmp";
my $home = File::Spec->catdir( $base, 'home' );
my %p = (
    env1   => File::Spec->catdir( $base, 'env1' ),
    env2   => File::Spec->catdir( $base, 'env2' ),
    d2     => File::Spec->catdir( $home, '.d2' ),
    homedd => File::Spec->catdir( $home, '.developer-dashboard' ),
    anca   => File::Spec->catdir( $home, 'a', '.developer-dashboard' ),
    ancb   => File::Spec->catdir( $home, 'a', 'b', '.developer-dashboard' ),
);
my $cwd = File::Spec->catdir( $home, 'a', 'b', 'c' );
make_path( $_ ) for values %p, $cwd, File::Spec->catdir( $base, 'elsewhere' );
$p{env1x} = File::Spec->catfile( $p{env1}, 'x' );
$p{nested} = File::Spec->catdir( $p{env1}, 'nested' );
make_path( $p{nested} );
$p{nestedx} = File::Spec->catfile( $p{nested}, 'x' );
$p{d2x}   = File::Spec->catfile( $p{d2}, 'x' );
$p{homex} = File::Spec->catfile( $p{homedd}, 'state', 'x' );
$p{ancax} = File::Spec->catfile( $p{anca}, 'x' );
$p{ancbx} = File::Spec->catfile( $p{ancb}, 'x' );
$p{elsex} = File::Spec->catfile( $base, 'elsewhere', 'x' );
$p{evilx} = File::Spec->catfile( $home, '.developer-dashboard-evil', 'x' );
$p{empty} = '';
$p{null}  = '__NULL__';
# Second home with NO .developer-dashboard and NO .d2: the home
# runtime candidate is the not-yet-created primary, unmasked.
$p{home2}   = File::Spec->catdir( $base, 'home-no-layer' );
$p{cwd2}    = File::Spec->catdir( $p{home2}, 'a', 'b', 'c' );
$p{home2dd} = File::Spec->catdir( $p{home2}, '.developer-dashboard' );
$p{home2x}  = File::Spec->catfile( $p{home2dd}, 'state', 'x' );
make_path( $p{cwd2},
    File::Spec->catdir( $p{home2}, 'a', '.developer-dashboard' ),
    File::Spec->catdir( $p{home2}, 'a', 'b', '.developer-dashboard' ) );

# Nora attack fault 2: every external command runs list-form, no
# shell at all, so a TMPDIR (or repo, or CORE) path carrying spaces
# is one argument, never a build failure that skips the leak cells
# on a leg that could judge them. Output goes through a file so
# stdout and stderr are both kept without a pipe to deadlock.
sub run_list {
    my (@cmd) = @_;
    die 'run_list needs a command' if !@cmd || !defined $cmd[0] || !length $cmd[0];
    my $log = File::Temp->new;
    my $logpath = "$log";
    close $log;
    my $rc;
    {
        open my $save_out, '>&', \*STDOUT or die $!;
        open my $save_err, '>&', \*STDERR or die $!;
        open STDOUT, '>', $logpath or die $!;
        open STDERR, '>&', \*STDOUT or die $!;
        $rc = system { $cmd[0] } @cmd;
        open STDOUT, '>&', $save_out or die $!;
        open STDERR, '>&', $save_err or die $!;
    }
    open my $lfh, '<', $logpath or die $!;
    local $/;
    my $out = <$lfh>;
    close $lfh;
    return ( $out // '', $rc );
}

# Config cc is a command, not a bare program name: it can carry a
# wrapper and flags ("ccache gcc", "gcc -m64", "zig cc"), and taking
# only its first word drops the rest, so the harness builds with the
# wrong compiler or not at all and the leak cells skip on a leg that
# could judge them. Split it into argv keeping every word, honouring
# quotes around a path with spaces. Text::ParseWords::shellwords is
# not used: it eats backslashes, turning a Windows
# C:\Strawberry\c\bin\gcc.exe into C:Strawberrycbingcc.exe.
# A quote is special only where it can mean quoting. An apostrophe
# inside a word is a name, not a quote opener: unquoted
# C:\Users\O'Brien\gcc.exe and /home/o'brien/gcc must survive whole,
# so a single quote opens only at the start of a token or straight
# after = or , (as in -DNAME='a b'), and only when it closes. A
# double quote, which no Windows path can carry, opens wherever it
# closes, so -I"/opt/my inc" works too. An unmatched quote of either
# kind is a literal character; it never truncates the token, and a
# compiler that then cannot be found is the named skip below.
# A quoted-empty token ("" or '' in cc) is dropped: an empty
# argument names no compiler, flag or input here, and keeping it
# as the first token tripped run_list's internal empty-command die
# and broke the plan instead of judging or named-skipping. A token
# that is only partly quoted-empty (-DNAME="") is non-empty and
# survives whole; cc left with no tokens at all is the named skip.
sub compiler_argv {
    my ($s) = @_;
    $s //= '';
    my @argv;
    my $i = 0;
    while ( $i < length $s ) {
        $i++ while $i < length $s && substr( $s, $i, 1 ) =~ /\s/;
        last if $i >= length $s;
        my $token = '';
        my $seen  = 0;
        while ( $i < length $s && substr( $s, $i, 1 ) !~ /\s/ ) {
            my $ch = substr( $s, $i, 1 );
            my $opens = $ch eq '"'
                || ( $ch eq "'" && ( !$seen || $token =~ /[=,]$/ ) );
            if ($opens) {
                my $close = index( $s, $ch, $i + 1 );
                if ( $close >= 0 ) {
                    $token .= substr( $s, $i + 1, $close - $i - 1 );
                    $i = $close + 1;
                    $seen = 1;
                    next;
                }
            }
            $token .= $ch;
            $i++;
            $seen = 1;
        }
        push @argv, $token if $seen && length $token;
    }
    return @argv;
}

my $c = <<'C';
/* Plain CRT only, no perl.h: see the file header. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdarg.h>
#include <ctype.h>
#include <math.h>
#include <time.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <dirent.h>
#ifndef _WIN32
#include <pwd.h>
#include <sys/wait.h>
#endif
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/file.h>
#ifdef _WIN32
#include <direct.h>
#define mkdir(path, mode) _mkdir(path)
#ifndef S_ISLNK
#define S_ISLNK(mode) 0
#endif
/* Roads no cell exercises, shimmed so the whole header links plain:
   no link is staged (lstat as stat), CRT st_uid is 0 (geteuid 0),
   and no lock road runs (flock a no-op). */
#define lstat(path, st) stat(path, st)
static int geteuid(void) { return 0; }
#ifndef LOCK_EX
#define LOCK_EX 2
#endif
static int flock(int fd, int operation) { (void)fd; (void)operation; return 0; }
#endif
typedef struct stat Stat_t;

typedef struct { void *ptr; size_t size; int live; } Trk;
static Trk trk[262144];
static long trk_n = 0, trk_errors = 0;
static void trk_add(void *ptr, size_t size) {
    if (!ptr) return;
    if (trk_n >= 262144) { trk_errors++; return; }
    trk[trk_n].ptr = ptr; trk[trk_n].size = size; trk[trk_n].live = 1; trk_n++;
}
static Trk *trk_find(void *ptr) {
    for (long i = trk_n - 1; i >= 0; i--) if (trk[i].ptr == ptr && trk[i].live) return &trk[i];
    return NULL;
}
static long trk_live(void) { long n = 0; for (long i = 0; i < trk_n; i++) n += trk[i].live; return n; }
static void *trk_malloc(size_t n) { void *p = malloc(n); trk_add(p, n); return p; }
static void *trk_calloc(size_t a, size_t b) { void *p = calloc(a, b); trk_add(p, a * b); return p; }
static void trk_free(void *ptr) {
    if (!ptr) return;
    Trk *t = trk_find(ptr);
    if (!t) { trk_errors++; return; }   /* double free / foreign pointer */
    memset(ptr, 0xDD, t->size);
    t->live = 0;
    free(ptr);
}
static void *trk_realloc(void *ptr, size_t n) {
    if (!ptr) return trk_malloc(n);
    Trk *t = trk_find(ptr);
    if (!t) { trk_errors++; return NULL; }
    void *p = realloc(ptr, n);
    if (p) { t->live = 0; trk_add(p, n); }
    return p;
}
#undef malloc
#undef calloc
#undef realloc
#undef free
#define malloc  trk_malloc
#define calloc  trk_calloc
#define realloc trk_realloc
#define free    trk_free
#include "Ps1Engine.h"
#undef malloc
#undef calloc
#undef realloc
#undef free

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "selftest") == 0) {
        long before = trk_live();
        void *leaked = trk_malloc(37);
        (void)leaked;
        void *q = trk_malloc(11);
        trk_free(q);
        trk_free(q);                    /* deliberate double free */
        printf("delta=%ld errors=%ld\n", trk_live() - before, trk_errors);
        return 0;
    }
    if (argc != 5) {
        fprintf(stderr, "usage: %s selftest | HOME CWD PATH REPEATS\n", argv[0]);
        return 2;
    }
    char *repeats_end = NULL;
    long repeats_l = strtol(argv[4], &repeats_end, 10);
    if (!*argv[4] || *repeats_end || repeats_l < 1 || repeats_l > 10000) {
        fprintf(stderr, "usage: REPEATS must be a whole number 1..10000\n");
        return 2;
    }
    int repeats = (int)repeats_l;
    Paths paths;
    memset(&paths, 0, sizeof paths);
    paths.home = xstrdup(argv[1]);
    paths.cwd  = xstrdup(argv[2]);
    const char *path = strcmp(argv[3], "__NULL__") == 0 ? NULL : argv[3];

    /* Premise counts from the real builders, freed whole. */
    int ne = 0, nh = 0, na = 0;
    char **e = runtime_layers_from_env(&ne);
    for (int i = 0; i < ne; i++) trk_free(e[i]); trk_free(e);
    char **h = existing_layer_dirs_for(&paths, paths.home, &nh);
    for (int i = 0; i < nh; i++) trk_free(h[i]); trk_free(h);
    char **a = ancestor_runtime_layers_for_scope(&paths, &na);
    for (int i = 0; i < na; i++) trk_free(a[i]); trk_free(a);

    long before = trk_live();
    long errors_before = trk_errors;
    char *result = NULL;
    int unstable = 0;
    for (int i = 0; i < repeats; i++) {
        char *r = runtime_layer_root_for(&paths, path);
        if (!r) { unstable++; continue; }
        if (result && strcmp(result, r) != 0) unstable++;
        if (!result) result = r; else trk_free(r);
    }
    /* Churn: a result freed under the caller was poisoned and its
       block is reused here, so it cannot still read true. */
    void *churn[64];
    for (int i = 0; i < 64; i++) { churn[i] = trk_malloc(128); if (churn[i]) memset(churn[i], 0x5A, 128); else trk_errors++; }
    printf("ne=%d nh=%d na=%d unstable=%d result=%s\n", ne, nh, na, unstable, result ? result : "(null)");
    for (int i = 0; i < 64; i++) trk_free(churn[i]);
    trk_free(result);
    printf("delta=%ld errors=%ld\n", trk_live() - before, trk_errors - errors_before);
    return 0;
}
C

my $cfile = File::Spec->catfile( $base, 'p783.c' );
my $exe   = File::Spec->catfile( $base, $^O eq 'MSWin32' ? 'p783.exe' : 'p783' );
open my $cfh, '>', $cfile or die $!;
print {$cfh} $c;
close $cfh;
# No CORE include and no unresolved-symbol tolerance: a harness that
# needs either is not judging the plain header, and a link failure
# must surface as the named skip below, never a half-linked binary.
my @cc = compiler_argv( $Config::Config{cc} );
my ($build) = @cc
    ? run_list( @cc, "-I" . File::Spec->catdir( $repo, 'xlib' ),
        $cfile, '-o', $exe, '-lm' )
    : ('Config cc names no compiler');

SKIP: {
    skip "C seam harness did not build on this leg, leak cells named unrun never passes: $build",
        2 + 2 + 5 * scalar @scenarios if !-x $exe;

    my ($self) = run_list( $exe, 'selftest' );
    like( $self, qr/\bdelta=1\b/, 'tracker premise: a deliberate leak is counted' );
    like( $self, qr/\berrors=1\b/, 'tracker premise: a deliberate double free is counted' );

    # Q: argv past selftest was read unguarded, so a short call
    # dereferenced NULL instead of naming its usage. A bad repeats
    # count is the same class: zero calls would green every delta
    # vacuously, so it is refused before any cell runs.
    my ( $short, $short_status ) = run_list( $exe, $home );
    ok( $short_status != 0 && $short =~ /usage:/,
        'harness refuses a short argv by name, never dereferences past it' )
        or diag "status=$short_status $short";
    my ( $bad, $bad_status ) = run_list( $exe, $home, $cwd, $p{homex}, 0 );
    ok( $bad_status != 0 && $bad =~ /REPEATS/,
        'harness refuses zero repeats, no vacuous delta' )
        or diag "status=$bad_status $bad";

    for my $s (@scenarios) {
        my ( $name, $key, $want, $repeats, $home_key, $cwd_key, $counts, $env_keys ) = @{$s};
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} =
            join "\n", map { $p{$_} } @{ $env_keys // [ 'env1', 'env2' ] };
        my ( $out, $status ) = run_list( $exe,
            $home_key ? $p{$home_key} : $home,
            $cwd_key  ? $p{$cwd_key}  : $cwd,
            $p{$key}, $repeats );
        my ($ne, $nh, $na, $unstable, $result) =
            $out =~ /ne=(\d+) nh=(\d+) na=(\d+) unstable=(\d+) result=(.*)/;
        my ($delta, $errors) = $out =~ /delta=(-?\d+) errors=(\d+)/;
        is( join( ',', map { $_ // '?' } $ne, $nh, $na ), $counts // '2,2,2',
            "$name: premise, env,home,ancestor builder counts as staged plus the home runtime push, a tail truly stands" )
            or diag $out;
        # Whole status, never >> 8 alone: a signal death has a zero
        # exit byte and must not read as a clean exit.
        is( $status, 0, "$name: harness exits clean, no signal" ) or diag $out;
        my $got = ( defined $result && length $result ) ? ( Cwd::abs_path($result) // $result ) : '';
        my $exp = length $want ? ( Cwd::abs_path( $p{$want} ) // $p{$want} ) : '';
        is( "$got unstable=" . ( $unstable // '?' ), "$exp unstable=0",
            "$name: same layer chosen, result true after churn, stable across calls" )
            or diag $out;
        is( $delta, 0, "$name: no candidate string leaked, live allocations back to baseline" )
            or diag $out;
        is( $errors, 0, "$name: no double free, no foreign free" ) or diag $out;
    }
}

__END__

=head1 NAME

t/1289-issue783-candidate-tail.t - issue 783 ps1 candidate tail leak

=head1 PURPOSE

Pins runtime_layer_root_for in xlib/Ps1Engine.h freeing every
candidate string on every road except the one the caller owns:
environment, exact, home alias, home primary, shallow and last
ancestor matches, two distinct nested roots both matching one
path in each order so the first match is judged on both the
inside branch and, with the nested root itself as the path, the
exact strcmp branch, the
not-yet-created home runtime with no existing home layer to mask it, no match, sibling prefix, empty
and NULL early returns, and 200 matching calls in one process holding steady,
with the same layer chosen throughout and the admitting comment
gone.

=head1 WHY IT EXISTS

The early break on a match leaked the unreached candidate tail on
the ordinary successful road. There was no user-visible effect -
the only production entry is a per-prompt short-lived process -
it is P3 hygiene ruled into 6.59 by Michael on 21 Dec 2026,
closed while the function is understood, because an embedder calling run_ps1 in a
loop would grow without bound.

=head1 WHEN TO USE

Run for any change to runtime_layer_root_for, its candidate
builders, or their ownership contract. Where the compiled harness
cannot build, the leak cells are named skips, never passes.

=head1 HOW TO USE

Through the normal proof route, or prove directly. The harness
tracks the header's own malloc, calloc, realloc and free exactly,
the valgrind or sanitiser equivalent for this function where
neither is installed; its limits stand in the file header.

=head1 WHAT USES IT

Issue 783 gates; existing ps1 behaviour pins keep the wider flow.

=head1 EXAMPLES

A home match with env layers, a duplicate home runtime and two
ancestors staged returns the home layer and leaves live
allocations exactly at baseline once the caller frees the result.

=cut
